import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/reports/presentation/report_page.dart';

import '_helpers.dart';

/// 报表在真机上的数值核对。
///
/// 与 `test/reports/report_metrics_test.dart` 的分工：
/// 那边用固定的 2026-W45 手写到毫秒，验证聚合规则本身；
/// 这边在真机上灌 30 天真实跨度的数据，用**独立重算**的方式对账 ——
/// 期望值不来自 lib/ 的任何函数，而是测试自己再累加一遍。
/// 两边算出来的数字一样，才说明报表的数字可信。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // ---------- 独立重算：这几行故意不引用 lib/ 的实现 ----------

  DateTime dayStart(DateTime d) => DateTime(d.year, d.month, d.day);

  /// ISO 周：周一是第一天。
  DateTime isoMonday(DateTime d) {
    final DateTime s = dayStart(d);
    return s.subtract(Duration(days: s.weekday - 1));
  }

  double sumWaterOnDay(List<DailyLog> logs, DateTime day) {
    final DateTime from = dayStart(day);
    final DateTime to = from.add(const Duration(days: 1));
    double total = 0;
    for (final DailyLog l in logs) {
      if (l.metric != 'water') continue;
      final DateTime at = DateTime.fromMillisecondsSinceEpoch(l.occurredAt);
      if (at.isBefore(from) || !at.isBefore(to)) continue;
      total += l.valueNum ?? 0;
    }
    return total;
  }

  String fmt(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

  // ---------- 数据 ----------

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
          ).copyWith(
            valueNum: Value<double?>(num),
            valueEnum: Value<String?>(name),
          ),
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

  /// 30 天数据。刻意做成「单日条数不固定」：
  /// 偶数天 2 条共 100 mL，奇数天 1 条 250 mL。
  /// 这样按天平均 ≠ 按条平均，报表要是搞错了立刻露馅。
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
        today
            .subtract(Duration(days: row[0] as int))
            .add(const Duration(hours: 8)),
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

  /// 顶部的周期标题（「2026年第45周」/「2026年11月」）。
  /// 用正则捞而不是写死年份：跑这套测试的机器年份不一定还是 2026。
  String periodLabel(WidgetTester tester) {
    final RegExp pattern = RegExp(r'^\d{4}年(第\d+周|\d+月)$');
    for (final Text t in tester.widgetList<Text>(find.byType(Text))) {
      final String? d = t.data;
      if (d != null && pattern.hasMatch(d)) return d;
    }
    fail('找不到周期标题');
  }

  /// 真机上读库是真实异步，固定 pump 10 次不一定够。
  /// 这里等到目标出现为止，最多 40 帧（约 2.4 秒），超时才算失败。
  Future<void> waitFor(
    WidgetTester tester,
    Finder finder, {
    int rounds = 40,
    String? what,
  }) async {
    for (int i = 0; i < rounds; i++) {
      if (finder.evaluate().isNotEmpty) return;
      await tester.pump(const Duration(milliseconds: 60));
    }
    fail('等不到${what ?? finder.toString()}');
  }

  /// 等周期标题变成指定形态（周/月轮换会重订阅，标题变晚才生效）。
  Future<String> waitForLabel(
    WidgetTester tester,
    RegExp pattern, {
    String? what,
  }) async {
    for (int i = 0; i < 40; i++) {
      final String label = periodLabel(tester);
      if (pattern.hasMatch(label)) return label;
      await tester.pump(const Duration(milliseconds: 60));
    }
    fail('等不到${what ?? pattern.pattern}，当前是 ${periodLabel(tester)}');
  }

  /// 趋势段在六行指标下面，小屏上要先滚下去。
  Future<void> scrollToBottom(WidgetTester tester) async {
    for (int i = 0; i < 6; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -260));
      await tester.pump(const Duration(milliseconds: 80));
    }
  }

  /// ListView 是懒构建的：滚下去之后顶部的周期卡片会被回收，
  /// 里面的「上一周/上一月」按钮就不在树上了，点它必然找不到。
  /// 所以每次要摸顶部控件之前先滚回来。
  Future<void> scrollToTop(WidgetTester tester) async {
    for (int i = 0; i < 6; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, 400));
      await tester.pump(const Duration(milliseconds: 80));
    }
  }

  testWidgets('RW1 真机 30 天数据：周报日均饮水和排便次数与手算一致', (WidgetTester tester) async {
    final AppDatabase db = AppDatabase.memory();
    addTearDown(db.close);
    await seedCat(db);
    await seedThirtyDays(db);

    final List<DailyLog> logs = await db.select(db.dailyLogs).get();
    final DateTime today = dayStart(DateTime.now());
    final DateTime monday = isoMonday(today);

    // 手算：本周一到现在，逐日合计再摊到有记录的天数。
    double total = 0;
    int days = 0;
    int stool = 0;
    for (
      DateTime d = monday;
      !d.isAfter(today);
      d = d.add(const Duration(days: 1))
    ) {
      final double v = sumWaterOnDay(logs, d);
      if (!logs.any((DailyLog l) {
        final DateTime at = DateTime.fromMillisecondsSinceEpoch(l.occurredAt);
        return l.metric == 'water' && !at.isBefore(d) && at.isBefore(d.add(const Duration(days: 1)));
      })) {
        continue;
      }
      total += v;
      days += 1;
      final int i = today.difference(d).inDays;
      if (i % 3 == 0) stool += 1;
    }
    final String expectAvg = '日均 ${fmt(total / days)} mL';

    await pumpPageWith(tester, db, const ReportPage(petId: 'pet-1'));
    await waitFor(tester, find.text('健康报表'), what: '报表页标题');
    await waitFor(tester, find.text('用药依从率'), what: '六行指标');
    expect(find.text(expectAvg), findsOneWidget, reason: '手算 $expectAvg');
    expect(find.text('$stool 次'), findsOneWidget, reason: '手算 $stool 次');
    // 没建处方 ⇒ 分母为 0，只能说「无用药计划」。
    expect(find.text('无用药计划'), findsOneWidget);
    // 体重行本身会带「+1.0%」，那是有意义的百分比；这里防的是
    // 依从率在分母 0 时算出 NaN / Infinity 再被格式化成怪字符串。
    expect(find.textContaining('NaN'), findsNothing);
    expect(find.textContaining('Infinity'), findsNothing);

    // 单日多次没有被重复计数：条数明显多于天数，日均却不是按条平均。
    expect(find.textContaining('条记录'), findsOneWidget);
    // 食欲行必须走中文枚举：真机截图上曾经直接印「good 5 · poor 2」。
    expect(
      find.textContaining('good'),
      findsNothing,
      reason: '食欲枚举没映射成中文',
    );
    expect(find.textContaining('poor'), findsNothing);
    expect(find.textContaining('良好'), findsOneWidget);
  });

  testWidgets('RW2 真机：切月报、翻上一周期都不卡，数据随之变化', (WidgetTester tester) async {
    final AppDatabase db = AppDatabase.memory();
    addTearDown(db.close);
    await seedCat(db);
    await seedThirtyDays(db);

    await pumpPageWith(tester, db, const ReportPage(petId: 'pet-1'));
    await waitFor(tester, find.text('用药依从率'), what: '六行指标');

    final String weekLabel = periodLabel(tester);
    expect(RegExp(r'第\d+周$').hasMatch(weekLabel), isTrue, reason: weekLabel);

    // ---- 切月报 ----
    // 真机上切 kind 会先重订阅、再真实查一次库，中间那段时间界面还挂着
    // 上一份数据（周报的周期标题）。所以断言必须等，而不是 pump 十次就断。
    await tapAndWait(tester, find.text('月报'));
    final String monthLabel = await waitForLabel(
      tester,
      RegExp(r'\d+月$'),
      what: '月报周期标题',
    );
    // 趋势段在六行指标下面，小屏要先滚下去才在视口里。
    await scrollToBottom(tester);
    await waitFor(tester, find.text('趋势对比'), what: '月报趋势段');
    // 滚回来，否则顶部周期卡片已被懒构建回收，翻页按钮点不到。
    await scrollToTop(tester);

    // ---- 翻上一月 ----
    await waitFor(tester, find.byTooltip('上一月'), what: '上一月按钮');
    await tapAndWait(tester, find.byTooltip('上一月'));
    await waitFor(tester, find.byTooltip('回到本期'), what: '回到本期按钮');
    final String prevMonth = periodLabel(tester);
    expect(prevMonth, isNot(monthLabel));

    await tapAndWait(tester, find.byTooltip('回到本期'));
    final String backMonth = await waitForLabel(
      tester,
      RegExp(r'\d+月$'),
      what: '回到本月',
    );
    expect(backMonth, monthLabel);
    expect(find.byTooltip('回到本期'), findsNothing);

    // ---- 切回周报，周期标签回到进页面时那一个 ----
    await tapAndWait(tester, find.text('周报'));
    final String backWeek = await waitForLabel(
      tester,
      RegExp(r'第\d+周$'),
      what: '切回本周',
    );
    expect(backWeek, weekLabel);
    expect(find.text('趋势对比'), findsNothing, reason: '周报不该有趋势段');

    // ---- 连翻 5 周不卡：每次都能翻走，且没抛异常 ----
    String previous = weekLabel;
    for (int i = 0; i < 5; i++) {
      await tapAndWait(tester, find.byTooltip('上一周'));
      await tester.pump(const Duration(milliseconds: 400));
      final String now2 = periodLabel(tester);
      expect(now2, isNot(previous), reason: '第 ${i + 1} 次翻页没有变化');
      previous = now2;
    }
    expect(find.byTooltip('回到本期'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
