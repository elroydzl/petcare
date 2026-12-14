import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/feeding/presentation/feeding_page.dart';

import '_helpers.dart';

/// 喂食流程：无粮 → 添一款粮 → 出克数区间 → 切千卡 → 编辑改热量 → 删除要二次确认。
///
/// 盯三件事：
/// 1. 默认必须是「克」——用户两轮抱怨过默认千卡。
/// 2. 没有热量密度时不能硬算克数，只能给千卡并说明原因。
/// 3. 改名/改热量后换算跟着变；删除后历史喂食记录不能消失。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<AppDatabase> freshDb(WidgetTester tester) async {
    final AppDatabase db = AppDatabase.memory();
    addTearDown(db.close);
    await seedCat(db, grams: 4000);
    await pumpPageWith(tester, db, const FeedingPage(petId: 'pet-1'));
    return db;
  }

  /// 走一遍「添加粮」表单：名字 + 热量两个框。
  Future<void> addFood(
    WidgetTester tester, {
    required String name,
    required String kcal,
    String perGrams = '100',
    String category = 'dry',
  }) async {
    // 先滚到可见再点：喂食页在真机上比模拟器矮（1080x2220，底部还有系统导航条），
    // 「添加第一款粮」有时落在视口外，直接 tap 会点空——弹层没打开，后面 at(0)
    // 就抛 RangeError，看起来像输入框少了三个，实际是根本没弹层。
    await tester.ensureVisible(find.text('添加第一款粮'));
    await settle(tester);
    await tapAndWait(tester, find.text('添加第一款粮'));
    // 先确认弹层真的开了：不加这句时，如果上一步没点中，「at(0)」会抛
    // RangeError（Index out of range: no indices are valid: 0）——
    // 报错信息完全看不出真实原因，排查要绕一大圈。
    expect(find.byType(TextField), findsNWidgets(3), reason: '添加粮的弹层应已打开（名字/kcal/g 三个输入框）');
    await tester.enterText(find.byType(TextField).at(0), name);
    await tester.enterText(find.byType(TextField).at(1), kcal);
    await tester.enterText(find.byType(TextField).at(2), perGrams);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('feeding-food-save')));
    await settle(tester);
  }

  testWidgets('F1 先添一款粮，再出克数区间（默认克，不默认千卡）',
      (WidgetTester tester) async {
    final AppDatabase db = await freshDb(tester);

    // 没有粮 → 明确说"还没添过粮"，并且不给任何克数
    expect(find.text('还没添过粮'), findsOneWidget);
    expect(find.textContaining('还没填粮食热量'), findsWidgets);

    await addFood(tester, name: 'K36', kcal: '412');
    await settle(tester);

    // 4.0 kg 猫 RER=70×4^0.75≈197.99，绝育系数 1.2 → 237.6 kcal
    // 412 kcal/100g → 每日约 57.7 g，±10% → 51.9–63.4
    expect(find.text('每日建议（K36）'), findsOneWidget);
    expect(find.textContaining('g / 天'), findsWidgets,
        reason: '默认单位必须是克');
    expect(find.textContaining('kcal / 天'), findsNothing);
    expect(find.textContaining('分 2 餐'), findsWidgets);

    // 库里有一条 active 的粮
    final List<FoodItem> foods = await db.select(db.foodItems).get();
    expect(foods.length, 1);
    expect(foods.single.name, 'K36');
    expect(foods.single.isActive, isTrue);
  });

  testWidgets('F2 切到千卡，主数值与每餐都跟着换单位', (WidgetTester tester) async {
    await freshDb(tester);
    await addFood(tester, name: 'K36', kcal: '412');
    await settle(tester);

    await tester.tap(find.text('千卡'));
    await settle(tester);

    expect(find.textContaining('kcal / 天'), findsWidgets);
    expect(find.textContaining('g / 天'), findsNothing);

    // 切回克
    await tester.tap(find.text('克 g'));
    await settle(tester);
    expect(find.textContaining('g / 天'), findsWidgets);
  });

  testWidgets('F3 编辑改热量后，换算结果跟着变', (WidgetTester tester) async {
    final AppDatabase db = await freshDb(tester);
    await addFood(tester, name: 'K36', kcal: '412');
    await settle(tester);

    // 412 kcal/100g → 约 52–63 g。改成 300 kcal/100g 后克数应变大（同一热量要更多克）
    await tapAndWait(tester, find.text('编辑'));
    await tester.enterText(find.byType(TextField).at(1), '300');
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('feeding-food-save')));
    await settle(tester);

    final List<FoodItem> foods = await db.select(db.foodItems).get();
    expect(foods.single.kcalPer100g, closeTo(300, 0.01));

    // DER 277 kcal ÷ 3.0 kcal/g = 92.4 g，±10% → 83.2–101.6
    expect(find.textContaining('83'), findsWidgets);
    expect(find.textContaining('101'), findsWidgets);
  });

  testWidgets('F4 删除粮要二次确认，删完历史喂食记录仍在',
      (WidgetTester tester) async {
    final AppDatabase db = await freshDb(tester);
    await addFood(tester, name: 'K36', kcal: '412');
    await settle(tester);

    // 先造一条历史喂食记录，绑到这款粮上
    final List<FoodItem> before = await db.select(db.foodItems).get();
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.dailyLogs).insert(
          DailyLogsCompanion.insert(
            id: 'log-1',
            petId: 'pet-1',
            metric: 'food',
            occurredAt: now,
            valueNum: const Value<double>(30),
            foodItemId: Value<String>(before.single.id),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await settle(tester);

    // 列表行上的「删除」打开确认弹层
    await tapAndWait(tester, find.text('删除'));
    expect(find.text('删除这款粮？'), findsOneWidget);
    // 提醒文案必须点明"历史记录不会丢"
    expect(find.textContaining('不会删掉'), findsWidgets);

    // 弹层按钮里也有「删除」，用 .last 取对话框那一个
    // （Widget 树里 dialog 路由在弹层之后，.last 落在它上面）。
    await tapAndWait(tester, find.text('删除').last);
    expect(find.text('删除这款粮？'), findsNothing);


    // 粮软删，但那条喂食记录还在
    final List<FoodItem> after = await db.select(db.foodItems).get();
    expect(after.single.deletedAt, isNotNull);
    expect(after.single.isActive, isFalse);
    final List<DailyLog> logs = await db.select(db.dailyLogs).get();
    expect(logs.length, 1, reason: '历史喂食记录不该被连带删除');
    expect(logs.single.deletedAt, isNull);
  });
}
