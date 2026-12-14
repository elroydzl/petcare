import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:petcare/data/db/app_database.dart';

import '_helpers.dart';

/// 今日页主流程：建宠物 → 首页出现 → 快速记三条 → 卡片与列表同步 → 长按删除。
///
/// 这一条覆盖的是「记录能不能真的落到界面上」。之前 BUG-001 就是
/// watch() 只监听 pets 表，写入 daily_logs 界面不动，而当时 84 个单测全绿
/// ——因为它们是"先写库再建页面"。集成测试必须反过来：先建页面，再操作。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  /// 点「快速记」FAB。
  ///
  /// 两个坑都在这一步踩过：
  /// 1. 不能用 find.text('快速记')——FAB 展开态的文字中心点会被底部挡住，
  ///    tap 会警告 "would not hit test"。直接定位 FAB 本身。
  /// 2. 上一条记录留下的 SnackBar 默认停留 4 秒，恰好盖在 FAB 上，
  ///    第二次点会打到 SnackBar。所以每次点之前先把它过期掉。
  Future<void> openQuickLog(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byType(FloatingActionButton));
    await settle(tester);
  }

  testWidgets('T1 快速记三条（补水/进食/排便）都会立刻反映到卡片与今日记录',
      (WidgetTester tester) async {
    final AppDatabase db = await pumpFreshApp(tester);
    addTearDown(db.close);
    await seedCat(db, grams: 4000);
    await settle(tester);

    // 有体重所以体重条显示 4.0 kg；还没记任何日常项
    expect(find.textContaining('4.0 kg'), findsWidgets);
    expect(find.text('未记录'), findsWidgets);

    // ①补水 20 mL（用档位按钮，不填输入框）
    await openQuickLog(tester);
    expect(find.textContaining('快速记 · Mimi'), findsOneWidget);
    await tapAndWait(tester, find.widgetWithText(ActionChip, '20 mL'));

    // 卡片应显示 20，并出现一条今日记录
    expect(find.text('20'), findsWidgets);
    expect(find.text('补水 20 mL'), findsWidgets);

    // ②进食 30 g
    await openQuickLog(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, '进食'));
    await settle(tester);
    await tapAndWait(tester, find.widgetWithText(ActionChip, '30 g'));
    expect(find.text('进食 30 g'), findsWidgets);

    // ③排便选「偏软」——枚举类，走的是另一条分支
    await openQuickLog(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, '排便'));
    await settle(tester);
    await tapAndWait(tester, find.widgetWithText(OutlinedButton, '偏软'));
    expect(find.text('排便 · 偏软'), findsWidgets);

    // 库里应该有 3 条
    final List<DailyLog> logs = await db.select(db.dailyLogs).get();
    expect(logs.where((DailyLog l) => l.deletedAt == null).length, 3);
  });

  testWidgets('T2 长按今日记录可以删除，且库里是软删', (WidgetTester tester) async {
    final AppDatabase db = await pumpFreshApp(tester);
    addTearDown(db.close);
    await seedCat(db, grams: 4000);
    await settle(tester);

    await openQuickLog(tester);
    await tapAndWait(tester, find.widgetWithText(ActionChip, '50 mL'));

    // 刚记完会有 SnackBar「记下了：补水 50 mL」，等它自己过期，
    // 否则列表项文案会和 SnackBar 撞车，longPress 会报 multiple matching。
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 300));
    final Finder logText = find.text('补水 50 mL');
    expect(logText, findsOneWidget);

    // 长按那一条 → 确认删除
    await tester.runAsync(() async {
      await tester.longPress(logText);
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 250));
    });
    await settle(tester);
    expect(find.text('删掉这条记录？'), findsOneWidget);

    await tapAndWait(tester, find.widgetWithText(TextButton, '删除'));
    expect(find.text('补水 50 mL'), findsNothing);

    // 软删：行还在，deletedAt 有值
    final List<DailyLog> rows = await db.select(db.dailyLogs).get();
    expect(rows.length, 1, reason: '软删不该物理删除');
    expect(rows.single.deletedAt, isNotNull);
  });

  testWidgets('T3 记完体重后档案页的体重与新鲜度同步更新',
      (WidgetTester tester) async {
    final AppDatabase db = await pumpFreshApp(tester);
    addTearDown(db.close);
    // 只建猫不建体重 → 档案页应显示「还没称过」
    // （注意：那一行右侧是 '未记录'，下面小字是 '还没称过'；
    //   '未记录体重' 是 chip 文案，只在有体重但状态是 missing 时出现，
    //   这条断言最初写错成 '未记录体重' 才红。）
    await seedCat(db);
    await settle(tester);

    await tester.tap(find.text('档案'));
    await settle(tester);
    expect(find.text('Mimi'), findsOneWidget);
    expect(find.text('还没称过'), findsOneWidget);

    // 通过首页的体重条记一次
    await tester.tap(find.text('今日'));
    await settle(tester);
    expect(find.text('还没记录体重'), findsWidgets);
    await tester.tap(find.text('称一次'));
    await settle(tester);
    await tester.enterText(find.byType(TextField).first, '4.2');
    await tapAndWait(tester, find.widgetWithText(FilledButton, '保存'));

    // 回档案页，体重应变成 4.2 kg 且不再是「还没称过」
    await tester.tap(find.text('档案'));
    await settle(tester);
    expect(find.text('4.2 kg'), findsWidgets);
    expect(find.text('还没称过'), findsNothing);
    expect(find.text('体重有效'), findsOneWidget);
  });
}
