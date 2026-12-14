import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/reminders/domain/day_times.dart';
import 'package:petcare/features/reminders/data/reminder_repository.dart';
import 'package:petcare/features/reminders/domain/plan_kinds.dart';
import 'package:petcare/features/notifications/data/notification_service.dart';
import 'package:petcare/features/notifications/data/notification_state_store.dart';
import 'package:petcare/features/notifications/data/reminder_sync.dart';
import 'package:petcare/features/notifications/domain/notification_plan.dart';

/// 聚合 + 重排：跑在内存库（NativeDatabase.memory()）上，不碰真实插件。
/// 假服务只记录被调度的计划，用来验证「先清后建」「按原时刻投递」「单日上限」。

class RecordingNotificationService implements NotificationService {
  RecordingNotificationService({this.permission = true, this.exact = true});

  bool permission;
  bool exact;

  final List<NotificationPlan> scheduled = <NotificationPlan>[];
  final List<String> events = <String>[];
  int cancelAllCalls = 0;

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
    events.add('schedule:${plan.id}');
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
  Future<void> cancel(int notificationId) async {
    events.add('cancel:$notificationId');
  }

  @override
  Future<void> cancelAll() async {
    cancelAllCalls++;
    events.add('cancelAll');
  }

  @override
  Future<bool> openSystemSettings() async => true;

