import 'package:drift/drift.dart' show InsertMode, Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/app.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 集成测试的公共装置。
///
/// 三条规矩，都是之前踩出来的：
///
/// 1. **不用 pumpAndSettle**。首页有 StreamProvider 的首帧 spinner，还有
///    骨架屏的无限动画，pumpAndSettle 会一直等下去（真机上会卡到超时）。
///    统一用固定次数的 pump。
/// 2. **数据层用内存库**。集成测试跑在真设备上，如果用真实 AppDatabase.open()，
///    测试写进去的宠物和记录会留在用户的库里——这不是"测试数据"，这是污染。
///    内存库每次新建，天然干净，也天然"测试结束自动清理"。
/// 3. **真实控件、真实文案**。所有 finder 的字符串都是从 lib/ 里 grep 出来的，
///    不凭印象写。文案改了测试就该红，这是它存在的意义。
Future<void> settle(WidgetTester tester, {int rounds = 10}) async {
  for (int i = 0; i < rounds; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

/// 起一个干净的内存库 App（真实 PetCareApp，真实主题，真实路由）。
Future<AppDatabase> pumpFreshApp(WidgetTester tester) async {
  final AppDatabase db = AppDatabase.memory();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [dbProvider.overrideWithValue(db)],
      child: const PetCareApp(),
    ),
  );
  await settle(tester);
  return db;
}

/// 只 pump 单个页面（不进 RootShell），用于聚焦某个流程。
Future<AppDatabase> pumpPage(WidgetTester tester, Widget page) async {
  final AppDatabase db = AppDatabase.memory();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [dbProvider.overrideWithValue(db)],
      child: MaterialApp(theme: buildAppTheme(), home: page),
    ),
  );
  await settle(tester);
  return db;
}

/// 建一只猫 + 它的物种档案。多数流程测试都要这个。
Future<void> seedCat(
  AppDatabase db, {
  String petId = 'pet-1',
  String name = 'Mimi',
  double? grams,
  int weightDaysAgo = 1,
  String dailyMetrics = '["weight","water","stool","food"]',
}) async {
  final int now = DateTime.now().millisecondsSinceEpoch;
  await db.into(db.speciesProfiles).insert(
        SpeciesProfilesCompanion.insert(
          code: 'cat',
          displayName: '猫',
          weightUnit: const Value('kg'),
          weightFreshDays: const Value(14),
          weightStaleDays: const Value(45),
          supportsEnergyFormula: const Value(true),
          dailyMetricsJson: dailyMetrics,
        ),
        mode: InsertMode.insertOrReplace,
      );
  await db.into(db.pets).insert(
        PetsCompanion.insert(
          id: petId,
          name: name,
          species: 'cat',
          createdAt: now,
          updatedAt: now,
        ),
      );
  if (grams != null) {
    await db.into(db.weights).insert(
          WeightsCompanion.insert(
            id: 'w-$petId',
            petId: petId,
            grams: grams,
            measuredAt: now - Duration(days: weightDaysAgo).inMilliseconds,
            createdAt: now,
            updatedAt: now,
          ),
        );
  }
}

/// 点一下并等界面稳定。drift 的真实异步写入在测试里不会自己推进，
/// 所以点击类操作必须放进 runAsync，否则断言会跑在写库之前。
Future<void> tapAndWait(WidgetTester tester, Finder finder) async {
  await tester.runAsync(() async {
    await tester.tap(finder);
    await tester.pump();
    await Future<void>.delayed(const Duration(milliseconds: 250));
  });
  await settle(tester);
}

/// 用一个已有的库 pump 单个页面。
///
/// 和 [pumpPage] 的区别：`pumpPage` 每次都新建内存库，所以"先建页面、再写库、
/// 再看界面"这种顺序没法用它——第二次调用会把库换掉，页面看到的还是空库。
/// 要验证刷新链路就必须自己持有 db。
Future<void> pumpPageWith(
  WidgetTester tester,
  AppDatabase db,
  Widget page,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [dbProvider.overrideWithValue(db)],
      child: MaterialApp(theme: buildAppTheme(), home: page),
    ),
  );
  await settle(tester);
}
