import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/reminders/domain/plan_kinds.dart';
import 'package:petcare/features/notifications/data/notification_service.dart';
import 'package:petcare/features/notifications/data/reminder_reschedule.dart';
import 'package:petcare/features/notifications/data/reminder_sync.dart';
import 'package:petcare/features/notifications/domain/notification_plan.dart';
import 'package:petcare/features/pets/data/pet_repository.dart';

/// 卡「删除宠物档案」的提醒部分：**删完不许留幽灵提醒**。
///
/// 用户口径（2026-11-29）：「正在用的提醒要一并取消，别留幽灵提醒」。
///
/// 「取消」在架构上不是「逐条 cancel」，而是 `ReminderSync.sync()` 的
/// 先 `cancelAll()` 再按库重建 —— 所以正确的验证方式是：把真实
/// [ReminderSync] 绑到 [ReminderReschedule] 上，删宠物后等重排落定，
/// 再看**系统调度器里最后排了什么**。只看 `collect()` 不够：`collect()`
/// 只是算出来的清单，真正留在系统队列里的是 `sync()` 灌进去的那批。
///
/// 造数时特意让这只宠物同时占三类提醒（剂量 / 计划 / 喂食），因为三条
/// 路径的过滤条件分别是 `medication_doses.deleted_at`、`plans.deleted_at`、
/// `plans.deleted_at AND kind = 'feed'` —— 卡 f6392016 之后喂食提醒也住在
/// `plans` 里，少软删 `plans` 那一行，对应那一类就会漏成幽灵。
void main() {
  late AppDatabase db;
  late RecordingNotificationService service;

  setUp(() {
    db = AppDatabase.memory();
    service = RecordingNotificationService();
    ReminderReschedule.bind(ReminderSync(db: db, service: service));
  });

  tearDown(() async {
    ReminderReschedule.bind(null);
    await ReminderReschedule.settled();
    await db.close();
  });

  final DateTime day0 = DateTime(2026, 3, 2);
  int ms(DateTime at) => at.millisecondsSinceEpoch;

  Future<void> seed() async {
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            weightUnit: const Value('kg'),
            weightFreshDays: const Value(14),
            weightStaleDays: const Value(45),
            dailyMetricsJson: '["weight","water","stool","food"]',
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

    // ① 剂量提醒：今天 9 点该给的一次药（还没给）。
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
            prescriptionId: const Value<String?>('rx-1'),
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
    await db.into(db.medicationDoses).insert(
          MedicationDosesCompanion.insert(
            id: 'dose-1',
            medicationId: 'med-1',
            petId: 'pet-1',
            prescriptionId: const Value<String?>('rx-1'),
            scheduledAt: ms(DateTime.now().add(const Duration(hours: 2))),
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );

    // ② 计划提醒：明天打疫苗。
    await db.into(db.plans).insert(
          PlansCompanion.insert(
            id: 'plan-1',
            petId: 'pet-1',
            kind: 'vaccine',
            title: '打疫苗',
            nextDueAt: ms(DateTime.now().add(const Duration(days: 3))),
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );

    // ③ 喂食提醒：kind = 'feed' 的一条计划。
    //
    // 卡 f6392016（方案 C2(b)）之后喂食提醒不再写 `feeding_plans`，
    // 而是 `plans` 里 `kind = 'feed'` 的一行 —— 和上面那条疫苗计划同一张表。
    // 这里必须按新口径造数，否则第三类提醒根本不会进队列，
    // 「删完为空」就成了恒真断言。
    await db.into(db.plans).insert(
          PlansCompanion.insert(
            id: 'feed-1',
            petId: 'pet-1',
            kind: PlanKind.feed,
            title: PlanKind.feedTitle,
            nextDueAt: ms(DateTime.now().add(const Duration(hours: 6))),
            repeatRule: const Value<String?>('daily'),
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
  }

  test('R1 删宠物后系统调度器里不再有它的任何提醒（三类全覆盖）', () async {
    await seed();

    // 先排一轮，确认三类提醒真的进过系统队列 —— 否则「删完为空」可能是
    // 因为一开始就没排上，这条测试就白写了。
    ReminderReschedule.request();
    await ReminderReschedule.settled();
    final Set<NotificationPayloadType> kinds = <NotificationPayloadType>{
      for (final NotificationPlan p in service.everScheduledPlans) p.payloadType,
    };
    expect(
      kinds,
      containsAll(<NotificationPayloadType>[
        NotificationPayloadType.medicationDose,
        NotificationPayloadType.plan,
        NotificationPayloadType.feeding,
      ]),
      reason: '三类提醒（剂量 / 计划 / 喂食）都要先真的排上，否则测不出幽灵',
    );

    await PetRepository(db).deletePet('pet-1', now: day0);
    await ReminderReschedule.settled();

    expect(
      service.lastSyncPayloadIds,
      isEmpty,
      reason: '删完重排后系统队列里必须一条都不剩 —— 留一条就是幽灵提醒',
    );
    expect(
      service.cancelAllCalls,
      greaterThanOrEqualTo(2),
      reason: '删宠物必须触发一次真实重排（sync 的 cancelAll 再重建）',
    );
  });

  test('R2 删一只不波及另一只：别的宠物的提醒照旧排', () async {
    await seed();
    // 第二只宠物 + 一条计划。
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-2',
            name: '乔治',
            species: 'cat',
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
    await db.into(db.plans).insert(
          PlansCompanion.insert(
            id: 'plan-2',
            petId: 'pet-2',
            kind: 'vaccine',
            title: '驱虫',
            nextDueAt: ms(DateTime.now().add(const Duration(days: 1))),
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );

    await PetRepository(db).deletePet('pet-1', now: day0);
    await ReminderReschedule.settled();

    expect(service.lastSyncPayloadIds, contains('plan-2'));
    expect(
      service.lastSyncPayloadIds,
      isNot(contains('plan-1')),
      reason: '被删那只的计划提醒不能留着',
    );
  });
}

/// 记录「最后一次 sync 之后系统队列里到底有什么」。
///
/// `schedule` 与 `cancelAll` 都记账：真实服务里 `cancelAll` 会清空系统队列，
/// 所以只有 `cancelAll` 之后的 `schedule` 才算数。用快照而不是累计列表，
/// 才能回答「删完之后队列里剩下什么」。
class RecordingNotificationService implements NotificationService {
  final List<NotificationPlan> current = <NotificationPlan>[];
  int cancelAllCalls = 0;

  /// 累计排过的（跨轮），用来断言「删之前真的排上过」。
  final List<NotificationPlan> everScheduledPlans = <NotificationPlan>[];


  List<String> get lastSyncPayloadIds => <String>[
        for (final NotificationPlan p in current) p.payloadId,
      ];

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
    current.add(plan);
    everScheduledPlans.add(plan);
    return ScheduleOutcome(
      notificationId: plan.notificationId,
      delivered: true,
      mode: NotificationDeliveryMode.exact,
    );
  }

  @override
  Future<void> cancel(int notificationId) async {
    current.removeWhere((NotificationPlan p) => p.notificationId == notificationId);
  }

  @override
  Future<void> cancelAll() async {
    cancelAllCalls++;
    current.clear();
  }

  @override
  Future<bool> openSystemSettings() async => true;

  @override
  void setTapHandler(void Function(NotificationPlan plan) handler) {}
}
