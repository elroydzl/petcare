// A13 附件分类 + PDF 导入的界面接线。
//
// 纯 Dart 的 kindOf / importPdf 在 test/timeline/attachment_store_test.dart 里测；
// 这里只证明界面确实把入口摆出来了、点了不会炸、也不会把布局撑破。
// 真正「选文件 → 打开系统查看器」只能真机验（见 qa/batch4-shots-20261122）。
import 'package:drift/drift.dart' show Value;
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
    // 库里已经有一份 PDF 附件，用来看缩略图分支
    await db
        .into(db.healthEvents)
        .insert(
          HealthEventsCompanion.insert(
            id: 'ev-1',
            petId: 'pet-1',
            type: 'exam',
            title: '血检',
            occurredAt: now,
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db
        .into(db.attachments)
        .insert(
          AttachmentsCompanion.insert(
            id: 'att-1',
            petId: 'pet-1',
            eventId: const Value<String>('ev-1'),
            path: 'lab-1730.pdf',
            kind: const Value<String>('lab'),
            mimeType: const Value<String>('application/pdf'),
            byteSize: const Value<int>(4096),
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
  }

  testWidgets('A13-UI1 新增记录弹层里有「导入 PDF」入口，且命中区不矮于 44', (
    WidgetTester tester,
  ) async {
    await pumpTimeline(tester);
    await openAddSheet(tester);

    final Finder entry = find.byKey(const Key('attachment-add-pdf'));
    expect(entry, findsOneWidget);
    expect(find.text('导入 PDF'), findsOneWidget);

    final Size size = tester.getSize(entry);
    expect(size.height, greaterThanOrEqualTo(44), reason: '触摸目标要够大');
    expect(tester.takeException(), isNull, reason: '弹层不该溢出');
  });

  testWidgets('A13-UI2 点入口不会炸（没有 SAF 通道时按「没选」处理）', (
    WidgetTester tester,
  ) async {
    await pumpTimeline(tester);
    await openAddSheet(tester);

    await tester.tap(find.byKey(const Key('attachment-add-pdf')));
    await settle(tester);

    // 测试环境没有 petcare/saf 通道：pickFile 返回 null，界面静默当作没选，
    // 既不该抛异常，也不该留下一直转的「忙」状态。
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('attachment-add-pdf')), findsOneWidget);
  });

  testWidgets('A13-UI3 改已有记录时同样能导入 PDF', (WidgetTester tester) async {
    await pumpTimeline(tester);

    // 长按记录 → 改这条
    await tester.longPress(find.text('血检'));
    await settle(tester);
    final Finder edit = find.text('改这条记录');
    expect(edit, findsOneWidget, reason: '长按菜单应给出编辑入口');
    await tester.tap(edit);
    await settle(tester);

    expect(find.byKey(const Key('attachment-add-pdf')), findsOneWidget);
  });

  testWidgets('A13-UI4 库里的 PDF 附件按「化验单」渲染，不当图片', (
    WidgetTester tester,
  ) async {
    await pumpTimeline(tester);
    await tester.longPress(find.text('血检'));
    await settle(tester);
    final Finder edit = find.text('改这条记录');
    expect(edit, findsOneWidget, reason: '长按菜单应给出编辑入口');
    await tester.tap(edit);
    await settle(tester);

    // 缩略图区显示的是分类标签，不是 Image（文件在测试环境本来也不存在）
    expect(find.text('化验单'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
