import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 附件文件的落盘与清理。
///
/// 与 `AvatarStore` 分成两个类而不是合一个：头像有「一只宠物只能有一张」的
/// 语义（换了就删旧的），附件是「一次就诊可以有好几张、删记录也不一定删图」，
/// 生命周期完全不同，混在一起迟早写错一边。
///
/// 数据库只存**相对文件名**（如 `ev-1712-0.jpg`），绝对路径由这里还原：
/// iOS 的沙盒目录在系统升级或重装后会变，把绝对路径写进库等于埋一颗雷。
class MediaStore {
  MediaStore({ImagePicker? picker}) : _picker = picker ?? ImagePicker();

  final ImagePicker _picker;

  static const String dirName = 'attachments';

  /// 从相册选一张，存到私有目录，返回相对文件名。
  ///
  /// [ownerKey] 用来分组（一般是 eventId），只影响文件名，不影响归属。
  Future<String?> pickFromGallery(String ownerKey) =>
      _pick(ownerKey, ImageSource.gallery);

  Future<String?> pickFromCamera(String ownerKey) =>
      _pick(ownerKey, ImageSource.camera);

  Future<String?> _pick(String ownerKey, ImageSource source) async {
    // 化验单/报告的照片文字多，但界面上只做缩略图预览，
    // 1600px 足够看清数值，又不至于让备份包涨到几十兆。
    final XFile? shot = await _picker.pickImage(
      source: source,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 82,
    );
    if (shot == null) return null;

    final Directory dir = await _dir();
    final String safe = _safe(ownerKey);
    final String name = '$safe-${DateTime.now().millisecondsSinceEpoch}.jpg';
    await File(shot.path).copy(p.join(dir.path, name));
    return name;
  }

  Future<File> file(String fileName) async {
    final Directory dir = await _dir();
    return File(p.join(dir.path, fileName));
  }

  Future<Directory> _dir() async {
    final Directory base = await getApplicationDocumentsDirectory();
    final Directory dir = Directory(p.join(base.path, dirName));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// 删掉一张附件。删不掉只记日志，不抛：文件占用或已手动清理都不该
  /// 影响用户删记录这件事。
  Future<void> delete(String fileName) async {
    try {
      final File f = await file(fileName);
      if (await f.exists()) await f.delete();
    } catch (e) {
      // ignore: avoid_print
      print('MediaStore.delete failed: $e');
    }
  }

  /// 只保留 ownerKey 开头的最新 [keep] 张，其余删掉。
  Future<void> pruneFor(String ownerKey, {int keep = 1}) async {
    try {
      final Directory dir = await _dir();
      final String prefix = '${_safe(ownerKey)}-';
      final List<File> all = <File>[];
      await for (final FileSystemEntity e in dir.list()) {
        if (e is File && p.basename(e.path).startsWith(prefix)) {
          all.add(e);
        }
      }
      all.sort((File a, File b) => b.path.compareTo(a.path));
      for (int i = keep; i < all.length; i++) {
        await all[i].delete().catchError((Object _) => all[i]);
      }
    } catch (e) {
      // ignore: avoid_print
      print('MediaStore.pruneFor failed: $e');
    }
  }

  static String _safe(String raw) =>
      raw.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_');
}
