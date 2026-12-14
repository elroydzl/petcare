import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/app.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/today/presentation/today_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

Future<void> _settle(WidgetTester tester) async {
  for (int i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _seedDog(AppDatabase db) async {
  final int now = DateTime.now().millisecondsSinceEpoch;
  await db.into(db.speciesProfiles).insertOnConflictUpdate(
        SpeciesProfilesCompanion.insert(
          code: 'dog',
          displayName: '狗',
          dailyMetricsJson:
              '["weight","medication","food","water","stool","walk"]',
        ),
      );
  await db.into(db.pets).insert(
        PetsCompanion.insert(
          id: 'pet-1',
          name: '豆豆',
          species: 'dog',
          createdAt: now,
          updatedAt: now,
        ),
      );
}

void main() {
  late AppDatabase db;

  setUp(() async => db = AppDatabase.memory());
  tearDown(() async => db.close());

  Future<void> pumpHome(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(theme: buildAppTheme(), home: const TodayPage()),
      ),
    );
    await _settle(tester);
  }

  testWidgets('D1 点击右下角「记一笔」胶囊拉出底部抽屉，展开/收起按钮按要求切换', (
    WidgetTester tester,
  ) async {
    await _seedDog(db);
    await pumpHome(tester);

    await tester.tap(find.byKey(const ValueKey<String>('home-record-entry')));
    await _settle(tester);

    expect(find.text('记一笔 · 豆豆'), findsOneWidget);
    expect(find.text('常用一键秒记'), findsOneWidget);
    expect(find.text('展开'), findsOneWidget);
    expect(find.text('展开全屏'), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey<String>('drawer-expand-toggle')),
    );
    await _settle(tester);
    expect(find.text('收起'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('drawer-expand-toggle')),
    );
    await _settle(tester);
    expect(find.text('展开'), findsOneWidget);
  });

  testWidgets('D2 抽屉内点击「常用一键秒记」立即落库并同步刷新主页', (
    WidgetTester tester,
  ) async {
    await _seedDog(db);
    await pumpHome(tester);

    await tester.tap(find.byKey(const ValueKey<String>('home-record-entry')));
    await _settle(tester);

    await tester.runAsync(() async {
      await tester.tap(
        find.byKey(const ValueKey<String>('drawer-quick-water')),
      );
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 250));
    });
    await _settle(tester);

    final List<DailyLog> logs = await db.select(db.dailyLogs).get();
    expect(logs.length, 1);
    expect(logs.single.metric, 'water');
    expect(logs.single.valueNum, 200);

    await tester.tap(find.byKey(const ValueKey<String>('quick-log-close')));
    await _settle(tester);
    expect(find.text('200'), findsOneWidget);
  });

  testWidgets('D3 抽屉内点击全类型水彩宫格（洗护项）自动关抽屉并进入对应表单', (
    WidgetTester tester,
  ) async {
    await _seedDog(db);
    await pumpHome(tester);

    await tester.tap(find.byKey(const ValueKey<String>('home-record-entry')));
    await _settle(tester);

    // 先点「展开」把抽屉拉高，再滚到洗护分组点击「洗澡」。
    await tester.tap(
      find.byKey(const ValueKey<String>('drawer-expand-toggle')),
    );
    await _settle(tester);

    final Finder bathBrick = find.byKey(
      const ValueKey<String>('record-brick-care:bath'),
    );
    await tester.ensureVisible(bathBrick);
    await _settle(tester);
    await tester.tap(bathBrick);
    await _settle(tester);

    expect(find.text('记一笔 · 豆豆'), findsNothing);
    expect(find.text('记洗澡 · 豆豆'), findsOneWidget);
  });

  testWidgets('D4 320dp × 2.0x 极端窄屏大字号下打开并展开抽屉零 RenderFlex 溢出', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final List<String> overflows = <String>[];
    final void Function(FlutterErrorDetails)? prev = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      if (details.exceptionAsString().contains('overflowed')) {
        overflows.add(details.exceptionAsString());
      }
    };

    try {
      await _seedDog(db);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [dbProvider.overrideWithValue(db)],
          child: MaterialApp(theme: buildAppTheme(), home: const TodayPage()),
        ),
      );
      await _settle(tester);

      await tester.tap(find.byKey(const ValueKey<String>('home-record-entry')));
      await _settle(tester);

      await tester.tap(
        find.byKey(const ValueKey<String>('drawer-expand-toggle')),
      );
      await _settle(tester);
    } finally {
      FlutterError.onError = prev;
    }

    expect(overflows, isEmpty, reason: '抽屉在 320dp×2.0x 下不得出现任何溢出：$overflows');
  });

  testWidgets('D5 RootShell(extendBody) 真机整壳挂载下，右下角「记一笔」完整悬于底栏正上方', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    tester.view.viewPadding = const FakeViewPadding(top: 96, bottom: 48);
    tester.view.padding = const FakeViewPadding(top: 96, bottom: 48);
    addTearDown(tester.view.reset);

    await _seedDog(db);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: const PetCareApp(),
      ),
    );
    await _settle(tester);

    final Rect fabRect = tester.getRect(
      find.byKey(const ValueKey<String>('home-record-entry')),
    );
    final Rect navRect = tester.getRect(find.byType(NavigationBar));
    expect(
      fabRect.bottom,
      lessThanOrEqualTo(navRect.top),
      reason: '右下角「记一笔」胶囊不得被悬浮底部导航栏遮盖',
    );
  });

  testWidgets('D6 抽屉按物种过滤且不再出现食欲/呕吐/疾病/过敏凑数项', (
    WidgetTester tester,
  ) async {
    await _seedDog(db);
    await pumpHome(tester);

    await tester.tap(find.byKey(const ValueKey<String>('home-record-entry')));
    await _settle(tester);
    await tester.tap(
      find.byKey(const ValueKey<String>('drawer-expand-toggle')),
    );
    await _settle(tester);

    // 犬类不出现异宠项和换猫砂，也不再出现无专属图标的凑数项。
    expect(find.text('食欲'), findsNothing);
    expect(find.text('呕吐'), findsNothing);
    expect(find.text('疾病'), findsNothing);
    expect(find.text('过敏'), findsNothing);
    expect(find.text('羽毛状态'), findsNothing);
    expect(find.text('UVB 灯'), findsNothing);
    expect(find.text('换猫砂'), findsNothing);
    expect(find.text('遛弯'), findsWidgets);
  });
}
