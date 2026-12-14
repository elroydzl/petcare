import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/notifications/data/notification_service.dart';
import 'package:petcare/features/notifications/data/notification_state_store.dart';
import 'package:petcare/features/notifications/data/reminder_sync.dart';
import 'package:petcare/features/notifications/domain/notification_plan.dart';
import 'package:petcare/features/dosing/data/medication_repository.dart';
import 'package:petcare/features/reminders/data/reminder_repository.dart';
import 'package:petcare/features/timeline/data/timeline_repository.dart';
import 'package:petcare/features/timeline/domain/timeline_entry.dart';

/// 卡 03FFB2FC 验收第 15 条：**删除计划 → 剂量、通知、日历、时间轴同步消失**。
///
/// 「四处同步消失」在这一条上的真实情况必须一条一条钉住，不许含糊：
/// - **通知**：`reminder_sync` 按 `deletedAt.isNull() & enabled == true` 筛计划，
///   软删后 `collect()` 里 `plan:` 条目归零（P1）。
/// - **提醒列表 / 历史**：`load()` 按 `deletedAt.isNull()` 筛；`historyAll()`
///   按 `planLogs.deletedAt.isNull()` 筛，所以 log 必须一起软删（P1、P4）。
/// - **剂量行**：计划**不产生**剂量行（`plans` 表没有 `prescriptionId` 列，
///   `kind == 'medication'` 只是一条提醒条目）。所以删计划时剂量行**必须原样
///   保留** —— 按 kind / 标题去猜一条处方来删会误删别的疗程的给药记录（P2）。
/// - **日历 / 时间轴**：两侧本来就不含计划条目，删计划后行数必然不变（P3）。
///   剂量行与时间轴真正「跟着消失」的是第 6 条那条路径，见
///   `test/dosing/delete_prescription_test.dart`。
///
/// 与「停止这条提醒」的边界：`disable` 只写 `enabled = false`，计划行与历史
/// log 全留着（P4）。
void main() {
  late AppDatabase db;
  late ReminderRepository repo;

  setUp(() {
    db = AppDatabase.memory();
    repo = ReminderRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  final DateTime day0 = DateTime(2026, 3, 2);
  int ms(DateTime at) => at.millisecondsSinceEpoch;

  Future<void> seedPet() async {
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            dailyMetricsJson: '["weight","water"]',
          ),
        );
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '豆豆',
            species: 'cat',
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
  }

  Future<void> seedPlan(
    String id, {
    String kind = 'vaccine',
    String title = '打疫苗',
    required DateTime dueAt,
    String? repeatRule,
  }) async {
    await db.into(db.plans).insert(
          PlansCompanion.insert(
            id: id,
            petId: 'pet-1',
            kind: kind,
            title: title,
            nextDueAt: ms(dueAt),
            repeatRule: Value<String?>(repeatRule),
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
  }

  Future<void> seedPlanLog(String id, String planId, {String action = 'done'}) async {
    await db.into(db.planLogs).insert(
          PlanLogsCompanion.insert(
            id: id,
            planId: planId,
            petId: 'pet-1',
            happenedAt: ms(day0),
            action: action,
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
  }

  /// 一条挂着的处方 + 药品 + 两条剂量行（一条待给、一条已给），
  /// 用来断言「删计划不动用药记录」。
  Future<void> seedMedication() async {
    await db.into(db.prescriptions).insert(
          PrescriptionsCompanion.insert(
            id: 'rx-1',
            petId: 'pet-1',
            drugName: '阿莫西林',
            doseBasis: 'direct',
            strengthValue: 0,
            strengthUnit: 'mg_per_tablet',
            singleDoseValue: const Value<double>(0.5),
            doseUnit: const Value<String>('piece'),
            timesPerDay: const Value<int>(2),
            startAt: ms(day0),
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
    await db.into(db.medications).insert(
          MedicationsCompanion.insert(
            id: 'med-1',
            petId: 'pet-1',
            name: '阿莫西林',
            prescriptionId: const Value<String>('rx-1'),
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
    await db.into(db.medicationDoses).insert(
          MedicationDosesCompanion.insert(
            id: 'dose-pending',
            medicationId: 'med-1',
            petId: 'pet-1',
            prescriptionId: const Value<String?>('rx-1'),
            scheduledAt: ms(day0.add(const Duration(hours: 9))),
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
    await db.into(db.medicationDoses).insert(
          MedicationDosesCompanion.insert(
            id: 'dose-given',
            medicationId: 'med-1',
            petId: 'pet-1',
            prescriptionId: const Value<String?>('rx-1'),
            scheduledAt: ms(day0.add(const Duration(hours: -12))),
            givenAt: Value<int>(ms(day0.add(const Duration(hours: -12)))),
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
  }

  Future<List<MedicationDose>> doseRows() => db.select(db.medicationDoses).get();

  test('P1 删计划 → 提醒列表、提醒历史、通知队列三处一起消失', () async {
    await seedPet();
    final DateTime due = DateTime(2026, 3, 2, 9);
    await seedPlan('plan-1', dueAt: due, title: '打疫苗');
    await seedPlanLog('log-1', 'plan-1');
    // 另一条计划：不该被波及。
    await seedPlan('plan-2', dueAt: due.add(const Duration(days: 1)), title: '驱虫');

    final DateTime now = DateTime(2026, 3, 2, 8);
    final ReminderView before = await repo.load(now: now);
    expect(before.items.map((ReminderItem i) => i.planId), contains('plan-1'));

    await repo.deletePlan('plan-1', now: now);

    // ① 提醒列表：这条不再出现。
    final ReminderView after = await repo.load(now: now);
    expect(after.items.map((ReminderItem i) => i.planId), <String>['plan-2']);
    expect(after.overdueCount, 0);

    // ② 提醒历史：日志跟着走，不会留一条「已删除的计划 · 完成」。
    final List<ReminderHistoryRow> history = await repo.historyAll();
    expect(
      history.where((ReminderHistoryRow h) => h.title == '打疫苗'),
      isEmpty,
      reason: '只软删计划、不软删 plan_logs 的话，这里会冒出「已删除的计划 · 完成」',
    );

    // ③ 通知：collect() 里不再有 plan:plan-1 的任何一条。
    final ReminderSync sync =
        ReminderSync(db: db, service: _RecordingNotificationService());
    final List<NotificationPlan> plans = await sync.collect(now: now);
    expect(
      plans.where((NotificationPlan p) => p.payloadId == 'plan-1'),
      isEmpty,
    );
    expect(
      plans.where((NotificationPlan p) => p.payloadId == 'plan-2'),
      isNotEmpty,
      reason: '别的计划的提醒必须照排',
    );

    // 物理行还在（软删），但 enabled=false 之外还写上了 deletedAt。
    final Plan row = await (db.select(db.plans)
          ..where(($PlansTable t) => t.id.equals('plan-1')))
        .getSingle();
    expect(row.deletedAt, isNotNull);
  });

  test('P2 删计划不动任何剂量行（计划不产生剂量行，按 kind 猜会误删别的疗程）',
      () async {
    await seedPet();
    await seedMedication();
    // 一条 kind=medication 的提醒条目：它只是「记得喂药」的待办，
    // 与上面那条处方的剂量行之间**没有任何外键关系**（plans 表没有 prescriptionId）。
    await seedPlan(
      'plan-med',
      kind: 'medication',
      title: '阿莫西林', // 连标题都跟药名一样，也不能据此认领剂量行
      dueAt: DateTime(2026, 3, 2, 9),
      repeatRule: 'daily',
    );

    final int before = (await doseRows()).length;
    expect(before, 2);

    await repo.deletePlan('plan-med', now: DateTime(2026, 3, 2, 8));

    final List<MedicationDose> after = await doseRows();
    expect(after.length, before, reason: '删计划不删剂量行');
    expect(
      after.every((MedicationDose d) => d.deletedAt == null),
      isTrue,
      reason: '剂量行连 deletedAt 都不该被写',
    );

    // 处方与药品也不受影响，用药页照旧显示这条在用处方。
    final MedicationView view =
        await MedicationRepository(db).load('pet-1', now: DateTime(2026, 3, 2, 8));
    expect(view.havePrescription, isTrue, reason: '用药页仍认为有在用处方');
  });

  test('P3 删计划不动日历 / 时间轴（两侧本来就不含计划条目）', () async {
    await seedPet();
    await seedMedication();
    await seedPlan('plan-1', dueAt: DateTime(2026, 3, 2, 9));

    final TimelineRepository timeline = TimelineRepository(db);
    final List<TimelineEntry> before = await timeline.loadAll('pet-1');
    final int beforeDoses = before
        .where((TimelineEntry e) => e.sourceTable == 'medication_doses')
        .length;

    await repo.deletePlan('plan-1', now: DateTime(2026, 3, 2, 8));

    final List<TimelineEntry> after = await timeline.loadAll('pet-1');
    expect(after.length, before.length, reason: '时间轴条数不变');
    expect(
      after.where((TimelineEntry e) => e.sourceTable == 'medication_doses').length,
      beforeDoses,
    );
    expect(
      after.any((TimelineEntry e) => e.sourceTable == 'plans'),
      isFalse,
      reason: '时间轴没有 plans 这个来源表，别为了「四处消失」硬塞一条',
    );
  });

  test('P4 停止这条提醒 ≠ 删除：计划与历史都留着', () async {
    await seedPet();
    await seedPlan('plan-1', dueAt: DateTime(2026, 3, 2, 9), title: '打疫苗');
    await seedPlanLog('log-1', 'plan-1');

    await repo.disable('plan-1', now: DateTime(2026, 3, 2, 8));

    final Plan row = await (db.select(db.plans)
          ..where(($PlansTable t) => t.id.equals('plan-1')))
        .getSingle();
    expect(row.enabled, isFalse);
    expect(row.deletedAt, isNull, reason: '停止不是删除');

    final List<PlanLog> logs = await (db.select(db.planLogs)
          ..where(($PlanLogsTable t) => t.planId.equals('plan-1')))
        .get();
    expect(logs.length, 1, reason: 'disable 的注释写明「保留历史 log，不删数据」');
    expect(
      (await repo.historyAll()).map((ReminderHistoryRow h) => h.title),
      contains('打疫苗'),
    );

    // 列表里看不见（enabled=false 被筛掉），但通知也不会再排。
    expect((await repo.load(now: DateTime(2026, 3, 2, 8))).items, isEmpty);
  });

  test('P5 删计划顺带清掉 `plan:` 的连击 / 降级键，不误伤别的计划', () async {
    await seedPet();
    await seedPlan('plan-1', dueAt: DateTime(2026, 3, 2, 9));
    await seedPlan('plan-2', dueAt: DateTime(2026, 3, 3, 9));
    final NotificationStateStore store = NotificationStateStore(db);
    await store.bumpIgnoreStreak('plan:plan-1');
    await store.markDegraded('plan:plan-1');
    await store.bumpIgnoreStreak('plan:plan-2');

    await repo.deletePlan('plan-1', now: DateTime(2026, 3, 2, 8));

    expect(await store.loadIgnoreStreak('plan:plan-1'), 0);
    expect(await store.isDegraded('plan:plan-1'), isFalse);
    expect(
      await store.loadIgnoreStreak('plan:plan-2'),
      1,
      reason: '键名带业务 id，删 plan-1 不许清掉 plan-2 的连击',
    );
  });

  test('P6 重复删除幂等、删不存在的计划不抛异常', () async {
    await seedPet();
    await seedPlan('plan-1', dueAt: DateTime(2026, 3, 2, 9));
    await seedPlanLog('log-1', 'plan-1');

    final DateTime at = DateTime(2026, 3, 2, 8);
    await repo.deletePlan('plan-1', now: at);
    await repo.deletePlan('plan-1', now: at);
    await repo.deletePlan('plan-none', now: at);

    final List<Plan> plans = await db.select(db.plans).get();
    expect(plans.length, 1, reason: '第二条删除不改任何东西，不新增也不报错');
    expect(plans.single.deletedAt, isNotNull);
  });
}

/// 只要一个能构造 `ReminderSync` 的假服务；`collect()` 不走 schedule。
class _RecordingNotificationService implements NotificationService {
  final List<NotificationPlan> scheduled = <NotificationPlan>[];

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
  Future<ScheduleOutcome> schedule(NotificationPlan plan) async {
    scheduled.add(plan);
    return ScheduleOutcome(
      notificationId: plan.notificationId,
      delivered: true,
      mode: NotificationDeliveryMode.exact,
    );
  }

  @override
  Future<void> cancel(int notificationId) async {}

  @override
  Future<void> cancelAll() async {}

  @override
  Future<bool> openSystemSettings() async => true;

  @override
  void setTapHandler(void Function(NotificationPlan plan) handler) {}
}
