import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/theme/app_theme.dart';

/// A11Y-02：语义色底上的前景色对比度。
///
/// 改前：主按钮/FAB/确认按钮一律用白字压在品牌橙上 = 2.09:1，
/// 五个语义色（brand/success/warn/danger/info）没有一个过 WCAG AA 的 4.5:1。
/// 改法：五个底色一个不动，只把压在上面的白字换成 [T.onSemantic]。
///
/// 这套用例干三件事：
///   1. 把「白字有多差」锁成数字 —— 防止有人以后又把白字加回来还觉得没问题；
///   2. 把「深字达标」锁成数字 —— 用 WCAG 官方公式现算，不抄常量；
///   3. 扫描 lib/ 下所有白字，只允许出现在深色底上 —— 白名单写清理由。
///
/// 不测 golden：golden 里字体退化成 Ahem 方块，颜色虽然准但跨平台像素比对
/// 只会假阳性（同 test/ui/home_icon_golden_test.dart 的注释）。
void main() {
  // ── WCAG 2.x 相对亮度与对比度 ──
  // 公式：L = 0.2126R + 0.7152G + 0.0722B（R/G/B 先做 sRGB 线性化）
  //      ratio = (L亮 + 0.05) / (L暗 + 0.05)
  double linearize(int channel) {
    final double s = channel / 255.0;
    return s <= 0.03928
        ? s / 12.92
        : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
  }

  double luminance(Color c) {
    final int r = (c.toARGB32() >> 16) & 0xFF;
    final int g = (c.toARGB32() >> 8) & 0xFF;
    final int b = c.toARGB32() & 0xFF;
    return 0.2126 * linearize(r) +
        0.7152 * linearize(g) +
        0.0722 * linearize(b);
  }

  double contrast(Color fg, Color bg) {
    final double a = luminance(fg);
    final double b = luminance(bg);
    final double hi = a > b ? a : b;
    final double lo = a > b ? b : a;
    return (hi + 0.05) / (lo + 0.05);
  }

  /// 五个语义底色。它们是品牌资产，本卡一个都不许动 —— 见下面的 A1。
  final Map<String, Color> semanticBackgrounds = <String, Color>{
    'brand': T.brand,
    'success': T.success,
    'warn': T.warn,
    'danger': T.danger,
    'info': T.info,
  };

  group('A 语义底色上的前景色', () {
    test('A1 五个语义底色本卡不许改动（改了就是换了品牌色）', () {
      expect(T.brand.toARGB32(), 0xFFF2A15E);
      expect(T.success.toARGB32(), 0xFF7FB98A);
      expect(T.warn.toARGB32(), 0xFFE0A34B);
      expect(T.danger.toARGB32(), 0xFFD9756B);
      expect(T.info.toARGB32(), 0xFF8FA9C0);
    });

    test('A2 白字压在这五个底色上全部不达标（这就是要改的理由）', () {
      const Map<String, double> whiteBefore = <String, double>{
        'brand': 2.09,
        'success': 2.28,
        'warn': 2.21,
        'danger': 3.13,
        'info': 2.44,
      };
      semanticBackgrounds.forEach((String name, Color bg) {
        final double ratio = contrast(Colors.white, bg);
        expect(
          ratio,
          lessThan(4.5),
          reason: '$name 上的白字对比度 $ratio:1 竟然达标了？'
              '若底色被改动，请先确认是不是误改了品牌色',
        );
        // 与卡面给的数字对齐，精度 0.02 足够（卡面是四位小数四舍五入）
        expect(ratio, closeTo(whiteBefore[name]!, 0.02),
            reason: '$name 白字实测 $ratio:1，与卡面 ${whiteBefore[name]}:1 不一致');
      });
    });

    test('A3 换成 T.onSemantic 后全部过 4.5:1', () {
      const Map<String, double> darkAfter = <String, double>{
        'brand': 7.75,
        'success': 7.12,
        'warn': 7.35,
        'danger': 5.18,
        'info': 6.65,
      };
      semanticBackgrounds.forEach((String name, Color bg) {
        final double ratio = contrast(T.onSemantic, bg);
        expect(ratio, greaterThanOrEqualTo(4.5),
            reason: '$name 上的深字只有 $ratio:1');
        expect(ratio, closeTo(darkAfter[name]!, 0.02),
            reason: '$name 深字实测 $ratio:1，与卡面 ${darkAfter[name]}:1 不一致');
      });
    });

    test('A4 T.onSemantic 是新色，不是复用 T.ink', () {
      expect(T.onSemantic.toARGB32(), 0xFF2A1E14);
      expect(T.onSemantic.toARGB32(), isNot(T.ink.toARGB32()),
          reason: 'ink 压 danger 只有 3.98:1，会掉出 AA，不能顶替');
      // 顺带把「为什么不能用 ink」也锁住
      expect(contrast(T.ink, T.danger), lessThan(4.5));
    });
  });

  group('B 主题层把改动传导到所有主按钮', () {
    testWidgets('B1 FilledButton 的默认前景色是 T.onSemantic', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () {},
                child: const Text('保存'),
              ),
            ),
          ),
        ),
      );
      for (int i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }

      final FilledButton button = tester.widget<FilledButton>(
        find.byType(FilledButton),
      );
      final ButtonStyle? style = button.style;
      // 按钮自己没写 style 时，前景色来自 filledButtonTheme
      expect(style?.foregroundColor, isNull,
          reason: '这里刻意不写 style，测的就是主题默认值');

      final BuildContext ctx = tester.element(find.byType(FilledButton));
      final Color? resolved = FilledButtonTheme.of(ctx)
          .style
          ?.foregroundColor
          ?.resolve(<WidgetState>{});
      expect(resolved?.toARGB32(), T.onSemantic.toARGB32());
    });

    test('B2 ColorScheme 的 onPrimary / onError 同步到 T.onSemantic', () {
      final ThemeData theme = buildAppTheme();
      expect(theme.colorScheme.onPrimary.toARGB32(), T.onSemantic.toARGB32());
      expect(theme.colorScheme.onError.toARGB32(), T.onSemantic.toARGB32());
      // 错误底色本身没动
      expect(theme.colorScheme.error.toARGB32(), T.danger.toARGB32());
    });

    testWidgets('B3 SegmentedButton 选中态可区分，且前景色达标', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: Center(
              child: SegmentedButton<String>(
                segments: const <ButtonSegment<String>>[
                  ButtonSegment<String>(value: 'a', label: Text('选中')),
                  ButtonSegment<String>(value: 'b', label: Text('未选中')),
                ],
                selected: const <String>{'a'},
                onSelectionChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      for (int i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }

      final BuildContext ctx = tester.element(find.byType(SegmentedButton<String>));
      final ButtonStyle? style = SegmentedButtonTheme.of(ctx).style;
      expect(style, isNotNull, reason: '分段按钮的样式必须来自主题，不许各页自己写');

      const Set<WidgetState> on = <WidgetState>{WidgetState.selected};
      const Set<WidgetState> off = <WidgetState>{};

      // 1) 对比度：两种状态的前景色都必须过 4.5:1。
      final Color fgOn = style!.foregroundColor!.resolve(on)!;
      final Color fgOff = style.foregroundColor!.resolve(off)!;
      final Color bgOn = style.backgroundColor!.resolve(on)!;
      final Color bgOff = style.backgroundColor!.resolve(off)!;
      expect(contrast(fgOn, bgOn), greaterThanOrEqualTo(4.5),
          reason: '选中态前景色 on 底色只有 ${contrast(fgOn, bgOn)}:1');
      expect(contrast(fgOff, bgOff), greaterThanOrEqualTo(4.5),
          reason: '未选中态前景色 on 底色只有 ${contrast(fgOff, bgOff)}:1');

      // 2) 状态可区分 —— 这条比对比度更根本：为了凑对比度把两种状态
      //    改成同一个色值，等于把「选中」这个功能删了。
      final Color sideOn = style.side!.resolve(on)!.color;
      final Color sideOff = style.side!.resolve(off)!.color;
      expect(
        bgOn.toARGB32() != bgOff.toARGB32() ||
            sideOn.toARGB32() != sideOff.toARGB32(),
        isTrue,
        reason: '选中与未选中在底色和边框上完全一致，用户看不出自己选了哪个。'
            '状态区分不能为了对比度被牺牲掉',
      );
    });
  });

  group('C 禁用态豁免，但必须真的有 onPressed: null', () {
    testWidgets('C1 禁用按钮前景色保持 T.ink3（视觉上要退后）', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: Center(
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFE9DFD2),
                  foregroundColor: T.ink3,
                ),
                onPressed: null,
                child: const Text('保存提醒'),
              ),
            ),
          ),
        ),
      );
      for (int i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      final FilledButton button = tester.widget<FilledButton>(
        find.byType(FilledButton),
      );
      expect(button.onPressed, isNull,
          reason: 'WCAG 1.4.3 只豁免 inactive 控件；onPressed 非 null 就是可点，'
              '必须按 4.5:1 处理');
      // 禁用态 ink3 on #E9DFD2 只有 1.57:1 —— 这是刻意的，不是缺陷
      expect(
        contrast(T.ink3, const Color(0xFFE9DFD2)),
        closeTo(1.57, 0.02),
      );
    });
  });

  group('D lib/ 下不许再有新的语义色白字', () {
    /// 白名单：文件路径 → 该文件允许出现的最大次数。
    ///
    /// 刻意不写行号（行号会随重构频繁失效，一失效就变成「测试坏了」而不是
    /// 「代码坏了」），也不写成「全库总数 = N」（那样在 A 文件补一处、
    /// B 文件删一处，总数不变就悄悄漏过去了）。按文件配额，哪份文件多了一处
    /// 白，它自己就会红。
    ///
    /// 每一处豁免的合法理由都写在下面，新增前先读一遍 —— 判断标准只有一个：
    /// 这点白是不是压在深色底上（≥4.5:1）。
    const Map<String, int> allowedWhiteCount = <String, int>{
      // 1 处：`static const Color surface = Color(0xFFFFFFFF)`。
      // 这是底色常量本身，不是前景色，与对比度无关。
      'lib/theme/app_theme.dart': 1,
      // 5 处，全部在照片全屏查看器里，压的都是深色底：
      //   AppBar.foregroundColor：底 #14110E，白字 18.81:1
      //   close 图标：底 Color(0xCC3D3229)（80% 不透明）。它是半透明的，
      //     不同底色上合成结果不同，实测三档：
      //       over 纯白   → #645B54，白字 6.63:1  ← **最坏情况**
      //       over 画布 #FAF6EC → #635950，6.83:1
      //       over 纯黑   → #312821，14.42:1
      //     最坏 6.63 仍过 AA 4.5，余量只有 2.13 —— 别照着「很大」去调。
      //   errorText「这张图找不到了」：底 #14110E，18.81:1
      // 这 3 处不是漏改，是 A11Y-02 的刻意裁定：深色遮罩上换深字会看不见。
      //
      // 后 2 处在同一查看器的非图片分支（A13 检查类型分类新增，2026-12-02）：
      //   检查类型图标 与 分类名「血常规/B超…」：底同样是 #14110E，18.81:1。
      //   它们与上面三处同屏、同底色，分开写成 T.ink 会在同一个页面里出现
      //   一深一浅两套字色，所以沿用白字，配额从 3 提到 5。
      'lib/features/timeline/presentation/timeline_page.dart': 5,
      // 2 处，都在 PDF 渲染器里，与 App 主题的对比度无关：
      //   折线图容器的底色、折线数据点的填充色。
      // PDF 是白纸输出（PdfColors.white 不是 Flutter 的 Colors.white），
      // 这里的白是「纸面/留白」，不是压在任何语义色上的文字，没有对比度问题。
      'lib/features/pdf_export/data/health_summary_renderer.dart': 2,
    };

    test('D1 扫描 lib/ 的 Colors.white 与 0xFFFFFFFF', () {
      final Directory lib = Directory('lib');
      expect(lib.existsSync(), isTrue,
          reason: 'flutter test 的 cwd 是包根，lib/ 必须能扫到');

      final List<String> offenders = <String>[];
      final Map<String, int> hits = <String, int>{};

      for (final FileSystemEntity e in lib.listSync(recursive: true)) {
        if (e is! File || !e.path.endsWith('.dart')) {
          continue;
        }
        final String rel = e.path.replaceAll(r'\', '/');
        final List<String> lines = e.readAsLinesSync();
        for (int i = 0; i < lines.length; i++) {
          final String line = lines[i];
          final bool hit =
              line.contains('Colors.white') || line.contains('0xFFFFFFFF');
          if (!hit) {
            continue;
          }
          // 注释行不算
          final String trimmed = line.trimLeft();
          if (trimmed.startsWith('//') || trimmed.startsWith('///')) {
            continue;
          }
          final int? quota = allowedWhiteCount[rel];
          if (quota == null) {
            offenders.add('$rel:${i + 1} → ${line.trim()}');
          } else {
            hits[rel] = (hits[rel] ?? 0) + 1;
          }
        }
      }

      expect(
        offenders,
        isEmpty,
        reason: '这些白字完全没有豁免：\n${offenders.join('\n')}\n'
            '若压在语义色/浅色底上，白字大概率不达标，改用 T.onSemantic；'
            '若确实压在深色底上，把它加进 allowedWhiteCount 并写明理由',
      );

      // 逐文件核配额：某份文件多一处白就自己红，不会因为别处少一处而被稀释。
      allowedWhiteCount.forEach((String path, int quota) {
        expect(
          hits[path] ?? 0,
          quota,
          reason: '$path 的白字数量变了（配额 $quota，实际 ${hits[path] ?? 0}）。'
              '要么有人新加了内联白字，要么深色查看器被改动了',
        );
      });
      expect(hits.keys.toSet(), allowedWhiteCount.keys.toSet(),
          reason: '白名单里有点名了却一处都没扫到的文件：'
              '${allowedWhiteCount.keys.toSet().difference(hits.keys.toSet())}');
    });

    test('D2 语义色底的按钮不得再写死 Colors.white', () {
      // 点名核这 6 处：本卡逐个从 Colors.white 改成 T.onSemantic。
      // 用文件内容断言而不是 grep 子进程，避免依赖 shell 工具。
      const List<String> files = <String>[
        'lib/features/dosing/presentation/medication_page.dart',
        'lib/features/pets/presentation/pet_list_page.dart',
        'lib/features/reminders/presentation/reminder_page.dart',
        'lib/features/supplies/presentation/supplies_page.dart',
        'lib/features/today/presentation/today_page.dart',
      ];
      for (final String path in files) {
        final String src = File(path).readAsStringSync();
        expect(src.contains('foregroundColor: T.onSemantic'), isTrue,
            reason: '$path 的主按钮应使用 T.onSemantic');
        expect(
          src.contains('foregroundColor: Colors.white') ||
              src.contains('foregroundColor: const Color(0xFFFFFFFF)'),
          isFalse,
          reason: '$path 里还有写死的白色前景色',
        );
      }
    });

    test('D3 品牌橙圆底上的图标也必须用 T.onSemantic', () {
      // 为什么单开一条而不是并进 D2：
      //
      // `pet_form_page.dart` 那一处是**图标**，写法是 `Icon(..., color: ...)`，
      // 文件里根本没有 `foregroundColor:` 这个键。硬塞进 D2 只有两条歪路：
      // 要么放宽 D2 的断言（削弱它对另外 5 个文件的约束），要么为了迎合测试
      // 在页面里加一个假的 `foregroundColor:`（改代码去讨好测试）。两条都不对。
      //
      // 这一处的真实情况（A11Y-02 期间实测）：白色相机图标压在 `T.brand`
      // 圆形底上，2.09:1 —— 连 WCAG 1.4.11 非文本对比度要求的 3:1 都不到。
      // 改成 `T.onSemantic` 后 7.75:1。它跟「深色遮罩上的白图标」不是一回事，
      // 后者的前提是深色底，这里的底是品牌橙。
      const String path = 'lib/features/pets/presentation/pet_form_page.dart';
      final String src = File(path).readAsStringSync();

      expect(
        src.contains('color: T.onSemantic'),
        isTrue,
        reason: '$path 里品牌橙底上的摄像头图标应使用 T.onSemantic',
      );
      expect(
        src.contains('color: Colors.white') ||
            src.contains('color: const Color(0xFFFFFFFF)'),
        isFalse,
        reason: '$path 里还有写死的白色图标/文字色',
      );
      // 这一处没有 `foregroundColor:`，正是不并进 D2 的原因 —— 如果有人
      // 以后给这页加了按钮，D2 的清单也该跟着扩；这里断言一句，提醒别漏。
      expect(
        src.contains('Icons.photo_camera_outlined'),
        isTrue,
        reason: '摄像头图标不见了？要么改成了别的图标（那就同步改本用例），'
            '要么这一处 T.onSemantic 已经失去目标',
      );
    });
  });

  // ── E 弹窗正文（f85efd64 复审第 9 条）──
  //
  // 缺陷：确认框正文是 `TextStyle(fontSize: T.bodyS, height: 1.6)`，没指定
  // color，于是继承主题 bodyMedium 的 T.ink2（#8A7E72）；而 M3 弹窗底色是
  // colorScheme.surfaceContainerHigh（#F5E5DB）。实测 3.22:1，低于 AA 4.5:1；
  // 同框标题用的是 T.ink，10.15:1，所以「标题清楚、正文发灰」。
  //
  // 修法：只在主题里加 dialogTheme.contentTextStyle，正文色改成 T.ink。
  // T.ink2 一个字节都不动 —— 它在 lib/ 有 160 处引用，各自压在不同底色上。
  group('E 弹窗正文对比度', () {
    test('E1 改前的数字：ink2 压在弹窗底色上不达标（这条锁住「为什么改」）', () {
      final Color bg = buildAppTheme().colorScheme.surfaceContainerHigh;
      final double ratio = contrast(T.ink2, bg);
      expect(
        ratio,
        lessThan(4.5),
        reason: 'ink2 on 弹窗底色现在是 ${ratio.toStringAsFixed(2)}:1；'
            '如果它自己就达标了，E2 那条主题覆盖就成了没必要的改动，应重新评估',
      );
      // 卡面实测 3.22:1 —— 公式现算必须落在同一个数上（浮点留 0.05 余量）。
      expect(ratio, closeTo(3.22, 0.05));
      // 弹窗底色本身不许被顺手改掉：改了底色，整套层次关系都要重估。
      expect(bg.toARGB32(), 0xFFF5E5DB,
          reason: '弹窗底色变了（${bg.toARGB32().toRadixString(16)}），'
              'E1 的旧值 3.22:1 与卡面实测都基于 #F5E5DB，需同步复核');
    });

    test('E2 主题给的弹窗正文色对弹窗底色 ≥ 4.5:1', () {
      final ThemeData theme = buildAppTheme();
      final Color? fg = theme.dialogTheme.contentTextStyle?.color;
      expect(fg, isNotNull,
          reason: '没配 dialogTheme.contentTextStyle，弹窗正文会退回 bodyMedium（ink2），'
              '3.22:1 的缺陷就回来了');
      final Color bg = theme.colorScheme.surfaceContainerHigh;
      final double ratio = contrast(fg!, bg);
      expect(ratio, greaterThanOrEqualTo(4.5),
          reason: '弹窗正文 ${fg.toARGB32().toRadixString(16)} on '
              '${bg.toARGB32().toRadixString(16)} 只有 ${ratio.toStringAsFixed(2)}:1');
      // 顺便把字号行高锁住：这两项原本写在 UnsavedChangesGuard 的局部 style 里，
      // 主题接管后必须一致，否则弹窗排版会跟着变大变小。
      expect(theme.dialogTheme.contentTextStyle!.fontSize, T.bodyS);
      expect(theme.dialogTheme.contentTextStyle!.height, 1.6);
    });

    test('E3 T.ink2 没被这次修复顺手改掉', () {
      // 改 ink2 的诱惑很大（一处改动就能让所有灰字变深），但它是全局灰阶：
      // 160 处引用覆盖下拉/体重条/副标/输入框 label，改它等于全 App 重新调色。
      expect(T.ink2.toARGB32(), 0xFF8A7E72);
    });
  });

  // ── F 低对比收口（cddd9d4c）──
  //
  // A11Y-02 只收了「白字压语义色」这一种形态，ACCEPT 在它的 diff 之外
  // 扫出两种同病：浅字压浅底、内联色值绕过 Token。这里把两处修好的
  // 组合锁成数字，防止以后又退回去。
  //
  // 第 3 处（navigationBarTheme 未选中态 ink3 on surface，2.06:1）不在
  // 这个组里：卡上明文「设计决策待定」，等产品裁定「改到 4.5:1」还是
  // 「未选中 Tab 属非关键信息、不修」。裁定前不动，也不锁数字。
  group('F 低对比收口', () {
    test('F1 食品页「填上粮食热量」按钮：onSemantic on brandSoft ≥ 4.5:1', () {
      // 原为 T.brandPressed（#E08C48），2.25:1 —— 连 1.4.11 的 3:1 都不到。
      // 这是「没填热量时唯一的出路」的入口按钮，弱化等于藏起来。
      final double ratio = contrast(T.onSemantic, T.brandSoft);
      expect(ratio, greaterThanOrEqualTo(4.5),
          reason: 'T.onSemantic on T.brandSoft 只有 ${ratio.toStringAsFixed(2)}:1');
      // 换掉的那个色值也要锁住现状，免得有人把它改回来当成「修复」
      expect(contrast(T.brandPressed, T.brandSoft), lessThan(3.0),
          reason: 'brandPressed on brandSoft 是这处缺陷的原始证据，'
              '它若有一天达标了说明品牌色被改了，得回来核对 A1');
    });

    test('F2 提醒卡「改」按钮：T.ink on surface ≥ 4.5:1', () {
      // 原为 T.ink2，3.96:1。可点按钮不能按「非关键信息」豁免。
      final double ratio = contrast(T.ink, T.surface);
      expect(ratio, greaterThanOrEqualTo(4.5),
          reason: 'T.ink on T.surface 只有 ${ratio.toStringAsFixed(2)}:1');
      expect(T.ink2.toARGB32(), 0xFF8A7E72,
          reason: '这处修复改的是按钮自己的 foregroundColor，不是全局灰阶，'
              'ink2 必须保持原值（同 E3）');
    });

    test('F3 禁用态底色进 Token 后色值不变', () {
      // 原来散在 reminder_page.dart 里的 const Color(0xFFE9DFD2)。
      // 收进 T.disabledFill 只是搬家，颜色本身不动 —— 它一变，禁用态的
      // 「看起来按不动」就没了，而且 C1 那条 1.57:1 的断言会跟着漂。
      expect(T.disabledFill.toARGB32(), 0xFFE9DFD2);
      expect(contrast(T.ink3, T.disabledFill), closeTo(1.57, 0.02));
    });

    test('F4 lib/ 下不再有 E9DFD2 字面量', () {
      // 白名单为空：这个色值现在只有一个出处（T.disabledFill）。
      final List<String> hits = <String>[];
      for (final FileSystemEntity e
          in Directory('lib').listSync(recursive: true)) {
        if (e is! File || !e.path.endsWith('.dart')) continue;
        // Windows 上 path 用反斜杠，统一成正斜杠再比 —— 否则白名单在
        // Windows 上永不生效，Token 定义处会把自己的字面量算成违规。
        if (e.path.replaceAll(r'\', '/').endsWith('theme/app_theme.dart')) {
          continue;
        }
        final String src = e.readAsStringSync().toLowerCase();
        if (src.contains('0xffe9dfd2')) hits.add(e.path);
      }
      expect(hits, isEmpty, reason: '这些文件又写回了内联色值：$hits');
    });
  });

  // ── G 前景色缺档收口（qa/full-e2e-20261204 S2#3）──
  //
  // 报告实测四处不达标：
  //   white on T.brand        2.09:1
  //   white on T.brandPressed 2.62:1
  //   T.ink3 文字              1.91:1
  //   T.brand 文字             1.94:1
  // 白字那两处 A11Y-02 已经收完（白字只剩深色遮罩上的 5 处，D1 白名单守着），
  // 这里补的是后两处：ink3 / brand 本来是「底部档」和「色块」，被当字用了。
  //
  // 修法是加两个可读档（ink3Text / brandInk），不动原色值 —— 因为 ink3 还兼着
  // 禁用态前景（ink3 on disabledFill 1.57:1，那个低对比是刻意的），brand 还是
  // 所有色块的底色。导航栏未选中 Tab 那处（ink3 on surface 2.06:1）是产品
  // 明确定的「静音档」，本组不覆盖、也不许被这两档顺手改掉。
  group('G 前景色缺档收口', () {
    test('G1 改前的数字：ink3 / brand 当字用全部不达标', () {
      // 锁住「为什么要加这两档」。它们若有一天自己达标了，说明品牌色被改了，
      // 得回去核对 A1 与设计稿。
      expect(contrast(T.ink3, T.canvas), closeTo(1.91, 0.02),
          reason: 'ink3 文字在画布上的原始证据（报告 S2#3）');
      expect(contrast(T.brand, T.canvas), closeTo(1.94, 0.02),
          reason: 'brand 文字在画布上的原始证据（报告 S2#3）');
      expect(contrast(T.brandPressed, T.brandSoft), closeTo(2.25, 0.02),
          reason: 'brandPressed 当字压在 brandSoft 上同样不达标');
    });

    test('G2 ink3Text 压四种浅底全部 ≥ 4.5:1', () {
      const Map<String, Color> backgrounds = <String, Color>{
        'canvas': T.canvas,
        'surface': T.surface,
        'surfaceAlt': T.surfaceAlt,
        'brandSoft': T.brandSoft,
      };
      backgrounds.forEach((String name, Color bg) {
        final double ratio = contrast(T.ink3Text, bg);
        expect(ratio, greaterThanOrEqualTo(4.5),
            reason: 'ink3Text on $name 只有 ${ratio.toStringAsFixed(2)}:1');
      });
      // 与 ink3 的色相关系：同色相压深（B 分量最大、R 其次，与 ink3 一致）
      expect(T.ink3Text.toARGB32(), 0xFF6E6357);
      expect(T.ink3Text.toARGB32(), isNot(T.ink3.toARGB32()));
    });

    test('G3 brandInk 压四种浅底全部 ≥ 4.5:1', () {
      const Map<String, Color> backgrounds = <String, Color>{
        'canvas': T.canvas,
        'surface': T.surface,
        'surfaceAlt': T.surfaceAlt,
        'brandSoft': T.brandSoft,
      };
      backgrounds.forEach((String name, Color bg) {
        final double ratio = contrast(T.brandInk, bg);
        expect(ratio, greaterThanOrEqualTo(4.5),
            reason: 'brandInk on $name 只有 ${ratio.toStringAsFixed(2)}:1');
      });
      expect(T.brandInk.toARGB32(), 0xFF8A5518);
    });

    test('G4 ink3 / brand 原值未被这两档顺手改掉', () {
      // 这两档是新增，不是替换。原值一动，禁用态（ink3 on disabledFill
      // 1.57:1）与所有色块（brand 是 60+ 处底色）全部跟着变。
      expect(T.ink3.toARGB32(), 0xFFBDB3A7);
      expect(T.brand.toARGB32(), 0xFFF2A15E);
      expect(T.brandPressed.toARGB32(), 0xFFE08C48);
    });

    test('G5 导航栏未选中 Tab 保持原样（产品定案，不许被这两档带走）', () {
      final ThemeData theme = buildAppTheme();
      final TextStyle? idle = theme
          .navigationBarTheme
          .labelTextStyle
          ?.resolve(<WidgetState>{});
      expect(idle, isNotNull);
      expect(idle!.color?.toARGB32(), T.ink3.toARGB32(),
          reason: 'cddd9d4c 第 3 处 / REPORT S2#3 注明：导航未选中 Tab 是'
              '产品裁定不修的那处，S2#3 的修复不许顺手改它');
      // 选中态不在豁免范围内，它是要读的字，走 brandInk。
      final TextStyle? sel = theme
          .navigationBarTheme
          .labelTextStyle
          ?.resolve(<WidgetState>{WidgetState.selected});
      expect(sel!.color?.toARGB32(), T.brandInk.toARGB32());
      expect(contrast(sel.color!, T.surface), greaterThanOrEqualTo(4.5));
    });

    test('G6 主题层可读样式都改用新档（hint / helper / labelSmall / Tab）', () {
      final ThemeData theme = buildAppTheme();

      expect(theme.inputDecorationTheme.hintStyle?.color?.toARGB32(),
          T.ink3Text.toARGB32(),
          reason: 'hint 是「这里填什么」，ink3 压白卡 2.06:1');
      expect(theme.inputDecorationTheme.helperStyle?.color?.toARGB32(),
          T.ink3Text.toARGB32());
      expect(theme.inputDecorationTheme.floatingLabelStyle?.color?.toARGB32(),
          T.brandInk.toARGB32(),
          reason: '浮动标签是字，不是色块');
      expect(
        theme.textTheme.labelSmall?.color?.toARGB32(),
        T.ink3Text.toARGB32(),
        reason: 'labelSmall 是全 App 的角标字，压画布 1.91:1 时用户看不清',
      );

      // 逐条核对比度，不留「色值对了但压错底」的口子。
      expect(contrast(T.ink3Text, T.surface), greaterThanOrEqualTo(4.5));
      expect(contrast(T.brandInk, T.surface), greaterThanOrEqualTo(4.5));
    });

    test('G7 lib/ 下 ink3 只出现在禁用态与产品豁免处', () {
      // 逐文件配额：可读文字全部换成 ink3Text 之后，ink3 的合法去处只剩
      //   - 禁用态：disabledColor / canSave 三元 / 禁用前景（reminder_page）
      //   - 产品豁免：navigationBarTheme（在 app_theme.dart 里）
      //   - 画布坐标轴标注（weight_page，图形内的刻度，非正文）
      const Map<String, int> allowed = <String, int>{
        'lib/theme/app_theme.dart': 2, // navigationBarTheme 的 label + icon
        'lib/features/reminders/presentation/reminder_page.dart': 5,
        'lib/features/weights/presentation/weight_page.dart': 2,
      };
      final Map<String, int> hits = <String, int>{};
      final List<String> offenders = <String>[];

      for (final FileSystemEntity e
          in Directory('lib').listSync(recursive: true)) {
        if (e is! File || !e.path.endsWith('.dart')) continue;
        final String rel = e.path.replaceAll(r'\', '/');
        final List<String> lines = e.readAsLinesSync();
        for (int i = 0; i < lines.length; i++) {
          final String line = lines[i];
          if (!RegExp(r'\bT\.ink3\b(?!Text)').hasMatch(line)) continue;
          final String trimmed = line.trimLeft();
          if (trimmed.startsWith('//') || trimmed.startsWith('///')) continue;
          // 注释行尾里提到 ink3 不算（例如「保持 T.ink3 退后」）
          final int slash = line.indexOf('//');
          if (slash >= 0 &&
              !RegExp(r'\bT\.ink3\b(?!Text)')
                  .hasMatch(line.substring(0, slash))) {
            continue;
          }
          final int? quota = allowed[rel];
          if (quota == null) {
            offenders.add('$rel:${i + 1} → ${line.trim()}');
          } else {
            hits[rel] = (hits[rel] ?? 0) + 1;
          }
        }
      }

      expect(offenders, isEmpty,
          reason: '这些地方又把 ink3 当正文色用了（1.91:1）：\n'
              '${offenders.join('\n')}\n'
              '可读文字请用 T.ink3Text；确实要压深色底或属于禁用态，'
              '再加进本用例的 allowed 配额并写明理由');
      allowed.forEach((String path, int quota) {
        expect(hits[path] ?? 0, quota,
            reason: '$path 的 ink3 用法数量变了（配额 $quota，'
                '实际 ${hits[path] ?? 0}）');
      });
    });

    test('G8 lib/ 下 brand 不再当文字前景用', () {
      // brand 是色块色：底色、边框、图形填充都可以继续用。
      // 判定只看「位置」—— 出现在 color: / labelColor: / foregroundColor:
      // 这类前景位并且值恰好是 T.brand 的，就是要修的。
      // navigationBarTheme 的选中态已改成 brandInk（G5），这里连带守住。
      final List<String> offenders = <String>[];
      final RegExp fgPattern = RegExp(
        r'(?<![A-Za-z])(color|labelColor|foregroundColor|unselectedLabelColor)\s*:\s*[^,;\n]*\bT\.brand\b(?!Ink|Pressed|Soft)',
      );
      for (final FileSystemEntity e
          in Directory('lib').listSync(recursive: true)) {
        if (e is! File || !e.path.endsWith('.dart')) continue;
        final String rel = e.path.replaceAll(r'\', '/');
        final List<String> lines = e.readAsLinesSync();
        for (int i = 0; i < lines.length; i++) {
          final String line = lines[i];
          final String trimmed = line.trimLeft();
          if (trimmed.startsWith('//') || trimmed.startsWith('///')) continue;
          if (!fgPattern.hasMatch(line)) continue;
          // 底色/边框/图形不算前景
          if (line.contains('backgroundColor') ||
              line.contains('BorderSide') ||
              line.contains('Border.all') ||
              line.contains('borderSide') ||
              line.contains('valueColor') ||
              line.contains('activeThumbColor') ||
              line.contains('Paint()') ||
              line.contains('drawCircle')) {
            continue;
          }
          // 与 hairline 成对出现的是边框（`selected ? T.brand : T.hairline`），
          // 边框属于非文本对比（1.4.11 要 3:1），不是本用例管的字号色。
          if (line.contains('T.hairline')) continue;
          offenders.add('$rel:${i + 1} → ${line.trim()}');
        }
      }
      expect(offenders, isEmpty,
          reason: '这些地方还拿 brand 当字色（压画布 1.94:1 / 压白卡 '
              '2.09:1）：\n${offenders.join('\n')}\n改用 T.brandInk');
    });
  });
}
