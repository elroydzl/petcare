import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/supplies/data/supply_repository.dart';
import 'package:petcare/features/supplies/presentation/supplies_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 用品页。
///
/// 按 bug-list.md 的第一条规则：**先建页面 → 再写库 → 再看界面**，
/// 这样刷新链路才会真的被跑到（BUG-001 / BUG-002 就是没这么做才漏掉的）。
void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase.memory());
  tearDown(() => db.close());

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> seedPet({bool withPet = true}) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            dailyMetricsJson: '["weight"]',
          ),
        );
    if (!withPet) return;
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '乔治',
            species: 'cat',
            createdAt: now,
            updatedAt: now,
          ),
        );
  }

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const SuppliesPage(),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('Y1 没有宠物时给引导，不是空白页', (WidgetTester tester) async {
    await seedPet(withPet: false);
    await pumpPage(tester);
    expect(find.text('还没有宠物档案'), findsOneWidget);
  });

  // ── FAB 条件渲染：空数据隐藏、有数据显示（与档案页 showFab 口径一致）────
  testWidgets('Y9 无宠物时 FloatingActionButton 不存在',
      (WidgetTester tester) async {
    await seedPet(withPet: false);
    await pumpPage(tester);
    expect(find.byType(FloatingActionButton), findsNothing);
  });

  testWidgets('Y10 有宠物无用品时 FloatingActionButton 不存在',
      (WidgetTester tester) async {
    await seedPet();
    await pumpPage(tester);
    expect(find.text('还没有记录用品'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);
  });

  testWidgets('Y11 有宠物有用品时 FloatingActionButton 存在',
      (WidgetTester tester) async {
    await seedPet();
    await pumpPage(tester);

    await tester.runAsync(() async {
      await SuppliesRepository(db).addSupply(
        petId: 'pet-1',
        name: '猫粮',
        category: 'food',
        unitName: 'g',
        totalUnits: 1000,
        remainingUnits: 800,
        usagePerDay: 50,
      );
    });
    await settle(tester);

    expect(find.text('猫粮'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsOneWidget);
  });

  testWidgets('Y2 有宠物但没用品：说明能记什么', (WidgetTester tester) async {
    await seedPet();
    await pumpPage(tester);
    expect(find.text('还没有记录用品'), findsOneWidget);
  });

  testWidgets('Y3 先建页面再写库，列表自己出现且算出天数',
      (WidgetTester tester) async {
    await seedPet();
    await pumpPage(tester);
    expect(find.text('还没有记录用品'), findsOneWidget);

    await tester.runAsync(() async {
      await SuppliesRepository(db).addSupply(
        petId: 'pet-1',
        name: '猫粮 · 六种鱼',
        category: 'food',
        unitName: 'g',
        totalUnits: 1000,
        remainingUnits: 700,
        usagePerDay: 60,
      );
    });
    await settle(tester);

    expect(find.text('猫粮 · 六种鱼'), findsOneWidget);
    expect(find.textContaining('剩 700 / 1000 g'), findsOneWidget);
    expect(find.text('还够 11 天'), findsOneWidget);
    expect(find.text('充足'), findsOneWidget);
    expect(find.text('还没有记录用品'), findsNothing);
  });

  testWidgets('Y4 过期的用品排到「该处理」并标已过期', (WidgetTester tester) async {
    await seedPet();
    await pumpPage(tester);

    await tester.runAsync(() async {
      await SuppliesRepository(db).addSupply(
        petId: 'pet-1',
        name: '冻干',
        unitName: 'g',
        totalUnits: 200,
        remainingUnits: 150,
        expireAt: DateTime.now().subtract(const Duration(days: 3)),
      );
    });
    await settle(tester);

    expect(find.text('该处理'), findsOneWidget);
    expect(find.text('已过期'), findsOneWidget);
    expect(find.text('已过保质期'), findsOneWidget);
  });

  testWidgets('Y5 补货把新买的量加到剩余与总量上（界面同步）',
      (WidgetTester tester) async {
    await seedPet();
    await pumpPage(tester);

    late SupplyItem item;
    await tester.runAsync(() async {
      final SuppliesRepository repo = SuppliesRepository(db);
      await repo.addSupply(
        petId: 'pet-1',
        name: '猫砂',
        category: 'litter',
        unitName: 'L',
        totalUnits: 10,
        remainingUnits: 2,
        usagePerDay: 0.5,
      );
      final SuppliesView v = await repo.load();
      item = v.items.single;
    });
    await settle(tester);
    expect(find.textContaining('剩 2 / 10 L'), findsOneWidget);

    await tester.runAsync(() async {
      await SuppliesRepository(db).restock(item: item, addedUnits: 10);
    });
    await settle(tester);

    expect(find.textContaining('剩 12 / 20 L'), findsOneWidget);
    // 进货记录也落了库
    final List<SupplyPurchase> purchases =
        await db.select(db.supplyPurchases).get();
    expect(purchases.length, 1);
    expect(purchases.single.quantity, 10);
  });

  testWidgets('Y6 记用掉一些：减到 0 就不动了，不变负数',
      (WidgetTester tester) async {
    await seedPet();
    await pumpPage(tester);

    late SupplyItem item;
    await tester.runAsync(() async {
      final SuppliesRepository repo = SuppliesRepository(db);
      await repo.addSupply(
        petId: 'pet-1',
        name: '猫条',
        category: 'treat',
        unitName: '支',
        totalUnits: 20,
        remainingUnits: 3,
      );
      item = (await repo.load()).items.single;
    });
    await settle(tester);

    await tester.runAsync(() async {
      final SuppliesRepository repo = SuppliesRepository(db);
      await repo.consume(item, 2);
      await repo.consume(item, 5); // 只剩 1，再减 5 应停在 0
    });
    await settle(tester);

    final Supply row = (await db.select(db.supplies).get()).single;
    expect(row.remainingUnits, 0);
    expect(find.text('快没了'), findsOneWidget);
  });

  testWidgets('Y7 删除是软删：界面消失但库里还在', (WidgetTester tester) async {
    await seedPet();
    await pumpPage(tester);

    late String id;
    await tester.runAsync(() async {
      id = await SuppliesRepository(db).addSupply(
        petId: 'pet-1',
        name: '旧猫砂',
        unitName: 'L',
        totalUnits: 5,
        remainingUnits: 5,
      );
    });
    await settle(tester);
    expect(find.text('旧猫砂'), findsOneWidget);

    await tester.runAsync(() async {
      await SuppliesRepository(db).deleteSupply(id);
    });
    await settle(tester);

    expect(find.text('旧猫砂'), findsNothing);
    final Supply row = (await db.select(db.supplies).get()).single;
    expect(row.deletedAt, isNotNull);
  });

  // ── PC-023：连点「用掉一些」不能丢更新 ────────────────────────────────
  //
  // 改之前 consume() 用调用方传进来的 item.remainingUnits 快照算
  // `current - amount`：连点两次 10，两次读到同一个 100，最后存 90。
  // 现在改成 SQL 里原子自减，读和写是同一条语句。先建页面再写库，
  // 保证界面刷新链路也一起被跑到。
  testWidgets('Y8 连点两次用掉 10，库存从 100 变 80 而不是 90（PC-023）',
      (WidgetTester tester) async {
    await seedPet();
    await pumpPage(tester);
    expect(find.text('还没有记录用品'), findsOneWidget);

    late SupplyItem item;
    await tester.runAsync(() async {
      final SuppliesRepository repo = SuppliesRepository(db);
      await repo.addSupply(
        petId: 'pet-1',
        name: '冻干',
        category: 'food',
        unitName: 'g',
        totalUnits: 200,
        remainingUnits: 100,
      );
      item = (await repo.load()).items.single;
    });
    await settle(tester);
    expect(find.textContaining('剩 100 / 200 g'), findsOneWidget);

    // 同一个快照连调两次，正是真机上连点两下的情形。
    await tester.runAsync(() async {
      final SuppliesRepository repo = SuppliesRepository(db);
      await Future.wait<void>(<Future<void>>[
        repo.consume(item, 10),
        repo.consume(item, 10),
      ]);
    });
    await settle(tester);

    final Supply row = (await db.select(db.supplies).get()).single;
    expect(row.remainingUnits, 80, reason: '两次都要扣掉，不能只扣一次');
    expect(find.textContaining('剩 80 / 200 g'), findsOneWidget);
  });
}
