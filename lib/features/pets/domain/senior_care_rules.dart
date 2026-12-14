import 'senior_status.dart';

/// FUT-001 老年管理的频次口径（业主 Sophia 2026-11-23 签收）。
///
/// 全部是纯函数：不读库、不看时区、不依赖 Flutter，边界值可以直接在单测里钉。
///
/// 口径来源：AAHA 2023 生命阶段指南 / AAFP 2021 老年猫指南 / AVMA 老年宠物
/// 照护建议 / Cornell 猫科健康中心资料（调研报告在 Novi 处）。本项目只落地
/// 「提醒频次」与「观察提示」，不做诊断、不打分。

// ---------------------------------------------------------------------------
// 一、体检频次
// ---------------------------------------------------------------------------

/// 猫「高龄」的界：满 15 岁（180 个月）。到了这一档体检从半年加密到四个月。
const int kCatVeryOldMonths = 180;

/// 常规老年体检间隔（月）。
const int kSeniorCheckupMonths = 6;

/// 猫满 15 岁之后的体检间隔（月）。
const int kCatVeryOldCheckupMonths = 4;

/// 体检间隔（月）。非老年返回 null —— 不给年轻宠物排体检计划。
///
/// 边界按**整月**判：14 岁 11 个月（179 个月）仍是 6 个月；满 180 个月才转 4 个月。
int? checkupIntervalMonths({
  required String species,
  String? sizeTier,
  required int ageMonths,
}) {
  if (ageMonths < 0) return null;
  final bool senior = isSeniorAtMonths(
    species: species,
    sizeTier: sizeTier,
    ageMonths: ageMonths,
  );
  if (!senior) return null;
  if (species == 'cat' && ageMonths >= kCatVeryOldMonths) {
    return kCatVeryOldCheckupMonths;
  }
  return kSeniorCheckupMonths;
}

/// 体检提醒的重复规则。`every:Nm` 在 repeat_rule.dart 里按 30 天近似，
/// 所以 6 个月 = 180 天、4 个月 = 120 天；界面上要写「约」。
String? checkupRepeatRule({
  required String species,
  String? sizeTier,
  required int ageMonths,
}) {
  final int? months = checkupIntervalMonths(
    species: species,
    sizeTier: sizeTier,
    ageMonths: ageMonths,
  );
  return months == null ? null : 'every:${months}m';
}

// ---------------------------------------------------------------------------
// 二、称重频次与体重变化
// ---------------------------------------------------------------------------

/// 老年宠物的称重间隔（天）：两周。
const int kSeniorWeighIntervalDays = 14;

/// 参考体重的取样窗口（天）：找不到「上一次」时，退到这个窗口里最早的一条。
const int kWeightReferenceWindowDays = 90;

/// 变化阈值：达到 5% 出提醒，达到 10% 出强提醒（严格 `>=`，4.9% 不提示）。
const double kWeightNoticePercent = 5.0;

/// 变化阈值：强提醒。
const double kWeightStrongPercent = 10.0;

/// 称重节奏的附加提示。**只提示，不改周期** —— 周期始终是两周一次。
enum WeighCadenceHint {
  /// 不额外提示。
  none,

  /// 可考虑每周称一次（满 15 岁，或近期呈下降趋势）。
  weeklySuggested,
}

/// 一条体重样本（只取判定需要的两项，避免把 drift 的行类型带进纯函数）。
class WeightSample {
  const WeightSample({required this.grams, required this.measuredAtMs});

  final int grams;
  final int measuredAtMs;
}

/// 参考体重取法（写死在这里，避免各处自己解释）：
///
/// 1. 序列里**最近一次之前的那一条**（即倒数第二条）—— 这是「上一次」；
/// 2. 不足两条时，取 `[now - 90 天, 最近一次)` 窗口内**最早**的一条 —— 用基线比；
/// 3. 都没有则返回 null，调用方不要出变化提示（绝不拿 0 或当前值凑）。
///
/// [series] 必须按 `measuredAtMs` 升序。
int? pickReferenceWeightGrams({
  required List<WeightSample> series,
  required DateTime now,
}) {
  if (series.length < 2) return null;
  final WeightSample latest = series.last;
  final int windowStartMs = now
      .subtract(const Duration(days: kWeightReferenceWindowDays))
      .millisecondsSinceEpoch;
  final List<WeightSample> earlier = series
      .where((WeightSample s) => s.measuredAtMs < latest.measuredAtMs)
      .toList();
  if (earlier.isEmpty) return null;
  for (final WeightSample s in earlier.reversed) {
    // 从最近往前找第一条落在窗口内的：就是「上一次」。
    if (s.measuredAtMs >= windowStartMs) return s.grams;
  }
  // 窗口内没有更早的记录 → 退到有记录的最早一条（当作基线）。
  return earlier.first.grams;
}

/// 体重变化的严重度。
enum WeightChangeLevel {
  /// 无变化提示（含数据不足）。
  none,

  /// 达到 5%：提醒。
  notice,

  /// 达到 10%：强提醒。
  strong,
}

/// 变化方向。
enum WeightChangeDirection { unknown, down, up, flat }

/// 一次体重变化的判定结果。
class WeightChange {
  const WeightChange({
    required this.level,
    required this.direction,
    required this.percent,
    required this.latestGrams,
    required this.referenceGrams,
  });

  final WeightChangeLevel level;
  final WeightChangeDirection direction;

  /// 相对参考体重的百分比，带符号（下降为负）。数据不足时为 null。
  final double? percent;
  final int? latestGrams;
  final int? referenceGrams;

