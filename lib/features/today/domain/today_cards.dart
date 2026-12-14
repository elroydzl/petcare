import 'dart:math' as math;

import '../../../core/weight_format.dart';

/// 首页卡片的领域模型与聚合逻辑（纯 Dart，不碰 DB、不碰 Flutter）。
///
///
/// 为什么单独抽出来：卡片该显示什么、缺数据时显示什么，是产品判断而不是布局问题。
/// 放到 widget 里写就只能靠截图发现问题；放成纯函数就能用测试钉住
/// "没记录时不许编 0" 这类规则。

/// 首页单张卡片的呈现数据。
class TodayCard {
  const TodayCard({
    required this.key,
    required this.title,
    required this.value,
    this.unit = '',
    this.caption,
    this.chip,
    this.chipTone = ChipTone.neutral,
    this.progress,
    this.spark = const <double>[],
    this.isMissingData = false,
  });

  /// 与 `species_profiles.daily_metrics_json` 中的 key 一致。
  final String key;
  final String title;

  /// 主数值文本。**没有数据时为空字符串**，由 UI 显示「未记录」而不是 0。
  final String value;
  final String unit;
  final String? caption;
  final String? chip;
  final ChipTone chipTone;

  /// 0..1，null 表示没有目标值可比（不画进度条）。
  final double? progress;

  /// 迷你折线用的点。少于 2 个点不画线。
  final List<double> spark;

  /// true 表示这一项今天完全没有记录，UI 应显式说明而不是留空。
  final bool isMissingData;
}

enum ChipTone { neutral, good, warn, danger }

/// 一次日常记录的取值（从 daily_logs 行投影出来，避免 domain 依赖 drift 生成类）。
class DayLogPoint {
  const DayLogPoint({
    this.id = '',
    required this.metric,
    required this.occurredAt,
    this.valueNum,
    this.valueEnum,
  });

  /// 空串表示这条不是来自本地库（比如图表用的合成点），不能拿来删除。
  final String id;
  final String metric;
  final DateTime occurredAt;
  final double? valueNum;
  final String? valueEnum;
}

/// 摄入类指标的数值之和（同一天多条累加）。
double sumMetric(List<DayLogPoint> logs, String metric) {
  double total = 0;
  for (final DayLogPoint p in logs) {
    if (p.metric == metric && p.valueNum != null) total += p.valueNum!;
  }
  return total;
}

/// 计数类指标的**次数总和**。
///
/// `valueNum` 是「这一次记了几回」；2026-11-25 之前的排便记录没有这个值
/// （那时是按条数含蓄表达的），一律按 1 次算 —— 用户当时的意思就是"一次"。
int countSum(List<DayLogPoint> logs, String metric) {
  int total = 0;
  for (final DayLogPoint p in logs) {
    if (p.metric != metric) continue;
    final double? v = p.valueNum;
    total += (v == null || v <= 0) ? 1 : v.round();
  }
  return total;
}

/// 计数类指标（排便、排尿、呕吐…）的条数。
int countMetric(List<DayLogPoint> logs, String metric) {
  return logs.where((DayLogPoint p) => p.metric == metric).length;
}

/// 最近一条某指标记录的枚举值（如排便性状 normal / soft / dry）。
String? latestEnum(List<DayLogPoint> logs, String metric) {
  DayLogPoint? last;
  for (final DayLogPoint p in logs) {
    if (p.metric != metric) continue;
    if (last == null || p.occurredAt.isAfter(last.occurredAt)) last = p;
  }
  return last?.valueEnum;
}

/// 数字格式化：整数不带小数点，其余最多一位。
String formatNumber(double? v) {
  if (v == null) return '';
  if ((v - v.roundToDouble()).abs() < 0.05) return v.round().toString();
  return v.toStringAsFixed(1);
}

