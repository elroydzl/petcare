// A14 第 2、3 步：时间线按类型分渲染 + 点开链路。
//
// 第 2 步：附件缩略图区不再把 PDF 当图片画（破图），报告类走「图标卡片」，
//         且照片排在报告前面，扫一眼就能分两类。
// 第 3 步：点记录行 / 点缩略图都能进查看器，查看器对非图片给的是
//         类型 + 原名 + 「用系统查看器打开」，不是「这张图找不到了」。
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/timeline/data/attachment_store.dart';
import 'package:petcare/features/timeline/presentation/timeline_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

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
    await db
        .into(db.healthEvents)
        .insert(
          HealthEventsCompanion.insert(
            id: 'ev-mix',
            petId: 'pet-1',
            type: 'exam',
            title: '复查',
            occurredAt: now,
            createdAt: now,
            updatedAt: now,
          ),
        );
    // 两条记录构成陷阱：一条混装图片 + 报告，一条只有文字。
    await db
        .into(db.healthEvents)
        .insert(
          HealthEventsCompanion.insert(
            id: 'ev-plain',
            petId: 'pet-1',
            type: 'visit',
            title: '普通复诊',
            occurredAt: now - 86400000,
            createdAt: now,
            updatedAt: now,
          ),
        );

    // 报告排在前、照片排在后的插入顺序 —— 落库顺序不该决定显示顺序。
    await db
        .into(db.attachments)
        .insert(
          AttachmentsCompanion.insert(
            id: 'att-lab',
            petId: 'pet-1',
            eventId: const Value<String>('ev-mix'),
            path: 'pet-1-1730000000000-血检.pdf',
            kind: const Value<String>('pdf'),
            mimeType: const Value<String>('application/pdf'),
            caption: const Value<String>('blood_routine'),
            byteSize: const Value<int>(4096),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db
        .into(db.attachments)
        .insert(
          AttachmentsCompanion.insert(
            id: 'att-img',
            petId: 'pet-1',
            eventId: const Value<String>('ev-mix'),
            path: 'pet-1-1730000000001.jpg',
            kind: const Value<String>('image'),
            mimeType: const Value<String>('image/jpeg'),
            byteSize: const Value<int>(2048),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db
        .into(db.attachments)
        .insert(
          AttachmentsCompanion.insert(
            id: 'att-xray',
            petId: 'pet-1',
            eventId: const Value<String>('ev-mix'),
            path: 'pet-1-1730000000002-片子.pdf',
            kind: const Value<String>('pdf'),
            mimeType: const Value<String>('application/pdf'),
            caption: const Value<String>('xray'),
            byteSize: const Value<int>(8192),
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

  testWidgets('T2-1 报告走图标卡片，不再出现图片解码失败的破图占位', (
    WidgetTester tester,
  ) async {
    await pumpTimeline(tester);

    // 血常规（caption 已分类）与 X光 的缩略图各自是图标卡片
    final Finder labCard = find.byKey(
      const Key('entry-thumb-pet-1-1730000000000-血检.pdf'),
    );
    final Finder xrayCard = find.byKey(
      const Key('entry-thumb-pet-1-1730000000002-片子.pdf'),
    );
    expect(
      find.descendant(of: labCard, matching: find.byIcon(Icons.bloodtype_outlined)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: xrayCard,
        matching: find.byIcon(Icons.medical_information_outlined),
      ),
      findsOneWidget,
    );
    // 破图图标一个都不该有
    expect(find.byIcon(Icons.broken_image_outlined), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('T2-2 照片排在报告前面（与落库顺序无关）', (WidgetTester tester) async {
    await pumpTimeline(tester);

    final Offset img = tester.getCenter(find.byKey(const Key('entry-thumb-pet-1-1730000000001.jpg')));
    final Offset lab = tester.getCenter(
      find.byKey(const Key('entry-thumb-pet-1-1730000000000-血检.pdf')),
    );
    expect(img.dx, lessThan(lab.dx), reason: '照片段在报告段左边');
  });

  testWidgets('T3-1 点有附件的记录行直接进查看器', (WidgetTester tester) async {
    await pumpTimeline(tester);

    // 点标题区（缩略图有自己的手势，点图走「点哪张看哪张」）
    await tester.tap(find.text('复查'));
    await settle(tester);

    // 进了查看器：三份附件、从第一份（照片）开始
    expect(find.text('1 / 3'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('T3-2 没附件的记录行点了不跳（不做骗人的可点区域）', (
    WidgetTester tester,
  ) async {
    await pumpTimeline(tester);

    await tester.tap(find.byKey(const Key('timeline-row-ev-plain')));
    await settle(tester);

    expect(find.text('用系统查看器打开'), findsNothing);
    expect(find.text('普通复诊'), findsOneWidget, reason: '还停在时间线');
  });

  testWidgets('T3-3 点报告缩略图进的就是那一份，不是从头开始', (
    WidgetTester tester,
  ) async {
    await pumpTimeline(tester);

    await tester.tap(
      find.byKey(const Key('entry-thumb-pet-1-1730000000002-片子.pdf')),
    );
    await settle(tester);

    // 查看器标题：只有 xray 这一份被聚焦时是类型名；多份时是页码。
    expect(find.text('X光'), findsWidgets);
    expect(find.text('用系统查看器打开'), findsOneWidget);
  });

  testWidgets('T3-4 查看器显示的是可读原名，不是落盘名', (
    WidgetTester tester,
  ) async {
    await pumpTimeline(tester);

    await tester.tap(
      find.byKey(const Key('entry-thumb-pet-1-1730000000000-血检.pdf')),
    );
    await settle(tester);

    expect(find.text('血检.pdf'), findsOneWidget);
    expect(find.text('pet-1-1730000000000-血检.pdf'), findsNothing);
  });

  group('P prettyName 反解', () {
    test('P9 新命名剥掉 owner/epoch 前缀', () {
      expect(
        AttachmentStore.prettyName('pet-1-1730000000000-生化 2026.11.pdf'),
        '生化 2026.11.pdf',
      );
    });

    test('P10 老命名（无原名）退回日期 + 后缀', () {
      final String got = AttachmentStore.prettyName('pet-1-1730000000000.pdf');
      expect(got.contains('2024'), isTrue);
      expect(got.contains('PDF'), isTrue);
    });

    test('P11 认不出的名字原样返回，不吞掉', () {
      expect(AttachmentStore.prettyName('weird.pdf'), 'weird.pdf');
    });
  });
}
