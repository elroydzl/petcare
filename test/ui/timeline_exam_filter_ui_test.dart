// A13 检查类型分类的界面接线。
//
// 领域层（字典 / 兜底 / 落库 / 筛选）在 test/timeline/exam_category_test.dart；
// 这里只证明三件事：筛选栏按库里真有的检查类型出 pill、点 pill 能筛出东西、
// 附件缩略图不再把 PDF 当图片画。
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
  late int now;

  setUp(() async {
    db = AppDatabase.memory();
    now = DateTime.now().millisecondsSinceEpoch;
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

  tearDown(() async => db.close());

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

  /// 造一条带 PDF 附件的记录。`caption` 就是落库的检查类型。
  Future<void> seedReport({
    required String eventId,
    required String title,
    required String fileName,
    required String caption,
    int daysAgo = 0,
  }) async {
    final int at = now - daysAgo * 24 * 3600 * 1000;
    await db
        .into(db.healthEvents)
        .insert(
          HealthEventsCompanion.insert(
            id: eventId,
            petId: 'pet-1',
            type: 'exam',
            title: title,
            occurredAt: at,
            createdAt: at,
            updatedAt: at,
          ),
        );
    await db
        .into(db.attachments)
        .insert(
          AttachmentsCompanion.insert(
            id: 'att-$eventId',
            petId: 'pet-1',
            eventId: Value<String>(eventId),
            path: fileName,
            kind: const Value<String>('pdf'),
            mimeType: const Value<String>('application/pdf'),
            byteSize: const Value<int>(4096),
            caption: Value<String>(caption),
            createdAt: at,
            updatedAt: at,
          ),
        );
  }

  testWidgets('E1 库里没有检查单时，筛选栏不出现检查类型那一行', (
    WidgetTester tester,
  ) async {
    await pumpTimeline(tester);

    expect(find.text('还没有健康记录'), findsOneWidget);
    expect(find.byKey(const Key('timeline-exam-filter')), findsNothing);
  });

  testWidgets('E2 库里有什么类型才出什么 pill，不让用户点进空结果', (
    WidgetTester tester,
  ) async {
    await seedReport(
      eventId: 'ev-1',
      title: '三月复查',
      fileName: 'lab-1730.pdf',
      caption: 'blood_routine',
    );
    await seedReport(
      eventId: 'ev-2',
      title: '腹部影像',
      fileName: 'us-1.pdf',
      caption: 'ultrasound',
    );
    await pumpTimeline(tester);

    expect(find.byKey(const Key('timeline-exam-filter')), findsOneWidget);
    expect(find.byKey(const Key('exam-pill-blood_routine')), findsOneWidget);
    expect(find.byKey(const Key('exam-pill-ultrasound')), findsOneWidget);
    // 库里没有的检查类型不该出现在筛选栏上
    expect(find.byKey(const Key('exam-pill-biochem')), findsNothing);
    expect(find.byKey(const Key('exam-pill-xray')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('E3 点「血常规」只剩血常规那张，点第二下恢复全部', (
    WidgetTester tester,
  ) async {
    await seedReport(
      eventId: 'ev-1',
      title: '三月复查',
      fileName: 'lab-1730.pdf',
      caption: 'blood_routine',
    );
    await seedReport(
      eventId: 'ev-2',
      title: '腹部影像',
      fileName: 'us-1.pdf',
      caption: 'ultrasound',
    );
    await pumpTimeline(tester);
    expect(find.text('三月复查'), findsOneWidget);
    expect(find.text('腹部影像'), findsOneWidget);

    await tester.tap(find.byKey(const Key('exam-pill-blood_routine')));
    await settle(tester);
    expect(find.text('三月复查'), findsOneWidget);
    expect(find.text('腹部影像'), findsNothing);
    expect(find.text('清除筛选'), findsOneWidget, reason: '选了类型要能一键清掉');

    await tester.tap(find.byKey(const Key('exam-pill-blood_routine')));
    await settle(tester);
    expect(find.text('腹部影像'), findsOneWidget);
    expect(find.text('清除筛选'), findsNothing);
  });

  testWidgets('E4 检查类型单选，点第二个会切换到第二个', (
    WidgetTester tester,
  ) async {
    await seedReport(
      eventId: 'ev-1',
      title: '三月复查',
      fileName: 'lab-1730.pdf',
      caption: 'blood_routine',
    );
    await seedReport(
      eventId: 'ev-2',
      title: '腹部影像',
      fileName: 'us-1.pdf',
      caption: 'ultrasound',
    );
    await seedReport(
      eventId: 'ev-3',
      title: '皮肤刮片',
      fileName: 'cyto-1.pdf',
      caption: 'cytology',
    );
    await pumpTimeline(tester);

    await tester.tap(find.byKey(const Key('exam-pill-blood_routine')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('exam-pill-cytology')));
    await settle(tester);

    expect(find.text('三月复查'), findsNothing);
    expect(find.text('皮肤刮片'), findsOneWidget);
    expect(find.text('腹部影像'), findsNothing);
  });

  testWidgets('E5 检查类型与记录类型可以叠加筛', (WidgetTester tester) async {
    await seedReport(
      eventId: 'ev-1',
      title: '三月复查',
      fileName: 'lab-1730.pdf',
      caption: 'blood_routine',
    );
    await db
        .into(db.weights)
        .insert(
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

    await tester.tap(find.byKey(const Key('exam-pill-blood_routine')));
    await settle(tester);
    expect(find.text('三月复查'), findsOneWidget);
    expect(find.text('5.10 kg'), findsNothing);

    // 再按记录类型「体重」筛：两个条件是「且」，结果应该空
    await tester.tap(find.text('体重').first);
    await settle(tester);
    expect(find.text('没有符合条件的记录'), findsOneWidget);
  });

  testWidgets('E6 搜「血常规」能搜到挂了血常规检查单的记录', (
    WidgetTester tester,
  ) async {
    await seedReport(
      eventId: 'ev-1',
      title: '三月复查',
      fileName: 'lab-1730.pdf',
      caption: 'blood_routine',
    );
    await seedReport(
      eventId: 'ev-2',
      title: '腹部影像',
      fileName: 'us-1.pdf',
      caption: 'ultrasound',
    );
    await pumpTimeline(tester);

    await tester.enterText(find.byType(TextField), '血常规');
    await settle(tester);
    expect(find.text('三月复查'), findsOneWidget);
    expect(find.text('腹部影像'), findsNothing);
  });

  testWidgets('E7 缩略图按检查类型出名字，PDF 不再画成坏图', (
    WidgetTester tester,
  ) async {
    await seedReport(
      eventId: 'ev-1',
      title: '三月复查',
      fileName: 'lab-1730.pdf',
      caption: 'blood_routine',
    );
    await pumpTimeline(tester);

    // 列表卡片上的缩略图显示类型名而不是 broken_image
    expect(find.byIcon(Icons.broken_image_outlined), findsNothing);
    expect(find.byIcon(Icons.bloodtype_outlined), findsWidgets);
  });

  testWidgets('E8 改类型后回列表，筛选栏的 pill 跟着变', (
    WidgetTester tester,
  ) async {
    await seedReport(
      eventId: 'ev-1',
      title: '三月复查',
      fileName: 'lab-1730.pdf',
      caption: 'other',
    );
    await pumpTimeline(tester);
    expect(find.byKey(const Key('exam-pill-other')), findsOneWidget);
    expect(find.byKey(const Key('exam-pill-urinalysis')), findsNothing);

    // 长按 → 改这条记录 → 在弹层里把类型改成「尿检」
    await tester.longPress(find.text('三月复查'));
    await settle(tester);
    await tester.tap(find.text('改这条记录'));
    await settle(tester);

    final Finder picker = find.byKey(
      const Key('exam-category-picker-lab-1730.pdf'),
    );
    expect(picker, findsOneWidget, reason: 'PDF 附件要有一行选检查类型');
    await tester.tap(picker);
    await settle(tester);
    await tester.tap(find.text('尿检').last);
    await settle(tester);

    final Finder saveBtn = find.byKey(const Key('timeline-add-event-save'));
    await tester.ensureVisible(saveBtn);
    await settle(tester);
    await tester.tap(saveBtn);
    await settle(tester);

    expect(find.byKey(const Key('exam-pill-urinalysis')), findsOneWidget);
    expect(find.byKey(const Key('exam-pill-other')), findsNothing);
  });
}
