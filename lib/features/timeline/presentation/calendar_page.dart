import 'package:flutter/material.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/db/app_database.dart';
import '../../../providers.dart';
import '../../../theme/app_theme.dart';
import '../../analytics/data/analytics_repository.dart';
import 'timeline_page.dart';

/// 日历页：上方可折叠周/月日历，下方单选分类时间轴。
///
/// 默认展示 1 行周视图，把绝大部分屏幕留给下方时间轴；需要看整月时可点
/// 「月历」按钮或下拉把手展开整月，向下滑动时间轴时自动收起回周视图。
/// 点具体日期只看当天记录，再点一次取消按日筛选回到全部。
class CalendarPage extends ConsumerStatefulWidget {
  const CalendarPage({required this.petId, required this.petName, super.key});

  final String petId;
  final String petName;

  @override
  ConsumerState<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends ConsumerState<CalendarPage> {
  late DateTime _month; // 当月 1 号
  late DateTime _anchorDay; // 周视图锚点日期
  DateTime? _selected; // 非空时按该天筛选下方时间轴
  Set<int> _daysWithData = <int>{};
  bool _loading = true;
  bool _expanded = false; // 默认收起为 1 行周视图，不遮挡下方时间轴

  @override
  void initState() {
    super.initState();
    final DateTime now = DateTime.now();
    _month = DateTime(now.year, now.month);
    _anchorDay = DateTime(now.year, now.month, now.day);
    // calendar_viewed（PRD §7）：只记「打开了日历」。
    AnalyticsRepository(ref.read(dbProvider)).log(AnalyticsEvent.calendarViewed);
    _load();
  }

  Future<void> _load() async {
    final AppDatabase db = ref.read(dbProvider);
    final int from = _month.millisecondsSinceEpoch;
    final int to = DateTime(_month.year, _month.month + 1).millisecondsSinceEpoch;
    final Set<int> days = <int>{};

    void put(int? ms) {
      if (ms == null || ms < from || ms >= to) return;
      days.add(DateTime.fromMillisecondsSinceEpoch(ms).day);
    }

    final List<HealthEvent> events =
        await (db.select(db.healthEvents)..where(
              ($HealthEventsTable t) =>
                  t.petId.equals(widget.petId) &
                  t.deletedAt.isNull() &
                  t.occurredAt.isBiggerOrEqualValue(from) &
                  t.occurredAt.isSmallerThanValue(to),
            ))
            .get();
    for (final HealthEvent e in events) {
      put(e.occurredAt);
    }
    final List<DailyLog> logs =
        await (db.select(db.dailyLogs)..where(
              ($DailyLogsTable t) =>
                  t.petId.equals(widget.petId) &
                  t.deletedAt.isNull() &
                  t.occurredAt.isBiggerOrEqualValue(from) &
                  t.occurredAt.isSmallerThanValue(to),
            ))
            .get();
    for (final DailyLog l in logs) {
      put(l.occurredAt);
    }
    final List<Weight> weights =
        await (db.select(db.weights)..where(
              ($WeightsTable t) =>
                  t.petId.equals(widget.petId) &
                  t.deletedAt.isNull() &
                  t.measuredAt.isBiggerOrEqualValue(from) &
                  t.measuredAt.isSmallerThanValue(to),
            ))
            .get();
    for (final Weight w in weights) {
      put(w.measuredAt);
    }
    if (!mounted) return;
    setState(() {
      _daysWithData = days;
      _loading = false;
    });
  }

  void _shiftPeriod(int delta) {
    if (_expanded) {
      final DateTime nextMonth = DateTime(_month.year, _month.month + delta);
      setState(() {
        _month = nextMonth;
        _anchorDay = DateTime(nextMonth.year, nextMonth.month, 1);
        _daysWithData = <int>{};
        _loading = true;
      });
      _load();
      return;
    }
    final DateTime nextAnchor = _anchorDay.add(Duration(days: delta * 7));
    final bool monthChanged =
        nextAnchor.year != _month.year || nextAnchor.month != _month.month;
    setState(() {
      _anchorDay = nextAnchor;
      if (monthChanged) {
        _month = DateTime(nextAnchor.year, nextAnchor.month);
        _daysWithData = <int>{};
        _loading = true;
      }
    });
    if (monthChanged) _load();
  }

  void _tapDay(DateTime d) {
    final bool sameMonth = d.year == _month.year && d.month == _month.month;
    final bool isSameSelected =
        _selected != null &&
        _selected!.year == d.year &&
        _selected!.month == d.month &&
        _selected!.day == d.day;

    setState(() {
      _anchorDay = d;
      if (isSameSelected) {
        // 再点一次已选中日期，取消按日筛选，恢复看全部。
        _selected = null;
      } else {
        _selected = d;
      }
      if (!sameMonth) {
        _month = DateTime(d.year, d.month);
        _daysWithData = <int>{};
        _loading = true;
      }
    });
    if (!sameMonth) {
      _load();
      return;
    }
    if (!isSameSelected && !_daysWithData.contains(d.day)) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text('${d.month} 月 ${d.day} 日没有记录'),
            duration: const Duration(seconds: 2),
          ),
        );
    }
  }

  void _collapseIfExpanded() {
    if (_expanded) {
      setState(() => _expanded = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: T.canvas,
      appBar: AppBar(
        title: Text('${widget.petName} · 日历'),
        actions: <Widget>[
          if (_selected != null)
            TextButton(
              key: const ValueKey('calendar-clear-day'),
              onPressed: () => setState(() => _selected = null),
              child: const Text('看全部'),
            ),
        ],
      ),
      body: Column(
        children: <Widget>[
          GestureDetector(
            onVerticalDragEnd: (DragEndDetails d) {
              final double v = d.primaryVelocity ?? 0;
              if (v > 180 && !_expanded) {
                setState(() => _expanded = true);
              } else if (v < -180 && _expanded) {
                setState(() => _expanded = false);
              }
            },
            child: Container(
              margin: const EdgeInsets.fromLTRB(
                T.pagePadding,
                T.s1,
                T.pagePadding,
                T.s2,
              ),
              padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
              decoration: BoxDecoration(
                color: T.surface,
                borderRadius: BorderRadius.circular(T.rCard),
                border: Border.all(color: T.hairline),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _monthHeader(),
                  _weekdayRow(),
                  const SizedBox(height: 4),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: _expanded ? _monthGrid() : _weekRow(),
                  ),
                  const SizedBox(height: 2),
                  _expandHandle(),
                ],
              ),
            ),
          ),
          Expanded(
            child: TimelinePage(
              petId: widget.petId,
              petName: widget.petName,
              embedded: true,
              selectedDay: _selected,
              onScrollDown: _collapseIfExpanded,
            ),
          ),
        ],
      ),
    );
  }

  Widget _monthHeader() {
    return Row(
      children: <Widget>[
        IconButton(
          key: const ValueKey('calendar-prev'),
          onPressed: () => _shiftPeriod(-1),
          tooltip: _expanded ? '上个月' : '上一周',
          icon: const Icon(Icons.chevron_left, size: 22, color: T.ink2),
        ),
        Expanded(
          child: Center(
            child: Text(
              '${_month.year} 年 ${_month.month} 月',
              style: const TextStyle(
                fontSize: T.bodyS,
                fontWeight: FontWeight.w600,
                color: T.ink,
              ),
            ),
          ),
        ),
        IconButton(
          key: const ValueKey('calendar-next'),
          onPressed: () => _shiftPeriod(1),
          tooltip: _expanded ? '下个月' : '下一周',
          icon: const Icon(Icons.chevron_right, size: 22, color: T.ink2),
        ),
      ],
    );
  }

  Widget _weekdayRow() {
    return Row(
      children: <Widget>[
        for (final String w in const <String>['一', '二', '三', '四', '五', '六', '日'])
          Expanded(
            child: Center(
              child: Text(
                w,
                style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
              ),
            ),
          ),
      ],
    );
  }

  /// 默认 1 行周视图（周一到周日），只占约 44dp 高度，不遮挡下方时间轴。
  Widget _weekRow() {
    final DateTime monday = _anchorDay.subtract(
      Duration(days: _anchorDay.weekday - 1),
    );
    return Row(
      children: <Widget>[
        for (int i = 0; i < 7; i++)
          Expanded(
            child: _dayCell(
              monday.add(Duration(days: i)),
              keySuffix: '${monday.add(Duration(days: i)).day}',
              sameMonthOnly: false,
            ),
          ),
      ],
    );
  }

  /// 展开后的整月网格。
  Widget _monthGrid() {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: T.s4),
        child: SizedBox(
          height: 20,
          width: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    final DateTime first = _month;
    final int lead = first.weekday - 1; // 周一 = 0
    final int daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: lead + daysInMonth,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 7,
        mainAxisExtent: 40,
      ),
      itemBuilder: (BuildContext context, int i) {
        if (i < lead) return const SizedBox.shrink();
        final int day = i - lead + 1;
        return _dayCell(
          DateTime(_month.year, _month.month, day),
          keySuffix: '$day',
          sameMonthOnly: true,
        );
      },
    );
  }

  Widget _dayCell(
    DateTime d, {
    required String keySuffix,
    required bool sameMonthOnly,
  }) {
    final DateTime now = DateTime.now();
    final bool isToday =
        d.year == now.year && d.month == now.month && d.day == now.day;
    final bool inMonth = d.year == _month.year && d.month == _month.month;
    final bool has = inMonth && _daysWithData.contains(d.day);
    final bool selected =
        _selected != null &&
        _selected!.year == d.year &&
        _selected!.month == d.month &&
        _selected!.day == d.day;

    return GestureDetector(
      key: inMonth ? ValueKey<String>('calendar-day-$keySuffix') : null,
      behavior: HitTestBehavior.opaque,
      onTap: () => _tapDay(d),
      child: SizedBox(
        height: 40,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Container(
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: selected
                    ? T.brandInk
                    : (isToday ? T.brandSoft : Colors.transparent),
                shape: BoxShape.circle,
              ),
              child: Text(
                '${d.day}',
                style: TextStyle(
                  fontSize: T.caption,
                  color: selected
                      ? T.onSemantic
                      : (isToday
                            ? T.brandInk
                            : ((has && (inMonth || !sameMonthOnly))
                                  ? T.ink
                                  : T.ink3Text)),
                  fontWeight: has || selected || isToday
                      ? FontWeight.w600
                      : FontWeight.w400,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Container(
              width: 4,
              height: 4,
              decoration: BoxDecoration(
                color: has ? T.brandInk : Colors.transparent,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _expandHandle() {
    return GestureDetector(
      key: const ValueKey('calendar-toggle-expand'),
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _expanded = !_expanded),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 16),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              _expanded ? '收起' : '展开',
              style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
            ),
            const SizedBox(width: 2),
            Icon(
              _expanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
              size: 16,
              color: T.ink3Text,
            ),
          ],
        ),
      ),
    );
  }
}
