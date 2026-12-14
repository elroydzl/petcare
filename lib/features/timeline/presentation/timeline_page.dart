import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:drift/drift.dart' show Value;

import '../../../data/db/app_database.dart';
import '../../../core/weight_format.dart';
import '../../../providers.dart';
import '../../../theme/app_theme.dart';
import '../../../theme/pet_icon_assets.dart';
import '../../../widgets/cream_form_controls.dart';
import '../../../widgets/skeleton.dart';
import '../../../widgets/unsaved_changes_guard.dart';
import '../../analytics/data/analytics_repository.dart';
import '../../health/presentation/health_care_page.dart';
import '../data/attachment_store.dart';
import '../data/media_store.dart';
import '../data/record_templates.dart';
import '../data/timeline_repository.dart';
import '../domain/timeline_entry.dart';
import '../domain/exam_category.dart';

class TimelinePage extends ConsumerStatefulWidget {
  const TimelinePage({
    super.key,
    required this.petId,
    required this.petName,
    this.embedded = false,
    this.selectedDay,
    this.onScrollDown,
  });

  final String petId;
  final String petName;

  /// 嵌在别的页面里时（日历页下半部分）去掉自己的 Scaffold 外壳与搜索栏。
  final bool embedded;

  /// 由日历页传入的选中日期；非空时只展示该日的记录。
  final DateTime? selectedDay;

  /// 向下滚动时间轴时的回调（供日历页自动折叠月视图为周视图）。
  final VoidCallback? onScrollDown;

  @override
  ConsumerState<TimelinePage> createState() => _TimelinePageState();
}

class _TimelinePageState extends ConsumerState<TimelinePage> {
  /// 类型多选：空集 = 全部。多选让「疫苗 + 体重一起看」这种真实回看需求成立，
  /// 单选时代用户只能一类一类点过去，翻完一遍也拼不出一周发生了什么。
  final Set<String> _kinds = <String>{};

  /// 检查类型多选（A13）：空集 = 全部。与 [_kinds] 是两层，
  /// 「看检查类里的血常规」需要两层同时收窄，所以分开存。
  final Set<ExamCategory> _exams = <ExamCategory>{};
  final TextEditingController _query = TextEditingController();
  TimelineRangePreset _preset = TimelineRangePreset.all;
  DateTimeRange? _customRange;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: widget.embedded ? Colors.transparent : T.canvas,
      appBar: widget.embedded ? null : AppBar(
        title: const Text('健康时间轴'),
        actions: <Widget>[
          IconButton(
            tooltip: '疫苗与驱虫',
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => HealthCarePage(
                  petId: widget.petId,
                  petName: widget.petName,
                ),
              ),
            ),
            icon: const PetIcon(PetIconAssets.vaccine, size: 26),
          ),
          IconButton(
            tooltip: '新增记录',
            onPressed: () => _openAddEvent(context),
            icon: const PetIcon(PetIconAssets.uiAdd, size: 26),
          ),
        ],
      ),
      body: ref
          .watch(timelineProvider(widget.petId))
          .when(
            loading: () =>
                const SkeletonList(heights: <double>[36, 92, 92, 92]),
            error: (Object e, StackTrace s) => _ErrorBox(message: '$e'),
            data: (List<TimelineEntry> all) {
              if (all.isEmpty) {
                return _EmptyTimeline(onAdd: () => _openAddEvent(context));
              }
              final List<String> kinds = availableKinds(all);
              final List<ExamCategory> exams = availableExamCategories(all);
              final TimelineFilter filter = TimelineFilter(
                kinds: _kinds,
                exams: _exams,
                preset: _preset,
                customRange: _customRange,
                query: widget.embedded ? '' : _query.text,
              );
              List<TimelineEntry> shown = filter.apply(
                all,
                now: DateTime.now(),
              );
              final DateTime? dayFilter = widget.selectedDay;
              if (dayFilter != null) {
                shown = shown
                    .where(
                      (TimelineEntry e) =>
                          e.occurredAt.year == dayFilter.year &&
                          e.occurredAt.month == dayFilter.month &&
                          e.occurredAt.day == dayFilter.day,
                    )
                    .toList(growable: false);
              }
              final List<MonthGroup> groups = groupByMonth(shown);

              return Column(
                children: <Widget>[
                  _FilterHeader(
                    controller: _query,
                    kinds: kinds,
                    exams: exams,
                    filter: filter,
                    hideSearch: widget.embedded,
                    onQueryChanged: () => setState(() {}),
                    onToggleKind: (String k) => setState(() {
                      // 单选模式：点已选中项回到全部，点其他项切换为该项。
                      if (_kinds.contains(k)) {
                        _kinds.clear();
                      } else {
                        _kinds
                          ..clear()
                          ..add(k);
                      }
                    }),
                    onToggleExam: (ExamCategory c) => setState(() {
                      if (_exams.contains(c)) {
                        _exams.clear();
                      } else {
                        _exams
                          ..clear()
                          ..add(c);
                      }
                    }),
                    onPickRange: _pickRange,
                    onClearAll: () => setState(() {
                      _kinds.clear();
                      _exams.clear();
                      _preset = TimelineRangePreset.all;
                      _customRange = null;
                      _query.clear();
                    }),
                  ),
                  Expanded(
                    child: shown.isEmpty
                        ? _NoMatch(
                            onClear: () => setState(() {
                              _kinds.clear();
                              _exams.clear();
                              _preset = TimelineRangePreset.all;
                              _customRange = null;
                              _query.clear();
                            }),
                          )
                        : NotificationListener<ScrollUpdateNotification>(
                            onNotification: (ScrollUpdateNotification n) {
                              if (widget.onScrollDown != null &&
                                  n.metrics.axis == Axis.vertical &&
                                  n.metrics.pixels > 24 &&
                                  (n.scrollDelta ?? 0) > 2) {
                                widget.onScrollDown!();
                              }
                              return false;
                            },
                            child: ListView.builder(
                              padding: const EdgeInsets.fromLTRB(
                                T.pagePadding,
                                4,
                                T.pagePadding,
                                40,
                              ),
                              itemCount: groups.length,
                              // 1000 条实测 p99 41.76ms、超预算帧 6.9%，
                              // 抖动来自「滚动中现构建 + 整屏重绘」：
                              // ① cacheExtent 预建一屏外的一组，滚动时不再边滚边布局；
                              // ② 每组自带 RepaintBoundary，滚动只移动图层不重绘内容；
                              // ③ 关掉 keep-alive（条目本身无状态，留着只会多占内存）。
                              scrollCacheExtent:
                                  const ScrollCacheExtent.pixels(600),
                              addAutomaticKeepAlives: false,
                              addRepaintBoundaries: false,
                              itemBuilder: (BuildContext context, int i) =>
                                  RepaintBoundary(
                                    child: _GroupBlock(
                                      group: groups[i],
                                      petId: widget.petId,
                                    ),
                                  ),
                            ),
                          ),
                  ),
                ],
              );
            },
          ),
    );
  }

  /// 选时间范围。固定档位常用，放底部弹层；自定义才拉起日期区间选择器。
  Future<void> _pickRange() async {
    final TimelineRangePreset? picked =
        await showModalBottomSheet<TimelineRangePreset>(
          context: context,
          useSafeArea: true,
          builder: (BuildContext c) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                for (final TimelineRangePreset p in TimelineRangePreset.values)
                  ListTile(
                    title: Text(p.label),
                    trailing: p == _preset
                        ? const Icon(Icons.check, color: T.brandInk)
                        : null,
                    onTap: () => Navigator.of(c).pop(p),
                  ),
              ],
            ),
          ),
        );
    if (picked == null || !mounted) return;
    if (picked == TimelineRangePreset.custom) {
      final DateTimeRange? r = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2000),
        lastDate: DateTime.now(),
        initialDateRange: _customRange,
        helpText: '选择范围',
        saveText: '确定',
      );
      if (r == null || !mounted) return;
      setState(() {
        _preset = TimelineRangePreset.custom;
        _customRange = r;
      });
      return;
    }
    setState(() {
      _preset = picked;
      _customRange = null;
    });
  }

  Future<void> _openAddEvent(BuildContext context) async {
    final bool? saved = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      // 未填内容点上方遮罩可直接关闭；已填内容由内部 PopScope 弹放弃确认。
      isDismissible: true,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (_) => AddEventSheet(petId: widget.petId),
    );
    if (saved ?? false) {
      // 流会自动刷新，这里不用手动 invalidate。
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已记录')));
      }
    }
  }
}

