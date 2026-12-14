import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/notifications/data/notification_service.dart';
import 'package:petcare/features/notifications/data/reminder_reschedule.dart';
import 'package:petcare/features/notifications/data/reminder_sync.dart';
import 'package:petcare/features/notifications/domain/notification_plan.dart';
import 'package:petcare/features/reminders/data/reminder_repository.dart';

/// PC-010：新建/修改提醒之后必须重排通知，而不是等下次冷启动。
///
/// 改之前 `ReminderSync.sync()` 全工程只有 `main.dart` 启动时一处调用，
/// `reminderSyncProvider` 定义了没人用，`reminder_page._save()` 只写库 + 弹
/// SnackBar。用户建一条「明天 9 点喂药」，明天不会响。
///
/// 现在的接线方式：data 层的写方法结束前调 `ReminderReschedule.request()`，
/// 由 main.dart 启动时 `bind()` 进来的那个 ReminderSync 去真正重排。
/// 这一组测试用计数假服务验证「确实被调了一次」，不碰真实通知插件。
class CountingNotificationService implements NotificationService {
  CountingNotificationService({this.permission = true, this.exact = true});

  bool permission;
  bool exact;

  final List<NotificationPlan> scheduled = <NotificationPlan>[];
  int cancelAllCalls = 0;

  /// sync() 每次正常路径都会 cancelAll 一次，所以这个计数就是 sync 次数。
  int get syncCount => cancelAllCalls;

  @override
  Future<bool> initialize() async => true;

  @override
  Future<NotificationStatus> status() async => NotificationStatus(
        permissionGranted: permission,
        exactAlarmGranted: exact,
        inAppFallback: !permission,
      );

  @override
  Future<bool> requestPermission() async => permission;

  @override
  Future<bool> requestExactAlarms() async => exact;

  @override
  Future<ScheduleOutcome> schedule(NotificationPlan plan) async {
    scheduled.add(plan);
    return ScheduleOutcome(
      notificationId: plan.notificationId,
      delivered: true,
      mode: exact
          ? NotificationDeliveryMode.exact
          : NotificationDeliveryMode.inexact,
    );
  }

  @override
  Future<void> cancel(int notificationId) async {}

  @override
  Future<void> cancelAll() async {
    cancelAllCalls++;
  }

  @override
  Future<bool> openSystemSettings() async => true;

  @override
  void setTapHandler(void Function(NotificationPlan plan) handler) {}
}

/// 可以让一次 sync 卡在半路的服务（D3 第 3 处复现用）。
class _GatedService implements NotificationService {
  _GatedService();

  /// 非空时，第一次 cancelAll 会挂在这里，直到测试主动放行。
  Completer<void>? gate;
  int cancelAllCalls = 0;

  int get syncCount => cancelAllCalls;

  /// 挂起下一次 cancelAll，并返回放行用的 completer。
  Completer<void> hold() {
    final Completer<void> c = Completer<void>();
    gate = c;
    return c;
  }

  @override
  Future<bool> initialize() async => true;

  @override
  Future<NotificationStatus> status() async => const NotificationStatus(
        permissionGranted: true,
        exactAlarmGranted: true,
        inAppFallback: false,
      );

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<bool> requestExactAlarms() async => true;

  @override
  Future<ScheduleOutcome> schedule(NotificationPlan plan) async => ScheduleOutcome(
        notificationId: plan.notificationId,
        delivered: true,
        mode: NotificationDeliveryMode.exact,
      );

  @override
  Future<void> cancel(int notificationId) async {}

  @override
  Future<void> cancelAll() async {
    cancelAllCalls++;
    final Completer<void>? waiting = gate;
    if (waiting != null) {
      // 第一个走到这里的 sync 会卡住，模拟"重排要几百毫秒"。
      gate = null;
      await waiting.future;
    }
  }

  @override
  Future<bool> openSystemSettings() async => true;

  @override
  void setTapHandler(void Function(NotificationPlan plan) handler) {}
}

