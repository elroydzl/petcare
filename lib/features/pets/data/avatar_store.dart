import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 宠物头像的取图与落盘。
///
/// 只做两件事：让用户选一张图、把它缩到够用的尺寸存进应用私有目录。
/// 为什么不存原图：手机相机一张 4–8 MB，一只宠物一张，五只就 30 MB，而
/// 界面上最大只显示 64dp（约 192px @3x）—— 存原图既占空间又拖慢备份。
///
/// 存的是**相对文件名**而不是绝对路径：iOS 的沙盒目录在升级后会变，
/// 安卓的 files 目录在换机恢复后也可能不是同一路径，存绝对路径等于埋雷。
/// 读取时用 [avatarFile] 拼回当前的真实目录。
class AvatarStore {
  AvatarStore({ImagePicker? picker}) : _picker = picker ?? ImagePicker();

  final ImagePicker _picker;
  static const String dirName = 'avatars';

  /// 从相册选一张。返回落盘后的相对文件名；用户取消返回 null。
  Future<String?> pickFromGallery(String petId) =>
      _pick(petId, ImageSource.gallery);

  /// 直接拍照。
  Future<String?> pickFromCamera(String petId) =>
      _pick(petId, ImageSource.camera);

  Future<String?> _pick(String petId, ImageSource source) async {
    final XFile? picked = await _picker.pickImage(
      source: source,
      // 在取图阶段就压到 640px、质量 85：后面还要再裁一次，这一步只是别让
      // 一张 4000px 的原图进到内存里，低端机上会直接 OOM。
      maxWidth: 640,
      maxHeight: 640,
      imageQuality: 85,
    );
    if (picked == null) {
      return null;
    }

    final Directory dir = await _avatarDir();
    // 文件名带 petId + 时间戳：换头像不覆盖旧文件（万一用户后悔），
    // 旧文件由 [pruneForPet] 在同一只宠物只留最新一张时清掉。
    final String name =
        '${_safe(petId)}-${DateTime.now().millisecondsSinceEpoch}.jpg';
    final File target = File(p.join(dir.path, name));
    await File(picked.path).copy(target.path);
    await pruneForPet(petId, keep: name);
    return name;
  }

  /// 把相对文件名还原成可直接喂给 Image.file 的绝对路径。
  Future<File> avatarFile(String fileName) async {
    final Directory dir = await _avatarDir();
    return File(p.join(dir.path, fileName));
  }

  /// 同一只宠物只保留最新一张头像，避免换了十次头像留下十张孤儿文件。
  Future<void> pruneForPet(String petId, {required String keep}) async {
    final Directory dir = await _avatarDir();
    final String prefix = '${_safe(petId)}-';
    await for (final FileSystemEntity e in dir.list()) {
      if (e is! File) {
        continue;
      }
      final String base = p.basename(e.path);
      if (base.startsWith(prefix) && base != keep) {
        try {
          await e.delete();
        } on FileSystemException catch (err) {
          // 删不掉不是致命问题，只是多占一点空间，不能因此让换头像失败。
          debugPrint('头像清理失败：${e.path} $err');
        }
      }
    }
  }

  Future<Directory> _avatarDir() async {
    final Directory docs = await getApplicationDocumentsDirectory();
    final Directory dir = Directory(p.join(docs.path, dirName));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// petId 是 UUID（含 `-`），文件系统能接受，但去掉尖括号之类更保险。
  String _safe(String raw) => raw.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
}
