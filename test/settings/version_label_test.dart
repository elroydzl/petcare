// QA 全流程轮（qa/full-e2e-20261204）S3#8 回归测试。
//
// 缺陷：设置页「版本」写死 0.1.5，安装包（pubspec.yaml version）已经是 0.2.0
// （证据 S-01-settings.png）。用户报障时按界面上的版本号说事，QA 按安装包版本
// 排查，两边对不上。
//
// 判据不是「等于 0.2.0」这一条字面量 —— 那样下次升版本又会漂。这里直接拿
// pubspec.yaml 的 `version:` 前缀去比，任何一次漏改都会立刻红。

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/settings/presentation/settings_page.dart';
import 'package:petcare/providers.dart' show dbProvider;
import 'package:petcare/theme/app_theme.dart';

/// 读 pubspec.yaml 里的版本号（`version: 0.2.0+10` → `0.2.0`）。
String pubspecVersion() {
  final List<String> lines =
      File('pubspec.yaml').readAsLinesSync();
  for (final String line in lines) {
    if (line.startsWith('version:')) {
      final String raw = line.substring('version:'.length).trim();
      final int plus = raw.indexOf('+');
      return plus >= 0 ? raw.substring(0, plus) : raw;
    }
  }
  fail('pubspec.yaml 里找不到 version: 行（测试从仓库根跑，cwd=${Directory.current.path}）');
}

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase.memory());
  tearDown(() async => db.close());

  Future<void> pumpSettings(WidgetTester tester) async {
    // 设置页是长 ListView，800×600 下「版本」在折叠线以下不会被 build。
    tester.view.physicalSize = const Size(1200, 4800);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(theme: buildAppTheme(), home: const SettingsPage()),
      ),
    );
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('V1 设置页显示的版本与安装包版本一致', (WidgetTester tester) async {
    final String expected = pubspecVersion();
    await pumpSettings(tester);

    expect(find.text('版本'), findsOneWidget, reason: '前置：设置页没有「版本」这一行');

    // 这一行的副标题形如 `0.2.0 · 本地 MVP（无账号、无云同步）`。
    final Finder subtitle = find.textContaining(
      RegExp(r'^\d+\.\d+\.\d+ · '),
    );
    expect(subtitle, findsOneWidget,
        reason: '前置：找不到形如「x.y.z · …」的版本副标题');

    final String shown = tester.widget<Text>(subtitle).data!;
    final String shownVersion = shown.split(' · ').first;
    expect(
      shownVersion,
      expected,
      reason: '设置页写的是 $shownVersion，安装包是 $expected。'
          '用户按界面版本报障，排查时会和 QA 对不上（S3#8）。',
    );
  });

  testWidgets('V2 版本行不再残留 0.1.5', (WidgetTester tester) async {
    await pumpSettings(tester);
    expect(find.textContaining('0.1.5'), findsNothing,
        reason: '设置页还留着旧的 0.1.5 文案');
  });
}
