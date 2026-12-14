// P1 卡 `f85efd64` 验收用测试 —— 13 条，**已于 2026-11-13 21:5x 落地 test/**。
//
// 来源：ACCEPT 起草的 `ai-team/runs/20261113-2112-p1-test-draft/reminder_close_guard_test.dart.draft`
// （639 行，十场景矩阵验证过判据）。落地时按 lead 要求「直接拿他的实现，别自己重写 ——
// 这份判据前后被三个人改过四版，每版都在某个合法写法上错判」，故 G12 的
// `closeButtonBlock` / `methodBody` / `stripCommentLines` 三个函数原样保留。
//
// 覆盖 `f85efd64` 验收 10 条中的 1–7；
// 第 8 条（全仓普查）是报告项、第 9 条（基线）是流程项、第 10 条（覆盖声明）是文档项，
// 三条都不该用一条 test 来表达 —— 写进验收报告，不写进本文件。
//
// 13 条里 G1–G11 是运行时行为，G12–G13 是静态断言：
//   G12 反假修复（关闭按钮那行不许是裸 pop）
//   G13 guard 的注释承诺必须原样保留
// 两条静态断言的存在理由：只包一层 `UnsavedChangesGuard`、不动关闭按钮，
// 运行时那几条会「看起来在拦」，但 `Navigator.pop()` 根本不查 `popDisposition`。

import 'dart:io';
import 'dart:math' as math;

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/reminders/presentation/reminder_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';
import 'package:petcare/widgets/cream_form_controls.dart';

/// 与 `test/ui/reminder_page_test.dart`、`test/ui/form_back_guard_test.dart` 同一套节奏：
/// 10 × 60ms 手泵，不用 `pumpAndSettle`（页面里有 Skeleton 与隐式动画，settle 会挂）。
Future<void> settle(WidgetTester tester) async {
  for (int i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

const String kNewPlanTitle = '新建提醒';
const String kEmptyAction = '新建一个计划';
const String kReminderSourcePath =
    'lib/features/reminders/presentation/reminder_page.dart';

/// 「放弃修改？」确认框的标题同义词兜底。
///
/// 卡面钉死的文案是「放弃修改？这页填的内容还没保存」，但验收不该因为少一个问号判红；
/// 三种写法都没有，才是「没弹框」—— 那正是缺陷本体。
const List<String> kConfirmTitles = <String>['放弃修改？', '放弃修改', '未保存'];

bool get _anyConfirmVisible =>
    kConfirmTitles.any((String t) => find.text(t).evaluate().isNotEmpty);

/// 页面上的日期行文案（`_due` 的 yyyy-MM-dd）。
final RegExp _datePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

Future<void> seedPet(AppDatabase db, {String name = '乔治'}) async {
  final int at = DateTime.now().millisecondsSinceEpoch;
  await db.into(db.speciesProfiles).insert(
        SpeciesProfilesCompanion.insert(
          code: 'cat',
          displayName: '猫',
          dailyMetricsJson: '["weight","water"]',
          weightUnit: const Value<String>('kg'),
        ),
      );
  await db.into(db.pets).insert(
        PetsCompanion.insert(
          id: 'pet-1',
          name: name,
          species: 'cat',
          createdAt: at,
          updatedAt: at,
        ),
      );
}

/// 打开计划页。零计划时 FAB 是隐藏的（`showFab` 要求 `hasAnyPlan`），
/// 入口变成空态里的「新建一个计划」按钮 —— 本文件统一走这条路，少一个变数。
/// 用 `buildAppTheme()` 与真机 / 其它 UI 测试保持一致。
Future<void> pumpReminderPage(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [dbProvider.overrideWithValue(db)],
      child: MaterialApp(
        theme: buildAppTheme(),
        home: const ReminderPage(),
      ),
    ),
  );
  await settle(tester);
}

/// 计划页 → 新建提醒整页表单。
Future<void> openNewPlanSheet(WidgetTester tester) async {
  await tester.tap(find.text(kEmptyAction));
  await settle(tester);
  expect(
    find.text(kNewPlanTitle),
    findsOneWidget,
    reason: '前置：没进到「新建提醒」页，后面所有断言都无意义',
  );
}

/// 打开并填标题。新建提醒页里只有一个 TextField（标题），用 `find.byType` 安全。
Future<void> openAndFillTitle(WidgetTester tester, String title) async {
  await openNewPlanSheet(tester);
  await tester.enterText(find.byType(TextField), title);
  await settle(tester);
}

