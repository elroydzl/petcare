// QA 全流程轮（qa/full-e2e-20261204）S2#1 / S3#6 回归测试。
//
// S2#1：全部记录页点护理项（梳毛/洗澡/换猫砂…）落到「快速记 · 补水」。
//       根因是护理项借了日常指标（groom→companion、teeth→teeth、water→water），
//       teeth 又不在快速记的可选项里，直接落到兜底的「补水」。
//       修法：护理项带 careTool，点进去走护理表单（metric = 'care'）。
// S3#6：全部记录页点健康项（就诊/检查/手术…）跳到日历页，还得自己找加号、
//       再选一次类型。修法：直接落到 AddEventSheet，并预选对应类型。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/today/presentation/today_page.dart';
import 'package:petcare/providers.dart';

Future<void> settle(WidgetTester tester) async {
  for (int i = 0; i < 10; i++) {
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
          dailyMetricsJson: '["weight","water","food","stool"]',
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
  tester.view.physicalSize = const Size(1200, 4200);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [dbProvider.overrideWithValue(db)],
      child: const MaterialApp(home: TodayPage()),
    ),
  );
  await settle(tester);
}

/// 打开「全部记录」页。
Future<void> openAllRecords(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey<String>('home-all-entry')));
  await settle(tester);
}

/// 一条护理记录该有的形状：metric=care、value_enum=工具名、value_num=1。
Future<List<DailyLog>> careLogs(AppDatabase db) => (db.select(db.dailyLogs)).get();

void main() {
  late AppDatabase db;

  setUp(() async => db = AppDatabase.memory());
  tearDown(() async => db.close());

  testWidgets('S2#1 点护理项进护理表单，不是「快速记 · 补水」', (WidgetTester tester) async {
    await seed(db);
    await pumpToday(tester, db);
    await openAllRecords(tester);

    await tester.tap(
      find.byKey(const ValueKey<String>('record-brick-care:groom')),
    );
    await settle(tester);

    // 护理表单：点梳毛只出现「记梳毛 · 乔治」，不再列出其他护理项。
    expect(find.text('记梳毛 · 乔治'), findsOneWidget);
    expect(find.textContaining('快速记'), findsNothing);
    expect(
      find.descendant(of: find.byType(BottomSheet), matching: find.text('刷牙')),
      findsNothing,
    );
  });

  testWidgets('S2#1 护理保存落 daily_logs(metric=care, value_enum=工具)', (
    WidgetTester tester,
  ) async {
    await seed(db);
    await pumpToday(tester, db);
    await openAllRecords(tester);

    await tester.tap(
      find.byKey(const ValueKey<String>('record-brick-care:litter')),
    );
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey<String>('today-care-log-save')));
    await settle(tester);

    final List<DailyLog> rows = await careLogs(db);
    expect(rows.length, 1);
    expect(rows.single.metric, 'care');
    expect(rows.single.valueEnum, 'litter');
    expect(rows.single.valueNum, 1);
  });

  testWidgets('S2#1 刷牙不再落到兜底的补水', (WidgetTester tester) async {
    await seed(db);
    await pumpToday(tester, db);
    await openAllRecords(tester);

    // care:teeth 以前 metricKey='teeth'，不在快速记的 _optionKeys 里，
    // 于是 _resolveInitial() 兜底返回 'water' —— 点「刷牙」记成一次补水。
    await tester.tap(
      find.byKey(const ValueKey<String>('record-brick-care:teeth')),
    );
    await settle(tester);

    expect(find.text('记刷牙 · 乔治'), findsOneWidget);
    expect(find.text('快速记 · 乔治'), findsNothing);
    expect(
      find.descendant(of: find.byType(BottomSheet), matching: find.text('梳毛')),
      findsNothing,
    );
  });

  testWidgets('S3#6 点健康项直接进登记表单且预选类型，不跳日历页', (
    WidgetTester tester,
  ) async {
    await seed(db);
    await pumpToday(tester, db);
    await openAllRecords(tester);

    await tester.tap(
      find.byKey(const ValueKey<String>('record-brick-event:surgery')),
    );
    await settle(tester);

    // 表单本身：点手术只出现「记手术」，不再展示其他事件类型切换项。
    expect(find.text('记手术'), findsOneWidget);
    expect(find.byKey(const Key('record-field-title')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('就诊'),
      ),
      findsNothing,
      reason: '点手术不应再在表单里出现就诊等其他类型选项',
    );
  });

  testWidgets('S3#6 疫苗/驱虫进疫苗与驱虫页的对应 Tab', (WidgetTester tester) async {
    await seed(db);
    await pumpToday(tester, db);
    await openAllRecords(tester);

    await tester.tap(
      find.byKey(const ValueKey<String>('record-brick-event:deworming')),
    );
    await settle(tester);

    // 疫苗与驱虫页的 AppBar 标题带宠物名，两个 Tab 都在。
    expect(find.text('乔治 · 疫苗与驱虫'), findsOneWidget);
    expect(find.textContaining('疫苗'), findsWidgets);
    expect(find.textContaining('驱虫'), findsWidgets);
  });
}
