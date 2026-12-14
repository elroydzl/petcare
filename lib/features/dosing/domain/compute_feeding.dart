/// 喂食量计算。
///
/// 和用药的根本差别：喂食有通行公式（RER/DER），所以可以给数值；
/// 但**永远给区间，不给单点**，因为体况评分、活动量、个体代谢都有 ±10% 的天然误差，
/// 报一个精确到克的数字会让人以为那是处方。
///
/// 三条硬规则（来自 docs/dosing-feeding-design.md §3）：
/// 1. 缺食物热量密度（kcal/100g）→ 只给千卡区间，不给克数。
/// 2. 妊娠/哺乳 → 不计算（需求量随胎次与哺乳阶段变化巨大，套公式必错）。
/// 3. 异宠（supportsEnergyFormula=false）→ 完全不走这里，只给只读参考卡。
library;

import 'dart:math' as math;

/// 生命周期阶段。系数表按物种分开。
enum LifeStage { kittenPuppyUnder4M, juniorUnder12M, adult, senior }

/// 活动/体况档位。
enum ActivityLevel { neutered, intact, proneToGain, weightLoss, working }

/// 物种能量公式族。
enum EnergySpecies { cat, dog }

class FeedingBlockReason {
  static const String none = 'none';
  static const String speciesNoFormula = 'speciesNoFormula';
  static const String pregnancy = 'pregnancy';
  static const String weightNotUsable = 'weightNotUsable';
  static const String noCalorieDensity = 'noCalorieDensity';
  static const String invalidInput = 'invalidInput';
}

class FeedingResult {
  const FeedingResult._({
    required this.blockReason,
    this.restingEnergyKcal,
    this.dailyEnergyKcal,
    this.factor,
    this.gramsLow,
    this.gramsHigh,
    this.kcalLow,
    this.kcalHigh,
    this.perMealGramsLow,
    this.perMealGramsHigh,
    this.treatMaxKcal,
    this.formulaLines = const <String>[],
    this.note,
  });

  /// 异宠 / 妊娠 / 无热量密度等：仍然返回，但 grams 为 null。
  factory FeedingResult.blocked(String reason, {String? note}) =>
      FeedingResult._(blockReason: reason, note: note);

  final String blockReason;

  /// RER = 70 × kg^0.75
  final double? restingEnergyKcal;

  /// DER = RER × 系数（区间中值）
  final double? dailyEnergyKcal;

  final double? factor;

  /// 每日克数区间。缺 kcal/100g 时为 null —— 不给假精确值。
  final double? gramsLow;
  final double? gramsHigh;

  /// 每日千卡区间。始终可用（只要体重可用）。
  final double? kcalLow;
  final double? kcalHigh;

  final double? perMealGramsLow;
  final double? perMealGramsHigh;

  /// 零食上限 = 总热量 10%。
  final double? treatMaxKcal;

  /// 可展开的算式，逐行显示给用户核对。
  final List<String> formulaLines;

  final String? note;

  bool get hasGrams => gramsLow != null && gramsHigh != null;
  bool get hasKcal => kcalLow != null && kcalHigh != null;

  /// 只有完全算不出任何数字时才算阻断；缺热量密度属于「部分可用」。
  bool get isBlocked =>
      blockReason == FeedingBlockReason.speciesNoFormula ||
      blockReason == FeedingBlockReason.pregnancy ||
      blockReason == FeedingBlockReason.weightNotUsable ||
      blockReason == FeedingBlockReason.invalidInput;
}

/// 寿命阶段系数表。
///
/// 来源：AAHA 2010 营养指南与 WSAVA 体况评估共识的常用区间；
/// 这些是**起始估算系数**，不是处方，必须允许用户按体重变化回调。
double feedingFactor({
  required EnergySpecies species,
  required LifeStage stage,
  required ActivityLevel activity,
  required bool neutered,
}) {
  if (species == EnergySpecies.cat) {
    switch (stage) {
      case LifeStage.kittenPuppyUnder4M:
        return 2.5;
      case LifeStage.juniorUnder12M:
        return 2.0;
      default:
        break;
    }
    switch (activity) {
      case ActivityLevel.weightLoss:
        return 0.8;
      case ActivityLevel.proneToGain:
        return 1.0;
      case ActivityLevel.intact:
        return 1.4;
      case ActivityLevel.working:
      case ActivityLevel.neutered:
        break;
    }
    if (stage == LifeStage.senior) return 1.2;
    return neutered ? 1.2 : 1.4;
  }

  // dog
  switch (stage) {
    case LifeStage.kittenPuppyUnder4M:
      return 3.0;
    case LifeStage.juniorUnder12M:
      return 2.0;
    default:
      break;
  }
  switch (activity) {
    case ActivityLevel.weightLoss:
      return 1.0;
    case ActivityLevel.proneToGain:
      return 1.4;
    case ActivityLevel.working:
      return 2.0; // 工作犬 2.0–5.0，先取低值，界面可再上调
    case ActivityLevel.intact:
      return 1.8;
    case ActivityLevel.neutered:
      break;
  }
  if (stage == LifeStage.senior) return 1.4;
  return neutered ? 1.6 : 1.8;
}

