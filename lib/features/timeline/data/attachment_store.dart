import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';

import '../../settings/data/saf_file_bridge.dart';

/// 附件的种类。数据库里存的是这条枚举的字符串值
/// （`attachments.kind`，默认 `image`，老数据天然兼容）。
///
/// 为什么把化验单/生化单单独分出来而不是都算 pdf：用户打开附件列表时
/// 找的是「上次那张血检单」，不是「某个 pdf 文件」。分类是给人看的。
enum AttachmentKind {
  image('image'),
  pdf('pdf'),
  lab('lab'),
  other('other');

  const AttachmentKind(this.storage);

  /// 落库值。改这个值等于改数据格式，慎重。
  final String storage;

  static AttachmentKind fromStorage(String? raw) {
    for (final AttachmentKind k in AttachmentKind.values) {
      if (k.storage == raw) return k;
    }
    return AttachmentKind.other;
  }

  String get label => switch (this) {
    AttachmentKind.image => '图片',
    AttachmentKind.pdf => 'PDF',
    AttachmentKind.lab => '化验单',
    AttachmentKind.other => '文件',
  };
}

/// 一份刚导入的附件。
class ImportedAttachment {
  const ImportedAttachment({
    required this.fileName,
    required this.byteSize,
    required this.mimeType,
    required this.kind,
    this.originalName,
    this.sha256,
  });

  /// 只存相对文件名，绝对路径由 [AttachmentStore.file] 还原——
  /// 和 [MediaStore] 同一原则：沙盒目录会变，绝对路径写进库等于埋雷。
  ///
  /// 名字里保留了原文件名（`<owner>-<epoch>-<原名>.pdf`）：用户翻文件管理器
  /// 时看得懂，出问题时也对得上他选的是哪份。冲突靠 epoch 前缀解决，
  /// 原文件名只承担可读性。
  final String fileName;
  final int byteSize;
  final String mimeType;
  final AttachmentKind kind;

  /// 用户选的那份文件在「文件」App 里的名字，用于界面显示。
  /// 老数据没有这个字段（只存了 fileName），取 null 时界面退回 fileName。
  final String? originalName;

  /// 文件内容的 sha256（小写十六进制）。同一事件内靠它识别重复导入：
  /// 文件名每次导入都不一样（带 epoch），内容一样才是真的重复。
  final String? sha256;
}

/// 导入为什么失败。每一种都对应一句不同的话：
/// 「你没选」和「这份文件坏了」让用户做的事完全不同，共用一句
/// 「没读到这份文件」等于什么都没说（A14）。
enum ImportFailure {
  /// 用户在系统选择器里点了返回。
  cancelled,

  /// 有 uri 但读不出字节：文件被删、网盘掉线、权限被回收。
  unreadable,

  /// 读到 0 字节。
  empty,

  /// 超过 [AttachmentStore.maxImportBytes]。
  tooLarge,

  /// 头 5 个字节不是 `%PDF-`，不是 PDF（或已损坏）。
  notPdf,

  /// 同一事件里已经有内容完全相同的附件（sha256 相同）。
  duplicate;

  /// 给用户看的一句话。短、说清怎么办，不带技术名词。
  String get message => switch (this) {
    ImportFailure.cancelled => '没有选择文件',
    ImportFailure.unreadable => '读不到这份文件，它可能被移动或删除了',
    ImportFailure.empty => '这份文件是空的（0 字节）',
    ImportFailure.tooLarge =>
      '这份文件太大了（上限 ${AttachmentStore.maxImportMegabytes}MB）',
    ImportFailure.notPdf => '这不是 PDF 文件，或者文件已损坏',
    ImportFailure.duplicate => '这次记录里已经有这份文件了，不用再导一次',
  };

  /// 汇总里用的两三个字标签（[BatchImportResult.failureSummary]）。
  /// 比 [message] 短，因为它要塞进一句「4 份已导入，重复 1 份」里。
  String get shortLabel => switch (this) {
    ImportFailure.cancelled => '取消',
    ImportFailure.unreadable => '读不到',
    ImportFailure.empty => '空文件',
    ImportFailure.tooLarge => '太大',
    ImportFailure.notPdf => '不是 PDF',
    ImportFailure.duplicate => '重复',
  };
}

