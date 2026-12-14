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

/// 页面上多了筛选搜索框，表单里的输入框要把它排除在外，否则
/// `find.byType(TextField)` 会一次命中两个（Too many elements）。
Finder get formTextFields => find.byWidgetPredicate(
  (Widget w) => w is TextField && w.key != const Key('timeline-filter-search'),
);

Future<void> seed(
  AppDatabase db, {
  bool withWeight = true,
  bool withEvent = true,
  bool withVaccine = false,
}) async {
  final int at = DateTime.now().millisecondsSinceEpoch;
  await db
      .into(db.speciesProfiles)
      .insert(
        SpeciesProfilesCompanion.insert(
          code: 'cat',
          displayName: '猫',
          dailyMetricsJson: '["weight"]',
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
  if (withWeight) {
    await db
        .into(db.weights)
        .insert(
          WeightsCompanion.insert(
            id: 'w-1',
            petId: 'pet-1',
            grams: 5100,
            measuredAt: at - 3 * 24 * 3600 * 1000,
            createdAt: at,
            updatedAt: at,
          ),
        );
  }
  if (withEvent) {
    await db
        .into(db.healthEvents)
        .insert(
          HealthEventsCompanion.insert(
            id: 'ev-1',
            petId: 'pet-1',
            type: 'visit',
            title: '咳嗽加重 · 复诊',
            occurredAt: at - 5 * 24 * 3600 * 1000,
            createdAt: at,
            updatedAt: at,
          ),
        );
  }
  if (withVaccine) {
    await db
        .into(db.vaccines)
        .insert(
          VaccinesCompanion.insert(
            id: 'vx-1',
            petId: 'pet-1',
            name: '猫三联',
            vaccinatedAt: at - 30 * 24 * 3600 * 1000,
            createdAt: at,
            updatedAt: at,
          ),
        );
  }
}

Future<void> pumpTimeline(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [dbProvider.overrideWithValue(db)],
      child: const MaterialApp(
        home: TimelinePage(petId: 'pet-1', petName: '乔治'),
      ),
    ),
  );
  await settle(tester);
}

