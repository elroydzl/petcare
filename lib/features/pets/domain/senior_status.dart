import 'size_tier.dart';

/// 宠物是否已进入老年期（FUT-001 的触发条件）。
///
/// 阈值来自 PRD §10 A2 的体型分档：犬 超小 11 / 小 10 / 中 9 / 大 7 / 巨型 6 岁，
/// 猫统一 >10 岁。档位是自动推算的（品种表或体重），用户看不到也不能改。
///
/// 判定失败一律返回 false —— 没有生日、没有档位、非犬猫，都不猜：
/// 老年标识宁可晚显示，也不能给年轻犬贴上「老年」二字。
bool isSeniorPet({
  required String species,
  String? sizeTier,
  int? birthDateMs,
  DateTime? now,
}) {
  if (birthDateMs == null) return false;
  final DateTime birth = DateTime.fromMillisecondsSinceEpoch(birthDateMs);
  final DateTime ref = now ?? DateTime.now();
  int months = (ref.year - birth.year) * 12 + (ref.month - birth.month);
  if (ref.day < birth.day) months -= 1;
  return isSeniorAtMonths(species: species, sizeTier: sizeTier, ageMonths: months);
}

/// 同上，但直接给月龄 —— 频次规则（`senior_care_rules.dart`）按整月判边界，
/// 不想为了一个布尔值再造一个 DateTime。
///
/// 非犬猫、或犬没有体型档，一律 false：老年标识宁可晚显示。
bool isSeniorAtMonths({
  required String species,
  String? sizeTier,
  required int ageMonths,
}) {
  if (ageMonths < 0) return false;
  final int? thresholdMonths = seniorThresholdMonths(
    species: species,
    tier: sizeTierFromStorage(sizeTier),
  );
  if (thresholdMonths == null) return false;
  return ageMonths >= thresholdMonths;
}

/// 标识文案。首页卡片与档案页共用同一个词，避免两处叫法不一样。
const String seniorBadgeLabel = '老年';

/// 老年期提示的正文（首页一行说明）。
///
/// 频次口径已在 2026-11-23 由业主签收，落在 `senior_care_rules.dart`
/// （体检 6 个月 / 猫满 15 岁 4 个月、称重两周、关节问卷每月、认知问卷半年）。
/// 这一行仍然只说方向、不带数字：它是首页的一条提示，具体到期的日子在
/// 「老年专区」里按宠物自己的记录算，写死在这里只会跟实际不符。
String seniorCareHint(String petName) =>
    '$petName 已进入老年期。建议加密体检，并留意关节、口腔、体重与行为变化。';