/// 筛选区：搜索 + 范围 + 类型多选。
///
/// 三块都常驻，不折进「筛选」按钮：时间轴是回看场景，用户进来第一件事
/// 通常就是缩小范围，多一次点开等于多一道门。顺序按「先想找什么」排 ——
/// 关键词 → 时间窗 → 类型。
class _FilterHeader extends StatelessWidget {
  const _FilterHeader({
    required this.controller,
    required this.kinds,
    required this.exams,
    required this.filter,
    required this.onQueryChanged,
    required this.onToggleKind,
    required this.onToggleExam,
    required this.onPickRange,
    required this.onClearAll,
    this.hideSearch = false,
  });

  final TextEditingController controller;
  final List<String> kinds;

  /// 库里真有单子的检查类型（A13）。空的话整个分类行都不出现 ——
  /// 只养猫没做过超声的，不该在筛选栏上看到一个点不出结果的「B超」。
  final List<ExamCategory> exams;
  final TimelineFilter filter;
  final VoidCallback onQueryChanged;
  final ValueChanged<String> onToggleKind;
  final ValueChanged<ExamCategory> onToggleExam;
  final VoidCallback onPickRange;
  final VoidCallback onClearAll;

  /// 日历页嵌入模式下隐藏搜索栏，保持简洁且避免弹出多余警告横幅。
  final bool hideSearch;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (!hideSearch)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              T.pagePadding,
              4,
              T.pagePadding,
              0,
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    key: const Key('timeline-filter-search'),
                    controller: controller,
                    onChanged: (_) => onQueryChanged(),
                    textInputAction: TextInputAction.search,
                    style: const TextStyle(fontSize: T.bodyS, color: T.ink),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: '搜索记录、医院',
                      hintStyle: const TextStyle(
                        fontSize: T.bodyS,
                        color: T.ink3Text,
                      ),
                      prefixIcon: const Icon(
                        Icons.search,
                        size: 20,
                        color: T.ink3Text,
                      ),
                      suffixIcon: filter.hasKeyword
                          ? IconButton(
                              tooltip: '清除搜索',
                              icon: const Icon(
                                Icons.close,
                                size: 18,
                                color: T.ink2,
                              ),
                              onPressed: () {
                                controller.clear();
                                onQueryChanged();
                              },
                            )
                          : null,
                      filled: true,
                      fillColor: T.surface,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(T.rPill),
                        borderSide: BorderSide(color: T.hairline),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(T.rPill),
                        borderSide: BorderSide(color: T.hairline),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(T.rPill),
                        borderSide: const BorderSide(color: T.brand),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _chip(
                  label: filter.preset.label,
                  on: filter.hasTimeFilter,
                  icon: Icons.date_range,
                  onTap: onPickRange,
                  tooltip: '选择时间范围',
                ),
              ],
            ),
          ),
        // 「清除筛选」只在非嵌入（完整时间轴页）且存在筛选条件时展示；
        // 日历页单选模式下直接点「全部」即可复位，不再多占一行。
        if (!hideSearch && !filter.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              T.pagePadding,
              6,
              T.pagePadding,
              0,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: _clearPill(),
            ),
          ),
        SizedBox(
          height: 56,
          // 纯横滑行：清除入口已移到上一行，这里保持全宽，
          // 类型 pill 的落点与「没有清除入口时」完全一致。
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: T.pagePadding),
            children: <Widget>[
              _pill(
                label: '全部',
                on: filter.kinds.isEmpty,
                onTap: () => onClearAll(),
              ),
              for (final String k in kinds)
                _pill(
                  label: timelineKindStyles[k]?.label ?? k,
                  on: filter.kinds.contains(k),
                  onTap: () => onToggleKind(k),
                ),
            ],
          ),
        ),
        // A13 检查类型：只有库里真有检查单时才出现，所以这一行是条件渲染。
        // 不带「全部」pill —— 一个都不选就是全部，多一个 pill 反而让人以为
        // 不点就看不见东西（类型行有「全部」是因为它默认就该有个明确起点）。
        if (exams.isNotEmpty)
          SizedBox(
            height: 52,
            child: ListView(
              key: const Key('timeline-exam-filter'),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(T.pagePadding, 0, T.pagePadding, 4),
              children: <Widget>[
                for (final ExamCategory c in exams)
                  _pill(
                    key: Key('exam-pill-${c.storage}'),
                    label: c.label,
                    on: filter.exams.contains(c),
                    onTap: () => onToggleExam(c),
                    icon: c.icon,
                  ),
              ],
            ),
          ),
      ],
    );
  }

  /// 「清除筛选」：一键清空类型、时间范围与关键词。
  Widget _clearPill() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onClearAll,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
        // 44 → 48：独占一行后它自己就是命中区，Material 的最小触摸目标
        // 是 48dp，独立验收实测外框 114px = 43.4dp 不达标（本轮唯一残余偏差）。
        constraints: const BoxConstraints(minHeight: 48),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(T.rPill),
          border: Border.all(color: T.hairline),
        ),
        child: const Row(
          children: <Widget>[
            Icon(Icons.filter_alt_off, size: 16, color: T.ink2),
            SizedBox(width: 4),
            Text(
              '清除筛选',
              style: TextStyle(fontSize: T.bodyS, color: T.ink2),
            ),
          ],
        ),
      ),
    );
  }

  /// 类型 pill：单选。选中集合为空就是「全部」。
  Widget _pill({
    Key? key,
    required String label,
    required bool on,
    required VoidCallback onTap,
    IconData? icon,
  }) {
    // 外层留白在 InkWell 之外，并由圆角 Material 裁切水波纹，
    // 彻底避免点击胶囊时闪现矩形阴影框；同时保持 48dp 最小点击高度。
    return Padding(
      padding: const EdgeInsets.only(right: 8, top: 4, bottom: 4),
      child: Material(
        color: on ? T.brandSoft : T.surface,
        shape: StadiumBorder(
          side: BorderSide(color: on ? T.brand : T.hairline),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: key,
          onTap: onTap,
          splashColor: T.brandSoft,
          highlightColor: T.oatSubtle,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.center,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (icon != null) ...<Widget>[
                  Icon(icon, size: 15, color: on ? T.brandInk : T.ink2),
                  const SizedBox(width: 4),
                ],
                Text(
                  label,
                  style: TextStyle(
                    fontSize: T.bodyS,
                    color: on ? T.brandInk : T.ink2,
                    fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _chip({
    required String label,
    required bool on,
    required IconData icon,
    required VoidCallback onTap,
    required String tooltip,
  }) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: on ? T.brandSoft : T.surface,
            borderRadius: BorderRadius.circular(T.rPill),
            border: Border.all(color: on ? T.brand : T.hairline),
          ),
          child: Row(
            children: <Widget>[
              Icon(icon, size: 16, color: on ? T.brandInk : T.ink2),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: T.bodyS,
                  color: on ? T.brandInk : T.ink2,
                  fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 有记录、但筛完一条不剩。和「本来就空」是两件事，文案必须分开。
class _NoMatch extends StatelessWidget {
  const _NoMatch({required this.onClear});

  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.search_off, size: 40, color: T.ink3Text),
            const SizedBox(height: 12),
            const Text(
              '没有符合条件的记录',
              style: TextStyle(fontSize: T.body, color: T.ink2),
            ),
            const SizedBox(height: 4),
            const Text(
              '换个关键词，或者放宽时间范围。',
              style: TextStyle(fontSize: T.bodyS, color: T.ink3Text),
            ),
            const SizedBox(height: 16),
            TextButton(onPressed: onClear, child: const Text('清除筛选')),
          ],
        ),
      ),
    );
  }
}

class _GroupBlock extends ConsumerWidget {
  const _GroupBlock({required this.group, required this.petId});

  final MonthGroup group;

  /// 长按菜单里「改这条记录」要带着它打开表单，否则编辑后保存不知道该
  /// 挂到哪只宠物上（之前这里传的是空串）。
  final String petId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 8),
          child: Text(
            group.label,
            style: const TextStyle(
              fontSize: T.caption + 1,
              color: T.ink3Text,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.4,
            ),
          ),
        ),
        for (int i = 0; i < group.entries.length; i++)
          // 长按出菜单：体重可改可删，其余先只给删（不做假的可编辑）。
          // 单击进附件：有附件才可点，没附件点了没反应的按钮等于骗人。
          GestureDetector(
            key: Key('timeline-row-${group.entries[i].id}'),
            behavior: HitTestBehavior.opaque,
            onLongPress: () => _showEntryActions(
              context,
              ref,
              group.entries[i],
              petId,
            ),
            onTap: group.entries[i].attachmentPaths.isEmpty
                ? null
                : () => _openViewer(context, group.entries[i]),
            child: _TimelineRow(
              entry: group.entries[i],
              isLast: i == group.entries.length - 1,
            ),
          ),
      ],
    );
  }
}

class _TimelineRow extends StatelessWidget {
  const _TimelineRow({required this.entry, required this.isLast});

