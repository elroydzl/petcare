/// 重复规则：只支持「够用且能算准」的几种，格式故意保持字符串可读。
///
/// 存储形态（plans.repeatRule / prescriptions.repeatRule）：
///   null / 'once'     一次性，做完即结束
///   'daily'           每天
///   'weekly:1,3,5'    ISO 周几（1=周一 … 7=周日）
///   'every:Nd'        每 N 天
///   'every:Nw'        每 N 周
///   'every:Nm'        每 N 月（按 30 天近似，界面上要写清楚）
///   'every:Nh'        每 N 小时（v5 新增，用药计划「每隔一段时间」用）
///
/// `every:Nh` 不需要任何跨日归一化：`DateTime.add(Duration(hours: 8))` 本身
/// 就会正确滚到第二天，时:分保持不变。以前那种「23:00 顺延到次日 07:00」
/// 的归一化是投递时刻的事（A1 已删），与这里的规则展开无关。
///
/// 注意：`expandRule` 的 `count` 语义是「展开 N 次」，不是「展开 N 天」。
/// `every:8h` 展开 8 次只覆盖 64 小时 —— 需要按时间窗展开的调用方
/// （例如 DoseScheduler 预生成 14 天）必须自己写循环，不要复用 `expandRule`。
///
/// 这里只做纯计算：不读库、不看时区、不依赖 Flutter。
library;

const int _dayMs = 24 * 60 * 60 * 1000;

/// 把规则解析成「下一次该在什么时候」，无法解析或不重复返回 null。
///
/// [from] 是「刚刚做完」的时刻，[dueAt] 是原来那一剂的计划时刻。
/// 用 dueAt 而不是 from 作为基准，避免用户晚点三天才打卡就把节奏整体推后。
DateTime? nextDueAfter({
  required String? rule,
  required DateTime dueAt,
  DateTime? from,
}) {
  final String? r = rule?.trim().toLowerCase();
  if (r == null || r.isEmpty || r == 'once') return null;
  final DateTime base = dueAt;

  if (r == 'daily') return base.add(const Duration(days: 1));

  if (r.startsWith('weekly:')) {
    final List<int> days = <int>[];
    for (final String part in r.substring(7).split(',')) {
      final int? d = int.tryParse(part.trim());
      if (d != null && d >= 1 && d <= 7) days.add(d);
    }
    if (days.isEmpty) return null;
    // 从 base 的次日开始找，最多找 7 天。
    for (int i = 1; i <= 7; i++) {
      final DateTime candidate = base.add(Duration(days: i));
      if (days.contains(candidate.weekday)) return candidate;
    }
    return null;
  }

  if (r.startsWith('every:')) {
    final String spec = r.substring(6);
    if (spec.length < 2) return null;
    final String unit = spec.substring(spec.length - 1);
    final int? n = int.tryParse(spec.substring(0, spec.length - 1));
    if (n == null || n <= 0) return null;
    switch (unit) {
      case 'h':
        return base.add(Duration(hours: n));
      case 'd':
        return base.add(Duration(days: n));
      case 'w':
        return base.add(Duration(days: 7 * n));
      case 'm':
        return base.add(Duration(days: 30 * n));
    }
  }
  return null;
}

/// 给界面用的人话说明。解析不了就原样回显，不猜。
String describeRepeatRule(String? rule) {
  final String? r = rule?.trim().toLowerCase();
  if (r == null || r.isEmpty || r == 'once') return '一次性';
  if (r == 'daily') return '每天';
  if (r.startsWith('weekly:')) {
    const List<String> names = <String>['一', '二', '三', '四', '五', '六', '日'];
    final List<int> days = <int>[];
    for (final String part in r.substring(7).split(',')) {
      final int? d = int.tryParse(part.trim());
      if (d != null && d >= 1 && d <= 7) days.add(d);
    }
    if (days.isEmpty) return rule!;
    days.sort();
    return '每周${days.map((int d) => names[d - 1]).join('、')}';
  }
  if (r.startsWith('every:')) {
    final String spec = r.substring(6);
    if (spec.length < 2) return rule!;
    final String unit = spec.substring(spec.length - 1);
    final String n = spec.substring(0, spec.length - 1);
    switch (unit) {
      case 'h':
        return '每 $n 小时';
      case 'd':
        return '每 $n 天';
      case 'w':
        return '每 $n 周';
      case 'm':
        return '每 $n 个月（按 30 天算）';
    }
  }
  return rule!;
}

/// 规则是否合法。表单保存前用它拦一下，避免写进库里算不出来。
bool isValidRepeatRule(String? rule) {
  final String? r = rule?.trim().toLowerCase();
  if (r == null || r.isEmpty) return true;
  if (r == 'once' || r == 'daily') return true;
  if (r.startsWith('weekly:')) {
    for (final String part in r.substring(7).split(',')) {
      final int? d = int.tryParse(part.trim());
      if (d == null || d < 1 || d > 7) return false;
    }
    return r.substring(7).trim().isNotEmpty;
  }
  if (r.startsWith('every:')) {
    final String spec = r.substring(6);
    if (spec.length < 2) return false;
    final int? n = int.tryParse(spec.substring(0, spec.length - 1));
    if (n == null || n <= 0) return false;
    return spec.endsWith('h') ||
        spec.endsWith('d') ||
        spec.endsWith('w') ||
        spec.endsWith('m');
  }
  return false;
}

