import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:petcare/data/db/app_database.dart';

import '_helpers.dart';

/// 冒烟：真机上能否起来、四个 Tab 能否切换、核心页面的空态是否正常。
///
/// 这是最便宜的一条：任何一次改动之后都该先看它。它红了，后面三条都不用看。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('S1 冷启动进首页：四个 Tab 都在，首页给出空态引导', (WidgetTester tester) async {
    final AppDatabase db = await pumpFreshApp(tester);
    addTearDown(db.close);

    // 底部四个 Tab 的文案来自 lib/app.dart 的 NavigationDestination。
    // 用 findsWidgets 而不是 findsOneWidget：首页标题也叫「今日」，同屏两处同名是
    // 设计如此（Tab 一处、页面标题一处），之前断言写死 one 才红。
    expect(find.text('今日'), findsWidgets);
    expect(find.text('计划'), findsWidgets);
    expect(find.text('用品'), findsWidgets);
    expect(find.text('档案'), findsWidgets);

    // 空库时首页应该给引导而不是空白
    expect(find.text('还没有宠物档案'), findsOneWidget);
    expect(find.text('快速记'), findsNothing, reason: '没有宠物时不该出现快速记入口');
  });

  testWidgets('S2 四个 Tab 逐个切换，每页都能渲染出主标题', (WidgetTester tester) async {
    final AppDatabase db = await pumpFreshApp(tester);
    addTearDown(db.close);

    await tester.tap(find.text('计划'));
    await settle(tester);
    expect(find.text('计划'), findsWidgets);

    await tester.tap(find.text('用品'));
    await settle(tester);
    expect(find.text('用品'), findsWidgets);

    await tester.tap(find.text('档案'));
    await settle(tester);
    expect(find.text('档案'), findsWidgets);

    // 切回来仍应正常（IndexedStack 保活，不能因为切走再切回就白屏）
    await tester.tap(find.text('今日'));
    await settle(tester);
    expect(find.text('还没有宠物档案'), findsOneWidget);
  });

  testWidgets('S3 建一只宠物后，首页与档案页同步出现它', (WidgetTester tester) async {
    final AppDatabase db = await pumpFreshApp(tester);
    addTearDown(db.close);

    await seedCat(db, name: 'Mimi', grams: 4000);
    await settle(tester, rounds: 14);

    // 首页切到这只宠物
    expect(find.text('Mimi'), findsWidgets);
    // 首页卡片：补水/排便/进食/体重都在（文案来自 lib/features/today/domain/today_cards.dart）
    expect(find.text('补水'), findsWidgets);
    expect(find.text('进食'), findsWidgets);
  });

  testWidgets('S4 深链进入档案详情：基础信息与四个记录入口都在', (WidgetTester tester) async {
    final AppDatabase db = await pumpFreshApp(tester);
    addTearDown(db.close);
    await seedCat(db, name: 'Mimi', grams: 4000);
    await settle(tester, rounds: 14);

    await tester.tap(find.text('档案'));
    await settle(tester);
    await tapAndWait(tester, find.text('Mimi').last);

    // 详情页的断言必须按屏幕顺序来，先上后下。
    //
    // ListView 不预构建视口外的内容，所以「先断言下面的、再滚」和「滚完还断言上面的」
    // 都会失败 —— 前者要屏幕外的 widget 存在，后者要已经滚走的 widget 还在。
    // 基础信息在首屏，先断言它。
    expect(find.text('基础信息'), findsOneWidget);

    // 再滚到记录入口区（在基础信息与健康要点下方）。
    await tester.scrollUntilVisible(
      find.text('健康时间轴'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(tester);
    expect(find.text('健康时间轴'), findsOneWidget);
    expect(find.text('疫苗与驱虫'), findsOneWidget);
    expect(find.text('用药'), findsWidgets);
    expect(find.text('喂食计划'), findsWidgets);
  });

  testWidgets('S5 无异常：走完四个 Tab 后没有触发 CrashLog 的兜底界面',
      (WidgetTester tester) async {
    final AppDatabase db = await pumpFreshApp(tester);
    addTearDown(db.close);
    await seedCat(db, name: 'Mimi', grams: 4000);
    await settle(tester, rounds: 14);

    for (final String tab in <String>['计划', '用品', '档案', '今日']) {
      await tester.tap(find.text(tab));
      await settle(tester);
    }

    // ErrorWidget.builder 的文案（lib/main.dart）。集成测试没走 main()，
    // 但 Flutter 默认的红屏也会以 "RenderFlex overflowed" 之类出现，一并排除。
    expect(find.textContaining('这块内容没能显示出来'), findsNothing);
    expect(find.textContaining('overflowed'), findsNothing);
  });
}