  final TimelineEntry entry;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final Color dot = toneColor(entry.style.tone);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // 轴：点 + 竖线
          SizedBox(
            width: 22,
            child: Column(
              children: <Widget>[
                const SizedBox(height: 18),
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: T.surface,
                    shape: BoxShape.circle,
                    border: Border.all(color: dot, width: 2),
                  ),
                ),
                if (!isLast)
                  Expanded(child: Container(width: 1, color: T.hairline)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: T.surface,
                  borderRadius: BorderRadius.circular(T.rCard),
                  border: Border.all(color: T.hairline),
                  boxShadow: T.elev1,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Text(
                          _dateTimeLabel(entry.occurredAt),
                          style: const TextStyle(
                            fontSize: T.caption,
                            color: T.ink3Text,
                            fontFeatures: T.tabular,
                          ),
                        ),
                        const SizedBox(width: 8),
                        _chip(entry.kindLabel, dot),
                        const Spacer(),
                        if (entry.hasCost)
                          Text(
                            entry.costText,
                            style: const TextStyle(
                              fontSize: T.bodyS,
                              color: T.ink2,
                              fontFeatures: T.tabular,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      entry.title,
                      style: const TextStyle(
                        fontSize: T.body,
                        fontWeight: FontWeight.w500,
                        color: T.ink,
                      ),
                    ),
                    if (entry.subtitle.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 3),
                      Text(
                        entry.subtitle,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: T.bodyS,
                          height: 1.45,
                          color: T.ink2,
                        ),
                      ),
                    ],
                    if (entry.attachmentPaths.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 8),
                      _EntryThumbs(
                        paths: entry.attachmentPaths,
                        categories: entry.attachmentCategories,
                        onTap: (String fileName) => _openViewer(
                          context,
                          entry,
                          focus: fileName,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _chip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        // 用同色 12% 透明度做底：8 种类型都能自动得到协调的浅色
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(T.rPill),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: T.caption,
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  String _dateTimeLabel(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }
}

class _EmptyTimeline extends StatelessWidget {
  const _EmptyTimeline({this.onAdd});

  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    // 空态要能在很矮的容器里活下来：日历页把它嵌在日历下面，
    // 只剩不到 300dp 高，原来那套 Center 会溢出一截（真机 60px）。
    // 这里改成可滚动 + 至少撑满高度，居中效果不变。
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: c.maxHeight),
            child: Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text('📋', style: TextStyle(fontSize: 40)),
            const SizedBox(height: 12),
            const Text(
              '还没有健康记录',
              style: TextStyle(
                fontSize: T.h3,
                fontWeight: FontWeight.w600,
                color: T.ink,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              '就诊、疫苗、驱虫、体重都能记在这里。\n越早开始记，换医院时越省事。',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: T.bodyS, height: 1.6, color: T.ink2),
            ),
            if (onAdd != null) ...<Widget>[
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: onAdd,
                  child: const Text('记一条记录'),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
          ),
        );
      },
    );
  }
}

class _ErrorBox extends StatelessWidget {
  const _ErrorBox({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          '时间轴读取失败\n$message',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: T.bodyS, color: T.danger),
        ),
      ),
    );
  }
}

/// 新增健康事件。只收「一句话 + 类型 + 时间」，剩下的留到详情页再补 ——
/// 全字段表单是记录流失的主要原因。
///
/// 公开（不是 `_AddEventSheet`）：今日页「全部记录」点健康项要直接落到这张
/// 表单，不该先跳日历再让人自己找加号（REPORT 2026-12-04 S3#6）。
class AddEventSheet extends ConsumerStatefulWidget {
  const AddEventSheet({
    required this.petId,
    this.existing,
    this.initialType,
    super.key,
  });

  final String petId;

  /// 非空时是"改这条记录"：类型/标题/医院/日期回填，保存走 update 而不是 insert。
  final TimelineEntry? existing;

  /// 新增时的预选类型（visit/exam/surgery/illness/allergy/other）。
  /// 从「全部记录」点「手术」进来，就不该默认停在「就诊」。
  final String? initialType;

  @override
  ConsumerState<AddEventSheet> createState() => AddEventSheetState();
}

class AddEventSheetState extends ConsumerState<AddEventSheet> {
  static const Map<String, String> _types = <String, String>{
    'visit': '就诊',
    'exam': '检查',
    'surgery': '手术',
    'illness': '疾病',
    'allergy': '过敏',
    'other': '其他',
  };

  String _type = 'visit';
  final TextEditingController _title = TextEditingController();
  final TextEditingController _hospital = TextEditingController();
  final TextEditingController _doctor = TextEditingController();
  final TextEditingController _cost = TextEditingController();
  DateTime _when = DateTime.now();

  /// 本轮已选好的附件（MediaStore 里的相对文件名）。
  /// 新记录时列表为空；编辑既有记录时由 initState 从 entries 带进来。
  final List<String> _files = <String>[];
  bool _uploading = false;

  /// 本次导入的 PDF 元数据（文件名 → 字节数/mime），保存时写进 attachments。
  final Map<String, ImportedAttachment> _pdfMeta =
      <String, ImportedAttachment>{};

  /// 文件名 → 检查类型（A13）。编辑既有记录时从条目带进来，新导入的按文件名猜。
  /// 保存时写进 attachments.caption，时间轴按它筛。
  final Map<String, ExamCategory> _categories = <String, ExamCategory>{};

  /// 常用模板（最多 3 条，存在 ui_prefs 里）。
  List<RecordTemplate> _templates = const <RecordTemplate>[];

  /// 同一类型的上一条记录：给「照上一条填」用。
  TimelineEntry? _previous;

  /// 存模板/删模板过程中防止重复点。
  bool _saving = false;

  /// 进面板那一刻的字段快照（A6/A7 脏判定）。
  ///
  /// 为什么要快照而不是 `onChanged` 打个 bool：用户把标题改了又改回去，
  /// 按标记语义是「改过」，按用户语义是「没改」—— 后者才该直接退出。
  /// 快照在 initState 里定，编辑模式下是回填值本身。
  late final String _snapTitle;
  late final String _snapHospital;
  late final String _snapDoctor;
  late final String _snapCost;
  late final String _snapType;
  late final DateTime _snapWhen;
  late final List<String> _snapFiles;
  late final Map<String, ExamCategory> _snapCategories;

  bool get _dirty {
    if (_title.text != _snapTitle ||
        _hospital.text != _snapHospital ||
        _doctor.text != _snapDoctor ||
        _cost.text != _snapCost ||
        _type != _snapType ||
        _when != _snapWhen) {
      return true;
    }
    if (_files.length != _snapFiles.length) return true;
    for (int i = 0; i < _files.length; i++) {
      if (_files[i] != _snapFiles[i]) return true;
    }
    if (_categories.length != _snapCategories.length) return true;
    for (final MapEntry<String, ExamCategory> e in _categories.entries) {
      if (_snapCategories[e.key] != e.value) return true;
    }
    return false;
  }

  /// 关闭请求的唯一入口：没改直接退，改了先问一句。
  Future<void> _requestClose() async {
    if (!_dirty) {
      Navigator.of(context).pop();
      return;
    }
    final bool discard = await confirmDiscard(context);
    if (discard && mounted) Navigator.of(context).pop(false);
  }

  @override
  void initState() {
    super.initState();
    final TimelineEntry? e = widget.existing;
    if (e != null) {
      _type = e.kind;
      _title.text = e.title;
      _hospital.text = e.hospital ?? '';
      _doctor.text = e.doctor ?? '';
      final int? cents = e.costCents;
      _cost.text = cents == null
          ? ''
          : (cents % 100 == 0
                ? (cents ~/ 100).toString()
                : (cents / 100).toStringAsFixed(2));
      _when = e.occurredAt;
      _files.addAll(e.attachmentPaths);
      _categories.addAll(e.attachmentCategories);
    } else {
      final String? preset = widget.initialType;
      if (preset != null && _types.containsKey(preset)) _type = preset;
      _loadQuickFill();
    }
    // 快照必须在回填之后取：编辑模式的基线就是「打开时的值」。
    _snapTitle = _title.text;
    _snapHospital = _hospital.text;
    _snapDoctor = _doctor.text;
    _snapCost = _cost.text;
    _snapType = _type;
    _snapWhen = _when;
    _snapFiles = List<String>.of(_files);
    _snapCategories = Map<String, ExamCategory>.of(_categories);
  }

  /// 读模板 + 找同类型的上一条。两件事都不阻塞界面：
  /// 读失败就当没有快捷填充，新增记录本身不受影响。
  Future<void> _loadQuickFill() async {
    final AppDatabase db = ref.read(dbProvider);
    List<RecordTemplate> templates = const <RecordTemplate>[];
    TimelineEntry? previous;
    try {
      templates = await RecordTemplateStore(db).load();
    } catch (_) {
      templates = const <RecordTemplate>[];
    }
    try {
      final List<TimelineEntry> all = await ref
          .read(timelineRepositoryProvider)
          .loadAll(widget.petId);
      for (final TimelineEntry entry in all) {
        if (entry.kind == _type) {
          previous = entry;
          break;
        }
      }
    } catch (_) {
      previous = null;
    }
    if (!mounted) return;
    setState(() {
      _templates = templates;
      _previous = previous;
    });
  }

