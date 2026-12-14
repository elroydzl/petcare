import 'package:drift/drift.dart' hide isNull;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/reports/data/report_repository.dart';
import 'package:petcare/features/today/presentation/today_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';
import 'package:petcare/widgets/cream_form_controls.dart';

/// 首页的三条底线：
/// 1. 没有宠物时不是错误页，而是告诉用户下一步去哪。
/// 2. 有宠物但没记录时，卡片必须写"未记录"，不能显示 0。
/// 3. 体重过期时体重条必须明说"不能用于换算"。
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.memory();
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> pumpToday(
    WidgetTester tester, {
    AppDatabase? database,
    DateTime? reportNow,
  }) async {
    final AppDatabase used = database ?? db;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(used),
          // 报表周期的起点跟着"现在"走：测试里把现在钉死，否则同一份
          // 种子在周一和周日会落进不同的 ISO 周。
          if (reportNow != null)
            reportRepositoryProvider.overrideWithValue(
              _FixedNowReportRepository(used, reportNow),
            ),
        ],
        child: MaterialApp(theme: buildAppTheme(), home: const TodayPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> seedCat({
    bool withWeight = true,
    int daysAgo = 3,
    DateTime? now,
    AppDatabase? database,
    String dailyMetrics = '["weight","water","stool","food"]',
  }) async {
    final AppDatabase used = database ?? db;
    final DateTime base = now ?? DateTime.now();
    final int ts = base.millisecondsSinceEpoch;
    await used.into(used.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            weightUnit: const Value('kg'),
            weightFreshDays: const Value(14),
            weightStaleDays: const Value(45),
            supportsEnergyFormula: const Value(true),
            dailyMetricsJson: dailyMetrics,
          ),
        );
    await used.into(used.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '乔治',
            species: 'cat',
            createdAt: ts,
            updatedAt: ts,
          ),
        );
    if (withWeight) {
      await used.into(used.weights).insert(
            WeightsCompanion.insert(
              id: 'w-1',
              petId: 'pet-1',
              grams: 5100,
              measuredAt: ts - daysAgo * 24 * 3600 * 1000,
              createdAt: ts,
              updatedAt: ts,
            ),
          );
    }
  }

  /// 一张处方 + 它的药品行（`medications.prescriptionId` 是唯一关联）。
  ///
  /// [endAt] 传过去的时刻 = 疗程已结束；传未来 = 仍在用；不传 = 无期限。
  /// 停药（`stopPrescription`）写的是 `endAt = now`，medication 行仍是
  /// `active = true`，所以「首页今日计划次数」只能靠 endAt 判活。
  Future<void> seedPrescriptionWithMedication({
    required String rxId,
    required String medId,
    required int timesPerDay,
    int? endAt,
  }) async {
    final int ts = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.prescriptions).insert(
          PrescriptionsCompanion.insert(
            id: rxId,
            petId: 'pet-1',
            drugName: '头孢',
            doseBasis: 'direct',
            timesPerDay: Value<int>(timesPerDay),
            strengthValue: 250,
            strengthUnit: 'mgPerTablet',
            startAt: ts - 10 * 24 * 3600 * 1000,
            endAt: Value<int?>(endAt),
            createdAt: ts,
            updatedAt: ts,
          ),
        );
    await db.into(db.medications).insert(
          MedicationsCompanion.insert(
            id: medId,
            petId: 'pet-1',
            name: '头孢',
            prescriptionId: Value<String>(rxId),
            createdAt: ts,
            updatedAt: ts,
          ),
        );
  }

  /// T5 的断言主体：首页点进报表，六行指标必须全部画出来。
  ///
  /// [now] 同时决定种子的时间和报表认定的"现在"—— 两者必须一致。
  /// 旧写法种子固定在"3 天前"而报表跟着系统时钟走，周一一换周，种子就
  /// 掉到上一周，本周六类全空，报表只剩空横幅。
  Future<void> expectWeeklyReportFromHome(
    WidgetTester tester, {
    required AppDatabase database,
    required DateTime now,
  }) async {
    // 报表页有六行指标，默认 800x600 视口装不下，懒构建会让下面的行
    // 根本不在树上；这里放大视口，省掉滚动噪音。
    tester.view.physicalSize = const Size(1200, 5600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    // daysAgo: 0 —— 种子落在"now 当天"，任何星期几都在当周内。
    await seedCat(database: database, now: now, daysAgo: 0);
    await pumpToday(tester, database: database, reportNow: now);

    // 入口必须挂在首页上：藏进设置就等于没有。
    // 2026-11-25 改版：报表入口从 AppBar 移到宠物卡右上角（定稿要求
    // 只留日历 + 报表两个小图标），所以改成按 key 找，不再按 tooltip。
    expect(find.byKey(const ValueKey<String>('hero-report')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('hero-report')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    expect(find.text('健康报表'), findsOneWidget); // 页面标题
    expect(find.text('周报'), findsOneWidget);
    expect(find.text('用药依从率'), findsOneWidget);
    expect(find.textContaining('年第'), findsOneWidget); // 周期卡片「2026年第N周」
  }

  testWidgets('T1 没有宠物时给出下一步，而不是报错', (WidgetTester tester) async {
    await pumpToday(tester);
    expect(find.textContaining('还没有宠物档案'), findsOneWidget);
  });

  testWidgets('T2 有宠物无记录：卡片写未记录而不是 0', (WidgetTester tester) async {
    await seedCat();
    await pumpToday(tester);

    expect(find.text('乔治'), findsOneWidget);
    // 2026-11-25 改版：顶部体重条已从主页移除（记体重走体重卡 / 快速记），
    // 所以「5.10 kg」只剩体重卡片那一处。
    // 2026-11-29 PDF-04：全站 kg 统一两位小数，5100 g 从「5.1 kg」变「5.10 kg」。
    expect(find.text('5.10 kg'), findsOneWidget);
    // water / stool / food 三张卡都是"未记录"
    expect(find.text('未记录'), findsNWidgets(3));
    expect(find.text('今天还没有记录'), findsOneWidget);
  });

  testWidgets('T3 记录后卡片出现数值与条目', (WidgetTester tester) async {
    await seedCat();
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.dailyLogs).insert(
          DailyLogsCompanion.insert(
            id: 'd-1',
            petId: 'pet-1',
            metric: 'water',
            occurredAt: now,
            valueNum: const Value(20),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.dailyLogs).insert(
          DailyLogsCompanion.insert(
            id: 'd-2',
            petId: 'pet-1',
            metric: 'water',
            occurredAt: now,
            valueNum: const Value(60),
            createdAt: now,
            updatedAt: now,
          ),
        );

    await pumpToday(tester);

    expect(find.text('80'), findsOneWidget); // 20+60 累加
    expect(find.textContaining('补水 20 mL'), findsWidgets);
    expect(find.text('今天还没有记录'), findsNothing);
  });

  testWidgets('T4 体重过期时宠物卡写明多少天前，且不再提换算闸门', (
    WidgetTester tester,
  ) async {
    await seedCat(daysAgo: 52);
    await pumpToday(tester);

    // 改版后体重条不下沉到主页，天数并进宠物卡的体重行：
    // 「5.1 kg · 52 天前」。
    expect(find.textContaining('52 天前'), findsOneWidget);
    // 「已过期 · 不能用于换算」随剂量换算模块一起删除（2026-11-24 卡一），
    // 这句话已经不代表任何行为，出现即为回归。
    expect(find.textContaining('不能用于换算'), findsNothing);
  });

  testWidgets('T5 首页给报表入口，点进去默认是周报', (WidgetTester tester) async {
    // 2026-11-16 是周一。旧写法只种"3 天前"的一条体重，周一一换周它就
    // 掉到上一周，本周六类全空 → 只画空横幅，"用药依从率"不在树上。
    // 现在时钟钉死、种子落在本周内，结果与真实今天是星期几无关。
    await expectWeeklyReportFromHome(
      tester,
      database: db,
      now: DateTime(2026, 11, 16, 9, 30),
    );
  });

  testWidgets('T5b 报表六行与星期几无关：周一到周日逐天复现', (WidgetTester tester) async {
    // 2026-11-16 是 ISO 周的第 1 天，往后 6 天覆盖整周。
    // 每一天都要能画出"用药依从率"——只跑一次"今天通过"证明不了什么。
    for (int i = 0; i < 7; i++) {
      final DateTime day = DateTime(2026, 11, 16 + i, 9, 30);
      await expectWeeklyReportFromHome(tester, database: db, now: day);
      // 先卸载再清库：树里还挂着报表的 stream，直接清库会让下一轮读到空表。
      // 复用同一个内存库而不是每天新建一个，免得 drift 报「多次实例化」。
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await db.delete(db.weights).go();
      await db.delete(db.pets).go();
      await db.delete(db.speciesProfiles).go();
    }
  });

  /// A8 同族回归：处方结束（endAt 已过）之后，`medications` 行仍是
  /// `active = true`（`stopPrescription` 只写 endAt），只按 medications
  /// 反查处方就会把已停的疗程算成「今天该吃 N 次」，首页催用户去记录一个
  /// 已经结束的疗程。用药页（`_activePrescription`）早已按 endAt 过滤，
  /// 首页必须同口径。
  ///
  /// 断言落在**可见症状**上：`medPlanned > 0` 时卡片渲染 `'0/2'` 计数，
  /// `medPlanned == 0` 时走 `isMissingData` 分支渲染 `'未记录'`。
  testWidgets('T6 已结束处方（endAt 已过）不再算进今日计划次数', (
    WidgetTester tester,
  ) async {
    await seedCat(dailyMetrics: '["weight","medication"]');
    final int now = DateTime.now().millisecondsSinceEpoch;
    await seedPrescriptionWithMedication(
      rxId: 'rx-ended',
      medId: 'med-ended',
      timesPerDay: 2,
      endAt: now - 24 * 3600 * 1000,
    );

    await pumpToday(tester);

    expect(find.text('0/2'), findsNothing);
    expect(find.text('未记录'), findsOneWidget);
  });

  /// 反向守卫：不能为了过 T6 把整块计划次数删掉 —— 未结束的处方
  /// （endAt 在未来）必须照旧显示「今日已给 0/2 次」。
  testWidgets('T7 未结束处方仍计入今日计划次数（防误删）', (
    WidgetTester tester,
  ) async {
    await seedCat(dailyMetrics: '["weight","medication"]');
    final int now = DateTime.now().millisecondsSinceEpoch;
    await seedPrescriptionWithMedication(
      rxId: 'rx-live',
      medId: 'med-live',
      timesPerDay: 2,
      endAt: now + 24 * 3600 * 1000,
    );

    await pumpToday(tester);

    expect(find.text('0/2'), findsOneWidget);
    expect(find.text('未记录'), findsNothing);
  });

  /// uiux 走查：快速记「排便」的四个枚举按钮挤在一个 Row 里，
  /// 360dp/1.0x 已溢 8.8px、320dp/2.0x 溢 57px。
  /// 修法是 Row → Wrap；本用例同时守住「换行不许缩小点按区」。
  ///
  /// 只断言**打开面板这一帧**新增的溢出：今日页本身在 320dp/2.0x 下还有
  /// 三条本轮范围外的既有溢出（`lib/widgets/weight_bar.dart:53` 139px、
  /// `_MetricCard` 的 Column 76px/45px、`_TodayLogSection` 的 Row 80px），
  /// 已单独列给 lead，不在本用例的守备范围内。
  testWidgets('T8 320dp × 2.0x：快速记「排便」四按钮不溢出且点按区 ≥44dp', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(320, 2000);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final List<String> overflows = <String>[];
    final void Function(FlutterErrorDetails)? previous = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      final StringBuffer buf = StringBuffer(details.exceptionAsString());
      final Iterable<DiagnosticsNode>? info =
          details.informationCollector?.call();
      if (info != null) {
        for (final DiagnosticsNode node in info) {
          buf.write('\n${node.toString()}');
        }
      }
      overflows.add(buf.toString());
    };

    // 必须在任何 expect 之前把 onError 还回去：flutter_test 的
    // `_runTest.handleUncaughtError` 会断言 onError 是它自己，
    // 断言失败时若还挂着自定义 handler，会再抛一条框架级 AssertionError。
    try {
      await seedCat();
      await pumpToday(tester);

      // 首页自身的既有溢出不计入 —— 只守「打开面板」这一帧。
      overflows.clear();

      // 点「排便」卡片打开快速记录面板（卡片标题就是入口）。
      await tester.tap(find.text('排便'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    } finally {
      FlutterError.onError = previous;
    }

    const List<String> labels = <String>['正常', '偏软', '干燥', '拉稀'];
    for (final String label in labels) {
      expect(find.text(label), findsOneWidget, reason: '缺少「$label」按钮');
    }

    // 打开面板这一帧不许新增任何溢出（首页自身的既有溢出已在上面清空）。
    expect(
      overflows,
      isEmpty,
      reason: '320dp × 2.0x 下快速记录面板出现 RenderFlex 溢出:\n'
          '${overflows.join('\n')}',
    );

    // 换行不能把点按区压小。
    for (final String label in labels) {
      final Size size = tester.getSize(
        find.ancestor(
          of: find.text(label),
          matching: find.byType(CreamPillOption),
        ),
      );
      expect(
        size.height,
        greaterThanOrEqualTo(44),
        reason: '「$label」按钮高度 ${size.height}dp 不足 44dp',
      );
    }
  });

  // ── 大字号下的卡片网格与今日记录标题行 ──────────────────────────────
  //
  // 同一次走查里量到的另外两条：320dp/2.0x 下 `_MetricCard` 的 Column
  // 纵向溢 76px×1、45px×3（固定 156dp 的卡片装不下 2 倍字号），
  // `_TodayLogSection` 的标题行 Row 横向溢 80px。
  //
  // 断言按「出错 widget 的类名」过滤：首页在 320dp/2.0x 下别的组件也可能
  // 溢出，本用例只守自己那一条，失败时 reason 里带完整 debugCreator 链，
  // 能直接定位到行。

  /// 在指定视口下 pump 首页，返回本次所有 RenderFlex 溢出。
  Future<List<String>> pumpAtScale(
    WidgetTester tester, {
    required double width,
    required double scale,
  }) async {
    tester.view.physicalSize = Size(width, 2000);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final List<String> overflows = <String>[];
    final void Function(FlutterErrorDetails)? previous = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      final StringBuffer buf = StringBuffer(details.exceptionAsString());
      final Iterable<DiagnosticsNode>? info =
          details.informationCollector?.call();
      if (info != null) {
        for (final DiagnosticsNode node in info) {
          buf.write('\n${node.toString()}');
        }
      }
      overflows.add(buf.toString());
    };
    try {
      // 五张卡：体重 / 补水 / 排便 / 进食 / 用药 —— 用药卡底部是胶囊
      // 而不是说明行，是 `_hint()` 的另一种形态，必须一起量。
      await seedCat(
        dailyMetrics: '["weight","water","stool","food","medication"]',
      );
      await pumpToday(tester);
    } finally {
      FlutterError.onError = previous;
    }
    return overflows;
  }

  for (final double width in <double>[320, 360]) {
    for (final double scale in <double>[1.0, 1.3, 2.0]) {
      final String id = '${width.toInt()}dp × ${scale}x';

      testWidgets('T9 $id：指标卡片内容收敛在卡片高度内', (
        WidgetTester tester,
      ) async {
        final List<String> overflows = await pumpAtScale(
          tester,
          width: width,
          scale: scale,
        );
        final List<String> inCard = overflows
            .where((String s) => s.contains('_MetricCard'))
            .toList();

        expect(
          inCard,
          isEmpty,
          reason: '$id 下指标卡片出现 RenderFlex 溢出:\n${inCard.join('\n')}',
        );
        // 收敛不等于丢内容：标题与主数值都还在树上。
        expect(find.text('体重'), findsWidgets);
      });

      testWidgets('T10 $id：今日记录标题行不溢出', (WidgetTester tester) async {
        final List<String> overflows = await pumpAtScale(
          tester,
          width: width,
          scale: scale,
        );
        final List<String> inSection = overflows
            .where((String s) => s.contains('_TodayLogSection'))
            .toList();

        expect(
          inSection,
          isEmpty,
          reason: '$id 下今日记录标题行出现 RenderFlex 溢出:\n'
              '${inSection.join('\n')}',
        );
        expect(find.text('今日记录'), findsOneWidget);
        expect(find.textContaining('条 · 长按可删'), findsOneWidget);
      });
    }
  }

  // ── 标题可读性（QA B1 的回归防线）────────────────────────────────
  //
  // 上一轮的 T9 只断言「没有 RenderFlex 溢出」，于是 `maxLines: 1 +
  // ellipsis` 把纵向溢出换成静默横向截断也能过 —— 溢出没了，但 320dp 下
  // 五张卡的标题全被省略号吃掉，用户看到的是认不出的卡片（QA 判 FAIL）。
  //
  // 这里直接量文字本身，而不是量有没有报错：
  //   * `RenderParagraph.didExceedMaxLines` 为 true ⇒ 字符被省略号/裁剪吃掉；
  //   * `TextPainter.width` 是这段文字在给定 style + textScaler 下的需要
  //     宽度，`RenderParagraph.size.width` 是排版拿到的可用宽度 —— 需要宽度
  //     必须落在「可用宽度 × 允许行数」以内，否则就是排不下。
  //
  // 覆盖面：卡片里**除主数值以外**的每一段文字（标题 / 说明 / 胶囊）。
  // 主数值（`fontSize == T.metric`）是设计上唯一允许省略的元素 —— 它是一
  // 个数字，省略后还能从用药页/体重条看到原值；标题被省略就等于卡片认不出。
  //
  // 矩阵：320dp / 360dp × 1.0x / 1.3x / 2.0x × 五张卡。

  for (final double width in <double>[320, 360]) {
    for (final double scale in <double>[1.0, 1.3, 2.0]) {
      final String id = '${width.toInt()}dp × ${scale}x';

      testWidgets('T11 $id：卡片标题完整可读（无省略号吃字）', (
        WidgetTester tester,
      ) async {
        await pumpAtScale(tester, width: width, scale: scale);

        final Finder cards = find.byWidgetPredicate(
          (Widget w) => w.runtimeType.toString() == '_MetricCard',
        );
        expect(cards, findsNWidgets(5), reason: '$id 下应该是五张指标卡');

        int checked = 0;
        for (int i = 0; i < cards.evaluate().length; i++) {
          final Finder texts = find.descendant(
            of: cards.at(i),
            matching: find.byType(Text),
          );
          for (int j = 0; j < texts.evaluate().length; j++) {
            final Text widget = tester.widget<Text>(texts.at(j));
            // 主数值单独放行（见上面的说明）。
            if (widget.style?.fontSize == T.metric) continue;

            final RenderParagraph ro =
                tester.renderObject(texts.at(j)) as RenderParagraph;
            final TextPainter painter = TextPainter(
              text: TextSpan(text: widget.data, style: widget.style),
              textDirection: TextDirection.ltr,
              textScaler: MediaQuery.textScalerOf(tester.element(texts.at(j))),
            )..layout();

            expect(
              ro.didExceedMaxLines,
              isFalse,
              reason: '$id 下卡片第 ${i + 1} 张的文字「${widget.data}」被截断：'
                  '可用 ${ro.size.width.toStringAsFixed(1)}dp、'
                  '需要 ${painter.width.toStringAsFixed(1)}dp、'
                  'maxLines=${widget.maxLines}',
            );
            // 允许的行数内必须装得下。
            final int lines = widget.maxLines ?? 1;
            expect(
              painter.width,
              lessThanOrEqualTo(ro.size.width * lines + 0.5),
              reason: '$id 下卡片第 ${i + 1} 张的文字「${widget.data}」需要 '
                  '${painter.width.toStringAsFixed(1)}dp，'
                  '$lines 行只有 ${(ro.size.width * lines).toStringAsFixed(1)}dp',
            );
            painter.dispose();
            checked++;
          }
        }
        // 五张卡至少各有一段文字被量到（防止 finder 空跑）。
        expect(checked, greaterThanOrEqualTo(5), reason: '$id 下没量到任何文字');
      });

      testWidgets('T12 $id：整页零 RenderFlex 溢出（不做任何排除）', (
        WidgetTester tester,
      ) async {
        final List<String> overflows = await pumpAtScale(
          tester,
          width: width,
          scale: scale,
        );
        expect(
          overflows,
          isEmpty,
          reason: '$id 下整页出现 RenderFlex 溢出:\n${overflows.join('\n')}',
        );
      });
    }
  }
}

/// 固定"现在"的报表仓储：把系统时钟挡在测试外面。
///
/// 只覆盖读路径的时钟参数，聚合与周界逻辑仍是生产实现 —— 测试不该
/// 自己再实现一遍"这一周从哪天开始"。
class _FixedNowReportRepository extends ReportRepository {
  _FixedNowReportRepository(super.db, this.fixedNow);

  final DateTime fixedNow;

  @override
  Stream<ReportView> watch(ReportQuery query, {DateTime? now}) =>
      super.watch(query, now: fixedNow);

  @override
  Future<ReportView> load(ReportQuery query, {DateTime? now}) =>
      super.load(query, now: fixedNow);
}