/// 指标中文名。B12 的日常记录段也用它，所以对外可见。
const Map<String, String> metricTitles = <String, String>{
  'weight': '体重',
  'medication': '用药',
  'food': '进食',
  'water': '补水',
  'stool': '排便',
  'urine': '排尿',
  'companion': '陪伴',
  'walk': '遛弯',
  'sleep': '睡眠',
  'feather': '羽毛状态',
  'uvb': 'UVB 灯',
  'humidity': '温湿度',
  'hay': '干草',
  'shedding': '蜕皮',
  'teeth': '牙齿',
  'appetite': '食欲',
  'vomit': '呕吐',
  'care': '护理',
  'event:visit': '就诊',
  'event:exam': '检查',
  'event:surgery': '手术',
  'event:illness': '症状',
  'event:allergy': '过敏',
  'event:other': '健康记录',
  'event:vaccine': '疫苗',
  'event:deworming': '驱虫',
};

/// 护理工具的中文名。护理记录落 `daily_logs`（`metric = 'care'`，
/// `value_enum` 存工具名），所以时间轴与 PDF 里都要靠这张表出中文。
const Map<String, String> careToolLabels = <String, String>{
  'groom': '梳毛',
  'grooming': '美容',
  'bath': '洗澡',
  'nails': '剪指甲',
  'brush_teeth': '刷牙',
  'litter': '换猫砂',
  'bowl': '洗碗',
  'change_water': '换水',
};

/// 排便性状枚举的中文名。
const Map<String, String> stoolLabels = <String, String>{
  'normal': '正常',
  'soft': '偏软',
  'dry': '干燥',
  'diarrhea': '拉稀',
};

const Map<String, String> _featherLabels = <String, String>{
  'normal': '正常',
  'molting': '换羽中',
  'plucking': '有啄羽',
  'dull': '毛色暗淡',
};

/// 食欲枚举。PRD 只列了 `appetite` 这个指标名，没定值域，
/// 所以这里按最通用的四档覆盖：好 / 一般 / 差 / 拒食。
/// 认不出的值仍然原样返回，不吞掉。
const Map<String, String> _appetiteLabels = <String, String>{
  'good': '良好',
  'fair': '一般',
  'poor': '较差',
  'none': '拒食',
};