/// 导入的结果。刻意不用「null = 失败」：取消、读不出、空文件、太大、
/// 不是 PDF 都要在界面上说不同的话，一个 null 表达不了。
class ImportResult {
  const ImportResult.ok(ImportedAttachment this.attachment) : failure = null;

  const ImportResult.failed(ImportFailure this.failure) : attachment = null;

  final ImportedAttachment? attachment;
  final ImportFailure? failure;

  bool get isOk => attachment != null;
}

/// 一次批量导入的汇总：成了几份、哪些原因没成。
///
/// 批量不能只回一个成败 —— 选了五个，进来四个、另一个是重复的，
/// 提示要说清「4 份已导入，1 份已经有了」，而不是笼统的「导入失败」。
class BatchImportResult {
  const BatchImportResult({
    required this.imported,
    required this.failures,
  });

  final List<ImportedAttachment> imported;
  final List<ImportFailure> failures;

  bool get isCancelled =>
      imported.isEmpty &&
      failures.length == 1 &&
      failures.first == ImportFailure.cancelled;

  int get successCount => imported.length;

  /// 把失败原因归并成「重复 1 份、太大 1 份」这种短句。取消不算失败。
  String get failureSummary {
    final Map<ImportFailure, int> counts = <ImportFailure, int>{};
    for (final ImportFailure f in failures) {
      if (f == ImportFailure.cancelled) continue;
      counts[f] = (counts[f] ?? 0) + 1;
    }
    if (counts.isEmpty) return '';
    return counts.entries
        .map((MapEntry<ImportFailure, int> e) => '${e.key.shortLabel} ${e.value} 份')
        .join('、');
  }
}

/// 一次孤儿扫描的结果：能回收几个文件、多少字节。
///
/// 只算不删 —— 扫出来的东西要先给用户看（「可回收 3.2 MB」），
/// 他点头了才真删。静默删文件是备份语义的敌人：用户以为东西还在。
class OrphanSweep {
  const OrphanSweep({
    required this.fileNames,
    required this.byteSize,
  });

  static const OrphanSweep empty = OrphanSweep(
    fileNames: <String>[],
    byteSize: 0,
  );

  /// 盘上有、库里没有任何活着的记录指向它的文件名。
  final List<String> fileNames;

  /// 这些文件一共占多少字节。
  final int byteSize;

  bool get isEmpty => fileNames.isEmpty;

  int get count => fileNames.length;
}

/// 附件的导入与打开。
///
/// 图片走 [MediaStore]（相册/相机），这里补 PDF：用户从「文件」里挑一份
/// 化验单或出院小结，拷进私有目录，库里只留文件名。
///
/// 打开的方式是交给系统的 PDF 查看器（`Printing.sharePdf` 会写一份临时文件
/// 再走 FileProvider 分享出去），**不内嵌渲染** —— App 里塞一个 PDF 引擎
/// 要多几兆体积，而用户手机上本来就有查看器。
class AttachmentStore {
  AttachmentStore({SafFileBridge? bridge, this.debugRoot})
    : _bridge = bridge ?? SafFileBridge();

  final SafFileBridge _bridge;

  /// 测试用：把私有目录换成临时目录。生产走 path_provider。
  final Directory? debugRoot;

  static const String dirName = 'attachments';

  /// 单份附件的硬上限。化验单/出院小结撑不到这个量级，
  /// 而 20MB 已经足够把「用户误选了一段视频」挡在外面。
  static const int maxImportMegabytes = 20;
  static const int maxImportBytes = maxImportMegabytes * 1024 * 1024;

  /// PDF 文件头。允许前面有少量垃圾字节的「宽容解析」不做：
  /// 我们要的是「这确实是一份 PDF」，不是「也许能打开」。
  static const List<int> pdfMagic = <int>[0x25, 0x50, 0x44, 0x46, 0x2D];