  /// 把上一条/模板的字段抄进表单。时间不动 —— 抄的是内容，不是那一天。
  void _applyFields({
    required String kind,
    required String title,
    String? hospital,
    String? doctor,
    int? costCents,
  }) {
    setState(() {
      _type = kind;
      _title.text = title;
      _hospital.text = hospital ?? '';
      _doctor.text = doctor ?? '';
      _cost.text = costCents == null
          ? ''
          : (costCents % 100 == 0
                ? (costCents ~/ 100).toString()
                : (costCents / 100).toStringAsFixed(2));
    });
  }

  void _applyPrevious() {
    final TimelineEntry? p = _previous;
    if (p == null) return;
    _applyFields(
      kind: p.kind,
      title: p.title,
      hospital: p.hospital,
      doctor: p.doctor,
      costCents: p.costCents,
    );
  }

  void _applyTemplate(RecordTemplate t) {
    _applyFields(
      kind: t.kind,
      title: t.title,
      hospital: t.hospital,
      doctor: t.doctor,
      costCents: t.costCents,
    );
  }

  Future<void> _saveAsTemplate() async {
    final String title = _title.text.trim();
    if (title.isEmpty || _saving) return;
    setState(() => _saving = true);
    try {
      final List<RecordTemplate> next = await RecordTemplateStore(
        ref.read(dbProvider),
      ).save(
        RecordTemplate(
          kind: _type,
          title: title,
          hospital: _hospital.text.trim().isEmpty
              ? null
              : _hospital.text.trim(),
          doctor: _doctor.text.trim().isEmpty ? null : _doctor.text.trim(),
          costCents: _centsOf(_cost.text),
        ),
      );
      if (!mounted) return;
      setState(() => _templates = next);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _removeTemplate(int index) async {
    try {
      final List<RecordTemplate> next = await RecordTemplateStore(
        ref.read(dbProvider),
      ).removeAt(index);
      if (!mounted) return;
      setState(() => _templates = next);
    } catch (_) {
      // 删失败就保持原样，不值得为一条模板弹错误。
    }
  }

  static int? _centsOf(String raw) {
    final String text = raw.trim();
    if (text.isEmpty) return null;
    final double? yuan = double.tryParse(text);
    if (yuan == null || !yuan.isFinite) return null;
    return (yuan * 100).round();
  }

  /// 快捷填充那一行：上一条 + 已存模板 + 存为模板。
  Widget _quickFillRow() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        if (_previous != null)
          _quickChip(
            '照上一条填',
            Icons.content_copy_outlined,
            _applyPrevious,
            key: const Key('quick-fill-previous'),
          ),
        for (int i = 0; i < _templates.length; i++)
          _quickChip(
            _templates[i].label,
            Icons.bookmark_border,
            () => _applyTemplate(_templates[i]),
            key: Key('quick-fill-template-$i'),
            onRemove: () => _removeTemplate(i),
          ),
        if (_title.text.trim().isNotEmpty && _templateSlotFree)
          _quickChip(
            _saving ? '保存中…' : '存为模板',
            Icons.bookmark_add_outlined,
            _saveAsTemplate,
            key: const Key('quick-fill-save'),
          ),
      ],
    );
  }

  /// 还能不能再存一条：已存 3 条但当前输入与某条不同时也不让存，
  /// 避免用户点了没反应（丢的是最旧那条，界面上的位置会跳）。
  bool get _templateSlotFree {
    if (_templates.length < RecordTemplateStore.maxCount) return true;
    final String sig = RecordTemplate(
      kind: _type,
      title: _title.text.trim(),
      hospital: _hospital.text.trim(),
    ).signature;
    return _templates.any((RecordTemplate t) => t.signature == sig);
  }

  Widget _quickChip(
    String label,
    IconData icon,
    VoidCallback onTap, {
    Key? key,
    VoidCallback? onRemove,
  }) {
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        // 命中区按 Material 最小 48 高度撑：视觉 34，上下各补 7。
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        child: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: T.surfaceAlt,
            borderRadius: BorderRadius.circular(T.rPill),
            border: Border.all(color: T.hairline),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 14, color: T.ink2),
              const SizedBox(width: 5),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 150),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: T.bodyS, color: T.ink2),
                ),
              ),
              if (onRemove != null) ...<Widget>[
                const SizedBox(width: 2),
                GestureDetector(
                  onTap: onRemove,
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(Icons.close, size: 12, color: T.ink3Text),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _title.dispose();
    _hospital.dispose();
    _doctor.dispose();
    _cost.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<Object?>(
      // 弹层已经关掉了点遮罩与下滑（isDismissible/enableDrag = false），
      // 剩下的退出路径就是系统返回键 —— 在这里统一改成「问一句再走」。
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) return;
        _requestClose();
      },
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          decoration: const BoxDecoration(
            color: T.canvas,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SingleChildScrollView(
            // 快捷填充那一行加进来后，矮屏上固定高度的弹层会溢出，
            // 这里让它可滚动，而不是把内容删掉换布局。
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: T.hairline,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        widget.existing != null
                            ? '改这条记录'
                            : (widget.initialType != null
                                ? '记${_types[_type] ?? '记录'}'
                                : '新增记录'),
                        style: TextStyle(
                          fontSize: T.h3,
                          fontWeight: FontWeight.w600,
                          color: T.ink,
                        ),
                      ),
                    ),
                    // 显式关闭入口：和系统返回键走同一套脏判定。
                    TextButton(
                      key: const ValueKey('timeline-add-event-cancel'),
                      onPressed: _requestClose,
                      child: const Text('取消'),
                    ),
                  ],
                ),
                if (widget.existing != null || widget.initialType == null) ...<Widget>[
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      for (final MapEntry<String, String> e in _types.entries)
                        _chip(e.key, e.value),
                    ],
                  ),
                ],
            // 快捷填充（PRD §4 P1-4）：只在新记录时出现 —— 改老记录时
            // 用户要的是改这一条，拿模板覆盖上去只会添乱。
            if (widget.existing == null &&
                (_previous != null ||
                _templates.isNotEmpty ||
                _title.text.trim().isNotEmpty))
              ...<Widget>[
                const SizedBox(height: 10),
                _quickFillRow(),
              ],
            const SizedBox(height: 14),
            TextField(
              key: const Key('record-field-title'),
              controller: _title,
              style: const TextStyle(fontSize: T.body, color: T.ink),
              decoration: _dec('发生了什么（如「咳嗽加重 · 复诊」）'),
              // 标题决定「存为模板」出不出：空的存了也没意义。
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('record-field-hospital'),
              controller: _hospital,
              style: const TextStyle(fontSize: T.body, color: T.ink),
              decoration: _dec('医院（可不填）'),
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    key: const Key('record-field-doctor'),
                    controller: _doctor,
                    style: const TextStyle(fontSize: T.body, color: T.ink),
                    decoration: _dec('医生（可不填）'),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 132,
                  child: TextField(
                    key: const Key('record-field-cost'),
                    controller: _cost,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    style: const TextStyle(fontSize: T.body, color: T.ink),
                    decoration: _dec('花费'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _AttachmentPicker(
              files: _files,
              busy: _uploading,
              onAdd: _pickFiles,
              onAddPdf: _pickPdf,
              categories: <String, ExamCategory>{
                for (final String f in _files)
                  f: _categories[f] ?? ExamCategory.fromFileName(f),
              },
              onPickCategory: (String f, ExamCategory c) =>
                  setState(() => _categories[f] = c),
              onRemove: (String f) => setState(() {
                _files.remove(f);
                _pdfMeta.remove(f);
                _categories.remove(f);
              }),
            ),
            const SizedBox(height: 14),
            RecordTimeField(
              value: _when,
              isNow: widget.existing == null && _when == _snapWhen,
              onChanged: (DateTime dt, bool asNow) => setState(() {
                _when = asNow ? _snapWhen : dt;
              }),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const ValueKey('timeline-add-event-save'),
                onPressed: _save,
                child: const Text('保存'),
              ),
            ),
          ],
        ),
          ),
        ),
      ),
    );
  }

  /// 选图。整体 try/catch：相机被占用、权限被拒都不该让表单崩掉。
  Future<void> _pickFiles() async {
    final MediaStore store = MediaStore();
    try {
      final String? name = await showModalBottomSheet<String>(
        context: context,
        useSafeArea: true,
        backgroundColor: T.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(T.rCard)),
        ),
        builder: (BuildContext ctx) {
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const SizedBox(height: 10),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: T.hairline,
                    borderRadius: BorderRadius.circular(T.rPill),
                  ),
                ),
                const SizedBox(height: 12),
                ListTile(
                  leading: const PetIcon(PetIconAssets.uiAddPencil, size: 26),
                  title: const Text(
                    '从相册选',
                    style: TextStyle(fontSize: T.body),
                  ),
                  onTap: () => Navigator.of(ctx).pop('gallery'),
                ),
                ListTile(
                  leading: const Icon(Icons.photo_camera_outlined, size: 20),
                  title: const Text(
                    '拍一张',
                    style: TextStyle(fontSize: T.body),
                  ),
                  onTap: () => Navigator.of(ctx).pop('camera'),
                ),
                const SizedBox(height: 8),
              ],
            ),
          );
        },
      );
      if (name == null) return;

      setState(() => _uploading = true);
      final String owner = widget.existing?.sourceId ?? 'draft';
      final String? saved = name == 'camera'
          ? await store.pickFromCamera(owner)
          : await store.pickFromGallery(owner);
      if (!mounted) return;
      setState(() {
        _uploading = false;
        if (saved != null) _files.add(saved);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _uploading = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('没能加上这张图，再试一次')));
    }
  }

  /// 导入一份 PDF（化验单、出院小结、外院报告）。
  ///
  /// 走系统文件选择器 + 私有目录拷贝：库里只留文件名，原件不落明文临时目录。
  /// 打开时交给系统查看器（见 AttachmentStore.open）。
  ///
  /// 失败原因是分开的（[ImportFailure]）：用户取消不该弹提示，
  /// 而「太大」「不是 PDF」「读不到」要各说各的，用户才知道下一步做什么。
  Future<void> _pickPdf() async {
    if (_uploading) return;
    setState(() => _uploading = true);
    // 20MB 的扫描件从 SAF 读出来要几秒。这段时间里界面上只转一个圈，
    // 用户会以为是卡住了，所以先把「在做什么」说出来。
    _showProgress('正在导入 PDF…');
    try {
      final String owner = widget.existing?.sourceId ?? 'draft';
      final AttachmentStore store = AttachmentStore();
      // 本次记录里已经挂上的报告，算一遍内容指纹再导：
      // 同一份化验单导两次，文件名不同（带 epoch），只有内容能认出是同一份。
      final Set<String> known = await store.hashesOf(
        _files.where(
          (String f) => AttachmentStore.kindOf(f) != AttachmentKind.image,
        ),
      );
      // 选择器允许多选：一次挑完五张化验单，总比点五次「导入 PDF」强。
      final BatchImportResult res = await store.importDocuments(
        owner,
        knownHashes: known,
      );
      if (!mounted) return;
      setState(() {
        _uploading = false;
        for (final ImportedAttachment picked in res.imported) {
          _files.add(picked.fileName);
          _pdfMeta[picked.fileName] = picked;
        }
      });
      if (res.isCancelled) {
        // 用户自己放弃的，不该留一条「正在导入」挂在那儿，也不该报错。
        _clearToast();
        return;
      }
      final String failed = res.failureSummary;
      if (res.successCount > 0) {
        final String head = res.successCount == 1
            ? '已导入 ${res.imported.first.originalName ?? 'PDF'}'
            : '已导入 ${res.successCount} 份报告';
        _toast(failed.isEmpty ? head : '$head，另有 $failed');
      } else if (failed.isEmpty) {
        _clearToast();
      } else {
        // 一份都没进来时用单份的完整文案（带上限 MB 数这种具体信息），
        // 汇总里的短标签只在「部分成功」时才够用。
        final ImportFailure? firstFail = res.failures.isEmpty
            ? null
            : res.failures.first;
        _toast(firstFail?.message ?? '这次没有导入成功', error: true);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _uploading = false);
      _toast(ImportFailure.unreadable.message, error: true);
    }
  }

  /// 进行中的提示。没有进度可报（SAF 不给回调），所以只说在做什么，
  /// 时长给足一分钟，让后面的结果提示把它顶掉而不是自己先消失。
  void _showProgress(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(text), duration: const Duration(minutes: 1)),
      );
  }

  void _clearToast() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
  }

  /// 底部一句话反馈。成败共用一条通道，样式不同。
  void _toast(String text, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          duration: const Duration(seconds: 2),
          backgroundColor: error ? const Color(0xFFB3261E) : null,
        ),
      );
  }

  InputDecoration _dec(String hint) => InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(fontSize: T.bodyS, color: T.ink3Text),
  );

  Widget _chip(String key, String label) {
    final bool on = _type == key;
    return GestureDetector(
      onTap: () => setState(() => _type = key),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: on ? T.brandSoft : T.surface,
          borderRadius: BorderRadius.circular(T.rPill),
          border: Border.all(color: on ? T.brand : T.hairline),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: T.bodyS,
            color: on ? T.brandInk : T.ink2,
            fontWeight: on ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }

  Future<void> _save() async {
    final String title = _title.text.trim();
    if (title.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('先写一句发生了什么')));
      return;
    }
    final AppDatabase db = ref.read(dbProvider);
    final int now = DateTime.now().millisecondsSinceEpoch;
    final String? hospital = _hospital.text.trim().isEmpty
        ? null
        : _hospital.text.trim();
    final String? doctor = _doctor.text.trim().isEmpty
        ? null
        : _doctor.text.trim();
    // 费用按「元」输入，存成分。输错（比如写了中文）就当没填，
    // 不要因为一个数字把整条记录拦住。
    final double? yuan = double.tryParse(_cost.text.trim());
    final int? costCents = (yuan == null || yuan < 0)
        ? null
        : (yuan * 100).round();

    final TimelineEntry? editing = widget.existing;
    if (editing != null && editing.sourceId != null) {
      await ref
          .read(timelineRepositoryProvider)
          .updateEvent(
            eventId: editing.sourceId!,
            type: _type,
            title: title,
            occurredAt: _when,
            hospital: hospital,
            doctor: doctor,
            costCents: costCents,
            detail: editing.detail,
          );
      // 编辑模式下也可能新加了几张图：只挂这次新选的，原本就在的不重复写。
      final Set<String> before = editing.attachmentPaths.toSet();
      final Set<String> after = _files.toSet();
      final TimelineRepository editRepo = ref.read(timelineRepositoryProvider);
      for (final String f in _files) {
        final ImportedAttachment? meta = _pdfMeta[f];
        final ExamCategory? category = _categories[f];
        if (before.contains(f)) {
          // 已在库里的附件：只有用户改过检查类型才回写，别白写一遍。
          if (category != null && editing.attachmentCategories[f] != category) {
            await editRepo.setAttachmentCategory(
              eventId: editing.sourceId!,
              fileName: f,
              category: category,
            );
          }
          continue;
        }
        await editRepo.addAttachment(
          petId: widget.petId,
          eventId: editing.sourceId!,
          fileName: f,
          byteSize: meta?.byteSize,
          kind: meta?.kind.storage ?? AttachmentStore.kindOf(f).storage,
          mimeType: meta?.mimeType,
          category: category,
        );
      }
      // PC-021：用户点掉的图之前只从内存列表删，库里那行还活着，
      // 退出再进来照片又回来了。差集落库（软删），文件本体留着给备份用。
      final Set<String> removed = before.difference(after);
      if (removed.isNotEmpty) {
        await ref
            .read(timelineRepositoryProvider)
            .removeAttachmentsByFile(
              eventId: editing.sourceId!,
              fileNames: removed,
            );
      }
      if (mounted) Navigator.of(context).pop(true);
      return;
    }

    final String eventId = 'ev-$now-${title.hashCode}';
    await db
        .into(db.healthEvents)
        .insert(
          HealthEventsCompanion.insert(
            id: eventId,
            petId: widget.petId,
            type: _type,
            title: title,
            occurredAt: _when.millisecondsSinceEpoch,
            hospital: Value(hospital),
            doctor: Value(doctor),
            costCents: Value(costCents),
            createdAt: now,
            updatedAt: now,
          ),
        );

    // 健康事件是「记录」的一大类，落库后记一条 record_saved。
    // 只记类别，不记标题 / 医院 / 医生 / 费用这些内容值。
    await AnalyticsRepository(
      db,
    ).log(AnalyticsEvent.recordSaved, dimension: RecordCategory.healthEvent.wireName);

    // 附件在事件写成功之后再挂，避免出现「事件没建成、图却占了空间」
    final TimelineRepository repo = ref.read(timelineRepositoryProvider);
    for (final String f in _files) {
      final ImportedAttachment? meta = _pdfMeta[f];
      await repo.addAttachment(
        petId: widget.petId,
        eventId: eventId,
        fileName: f,
        byteSize: meta?.byteSize,
        kind: meta?.kind.storage ?? AttachmentStore.kindOf(f).storage,
        mimeType: meta?.mimeType,
        category: _categories[f],
      );
    }
    if (mounted) Navigator.of(context).pop(true);
  }
}