/// 读当前日期行显示的 yyyy-MM-dd。找不到就 fail —— 说明页面结构变了。
String readDueText(WidgetTester tester) {
  final Finder f = find.textContaining(_datePattern);
  expect(
    f,
    findsOneWidget,
    reason: '前置：找不到日期行（yyyy-MM-dd），页面结构变了或 `_due` 没渲染',
  );
  return tester.widget<Text>(f).data!;
}

/// 断言确认框出现。
///
/// 只判「有弹框」不够：真缺陷是**页面直接退了、输入静默丢失**，
/// 所以调用方必须在断言弹框之后，再单独断言页面还在。
void expectConfirmDialog({required String stage}) {
  expect(
    _anyConfirmVisible,
    isTrue,
    reason: '$stage：按关闭/返回后没有出现任何确认框（试过 $kConfirmTitles）。'
        '这就是 PLAT-01 同类缺陷 —— 用户填的内容被静默丢弃。'
        '**只在页面外包 UnsavedChangesGuard 而不改 `:770` 那行，也过不了这条**：'
        '`Navigator.of(context).pop()` 直接走 `_RouteEntry.pop`，不查 `popDisposition`，'
        '`canPop` 被无视，`onPopInvokedWithResult` 收到的 `didPop` 还是 true。',
  );
}

/// 点确认框里的某个动作按钮。
Future<void> tapDialogAction(
  WidgetTester tester,
  List<String> labels, {
  required String stage,
}) async {
  for (final String label in labels) {
    final Finder f = find.text(label);
    if (f.evaluate().isNotEmpty) {
      await tester.tap(f.first);
      await settle(tester);
      return;
    }
  }
  fail('$stage：确认框里找不到任何可点的动作（试过 $labels）。');
}

/// `Icons.close` 在本页只出现一次（AppBar leading 的关闭按钮），可安全按图标定位。
Future<void> tapCloseButton(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.close));
  await settle(tester);
}

/// 走真实的系统返回键通路（`popRoute` 平台消息 → `handlePopRoute` → `maybePop`），
/// 不直接调 `Navigator.pop` —— 后者绕过 `PopScope`，测不出拦截是否真的生效。
Future<void> pressSystemBack(WidgetTester tester) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/navigation',
    const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute')),
    (ByteData? data) {},
  );
  await settle(tester);
}

Future<int> planCount(AppDatabase db) async {
  final List<Plan> rows = await db.select(db.plans).get();
  return rows.length;
}

/// 去掉注释，只剩可执行代码 —— 静态断言不能把「注释里写了 confirmDiscard」当成接了。
///
/// 两类注释都要剥：`//` 行注释与 `/* */` 块注释。只剥 `//` 会在块注释里漏。
/// 依据：README §13.6 R10 第四条「静态扫描型守卫必须先剥注释再匹配」（一天内踩两次）。
String stripCommentLines(String src) {
  final String noBlock = src.replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '');
  final StringBuffer out = StringBuffer();
  for (final String line in noBlock.split('\n')) {
    final String t = line.trimLeft();
    if (t.startsWith('//')) continue;
    out.writeln(line);
  }
  return out.toString();
}

/// 从 `Icons.close` 往前找最近的 `IconButton(`，按**平衡括号**切出整个控件块。
///
/// **为什么不按固定字符窗口取**（2026-11-13 实测，见 g12-probe/）：
/// 原件取 `closeAt..closeAt+400`，而 DEV 在 icon 与 onPressed 之间插了 8 行解释注释，
/// 把 `confirmDiscard` 推到 453 字符之后 → **修复态假红**；
/// 窗口放到 600 以上又会把注释里的关键词吃进来 → **回退态假绿**。
/// 两个方向都错，调窗口大小无解，只能按语法结构切。
String? closeButtonBlock(String src) {
  final int closeAt = src.indexOf('Icons.close');
  if (closeAt < 0) return null;
  final int back = src.lastIndexOf('IconButton(', closeAt);
  if (back < 0) return null;
  int depth = 0;
  for (int i = back + 'IconButton'.length; i < src.length; i++) {
    final int c = src.codeUnitAt(i);
    if (c == 0x28) {
      depth++;
    } else if (c == 0x29) {
      depth--;
      if (depth == 0) return src.substring(back, i + 1);
    }
  }
  return null;
}

