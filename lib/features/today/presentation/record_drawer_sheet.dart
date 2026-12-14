import 'package:flutter/material.dart';

import '../../../theme/app_theme.dart';
import '../../../theme/pet_icon_assets.dart';
import '../domain/home_cards_config.dart';
import 'quick_log_sheet.dart';

/// 抽屉顶部「常用一键秒记」默认量短说明（精简无截断）。
const Map<String, String> kDrawerQuickHints = <String, String>{
  'water': '200mL',
  'food': '40g',
  'stool': '正常',
  'companion': '15分钟',
  'walk': '20分钟',
  'medication': '处方给药',
  'weight': '录入体重',
};

/// 抽屉顶部默认展示的 4 个高频秒记指标顺序。
const List<String> kDrawerQuickKeys = <String>[
  'water',
  'food',
  'stool',
  'companion',
];

/// 主页右下角「记一笔」唤起的底部可上下拖拽全类型记录抽屉。
///
/// * 默认半屏拉起（64%），支持按住抽屉上下手势拖拽至全屏（92%）或下拉关闭；
/// * 右上角提供显式「展开 / 收起」切换胶囊与关闭按钮；
/// * 第一层：常用项「一键秒记」（点一下直接落默认量，不弹表单，支持反复累加）；
/// * 第二层：按「日常 / 护理 / 健康」分组展示全部记录类型的原版水彩图标宫格。
class RecordDrawerSheet extends StatefulWidget {
  const RecordDrawerSheet({
    required this.petName,
    required this.quickItems,
    required this.loggedMetrics,
    required this.onQuickAct,
    required this.onPickKind,
    this.kinds = kRecordKinds,
    super.key,
  });

  final String petName;
  final List<QuickLogItem> quickItems;
  final Set<String> loggedMetrics;
  final Future<void> Function(QuickLogItem item) onQuickAct;
  final void Function(RecordKind kind) onPickKind;
  final List<RecordKind> kinds;

  @override
  State<RecordDrawerSheet> createState() => _RecordDrawerSheetState();
}

class _RecordDrawerSheetState extends State<RecordDrawerSheet> {
  final DraggableScrollableController _controller =
      DraggableScrollableController();
  late final Set<String> _doneQuickKeys = <String>{
    for (final QuickLogItem item in widget.quickItems)
      if (item.done) item.key,
  };
  late final Set<String> _loggedMetrics = Set<String>.of(widget.loggedMetrics);
  bool _expanded = false;

