import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/pets/data/pet_repository.dart';
import 'package:petcare/features/pets/presentation/pet_detail_page.dart';
import 'package:petcare/providers.dart';

Future<void> settle(WidgetTester tester) async {
  for (int i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> seed(AppDatabase db) async {
  final int now = DateTime.now().millisecondsSinceEpoch;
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
          createdAt: now,
          updatedAt: now,
        ),
      );
}

Future<void> pumpDetail(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [dbProvider.overrideWithValue(db)],
      child: const MaterialApp(
        home: PetDetailPage(petId: 'pet-1', petName: '乔治'),
      ),
    ),
  );
  await settle(tester);
}

/// 近 7 天卡片在详情页下方，ListView 不会预先构建，必须先滚到它。
Future<void> scrollToWeekly(WidgetTester tester) async {
  await tester.drag(find.byType(ListView), const Offset(0, -520));
  await settle(tester);
  await tester.drag(find.byType(ListView), const Offset(0, -260));
  await settle(tester);
}

void main() {
  late AppDatabase db;

  setUp(() async => db = AppDatabase.memory());
  tearDown(() async => db.close());

  testWidgets('M7 近 7 天：完全没记录时说实话，不给一堆 0', (WidgetTester tester) async {
    await seed(db);
    await pumpDetail(tester, db);
    await scrollToWeekly(tester);
    expect(find.textContaining('这一周还没有记录'), findsOneWidget);
    expect(find.text('日均 0 mL'), findsNothing);
  });

  testWidgets('M8 近 7 天：日均按有记录的自然日数算，稀疏记录不放大', (
    WidgetTester tester,
  ) async {
    await seed(db);
    final DateTime now = DateTime.now();
    final int day0 = DateTime(
      now.year,
      now.month,
      now.day,
      9,
    ).millisecondsSinceEpoch;
    // 两天各记 60 mL，合计 120 → 分母是「有记录的自然日数」2，日均 60
    for (int i = 0; i < 2; i++) {
      await db
          .into(db.dailyLogs)
          .insert(
            DailyLogsCompanion.insert(
              id: 'dl-$i',
              petId: 'pet-1',
              metric: 'water',
              occurredAt: day0 - i * 24 * 3600 * 1000,
              createdAt: day0,
              updatedAt: day0,
            ).copyWith(valueNum: const Value(60)),
          );
    }
    await pumpDetail(tester, db);
    await scrollToWeekly(tester);

    expect(find.text('日均 60 mL · 今日 1 次'), findsOneWidget);
    expect(find.text('记了 2 天'), findsOneWidget);

    final SevenDaySummary s = await PetRepository(db).weeklySummary('pet-1');
    expect(s.waterDays, 2, reason: '分母是有记录的自然日数');
    expect(s.waterCountToday, 1);
    expect(s.waterAvgMl, 60);
  });

  testWidgets('M10 近 7 天：当日次数与日均并排显示，日均分母是自然日数', (
    WidgetTester tester,
  ) async {
    await seed(db);
    final DateTime now = DateTime.now();
    final int day0 = DateTime(
      now.year,
      now.month,
      now.day,
      9,
    ).millisecondsSinceEpoch;
    // 今天 3 条各 20 mL + 昨天 1 条 60 mL
    for (int i = 0; i < 3; i++) {
      await db
          .into(db.dailyLogs)
          .insert(
            DailyLogsCompanion.insert(
              id: 'dl-today-$i',
              petId: 'pet-1',
              metric: 'water',
              occurredAt: day0 + i * 60000,
              createdAt: day0,
              updatedAt: day0,
            ).copyWith(valueNum: const Value(20)),
          );
    }
    await db
        .into(db.dailyLogs)
        .insert(
          DailyLogsCompanion.insert(
            id: 'dl-yesterday',
            petId: 'pet-1',
            metric: 'water',
            occurredAt: day0 - 24 * 3600 * 1000,
            createdAt: day0,
            updatedAt: day0,
          ).copyWith(valueNum: const Value(60)),
        );

    final SevenDaySummary s = await PetRepository(db).weeklySummary('pet-1');
    expect(s.todayEntryCount, 3, reason: '今天 3 条，昨天的不能算进来');
    expect(s.todayText, '今天记了 3 次');
    expect(s.loggedDays, 2, reason: '今天与昨天两个自然日');
    expect(s.waterDays, 2, reason: '分母是有记录的自然日数，不是记录条数 4');
    expect(s.waterCountToday, 3, reason: '今天 3 条，昨天的 1 条不能算进来');
    expect(s.waterAvgMl, 60, reason: '(60+60)/2 天 = 60；按条数会错算成 30');

    await pumpDetail(tester, db);
    await scrollToWeekly(tester);
    expect(find.text('今天记了 3 次'), findsOneWidget);
    expect(find.text('日均 60 mL · 今日 3 次'), findsOneWidget);
  });

  test('M11 近 7 天：零记录时当日次数为 0，日均留空不伪造 0', () async {
    await seed(db);
    final SevenDaySummary s = await PetRepository(db).weeklySummary('pet-1');
    expect(s.hasAny, isFalse);
    expect(s.todayEntryCount, 0);
    expect(s.todayText, '今天还没记');
    expect(s.waterAvgMl, isNull);
    expect(s.foodAvgG, isNull);
    expect(s.waterDays, 0);
    expect(s.foodDays, 0);
    expect(s.waterCountToday, 0);
    expect(s.foodCountToday, 0);
    expect(s.waterText, '今日未记录', reason: '零记录显示「今日未记录」，不显示 0');
    expect(s.foodText, '今日未记录');
  });

  test('M11b 同一天 10 次各 20 mL：分母 1、日均 200，不是 20', () async {
    await seed(db);
    final DateTime now = DateTime.now();
    final int day0 = DateTime(
      now.year,
      now.month,
      now.day,
      9,
    ).millisecondsSinceEpoch;
    for (int i = 0; i < 10; i++) {
      await db
          .into(db.dailyLogs)
          .insert(
            DailyLogsCompanion.insert(
              id: 'dl-10-$i',
              petId: 'pet-1',
              metric: 'water',
              occurredAt: day0 + i * 60000,
              createdAt: day0,
              updatedAt: day0,
            ).copyWith(valueNum: const Value(20)),
          );
    }
    final SevenDaySummary s = await PetRepository(db).weeklySummary('pet-1');
    expect(s.waterDays, 1, reason: '同一天 10 条只算 1 个自然日');
    expect(s.waterAvgMl, 200, reason: '10×20=200，/1 天');
    expect(s.waterCountToday, 10);
    expect(s.waterText, '日均 200 mL · 今日 10 次');
  });

  test('M11c 连续 3 天每天 2 次各 20 mL：分母 3、日均 40', () async {
    await seed(db);
    final DateTime now = DateTime.now();
    final int day0 = DateTime(
      now.year,
      now.month,
      now.day,
      9,
    ).millisecondsSinceEpoch;
    for (int d = 0; d < 3; d++) {
      for (int i = 0; i < 2; i++) {
        await db
            .into(db.dailyLogs)
            .insert(
              DailyLogsCompanion.insert(
                id: 'dl-3-$d-$i',
                petId: 'pet-1',
                metric: 'water',
                occurredAt: day0 - d * 24 * 3600 * 1000 + i * 60000,
                createdAt: day0,
                updatedAt: day0,
              ).copyWith(valueNum: const Value(20)),
            );
      }
    }
    final SevenDaySummary s = await PetRepository(db).weeklySummary('pet-1');
    expect(s.waterDays, 3, reason: '3 个自然日');
    expect(s.waterAvgMl, 40, reason: '3×2×20=120，/3 天');
    expect(s.waterCountToday, 2);
    expect(s.waterText, '日均 40 mL · 今日 2 次');
  });

  testWidgets('M9 近 7 天：体重只给首末差值，一个点时不给结论', (
    WidgetTester tester,
  ) async {
    await seed(db);
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.weights)
        .insert(
          WeightsCompanion.insert(
            id: 'w-1',
            petId: 'pet-1',
            grams: 5100,
            measuredAt: now - 3 * 24 * 3600 * 1000,
            createdAt: now,
            updatedAt: now,
          ),
        );
    final SevenDaySummary one = await PetRepository(db).weeklySummary('pet-1');
    expect(one.weightDeltaG, isNull, reason: '一个点算不上变化');

    await db
        .into(db.weights)
        .insert(
          WeightsCompanion.insert(
            id: 'w-2',
            petId: 'pet-1',
            grams: 5040,
            measuredAt: now,
            createdAt: now,
            updatedAt: now,
          ),
        );
    final SevenDaySummary two = await PetRepository(db).weeklySummary('pet-1');
    expect(two.weightDeltaG, -60);
    expect(two.weightText, '−60 g');
  });
}