/// 从方法签名起点找 `{`，按**平衡大括号**切出方法体。
///
/// **为什么不按固定字符数截**：`substring(def.start, def.start + 800)` 会在方法体
/// 很短的时候把**下一个方法**里的 `confirmDiscard` 吃进来 —— 误报，等于把真 bug 放过去。
String? methodBody(String src, int defStart) {
  int open = -1;
  for (int i = defStart; i < src.length; i++) {
    final int c = src.codeUnitAt(i);
    if (c == 0x7B) {
      open = i;
      break;
    }
    if (c == 0x3B) return null; // 抽象/外部声明，没有体
  }
  if (open < 0) return null;
  int depth = 0;
  for (int i = open; i < src.length; i++) {
    final int c = src.codeUnitAt(i);
    if (c == 0x7B) {
      depth++;
    } else if (c == 0x7D) {
      depth--;
      if (depth == 0) return src.substring(open, i + 1);
    }
  }
  return null;
}

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.memory();
    await seedPet(db);
  });

  tearDown(() async {
    await db.close();
  });

  group('新建提醒页 · 左上角关闭按钮', () {
    // ── 验收第 1 条 ────────────────────────────────────────────────
    testWidgets('G1 填了标题 + 点关闭 → 弹确认框，页面不退出', (WidgetTester tester) async {
      await pumpReminderPage(tester, db);
      await openAndFillTitle(tester, '猫三联第 2 针');

      await tapCloseButton(tester);

      expectConfirmDialog(stage: 'G1 关闭按钮');
      expect(
        find.text(kNewPlanTitle),
        findsOneWidget,
        reason: 'G1：弹了框但页面已经退了，等于输入还是丢了（验收标准第 1 条）',
      );
    });

    // ── 验收第 2 条 ────────────────────────────────────────────────
    testWidgets('G2 选「继续编辑」→ 页面留存，标题原样在', (WidgetTester tester) async {
      await pumpReminderPage(tester, db);
      await openAndFillTitle(tester, '猫三联第 2 针');

      await tapCloseButton(tester);
      expectConfirmDialog(stage: 'G2 关闭按钮');
      await tapDialogAction(
        tester,
        const <String>['继续编辑', '取消'],
        stage: 'G2',
      );

      expect(
        find.text(kNewPlanTitle),
        findsOneWidget,
        reason: 'G2：选了「继续编辑」页面却退了（验收标准第 2 条）',
      );
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        '猫三联第 2 针',
        reason: 'G2：页面还在但标题被清空了，等于没保住输入',
      );
    });

    // ── 验收第 3 条 ────────────────────────────────────────────────
    testWidgets('G3 选「放弃」→ 退出，重进为空白', (WidgetTester tester) async {
      await pumpReminderPage(tester, db);
      await openAndFillTitle(tester, '猫三联第 2 针');

      await tapCloseButton(tester);
      expectConfirmDialog(stage: 'G3 关闭按钮');
      await tapDialogAction(
        tester,
        const <String>['放弃修改', '放弃', '不保存'],
        stage: 'G3',
      );

      expect(
        find.text(kNewPlanTitle),
        findsNothing,
        reason: 'G3：选了「放弃」页面没退（验收标准第 3 条）',
      );
      expect(
        find.text(kEmptyAction),
        findsOneWidget,
        reason: 'G3：退回去之后不在计划页',
      );
      expect(await planCount(db), 0, reason: 'G3：放弃不该写库');

      // 重进必须空白 —— 防「把内容缓存在 state 里，重进还带回来」这种假修复。
      await openNewPlanSheet(tester);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        isEmpty,
        reason: 'G3：重进新建页还带着上次的输入（验收标准第 3 条）',
      );
    });

    // ── 验收第 4 条 ────────────────────────────────────────────────
    testWidgets('G4 什么都没填 + 点关闭 → 直接退出，不弹窗', (WidgetTester tester) async {
      await pumpReminderPage(tester, db);
      await openNewPlanSheet(tester);

      await tapCloseButton(tester);

      expect(
        _anyConfirmVisible,
        isFalse,
        reason: 'G4：一个字没填还弹框，用户想看看这页能填什么都会被打扰（验收标准第 4 条）',
      );
      expect(
        find.text(kNewPlanTitle),
        findsNothing,
        reason: 'G4：没修改却不放行（验收标准第 4 条）',
      );
    });

    // ── 验收第 6 条 ────────────────────────────────────────────────
    testWidgets('G5 填了又删回原值 + 点关闭 → 直接退出（快照比对放行）',
        (WidgetTester tester) async {
      await pumpReminderPage(tester, db);
      await openAndFillTitle(tester, '猫三联');
      await tester.enterText(find.byType(TextField), '');
      await settle(tester);

      await tapCloseButton(tester);

      expect(
        _anyConfirmVisible,
        isFalse,
        reason: 'G5：敲了又删干净，快照与开页时一致，不该拦。'
            '这条专门挡「onChanged 触发过就置脏」那种实现（验收标准第 6 条）',
      );
      expect(find.text(kNewPlanTitle), findsNothing, reason: 'G5：应当直接退出');
    });
  });

  group('新建提醒页 · 非文本字段（口径 A 的四项快照）', () {
    // ── 验收第 5 条 · 5a ───────────────────────────────────────────
    testWidgets('G6 只点「做什么」的 chip、标题空着 + 关闭 → 仍要弹框',
        (WidgetTester tester) async {
      await pumpReminderPage(tester, db);
      await openNewPlanSheet(tester);

      await tester.tap(find.widgetWithText(CreamPillOption, '驱虫'));
      await settle(tester);

      await tapCloseButton(tester);

      expectConfirmDialog(stage: 'G6 chip 改动（5a）');
      expect(
        find.text(kNewPlanTitle),
        findsOneWidget,
        reason: 'G6：只改了 chip 也算改过，页面不该退（验收标准第 5 条）',
      );

      // 点「继续编辑」之后 chip 必须还在选中态。
      await tapDialogAction(
        tester,
        const <String>['继续编辑', '取消'],
        stage: 'G6',
      );
      expect(
        tester
            .widget<CreamPillOption>(find.widgetWithText(CreamPillOption, '驱虫'))
            .selected,
        isTrue,
        reason: 'G6：选了「继续编辑」但 chip 的选中态被冲掉了（验收标准第 5 条）',
      );
    });

    // ── 验收第 5 条 · 5b ───────────────────────────────────────────
    testWidgets('G7 只改「多久一次」+ 关闭 → 仍要弹框', (WidgetTester tester) async {
      await pumpReminderPage(tester, db);
      await openNewPlanSheet(tester);

      await tester.tap(find.widgetWithText(CreamPillOption, '每天'));
      await settle(tester);

      await tapCloseButton(tester);

      expectConfirmDialog(stage: 'G7 重复方式改动（5b）');
      expect(find.text(kNewPlanTitle), findsOneWidget,
          reason: 'G7：改了重复方式，页面不该退（验收标准第 5 条）');
      await tapDialogAction(
        tester,
        const <String>['继续编辑', '取消'],
        stage: 'G7',
      );
      expect(
        tester
            .widget<CreamPillOption>(find.widgetWithText(CreamPillOption, '每天'))
            .selected,
        isTrue,
        reason: 'G7：选「继续编辑」后「每天」的选中态没了（验收标准第 5 条）',
      );
    });

    // ── 验收第 5 条 · 5c ───────────────────────────────────────────
    testWidgets('G8 只改日期 + 关闭 → 仍要弹框', (WidgetTester tester) async {
      await pumpReminderPage(tester, db);
      await openNewPlanSheet(tester);

      final String before = readDueText(tester);

      // 日期行的 InkWell 不在 label 里，点日期文本本身。
      await tester.tap(find.textContaining(_datePattern));
      await settle(tester);
      // 硬断言，不留 skip 出口：`markTestSkipped` 会让这条降级成「假装没测」，
      // 而 `+N` 全绿里混一个 `~1`，下一个对基线的人根本不会去看那个波浪号 ——
      // 等于自己给自己发一张「第 5 条已覆盖」的假证明。
      // 如果日期选择器真弹不出来，那「只改日期」这条路就从来没被验过，应当红。
      expect(
        find.byType(DatePickerDialog),
        findsOneWidget,
        reason: 'G8 前置：日期选择器没能弹出。这不是环境问题 —— '
            '如果 widget 环境不支持，整条用例的前提就不成立，应当红而不是 skip',
      );

      // 在弹框内部点「今天」那一格（保证与默认的「明天」不同），
      // 限定 descendant 是为了不误伤页面上同名的数字。
      final String todayDay = '${DateTime.now().day}';
      final Finder dayCell = find.descendant(
        of: find.byType(DatePickerDialog),
        matching: find.text(todayDay),
      );
      expect(
        dayCell,
        findsWidgets,
        reason: '环境探针：日历格里找不到今天的日期数字 $todayDay',
      );
      await tester.tap(dayCell.first);
      await settle(tester);

      for (final String ok in const <String>['确定', 'OK']) {
        final Finder f = find.descendant(
          of: find.byType(DatePickerDialog),
          matching: find.text(ok),
        );
        if (f.evaluate().isNotEmpty) {
          await tester.tap(f.first);
          break;
        }
      }
      await settle(tester);
      expect(
        find.byType(DatePickerDialog),
        findsNothing,
        reason: '日期选择器没关掉：要么确认按钮（「确定」/「OK」）没找到，'
            '要么点了不生效。两种情况都必须红 —— 后续点击会误伤，'
            '而且「改日期」这条路等于没走到',
      );

      // 先确认日期真的变了，否则「没改却弹框」与「改了没弹框」会混在一起。
      final String after = readDueText(tester);
      expect(
        after,
        isNot(before),
        reason: '前置：选了今天但日期行没变（$before → $after），'
            '本用例就测不到「改日期」这条路',
      );

      await tapCloseButton(tester);

      expectConfirmDialog(stage: 'G8 日期改动（5c）');
      expect(find.text(kNewPlanTitle), findsOneWidget,
          reason: 'G8：改了日期，页面不该退（验收标准第 5 条）');
    });

    // ── 验收第 5 条 · 5d ───────────────────────────────────────────
    testWidgets('G9 只填标题、chip 与日期都不动 + 关闭 → 仍要弹框',
        (WidgetTester tester) async {
      await pumpReminderPage(tester, db);
      await openAndFillTitle(tester, '复查');

      await tapCloseButton(tester);

      expectConfirmDialog(stage: 'G9 仅标题（5d）');
      expect(find.text(kNewPlanTitle), findsOneWidget,
          reason: 'G9：只有标题是用户输入，仍属改过（验收标准第 5 条）');
    });
  });

  // 返回键单独一组：它走 `UnsavedChangesGuard` 的 `PopScope` →
  // `Route.popDisposition`，与关闭按钮的 `onPressed: confirmDiscard` 是两套代码。
  // 塞进「左上角关闭按钮」或「四项快照」组都会让组名撒谎。
  // 两个方向必须成对验：脏了要拦（G11），没脏要放（G11-b）——
  // 只验「脏了要拦」，过度拦截（不脏也弹框）没有任何用例能抓住。
  group('新建提醒页 · 系统返回键', () {
    testWidgets('G11 脏了 + 系统返回键 → 弹确认框，页面不退出',
        (WidgetTester tester) async {
      await pumpReminderPage(tester, db);
      await openAndFillTitle(tester, '猫三联第 2 针');

      await pressSystemBack(tester);

      expectConfirmDialog(stage: 'G11 系统返回键');
      expect(find.text(kNewPlanTitle), findsOneWidget,
          reason: 'G11：返回键把整页弹掉了（验收标准第 1 条）');
    });

    testWidgets('G11-b 什么都没动 + 系统返回键 → 直接退出，不弹框',
        (WidgetTester tester) async {
      await pumpReminderPage(tester, db);
      await openNewPlanSheet(tester);

      await pressSystemBack(tester);

      expect(
        _anyConfirmVisible,
        isFalse,
        reason: 'G11-b：一个字都没填、chip 和日期都没动，返回键却拦了一道 —— '
            '过度拦截。用户在什么都没改的页面上按返回，就该直接退',
      );
      expect(find.text(kNewPlanTitle), findsNothing,
          reason: 'G11-b：没改动时返回键应直接退出（验收标准第 4 条）');
    });
  });

  group('新建提醒页 · 不该拦截的路径', () {
    // ── 验收第 7 条 ────────────────────────────────────────────────
    testWidgets('G10 保存成功后不得二次拦截，且列表里能看到新记录',
        (WidgetTester tester) async {
      await pumpReminderPage(tester, db);
      await openAndFillTitle(tester, '猫三联第 2 针');

      await tester.tap(find.text('保存提醒'));
      await settle(tester);

      expect(
        _anyConfirmVisible,
        isFalse,
        reason: 'G10：保存成功自己退栈，却又弹「放弃修改？」—— '
            '这是把正常保存说成丢弃（验收标准第 7 条）',
      );
      expect(find.text(kNewPlanTitle), findsNothing,
          reason: 'G10：保存后应当已经退出新建页');
      expect(await planCount(db), 1,
          reason: 'G10：库里没有新增计划（种子 0 条 + 新建 1 条 = 1），保存没写进去');
      expect(
        find.text('猫三联第 2 针'),
        findsWidgets,
        reason: 'G10：回到计划页看不到刚建的这条（验收标准第 7 条）',
      );
    });
  });

  group('反假修复 · 静态断言', () {
    // ── 卡面「反证要求」的技术底座 ──────────────────────────────────
    test('G12 关闭按钮那行不许是裸 Navigator.pop()', () {
      final File f = File(kReminderSourcePath);
      expect(f.existsSync(), isTrue,
          reason: 'G12：找不到源文件 —— 路径约定变了要同步改这条断言');

      // ⚠️ 2026-11-13 修订（ACCEPT）：本判据改过两轮，十场景实测（g12-probe/
      //    g12_probe3.dart + logs/g12-scene-matrix.txt）：
      //      未剥窗口版（400 字符、注释没剥）→ 错判 4：S1 S4 S5 S6
      //      21:29 版（剥注释 + 400 窗口 + 800 字符方法体）→ 错判 2：
      //          S5 `onPressed: () async { await _onClose(); }` 假红（正则只认 `onPressed: _name(`）
      //          S8 方法引用 + 同文件另有一个方法里问了 → 假绿（800 字符把下一个方法吃进来）
      //      现版（平衡括号切块 + 块内剥注释 + 认调用也认引用 + 平衡大括号切方法体）→ 错判 0
      // 十场景含三个误报反例（S7/S8/S9）；十场景全判对才算这条判据可信。
      final String? block = closeButtonBlock(f.readAsStringSync());
      expect(block, isNotNull,
          reason: 'G12：找不到 AppBar 里的 IconButton(Icons.close) 块 —— 页面结构变了，'
              '这条静态断言必须同步改，不能默默跳过');

      final String blockCode = stripCommentLines(block!);
      // 抽方法的定义体在块外，全文查（同样剥注释）。
      final String wholeCode = stripCommentLines(f.readAsStringSync());

      // 三种合法写法都要放行：
      //   ① onPressed 里直接 await confirmDiscard(context)
      //   ② onPressed: () => Navigator.of(context).maybePop()
      //   ③ 抽成方法，方法体里问
      bool ok =
          blockCode.contains('confirmDiscard') || blockCode.contains('maybePop');

      if (!ok) {
        // 只看 onPressed 那一句到块尾，避免把 icon:/_dirty 之类无关名字算进来。
        final int opAt = blockCode.indexOf('onPressed:');
        final String expr = opAt >= 0 ? blockCode.substring(opAt) : blockCode;

        // 既认调用 `_onClose(`，也认方法引用 `_onClose,` / `_onClose }`。
        // 原件只认 `onPressed: _name(` 一种，方法引用会漏 —— 十场景里 S6 就是它漏的。
        final Set<String> tried = <String>{};
        for (final RegExpMatch m
            in RegExp(r'\b(_[A-Za-z][A-Za-z0-9_]*)\b').allMatches(expr)) {
          final String name = m.group(1)!;
          if (!tried.add(name)) continue;
          final RegExpMatch? def = RegExp(
            r'(?:Future<void>|Future<bool>|void)\s+' + RegExp.escape(name) + r'\s*\(',
          ).firstMatch(wholeCode);
          if (def == null) continue;
          final String? body = methodBody(wholeCode, def.start);
          if (body == null) continue;
          if (body.contains('confirmDiscard') || body.contains('maybePop')) {
            ok = true;
            break;
          }
        }
      }

      expect(
        ok,
        isTrue,
        reason: 'G12（反假修复）：关闭按钮仍然没经过 confirmDiscard / maybePop。'
            '只把页面包一层 UnsavedChangesGuard 过不了运行时那几条 —— '
            '`Navigator.of(context).pop()` 不查 popDisposition —— 这条静态断言把'
            '那条走不通的路再钉一遍，免得有人靠包一层就交差。',
      );
    });

    test('G13 guard 的注释承诺必须原样保留（:76-77）', () {
      final File f = File('lib/widgets/unsaved_changes_guard.dart');
      expect(f.existsSync(), isTrue, reason: 'G13：guard 文件不见了');
      final String src = f.readAsStringSync();

      // 只锁承诺本体两行。`:74` 是「弹『放弃修改？』确认框。true = 用户确认放弃。」，
      // `:75` 是空注释行 —— 它们是通用文档首行，被删不叫抹承诺。
      expect(
        src.contains('单独导出是给不经过 [UnsavedChangesGuard] 的入口用'),
        isTrue,
        reason: 'G13：承诺那行被删了 —— 把「以后要接」的说明删掉是最坏修法：'
            '下一个读代码的人会以为已经处理过了',
      );
      expect(
        src.contains('关闭按钮，它走的是自己的 onPressed，需要先问再退'),
        isTrue,
        reason: 'G13：承诺第二行被删或改写了',
      );
    });

  });

  // ── 验收第 9 条（2026-11-27 复审 FAIL 重做）────────────────────
    //
    // 实测：确认框正文 #8A7E72 on #F5E5DB = 3.22:1（AA 要 4.5:1）。
  // 修复走主题层 `dialogTheme.contentTextStyle`，因此这条不再只看主题常量
  // （那由 semantic_contrast_test 的 E2 管），而是**真的把弹窗渲染出来**，
  // 读正文 Text 最终生效的 color，再跟弹窗实际底色现算对比度 —— 主题改了但
  // 页面自己写了 TextStyle(color:) 的写法，只有这条能抓到。
  group('弹窗对比度（f85efd64 第 9 条）', () {
    testWidgets('G14 确认框正文对弹窗底色 ≥ 4.5:1（读渲染后的实际色）',
        (WidgetTester tester) async {
      await pumpReminderPage(tester, db);
      await openAndFillTitle(tester, '猫三联第 2 针');
      await tapCloseButton(tester);
      expectConfirmDialog(stage: 'G14 关闭按钮');

      // 正文：UnsavedChangesGuard 里那句「这页填的内容还没保存…」
      final Finder body = find.textContaining('还没保存');
      expect(body, findsOneWidget, reason: 'G14：确认框正文不见了');

      final Text bodyText = tester.widget<Text>(body);
      final BuildContext bodyCtx = tester.element(body);
      // 页面局部 style 没写 color → 生效值来自上层 DefaultTextStyle，
      // 也就是 AlertDialog 用 dialogTheme.contentTextStyle 铺的那层。
      final TextStyle effective =
          DefaultTextStyle.of(bodyCtx).style.merge(bodyText.style);
      final Color? fg = effective.color;
      expect(fg, isNotNull, reason: 'G14：正文色取不到，无法核对对比度');

      // 底色按实际渲染取：AlertDialog → Dialog.backgroundColor，
      // 没显式给就是主题的 surfaceContainerHigh。
      final ThemeData theme = buildAppTheme();
      final Dialog dialog = tester.widget<Dialog>(find.byType(Dialog));
      final Color bg = dialog.backgroundColor ?? theme.colorScheme.surfaceContainerHigh;

      double linearize(int channel) {
        final double s = channel / 255.0;
        return s <= 0.03928
            ? s / 12.92
            : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
      }

      double lum(Color c) {
        final int v = c.toARGB32();
        return 0.2126 * linearize((v >> 16) & 0xFF) +
            0.7152 * linearize((v >> 8) & 0xFF) +
            0.0722 * linearize(v & 0xFF);
      }

      final double a = lum(fg!);
      final double b = lum(bg);
      final double ratio = (a > b ? a + 0.05 : b + 0.05) /
          (a > b ? b + 0.05 : a + 0.05);

      expect(
        ratio,
        greaterThanOrEqualTo(4.5),
        reason: 'G14：确认框正文 ${fg.toARGB32().toRadixString(16)} on '
            '${bg.toARGB32().toRadixString(16)} 只有 '
            '${ratio.toStringAsFixed(2)}:1（验收第 9 条要求 ≥ 4.5:1）',
      );
      // 3.22:1 是修前实测值 —— 现在必须不是它，防止「改了主题但被局部覆盖」。
      expect(ratio, isNot(closeTo(3.22, 0.05)));
    });
  });
}