void main() {
  late AppDatabase db;

  setUp(() async => db = AppDatabase.memory());
  tearDown(() async => db.close());

  testWidgets('E1 长按体重给「改体重」，长按就诊给「改这条记录」', (WidgetTester tester) async {
    await seed(db);
    await pumpTimeline(tester, db);

    await tester.longPress(find.text('5.10 kg'));
    await settle(tester);
    expect(find.text('改体重'), findsOneWidget);
    expect(find.text('删除这一条'), findsOneWidget);
    expect(find.text('改这条记录'), findsNothing);
    expect(find.text('这一类暂不支持编辑'), findsNothing);

    // 关掉弹层
    await tester.tapAt(const Offset(200, 40));
    await settle(tester);

    await tester.longPress(find.text('咳嗽加重 · 复诊'));
    await settle(tester);
    expect(find.text('改这条记录'), findsOneWidget);
    expect(find.text('改体重'), findsNothing);
    expect(find.text('删除这一条'), findsOneWidget);
    expect(find.text('这一类暂不支持编辑'), findsNothing);
  });

  testWidgets('E1b 点「改这条记录」→ 表单回填原值，改名后写回同一条', (WidgetTester tester) async {
    await seed(db);
    await pumpTimeline(tester, db);

    await tester.longPress(find.text('咳嗽加重 · 复诊'));
    await settle(tester);
    await tester.tap(find.text('改这条记录'));
    await settle(tester);

    expect(find.text('改这条记录'), findsOneWidget, reason: '表单标题应切到编辑态');
    expect(find.text('咳嗽加重 · 复诊'), findsWidgets, reason: '标题要回填');

    await tester.enterText(formTextFields.first, '复诊（已好转）');
    await settle(tester);
    await tester.tap(find.text('保存'));
    await settle(tester);

    final List<HealthEvent> rows = await db.select(db.healthEvents).get();
    expect(rows.length, 1, reason: '编辑不能新增一条');
    expect(rows.single.title, '复诊（已好转）');
  });

  testWidgets('E2 疫苗这类不支持编辑，入口必须是真的 disabled', (WidgetTester tester) async {
    await seed(db, withVaccine: true);
    await pumpTimeline(tester, db);
    await tester.longPress(find.text('猫三联'));
    await settle(tester);
    final ListTile tile = tester.widget<ListTile>(
      find.ancestor(
        of: find.text('这一类暂不支持编辑'),
        matching: find.byType(ListTile),
      ),
    );
    expect(tile.enabled, isFalse, reason: '不能做一个点进去发现改不了的按钮');
  });

  testWidgets('E3 删除体重 → 软删（行还在，deleted_at 有值），时间轴立刻消失', (
    WidgetTester tester,
  ) async {
    await seed(db);
    await pumpTimeline(tester, db);
    expect(find.text('5.10 kg'), findsOneWidget);

    await tester.longPress(find.text('5.10 kg'));
    await settle(tester);
    await tester.runAsync(() async {
      await tester.tap(find.text('删除这一条'));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 120));
    });
    await settle(tester);

    // 确认对话框
    expect(find.text('删除这一条？'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(TextButton, '删除'));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await settle(tester);

    final List<Weight> rows = await db.select(db.weights).get();
    expect(rows.length, 1, reason: '物理删除会让同步另一端把它当新数据再传回来');
    expect(rows.first.deletedAt, isNotNull);
    expect(find.text('5.10 kg'), findsNothing);
  });

  testWidgets('E4 改体重：kg 输入换算成克存库，时间轴显示新值', (WidgetTester tester) async {
    await seed(db);
    await pumpTimeline(tester, db);

    await tester.longPress(find.text('5.10 kg'));
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, '改体重'));
    await settle(tester);
    expect(
      find.byType(AlertDialog),
      findsOneWidget,
      reason: '菜单关掉后应继续弹出改体重对话框',
    );
    await settle(tester);

    expect(find.text('单位：kg'), findsOneWidget);
    await tester.enterText(formTextFields, '4.9');
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(TextButton, '保存'));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await settle(tester);

    final Weight row = await (db.select(
      db.weights,
    )..where(($WeightsTable t) => t.id.equals('w-1'))).getSingle();
    expect(row.grams, 4900, reason: 'kg 输入必须换成克再存，否则和异宠数据混在一起就错了');
    expect(find.text('4.90 kg'), findsOneWidget);
    expect(find.text('5.10 kg'), findsNothing);
  });

  testWidgets('E5 改体重：异宠按 g 输入，不乘 1000', (WidgetTester tester) async {
    final int at = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.pets)
        .insert(
          PetsCompanion.insert(
            id: 'pet-2',
            name: '阿蓝',
            species: 'bird',
            createdAt: at,
            updatedAt: at,
          ),
        );
    await db
        .into(db.weights)
        .insert(
          WeightsCompanion.insert(
            id: 'w-2',
            petId: 'pet-2',
            grams: 82,
            measuredAt: at - 24 * 3600 * 1000,
            precisionUnit: const Value<String>('g'),
            createdAt: at,
            updatedAt: at,
          ),
        );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: const MaterialApp(
          home: TimelinePage(petId: 'pet-2', petName: '阿蓝'),
        ),
      ),
    );
    await settle(tester);

    await tester.longPress(find.text('82 g'));
    await settle(tester);
    await tester.runAsync(() async {
      await tester.tap(find.text('改体重'));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 120));
    });
    await settle(tester);

    expect(find.text('单位：g'), findsOneWidget);
    await tester.enterText(formTextFields, '85');
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(TextButton, '保存'));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await settle(tester);

    final Weight row = await (db.select(
      db.weights,
    )..where(($WeightsTable t) => t.id.equals('w-2'))).getSingle();
    expect(row.grams, 85);
    expect(find.text('85 g'), findsOneWidget);
  });

  testWidgets('E6 时间轴条目带上 sourceId，删除后其它条目不受影响', (WidgetTester tester) async {
    await seed(db);
    final List<TimelineEntry> entries = await TimelineRepository(db)
        .loadAll('pet-1');
    expect(entries.length, 2);
    final TimelineEntry weight = entries.firstWhere(
      (TimelineEntry e) => e.kind == 'weight',
    );
    expect(weight.sourceId, 'w-1');
    expect(weight.isEditable, isTrue);
    final TimelineEntry event = entries.firstWhere(
      (TimelineEntry e) => e.kind == 'visit',
    );
    expect(event.sourceId, 'ev-1');
    expect(event.isEditable, isTrue);

    await TimelineRepository(db).deleteEntry(weight);
    final List<TimelineEntry> after = await TimelineRepository(db)
        .loadAll('pet-1');
    expect(after.length, 1);
    expect(after.first.kind, 'visit');
  });
}