// ── 时间轴条目的长按操作（BUG-006 / BUG-007） ─────────────────────────────
//
// 原则：
//   1. 删除是软删（写 deleted_at），先从列表消失，备份里还能找回来；
//   2. 只有体重支持就地改——改克数不需要重填整张单子；
//   3. 其余类型不给「编辑」入口，避免做一个点进去发现改不了的假按钮。

Future<void> _showEntryActions(
  BuildContext context,
  WidgetRef ref,
  TimelineEntry entry,
  String petId,
) async {
  final String? action = await showModalBottomSheet<String>(
    context: context,
    useSafeArea: true,
    backgroundColor: T.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (BuildContext c) {
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    entry.title,
                    style: TextStyle(
                      fontSize: T.body,
                      fontWeight: FontWeight.w600,
                      color: T.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${entry.kindLabel} · ${_entryDateTime(entry.occurredAt)}',
                    style: TextStyle(fontSize: T.caption, color: T.ink3Text),
                  ),
                ],
              ),
            ),
            if (entry.sourceTable == 'health_events')
              ListTile(
                leading: const PetIcon(PetIconAssets.uiEdit, size: 26),
                title: const Text('改这条记录'),
                subtitle: const Text('标题、类型、日期、医院都能改'),
                onTap: () => Navigator.pop(c, 'edit_event'),
              )
            else if (entry.isEditable)
              ListTile(
                leading: const PetIcon(PetIconAssets.uiEdit, size: 26),
                title: const Text('改体重'),
                subtitle: const Text('只需要改数字，不用重填整张记录'),
                onTap: () => Navigator.pop(c, 'edit'),
              )
            else
              ListTile(
                enabled: false,
                leading: const PetIcon(PetIconAssets.uiEdit, size: 26),
                title: Text('这一类暂不支持编辑', style: TextStyle(color: T.ink3Text)),
                subtitle: const Text('要改就先删掉，再重新记一条'),
              ),
            ListTile(
              leading: const PetIcon(PetIconAssets.uiDelete, size: 26),
              title: Text('删除这一条', style: TextStyle(color: T.danger)),
              subtitle: const Text('从时间轴移除。备份文件里仍有这条'),
              onTap: () => Navigator.pop(c, 'delete'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      );
    },
  );
  if (action == null || !context.mounted) return;

  final TimelineRepository repo = ref.read(timelineRepositoryProvider);

  if (action == 'edit') {
    await _editWeight(context, repo, entry);
    return;
  }

  if (action == 'edit_event') {
    await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      // 未改点遮罩可直接关闭；已改由内部 PopScope 弹放弃确认。
      isDismissible: true,
      enableDrag: false,
      builder: (_) => AddEventSheet(petId: petId, existing: entry),
    );
    return;
  }

  // 第 6 步：删记录时问一句「文件要不要一起删」。
  //
  // 默认不删 —— 备份语义优先：软删的行在备份里还找得到，文件跟着删掉就
  // 变成一条指向空气的记录。但用户清空间时确实想连照片/PDF 一起走，
  // 所以给个明确的勾选框，而不是每次都替他决定。
  final List<String> files = entry.attachmentPaths;
  bool dropFiles = false;
  final bool ok =
      await showDialog<bool>(
        context: context,
        builder: (BuildContext c) => StatefulBuilder(
          builder: (BuildContext c, StateSetter setDialogState) => AlertDialog(
            title: const Text('删除这一条？'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${entry.title} · ${_entryDateTime(entry.occurredAt)}\n\n'
                  '删掉后时间轴里不再显示。这条记录不会真的消失，导出的备份里还能找到。',
                ),
                if (files.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    key: const ValueKey<String>('delete-drop-files'),
                    value: dropFiles,
                    onChanged: (bool? v) =>
                        setDialogState(() => dropFiles = v ?? false),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    dense: true,
                    title: Text(
                      '同时删掉这 ${files.length} 个附件文件',
                      style: TextStyle(fontSize: T.bodyS, color: T.ink2),
                    ),
                    subtitle: Text(
                      '不勾就只从时间轴里隐藏，文件留着给备份恢复用',
                      style: TextStyle(fontSize: T.caption, color: T.ink3Text),
                    ),
                  ),
                ],
              ],
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('先留着'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(c, true),
                child: Text('删除', style: TextStyle(color: T.danger)),
              ),
            ],
          ),
        ),
      ) ??
      false;
  if (!ok || !context.mounted) return;

  final bool deleted = await repo.deleteEntry(entry);
  // 勾了才动手，而且只在记录真的被删掉时才删文件：日常记录删不掉的情况下
  // 把文件删了，等于留下一条点开就「附件不在了」的记录。
  int dropped = 0;
  if (deleted && dropFiles && files.isNotEmpty) {
    dropped = await AttachmentStore().deleteFiles(files);
  }
  if (!context.mounted) return;
  // PC-020：以前无论删没删成功都弹「已删除」。日常记录是按天汇总的一条，
  // 没有单行主键，压根删不了——那种情况必须说实话。
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        deleted
            ? (dropped > 0 ? '已删除，并清掉 $dropped 个附件文件' : '已删除')
            : '这类记录要在今日页删：日常记录是按天汇总的，这里删不掉',
      ),
    ),
  );
}

