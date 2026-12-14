import 'compute_feeding.dart';

/// 喂食量的显示单位。
///
/// 用户的实际习惯是"按克喂"：称 30 g 比算 124 kcal 容易得多。
/// 但每袋粮热量不同、混喂要折算、减重期要控热量 —— 所以两种单位都得有，
/// 且必须能一键互换，而不是让用户自己做除法。
enum FeedUnit { gram, kcal }

/// 一次喂食展示的全部文案与数值。
///
/// 这个类是纯数据：UI 只负责摆放，不做任何换算 —— 换算是可能出错的地方，
/// 出错就要能单测。
class FeedingDisplay {
  const FeedingDisplay({
    required this.unit,
    required this.primaryLow,
    required this.primaryHigh,
    required this.primaryLabel,
    required this.toggleLabel,
    required this.toggleEnabled,
    this.secondaryLow,
    this.secondaryHigh,
    this.secondaryLabel,
    this.hint,
    this.perMealLow,
    this.perMealHigh,
    this.perMealUnitLabel,
  });

  /// 当前主单位。
  final FeedUnit unit;

  final double primaryLow;
  final double primaryHigh;

  /// 例如 'g / 天' 或 'kcal / 天'
  final String primaryLabel;

  /// 按钮/勾选框文案：'换算为千卡' 或 '换算为克'
  final String toggleLabel;

  /// 没有热量密度时无法按克显示，切换按钮置灰。
  final bool toggleEnabled;

  final double? secondaryLow;
  final double? secondaryHigh;
  final String? secondaryLabel;

  final double? perMealLow;
  final double? perMealHigh;
  final String? perMealUnitLabel;

  /// 为什么不能切换 / 为什么要按克 —— 一句话解释，不弹窗。
  final String? hint;

  String get primaryRangeText => '${_fmt(primaryLow)}–${_fmt(primaryHigh)}';

  String? get secondaryRangeText => secondaryLow == null
      ? null
      : '${_fmt(secondaryLow!)}–${_fmt(secondaryHigh!)}';
}

/// 把计算结果转成某个单位下的展示。
///
/// [preferredUnit] 是用户上次的选择（存在 ui_prefs 里），
/// 但没有热量密度时会被强制回落到千卡 —— 不能显示一个算不出来的克数。
FeedingDisplay buildFeedingDisplay(
  FeedingResult result, {
  FeedUnit preferredUnit = FeedUnit.gram,
  int mealsPerDay = 2,
}) {
  final bool canShowGram = result.hasGrams;

  if (!canShowGram) {
    // 只有千卡可用：主显示千卡，切换按钮禁用并说明原因。
    return FeedingDisplay(
      unit: FeedUnit.kcal,
      primaryLow: result.kcalLow ?? 0,
      primaryHigh: result.kcalHigh ?? 0,
      primaryLabel: 'kcal / 天',
      toggleLabel: '换算为克',
      toggleEnabled: false,
      hint: result.blockReason == FeedingBlockReason.noCalorieDensity
          ? '在「正在用的粮」里填上包装上的 kcal/100g，就能按克喂。'
          : result.note,
    );
  }

  final double gramsLow = result.gramsLow!;
  final double gramsHigh = result.gramsHigh!;
  final double kcalLow = result.kcalLow!;
  final double kcalHigh = result.kcalHigh!;

  if (preferredUnit == FeedUnit.kcal) {
    return FeedingDisplay(
      unit: FeedUnit.kcal,
      primaryLow: kcalLow,
      primaryHigh: kcalHigh,
      primaryLabel: 'kcal / 天',
      toggleLabel: '换算为克',
      toggleEnabled: true,
      secondaryLow: gramsLow,
      secondaryHigh: gramsHigh,
      secondaryLabel: '约 ${_fmt(gramsLow)}–${_fmt(gramsHigh)} g / 天',
      perMealLow: result.perMealGramsLow,
      perMealHigh: result.perMealGramsHigh,
      perMealUnitLabel: 'g / 餐',
    );
  }

  return FeedingDisplay(
    unit: FeedUnit.gram,
    primaryLow: gramsLow,
    primaryHigh: gramsHigh,
    primaryLabel: 'g / 天',
    toggleLabel: '换算为千卡',
    toggleEnabled: true,
    secondaryLow: kcalLow,
    secondaryHigh: kcalHigh,
    secondaryLabel: '约 ${_fmt(kcalLow, 0)}–${_fmt(kcalHigh, 0)} kcal / 天',
    perMealLow: result.perMealGramsLow,
    perMealHigh: result.perMealGramsHigh,
    perMealUnitLabel: 'g / 餐',
  );
}

/// 用户给了目标千卡，反推该喂多少克。
///
/// 用于"我今天只想喂 200 kcal"这种场景 —— 不在主流程里，但不能没有。
double? gramsForKcal({
  required double targetKcal,
  required double kcalPer100g,
}) {
  if (kcalPer100g <= 0 || targetKcal <= 0) return null;
  return targetKcal / (kcalPer100g / 100.0);
}

String _fmt(double v, [int digits = 1]) {
  final String s = v.toStringAsFixed(digits);
  if (!s.contains('.')) return s;
  return s.replaceFirst(RegExp(r'\.?0+$'), '');
}
