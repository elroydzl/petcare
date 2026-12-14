/// 报告区间的纯计算：ISO 周与自然月。
///
/// 设计约束：
/// 1. 纯 Dart，禁止 Flutter / Drift / IO 依赖 —— 区间算错是最难在界面上
///    发现的一类错误（跨月周会把两周的数据混在一起），必须能穷举测。
/// 2. 周一律是 ISO 周：周一为第一天，周日为最后一天。近 7 天滚动窗口
///    在 `pet_repository.dart` 的 `SevenDaySummary` 里已有一份，两者语义不同，
///    不要合并 —— 报表要的是"第 N 周"，不是"最近 7 天"。
/// 3. 区间内部用「日粒度」运算，避免 Duration 累加在夏令时区偏移一小时，
///    导致某一天被算进又算不进。
library;

/// 报表粒度。
enum ReportKind {
  /// ISO 周（周一 00:00 至下周一 00:00，左闭右开）。
  week,

  /// 自然月（1 日 00:00 至下月 1 日 00:00，左闭右开）。
  month,
}

/// 一个报表周期。[start] 含，[endExclusive] 不含。
class ReportPeriod {
  const ReportPeriod({
    required this.kind,
    required this.start,
    required this.endExclusive,
  });

  final ReportKind kind;

  /// 本地时间当日 00:00。
  final DateTime start;

  /// 本地时间次日 00:00（不含）。左闭右开，跨月周不会串月。
  final DateTime endExclusive;

  /// 包含 [day] 的那一周（ISO 周，周一起）。
  factory ReportPeriod.weekOf(DateTime day) {
    final DateTime d = DateTime(day.year, day.month, day.day);
    final DateTime monday = DateTime(
      d.year,
      d.month,
      d.day - (d.weekday - DateTime.monday),
    );
    return ReportPeriod(
      kind: ReportKind.week,
      start: monday,
      endExclusive: DateTime(monday.year, monday.month, monday.day + 7),
    );
  }

  /// 包含 [day] 的那个自然月。
  factory ReportPeriod.monthOf(DateTime day) => ReportPeriod(
    kind: ReportKind.month,
    start: DateTime(day.year, day.month),
    endExclusive: DateTime(day.year, day.month + 1),
  );

  /// 当前周期。[now] 可注入，测试里不依赖系统时钟。
  factory ReportPeriod.current(ReportKind kind, {DateTime? now}) {
    final DateTime at = now ?? DateTime.now();
    return kind == ReportKind.week
        ? ReportPeriod.weekOf(at)
        : ReportPeriod.monthOf(at);
  }

  /// 前后平移 [steps] 个周期（负数向前）。
  ReportPeriod shifted(int steps) {
    if (steps == 0) return this;
    if (kind == ReportKind.week) {
      return ReportPeriod(
        kind: kind,
        start: DateTime(start.year, start.month, start.day + 7 * steps),
        endExclusive: DateTime(
          endExclusive.year,
          endExclusive.month,
          endExclusive.day + 7 * steps,
        ),
      );
    }
    return ReportPeriod(
      kind: kind,
      start: DateTime(start.year, start.month + steps),
      endExclusive: DateTime(endExclusive.year, endExclusive.month + steps),
    );
  }

  ReportPeriod get previous => shifted(-1);

  ReportPeriod get next => shifted(1);

  /// 区间内的最后一天（00:00）。
  DateTime get lastDay => DateTime(
    endExclusive.year,
    endExclusive.month,
    endExclusive.day - 1,
  );

  /// 区间覆盖的天数：周固定 7，月为 28~31。
  int get dayCount => _dayDiff(endExclusive, start);

  /// 区间内每一天的 00:00，按时间升序。
  List<DateTime> get days => <DateTime>[
    for (int i = 0; i < dayCount; i++)
      DateTime(start.year, start.month, start.day + i),
  ];

  /// [at] 是否落在本周期内。左闭右开。
  bool contains(DateTime at) => !at.isBefore(start) && at.isBefore(endExclusive);

  /// [now] 是否位于本周期，界面据此把「下一周期」按钮置灰。
  bool isCurrent(DateTime now) => contains(now);

  /// ISO 周所在的年份。跨年周（12 月 30 日属次年第 1 周）以周四所在年为准。
  int get isoWeekYear => _addDays(start, 3).year;

  /// ISO 周序号（1~53）。
  int get isoWeekNumber {
    final DateTime thursday = _addDays(start, 3);
    final DateTime jan1 = DateTime(thursday.year, 1, 1);
    final int dayOfYear = _dayDiff(thursday, jan1) + 1;
    return ((dayOfYear - 1) ~/ 7) + 1;
  }

  /// 标题：周报「2026年 第45周」，月报「2026年11月」。
  String get label {
    if (kind == ReportKind.week) {
      return '$isoWeekYear年第$isoWeekNumber周';
    }
    return '${start.year}年${start.month}月';
  }

  /// 副标题：具体起止日，用于确认"这一周确实是这几天"。
  String get rangeText {
    final String from = '${start.month}月${start.day}日';
    final String to = '${lastDay.month}月${lastDay.day}日';
    return '$from – $to';
  }

  /// 周期种类的短名，界面上的周/月切换用。
  String get kindLabel => kind == ReportKind.week ? '周' : '月';

  @override
  bool operator ==(Object other) =>
      other is ReportPeriod &&
      other.kind == kind &&
      other.start == start &&
      other.endExclusive == endExclusive;

  @override
  int get hashCode => Object.hash(kind, start, endExclusive);

  @override
  String toString() => 'ReportPeriod($kind, $start → $endExclusive)';
}

DateTime _addDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);

/// 两个日期相差的天数。用 UTC 归一化，绕开夏令时的时间跳变。
int _dayDiff(DateTime a, DateTime b) => DateTime.utc(a.year, a.month, a.day)
    .difference(DateTime.utc(b.year, b.month, b.day))
    .inDays;