/// 距今天数：今天为 0，逾期为负数，明天为 1。
int daysFromToday(DateTime due, DateTime now) {
  final DateTime d0 = DateTime(now.year, now.month, now.day);
  final DateTime d1 = DateTime(due.year, due.month, due.day);
  return d1.difference(d0).inDays;
}

/// 「今天 / 明天 / 逾期 2 天 / 3 天后」这类短标签。
String dueLabel(DateTime due, DateTime now) {
  final int days = daysFromToday(due, now);
  if (days < 0) return '逾期 ${-days} 天';
  if (days == 0) return '今天';
  if (days == 1) return '明天';
  if (days <= 7) return '$days 天后';
  return '${due.month} 月 ${due.day} 日';
}

/// 同一天内是否是过去时刻（用来把「今天 08:00 但还没做」标成已过期）。
bool isPastMoment(DateTime due, DateTime now) => due.isBefore(now);

/// 供测试与调试：把一个基准时刻按规则展开 n 次。
List<DateTime> expandRule({
  required String? rule,
  required DateTime first,
  int count = 5,
}) {
  final List<DateTime> out = <DateTime>[first];
  DateTime cursor = first;
  for (int i = 1; i < count; i++) {
    final DateTime? next = nextDueAfter(rule: rule, dueAt: cursor);
    if (next == null) break;
    out.add(next);
    cursor = next;
  }
  return out;
}

/// 把一个基准时刻按规则展开，只保留落在半开区间 `[from, until)` 内的点。
///
/// 与 [expandRule] 的区别（这不是同一件事，别混用）：
/// - [expandRule] 的 `count` 是「展开几个点」，与窗口无关。`every:6h` 展开 8 次
///   只覆盖 2 天，用它排 7 天提醒会静默丢掉后 5 天。
/// - 本函数按**时间窗**展开：点数由窗口长度与规则间隔算出，7 天窗口一定铺满。
///
/// 为什么还要「跳到窗口起点」而不是从 [first] 一路走过去：feed 计划的
/// `next_due_at` 可能是很久以前（用户没打卡、或计划建好一直没动过），
/// `every:1h` 从 30 天前走 720 步才到窗口边缘 —— 旧实现用 `i < 512` 兜底，
/// 于是走不到窗口就撞上限，一条提醒都不生成。这里先算需要跳几步再开始收集，
/// 无论 [first] 多久远，代价都只与窗口内的点数成正比。
///
/// 返回升序列表，一定在 `[from, until)` 内。
List<DateTime> expandWithinWindow({
  required String? rule,
  required DateTime first,
  required DateTime from,
  required DateTime until,
}) {
  final String? r = rule?.trim().toLowerCase();
  if (!from.isBefore(until)) return const <DateTime>[];

  // 不重复 / 无法解析：只有 first 自己可能是候选点。
  if (r == null || r.isEmpty || r == 'once') {
    return !first.isBefore(from) && first.isBefore(until)
        ? <DateTime>[first]
        : const <DateTime>[];
  }

  // 等间隔规则（daily / every:N{X}）：步长恒定，可以直接算跳到第几步。
  final DateTime? stepEnd = nextDueAfter(rule: r, dueAt: first);
  final bool constantStep = r == 'daily' || r.startsWith('every:');
  if (constantStep && stepEnd != null) {
    final int stepMs = stepEnd.difference(first).inMilliseconds;
    if (stepMs <= 0) return const <DateTime>[];
    int index = 0;
    if (first.isBefore(from)) {
      final int gapMs = from.difference(first).inMilliseconds;
      // 向上取整：跳过所有仍早于 from 的点，落到第一个 >= from 的位置。
      index = (gapMs + stepMs - 1) ~/ stepMs;
    }
    final List<DateTime> out = <DateTime>[];
    // 次数由「窗口剩余长度 / 步长」算出，不再有写死的 512：
    // 7 天 / 1 小时的极端规则也就是 168 个点。
    final DateTime start = first.add(Duration(milliseconds: stepMs * index));
    if (!start.isBefore(until)) return const <DateTime>[];
    final int total =
        (until.difference(start).inMilliseconds + stepMs - 1) ~/ stepMs;
    for (int k = 0; k < total; k++) {
      out.add(start.add(Duration(milliseconds: stepMs * k)));
    }
    return out;
  }

  // weekly:N：7 天为周期，先按整周跳到 from 附近再逐步走，避免从很久以前慢慢爬。
  DateTime cursor = first;
  if (cursor.isBefore(from)) {
    final int weeks = from.difference(cursor).inDays ~/ 7;
    if (weeks > 0) cursor = cursor.add(Duration(days: 7 * weeks));
  }
  final List<DateTime> out = <DateTime>[];
  // 一个 7 天周期内最多命中一次的规则，走到 until 只需不超过「窗口天数 + 8」步。
  final int guard = until.difference(from).inDays + 8;
  for (int i = 0; i <= guard; i++) {
    if (!cursor.isBefore(until)) break;
    if (!cursor.isBefore(from)) out.add(cursor);
    final DateTime? next = nextDueAfter(rule: r, dueAt: cursor);
    if (next == null) break;
    cursor = next;
  }
  return out;
}

/// 只用于每天近似的一个常量，避免别处再写死 30。
Duration monthApprox(int n) => Duration(milliseconds: _dayMs * 30 * n);
