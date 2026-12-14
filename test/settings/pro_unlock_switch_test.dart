import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/pdf_export/data/pro_gate.dart';
import 'package:petcare/features/settings/presentation/settings_page.dart';
import 'package:petcare/providers.dart' show dbProvider;
import 'package:petcare/theme/app_theme.dart';

/// 设置页「档案导出 → 手动解锁 PDF 导出」开关（Turn 30）。
///
/// 三条必须守的东西：默认关闭、拨动后立即落库、重开页面/重开库仍然是上次的值。
void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase.memory());
  tearDown(() async => db.close());

  Finder switchOf(WidgetTester tester) => find.descendant(
    of: find.byKey(const ValueKey<String>('pro-unlock-switch')),
    matching: find.byType(Switch),
  );

  Future<void> pumpSettings(WidgetTester tester) async {
    // 设置页是长 ListView：默认 800×600 视口下「档案导出」在折叠线以下不会被 build。
    // 放大到逻辑 400×1600，保证整页一次性布局出来。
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

  testWidgets('S1 默认关闭，且在「档案导出」区里', (WidgetTester tester) async {
    await pumpSettings(tester);

    expect(find.text('档案导出'), findsOneWidget);
    expect(find.text('手动解锁 PDF 导出'), findsOneWidget);
    expect(tester.widget<Switch>(switchOf(tester)).value, isFalse);
    expect(find.textContaining('会先弹付费墙'), findsOneWidget);
  });

  testWidgets('S2 打开后写进本机偏好，重开页面仍为开', (WidgetTester tester) async {
    await pumpSettings(tester);

    await tester.tap(switchOf(tester));
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(await ProGate.isPro(db), isTrue, reason: '拨开必须落库，不能只在内存里亮一下');
    expect(tester.widget<Switch>(switchOf(tester)).value, isTrue);
    expect(find.textContaining('已解锁'), findsWidgets);

    // 重新挂一次设置页，等价于用户退出去再进来（先卸载，确保 initState 重跑、重新读库）。
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpSettings(tester);
    expect(tester.widget<Switch>(switchOf(tester)).value, isTrue);
  });

  testWidgets('S3 再拨回去就是关，旧值不能粘住', (WidgetTester tester) async {
    await ProGate.setPro(db, true);
    await pumpSettings(tester);
    expect(tester.widget<Switch>(switchOf(tester)).value, isTrue);

    await tester.tap(switchOf(tester));
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(await ProGate.isPro(db), isFalse);
    expect(tester.widget<Switch>(switchOf(tester)).value, isFalse);
  });

  test('S4 关掉应用再打开（重开库文件）开关状态还在', () async {
    final Directory dir = Directory.systemTemp.createTempSync('petcare_pro_');
    final File file = File(p.join(dir.path, 'petcare.sqlite'));
    try {
      final AppDatabase first = AppDatabase(NativeDatabase(file));
      await ProGate.setPro(first, true);
      await first.close();

      final AppDatabase second = AppDatabase(NativeDatabase(file));
      expect(await ProGate.isPro(second), isTrue);
      await second.close();
    } finally {
      dir.deleteSync(recursive: true);
    }
  });
}
