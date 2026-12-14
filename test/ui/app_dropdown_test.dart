import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/theme/app_theme.dart';
import 'package:petcare/widgets/app_dropdown.dart';

/// 统一下拉框的行为。
///
/// 为什么要为它单独写测试：全 App 有 5 处下拉（品种、粮食类型、用品单位、
/// 药品规格单位、以及以后的筛选器），全都改成这一个组件了。它一旦坏了，
/// 五个页面同时坏，而用户点开才发现 —— 比单个页面的 bug 影响面大得多。
void main() {
  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> pumpDropdown(
    WidgetTester tester, {
    String? value,
    required ValueChanged<String?> onChanged,
    String hint = '请选择',
    String? label,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(20),
            child: AppDropdown<String>(
              value: value,
              hint: hint,
              label: label,
              items: const <String, String>{
                'cat': '猫',
                'dog': '狗',
                'bird': '鸟',
              },
              onChanged: onChanged,
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('D1 未选中时显示 hint，不显示空字符串', (WidgetTester tester) async {
    await pumpDropdown(tester, onChanged: (String? _) {});

    expect(find.text('请选择'), findsOneWidget);
    // 未选中时不应出现任何选项文案（选项只在弹层里）
    expect(find.text('猫'), findsNothing);
  });

  testWidgets('D2 选中后显示对应文案', (WidgetTester tester) async {
    await pumpDropdown(
      tester,
      value: 'dog',
      onChanged: (String? _) {},
    );

    expect(find.text('狗'), findsOneWidget);
    expect(find.text('请选择'), findsNothing);
  });

  testWidgets('D3 点一下弹出底部选择面板，列出全部选项', (WidgetTester tester) async {
    await pumpDropdown(tester, onChanged: (String? _) {});
    await tester.tap(find.text('请选择'));
    await settle(tester);

    // 三个选项都在弹层里
    expect(find.text('猫'), findsOneWidget);
    expect(find.text('狗'), findsOneWidget);
    expect(find.text('鸟'), findsOneWidget);
  });

  testWidgets('D4 点选项后回传值并关闭面板', (WidgetTester tester) async {
    String? got;
    await pumpDropdown(tester, onChanged: (String? v) => got = v);
    await tester.tap(find.text('请选择'));
    await settle(tester);

    await tester.tap(find.text('鸟'));
    await settle(tester);

    expect(got, 'bird');
    // 弹层关掉后选项不再出现
    expect(find.text('猫'), findsNothing);
  });

  testWidgets('D5 选中项带勾，未选中不带', (WidgetTester tester) async {
    await pumpDropdown(
      tester,
      value: 'cat',
      onChanged: (String? _) {},
    );
    await tester.tap(find.text('猫'));
    await settle(tester);

    // 三个选项里只有一个勾
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
  });

  testWidgets('D6 label 显示在框上方，且弹层标题也用它', (WidgetTester tester) async {
    await pumpDropdown(
      tester,
      value: 'cat',
      label: '品种',
      onChanged: (String? _) {},
    );

    expect(find.text('品种'), findsOneWidget);
    await tester.tap(find.text('猫'));
    await settle(tester);
    // 面板里又出现一次作为标题
    expect(find.text('品种'), findsNWidgets(2));
  });

  testWidgets('D7 禁用时不弹面板', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: AppDropdown<String>(
            value: 'cat',
            enabled: false,
            items: const <String, String>{'cat': '猫'},
            onChanged: (String? _) {},
          ),
        ),
      ),
    );
    await settle(tester);

    await tester.tap(find.text('猫'));
    await settle(tester);
    // 没有弹层出现（弹层里也会显示「猫」，所以数量仍是 1）
    expect(find.text('猫'), findsOneWidget);
  });
}
