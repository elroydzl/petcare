import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/settings/data/saf_file_bridge.dart';

/// SAF 桥的 MIME 透传（S21 真机轮 PDF-02）。
///
/// 真机现象：导出的报告存成 `petcare-report-咪咪-20261127.pdf.zip`，
/// 内容是好的 PDF（文件头 %PDF-1.5）。原因是 `ACTION_CREATE_DOCUMENT`
/// 只认 `intent.type`，`EXTRA_TITLE` 里的扩展名被忽略，系统于是按
/// `application/zip` 硬补了一个 `.zip`。
///
/// 所以这里守两件事：
/// 1. `createFile` 默认仍发 application/zip —— 备份包（.petcare）口径不变；
/// 2. 有调用方显式传 application/pdf —— 报告落盘名才是 .pdf。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel channel = MethodChannel('petcare/saf');
  late List<MethodCall> calls;

  setUp(() {
    calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      calls.add(call);
      return 'content://fake/doc';
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('SAF-1 默认 mimeType 是 application/zip（备份包口径不变）', () async {
    final String? uri = await SafFileBridge().createFile(
      suggestedName: 'petcare-backup-20261127-1904.petcare',
    );

    expect(uri, 'content://fake/doc');
    expect(calls, hasLength(1));
    expect(calls.single.method, 'createBackupFile');
    final Map<String, String> args =
        (calls.single.arguments as Map).cast<String, String>();
    expect(args['suggestedName'], 'petcare-backup-20261127-1904.petcare');
    expect(args['mimeType'], safZipMimeType);
    expect(args['mimeType'], 'application/zip');
  });

  test('SAF-2 PDF 导出走 application/pdf，落盘名才不会被补 .zip', () async {
    await SafFileBridge().createFile(
      suggestedName: 'petcare-report-咪咪-20261127-1904.pdf',
      mimeType: safPdfMimeType,
    );

    final Map<String, String> args =
        (calls.single.arguments as Map).cast<String, String>();
    expect(args['suggestedName'], 'petcare-report-咪咪-20261127-1904.pdf');
    expect(args['mimeType'], 'application/pdf');
    expect(args['suggestedName']!.endsWith('.pdf'), isTrue);
  });

  test('SAF-3 平台异常时 createFile 返回 null，导出流程照旧能收尾', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      throw PlatformException(code: 'unavailable');
    });

    expect(
      await SafFileBridge().createFile(
        suggestedName: 'x.pdf',
        mimeType: safPdfMimeType,
      ),
      isNull,
    );
  });

  test('SAF-4 导入 PDF 走 application/pdf，多选开关透传到原生侧', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      calls.add(call);
      return <Object?>[
        <String, Object?>{
          'uri': 'content://doc/1',
          'displayName': '血常规.pdf',
          'byteSize': 4096,
        },
      ];
    });

    final List<PickedDocument> picked = await SafFileBridge().pickDocuments(
      multiple: true,
    );

    expect(calls.single.method, 'pickDocument');
    final Map<String, Object?> args =
        (calls.single.arguments as Map).cast<String, Object?>();
    expect(args['mimeType'], 'application/pdf');
    expect(args['multiple'], isTrue);
    expect(picked, hasLength(1));
    expect(picked.single.uri, 'content://doc/1');
    expect(picked.single.displayName, '血常规.pdf');
    expect(picked.single.byteSize, 4096);
  });

  test('SAF-5 原生回 null 或空列表都当「没选」，坏项单独跳过', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async => null);
    expect(await SafFileBridge().pickDocuments(), isEmpty);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      return <Object?>[
        <String, Object?>{'displayName': '缺 uri.pdf'},
        'not a map',
        <String, Object?>{'uri': 'content://ok', 'byteSize': '12'},
      ];
    });
    final List<PickedDocument> picked = await SafFileBridge().pickDocuments();
    expect(picked, hasLength(1), reason: '缺 uri 的坏项要跳过');
    expect(picked.single.uri, 'content://ok');
    expect(picked.single.byteSize, isNull, reason: 'byteSize 不是 int 就当没有');
  });
}
