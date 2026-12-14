/// 用药的领域类型。
///
/// 2026-11-24 业主裁决（原话：剂量只记用户填的）之后，这个文件只剩
/// **记录与展示**需要的类型：
/// - 用户填的「单次剂量数值 + 单位」怎么存、怎么显示；
/// - 体重新鲜度（称重提示仍要按它算，但它不再参与任何剂量计算）。
///
/// 曾经在这里的换算类型（`Divisibility` / `DoseBlockReason` /
/// `ExecutableUnit` / `DoseExecutable` / `DoseResult`）已随
/// `compute_dose.dart` 一并移除：App 不再把「兽医处方的量」换算成
/// 「几片 / 几毫升」，只把用户填的那个数原样存下来、原样显示。
///
/// 约束：本层是纯 Dart，禁止依赖 Flutter / Drift / IO。
library;

/// 体重的新鲜度。只用于「该称重了」这类提示，不参与剂量换算。
enum WeightFreshness {
  /// 在物种允许的新鲜期内（猫狗 ≤14 天，异宠 ≤7 天）。
  fresh,

  /// 偏旧（猫狗 15–45 天，异宠 8–21 天）：可展示，但标注测于何时。
  stale,

  /// 过期（猫狗 >45 天，异宠 >21 天）。
  expired,

  /// 无任何体重记录。
  missing,
}

/// 用户的给药单位（PRD v0.9 §12.2 的 12 项 + 其他）。
///
/// 语义就是「这次喂多少，以什么计」——用户按兽医处方填，App 不做任何换算。
///
/// [DoseUnit.time]（「次」）是 §12.7 冲突 4 的裁决：只记次数。
enum DoseUnit {
  mg,
  gram,
  microgram,
  ml,
  piece,
  capsule,
  sachet,
  drop,
  spray,
  patch,
  iu,
  time,
  other,
}

/// 存库用的稳定字符串。**不要用 `Enum.name`**：`name` 会随重命名漂移，
/// 而这一列要写进数据库、要跨版本读回来。
extension DoseUnitCode on DoseUnit {
  String get code => switch (this) {
    DoseUnit.mg => 'mg',
    DoseUnit.gram => 'g',
    DoseUnit.microgram => 'ug',
    DoseUnit.ml => 'ml',
    DoseUnit.piece => 'piece',
    DoseUnit.capsule => 'capsule',
    DoseUnit.sachet => 'sachet',
    DoseUnit.drop => 'drop',
    DoseUnit.spray => 'spray',
    DoseUnit.patch => 'patch',
    DoseUnit.iu => 'iu',
    DoseUnit.time => 'time',
    DoseUnit.other => 'other',
  };

  /// 界面上给用户看的名词。
  String get label => switch (this) {
    DoseUnit.mg => 'mg',
    DoseUnit.gram => 'g',
    DoseUnit.microgram => 'μg',
    DoseUnit.ml => 'ml',
    DoseUnit.piece => '片',
    DoseUnit.capsule => '粒',
    DoseUnit.sachet => '袋',
    DoseUnit.drop => '滴',
    DoseUnit.spray => '喷',
    DoseUnit.patch => '贴',
    DoseUnit.iu => 'IU / U',
    DoseUnit.time => '次',
    DoseUnit.other => '其他',
  };
}

