import 'dart:convert';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/notifications/data/notification_service.dart';
import 'package:petcare/features/notifications/data/notification_state_store.dart';
import 'package:petcare/features/notifications/data/reminder_sync.dart';
import 'package:petcare/features/notifications/domain/notification_plan.dart';

/// D3（2026-11-22）：**任何提醒时刻不许静默丢失**。
///
/// 老行为：`sync()` 里 `if (!outcome.delivered) continue;` —— 排不上跟没算
/// 过一样，用户只知道"这次没响"，事后查不到是时刻滑过还是通道坏了。
/// 新行为三件事：
/// 1. 过期的时刻不再交给插件（插件会抛 ArgumentError 被 catch 吞成
///    "系统通知不可用"，看起来像通道坏了）；
/// 2. 每一条排不上的都带原因写进 UiPrefs 的漏排记录（可核对，不是日志）；
/// 3. 结果对象分开数「排上 / 漏排 / 其中过期」，启动日志与验收都能对账。
class _FlakyService implements NotificationService {
  _FlakyService({this.failEvery = 0, this.expireEvery = 0});

  /// 每第 N 条调用失败（0 = 不失败）。
  final int failEvery;

  /// 每第 N 条调用返回"时刻已过"（0 = 不出现）。
  final int expireEvery;

