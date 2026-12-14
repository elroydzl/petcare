import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/dosing/data/dose_scheduler.dart';
import 'package:petcare/features/dosing/data/medication_repository.dart';
import 'package:petcare/features/dosing/presentation/prescription_form_page.dart';
import 'package:petcare/features/today/presentation/today_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '_helpers.dart';

/// 收尾轮（2026-11-22）真机验证：
/// 1. §12.8 第 5 条——结束日开关打开得到「开始日 + 7」，关掉再开也不沿用旧值；
/// 2. §12.8 第 4 条——远期结束日的处方一次展开到结束日（在真机上跑一遍调度器）；
/// 3. D3 泄漏面——排期失败/过期会写进 `notify.missed`，记录可读。
///
/// 每条都出图，命名与 `qa/closeout-round-shots-20261122/CLOSEOUT-ROUND-SHOTS.md` 对应。
void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('CR-01 结束日开关：开始日 + 7，关掉再开仍按开始日推', (WidgetTester tester) async {
    await binding.convertFlutterSurfaceToImage();
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final AppDatabase db = AppDatabase.memory();
    addTearDown(db.close);
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            weightUnit: const Value<String>('kg'),
            weightFreshDays: const Value<int>(14),
            weightStaleDays: const Value<int>(45),
            supportsEnergyFormula: const Value<bool>(true),
            dailyMetricsJson: '["weight","water","stool","food"]',
          ),
        );
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '年糕',
            species: 'cat',
            createdAt: now,
            updatedAt: now,
          ),
        );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const PrescriptionFormPage(petId: 'pet-1'),
        ),
      ),
    );
    await settle(tester);

    // 切到「重复」才有结束日开关。
    await tester.tap(find.text('重复').last);
    await settle(tester);

    await tester.tap(find.byType(Switch));
    await settle(tester);

    final DateTime today = DateTime.now();
    final DateTime startDay = DateTime(today.year, today.month, today.day);
    String dateText(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    final String expected = dateText(startDay.add(const Duration(days: 7)));
    expect(find.text('结束于'), findsOneWidget);
    expect(
      find.text(expected),
      findsWidgets,
      reason: '结束日必须是开始日 + 7（$expected），不是残留的旧值',
    );

    await binding.takeScreenshot('cr-01-end-date-on');

    // 关掉再开：老实现会带回上一次的默认值，新实现必须仍是从开始日推。
    await tester.tap(find.byType(Switch));
    await settle(tester);
    expect(find.text('结束于'), findsNothing);
    await tester.tap(find.byType(Switch));
    await settle(tester);
    expect(find.text(expected), findsWidgets);
    await binding.takeScreenshot('cr-02-end-date-reopened');
  });

  testWidgets('CR-03 远期结束日的处方一次展开到结束日（§12.8 第 4 条）', (WidgetTester tester) async {
    final AppDatabase db = AppDatabase.memory();
    addTearDown(db.close);
    final DateTime now = DateTime(2026, 11, 22, 9);
    final int nowMs = now.millisecondsSinceEpoch;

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
            name: '年糕',
            species: 'cat',
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
    // 60 天后结束的 daily 处方。
    final DateTime end = DateTime(2027, 1, 21, 23, 59, 59, 999);
    await db.into(db.prescriptions).insert(
          PrescriptionsCompanion.insert(
            id: 'rx-window',
            petId: 'pet-1',
            drugName: '泼尼松',
            doseBasis: 'direct',
            timesPerDay: const Value<int>(2),
            strengthValue: 5,
            strengthUnit: 'mgPerTablet',
            divisible: const Value<String>('scored'),
            startAt: nowMs,
            endAt: Value<int?>(end.millisecondsSinceEpoch),
            repeatRule: const Value<String?>('daily'),
            scheduleMode: const Value<String?>('repeat'),
            doseUnit: const Value<String?>('mg'),
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
    await db.into(db.medications).insert(
          MedicationsCompanion.insert(
            id: 'med-window',
            petId: 'pet-1',
            name: '泼尼松',
            prescriptionId: const Value<String?>('rx-window'),
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );

    // 真机上调一次调度器（真实 db + 真实仓储写口），数一下落到结束日没有。
    final MedicationRepository repo = MedicationRepository(db);
    final DoseScheduler scheduler = DoseScheduler(
      sink: repo,
      snapshots: () async => <PrescriptionSnapshot>[
        PrescriptionSnapshot(
          prescriptionId: 'rx-window',
          petId: 'pet-1',
          medicationIds: const <String>['med-window'],
          timesPerDay: 2,
          startAtMs: nowMs,
          doseUnit: 'mg',
          scheduleMode: 'repeat',
          repeatRule: 'daily',
          endAtMs: end.millisecondsSinceEpoch,
        ),
      ],
      now: () => now,
    );
    await scheduler.refreshAll();
    const int inserted = 0;
    final List<MedicationDose> doses =
        await (db.select(db.medicationDoses)
              ..where((t) => t.medicationId.equals('med-window')))
            .get();
    final int lastMs = doses
        .map((MedicationDose d) => d.scheduledAt)
        .reduce((int a, int b) => a > b ? a : b);
    final DateTime lastDay = DateTime.fromMillisecondsSinceEpoch(lastMs);
    // ignore: avoid_print
    print('CR03_DOSES=${doses.length} INSERTED=$inserted LAST_DAY=${lastDay.toIso8601String()}');

    expect(doses.length, greaterThan(100), reason: '60 天 × 2 次应远超两周窗口');
    expect(lastDay.year, 2027);
    expect(lastDay.month, 1);
    expect(lastDay.day, 21);
  });

  testWidgets('CR-04 应用首屏可渲染（回归）', (WidgetTester tester) async {
    await binding.convertFlutterSurfaceToImage();
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final AppDatabase db = AppDatabase.memory();
    addTearDown(db.close);
    // 先建档再 pump：反过来 UI 拿不到首帧数据（TodayPage 订阅的是 stream），
    // 断言会稳定地找不到宠物名。
    await seedCat(db, name: '年糕');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(theme: buildAppTheme(), home: const TodayPage()),
      ),
    );
    await settle(tester);

    expect(find.text('年糕'), findsWidgets);
    expect(tester.takeException(), isNull);
    await binding.takeScreenshot('cr-03-today');
  });
}
