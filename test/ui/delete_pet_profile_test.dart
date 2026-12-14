import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/pets/presentation/pet_detail_page.dart';
import 'package:petcare/features/pets/presentation/pet_list_page.dart';
import 'package:petcare/features/today/presentation/today_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 卡「删除宠物档案」的界面流程：入口位置、确认框、点取消不删、点删除才删。
///
/// 用户口径（2026-11-29）：「在归档下面加一个删除宠物档案」「点进去要弹确认
/// 框，走应用现有的确认框样式，写清删了就找不回来；确认后才删」。
///
/// 入口在详情页右上角「更多」里、紧挨着归档那一项 —— 归档与删除是同一组
/// 「这只宠物我不再记录了」的动作，放在同一处用户才不用记两个地方。
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.memory();
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> seed() async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            weightUnit: const Value('kg'),
            weightFreshDays: const Value(14),
            weightStaleDays: const Value(45),
            dailyMetricsJson: '["weight","water","stool","food"]',
          ),
        );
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

  Future<void> pumpDetail(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const PetDetailPage(petId: 'pet-1', petName: '乔治'),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('U1 「删除宠物档案」在「归档这只宠物」下面，且是 danger 红字',
      (WidgetTester tester) async {
    await seed();
    await pumpDetail(tester);

    await tester.tap(find.byIcon(Icons.more_horiz));
    await settle(tester);

    expect(find.text('导出病历 PDF'), findsOneWidget);
    expect(find.text('归档这只宠物'), findsOneWidget);
    expect(find.text('删除宠物档案'), findsOneWidget);

    // 位置：删除项必须在归档项下方（同一列里 y 更大）。
    final double archiveY = tester.getTopLeft(find.text('归档这只宠物')).dy;
    final double deleteY = tester.getTopLeft(find.text('删除宠物档案')).dy;
    expect(deleteY, greaterThan(archiveY));

    // 颜色：用的是主题 danger，不是 ink。
    final Text label = tester.widget<Text>(find.text('删除宠物档案'));
    expect(label.style?.color, T.danger);
  });

  testWidgets('U2 点删除弹确认框：写清找不回来 + 说清消失与保留', (WidgetTester tester) async {
    await seed();
    await pumpDetail(tester);

    await tester.tap(find.byIcon(Icons.more_horiz));
    await settle(tester);
    await tester.tap(find.text('删除宠物档案'));
    await settle(tester);

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('删除这只宠物？'), findsOneWidget);
    expect(find.textContaining('删了就找不回来'), findsOneWidget);
    // 「哪些跟着消失」这一句必须有，否则用户不知道代价。
    expect(find.textContaining('跟着一起没的：体重'), findsOneWidget);
    expect(find.textContaining('别的宠物'), findsOneWidget);
    // 确认按钮是红字，取消是普通按钮。
    final Text confirm = tester.widget<Text>(find.text('删除'));
    expect(confirm.style?.color, T.danger);
    expect(find.text('取消'), findsOneWidget);
  });

  testWidgets('U3 确认框点「取消」不删任何东西', (WidgetTester tester) async {
    await seed();
    await pumpDetail(tester);

    await tester.tap(find.byIcon(Icons.more_horiz));
    await settle(tester);
    await tester.tap(find.text('删除宠物档案'));
    await settle(tester);
    await tester.tap(find.text('取消'));
    await settle(tester);

    final Pet row = await db.select(db.pets).getSingle();
    expect(row.deletedAt, isNull, reason: '取消了就一点都不能删');
    // 详情页还在（没有 pop 走）。
    expect(find.text('乔治'), findsWidgets);
  });

  testWidgets('U4 确认后档案软删，页面退回上一页', (WidgetTester tester) async {
    await seed();

    // 用 Navigator 挂一个「上一页」，才能断言删除后真的退回去了。
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => TextButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => const PetDetailPage(
                      petId: 'pet-1',
                      petName: '乔治',
                    ),
                  ),
                ),
                child: const Text('进详情'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('进详情'));
    await settle(tester);

    await tester.tap(find.byIcon(Icons.more_horiz));
    await settle(tester);
    await tester.tap(find.text('删除宠物档案'));
    await settle(tester);
    await tester.tap(find.text('删除'));
    await settle(tester);

    final Pet row = await db.select(db.pets).getSingle();
    expect(row.deletedAt, isNotNull);
    // 退回上一页：详情页的「更多」按钮已经不在了。
    expect(find.byIcon(Icons.more_horiz), findsNothing);
    expect(find.text('进详情'), findsOneWidget);
  });

  testWidgets('U5 删最后一只宠物 → 档案列表与首页都回到空态', (WidgetTester tester) async {
    await seed();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(theme: buildAppTheme(), home: const PetListPage()),
      ),
    );
    await settle(tester);
    expect(find.text('乔治'), findsWidgets);

    await tester.runAsync(() async {
      await refDelete(tester);
    });
    await settle(tester);

    expect(find.text('乔治'), findsNothing);
    expect(find.textContaining('先建一只宠物的档案'), findsOneWidget);

    // 首页：换成 TodayPage 重建，走的是同一份库。
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(theme: buildAppTheme(), home: const TodayPage()),
      ),
    );
    await settle(tester);
    expect(find.textContaining('还没有宠物档案'), findsOneWidget);
  });
}

/// U5 里不能走 UI（要先从列表进详情再删，会把这条测成流程测试），
/// 直接从仓库调用 —— 这一条要钉的是「删光之后两个页面显示什么」。
Future<void> refDelete(WidgetTester tester) async {
  final BuildContext ctx = tester.element(find.byType(PetListPage));
  final ProviderContainer container =
      ProviderScope.containerOf(ctx, listen: false);
  await container.read(petRepositoryProvider).deletePet('pet-1');
}

Future<void> settle(WidgetTester tester) async {
  for (int i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}
