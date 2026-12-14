// A13 附件分类 + PDF 导入。
//
// 这一组只测纯 Dart 层（不打真机、不碰 SAF 通道）：
//   K  kindOf 的四类判定与老数据兜底
//   I  importPdf 的成功/取消/读失败/空文件
//   O  open 在文件不在时必须抛错（界面据此提示「文件被清理了」）
//   T  attachments 表里 kind / mime_type 两列确实存在（v1 就有，不需要迁移）
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show QueryRow;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/settings/data/saf_file_bridge.dart';
import 'package:petcare/features/timeline/data/attachment_store.dart';

/// 假 SAF：把「用户选了什么、读到什么」写死，其余行为与真通道一致。
class _FakeBridge extends SafFileBridge {
  _FakeBridge({
    this.uri,
    this.bytes,
    this.throwOnRead = false,
    this.displayName,
    this.declaredSize,
    this.documents,
    this.bytesByUri,
  });

  final String? uri;
  final Uint8List? bytes;
  final bool throwOnRead;
  final String? displayName;
  final int? declaredSize;

  /// 批量导入用：给了它就按它返回，每份的名字/大小从这份列表里取。
  final List<PickedDocument>? documents;

  /// 批量导入用：uri → 字节。给了它 readBytes 就按 uri 查，
  /// 让「一份成功一份失败」这种用例能各自拿到不同的内容。
  final Map<String, Uint8List>? bytesByUri;
  int pickCalls = 0;

  @override
  Future<String?> pickFile() async {
    pickCalls++;
    return uri;
  }

  @override
  Future<PickedDocument?> pickDocument({String mimeType = safPdfMimeType}) async {
    final List<PickedDocument> all = await pickDocuments();
    return all.isEmpty ? null : all.first;
  }

  @override
  Future<List<PickedDocument>> pickDocuments({
    String mimeType = safPdfMimeType,
    bool multiple = false,
  }) async {
    pickCalls++;
    final List<PickedDocument>? preset = documents;
    if (preset != null) return preset;
    if (uri == null) return const <PickedDocument>[];
    return <PickedDocument>[
      PickedDocument(
        uri: uri!,
        displayName: displayName,
        byteSize: declaredSize,
      ),
    ];
  }

  @override
  Future<Uint8List> readBytes(String uri, {int? maxBytes}) async {
    if (throwOnRead) throw StateError('读不到');
    final Uint8List data = bytesByUri?[uri] ?? bytes ?? Uint8List(0);
    if (maxBytes != null && data.length > maxBytes) {
      throw DocumentTooLargeException(maxBytes);
    }
    return data;
  }
}

/// `%PDF-` 开头的合法样本。
Uint8List _pdfBytes({int length = 64}) {
  final Uint8List out = Uint8List(length < 5 ? 5 : length);
  out.setAll(0, <int>[0x25, 0x50, 0x44, 0x46, 0x2D]);
  return out;
}

