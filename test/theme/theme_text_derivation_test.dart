import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/theme/app_theme.dart';

/// 技术债 fd2814c0：组件主题里的 TextStyle 必须从 textTheme 派生。
///
/// 改前 11 处（appBar / snackBar / dialog / filledButton / inputDecoration ×6 /
/// chip ×2 / segmentedButton / navigationBar）各写一份独立的 `TextStyle(...)`，
/// 字形属性全是 null。后果：一旦改 textTheme 的字体（或将来接品牌字体），
/// 这些控件的字不跟着变，同一个界面里出现两套字形。
///
/// 改法：字体只从 textTheme 取，度量（fontSize / fontWeight / color /
/// letterSpacing / height）仍逐字保留在调用处的字面量里 —— 因为
/// Typography 2021 每个槽位都自带 height（bodyMedium 1.43、labelSmall 1.45）
/// 和 letterSpacing（0.25 / 0.5），整体 copyWith 过来等于给全 App 换行高。
///
/// 这个文件锁两件事，缺一不可：
///   A. 度量没变 —— 每条样式逐字段比对改前的写死值（视觉零变化）；
///   B. 字体跟着变 —— 换一份 textTheme，上面每一处都跟着换（这才是本卡的目的）。
/// 只测 A 会让「根本没接上」的实现通过，只测 B 会让「行高被改掉」的实现通过。
void main() {
  // 换字体用的探针字体名。Flutter 测试环境里不注册它也不需要注册：
  // 这里断言的是 TextStyle.fontFamily 这个「声明」，不是渲染出来的字形。
  const String probe = 'TestSans';

  /// 构造一份「字体换成 [probe]」的输入 TextTheme。
  ///
  /// 用 buildAppTheme 的可选参数而不是 ThemeData.copyWith(textTheme:)：
  /// copyWith 只换 ThemeData 上的那一份，appBarTheme / chipTheme 这些组件
  /// 主题不会被重算，换完字体它们仍是旧值 —— 从外面根本验不出派生有没有接上。
  TextTheme probeTextTheme() =>
      Typography.material2021().black.apply(fontFamily: probe);

  /// 组件样式里所有「必须跟着 textTheme 走」的字段，一个 map 收齐，
  /// 免得每条用例各写一遍取值逻辑、漏掉一处也没人发现。
  Map<String, TextStyle?> componentStyles(ThemeData t) {
    return <String, TextStyle?>{
      'appBarTheme.titleTextStyle': t.appBarTheme.titleTextStyle,
      'snackBarTheme.contentTextStyle': t.snackBarTheme.contentTextStyle,
      'dialogTheme.contentTextStyle': t.dialogTheme.contentTextStyle,
      'filledButtonTheme.textStyle': t.filledButtonTheme.style?.textStyle
          ?.resolve(<WidgetState>{}),
      'inputDecorationTheme.hintStyle': t.inputDecorationTheme.hintStyle,
      'inputDecorationTheme.labelStyle': t.inputDecorationTheme.labelStyle,
      'inputDecorationTheme.floatingLabelStyle':
          t.inputDecorationTheme.floatingLabelStyle,
      'inputDecorationTheme.helperStyle': t.inputDecorationTheme.helperStyle,
      'inputDecorationTheme.suffixStyle': t.inputDecorationTheme.suffixStyle,
      'inputDecorationTheme.errorStyle': t.inputDecorationTheme.errorStyle,
      'chipTheme.labelStyle': t.chipTheme.labelStyle,
      'chipTheme.secondaryLabelStyle': t.chipTheme.secondaryLabelStyle,
      'segmentedButtonTheme.textStyle': t.segmentedButtonTheme.style
          ?.textStyle
          ?.resolve(<WidgetState>{}),
      'navigationBarTheme.labelTextStyle(未选中)': t
          .navigationBarTheme
          .labelTextStyle
          ?.resolve(<WidgetState>{}),
      'navigationBarTheme.labelTextStyle(选中)': t.navigationBarTheme
          .labelTextStyle
          ?.resolve(<WidgetState>{WidgetState.selected}),
    };
  }

  group('A 度量不变（视觉零变化）', () {
    late ThemeData theme;
    late Map<String, TextStyle?> styles;

    setUpAll(() {
      theme = buildAppTheme();
      styles = componentStyles(theme);
    });

    test('A1 AppBar 标题 = h1/w700/ink/-0.3，无行高', () {
      final TextStyle s = styles['appBarTheme.titleTextStyle']!;
      expect(s.fontSize, T.h1);
      expect(s.fontWeight, FontWeight.w700);
      expect(s.color, T.ink);
      expect(s.letterSpacing, -0.3);
      // 行高照旧是 null：Typography 的 headlineSmall 带 1.33，不能搬过来。
      expect(s.height, isNull);
    });

    test('A2 SnackBar 正文 = bodyS/浅色，无行高', () {
      final TextStyle s = styles['snackBarTheme.contentTextStyle']!;
      expect(s.fontSize, T.bodyS);
      // 不是 T.surfaceAlt（0xFFFDF8F1 与它同值）—— 这里锁死字面值本身。
      expect(s.color, const Color(0xFFFDF8F1));
      expect(s.height, isNull);
      expect(s.fontWeight, isNull);
    });

    test('A3 弹窗正文 = bodyS/height 1.6/ink', () {
      final TextStyle s = styles['dialogTheme.contentTextStyle']!;
      expect(s.fontSize, T.bodyS);
      expect(s.height, 1.6);
      expect(s.color, T.ink);
    });

    test('A4 FilledButton 文字 = body/w600，且不许有 color', () {
      final TextStyle s = styles['filledButtonTheme.textStyle']!;
      expect(s.fontSize, T.body);
      expect(s.fontWeight, FontWeight.w600);
      // 关键：颜色必须由 foregroundColor 按状态给（禁用/按下要各自变色）。
      // 这里要是多出一个 color，按钮的状态色就被钉死了。
      expect(s.color, isNull);
      expect(s.height, isNull);
    });

    test('A5 输入框六个样式逐项对齐', () {
      final TextStyle hint = styles['inputDecorationTheme.hintStyle']!;
      expect(hint.fontSize, T.body);
      // 2026-12-04（REPORT S2#3）把 hint / helper 从 ink3 换成 ink3Text：
      // ink3 压白卡只有 2.06:1，而 hint 是「这里该填什么」，属于要读的信息。
      // 度量（字号/字重）一个字没动，只换颜色档。
      expect(hint.color, T.ink3Text);

      final TextStyle label = styles['inputDecorationTheme.labelStyle']!;
      expect(label.fontSize, T.bodyS);
      expect(label.color, T.ink2);

      final TextStyle floating =
          styles['inputDecorationTheme.floatingLabelStyle']!;
      expect(floating.fontSize, T.bodyS);
      // 同上：brand 压白卡 2.09:1，浮动标签也是用户要读的字。
      expect(floating.color, T.brandInk);

      final TextStyle helper = styles['inputDecorationTheme.helperStyle']!;
      expect(helper.fontSize, T.caption);
      expect(helper.color, T.ink3Text);

      final TextStyle suffix = styles['inputDecorationTheme.suffixStyle']!;
      expect(suffix.fontSize, T.bodyS);
      expect(suffix.color, T.ink2);

      final TextStyle error = styles['inputDecorationTheme.errorStyle']!;
      expect(error.fontSize, T.caption);
      expect(error.color, T.danger);

      // bodyMedium / labelSmall 自带的 1.43 / 1.45 行高与 0.25 / 0.5 字距
      // 都不许跟过来 —— 那会把全 App 的输入框行高一起改掉。
      for (final TextStyle s in <TextStyle>[
        hint,
        label,
        floating,
        helper,
        suffix,
        error,
      ]) {
        expect(s.height, isNull);
        expect(s.letterSpacing, isNull);
      }
    });

    test('A6 Chip 两种标签 = bodyS/ink', () {
      for (final String key in <String>[
        'chipTheme.labelStyle',
        'chipTheme.secondaryLabelStyle',
      ]) {
        final TextStyle s = styles[key]!;
        expect(s.fontSize, T.bodyS, reason: key);
        expect(s.color, T.ink, reason: key);
        expect(s.letterSpacing, isNull, reason: key);
      }
    });

    test('A7 SegmentedButton 文字 = bodyS/w500，且不许有 color', () {
      final TextStyle s = styles['segmentedButtonTheme.textStyle']!;
      expect(s.fontSize, T.bodyS);
      expect(s.fontWeight, FontWeight.w500);
      expect(s.color, isNull);
      expect(s.height, isNull);
    });

    test('A8 NavigationBar 标签按选中态取色取字重', () {
      final TextStyle idle =
          styles['navigationBarTheme.labelTextStyle(未选中)']!;
      expect(idle.fontSize, T.caption);
      // 未选中态仍是 ink3 —— 这是产品明确定的「静音档」
      // （cddd9d4c 第 3 处 / REPORT S2#3 注明不修的那处），别顺手改。
      expect(idle.color, T.ink3);
      expect(idle.fontWeight, FontWeight.w400);

      final TextStyle sel =
          styles['navigationBarTheme.labelTextStyle(选中)']!;
      expect(sel.fontSize, T.caption);
      // 选中态是用户要读的字：brand 压白卡 2.09:1，换 brandInk（6.19:1）。
      expect(sel.color, T.brandInk);
      expect(sel.fontWeight, FontWeight.w600);
    });
  });

  group('B 字体跟随 textTheme', () {
    late Map<String, TextStyle?> styles;

    setUpAll(() {
      styles = componentStyles(buildAppTheme(textTheme: probeTextTheme()));
    });

    test('B1 换 textTheme 字体后，15 处组件样式全部跟着换', () {
      for (final MapEntry<String, TextStyle?> e in styles.entries) {
        expect(
          e.value?.fontFamily,
          probe,
          reason: '${e.key} 没有从 textTheme 派生字体',
        );
      }
    });

    test('B2 换字体不改变任何度量，也不给按钮补 color', () {
      final TextStyle button = styles['filledButtonTheme.textStyle']!;
      expect(button.fontSize, T.body);
      expect(button.fontWeight, FontWeight.w600);
      expect(button.color, isNull);

      final TextStyle segment =
          styles['segmentedButtonTheme.textStyle']!;
      expect(segment.fontSize, T.bodyS);
      expect(segment.fontWeight, FontWeight.w500);
      expect(segment.color, isNull);

      // 行高没被 Typography 的槽位值顶掉（dialog 是唯一该有行高的一处）。
      expect(styles['dialogTheme.contentTextStyle']!.height, 1.6);
      expect(styles['inputDecorationTheme.hintStyle']!.height, isNull);
    });

    test('B3 不传 textTheme 时行为与旧实现一致（默认字体家族未被改动）', () {
      final ThemeData def = buildAppTheme();
      final ThemeData probeTheme =
          buildAppTheme(textTheme: probeTextTheme());

      // 默认那份的字体与探针那份不同 —— 证明 B1 的断言不是恒真。
      expect(
        def.appBarTheme.titleTextStyle!.fontFamily,
        isNot(equals(probeTheme.appBarTheme.titleTextStyle!.fontFamily)),
      );

      // 且默认仍是从 Typography.material2021().black 派生的 Roboto。
      expect(def.textTheme.bodyMedium?.fontFamily, 'Roboto');
      expect(
        def.inputDecorationTheme.hintStyle!.fontFamily,
        def.textTheme.bodyLarge!.fontFamily,
      );
    });

    test('B4 中文回退链一并跟着走', () {
      // fontFamilyFallback 也是字形的一部分：只换 fontFamily、丢掉回退链，
      // 中文会掉回系统兜底字体，等于换了半套字。
      for (final TextStyle? s in styles.values) {
        expect(s?.fontFamilyFallback, T.fontFallback);
      }
    });
  });
}
