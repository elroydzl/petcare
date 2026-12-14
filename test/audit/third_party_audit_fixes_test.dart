import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/notifications/data/notification_service.dart';
import 'package:petcare/features/settings/data/backup_service.dart';
import 'package:petcare/features/settings/data/settings_repository.dart';
import 'package:petcare/features/today/domain/today_cards.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/pet_icon_assets.dart';

import '../support/fake_backup_crypto.dart';

/// 2026-12-05 第三方代码审查 P0/P1 修复回归测试。
void main() {
  group('P0-1: senior_check_ins 清空与备份恢复', () {
    late AppDatabase db;
    late Directory tmpDir;
    late BackupService backup;
    late SettingsRepository settings;

    setUp(() async {
      db = AppDatabase.memory();
      tmpDir = await Directory.systemTemp.createTemp('petcare_audit_fix_');
      backup = BackupService(
        db,
        rootDir: tmpDir,
        crypto: FakeBackupCrypto(),
      );
      settings = SettingsRepository(db, backup);
    });

    tearDown(() async {
      await db.close();
      if (tmpDir.existsSync()) {
        await tmpDir.delete(recursive: true);
      }
    });

    Future<void> seedPetWithSeniorCheckIn() async {
      final int now = DateTime(2026, 12, 5, 10).millisecondsSinceEpoch;
      await db.into(db.pets).insert(
        PetsCompanion.insert(
          id: 'pet-senior-1',
          name: '老橘',
          species: 'cat',
          createdAt: now,
          updatedAt: now,
        ),
      );
      await db.into(db.seniorCheckIns).insert(
        SeniorCheckInsCompanion.insert(
          id: 'sci-1',
          petId: 'pet-senior-1',
          kind: 'joint',
          takenAt: now,
          itemKey: 'jump_height',
          level: 2,
          note: const Value<String?>('跳沙发犹豫'),
          createdAt: now,
          updatedAt: now,
        ),
      );
    }

    test('存在老年问卷记录时清空全部数据不触发外键约束崩溃', () async {
      await seedPetWithSeniorCheckIn();
      expect(await db.select(db.seniorCheckIns).get(), hasLength(1));

      await settings.clearAllData();

      expect(await db.select(db.seniorCheckIns).get(), isEmpty);
      expect(await db.select(db.pets).get(), isEmpty);
    });

    test('备份与替换恢复完整保留 senior_check_ins 记录', () async {
      await seedPetWithSeniorCheckIn();

      final File file = await backup.createBackup(kind: 'manual');
      await settings.clearAllData();
      expect(await db.select(db.seniorCheckIns).get(), isEmpty);

      await backup.restoreFrom(file);

      final List<SeniorCheckIn> restored =
          await db.select(db.seniorCheckIns).get();
      expect(restored, hasLength(1));
      expect(restored.single.id, 'sci-1');
      expect(restored.single.itemKey, 'jump_height');
      expect(restored.single.level, 2);
      expect(restored.single.note, '跳沙发犹豫');
    });
  });

  group('P0-2: 通知服务全局单例共享', () {
    test('notificationServiceProvider 指向 LocalNotificationService.shared', () {
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);

      final NotificationService resolved = container.read(
        notificationServiceProvider,
      );
      expect(identical(resolved, LocalNotificationService.shared), isTrue);
    });
  });

  group('P0-4: 首页 walk 与 humidity 指标完整映射', () {
    test('犬类 walk 卡片显示中文遛弯与累计时长，不再暴露英文与待配置', () {
      final List<TodayCard> emptyCards = buildTodayCards(
        metricKeys: const <String>['walk'],
        todayLogs: const <DayLogPoint>[],
        latestWeightGrams: null,
        weightText: '',
        weightSpark: const <double>[],
        isWeightUnitGram: false,
      );
      expect(emptyCards.single.title, '遛弯');
      expect(emptyCards.single.chip, isNull);
      expect(emptyCards.single.isMissingData, isTrue);

      final List<TodayCard> loggedCards = buildTodayCards(
        metricKeys: const <String>['walk'],
        todayLogs: <DayLogPoint>[
          DayLogPoint(
            metric: 'walk',
            occurredAt: DateTime(2026, 12, 5, 8),
            valueNum: 25,
          ),
          DayLogPoint(
            metric: 'walk',
            occurredAt: DateTime(2026, 12, 5, 18),
            valueNum: 35,
          ),
        ],
        latestWeightGrams: null,
        weightText: '',
        weightSpark: const <double>[],
        isWeightUnitGram: false,
      );
      expect(loggedCards.single.title, '遛弯');
      expect(loggedCards.single.value, '60');
      expect(loggedCards.single.unit, '分钟');
      expect(loggedCards.single.caption, '已遛 2 次');
      expect(petIconForMetric('walk'), PetIconAssets.walk);
    });

    test('爬行动物 humidity 卡片显示中文温湿度与最新读数', () {
      final List<TodayCard> cards = buildTodayCards(
        metricKeys: const <String>['humidity'],
        todayLogs: <DayLogPoint>[
          DayLogPoint(
            metric: 'humidity',
            occurredAt: DateTime(2026, 12, 5, 9),
            valueNum: 55,
          ),
          DayLogPoint(
            metric: 'humidity',
            occurredAt: DateTime(2026, 12, 5, 14),
            valueNum: 62,
          ),
        ],
        latestWeightGrams: null,
        weightText: '',
        weightSpark: const <double>[],
        isWeightUnitGram: true,
      );
      expect(cards.single.title, '温湿度');
      expect(cards.single.value, '62');
      expect(cards.single.unit, '%');
      expect(cards.single.chip, isNull);
    });
  });
}
