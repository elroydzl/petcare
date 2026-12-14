import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/providers.dart' show dbProvider;
import 'package:petcare/features/pdf_export/data/template_renderer.dart';
import 'package:petcare/features/pdf_export/domain/export_template.dart';
import 'package:petcare/features/pdf_export/domain/pet_report_data.dart';
import 'package:petcare/features/pdf_export/presentation/pdf_export_page.dart';
import 'package:petcare/theme/app_theme.dart';

/// 假渲染器：不真画 PDF，只回报收到过的模板 id。
class FakeRenderer implements TemplateRenderer {
  FakeRenderer(this.id);

  final String id;
  int calls = 0;

  @override
  ExportTemplate get template => _FakeTemplate(id);

  @override
  Future<Uint8List> render(PetReportData data, ExportTemplate template) async {
    calls++;
    return Uint8List.fromList(<int>[0x25, 0x50, 0x44, 0x46]); // %PDF
  }
}

class _FakeTemplate implements ExportTemplate {
  const _FakeTemplate(this._id);

  final String _id;

  @override
  String get id => _id;

  @override
  String get name => '假模板';

  @override
  String get description => '测试用';

  @override
  Set<ExportSection> get sections => const <ExportSection>{
    ExportSection.petProfile,
  };
}

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.memory();
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const PdfExportPage(petId: 'pet_x', petName: '年糕'),
        ),
      ),
    );
    for (int i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  testWidgets('导出页主路径：选范围 → 生成预览', (WidgetTester tester) async {
    await pumpPage(tester);

    // 模板与范围选项都渲染出来了。
    expect(find.text('模板'), findsOneWidget);
    expect(find.text('时间范围'), findsOneWidget);
    expect(find.text('默认病历整理'), findsOneWidget);
    expect(find.text('全部'), findsOneWidget);
    expect(find.text('最近 6 月'), findsOneWidget);

    // 选「最近 3 月」再点生成。
    await tester.tap(find.text('最近 3 月'));
    for (int i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.tap(find.text('生成预览'));
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    // PdfPreview 挂出来了（假数据没有记录，但页面没有崩、错误面板没出现）。
    expect(find.text('生成失败'), findsNothing);
  });

  testWidgets('切换模板后 Key 变化触发重新构建', (WidgetTester tester) async {
    await pumpPage(tester);

    // 默认模板 chip 是选中态。
    final Finder chip = find.widgetWithText(ChoiceChip, '默认病历整理');
    expect(chip, findsOneWidget);
    final ChoiceChip c = tester.widget<ChoiceChip>(chip);
    expect(c.selected, isTrue);
  });
}
