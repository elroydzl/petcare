import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/pdf_export/data/pro_gate.dart';
import 'package:petcare/features/pdf_export/presentation/pdf_export_page.dart';
import 'package:petcare/features/settings/data/saf_file_bridge.dart';
import 'package:petcare/providers.dart' show dbProvider, safFileBridgeProvider;
import 'package:petcare/theme/app_theme.dart';

/// 假 SAF 桥：不弹系统文件选择器，直接回报一个 uri 并记下写进来的字节。
class _FakeSafBridge implements SafFileBridge {
  final List<String> createdNames = <String>[];
  final List<String> createdMimeTypes = <String>[];
  final List<Uint8List> written = <Uint8List>[];

  @override
  Future<String?> createFile({
    required String suggestedName,
    String mimeType = 'application/zip',
  }) async {
    createdNames.add(suggestedName);
    createdMimeTypes.add(mimeType);
    return 'content://fake/doc';
  }

  @override
  Future<String?> pickFile() async => 'content://fake/doc';

  @override
  Future<PickedDocument?> pickDocument({String mimeType = safPdfMimeType}) async =>
      throw UnimplementedError('本用例不导入附件');

  @override
  Future<List<PickedDocument>> pickDocuments({
    String mimeType = safPdfMimeType,
    bool multiple = false,
  }) async => throw UnimplementedError('本用例不导入附件');

  @override
  Future<void> writeBytes(String uri, Uint8List bytes) async {
    written.add(bytes);
  }

  @override
  Future<Uint8List> readBytes(String uri, {int? maxBytes}) async =>
      throw UnimplementedError('本用例不读文件');

  @override
  Future<PickedDocument?> describe(String uri) async => null;
}

/// PDF 导出闸门的两条路径（Turn 30）。
///
/// 开关关着 → 点「导出到…」只弹付费墙，不碰文件系统；
/// 开关打开 → 直接生成并写文件，付费墙一次都不出现。
void main() {
  late AppDatabase db;
  late _FakeSafBridge bridge;

  setUp(() {
    db = AppDatabase.memory();
    bridge = _FakeSafBridge();
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          safFileBridgeProvider.overrideWithValue(bridge),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const PdfExportPage(petId: 'pet_x', petName: '年糕'),
        ),
      ),
    );
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// 等某个条件成立再往下断言（PDF 生成耗时不定，不能靠固定帧数）。
  Future<void> pumpUntil(
    WidgetTester tester,
    bool Function() done, {
    int maxFrames = 80,
  }) async {
    for (int i = 0; i < maxFrames && !done(); i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('G1 开关关闭：导出只弹付费墙，不写文件', (WidgetTester tester) async {
    expect(await ProGate.isPro(db), isFalse);
    await pumpPage(tester);

    await tester.tap(find.text('导出到…'));
    await pumpUntil(
      tester,
      () => find.text('健康档案 PDF · 专业版').evaluate().isNotEmpty,
    );
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('健康档案 PDF · 专业版'), findsOneWidget);
    expect(bridge.createdNames, isEmpty, reason: '被闸门挡住时不该调系统文件选择器');
    expect(bridge.written, isEmpty);
  });

  testWidgets('G2 开关打开：导出直接进行，付费墙不出现', (WidgetTester tester) async {
    await ProGate.setPro(db, true);
    await pumpPage(tester);

    await tester.tap(find.text('导出到…'));
    await pumpUntil(tester, () => bridge.written.isNotEmpty);
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('健康档案 PDF · 专业版'), findsNothing);
    expect(bridge.createdNames, hasLength(1));
    expect(bridge.createdNames.single, startsWith('petcare-report-年糕-'));
    expect(bridge.createdNames.single, endsWith('.pdf'));
    // PDF-02：SAF 按 MIME 补后缀，只按 EXTRA_TITLE 传 .pdf 会被存成 .pdf.zip，
    // 所以这里必须断言 type 也换成了 application/pdf。
    expect(bridge.createdMimeTypes, <String>['application/pdf']);
    expect(bridge.written.single, isNotEmpty);
    expect(find.text('已保存 PDF 文件'), findsOneWidget);
  });
}