  /// 从系统文件选择器挑一份 PDF，拷进私有目录。
  ///
  /// 失败一律走 [ImportResult.failed]，原因是分开的：取消、读不出、
  /// 空文件、太大、不是 PDF 在界面上要说不同的话。
  ///
  /// [knownHashes] 是这个事件里已经挂上的附件的 sha256 集合。命中即
  /// [ImportFailure.duplicate]，并且在写盘之前就返回 —— 重复导一份 18MB
  /// 的扫描件不该先落一份再删。
  Future<ImportResult> importDocument(
    String ownerKey, {
    Set<String> knownHashes = const <String>{},
  }) async {
    final PickedDocument? picked;
    try {
      picked = await _bridge.pickDocument();
    } catch (_) {
      return const ImportResult.failed(ImportFailure.unreadable);
    }
    if (picked == null) {
      return const ImportResult.failed(ImportFailure.cancelled);
    }
    return _importPicked(ownerKey, picked, knownHashes);
  }

  /// 一次选多份，逐份走和单份完全相同的校验，返回汇总。
  ///
  /// 批内也去重：[knownHashes] 只是「这次记录里已挂上的」，同一次选中的
  /// 两份重复文件要边导边把指纹加进去，否则同一份被选中两次就会落两份。
  /// 单份失败不影响其余 —— 选了五个，坏了一个，另外四个照样进来。
  Future<BatchImportResult> importDocuments(
    String ownerKey, {
    Set<String> knownHashes = const <String>{},
  }) async {
    final List<PickedDocument> picked;
    try {
      picked = await _bridge.pickDocuments(multiple: true);
    } catch (_) {
      return const BatchImportResult(
        imported: <ImportedAttachment>[],
        failures: <ImportFailure>[ImportFailure.unreadable],
      );
    }
    if (picked.isEmpty) {
      return const BatchImportResult(
        imported: <ImportedAttachment>[],
        failures: <ImportFailure>[ImportFailure.cancelled],
      );
    }
    final Set<String> known = <String>{...knownHashes};
    final List<ImportedAttachment> imported = <ImportedAttachment>[];
    final List<ImportFailure> failures = <ImportFailure>[];
    for (final PickedDocument doc in picked) {
      final ImportResult r = await _importPicked(ownerKey, doc, known);
      final ImportedAttachment? ok = r.attachment;
      if (ok != null) {
        imported.add(ok);
        final String? digest = ok.sha256;
        if (digest != null) known.add(digest);
      } else {
        failures.add(r.failure ?? ImportFailure.unreadable);
      }
    }
    return BatchImportResult(imported: imported, failures: failures);
  }

  /// 已经拿到 [picked] 之后的全部校验与落盘，单份/批量共用。
  Future<ImportResult> _importPicked(
    String ownerKey,
    PickedDocument picked,
    Set<String> knownHashes,
  ) async {
    // 先看声明大小：能在读之前挡掉的，就别把它读进内存。
    final int? declared = picked.byteSize;
    if (declared != null && declared > maxImportBytes) {
      return const ImportResult.failed(ImportFailure.tooLarge);
    }

    final Uint8List bytes;
    try {
      bytes = await _bridge.readBytes(picked.uri, maxBytes: maxImportBytes);
    } on DocumentTooLargeException {
      return const ImportResult.failed(ImportFailure.tooLarge);
    } catch (_) {
      return const ImportResult.failed(ImportFailure.unreadable);
    }
    if (bytes.isEmpty) {
      return const ImportResult.failed(ImportFailure.empty);
    }
    if (bytes.length > maxImportBytes) {
      return const ImportResult.failed(ImportFailure.tooLarge);
    }
    if (!_looksLikePdf(bytes)) {
      return const ImportResult.failed(ImportFailure.notPdf);
    }

    final String digest = sha256Of(bytes);
    if (knownHashes.contains(digest)) {
      return const ImportResult.failed(ImportFailure.duplicate);
    }

    final Directory dir = await _dir();
    final String original = _displayName(picked.displayName, picked.uri);
    final String name = _composeName(ownerKey, original);
    await File(p.join(dir.path, name)).writeAsBytes(bytes, flush: true);
    return ImportResult.ok(
      ImportedAttachment(
        fileName: name,
        byteSize: bytes.length,
        mimeType: 'application/pdf',
        kind: AttachmentKind.pdf,
        originalName: original,
        sha256: digest,
      ),
    );
  }

  /// 一份文件内容的指纹。去重只看内容 —— 用户从「下载」和从「微信」各选
  /// 一次同一份化验单，文件名可能不同，内容字节完全一样。
  static String sha256Of(List<int> bytes) =>
      sha256.convert(bytes).toString();