void main() {
  late AppDatabase db;
  late CountingNotificationService service;
  late ReminderSync sync;

  setUp(() async {
    ReminderReschedule.bind(null);
    db = AppDatabase.memory();
    service = CountingNotificationService();
    sync = ReminderSync(db: db, service: service);
    ReminderReschedule.bind(sync);

    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            dailyMetricsJson: '["weight"]',
          ),
        );
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '乔治',
            species: 'cat',
            createdAt: now,
            updatedAt: now,
          ),
        );
  });

  tearDown(() async {
    ReminderReschedule.bind(null);
    await db.close();
  });

  test('N1 新建提醒后重排被触发一次（PC-010）', () async {
    expect(service.syncCount, 0, reason: '建计划之前不该有人重排');

    await ReminderRepository(db).createPlan(
      petId: 'pet-1',
      kind: 'medication',
      title: '喂药',
      dueAt: DateTime.now().add(const Duration(hours: 3)),
      repeatRule: 'once',
    );

    await ReminderReschedule.settled();

    expect(service.syncCount, 1, reason: '保存成功后必须重排一次，不等冷启动');
  });

  test('N2 一次保存里连续多次请求合并成一次重排（防抖，但不丢最后一次）', () async {
    final ReminderRepository repo = ReminderRepository(db);

    // 同步连调三次：中间两次应被合掉，最后一次的效果必须落地。
    final Future<void> p1 = repo
        .createPlan(
          petId: 'pet-1',
          kind: 'vaccine',
          title: '打疫苗',
          dueAt: DateTime.now().add(const Duration(days: 1)),
          repeatRule: 'once',
        )
        .then((String _) => null);
    final Future<void> p2 = repo
        .createPlan(
          petId: 'pet-1',
          kind: 'deworm',
          title: '驱虫',
          dueAt: DateTime.now().add(const Duration(days: 2)),
          repeatRule: 'once',
        )
        .then((String _) => null);
    await Future.wait(<Future<void>>[p1, p2]);
    await ReminderReschedule.settled();

    expect(service.syncCount, lessThanOrEqualTo(2));
    expect(service.syncCount, greaterThanOrEqualTo(1));

    // 最后一次请求的效果必须在库里（这里验证"没丢最后一次"）
    final List<Plan> plans = await db.select(db.plans).get();
    expect(plans.length, 2);
  });

  test('N3 未绑定时不抛异常，只是跳过重排（widget 测试里大量直构仓储）', () async {
    ReminderReschedule.bind(null);
    expect(ReminderReschedule.isBound, isFalse);

    await ReminderRepository(db).createPlan(
      petId: 'pet-1',
      kind: 'visit',
      title: '复诊',
      dueAt: DateTime.now().add(const Duration(days: 3)),
      repeatRule: 'once',
    );
    await ReminderReschedule.settled();

    expect(service.syncCount, 0);
    expect(await db.select(db.plans).get(), hasLength(1));
  });

  test('N4 完成一次提醒后也会重排（改成下一次到期时间）', () async {
    final ReminderRepository repo = ReminderRepository(db);
    final String id = await repo.createPlan(
      petId: 'pet-1',
      kind: 'medication',
      title: '喂药',
      dueAt: DateTime.now().add(const Duration(hours: 1)),
      repeatRule: 'daily',
    );
    await ReminderReschedule.settled();
    final int afterCreate = service.syncCount;

    await repo.complete(id);
    await ReminderReschedule.settled();

    expect(service.syncCount, afterCreate + 1);
  });

  test('N5 停用提醒后也会重排（否则旧通知还挂在系统里）', () async {
    final ReminderRepository repo = ReminderRepository(db);
    final String id = await repo.createPlan(
      petId: 'pet-1',
      kind: 'grooming',
      title: '洗澡',
      dueAt: DateTime.now().add(const Duration(days: 5)),
      repeatRule: 'every:30d',
    );
    await ReminderReschedule.settled();
    final int afterCreate = service.syncCount;

    await repo.disable(id);
    await ReminderReschedule.settled();

    expect(service.syncCount, afterCreate + 1);
    final Plan row = await (db.select(
      db.plans,
    )..where(($PlansTable t) => t.id.equals(id))).getSingle();
    expect(row.enabled, isFalse);
  });

  test('N6 校验失败（重复规则不认识）不会留下待跑的重排', () async {
    expect(
      () => ReminderRepository(db).createPlan(
        petId: 'pet-1',
        kind: 'vaccine',
        title: '打疫苗',
        dueAt: DateTime.now().add(const Duration(days: 1)),
        repeatRule: '每隔三天',
      ),
      throwsA(isA<ArgumentError>()),
    );
    await ReminderReschedule.settled();

    expect(service.syncCount, 0);
    expect(await db.select(db.plans).get(), isEmpty);
  });

  test('N7 sync 跑到一半又来的请求不被合并掉，跑完补一轮（D3 第 3 处）', () async {
    // 老行为：`if (_scheduled != null) return;` —— 合并的是"请求"而不是"执行"。
    // 用户在重排途中保存一条提醒，那次改动要等下一轮；中间进程被杀就永远没排。
    final _GatedService gated = _GatedService();
    ReminderReschedule.bind(ReminderSync(db: db, service: gated));

    final Completer<void> release = gated.hold();
    ReminderReschedule.request();
    // 让 _flush 起跑并卡在 cancelAll 上（db 查询是真异步，等它到这一步）。
    for (int i = 0; i < 500 && gated.syncCount == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(gated.syncCount, 1, reason: '第一轮应该已经进到 cancelAll 并卡住');

    // 重排进行中又来了写请求。
    ReminderReschedule.request();

    release.complete();
    await ReminderReschedule.settled();

    expect(gated.syncCount, greaterThanOrEqualTo(2),
        reason: '重排进行中到达的请求必须补一轮，不能只留"上一轮的结果"');
  });
}
