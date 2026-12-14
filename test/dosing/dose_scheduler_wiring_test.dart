import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/dosing/data/dose_scheduler.dart';
import 'package:petcare/features/dosing/data/medication_repository.dart';
import 'package:petcare/features/notifications/data/notification_service.dart';
import 'package:petcare/features/notifications/data/notification_state_store.dart';
import 'package:petcare/features/notifications/data/reminder_reschedule.dart';
import 'package:petcare/features/notifications/data/reminder_sync.dart';
import 'package:petcare/features/notifications/domain/notification_plan.dart';

/// 卡 03FFB2FC 第 6 步：建档/改档/启动补窗与通知重排顺序。
void main() {
  late AppDatabase db;
  late MedicationRepository repo;
  late RecordingReminderSync sync;
  late DateTime day0;
  late int nowMs;

  Future<void> seedPet() async {
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '豆豆',
            species: 'cat',
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
  }

  setUp(() async {
    final DateTime now = DateTime.now();
    day0 = DateTime(now.year, now.month, now.day);
    nowMs = now.millisecondsSinceEpoch;
    db = AppDatabase.memory();
    repo = MedicationRepository(db);
    sync = RecordingReminderSync(
      db: db,
      service: RecordingNotificationService(),
      stateStore: NotificationStateStore(db),
    );
    ReminderReschedule.bind(sync);
    await seedPet();
  });

  tearDown(() async {
    await ReminderReschedule.settled();
    ReminderReschedule.bind(null);
    await db.close();
  });

  Future<Pet> pet() => db.select(db.pets).getSingle();

  Future<List<MedicationDose>> doses() =>
      (db.select(db.medicationDoses)
            ..orderBy(<OrderingTerm Function($MedicationDosesTable)>[
              ($MedicationDosesTable t) => OrderingTerm.asc(t.scheduledAt),
            ]))
          .get();

  Future<String> prescriptionIdOf(String drugName) async {
    final Prescription row = await (db.select(db.prescriptions)
          ..where(($PrescriptionsTable t) => t.drugName.equals(drugName)))
        .getSingle();
    return row.id;
  }

  Future<String> createDaily({int timesPerDay = 3}) async {
    await repo.createPrescription(
      pet: await pet(),
      drugName: '阿莫西林',
      scheduleMode: 'repeat',
      singleDoseValue: 250,
      doseUnit: 'mg',
      repeatRule: 'daily',
      startAtMs: day0.millisecondsSinceEpoch,
      timesPerDay: timesPerDay,
      strengthValue: 250,
      strengthUnit: 'mgPerTablet',
    );
    await ReminderReschedule.settled();
    return prescriptionIdOf('阿莫西林');
  }

  Future<String> createInterval({int everyHours = 8}) async {
    final int firstDoseMs = day0.millisecondsSinceEpoch;
    await repo.createPrescription(
      pet: await pet(),
      drugName: '头孢',
      scheduleMode: 'repeat',
      singleDoseValue: 250,
      doseUnit: 'mg',
      repeatRule: 'every:${everyHours}h',
      doseTimesJson: '[$firstDoseMs]',
      startAtMs: firstDoseMs,
      timesPerDay: 1,
      strengthValue: 250,
      strengthUnit: 'mgPerTablet',
    );
    await ReminderReschedule.settled();
    return prescriptionIdOf('头孢');
  }

  Future<String> seedLegacy() async {
    const String rxId = 'rx-legacy';
    await db.into(db.prescriptions).insert(
          PrescriptionsCompanion.insert(
            id: rxId,
            petId: 'pet-1',
            drugName: '旧药',
            doseBasis: 'per_kg',
            mgPerKg: const Value<double>(0.25),
            timesPerDay: const Value<int>(2),
            strengthValue: 1.25,
            strengthUnit: 'mg_per_tablet',
            divisible: const Value<String>('scored'),
            startAt: nowMs,
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
    await db.into(db.medications).insert(
          MedicationsCompanion.insert(
            id: 'med-legacy',
            petId: 'pet-1',
            name: '旧药',
            prescriptionId: const Value<String>(rxId),
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
    return rxId;
  }

  test('createPrescription daily 落 N×14 天 pending 行', () async {
    await createDaily(timesPerDay: 3);

    final List<MedicationDose> rows = await doses();
    expect(rows, hasLength(42));
    expect(rows.first.scheduledAt, day0.millisecondsSinceEpoch);
    expect(
      rows[1].scheduledAt,
      day0.add(const Duration(milliseconds: 1)).millisecondsSinceEpoch,
    );
    expect(
      rows.last.scheduledAt,
      DateTime(day0.year, day0.month, day0.day + 13)
          .add(const Duration(milliseconds: 2))
          .millisecondsSinceEpoch,
    );
    expect(rows.every((MedicationDose d) => d.givenAt == null), isTrue);
    expect(rows.every((MedicationDose d) => !d.isExtra && !d.skipped), isTrue);
  });

  test('createPrescription interval 落 7 天真实时刻 pending 行', () async {
    await createInterval(everyHours: 8);

    final List<MedicationDose> rows = await doses();
    expect(rows, hasLength(21));
    expect(rows.first.scheduledAt, day0.millisecondsSinceEpoch);
    expect(
      rows[1].scheduledAt,
      day0.add(const Duration(hours: 8)).millisecondsSinceEpoch,
    );
    expect(
      rows.last.scheduledAt,
      day0.add(const Duration(days: 6, hours: 16)).millisecondsSinceEpoch,
    );
    for (int i = 1; i < rows.length; i++) {
      expect(rows[i].scheduledAt - rows[i - 1].scheduledAt, 8 * 3600 * 1000);
    }
  });

  test('updatePrescription 重算窗口并裁剪旧 pending 行', () async {
    final String rxId = await createDaily(timesPerDay: 3);
    expect(await doses(), hasLength(42));

    await repo.updatePrescription(
      prescriptionId: rxId,
      pet: await pet(),
      drugName: '阿莫西林',
      scheduleMode: 'repeat',
      singleDoseValue: 250,
      doseUnit: 'mg',
      repeatRule: 'daily',
      startAtMs: day0.millisecondsSinceEpoch,
      timesPerDay: 1,
      strengthValue: 250,
      strengthUnit: 'mgPerTablet',
    );
    await ReminderReschedule.settled();

    final List<MedicationDose> rows = await doses();
    expect(rows, hasLength(14));
    expect(
      rows.every(
        (MedicationDose d) =>
            d.scheduledAt ==
            DateTime(d.scheduledAtDateTime.year, d.scheduledAtDateTime.month,
                    d.scheduledAtDateTime.day)
                .millisecondsSinceEpoch,
      ),
      isTrue,
    );
  });

  test('老处方（doseUnit IS NULL）不生成任何 pending 行', () async {
    await seedLegacy();
    await repo.doseScheduler.refreshAll();

    expect(await doses(), isEmpty);
  });

  test('refreshAll 覆盖全部处方', () async {
    final String rxDaily = await createDaily(timesPerDay: 2);
    final String rxInterval = await createInterval(everyHours: 12);
    expect(rxDaily, isNot(rxInterval));

    await db.delete(db.medicationDoses).go();
    await repo.doseScheduler.refreshAll();

    final List<MedicationDose> rows = await doses();
    expect(rows, hasLength(42));
    expect(
      rows.map((MedicationDose d) => d.prescriptionId).toSet(),
      <String?>{rxDaily, rxInterval},
    );
  });

  test('补窗在 ReminderReschedule.request() 之前，sync 快照已含新行', () async {
    sync.snapshotMode = SnapshotMode.doseRows;
    await repo.createPrescription(
      pet: await pet(),
      drugName: '阿莫西林',
      scheduleMode: 'repeat',
      singleDoseValue: 250,
      doseUnit: 'mg',
      repeatRule: 'daily',
      startAtMs: day0.millisecondsSinceEpoch,
      timesPerDay: 2,
      strengthValue: 250,
      strengthUnit: 'mgPerTablet',
    );
    await ReminderReschedule.settled();

    expect(sync.syncCalls, 1);
    expect(sync.snapshotDoseIds, hasLength(28));
  });

  test('启动补窗抛错时 sync.sync() 仍被调用', () async {
    final ThrowingSink sink = ThrowingSink();
    final DoseScheduler throwingScheduler = DoseScheduler(
      sink: sink,
      snapshots: () async => <PrescriptionSnapshot>[
        PrescriptionSnapshot(
          prescriptionId: 'rx-throw',
          petId: 'pet-1',
          medicationIds: const <String>['med-throw'],
          timesPerDay: 1,
          startAtMs: day0.millisecondsSinceEpoch,
          doseUnit: 'mg',
          scheduleMode: 'once',
          repeatRule: null,
        ),
      ],
      now: () => DateTime.now(),
    );

    bool caught = false;
    // 复刻 main.dart 的兜底：补窗异常只记日志，不挡住后续通知重排。
    try {
      await throwingScheduler.refreshAll();
    } catch (_) {
      caught = true;
    }
    await sync.sync();

    expect(caught, isTrue);
    expect(sink.upsertCalls, 1);
    expect(sync.syncCalls, 1);
    expect(await doses(), isEmpty);
  });
}

extension on MedicationDose {
  DateTime get scheduledAtDateTime =>
      DateTime.fromMillisecondsSinceEpoch(scheduledAt);
}

enum SnapshotMode { collectOnly, doseRows }

class RecordingReminderSync extends ReminderSync {
  RecordingReminderSync({
    required super.db,
    required super.service,
    super.stateStore,
  });

  SnapshotMode snapshotMode = SnapshotMode.collectOnly;
  int syncCalls = 0;
  List<String> snapshotDoseIds = <String>[];

  @override
  Future<ReminderSyncResult> sync({
    DateTime? now,
    bool requestPermission = false,
  }) async {
    syncCalls++;
    if (snapshotMode == SnapshotMode.doseRows) {
      final List<MedicationDose> rows =
          await db.select(db.medicationDoses).get();
      snapshotDoseIds = rows.map((MedicationDose d) => d.id).toList();
    }
    return const ReminderSyncResult(
      planned: 0,
      scheduled: 0,
      skippedByCap: 0,
    );
  }
}

class RecordingNotificationService implements NotificationService {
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
  Future<ScheduleOutcome> schedule(NotificationPlan plan) async =>
      ScheduleOutcome(
        notificationId: plan.notificationId,
        delivered: true,
        mode: NotificationDeliveryMode.exact,
      );

  @override
  Future<void> cancel(int notificationId) async {}

  @override
  Future<void> cancelAll() async {}

  @override
  Future<bool> openSystemSettings() async => true;

  @override
  void setTapHandler(void Function(NotificationPlan plan) handler) {}
}

class ThrowingSink implements PendingDoseSink {
  int upsertCalls = 0;

  @override
  Future<int> upsertPendingDoses({
    required String prescriptionId,
    required String petId,
    required List<DateTime> scheduledAts,
  }) async {
    upsertCalls++;
    throw StateError('synthetic refresh failure');
  }

  @override
  Future<int> pruneStalePendingDoses({
    required String medicationId,
    required Set<int> validScheduledAts,
    DateTime? now,
  }) async => 0;
}
