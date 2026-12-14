/// 用药排程的日期展开（纯函数）。
///
/// 设计约束：
/// 1. 纯 Dart：不 import Flutter / Drift / IO / `AppDatabase`。
///    入参只有 `DateTime` 与 `int`，出参只有 `List<DateTime>` —— 便于穷举测试，
///    也让 DoseScheduler 能在不碰数据库类型的前提下被单独验证。
/// 2. **不复用 `repeat_rule.dart` 的 `expandRule`。** 它的 `count` 语义是
///    「展开几个点」（`reminder_sync.dart` 以 `count: 8` 调用它来排提醒），
///    而这里要的是「展开到某个时间边界」。两者混用会埋一个很安静的坑：
///    `every:8h` × `count: 8` 只覆盖 64 小时，第 3 天之后就没有点了，
///    但代码看上去完全正常。所以本文件自己写循环，不接受 `count` 这个参数。
/// 3. 所有区间一律 **半开** `[from, to)`。这是这类展开函数唯一不会重复计数的
///    写法：相邻两天 `[d0, d1)` 与 `[d1, d2)` 拼起来既不重叠也不留缝。
library;

/// 槽序号偏移的单位：**1 毫秒**。
///
/// 同一天的第 i 个槽位，`scheduledAt` = 当日 00:00 + i 毫秒。
/// 为什么必须给同一天的多个槽位不同的 `scheduledAt`：`medication_doses` 上有
/// `UNIQUE (medication_id, scheduled_at)`，若同一天 N 次都写同一个 00:00，
/// 只能落进去一行。
///
/// 为什么是毫秒而不是分钟：毫秒偏移在 `doseDayAnchorOf` 抹掉之后完全不可见，
/// 而分钟偏移一旦某个调用点漏了 `doseDayAnchorOf`，`00:03` 就会显示成
/// 「凌晨 0 点 3 分吃药」—— 用户会以为那是个真时刻。**毫秒是最小可见性单位。**
const Duration _slotStride = Duration(milliseconds: 1);

/// 展开 daily / weekly 处方：返回 `[from, to)` 内所有「日期锚点 + 槽序号毫秒」。
///
/// 语义（见 PRD §12.5）：daily 与 weekly **不预设时刻、不产生定时推送**。
/// 因此每个槽位的 `scheduledAt` 只承担两个职责：
/// - 当日 00:00 表示「这是哪一天」；
/// - 加上的 0/1/2… 毫秒表示「这是当天的第几个槽位」（避开 UNIQUE 约束）。
/// 真实服药时刻不落库，由 UI 展示时自行说明。
///
/// [weekdays] 用 Dart 的 `DateTime.weekday` 口径：1=周一 … 7=周日。
/// daily 传 `{1,2,3,4,5,6,7}`。
///
/// [timesPerDay] 是当天槽位数；`<= 0` 或 [weekdays] 为空时返回空表。
///
/// **调用方注意**：本函数严格按 `[from, to)` 过滤，不替调用方做归一化。
/// 若希望处方首日也纳入，请把 [from] 归一到当日 00:00 再传进来
/// （例如 `DateTime(from.year, from.month, from.day)`）；直接传 `08:00`
/// 会让首日三个锚点（00:00:00.000/.001/.002）全部早于 `from` 而被排除。
List<DateTime> expandDailyAnchors({
  required DateTime from,
  required DateTime to,
  required Set<int> weekdays,
  required int timesPerDay,
}) {
  if (timesPerDay <= 0 || weekdays.isEmpty || !from.isBefore(to)) {
    return const <DateTime>[];
  }

  final List<DateTime> out = <DateTime>[];
  // 游标从 from 所在日的 00:00 起步：锚点必须落在整日边界上，
  // 直接拿 from 当游标会把 08:00 这类时刻带进循环，锚点就不再是锚点了。
  DateTime day = DateTime(from.year, from.month, from.day);
  while (day.isBefore(to)) {
    if (weekdays.contains(day.weekday)) {
      for (int slot = 0; slot < timesPerDay; slot++) {
        final DateTime at = day.add(_slotStride * slot);
        if (!at.isBefore(from) && at.isBefore(to)) {
          out.add(at);
        }
      }
    }
    // 用「日 + 1」构造而不是 add(Duration(days: 1))：前者保持本地日期边界，
    // 后者在有夏令时的时区会把 00:00 漂成 23:00 或 01:00。
    day = DateTime(day.year, day.month, day.day + 1);
  }
  return out;
}

/// 展开 interval 处方：返回 `[from, to)` 内按 [everyHours] 真实展开的时刻。
///
/// 与 daily/weekly 不同，interval 的 `scheduledAt` 是**真实时刻**，会产生定时推送。
///
/// [firstDose] 是展开原点（首剂时刻），**不是** [from]。
///
/// **最容易错的地方**：当 [firstDose] 早于 [from] 时，只把序号向前推到第一个
/// `>= from` 的位置，绝不把原点搬到 [from]。反例：
/// ```
/// firstDose = 08:00, everyHours = 8, from = 次日 10:00
/// 正确：08/16/00/08/16 → 对齐后首个 >= 次日10:00 的是 次日16:00
/// 错误：从 from 重新起算 → 10:00 / 18:00 / 02:00   ← 首剂时刻被丢了
/// ```
/// 这种错误只在第二天之后才显形，第一天的用例全绿，所以必须单独测。
///
/// 步进用绝对时长（`Duration(hours:)`），跨夏令时会把本地钟点推移 1 小时。
/// 这是 interval 的正确语义：用户要的是「每 8 小时一次」的真实间隔，
/// 不是「每天固定在 8 点」。中国无夏令时，当前不受影响。
List<DateTime> expandInterval({
  required DateTime from,
  required DateTime to,
  required int everyHours,
  required DateTime firstDose,
}) {
  if (everyHours <= 0 || !from.isBefore(to)) {
    return const <DateTime>[];
  }

  final Duration step = Duration(hours: everyHours);
  int index = 0;
  if (firstDose.isBefore(from)) {
    final int gapMs = from.difference(firstDose).inMilliseconds;
    final int stepMs = step.inMilliseconds;
    // 向上取整：跳过所有仍早于 from 的序号，落到第一个 >= from 的位置。
    index = (gapMs + stepMs - 1) ~/ stepMs;
  }

  final List<DateTime> out = <DateTime>[];
  // 用 firstDose + step * k 而不是逐次 add：一次乘法就锁死第 k 个点，
  // 不会因为累加误差让「第 20 个点差 1 毫秒」这种问题在长窗口里发酵。
  for (int k = index;; k++) {
    final DateTime at = firstDose.add(step * k);
    if (!at.isBefore(to)) {
      break;
    }
    if (!at.isBefore(from)) {
      out.add(at);
    }
  }
  return out;
}

/// 从 `scheduledAt` 抹掉槽序号，取回当日 00:00。
///
/// `00:00:02` → 当日 `00:00:00`（抹掉第 3 个槽位的偏移）；
/// `08:00` → 当日 `00:00:00`（interval 的真实时刻也归到日期，用于按日分组）。
DateTime doseDayAnchorOf(DateTime scheduledAt) =>
    DateTime(scheduledAt.year, scheduledAt.month, scheduledAt.day);