/// 依据物种档案的指标集，生成首页卡片列表。
///
/// [metricKeys] 来自 `species_profiles.daily_metrics_json`，顺序即展示顺序 ——
/// 这是「新增一个物种只加一行数据」的落点。
List<TodayCard> buildTodayCards({
  required List<String> metricKeys,
  required List<DayLogPoint> todayLogs,
  required double? latestWeightGrams,
  required String weightText,
  required List<double> weightSpark,
  required bool isWeightUnitGram,
  String? weightDeltaText,
  String? weightCaption,
  int medGiven = 0,
  int medPlanned = 0,
  DateTime? now,
}) {
  final List<TodayCard> cards = <TodayCard>[];

  for (final String key in metricKeys) {
    switch (key) {
      case 'weight':
        cards.add(
          TodayCard(
            key: key,
            title: metricTitles[key]!,
            // 卡片给"变化"，绝对体重交给上面的体重条 —— 两处都写 5.1 kg
            // 是重复信息，而"较上次 −0.1 kg"才是新信息。
            // 有上一次记录时给"变化"，那是新信息；只有一次记录时变化量算不出来，
            // 退回显示绝对值 —— 否则卡片会是空白，真机上看着像坏了。
            value: latestWeightGrams == null
                ? ''
                : ((weightDeltaText ?? '').isEmpty
                      ? weightText
                      : weightDeltaText!),
            caption: latestWeightGrams == null
                ? '还没称过'
                : ((weightDeltaText ?? '').isEmpty ? '第一次称重' : weightCaption),
            spark: weightSpark,
            isMissingData: latestWeightGrams == null,
          ),
        );
      case 'food':
        final double g = sumMetric(todayLogs, 'food');
        final int times = countMetric(todayLogs, 'food');
        cards.add(
          TodayCard(
            key: key,
            title: metricTitles[key]!,
            value: times == 0 ? '' : formatNumber(g),
            unit: times == 0 ? '' : 'g',
            caption: times == 0 ? '今天还没记' : '已记 $times 次',
            isMissingData: times == 0,
          ),
        );
      case 'water':
        final double ml = sumMetric(todayLogs, 'water');
        final int times = countMetric(todayLogs, 'water');
        cards.add(
          TodayCard(
            key: key,
            title: metricTitles[key]!,
            value: times == 0 ? '' : formatNumber(ml),
            unit: times == 0 ? '' : 'mL',
            // 不编造"目标 100 mL"：没有用户设定或兽医建议时就不给进度条。
            caption: times == 0 ? '今天还没记' : '今日累计',
            isMissingData: times == 0,
          ),
        );
      case 'stool':
        // 次数而不是条数：一次排便可以记多回（valueNum），历史记录按 1 次算。
        final int times = countSum(todayLogs, 'stool');
        final String? shape = latestEnum(todayLogs, 'stool');
        cards.add(
          TodayCard(
            key: key,
            title: metricTitles[key]!,
            value: times == 0 ? '' : '$times',
            unit: times == 0 ? '' : '次',
            chip: shape == null ? null : (stoolLabels[shape] ?? shape),
            chipTone: _stoolTone(shape),
            caption: times == 0 ? '今天还没记' : '今日累计',
            isMissingData: times == 0,
          ),
        );
      case 'urine':
        final int times = countMetric(todayLogs, 'urine');
        cards.add(
          TodayCard(
            key: key,
            title: metricTitles[key]!,
            value: times == 0 ? '' : '$times',
            unit: times == 0 ? '' : '次',
            caption: times == 0 ? '今天还没记' : null,
            isMissingData: times == 0,
          ),
        );
      case 'companion':
        // 陪伴：今天累计陪了多少分钟（玩耍/遛弯/梳毛…都算）。
        // 没记时不显示 0，也不编一个"建议时长"。
        final List<DayLogPoint> plays = todayLogs
            .where((DayLogPoint p) => p.metric == 'companion')
            .toList();
        final double minutes = plays.fold<double>(
          0,
          (double s, DayLogPoint p) => s + (p.valueNum ?? 0),
        );
        final String? lastKind = latestEnum(todayLogs, 'companion');
        cards.add(
          TodayCard(
            key: key,
            title: metricTitles[key]!,
            value: plays.isEmpty ? '' : formatNumber(minutes),
            unit: plays.isEmpty ? '' : '分钟',
            caption: plays.isEmpty
                ? '今天还没记'
                : (lastKind == null
                      ? '已记 ${plays.length} 次'
                      : '${playLabelOf(lastKind)} · 共 ${plays.length} 次'),
            isMissingData: plays.isEmpty,
          ),
        );
      case 'walk':
        // 犬类遛弯：今天累计遛弯分钟数。与 species_profiles.json 的 dog 配置对齐，
        // 避免犬类首页落入 default 分支直接暴露英文 key「walk / 待配置」。
        final List<DayLogPoint> walks = todayLogs
            .where((DayLogPoint p) => p.metric == 'walk')
            .toList();
        final double walkMinutes = walks.fold<double>(
          0,
          (double s, DayLogPoint p) => s + (p.valueNum ?? 0),
        );
        cards.add(
          TodayCard(
            key: key,
            title: metricTitles[key]!,
            value: walks.isEmpty ? '' : formatNumber(walkMinutes),
            unit: walks.isEmpty ? '' : '分钟',
            caption: walks.isEmpty ? '今天还没记' : '已遛 ${walks.length} 次',
            isMissingData: walks.isEmpty,
          ),
        );
      case 'humidity':
        // 爬行宠物温湿度：展示最近一次记录的湿度百分比。
        final List<DayLogPoint> humLogs = todayLogs
            .where((DayLogPoint p) => p.metric == 'humidity')
            .toList();
        DayLogPoint? latestHum;
        for (final DayLogPoint p in humLogs) {
          if (latestHum == null || p.occurredAt.isAfter(latestHum.occurredAt)) {
            latestHum = p;
          }
        }
        final double? humVal = latestHum?.valueNum;
        cards.add(
          TodayCard(
            key: key,
            title: metricTitles[key]!,
            value: humVal == null ? '' : formatNumber(humVal),
            unit: humVal == null ? '' : '%',
            caption: humVal == null ? '今天还没记' : '今日已测 ${humLogs.length} 次',
            isMissingData: humVal == null,
          ),
        );
      case 'feather':
        final String? f = latestEnum(todayLogs, 'feather');
        cards.add(
          TodayCard(
            key: key,
            title: metricTitles[key]!,
            value: f == null ? '' : (_featherLabels[f] ?? f),
            chip: f == null ? null : '今日已记',
            chipTone: ChipTone.neutral,
            caption: f == null ? '今天还没记' : null,
            isMissingData: f == null,
          ),
        );
      case 'uvb':
        final double h = sumMetric(todayLogs, 'uvb');
        cards.add(
          TodayCard(
            key: key,
            title: metricTitles[key]!,
            value: h == 0 ? '' : formatNumber(h),
            unit: h == 0 ? '' : 'h',
            caption: h == 0 ? '今天还没开' : '今日累计',
            isMissingData: h == 0,
          ),
        );
      case 'medication':
        // 用药的「给没给」在各次 medication_doses 里，不在 daily_logs。
        // 卡片只显示今日进度，真正的待给/已给/超次拦截在用药页。
        //
        // 卡片底部只有**一个**提示位（折线 / 胶囊 / 说明三选一，见
        // `_MetricCard._hint`）。
        //
        // 2026-11-25 改版：点卡片本身就是记录入口，「去记录」这个胶囊
        // 变成了重复指路 —— 业主明确要求删掉它。只有「都记完了」值得亮。
        // caption 依旧置空（同一个提示位，理由见 QA O1）：「还没排用药
        // 计划」由 `value: ''` + `isMissingData` 渲染成「未记录」承担。
        cards.add(
          TodayCard(
            key: key,
            title: metricTitles[key]!,
            value: medPlanned > 0 ? '$medGiven/$medPlanned' : '',
            unit: medPlanned > 0 ? '次' : '',
            caption: null,
            chip: medPlanned > 0 && medGiven >= medPlanned ? '都记完了' : null,
            chipTone: medPlanned > 0 && medGiven >= medPlanned
                ? ChipTone.good
                : ChipTone.neutral,
            isMissingData: medPlanned == 0,
          ),
        );
      case 'hay':
        final double g = sumMetric(todayLogs, 'hay');
        final int times = countMetric(todayLogs, 'hay');
        cards.add(
          TodayCard(
            key: key,
            title: metricTitles[key]!,
            value: times == 0 ? '' : formatNumber(g),
            unit: times == 0 ? '' : 'g',
            caption: times == 0 ? '今天还没记' : '换过 $times 次',
            isMissingData: times == 0,
          ),
        );
      case 'shedding':
        final String? s = latestEnum(todayLogs, 'shedding');
        cards.add(
          TodayCard(
            key: key,
            title: metricTitles[key]!,
            value: s ?? '',
            caption: s == null ? '今天还没记' : null,
            isMissingData: s == null,
          ),
        );
      case 'teeth':
      case 'appetite':
      case 'vomit':
        final String? e = latestEnum(todayLogs, key);
        final int times = countMetric(todayLogs, key);
        cards.add(
          TodayCard(
            key: key,
            title: metricTitles[key] ?? key,
            value: times == 0 ? '' : (e ?? '$times'),
            caption: times == 0 ? '今天还没记' : '已记 $times 次',
            isMissingData: times == 0,
          ),
        );
      default:
        // 未知指标不静默丢掉：卡片照出，标注"未定义"，
        // 这样种子数据写错能立刻被发现，而不是界面看起来正常。
        cards.add(
          TodayCard(
            key: key,
            title: key,
            value: '',
            caption: '指标未定义',
            chip: '待配置',
            chipTone: ChipTone.warn,
            isMissingData: true,
          ),
        );
    }
  }

  return cards;
}

