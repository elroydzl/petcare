/// 体重显示的**唯一口径**。
///
/// 2026-11-27 S21 真机轮（PDF-04）暴露的问题：同一个 4150 g 在三个地方写成
/// 三个数 —— PDF 里 `4.15 kg`（两位）、体重页 `4.2 kg`（一位）、首页变化量
/// `−0.3 kg`（一位）。三处各自 `toStringAsFixed`，谁也没错，合起来就是
/// 「这 App 的数字不可信」。
///
/// 所以这里定一条规则，全站（应用内所有页面 + PDF / 打印）只走这一个实现：
///
/// * 猫狗按 **kg 保留两位小数**（0.01 kg = 10 g，与家用体重秤的分辨率同级，
///   足够表达 4150 g 与 4400 g 的区别）；
/// * 异宠按 **g 取整**（0.08 kg 这种写法读不出误差，本来就不该出现）；
/// * 变化量用同一套精度；小于半个刻度（5 g）视为没变，避免出现「−0.00 kg」。
///
/// **不要在别处再写 `toStringAsFixed`** —— 加一处就是下一次不一致的来源。
library;

/// kg 档位保留的小数位数。改它会同时改全站所有 kg 显示。
const int kWeightKilogramDecimals = 2;

/// 本口径能分辨的最小重量（克）。半个刻度以内算没变。
const double kWeightResolutionGrams = 10;

/// 小于这个差值就认为「与上次持平」：半个刻度，避免 −0.00 kg。
const double kWeightFlatThresholdGrams = kWeightResolutionGrams / 2;

/// 千克小数位补零后的字符串，不带单位。给只能放数字的地方用（图表刻度、
/// 输入框预填）。
///
/// 4150 → `4.15`；4000 → `4.00`；4.155 → `4.16`（四舍五入，与
/// `toStringAsFixed` 一致，没有自定义取舍规则）。
String formatKilogramNumber(double grams) =>
    (grams / 1000).toStringAsFixed(kWeightKilogramDecimals);

/// 克数取整后的字符串，不带单位。
String formatGramNumber(double grams) => grams.round().toString();

/// 带单位的体重文本：`4.15 kg` / `82 g`。界面与 PDF 共用。
String formatWeightText({required double grams, required bool useGram}) =>
    useGram ? '${formatGramNumber(grams)} g' : '${formatKilogramNumber(grams)} kg';

/// 变化量在 kg 档位下，小于这个值改用 g 表达 —— 「−0.08 kg」不如「−80 g」
/// 好读，而 120 g 用 kg 写反而更清楚（两位小数足以表达）。
///
/// 这一条必须**所有地方共用**：首页和体重页对同一个差值给出不同单位，
/// 就是 PDF-04 那类「数字对不上」的另一半来源。
const double kWeightDeltaGramThreshold = 100;

/// 只给数值、不带符号的变化量（「较上期 ↓0.25 kg」这种箭头已经表了方向）。
String formatWeightDeltaMagnitudeText({
  required double diffGrams,
  required bool useGram,
}) {
  final double magnitude = diffGrams.abs();
  final bool asGram = useGram || magnitude < kWeightDeltaGramThreshold;
  return asGram
      ? '${formatGramNumber(magnitude)} g'
      : '${formatKilogramNumber(magnitude)} kg';
}

/// 体重变化量：`+0.25 kg` / `−250 g` / `与上次持平`。
///
/// [diffGrams] 是「当前 − 上次」，带符号。符号用排版减号 `−`（U+2212），
/// 与首页/报告原有写法一致，别换成 ASCII 连字符。
String formatWeightDeltaText({
  required double diffGrams,
  required bool useGram,
  String flatText = '与上次持平',
}) {
  if (diffGrams.abs() < kWeightFlatThresholdGrams) return flatText;
  final String sign = diffGrams > 0 ? '+' : '−';
  return '$sign${formatWeightDeltaMagnitudeText(diffGrams: diffGrams, useGram: useGram)}';
}

/// 差值小到本口径看不出来 → 视为没有变化。
bool isWeightDeltaFlat(double diffGrams) =>
    diffGrams.abs() < kWeightFlatThresholdGrams;
