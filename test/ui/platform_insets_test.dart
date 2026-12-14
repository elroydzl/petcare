// 卡 `5ebf20e4`（PLAT-02 用品页底部被导航栏遮挡与弹层缺 SafeArea）的回归测试。
//
// 判据只有两条硬数字，都能静态查：
//   1. 所有 `showModalBottomSheet` 的实参里必须有 `useSafeArea: true`。
//      Flutter 在 `useSafeArea: false`（默认）时对弹层执行
//      `MediaQuery.removePadding(removeTop: true)`，内容会顶到状态栏下面。
//   2. 四个 Tab 页的滚动容器底部留白必须是 `T.tabPageBottom`，不能各写各的
//      数字 —— 用品页原来写 32，另外三页写 96，差 64dp，正好是一行卡片被
//      NavigationBar 压住的量。
//
// 为什么用静态扫描而不是纯 widget 测试：这两件事都是「调用点写法」问题，
// 真跑起来只能验到某一个弹层在某一种屏幕下的表现，漏掉的弹层不会有任何提示。
// 同 `test/ui/reminder_close_guard_test.dart` 的 G12/G13，静态断言在这里更合适。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/theme/app_theme.dart';

/// 从 `(` 开始按括号配对，取出一整个实参块（跳过字符串里的括号）。
String _argBlock(String src, int openParen) {
  int depth = 0;
  String? inStr;
  for (int i = openParen; i < src.length; i++) {
    final String c = src[i];
    if (inStr != null) {
      if (c == r'\') {
        i++;
        continue;
      }
      if (c == inStr) inStr = null;
      continue;
    }
    if (c == "'" || c == '"') {
      inStr = c;
      continue;
    }
    if (c == '(') {
      depth++;
    } else if (c == ')') {
      depth--;
      if (depth == 0) return src.substring(openParen, i + 1);
    }
  }
  return src.substring(openParen);
}

/// 找出所有 `showModalBottomSheet` 调用点的左括号位置。
///
/// 不能用一个正则搞定：泛型实参可以嵌套（`<Map<String, int>>`），
/// `[^>]*>` 会在第一个 `>` 处收尾，导致这类调用被整个漏掉 ——
/// `senior_zone_page.dart:64` 就曾经因此躲过 P1 的检查。
List<int> _sheetCallSites(String src) {
  const String name = 'showModalBottomSheet';
  final List<int> out = <int>[];
  int from = 0;
  while (true) {
    final int at = src.indexOf(name, from);
    if (at < 0) break;
    from = at + name.length;
    int i = from;
    while (i < src.length && (src[i] == ' ' || src[i] == '\n' || src[i] == '\r')) {
      i++;
    }
    if (i < src.length && src[i] == '<') {
      // 跳过泛型实参，尖括号按深度配对。
      int depth = 0;
      for (; i < src.length; i++) {
        if (src[i] == '<') depth++;
        if (src[i] == '>') {
          depth--;
          if (depth == 0) {
            i++;
            break;
          }
        }
      }
      while (i < src.length && (src[i] == ' ' || src[i] == '\n')) {
        i++;
      }
    }
    if (i < src.length && src[i] == '(') out.add(i);
  }
  return out;
}

int _lineOf(String src, int index) {
  int line = 1;
  for (int i = 0; i < index && i < src.length; i++) {
    if (src[i] == '\n') line++;
  }
  return line;
}

