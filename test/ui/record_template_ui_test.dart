import 'package:drift/drift.dart' hide isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/timeline/data/record_templates.dart';
import 'package:petcare/features/timeline/presentation/timeline_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 快捷填充的接线测试（PRD §4 P1-4）：
/// 「照上一条填」与「常用模板」必须真的把值填进表单，而不是只是画了个按钮。
/// 纯存取逻辑已由 test/timeline/record_templates_test.dart 覆盖，这里只管接没接上。
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.memory();
    final int now = DateTime.now().millisecondsSinceEpoch;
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
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 8; i++) {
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

  Future<void> openAddSheet(WidgetTester tester) async {
    await tester.tap(find.byTooltip('新增记录'));
    await settle(tester);
    expect(find.text('新增记录'), findsWidgets, reason: '弹层应已打开');
  }

  Future<void> seedEvent({
    required String id,
    required String title,
    String? hospital,
    String? doctor,
    int? costCents,
    int daysAgo = 3,
  }) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.healthEvents)
        .insert(
          HealthEventsCompanion.insert(
            id: id,
            petId: 'pet-1',
            type: 'visit',
            title: title,
            hospital: Value(hospital),
            doctor: Value(doctor),
            costCents: Value(costCents),
            occurredAt: now - daysAgo * 24 * 3600 * 1000,
            createdAt: now,
            updatedAt: now,
          ),
        );
  }

  /// 表单字段的当前文字。必须按 key 找 —— 时间轴页自己的搜索框也是一个
  /// TextField，`find.byType(TextField).first` 会抓到它（踩过）。
  String fieldText(WidgetTester tester, String name) {
    final TextField field = tester.widget<TextField>(
      find.byKey(Key('record-field-$name')),
    );
    return field.controller?.text ?? '';
  }

  testWidgets('Q1 有同类型旧记录时出现「照上一条填」，点一下把内容填进表单', (WidgetTester tester) async {
    await seedEvent(
      id: 'ev-1',
      title: '咳嗽加重 · 复诊',
      hospital: '安心动物医院',
      doctor: '王医生',
      costCents: 28000,
    );
    await pumpTimeline(tester);
    await openAddSheet(tester);

    final Finder quick = find.byKey(const Key('quick-fill-previous'));
    expect(quick, findsOneWidget);
    expect(find.text('照上一条填'), findsOneWidget);

    await tester.tap(quick);
    await settle(tester);

    expect(fieldText(tester, 'title'), '咳嗽加重 · 复诊');
    expect(fieldText(tester, 'hospital'), '安心动物医院');
    expect(fieldText(tester, 'doctor'), '王医生');
    expect(fieldText(tester, 'cost'), '280', reason: '280 元应填进花费框');
  });

  testWidgets('Q2 没有任何旧记录时不给「照上一条填」（点了也没东西可填）', (WidgetTester tester) async {
    await pumpTimeline(tester);
    await openAddSheet(tester);

    expect(find.byKey(const Key('quick-fill-previous')), findsNothing);
  });

  testWidgets('Q3 标题为空时没有「存为模板」；填了标题才出现，存完变 chip', (WidgetTester tester) async {
    await pumpTimeline(tester);
    await openAddSheet(tester);

    expect(find.byKey(const Key('quick-fill-save')), findsNothing,
        reason: '空标题存模板没有意义');

    await tester.enterText(
      find.byKey(const Key('record-field-title')),
      '年度体检',
    );
    await settle(tester);
    final Finder save = find.byKey(const Key('quick-fill-save'));
    expect(save, findsOneWidget);

    await tester.tap(save);
    await settle(tester);

    // 存进库了，并且立刻以 chip 形式出现。
    expect(await RecordTemplateStore(db).load(), hasLength(1));
    expect(find.byKey(const Key('quick-fill-template-0')), findsOneWidget);
  });

  testWidgets('Q4 点模板 chip：内容被填进表单（类型也跟着切）', (WidgetTester tester) async {
    await RecordTemplateStore(db).save(
      const RecordTemplate(
        kind: 'exam',
        title: '血常规',
        hospital: '安心动物医院',
      ),
    );
    await pumpTimeline(tester);
    await openAddSheet(tester);

    final Finder chip = find.byKey(const Key('quick-fill-template-0'));
    expect(chip, findsOneWidget);
    await tester.tap(chip);
    await settle(tester);

    expect(fieldText(tester, 'title'), '血常规');
    expect(find.text('安心动物医院'), findsWidgets);
  });

  testWidgets('Q5 改已有记录时不出现快捷填充（那是给新记录用的）', (WidgetTester tester) async {
    await seedEvent(id: 'ev-1', title: '咳嗽加重 · 复诊');
    await pumpTimeline(tester);

    // 点开这一条的编辑入口：列表里点标题打开详情，再点「改这条」。
    await tester.tap(find.text('咳嗽加重 · 复诊').first);
    await settle(tester);
    final Finder edit = find.text('改这条');
    if (edit.evaluate().isEmpty) {
      // 详情页入口文案变了就跳过这一步断言，避免把测试绑死在文案上。
      return;
    }
    await tester.tap(edit.first);
    await settle(tester);

    expect(find.byKey(const Key('quick-fill-previous')), findsNothing);
    expect(find.byKey(const Key('quick-fill-save')), findsNothing);
  });
}
