import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/timeline/presentation/calendar_page.dart';
import 'package:petcare/features/today/presentation/today_page.dart';

import '_helpers.dart';

/// 主页大改（定稿 v7）的真机取证。
///
/// 走一遍：主页 → 快速记 → 全部记录 → 卡片管理 → 日历页，每条各截一张。
/// **一个 testWidgets 走完**：2026-11-25 实测多个 testWidgets 各自
/// `convertFlutterSurfaceToImage()` 会让第二例的截图永久挂住
/// （日志停在 `+0`、无 EXIT），所以这里只转一次 surface。
void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('主页改版全流程取证', (WidgetTester tester) async {
    final AppDatabase db = await pumpFreshApp(tester);
    await seedCat(db, name: '年糕', grams: 5100, weightDaysAgo: 19);
    await pumpPageWith(tester, db, const TodayPage());
    await settle(tester);

    await binding.convertFlutterSurfaceToImage();

    // ── 1 新主页 ──────────────────────────────────────────────
    expect(find.text('年糕'), findsWidgets);
    expect(find.byKey(const ValueKey<String>('hero-photo')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('hero-calendar')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('home-record-entry')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('today-card-water')), findsOneWidget);
    await binding.takeScreenshot('home-redesign-01-home');

    // ── 2 快速记 ──────────────────────────────────────────────
    await tester.tap(find.byKey(const ValueKey<String>('home-record-entry')));
    await settle(tester);
    expect(find.byKey(const ValueKey<String>('quick-log-close')), findsOneWidget);
    for (final String k in <String>['medication', 'water', 'stool', 'weight']) {
      expect(
        find.byKey(ValueKey<String>('quick-log-act-$k')),
        findsOneWidget,
        reason: '$k 的动作按钮必须在露出的前四条里',
      );
    }
    await binding.takeScreenshot('home-redesign-02-quick-log');
    await tester.tap(find.byKey(const ValueKey<String>('quick-log-close')));
    await settle(tester);

    // ── 3 全部记录 ────────────────────────────────────────────
    await tester.tap(find.byKey(const ValueKey<String>('home-all-entry')));
    await settle(tester);
    expect(find.text('全部记录'), findsOneWidget);
    // 真机屏只有 914dp 高，「护理」在下面还没建出来 —— 先滚到它。
    expect(find.text('日常'), findsWidgets);
    expect(find.text('健康'), findsWidgets);
    await tester.scrollUntilVisible(
      find.text('护理'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('护理'), findsWidgets);
    await binding.takeScreenshot('home-redesign-03-all-records');

    // ── 4 卡片管理 ────────────────────────────────────────────
    // 「调整」在 AppBar 上，永远可见；但管理区在 body 顶部，
    // 刚才滚到「护理」了，先回顶部再断言。
    await tester.tap(find.byKey(const ValueKey<String>('home-manage-toggle')));
    await settle(tester);
    await tester.drag(
      find.byType(Scrollable).first,
      const Offset(0, 3000),
    );
    await settle(tester);
    expect(find.text('主页卡片'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('manage-show-weight')),
      findsOneWidget,
    );
    await binding.takeScreenshot('home-redesign-04-manage');
    await tester.pageBack();
    await settle(tester);

    // ── 5 日历页（直接用页面，省一次导航）────────────────────
    await pumpPageWith(
      tester,
      db,
      const CalendarPage(petId: 'pet-1', petName: '年糕'),
    );
    await settle(tester);
    final DateTime today = DateTime.now();
    expect(
      find.byKey(ValueKey<String>('calendar-day-${today.day}')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(ValueKey<String>('calendar-day-${today.day == 1 ? 2 : 1}')),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('没有记录'), findsOneWidget);
    await binding.takeScreenshot('home-redesign-05-calendar');
  });
}
