/// 一天内多个提醒时刻（FUT-004）。
///
/// 存储形态（`plans.times_of_day_json`）：当天分钟数的 JSON 数组，
/// 例如 `[480, 960]` = 08:00 与 16:00。空 / null 表示「一天只提醒一次」，
/// 走老的 `next_due_at + repeat_rule` 单点路径。
///
/// ## 为什么只存「时刻」不存「间隔」
///
/// 间隔（每隔 X 小时）是**输入手段**，不是持久化形态。用户在界面上点
/// 「每隔 8 小时」时，我们当场把它展开成 08:00 / 16:00 两个时刻塞进预览
/// 列表；之后用户可以逐个删、也可以再手输一个 21:30。落库的只有时刻集合，
/// 于是「手输的」和「间隔生成的」在库里完全同构 —— 这也正是
/// 「自动生成的时间能一个一个删」这条要求能成立的前提：删掉就得真的没了，
/// 不能被「每 8 小时」这条规则在下次展开时又变回来。
///
/// ## 只在当天内
///
/// 间隔从**用户输入的第一个时刻**起算，超过 24:00 的不生成。开始 08:00、
/// 每 8 小时 → 08:00、16:00，第三个点 24:00 已经落到次日，不生成。
/// 跨天重复由 `repeat_rule`（通常是 `daily`）负责，与这里无关。
///
/// 这里只做纯计算：不读库、不看时区、不依赖 Flutter。
library;

import 'dart:convert';

import 'repeat_rule.dart';

/// 一天的分钟数。时刻用「从 00:00 起的分钟数」表示，避免 DateTime 的日期部分
/// 参与比较（那会让「同一天」这个条件变得难写）。
const int kMinutesPerDay = 24 * 60;

/// 间隔下限 0.5 小时。
const int kMinIntervalTenths = 5;

/// 间隔上限 12 小时。
const int kMaxIntervalTenths = 120;

/// +/- 的步进：0.5 小时。
const int kIntervalStepTenths = 5;

/// 把 `times_of_day_json` 解成升序、去重、落在 [0, 1440) 的分钟数组。
///
/// 脏数据不抛：解析不了就当「没有多时刻」，退回单点路径。库里可能存着
/// 用户手改过的、或被同步合并写坏的值，为了它让整个提醒页崩掉不值。
List<int> parseDayTimes(String? json) {
  final String? raw = json?.trim();
  if (raw == null || raw.isEmpty) return const <int>[];
  Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException {
    return const <int>[];
  }
  if (decoded is! List) return const <int>[];
  final List<int> out = <int>[];
  for (final Object? e in decoded) {
    final int? m = switch (e) {
      final int v => v,
      final num v => v.round(),
      _ => null,
    };
    if (m == null) continue;
    if (m < 0 || m >= kMinutesPerDay) continue;
    out.add(m);
  }
  return normalizeDayTimes(out);
}

/// 归一化：去重 + 升序。空集合返回 `const []`，上层据此判断「没配多时刻」。
List<int> normalizeDayTimes(Iterable<int> minutes) {
  final List<int> out = <int>[];
  for (final int m in minutes) {
    if (m < 0 || m >= kMinutesPerDay) continue;
    if (out.contains(m)) continue;
    out.add(m);
  }
  out.sort();
  return out;
}

/// 落库编码：空集合写 null（而不是 `[]`），让老库里的 NULL 语义保持一致。
String? encodeDayTimes(Iterable<int> minutes) {
  final List<int> list = normalizeDayTimes(minutes);
  if (list.isEmpty) return null;
  return jsonEncode(list);
}

/// 把「从 00:00 起的分钟数」格式化成 `HH:mm`。
String formatMinuteOfDay(int minute) {
  final int h = (minute ~/ 60) % 24;
  final int m = minute % 60;
  return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
}

/// DateTime → 当天分钟数。
int minuteOfDay(DateTime at) => at.hour * 60 + at.minute;

/// 按间隔把当天时刻展开，锚定在 [anchorMinute] 上，只在当天内生成。
///
/// [intervalTenths] 是「十分之一小时」为单位的间隔（5 = 0.5h，120 = 12h）。
/// 用整数而不是 double，是因为 0.1 小时的累加在浮点下会漂：
/// 08:00 起每 0.9 小时的第三点算出来是 10:41.999…，四舍五入到 10:42
/// 取决于舍入方向，同一份输入两次保存可能得到不同时刻。
List<int> expandInterval({
  required int anchorMinute,
  required int intervalTenths,
}) {
  if (intervalTenths < kMinIntervalTenths) return const <int>[];
  if (intervalTenths > kMaxIntervalTenths) return const <int>[];
  final int step = intervalTenths * 6;
  if (step <= 0) return const <int>[];
  final int anchor = anchorMinute % kMinutesPerDay;
  final List<int> out = <int>[];
  for (int m = anchor; m < kMinutesPerDay; m += step) {
    out.add(m);
  }
  return out;
}