void main() {
  group('K 按文件名猜种类', () {
    test('K1 PDF 默认算 PDF', () {
      expect(
        AttachmentStore.kindOf('pet-1-1730000000000.pdf'),
        AttachmentKind.pdf,
      );
      expect(AttachmentStore.kindOf('报告.PDF'), AttachmentKind.pdf);
    });

    test('K2 名字带 lab 的 PDF 算化验单', () {
      expect(AttachmentStore.kindOf('lab-血检-2026-11.pdf'), AttachmentKind.lab);
      expect(AttachmentStore.kindOf('LAB-1730.pdf'), AttachmentKind.lab);
    });

    test('K3 图片扩展名算图片，mime 也能判', () {
      expect(AttachmentStore.kindOf('a.jpg'), AttachmentKind.image);
      expect(AttachmentStore.kindOf('a.JPEG'), AttachmentKind.image);
      expect(AttachmentStore.kindOf('a.png'), AttachmentKind.image);
      expect(AttachmentStore.kindOf('a.webp'), AttachmentKind.image);
      expect(
        AttachmentStore.kindOf('没有扩展名', mimeType: 'image/heic'),
        AttachmentKind.image,
      );
    });

    test('K4 其它一律算文件（不许把未知类型当图片显示）', () {
      expect(AttachmentStore.kindOf('a.docx'), AttachmentKind.other);
      expect(AttachmentStore.kindOf('没有扩展名'), AttachmentKind.other);
      expect(AttachmentStore.kindOf('a.pdf.bak'), AttachmentKind.other);
    });

    test('K5 落库值往返；认不出的老值当其它，不丢行', () {
      for (final AttachmentKind k in AttachmentKind.values) {
        expect(AttachmentKind.fromStorage(k.storage), k);
      }
      expect(AttachmentKind.fromStorage(null), AttachmentKind.other);
      expect(AttachmentKind.fromStorage(''), AttachmentKind.other);
      expect(AttachmentKind.fromStorage('dicom'), AttachmentKind.other);
    });

    test('K6 label 四类互不相同', () {
      final Set<String> labels =
          AttachmentKind.values.map((AttachmentKind k) => k.label).toSet();
      expect(labels.length, AttachmentKind.values.length);
    });
  });

  group('I 导入 PDF', () {
    late Directory root;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('petcare_att_');
    });

    tearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    test('I1 选到文件就拷进私有目录并带回元数据', () async {
      final Uint8List bytes = _pdfBytes(length: 5);
      final _FakeBridge bridge = _FakeBridge(
        uri: 'content://doc/1',
        bytes: bytes,
        displayName: '血检报告 2026-11.pdf',
      );
      final AttachmentStore store = AttachmentStore(
        bridge: bridge,
        debugRoot: root,
      );

      final ImportResult res = await store.importDocument('pet-1');
      final ImportedAttachment got = res.attachment!;

      expect(res.isOk, isTrue);
      expect(got.mimeType, 'application/pdf');
      expect(got.kind, AttachmentKind.pdf);
      expect(got.byteSize, 5);
      expect(got.originalName, '血检报告 2026-11.pdf');
      // 落盘名：owner 前缀 + epoch + 原文件名（保留中文与空格）
      expect(got.fileName, startsWith('pet-1-'));
      expect(got.fileName, endsWith('-血检报告 2026-11.pdf'));

      // 真的落盘了，而且字节一致
      final File f = File(p.join(root.path, 'attachments', got.fileName));
      expect(await f.exists(), isTrue);
      expect(await f.readAsBytes(), bytes);
    });

    test('I2 用户取消返回 cancelled，不建目录不建文件', () async {
      final _FakeBridge bridge = _FakeBridge();
      final AttachmentStore store = AttachmentStore(
        bridge: bridge,
        debugRoot: root,
      );

      final ImportResult res = await store.importDocument('pet-1');
      expect(res.isOk, isFalse);
      expect(res.failure, ImportFailure.cancelled);
      expect(bridge.pickCalls, 1);
      expect(Directory(p.join(root.path, 'attachments')).existsSync(), isFalse);
    });

    test('I3 读失败返回 unreadable，不抛给上层', () async {
      final AttachmentStore store = AttachmentStore(
        bridge: _FakeBridge(uri: 'content://bad', throwOnRead: true),
        debugRoot: root,
      );
      final ImportResult res = await store.importDocument('pet-1');
      expect(res.failure, ImportFailure.unreadable);
    });

    test('I4 空文件返回 empty（不产生 0 字节的鬼附件）', () async {
      final AttachmentStore store = AttachmentStore(
        bridge: _FakeBridge(uri: 'content://empty', bytes: Uint8List(0)),
        debugRoot: root,
      );
      final ImportResult res = await store.importDocument('pet-1');
      expect(res.failure, ImportFailure.empty);
    });

    test('I5 ownerKey 里的非法字符被换掉，防止路径注入', () async {
      final AttachmentStore store = AttachmentStore(
        bridge: _FakeBridge(uri: 'content://doc/2', bytes: _pdfBytes()),
        debugRoot: root,
      );
      final ImportResult res = await store.importDocument('../pet/1');
      final ImportedAttachment got = res.attachment!;
      expect(got.fileName.contains('/'), isFalse);
      expect(got.fileName.contains('..'), isFalse);
    });
  });

  group('P 导入内核（A14 第 1 步）', () {
    late Directory root;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('petcare_pdf_');
    });

    tearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    test('P1 保留原文件名；没有 displayName 时从 uri 末段取', () async {
      final AttachmentStore named = AttachmentStore(
        bridge: _FakeBridge(
          uri: 'content://doc/1',
          bytes: _pdfBytes(),
          displayName: '生化 2026.11.pdf',
        ),
        debugRoot: root,
      );
      expect(
        (await named.importDocument('pet-1')).attachment!.originalName,
        '生化 2026.11.pdf',
      );
      expect(
        (await named.importDocument('pet-1')).attachment!.fileName,
        endsWith('-生化 2026.11.pdf'),
      );

      // 名字里没有 .pdf 后缀时补上，免得文件管理器认不出
      final AttachmentStore noExt = AttachmentStore(
        bridge: _FakeBridge(
          uri: 'content://doc/2',
          bytes: _pdfBytes(),
          displayName: '化验单',
        ),
        debugRoot: root,
      );
      expect(
        (await noExt.importDocument('pet-1')).attachment!.originalName,
        '化验单.pdf',
      );

      final AttachmentStore fromUri = AttachmentStore(
        bridge: _FakeBridge(
          uri: 'content://doc/3/%E5%87%BA%E9%99%A2%E5%B0%8F%E7%BB%93.pdf',
          bytes: _pdfBytes(),
        ),
        debugRoot: root,
      );
      expect(
        (await fromUri.importDocument('pet-1')).attachment!.originalName,
        '出院小结.pdf',
      );
    });

    test('P2 原文件名里的路径/控制字符被清掉，中文保留', () async {
      final AttachmentStore store = AttachmentStore(
        bridge: _FakeBridge(
          uri: 'content://doc/1',
          bytes: _pdfBytes(),
          displayName: '../../etc/pass*?:x.pdf',
        ),
        debugRoot: root,
      );
      final ImportedAttachment got = (await store.importDocument('pet-1')).attachment!;
      expect(got.fileName.contains('/'), isFalse);
      expect(got.fileName.contains('..'), isFalse);
      expect(got.fileName.contains('*'), isFalse);
      expect(got.fileName.contains('?'), isFalse);
      // 中文与空格保留下来（这是给人看的名字）
      expect(got.originalName!.contains('etc'), isTrue);
    });

    test('P3 声明超过 20MB 直接 tooLarge，且没去读字节', () async {
      final _FakeBridge bridge = _FakeBridge(
        uri: 'content://huge',
        bytes: _pdfBytes(),
        declaredSize: AttachmentStore.maxImportBytes + 1,
      );
      final AttachmentStore store = AttachmentStore(bridge: bridge, debugRoot: root);
      final ImportResult res = await store.importDocument('pet-1');
      expect(res.failure, ImportFailure.tooLarge);
    });

    test('P4 声明撒谎、实读超限也 tooLarge', () async {
      final AttachmentStore store = AttachmentStore(
        bridge: _FakeBridge(
          uri: 'content://liar',
          bytes: _pdfBytes(length: AttachmentStore.maxImportBytes + 1),
          declaredSize: 10,
        ),
        debugRoot: root,
      );
      expect(
        (await store.importDocument('pet-1')).failure,
        ImportFailure.tooLarge,
      );
    });

    test('P5 头不是 %PDF- 的拒绝为 notPdf，不落盘', () async {
      final AttachmentStore store = AttachmentStore(
        bridge: _FakeBridge(
          uri: 'content://img',
          bytes: Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0, 0x00]),
          displayName: 'photo.jpg.pdf',
        ),
        debugRoot: root,
      );
      expect(
        (await store.importDocument('pet-1')).failure,
        ImportFailure.notPdf,
      );
      final Directory dir = Directory(p.join(root.path, 'attachments'));
      expect(dir.existsSync() ? dir.listSync().isEmpty : true, isTrue);
    });

    test('P6 太短（不足 5 字节）也算 notPdf', () async {
      final AttachmentStore store = AttachmentStore(
        bridge: _FakeBridge(
          uri: 'content://tiny',
          bytes: Uint8List.fromList(<int>[0x25, 0x50]),
        ),
        debugRoot: root,
      );
      expect(
        (await store.importDocument('pet-1')).failure,
        ImportFailure.notPdf,
      );
    });

    test('P7 每种失败原因的文案互不相同，且都非空', () {
      final Set<String> msgs =
          ImportFailure.values.map((ImportFailure f) => f.message).toSet();
      expect(msgs.length, ImportFailure.values.length);
      expect(msgs.every((String m) => m.trim().isNotEmpty), isTrue);
    });

    test('P8 老接口 importPdf 仍只回附件，失败回 null', () async {
      final AttachmentStore ok = AttachmentStore(
        bridge: _FakeBridge(uri: 'content://doc/1', bytes: _pdfBytes()),
        debugRoot: root,
      );
      expect(await ok.importPdf('pet-1'), isNotNull);
      final AttachmentStore cancelled = AttachmentStore(
        bridge: _FakeBridge(),
        debugRoot: root,
      );
      expect(await cancelled.importPdf('pet-1'), isNull);
    });
  });

  group('D 同事件内按内容去重（A14 第 5 步）', () {
    late Directory root;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('petcare_dedup_');
    });

    tearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    test('D1 内容相同即 duplicate，且不落第二份文件', () async {
      final Uint8List bytes = _pdfBytes(length: 128);
      final AttachmentStore store = AttachmentStore(
        bridge: _FakeBridge(
          uri: 'content://doc/1',
          bytes: bytes,
          displayName: '血检 11月.pdf',
        ),
        debugRoot: root,
      );
      final ImportedAttachment first = (await store.importDocument('ev-1')).attachment!;
      final Directory dir = Directory(p.join(root.path, 'attachments'));
      expect(dir.listSync().length, 1);

      // 同一份内容，换个名字再导一次
      final AttachmentStore again = AttachmentStore(
        bridge: _FakeBridge(
          uri: 'content://doc/2',
          bytes: bytes,
          displayName: '血检 11月(1).pdf',
        ),
        debugRoot: root,
      );
      final Set<String> known = await again.hashesOf(<String>[first.fileName]);
      final ImportResult res = await again.importDocument(
        'ev-1',
        knownHashes: known,
      );
      expect(res.failure, ImportFailure.duplicate);
      expect(dir.listSync().length, 1, reason: '重复的不该落盘');
    });

    test('D2 内容不同就不拦（同名不同内容也是两份）', () async {
      final AttachmentStore store = AttachmentStore(
        bridge: _FakeBridge(
          uri: 'content://a',
          bytes: _pdfBytes(length: 64),
          displayName: '片子.pdf',
        ),
        debugRoot: root,
      );
      final ImportedAttachment first = (await store.importDocument('ev-1')).attachment!;

      final Uint8List other = _pdfBytes(length: 64);
      other[10] = 0x41;
      final AttachmentStore second = AttachmentStore(
        bridge: _FakeBridge(
          uri: 'content://b',
          bytes: other,
          displayName: '片子.pdf',
        ),
        debugRoot: root,
      );
      final ImportResult res = await second.importDocument(
        'ev-1',
        knownHashes: await second.hashesOf(<String>[first.fileName]),
      );
      expect(res.isOk, isTrue);
    });

    test('D3 sha256Of 对同一字节稳定、对不同字节不同', () {
      final Uint8List a = _pdfBytes(length: 32);
      final Uint8List b = _pdfBytes(length: 32);
      final Uint8List c = _pdfBytes(length: 32)..[7] = 0x01;
      expect(AttachmentStore.sha256Of(a), AttachmentStore.sha256Of(b));
      expect(AttachmentStore.sha256Of(a), isNot(AttachmentStore.sha256Of(c)));
      expect(AttachmentStore.sha256Of(a).length, 64);
      expect(AttachmentStore.sha256Of(a), matches(RegExp(r'^[0-9a-f]{64}$')));
    });

    test('D4 hashesOf 跳过不存在的文件，不整体失败', () async {
      final AttachmentStore store = AttachmentStore(debugRoot: root);
      final Set<String> got = await store.hashesOf(<String>[
        'nope.pdf',
        '../etc/passwd',
      ]);
      expect(got, isEmpty);
    });

    test('D5 导入成功带回 sha256，与独立计算一致', () async {
      final Uint8List bytes = _pdfBytes(length: 16);
      final AttachmentStore store = AttachmentStore(
        bridge: _FakeBridge(uri: 'content://z', bytes: bytes),
        debugRoot: root,
      );
      final ImportedAttachment got = (await store.importDocument('ev-1')).attachment!;
      expect(got.sha256, AttachmentStore.sha256Of(bytes));
    });

    test('D6 duplicate 的文案独立且说得清（P7 加起来共六种）', () {
      expect(ImportFailure.values.length, 6);
      expect(ImportFailure.duplicate.message.contains('已经'), isTrue);
    });
  });

  group('S 存储回收', () {
    late Directory root;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('petcare_att_');
    });

    tearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    Future<File> put(String name, {int size = 8}) async {
      final Directory dir = Directory(p.join(root.path, 'attachments'));
      await dir.create(recursive: true);
      final File f = File(p.join(dir.path, name));
      await f.writeAsBytes(Uint8List(size)..fillRange(0, size, 0x41));
      return f;
    }

    test('S1 listFiles 只列直接子文件；目录还没建时返回空表', () async {
      final AttachmentStore store = AttachmentStore(debugRoot: root);
      expect(await store.listFiles(), isEmpty);

      await put('pet-1-1730000000000-a.pdf');
      final Directory sub = Directory(p.join(root.path, 'attachments', 'nest'));
      await sub.create(recursive: true);
      await put('pet-1-1730000000001-b.pdf');

      final List<String> got = await store.listFiles();
      expect(got.length, 2, reason: '子目录里的不算本目录附件');
      expect(got.contains('pet-1-1730000000000-a.pdf'), isTrue);
    });

    test('S2 sweepOrphans 只报没被引用的文件，并算对字节', () async {
      final AttachmentStore store = AttachmentStore(debugRoot: root);
      final File keep = await put('pet-1-1-keep.pdf', size: 4);
      final File orphan = await put('pet-1-2-orphan.pdf', size: 10);

      final OrphanSweep sweep = await store.sweepOrphans(
        keep: <String>{p.basename(keep.path)},
      );
      expect(sweep.count, 1);
      expect(sweep.fileNames.single, p.basename(orphan.path));
      expect(sweep.byteSize, 10);
      expect(sweep.isEmpty, isFalse);
      expect(OrphanSweep.empty.isEmpty, isTrue);
    });

    test('S3 sweepOrphans 全被引用时返回空，不误删', () async {
      final AttachmentStore store = AttachmentStore(debugRoot: root);
      final File a = await put('pet-1-1-a.pdf');
      final File b = await put('pet-1-2-b.pdf');

      final OrphanSweep sweep = await store.sweepOrphans(
        keep: <String>{p.basename(a.path), p.basename(b.path)},
      );
      expect(sweep.isEmpty, isTrue);
      expect(await a.exists(), isTrue);
      expect(await b.exists(), isTrue);
    });

    test('S4 deleteFiles 删得掉并返回真实条数；带路径的入参一律跳过', () async {
      final AttachmentStore store = AttachmentStore(debugRoot: root);
      final File a = await put('pet-1-1-a.pdf');
      final File b = await put('pet-1-2-b.pdf');

      final int removed = await store.deleteFiles(<String>[
        p.basename(a.path),
        '../逃出去.pdf',
        'sub/b.pdf',
        '',
        p.basename(a.path), // 重复入参按一份算
      ]);
      expect(removed, 1);
      expect(await a.exists(), isFalse);
      expect(await b.exists(), isTrue, reason: '没点名的文件不能动');
    });

    test('S5 deleteFiles 对不存在的文件不报错，返回 0', () async {
      final AttachmentStore store = AttachmentStore(debugRoot: root);
      expect(await store.deleteFiles(<String>['ghost.pdf']), 0);
    });
  });

  group('O 打开', () {
    test('O1 文件不在时抛 StateError，界面据此提示', () async {
      final Directory root = await Directory.systemTemp.createTemp('petcare_att_');
      final AttachmentStore store = AttachmentStore(debugRoot: root);
      await expectLater(
        store.open('nope.pdf'),
        throwsA(
          isA<StateError>().having(
            (StateError e) => e.message,
            'message',
            contains('附件不在了'),
          ),
        ),
      );
      await root.delete(recursive: true);
    });
  });

  group('B 批量导入（A14 第 7 步）', () {
    late Directory root;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('a14-batch-');
    });

    tearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    test('B1 全选中成功：三份都落盘，名字各自带原名', () async {
      final Uint8List a = _pdfBytes(length: 12);
      final Uint8List b = _pdfBytes(length: 20);
      final Uint8List c = _pdfBytes(length: 30);
      final _FakeBridge bridge = _FakeBridge(
        documents: <PickedDocument>[
          const PickedDocument(uri: 'content://a', displayName: '血常规.pdf'),
          const PickedDocument(uri: 'content://b', displayName: '生化.pdf'),
          const PickedDocument(uri: 'content://c', displayName: 'B超.pdf'),
        ],
        bytesByUri: <String, Uint8List>{
          'content://a': a,
          'content://b': b,
          'content://c': c,
        },
      );
      final AttachmentStore store = AttachmentStore(bridge: bridge, debugRoot: root);
      final BatchImportResult r = await store.importDocuments('ev-1');
      expect(r.successCount, 3);
      expect(r.failures, isEmpty);
      expect(
        r.imported.map((ImportedAttachment i) => i.originalName),
        <String>['血常规.pdf', '生化.pdf', 'B超.pdf'],
      );
      final Directory dir = Directory(p.join(root.path, AttachmentStore.dirName));
      expect(await dir.list().length, 3);
    });

    test('B2 坏了一份不影响其余：4 份进来、1 份不是 PDF', () async {
      final _FakeBridge bridge = _FakeBridge(
        documents: <PickedDocument>[
          for (int i = 1; i <= 4; i++)
            PickedDocument(uri: 'content://ok$i', displayName: '报告$i.pdf'),
          const PickedDocument(uri: 'content://bad', displayName: '说明.txt.pdf'),
        ],
        bytesByUri: <String, Uint8List>{
          for (int i = 1; i <= 4; i++) 'content://ok$i': _pdfBytes(length: 10 + i),
          'content://bad': Uint8List.fromList(<int>[0x50, 0x4B, 0x03, 0x04, 0, 0]),
        },
      );
      final AttachmentStore store = AttachmentStore(bridge: bridge, debugRoot: root);
      final BatchImportResult r = await store.importDocuments('ev-1');
      expect(r.successCount, 4);
      expect(r.failures, <ImportFailure>[ImportFailure.notPdf]);
      expect(r.failureSummary, '不是 PDF 1 份');
    });

    test('B3 批内自己去重：同一份被选中两次只进来一份', () async {
      final Uint8List same = _pdfBytes(length: 24);
      final _FakeBridge bridge = _FakeBridge(
        documents: <PickedDocument>[
          const PickedDocument(uri: 'content://x', displayName: '化验单.pdf'),
          const PickedDocument(uri: 'content://y', displayName: '化验单副本.pdf'),
        ],
        bytesByUri: <String, Uint8List>{
          'content://x': same,
          'content://y': same,
        },
      );
      final AttachmentStore store = AttachmentStore(bridge: bridge, debugRoot: root);
      final BatchImportResult r = await store.importDocuments('ev-1');
      expect(r.successCount, 1);
      expect(r.failures, <ImportFailure>[ImportFailure.duplicate]);
    });

    test('B4 与已有附件重复：knownHashes 命中也算重复', () async {
      final Uint8List existing = _pdfBytes(length: 16);
      final _FakeBridge bridge = _FakeBridge(
        documents: <PickedDocument>[
          const PickedDocument(uri: 'content://a', displayName: '旧的.pdf'),
        ],
        bytesByUri: <String, Uint8List>{'content://a': existing},
      );
      final AttachmentStore store = AttachmentStore(bridge: bridge, debugRoot: root);
      final BatchImportResult r = await store.importDocuments(
        'ev-1',
        knownHashes: <String>{AttachmentStore.sha256Of(existing)},
      );
      expect(r.successCount, 0);
      expect(r.failures, <ImportFailure>[ImportFailure.duplicate]);
    });

    test('B5 取消：空集合，isCancelled 为真且不算失败列表噪音', () async {
      final _FakeBridge bridge = _FakeBridge(
        documents: const <PickedDocument>[],
      );
      final AttachmentStore store = AttachmentStore(bridge: bridge, debugRoot: root);
      final BatchImportResult r = await store.importDocuments('ev-1');
      expect(r.successCount, 0);
      expect(r.isCancelled, isTrue);
      expect(r.failureSummary, '');
    });

    test('B6 failureSummary 按原因归并计数，取消不计入', () {
      const BatchImportResult r = BatchImportResult(
        imported: <ImportedAttachment>[],
        failures: <ImportFailure>[
          ImportFailure.duplicate,
          ImportFailure.duplicate,
          ImportFailure.tooLarge,
          ImportFailure.cancelled,
        ],
      );
      expect(r.failureSummary, '重复 2 份、太大 1 份');
      expect(r.isCancelled, isFalse);
    });

    test('B7 单份接口与批量共用同一套校验：pickDocument 只回第一份', () async {
      final _FakeBridge bridge = _FakeBridge(
        documents: <PickedDocument>[
          const PickedDocument(uri: 'content://first', displayName: '第一份.pdf'),
          const PickedDocument(uri: 'content://second', displayName: '第二份.pdf'),
        ],
        bytesByUri: <String, Uint8List>{
          'content://first': _pdfBytes(length: 9),
          'content://second': _pdfBytes(length: 11),
        },
      );
      final AttachmentStore store = AttachmentStore(bridge: bridge, debugRoot: root);
      final ImportResult r = await store.importDocument('ev-1');
      expect(r.isOk, isTrue);
      expect(r.attachment!.originalName, '第一份.pdf');
    });
  });

  group('T 表结构', () {
    test('T1 attachments 已有 kind / mime_type 列，A13 不需要改 schema', () async {
      final AppDatabase db = AppDatabase.memory();
      final List<QueryRow> info = await db
          .customSelect('PRAGMA table_info(attachments)')
          .get();
      final Set<String> cols =
          info.map((QueryRow r) => r.read<String>('name')).toSet();
      expect(cols.contains('kind'), isTrue, reason: '分类要落库');
      expect(cols.contains('mime_type'), isTrue, reason: 'PDF 要带 mime');
      expect(cols.contains('byte_size'), isTrue);
      await db.close();
    });
  });
}
