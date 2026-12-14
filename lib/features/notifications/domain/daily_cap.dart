/// 单宠物单日通知上限，以及「连续忽略 3 次降级为应用内待办」的判定。
///
/// 纯函数 + 不可变状态对象，不 import flutter / drift / dart:io。
/// 计数状态本身由 data 层的 NotificationStateStore 落到 UiPrefs，这里只管算术。
library;

import 'notification_plan.dart';

/// 单宠物单日最多投递的通知条数。
const int dailyNotificationCap = 3;

/// 连续忽略达到这个次数就不再发系统通知，降级为应用内待办。
const int ignoreStreakThreshold = 3;

/// 计数键：`宠物id|yyyy-MM-dd`。petId 为空时归到 `-` 组，不会和真宠物混。
String dailyCapKey({required String? petId, required DateTime day}) {
  final String p = (petId == null || petId.isEmpty) ? '-' : petId;
  final String m = day.month.toString().padLeft(2, '0');
  final String d = day.day.toString().padLeft(2, '0');
  return '$p|${day.year}-$m-$d';
}

/// 「按宠物 × 日期」累加的投递计数，不可变，每次投递返回新实例。
class DailyCapState {
  const DailyCapState([this.counts = const <String, int>{}]);

  final Map<String, int> counts;

  int countFor({required String? petId, required DateTime day}) {
    return counts[dailyCapKey(petId: petId, day: day)] ?? 0;
  }

  /// 这一条还能不能发。
  bool canDeliver({required String? petId, required DateTime day}) {
    return countFor(petId: petId, day: day) < dailyNotificationCap;
  }

  /// 记一次投递；已经到上限时原样返回，不递增。
  DailyCapState consume({required String? petId, required DateTime day}) {
    final String key = dailyCapKey(petId: petId, day: day);
    final int current = counts[key] ?? 0;
    if (current >= dailyNotificationCap) return this;
    return DailyCapState(<String, int>{...counts, key: current + 1});
  }

  /// 只保留当天的键，防止 UiPrefs 里的状态无限增长。
  DailyCapState prunedTo(DateTime day) {
    final String suffix = dailyCapKey(petId: null, day: day).split('|').last;
    return DailyCapState(<String, int>{
      for (final MapEntry<String, int> e in counts.entries)
        if (e.key.endsWith('|$suffix')) e.key: e.value,
    });
  }
}

/// 上游聚合结果：保留下来的计划 + 因为超限被丢弃的计划。
class DailyCapResult {
  const DailyCapResult({
    required this.kept,
    required this.dropped,
    required this.state,
  });

  final List<NotificationPlan> kept;
  final List<NotificationPlan> dropped;

  /// 本次过滤之后的计数状态，调用方负责持久化。
  final DailyCapState state;

  int get droppedCount => dropped.length;
}

/// 按「宠物 × 当天」过滤一批计划。
///
/// - 输入顺序即投递优先级（调用方应已按时间升序排好）；
/// - [seedCounts] 是本次 App 生命周期之前的当天已投递数，跨启动也守上限；
/// - 同一条计划（同 id）重复出现时只算一次，避免聚合并发时重复计数。
DailyCapResult applyDailyCap({
  required List<NotificationPlan> plans,
  DailyCapState seed = const DailyCapState(),
}) {
  DailyCapState state = seed;
  final List<NotificationPlan> kept = <NotificationPlan>[];
  final List<NotificationPlan> dropped = <NotificationPlan>[];
  final Set<int> seen = <int>{};

  for (final NotificationPlan plan in plans) {
    if (!seen.add(plan.notificationId)) continue;
    final DateTime day = plan.scheduledAt;
    if (state.canDeliver(petId: plan.petId, day: day)) {
      state = state.consume(petId: plan.petId, day: day);
      kept.add(plan);
    } else {
      dropped.add(plan);
    }
  }

  return DailyCapResult(kept: kept, dropped: dropped, state: state);
}

/// 连续忽略够多次就该降级成应用内待办（不再发系统通知）。
bool shouldDegradeToInApp(int ignoreStreak) => ignoreStreak >= ignoreStreakThreshold;

/// 忽略一次之后的连击数；完成/跳过会把连击清零（由调用方传 0）。
int nextIgnoreStreak(int current) => current + 1;