  static const double _halfExtent = 0.64;
  static const double _fullExtent = 0.92;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onExtentChanged);
  }

  void _onExtentChanged() {
    if (!_controller.isAttached) return;
    final bool nowExpanded = _controller.size >= 0.80;
    if (nowExpanded != _expanded && mounted) {
      setState(() => _expanded = nowExpanded);
    }
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onExtentChanged)
      ..dispose();
    super.dispose();
  }

  Future<void> _toggleExpand() async {
    if (!_controller.isAttached) return;
    final double target = _expanded ? _halfExtent : _fullExtent;
    await _controller.animateTo(
      target,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _handleQuickTap(QuickLogItem item) async {
    // 体重与用药需要打开独立弹层/页面：先关抽屉再跳转。
    if (item.key == 'weight' || item.key == 'medication') {
      Navigator.of(context).pop();
      await widget.onQuickAct(item);
      return;
    }
    await widget.onQuickAct(item);
    if (!mounted) return;
    setState(() {
      _doneQuickKeys.add(item.key);
      _loggedMetrics.add(item.key);
    });
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      controller: _controller,
      expand: false,
      initialChildSize: _halfExtent,
      minChildSize: 0.36,
      maxChildSize: _fullExtent,
      snap: true,
      snapSizes: const <double>[_halfExtent, _fullExtent],
      builder: (BuildContext context, ScrollController scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: T.canvas,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            boxShadow: T.elev1,
          ),
          child: Column(
            children: <Widget>[
              _buildHeader(context),
              Expanded(
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.fromLTRB(
                    T.pagePadding,
                    T.s1,
                    T.pagePadding,
                    T.s6,
                  ),
                  children: <Widget>[
                    if (widget.quickItems.isNotEmpty) ...<Widget>[
                      _buildQuickBox(),
                      const SizedBox(height: T.s4),
                    ],
                    for (final RecordGroup group in const <RecordGroup>[
                      RecordGroup.daily,
                      RecordGroup.care,
                      RecordGroup.health,
                    ]) ...<Widget>[
                      _buildGroupSection(context, group),
                      const SizedBox(height: T.s4),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(T.pagePadding, 10, T.s2, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 42,
            height: 5,
            decoration: BoxDecoration(
              color: T.hairline,
              borderRadius: BorderRadius.circular(T.rPill),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '记一笔 · ${widget.petName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: T.h3,
                        fontWeight: FontWeight.w800,
                        color: T.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    const Text(
                      '上拉展开全部类型 · 下拉收起',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: T.caption, color: T.ink2),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: T.s2),
              GestureDetector(
                key: const ValueKey<String>('drawer-expand-toggle'),
                behavior: HitTestBehavior.opaque,
                onTap: _toggleExpand,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 52,
                    minHeight: 40,
                  ),
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: T.brandSoft,
                        borderRadius: BorderRadius.circular(T.rPill),
                      ),
                      child: Text(
                        _expanded ? '收起' : '展开',
                        style: const TextStyle(
                          fontSize: T.caption,
                          fontWeight: FontWeight.w700,
                          color: T.brandInk,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey<String>('quick-log-close'),
                tooltip: '关闭',
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.close, size: 20, color: T.ink2),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildQuickBox() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: T.oatSoft,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: T.hairline),
      ),
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final double scale = MediaQuery.textScalerOf(context).scale(1.0);
          final bool singleColumn = constraints.maxWidth < 290 || scale > 1.35;
          final List<QuickLogItem> list = widget.quickItems;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '常用一键秒记',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: T.caption + 1,
                        fontWeight: FontWeight.w800,
                        color: T.ink,
                      ),
                    ),
                  ),
                  SizedBox(width: T.s2),
                  Flexible(
                    child: Text(
                      '点一下直接记默认量',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: TextStyle(fontSize: T.caption, color: T.ink2),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 9),
              if (singleColumn)
                Column(
                  children: <Widget>[
                    for (int i = 0; i < list.length; i++)
                      Padding(
                        padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
                        child: _QuickChip(
                          item: list[i],
                          done: _doneQuickKeys.contains(list[i].key),
                          onTap: () => _handleQuickTap(list[i]),
                        ),
                      ),
                  ],
                )
              else
                Column(
                  children: <Widget>[
                    for (int i = 0; i < list.length; i += 2)
                      Padding(
                        padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
                        child: IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Expanded(
                                child: _QuickChip(
                                  item: list[i],
                                  done: _doneQuickKeys.contains(list[i].key),
                                  onTap: () => _handleQuickTap(list[i]),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: i + 1 < list.length
                                    ? _QuickChip(
                                        item: list[i + 1],
                                        done: _doneQuickKeys.contains(
                                          list[i + 1].key,
                                        ),
                                        onTap: () =>
                                            _handleQuickTap(list[i + 1]),
                                      )
                                    : const SizedBox.shrink(),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildGroupSection(BuildContext context, RecordGroup group) {
    final List<RecordKind> groupKinds = widget.kinds
        .where((RecordKind k) => k.group == group)
        .toList();
    if (groupKinds.isEmpty) return const SizedBox.shrink();

    final String groupTitle = switch (group) {
      RecordGroup.daily => '日常饮食与起居',
      RecordGroup.care => '洗护与日常清洁',
      RecordGroup.health => '医疗与健康事件',
    };

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double scale = MediaQuery.textScalerOf(context).scale(1.0);
        final int cols = (constraints.maxWidth < 290 || scale > 1.55)
            ? 2
            : (scale > 1.25 ? 3 : 4);
        final List<Widget> rows = <Widget>[];

        for (int i = 0; i < groupKinds.length; i += cols) {
          rows.add(
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 9),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    for (int c = 0; c < cols; c++) ...<Widget>[
                      if (c > 0) const SizedBox(width: 9),
                      Expanded(
                        child: i + c < groupKinds.length
                            ? _KindCell(
                                kind: groupKinds[i + c],
                                done:
                                    groupKinds[i + c].metricKey != null &&
                                    _loggedMetrics.contains(
                                      groupKinds[i + c].metricKey,
                                    ),
                                onTap: () {
                                  final RecordKind picked = groupKinds[i + c];
                                  Navigator.of(context).pop();
                                  widget.onPickKind(picked);
                                },
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    groupTitle,
                    style: const TextStyle(
                      fontSize: T.caption + 1,
                      fontWeight: FontWeight.w800,
                      color: T.ink2,
                    ),
                  ),
                ),
                Text(
                  '${groupKinds.length} 项',
                  style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
                ),
              ],
            ),
            const SizedBox(height: 9),
            ...rows,
          ],
        );
      },
    );
  }
}

class _QuickChip extends StatelessWidget {
  const _QuickChip({
    required this.item,
    required this.done,
    required this.onTap,
  });

  final QuickLogItem item;
  final bool done;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final String hint = kDrawerQuickHints[item.key] ?? item.status;
    final String shortAction =
        item.action == '记15分钟' ? '记15分' : item.action;

    return GestureDetector(
      key: ValueKey<String>('drawer-quick-${item.key}'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
        decoration: BoxDecoration(
          color: done ? T.brandSoft : T.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: done ? T.honey : T.hairline),
        ),
        child: Row(
          children: <Widget>[
            if (item.icon.isNotEmpty) ...<Widget>[
              PetIcon(item.icon, size: 24, semanticLabel: item.title),
              const SizedBox(width: 7),
            ],
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: T.caption + 1,
                      fontWeight: FontWeight.w800,
                      color: T.ink,
                    ),
                  ),
                  if (hint.isNotEmpty)
                    Text(
                      hint,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: T.micro + 1,
                        color: T.ink2,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: done ? T.brandPressed : T.brandSoft,
                borderRadius: BorderRadius.circular(T.rPill),
              ),
              child: Text(
                shortAction,
                style: TextStyle(
                  fontSize: T.micro + 1,
                  fontWeight: FontWeight.w800,
                  color: done ? T.onSemantic : T.brandInk,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _KindCell extends StatelessWidget {
  const _KindCell({
    required this.kind,
    required this.done,
    required this.onTap,
  });

  final RecordKind kind;
  final bool done;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: ValueKey<String>('record-brick-${kind.key}'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 74),
        padding: const EdgeInsets.fromLTRB(4, 10, 4, 8),
        decoration: BoxDecoration(
          color: T.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: T.hairline),
          boxShadow: T.softShadow,
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              PetIcon(kind.icon, size: 32, semanticLabel: kind.title),
              const SizedBox(height: 6),
              Text(
                kind.title,
                maxLines: 2,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: T.caption,
                  fontWeight: FontWeight.w700,
                  color: T.ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