/// 计算每日喂食量。
///
/// [weightG] 用克（与全库一致）。[kcalPer100g] 为空时只返回千卡区间。
/// [rangeRatio] 默认 0.10，即 ±10%。
FeedingResult computeFeeding({
  required EnergySpecies species,
  required double weightG,
  required LifeStage stage,
  required ActivityLevel activity,
  required bool neutered,
  required int mealsPerDay,
  bool supportsEnergyFormula = true,
  double? kcalPer100g,
  double rangeRatio = 0.10,
}) {
  if (!supportsEnergyFormula) {
    return FeedingResult.blocked(
      FeedingBlockReason.speciesNoFormula,
      note: '该物种不走猫狗能量公式，只提供参考区间。',
    );
  }
  if (!weightG.isFinite || weightG <= 0 || mealsPerDay <= 0) {
    return FeedingResult.blocked(
      FeedingBlockReason.invalidInput,
      note: '体重或餐数不合法。',
    );
  }

  final double weightKg = weightG / 1000.0;
  final double rer = 70.0 * math.pow(weightKg, 0.75).toDouble();
  final double factor = feedingFactor(
    species: species,
    stage: stage,
    activity: activity,
    neutered: neutered,
  );
  final double der = rer * factor;

  final double kcalLow = der * (1 - rangeRatio);
  final double kcalHigh = der * (1 + rangeRatio);

  final List<String> lines = <String>[
    'RER = 70 × ${_fmt(weightKg)}^0.75 = ${_fmt(rer, 0)} kcal',
    'DER = ${_fmt(rer, 0)} × ${_fmt(factor)} = ${_fmt(der, 0)} kcal',
  ];

  if (kcalPer100g == null || !kcalPer100g.isFinite || kcalPer100g <= 0) {
    lines.add('缺少食物热量密度，只能给千卡，不折算克数');
    return FeedingResult._(
      blockReason: FeedingBlockReason.noCalorieDensity,
      restingEnergyKcal: rer,
      dailyEnergyKcal: der,
      factor: factor,
      kcalLow: kcalLow,
      kcalHigh: kcalHigh,
      treatMaxKcal: der * 0.10,
      formulaLines: lines,
      note: '在「正在用的粮」里填上包装上的 kcal/100g，就能算出克数。',
    );
  }

  final double kcalPerGram = kcalPer100g / 100.0;
  final double baseGrams = der / kcalPerGram;
  final double gramsLow = baseGrams * (1 - rangeRatio);
  final double gramsHigh = baseGrams * (1 + rangeRatio);

  lines.add('${_fmt(baseGrams, 1)} g ÷ 按 ±${(rangeRatio * 100).round()}% 取区间');

  return FeedingResult._(
    blockReason: FeedingBlockReason.none,
    restingEnergyKcal: rer,
    dailyEnergyKcal: der,
    factor: factor,
    gramsLow: gramsLow,
    gramsHigh: gramsHigh,
    kcalLow: kcalLow,
    kcalHigh: kcalHigh,
    perMealGramsLow: gramsLow / mealsPerDay,
    perMealGramsHigh: gramsHigh / mealsPerDay,
    treatMaxKcal: der * 0.10,
    formulaLines: lines,
    note:
        '这是起始估算，不是处方。喂 2 周后按体重变化调整：'
        '变胖减 10%，变瘦加 10%。体况评分比克数更重要。',
  );
}

String _fmt(double v, [int digits = 2]) {
  final String s = v.toStringAsFixed(digits);
  if (!s.contains('.')) return s;
  return s.replaceFirst(RegExp(r'\.?0+$'), '');
}
