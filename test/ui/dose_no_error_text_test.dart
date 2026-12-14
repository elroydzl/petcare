import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/dosing/presentation/medication_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 剂量展示的**界面层**回归（2026-11-24 业主裁决后重写）。
///
/// 历史：这文件原本守「换算结果不许出现 %／误差」（ADR-011）。
/// 现在换算模块整体删除了，要守的东西变了 —— 变成两条：
///   1. 卡片上显示的就是用户填的那个数，一个数字都不许改（0.3 片不能变 0.25 片）；
///   2. 页面上不许再出现 `%`、`误差`、取整/换算类措辞（防止旧逻辑被加回来）。
///
/// 扫的是整页 Text，不是只看某一处 —— 剂量卡有过三处渲染点的历史。
void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase.memory());
  tearDown(() => db.close());

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> mount(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const MedicationPage(petId: 'pet-1'),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> seedPet() async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            weightUnit: const Value('kg'),
            weightFreshDays: const Value(14),
            weightStaleDays: const Value(45),
            supportsEnergyFormula: const Value(true),
            dailyMetricsJson: '["weight","water","stool","food"]',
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
    await db.into(db.weights).insert(
          WeightsCompanion.insert(
            id: 'w-1',
            petId: 'pet-1',
            grams: 5100,
            measuredAt: now - const Duration(days: 2).inMilliseconds,
            createdAt: now,
            updatedAt: now,
          ),
        );
  }

  /// 处方只有用户填的量：`singleDoseValue` + `doseUnit`。
  Future<void> seedPrescription({
    required String drug,
    required double singleDose,
    required String doseUnit,
  }) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.prescriptions).insert(
          PrescriptionsCompanion.insert(
            id: 'rx-1',
            petId: 'pet-1',
            drugName: drug,
            doseBasis: 'direct',
            // 老列仍是 notNull，给占位值；页面已不再读它们。
            strengthValue: 0,
            strengthUnit: 'mg_per_tablet',
            singleDoseValue: Value(singleDose),
            doseUnit: Value(doseUnit),
            timesPerDay: const Value(2),
            startAt: now,
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.medications).insert(
          MedicationsCompanion.insert(
            id: 'med-1',
            petId: 'pet-1',
            name: drug,
            prescriptionId: const Value('rx-1'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    // 单真相源下页面只认已排期的 pending 行（生产由 DoseScheduler 预生成）。
    final DateTime dayStart = DateTime.fromMillisecondsSinceEpoch(now).copyWith(
      hour: 0,
      minute: 0,
      second: 0,
      millisecond: 0,
      microsecond: 0,
    );
    for (int i = 0; i < 2; i++) {
      await db.into(db.medicationDoses).insert(
            MedicationDosesCompanion.insert(
              id: 'dose-seed-$i',
              medicationId: 'med-1',
              petId: 'pet-1',
              scheduledAt: dayStart
                  .add(Duration(hours: 9 + i * 12))
                  .millisecondsSinceEpoch,
              createdAt: now,
              updatedAt: now,
            ),
          );
    }
  }

  /// 整页可见文本里不许有 `%`、「误差」或换算类措辞。
  void expectNoConversionWording(WidgetTester tester, {required String label}) {
    final List<String> texts = tester
        .widgetList<Text>(find.byType(Text))
        .map((Text t) => t.data ?? t.textSpan?.toPlainText() ?? '')
        .where((String s) => s.isNotEmpty)
        .toList();
    expect(texts, isNotEmpty, reason: '$label：页面上应该有文字，扫空表没有意义');
    for (final String s in texts) {
      expect(s.contains('%'), isFalse, reason: '$label：界面出现百分比 —— 「$s」');
      expect(s.contains('误差'), isFalse, reason: '$label：界面出现「误差」字样 —— 「$s」');
      expect(s.contains('取整'), isFalse, reason: '$label：界面出现「取整」字样 —— 「$s」');
      expect(s.contains('怎么算的'), isFalse,
          reason: '$label：换算算式区应随模块删除 —— 「$s」');
    }
  }

  testWidgets('D-UI1 用户填 0.3 片：原样显示，不被切成 0.25 片', (WidgetTester tester) async {
    await seedPet();
    await seedPrescription(drug: '匹莫苯丹', singleDose: 0.3, doseUnit: 'piece');
    await mount(tester);

    expect(find.text('匹莫苯丹'), findsOneWidget);
    expect(find.textContaining('0.3 片'), findsOneWidget,
        reason: '用户填多少就显示多少 —— 这正是拆掉换算要保证的');
    expect(find.textContaining('0.25'), findsNothing,
        reason: '旧实现会取整到 1/4 片档，这个值不许再出现');
    expectNoConversionWording(tester, label: '刻痕片卡片');
  });

  testWidgets('D-UI2 用户填 0.0082 mL：原样显示，不做注射器取整', (WidgetTester tester) async {
    await seedPet();
    await seedPrescription(drug: '某口服液', singleDose: 0.0082, doseUnit: 'ml');
    await mount(tester);

    expect(find.text('某口服液'), findsOneWidget);
    // 单位标签是小写 ml（DoseUnitCode.label）。
    expect(find.textContaining('0.0082 ml'), findsOneWidget);
    expect(find.textContaining('注射器'), findsNothing,
        reason: 'App 不再建议怎么量 —— 那是兽医处方的事');
    expectNoConversionWording(tester, label: '液体卡片');
  });

  testWidgets('D-UI3 用户填 1.5 袋：原样显示，不按整袋取整', (WidgetTester tester) async {
    await seedPet();
    await seedPrescription(drug: '某粉剂', singleDose: 1.5, doseUnit: 'sachet');
    await mount(tester);

    expect(find.text('某粉剂'), findsOneWidget);
    expect(find.textContaining('1.5 袋'), findsOneWidget);
    expect(find.textContaining('2 袋'), findsNothing,
        reason: '旧实现会把 1.5 袋取成 2 袋');
    expectNoConversionWording(tester, label: '粉剂卡片');
  });
}
