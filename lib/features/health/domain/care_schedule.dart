/// 疫苗 / 驱虫的到期判定。纯函数，不碰数据库和 Flutter。
///
/// 为什么单独抽出来：到期状态决定三处显示（列表 chip、时间轴、首页卡片），
/// 如果每处各写一遍 `nextDueAt.difference(now).inDays` 迟早会出现
/// 「列表说逾期、首页说正常」这种自相矛盾的界面。
library;

/// 到期状态。`none` 表示没设下次时间（用户没打算按周期做，不是错误）。
enum DueState { overdue, dueSoon, normal, none }

/// 默认「快到期」的提前天数。猫三联一般三年、狂犬一年、外驱一个月，
/// 提前两周提醒对三者都够用，具体天数由提醒计划的 advanceMinutes 决定。
const int kDefaultDueSoonDays = 14;

/// 到下个到期日还有几天。按**日历天**算，不是按 24 小时整除——
/// 明天 09:00 和今天 23:00 差 10 小时，但对用户来说是「明天」。
int? daysUntil({required DateTime? nextDueAt, required DateTime now}) {
  if (nextDueAt == null) return null;
  final DateTime a = DateTime(now.year, now.month, now.day);
  final DateTime b = DateTime(nextDueAt.year, nextDueAt.month, nextDueAt.day);
  return b.difference(a).inDays;
}

/// 判定状态。今天到期算 `dueSoon`（还能做），过期一秒就算 `overdue`。
DueState dueState({
  required DateTime? nextDueAt,
  required DateTime now,
  int dueSoonDays = kDefaultDueSoonDays,
}) {
  final int? days = daysUntil(nextDueAt: nextDueAt, now: now);
  if (days == null) return DueState.none;
  if (days < 0) return DueState.overdue;
  if (days <= dueSoonDays) return DueState.dueSoon;
  return DueState.normal;
}

/// 给人看的短句：`已过 48 天` / `就是今天` / `还有 3 天` / `2027-10-03`。
/// 超过一年不再换算成天数，直接给日期——「还有 332 天」没人算得过来。
String dueLabel({required DateTime? nextDueAt, required DateTime now}) {
  final int? days = daysUntil(nextDueAt: nextDueAt, now: now);
  if (days == null) return '未设定';
  if (days < 0) return '已过 ${-days} 天';
  if (days == 0) return '就是今天';
  if (days == 1) return '明天';
  if (days <= 60) return '还有 $days 天';
  return formatDate(nextDueAt!);
}

/// `2027-10-03`。项目里没有 intl 的全局初始化，手写比引依赖省事。
String formatDate(DateTime d) {
  final String m = d.month.toString().padLeft(2, '0');
  final String day = d.day.toString().padLeft(2, '0');
  return '${d.year}-$m-$day';
}

/// 疫苗的接种周期没有国标，只能按说明书与兽医建议。这里给出常见默认值
/// 仅用于「新建时预填下次日期」，界面上必须写清「以说明书为准」。
int? suggestedIntervalDays(String vaccineName) {
  final String n = vaccineName.replaceAll(' ', '');
  if (n.contains('狂犬')) return 365;
  if (n.contains('猫三联') || n.contains('FVRCP')) return 365;
  if (n.contains('犬四联') || n.contains('犬八联') || n.contains('DHPP')) {
    return 365;
  }
  if (n.contains('传染性支气管炎') || n.contains('杯状')) return 365;
  return null;
}

/// 驱虫周期的常见默认值，同样只用于预填。
int? suggestedDewormIntervalDays(String kind) {
  if (kind == 'external') return 30;
  if (kind == 'internal') return 90;
  return null;
}
