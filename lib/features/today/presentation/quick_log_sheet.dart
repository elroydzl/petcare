import 'package:flutter/material.dart';

import '../../../theme/app_theme.dart';
import '../../../theme/pet_icon_assets.dart';

/// 快速记弹窗（第二版定稿：约半屏、白底外框 + 奶油内底、六条横条）。
///
/// 交互契约（业主 2026-11-25 定）：
/// * 露 4 条，往下划看剩下两条 —— 固定条高 56 + 内边距，4 条刚好半屏；
/// * 每条右侧一个动作按钮，点下**立即记一条**，不进表单；
/// * 右上角叉关闭，点外面也关；
/// * 记完的条目当行显示「已记」，按钮变浅但仍可再点（一天可以记多次）。
class QuickLogItem {
  const QuickLogItem({
    required this.key,
    required this.title,
    required this.status,
    required this.action,
    required this.icon,
    this.done = false,
  });

  final String key;
  final String title;

  /// 行内状态文案（今天已记多少 / 上一次是什么）。
  final String status;

  /// 右侧按钮文案（记一次 / 记一杯 / 称一下 / 记一餐 / 记15分钟）。
  final String action;
  final String icon;
  final bool done;
}

class QuickLogSheet extends StatelessWidget {
  const QuickLogSheet({
    required this.items,
    required this.onAct,
    super.key,
  });

  final List<QuickLogItem> items;
  final Future<void> Function(QuickLogItem item) onAct;

  /// 奶油内底。取自设计定稿，与 `T.surfaceAlt` 区分开：这是弹窗专属底色。
  static const Color cream = Color(0xFFF6EBD8);

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      // 点外面关闭：包一层背景色 + 透明手势区，比 barrier 参数更好控。
      onTap: () => Navigator.of(context).maybePop(),
      behavior: HitTestBehavior.opaque,
      child: Center(
        child: GestureDetector(
          onTap: () {}, // 吃掉内部点击，避免穿透到外层关闭
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: T.s4),
            constraints: const BoxConstraints(maxWidth: 520),
            decoration: BoxDecoration(
              color: T.surface,
              borderRadius: BorderRadius.circular(T.rCard),
              border: Border.all(color: T.hairline),
              boxShadow: T.elev1,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                _header(context),
                // Flexible：矮屏（如 800×600 的测试视口）里 bottom sheet 只给
                // 约 335dp 高，header + 242 的内容会挤爆 2~3px。让这一块
                // 在可用高度内收缩、内部照旧滚动，比再调一个魔法常量可靠。
                Flexible(
                  child: Container(
                  margin: const EdgeInsets.fromLTRB(T.s3, 0, T.s3, T.s3),
                  padding: const EdgeInsets.all(T.s2),
                  decoration: BoxDecoration(
                    color: cream,
                    borderRadius: BorderRadius.circular(T.rCard - 4),
                  ),
                  child: ConstrainedBox(
                    // 4 条可见：4 × 56 + 3 × 6 = 242；再高就要滚。
                    constraints: const BoxConstraints(maxHeight: 242),
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          for (int i = 0; i < items.length; i++)
                            Padding(
                              padding: EdgeInsets.only(
                                top: i == 0 ? 0 : 6,
                              ),
                              child: _row(context, items[i]),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(T.s4, T.s3, T.s2, T.s2),
      child: Row(
        children: <Widget>[
          const Expanded(
            child: Text(
              '快速记',
              style: TextStyle(
                fontSize: T.h3,
                fontWeight: FontWeight.w700,
                color: T.ink,
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('quick-log-close'),
            tooltip: '关闭',
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.close, size: 20, color: T.ink2),
          ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, QuickLogItem item) {
    final String? icon = item.icon.isEmpty ? null : item.icon;
    return SizedBox(
      height: 56,
      child: Row(
        children: <Widget>[
          if (icon == null)
            const SizedBox(width: 32)
          else
            PetIcon(icon, size: 32, semanticLabel: item.title),
          const SizedBox(width: T.s3),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  item.title,
                  style: const TextStyle(
                    fontSize: T.bodyS,
                    fontWeight: FontWeight.w600,
                    color: T.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  item.status,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: T.caption, color: T.ink2),
                ),
              ],
            ),
          ),
          const SizedBox(width: T.s2),
          SizedBox(
            height: 40,
            child: FilledButton(
              key: ValueKey<String>('quick-log-act-${item.key}'),
              onPressed: () => onAct(item),
              style: FilledButton.styleFrom(
                backgroundColor: item.done ? T.brandPressed : T.brandSoft,
                foregroundColor: T.onSemantic,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                minimumSize: const Size(0, 40),
                textStyle: const TextStyle(
                  fontSize: T.caption,
                  fontWeight: FontWeight.w700,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(T.rPill),
                ),
              ),
              child: Text(item.action),
            ),
          ),
        ],
      ),
    );
  }
}

/// 快速记的六个条目（顺序即定稿顺序：用药 / 补水 / 排便 / 体重 / 进食 / 陪伴）。
const List<String> kQuickLogMetricOrder = <String>[
  'medication',
  'water',
  'stool',
  'weight',
  'food',
  'companion',
];

/// 每个条目的默认动作文案。
const Map<String, String> kQuickLogActionLabels = <String, String>{
  'medication': '记一次',
  'water': '记一杯',
  'stool': '记一次',
  'weight': '称一下',
  'food': '记一餐',
  'companion': '记15分钟',
};

/// 默认图标（冻结资产）。
const Map<String, String> kQuickLogIcons = <String, String>{
  'medication': PetIconAssets.medication,
  'water': PetIconAssets.hydration,
  'stool': PetIconAssets.defecation,
  'weight': PetIconAssets.weight,
  'food': PetIconAssets.feeding,
  'companion': PetIconAssets.play,
};
