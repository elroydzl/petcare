import 'package:flutter/material.dart';

/// 设计 Token 的 Dart 侧唯一来源。
///
/// 与 `design/prototype/assets/tokens.css` 一一对应 —— 改颜色先改这里，
/// 不允许在 widget 里写 `Color(0xFF...)` 字面量。原型里已经出现过
/// "变量名写错导致卡片没圆角" 的事故，这套常量就是防它的。
class T {
  T._();

  // ── 颜色 ──
  static const Color canvas = Color(0xFFFAF6EC);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surfaceAlt = Color(0xFFFDF8F1);

  static const Color ink = Color(0xFF3D3229);
  static const Color ink2 = Color(0xFF8A7E72);
  static const Color ink3 = Color(0xFFBDB3A7);

  /// **可读文字**用的第三档灰。
  ///
  /// [ink3] 只适合禁用态与装饰（它压在画布上只有 1.91:1），任何用户需要读的
  /// 文字/图标都不能用它 —— 报告 qa/full-e2e-20261204 S2#3 实测「ink3 文字
  /// 1.91:1」，AA 要求 4.5:1。这一档是同一色相压深的结果：
  ///   画布 5.43:1 / 白卡 5.86:1 / surfaceAlt 5.54:1 / brandSoft 5.03:1，
  /// 四处最低 5.03，留了余量。
  ///
  /// 为什么不直接改 [ink3]：125 处引用里混着禁用按钮前景
  /// （`ink3 on disabledFill` 1.57:1）。那个低对比是刻意的 —— 禁用态必须
  /// 「看起来按不动」。改 ink3 会让禁用按钮看起来可点，把设计意图改坏。
  static const Color ink3Text = Color(0xFF6E6357);

  static const Color hairline = Color(0xFFEFE7DA);

  static const Color brand = Color(0xFFF2A15E);
  static const Color brandPressed = Color(0xFFE08C48);
  static const Color brandSoft = Color(0xFFFDEBD8);

  /// **可读**的品牌色：文字与图标压浅底时用它，不要直接用 [brand]。
  ///
  /// [brand] 压在画布上是 1.94:1、压白卡 2.09:1，做底色没问题（字用
  /// [onSemantic] 压上去），做前景文字则远低于 AA 4.5:1 —— 报告
  /// qa/full-e2e-20261204 S2#3 点名了这处。这一档是同色相压深：
  ///   画布 5.73:1 / 白卡 6.19:1 / surfaceAlt 5.86:1 / brandSoft 5.32:1。
  ///
  /// 与 [brand] 的关系同 [ink] 与 [ink3]：一个当色块，一个当字。
  static const Color brandInk = Color(0xFF8A5518);

  static const Color peach = Color(0xFFF6BFC0);
  static const Color mint = Color(0xFFA8D5BA);
  static const Color sky = Color(0xFFA9CBE0);
  static const Color butter = Color(0xFFF7D98B);
  static const Color lilac = Color(0xFFC9B8E0);

  static const Color success = Color(0xFF7FB98A);
  static const Color warn = Color(0xFFE0A34B);
  static const Color danger = Color(0xFFD9756B);
  static const Color info = Color(0xFF8FA9C0);

  /// 压在语义色底上的前景色（按钮文字、FAB 文字与图标）。
  ///
  /// 为什么不是白色：白色压在这五个底色上的对比度分别是
  /// brand 2.09 / success 2.28 / warn 2.21 / danger 3.13 / info 2.44，
  /// 全部低于 WCAG AA 要求的 4.5:1 —— 白天在户外基本看不清按钮写的是什么。
  /// 换成这个深棕后是 7.75 / 7.12 / 7.35 / 5.18 / 6.65，全部达标。
  ///
  /// 不复用 [ink]（#3D3229）：ink 压 brand 是 5.95:1，达标但偏灰，和品牌色
  /// 放一起会「脏」，且压 danger 只有 3.98:1 会掉出 AA。#2A1E14 是同一色相
  /// 压暗、彩度更饱和的一档，五个底色上最低也有 5.18:1。
  ///
  /// 对应 `F:\DSH工作区\Desgin\UI\Prototype\assets\tokens.css` 的
  /// `--on-semantic`，两处必须同值。PCT-049 深色模式要一个反向值，
  /// 届时另加 token，不要改这个。
  static const Color onSemantic = Color(0xFF2A1E14);