  @override
  void setTapHandler(void Function(NotificationPlan plan) handler) {
    events.add('setTapHandler');
  }
}

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.memory();
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            dailyMetricsJson: '["weight","water"]',
            weightUnit: const Value<String>('kg'),
          ),
        );
  });

  tearDown(() async {
    await db.close();
  });

  int nowMs(DateTime at) => at.millisecondsSinceEpoch;

  Future<void> seedPet(String id, {String name = '小橘'}) async {
    final int at = nowMs(DateTime(2026, 3, 1));
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: id,
            name: name,
            species: 'cat',
            createdAt: at,
            updatedAt: at,
          ),
        );
  }

  Future<void> seedMedication(
    String id,
    String petId, {
    String name = '头孢',
    String? prescriptionId,
  }) async {
    final int at = nowMs(DateTime(2026, 3, 1));
    await db.into(db.medications).insert(
          MedicationsCompanion.insert(
            id: id,
            petId: petId,
            name: name,
            prescriptionId: Value<String?>(prescriptionId),
            createdAt: at,
            updatedAt: at,
          ),
        );
  }

  /// 卡 03FFB2FC / D-01：**只有 interval 处方**（`scheduleMode == 'repeat'`
  /// 且 `repeatRule` 以 `every:` 开头）的剂量行参与「逾期」连击判定。
  ///
  /// 所以凡是断言用药连击的用例，都必须先建一条 interval 处方并把药品挂上去 ——
  /// 否则 `intervalMedIds` 为空、一条 overdue 都不查，用例会「绿得毫无意义」。
  Future<void> seedIntervalPrescription(
    String petId, {
    String id = 'rx-1',
    String repeatRule = 'every:8h',
    DateTime? endAt,
  }) async {
    final int at = nowMs(DateTime(2026, 3, 1));
    await db.into(db.prescriptions).insert(
          PrescriptionsCompanion.insert(
            id: id,
            petId: petId,
            drugName: '头孢',
            doseBasis: 'direct',
            timesPerDay: const Value<int>(3),
            strengthValue: 250,
            strengthUnit: 'mgPerTablet',
            divisible: const Value<String>('scored'),
            startAt: at,
            endAt: Value<int?>(endAt == null ? null : nowMs(endAt)),
            repeatRule: Value<String?>(repeatRule),
            scheduleMode: const Value<String?>('repeat'),
            doseUnit: const Value<String?>('mg'),
            createdAt: at,
            updatedAt: at,
          ),
        );
  }

  /// daily / weekly 处方：有 repeatRule 但**不产生定时推送**，锚点行不参与连击。
  Future<void> seedDailyPrescription(
    String petId, {
    String id = 'rx-daily',
    String repeatRule = 'daily',
  }) async {
    final int at = nowMs(DateTime(2026, 3, 1));
    await db.into(db.prescriptions).insert(
          PrescriptionsCompanion.insert(
            id: id,
            petId: petId,
            drugName: '头孢',
            doseBasis: 'direct',
            timesPerDay: const Value<int>(3),
            strengthValue: 250,
            strengthUnit: 'mgPerTablet',
            divisible: const Value<String>('scored'),
            startAt: at,
            repeatRule: Value<String?>(repeatRule),
            scheduleMode: const Value<String?>('repeat'),
            doseUnit: const Value<String?>('mg'),
            createdAt: at,
            updatedAt: at,
          ),
        );
  }

  /// schema v5 之前的老处方：六列全 NULL。它下面也可能挂着药品行，
  /// 但没有 repeatRule 就没有「应到时刻」，不该参与逾期判定。
  Future<void> seedLegacyPrescription(
    String petId, {
    String id = 'rx-legacy',
  }) async {
    final int at = nowMs(DateTime(2026, 3, 1));
    await db.into(db.prescriptions).insert(
          PrescriptionsCompanion.insert(
            id: id,
            petId: petId,
            drugName: '老药',
            doseBasis: 'direct',
            timesPerDay: const Value<int>(3),
            strengthValue: 250,
            strengthUnit: 'mgPerTablet',
            divisible: const Value<String>('scored'),
            startAt: at,
            createdAt: at,
            updatedAt: at,
          ),
        );
  }

  Future<void> seedDose(
    String medicationId,
    String petId, {
    required DateTime scheduledAt,
    DateTime? givenAt,
    bool skipped = false,
    String? id,
    int? deletedAt,
  }) async {
    final int at = nowMs(DateTime(2026, 3, 1));
    await db.into(db.medicationDoses).insert(
          MedicationDosesCompanion.insert(
            id: id ?? 'dose-$medicationId-${scheduledAt.millisecondsSinceEpoch}',
            medicationId: medicationId,
            petId: petId,
            scheduledAt: nowMs(scheduledAt),
            givenAt: Value<int?>(givenAt == null ? null : nowMs(givenAt)),
            skipped: Value<bool>(skipped),
            createdAt: at,
            updatedAt: at,
            deletedAt: Value<int?>(deletedAt),
          ),
        );
  }

  Future<String> seedPlan(
    String petId, {
    required DateTime dueAt,
    String title = '打疫苗',
    String? repeatRule,
    List<int> timesOfDay = const <int>[],
    bool enabled = true,
  }) async {
    final int at = nowMs(DateTime(2026, 3, 1));
    final String id = 'plan-${dueAt.millisecondsSinceEpoch}';
    await db.into(db.plans).insert(
          PlansCompanion.insert(
            id: id,
            petId: petId,
            kind: 'vaccine',
            title: title,
            nextDueAt: nowMs(dueAt),
            repeatRule: Value<String?>(repeatRule),
            timesOfDayJson: Value<String?>(encodeDayTimes(timesOfDay)),
            enabled: Value<bool>(enabled),
            createdAt: at,
            updatedAt: at,
          ),
        );
    return id;
  }

  /// 卡 f6392016 之后，喂食提醒和疫苗 / 驱虫一样是 `plans` 里的一行
  /// （`kind = 'feed'`），不再写 `feeding_plans`。函数名与签名保持不变，
  /// 好让本文件里其它调用点不用跟着改。
  ///
  /// `mealsPerDay` 的含义从「一天几餐 → 固定槽位」变成「两次提醒的间隔」：
  /// 新口径下一条 feed 计划只有「第一餐时刻 + 重复规则」，几餐/天就用
  /// `every:Nh` 表达（24 / 餐数）。首餐统一 8:00，与旧槽位表的第一格一致，
  /// 所以老用例里对「8 点」的直觉还成立。
  Future<String> seedFeeding(
    String petId, {
    int mealsPerDay = 2,
    bool active = true,
  }) async {
    final int at = nowMs(DateTime(2026, 3, 1));
    final String id = 'feed-$petId-$mealsPerDay';
    final int meals = mealsPerDay <= 0 ? 2 : mealsPerDay;
    await db.into(db.plans).insert(
          PlansCompanion.insert(
            id: id,
            petId: petId,
            kind: PlanKind.feed,
            title: PlanKind.feedTitle,
            nextDueAt: nowMs(DateTime(2026, 3, 1, 8)),
            repeatRule: Value<String?>(
              meals == 1 ? 'daily' : 'every:${24 ~/ meals}h',
            ),
            enabled: Value<bool>(active),
            createdAt: at,
            updatedAt: at,
          ),
        );
    return id;
  }

  final DateTime now = DateTime(2026, 3, 1, 8, 0);

  group('collect 聚合', () {
    test('未来窗口内到点的未完成剂量会变成一条通知', () async {
      await seedPet('pet-1');
      await seedMedication('med-1', 'pet-1');
      await seedDose('med-1', 'pet-1', scheduledAt: DateTime(2026, 3, 1, 9));

      final ReminderSync sync = ReminderSync(
        db: db,
        service: RecordingNotificationService(),
      );
      final List<NotificationPlan> plans = await sync.collect(now: now);

      final Iterable<NotificationPlan> doses = plans.where(
        (NotificationPlan p) => p.payloadType == NotificationPayloadType.medicationDose,
      );
      expect(doses.length, 1);
      expect(doses.single.scheduledAt, DateTime(2026, 3, 1, 9));
      expect(doses.single.petId, 'pet-1');
      expect(doses.single.payloadId, isNotEmpty);
      expect(doses.single.title, contains('小橘'));
    });

    test('已给药的剂量不再通知', () async {
      await seedPet('pet-1');
      await seedMedication('med-1', 'pet-1');
      await seedDose(
        'med-1',
        'pet-1',
        scheduledAt: DateTime(2026, 3, 1, 9),
        givenAt: DateTime(2026, 3, 1, 9, 5),
      );

      final ReminderSync sync = ReminderSync(db: db, service: RecordingNotificationService());
      expect(await sync.collect(now: now), isEmpty);
    });

    test('跳过的剂量不再通知', () async {
      await seedPet('pet-1');
      await seedMedication('med-1', 'pet-1');
      await seedDose('med-1', 'pet-1', scheduledAt: DateTime(2026, 3, 1, 9), skipped: true);

      final ReminderSync sync = ReminderSync(db: db, service: RecordingNotificationService());
      expect(await sync.collect(now: now), isEmpty);
    });

    test('软删的剂量不再通知', () async {
      await seedPet('pet-1');
      await seedMedication('med-1', 'pet-1');
      await seedDose(
        'med-1',
        'pet-1',
        scheduledAt: DateTime(2026, 3, 1, 9),
        deletedAt: nowMs(DateTime(2026, 3, 1, 8, 30)),
      );

      final ReminderSync sync = ReminderSync(db: db, service: RecordingNotificationService());
      expect(await sync.collect(now: now), isEmpty);
    });

    test('已过时刻的剂量不进队列（只有未来 7 天）', () async {
      await seedPet('pet-1');
      await seedMedication('med-1', 'pet-1');
      await seedDose('med-1', 'pet-1', scheduledAt: DateTime(2026, 3, 1, 7));

      final ReminderSync sync = ReminderSync(db: db, service: RecordingNotificationService());
      expect(await sync.collect(now: now), isEmpty);
    });

    test('超过 7 天窗口的剂量不进队列', () async {
      await seedPet('pet-1');
      await seedMedication('med-1', 'pet-1');
      await seedDose('med-1', 'pet-1', scheduledAt: DateTime(2026, 3, 9, 9));

      final ReminderSync sync = ReminderSync(db: db, service: RecordingNotificationService());
      expect(await sync.collect(now: now), isEmpty);
    });

    test('窗口边界：now 之后 7 天内最远一条仍在', () async {
      await seedPet('pet-1');
      await seedMedication('med-1', 'pet-1');
      await seedDose('med-1', 'pet-1', scheduledAt: now.add(const Duration(days: 6, hours: 23)));

      final ReminderSync sync = ReminderSync(db: db, service: RecordingNotificationService());
      expect(await sync.collect(now: now), hasLength(1));
    });

    test('启用中的计划会进队列，禁用的不进', () async {
      await seedPet('pet-1');
      await seedPlan('pet-1', dueAt: DateTime(2026, 3, 2, 10), title: '打疫苗');
      await seedPlan('pet-1', dueAt: DateTime(2026, 3, 3, 10), title: '体检', enabled: false);

      final ReminderSync sync = ReminderSync(db: db, service: RecordingNotificationService());
      final List<NotificationPlan> plans = await sync.collect(now: now);

      expect(plans.length, 1);
      expect(plans.single.payloadType, NotificationPayloadType.plan);
      expect(plans.single.title, contains('打疫苗'));
      expect(plans.single.scheduledAt, DateTime(2026, 3, 2, 10));
    });

    test('重复规则会把同一条计划展开成多次提醒，且不越出窗口', () async {
      await seedPet('pet-1');
      await seedPlan('pet-1', dueAt: DateTime(2026, 3, 2, 10), repeatRule: 'daily');

      final ReminderSync sync = ReminderSync(db: db, service: RecordingNotificationService());
      final List<NotificationPlan> plans = await sync.collect(now: now);

      expect(plans.length, greaterThan(1));
      for (final NotificationPlan plan in plans) {
        expect(plan.scheduledAt.isBefore(now), isFalse);
        expect(plan.scheduledAt.isAfter(now.add(const Duration(days: 7))), isFalse);
      }
    });

    test('一天多个时刻：7 天窗口内每天每格都排上，businessId 仍按计划聚合', () async {
      await seedPet('pet-1');
      // 08:00 / 16:00，每天两次。锚点是「已有的 next_due_at」—— 造数据时
      // 两者必须一致，否则通知会落在与预览列表不同的日子上。
      await seedPlan(
        'pet-1',
        dueAt: DateTime(2026, 3, 1, 8),
        title: '甲亢药',
        repeatRule: 'daily',
        timesOfDay: <int>[8 * 60, 16 * 60],
      );

      final ReminderSync sync = ReminderSync(db: db, service: RecordingNotificationService());
      final List<NotificationPlan> plans = await sync.collect(now: now);

      // now = 03-01 08:00，窗口 [08:00, 03-08 08:00)。首日 08:00 与 from 相等
      // （半开区间下算在内），末日的 08:00 恰好等于 until，被排除。
      // 03-01 至 03-07 共 7 天 × 2 格 = 14。
      expect(plans.length, 14);

      // 每个点都落在 08:00 或 16:00，且逐天连续，没有漏日。
      final Map<String, int> perDay = <String, int>{};
      for (final NotificationPlan p in plans) {
        expect(p.scheduledAt.hour, anyOf(8, 16));
        expect(p.scheduledAt.minute, 0);
        final String key = '${p.scheduledAt.month}-${p.scheduledAt.day}';
        perDay[key] = (perDay[key] ?? 0) + 1;
      }
      expect(perDay.length, 7, reason: '7 天窗口里每天都要有提醒');
      expect(perDay['3-1'], 2);

      // 通知 id = businessId:毫秒。businessId 仍按**计划**聚合，一天多格只是
      // 同一 businessId 下多个时刻 —— 打卡 / 取消仍然只针对这条计划。
      expect(
        plans.every((NotificationPlan p) => p.id.startsWith('plan:plan-') && p.id.contains(':')),
        isTrue,
      );
      expect(plans.map((NotificationPlan p) => p.id).toSet().length, plans.length);
      expect(plans.every((NotificationPlan p) => p.payloadId == plans.first.payloadId), isTrue);
    });

    test('一天多个时刻：完成一格后下一次落到当天下一格，不是明天', () async {
      await seedPet('pet-1');
      final String planId = await seedPlan(
        'pet-1',
        dueAt: DateTime(2026, 3, 2, 8),
        title: '甲亢药',
        repeatRule: 'daily',
        timesOfDay: <int>[8 * 60, 16 * 60],
      );

      final ReminderRepository repo = ReminderRepository(db);
      // 08:30 打完卡 —— 计划时间 08:00 已经过去，下一次必须是当天 16:00。
      final DateTime? next =
          await repo.complete(planId, now: DateTime(2026, 3, 2, 8, 30));
      expect(next, DateTime(2026, 3, 2, 16));

      // 当天最后一格打完，才滚到次日第一格。
      final DateTime? next2 =
          await repo.complete(planId, now: DateTime(2026, 3, 2, 16, 10));
      expect(next2, DateTime(2026, 3, 3, 8));

      // 只记完成时间：历史里只有完成的两个时刻，没有任何「计划时间」字段。
      final List<QueryRow> logs = await db
          .customSelect(
              'SELECT happened_at, action FROM plan_logs WHERE plan_id = ? ORDER BY happened_at',
              variables: <Variable<Object>>[Variable<String>(planId)])
          .get();
      expect(logs.length, 2);
      expect(
        logs.map((QueryRow r) => (r.data['happened_at'] as num).toInt()).toList(),
        <int>[
          DateTime(2026, 3, 2, 8, 30).millisecondsSinceEpoch,
          DateTime(2026, 3, 2, 16, 10).millisecondsSinceEpoch,
        ],
      );
      expect(logs.every((QueryRow r) => r.data['action'] == 'done'), isTrue);
    });

    test('活跃喂食计划按重复规则展开，停用的不生成', () async {
      await seedPet('pet-1');
      // 2 餐/天 → every:12h，首餐 8:00。按 7 天窗口展开（不是按次数），
      // 2 餐 × 7 天 = 14 条，正好铺满窗口。
      await seedFeeding('pet-1', mealsPerDay: 2);
      await seedPet('pet-2', name: '豆豆');
      await seedFeeding('pet-2', mealsPerDay: 3, active: false);

      final ReminderSync sync = ReminderSync(db: db, service: RecordingNotificationService());
      final List<NotificationPlan> plans = await sync.collect(now: now);

      final List<NotificationPlan> feeds = plans
          .where((NotificationPlan p) => p.payloadType == NotificationPayloadType.feeding)
          .toList();
      // 窗口语义：铺满未来 7 天，不受 `expandRule` 的「次数」口径限制。
      expect(feeds, hasLength(14));
      for (final NotificationPlan p in feeds) {
        expect(p.scheduledAt.isBefore(now), isFalse);
        expect(p.scheduledAt.isAfter(now.add(const Duration(days: 7))), isFalse);
      }
      final Set<int> slotHours = <int>{
        for (final NotificationPlan p in feeds) p.scheduledAt.hour,
      };
      expect(slotHours, <int>{8, 20});
      expect(plans.every((NotificationPlan p) => p.petId == 'pet-1'), isTrue);
    });

    test('结果按时间升序，且没有重复 id', () async {
      await seedPet('pet-1');
      await seedMedication('med-1', 'pet-1');
      await seedDose('med-1', 'pet-1', scheduledAt: DateTime(2026, 3, 1, 20));
      await seedPlan('pet-1', dueAt: DateTime(2026, 3, 2, 9), repeatRule: 'daily');
      await seedFeeding('pet-1', mealsPerDay: 2);

      final ReminderSync sync = ReminderSync(db: db, service: RecordingNotificationService());
      final List<NotificationPlan> plans = await sync.collect(now: now);

      for (int i = 1; i < plans.length; i++) {
        expect(
          plans[i - 1].scheduledAt.isAfter(plans[i].scheduledAt),
          isFalse,
          reason: '第 $i 条比前一条更早，排序错了',
        );
      }
      final Set<String> ids = plans.map((NotificationPlan p) => p.id).toSet();
      expect(ids.length, plans.length);
    });

    test('三类来源可以同时存在', () async {
      await seedPet('pet-1');
      await seedMedication('med-1', 'pet-1');
      await seedDose('med-1', 'pet-1', scheduledAt: DateTime(2026, 3, 1, 12));
      await seedPlan('pet-1', dueAt: DateTime(2026, 3, 2, 9));
      await seedFeeding('pet-1', mealsPerDay: 1);

      final ReminderSync sync = ReminderSync(db: db, service: RecordingNotificationService());
      final List<NotificationPlan> plans = await sync.collect(now: now);

      final Set<NotificationPayloadType> types =
          plans.map((NotificationPlan p) => p.payloadType).toSet();
      expect(types, <NotificationPayloadType>{
        NotificationPayloadType.medicationDose,
        NotificationPayloadType.plan,
        NotificationPayloadType.feeding,
      });
    });

    test('已降级的业务对象被排除', () async {
      await seedPet('pet-1');
      await seedMedication('med-1', 'pet-1');
      final DateTime at = DateTime(2026, 3, 1, 12);
      await seedDose('med-1', 'pet-1', scheduledAt: at, id: 'dose-x');

      final NotificationStateStore store = NotificationStateStore(db);
      await store.markDegraded('dose:dose-x');

      final ReminderSync sync = ReminderSync(
        db: db,
        service: RecordingNotificationService(),
        stateStore: store,
      );
      expect(await sync.collect(now: now), isEmpty);
    });
  });

  group('sync 重排', () {
    test('没有通知权限时不调度任何东西，但仍清掉旧通知', () async {
      await seedPet('pet-1');
      await seedMedication('med-1', 'pet-1');
      await seedDose('med-1', 'pet-1', scheduledAt: DateTime(2026, 3, 1, 12));

      final RecordingNotificationService service =
          RecordingNotificationService(permission: false);
      final ReminderSync sync = ReminderSync(db: db, service: service);
      final ReminderSyncResult result = await sync.sync(now: now);

      expect(result.scheduled, 0);
      expect(result.planned, 0);
      expect(service.scheduled, isEmpty);
      expect(service.cancelAllCalls, 1);
    });

    test('先 cancelAll 再逐条 schedule，避免僵尸通知', () async {
      await seedPet('pet-1');
      await seedMedication('med-1', 'pet-1');
      await seedDose('med-1', 'pet-1', scheduledAt: DateTime(2026, 3, 1, 12));

      final RecordingNotificationService service = RecordingNotificationService();
      final ReminderSync sync = ReminderSync(db: db, service: service);
      await sync.sync(now: now);

      expect(service.events.first, 'cancelAll');
      expect(service.events.skip(1).every((String e) => e.startsWith('schedule:')), isTrue);
      expect(service.scheduled, hasLength(1));
    });

    test('单日上限 3 条：第 4 条被丢掉并计数', () async {
      await seedPet('pet-1');
      await seedMedication('med-1', 'pet-1');
      // 同一天 4 个时刻，全部命中窗口。
      for (int i = 0; i < 4; i++) {
        await seedDose('med-1', 'pet-1', scheduledAt: DateTime(2026, 3, 1, 10 + i));
      }

      final RecordingNotificationService service = RecordingNotificationService();
      final ReminderSync sync = ReminderSync(db: db, service: service);
      final ReminderSyncResult result = await sync.sync(now: now);

      expect(result.scheduled, 3);
      expect(result.skippedByCap, 1);
      expect(service.scheduled, hasLength(3));
      expect(
        service.scheduled.map((NotificationPlan p) => p.scheduledAt.hour).toList(),
        <int>[10, 11, 12],
      );
    });

    test('不同宠物各自 3 条上限，互不挤占', () async {
      await seedPet('pet-1');
      await seedPet('pet-2', name: '豆豆');
      await seedMedication('med-1', 'pet-1');
      await seedMedication('med-2', 'pet-2');
      for (int i = 0; i < 4; i++) {
        await seedDose('med-1', 'pet-1', scheduledAt: DateTime(2026, 3, 1, 10 + i));
        await seedDose('med-2', 'pet-2', scheduledAt: DateTime(2026, 3, 1, 10 + i));
      }

      final RecordingNotificationService service = RecordingNotificationService();
      final ReminderSync sync = ReminderSync(db: db, service: service);
      final ReminderSyncResult result = await sync.sync(now: now);

      expect(result.scheduled, 6);
      expect(result.skippedByCap, 2);
    });

    test('深夜 23:30 的提醒按原时刻投递，不顺延到次日 07:00', () async {
      await seedPet('pet-1');
      await seedMedication('med-1', 'pet-1');
      await seedDose('med-1', 'pet-1', scheduledAt: DateTime(2026, 3, 1, 23, 30));

      final RecordingNotificationService service = RecordingNotificationService();
      final ReminderSync sync = ReminderSync(db: db, service: service);
      final ReminderSyncResult result = await sync.sync(now: now);

      expect(result.scheduled, 1);
      expect(service.scheduled, hasLength(1));
      expect(service.scheduled.single.scheduledAt, DateTime(2026, 3, 1, 23, 30));
    });

    test('凌晨 03:15 的提醒按原时刻投递，不跨天、不改写', () async {
      await seedPet('pet-1');
      await seedMedication('med-1', 'pet-1');
      await seedDose('med-1', 'pet-1', scheduledAt: DateTime(2026, 3, 2, 3, 15));

      final RecordingNotificationService service = RecordingNotificationService();
      final ReminderSync sync = ReminderSync(db: db, service: service);
      await sync.sync(now: now);

      expect(service.scheduled.single.scheduledAt, DateTime(2026, 3, 2, 3, 15));
    });

    test('白天 15:00 的提醒按原时刻投递', () async {
      await seedPet('pet-1');
      await seedMedication('med-1', 'pet-1');
      await seedDose('med-1', 'pet-1', scheduledAt: DateTime(2026, 3, 1, 15));

      final RecordingNotificationService service = RecordingNotificationService();
      final ReminderSync sync = ReminderSync(db: db, service: service);
      final ReminderSyncResult result = await sync.sync(now: now);

      expect(result.scheduled, 1);
      expect(service.scheduled.single.scheduledAt, DateTime(2026, 3, 1, 15));
    });

    test('精确闹钟不可用时降级为 inexact，仍然发得出去', () async {
      await seedPet('pet-1');
      await seedMedication('med-1', 'pet-1');
      await seedDose('med-1', 'pet-1', scheduledAt: DateTime(2026, 3, 1, 15));

      final RecordingNotificationService service =
          RecordingNotificationService(exact: false);
      final ReminderSync sync = ReminderSync(db: db, service: service);
      final ReminderSyncResult result = await sync.sync(now: now);

      expect(result.scheduled, 1);
      expect(result.exactCount, 0);
      expect(result.inexactCount, 1);
    });

    test('同一天重复跑 sync，计数不会叠加（Ki 基于持久化水位）', () async {
      await seedPet('pet-1');
      await seedMedication('med-1', 'pet-1');
      for (int i = 0; i < 3; i++) {
        await seedDose('med-1', 'pet-1', scheduledAt: DateTime(2026, 3, 1, 10 + i));
      }

      final RecordingNotificationService service = RecordingNotificationService();
      final ReminderSync sync = ReminderSync(db: db, service: service);

      final ReminderSyncResult first = await sync.sync(now: now);
      expect(first.scheduled, 3);

      // 第二次重排：当天额度已用满，全部丢弃——这正是「同一业务对象重复调度
      // 不产生重复通知」在执行层面的表现。
      final ReminderSyncResult second = await sync.sync(now: now);
      expect(second.scheduled, 0);
      expect(second.skippedByCap, 3);
      expect(service.cancelAllCalls, 2);
    });

    test('空库跑 sync 不炸，返回全 0', () async {
      final RecordingNotificationService service = RecordingNotificationService();
      final ReminderSync sync = ReminderSync(db: db, service: service);
      final ReminderSyncResult result = await sync.sync(now: now);

      expect(result.planned, 0);
      expect(result.scheduled, 0);
      expect(result.skippedByCap, 0);
      expect(service.cancelAllCalls, 1);
    });
  });

  group('忽略连击（_bumpOverdueStreaks）', () {
    test('过点未给药的剂量在 sync 时记一次忽略，连击达 3 次后降级被排除', () async {
      await seedPet('pet-1');
      // D-01：只有 interval 处方的行才参与逾期判定，先建处方再挂药品。
      await seedIntervalPrescription('pet-1');
      await seedMedication('med-1', 'pet-1', prescriptionId: 'rx-1');
      // 过点 5 小时的剂量：每次 sync 都会被记一次忽略。
      await seedDose('med-1', 'pet-1', scheduledAt: DateTime(2026, 3, 1, 3), id: 'dose-x');
      // 未来剂量：不受连击影响。
      await seedDose('med-1', 'pet-1', scheduledAt: DateTime(2026, 3, 1, 9), id: 'dose-y');

      final NotificationStateStore store = NotificationStateStore(db);
      final RecordingNotificationService service = RecordingNotificationService();
      final ReminderSync sync = ReminderSync(
        db: db,
        service: service,
        stateStore: store,
      );

      // 第 1、2 次 sync：dose-x 仍会出现在调度结果里，连击 1、2。
      await sync.sync(now: now);
      await sync.sync(now: now);
      expect(await store.loadIgnoreStreak('dose:dose-x'), 2);
      expect(await store.isDegraded('dose:dose-x'), isFalse);

      // 第 3 次 sync：连击达阈值，dose-x 降级，本轮聚合立即排除它。
      await sync.sync(now: now);
      expect(await store.isDegraded('dose:dose-x'), isTrue);

      final List<NotificationPlan> remaining =
          service.scheduled.where((NotificationPlan p) => p.payloadId == 'dose-x').toList();
      expect(remaining, isEmpty);
      // 未来剂量 dose-y 不受影响，仍在调度结果中。
      expect(
        service.scheduled.where((NotificationPlan p) => p.payloadId == 'dose-y'),
        isNotEmpty,
      );
    });

    test('过点的计划与喂食同样参与连击，喂食与计划同一判据（next_due_at 过点）', () async {
      await seedPet('pet-1');
      // 计划停在过点（8:00 now，dueAt 7:00）。
      final String planId = await seedPlan('pet-1', dueAt: DateTime(2026, 3, 1, 7));
      // 喂食：首餐 8:00，now=8:00 恰好未过，先不计。
      // 卡 f6392016 之后喂食与普通计划共用 next_due_at 这一个判据 ——
      // 不再有「最后一餐槽位」的概念，到点没过就不算忽略。
      await seedFeeding('pet-1', mealsPerDay: 1);

      final NotificationStateStore store = NotificationStateStore(db);
      final ReminderSync sync = ReminderSync(
        db: db,
        service: RecordingNotificationService(),
        stateStore: store,
      );

      await sync.sync(now: now);
      expect(await store.loadIgnoreStreak('plan:$planId'), 1);
      expect(await store.loadIgnoreStreak('feed:feed-pet-1-1'), 0);

      // 跨过首餐时刻（9:00）：喂食也开始计连击。
      final DateTime later = DateTime(2026, 3, 1, 9, 0);
      await sync.sync(now: later);
      expect(await store.loadIgnoreStreak('feed:feed-pet-1-1'), 1);
    });

    test('完成对应记录后不再累计：已给药剂量不进 overdue 查询', () async {
      await seedPet('pet-1');
      await seedIntervalPrescription('pet-1');
      await seedMedication('med-1', 'pet-1', prescriptionId: 'rx-1');
      await seedDose(
        'med-1',
        'pet-1',
        scheduledAt: DateTime(2026, 3, 1, 3),
        givenAt: DateTime(2026, 3, 1, 3, 30),
      );

      final NotificationStateStore store = NotificationStateStore(db);
      final ReminderSync sync = ReminderSync(
        db: db,
        service: RecordingNotificationService(),
        stateStore: store,
      );
      await sync.sync(now: now);

      expect(await store.loadIgnoreStreak('dose:dose-med-1-1772305200000'), 0);
      expect(await store.degradedIds(), isEmpty);
    });

    // ── A8 同族：停药后残留 pending 行不得再累计连击 ─────────────
    //
    // `stopPrescription` 只写 `endAt = now`，不动 `medications` 行、
    // 也不 prune 残留的 pending 剂量（`dose_scheduler.dart` 展开为空集时
    // 直接 return，见 `if (valid.isEmpty) return;`）。所以停药后
    // `medication_doses` 里仍躺着「过点未给」的行。
    //
    // 修前 `_bumpOverdueStreaks` 挑 interval 处方时只过滤
    // deletedAt / scheduleMode / repeatRule，漏了 endAt —— 这些行每轮
    // sync 各 +1，连击到 3 就 markDegraded，用户所有提醒被静默。
    // 修法：查询补 `endAt.isNull() | endAt > nowMs`（与 A8、
    // 与 `today_repository.dart` 的「今日计划次数」同口径）。
    test('A8 同族：处方已结束（endAt 已过）后，残留 pending 行不再累计连击', () async {
      await seedPet('pet-1');
      // now = 2026-03-01 08:00；处方在昨天 23:59:59.999 结束。
      await seedIntervalPrescription(
        'pet-1',
        endAt: DateTime(2026, 2, 28, 23, 59, 59, 999),
      );
      await seedMedication('med-1', 'pet-1', prescriptionId: 'rx-1');
      // 停药前生成、停药后仍留在库里的逾期行。
      await seedDose(
        'med-1',
        'pet-1',
        scheduledAt: DateTime(2026, 3, 1, 3),
        id: 'dose-residual',
      );

      final NotificationStateStore store = NotificationStateStore(db);
      final ReminderSync sync = ReminderSync(
        db: db,
        service: RecordingNotificationService(),
        stateStore: store,
      );

      // 连跑 5 轮：修前第 3 轮就 markDegraded。
      for (int i = 0; i < 5; i++) {
        await sync.sync(now: now);
      }

      expect(await store.loadIgnoreStreak('dose:dose-residual'), 0);
      expect(await store.isDegraded('dose:dose-residual'), isFalse);
    });

    // ── 下界「今日 00:00」的回归防线 ─────────────────────────────
    //
    // 这两条是 DoseScheduler 批量预生成的前置保险：没有下界时，历史上任意
    // 未打卡的 pending 行会被一次性判逾期，同一轮里各自 +1，连击到 3 就
    // markDegraded（持久化），结果是用户所有用药提醒被静默且不自愈。
    // 所以这里的断言对象是「降级集合」，不是「有没有多响一次」。

    test('昨日及更早的漏服剂量不再累计连击，也不会被降级', () async {
      await seedPet('pet-1');
      await seedIntervalPrescription('pet-1');
      await seedMedication('med-1', 'pet-1', prescriptionId: 'rx-1');
      // 昨天 3 点、前天 3 点各漏一剂：都是过去时刻，但都在今日 00:00 之前。
      await seedDose('med-1', 'pet-1',
          scheduledAt: DateTime(2026, 2, 28, 3), id: 'dose-old');
      await seedDose('med-1', 'pet-1',
          scheduledAt: DateTime(2026, 3, 1, 3), id: 'dose-today');

      final NotificationStateStore store = NotificationStateStore(db);
      final ReminderSync sync = ReminderSync(
        db: db,
        service: RecordingNotificationService(),
        stateStore: store,
      );

      // 连跑 5 轮：若没有下界，dose-old 到第 3 轮就会被降级。
      for (int i = 0; i < 5; i++) {
        await sync.sync(now: now);
      }

      expect(await store.loadIgnoreStreak('dose:dose-old'), 0);
      expect(await store.isDegraded('dose:dose-old'), isFalse);
      // 今日那条仍然正常累计（下界不该顺手把今天的也放过）。
      expect(await store.loadIgnoreStreak('dose:dose-today'), 5);
    });

    test('边界：恰好今日 00:00 的剂量计入逾期，差 1 毫秒之前的不计', () async {
      await seedPet('pet-1');
      await seedIntervalPrescription('pet-1');
      await seedMedication('med-1', 'pet-1', prescriptionId: 'rx-1');
      final DateTime todayStart = DateTime(2026, 3, 1);
      await seedDose('med-1', 'pet-1', scheduledAt: todayStart, id: 'dose-edge-in');
      await seedDose(
        'med-1',
        'pet-1',
        scheduledAt: todayStart.subtract(const Duration(milliseconds: 1)),
        id: 'dose-edge-out',
      );

      final NotificationStateStore store = NotificationStateStore(db);
      final ReminderSync sync = ReminderSync(
        db: db,
        service: RecordingNotificationService(),
        stateStore: store,
      );
      await sync.sync(now: now);

      expect(await store.loadIgnoreStreak('dose:dose-edge-in'), 1);
      expect(await store.loadIgnoreStreak('dose:dose-edge-out'), 0);
    });

    // ── D-01 回归防线：锚点行不进连击 ──────────────────────────────
    //
    // daily/weekly 的 `scheduledAt` 是「当日 00:00 + 槽序号(ms)」，它必然
    // `< nowMs`。也就是说任何时刻打开 App，当天的锚点行都立刻满足「已过点且
    // 未给」。下界挡不住它 —— 锚点就在今天。若让它们参与连击，用户早上建处方、
    // 中午打开 App 就各 +1，第三次打开齐刷刷降级，**所有提醒被静默**。
    //
    // 产品侧依据（PRD §12.5）：daily/weekly 不产生定时推送，只在 App 内展示
    // 今日待完成 x/N。不推就没有「没响应」，也就不该记连击。

    test('D-01：daily 处方的锚点行不累计连击，也不会被降级', () async {
      await seedPet('pet-1');
      await seedDailyPrescription('pet-1');
      await seedMedication('med-1', 'pet-1', prescriptionId: 'rx-daily');
      // 当日 00:00 + 0/1/2ms：三格锚点，全在 now(08:00) 之前。
      final DateTime todayStart = DateTime(2026, 3, 1);
      for (int i = 0; i < 3; i++) {
        await seedDose(
          'med-1',
          'pet-1',
          scheduledAt: todayStart.add(Duration(milliseconds: i)),
          id: 'anchor-$i',
        );
      }

      final NotificationStateStore store = NotificationStateStore(db);
      final ReminderSync sync = ReminderSync(
        db: db,
        service: RecordingNotificationService(),
        stateStore: store,
      );

      // 跑 5 轮：若无 D-01 过滤，第 3 轮三条全降级。
      for (int i = 0; i < 5; i++) {
        await sync.sync(now: now);
      }

      expect(await store.loadIgnoreStreak('dose:anchor-0'), 0);
      expect(await store.loadIgnoreStreak('dose:anchor-1'), 0);
      expect(await store.loadIgnoreStreak('dose:anchor-2'), 0);
      expect(await store.degradedIds(), isEmpty);
    });

    test('D-01：weekly 处方的锚点行同样不参与连击', () async {
      await seedPet('pet-1');
      await seedDailyPrescription('pet-1',
          id: 'rx-weekly', repeatRule: 'weekly:1,3,5');
      await seedMedication('med-1', 'pet-1', prescriptionId: 'rx-weekly');
      await seedDose('med-1', 'pet-1',
          scheduledAt: DateTime(2026, 3, 1), id: 'anchor-w');

      final NotificationStateStore store = NotificationStateStore(db);
      final ReminderSync sync = ReminderSync(
        db: db,
        service: RecordingNotificationService(),
        stateStore: store,
      );
      for (int i = 0; i < 5; i++) {
        await sync.sync(now: now);
      }

      expect(await store.loadIgnoreStreak('dose:anchor-w'), 0);
      expect(await store.degradedIds(), isEmpty);
    });

    test('D-01：老处方（v5 六列全 NULL）的行也不参与连击', () async {
      await seedPet('pet-1');
      await seedLegacyPrescription('pet-1');
      await seedMedication('med-1', 'pet-1', prescriptionId: 'rx-legacy');
      await seedDose('med-1', 'pet-1',
          scheduledAt: DateTime(2026, 3, 1, 3), id: 'legacy-dose');

      final NotificationStateStore store = NotificationStateStore(db);
      final ReminderSync sync = ReminderSync(
        db: db,
        service: RecordingNotificationService(),
        stateStore: store,
      );
      for (int i = 0; i < 5; i++) {
        await sync.sync(now: now);
      }

      // 老处方没有 repeatRule → 没有「应到时刻」→ 不进 interval 集合。
      // 与「老处方不生成 pending 行」保持同一口径。
      expect(await store.loadIgnoreStreak('dose:legacy-dose'), 0);
      expect(await store.degradedIds(), isEmpty);
    });

    test('D-01：同一轮里 interval 处方照常连击，daily 处方不受影响', () async {
      await seedPet('pet-1');
      await seedIntervalPrescription('pet-1');
      await seedMedication('med-i', 'pet-1', prescriptionId: 'rx-1');
      await seedDailyPrescription('pet-1');
      await seedMedication('med-d', 'pet-1', prescriptionId: 'rx-daily');
      await seedDose('med-i', 'pet-1',
          scheduledAt: DateTime(2026, 3, 1, 3), id: 'interval-dose');
      await seedDose('med-d', 'pet-1',
          scheduledAt: DateTime(2026, 3, 1), id: 'daily-anchor');

      final NotificationStateStore store = NotificationStateStore(db);
      final ReminderSync sync = ReminderSync(
        db: db,
        service: RecordingNotificationService(),
        stateStore: store,
      );
      await sync.sync(now: now);
      await sync.sync(now: now);

      // 反向保护：D-01 的过滤不能把 interval 也一起放过。
      expect(await store.loadIgnoreStreak('dose:interval-dose'), 2);
      expect(await store.loadIgnoreStreak('dose:daily-anchor'), 0);
    });

    test('D-01：没有 interval 处方时一条 overdue 都不查（空集合显式短路）', () async {
      await seedPet('pet-1');
      // 只有一条孤立的药品行（无处方、无 repeatRule），以及一条过点剂量。
      await seedMedication('med-1', 'pet-1');
      await seedDose('med-1', 'pet-1',
          scheduledAt: DateTime(2026, 3, 1, 3), id: 'orphan-dose');

      final NotificationStateStore store = NotificationStateStore(db);
      final ReminderSync sync = ReminderSync(
        db: db,
        service: RecordingNotificationService(),
        stateStore: store,
      );
      await sync.sync(now: now);

      // `medicationId.isIn(<String>{})` 在 SQL 里是 `IN ()`（恒假）。
      // 这次结果恰好对，但必须靠「集合空则跳过查询」而不是靠 SQL 巧合。
      expect(await store.loadIgnoreStreak('dose:orphan-dose'), 0);
      expect(await store.degradedIds(), isEmpty);
    });
  });

  group('喂食提醒走 plans（卡 f6392016）', () {
    test('feed 计划生成的通知 payloadType 是 feeding，标题含「该吃饭了」', () async {
      await seedPet('pet-1');
      final String planId = await seedFeeding('pet-1', mealsPerDay: 2);

      final ReminderSync sync = ReminderSync(
        db: db,
        service: RecordingNotificationService(),
      );
      final List<NotificationPlan> plans = await sync.collect(now: now);

      expect(plans, isNotEmpty);
      expect(
        plans.every((NotificationPlan p) => p.payloadType == NotificationPayloadType.feeding),
        isTrue,
        reason: 'feed 计划必须仍按 feeding 类型下发，否则点通知会跳到错的页面',
      );
      expect(
        plans.every((NotificationPlan p) => p.title.contains('该吃饭了')),
        isTrue,
      );
      // businessId 口径没变：旧的连击 / 降级键继续有效。
      expect(plans.every((NotificationPlan p) => p.payloadId == planId), isTrue);
      expect(plans.every((NotificationPlan p) => p.id.startsWith('feed:$planId:')), isTrue);
    });

    test('同一条 feed 计划不会被普通计划分支再排一遍', () async {
      await seedPet('pet-1');
      await seedFeeding('pet-1', mealsPerDay: 2);

      final ReminderSync sync = ReminderSync(
        db: db,
        service: RecordingNotificationService(),
      );
      final List<NotificationPlan> plans = await sync.collect(now: now);

      // `_planPlans` 必须跳过 kind='feed'：漏了的话同一条计划会以
      // `plan:<id>:...` 再出现一份，用户每次吃饭被提醒两次。
      expect(
        plans.where((NotificationPlan p) => p.payloadType == NotificationPayloadType.plan),
        isEmpty,
      );
      expect(
        plans.where((NotificationPlan p) => p.id.startsWith('plan:')),
        isEmpty,
      );
      // 也不应该出现重复的 id。
      final Set<String> ids = plans.map((NotificationPlan p) => p.id).toSet();
      expect(ids.length, plans.length);
    });

    test('feed 计划停用后不再生成通知', () async {
      await seedPet('pet-1');
      await seedFeeding('pet-1', mealsPerDay: 2, active: false);

      final ReminderSync sync = ReminderSync(
        db: db,
        service: RecordingNotificationService(),
      );
      expect(await sync.collect(now: now), isEmpty);
    });
  });
}
