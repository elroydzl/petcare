/// 体型档（PRD §10 A2，业主 2026-11-22 拍板）。
///
/// 用途：体重参考、喂食推算、老年判定都需要一个「这只狗大概多大只」的输入。
/// 约束（业主决策）：**界面不出现档位选项，也不展示档位** —— 档位只由内置品种表
/// 或最近一次体重自动推算，用户不能手选、不能改。
///
/// 边界按左闭右开，与 PRD §10 A2 表述等价且「25 kg 归大」「40 kg 归巨型」有唯一解：
/// `x < 5` 超小；`5 <= x < 10` 小；`10 <= x < 25` 中；`25 <= x < 40` 大；`x >= 40` 巨型。
enum SizeTier { tiny, small, medium, large, giant }

extension SizeTierX on SizeTier {
  /// 仅用于日志、测试与内部诊断；不得渲染到界面。
  String get label => switch (this) {
    SizeTier.tiny => '超小',
    SizeTier.small => '小',
    SizeTier.medium => '中',
    SizeTier.large => '大',
    SizeTier.giant => '巨型',
  };

  /// 该档成年体重的下限（kg），左闭区间起点。
  double get lowerBoundKg => switch (this) {
    SizeTier.tiny => 0,
    SizeTier.small => 5,
    SizeTier.medium => 10,
    SizeTier.large => 25,
    SizeTier.giant => 40,
  };

  /// 该档进入老年期的岁数（PRD §10 A2：超小 11 / 小 10 / 中 9 / 大 7 / 巨型 6）。
  int get seniorYears => switch (this) {
    SizeTier.tiny => 11,
    SizeTier.small => 10,
    SizeTier.medium => 9,
    SizeTier.large => 7,
    SizeTier.giant => 6,
  };

  /// 存库值：用枚举名，避免与展示文案耦合。
  String get storageValue => name;
}

/// 存库字符串 → 档位；无法识别时返回 null（降级，不猜）。
SizeTier? sizeTierFromStorage(String? value) {
  if (value == null || value.isEmpty) return null;
  for (final SizeTier t in SizeTier.values) {
    if (t.name == value) return t;
  }
  return null;
}

/// 体重（kg）→ 档位，左闭右开。给兜底规则用：表外品种、混血、以及没有品种的老档案。
/// 入参非法（null / 非正数 / NaN）时返回 null —— 不允许用 0 kg 推出「超小」。
SizeTier? tierForWeightKg(double? kg) {
  if (kg == null || !kg.isFinite || kg <= 0) return null;
  for (final SizeTier t in SizeTier.values.reversed) {
    if (kg >= t.lowerBoundKg) return t;
  }
  return null;
}

/// 老年阈值（月）。猫统一 120 个月（PRD：猫 >10 岁）；犬按体型档。
/// 犬没有档位时返回 null（不做老年判定，而不是拍一个默认值）。
int? seniorThresholdMonths({required String species, SizeTier? tier}) {
  if (species == 'cat') return 120;
  if (species != 'dog') return null;
  if (tier == null) return null;
  return tier.seniorYears * 12;
}
