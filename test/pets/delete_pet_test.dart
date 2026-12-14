import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/notifications/data/notification_service.dart';
import 'package:petcare/features/notifications/data/reminder_sync.dart';
import 'package:petcare/features/notifications/domain/notification_plan.dart';
import 'package:petcare/features/pets/data/pet_repository.dart';
import 'package:petcare/features/timeline/data/timeline_repository.dart';
import 'package:petcare/features/timeline/domain/timeline_entry.dart';
import 'package:petcare/features/today/data/today_repository.dart';


/// 卡「删除宠物档案」：**删一只宠物 = 整套记录一起消失，且是软删**。
///
/// 这一组测的是数据层，四件事钉死：
/// - **D1 级联完整**：挂 `petId` 的 14 张子表 + 按 `supplyId` 的补货记录全部写
///   `deleted_at`，`pets` 自己也软删。少一张表就会在某个页面留下孤儿数据，
///   而「孤儿数据」在界面上表现为点进去空着一半或者报错。
/// - **D2 软删不是物理删**：行还在、只是 `deleted_at` 有值。物理删会违反
///   `pets.id` 的外键约束，也会让同步端把数据再推回来。
/// - **D3 读取点真的看不到**：时间轴、首页、档案列表三条主链路各自归零，
///   而不是只改一行数据库等人去验证。
/// - **D4 提醒不幽灵**：`ReminderSync.collect()` 里不再有这只宠物的任何
///   `dose:` / `plan:` / `feed:` 条目 —— 否则系统通知队列里会留着点了没入口
///   的提醒。
///
/// 另有一条 D5 钉住「不波及别的宠物」，因为级联写错最容易犯的错就是
/// `where` 少一个条件，一次删两只。
void main() {
  late AppDatabase db;
  late PetRepository repo;

  setUp(() {
    db = AppDatabase.memory();
    repo = PetRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  final DateTime day0 = DateTime(2026, 3, 2);
  int ms(DateTime at) => at.millisecondsSinceEpoch;

  Future<void> seedSpecies() async {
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
  }

  Future<void> seedPet(String id, String name) async {
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: id,
            name: name,
            species: 'cat',
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
  }

  /// 一整套「这只宠物有什么」：每张挂 petId 的表各来一行，外加一条补货记录。
  Future<void> seedEverything(String petId) async {
    await db.into(db.weights).insert(
          WeightsCompanion.insert(
            id: 'w-$petId',
            petId: petId,
            grams: 5100,
            measuredAt: ms(day0),
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
    await db.into(db.healthEvents).insert(
          HealthEventsCompanion.insert(
            id: 'ev-$petId',
            petId: petId,
            type: 'visit',
            title: '体检',
            occurredAt: ms(day0),
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
    await db.into(db.attachments).insert(
          AttachmentsCompanion.insert(
            id: 'at-$petId',
            petId: petId,
            eventId: Value<String?>('ev-$petId'),
            path: '$petId.jpg',
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
    await db.into(db.vaccines).insert(
          VaccinesCompanion.insert(
            id: 'vac-$petId',
            petId: petId,
            name: '猫三联',
            vaccinatedAt: ms(day0),
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
    await db.into(db.dewormings).insert(
          DewormingsCompanion.insert(
            id: 'dw-$petId',
            petId: petId,
            kind: 'internal',
            drugName: '拜耳',
            usedAt: ms(day0),
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
    await db.into(db.prescriptions).insert(
          PrescriptionsCompanion.insert(
            id: 'rx-$petId',
            petId: petId,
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
            id: 'med-$petId',
            petId: petId,
            name: '阿莫西林',
            prescriptionId: Value<String?>('rx-$petId'),
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
    await db.into(db.medicationDoses).insert(
          MedicationDosesCompanion.insert(
            id: 'dose-$petId',
            medicationId: 'med-$petId',
            petId: petId,
            prescriptionId: Value<String?>('rx-$petId'),
            scheduledAt: ms(day0.add(const Duration(hours: 9))),
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
    await db.into(db.plans).insert(
          PlansCompanion.insert(
            id: 'plan-$petId',
            petId: petId,
            kind: 'vaccine',
            title: '打疫苗',
            nextDueAt: ms(day0.add(const Duration(days: 3))),
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
    await db.into(db.planLogs).insert(
          PlanLogsCompanion.insert(
            id: 'plog-$petId',
            planId: 'plan-$petId',
            petId: petId,
            happenedAt: ms(day0),
            action: 'done',
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
    await db.into(db.dailyLogs).insert(
          DailyLogsCompanion.insert(
            id: 'dl-$petId',
            petId: petId,
            metric: 'water',
            occurredAt: ms(day0),
            valueNum: const Value<double>(120),
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
    await db.into(db.supplies).insert(
          SuppliesCompanion.insert(
            id: 'sup-$petId',
            petId: petId,
            name: '猫砂',
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
    await db.into(db.supplyPurchases).insert(
          SupplyPurchasesCompanion.insert(
            id: 'buy-$petId',
            supplyId: 'sup-$petId',
            purchasedAt: ms(day0),
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
    await db.into(db.seniorCheckIns).insert(
          SeniorCheckInsCompanion.insert(
            id: 'sc-$petId',
            petId: petId,
            kind: 'joint',
            takenAt: ms(day0),
            itemKey: 'jump',
            level: 1,
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
    await db.into(db.feedingPlans).insert(
          FeedingPlansCompanion.insert(
            id: 'feed-$petId',
            petId: petId,
            calculatedAt: ms(day0),
            createdAt: ms(day0),
            updatedAt: ms(day0),
          ),
        );
  }

  test('D1 删宠物 → 挂 petId 的 14 张子表 + 补货记录 + 档案本体全部软删', () async {
    await seedSpecies();
    await seedPet('pet-1', '豆豆');
    await seedEverything('pet-1');

    await repo.deletePet('pet-1', now: day0);

    Future<void> expectGone(String label, Future<List<int?>> Function() pick) async {
      final List<int?> marks = await pick();
      expect(marks, isNotEmpty, reason: '$label 的行不见了 —— 不该被物理删');
      expect(
        marks.every((int? v) => v != null),
        isTrue,
        reason: '$label 有行没写 deleted_at',
      );
    }

    await expectGone(
      'weights',
      () async => (await db.select(db.weights).get())
          .map((Weight r) => r.deletedAt)
          .toList(),
    );
    await expectGone(
      'health_events',
      () async => (await db.select(db.healthEvents).get())
          .map((HealthEvent r) => r.deletedAt)
          .toList(),
    );
    await expectGone(
      'attachments',
      () async => (await db.select(db.attachments).get())
          .map((Attachment r) => r.deletedAt)
          .toList(),
    );
    await expectGone(
      'vaccines',
      () async => (await db.select(db.vaccines).get())
          .map((Vaccine r) => r.deletedAt)
          .toList(),
    );
    await expectGone(
      'dewormings',
      () async => (await db.select(db.dewormings).get())
          .map((Deworming r) => r.deletedAt)
          .toList(),
    );
    await expectGone(
      'prescriptions',
      () async => (await db.select(db.prescriptions).get())
          .map((Prescription r) => r.deletedAt)
          .toList(),
    );
    await expectGone(
      'medications',
      () async => (await db.select(db.medications).get())
          .map((Medication r) => r.deletedAt)
          .toList(),
    );
    await expectGone(
      'medication_doses',
      () async => (await db.select(db.medicationDoses).get())
          .map((MedicationDose r) => r.deletedAt)
          .toList(),
    );
    await expectGone(
      'plans',
      () async => (await db.select(db.plans).get())
          .map((Plan r) => r.deletedAt)
          .toList(),
    );
    await expectGone(
      'plan_logs',
      () async => (await db.select(db.planLogs).get())
          .map((PlanLog r) => r.deletedAt)
          .toList(),
    );
    await expectGone(
      'daily_logs',
      () async => (await db.select(db.dailyLogs).get())
          .map((DailyLog r) => r.deletedAt)
          .toList(),
    );
    await expectGone(
      'supplies',
      () async => (await db.select(db.supplies).get())
          .map((Supply r) => r.deletedAt)
          .toList(),
    );
    await expectGone(
      'supply_purchases',
      () async => (await db.select(db.supplyPurchases).get())
          .map((SupplyPurchase r) => r.deletedAt)
          .toList(),
    );
    await expectGone(
      'senior_check_ins',
      () async => (await db.select(db.seniorCheckIns).get())
          .map((SeniorCheckIn r) => r.deletedAt)
          .toList(),
    );
    await expectGone(
      'feeding_plans',
      () async => (await db.select(db.feedingPlans).get())
          .map((FeedingPlan r) => r.deletedAt)
          .toList(),
    );

    final Pet pet = await db.select(db.pets).getSingle();
    expect(pet.deletedAt, isNotNull, reason: '档案本体要软删');
    expect(
      pet.archived,
      isFalse,
      reason: '删除不是归档：不给「已归档的宠物」留一条能点「恢复」的记录',
    );
  });

  test('D2 用药行额外写 active=false（漏了 deleted_at 的读取点也不该当在用药）',
      () async {
    await seedSpecies();
    await seedPet('pet-1', '豆豆');
    await seedEverything('pet-1');

    await repo.deletePet('pet-1', now: day0);

    final Medication med = await db.select(db.medications).getSingle();
    expect(med.active, isFalse);
  });

  test('D3 时间轴与首页真的看不到这只宠物了', () async {
    await seedSpecies();
    await seedPet('pet-1', '豆豆');
    await seedEverything('pet-1');

    final List<TimelineEntry> before =
        await TimelineRepository(db).loadAll('pet-1');
    expect(before, isNotEmpty, reason: '删之前时间轴要有内容，否则测不到「消失」');

    await repo.deletePet('pet-1', now: day0);

    expect(await TimelineRepository(db).loadAll('pet-1'), isEmpty);

    final TodayView view = await TodayRepository(db).load();
    expect(view.pets, isEmpty);
    expect(view.activePet, isNull);
    expect(view.medGiven, 0);
    expect(view.medPlanned, 0);
  });

  test('D4 提醒不再排这只宠物的任何一条（剂量 / 计划 / 喂食）', () async {
    await seedSpecies();
    await seedPet('pet-1', '豆豆');
    await seedEverything('pet-1');

    final DateTime now = DateTime(2026, 3, 2, 8);
    final ReminderSync sync =
        ReminderSync(db: db, service: _RecordingNotificationService());
    final List<NotificationPlan> before = await sync.collect(now: now);
    expect(
      before,
      isNotEmpty,
      reason: '删之前要有提醒，否则这条测不出幽灵提醒',
    );

    await repo.deletePet('pet-1', now: day0);

    final List<NotificationPlan> after = await sync.collect(now: now);
    expect(
      after,
      isEmpty,
      reason: '软删后系统通知队列里不该再留这只宠物的提醒（点了没入口）',
    );
  });

  test('D5 不波及别的宠物：只删指定那只', () async {
    await seedSpecies();
    await seedPet('pet-1', '豆豆');
    await seedPet('pet-2', '乔治');
    await seedEverything('pet-1');
    await seedEverything('pet-2');

    await repo.deletePet('pet-1', now: day0);

    final Weight other = await (db.select(db.weights)
          ..where(($WeightsTable t) => t.petId.equals('pet-2')))
        .getSingle();
    expect(other.deletedAt, isNull);

    final Pet pet2 = await (db.select(db.pets)
          ..where(($PetsTable t) => t.id.equals('pet-2')))
        .getSingle();
    expect(pet2.deletedAt, isNull);

    final TodayView view = await TodayRepository(db).load();
    expect(view.pets.map((Pet p) => p.id), <String>['pet-2']);
    expect(view.activePet?.id, 'pet-2');
  });

  test('D6 清掉指向这只宠物的 UiPrefs（首页选中 / 老年提示 / 推送配额 / 书签）',
      () async {
    await seedSpecies();
    await seedPet('pet-1', '豆豆');
    await seedEverything('pet-1');

    Future<void> put(String key, String value) async {
      await db.into(db.uiPrefs).insertOnConflictUpdate(
            UiPrefsCompanion.insert(key: key, value: value),
          );
    }

    await put('today.active_pet', 'pet-1');
    await put('senior.tip.pet-1', '1');
    await put('notify.cap.pet-1|2026-3-2', '3');
    await put('medication.active_prescription', 'rx-pet-1');
    await put('notify.ignore.dose:dose-pet-1', '2');
    await put('notify.degraded.plan:plan-pet-1', '1');
    // 全局键：不许被顺手清掉。
    await put('feeding.unit.v2', 'gram');
    await put('backup.passphrase', 'x');

    await repo.deletePet('pet-1', now: day0);

    final Set<String> keys = <String>{
      for (final UiPref p in await db.select(db.uiPrefs).get()) p.key,
    };
    expect(keys, contains('feeding.unit.v2'));
    expect(keys, contains('backup.passphrase'));
    expect(keys, isNot(contains('today.active_pet')));
    expect(keys, isNot(contains('senior.tip.pet-1')));
    expect(keys, isNot(contains('notify.cap.pet-1|2026-3-2')));
    expect(keys, isNot(contains('medication.active_prescription')));
    expect(keys, isNot(contains('notify.ignore.dose:dose-pet-1')));
    expect(keys, isNot(contains('notify.degraded.plan:plan-pet-1')));
  });
}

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