  /// 主按钮禁用态的底色。
  ///
  /// 之前是 `reminder_page.dart` 里的 `const Color(0xFFE9DFD2)` 字面量，
  /// 违反「新颜色先改 Token 再引用」。性质是 T.brand 的去饱和版本：
  /// 让按钮看起来「还在原位、但这会儿按不动」，而不是直接消失。
  /// 禁用控件按 WCAG 1.4.3 豁免对比度要求，所以底色偏浅是刻意的 ——
  /// 改深会让禁用态看起来可点，反而更糟。
  static const Color disabledFill = Color(0xFFE9DFD2);

  // ── UI 2.0 奶油轻盈系扩展色阶（不改动既有语义色常量，兼容全部对比度守卫）──
  static const Color honey = Color(0xFFE5A95C);
  static const Color oatSoft = Color(0xFFF5ECD9);
  static const Color oatSubtle = Color(0xFFF8F3E6);
  static const Color glassFill = Color(0xDCFDFBF5);
  static const Color glassBorder = Color(0xE6FAF6EC);
  static const Color mintSoft = Color(0xFFE5F3EA);
  static const Color mintInk = Color(0xFF2C744B);
  static const Color lilacSoft = Color(0xFFEFEAF9);
  static const Color lilacInk = Color(0xFF5B468C);
  static const Color peachSoft = Color(0xFFFCEAE6);
  static const Color peachInk = Color(0xFF9E4738);

  // ── 圆角 ──
  static const double rCardLg = 24;
  static const double rCard = 20;
  static const double rButton = 16;
  static const double rInput = 14;
  static const double rPill = 999;

  // ── 间距（4 的倍数，只用这几档）──
  static const double s1 = 4;
  static const double s2 = 8;
  static const double s3 = 12;
  static const double s4 = 16;
  static const double s5 = 20;
  static const double s6 = 24;
  static const double s8 = 32;

  /// 页面左右边距。全 App 一致，避免"这页 16 那页 20"。
  static const double pagePadding = 20;

  /// 最小点击区。WCAG 2.5.5 / Material 都要求 48dp，
  /// 低于它手指会点空（A11Y-03）。图标本身可以更小，外面这层不能小。
  static const double minTapTarget = 48;

  /// Tab 页底部留白。四个 Tab 都压在 NavigationBar 之上，
  /// 滚到最后一行要能被整行看见（PLAT-02）。
  static const double tabPageBottom = 96;

  /// 带右下角 FAB 的非 Tab 页底部留白：FAB 直径 56 + 默认 16 边距 = 72，
  /// 再让出一行的高度，滚到底时最后一行不会被 FAB 盖住（PLAT-02）。
  static const double fabPageBottom = 88;

  /// extended FAB 的高度（`FloatingActionButton.extended` 默认 56）。
  static const double fabHeight = 56;

  /// 带右下角 extended FAB 的 **Tab 页** 底部留白：既要让开 NavigationBar
  /// （[tabPageBottom]），又要再叠一枚 FAB 让开悬浮按钮。
  ///
  /// 今日页是唯一「Tab 页 + 右下 FAB」的组合，[tabPageBottom] 那份只算了
  /// NavigationBar，滚到底时最后一行会被 FAB 压住 —— 系统字号 1.3 时卡片
  /// 更高，压得更明显（REPORT 2026-12-04 S3#9 截图 C-06-font13-today2.png）。
  static const double tabPageFabBottom = tabPageBottom + fabHeight;

  /// 嵌套在 RootShell(extendBody: true) 内时，内层 Scaffold 仅按 viewPadding
  /// 定位 FAB，会忽视外层悬浮胶囊底栏注入到 padding.bottom 的高度。
  /// 用此差值垫高，使四个 Tab 页的右下角悬浮按钮精准悬停在底栏正上方。
  static EdgeInsets fabBottomPadding(BuildContext context) {
    final double extra =
        MediaQuery.paddingOf(context).bottom -
        MediaQuery.viewPaddingOf(context).bottom;
    return EdgeInsets.only(bottom: extra > 0 ? extra : 0);
  }

