import 'dart:io';

import 'package:flutter/material.dart';

import '../features/pets/data/avatar_store.dart';
import '../theme/app_theme.dart';
import '../theme/pet_icon_assets.dart';

/// 宠物头像：有照片显示实拍照片，无照片（或文件缺失）回落为原版水彩萌宠头像。
///
/// 统一用于首页多宠切换胶囊、档案列表、宠物详情页，彻底告别系统 3D Emoji。
class PetAvatar extends StatelessWidget {
  const PetAvatar({
    required this.species,
    this.breed,
    this.avatarPath,
    this.size = 48,
    this.radius,
    super.key,
  });

  final String species;
  final String? breed;

  /// 数据库里存的**相对文件名**（由 AvatarStore 生成），不是绝对路径。
  final String? avatarPath;
  final double size;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final double r = radius ?? size * 0.30;
    final String? name = avatarPath;

    if (name == null || name.isEmpty) {
      return _fallback(r);
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(r),
      child: SizedBox(
        width: size,
        height: size,
        child: FutureBuilder<File>(
          future: AvatarStore().avatarFile(name),
          builder: (BuildContext context, AsyncSnapshot<File> snap) {
            final File? f = snap.data;
            if (f == null) {
              return _fallback(r);
            }
            return Image.file(
              f,
              width: size,
              height: size,
              fit: BoxFit.cover,
              errorBuilder: (BuildContext _, Object _, StackTrace? _) =>
                  _fallback(r),
            );
          },
        ),
      ),
    );
  }

  Widget _fallback(double r) {
    final double iconSize = (size * 0.78).clamp(16.0, 200.0);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: avatarTint(species),
        borderRadius: BorderRadius.circular(r),
      ),
      alignment: Alignment.center,
      child: Image.asset(
        petAvatarAssetForSpecies(species, breed: breed),
        width: iconSize,
        height: iconSize,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        isAntiAlias: true,
        excludeFromSemantics: true,
      ),
    );
  }
}

/// 物种对应的柔和奶油占位色。
Color avatarTint(String species) {
  switch (species) {
    case 'dog':
      return const Color(0xFFFBF1E1);
    case 'bird':
      return const Color(0xFFEAF5EE);
    case 'rabbit':
      return const Color(0xFFF4EFF8);
    case 'rodent':
      return const Color(0xFFFBF2E3);
    case 'reptile':
      return const Color(0xFFE9F3EA);
    case 'fish':
      return const Color(0xFFE8F1F7);
    case 'cat':
    default:
      return T.brandSoft;
  }
}

/// 保留旧签名供兼容调用（文本场景如通知/无图降级）。
String avatarEmoji(String species) {
  switch (species) {
    case 'dog':
      return '🐶';
    case 'bird':
      return '🐦';
    case 'rabbit':
      return '🐰';
    case 'rodent':
      return '🐹';
    case 'reptile':
      return '🦎';
    case 'fish':
      return '🐟';
    case 'cat':
      return '🐱';
    default:
      return '🐾';
  }
}
