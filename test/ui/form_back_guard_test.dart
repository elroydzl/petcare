import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/dosing/data/medication_repository.dart'
    show plannedSlots;
import 'package:petcare/features/dosing/presentation/medication_page.dart';
import 'package:petcare/features/dosing/presentation/prescription_form_page.dart';
import 'package:petcare/features/pets/presentation/pet_form_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// PLAT-01 · 表单页按返回键不再静默丢输入
///
/// 对应看板卡 `196eb00d`（PLAT-01）验收标准第 1–4 条、第 7 条。
///
/// **这组用例的写法约定（照卡里和工程约定来）**
/// - 不走 `pumpAndSettle`：本工程测试一律用 6–10 次 `pump(60ms)`，
///   `pumpAndSettle` 会把「页面上有永不停歇的动画」这种真问题一起吞掉。
/// - 系统返回键用真实的平台消息模拟（`flutter/navigation` + `popRoute`），
///   和 Android 上按实体/虚拟返回键走的是同一条 `WidgetsBinding.handlePopRoute`
///   → `WidgetsApp.didPopRoute` → `Navigator.maybePop` 通路，而不是直接调
///   `Navigator.pop`。后者绕开了 `PopScope`，测了等于没测。
/// - 「有修改」一律靠**真实输入**制造（`enterText`），不靠往 state 里塞值。
/// - 「无修改」的用例专门盯一个坑：处方页的 `_dose` / `_strength` / `_days`
///   三个 controller 在 initState 里就有默认值（'0.25' / '1.25' / '30'），
///   编辑档案页的 controller 在 initState 里被回填。如果「脏」判断写成
///   「任意 controller 非空」，这两种情况都会被误判成有修改 —— 于是无修改
///   返回也弹窗，违反验收标准第 4 条。
///
/// 弹窗按钮文案按验收标准第 1–3 条：`继续编辑` / `放弃`。
/// 只做同义词兜底（`取消` / `放弃修改` / `不保存`），不做「什么都点不到也算过」。
void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.memory();
  });

  tearDown(() async {
    await db.close();
  });

  /// 工程统一的 pump 节奏：10 × 60ms，不用 pumpAndSettle。
  ///
  /// 为什么是 10 而不是更少：实测（本文件同目录探针，见报告）在旧代码上
  /// 平台消息 `popRoute` 之后，被弹出的页面要到第 9 帧（540ms）才从树上消失 ——
  /// 退出动画在 pop 生效后的下一帧才开始，8 帧正好卡在边界上。
  /// 10 帧留一帧余量，同时仍落在工程约定的 6–10 帧区间内。
  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// 模拟 Android 返回键 / 预测性返回手势落定后系统发给框架的平台消息。
  ///
  /// 与 `systemBack()` 走同一条通路：`handlePopRoute` → `WidgetsApp.didPopRoute`
  /// → `Navigator.maybePop` → 路由的 `popDisposition`（PopScope 在这里生效）。
  Future<void> pressSystemBack(WidgetTester tester) async {
    final ByteData message = const JSONMethodCodec().encodeMethodCall(
      const MethodCall('popRoute'),
    );
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/navigation',
      message,
      (ByteData? _) {},
    );
    await settle(tester);
  }

  /// 点弹窗里的动作按钮。按顺序试同义文案，全都没有就 fail —— 失败信息直接
  /// 说明「确认框没出来」，这正是旧代码上的表现。
  Future<void> tapDialogAction(
    WidgetTester tester,
    List<String> labels, {
    required String context1,
  }) async {
    for (final String label in labels) {
      final Finder f = find.text(label);
      if (f.evaluate().isNotEmpty) {
        await tester.tap(f.first);
        await settle(tester);
        return;
      }
    }
    fail('$context1：按返回键后没有出现任何可点的确认动作（试过 $labels），'
        '说明输入被静默丢弃 —— PLAT-01 未修复。');
  }

  /// 三个表单页共用的挂载壳：先给一个宿主页，再把被测页 push 上去。
  /// 只有这样「返回」才有东西可退；`MaterialApp(home: 被测页)` 时返回会退到空。
  ///
  /// 注：overrides 不写成带类型标注的形参 —— Riverpod 3.x 没把 Override 类型从
  /// `flutter_riverpod` 直接导出，写了会编译不过。
  Future<void> mountPushed(WidgetTester tester, Widget page) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: Builder(
            builder: (BuildContext ctx) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => Navigator.of(ctx).push(
                    MaterialPageRoute<void>(builder: (_) => page),
                  ),
                  child: const Text('OPEN'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('OPEN'));
    await settle(tester);
  }

  // ── 种子数据 ────────────────────────────────────────────────

  Future<void> seedPet() async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.speciesProfiles)
        .insert(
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
    await db
        .into(db.pets)
        .insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '乔治',
            species: 'cat',
            breed: const Value('英国短毛猫'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db
        .into(db.weights)
        .insert(
          WeightsCompanion.insert(
            id: 'w-1',
            petId: 'pet-1',
            grams: 5100,
            measuredAt: now,
            createdAt: now,
            updatedAt: now,
          ),
        );
  }

  Future<Pet> petRow() => db.select(db.pets).getSingle();

  /// 用药页只有在「有在用处方的宠物」上才会渲染带 `onUpdate` 的体重条
  /// （`_NoPrescription` 里的那条 `onUpdate` 是空函数，点了不弹窗），
  /// 所以要测体重弹窗必须先种一张处方。
  /// [startAt] 决定一天两次的计划时刻（`plannedSlots` 取锚点的时:分做基准）。
  /// P6 要构造「今天两次都记完了」，必须把锚点钉在固定的 08:00，
  /// 否则跑用例的时刻不同，第二个 slot 可能还在未来。
  Future<void> seedPrescription({int? startAt}) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.prescriptions)
        .insert(
          PrescriptionsCompanion.insert(
            id: 'rx-1',
            petId: 'pet-1',
            drugName: '匹莫苯丹',
            doseBasis: 'per_kg',
            mgPerKg: const Value(0.25),
            timesPerDay: const Value(2),
            strengthValue: 1.25,
            strengthUnit: 'mg_per_tablet',
            divisible: const Value('scored'),
            hospital: const Value('安安宠物医院'),
            doctor: const Value('李医生'),
            startAt: startAt ?? now,
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db
        .into(db.medications)
        .insert(
          MedicationsCompanion.insert(
            id: 'med-1',
            petId: 'pet-1',
            name: '匹莫苯丹',
            prescriptionId: const Value('rx-1'),
            createdAt: now,
            updatedAt: now,
          ),
        );
  }

  /// 把「今天两次」都标成已给，让用药页进入 `_DoneCard` 分支。
  ///
  /// 这一步只能靠插库完成：界面上点两次「已给」需要跨两个 slot 时刻，而
  /// `_slotsWithState` 是按 `plannedSlots(timesPerDay:2, anchor)` 的时刻精确匹配
  /// `medicationDoses.scheduledAt` 的 —— 时刻对不上就永远是 pending。
  Future<void> seedAllDosesGiven() async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    final DateTime today = DateTime.now();
    final DateTime anchorAt = DateTime(today.year, today.month, today.day, 8);
    // 处方表的 pet_id 是外键，先有宠物才插得进去（P5 是显式两次调用，
    // 这里把两步收进来，避免调用方漏掉 seedPet 撞 FOREIGN KEY constraint failed）。
    await seedPet();
    await seedPrescription(startAt: anchorAt.millisecondsSinceEpoch);
    final List<DateTime> planned = plannedSlots(
      timesPerDay: 2,
      anchor: anchorAt,
      day: today,
    );
    expect(planned.length, 2, reason: '前提检查：每日 2 次应该排出 2 个时刻');
    for (int i = 0; i < planned.length; i++) {
      await db
          .into(db.medicationDoses)
          .insert(
            MedicationDosesCompanion.insert(
              id: 'dose-$i',
              medicationId: 'med-1',
              petId: 'pet-1',
              prescriptionId: const Value('rx-1'),
              scheduledAt: planned[i].millisecondsSinceEpoch,
              givenAt: Value(now),
              plannedMg: const Value(0.6375),
              actualMg: const Value(0.6375),
              unitCount: const Value(0.5),
              createdAt: now,
              updatedAt: now,
            ),
          );
    }
  }

  // ── 被测页 ────────────────────────────────────────────────

  const String kPetNewTitle = '添加宠物';
  const String kPetEditTitle = '编辑档案';
  const String kRxTitle = '建立处方';

  group('宠物档案表单', () {
    testWidgets('P1 有修改 + 返回键 → 弹确认、页面留存、输入还在', (WidgetTester tester) async {
      await seedPet();
      await mountPushed(tester, const PetFormPage());
      expect(find.text(kPetNewTitle), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, '毛毛');
      await settle(tester);

      await pressSystemBack(tester);

      // 页面不许退。
      expect(
        find.text(kPetNewTitle),
        findsOneWidget,
        reason: '填了名字按返回键页面就退了 —— 输入静默丢失（验收标准第 1 条）',
      );
      await tapDialogAction(
        tester,
        const <String>['继续编辑', '取消'],
        context1: '宠物档案表单',
      );
      // 选了「继续编辑」还留在页面上，且名字没被清掉。
      expect(find.text(kPetNewTitle), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller?.text,
        '毛毛',
        reason: '确认框选「继续编辑」后已填内容被清了（验收标准第 2 条）',
      );
    });

    testWidgets('P2 有修改 + 选「放弃」→ 退出页面，重新进入是空白', (WidgetTester tester) async {
      await seedPet();
      await mountPushed(tester, const PetFormPage());
      await tester.enterText(find.byType(TextField).first, '毛毛');
      await settle(tester);

      await pressSystemBack(tester);
      await tapDialogAction(
        tester,
        const <String>['放弃', '放弃修改', '不保存'],
        context1: '宠物档案表单',
      );

      // 退出去了：回到宿主页。
      expect(
        find.text(kPetNewTitle),
        findsNothing,
        reason: '选「放弃」后页面没有退出（验收标准第 3 条）',
      );
      expect(find.text('OPEN'), findsOneWidget);

      // 再进来一次，字段必须是空的 —— 没有把草稿偷偷留下。
      await tester.tap(find.text('OPEN'));
      await settle(tester);
      final Iterable<TextField> fields = tester.widgetList<TextField>(
        find.byType(TextField),
      );
      for (final TextField f in fields) {
        expect(
          f.controller?.text ?? '',
          isEmpty,
          reason: '选「放弃」后重新进入表单，字段居然还带着上次的输入（验收标准第 3 条）',
        );
      }
    });

    testWidgets('P3 无修改 + 返回键 → 直接退出，不弹确认', (WidgetTester tester) async {
      await seedPet();
      await mountPushed(tester, const PetFormPage());

      await pressSystemBack(tester);

      expect(
        find.text(kPetNewTitle),
        findsNothing,
        reason: '没做任何修改，按返回键也该直接退 —— 不能打扰用户（验收标准第 4 条）',
      );
      expect(find.text('OPEN'), findsOneWidget);
    });

    testWidgets('P4 编辑档案：回填不算修改，直接按返回键应退出', (WidgetTester tester) async {
      await seedPet();
      final Pet pet = await petRow();
      await mountPushed(tester, PetFormPage(existing: pet));
      expect(find.text(kPetEditTitle), findsOneWidget);
      // 回填确实发生了（否则这条用例测不到「回填被误判成脏」这个坑）。
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller?.text,
        '乔治',
      );

      await pressSystemBack(tester);

      expect(
        find.text(kPetEditTitle),
        findsNothing,
        reason: '编辑档案页只是被 initState 回填、用户一个字都没改，'
            '按返回键就该直接退；把回填当成「有修改」会让每次打开编辑页都弹窗（验收标准第 4 条）',
      );
      expect(find.text('OPEN'), findsOneWidget);
    });
  });

  group('处方表单', () {
    Future<void> mountRx(WidgetTester tester) async {
      await seedPet();
      await mountPushed(tester, const PrescriptionFormPage(petId: 'pet-1'));
      expect(find.text(kRxTitle), findsOneWidget);
    }

    testWidgets('R1 有修改 + 返回键 → 弹确认、页面留存、药名还在', (WidgetTester tester) async {
      await mountRx(tester);

      await tester.enterText(find.byType(TextField).first, '匹莫苯丹');
      await settle(tester);

      await pressSystemBack(tester);

      expect(
        find.text(kRxTitle),
        findsOneWidget,
        reason: '填了药名按返回键页面就退了 —— 输入静默丢失（验收标准第 1 条）',
      );
      await tapDialogAction(
        tester,
        const <String>['继续编辑', '取消'],
        context1: '处方表单',
      );
      expect(find.text(kRxTitle), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller?.text,
        '匹莫苯丹',
        reason: '确认框选「继续编辑」后已填药名被清了（验收标准第 2 条）',
      );
    });

    testWidgets('R2 有修改 + 选「放弃」→ 退出页面，重新进入是空白', (WidgetTester tester) async {
      await mountRx(tester);
      await tester.enterText(find.byType(TextField).first, '匹莫苯丹');
      await settle(tester);

      await pressSystemBack(tester);
      await tapDialogAction(
        tester,
        const <String>['放弃', '放弃修改', '不保存'],
        context1: '处方表单',
      );

      expect(
        find.text(kRxTitle),
        findsNothing,
        reason: '选「放弃」后页面没有退出（验收标准第 3 条）',
      );
      expect(find.text('OPEN'), findsOneWidget);

      await tester.tap(find.text('OPEN'));
      await settle(tester);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller?.text,
        isEmpty,
        reason: '选「放弃」后重新进入处方页，药名框还带着上次输入（验收标准第 3 条）',
      );
    });

    testWidgets('R3 无修改 + 返回键 → 直接退出，不弹确认（默认值不算修改）', (WidgetTester tester) async {
      await mountRx(tester);
      // 这一页打开时带着一批**非文本**的默认值：单位 mg、模式「单次」、
      // 日期与时间取当前时刻、重复方式「每天」、每几小时 8。它们都不是
      // 用户的输入，不能算「有修改」。
      //
      // v5 表单改版后首屏已经没有预填的文本默认值了（旧版的 0.25 / 1.25 /
      // 30 天随 mg-kg 换算一起删掉），所以前提检查改成两个更贴近现状的：
      // ① 首屏确实渲染出了可编辑框（否则这条用例测的是空页面）
      // ② 这些框当前全是空的（否则「无修改」这个前提本身不成立）
      final Iterable<TextField> fields = tester.widgetList<TextField>(
        find.byType(TextField),
      );
      expect(
        fields,
        isNotEmpty,
        reason: '前提检查：处方页应有可编辑框，否则这条用例测不到「默认值被误判成脏」',
      );
      for (final TextField f in fields) {
        expect(
          f.controller?.text ?? '',
          isEmpty,
          reason: '前提检查：「无修改」用例开始时不该有残留文本',
        );
      }

      await pressSystemBack(tester);

      expect(
        find.text(kRxTitle),
        findsNothing,
        reason: '只是页面自带的默认值、用户一个字没填，按返回键就该直接退（验收标准第 4 条）',
      );
      expect(find.text('OPEN'), findsOneWidget);
    });

    testWidgets('R4 改了默认值也算修改 → 返回键要拦住', (WidgetTester tester) async {
      await mountRx(tester);

      // 处方页首屏只有 4 个可编辑框：0 药名 / 1 剂量 / 2 规格 / 3 每日上限。
      // 把「剂量」从默认 0.25 改成 0.5 —— 这是用户改的，必须算修改。
      final Finder doseField = find.byType(TextField).at(1);
      await tester.enterText(doseField, '0.5');
      await settle(tester);

      await pressSystemBack(tester);

      expect(
        find.text(kRxTitle),
        findsOneWidget,
        reason: '用户改过剂量，返回键仍直接退出 —— 输入静默丢失（验收标准第 1 条）',
      );
      await tapDialogAction(
        tester,
        const <String>['继续编辑', '取消'],
        context1: '处方表单（剂量）',
      );
      expect(
        tester.widget<TextField>(find.byType(TextField).at(1)).controller?.text,
        '0.5',
        reason: '选「继续编辑」后改过的剂量没有保留（验收标准第 2 条）',
      );
    });
  });
  // ── 用药页 · 体重录入弹窗（弹窗形态的丢输入） ───────────────
  //
  // 这一页不是表单页：它整页零 TextField，唯一的用户输入是体重录入弹窗里的
  // 那一个框。所以 PLAT-01 在这页的表现不是「页面退栈丢输入」，而是
  // 「弹窗被返回键关掉丢输入」——同一个缺陷类，实现形态不同（这里的正解是
  // `isDismissible: false` + 二次确认，不是 `PopScope`）。
  group('用药页体重弹窗', () {
    const String kWeightDialogKg = '记录体重（kg）';

    Future<void> openWeightDialog(WidgetTester tester) async {
      await tester.tap(find.text('更新'));
      await settle(tester);
      expect(
        find.text(kWeightDialogKg),
        findsOneWidget,
        reason: '前提检查：点了体重条的「更新」应该弹出体重录入框',
      );
    }

    testWidgets('P5 体重弹窗里输了数 + 返回键 → 弹窗不许直接关掉，输入要还在', (
      WidgetTester tester,
    ) async {
      await seedPet();
      await seedPrescription();
      await mountPushed(tester, const MedicationPage(petId: 'pet-1'));

      await openWeightDialog(tester);

      // 前提检查和 R3 同理：弹窗一打开就带着库里现有的 5100 g（显示成 5.10），
      // 那是「回填」不是「用户输入」，用它当锚点才能证明后面断言的 4.2 是用户改的。
      // 2026-11-29 PDF-04：预填走全站 kg 两位口径，5100 g →「5.10」。
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller?.text,
        '5.10',
        reason: '前提检查：体重框本应回填库里现值 5100 g（显示为 5.10 kg）',
      );

      await tester.enterText(find.byType(TextField).first, '4.2');
      await settle(tester);

      await pressSystemBack(tester);

      // 判定分两种合法实现：
      //   甲：弹窗根本不关（isDismissible: false），输入原地保留；
      //   乙：弹窗先问一句（放弃 / 继续编辑），选「继续编辑」后回来。
      // 不合法的那种是旧代码：返回键直接把 DialogRoute 弹掉，输入没了。
      final bool dialogStillThere = find.text(kWeightDialogKg).evaluate().isNotEmpty;
      if (!dialogStillThere) {
        fail('体重弹窗：在体重框里输了 4.2，按返回键弹窗直接关掉了 —— '
            '输入被静默丢弃（PLAT-01 弹窗形态未修复）。');
      }

      final bool hasChoice =
          find.text('继续编辑').evaluate().isNotEmpty ||
          find.text('放弃').evaluate().isNotEmpty;
      if (hasChoice) {
        await tapDialogAction(
          tester,
          const <String>['继续编辑', '取消'],
          context1: '用药页体重弹窗',
        );
        expect(
          find.text(kWeightDialogKg),
          findsOneWidget,
          reason: '体重弹窗：选「继续编辑」后弹窗不该被关掉',
        );
      }

      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller?.text,
        '4.2',
        reason: '体重弹窗：返回键处理完，用户刚输的 4.2 必须还在（验收标准第 2 条）',
      );
    });
  });

  // ── 用药页 · 「再记一次给药？」弹窗（P6） ──────────────────
  //
  // 这个框不含输入，但它被返回键顺手关掉时，用户会以为「已经记了」，
  // 实际一次都没写库 —— 同一个缺陷类（返回键静默丢弃用户意图），只是
  // 丢掉的是「确认」而不是「文字」。DEV 只给它加了 `barrierDismissible: false`。
  group('用药页额外给药弹窗', () {
    const String kExtraTitle = '再记一次给药？';
    const String kExtraButton = '再记一次（额外）';

    Future<int> doseRowCount() async {
      final List<MedicationDose> rows = await db.select(db.medicationDoses).get();
      return rows.length;
    }

    testWidgets('P6 额外给药弹窗 + 返回键 → 弹窗不许被关掉，也不许偷偷写库', (
      WidgetTester tester,
    ) async {
      await seedAllDosesGiven();
      await mountPushed(tester, const MedicationPage(petId: 'pet-1'));

      // 前提检查：今天两次都记完了，页面才会给「再记一次」入口。
      expect(
        find.text(kExtraButton),
        findsOneWidget,
        reason: '前提检查：今天两次都记完时应出现「$kExtraButton」入口',
      );

      await tester.tap(find.text(kExtraButton));
      await settle(tester);
      expect(
        find.text(kExtraTitle),
        findsOneWidget,
        reason: '前提检查：点「$kExtraButton」应弹出「$kExtraTitle」确认框',
      );

      final int before = await doseRowCount();
      expect(before, 2, reason: '前提检查：种子里今天应有 2 条给药记录');

      await pressSystemBack(tester);

      final bool stillThere = find.text(kExtraTitle).evaluate().isNotEmpty;
      final int after = await doseRowCount();

      if (!stillThere) {
        fail('额外给药弹窗：按返回键把「$kExtraTitle」直接关掉了。'
            '这个框一关，用户就以为已经记上了，实际什么都没写 —— '
            '弹窗与用户意图一起被静默丢弃（PLAT-01 弹窗形态）。'
            '`barrierDismissible: false` 只挡遮罩点击，不参与返回键的 '
            'popDisposition 判定，这里需要 PopScope。');
      }

      expect(
        after,
        before,
        reason: '额外给药弹窗：弹窗还没确认（按钮没点）就多出一条给药记录，'
            '等于把「打开过弹窗」记成「喂过药」—— 这是重复给药级的数据错误。',
      );
    });
  });

  // ── 用药页体重弹窗 · 「继续编辑」完整路径（P7） ────────────
  //
  // P5 只证明「弹窗没被直接关掉」，留了两个合法出口（甲：根本不问；
  // 乙：先问一句）。P7 把乙走到头：选「继续编辑」之后，用户刚敲的数字
  // 必须逐字还在，弹窗也不能被顺手关掉。
  group('用药页体重弹窗 · 继续编辑', () {
    const String kWeightDialogKg = '记录体重（kg）';

    testWidgets('P7 体重弹窗改数 + 返回 → 选「继续编辑」→ 弹窗与输入都还在', (
      WidgetTester tester,
    ) async {
      await seedPet();
      await seedPrescription();
      await mountPushed(tester, const MedicationPage(petId: 'pet-1'));

      await tester.tap(find.text('更新'));
      await settle(tester);
      expect(
        find.text(kWeightDialogKg),
        findsOneWidget,
        reason: '前提检查：点了体重条的「更新」应该弹出体重录入框',
      );

      await tester.enterText(find.byType(TextField).first, '4.2');
      await settle(tester);

      await pressSystemBack(tester);

      // 「不问一句直接留着」也是一种合法实现（甲），那就没有可点的动作。
      final bool askedFirst =
          find.text('继续编辑').evaluate().isNotEmpty ||
          find.text('放弃修改').evaluate().isNotEmpty ||
          find.text('放弃').evaluate().isNotEmpty;

      if (askedFirst) {
        await tapDialogAction(
          tester,
          const <String>['继续编辑'],
          context1: '用药页体重弹窗',
        );
      }

      expect(
        find.text(kWeightDialogKg),
        findsOneWidget,
        reason: '体重弹窗：选了「继续编辑」之后弹窗不见了 —— 用户想接着改却没地方可改',
      );
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller?.text,
        '4.2',
        reason: '体重弹窗：选了「继续编辑」后，刚敲的 4.2 被清掉了（验收标准第 2 条）',
      );
    });
  });
}