  // ── 字号 ──
  static const double display = 32;
  static const double h1 = 24;
  static const double h2 = 20;
  static const double h3 = 17;
  static const double body = 15;
  static const double bodyS = 13;
  static const double caption = 11;

  /// 比 [caption] 还小一档的「角标级」字：今日页记录行末尾那枚「主页」小标。
  /// 它读的是「这条记录出现在哪儿」，不是内容本身，所以刻意做小、做灰。
  static const double micro = 10;

  static const double metric = 28;

  /// 喂食页的主数值（「58 g / 天」那一串）。
  ///
  /// 比 [display] 大 2dp 是有原因的：它和单位、「±10%」同处一行，
  /// 数字必须是这一屏最重的东西，否则用户第一眼看到的是单位。
  static const double metricL = 34;

  /// 数字统一用等宽数字字形，避免 1.27 → 1.3 时宽度跳动。
  static const List<FontFeature> tabular = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  static const List<String> fontFallback = <String>[
    'PingFang SC',
    'HarmonyOS Sans SC',
    'Microsoft YaHei',
    'Noto Sans SC',
  ];

  /// 卡片阴影：极轻，靠边框与奶油底对比分层次。
  static const List<BoxShadow> elev1 = <BoxShadow>[
    BoxShadow(color: Color(0x0A3D3229), blurRadius: 14, offset: Offset(0, 4)),
  ];

  /// UI 2.0 柔和卡片微影：纯白卡片压奶油画布的自然呼吸感。
  static const List<BoxShadow> softShadow = <BoxShadow>[
    BoxShadow(color: Color(0x0B3A2E25), blurRadius: 20, offset: Offset(0, 5)),
  ];

  /// 悬浮毛玻璃胶囊底栏阴影。
  static const List<BoxShadow> glassShadow = <BoxShadow>[
    BoxShadow(color: Color(0x163A2E25), blurRadius: 28, offset: Offset(0, 10)),
  ];
}

/// 把 [literal] 的字形接到 [slot]（textTheme 的某一档）上：字号/字重/颜色/
/// 字距/行高仍用 [literal] 的写死值，只从 [slot] 取「用哪套字体」。
///
/// 为什么不是 `slot!.copyWith(color: ...)`：[TextStyle.copyWith] 只能「设置」
/// 不能「清空」，槽位上带的 height / letterSpacing / fontWeight 会被一起搬过来，
/// 而 Typography 2021 的每一档都自带 height（bodyMedium 是 1.43、labelSmall 是
/// 1.45）—— 搬过来等于把全 App 的行高改一遍，不是零改动。字形与度量必须分开搬。
///
/// 为什么连 leadingDistribution 都不搬：它只在 height 有值时才起作用（此时的
/// leading 才非零），而 dialog 正文恰好写死了 height: 1.6；把槽位的 `even`
/// 带进去会让那 1.6 倍的 leading 上下均分而不是按基线比例分配，字会整体下移
/// 一点。字形不需要这个字段，索性一个度量字段都不碰。
///
/// 另外 FilledButton / SegmentedButton 的文字颜色本来就该由 `foregroundColor`
/// 提供（选中、禁用态各自变色），所以这里的 literal 本来就没有 color，
/// helper 也就不会替它补一个。
TextStyle _withTypeface(TextStyle? slot, TextStyle literal) =>
    literal.copyWith(
      fontFamily: slot?.fontFamily,
      fontFamilyFallback: slot?.fontFamilyFallback,
    );

