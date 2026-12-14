import 'package:drift/drift.dart' hide isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/today/presentation/today_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 1.3 倍字号下的今日页（REPORT 2026-12-04 S3#9）。
///
/// 两个真机现象，各锁一条：
///  * 宠物头像右侧那一列被日历/报表两个 48dp 图标挤到约 126dp，
///    「Doudou」在 1.3 下要 132.6dp，Flutter 从词中间硬断成「Doudo / u」；
///  * 「快速记」FAB 压在右下角的卡片上，滚到底也看不全最后一行。
void main() {
  late AppDatabase db;
  final int now = DateTime.now().millisecondsSinceEpoch;

  setUp(() async => db = AppDatabase.memory());
  tearDown(() async => db.close());

  Future<void> seedDog({int logs = 0}) async {
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: 'Doudou',
            species: 'dog',
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.speciesProfiles).insertOnConflictUpdate(
          SpeciesProfilesCompanion.insert(
            code: 'dog',
            displayName: '狗',
            dailyMetricsJson:
                '["weight","medication","food","water","stool","walk"]',
          ),
        );
    for (int i = 0; i < logs; i++) {
      await db.into(db.dailyLogs).insert(
            DailyLogsCompanion.insert(
              id: 'log-$i',
              createdAt: now,
              updatedAt: now,
              petId: 'pet-1',
              metric: 'water',
              occurredAt: now - i * 60000,
              valueNum: const Value(20),
            ),
          );
    }
  }

  Future<void> pumpHome(WidgetTester tester, {double scale = 1.3}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MediaQuery(
          data: MediaQueryData(
            size: const Size(360, 800),
            textScaler: TextScaler.linear(scale),
          ),
          child: MaterialApp(theme: buildAppTheme(), home: const TodayPage()),
        ),
      ),
    );
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  testWidgets('F1 1.3 倍字号下宠物名仍是一行，且不压到右侧图标列', (
    WidgetTester tester,
  ) async {
    await seedDog();
    await pumpHome(tester);

    final Finder name = find.text('Doudou');
    expect(name, findsOneWidget);
    final Rect nameRect = tester.getRect(name);
    // 一行 h3(17) 在 1.3 下约 22.1 行高、渲染盒约 27；两行就会到 54 上下。
    expect(nameRect.height, lessThan(40),
        reason: '名字被断成两行（S3#9 真机显示成「Doudo / u」）');

    final Rect calendar = tester.getRect(
      find.byKey(const ValueKey<String>('hero-calendar')),
    );
    expect(nameRect.right, lessThanOrEqualTo(calendar.left),
        reason: '名字缩到图标列下面去了，两个入口会互相压住');
  });

  testWidgets('F1b 名字只缩不截：字号放大后更宽但仍排在图标列之前', (
    WidgetTester tester,
  ) async {
    await seedDog();
    await pumpHome(tester, scale: 1.0);
    final Rect normal = tester.getRect(find.text('Doudou'));

    await pumpHome(tester);
    final Rect big = tester.getRect(find.text('Doudou'));
    final Rect calendar = tester.getRect(
      find.byKey(const ValueKey<String>('hero-calendar')),
    );

    // 字号确实变大了（名字比 1.0 时更宽），但右边界仍在图标列左侧 ——
    // 说明它是在列宽内等比缩下来的，而不是被省略号截掉或断成两行。
    expect(big.width, greaterThan(normal.width),
        reason: '1.3 倍字号没生效，等于没测');
    expect(big.height, lessThan(40), reason: '名字断行了');
    expect(big.right, lessThanOrEqualTo(calendar.left),
        reason: '名字溢出到图标列下面');
  });

  testWidgets('F2 右下角「记一笔」带字胶囊在滚到底部时不遮挡最后一条记录', (
    WidgetTester tester,
  ) async {
    await seedDog(logs: 12);
    await pumpHome(tester);

    final Finder fab = find.byKey(const ValueKey<String>('home-record-entry'));
    expect(fab, findsOneWidget);
    expect(find.text('记一笔'), findsOneWidget);

    // 把主页滚到最底端，确认最后一条记录可滚到悬浮胶囊上方。
    final ScrollableState scrollable = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    );
    scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
    await tester.pump();

    final Rect fabRect = tester.getRect(fab);
    final Finder logRows = find.textContaining('补水 20 mL');
    final Rect lastLogRect = tester.getRect(logRows.last);
    expect(
      lastLogRect.bottom,
      lessThanOrEqualTo(fabRect.top),
      reason: '滚到底后最后一条记录不能被右下角「记一笔」胶囊压住',
    );
  });

  test('F3 今日页的底部留白 = NavigationBar 让位 + 一枚 FAB 的高度', () {
    expect(T.tabPageFabBottom, T.tabPageBottom + T.fabHeight);
    expect(T.fabHeight, greaterThanOrEqualTo(56));
  });
}