  /// 把一批已落盘附件算成指纹集合，用于「这次记录里是不是已经有它了」。
  ///
  /// 逐份读盘算 hash 而不是查库：库里的 attachments 表没有指纹列，
  /// 而加列要走迁移；一份几 MB 的 PDF 读一遍只要几毫秒，弹层里最多十几份。
  /// 读不出来的（文件丢了）直接跳过，不让它挡住后面的判断。
  Future<Set<String>> hashesOf(Iterable<String> fileNames) async {
    final Set<String> out = <String>{};
    for (final String name in fileNames) {
      try {
        final File f = await file(name);
        if (!await f.exists()) continue;
        out.add(sha256Of(await f.readAsBytes()));
      } catch (_) {
        // 单份读失败不影响其余判断。
      }
    }
    return out;
  }

  /// 老接口：只要「成没成」。界面已改用 [importDocument]，
  /// 这里保留给只需要判空的老调用点和测试。
  Future<ImportedAttachment?> importPdf(String ownerKey) async {
    final ImportResult r = await importDocument(ownerKey);
    return r.attachment;
  }

  static bool _looksLikePdf(Uint8List bytes) {
    if (bytes.length < pdfMagic.length) return false;
    for (int i = 0; i < pdfMagic.length; i++) {
      if (bytes[i] != pdfMagic[i]) return false;
    }
    return true;
  }

  /// 原文件名：优先用选择器报的 displayName，没有就从 uri 末段猜，
  /// 再没有就给个中性的默认名 —— 界面上总要有个能念出来的称呼。
  static String _displayName(String? raw, String uri) {
    String? candidate = raw?.trim();
    if (candidate == null || candidate.isEmpty) {
      final String tail = uri.split('/').last;
      final String decoded = Uri.decodeComponent(tail);
      candidate = decoded.isEmpty ? null : decoded;
    }
    if (candidate == null || candidate.isEmpty) return '导入的PDF.pdf';
    final String cleaned = _readable(candidate);
    if (cleaned.isEmpty) return '导入的PDF.pdf';
    return cleaned.toLowerCase().endsWith('.pdf') ? cleaned : '$cleaned.pdf';
  }

  /// 落盘名：`<owner>-<epoch>-<原名>.pdf`。
  ///
  /// epoch 在前保证同一秒内选两份同名文件也不会互相覆盖，
  /// 原名在后保证用户翻文件管理器时看得懂。
  static String _composeName(String ownerKey, String original) {
    final String safe = _safe(ownerKey);
    final int stamp = DateTime.now().millisecondsSinceEpoch;
    final String base = _readable(original);
    final String stem = base.toLowerCase().endsWith('.pdf')
        ? base.substring(0, base.length - 4)
        : base;
    return '$safe-$stamp-$stem.pdf';
  }

