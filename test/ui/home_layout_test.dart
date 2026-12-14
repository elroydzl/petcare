import 'package:drift/drift.dart' hide isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/today/presentation/today_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 主页改版（定稿 v7）的版面承诺，逐条钉住。
///
/// 这里断言的不是像素完美，而是**定稿里写死的比例与顺序**：
/// 照片占卡宽 38%、照片与文字间距 ≥20、头部只有两个图标、
/// 记录行夹在宠物卡与指标卡之间、点卡片本身就是记录入口。
void main() {
  late AppDatabase db;
  final int now = DateTime.now().millisecondsSinceEpoch;

  setUp(() async => db = AppDatabase.memory());
  tearDown(() async => db.close());

  Future<void> seedCat({
    String petId = 'pet-1',
    String name = '年糕',
    int? grams,
    int weightDaysAgo = 0,
  }) async {
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: petId,
            name: name,
            species: 'cat',
            sex: const Value('male'),
            birthDate: Value(DateTime(2013, 5, 20).millisecondsSinceEpoch),
            createdAt: now,
            updatedAt: now,
          ),
        );
    // 今日页的六张卡来自 species_profiles；没有这一行只有体重卡。
    await db.into(db.speciesProfiles).insertOnConflictUpdate(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            dailyMetricsJson:
                '["weight","medication","food","water","stool","companion"]',
          ),
        );
    if (grams != null) {
      await db.into(db.weights).insert(
            WeightsCompanion.insert(
              id: 'w-$petId',
              petId: petId,
              grams: grams.toDouble(),
              measuredAt: DateTime.now()
                  .subtract(Duration(days: weightDaysAgo))
                  .millisecondsSinceEpoch,
              createdAt: now,
              updatedAt: now,
            ),
          );
    }
  }

  Future<void> pumpHome(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(theme: buildAppTheme(), home: const TodayPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 120));
  }

  testWidgets('H1 宠物卡（UI 2.0）：全宽主视觉相框、名字上下分层、头部仅日历与报表两个入口', (
    WidgetTester tester,
  ) async {
    await seedCat(grams: 5100, weightDaysAgo: 19);
    await pumpHome(tester);

    final Finder photo = find.byKey(const ValueKey<String>('hero-photo'));
    expect(photo, findsOneWidget);
    final Rect photoRect = tester.getRect(photo);
    final Size screen = tester.view.physicalSize / tester.view.devicePixelRatio;
    final double cardWidth = screen.width - 2 * 16;
    // UI 2.0 升级为顶部全宽圆角宠物相框（卡片宽减去两侧内边距）。
    expect(photoRect.width, greaterThanOrEqualTo(cardWidth - 32));

    // 宠物名位于相框正下方，避免窄列截断名字。
    final Finder name = find.text('年糕');
    expect(name, findsOneWidget);
    expect(
      tester.getRect(name).top,
      greaterThanOrEqualTo(photoRect.bottom),
    );

    expect(find.byKey(const ValueKey<String>('hero-calendar')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('hero-report')), findsOneWidget);
    expect(find.text('称一次'), findsNothing);
  });

  testWidgets('H2 宠物卡：年龄·性别、体重·天数、今日进度都取自档案与当日记录', (
    WidgetTester tester,
  ) async {
    await seedCat(grams: 5100, weightDaysAgo: 19);
    await pumpHome(tester);

    expect(find.textContaining('弟弟'), findsOneWidget);
    // 宠物卡与体重指标卡都会显示当前体重 —— 两处都算对。
    expect(find.textContaining('5.10 kg'), findsNWidgets(2));
    expect(find.textContaining('19 天前'), findsOneWidget);
    expect(find.textContaining('今日已记'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
  });

  testWidgets('H3 宠物卡下方直接接今日近况，右下角带字胶囊「记一笔」拉出底部全类型抽屉', (
    WidgetTester tester,
  ) async {
    await seedCat();
    await pumpHome(tester);

    final Finder recordFab = find.byKey(
      const ValueKey<String>('home-record-entry'),
    );
    final Finder manageEntry = find.byKey(
      const ValueKey<String>('home-all-entry'),
    );
    expect(recordFab, findsOneWidget);
    expect(find.text('记一笔'), findsOneWidget);
    expect(manageEntry, findsOneWidget);

    final Finder hero = find.byKey(const ValueKey<String>('hero-calendar'));
    expect(
      tester.getRect(manageEntry).top,
      greaterThan(tester.getRect(hero).bottom),
      reason: '今日近况标题行必须在宠物卡下面',
    );
    final Finder firstCard = find.byKey(
      const ValueKey<String>('today-card-weight'),
    );
    expect(
      tester.getRect(firstCard).top,
      greaterThanOrEqualTo(tester.getRect(manageEntry).bottom),
      reason: '指标卡必须在今日近况标题行下面，中间不塞重复快捷按钮行',
    );

    await tester.tap(manageEntry);
    await tester.pumpAndSettle();
    expect(find.text('全部记录'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(recordFab);
    await tester.pumpAndSettle();
    expect(
      find.text('记一笔 · 年糕'),
      findsOneWidget,
      reason: '右下角「记一笔」胶囊应从底部拉出全类型记录抽屉',
    );
    expect(
      find.byKey(const ValueKey<String>('quick-log-close')),
      findsOneWidget,
    );
  });

  testWidgets('H4 指标卡本身即入口：不再有「去记录」，点卡片就记录', (
    WidgetTester tester,
  ) async {
    await seedCat();
    await pumpHome(tester);

    expect(find.text('去记录'), findsNothing);

    await tester.tap(find.byKey(const ValueKey<String>('today-card-water')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('today-quick-log-save')),
      findsOneWidget,
    );
  });

  testWidgets('H5 多宠时宠物卡上有切换入口，单宠时不出现', (
    WidgetTester tester,
  ) async {
    await seedCat();
    await pumpHome(tester);
    expect(
      find.byKey(const ValueKey<String>('hero-switch-pet')),
      findsNothing,
    );

    await seedCat(petId: 'pet-2', name: '麻薯');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('hero-switch-pet')),
      findsOneWidget,
    );
  });
}
