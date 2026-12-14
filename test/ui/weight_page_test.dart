import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/weights/data/weight_repository.dart';
import 'package:petcare/features/weights/presentation/weight_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 体重页是这轮补的：用户原话「体重虽然记录了但只显示在档案里」。
/// 这条链路要钉住的是**曲线什么时候才出现**——一个点连不成线，
/// 如果代码在只有一个点时也画，看起来会像"数据有问题"。
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.memory();
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> seedSpecies() async {
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            weightUnit: const Value('kg'),
            weightFreshDays: const Value(14),
            weightStaleDays: const Value(45),
            supportsEnergyFormula: const Value(true),
            dailyMetricsJson: '["weight"]',
            careTemplatesJson: const Value('[]'),
            referenceCardsJson: const Value('[]'),
            extraFieldsSchemaJson: const Value('{}'),
          ),
        );
  }

  Future<void> seedPet() async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '乔治',
            species: 'cat',
            neutered: const Value(true),
            createdAt: now,
            updatedAt: now,
          ),
        );
  }

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const WeightPage(petId: 'pet-1'),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('W1 没有记录时给引导，不给空图表', (WidgetTester tester) async {
    await seedSpecies();
    await seedPet();
    await pumpPage(tester);

    expect(find.text('还没有体重记录'), findsOneWidget);
    expect(find.text('记第一次体重'), findsOneWidget);
    expect(find.text('再记一次就有曲线了'), findsNothing);
  });

  testWidgets('W2 只有一次记录时提示再记一次，不画假曲线', (WidgetTester tester) async {
    await seedSpecies();
    await seedPet();
    await WeightRepository(db).add(petId: 'pet-1', grams: 5100);
    await pumpPage(tester);

    expect(find.text('5.10 kg'), findsWidgets);
    expect(find.text('再记一次就有曲线了'), findsOneWidget);
  });

  testWidgets('W3 两次记录后出趋势线与变化量', (WidgetTester tester) async {
    await seedSpecies();
    await seedPet();
    final WeightRepository repo = WeightRepository(db);
    await repo.add(
      petId: 'pet-1',
      grams: 5200,
      measuredAt: DateTime.now().subtract(const Duration(days: 20)),
    );
    await repo.add(petId: 'pet-1', grams: 5100);
    await pumpPage(tester);

    // 先建页面再写库这条规则在别处已经覆盖，这里只看渲染结果。
    // 2026-11-29 PDF-04：差值恰好 100 g 走到 kg 档（阈值是「小于 100 g 才用 g」），
    // 于是「−100 g」变「−0.10 kg」—— 与首页、报告同一口径。
    expect(find.textContaining('−0.10 kg'), findsOneWidget);
    expect(find.text('5.10 kg'), findsWidgets);
    expect(find.text('5.20 kg'), findsWidgets);
    expect(find.textContaining('次 · kg'), findsOneWidget);
  });

  testWidgets('W4 页面开着时新增体重，曲线自己更新', (WidgetTester tester) async {
    await seedSpecies();
    await seedPet();
    await WeightRepository(db).add(
      petId: 'pet-1',
      grams: 5200,
      measuredAt: DateTime.now().subtract(const Duration(days: 10)),
    );
    await pumpPage(tester);
    expect(find.text('再记一次就有曲线了'), findsOneWidget);

    await tester.runAsync(() async {
      await WeightRepository(db).add(petId: 'pet-1', grams: 5000);
    });
    await settle(tester);

    expect(find.text('再记一次就有曲线了'), findsNothing);
    expect(find.textContaining('次 · kg'), findsOneWidget);
  });

  testWidgets('W5 档位条是 7/15/30/全部四个 pill，默认选 7 天', (WidgetTester tester) async {
    await seedSpecies();
    await seedPet();
    await WeightRepository(db).add(petId: 'pet-1', grams: 5100);
    await pumpPage(tester);

    const List<String> labels = <String>['7 天', '15 天', '30 天', '全部'];
    for (final String label in labels) {
      expect(find.text(label), findsOneWidget, reason: '缺档位 $label');
    }
    expect(find.byType(ChoiceChip), findsNWidgets(4));
    // 90 天这一档本轮删掉了，不该再出现在界面上（历史上也没有 365）。
    expect(find.text('90 天'), findsNothing);
    expect(find.text('365 天'), findsNothing);

    for (final String label in labels) {
      final ChoiceChip chip = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, label),
      );
      expect(chip.selected, label == '7 天', reason: '$label 的选中态不对');
    }
  });

  testWidgets('W6 四个档位的折线点数与所选区间一致', (WidgetTester tester) async {
    await seedSpecies();
    await seedPet();
    final WeightRepository repo = WeightRepository(db);

    // 20 条跨 60 天，按区间分四段，每段都 ≥2 个点：
    // 0–6 天 4 条、8–14 天 4 条、16–29 天 6 条、32–58 天 6 条。
    const List<int> offsets = <int>[
      0, 2, 4, 6,
      8, 10, 12, 14,
      16, 18, 20, 22, 25, 29,
      32, 36, 40, 45, 50, 58,
    ];
    final DateTime now = DateTime.now();
    for (int i = 0; i < offsets.length; i++) {
      await repo.add(
        petId: 'pet-1',
        grams: 5100 + i * 10,
        measuredAt: now.subtract(Duration(days: offsets[i])),
      );
    }

    await pumpPage(tester);

    // 默认 7 天：0/2/4/6 四条。
    expect(find.text('4 次 · kg'), findsOneWidget);

    await tester.tap(find.text('15 天'));
    await settle(tester);
    // 15 天：0–14 天共 8 条。
    expect(find.text('8 次 · kg'), findsOneWidget);

    await tester.tap(find.text('30 天'));
    await settle(tester);
    // 30 天：0–29 天共 14 条。
    expect(find.text('14 次 · kg'), findsOneWidget);

    await tester.tap(find.text('全部'));
    await settle(tester);
    // 全部：不裁剪，20 条全上。
    expect(find.text('20 次 · kg'), findsOneWidget);

    // 切回 7 天要能回来（不是单向的）。
    await tester.tap(find.text('7 天'));
    await settle(tester);
    expect(find.text('4 次 · kg'), findsOneWidget);

    // 统计卡片的「记录」始终是全量，不跟着档位变。
    expect(find.text('20 次'), findsOneWidget);
  });
}

Future<void> settle(WidgetTester tester) async {
  for (int i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}
