import 'dart:io';

import 'package:drift/drift.dart' hide isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/dosing/data/medication_repository.dart';
import 'package:petcare/features/pets/data/pet_repository.dart';
import 'package:petcare/features/pets/presentation/pet_list_page.dart';
import 'package:petcare/features/settings/data/backup_service.dart';

import '../support/fake_backup_crypto.dart';
import 'package:petcare/features/timeline/presentation/timeline_page.dart';
import 'package:petcare/features/today/data/today_repository.dart';
import 'package:petcare/features/today/presentation/today_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 回归测试：**写库之后界面必须自己更新**。
///
/// 这两个用例是为真机上实际出现的 bug 写的：
/// 1. 快速记记了补水，首页卡片纹丝不动、今日记录也不出现——原因是
///    `TodayRepository.watch()` 只 `db.select(db.pets).watch()`，
///    写 `daily_logs` 不会触发重新加载。
/// 2. 记了体重，档案页仍显示「未记录体重」——同样是 `watchCards()`
///    只监听 pets，没监听 weights。
///
/// 共同点：**已有测试全是"先写库、再建页面"，因此永远抓不到刷新问题**。
/// 这里一律改成"先建页面、再写库、再看界面"。
void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.memory();
  });

  tearDown(() async {
    await db.close();
  });

  /// 不用 pumpAndSettle：CircularProgressIndicator 是无限动画，会死等。
  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> seedPet({
    required bool withWeight,
    String metricsJson = '["weight","water","stool","food"]',
  }) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            weightUnit: const Value('kg'),
            weightFreshDays: const Value(14),
            weightStaleDays: const Value(45),
            supportsEnergyFormula: const Value(true),
            dailyMetricsJson: metricsJson,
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
    if (withWeight) {
      await db.into(db.weights).insert(
            WeightsCompanion.insert(
              id: 'w-1',
              petId: 'pet-1',
              grams: 5100,
              measuredAt: now - 3 * 24 * 3600 * 1000,
              createdAt: now,
              updatedAt: now,
            ),
          );
    }
  }

  testWidgets('R1 快速记写入后首页立即出现该条记录', (WidgetTester tester) async {
    await seedPet(withWeight: true);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(theme: buildAppTheme(), home: const TodayPage()),
      ),
    );
    await settle(tester);

    // 写入前：补水卡是「未记录」。
    expect(find.text('未记录'), findsWidgets);

    // 走和 UI 完全相同的路径写一条补水 80 mL。
    await tester.runAsync(() async {
      await TodayRepository(db).addLog(
        petId: 'pet-1',
        metric: 'water',
        valueNum: 80,
      );
    });
    await settle(tester);

    // 卡片数值 + 今日记录里的文案都必须出现，否则说明流没刷新。
    expect(find.text('80'), findsWidgets);
    expect(find.textContaining('补水 80 mL'), findsOneWidget);
  });

  testWidgets('R2 记体重后档案卡片不再是「未记录体重」', (WidgetTester tester) async {
    await seedPet(withWeight: false);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(theme: buildAppTheme(), home: const PetListPage()),
      ),
    );
    await settle(tester);

    expect(find.text('还没称过'), findsOneWidget);

    await tester.runAsync(() async {
      await PetRepository(db).addWeight(petId: 'pet-1', grams: 5100);
    });
    await settle(tester);

    expect(find.text('5.10 kg'), findsOneWidget);
    expect(find.text('还没称过'), findsNothing);
    // 刚称的体重应当是「体重有效」，不能判成过期。
    expect(find.text('体重有效'), findsOneWidget);
  });

  /// PC-019：首页用药卡「今日已给 x/y 次」读的是 medication_doses /
  /// medications / prescriptions 三张表，watch() 漏掉它们时给完药卡片不动。
  testWidgets('R3 记一次给药后首页用药卡从 0/2 变 1/2', (WidgetTester tester) async {
    await seedPet(
      withWeight: true,
      metricsJson: '["weight","medication"]',
    );
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.prescriptions).insert(
          PrescriptionsCompanion.insert(
            id: 'rx-1',
            petId: 'pet-1',
            drugName: '阿莫西林',
            doseBasis: 'per_time',
            mgPerTime: const Value(125),
            timesPerDay: const Value(2),
            strengthValue: 250,
            strengthUnit: 'mg_per_tablet',
            startAt: now,
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.medications).insert(
          MedicationsCompanion.insert(
            id: 'm-1',
            petId: 'pet-1',
            name: '阿莫西林',
            prescriptionId: const Value('rx-1'),
            createdAt: now,
            updatedAt: now,
          ),
        );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(theme: buildAppTheme(), home: const TodayPage()),
      ),
    );
    await settle(tester);

    // 建页面时一次都没给：0/2。（卡片底部是 chip 不是 caption，
    // 所以这里断言数值与 chip，不断言「今日已给」那行文案。）
    expect(find.text('0/2'), findsOneWidget);
    // 2026-11-25 改版：点卡片本身就进记录，「去记录」胶囊已按业主要求删掉。
    // 反向断言在这里，防止以后有人顺手加回来。
    expect(find.text('去记录'), findsNothing);

    await tester.runAsync(() async {
      await MedicationRepository(db).giveDose(
        petId: 'pet-1',
        medicationId: 'm-1',
        scheduledAt: DateTime.now(),
        plannedMg: 125,
        actualMg: 125,
        unitCount: 0.5,
      );
    });
    await settle(tester);

    // 不重建页面，卡片必须自己变成 1/2。
    expect(find.text('1/2'), findsOneWidget);
    expect(find.text('0/2'), findsNothing);
  });

  /// PC-016：时间轴 watchAll() 漏了 db.attachments，新建事件时先 insert
  /// health_events、再逐张 addAttachment，前一次刷新拿不到图片，缩略图不出现。
  testWidgets('R4 新建事件后补写附件，缩略图自己出现', (WidgetTester tester) async {
    await seedPet(withWeight: false);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const TimelinePage(petId: 'pet-1', petName: '乔治'),
        ),
      ),
    );
    await settle(tester);

    // 没有记录：空态，且没有任何缩略图。
    expect(find.text('还没有健康记录'), findsOneWidget);
    expect(find.byType(FutureBuilder<File>), findsNothing);

    final int now = DateTime.now().millisecondsSinceEpoch;
    await tester.runAsync(() async {
      await db.into(db.healthEvents).insert(
            HealthEventsCompanion.insert(
              id: 'ev-1',
              petId: 'pet-1',
              type: 'visit',
              title: '复查',
              occurredAt: now,
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db.into(db.attachments).insert(
            AttachmentsCompanion.insert(
              id: 'att-1',
              petId: 'pet-1',
              eventId: const Value('ev-1'),
              path: 'ev-1-photo.jpg',
              createdAt: now,
              updatedAt: now,
            ),
          );
    });
    await settle(tester);

    // 事件出来了，且那张图的缩略图节点在（每张图一个 FutureBuilder<File>）。
    expect(find.text('复查'), findsOneWidget);
    expect(find.byType(FutureBuilder<File>), findsOneWidget);
  });

  /// PC-018：恢复走的是 customStatement / customInsert，drift 不会通知流查询；
  /// 事务提交后必须补发一次表更新，否则页面要冷启动才更新。
  testWidgets('R5 恢复备份后首页自己刷新出新数据', (WidgetTester tester) async {
    late Directory tmp;
    late BackupService svc;
    late File backup;

    // 真实文件 IO 必须在 runAsync 里跑：testWidgets 的 FakeAsync 不会推进
    // 真实事件循环，直接 await createTemp / createBackup 会把用例挂死。
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('petcare_refresh_restore');
      svc = BackupService(db, rootDir: tmp, crypto: FakeBackupCrypto());
      await seedPet(withWeight: true);
      // 1) 现在有一条补水 80，先把它打进包里。
      await TodayRepository(db).addLog(
        petId: 'pet-1',
        metric: 'water',
        valueNum: 80,
      );
      backup = await svc.createBackup();
      // 2) 把这条日志删掉（模拟"清空/恢复前的另一份数据"），
      //    恢复之后它必须重新出现。
      await db.customStatement('DELETE FROM "daily_logs"');
    });
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    // 3) 先建页面：此刻界面上没有 80。
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(theme: buildAppTheme(), home: const TodayPage()),
      ),
    );
    await settle(tester);
    expect(find.textContaining('补水 80 mL'), findsNothing);

    // 4) 再恢复：整库重写。没有补发通知的话，这里界面会一直是空的。
    await tester.runAsync(() async {
      await svc.restoreFrom(backup);
    });
    await settle(tester);

    expect(find.textContaining('补水 80 mL'), findsOneWidget);
    expect(find.text('80'), findsWidgets);
  });
}
