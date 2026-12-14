import 'package:drift/drift.dart' hide isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/timeline/presentation/timeline_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.memory();
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '乔治',
            species: 'cat',
            createdAt: now,
            updatedAt: now,
          ),
        );
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> settle(WidgetTester tester) async {
    // 不用 pumpAndSettle：加载态的 CircularProgressIndicator 是无限动画，
    // 一旦数据流没在本轮 microtask 里给出首值就会死等。
    for (int i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> pumpTimeline(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const TimelinePage(petId: 'pet-1', petName: '乔治'),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('L1 空时间轴给出引导而不是空白', (WidgetTester tester) async {
    await pumpTimeline(tester);
    expect(find.text('还没有健康记录'), findsOneWidget);
    expect(find.textContaining('就诊、疫苗、驱虫、体重'), findsOneWidget);
  });

  testWidgets('L2 四张表的记录都出现在同一条时间轴上', (WidgetTester tester) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.healthEvents).insert(
          HealthEventsCompanion.insert(
            id: 'ev-1',
            petId: 'pet-1',
            type: 'visit',
            title: '咳嗽加重 · 复诊',
            occurredAt: now,
            costCents: const Value(52000),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.weights).insert(
          WeightsCompanion.insert(
            id: 'w-1',
            petId: 'pet-1',
            grams: 5100,
            measuredAt: now - 3600 * 1000,
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.vaccines).insert(
          VaccinesCompanion.insert(
            id: 'v-1',
            petId: 'pet-1',
            name: '猫三联',
            vaccinatedAt: now - 7200 * 1000,
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.dewormings).insert(
          DewormingsCompanion.insert(
            id: 'd-1',
            petId: 'pet-1',
            kind: 'external',
            drugName: '塞拉菌素',
            usedAt: now - 10800 * 1000,
            createdAt: now,
            updatedAt: now,
          ),
        );

    await pumpTimeline(tester);

    expect(find.text('咳嗽加重 · 复诊'), findsOneWidget);
    expect(find.text('5.10 kg'), findsOneWidget);
    expect(find.text('猫三联'), findsOneWidget);
    expect(find.textContaining('外驱'), findsOneWidget);
    expect(find.text('¥520'), findsOneWidget);
    expect(find.text('就诊'), findsWidgets);
    expect(find.text('疫苗'), findsWidgets);
  });

  testWidgets('L3 点类型筛选只留该类型', (WidgetTester tester) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.healthEvents).insert(
          HealthEventsCompanion.insert(
            id: 'ev-1',
            petId: 'pet-1',
            type: 'visit',
            title: '复诊',
            occurredAt: now,
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.weights).insert(
          WeightsCompanion.insert(
            id: 'w-1',
            petId: 'pet-1',
            grams: 5100,
            measuredAt: now - 3600 * 1000,
            createdAt: now,
            updatedAt: now,
          ),
        );

    await pumpTimeline(tester);
    expect(find.text('复诊'), findsOneWidget);
    expect(find.text('5.10 kg'), findsOneWidget);

    // 筛选条上的"体重"（第二个 pill，第一个是"全部"）
    await tester.tap(find.text('体重').first);
    await settle(tester);

    expect(find.text('5.10 kg'), findsOneWidget);
    expect(find.text('复诊'), findsNothing);
  });

  testWidgets('L4 新增记录后时间轴立刻出现该条', (WidgetTester tester) async {
    await pumpTimeline(tester);
    expect(find.text('还没有健康记录'), findsOneWidget);

    await tester.tap(find.byTooltip('新增记录'));
    await settle(tester);

    await tester.enterText(find.byType(TextField).first, '夜间咳嗽 3 次');
    await tester.tap(find.text('保存'));
    await settle(tester);

    expect(find.text('夜间咳嗽 3 次'), findsOneWidget);
    expect(find.text('还没有健康记录'), findsNothing);
  });
}