void main() {
  final List<File> libDart = Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((File f) => f.path.endsWith('.dart'))
      .toList();

  test('P1 每一处 showModalBottomSheet 都开了 useSafeArea', () {
    final List<String> missing = <String>[];
    int total = 0;

    for (final File f in libDart) {
      final String src = f.readAsStringSync();
      for (final int open in _sheetCallSites(src)) {
        total++;
        final String block = _argBlock(src, open);
        if (!block.contains('useSafeArea')) {
          missing.add('${f.path}:${_lineOf(src, open)}');
        }
      }
    }

    // 数量兜底：真被删光或被改成别的调用方式，这条会先炸，避免空集假通过。
    // 26 是扫描器能覆盖嵌套泛型时的实际数；旧正则只认 `[^>]*>`，会漏掉
    // `<Map<String, int>>` 这类，报 25。
    expect(total, greaterThanOrEqualTo(26),
        reason: '全仓 showModalBottomSheet 调用点突然变少，先确认是不是被重构掉了');
    expect(missing, isEmpty,
        reason: '这些弹层没开 useSafeArea，内容会顶到状态栏下：\n${missing.join('\n')}');
  });

  test('P2 四个 Tab 页底部留白统一走 token', () {
    // Token 数值也锁住：NavigationBar 高 80 + 一行卡片约 16，
    // 低于 96 就会重新出现「最后一行压住」。
    expect(T.tabPageBottom, 96);
    expect(T.fabPageBottom, greaterThanOrEqualTo(88));

    expect(T.fabHeight, 56);
    expect(T.tabPageFabBottom, T.tabPageBottom + T.fabHeight);
    expect(T.tabPageFabBottom, greaterThan(T.tabPageBottom));

    const Map<String, String> tabs = <String, String>{
      '今日': 'lib/features/today/presentation/today_page.dart',
      '宠物': 'lib/features/pets/presentation/pet_list_page.dart',
      '计划': 'lib/features/reminders/presentation/reminder_page.dart',
      '用品': 'lib/features/supplies/presentation/supplies_page.dart',
    };

    for (final MapEntry<String, String> e in tabs.entries) {
      final String src = File(e.value).readAsStringSync();
      expect(src, contains('T.tabPageBottom'),
          reason: '${e.key}页底部留白没走 token，四个 Tab 会再次各写各的数字（PLAT-02）');
      // 反假修复：不许把 96 直接写回调用点。
      expect(RegExp(r'padding:\s*const EdgeInsets\.fromLTRB\([^)]*,\s*96,?\s*\)')
          .hasMatch(src.replaceAll('\n', ' ')), isFalse,
          reason: '${e.key}页又出现了字面 96，应该用 T.tabPageBottom');
    }
  });

  test('P3 用品页每一处弹层要么自带 SafeArea，要么返回的组件内部有', () {
    // useSafeArea 管的是「弹层整体避开系统栏」，弹层内部若自己贴边排版，
    // 还要有 SafeArea 让内容也让开手势条。用品页 4 处弹层逐处核对：
    // 两处 builder 直接包 SafeArea，另外两处返回 _SupplyForm（类体内包了）。
    final String src =
        File('lib/features/supplies/presentation/supplies_page.dart')
            .readAsStringSync();
    final List<String> bad = <String>[];
    int total = 0;

    for (final int open in _sheetCallSites(src)) {
      total++;
      String block = _argBlock(src, open);
      // 先把 useSafeArea 这个参数名去掉，否则 `useSafeArea` 自己就含
      // `SafeArea` 子串，断言会恒真（假通过）。
      block = block.replaceAll(RegExp(r'useSafeArea:\s*true,?'), '');
      if (block.contains('SafeArea(')) continue;

      // builder 返回的是本文件里的私有组件，去看那个类的类体。
      final Set<String> locals = RegExp(r'(_[A-Z][A-Za-z0-9_]*)\(')
          .allMatches(block)
          .map((RegExpMatch x) => x.group(1)!)
          .toSet();
      // StatefulWidget 的 SafeArea 通常写在对应的 State 类里，
      // 所以 `_Foo` 要同时看 `class _Foo` 和 `class _FooState`。
      bool classBodyHasSafeArea(String cls) {
        final int start = RegExp('class $cls\\b').firstMatch(src)?.start ?? -1;
        if (start < 0) return false;
        final int next = RegExp('\\nclass ').allMatches(src, start + 1)
            .fold<int>(src.length, (int acc, RegExpMatch y) =>
                y.start < acc ? y.start : acc);
        return src.substring(start, next).contains('SafeArea(');
      }

      final bool covered = locals.any(
          (String name) => classBodyHasSafeArea(name) || classBodyHasSafeArea('${name}State'));
      if (!covered) {
        bad.add('${_lineOf(src, open)}: 返回 ${locals.join('/')}');
      }
    }

    expect(total, greaterThanOrEqualTo(4));
    expect(bad, isEmpty,
        reason: '用品页这些弹层自己和返回的组件都没有 SafeArea，内容会压手势条：\n${bad.join('\n')}');
  });
}
