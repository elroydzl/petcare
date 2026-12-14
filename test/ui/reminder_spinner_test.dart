import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/reminders/data/reminder_repository.dart';
import 'package:petcare/features/reminders/presentation/reminder_page.dart';
import 'package:petcare/providers.dart';

/// 卡 `60ac9589`：两处 spinner 被压成横线（`reminder_page.dart:424` 与 `:908`）。
///
/// 两处都是把 **TextStyle 的行高倍数当 dp 填进了 SizedBox**：
///   - `:424` `SizedBox(width: 16, height: 1.45)` —— `_PlanCardState._actionButton` 的 `_busy` 态
///   - `:908` `SizedBox(width: 18, height: 1.6)` —— `_NewPlanSheetState` 保存按钮的 `_saving` 态
///
/// 三组用例，各管一件事：
///   A 组：证明 bug 现在就存在（抓 `_saving` / `_busy` 的中间态，量真实渲染尺寸）
///   B 组：守卫 —— 扫 lib/ 全部 `SizedBox`，带 child 且某轴 < 8 必须 0 处
///   C 组：给守卫自己上保险 —— 不许把 `TextStyle(height: 1.6)` 误判成 offender
///
/// 为什么 B 组要区分「带 child」：
///   全仓 `SizedBox` 里有 95 处 `height: 2/3/4/6` 的**纯间距**（无 child），那是
///   正当的排版留白，不是 bug。把它们一起判红，等于让守卫一出生就是红的，
///   下次真红的时候没人信。真正会「压扁控件」的是**带 child** 的那一类。
///
/// 为什么不做 golden：golden 里字体退化成 Ahem 方块，尺寸虽准但跨平台像素比对
/// 只出假阳性（同 `test/ui/home_icon_golden_test.dart` 的注释）。
void main() {
  // ───────────────────────── 共用的状态钉 ─────────────────────────

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<AppDatabase> openDb() async => AppDatabase.memory();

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

  Future<String> seedPlan(
    AppDatabase db, {
    String title = '猫三联第 2 针',
    required DateTime dueAt,
  }) async {
    final int at = DateTime.now().millisecondsSinceEpoch;
    const String id = 'plan-1';
    await db.into(db.plans).insert(
          PlansCompanion.insert(
            id: id,
            petId: 'pet-1',
            kind: 'vaccine',
            title: title,
            nextDueAt: dueAt.millisecondsSinceEpoch,
            repeatRule: const Value<String?>('once'),
            createdAt: at,
            updatedAt: at,
          ),
        );
    return id;
  }

  DateTime todayAt(int hour) {
    final DateTime now = DateTime.now();
    return DateTime(now.year, now.month, now.day, hour);
  }

  Future<void> pumpPage(
    WidgetTester tester,
    AppDatabase db, {
    ReminderRepository? repo,
  }) async {
    // 画布够高，让「今天」那张卡完整落在首屏，不用滚动。
    tester.view.physicalSize = const Size(1740, 3000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          if (repo != null) reminderRepositoryProvider.overrideWithValue(repo),
        ],
        child: const MaterialApp(home: ReminderPage()),
      ),
    );
    await settle(tester);
  }

  // ═══════════════════════ A 组：证明 bug 存在 ═══════════════════════

  // 本组证明的是「中间态真的会被压扁」这件事本身。红窗已于 2026-11-13 21:02
  // 随 `reminder_page.dart` 修复关闭，现在全绿；若将来 spinner 又被压扁，本组会重新变红。
  group('A 中间态真实渲染尺寸', () {
    testWidgets('A1 保存中 spinner 的高度 >= 16（`:908` 修复前是 1.6）',
      (WidgetTester tester) async {
      final AppDatabase db = (await tester.runAsync(openDb))!;
      addTearDown(db.close);
      final ReminderRepository repo = _HangingRepo(db);

      await tester.runAsync(() async {
        await seedPet(db);
        await seedPlan(db, dueAt: todayAt(20));
      });

      await pumpPage(tester, db, repo: repo);

      // 前提：有宠物且有计划，FAB 才在（showFab = petCount > 0 && hasAnyPlan）。
      expect(find.byType(FloatingActionButton), findsOneWidget,
          reason: '前提不成立：FAB 没出现，后面的步骤全部无效');

      await tester.tap(find.byType(FloatingActionButton));
      await settle(tester);

      // 进入「新建提醒」页。
      expect(find.text('新建提醒'), findsOneWidget,
          reason: '前提不成立：没进到新建提醒页');

      // 标题输入框按 hintText 定位：FUT-004 之后表单里多了「每隔 X 小时」的
      // 数字输入框，`find.byType(TextField)` 不再唯一。
      final Finder titleField =
          find.widgetWithText(TextField, '例如：猫三联第 2 针');
      expect(titleField, findsOneWidget,
          reason: '前提不成立：找不到标题输入框');
      await tester.enterText(titleField, '猫三联第 2 针');
      await tester.pump();

      // 填了标题，canSave = true，按钮可点。
      final Finder saveBtn = find.widgetWithText(FilledButton, '保存提醒');
      expect(saveBtn, findsOneWidget, reason: '前提不成立：没找到「保存提醒」按钮');
      await tester.tap(saveBtn);
      await tester.pump(); // 一帧即可：setState(_saving = true) 已生效，createPlan 挂着不返回

      final Finder spinner = find.byType(CircularProgressIndicator);
      expect(spinner, findsOneWidget,
          reason: '点了保存但没有 spinner —— _saving 没生效或按钮已换回文字');

      final Size size = tester.getSize(spinner);
      expect(
        size.height,
        greaterThanOrEqualTo(16),
        reason: '保存中 spinner 只有 ${size.height}dp 高（SizedBox height 被填成了行高倍数 1.6），'
            '环形被压成一条横线，用户会以为卡死、不知道保存有没有生效。'
            '源码位置：lib/features/reminders/presentation/reminder_page.dart:908',
      );

      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('A2 计划卡忙碌态 spinner 的高度 >= 16（`:424` 修复前是 1.45）',
        (WidgetTester tester) async {
      final AppDatabase db = (await tester.runAsync(openDb))!;
      addTearDown(db.close);
      final ReminderRepository repo = _HangingRepo(db);

      await tester.runAsync(() async {
        await seedPet(db);
        // 今天的计划 → _PlanCard(isToday: true) → 按钮文案「完成」→ _done() → _busy = true
        await seedPlan(db, dueAt: todayAt(20));
      });

      await pumpPage(tester, db, repo: repo);

      final Finder doneBtn = find.widgetWithText(FilledButton, '完成');
      expect(doneBtn, findsOneWidget,
          reason: '前提不成立：今天那张卡上的「完成」按钮没出现（计划日期或分组有问题）');

      await tester.tap(doneBtn);
      await tester.pump(); // 一帧：setState(_busy = true) 已生效，complete 挂着不返回

      final Finder spinner = find.byType(CircularProgressIndicator);
      expect(spinner, findsOneWidget,
          reason: '点了完成但按钮没有换成 spinner —— _busy 没生效');

      final Size size = tester.getSize(spinner);
      expect(
        size.height,
        greaterThanOrEqualTo(16),
        reason: '忙碌态 spinner 只有 ${size.height}dp 高（SizedBox height 被填成了行高倍数 1.45），'
            '环形被压成一条横线。提醒列表是高频页面，这处触发次数比保存按钮还多。'
            '源码位置：lib/features/reminders/presentation/reminder_page.dart:424',
      );

      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  // ═══════════════════════ B 组：守卫测试 ═══════════════════════

  group('B 守卫：lib/ 下带 child 的 SizedBox 不许有 < 8 的轴', () {
    test('B1 逐处列出 offender（有 offender 时逐处报出文件:行与尺寸）', () {
      final List<SizedBoxOffender> offenders = scanLibForSizedBoxOffenders();
      final String detail = offenders
          .map((SizedBoxOffender o) => '  ${o.path}:${o.line}  ${o.describe}')
          .join('\n');
      expect(
        offenders,
        isEmpty,
        reason: '疑似把 TextStyle 的行高倍数填进了 SizedBox 的 dp 值。'
            '这类写法不会编译报错（1.6 是合法 double），只会把里面的控件压扁：\n$detail',
      );
    });

    test('B2 offender 总数必须 = 0（不按文件白名单，防止第 3 处被漏掉）', () {
      // 刻意不写「允许 reminder_page.dart 出现 2 次」这种白名单：
      // 白名单只认得今天这两处，将来谁在别的文件里再填一个 1.6 就漏了。
      expect(scanLibForSizedBoxOffenders().length, 0);
    });

    test('B3 扫描器本身有效：跨行 / 带 child 的写法必须被抓到（防「永远返回空」）', () {
      // 一个永远返回空列表的守卫测试，比没有守卫更糟 —— 它给的是虚假安全感。
      const String multiLine = '''
Widget build() => SizedBox(
  width: 18,
  height: 1.6,
  child: CircularProgressIndicator(strokeWidth: 2),
);
''';
      final List<SizedBoxOffender> hits = scanSizedBoxSource(multiLine);
      expect(hits, hasLength(1), reason: '跨行写法的 offender 没被抓到，扫描器有 bug');
      expect(hits.single.describe, contains('1.6'));

      // 无 child 的纯间距不算 offender（正当留白）。
      const String spacer = 'const SizedBox(height: 6),';
      expect(scanSizedBoxSource(spacer), isEmpty,
          reason: '纯间距被误判成 offender —— 全仓有 95 处这种写法，误判会让守卫一出生就红');

      // 尺寸合法的不算。
      const String fine = 'SizedBox(width: 56, height: 32, child: Text("x"))';
      expect(scanSizedBoxSource(fine), isEmpty);

      // shrink / expand 没有尺寸参数，必须安全跳过。
      expect(scanSizedBoxSource('const SizedBox.shrink()'), isEmpty);
      expect(scanSizedBoxSource('const SizedBox.expand()'), isEmpty);
    });

    test('B4 参数里夹注释行也必须抓到（本卡回退验证时踩到的真实盲区）', () {
      // 2026-11-13 反证时 DEV 把 height 改回 1.6，同时留了一行解释注释在
      // `height:` 上方。当时的扫描器用 `^\s*height` 匹配「整个顶层参数」，
      // 参数开头是 `\n  // 注释\n  height: 1.6`，`^\s*` 吃不下 `//`，
      // 于是这一处**静默漏报** —— 守卫只报了 1 处而不是 2 处。
      //
      // 这不是理论边界：把解释写在尺寸参数上方是很自然的写法，DEV 自己就这么干了。
      // 现在 `_firstCodeLine` 会跳过前导空行与 `//` 注释、并剥掉 `/* */`，
      // 以下三种形态都必须被抓到。
      const String lineCommentBefore = '''
Widget build() => SizedBox(
  width: 18,
  // 1.6 是行高倍数，不是盒子高度
  height: 1.6,
  child: CircularProgressIndicator(),
);
''';
      expect(scanSizedBoxSource(lineCommentBefore), hasLength(1),
          reason: 'height 上方有 // 注释行时漏报了 —— 这正是反证时踩到的形态');

      const String blockCommentBefore = '''
Widget build() => SizedBox(
  width: 18,
  /* 行高倍数误填 */ height: 1.6,
  child: CircularProgressIndicator(),
);
''';
      expect(scanSizedBoxSource(blockCommentBefore), hasLength(1),
          reason: '同行块注释挡住 height: 时漏报了');

      // 反向：注释里提到 height 但真实参数合法，不许误报。
      const String commentMentionsHeight = '''
Widget build() => SizedBox(
  width: 18,
  // 注意别写成 height: 1.6 那种行高倍数
  height: 18,
  child: CircularProgressIndicator(),
);
''';
      expect(scanSizedBoxSource(commentMentionsHeight), isEmpty,
          reason: '注释里的 height 被当成真实参数了 —— 这会让守卫对合法代码报红');
    });
  });

  // ═══════════════════════ C 组：不许误伤 ═══════════════════════

  group('C 守卫不许误伤 TextStyle 的行高', () {
    test('C1 lib/ 里 TextStyle 的行高倍数原样存活（不是 0，也没被改小）', () {
      final Map<String, int> perFile = countTextStyleHeightsUnderTwo();
      final int total = perFile.values.fold<int>(0, (int a, int b) => a + b);

      // 锁定当前基线：90 处 TextStyle 顶层 height < 2（行高倍数 1.1–1.75）。
      // 这些是排版参数，不是 dp，本来就不该被本卡碰。
      //
      // 2026-11-22 基线 86 → 90：新增的 4 处都是**新增段落文本**的行高，不是改动老行高 ——
      // settings_page 的恢复失败页/部分成功页 3 处 height 1.6，today_page 的老年提示条 1 处 1.5。
      // 同日晚 90 → 91：medication_page 的剂量卡建议行（`ex.advice`）1 处 height 1.6，
      // 是批次 4 第 7 项让可行分支也渲染建议（原先只在不行为分支里渲染）。
      // 2026-11-23 91 → 92：settings_page 导出弹窗新增 1 处 height 1.6（加密口径说明段），
      // 同样是新增段落文本，不是改动老行高；导出改密文后必须告诉用户「拷出去打不开」。
      // 2026-11-23 92 → 102：新增 senior_zone_page.dart（老年专区）10 处段落文本行高，
      // 全是新文件的行高，老文件一处未动 —— 下面 per-file 断言仍钉着 timeline_page = 3。
      // 老文件的每文件计数断言（下面那条 timeline_page = 3）保持不动，正是为了证明「只加了新的」。
      // 2026-11-24 102 → 90：剂量换算与红线整块删除（compute_dose.dart /
      // redline.dart），随之消失的段落文本行高 12 处（红线屏、算式折叠、
      // 规格提示等）。**减少不是放宽** —— 少的是被删掉的界面，没有一处
      // 是把 height 改小或删掉来凑数；per-file 断言仍在。
      // 2026-11-25 90 → 94：两个分支各自新增段落行高，并起来按实测核对 ——
      // turn 26 数到 91（档案页老年提示弹窗正文 1 处），
      // turn 27 数到 93（all_records_page 的 2 处说明段 + quick_log_sheet 的状态行 1 处），
      // 两者互不重叠，合并后 90 + 1 + 3 = 94（`grep -rn 'height: 1\.[0-9]' lib/` = 94）。
      // 仍是「只加新的」：老文件一处未动，per-file 断言（timeline_page = 3）照旧。
      // 2026-11-26 94 → 98：新增 analytics_stats_page.dart（本地统计页）4 处段落文本
      // 行高（北极星口径说明、统计周区间、两个分组的说明段），全是新文件的行高，
      // 老文件一处未动（`grep -rn 'height: 1\.[0-9]' lib/` = 98）。
      // 2026-11-27 98 → 99：app_theme 新增 `dialogTheme.contentTextStyle`
      // （height 1.6）—— 弹窗正文的行高原先写在 unsaved_changes_guard 的局部
      // style 里（那处仍在，本卡没删），主题再补一条是为了让所有 AlertDialog
      // 正文统一走同一个色与行高。仍属「只加新的」，没有一处行高被改小。
      // 2026-11-27 99 → 102：S13 双密钥（分支 fix/s13-two-keys）在 settings_page
      // 新增「备份口令」两个弹窗的段落文本 3 处 height 1.6（口令说明段、
      // 弹窗正文、错误提示），全是新弹窗的行高，老文件一处未动。
      // 两侧是两条独立分支各加各的新行高（app_theme +1、settings_page +3），
      // 合并后按实测核对：98 + 1 + 3 = 102
      // （`grep -rn 'height: 1\.[0-9]' lib/` = 102，settings_page = 16）。
      // 2026-12-02 102 → 104：卡 f6392016（喂食提醒并入 plans）在 feeding_page
      // 新增「喂食提醒」区块的 2 处段落文本行高（区块说明段 1.5、空态说明段 1.5），
      // 都是新段落，没有一处老行高被改小或删掉；per-file 断言照旧。
      // 2026-12-03 104 → 105：卡 29cec845（FUT-004 一天多个提醒时刻）在
      // reminder_page 的「一天里提醒几次」区块加了一处段落说明文本 height: 1.6
      // （「间隔从第一个时间起算，只在当天内生成……」），同样是新增段落，
      // 老文件一处未动（`grep -rn 'height: 1\.[0-9]' lib/` = 105）。
      // 2026-12-04 105 → 106：卡「修 e2e 问题轮」在 settings_page 的
      // 「导出全部数据」改写里新增 1 处段落文本行高（SAF 成功提示 1.6），
      // 兜底分支里那条 1.5 的路径文字替换了同位置的旧行，净增 1。
      // 都是新增/替换段落本身，老行高一处未改小、未删除；同卡的其余 7 条
      // 修复（含 today_page 名字与底部留白）一行 TextStyle 都没动。
      expect(total, 106,
          reason: 'TextStyle 行高数量变了。本卡只该改两处 SizedBox 的 dp，'
              '不该动任何 TextStyle。若确实需要调整行高，请同步更新本断言的基线。');

      // 具体点名：timeline_page.dart:308 的 `height: 1.45` 必须还在。
      expect(perFile['lib/features/timeline/presentation/timeline_page.dart'], 3,
          reason: 'timeline_page.dart 的 TextStyle 行高数量变了');
    });

    test('C2 扫描器扫到 TextStyle 里的 height 必须不报 offender', () {
      // 这是给守卫测试自己上的保险：一个会误报的守卫，下次红的时候没人信。
      const String onlyTextStyle = '''
Text(
  '说明',
  style: const TextStyle(fontSize: 12, height: 1.6, color: Color(0xFF3D3229)),
)
''';
      expect(scanSizedBoxSource(onlyTextStyle), isEmpty,
          reason: 'TextStyle 里的 height 被当成 SizedBox 的尺寸 —— 扫描器扫过头了');

      // 反过来：SizedBox 里嵌一个 TextStyle，只该报外层那一处。
      const String nested = '''
SizedBox(
  width: 18,
  height: 1.6,
  child: Text('x', style: TextStyle(height: 1.6)),
)
''';
      final List<SizedBoxOffender> hits = scanSizedBoxSource(nested);
      expect(hits, hasLength(1),
          reason: '嵌套写法应只报外层的 SizedBox 一处，实际报了 ${hits.length} 处');
    });
  });
}

// ═══════════════════════ 扫描器（纯函数，可在用例里直接测） ═══════════════════════

/// 把仓库方法的返回钉成「永不完成」，这样 `_saving` / `_busy` 会真的停在 true。
///
/// 这是 A 组能成立的前提：`_saving = true` 只在 `await repo.createPlan(...)`
/// 期间存在，drift 在内存库上几毫秒就返回，正常情况下抓不到。
/// 不用 `tester.runAsync` —— 那样会放行真实 I/O，状态窗口反而更短、更不确定。
class _HangingRepo extends ReminderRepository {
  _HangingRepo(super.db);

  final Completer<String> _create = Completer<String>();
  final Completer<DateTime?> _complete = Completer<DateTime?>();

  @override
  Future<String> createPlan({
    required String petId,
    required String kind,
    required String title,
    required DateTime dueAt,
    String? repeatRule,
    List<int> timesOfDay = const <int>[],
    DateTime? now,
  }) =>
      _create.future;

  @override
  Future<DateTime?> complete(String planId, {DateTime? now}) => _complete.future;
}

/// 一处 offender：`SizedBox` 带 `child`，且 `height` / `width` 里至少一个 < 8。
class SizedBoxOffender {
  const SizedBoxOffender({
    required this.path,
    required this.line,
    required this.describe,
  });

  final String path;
  final int line;
  final String describe;

  @override
  String toString() => '$path:$line  $describe';
}

/// 扫 lib/ 全部 `.dart`，返回 offender。工作目录 = 包根（`flutter test` 的默认 cwd）。
List<SizedBoxOffender> scanLibForSizedBoxOffenders() {
  final List<SizedBoxOffender> all = <SizedBoxOffender>[];
  final Directory lib = Directory('lib');
  if (!lib.existsSync()) {
    fail('找不到 lib/ 目录。flutter test 的工作目录应当是包根。');
  }
  for (final FileSystemEntity e in lib.listSync(recursive: true)) {
    if (e is! File || !e.path.endsWith('.dart')) {
      continue;
    }
    final String path = e.path.replaceAll(r'\', '/');
    all.addAll(scanSizedBoxSource(File(path).readAsStringSync(), path: path));
  }
  all.sort((SizedBoxOffender a, SizedBoxOffender b) {
    final int byPath = a.path.compareTo(b.path);
    return byPath != 0 ? byPath : a.line.compareTo(b.line);
  });
  return all;
}

/// 单文件扫描。
///
/// 三个必须做对的地方：
///   1. **必须按平衡括号切块**。`SizedBox\([^)]*?(height|width):` 这种写法在
///      跨行 + 带 child 的形态上会停在 `child:` 里第一个 `)`，把尺寸漏掉 ——
///      而跨行带 child 正是 bug 的实际形态（`:908` 就是）。
///   2. **只看顶层参数**。`height:` 出现在嵌套的 `TextStyle(...)` 里是行高倍数，
///      不是尺寸；按整块字符串 `contains('height:')` 会把 86 处行高全部误报。
///   3. **只判带 child 的**。无 child 的 `SizedBox(height: 6)` 是正当留白，
///      全仓 95 处，判它们等于让守卫一出生就红。
List<SizedBoxOffender> scanSizedBoxSource(String src, {String path = '<inline>'}) {
  final List<SizedBoxOffender> out = <SizedBoxOffender>[];
  // 命名构造器（`.shrink` / `.expand` / `.fromSize` / `.square` …）也要进块解析，
  // 但**不列白名单**：白名单等于「今天的构造器清单」，将来 Flutter 新增构造器时
  // 会诱导人「再加一个跳过项」，而正确姿态是让解析器对新构造器默认保守 ——
  // 解析不出 height/width 就当没有尺寸约束，不报。实测：去掉白名单后
  // `.shrink` / `.expand` / `.fromSize` 三者行为完全不变（真实 lib 全量对跑，
  // offender 都是 2，有差异的文件 0）。
  //
  // 已知盲区（2026-11-13 登记）：`.square(dimension: X)` 用 `dimension:` 而非
  // `height:`/`width:`，解析出的 h/w 均为 null → 不报。当前全仓零命中，
  // 若将来 lib/ 出现 `.square`，必须同步扩扫描器。
  final RegExp head = RegExp(r'\bSizedBox\s*(?:\.[a-zA-Z]+\s*)?\(');

  for (final RegExpMatch m in head.allMatches(src)) {
    final int open = m.end - 1; // 指向 '('
    final int close = _matchingParen(src, open);
    if (close < 0) {
      continue;
    }
    final String inner = src.substring(open + 1, close);

    double? h;
    double? w;
    bool hasChild = false;

    for (final String arg in _topLevelArgs(inner)) {
      // 参数常常是「若干注释行 + 一行代码」。DEV 把解释注释写在尺寸参数上方
      // 是常见写法（本卡回退验证时就这么写了，导致漏检 —— 见 B4）。
      // `^\s*` 匹配不到注释行，所以先跳过前导空行与注释行，再取第一条代码行。
      final String code = _firstCodeLine(arg);
      final Match? mh =
          RegExp(r'^height\s*:\s*([0-9]+(?:\.[0-9]+)?)\b').firstMatch(code);
      if (mh != null) {
        h = double.parse(mh.group(1)!);
        continue;
      }
      final Match? mw =
          RegExp(r'^width\s*:\s*([0-9]+(?:\.[0-9]+)?)\b').firstMatch(code);
      if (mw != null) {
        w = double.parse(mw.group(1)!);
        continue;
      }
      if (RegExp(r'^child\s*:').hasMatch(code)) {
        hasChild = true;
      }
    }

    if (!hasChild) {
      continue;
    }
    final bool badH = h != null && h < 8;
    final bool badW = w != null && w < 8;
    if (!badH && !badW) {
      continue;
    }

    final int line = '\n'.allMatches(src.substring(0, m.start)).length + 1;
    final List<String> parts = <String>[
      if (w != null) 'width: $w',
      if (h != null) 'height: $h',
      'child',
    ];
    out.add(SizedBoxOffender(path: path, line: line, describe: parts.join(', ')));
  }
  return out;
}

/// 从 `open` 处的 `(` 出发，返回配对 `)` 的下标；找不到返回 -1。
int _matchingParen(String src, int open) {
  int depth = 0;
  for (int i = open; i < src.length; i++) {
    final int c = src.codeUnitAt(i);
    if (c == 0x28) {
      depth++;
    } else if (c == 0x29) {
      depth--;
      if (depth == 0) {
        return i;
      }
    }
  }
  return -1;
}

/// 取参数的第一条「代码行」：跳过空行、`//` 行注释，并剥掉 `/* */` 块注释。
/// 参数写成 `\n  // 注释\n  height: 1.6` 时，直接 `^\s*height` 是匹配不到的 ——
/// 这不是理论边界，本卡的回退验证就踩到了（DEV 保留注释、只改数值 → 守卫漏报）。
String _firstCodeLine(String arg) {
  String s = arg.replaceAll(RegExp(r'/\*[\s\S]*?\*/'), ' ');
  for (final String line in s.split('\n')) {
    final String t = line.trim();
    if (t.isEmpty || t.startsWith('//')) {
      continue;
    }
    return t;
  }
  return '';
}

/// 按 depth 0 的逗号切出顶层参数。括号 / 中括号 / 花括号内的逗号不算分隔。
List<String> _topLevelArgs(String inner) {
  final List<String> parts = <String>[];
  int depth = 0;
  int start = 0;
  for (int i = 0; i < inner.length; i++) {
    final int c = inner.codeUnitAt(i);
    if (c == 0x28 || c == 0x5B || c == 0x7B) {
      depth++;
    } else if (c == 0x29 || c == 0x5D || c == 0x7D) {
      depth--;
    } else if (c == 0x2C && depth == 0) {
      parts.add(inner.substring(start, i));
      start = i + 1;
    }
  }
  parts.add(inner.substring(start));
  return parts;
}

/// 统计 lib/ 下 `TextStyle` 顶层 `height` < 2 的处数（按文件）。
/// 用来锁住「本卡不该动任何 TextStyle」这条边界。
Map<String, int> countTextStyleHeightsUnderTwo() {
  final Map<String, int> per = <String, int>{};
  final Directory lib = Directory('lib');
  for (final FileSystemEntity e in lib.listSync(recursive: true)) {
    if (e is! File || !e.path.endsWith('.dart')) {
      continue;
    }
    final String path = e.path.replaceAll(r'\', '/');
    final String src = File(path).readAsStringSync();
    final RegExp head = RegExp(r'\bTextStyle\s*\(');
    for (final RegExpMatch m in head.allMatches(src)) {
      final int open = m.end - 1;
      final int close = _matchingParen(src, open);
      if (close < 0) {
        continue;
      }
      for (final String arg in _topLevelArgs(src.substring(open + 1, close))) {
        final Match? mh = RegExp(r'^\s*height\s*:\s*([0-9]+(?:\.[0-9]+)?)\b').firstMatch(arg);
        if (mh != null) {
          final double v = double.parse(mh.group(1)!);
          if (v < 2) {
            per[path] = (per[path] ?? 0) + 1;
          }
          break;
        }
      }
    }
  }
  return per;
}