  final List<NotificationPlan> scheduled = <NotificationPlan>[];
  int calls = 0;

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
    calls++;
    scheduled.add(plan);
    if (expireEvery > 0 && calls % expireEvery == 0) {
      return ScheduleOutcome(
        notificationId: plan.notificationId,
        delivered: false,
        mode: NotificationDeliveryMode.inAppOnly,
        expired: true,
        reason: '时刻已过',
      );
    }
    if (failEvery > 0 && calls % failEvery == 0) {
      return ScheduleOutcome(
        notificationId: plan.notificationId,
        delivered: false,
        mode: NotificationDeliveryMode.inAppOnly,
        reason: '系统通知不可用',
      );
    }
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

void main() {
  late AppDatabase db;
  final DateTime now = DateTime(2026, 3, 1, 9);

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

  int ms(DateTime at) => at.millisecondsSinceEpoch;

  Future<void> seedPet([String id = 'pet-1']) async {
    final int at = ms(DateTime(2026, 2, 1));
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: id,
            name: '小橘',
            species: 'cat',
            createdAt: at,
            updatedAt: at,
          ),
        );
  }

  Future<void> seedDose(String medicationId, DateTime scheduledAt, {String id = ''}) async {
    final int at = ms(DateTime(2026, 2, 1));
    await db.into(db.medicationDoses).insert(
          MedicationDosesCompanion.insert(
            id: id.isEmpty ? 'dose-$medicationId-${ms(scheduledAt)}' : id,
            medicationId: medicationId,
            petId: 'pet-1',
            scheduledAt: ms(scheduledAt),
            createdAt: at,
            updatedAt: at,
          ),
        );
  }

  Future<void> seedMedication(String id) async {
    final int at = ms(DateTime(2026, 2, 1));
    await db.into(db.medications).insert(
          MedicationsCompanion.insert(
            id: id,
            petId: 'pet-1',
            name: '头孢',
            createdAt: at,
            updatedAt: at,
          ),
        );
  }

  group('漏排记录', () {
    test('M1 全部排上时不写任何记录，missedCount 为 0', () async {
      await seedPet();
      await seedMedication('med-1');
      await seedDose('med-1', DateTime(2026, 3, 1, 12));

      final ReminderSync sync = ReminderSync(db: db, service: _FlakyService());
      final ReminderSyncResult result = await sync.sync(now: now);

      expect(result.scheduled, 1);
      expect(result.missedCount, 0);
      expect(result.expiredCount, 0);
      expect(await NotificationStateStore(db).loadMissed(), isEmpty);
    });

    test('M2 通道失败的条目进记录，原因保留原样', () async {
      await seedPet();
      await seedMedication('med-1');
      await seedDose('med-1', DateTime(2026, 3, 1, 12));

      final ReminderSync sync = ReminderSync(db: db, service: _FlakyService(failEvery: 1));
      final ReminderSyncResult result = await sync.sync(now: now);

      expect(result.scheduled, 0);
      expect(result.missedCount, 1);
      expect(result.expiredCount, 0);

      final List<MissedReminder> missed = await NotificationStateStore(db).loadMissed();
      expect(missed, hasLength(1));
      expect(missed.single.reason, '系统通知不可用');
      expect(missed.single.scheduledAt, DateTime(2026, 3, 1, 12));
      expect(missed.single.title, contains('小橘'));
    });

    test('M3 时刻已过单独计数，原因写「时刻已过」', () async {
      await seedPet();
      await seedMedication('med-1');
      await seedDose('med-1', DateTime(2026, 3, 1, 12));

      final ReminderSync sync = ReminderSync(db: db, service: _FlakyService(expireEvery: 1));
      final ReminderSyncResult result = await sync.sync(now: now);

      expect(result.expiredCount, 1);
      expect(result.missedCount, 1);

      final List<MissedReminder> missed = await NotificationStateStore(db).loadMissed();
      expect(missed.single.reason, '时刻已过');
      expect(result.toString(), contains('expired=1'));
    });

    test('M4 记录超过 20 条时只留最新的 20 条，且新的在最前', () async {
      await seedPet();
      final NotificationStateStore store = NotificationStateStore(db);
      for (int i = 0; i < 25; i++) {
        await store.appendMissed(<MissedReminder>[
          MissedReminder(
            id: 'dose:$i',
            title: '第 $i 条',
            scheduledAtMs: ms(DateTime(2026, 3, 1).add(Duration(minutes: i))),
            reason: '时刻已过',
          ),
        ]);
      }

      final List<MissedReminder> missed = await store.loadMissed();
      expect(missed, hasLength(NotificationStateStore.maxMissedKept));
      expect(missed.first.id, 'dose:24');
      expect(missed.last.id, 'dose:5');
    });

    test('M4b 不同日期各跑一轮，记录逐轮累积（单日上限按天重置）', () async {
      await seedPet();
      await seedMedication('med-1');
      final NotificationStateStore store = NotificationStateStore(db);
      for (int day = 1; day <= 3; day++) {
        await seedDose('med-1', DateTime(2026, 3, day, 10), id: 'dose-d$day');
        final ReminderSync sync = ReminderSync(db: db, service: _FlakyService(failEvery: 1));
        final ReminderSyncResult result = await sync.sync(now: DateTime(2026, 3, day, 9));
        expect(result.missedCount, 1, reason: '第 $day 天应有一条漏排');
        expect(result.scheduled, 0);
      }

      final List<MissedReminder> missed = await store.loadMissed();
      expect(missed, hasLength(3));
      // 最新的（第 3 天）在最前。
      expect(missed.first.scheduledAt, DateTime(2026, 3, 3, 10));
    });

    test('M5 坏 JSON 当空表，之后仍能正常追加', () async {
      await seedPet();
      final NotificationStateStore store = NotificationStateStore(db);
      await db.into(db.uiPrefs).insertOnConflictUpdate(
            UiPrefsCompanion.insert(key: NotificationStateStore.missedKey, value: '{oops'),
          );

      expect(await store.loadMissed(), isEmpty);

      await store.appendMissed(<MissedReminder>[
        const MissedReminder(
          id: 'plan:1',
          title: '九点喂药',
          scheduledAtMs: 0,
          reason: '时刻已过',
        ),
      ]);
      expect((await store.loadMissed()).single.id, 'plan:1');
    });

    test('M6 记录内容可被外部核对（键名与 JSON 结构稳定）', () async {
      await seedPet();
      final NotificationStateStore store = NotificationStateStore(db);
      await store.appendMissed(<MissedReminder>[
        MissedReminder(
          id: 'dose:med-1:1',
          title: '小橘 · 该吃药了',
          scheduledAtMs: ms(DateTime(2026, 3, 1, 12)),
          reason: '时刻已过',
        ),
      ]);

      final UiPref? row = await (db.select(db.uiPrefs)
            ..where((t) => t.key.equals(NotificationStateStore.missedKey)))
          .getSingleOrNull();
      expect(row, isNotNull);
      final List<dynamic> decoded = jsonDecode(row!.value) as List<dynamic>;
      final Map<String, dynamic> first = decoded.first as Map<String, dynamic>;
      expect(first.keys.toSet(), <String>{'id', 'title', 'scheduledAtMs', 'reason'});
    });

    test('M7 clearMissed 清空', () async {
      await seedPet();
      final NotificationStateStore store = NotificationStateStore(db);
      await store.appendMissed(<MissedReminder>[
        const MissedReminder(id: 'x', title: 't', scheduledAtMs: 0, reason: 'r'),
      ]);
      await store.clearMissed();
      expect(await store.loadMissed(), isEmpty);
    });
  });
}
