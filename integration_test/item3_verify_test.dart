// ignore_for_file: avoid_print
import 'dart:math' as math;

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/reminders/presentation/reminder_page.dart';
import 'package:petcare/features/reports/data/report_repository.dart';
import 'package:petcare/features/reports/domain/report_metrics.dart';
import 'package:petcare/features/reports/domain/report_period.dart';
import 'package:petcare/features/reports/presentation/report_page.dart';
import 'package:petcare/theme/app_theme.dart';

import '_helpers.dart';

/// 第 3 件真机取证（2026-11-27）：f85efd64 复审第 9/10 条 + 0c783bc6 四条边界。
///
/// 为什么必须上真机：第 9 条是**屏幕上的颜色**（#8A7E72 on #F5E5DB 3.22:1），
/// 第 10 条是**真实退栈 + SnackBar** 的时序（脚本里走不通），四条边界则是
/// 真 drift/SQLite 上的取数窗口。三者都不是「单元测试绿了就算」的东西。
///
/// 用法（截图落到仓库外的运行记录目录，避免再多一堆未跟踪文件）：
///   bash tool/f.sh drive \
///     --driver=test_driver/item3_shots_driver.dart \
///     --target=integration_test/item3_verify_test.dart \
///     -d R5CR92FRSFZ
void main() {
  // 真机渲染环境的初始化本身就有意义：不初始化它拿不到真实渲染，
  // 但截图统一走宿主的 `adb exec-out screencap`（integration_test 的
  // takeScreenshot 在 Adreno 上要 convertFlutterSurfaceToImage，
  // 这一步在 S21 上会卡住 GraphicBuffer 分配，实测直接 hang 死）。
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  double linearize(int channel) {
    final double s = channel / 255.0;
    return s <= 0.03928
        ? s / 12.92
        : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
  }

  double contrast(Color fg, Color bg) {
    double lum(Color c) {
      final int v = c.toARGB32();
      return 0.2126 * linearize((v >> 16) & 0xFF) +
          0.7152 * linearize((v >> 8) & 0xFF) +
          0.0722 * linearize(v & 0xFF);
    }

    final double a = lum(fg);
    final double b = lum(bg);
    return (a > b ? a + 0.05 : b + 0.05) / (a > b ? b + 0.05 : a + 0.05);
  }

  String hex(Color c) =>
      '#${c.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';

  const String kNewPlanTitle = '新建提醒';
  const String kEmptyAction = '新建一个计划';
  const List<String> kConfirmTitles = <String>['放弃修改？', '放弃修改', '未保存'];

  bool confirmVisible() =>
      kConfirmTitles.any((String t) => find.text(t).evaluate().isNotEmpty);

  Future<void> seedPet(AppDatabase db, {String weightUnit = 'g'}) async {
    final int now = DateTime(2026, 11, 25, 8).millisecondsSinceEpoch;
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            dailyMetricsJson: '["weight","water","stool","appetite"]',
            weightUnit: Value<String>(weightUnit),
          ),
        );
    await db.into(db.pets).insert(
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
    await db.into(db.dailyLogs).insert(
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

  Future<ReportView> loadWeek(AppDatabase db, {required DateTime now}) =>
      ReportRepository(db).load(
        const ReportQuery(petId: 'pet-1', kind: ReportKind.week),
        now: now,
      );

  ReportRow rowOf(ReportView v, String key) =>
      v.rows.firstWhere((ReportRow r) => r.key == key);

  testWidgets('V1 弹窗正文对比度：真机渲染后现算 ≥ 4.5:1（f85efd64 第 9 条）',
      (WidgetTester tester) async {
    // 空态里的「新建一个计划」只在有宠物时才出现（没宠物时页面先把人引去建档），
    // 所以库要先塞一只，再挂计划页。
    final AppDatabase db = AppDatabase.memory();
    await seedPet(db);
    await pumpPageWith(tester, db, const ReminderPage());
    addTearDown(db.close);

    // 计划页 → 新建提醒
    await tester.tap(find.text(kEmptyAction));
    await settle(tester);
    expect(find.text(kNewPlanTitle), findsOneWidget,
        reason: '前置：没进到新建提醒页');
    await tester.enterText(find.byType(TextField), '猫三联第 2 针');
    await settle(tester);

    // 点左上角关闭 → 确认框
    await tester.tap(find.byIcon(Icons.close));
    await settle(tester);
    expect(confirmVisible(), isTrue, reason: 'V1：没弹确认框，脏数据拦截失效');

    final Finder body = find.textContaining('还没保存');
    expect(body, findsOneWidget, reason: 'V1：确认框正文不见了');
    final Text bodyText = tester.widget<Text>(body);
    final TextStyle effective =
        DefaultTextStyle.of(tester.element(body)).style.merge(bodyText.style);
    final Color fg = effective.color!;
    final Dialog dialog = tester.widget<Dialog>(find.byType(Dialog));
    final Color bg =
        dialog.backgroundColor ?? buildAppTheme().colorScheme.surfaceContainerHigh;
    final double ratio = contrast(fg, bg);

    print('V1_DIALOG_FG=${hex(fg)} BG=${hex(bg)} '
        'RATIO=${ratio.toStringAsFixed(2)}');
    print('V1_TITLE_FG=${hex(T.ink)}');

    expect(ratio, greaterThanOrEqualTo(4.5),
        reason: 'V1：真机上弹窗正文 ${hex(fg)} on ${hex(bg)} 只有 '
            '${ratio.toStringAsFixed(2)}:1');
    expect(ratio, isNot(closeTo(3.22, 0.05)),
        reason: 'V1：还是修前那个 3.22:1 —— 主题覆盖没生效或又被局部色盖住');
  });

  testWidgets('V2 保存成功后的关闭路径：自己退栈、列表可见、不二次拦截（第 10 条）',
      (WidgetTester tester) async {
    final AppDatabase db = AppDatabase.memory();
    await seedPet(db);
    await pumpPageWith(tester, db, const ReminderPage());
    addTearDown(db.close);

    await tester.tap(find.text(kEmptyAction));
    await settle(tester);
    await tester.enterText(find.byType(TextField), '猫三联第 2 针');
    await settle(tester);

    await tester.tap(find.text('保存提醒'));
    await settle(tester);

    final bool blocked = confirmVisible();
    final bool stillOnForm = find.text(kNewPlanTitle).evaluate().isNotEmpty;
    final int plans = (await db.select(db.plans).get()).length;
    final bool listShows = find.text('猫三联第 2 针').evaluate().isNotEmpty;
    final bool snack =
        find.textContaining('已加入计划').evaluate().isNotEmpty;

    print('V2_SAVED blocked=$blocked onForm=$stillOnForm plans=$plans '
        'listShows=$listShows snackbar=$snack');

    expect(blocked, isFalse, reason: 'V2：保存成功却弹了「放弃修改？」');
    expect(stillOnForm, isFalse, reason: 'V2：保存后没退出新建页');
    expect(plans, 1, reason: 'V2：库里没有新增计划');
    expect(listShows, isTrue, reason: 'V2：回到列表看不到刚建的这条');
    expect(snack, isTrue, reason: 'V2：没有出现「已加入计划」的确认提示');
  });

  testWidgets('V3 报告四条边界：0 记录 / 单日多次 / 跨月 ISO 周 / 依从率分母 0',
      (WidgetTester tester) async {
    // ── 边界 1：0 条记录的空态（真机渲染报表页）──
    final AppDatabase db = await pumpPage(
      tester,
      const ReportPage(petId: 'pet-1'),
    );
    addTearDown(db.close);
    await seedPet(db);
    await settle(tester, rounds: 14);

    final int emptyTexts = find.text(kNoRecordText).evaluate().length;
    print('V3_B1 emptyRows=$emptyTexts '
        'hasNaN=${find.textContaining('NaN').evaluate().isNotEmpty} '
        'hasZeroMl=${find.textContaining('日均 0').evaluate().isNotEmpty}');

    expect(emptyTexts, greaterThan(0), reason: 'V3_B1：空库应显示「本期无记录」');
    expect(find.textContaining('NaN').evaluate(), isEmpty);
    expect(find.textContaining('日均 0').evaluate(), isEmpty);

    // ── 边界 2/3/4：走真实 SQLite 的取数窗口 ──
    final DateTime now = DateTime(2026, 10, 31, 12); // 周六，ISO 第 44 周跨月
    await addLog(db, 'water', DateTime(2026, 10, 26, 9), num: 100);
    await addLog(db, 'water', DateTime(2026, 10, 26, 13), num: 100);
    await addLog(db, 'water', DateTime(2026, 10, 26, 20), num: 100);
    await addLog(db, 'water', DateTime(2026, 11, 1, 23, 30), num: 30);
    await addLog(db, 'water', DateTime(2026, 10, 25, 23, 59), num: 999); // 越界
    await addLog(db, 'water', DateTime(2026, 11, 2, 0, 0), num: 888); // 越界

    final ReportView view = await loadWeek(db, now: now);
    final DailyAverageMetric water = view.current.water;
    final String series = view.waterSeries
        .map((double? v) => v == null ? '-' : v.toStringAsFixed(0))
        .join(',');

    print('V3_B2_3 period=${view.period.label} '
        'range=${view.period.rangeText} records=${water.recordCount} '
        'days=${water.daysWithData} avg=${water.average} series=$series');

    expect(view.period.label, '2026年第44周');
    expect(view.period.rangeText, '10月26日 – 11月1日');
    // 10/26 三条 100、11/1 一条 30 → 记录 4 条、落在 2 天、日均 (300+30)/2 = 165
    expect(water.recordCount, 4, reason: 'V3_B3：跨月周要同时收下 10/26–11/1');
    expect(water.daysWithData, 2, reason: 'V3_B2：同一天三条算一天');
    expect(water.average, 165, reason: 'V3_B2：同一天三条先合计再平均');
    expect(series, '300,-,-,-,-,-,30',
        reason: 'V3_B2/B3：折线首日 10/26 合为 300，末日 11/1 为 30，越界两条不进');

    final ReportRow noPlan = rowOf(view, 'medication');
    print('V3_B4 noRx planned=${view.current.medication.planned} '
        'rate=${view.current.medication.rate} text=${noPlan.valueText}');
    expect(noPlan.valueText, kNoPlanText);

    // 有处方但一剂未打卡：分母来自处方天数（1 次/天 × 7 天）
    final int stamp = DateTime(2026, 11, 25, 8).millisecondsSinceEpoch;
    await db.into(db.prescriptions).insert(
          PrescriptionsCompanion.insert(
            id: 'rx-1',
            petId: 'pet-1',
            drugName: '泼尼松',
            doseBasis: 'direct',
            strengthValue: 5,
            strengthUnit: 'mg_per_tablet',
            timesPerDay: const Value<int>(1),
            startAt: DateTime(2026, 10, 26).millisecondsSinceEpoch,
            createdAt: stamp,
            updatedAt: stamp,
          ),
        );
    final ReportView withRx = await loadWeek(db, now: now);
    final ReportRow rxRow = rowOf(withRx, 'medication');
    print('V3_B4_RX planned=${withRx.current.medication.planned} '
        'given=${withRx.current.medication.given} text=${rxRow.valueText} '
        'sub=${rxRow.subText}');
    expect(withRx.current.medication.planned, 7);
    expect(rxRow.valueText, '0%');
    expect(rxRow.subText, '已打卡 0 / 应打卡 7 次');
  });
}
