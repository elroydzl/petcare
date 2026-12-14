import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/today/presentation/today_page.dart';
import 'package:petcare/providers.dart';

Future<void> settle(WidgetTester tester) async {
  for (int i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> seed(AppDatabase db) async {
  final int at = DateTime.now().millisecondsSinceEpoch;
  await db
      .into(db.speciesProfiles)
      .insert(
        SpeciesProfilesCompanion.insert(
          code: 'cat',
          displayName: '猫',
          dailyMetricsJson: '["weight","water","food","stool","breath"]',
        ),
      );
  await db
      .into(db.pets)
      .insert(
        PetsCompanion.insert(
          id: 'pet-1',
          name: '乔治',
          species: 'cat',
          createdAt: at,
          updatedAt: at,
        ),
      );
}

Future<void> pumpToday(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [dbProvider.overrideWithValue(db)],
      child: const MaterialApp(home: TodayPage()),
    ),
  );
  await settle(tester);
}

void main() {
  late AppDatabase db;

  setUp(() async => db = AppDatabase.memory());
  tearDown(() async => db.close());

  testWidgets('Q1 快速记弹层给出常用档位，一键就有数据', (WidgetTester tester) async {
    await seed(db);
    await pumpToday(tester, db);

    // 先建页面，再操作，再看界面（bug-list 第一条规则）。
    //
    // 2026-11-25 改版：底部 FAB 的「快速记」换成了六条横条的快速记弹窗
    // （一键即记，没有档位）。档位面板现在从指标卡进入，所以这里点「补水」
    // 卡——面板本身的行为一个字没改，Q1–Q3 守的就是这个面板。
    await tester.tap(find.text('补水'));
    await settle(tester);
    expect(find.text('记补水 · 乔治'), findsOneWidget);
    expect(
      find.byType(ChoiceChip),
      findsNothing,
      reason: '点补水进入只显示补水，不显示其他指标切换芯片',
    );
    expect(find.text('20 mL'), findsOneWidget, reason: '补水档位应该有常用量');

    await tester.runAsync(() async {
      await tester.tap(find.text('20 mL'));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await settle(tester);

    final List<DailyLog> logs = await db.select(db.dailyLogs).get();
    expect(logs.length, 1);
    expect(logs.single.metric, 'water');
    expect(logs.single.valueNum, 20);
  });

  testWidgets('Q2 点进食直接给出克数档位，不出现其他指标芯片', (WidgetTester tester) async {
    await seed(db);
    await pumpToday(tester, db);
    await tester.tap(find.text('进食'));
    await settle(tester);

    expect(find.text('记进食 · 乔治'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.text('30 g'), findsOneWidget);
    expect(find.text('20 mL'), findsNothing);
  });

  testWidgets('Q3 点排便直接显示性状按钮，不显示数字档位及其他指标芯片', (WidgetTester tester) async {
    await seed(db);
    await pumpToday(tester, db);
    await tester.tap(find.text('排便'));
    await settle(tester);

    expect(find.text('记排便 · 乔治'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.text('正常'), findsOneWidget);
    expect(find.textContaining('或自己填'), findsNothing);
  });
}