Future<void> _editWeight(
  BuildContext context,
  TimelineRepository repo,
  TimelineEntry entry,
) async {
  final String? id = entry.sourceId;
  if (id == null) return;

  // 单位从已有标题里取：'5.10 kg' / '82 g'。这样不用再查一次物种档案。
  final bool useGram =
      entry.title.trim().endsWith('g') && !entry.title.contains('kg');
  final double current =
      double.tryParse(entry.title.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0;

  final String? raw = await showDialog<String>(
    context: context,
    // 和弹层同一个问题：点遮罩会静默关掉对话框，刚敲的数字就没了。
    barrierDismissible: false,
    builder: (BuildContext c) =>
        _WeightEditDialog(useGram: useGram, initial: current),
  );
  if (raw == null || raw.isEmpty) return;

  final double? value = double.tryParse(raw);
  if (value == null || value <= 0) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('体重要是正数')));
    return;
  }

  // 统一存克：异宠按 g，猫狗按 kg 换算。换算只在写入这一处做。
  final double grams = useGram ? value : value * 1000;
  await repo.updateWeight(id, grams: grams);
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        '已改为 ${formatWeightText(grams: grams, useGram: useGram)}',
      ),
    ),
  );
}

/// 单独做成有状态组件：对话框关闭时还有一帧动画，controller 不能提前 dispose
/// （试过在 showDialog 之后手动 dispose，抛 "used after being disposed"）。
class _WeightEditDialog extends StatefulWidget {
  const _WeightEditDialog({required this.useGram, required this.initial});

  final bool useGram;
  final double initial;

  @override
  State<_WeightEditDialog> createState() => _WeightEditDialogState();
}

class _WeightEditDialogState extends State<_WeightEditDialog> {
  late final String _snapshot = widget.useGram
      ? widget.initial.toStringAsFixed(0)
      : widget.initial.toStringAsFixed(kWeightKilogramDecimals);

  late final TextEditingController _controller = TextEditingController(
    // [initial] 已经是「g 数」或「kg 数」，不是克 —— 所以这里不用
    // formatWeightText，只对齐 kg 的小数位（kWeightKilogramDecimals），
    // 否则改体重时预填会被截断成 1 位，保存后又变回另一个数。
    text: _snapshot,
  );

  bool get _dirty => _controller.text.trim() != _snapshot;

