import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/today/presentation/quick_log_sheet.dart';
import 'package:petcare/theme/app_theme.dart';

/// 快速记弹窗（2026-11-25 改版的新弹窗）：
///
/// * 六条横条，一屏露 4 条，剩下两条往下划；
/// * 每条右边一个动作按钮，点一下立刻记一条，**不进表单**；
/// * 点叉关闭，点外面也关。
///
/// 这里只测弹窗本身（纯 widget + 回调），「点了之后落了什么数据」
/// 由 today_page 层的用例守 —— 职责分开，弹窗不该认识数据库。
void main() {
  List<QuickLogItem> items({Set<String> done = const <String>{}}) {
    return <QuickLogItem>[
      for (final String k in kQuickLogMetricOrder)
        QuickLogItem(
          key: k,
          title: const <String, String>{
            'medication': '用药',
            'water': '补水',
            'stool': '排便',
            'weight': '体重',
            'food': '进食',
            'companion': '陪伴',
          }[k]!,
          status: k == 'water' ? '今天 120 mL' : '今天还没记',
          action: kQuickLogActionLabels[k]!,
          icon: kQuickLogIcons[k]!,
          done: done.contains(k),
        ),
    ];
  }

  Future<void> pumpSheet(
    WidgetTester tester, {
    required Future<void> Function(QuickLogItem) onAct,
    Set<String> done = const <String>{},
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: QuickLogSheet(items: items(done: done), onAct: onAct),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('Q1 六条横条都在，标题与动作文案按表给', (WidgetTester tester) async {
    await pumpSheet(tester, onAct: (QuickLogItem _) async {});

    expect(find.text('快速记'), findsOneWidget);
    for (final String k in kQuickLogMetricOrder) {
      expect(
        find.byKey(ValueKey<String>('quick-log-act-$k')),
        findsOneWidget,
        reason: '$k 的动作按钮必须在',
      );
    }
    // 动作文案是业主逐条点名的那种说法。
    expect(find.text('记一杯'), findsOneWidget);
    expect(find.text('称一下'), findsOneWidget);
    expect(find.text('记一餐'), findsOneWidget);
    expect(find.text('记15分钟'), findsOneWidget);
  });

  testWidgets('Q2 一屏露 4 条：可视高度有上限，往下能划到剩下两条', (
    WidgetTester tester,
  ) async {
    await pumpSheet(tester, onAct: (QuickLogItem _) async {});

    final Finder scroll = find.byType(SingleChildScrollView);
    expect(scroll, findsOneWidget, reason: '六条必须能划');
    // 242 = 4 条 × 56 + 3 × 6 间距；再多就不是「半屏」了。
    expect(tester.getSize(scroll).height, lessThanOrEqualTo(242.0));

    // 最后一条（陪伴）在划之前不在视口里，划到底之后可见。
    final Finder last = find.byKey(
      const ValueKey<String>('quick-log-act-companion'),
    );
    await tester.scrollUntilVisible(
      last,
      60,
      scrollable: find.byType(Scrollable).first,
    );
    expect(last, findsOneWidget);
  });

  testWidgets('Q3 点动作按钮立刻回调，不打开任何表单', (WidgetTester tester) async {
    final List<String> acted = <String>[];
    await pumpSheet(
      tester,
      onAct: (QuickLogItem item) async => acted.add(item.key),
    );

    await tester.tap(find.byKey(const ValueKey<String>('quick-log-act-water')));
    await tester.pump();

    expect(acted, <String>['water']);
    // 没有表单：屏幕上不该出现任何 TextField。
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('Q4 已记过的条目带完成态，但不挡住再记一次', (
    WidgetTester tester,
  ) async {
    final List<String> acted = <String>[];
    await pumpSheet(
      tester,
      onAct: (QuickLogItem item) async => acted.add(item.key),
      done: <String>{'water'},
    );

    // 完成态用「深一档的品牌色」，不加对勾图标（对勾会让按钮看着已禁用）。
    final Finder doneBtn = find.byKey(
      const ValueKey<String>('quick-log-act-water'),
    );
    expect(
      tester.widget<FilledButton>(doneBtn).style?.backgroundColor?.resolve(
        <WidgetState>{},
      ),
      T.brandPressed,
    );
    // 按钮仍可点：一天里补水不止一杯。
    final Finder btn = find.byKey(
      const ValueKey<String>('quick-log-act-water'),
    );
    expect(tester.widget<FilledButton>(btn).onPressed, isNotNull);
    await tester.tap(btn);
    await tester.pump();
    expect(acted, <String>['water']);
  });

  testWidgets('Q5 叉关闭走 maybePop，点空白区也关', (WidgetTester tester) async {
    // 把弹窗塞进一个可以 pop 的路由里，看关闭键是否真的退栈。
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Builder(
          builder: (BuildContext context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  backgroundColor: Colors.transparent,
                  builder: (_) => QuickLogSheet(
                    items: items(),
                    onAct: (QuickLogItem _) async {},
                  ),
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('快速记'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('quick-log-close')));
    await tester.pumpAndSettle();
    expect(find.text('快速记'), findsNothing);

    // 再开一次，点弹窗外的灰色区域（屏幕顶部）关闭。
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(find.text('快速记'), findsNothing);
  });
}
