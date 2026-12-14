import 'package:drift/drift.dart' hide isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/feeding/presentation/feeding_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 喂食页的四条底线（对应 ADR-007）：
/// 1. 默认按克显示 —— 用户称 30 g 比算 124 kcal 容易。
/// 2. 有热量密度时可以一键切千卡，数值必须同步换成 kcal。
/// 3. 没有热量密度时不能切到克，且要说明为什么。
/// 4. 没有体重时不出任何数字，只让用户先称一次。
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.memory();
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> seed({
    bool withWeight = true,
    double? kcalPer100g,
    String species = 'cat',
  }) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: species,
            displayName: species == 'cat' ? '猫' : '鹦鹉',
            weightUnit: Value(species == 'cat' ? 'kg' : 'g'),
            weightFreshDays: Value(species == 'cat' ? 14 : 7),
            weightStaleDays: Value(species == 'cat' ? 45 : 21),
            supportsEnergyFormula: Value(species == 'cat'),
            dailyMetricsJson: '["weight"]',
          ),
        );
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: species == 'cat' ? '乔治' : '阿蓝',
            species: species,
            createdAt: now,
            updatedAt: now,
          ),
        );
    if (withWeight) {
      await db.into(db.weights).insert(
            WeightsCompanion.insert(
              id: 'w-1',
              petId: 'pet-1',
              grams: species == 'cat' ? 5100 : 82,
              measuredAt: now - 2 * 24 * 3600 * 1000,
              createdAt: now,
              updatedAt: now,
            ),
          );
    }
    if (kcalPer100g != null) {
      await db.into(db.foodItems).insert(
            FoodItemsCompanion.insert(
              id: 'f-1',
              name: '皇家成猫粮',
              category: const Value('dry'),
              kcalPer100g: Value(kcalPer100g),
              createdAt: now,
              updatedAt: now,
            ),
          );
    }
  }

  Future<void> pumpFeeding(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const FeedingPage(petId: 'pet-1'),
        ),
      ),
    );
    for (int i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  testWidgets('F1 有热量密度时默认按克显示区间', (WidgetTester tester) async {
    await seed(kcalPer100g: 412);
    await pumpFeeding(tester);

    // 5.1 kg 已绝育室内猫 → DER≈238 kcal → 412 kcal/100g ≈ 58 g ±10%
    expect(find.textContaining('g / 天'), findsOneWidget);
    expect(find.text('克 g'), findsOneWidget);
    expect(find.text('千卡'), findsOneWidget);
  });

  testWidgets('F2 切到千卡后主数值变成 kcal', (WidgetTester tester) async {
    await seed(kcalPer100g: 412);
    await pumpFeeding(tester);

    await tester.tap(find.text('千卡'));
    for (int i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    expect(find.textContaining('kcal / 天'), findsOneWidget);
  });

  testWidgets('F3 没有热量密度时提示先填热量，不给出克数', (WidgetTester tester) async {
    await seed();
    await pumpFeeding(tester);

    expect(find.text('缺热量密度，暂时只能按千卡'), findsOneWidget);
    // 只有千卡区间，没有克
    expect(find.textContaining('kcal / 天'), findsOneWidget);
    expect(find.text('g / 天'), findsNothing);
    // 光提示不够，必须给出解除限制的那一个动作
    expect(find.text('填上粮食热量'), findsOneWidget);
  });

  testWidgets('F4 没有体重时不出任何数字', (WidgetTester tester) async {
    await seed(withWeight: false, kcalPer100g: 412);
    await pumpFeeding(tester);

    expect(find.textContaining('先称一次体重'), findsOneWidget);
    expect(find.textContaining('g / 天'), findsNothing);
    expect(find.textContaining('kcal / 天'), findsNothing);
  });

  testWidgets('F5 异宠不走公式，给出说明而不是数字', (WidgetTester tester) async {
    await seed(species: 'bird', kcalPer100g: 400);
    await pumpFeeding(tester);

    expect(find.textContaining('不吃「每日 X 克」这套算法'), findsOneWidget);
    expect(find.textContaining('这款宠物不走猫狗能量公式'), findsOneWidget);
  });
}