  /// 关闭请求的唯一入口：没改直接退，改了先问一句。
  ///
  /// D4：这是 `showDialog`，点遮罩 / 系统返回键都会 [Navigator.pop] 掉它。
  /// `showDialog` 默认 `barrierDismissible: true`，所以既要关掉遮罩点关，
  /// 也要用 PopScope 拦系统返回 —— 两条路都汇到这里判脏。
  Future<void> _requestClose() async {
    if (!_dirty) {
      Navigator.of(context).pop();
      return;
    }
    final bool discard = await confirmDiscard(context);
    if (discard && mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 只在 AlertDialog 这一层拦：canPop 常 false，真正的放行由 _requestClose
    // 自己 pop 完成。上面 requestClose 里读的是最新一帧的 _controller.text
    // （TextField 已挂 onChanged → setState），不是首帧闭包值。
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) return;
        _requestClose();
      },
      child: AlertDialog(
        title: const Text('改体重'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              widget.useGram ? '单位：g' : '单位：kg',
              style: TextStyle(fontSize: T.bodyS, color: T.ink2),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _controller,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              // 必须挂：PopScope 的 onPopInvoked 回调闭包捕获的是这一帧的
              // _controller.text，不再重建就永远读到打开时的值，怎么改都拦不住。
              onChanged: (_) => setState(() {}),
              style: TextStyle(
                fontSize: T.h2,
                color: T.ink,
                fontFeatures: T.tabular,
              ),
              decoration: InputDecoration(
                suffixText: widget.useGram ? 'g' : 'kg',
              ),
            ),
            const SizedBox(height: 10),
            Text(
              '改完会影响体重趋势图和后续的剂量、喂食换算。',
              style: TextStyle(fontSize: T.caption, color: T.ink3Text, height: 1.5),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(onPressed: _requestClose, child: const Text('取消')),
          TextButton(
            key: const ValueKey('timeline-edit-weight-save'),
            onPressed: () => Navigator.pop(context, _controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }
}

/// 顶层版本：弹层里也要用同一个格式，避免两处各写一份两个月后就不一致。
String _entryDateTime(DateTime t) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
}


/// 附件选择区：横向缩略图 + 「加一张」方块。
///
/// 为什么不做「拖拽排序」：一次就诊最多三五张照片，用户真正在意的是
/// 「有没有拍全」，而不是顺序。少一个交互就少一处学不会的地方。
class _AttachmentPicker extends StatelessWidget {
  const _AttachmentPicker({
    required this.files,
    required this.busy,
    required this.onAdd,
    required this.onAddPdf,
    required this.onRemove,
    required this.categories,
    required this.onPickCategory,
  });

  final List<String> files;
  final bool busy;
  final VoidCallback onAdd;
  final VoidCallback onAddPdf;
  final ValueChanged<String> onRemove;

  /// 文件名 → 检查类型（A13）。只有 PDF 会在这里有值。
  final Map<String, ExamCategory> categories;
  final void Function(String fileName, ExamCategory category) onPickCategory;

  @override
  Widget build(BuildContext context) {
    final List<String> pdfs = <String>[
      for (final String f in files)
        if (AttachmentStore.kindOf(f) != AttachmentKind.image) f,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            const Text(
              '图片 / 报告',
              style: TextStyle(fontSize: T.bodyS, color: T.ink2),
            ),
            const Spacer(),
            Text(
              files.isEmpty ? '可不加' : '${files.length} 个',
              style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
            ),
            const SizedBox(width: 8),
            // PDF 从系统文件选择器进来（相册里没有化验单）。
            GestureDetector(
              key: const Key('attachment-add-pdf'),
              behavior: HitTestBehavior.opaque,
              onTap: busy ? null : onAddPdf,
              child: Container(
                // 44 → 48：它和「可不加 / N 个」同一行、没有纵向内边距，
                // 自己就是命中区，所以按 Material 最小触摸目标给到 48。
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                alignment: Alignment.center,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(Icons.picture_as_pdf_outlined, size: 15, color: T.brandInk),
                    const SizedBox(width: 4),
                    Text(
                      '导入 PDF',
                      style: TextStyle(
                        fontSize: T.caption,
                        color: busy ? T.ink3Text : T.brandInk,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 76,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: <Widget>[
              for (final String f in files)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _Thumb(
                    fileName: f,
                    onRemove: () => onRemove(f),
                  ),
                ),
              _AddTile(busy: busy, onTap: busy ? null : onAdd),
            ],
          ),
        ),
        // A13：每份 PDF 一行「文件 → 是什么检查」。放在缩略图下方而不是
        // 缩略图上：76×76 里塞不下「血常规 ▾」，点开也容易点错。
        // 没选过就按文件名猜一个，用户不改也能用（猜错只是筛不到而已）。
        if (pdfs.isNotEmpty) ...<Widget>[
          const SizedBox(height: 10),
          for (final String f in pdfs)
            _ExamCategoryRow(
              fileName: f,
              category: categories[f] ?? ExamCategory.fromFileName(f),
              onPick: (ExamCategory c) => onPickCategory(f, c),
            ),
        ],
      ],
    );
  }
}

/// 一份 PDF 的检查类型选择行。
class _ExamCategoryRow extends StatelessWidget {
  const _ExamCategoryRow({
    required this.fileName,
    required this.category,
    required this.onPick,
  });

  final String fileName;
  final ExamCategory category;
  final ValueChanged<ExamCategory> onPick;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: <Widget>[
          Icon(category.icon, size: 16, color: T.ink2),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              fileName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
            ),
          ),
          const SizedBox(width: 8),
          // 用 PopupMenuButton 而不是再开一层底部弹层：这一行已经在弹层里了，
          // 弹层里叠弹层会把「返回键该关哪一层」变成一个新问题（见 e0ac4dda）。
          PopupMenuButton<ExamCategory>(
            key: Key('exam-category-picker-$fileName'),
            tooltip: '选检查类型',
            initialValue: category,
            onSelected: onPick,
            itemBuilder: (BuildContext ctx) => <PopupMenuEntry<ExamCategory>>[
              for (final ExamCategory c in ExamCategory.pickable)
                PopupMenuItem<ExamCategory>(
                  value: c,
                  child: Row(
                    children: <Widget>[
                      Icon(c.icon, size: 16, color: T.ink2),
                      const SizedBox(width: 8),
                      Text(c.label, style: const TextStyle(fontSize: T.bodyS)),
                    ],
                  ),
                ),
            ],
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: T.brandSoft,
                borderRadius: BorderRadius.circular(T.rPill),
                border: Border.all(color: T.brand),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    category.label,
                    style: const TextStyle(
                      fontSize: T.bodyS,
                      color: T.brandInk,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Icon(
                    Icons.arrow_drop_down,
                    size: 18,
                    color: T.brandInk,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.fileName, required this.onRemove});

  final String fileName;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final AttachmentKind kind = AttachmentStore.kindOf(fileName);
    // 从系统文件选择器导进来的 PDF 存在 attachments 目录，
    // 相册图片走 MediaStore —— 两者同一个目录，按扩展名分工。
    final bool isImage = kind == AttachmentKind.image;
    // 两个 store 的 file() 返回同一个类型，但三元表达式会把静态类型推成 Object，
    // 所以先分别求值再交给 FutureBuilder。
    final Future<File> fileFuture = isImage
        ? MediaStore().file(fileName)
        : AttachmentStore().file(fileName);
    return FutureBuilder<File>(
      future: fileFuture,
      builder: (BuildContext ctx, AsyncSnapshot<File> snap) {
        return Stack(
          children: <Widget>[
            GestureDetector(
              // PDF 点开交给系统查看器；图片仍只做缩略图（点开看大图是另一件事）。
              onTap: isImage || !snap.hasData
                  ? null
                  : () async {
                      try {
                        await AttachmentStore().open(fileName);
                      } catch (_) {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('没打开，文件可能被清理了')),
                        );
                      }
                    },
              child: ClipRRect(
                borderRadius: BorderRadius.circular(T.rInput),
                child: Container(
                  width: 76,
                  height: 76,
                  color: T.surfaceAlt,
                  child: isImage
                      ? (snap.hasData
                            ? Image.file(
                                snap.data!,
                                fit: BoxFit.cover,
                                errorBuilder: (
                                  BuildContext context,
                                  Object error,
                                  StackTrace? stack,
                                ) => const Icon(
                                  Icons.broken_image_outlined,
                                  size: 20,
                                  color: T.ink3Text,
                                ),
                              )
                            : const SizedBox.shrink())
                      // PDF 读不到内容也照样显示分类：用户至少知道这行挂的是什么，
                      // 点开才提示「文件被清理了」。
                      : Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: <Widget>[
                            Icon(
                              kind == AttachmentKind.lab
                                  ? Icons.science_outlined
                                  : Icons.picture_as_pdf_outlined,
                              size: 22,
                              color: T.ink2,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              kind.label,
                              style: const TextStyle(
                                fontSize: T.caption,
                                color: T.ink2,
                              ),
                            ),
                          ],
                        ),
                ),
              ),
            ),
            Positioned(
              right: 0,
              top: 0,
              child: GestureDetector(
                onTap: onRemove,
                behavior: HitTestBehavior.opaque,
                child: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: const BoxDecoration(
                    color: Color(0xCC3D3229),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.close_rounded,
                    size: 14,
                    color: Color(0xFFFFFFFF),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _AddTile extends StatelessWidget {
  const _AddTile({required this.busy, required this.onTap});

  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 76,
        height: 76,
        decoration: BoxDecoration(
          color: T.surfaceAlt,
          borderRadius: BorderRadius.circular(T.rInput),
          border: Border.all(color: T.hairline),
        ),
        child: busy
            ? const Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            : const Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Icon(Icons.add_photo_alternate_outlined, size: 20, color: T.ink3Text),
                  SizedBox(height: 4),
                  Text(
                    '加一张',
                    style: TextStyle(fontSize: T.caption, color: T.ink3Text),
                  ),
                ],
              ),
      ),
    );
  }
}

/// 卡片上的附件缩略图。最多显示 4 张，多出来的用「+N」表示，
/// 点任意一张进大图查看器（从被点的那张开始翻）。
///
/// A13：PDF 附件按检查类型渲染（图标 + 类型名），并且不再走 Image.file ——
/// PDF 的字节喂给 Image 只会得到一张「坏图」，用户看不出这条件挂的是血常规
/// 还是 B超。
class _EntryThumbs extends StatelessWidget {
  const _EntryThumbs({
    required this.paths,
    required this.onTap,
    this.categories = const <String, ExamCategory>{},
  });

  final List<String> paths;

  /// 点了哪一张（回传文件名，不回索引：这里会按类型重排，
  /// 索引在重排后对不上原始列表）。
  final ValueChanged<String> onTap;

  /// 文件名 → 检查类型。缺了就当「其它报告」。
  final Map<String, ExamCategory> categories;

  @override
  Widget build(BuildContext context) {
    // 按类型分两段：照片在前、报告在后。混在一起时用户扫一条记录
    // 看到的是「一张图、一个图标、一张图」，眼睛没法一次归类。
    final List<String> images = <String>[];
    final List<String> docs = <String>[];
    for (final String path in paths) {
      if (AttachmentStore.kindOf(path) == AttachmentKind.image) {
        images.add(path);
      } else {
        docs.add(path);
      }
    }
    final List<String> ordered = <String>[...images, ...docs];
    final int shown = ordered.length > 4 ? 4 : ordered.length;
    final int rest = ordered.length - shown;
    return SizedBox(
      height: 52,
      child: Row(
        children: <Widget>[
          for (int i = 0; i < shown; i++)
            _EntryThumb(
              fileName: ordered[i],
              category: categories[ordered[i]],
              onTap: () => onTap(ordered[i]),
            ),
          if (rest > 0)
            Container(
              width: 52,
              height: 52,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: T.surfaceAlt,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: T.hairline),
              ),
              child: Text(
                '+$rest',
                style: const TextStyle(fontSize: T.bodyS, color: T.ink2),
              ),
            ),
        ],
      ),
    );
  }
}