/// 历史别名 → 现行 code。
///
/// v5 时期的表单把「片」写成 `tablet`（源自已删除的 `ExecutableUnit.tablet`），
/// 这些行还在真机库里活着。不加这层映射，[doseUnitFromCode] 对它们返回 null，
/// 界面就只剩一个光秃秃的数字 —— 2026-11-27 S21 上的「贝那普利每次1」就是
/// 库里的 `dose_unit='tablet'` 撞上了这不认账的解析（PDF-03）。
///
/// 原则：**只做同义收敛，不做猜测**。含义不明确的别名宁可不收，
/// 让它继续走「未知 → 无单位」，也不要凭空给它安一个单位。
const Map<String, String> _legacyDoseUnitAliases = <String, String>{
  'tablet': 'piece',
  'tab': 'piece',
  'pill': 'piece',
  'tabs': 'piece',
  'pills': 'piece',
  'cap': 'capsule',
  'caps': 'capsule',
  'packet': 'sachet',
  'packets': 'sachet',
  'bag': 'sachet',
  'bags': 'sachet',
  'drops': 'drop',
  'puff': 'spray',
  'puffs': 'spray',
  // `ExecutableUnit` 那套老枚举里的另两个值：milliliter 与 drop。
  // drop 拼写没变，milliliter 对上现行的 `ml`。
  'milliliter': 'ml',
  'millilitre': 'ml',
  'milliliters': 'ml',
};

/// 把存库字符串解析回枚举。未知值一律给 `null`，由调用方决定兜底策略 ——
/// **不要在这里默认成 `mg`**，那会让「读到脏数据」看起来像「用户填了 mg」。
///
/// 支持 `other:<自由文本>` 这种带后缀的写法：单位选「其他」时用户填的名词
/// （勺 / 包 / 安瓿）没有独立的列可存，所以把名词作为 `doseUnit` 的后缀
/// 一起存 —— code 段仍稳定可比对，取名词用 [doseUnitLabelFromCode]。
DoseUnit? doseUnitFromCode(String? raw) {
  if (raw == null) return null;
  final String rawCode = raw.split(':').first;
  if (rawCode.isEmpty) return null;
  final String code = _legacyDoseUnitAliases[rawCode.toLowerCase()] ?? rawCode;
  for (final DoseUnit u in DoseUnit.values) {
    if (u.code == code) return u;
  }
  return null;
}

/// 从 `other:<自由文本>` 里取用户填的名词；不是「其他」或没填就返回 null。
String? doseUnitLabelFromCode(String? raw) {
  if (raw == null) return null;
  final int i = raw.indexOf(':');
  if (i < 0 || i == raw.length - 1) return null;
  final String label = raw.substring(i + 1).trim();
  return label.isEmpty ? null : label;
}

/// 一次给药量怎么显示：`0.3` + `片` → `0.3 片`。
///
/// 「其他」优先用用户自己填的名词（勺 / 包），没有就退回「其他」。
/// 数值的尾零只在必要时保留（0.30 → 0.3、1.0 → 1），因为用户抄的是「1 片」。
String describeSingleDose({
  required double? value,
  String? doseUnitCode,
  String? fallbackLabel,
}) {
  if (value == null) return '—';
  final DoseUnit? unit = doseUnitFromCode(doseUnitCode);
  final String? custom = doseUnitLabelFromCode(doseUnitCode);
  final String label = custom ??
      (fallbackLabel != null && fallbackLabel.trim().isNotEmpty
          ? fallbackLabel.trim()
          : (unit == null ? '' : unit.label));
  // 位数按量级选，原则只有一个：**不许改用户填的数**。
  // 0.0082 mL 若按 2 位显示成 0.01，就等于 App 私自取整了 —— 那正是
  // 2026-11-24 拆掉换算要消灭的行为，所以小于 0.01 时给到 4 位。
  final String number;
  if (value == value.roundToDouble()) {
    number = value.toStringAsFixed(0);
  } else if (value.abs() >= 0.01) {
    number = _trimZeros(value.toStringAsFixed(2));
  } else {
    number = _trimZeros(value.toStringAsFixed(4));
  }
  return label.isEmpty ? number : '$number $label';
}

String _trimZeros(String s) {
  if (!s.contains('.')) return s;
  String out = s;
  while (out.endsWith('0')) {
    out = out.substring(0, out.length - 1);
  }
  if (out.endsWith('.')) out = out.substring(0, out.length - 1);
  return out;
}