  /// 只去掉真正危险/难看的字符（路径分隔符、控制字符、Windows 保留符号），
  /// 中文和空格原样保留 —— 这是给人看的名字，不是 URL。
  static String _readable(String raw) {
    final String stripped = raw
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_')
        // 连续点会拼出 `..`，在落盘名里等于路径穿越的苗头，折叠成一个。
        .replaceAll(RegExp(r'\.{2,}'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final String noDots = stripped.replaceAll(RegExp(r'^[.\s]+|[.\s]+$'), '');
    if (noDots.length <= 60) return noDots;
    return noDots.substring(0, 60);
  }

  /// 交给系统查看器打开。写临时文件由 printing 负责，App 不落地明文副本。
  Future<void> open(String fileName) async {
    final File f = await file(fileName);
    if (!await f.exists()) {
      throw StateError('附件不在了：$fileName');
    }
    final Uint8List bytes = await f.readAsBytes();
    await Printing.sharePdf(bytes: bytes, filename: fileName);
  }

  Future<File> file(String fileName) async {
    final Directory dir = await _dir();
    return File(p.join(dir.path, fileName));
  }

  /// 盘上现有的附件文件名（只取直接子文件，不递归）。
  ///
  /// 目录不存在时返回空表而不是抛异常：新装 App 还没导过任何东西，
  /// 「一个文件都没有」是正常状态，不是错误。
  Future<List<String>> listFiles() async {
    final Directory dir = await _dir();
    if (!await dir.exists()) return const <String>[];
    final List<String> out = <String>[];
    await for (final FileSystemEntity e in dir.list()) {
      if (e is! File) continue;
      out.add(p.basename(e.path));
    }
    return out;
  }

  /// 删掉盘上这几份文件，返回真正删掉的个数。
  ///
  /// 只接受纯文件名：带路径分隔符或 `..` 的一律跳过 —— 这个入口的入参
  /// 来自数据库里的历史 path，脏数据不该有机会删到目录外面去。
  /// 删不掉的（被占用/权限）静默跳过，让调用方按返回值说实话。
  Future<int> deleteFiles(Iterable<String> fileNames) async {
    final Directory dir = await _dir();
    int removed = 0;
    for (final String name in fileNames.toSet()) {
      if (name.isEmpty || p.basename(name) != name || name.contains('..')) {
        continue;
      }
      final File f = File(p.join(dir.path, name));
      if (!await f.exists()) continue;
      try {
        await f.delete();
        removed++;
      } on FileSystemException catch (err) {
        debugPrint('附件删除失败：${f.path} $err');
      }
    }
    return removed;
  }

  /// 扫出「盘上有、但没有任何活着的记录指向它」的文件。
  ///
  /// [keep] 是当前库里所有未软删附件的文件名集合。只扫不删 —— 结果要先
  /// 端给用户看（「可回收 3.2 MB」），他确认了才走 [deleteFiles]。
  /// 静默删文件会砸掉备份语义：用户以为东西还在。
  Future<OrphanSweep> sweepOrphans({required Set<String> keep}) async {
    final List<String> onDisk = await listFiles();
    final List<String> orphans = <String>[];
    int bytes = 0;
    for (final String name in onDisk) {
      if (keep.contains(name)) continue;
      orphans.add(name);
      try {
        bytes += await File(p.join((await _dir()).path, name)).length();
      } on FileSystemException {
        // 文件在扫描瞬间被删了：大小算 0，不影响它被列出来。
      }
    }
    orphans.sort();
    return OrphanSweep(fileNames: orphans, byteSize: bytes);
  }

  Future<Directory> _dir() async {
    final Directory base = debugRoot ?? await getApplicationDocumentsDirectory();
    final Directory dir = Directory(p.join(base.path, dirName));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// 按文件名猜种类。老数据没有 kind 列值时靠这个兜底，
  /// 也让「附件列表里显示什么图标」不需要额外查库。
  static AttachmentKind kindOf(String fileName, {String? mimeType}) {
    final String lower = fileName.toLowerCase();
    if (lower.endsWith('.pdf')) {
      // 化验单的命名带 lab 前缀时标成化验单，其余一律 PDF。
      return lower.contains('lab') ? AttachmentKind.lab : AttachmentKind.pdf;
    }
    if (mimeType != null && mimeType.startsWith('image/')) {
      return AttachmentKind.image;
    }
    if (lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp')) {
      return AttachmentKind.image;
    }
    return AttachmentKind.other;
  }

  /// 反解落盘名，拿回给人看的名字。
  ///
  /// 落盘名是 `<owner>-<epoch>-<原名>.pdf`；老数据是 `<owner>-<epoch>.pdf`
  /// （没有原文件名）。界面上永远显示这个，而不是路径味道很重的落盘名。
  static String prettyName(String fileName) {
    final RegExpMatch? m = RegExp(
      r'^[A-Za-z0-9_\-]+?-\d{10,}-(.+)$',
    ).firstMatch(fileName);
    if (m != null) return m.group(1)!;
    final RegExpMatch? legacy = RegExp(
      r'^[A-Za-z0-9_\-]+-(\d{10,})(\.[A-Za-z0-9]+)$',
    ).firstMatch(fileName);
    if (legacy != null) {
      final DateTime t = DateTime.fromMillisecondsSinceEpoch(
        int.parse(legacy.group(1)!),
      );
      final String ext = legacy.group(2)!.toUpperCase();
      return '${t.year}-${_two(t.month)}-${_two(t.day)} ${ext.replaceAll('.', '')}';
    }
    return fileName;
  }

  static String _two(int v) => v < 10 ? '0$v' : '$v';

  static String _safe(String raw) =>
      raw.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_');
}