ChipTone _stoolTone(String? shape) => switch (shape) {
  'normal' => ChipTone.good,
  'soft' || 'dry' => ChipTone.warn,
  'diarrhea' => ChipTone.danger,
  _ => ChipTone.neutral,
};


/// 把体重记录压成迷你折线上的点（按时间升序）。
///
/// 只取最后 [maxPoints] 条，并且不做平滑 —— 体重线的价值在于暴露真实波动，
/// 平滑会掩盖掉"这周掉了 200 g"这种信号。
List<double> weightSparkline(List<double> gramsAscending, {int maxPoints = 7}) {
  if (gramsAscending.isEmpty) return const <double>[];
  final int start = math.max(0, gramsAscending.length - maxPoints);
  return gramsAscending.sublist(start);
}

/// 体重变化文案：「较上次 −0.25 kg」/「较上次 +30 g」。
///
/// 只和上一次比，不和时间窗比 —— 首页只说"变没变"，趋势判断在体重页。
/// 精度与单位一律走 [formatWeightDeltaText]：首页和体重页对同一个差值
/// 必须给出同一个字符串（PDF-04 的 −0.3 kg / 4.15 kg / 4.2 kg 就是各处
/// 自己 `toStringAsFixed` 的结果）。
String weightDeltaText({
  required double? previousGrams,
  required double currentGrams,
  required bool useGram,
}) {
  if (previousGrams == null) return '';
  return formatWeightDeltaText(
    diffGrams: currentGrams - previousGrams,
    useGram: useGram,
  );
}

