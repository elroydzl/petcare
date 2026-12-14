// 批次 4 的真机取证（A13 附件分类/PDF 导入、A14 模板与照上一条、B12 全量档案模板）。
//
// 每张截图配一条硬断言：截图只能证明「看起来在」，断言证明「确实如此」。
// A9 的字体取证在 batch4_font_test.dart，这里不重复。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/pdf_export/presentation/pdf_export_page.dart';
import 'package:petcare/features/timeline/presentation/timeline_page.dart';

import '_helpers.dart';

void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<AppDatabase> freshDb() async {
    final AppDatabase db = AppDatabase.memory();
    await seedCat(db, name: '年糕');
    return db;
  }

  testWidgets('B4-01 A14：写一条记录 → 存为模板 → 再开弹层能看到模板 chip', (
    WidgetTester tester,
  ) async {
    await binding.convertFlutterSurfaceToImage();
    final AppDatabase db = await freshDb();
    await pumpPageWith(
      tester,
      db,
      const TimelinePage(petId: 'pet-1', petName: '年糕'),
    );

    // 空时间轴只有「记一条记录」入口。
    await tapAndWait(tester, find.text('记一条记录'));
    await tester.pumpAndSettle();

    // 标题空 → 还没有「存为模板」。
    expect(find.byKey(const ValueKey('quick-fill-save')), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey('record-field-title')),
      '年度体检',
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('record-field-hospital')),
      '安心宠物医院',
    );
    await tester.pumpAndSettle();

    // 填了标题才出现「存为模板」。
    expect(find.byKey(const ValueKey('quick-fill-save')), findsOneWidget);
    await tapAndWait(tester, find.byKey(const ValueKey('quick-fill-save')));
    await tester.pumpAndSettle();

    await binding.takeScreenshot('b4-01-template-saved');

    // 关掉弹层再开一次：模板 chip 应该还在（写在 UiPrefs 里）。
    await tester.tap(find.byKey(const ValueKey('timeline-add-event-save')));
    await tester.pumpAndSettle();
    await tapAndWait(tester, find.text('记一条记录'));
    await tester.pumpAndSettle();

    final Finder chip = find.byKey(const ValueKey('quick-fill-template-0'));
    expect(chip, findsOneWidget);
    expect(
      find.descendant(of: chip, matching: find.textContaining('年度体检')),
      findsOneWidget,
    );

    // 点 chip 应把医院一起填回去。
    await tapAndWait(tester, chip);
    await tester.pumpAndSettle();
    await binding.takeScreenshot('b4-02-template-applied');
    final TextField hospital = tester.widget<TextField>(
      find.byKey(const ValueKey('record-field-hospital')),
    );
    expect(hospital.controller?.text, '安心宠物医院');

    await db.close();
  });

  testWidgets('B4-03 A13：附件区有「导入 PDF」入口且命中高度 ≥ 44', (
    WidgetTester tester,
  ) async {
    await binding.convertFlutterSurfaceToImage();
    final AppDatabase db = await freshDb();
    await pumpPageWith(
      tester,
      db,
      const TimelinePage(petId: 'pet-1', petName: '年糕'),
    );

    await tapAndWait(tester, find.text('记一条记录'));
    await tester.pumpAndSettle();

    final Finder entry = find.byKey(const ValueKey('attachment-add-pdf'));
    expect(entry, findsOneWidget);
    final Size size = tester.getSize(entry);
    // ignore: avoid_print
    print('B4_HIT_import_pdf=${size.width}x${size.height}');
    expect(size.height, greaterThanOrEqualTo(44));

    await binding.takeScreenshot('b4-03-attachment-import-pdf');
    await db.close();
  });

  testWidgets('B4-04 B12：导出页能选到「全量档案汇总」模板', (
    WidgetTester tester,
  ) async {
    await binding.convertFlutterSurfaceToImage();
    final AppDatabase db = await freshDb();
    await pumpPageWith(
      tester,
      db,
      const PdfExportPage(petId: 'pet-1', petName: '年糕'),
    );

    expect(find.text('全量档案汇总'), findsOneWidget);
    expect(find.text('默认病历整理'), findsOneWidget);

    await binding.takeScreenshot('b4-04-pdf-template-picker');
    await db.close();
  });
}
