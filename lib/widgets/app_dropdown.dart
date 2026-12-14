import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// 全 App 统一的下拉选择器。
///
/// 为什么不用系统 `DropdownButtonFormField`：它的展开面板是 Material 默认样式
/// —— 直角、灰底、阴影，跟我们暖橘+大圆角的视觉语言完全不同。四个页面各写一遍
/// `DropdownButtonFormField` 的结果就是展开后风格各异，用户提过两次。
///
/// 这里用 `showModalBottomSheet` 自己画面板：底部弹层、白色圆角卡、选中项打勾。
/// 与「从相册选 / 换粮 / 加一款粮」这些弹层是同一套观感，用户不需要重新学。
class AppDropdown<V> extends StatelessWidget {
  const AppDropdown({
    required this.value,
    required this.items,
    required this.onChanged,
    this.hint = '请选择',
    this.label,
    this.enabled = true,
    super.key,
  });

  final V? value;

  /// 选项：值 → 显示名。顺序即展示顺序。
  final Map<V, String> items;
  final ValueChanged<V?> onChanged;
  final String hint;

  /// 字段名，显示在框上方；为空则不显示。
  final String? label;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final String? shown = value == null ? null : items[value];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (label != null) ...<Widget>[
          Text(
            label!,
            style: const TextStyle(fontSize: T.bodyS, color: T.ink2),
          ),
          const SizedBox(height: 6),
        ],
        // 用 InkWell + 容器而不是 DropdownButton：要完全控制外观，
        // 而且点一下就把选择交给底部弹层，屏幕上不留 Material 的下拉浮层。
        InkWell(
          onTap: enabled ? () => _open(context) : null,
          borderRadius: BorderRadius.circular(T.rInput),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
            decoration: BoxDecoration(
              color: enabled ? T.surface : T.surfaceAlt,
              borderRadius: BorderRadius.circular(T.rInput),
              border: Border.all(color: T.hairline),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    shown ?? hint,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: T.body,
                      color: shown == null ? T.ink3Text : T.ink,
                    ),
                  ),
                ),
                const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 20,
                  color: T.ink3Text,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _open(BuildContext context) async {
    final V? picked = await showModalBottomSheet<V>(
      context: context,
      useSafeArea: true,
      backgroundColor: T.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(T.rCard)),
      ),
      builder: (BuildContext ctx) {
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.6,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                // 顶部小把手，暗示可以下拉关闭。
                Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    color: T.hairline,
                    borderRadius: BorderRadius.circular(T.rPill),
                  ),
                ),
                if (label != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 2, 20, 10),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        label!,
                        style: const TextStyle(
                          fontSize: T.h3,
                          fontWeight: FontWeight.w600,
                          color: T.ink,
                        ),
                      ),
                    ),
                  ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: 8),
                    children: <Widget>[
                      for (final MapEntry<V, String> e in items.entries)
                        _Option(
                          text: e.value,
                          selected: e.key == value,
                          onTap: () => Navigator.of(ctx).pop(e.key),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (picked != null) {
      onChanged(picked);
    }
  }
}

class _Option extends StatelessWidget {
  const _Option({
    required this.text,
    required this.selected,
    required this.onTap,
  });

  final String text;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        color: selected ? T.brandSoft : null,
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  fontSize: T.body,
                  color: T.ink,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
            if (selected)
              const Icon(Icons.check_rounded, size: 20, color: T.brandInk),
          ],
        ),
      ),
    );
  }
}