/// 指标的中文名。未知指标原样返回，不吞掉用户记过的东西。
String metricLabelOf(String metric) => metricTitles[metric] ?? metric;

/// 枚举值的显示名（排便性状、羽毛状态、陪伴项目…）。
///
/// 之前这件事在 `today_page.dart` 的 `_describe` 里另抄了一份，结果漏了
/// `companion`，界面上直接显示 `companion`。现在只留这一份。
String enumLabelOf(String metric, String value) {
  if (metric == 'care') {
    // 护理工具（梳毛/洗澡/换猫砂…）走自己的表。
    return careToolLabels[value] ?? playLabelOf(value);
  }
  if (metric == 'companion') {
    return playLabelOf(value);
  }
  if (metric == 'appetite') {
    // 食欲原来没人映射，报表一上来就把 good / poor 印在界面上。
    return _appetiteLabels[value] ?? value;
  }
  return stoolLabels[value] ?? _featherLabels[value] ?? value;
}

/// 指标的单位后缀。没有单位的指标返回空串。
String metricUnitOf(String metric) {
  switch (metric) {
    case 'water':
      return ' mL';
    case 'food':
    case 'hay':
      return ' g';
    case 'uvb':
      return ' h';
    case 'sleep':
      return ' 小时';
    case 'humidity':
      return '%';
    case 'companion':
    case 'walk':
      return ' 分钟';
    case 'stool':
    case 'urine':
    case 'care':
      return ' 次';
    default:
      return '';
  }
}

/// 陪伴项的中文名。未知值原样返回，不吞掉用户记过的东西。
///
/// 公开（不是 _playLabel）：今日记录列表、卡片、以后的周报都要用同一份映射，
/// 各写一份的后果就是某处漏了一项、界面突然蹦出英文。
String playLabelOf(String kind) {
  switch (kind) {
    case 'play':
      return '玩耍';
    case 'walk':
      return '遛弯';
    case 'groom':
      return '梳毛';
    case 'train':
      return '训练';
    case 'talk':
      return '陪说话';
    default:
      return kind;
  }
}
