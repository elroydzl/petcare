import '../../../core/weight_format.dart';
import 'dose_types.dart';

/// 体重新鲜度判定。
///
/// 体重是所有剂量与喂食计算的分母：用一个两个月前的体重算今天的药，
/// 比"没有体重所以不算"危险得多。所以这里不是提示，是闸门。
///
/// 阈值来自物种档案（species_profiles），不写死在这里：
/// 猫狗 新鲜 ≤14 天 / 过期 >45 天；异宠 新鲜 ≤7 天 / 过期 >21 天。
class FreshnessThresholds {
  const FreshnessThresholds({
    required this.freshDays,
    required this.staleDays,
    required this.precisionUnitIsGram,
  });

  /// 超过这个天数就从 fresh 掉到 stale。
  final int freshDays;

  /// 超过这个天数直接 expired，禁止参与任何换算。
  final int staleDays;

  /// 该物种是否按克显示（异宠一律用 g，避免 0.08 kg 这种读不出误差的写法）。
  final bool precisionUnitIsGram;

  /// 常见物种的默认阈值。
  static const FreshnessThresholds catDog = FreshnessThresholds(
    freshDays: 14,
    staleDays: 45,
    precisionUnitIsGram: false,
  );

  static const FreshnessThresholds exotic = FreshnessThresholds(
    freshDays: 7,
    staleDays: 21,
    precisionUnitIsGram: true,
  );
}

class FreshnessResult {
  const FreshnessResult({
    required this.state,
    required this.ageDays,
    required this.thresholds,
    this.hint,
  });

  final WeightFreshness state;

  /// 距离上次称重多少天。无记录时为 null。
  final int? ageDays;

  final FreshnessThresholds thresholds;

  /// 给用户看的一句话，按状态不同。
  final String? hint;

  bool get blocksCalculation =>
      state == WeightFreshness.expired || state == WeightFreshness.missing;
}

/// 计算体重新鲜度。
///
/// [lastMeasuredAt] 为空表示从未记录。时间一律按自然日比较，
/// 不做"到今天下午 3 点整算一天"的差一错误。
FreshnessResult computeFreshness({
  required DateTime? lastMeasuredAt,
  required DateTime now,
  FreshnessThresholds thresholds = FreshnessThresholds.catDog,
}) {
  if (lastMeasuredAt == null) {
    return FreshnessResult(
      state: WeightFreshness.missing,
      ageDays: null,
      thresholds: thresholds,
      hint: '还没有体重记录。称一次就能开始用剂量与喂食计算。',
    );
  }

  // 未来时间（用户改过手机时间/时区）按 0 天处理，不当作新鲜。
  final int ageDays = now.difference(lastMeasuredAt).inDays;
  final int safeAge = ageDays < 0 ? 0 : ageDays;

  if (safeAge <= thresholds.freshDays) {
    return FreshnessResult(
      state: WeightFreshness.fresh,
      ageDays: safeAge,
      thresholds: thresholds,
      hint: null,
    );
  }

  if (safeAge <= thresholds.staleDays) {
    final int left = thresholds.staleDays - safeAge;
    return FreshnessResult(
      state: WeightFreshness.stale,
      ageDays: safeAge,
      thresholds: thresholds,
      hint:
          '体重已 $safeAge 天未更新，还有 $left 天就会停止用于换算。'
          '幼年、减重期或生病的宠物建议每周称一次。',
    );
  }

  return FreshnessResult(
    state: WeightFreshness.expired,
    ageDays: safeAge,
    thresholds: thresholds,
    hint:
        '体重已 $safeAge 天未更新，暂不参与剂量与喂食计算。'
        '更新体重后一切自动恢复。',
  );
}

/// 体重显示格式：异宠一定要用 g，猫狗用 kg。
///
/// 具体位数与取舍只由 [formatWeightText] 决定 —— 全站口径统一在那里，
/// 这里只是历史调用点的兼容入口（同一个 4150 g 不许在不同页面写成不同的数）。
String formatWeight({
  required double grams,
  required bool useGram,
  int? kilogramDecimals,
}) {
  assert(
    kilogramDecimals == null || kilogramDecimals == kWeightKilogramDecimals,
    '体重小数位只有一条口径，见 core/weight_format.dart',
  );
  return formatWeightText(grams: grams, useGram: useGram);
}

/// 体重变化率（百分比）。用于「变化超过 5% 只提示、不自动改处方」这条规则。
double? weightChangePercent({
  required double previousGrams,
  required double currentGrams,
}) {
  if (previousGrams <= 0) return null;
  return (currentGrams - previousGrams) / previousGrams * 100;
}
