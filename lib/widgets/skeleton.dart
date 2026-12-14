import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// 首帧骨架。
///
/// 为什么不用转圈：本地数据库读一次通常只要几十毫秒，转圈会闪一下更烦；
/// 而卡片形状的灰块能让眼睛先落位，真数据到位时不会有布局跳动。
class SkeletonBlock extends StatelessWidget {
  const SkeletonBlock({
    this.height = 60,
    this.width,
    this.radius = 20,
    super.key,
  });

  final double height;
  final double? width;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      width: width,
      decoration: BoxDecoration(
        color: const Color(0xFFF4EEE4),
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

/// 一列卡片骨架。默认按「体重条 + 六宫格 + 列表标题」的节奏排。
class SkeletonList extends StatelessWidget {
  const SkeletonList({
    this.padding = const EdgeInsets.fromLTRB(
      T.pagePadding,
      8,
      T.pagePadding,
      24,
    ),
    this.heights = const <double>[44, 132, 132, 132, 64],
    super.key,
  });

  final EdgeInsets padding;
  final List<double> heights;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: padding,
      children: <Widget>[
        for (final double h in heights)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SkeletonBlock(height: h),
          ),
      ],
    );
  }
}
