import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/reports/domain/report_period.dart';
import 'package:petcare/features/reports/presentation/report_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 报表页的界面断言。
///
/// 域层已经把手算核对放在 `test/reports/report_metrics_test.dart`；
/// 这里只管一件事：空数据、无用药计划、单条体重这些边界，
/// 到了屏幕上到底显示成什么字。算对了但显示成 0 一样是 bug。

Future<void> settle(WidgetTester tester) async {
  for (int i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> seedPet(AppDatabase db) async {
  final int now = DateTime.now().millisecondsSinceEpoch;
  await db
      .into(db.speciesProfiles)
      .insert(
        SpeciesProfilesCompanion.insert(
          code: 'cat',
          displayName: '猫',
          dailyMetricsJson: '["weight","water","stool","appetite"]',
        ),
      );
  await db
      .into(db.pets)
      .insert(
        PetsCompanion.insert(
          id: 'pet-1',
          name: '乔治',
          species: 'cat',
          createdAt: now,
          updatedAt: now,
        ),
      );
}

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
          id:
              '$metric-${at.microsecondsSinceEpoch}',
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

/// 报表一屏放得下六行 + 趋势段，用高视口省掉滚动，断言更直接。
Future<void> pumpReport(WidgetTester tester, AppDatabase db) async {
  tester.view.physicalSize = const Size(1200, 5600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [dbProvider.overrideWithValue(db)],
      child: const MaterialApp(home: ReportPage(petId: 'pet-1')),
    ),
  );
  await settle(tester);
}

void main() {
  late AppDatabase db;

  setUp(() async => db = AppDatabase.memory());
  tearDown(() async => db.close());

  testWidgets('R1 完全没有记录：说「本期无记录」，不吐一排 0', (WidgetTester tester) async {
    await seedPet(db);
    await pumpReport(tester, db);

    expect(find.text('本期无记录'), findsOneWidget);
    expect(find.text('日均 0 mL'), findsNothing);
    expect(find.text('0 次'), findsNothing);
    expect(find.textContaining('NaN'), findsNothing);
  });

  testWidgets('R2 六行指标都在，且用药没有计划时不显示 0%', (WidgetTester tester) async {
    await seedPet(db);
    final DateTime now = DateTime.now();
    final DateTime nine = DateTime(now.year, now.month, now.day, 9);
    await addLog(db, 'water', nine, num: 200);
    await addLog(db, 'stool', nine, name: 'normal');
    await addLog(db, 'appetite', nine, name: 'good');
    await addWeight(db, nine, 4800);
    await pumpReport(tester, db);

    for (final String title in <String>[
      '体重',
      '饮水',
      '食欲',
      '排便',
      '用药依从率',
      '健康事件',
    ]) {
      expect(find.text(title), findsOneWidget, reason: '缺少 $title 这一行');
    }
    expect(find.text('日均 200 mL'), findsOneWidget);
    expect(find.text('1 次'), findsOneWidget);
    // 食欲枚举必须走中文，真机截图上曾经印出「good 5 · poor 2」。
    expect(find.text('良好 1'), findsOneWidget);
    expect(find.textContaining('good'), findsNothing);
    expect(find.textContaining('poor'), findsNothing);
    // 没有处方就没有分母：显示「无用药计划」，「0%」是把两件事混为一谈。
    expect(find.text('无用药计划'), findsOneWidget);
    expect(find.textContaining('0%'), findsNothing);
    expect(find.textContaining('NaN'), findsNothing);
  });

  testWidgets('R3 体重只有 1 条：写「不足以计算」', (WidgetTester tester) async {
    await seedPet(db);
    final DateTime now = DateTime.now();
    await addWeight(db, DateTime(now.year, now.month, now.day, 9), 4700);
    await pumpReport(tester, db);

    expect(find.text('不足以计算'), findsOneWidget);
    // 猫的 weightUnit 默认 kg，所以主值退回期末体重是 4.7 kg。
    expect(find.text('4.70 kg'), findsOneWidget);
  });

  testWidgets('R4 切到月报多出趋势段，且能翻回上一周期', (WidgetTester tester) async {
    await seedPet(db);
    final DateTime now = DateTime.now();
    final DateTime nine = DateTime(now.year, now.month, now.day, 9);
    await addLog(db, 'water', nine, num: 200);
    await addLog(
      db,
      'water',
      DateTime(now.year, now.month, now.day - 1, 9),
      num: 300,
    );
    await pumpReport(tester, db);

    // 周报没有趋势段。
    expect(find.text('趋势对比'), findsNothing);

    await tester.tap(find.text('月报'));
    await settle(tester);
    expect(find.text('趋势对比'), findsOneWidget);

    // 翻到上一期，「回到本期」按钮才出现。
    expect(find.byTooltip('回到本期'), findsNothing);
    await tester.tap(find.byTooltip('上一月'));
    await settle(tester);
    expect(find.byTooltip('回到本期'), findsOneWidget);

    await tester.tap(find.byTooltip('回到本期'));
    await settle(tester);
    expect(find.byTooltip('回到本期'), findsNothing);
  });

  testWidgets('R5 单日多次饮水不重复计数：界面显示按天平均后的日均', (WidgetTester tester) async {
    await seedPet(db);
    final DateTime now = DateTime.now();
    final DateTime day = DateTime(now.year, now.month, now.day);
    await addLog(db, 'water', day.add(const Duration(hours: 7)), num: 100);
    await addLog(db, 'water', day.add(const Duration(hours: 13)), num: 100);
    await addLog(db, 'water', day.add(const Duration(hours: 20)), num: 100);
    await pumpReport(tester, db);

    // 3 条共 300 mL，只有 1 天有记录 ⇒ 日均 300，不是 100，也不是 900。
    expect(find.text('日均 300 mL'), findsOneWidget);
    expect(find.text('记了 1 天 · 3 条记录'), findsOneWidget);
  });

  testWidgets('R6 周报连翻 3 期后，右箭头逐期可点回到本期', (WidgetTester tester) async {
    await seedPet(db);
    await pumpReport(tester, db);

    final DateTime now = DateTime.now();
    final ReportPeriod base = ReportPeriod.current(ReportKind.week, now: now);

    // 本期：右箭头置灰，回到本期按钮不显示。
    expect(find.text(base.label), findsOneWidget);
    expect(find.byTooltip('回到本期'), findsNothing);
    expect(nextButton(tester, '周').onPressed, isNull);

    // 左箭头 ×3：每退一期都记着这一期的标题，并断言右箭头仍可点。
    for (int step = 1; step <= 3; step++) {
      await tester.tap(find.byTooltip('上一周'));
      await settle(tester);
      expect(
        find.text(base.shifted(-step).label),
        findsOneWidget,
        reason: '左翻 $step 期后标题应是 ${base.shifted(-step).label}',
      );
      expect(
        nextButton(tester, '周').onPressed,
        isNotNull,
        reason: 'offset=-$step 时右箭头必须可点，否则这一期永远回不去',
      );
      expect(find.byTooltip('回到本期'), findsOneWidget);
    }

    // 右箭头 ×3：一期一期回到本期，最后一期变灰。
    for (int remain = 2; remain >= 0; remain--) {
      await tester.tap(find.byTooltip('下一周'));
      await settle(tester);
      expect(
        find.text(base.shifted(-remain).label),
        findsOneWidget,
        reason: '右翻回来应停在 ${base.shifted(-remain).label}',
      );
      expect(
        nextButton(tester, '周').onPressed,
        remain == 0 ? isNull : isNotNull,
        reason: 'offset=-$remain 的右箭头状态不对',
      );
    }
    expect(find.byTooltip('回到本期'), findsNothing);

    // 「回到本期」也必须回到本期并立即置灰右箭头。
    await tester.tap(find.byTooltip('上一周'));
    await settle(tester);
    await tester.tap(find.byTooltip('上一周'));
    await settle(tester);
    expect(nextButton(tester, '周').onPressed, isNotNull);
    await tester.tap(find.byTooltip('回到本期'));
    await settle(tester);
    expect(find.text(base.label), findsOneWidget);
    expect(nextButton(tester, '周').onPressed, isNull);
  });

  testWidgets('R7 月报连翻 3 期后，右箭头逐期可点回到本期', (WidgetTester tester) async {
    await seedPet(db);
    final DateTime now = DateTime.now();
    await addLog(
      db,
      'water',
      DateTime(now.year, now.month, now.day, 9),
      num: 200,
    );
    await pumpReport(tester, db);

    await tester.tap(find.text('月报'));
    await settle(tester);

    final ReportPeriod base = ReportPeriod.current(ReportKind.month, now: now);
    expect(find.text(base.label), findsOneWidget);
    expect(nextButton(tester, '月').onPressed, isNull);

    for (int step = 1; step <= 3; step++) {
      await tester.tap(find.byTooltip('上一月'));
      await settle(tester);
      expect(find.text(base.shifted(-step).label), findsOneWidget);
      expect(
        nextButton(tester, '月').onPressed,
        isNotNull,
        reason: '月报 offset=-$step 时右箭头必须可点',
      );
    }

    for (int remain = 2; remain >= 0; remain--) {
      await tester.tap(find.byTooltip('下一月'));
      await settle(tester);
      expect(find.text(base.shifted(-remain).label), findsOneWidget);
      expect(
        nextButton(tester, '月').onPressed,
        remain == 0 ? isNull : isNotNull,
        reason: '月报 offset=-$remain 的右箭头状态不对',
      );
    }
    expect(find.byTooltip('回到本期'), findsNothing);
  });

  /// uiux 走查（明显·逻辑）：域层六行指标统一是 `diff > 0 → CompareTrend.up`，
  /// 它只知道数值往哪边动，不知道哪边是好。原来把 up 画成警示橙 `T.warn`，
  /// 于是「用药依从率上升」「饮水变多」被标成危险信号，语义正好反了。
  ///
  /// 修法：方向交给 ↑/↓ 字形，颜色只做中性强调（两个方向同为 `T.info`）。
  testWidgets('R8 趋势箭头不再用警示色：「上升」不等于「变差」', (
    WidgetTester tester,
  ) async {
    await seedPet(db);
    final DateTime now = DateTime.now();
    // 本期周一 500 mL、上期周一 100 mL → 日均上升 400 mL，trend = up。
    final ReportPeriod week = ReportPeriod.current(ReportKind.week, now: now);
    await addLog(db, 'water', week.start.add(const Duration(hours: 9)), num: 500);
    await addLog(
      db,
      'water',
      week.shifted(-1).start.add(const Duration(hours: 9)),
      num: 100,
    );
    await pumpReport(tester, db);

    // 只有饮水这一行有趋势，箭头唯一。
    final Finder upArrow = find.text('↑');
    expect(upArrow, findsOneWidget, reason: '本期日均比上期高，应出现 ↑');

    final Text arrow = tester.widget<Text>(upArrow);
    expect(
      arrow.style!.color,
      isNot(T.warn),
      reason: '「饮水变多」不是危险信号，不能用警示橙',
    );
    expect(arrow.style!.color, T.info, reason: '方向只由字形表达，颜色保持中性');
  });
}

/// 取「上一/下一周（月）」那个 IconButton。tooltip 由 IconButton 内部
/// 的 Tooltip 承载，所以 Tooltip 是 IconButton 的后代，向上找 IconButton。
IconButton nextButton(WidgetTester tester, String kindLabel) {
  final Finder finder = find.ancestor(
    of: find.byTooltip('下一$kindLabel'),
    matching: find.byType(IconButton),
  );
  expect(finder, findsOneWidget, reason: '没找到「下一$kindLabel」按钮');
  return tester.widget<IconButton>(finder);
}
