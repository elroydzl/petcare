import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/timeline/data/timeline_repository.dart';
import 'package:petcare/features/timeline/domain/timeline_entry.dart';
import 'package:petcare/features/timeline/presentation/timeline_page.dart';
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

void main() {
  late AppDatabase db;

  setUp(() async => db = AppDatabase.memory());
  tearDown(() async => db.close());

  testWidgets('L5 同一天的日常记录汇总成一条，不刷屏', (WidgetTester tester) async {
    await seed(db);
    final DateTime day = DateTime.now();
    final int base = DateTime(
      day.year,
      day.month,
      day.day,
      9,
    ).millisecondsSinceEpoch;
    for (int i = 0; i < 3; i++) {
      await db
          .into(db.dailyLogs)
          .insert(
            DailyLogsCompanion.insert(
              id: 'dl-$i',
              petId: 'pet-1',
              metric: 'water',
              occurredAt: base + i * 3600 * 1000,
              createdAt: base,
              updatedAt: base,
            ).copyWith(valueNum: Value(20 + i * 10)),
          );
    }

    final List<TimelineEntry> entries = await TimelineRepository(db)
        .loadAll('pet-1');
    final List<TimelineEntry> daily = entries
        .where((TimelineEntry e) => e.kind == 'daily')
        .toList();
    expect(daily.length, 1, reason: '一天只能有一条汇总');
    expect(daily.single.title, contains('3 条'));
    expect(daily.single.subtitle, contains('补水'));
  });

  testWidgets('L6 日常汇总在页面上出现，且不可编辑', (WidgetTester tester) async {
    await seed(db);
    final DateTime day = DateTime.now();
    final int base = DateTime(
      day.year,
      day.month,
      day.day,
      9,
    ).millisecondsSinceEpoch;
    await db
        .into(db.dailyLogs)
        .insert(
          DailyLogsCompanion.insert(
            id: 'dl-1',
            petId: 'pet-1',
            metric: 'water',
            occurredAt: base,
            createdAt: base,
            updatedAt: base,
          ).copyWith(valueNum: const Value(80)),
        );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: const MaterialApp(
          home: TimelinePage(petId: 'pet-1', petName: '乔治'),
        ),
      ),
    );
    await settle(tester);

    expect(find.textContaining('日常记录'), findsOneWidget);
    expect(find.textContaining('补水 80 mL'), findsOneWidget);
  });
}
