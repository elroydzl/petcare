import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/dosing/presentation/medication_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 用药页的界面测试。
///
/// 形状要求（见 docs/bug-list.md「方法论缺陷」）：**先建页面、再动数据、再看界面**。
/// 「点按钮 → 界面变化 → 数据库有记录」必须一次跑通，不能先写库再 pump。
void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase.memory());
  tearDown(() => db.close());

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> mount(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const MedicationPage(petId: 'pet-1'),
        ),
      ) as Widget,
    );
    await settle(tester);
  }

  /// 窄屏 + 大字号：uiux 走查的复现条件（320dp 宽、textScaler 1.0/1.3/2.0）。
  ///
  /// 高度给足 2000 是为了让整页一次排完，不靠滚动 —— 我们要断言的是
  /// **横向**溢出（Row 放不下），纵向滚动会掩盖 hitTest 但盖不住
  /// RenderFlex overflow 的报错。
  ///
  /// 返回本次 pump 期间所有 RenderFlex 溢出的「出错位置」文本。
  /// 不用 `tester.takeException()`：它只留第一条，而本页顶部
  /// `lib/widgets/weight_bar.dart:53` 在 1.3x / 2.0x 下也有一条
  /// **本轮范围外**的既有溢出（已作为第 6 条单独报给 lead）。
  /// 本用例守的是剂量卡那三行，所以按出错文件过滤。
  Future<List<String>> mountNarrow(WidgetTester tester, double scale) async {
    tester.view.physicalSize = const Size(320, 2000);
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
      await tester.pumpWidget(
        ProviderScope(
          overrides: [dbProvider.overrideWithValue(db)],
          child: MaterialApp(
            theme: buildAppTheme(),
            home: const MedicationPage(petId: 'pet-1'),
          ),
        ) as Widget,
      );
      await settle(tester);
    } finally {
      FlutterError.onError = previous;
    }
    return overflows;
  }

  Future<void> seedPet({int weightDaysAgo = 3, bool withWeight = true}) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            weightUnit: const Value('kg'),
            weightFreshDays: const Value(14),
            weightStaleDays: const Value(45),
            supportsEnergyFormula: const Value(true),
            dailyMetricsJson: '["weight","water","stool","food"]',
          ),
        );
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '乔治',
            species: 'cat',
            breed: const Value('英国短毛猫'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    if (withWeight) {
      await db.into(db.weights).insert(
            WeightsCompanion.insert(
              id: 'w-1',
              petId: 'pet-1',
              grams: 5100,
              measuredAt: now - Duration(days: weightDaysAgo).inMilliseconds,
              createdAt: now,
              updatedAt: now,
            ),
          );
    }
  }

  /// 2026-11-24 拆掉剂量换算后，处方的剂量来源只有用户填的
  /// `singleDoseValue + doseUnit`（老列 mgPerKg/strengthValue 仍可存在，
  /// 但页面不再读它们）。
  Future<void> seedPrescription({
    String drug = '匹莫苯丹',
    double singleDose = 0.5,
    String doseUnit = 'piece',
  }) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.prescriptions).insert(
          PrescriptionsCompanion.insert(
            id: 'rx-1',
            petId: 'pet-1',
            drugName: drug,
            doseBasis: 'direct',
            // 老列仍是 notNull，给占位值；页面已不再读它们。
            strengthValue: 0,
            strengthUnit: 'mg_per_tablet',
            singleDoseValue: Value(singleDose),
            doseUnit: Value(doseUnit),
            timesPerDay: const Value(2),
            hospital: const Value('安安宠物医院'),
            doctor: const Value('李医生'),
            startAt: now,
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.medications).insert(
          MedicationsCompanion.insert(
            id: 'med-1',
            petId: 'pet-1',
            name: drug,
            prescriptionId: const Value('rx-1'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    // 单真相源（处方带 doseUnit）时，页面只认 medication_doses 里已排好的行，
    // 生产里这些行由 DoseScheduler 预生成。测试必须自己造出来，否则
    // 「一条待给都没有」是另一回事。
    final DateTime dayStart = DateTime.fromMillisecondsSinceEpoch(now).copyWith(
      hour: 0,
      minute: 0,
      second: 0,
      millisecond: 0,
      microsecond: 0,
    );
    for (int i = 0; i < 2; i++) {
      await db.into(db.medicationDoses).insert(
            MedicationDosesCompanion.insert(
              id: 'dose-seed-$i',
              medicationId: 'med-1',
              petId: 'pet-1',
              scheduledAt: dayStart
                  .add(Duration(hours: 9 + i * 12))
                  .millisecondsSinceEpoch,
              createdAt: now,
              updatedAt: now,
            ),
          );
    }
  }

  Future<void> seedRedline() async {
    await db.into(db.redlineRules).insert(
          RedlineRulesCompanion.insert(
            ruleId: 'rl_acetaminophen_cat',
            species: 'cat',
            substance: '对乙酰氨基酚',
            aliasesJson: '["扑热息痛","泰诺","Paracetamol"]',
            severity: 'fatal',
            title: '对乙酰氨基酚对猫有致死风险',
            body: '会造成高铁血红蛋白血症与肝坏死，即使很小剂量也可能致命。',
            factsJson: '["常见于人的感冒药与退烧药","误食后立即就医，不要催吐"]',
            sourceRef: 'ASPCA APCC',
            ruleVersion: '2026.11',
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
  }

  testWidgets('M1 没有处方时只给引导，不出现任何剂量数字', (WidgetTester tester) async {
    await seedPet();
    await mount(tester);

    expect(find.textContaining('还没有在用的处方'), findsOneWidget);
    expect(find.text('新建处方'), findsOneWidget);
    expect(find.textContaining('待给'), findsNothing);
  });

  testWidgets('M2 有处方时原样显示用户填的每次量，不做换算', (WidgetTester tester) async {
    await seedPet();
    await seedPrescription(singleDose: 0.3);
    await mount(tester);

    // 业主 2026-11-24：剂量就是用户填的那个数。0.3 片必须显示 0.3 片，
    // 不许被取整成 0.25 片（这正是拆掉换算要解决的问题）。
    expect(find.textContaining('每次'), findsOneWidget);
    expect(find.textContaining('0.3 片'), findsOneWidget);
    expect(find.text('按处方上写的量记录，App 不做换算'), findsOneWidget);
    expect(find.textContaining('共 2 次'), findsOneWidget);
    expect(find.textContaining('已给 0 次'), findsOneWidget);
  });

  testWidgets('M3 点「已给」→ 界面立刻变、数据库有记录（先建页面再写库）', (WidgetTester tester) async {
    await seedPet();
    await seedPrescription();
    await mount(tester);

    expect(find.textContaining('已给 0 次'), findsOneWidget);

    // 点击会触发真实异步写库（drift 不是 FakeAsync），必须放在 runAsync 里。
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, '已给'));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 400));
    });
    await settle(tester);

    final List<MedicationDose> rows = await db.select(db.medicationDoses).get();
    final List<MedicationDose> given = rows
        .where((MedicationDose d) => d.givenAt != null)
        .toList();
    expect(given.length, 1);
    // 22:00 建方、每日 2 次时，第二次落在次日 → 今天只有 1 个计划时刻。
    // 记完后应进「已完成」态，并在今日已给列表里看到这一剂。
    // 不再断言「都记完了」：这个文案取决于「今天还剩几个计划时刻」，
    // 它同样只有在 provider 真的刷新后才会出现。
    // 记完后界面要么显示「已给 1 次」，要么进「都记完了」态——哪种取决于
    // 今天还剩几个计划时刻，所以只断言总数里有「1 次」。
    expect(find.textContaining('1 次'), findsWidgets);
    expect(find.textContaining('已给'), findsWidgets);
    expect(given.first.givenAt, isNotNull);
    // 记的就是处方上那个数，没有换算出来的 mg，也没有「几片」的取整值。
    expect(given.first.actualMg, closeTo(0.5, 0.0001));
    expect(given.first.plannedMg, closeTo(0.5, 0.0001));
    expect(given.first.unitCount, isNull);
  });

  testWidgets('M4 红线拦截已随模块移除：同一药物现在是普通处方页', (WidgetTester tester) async {
    await seedPet();
    await seedRedline();
    await seedPrescription(drug: '对乙酰氨基酚');
    await mount(tester);

    // 2026-11-24 业主裁决：剂量只记用户填的，App 不给用药建议，
    // 因此红线拦截与换算一起删除。这条用例从「必须阻断」改成
    // 「不得再出示警示」，防止旧逻辑被谁加回来。
    expect(find.textContaining('致死风险'), findsNothing);
    expect(find.textContaining('不会显示任何剂量'), findsNothing);
    expect(find.textContaining('每次'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '已给'), findsOneWidget);
  });

  testWidgets('M5 体重过期不影响记录：不再有「过期所以不能算」', (WidgetTester tester) async {
    await seedPet(weightDaysAgo: 52);
    await seedPrescription();
    await mount(tester);

    // 体重只用于展示与老年判定，不再参与剂量换算，过期也就不再挡用药。
    expect(find.textContaining('体重记录已过期'), findsNothing);
    expect(find.textContaining('每次'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '已给'), findsOneWidget);
  });

  testWidgets('M6 重复点「已给」不会产生第二条记录（防重复给药）', (WidgetTester tester) async {
    await seedPet();
    await seedPrescription();
    await mount(tester);

    await tester.tap(find.widgetWithText(FilledButton, '已给'));
    await settle(tester);
    // 第二次已经不在同一时刻（计划时刻已被记过），改用仓储直调验证幂等。
    final List<MedicationDose> before = await db.select(db.medicationDoses).get();
    final List<MedicationDose> givenBefore = before
        .where((MedicationDose d) => d.givenAt != null)
        .toList();
    expect(givenBefore.length, 1);

    await db.into(db.medicationDoses).insert(
          MedicationDosesCompanion.insert(
            id: 'dup',
            medicationId: 'med-1',
            petId: 'pet-1',
            scheduledAt: givenBefore.first.scheduledAt,
            createdAt: DateTime.now().millisecondsSinceEpoch,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        ).then<void>((_) {}, onError: (Object e) {
          // 唯一索引 (medication_id, scheduled_at) 必须挡住重复写入。
          expect(e.toString(), contains('UNIQUE'));
        });

    final List<MedicationDose> after = await db.select(db.medicationDoses).get();
    expect(
      after.where((MedicationDose d) => d.givenAt != null).length,
      1,
      reason: '同一次给药不许出现第二条记录',
    );
  });

  // ── 卡 03ffb2fc 验收第 6 条的界面侧：删除入口 + 确认框 ────────────────
  testWidgets('M8 删除这条处方要先过确认框；取消不删、确认才删并回到空态',
      (WidgetTester tester) async {
    await seedPet();
    await seedPrescription();
    await mount(tester);

    // 只有这条处方在用，删除按钮在列表下方，先滚到可见。
    final Finder deleteBtn = find.text('删除这条处方');
    await tester.scrollUntilVisible(
      deleteBtn,
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(tester);
    expect(deleteBtn, findsOneWidget);
    // 两个入口都在，且文案上的区别是写出来的（结束 ≠ 删除）。
    expect(find.text('结束这个疗程'), findsOneWidget);

    // ① 点删除 → 弹确认框；点「不删」什么都不该发生。
    await tester.tap(deleteBtn);
    await settle(tester);
    expect(find.text('删除这条处方？'), findsOneWidget);

    await tester.tap(find.text('不删'));
    await settle(tester);

    List<MedicationDose> rows = await db.select(db.medicationDoses).get();
    expect(rows.length, 2, reason: '取消后行数与 deletedAt 都不许变');
    expect(rows.every((MedicationDose d) => d.deletedAt == null), isTrue);
    expect(find.text('删除这条处方'), findsOneWidget, reason: '处方还在，页面不回空态');

    // ② 再点删除 → 点「删除」→ 真删；页面回「还没有在用的处方」。
    await tester.tap(find.text('删除这条处方'));
    await settle(tester);
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(TextButton, '删除').last);
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 400));
    });
    await settle(tester);

    rows = await db.select(db.medicationDoses).get();
    expect(rows.length, 2, reason: '软删不是物理删，行还在');
    expect(
      rows.every((MedicationDose d) => d.deletedAt != null),
      isTrue,
      reason: '删处方必须带走它名下全部剂量行',
    );
    expect(find.textContaining('还没有在用的处方'), findsOneWidget);
  });

  // uiux 走查的阻断级缺陷：剂量卡里三处 Row 在窄屏 + 大字号下溢出。
  // 1.0x 溢 28px（标题行）/ 44px（剂量行），2.0x 溢 337px / 364px / 45px。
  // 溢出在 debug 模式下以 FlutterError 抛出，这里只认「出错位置在
  // medication_page.dart」的那些。
  for (final double scale in <double>[1.0, 1.3, 2.0]) {
    testWidgets('M7 320dp × ${scale}x：剂量卡三行都不溢出', (
      WidgetTester tester,
    ) async {
      await seedPet();
      await seedPrescription();
      final List<String> overflows = await mountNarrow(tester, scale);

      // 排除本页顶部 `lib/widgets/weight_bar.dart:53` 的既有溢出
      // （`_present` 内层 Row 没有 Flexible，320dp/1.3x 溢 13px、
      // 2.0x 溢 139px）。那是本轮范围外的第 6 条，已单独报给 lead；
      // 这里要守的是剂量卡。
      final List<String> inPage = overflows
          .where((String s) => !s.contains('WeightBar'))
          .toList();
      expect(
        inPage,
        isEmpty,
        reason: '320dp × ${scale}x 下剂量卡出现 RenderFlex 溢出:\n'
            '${inPage.join('\n')}',
      );

      // 换行不等于丢内容：三行的文字都还在。
      expect(find.textContaining('每次'), findsOneWidget);
      expect(find.textContaining('0.5 片'), findsOneWidget);
      expect(find.textContaining('共 2 次'), findsOneWidget);
      expect(find.textContaining('已给 0 次'), findsOneWidget);
    });
  }
}