  /// 是否值得在界面上提一句。
  bool get hasSignal => level != WeightChangeLevel.none;

  /// 给人看的一句话；`none` 时返回 null，调用方不要渲染空行。
  String? get text {
    final double? p = percent;
    if (p == null) return null;
    final String pct = '${p.abs().toStringAsFixed(1)}%';
    switch (level) {
      case WeightChangeLevel.none:
        return null;
      case WeightChangeLevel.notice:
        return direction == WeightChangeDirection.down
            ? '比上次轻了 $pct，留意饮食与精神'
            : '比上次重了 $pct，留意水肿与体重增长';
      case WeightChangeLevel.strong:
        return direction == WeightChangeDirection.down
            ? '比上次轻了 $pct，建议尽快就诊'
            : '比上次重了 $pct，建议尽快就诊';
    }
  }
}

/// 判定体重变化。数据不足一律 `none`（不猜）。
///
/// 边界：`percent.abs() >= 10` → strong；`>= 5` → notice；`4.9` → none。
WeightChange assessWeightChange({
  required int? latestGrams,
  required int? referenceGrams,
}) {
  if (latestGrams == null ||
      referenceGrams == null ||
      referenceGrams <= 0 ||
      latestGrams <= 0) {
    return WeightChange(
      level: WeightChangeLevel.none,
      direction: WeightChangeDirection.unknown,
      percent: null,
      latestGrams: latestGrams,
      referenceGrams: referenceGrams,
    );
  }
  final double percent =
      (latestGrams - referenceGrams) / referenceGrams * 100;
  final double abs = percent.abs();
  final WeightChangeLevel level = abs >= kWeightStrongPercent
      ? WeightChangeLevel.strong
      : abs >= kWeightNoticePercent
          ? WeightChangeLevel.notice
          : WeightChangeLevel.none;
  final WeightChangeDirection direction = abs < 0.05
      ? WeightChangeDirection.flat
      : percent < 0
          ? WeightChangeDirection.down
          : WeightChangeDirection.up;
  return WeightChange(
    level: level,
    direction: direction,
    percent: percent,
    latestGrams: latestGrams,
    referenceGrams: referenceGrams,
  );
}

/// 称重节奏提示：满 15 岁，或近期下降（[trendPercent] <= -5）→ 建议每周。
///
/// 注意：**不写回计划的 repeatRule**，只是界面上一句话。业主口径是「只提示
/// 不强制改周期」，所以周期永远是两周。
WeighCadenceHint weighCadenceHint({
  required String species,
  required bool isSenior,
  required int ageMonths,
  double? trendPercent,
}) {
  if (!isSenior) return WeighCadenceHint.none;
  final bool veryOld = species == 'cat' && ageMonths >= kCatVeryOldMonths;
  final bool veryOldDog = species == 'dog' && ageMonths >= kCatVeryOldMonths;
  final bool trendingDown = trendPercent != null &&
      trendPercent <= -kWeightNoticePercent;
  if (veryOld || veryOldDog || trendingDown) {
    return WeighCadenceHint.weeklySuggested;
  }
  return WeighCadenceHint.none;
}

// ---------------------------------------------------------------------------
// 三 / 四、问卷到期判定
// ---------------------------------------------------------------------------

/// 关节（活动能力）问卷：每月一次。
const int kJointCheckInIntervalDays = 30;

/// 认知问卷：每 6 个月一次（按 180 天）。
const int kCognitiveCheckInIntervalDays = 180;

/// 问卷是否到期。从未做过 → 到期；否则 `now - last >= intervalDays` 才到期。
///
/// 用日历天而不是 24 小时整除：跨月做一次（例如 31 天的月）不会因为差一小时
/// 被判成「还没到」。
bool isCheckInDue({
  required int? lastTakenAtMs,
  required int intervalDays,
  required DateTime now,
}) {
  if (lastTakenAtMs == null) return true;
  final DateTime last = DateTime.fromMillisecondsSinceEpoch(lastTakenAtMs);
  final DateTime a = DateTime(last.year, last.month, last.day);
  final DateTime b = DateTime(now.year, now.month, now.day);
  return b.difference(a).inDays >= intervalDays;
}

/// 按当前状态算出「还差几天到期」，负值表示已过期。从未做过返回 null。
int? daysUntilCheckIn({
  required int? lastTakenAtMs,
  required int intervalDays,
  required DateTime now,
}) {
  if (lastTakenAtMs == null) return null;
  final DateTime last = DateTime.fromMillisecondsSinceEpoch(lastTakenAtMs);
  final DateTime a = DateTime(last.year, last.month, last.day);
  final DateTime b = DateTime(now.year, now.month, now.day);
  return intervalDays - b.difference(a).inDays;
}

/// 计划 kind 常量 —— 与 `plans.kind` 落库值一一对应，改这里等于改数据。
class SeniorPlanKind {
  /// 全面体检。
  static const String checkup = 'checkup';

  /// 称重（复用既有 'weigh'，提醒页已有「称重」文案）。
  static const String weigh = 'weigh';

  /// 关节 / 活动能力问卷。
  static const String jointCheckIn = 'joint_checkin';

  /// 认知问卷。
  static const String cognitiveCheckIn = 'cognitive_checkin';

  /// 老年专区会种下的全部 kind。
  static const List<String> all = <String>[
    checkup,
    weigh,
    jointCheckIn,
    cognitiveCheckIn,
  ];
}
