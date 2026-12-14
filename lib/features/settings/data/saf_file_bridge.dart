

import 'package:flutter/services.dart';

/// SAF 落盘用的 MIME。系统按它决定补什么后缀，所以它必须与文件内容一致。
///
/// `EXTRA_TITLE` 里的扩展名 SAF 不认：一律 application/zip 会把报告
/// 存成 `xxx.pdf.zip`（S21 真机轮 PDF-02）。
const String safPdfMimeType = 'application/pdf';
const String safZipMimeType = 'application/zip';

/// 「导出全部数据」的密文快照。后缀沿用 [BackupService.sealedExportSuffix]
/// 的 `.json`（业主 2026-11-23 裁过「文件名不变、别拿后缀暗示内容」），
/// 所以 MIME 必须跟着是 `application/json`：SAF 只按 type 补后缀，
/// 传 zip 会把 `xxx.json` 存成 `xxx.json.zip`。
const String safJsonMimeType = 'application/json';

/// SAF（存储访问框架）桥的 Dart 侧。
///
/// 只做三件事：弹「保存到…」拿 uri、弹「打开文件」拿 uri、按 uri 读写字节。
/// 平台不支持（iOS / 测试环境）时 `createFile`/`pickFile` 返回 null，
/// 调用方退回应用私有目录的老路径，界面逻辑不用分叉。
/// 用户从系统选择器挑回来的一份文档。
///
/// [displayName] 是文件在「文件」App 里显示的名字（含后缀），[byteSize] 是
/// 内容提供者声明的字节数（可能为 null：有些网盘/下载器不报大小）。
/// 两者都只是「声明的」，真正可信的是随后读到的字节，调用方要自己再校验一遍。
class PickedDocument {
  const PickedDocument({required this.uri, this.displayName, this.byteSize});

  final String uri;
  final String? displayName;
  final int? byteSize;
}

class SafFileBridge {
  SafFileBridge();

  static const MethodChannel _channel = MethodChannel('petcare/saf');

  /// 弹系统「新建文件」对话框，返回用户选定的 content uri；取消返回 null。
  ///
  /// [mimeType] 决定系统给文件补什么后缀：SAF 不认 `EXTRA_TITLE` 里写的扩展名，
  /// 只按 type 补。所以导出 PDF 必须传 `application/pdf`，否则
  /// `xxx.pdf` 会被存成 `xxx.pdf.zip`（S21 真机轮 PDF-02）。
  /// 备份包仍用默认的 zip。
  Future<String?> createFile({
    required String suggestedName,
    String mimeType = safZipMimeType,
  }) async {
    try {
      return await _channel.invokeMethod<String>('createBackupFile', <String, String>{
        'suggestedName': suggestedName,
        'mimeType': mimeType,
      });
    } on PlatformException {
      // 无文件选择器 / 被系统拦：按用户取消处理。
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// 弹系统「打开文件」对话框，返回 content uri；取消返回 null。
  Future<String?> pickFile() async {
    try {
      return await _channel.invokeMethod<String>('pickBackupFile');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// 弹系统「打开文件」对话框，只列 [mimeType] 允许的文档，并把
  /// 原文件名与声明大小一起带回来。
  ///
  /// 与 [pickFile] 的区别只在这三样：类型过滤、原文件名、声明大小。
  /// 备份恢复仍走 [pickFile]（它要的是 zip，且不需要文件名）。
  Future<PickedDocument?> pickDocument({
    String mimeType = safPdfMimeType,
  }) async {
    final List<PickedDocument> picked = await pickDocuments(mimeType: mimeType);
    return picked.isEmpty ? null : picked.first;
  }

  /// 同 [pickDocument]，但一次能选多份。
  ///
  /// 原生侧单选和多选都回同一个列表（单选时列表长度 1），所以这里不必
  /// 区分两种模式，[multiple] 只决定要不要给 intent 加 EXTRA_ALLOW_MULTIPLE。
  /// 取消返回空列表 —— 「什么都没选」在批量语境下就是个空集合，不是 null。
  Future<List<PickedDocument>> pickDocuments({
    String mimeType = safPdfMimeType,
    bool multiple = false,
  }) async {
    try {
      final List<Object?>? raw = await _channel
          .invokeListMethod<Object?>('pickDocument', <String, Object?>{
            'mimeType': mimeType,
            'multiple': multiple,
          });
      if (raw == null) return const <PickedDocument>[];
      final List<PickedDocument> out = <PickedDocument>[];
      for (final Object? item in raw) {
        if (item is! Map) continue;
        final String? uri = item['uri'] as String?;
        if (uri == null || uri.isEmpty) continue;
        final Object? size = item['byteSize'];
        out.add(
          PickedDocument(
            uri: uri,
            displayName: item['displayName'] as String?,
            byteSize: size is int ? size : null,
          ),
        );
      }
      return out;
    } on PlatformException {
      return const <PickedDocument>[];
    } on MissingPluginException {
      return const <PickedDocument>[];
    }
  }

  /// 把字节写进 uri 对应的文档。
  Future<void> writeBytes(String uri, Uint8List bytes) async {
    await _channel.invokeMethod<void>('writeToFile', <String, Object?>{
      'uri': uri,
      'bytes': bytes,
    });
  }

  /// 回查一个 uri 在「文件」App 里**最终**叫什么名字。
  ///
  /// 为什么需要它：`ACTION_CREATE_DOCUMENT` 的 `EXTRA_TITLE` 只是建议，
  /// 系统（Downloads / 各家网盘 provider）会按 MIME 再调一次名字 ——
  /// 存 `xxx.petcare` 配 `application/zip` 到手就是 `xxx.petcare.zip`
  /// （REPORT S3#10：App 提示名与用户在文件管理器里看到的不一致）。
  /// 与其猜系统会不会补后缀，不如写完把真实名字读回来，提示里就用它。
  ///
  /// 查不到（无 provider、不支持查询）返回 null，调用方退回自己建议的名字。
  Future<PickedDocument?> describe(String uri) async {
    try {
      final Map<Object?, Object?>? raw = await _channel
          .invokeMapMethod<Object?, Object?>('describeDocument', <String, Object?>{
            'uri': uri,
          });
      if (raw == null) return null;
      final String? name = raw['displayName'] as String?;
      final Object? size = raw['byteSize'];
      if (name == null || name.isEmpty) return null;
      return PickedDocument(
        uri: uri,
        displayName: name,
        byteSize: size is int ? size : null,
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// 读 uri 对应的文档字节。
  ///
  /// [maxBytes] 非空时由原生侧边读边计数，超限立刻中断并抛
  /// [DocumentTooLargeException] —— 先全读再判断长度，遇到网盘那种
  /// 「声称 3KB 实际 300MB」的提供者就是一次 OOM。
  Future<Uint8List> readBytes(String uri, {int? maxBytes}) async {
    final Uint8List? bytes;
    try {
      bytes = await _channel.invokeMethod<Uint8List>('readFromFile', <String, Object?>{
        'uri': uri,
        'maxBytes': ?maxBytes,
      });
    } on PlatformException catch (e) {
      if (e.code == 'too_large') {
        throw DocumentTooLargeException(maxBytes ?? 0);
      }
      rethrow;
    }
    if (bytes == null) {
      throw StateError('读备份文件返回空：$uri');
    }
    return bytes;
  }
}

/// 明明有大小上限还是读超了：内容提供者没说实话，或流式读时才发现。
class DocumentTooLargeException implements Exception {
  const DocumentTooLargeException(this.maxBytes);

  final int maxBytes;

  @override
  String toString() => 'DocumentTooLargeException(上限 $maxBytes 字节)';
}
