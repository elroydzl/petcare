import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/notifications/data/notification_service.dart';
import 'package:petcare/features/notifications/data/notification_state_store.dart';
import 'package:petcare/features/notifications/data/reminder_sync.dart';
import 'package:petcare/features/notifications/domain/notification_plan.dart';

/// 卡 03FFB2FC / B 步 ⑤：通知队列排除 daily/weekly 00:00+ms 锚点行。
///
/// 判据按处方 repeatRule 字段分类（黑名单），不看 scheduledAt 时间戳，
/// 不误杀 once 定时提醒与 interval 真实时刻行；空集合 = 全保留、不短路。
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
  final DateTime now = DateTime(2026, 3, 1, 8);

  setUp(() async {
    db = AppDatabase.memory();
    final int at = now.millisecondsSinceEpoch;
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            dailyMetricsJson: '["weight","water"]',
            weightUnit: const Value<String>('kg'),
          ),
        );
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '小橘',
            species: 'cat',
            createdAt: at,
            updatedAt: at,
          ),
        );
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> seedRx(
    String id, {
    String? repeatRule,
    String? scheduleMode,
    String? doseUnit,
    int? endAt,
  }) async {
    final int at = now.millisecondsSinceEpoch;
    await db.into(db.prescriptions).insert(
          PrescriptionsCompanion.insert(
            id: id,
            petId: 'pet-1',
            drugName: '头孢',
            doseBasis: 'direct',
            timesPerDay: const Value<int>(3),
            strengthValue: 250,
            strengthUnit: 'mgPerTablet',
            divisible: const Value<String>('scored'),
            startAt: at,
            repeatRule: Value<String?>(repeatRule),
            scheduleMode: Value<String?>(scheduleMode),
            doseUnit: Value<String?>(doseUnit),
            endAt: Value<int?>(endAt),
            createdAt: at,
            updatedAt: at,
          ),
        );
  }

  Future<void> seedMed(String id, String rxId) async {
    final int at = now.millisecondsSinceEpoch;
    await db.into(db.medications).insert(
          MedicationsCompanion.insert(
            id: id,
            petId: 'pet-1',
            name: '头孢',
            prescriptionId: Value<String>(rxId),
            createdAt: at,
            updatedAt: at,
          ),
        );
  }

  Future<String> seedDose(String medId, DateTime scheduledAt) async {
    final int at = now.millisecondsSinceEpoch;
    final String id = 'dose-$medId-${scheduledAt.millisecondsSinceEpoch}';
    await db.into(db.medicationDoses).insert(
          MedicationDosesCompanion.insert(
            id: id,
            medicationId: medId,
            petId: 'pet-1',
            scheduledAt: scheduledAt.millisecondsSinceEpoch,
            createdAt: at,
            updatedAt: at,
          ),
        );
    return id;
  }

  Future<Set<String>> doseIds() async {
    final ReminderSync sync = ReminderSync(
      db: db,
      service: RecordingNotificationService(),
      stateStore: NotificationStateStore(db),
    );
    final List<NotificationPlan> plans = await sync.collect(now: now);
    return <String>{
      for (final NotificationPlan p in plans)
        if (p.payloadType == NotificationPayloadType.medicationDose) p.payloadId,
    };
  }

  group('通知排除：按 repeatRule 字段分类，不看时间戳', () {
    test('A1 interval 真实时刻行（every:8h）→ 有 plan，黑名单不误杀', () async {
      await seedRx('rx-int',
          repeatRule: 'every:8h', scheduleMode: 'repeat', doseUnit: 'mg');
      await seedMed('med-int', 'rx-int');
      final String id =
          await seedDose('med-int', now.add(const Duration(hours: 2)));

      expect(await doseIds(), contains(id));
    });

    test('A2 daily 明天 00:00+0ms 锚点行 → 零 plan', () async {
      await seedRx('rx-daily',
          repeatRule: 'daily', scheduleMode: 'repeat', doseUnit: 'mg');
      await seedMed('med-daily', 'rx-daily');
      final String id = await seedDose('med-daily', DateTime(2026, 3, 2));

      expect(await doseIds(), isNot(contains(id)));
      expect(await doseIds(), isEmpty);
    });

    test('A3 weekly 后天 00:00+1ms 锚点行 → 零 plan', () async {
      await seedRx('rx-weekly',
          repeatRule: 'weekly:1,3,5', scheduleMode: 'repeat', doseUnit: 'mg');
      await seedMed('med-weekly', 'rx-weekly');
      final String id = await seedDose(
        'med-weekly',
        DateTime(2026, 3, 3).add(const Duration(milliseconds: 1)),
      );

      expect(await doseIds(), isNot(contains(id)));
      expect(await doseIds(), isEmpty);
    });

    test('A4 混合 once + interval + daily → 只保留 once 与 interval 两条', () async {
      await seedRx('rx-once', scheduleMode: 'once', doseUnit: 'mg');
      await seedMed('med-once', 'rx-once');
      final String onceId =
          await seedDose('med-once', now.add(const Duration(hours: 3)));

      await seedRx('rx-int',
          repeatRule: 'every:8h', scheduleMode: 'repeat', doseUnit: 'mg');
      await seedMed('med-int', 'rx-int');
      final String intId =
          await seedDose('med-int', now.add(const Duration(hours: 5)));

      await seedRx('rx-daily',
          repeatRule: 'daily', scheduleMode: 'repeat', doseUnit: 'mg');
      await seedMed('med-daily', 'rx-daily');
      final String dailyId = await seedDose('med-daily', DateTime(2026, 3, 2));

      final Set<String> got = await doseIds();
      expect(got, contains(onceId));
      expect(got, contains(intId));
      expect(got, isNot(contains(dailyId)));
      expect(got, hasLength(2));
    });

    test('A5 interval 首剂恰 00:00:00.000 → 不误删（按字段判，不按时间戳）', () async {
      await seedRx('rx-int',
          repeatRule: 'every:8h', scheduleMode: 'repeat', doseUnit: 'mg');
      await seedMed('med-int', 'rx-int');
      final String id = await seedDose('med-int', DateTime(2026, 3, 2));

      expect(await doseIds(), contains(id));
    });

    test('A6 once 定时提醒 → 有 plan（v1 白名单漏 once 的回归守卫）', () async {
      await seedRx('rx-once', scheduleMode: 'once', doseUnit: 'mg');
      await seedMed('med-once', 'rx-once');
      final String id =
          await seedDose('med-once', now.add(const Duration(hours: 4)));

      expect(await doseIds(), contains(id));
    });

    test('A7 无 daily/weekly 时 once+interval 全保留，空集合不短路', () async {
      await seedRx('rx-once', scheduleMode: 'once', doseUnit: 'mg');
      await seedMed('med-once', 'rx-once');
      final String onceId =
          await seedDose('med-once', now.add(const Duration(hours: 2)));

      await seedRx('rx-int',
          repeatRule: 'every:12h', scheduleMode: 'repeat', doseUnit: 'mg');
      await seedMed('med-int', 'rx-int');
      final String intId =
          await seedDose('med-int', now.add(const Duration(hours: 6)));

      final Set<String> got = await doseIds();
      expect(got, contains(onceId));
      expect(got, contains(intId));
      expect(got, hasLength(2));
    });

    test(
      'A8 已结束处方（endAt 已过）窗口内锚点行不排通知',
      () async {
        await seedRx(
          'rx-ended',
          repeatRule: 'daily',
          scheduleMode: 'repeat',
          doseUnit: 'mg',
          endAt: now.subtract(const Duration(days: 1)).millisecondsSinceEpoch,
        );
        await seedMed('med-ended', 'rx-ended');
        final String id = await seedDose('med-ended', DateTime(2026, 3, 2));
        // E 步已补 endAt 过滤（2026-11-19）：endAt 之后的行不再排提醒。
        expect(await doseIds(), isNot(contains(id)));
      },
    );
  });
}