/// Material 3 主题。只覆盖真正需要的部分，其余交给 ThemeData 默认值。
///
/// [textTheme] 只为测试而存在：传入一份 TextTheme，验证组件级样式确实是从
/// 这一份派生出来的、而不是各写一份写死的 `TextStyle`。默认传 null 时行为与
/// 不带参数的旧实现逐项一致，现有调用点不需要改。
///
/// 为什么非要开这个入口：`ThemeData.copyWith(textTheme: ...)` 不会重算
/// appBarTheme / chipTheme 这些组件主题，换字体后它们还是原来那份，
/// 从外面无法验证「字体改了组件样式跟着改」。
ThemeData buildAppTheme({TextTheme? textTheme}) {
  final ColorScheme scheme =
      ColorScheme.fromSeed(
        seedColor: T.brand,
        brightness: Brightness.light,
      ).copyWith(
        primary: T.brand,
        // 压在 primary（品牌橙）上的前景色。白色只有 2.09:1，
        // 换深棕后 7.75:1。理由详见 T.onSemantic 的文档注释。
        onPrimary: T.onSemantic,
        surface: T.surface,
        onSurface: T.ink,
        error: T.danger,
        // 错误色底上的字同理 —— 白字压 danger 是 3.13:1，不达标。
        onError: T.onSemantic,
      );

  // 先把补齐链接到 textTheme 上，与 ThemeData 内部对默认 TextTheme 的处理
  // 完全一致（ThemeData 会执行 defaultTextTheme.apply(fontFamilyFallback:)，
  // 再 merge 我们这份）。这样下面派生时从槽位取到的 fontFamilyFallback 就是
  // 这份 TextTheme 最终真正使用的那串，而不是一个 null。
  final TextTheme base = (textTheme ?? Typography.material2021().black)
      .apply(fontFamilyFallback: T.fontFallback);
  final TextTheme text = base.copyWith(
    displaySmall: base.displaySmall?.copyWith(
      fontSize: T.display,
      fontWeight: FontWeight.w700,
      color: T.ink,
      letterSpacing: -0.6,
    ),
    headlineSmall: base.headlineSmall?.copyWith(
      fontSize: T.h1,
      fontWeight: FontWeight.w700,
      color: T.ink,
      letterSpacing: -0.3,
    ),
    titleMedium: base.titleMedium?.copyWith(
      fontSize: T.h3,
      fontWeight: FontWeight.w600,
      color: T.ink,
    ),
    bodyLarge: base.bodyLarge?.copyWith(fontSize: T.body, color: T.ink),
    bodyMedium: base.bodyMedium?.copyWith(fontSize: T.bodyS, color: T.ink2),
    labelSmall: base.labelSmall?.copyWith(
      fontSize: T.caption,
      color: T.ink3Text,
    ),
  );

  // ── 组件级样式的字形来源 ──
  // 下面每个组件主题的 TextStyle 都经由 [_withTypeface] 从这四档取字体，
  // 而不是各写一份与 textTheme 无关的写死样式。
  //
  // 以前每处都是独立 `TextStyle(fontSize: ..., color: ...)`：fontFamily /
  // fontFamilyFallback 全为 null，哪里换了 textTheme 的字体，这些控件也不跟
  // 着换，App 里就同时出现两套字形。现在字体只有一个来源。
  //
  // 度量（fontSize / fontWeight / color / letterSpacing / height）仍逐字保留
  // 在调用处的字面量里，原因见 [_withTypeface]：Typography 每个槽位都自带
  // height 与 letterSpacing，copyWith 过来的那几项会一起变，不是零改动。
  //
  // 这里用 ! 而不是 ?? 兜底：base 是 Typography.material2021().black（或调用方
  // 传入的完整 TextTheme），六个槽位都不可能为 null；再写一份 fallback 常量
  // 等于把同一组字号抄两遍，将来改一处忘一处就分叉了。
  final TextStyle tH1 = text.headlineSmall!; // T.h1  / w700 / ink / -0.3
  final TextStyle tBody = text.bodyLarge!; // T.body  / ink
  final TextStyle tBodyS = text.bodyMedium!; // T.bodyS / ink2
  final TextStyle tCaption = text.labelSmall!; // T.caption / ink3

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: T.canvas,
    fontFamilyFallback: T.fontFallback,
    textTheme: text,
    splashFactory: InkSparkle.splashFactory,
    cardTheme: CardThemeData(
      color: T.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(T.rCard),
        side: const BorderSide(color: T.hairline),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: T.ink,
      contentTextStyle: _withTypeface(
        tBodyS,
        const TextStyle(fontSize: T.bodyS, color: Color(0xFFFDF8F1)),
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
    ),
    // 这里去掉 const：titleTextStyle 现在从运行时的 textTheme 派生。
    appBarTheme: AppBarTheme(
      backgroundColor: T.canvas,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: _withTypeface(
        tH1,
        const TextStyle(
          fontSize: T.h1,
          fontWeight: FontWeight.w700,
          color: T.ink,
          letterSpacing: -0.3,
        ),
      ),
      iconTheme: const IconThemeData(color: T.ink, size: 22),
    ),
    // 弹窗正文：默认吃 bodyMedium（T.ink2 #8A7E72），而 M3 弹窗底色是
    // colorScheme.surfaceContainerHigh（本主题下 #F5E5DB）—— 两者只有
    // 3.22:1，低于 WCAG AA 的 4.5:1，白天在户外几乎看不清弹窗写的是什么。
    //
    // 只在这里把正文改成 T.ink（#3D3229，10.15:1），**不动 T.ink2**：
    // ink2 在 lib/ 有 160 处引用（下拉、体重条、各页副标、输入框 label…），
    // 那些多半压在 surface/canvas 上，另有各自的口径；为一处弹窗改全局灰阶
    // 等于把整个 App 重新调色，回归面远大于收益。
    // 弹窗底色也不动：它是 M3 默认派生值，换掉会与其它面的层次关系打架。
    // 这里去掉 const：contentTextStyle 现在从运行时的 textTheme 派生。
    dialogTheme: DialogThemeData(
      contentTextStyle: _withTypeface(
        tBodyS,
        const TextStyle(fontSize: T.bodyS, height: 1.6, color: T.ink),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: T.brand,
        // 不是白色。白色压在品牌橙上只有 2.09:1，远低于 WCAG AA 的 4.5:1。
        // 全 App 的主按钮、FAB、确认按钮都继承这条，改这一处即可收起大部分问题。
        foregroundColor: T.onSemantic,
        // 不用 Size.fromHeight：它的宽度是 infinity，会把按钮撑满任何父容器，
        // 在 Row 里直接变成"BoxConstraints forces an infinite width"。需要全宽的
        // 地方自己包一层 SizedBox(width: double.infinity)。
        minimumSize: const Size(64, 50),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(T.rButton),
        ),
        // 这条没有 color：按钮文字色由上面的 foregroundColor 按状态提供，
        // 在这里钉一个颜色会把禁用态/按下态的颜色废掉。
        textStyle: _withTypeface(
          tBody,
          const TextStyle(fontSize: T.body, fontWeight: FontWeight.w600),
        ),
      ),
    ),
    // 全局输入框样式。之前每个页面各自写 decoration，导致有的圆角有的直角、
    // 有的填充有的下划线 —— 用户连着提了两轮「风格不统一」。这里定一份，
    // 各页只写 labelText / hintText，外观交给主题。
    // 注意：TextField 自己写了 decoration 时以自己为准（个别页面需要特殊提示），
    // 但新写的代码不要再重复这些视觉参数。
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: T.surface,
      isDense: false,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      hintStyle: _withTypeface(
        tBody,
        // hint 是用户要读的「这里该填什么」，不是装饰。ink3 压白卡只有
        // 2.06:1，换个墨水色到 ink3Text（5.86:1）—— REPORT S2#3。
        const TextStyle(fontSize: T.body, color: T.ink3Text),
      ),
      labelStyle: _withTypeface(
        tBodyS,
        const TextStyle(fontSize: T.bodyS, color: T.ink2),
      ),
      floatingLabelStyle: _withTypeface(
        tBodyS,
        const TextStyle(fontSize: T.bodyS, color: T.brandInk),
      ),
      helperStyle: _withTypeface(
        tCaption,
        const TextStyle(fontSize: T.caption, color: T.ink3Text),
      ),
      suffixStyle: _withTypeface(
        tBodyS,
        const TextStyle(fontSize: T.bodyS, color: T.ink2),
      ),
      errorStyle: _withTypeface(
        tCaption,
        const TextStyle(fontSize: T.caption, color: T.danger),
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(T.rInput),
        borderSide: const BorderSide(color: T.hairline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(T.rInput),
        borderSide: const BorderSide(color: T.hairline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(T.rInput),
        borderSide: const BorderSide(color: T.brand, width: 1.4),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(T.rInput),
        borderSide: const BorderSide(color: T.danger),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(T.rInput),
        borderSide: const BorderSide(color: T.danger, width: 1.4),
      ),
    ),
    // 下拉框展开后的菜单也统一圆角与底色，否则会露出 Material 默认的白底直角。
    dropdownMenuTheme: DropdownMenuThemeData(
      menuStyle: MenuStyle(
        backgroundColor: const WidgetStatePropertyAll<Color>(T.surface),
        shape: WidgetStatePropertyAll<OutlinedBorder>(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(T.rInput)),
        ),
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: T.hairline,
      thickness: 1,
      space: 1,
    ),
    // Chip 之前是每个页面自己写形状、字号、底色，同一层级的标签在不同页面
    // 半径差 2–4px、字重差一档，看起来就不像一个 App。统一收到主题里。
    chipTheme: ChipThemeData(
      backgroundColor: T.surfaceAlt,
      selectedColor: T.brandSoft,
      disabledColor: T.surfaceAlt,
      side: const BorderSide(color: T.hairline),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(T.rPill),
      ),
      labelStyle: _withTypeface(
        tBodyS,
        const TextStyle(fontSize: T.bodyS, color: T.ink),
      ),
      secondaryLabelStyle: _withTypeface(
        tBodyS,
        const TextStyle(fontSize: T.bodyS, color: T.ink),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      labelPadding: EdgeInsets.zero,
      showCheckmark: false,
    ),
    // SegmentedButton 与 Chip 长得很像（都是「多选一」），
    // 半径和选中色必须同源，否则相邻两个控件会打架。
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStateProperty.all<OutlinedBorder>(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(T.rButton),
          ),
        ),
        side: WidgetStateProperty.resolveWith<BorderSide>(
          (Set<WidgetState> states) => BorderSide(
            // 边框是图形边界（1.4.11 要 3:1），brand 压白卡 2.09 —— 但边框
            // 与同处 1px 的 hairline 并排，加深后会影响整页轻重，本卡不动；
            // 状态区分靠底色 brandSoft 与字色。
            color: states.contains(WidgetState.selected) ? T.brand : T.hairline,
          ),
        ),
        backgroundColor: WidgetStateProperty.resolveWith<Color>(
          (Set<WidgetState> states) =>
              states.contains(WidgetState.selected) ? T.brandSoft : T.surface,
        ),
        foregroundColor: WidgetStateProperty.resolveWith<Color>(
          // 原来是「选中 T.brand / 未选中 T.ink2」，两个都不达标：
          // 选中态 brand on brandSoft 只有 1.80:1（几乎糊成一片），
          // 未选中 ink2 on surface 是 3.96:1，够不上 4.5:1。
          // 统一收到 T.ink：选中 10.70:1、未选中 12.45:1，靠底色与边框区分状态
          // —— 这也是 Material 3 对 segmented button 的标准做法。
          (Set<WidgetState> states) => T.ink,
        ),
        // 同 FilledButton：颜色走 foregroundColor，这里只接字形。
        textStyle: WidgetStateProperty.all<TextStyle>(
          _withTypeface(
            tBodyS,
            const TextStyle(fontSize: T.bodyS, fontWeight: FontWeight.w500),
          ),
        ),
        visualDensity: VisualDensity.compact,
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith<Color>(
        (Set<WidgetState> states) =>
            states.contains(WidgetState.selected) ? T.surface : T.ink2,
      ),
      trackColor: WidgetStateProperty.resolveWith<Color>(
        (Set<WidgetState> states) =>
            states.contains(WidgetState.selected) ? T.honey : T.surfaceAlt,
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith<Color>(
        (Set<WidgetState> states) =>
            states.contains(WidgetState.selected) ? T.honey : T.hairline,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      indicatorColor: Colors.transparent,
      elevation: 0,
      height: 66,
      labelTextStyle: WidgetStateProperty.resolveWith<TextStyle>(
        (Set<WidgetState> states) => _withTypeface(
          tCaption,
          TextStyle(
            fontSize: T.caption,
            color: states.contains(WidgetState.selected) ? T.brandInk : T.ink3,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w600
                : FontWeight.w400,
          ),
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith<IconThemeData>(
        (Set<WidgetState> states) => IconThemeData(
          size: 22,
          color: states.contains(WidgetState.selected) ? T.brandInk : T.ink3,
        ),
      ),
    ),
  );
}