/// 单张缩略图：图片渲染图，报告类渲染「图标卡片」——图标 + 类型名。
///
/// 绝不对非图片走 Image.file：拿 PDF 字节去解码只会得到一张破图，
/// 而破图在用户眼里等于「我的文件坏了」。
class _EntryThumb extends StatelessWidget {
  const _EntryThumb({
    required this.fileName,
    required this.onTap,
    this.category,
  });

  final String fileName;
  final VoidCallback onTap;
  final ExamCategory? category;

  @override
  Widget build(BuildContext context) {
    final AttachmentKind kind = AttachmentStore.kindOf(fileName);
    final bool isImage = kind == AttachmentKind.image;
    final ExamCategory exam = category ?? ExamCategory.fromFileName(fileName);
    return GestureDetector(
      key: Key('entry-thumb-$fileName'),
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 52,
        height: 52,
        margin: const EdgeInsets.only(right: 6),
        decoration: BoxDecoration(
          color: isImage ? T.surfaceAlt : T.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: T.hairline),
        ),
        clipBehavior: Clip.antiAlias,
        child: isImage
            ? FutureBuilder<File>(
                future: MediaStore().file(fileName),
                builder: (BuildContext ctx, AsyncSnapshot<File> snap) {
                  if (!snap.hasData) return const _ThumbPlaceholder();
                  return Image.file(
                    snap.data!,
                    fit: BoxFit.cover,
                    errorBuilder:
                        (
                          BuildContext context,
                          Object error,
                          StackTrace? stack,
                        ) => const Center(
                          child: Icon(
                            Icons.image_not_supported_outlined,
                            size: 16,
                            color: T.ink3Text,
                          ),
                        ),
                  );
                },
              )
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Icon(exam.icon, size: 18, color: T.ink2),
                  const SizedBox(height: 2),
                  Text(
                    exam.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: T.micro, color: T.ink2),
                  ),
                ],
              ),
      ),
    );
  }
}

/// 图片还没读出来时的占位：给一个中性的底，别留一块突兀的空白。
class _ThumbPlaceholder extends StatelessWidget {
  const _ThumbPlaceholder();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Icon(Icons.image_outlined, size: 16, color: T.ink3Text),
    );
  }
}

/// 大图/文档查看器。用 PageView 而不是单张大图：一次就诊常有化验单两三页，
/// 让用户一张张退出来再点进去是很糟的体验。
///
/// [focus] 是要先显示的那一份的文件名；为 null 时从第一份开始。
void _openViewer(BuildContext context, TimelineEntry entry, {String? focus}) {
  final List<_ViewerItem> items = <_ViewerItem>[
    for (final String path in entry.attachmentPaths)
      _ViewerItem(path, entry.attachmentCategories[path]),
  ];
  if (items.isEmpty) return;
  // 照片在前、报告在后，与时间线上的缩略图顺序一致：
  // 从缩略图点进来时看到的第一张，必须就是刚点的那张。
  final List<_ViewerItem> ordered = <_ViewerItem>[
    ...items.where((_ViewerItem i) => i.isImage),
    ...items.where((_ViewerItem i) => !i.isImage),
  ];
  int start = 0;
  if (focus != null) {
    final int hit = ordered.indexWhere((_ViewerItem i) => i.fileName == focus);
    if (hit >= 0) start = hit;
  }
  Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: true,
      pageBuilder: (BuildContext ctx, Animation<double> a, Animation<double> b) {
        return _ViewerPage(items: ordered, start: start);
      },
    ),
  );
}

/// 查看器里的一项：文件名 + 它的检查类型（来自库里的分类，不靠文件名猜）。
class _ViewerItem {
  const _ViewerItem(this.fileName, this.category);

  final String fileName;
  final ExamCategory? category;

  bool get isImage => AttachmentStore.kindOf(fileName) == AttachmentKind.image;

  ExamCategory get exam => category ?? ExamCategory.fromFileName(fileName);
}

class _ViewerPage extends StatefulWidget {
  const _ViewerPage({required this.items, required this.start});

  final List<_ViewerItem> items;
  final int start;

  @override
  State<_ViewerPage> createState() => _ViewerPageState();
}

class _ViewerPageState extends State<_ViewerPage> {
  late final PageController _controller = PageController(
    initialPage: widget.start,
  );
  late int _index = widget.start;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF14110E),
      appBar: AppBar(
        backgroundColor: const Color(0xFF14110E),
        foregroundColor: const Color(0xFFFFFFFF),
        elevation: 0,
        title: Text(
          widget.items.length > 1
              ? '${_index + 1} / ${widget.items.length}'
              : widget.items[_index].exam.label,
          style: const TextStyle(fontSize: T.bodyS),
        ),
      ),
      body: PageView.builder(
        controller: _controller,
        itemCount: widget.items.length,
        onPageChanged: (int i) => setState(() => _index = i),
        itemBuilder: (BuildContext ctx, int i) {
          final _ViewerItem item = widget.items[i];
          final String fileName = item.fileName;
          // A13：PDF 不进 Image —— 拿 PDF 字节去解码只会得到「这张图找不到了」。
          if (!item.isImage) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(item.exam.icon, size: 64, color: const Color(0xFFFFFFFF)),
                  const SizedBox(height: 12),
                  Text(
                    item.exam.label,
                    style: const TextStyle(
                      fontSize: T.body,
                      color: Color(0xFFFFFFFF),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    AttachmentStore.prettyName(fileName),
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: T.caption,
                      color: Color(0xB3FFFFFF),
                    ),
                  ),
                  const SizedBox(height: 20),
                  OutlinedButton.icon(
                    key: const Key('viewer-open-external'),
                    onPressed: () async {
                      try {
                        await AttachmentStore().open(fileName);
                      } catch (_) {
                        if (!ctx.mounted) return;
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(content: Text('没打开，文件可能被清理了')),
                        );
                      }
                    },
                    icon: const Icon(Icons.open_in_new, size: 16),
                    label: const Text('用系统查看器打开'),
                  ),
                ],
              ),
            );
          }
          return FutureBuilder<File>(
            future: MediaStore().file(fileName),
            builder: (BuildContext c, AsyncSnapshot<File> snap) {
              if (!snap.hasData) {
                return const Center(
                  child: CircularProgressIndicator(strokeWidth: 2),
                );
              }
              return InteractiveViewer(
                maxScale: 4,
                child: Center(
                  child: Image.file(
                    snap.data!,
                    fit: BoxFit.contain,
                    errorBuilder: (
                      BuildContext context,
                      Object error,
                      StackTrace? stack,
                    ) => const Text(
                      '这张图找不到了（可能被清理过）',
                      style: TextStyle(
                        fontSize: T.bodyS,
                        color: Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
