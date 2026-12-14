import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../features/dosing/domain/compute_freshness.dart';
import '../features/dosing/domain/dose_types.dart';
import '../theme/app_theme.dart';

/// 体重条 —— 全 App 唯一一个"必须每页都看见"的组件。
///
/// 为什么这么高优先级：所有剂量换算、喂食量、体重趋势都建立在它上面。
/// 四种状态各有各的出口，且**过期时不禁用整个模块**（那会让人以为记录丢了），
/// 而是禁用"用它算"，同时给一键更新。
class WeightBar extends StatelessWidget {
  const WeightBar({
    super.key,
    required this.weightText,
    required this.measuredAt,
    required this.freshness,
    this.onUpdate,
    this.showUpdateButton = true,
  });

  final String weightText;
  final DateTime? measuredAt;
  final FreshnessResult freshness;
  final VoidCallback? onUpdate;
  final bool showUpdateButton;

  @override
  Widget build(BuildContext context) {
    final WeightFreshness state = freshness.state;
    final bool expired = state == WeightFreshness.expired;
    final bool missing = state == WeightFreshness.missing || weightText.isEmpty;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: T.s4, vertical: T.s3),
      decoration: BoxDecoration(
        color: expired ? const Color(0xFFFBF0DF) : T.surface,
        borderRadius: BorderRadius.circular(T.rButton),
        border: Border.all(
          color: expired ? const Color(0xFFEBCF9E) : T.hairline,
        ),
      ),
      child: missing ? _missing(context) : _present(context, expired: expired),
    );
  }

  Widget _present(BuildContext context, {required bool expired}) {
    // 三段文字（体重数值 / 年龄 / 「已过期」胶囊）原来挤在一个 Row 里，
    // 谁都不许伸缩，320dp 下 1.3x 就顶破 13px、2.0x 破 139px
    // （uiux 走查 `qa/runs/ui-walkthrough-20261119/`）。改 Wrap：放不下就换行。
    //
    // 为什么不用 Flexible + ellipsis：体重数值是所有剂量换算的分母，
    // 截成「5.1…」比换行危险得多；「已过期 · 不能用于换算」是闸门的唯一
    // 出口，少一个字就读不懂。换行只多占一行高度，一个字都不丢。
    return Row(
      children: <Widget>[
        Expanded(
          child: Wrap(
            spacing: 6,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                weightText,
                style: const TextStyle(
                  fontFeatures: T.tabular,
                  fontSize: T.h3,
                  fontWeight: FontWeight.w700,
                  color: T.ink,
                ),
              ),
              Text(
                ageLabel(freshness.ageDays),
                style: TextStyle(
                  fontSize: T.bodyS,
                  color: expired ? const Color(0xFFA9712F) : T.ink2,
                ),
              ),
              if (expired)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF7DFB8),
                    borderRadius: BorderRadius.circular(T.rPill),
                  ),
                  child: const Text(
                    '已过期 · 不能用于换算',
                    style: TextStyle(
                      fontSize: T.caption,
                      color: Color(0xFF8A5A1E),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (showUpdateButton && onUpdate != null)
          TextButton(
            onPressed: onUpdate,
            style: TextButton.styleFrom(
              foregroundColor: T.brandInk,
              padding: const EdgeInsets.symmetric(horizontal: T.s2),
              minimumSize: const Size(0, 32),
              // 命中区按 Material 默认的 padded 撑到 48dp；shrinkWrap 会把它
              // 压成 32dp，真机语义树上实测只有 35dp 高（ACCEPT 2026-11-22）。
              tapTargetSize: MaterialTapTargetSize.padded,
            ),
            child: const Text('更新', style: TextStyle(fontSize: T.bodyS)),
          ),
      ],
    );
  }

  Widget _missing(BuildContext context) {
    return Row(
      children: <Widget>[
        const Expanded(
          child: Text(
            '还没记录体重',
            style: TextStyle(fontSize: T.bodyS, color: T.ink2),
          ),
        ),
        if (showUpdateButton && onUpdate != null)
          TextButton(
            onPressed: onUpdate,
            style: TextButton.styleFrom(
              foregroundColor: T.brandInk,
              minimumSize: const Size(0, 32),
              // 命中区按 Material 默认的 padded 撑到 48dp；shrinkWrap 会把它
              // 压成 32dp，真机语义树上实测只有 35dp 高（ACCEPT 2026-11-22）。
              tapTargetSize: MaterialTapTargetSize.padded,
            ),
            child: const Text('称一次', style: TextStyle(fontSize: T.bodyS)),
          ),
      ],
    );
  }

  /// 「今天 / 3 天前 / 52 天前」。
  static String ageLabel(int? days) {
    if (days == null) return '';
    if (days <= 0) return '今天';
    return '$days 天前';
  }
}

/// 迷你折线。不画坐标轴、不画网格 —— 首页要的是"趋势有没有异常"，
/// 细节留给体重页。
class SparkLine extends StatelessWidget {
  const SparkLine({
    super.key,
    required this.points,
    this.color = T.brand,
    this.height = 34,
  });

  final List<double> points;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) {
    if (points.length < 2) {
      return SizedBox(height: height);
    }
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(painter: _SparkPainter(points, color)),
    );
  }
}

class _SparkPainter extends CustomPainter {
  _SparkPainter(this.points, this.color);

  final List<double> points;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final double minV = points.reduce(math.min);
    final double maxV = points.reduce(math.max);
    final double span = (maxV - minV) == 0 ? 1 : (maxV - minV);
    final double stepX = size.width / (points.length - 1);

    final Path path = Path();
    for (int i = 0; i < points.length; i++) {
      final double x = stepX * i;
      // 上下各留 3px，避免线贴边被裁。
      final double y =
          size.height - 3 - ((points[i] - minV) / span) * (size.height - 6);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    // 末点小圆点：让"最后一次称重"在图上可辨。
    final double lastX = stepX * (points.length - 1);
    final double lastY =
        size.height - 3 - ((points.last - minV) / span) * (size.height - 6);
    canvas.drawCircle(Offset(lastX, lastY), 2.4, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_SparkPainter old) =>
      old.points != points || old.color != color;
}
