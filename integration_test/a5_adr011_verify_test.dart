import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/dosing/presentation/medication_page.dart';

import '_helpers.dart';

/// A5 / ADR-011 的真机取证：把「换算结果里没有百分比」这件事拍下来。
///
/// 为什么必须在真机跑：unit/widget 测试只能断言「当前 build 里没有那段文案」，
/// 而业主看的是**屏幕**。这里在真实设备上渲染粉剂与液体两种处方，
/// 各拍「卡片」与「展开算式」两张，屏幕上一个 `%` 都不许有。
///
/// 跑法：
/// `bash tool/f.sh drive --driver=test_driver/a5_shots_driver.dart \
///   --target=integration_test/a5_adr011_verify_test.dart -d R5CR92FRSFZ`
void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<AppDatabase> seedPet(AppDatabase db, {required double grams}) async {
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
          mode: InsertMode.insertOrReplace,
        );
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: 'Mimi',
            species: 'cat',
            createdAt: now,
            updatedAt: now,
          ),
          mode: InsertMode.insertOrReplace,
        );
    await db.into(db.weights).insert(
          WeightsCompanion.insert(
            id: 'w-1',
            petId: 'pet-1',
            grams: grams,
            measuredAt: now - const Duration(days: 2).inMilliseconds,
            createdAt: now,
            updatedAt: now,
          ),
          mode: InsertMode.insertOrReplace,
        );
    return db;
  }

  Future<void> seedRx(
    AppDatabase db, {
    required String drug,
    required String unit,
    required double strength,
    required double mgPerTime,
  }) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.prescriptions).insert(
          PrescriptionsCompanion.insert(
            id: 'rx-1',
            petId: 'pet-1',
            drugName: drug,
            doseBasis: 'per_time',
            mgPerTime: Value(mgPerTime),
            timesPerDay: const Value(2),
            strengthValue: strength,
            strengthUnit: unit,
            divisible: const Value('plain'),
            startAt: now,
            createdAt: now,
            updatedAt: now,
          ),
          mode: InsertMode.insertOrReplace,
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
          mode: InsertMode.insertOrReplace,
        );
  }

  /// 屏幕上所有可见文本都不许出现 `%` 或「误差」。
  void expectNoErrorWording(WidgetTester tester, String label) {
    final List<String> texts = tester
        .widgetList<Text>(find.byType(Text))
        .map((Text t) => t.data ?? t.textSpan?.toPlainText() ?? '')
        .where((String s) => s.isNotEmpty)
        .toList();
    expect(texts, isNotEmpty, reason: '$label：页面上应该有文字');
    for (final String s in texts) {
      expect(s.contains('%'), isFalse, reason: '$label 出现百分比：$s');
      expect(s.contains('误差'), isFalse, reason: '$label 出现「误差」：$s');
    }
    // 把扫到的文本打到 logcat，便于事后核对取证的是同一屏。
    debugPrint('A5_SCAN[$label]=${texts.join(" ¦ ")}');
  }

  testWidgets('A5-真机1 粉剂 2.3 袋：卡片与展开算式都没有百分比', (WidgetTester tester) async {
    await binding.convertFlutterSurfaceToImage();
    final AppDatabase db = AppDatabase.memory();
    addTearDown(db.close);
    await seedPet(db, grams: 12000);
    await seedRx(db, drug: '某粉剂', unit: 'mg_per_sachet', strength: 10, mgPerTime: 23);

    await pumpPageWith(tester, db, const MedicationPage(petId: 'pet-1'));
    expect(find.text('某粉剂'), findsWidgets);
    expectNoErrorWording(tester, '粉剂卡片');
    expect(find.textContaining('袋'), findsWidgets, reason: '应显示袋数执行量');
    await binding.takeScreenshot('a5-01-sachet-card');

    await tester.tap(find.text('怎么算的').first);
    await settle(tester);
    expectNoErrorWording(tester, '粉剂展开算式');
    await binding.takeScreenshot('a5-02-sachet-formula');
  });

  testWidgets('A5-真机2 液体 0.0082 mL：卡片与展开算式都没有百分比', (WidgetTester tester) async {
    await binding.convertFlutterSurfaceToImage();
    final AppDatabase db = AppDatabase.memory();
    addTearDown(db.close);
    await seedPet(db, grams: 82);
    await seedRx(db, drug: '某口服液', unit: 'mg_per_ml', strength: 5, mgPerTime: 0.041);

    await pumpPageWith(tester, db, const MedicationPage(petId: 'pet-1'));
    expect(find.text('某口服液'), findsWidgets);
    expectNoErrorWording(tester, '液体卡片');
    expect(find.textContaining('mL'), findsWidgets, reason: '应显示体积执行量');
    await binding.takeScreenshot('a5-03-liquid-card');

    await tester.tap(find.text('怎么算的').first);
    await settle(tester);
    expectNoErrorWording(tester, '液体展开算式');
    await binding.takeScreenshot('a5-04-liquid-formula');
  });
}
