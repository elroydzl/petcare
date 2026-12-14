import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/reports/presentation/report_page.dart';

import '_helpers.dart';

/// 真机截图取证：给周报/月报留下肉眼可核对的画面。
///
/// 与 `report_flow_test.dart` 的分工：那边只断言数字对不对，不出图；
/// 这边只出图，不断言业务数值（数值断言重复一遍没有意义）。
///
/// 用法：
///   bash tool/f.sh drive \
///     --driver=test_driver/integration_test.dart \
///     --target=integration_test/report_shots_test.dart \
///     -d R5CR92FRSFZ
/// 产物：qa/runs/report-shots/*.png
void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> settle(WidgetTester tester, {int rounds = 12}) async {
    for (int i = 0; i < rounds; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> shot(WidgetTester tester, String name) async {
    await settle(tester, rounds: 4);
    await binding.takeScreenshot(name);
  }

  DateTime dayStart(DateTime d) => DateTime(d.year, d.month, d.day);

  Future<void> addLog(
    AppDatabase db,
    String metric,
    DateTime at, {
    double? num,
    String? name,
  }) async {
    final int ms = at.millisecondsSinceEpoch;
    await db
        .into(db.dailyLogs)
        .insert(
          DailyLogsCompanion.insert(
            id: '$metric-${at.microsecondsSinceEpoch}',
            petId: 'pet-1',
            metric: metric,
            occurredAt: ms,
            createdAt: ms,
            updatedAt: ms,
          ).copyWith(valueNum: Value<double?>(num), valueEnum: Value<String?>(name)),
        );
  }

  Future<void> addWeight(AppDatabase db, DateTime at, double grams) async {
    final int ms = at.millisecondsSinceEpoch;
    await db
        .into(db.weights)
        .insert(
          WeightsCompanion.insert(
            id: 'w-${at.microsecondsSinceEpoch}',
            petId: 'pet-1',
            grams: grams,
            measuredAt: ms,
            createdAt: ms,
            updatedAt: ms,
          ),
        );
  }

  Future<void> addEvent(
    AppDatabase db,
    DateTime at,
    String type,
    String title,
  ) async {
    final int ms = at.millisecondsSinceEpoch;
    await db
        .into(db.healthEvents)
        .insert(
          HealthEventsCompanion.insert(
            id: 'e-${at.microsecondsSinceEpoch}',
            petId: 'pet-1',
            type: type,
            title: title,
            occurredAt: ms,
            createdAt: ms,
            updatedAt: ms,
          ),
        );
  }

  /// 30 天数据，和 `report_flow_test.dart` 的造数规则保持一致，
  /// 这样截图里的数字能被那条测试的断言对上号。
  Future<void> seedThirtyDays(AppDatabase db) async {
    final DateTime today = dayStart(DateTime.now());
    for (int i = 29; i >= 0; i--) {
      final DateTime d = today.subtract(Duration(days: i));
      if (i.isEven) {
        await addLog(db, 'water', d.add(const Duration(hours: 8)), num: 60);
        await addLog(db, 'water', d.add(const Duration(hours: 19)), num: 40);
      } else {
        await addLog(db, 'water', d.add(const Duration(hours: 9)), num: 250);
      }
      if (i % 3 == 0) {
        await addLog(
          db,
          'stool',
          d.add(const Duration(hours: 10)),
          name: i.isEven ? 'normal' : 'soft',
        );
      }
      await addLog(
        db,
        'appetite',
        d.add(const Duration(hours: 12)),
        name: i % 4 == 0 ? 'poor' : 'good',
      );
    }
    for (final List<Object> row in <List<Object>>[
      <Object>[0, 4850.0],
      <Object>[2, 4800.0],
      <Object>[9, 4700.0],
      <Object>[20, 4600.0],
    ]) {
      await addWeight(
        db,
        today.subtract(Duration(days: row[0] as int)).add(const Duration(hours: 8)),
        row[1] as double,
      );
    }
    await addEvent(
      db,
      today.subtract(const Duration(days: 3)).add(const Duration(hours: 11)),
      'visit',
      '复查',
    );
    await addEvent(
      db,
      today.subtract(const Duration(days: 12)).add(const Duration(hours: 11)),
      'vaccine',
      '狂犬',
    );
  }

  Future<void> scrollBy(WidgetTester tester, double dy, {int times = 6}) async {
    for (int i = 0; i < times; i++) {
      await tester.drag(find.byType(ListView), Offset(0, dy));
      await tester.pump(const Duration(milliseconds: 80));
    }
  }

  Future<void> waitFor(WidgetTester tester, Finder finder, {String? what}) async {
    for (int i = 0; i < 40; i++) {
      if (finder.evaluate().isNotEmpty) return;
      await tester.pump(const Duration(milliseconds: 60));
    }
    fail('等不到${what ?? finder.toString()}');
  }

  testWidgets('RS 真机截图：周报 / 月报 / 月报趋势 / 上一月', (WidgetTester tester) async {
    // Android 上 takeScreenshot 必须先把 Flutter 渲染从 SurfaceView 切到 ImageView，
    // 否则拿到的是黑图。这一步只影响测试进程，不影响产品代码。
    await binding.convertFlutterSurfaceToImage();

    final AppDatabase db = AppDatabase.memory();
    addTearDown(db.close);
    await seedCat(db);
    await seedThirtyDays(db);

    await pumpPageWith(tester, db, const ReportPage(petId: 'pet-1'));
    await waitFor(tester, find.text('用药依从率'), what: '六行指标');
    await shot(tester, '01-week');

    // ---- 月报：指标行 + 趋势段 ----
    await tapAndWait(tester, find.text('月报'));
    await waitFor(tester, find.byTooltip('上一月'), what: '月报周期卡片');
    await settle(tester, rounds: 12);
    await shot(tester, '02-month');

    await scrollBy(tester, -260);
    await waitFor(tester, find.text('趋势对比'), what: '趋势段');
    await settle(tester, rounds: 8);
    await shot(tester, '03-month-trend');

    // ---- 上一月：对比文案必须变成「上期无记录」或另一个数字 ----
    await scrollBy(tester, 400);
    await waitFor(tester, find.byTooltip('上一月'), what: '上一月按钮');
    await tapAndWait(tester, find.byTooltip('上一月'));
    await waitFor(tester, find.byTooltip('回到本期'), what: '回到本期按钮');
    await settle(tester, rounds: 12);
    await shot(tester, '04-previous-month');

    // 顶部 AppBar 的「回到本期」也要留一张：滚动到底时它仍在树上，能证明
    // 翻页后的状态是干净的（没有残留 loading）。
    await waitFor(tester, find.text('用药依从率'), what: '翻页后指标行');
  });
}