/// 「每隔多久」的人话说明。0.5 的整数倍写成 `8 小时`，否则保留一位小数。
String describeInterval(int intervalTenths) {
  final int whole = intervalTenths ~/ 10;
  final int frac = intervalTenths % 10;
  if (frac == 0) return '$whole 小时';
  if (whole == 0) return '0.$frac 小时';
  return '$whole.$frac 小时';
}

/// 把用户手输的小时数解析成 tenths，不合法返回 null。
///
/// 允许 0.9 这种非 0.5 倍数的精度，但必须落在 [0.5, 12] 内。
int? parseIntervalTenths(String raw) {
  final double? hours = double.tryParse(raw.trim());
  if (hours == null) return null;
  final int tenths = (hours * 10).round();
  if (tenths < kMinIntervalTenths || tenths > kMaxIntervalTenths) return null;
  // 用户输 0.94 时 round 成 9 tenths（0.9h），但库里回显的是 0.9，
  // 与输入不完全一致。宁可只接受真正的一位小数输入，也不要静默改用户的数。
  if ((tenths / 10 - hours).abs() > 1e-9) return null;
  return tenths;
}

/// 从一组时刻里取「现在之后最近的那个」，没有就返回 null。
///
/// 完成打卡后推下一次用它：一天多个时刻时，「下一次」是同一轮的下一格，
/// 不是明天同一格。
int? nextMinuteAfter(Iterable<int> minutes, int fromMinute) {
  int? best;
  for (final int m in minutes) {
    if (m > fromMinute && (best == null || m < best)) best = m;
  }
  return best;
}

/// 把「每天多个时刻」按 [rule] 铺满半开区间 `[from, until)`。
///
/// 展开方式是「先展开日期、再落到各时刻」：把 [first] 归一到当天 00:00 交给
/// [expandWithinWindow] 算出该出现在窗口里的**日子**，每个日子再按
/// [timesOfDay] 生成具体时刻。这样 [rule] 的语义完全不变（`daily` 每天、
/// `weekly:1,3,5` 每周一三五、`once` 只有一天），多出来的只有「一天几格」。
///
/// 为什么不用 `expandRule(rule: 'every:8h')`：间隔规则会跨天滚，
/// 而 FUT-004 的口径是「只在当天内生成」，跨天重复交给 `daily`。
/// 两者混在一起会出现「08:00 起每 8 小时 → 明天 00:00 也算一条」，
/// 与用户看到的预览列表对不上。
List<DateTime> expandDayTimesWithinWindow({
  required String? rule,
  required DateTime first,
  required List<int> timesOfDay,
  required DateTime from,
  required DateTime until,
}) {
  if (timesOfDay.isEmpty) return const <DateTime>[];
  if (!from.isBefore(until)) return const <DateTime>[];
  final DateTime firstDay = DateTime(first.year, first.month, first.day);
  final DateTime fromDay = DateTime(from.year, from.month, from.day);
  final List<DateTime> days = expandWithinWindow(
    rule: rule,
    first: firstDay,
    from: fromDay,
    until: until,
  );
  final List<DateTime> out = <DateTime>[];
  for (final DateTime day in days) {
    for (final int m in timesOfDay) {
      final DateTime at = DateTime(
        day.year,
        day.month,
        day.day,
        m ~/ 60,
        m % 60,
      );
      if (at.isBefore(from) || !at.isBefore(until)) continue;
      out.add(at);
    }
  }
  out.sort();
  return out;
}

/// 「下一个该提醒的时刻」：严格晚于 [after] 的第一个点，没有就 null。
///
/// 完成 / 跳过都靠它推下一次。一天多个时刻时，下一个点是**同一轮的下一格**
/// （08:00 做完 → 16:00），而不是「明天同一格」—— 这正是 FUT-004 与老单点
/// 路径唯一的语义差别，所以单独抽出来，让所有调用方一致。
///
/// 窗口取 [after] 之后 400 天：`every:6m`（180 天）与 `every:180d` 都在里面，
/// 再长的规则库里没有；`once` 只有首日，天然只有 0 或 1 个点。
DateTime? nextOccurrenceAfter({
  required String? rule,
  required DateTime first,
  required List<int> timesOfDay,
  required DateTime after,
}) {
  if (timesOfDay.isEmpty) {
    // 没配多时刻：完全走老路径，行为一个字节都不许变。
    return nextDueAfter(rule: rule, dueAt: first, from: after);
  }
  final List<DateTime> points = expandDayTimesWithinWindow(
    rule: rule,
    first: first,
    timesOfDay: timesOfDay,
    from: after,
    until: after.add(const Duration(days: 400)),
  );
  for (final DateTime p in points) {
    if (p.isAfter(after)) return p;
  }
  return null;
}

