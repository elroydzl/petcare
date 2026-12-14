import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/dosing/domain/feeding_display.dart';
import 'package:petcare/features/feeding/data/feeding_repository.dart';
import 'package:petcare/features/feeding/presentation/feeding_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 「喂食计划里不能选克」这条真机反馈的回归测试。
///
/// 症状是切换按钮点了没反应。规矩是：没有热量密度就算不出克数，
/// 不能假装能算；但界面必须给出解除限制的那一个动作，不能让用户
/// 对着一个死按钮猜。三条：
///   1) 有热量密度 → 能切克、能切千卡；
///   2) 没热量密度 → 克段不可点，且给出「填上粮食热量」入口；
///   3) 填完热量自动回到克（用户就是冲着克去的）。
void main() {
  late AppDatabase db;
  late FeedingRepository repo;

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> seedPet() async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.speciesProfiles)
        .insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            weightUnit: const Value<String>('kg'),
            weightFreshDays: const Value<int>(14),
            weightStaleDays: const Value<int>(45),
            supportsEnergyFormula: const Value<bool>(true),
            dailyMetricsJson: '["weight","water","stool","food"]',
            careTemplatesJson: const Value<String?>('[]'),
            referenceCardsJson: const Value<String?>('[]'),
            extraFieldsSchemaJson: const Value<String?>('{}'),
          ),
        );
    await db
        .into(db.pets)
        .insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: 'Mimi',
            species: 'cat',
            neutered: const Value<bool>(false),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db
        .into(db.weights)
        .insert(
          WeightsCompanion.insert(
            id: 'w-1',
            petId: 'pet-1',
            grams: 4000,
            measuredAt: now - 1000,
            createdAt: now,
            updatedAt: now,
          ),
        );
  }

  setUp(() async {
    db = AppDatabase.memory();
    repo = FeedingRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const FeedingPage(petId: 'pet-1'),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('U1 有热量密度：默认按克，能切到千卡再切回来', (WidgetTester tester) async {
    await seedPet();
    await repo.addFood(name: 'K36', category: 'dry', kcalPer100g: 412);
    await pumpPage(tester);

    expect(find.text('g / 天'), findsOneWidget);

    await tester.tap(find.text('千卡'));
    await settle(tester);
    expect(find.text('kcal / 天'), findsOneWidget);

    await tester.tap(find.text('克 g'));
    await settle(tester);
    expect(find.text('g / 天'), findsOneWidget);
  });

  testWidgets('U2 没有热量密度：克不可点，并给出「填上粮食热量」入口', (
    WidgetTester tester,
  ) async {
    await seedPet();
    // 有粮但没填热量
    await db
        .into(db.foodItems)
        .insert(
          FoodItemsCompanion.insert(
            id: 'f-1',
            name: '没写热量的粮',
            category: const Value<String>('dry'),
            kcalPer100g: const Value<double?>(null),
            createdAt: DateTime.now().millisecondsSinceEpoch,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
    await pumpPage(tester);

    // 只能按千卡
    expect(find.text('kcal / 天'), findsOneWidget);
    expect(find.text('缺热量密度，暂时只能按千卡'), findsOneWidget);

    // 关键：不许只剩一句提示，必须有能点的入口
    expect(find.text('填上粮食热量'), findsOneWidget);

    // 点「克 g」不应该有任何反应（不是假按钮，是真的禁用）
    await tester.tap(find.text('克 g'), warnIfMissed: false);
    await settle(tester);
    expect(find.text('kcal / 天'), findsOneWidget);
  });

  testWidgets('U3 填完热量后自动切回克，用户不用再点一次', (WidgetTester tester) async {
    await seedPet();
    await pumpPage(tester);

    // 空态卡在页面下方：真机上要滚一下才看得到，测试里也一样
    // （ListView 不预构建视口外的内容，ensureVisible 找不到会直接抛）。
    await tester.scrollUntilVisible(
      find.text('添加第一款粮'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(tester);
    await tester.tap(find.text('添加第一款粮'));
    await settle(tester);

    expect(find.byType(TextField), findsNWidgets(3));
    await tester.enterText(find.byType(TextField).at(0), 'K36');
    await tester.enterText(find.byType(TextField).at(1), '412');
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('feeding-food-save')));
    await settle(tester);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await settle(tester);

    // 单位偏好应该是 gram
    final FeedUnit unit = (await repo.load('pet-1')).unit;
    expect(unit, FeedUnit.gram);

    // 上面为了点「添加第一款粮」已经把页面滚到底了，主数值在页面顶部，
    // 不滚回去 ListView 根本没构建它（不是功能坏了，是没渲染）。
    await tester.scrollUntilVisible(
      find.text('g / 天'),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(tester);
    expect(find.text('g / 天'), findsOneWidget);
  });
}
