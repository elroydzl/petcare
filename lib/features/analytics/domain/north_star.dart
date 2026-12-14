/// 北极星 A：**每周至少记了 3 天的宠物档案数**。
///
/// 口径（Sophia 2026-11-26 定稿）：
/// * 自然周 = 周一 00:00:00 – 下周一 00:00:00（本地时区）；
/// * 一只宠物在一周内有记录的**天数** >= 3 即计入；
/// * 同一天多条记录只算 1 天 —— 按本地自然日去重，不看时刻、不看条数；
/// * 记录来源就是现有业务表（`daily_logs.occurred_at`、`weights.measured_at`、
///   `health_events.occurred_at`），不另造数据源、不新增采集点。
///
/// 为什么是「天数」而不是「条数」：条数鼓励用户把一个动作拆成十次点击，
/// 天数才对应「今天有没有照顾它」。这也是它当北极星的理由。
///
/// 这个文件是纯函数，不碰数据库 —— 口径边界（2 天不算 / 3 天算 / 同日多条算
/// 1 天 / 跨周不串）全部可以在 `test/analytics/north_star_test.dart` 里直接断言。
library;

/// 计入北极星所需的最少记录天数。
const int kNorthStarMinDays = 3;

/// 自然周的起点：给定时刻所在那一周的**周一 00:00:00**（本地时区）。
///
/// 用 `DateTime(y, m, d - n)` 而不是 `subtract(Duration(days: n))`：
/// 后者按 24 小时算，遇到夏令时会把周一 00:00 挪到周日 23:00，
/// 周界就错了一天。日历构造器不会。
DateTime weekStartOf(DateTime day) {
  final DateTime midnight = DateTime(day.year, day.month, day.day);
  return DateTime(day.year, day.month, day.day - (midnight.weekday - 1));
}

/// 自然周的终点：下周一的 00:00:00（**开区间**，不含）。
DateTime weekEndOf(DateTime weekStart) =>
    DateTime(weekStart.year, weekStart.month, weekStart.day + 7);

/// 一只宠物在给定自然周内的「有记录天数」。
///
/// [records] 是该宠物的全部记录时刻（可以跨周、可以重复同一天），
/// 落在 `[weekStart, weekEnd)` 之外的直接忽略。
int activeDaysInWeek(Iterable<DateTime> records, DateTime weekStart) {
  final DateTime start = weekStartOf(weekStart);
  final DateTime end = weekEndOf(start);
  final Set<int> days = <int>{};
  for (final DateTime at in records) {
    if (at.isBefore(start) || !at.isBefore(end)) continue;
    days.add(_dayKey(at));
  }
  return days.length;
}

/// 北极星 A 的分子：本周有记录天数 >= [kNorthStarMinDays] 的宠物数。
///
/// [recordsByPet] 的键是宠物 id，值是它的全部记录时刻。传进来的数据可以
/// 跨周 —— 周界过滤在这里做，调用方不用先裁一遍。
int northStarCount(
  Map<String, Iterable<DateTime>> recordsByPet, {
  required DateTime now,
}) {
  final DateTime start = weekStartOf(now);
  int count = 0;
  for (final Iterable<DateTime> records in recordsByPet.values) {
    if (activeDaysInWeek(records, start) >= kNorthStarMinDays) count++;
  }
  return count;
}

/// 本地自然日的去重键：当天 00:00 的毫秒时间戳。
///
/// 同一天的不同时刻会落到同一个键上，这正是「同日多条只算 1 天」。
int _dayKey(DateTime at) =>
    DateTime(at.year, at.month, at.day).millisecondsSinceEpoch;
