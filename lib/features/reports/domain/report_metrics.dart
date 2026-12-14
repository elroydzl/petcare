/// 健康周报 / 月报的聚合计算。
///
/// 设计约束：
/// 1. 纯 Dart：不 import Flutter / Drift / dart:io。输入是记录列表 + 区间，
///    输出是聚合结果与显示文案。页面只负责摆版面，数值一律来自这里 ——
///    否则「真机数和手算不一致」时无从判断是算法错了还是界面写错了。
/// 2. 周报与月报共用同一套指标（[buildPeriodSnapshot]），差别只在传入的
///    [ReportPeriod]，以及月报页多渲染一段趋势折线。不写两份聚合逻辑。
/// 3. 「按天聚合」先于「按周期聚合」：单日多次记录必须先合成当天合计，
///    否则日均会被条数放大（早上 100 mL + 晚上 100 mL 不该算成两个各 100 的日子）。
/// 4. 没有数据时给「本期无记录」，不显示 0 —— 0 mL 和「没记」是两件事，
///    混淆会让人误以为宠物一天没喝水。
library;

import '../../today/domain/today_cards.dart';
import '../../../core/weight_format.dart';
import 'report_period.dart';

/// 一条日常记录（来自 daily_logs）。
class ReportLogPoint {
  const ReportLogPoint({
    required this.id,
    required this.metric,
    required this.occurredAt,
    this.valueNum,
    this.valueEnum,
  });

  final String id;
  final String metric;
  final DateTime occurredAt;
  final double? valueNum;
  final String? valueEnum;
}

/// 一条体重记录（来自 weights）。
class ReportWeightPoint {
  const ReportWeightPoint({required this.grams, required this.measuredAt});

  final double grams;
  final DateTime measuredAt;
}

/// 一条用药剂次（来自 medication_doses 的计划槽 + 打卡状态）。
class ReportDosePoint {
  const ReportDosePoint({
    required this.scheduledAt,
    required this.given,
  });

  final DateTime scheduledAt;
  final bool given;
}

/// 一条健康事件（来自 health_events）。
class ReportEventPoint {
  const ReportEventPoint({
    required this.occurredAt,
    required this.type,
    this.title = '',
  });

  final DateTime occurredAt;
  final String type;
  final String title;

  String get typeLabel {
    switch (type) {
      case 'visit':
      case 'hospital':
        return '就诊';
      case 'vaccine':
        return '疫苗';
      case 'deworm':
      case 'deworming':
        return '驱虫';
      case 'vomit':
        return '呕吐';
      case 'symptom':
        return '异常';
      case 'weight':
        return '称重';
      case 'medication':
        return '用药';
      default:
        return type.isEmpty ? '其他' : type;
    }
  }
}

/// 一次聚合的输入：全部原始记录（可跨多个周期，函数内部按区间裁剪）。
class ReportInput {
  const ReportInput({
    this.logs = const <ReportLogPoint>[],
    this.weights = const <ReportWeightPoint>[],
    this.doses = const <ReportDosePoint>[],
    this.events = const <ReportEventPoint>[],
  });

  final List<ReportLogPoint> logs;
  final List<ReportWeightPoint> weights;
  final List<ReportDosePoint> doses;
  final List<ReportEventPoint> events;
}

/// 体重指标：期初 / 期末 / 变化量 / 变化百分比。
class WeightMetric {
  const WeightMetric({
    required this.firstGrams,
    required this.lastGrams,
    required this.sampleCount,
  });

  final double? firstGrams;
  final double? lastGrams;
  final int sampleCount;

  bool get hasData => lastGrams != null;

  /// 只有一条记录时算不出变化量，返回 null（界面显示「不足以计算」）。
  double? get deltaGrams {
    final double? a = firstGrams;
    final double? b = lastGrams;
    if (a == null || b == null) return null;
    if (sampleCount < 2) return null;
    return b - a;
  }

  /// 变化百分比。期初为 0 或不足两条时为 null。
  double? get deltaPercent {
    final double? a = firstGrams;
    final double? d = deltaGrams;
    if (a == null || d == null || a <= 0) return null;
    return d / a * 100;
  }

  /// 「不足以计算」的判定，界面与测试共用同一个口径。
  bool get deltaUnavailable => hasData && deltaGrams == null;
}

/// 日均类指标：先按天合计，再对有记录的天取平均。
class DailyAverageMetric {
  const DailyAverageMetric({
    required this.average,
    required this.daysWithData,
    required this.recordCount,
    required this.dailyTotals,
  });

  final double? average;
  final int daysWithData;
  final int recordCount;

  /// 与 `days` 等长，没记录的天是 null。
  final List<double?> dailyTotals;

  bool get hasData => average != null;
}

/// 分布类指标（食欲、排便性状）。
class DistributionMetric {
  const DistributionMetric({required this.counts, required this.total});

  /// enum 值 → 条数，按条数降序，同数按 key 字典序（保证渲染稳定）。
  final List<MapEntry<String, int>> counts;
  final int total;

  bool get hasData => total > 0;

  int countOf(String value) {
    for (final MapEntry<String, int> e in counts) {
      if (e.key == value) return e.value;
    }
    return 0;
  }

  /// 占比，无记录时返回 null。
  double? shareOf(String value) =>
      total == 0 ? null : countOf(value) / total;

  /// 「正常 5 · 偏软 1」这样的文案；空集返回空串。
  String describe(String metric) {
    if (counts.isEmpty) return '';
    return counts
        .map((MapEntry<String, int> e) => '${enumLabelOf(metric, e.key)} ${e.value}')
        .join(' · ');
  }
}

/// 排便：次数 + 性状分布。
class StoolMetric {
  const StoolMetric({required this.count, required this.shapes});

  final int count;
  final DistributionMetric shapes;

  bool get hasData => count > 0;
}

/// 用药依从率。分母为 0 时 [rate] 为 null，界面显示「无用药计划」。
class MedicationMetric {
  const MedicationMetric({required this.given, required this.planned});

  final int given;
  final int planned;

  bool get hasPlan => planned > 0;

  double? get rate => planned <= 0 ? null : given / planned;

  bool get allGiven => hasPlan && given >= planned;
}

/// 健康事件频次。
class EventMetric {
  const EventMetric({required this.count, required this.byType});

  final int count;
  final List<MapEntry<String, int>> byType;

  bool get hasData => count > 0;
}

/// 一个周期的全部指标。
class PeriodSnapshot {
  const PeriodSnapshot({
    required this.period,
    required this.weight,
    required this.water,
    required this.appetite,
    required this.stool,
    required this.medication,
    required this.events,
    required this.logCount,
    required this.dailyWater,
    required this.dailyStool,
    required this.dailyWeight,
  });

  final ReportPeriod period;
  final WeightMetric weight;
  final DailyAverageMetric water;
  final DistributionMetric appetite;
  final StoolMetric stool;
  final MedicationMetric medication;
  final EventMetric events;

  /// 本周期内的日常记录条数，用于「本期无记录」的整体判定。
  final int logCount;

  /// 折线用的逐日序列（月报趋势对比段）。
  final List<double?> dailyWater;
  final List<double?> dailyStool;
  final List<double?> dailyWeight;

  /// 六类指标全空 = 这一期什么都没记。
  bool get isEmpty =>
      !weight.hasData &&
      !water.hasData &&
      !appetite.hasData &&
      !stool.hasData &&
      !medication.hasPlan &&
      !events.hasData;
}

/// 聚合一个周期。周报、月报都走这里，只有 [period] 不同。
PeriodSnapshot buildPeriodSnapshot({
  required ReportInput input,
  required ReportPeriod period,
}) {
  final int dayCount = period.dayCount;
  final int startMs = period.start.millisecondsSinceEpoch;
  final int endMs = period.endExclusive.millisecondsSinceEpoch;

  bool inPeriod(DateTime at) {
    final int ms = at.millisecondsSinceEpoch;
    return ms >= startMs && ms < endMs;
  }

  /// 记录落在周期的第几天（0 起）。用日粒度相减，避开夏令时。
  int dayIndex(DateTime at) {
    final DateTime d = DateTime(at.year, at.month, at.day);
    final int days = DateTime.utc(d.year, d.month, d.day)
        .difference(DateTime.utc(period.start.year, period.start.month, period.start.day))
        .inDays;
    if (days < 0 || days >= dayCount) return -1;
    return days;
  }

  final List<ReportLogPoint> logs =
      input.logs.where((ReportLogPoint l) => inPeriod(l.occurredAt)).toList();

  // ---- 体重：按时间升序取首末 ----
  final List<ReportWeightPoint> weights =
      input.weights.where((ReportWeightPoint w) => inPeriod(w.measuredAt)).toList()
        ..sort(
          (ReportWeightPoint a, ReportWeightPoint b) =>
              a.measuredAt.compareTo(b.measuredAt),
        );
  final WeightMetric weight = WeightMetric(
    firstGrams: weights.isEmpty ? null : weights.first.grams,
    lastGrams: weights.isEmpty ? null : weights.last.grams,
    sampleCount: weights.length,
  );

  final List<double?> dailyWeight = List<double?>.filled(dayCount, null);
  for (final ReportWeightPoint w in weights) {
    final int i = dayIndex(w.measuredAt);
    if (i >= 0) {
      // 同一天多次称重取最后一次：体重是状态量，不是累加量。
      dailyWeight[i] = w.grams;
    }
  }

  // ---- 饮水：先按天合计，再对有记录的天取平均 ----
  final List<double?> dailyWater = List<double?>.filled(dayCount, null);
  int waterRecords = 0;
  for (final ReportLogPoint l in logs) {
    if (l.metric != 'water') continue;
    final double? v = l.valueNum;
    if (v == null) continue;
    final int i = dayIndex(l.occurredAt);
    if (i < 0) continue;
    waterRecords++;
    dailyWater[i] = (dailyWater[i] ?? 0) + v;
  }
  final List<double> waterDays = <double>[
    for (final double? v in dailyWater) ?v,
  ];
  final DailyAverageMetric water = DailyAverageMetric(
    average: waterDays.isEmpty
        ? null
        : waterDays.reduce((double a, double b) => a + b) / waterDays.length,
    daysWithData: waterDays.length,
    recordCount: waterRecords,
    dailyTotals: dailyWater,
  );

  // ---- 食欲分布 ----
  final Map<String, int> appetiteCounts = <String, int>{};
  for (final ReportLogPoint l in logs) {
    if (l.metric != 'appetite') continue;
    final String? e = l.valueEnum;
    if (e == null || e.isEmpty) continue;
    appetiteCounts[e] = (appetiteCounts[e] ?? 0) + 1;
  }
  final DistributionMetric appetite = _distribution(appetiteCounts);

  // ---- 排便：次数 + 性状分布 ----
  final List<double?> dailyStool = List<double?>.filled(dayCount, null);
  final Map<String, int> stoolCounts = <String, int>{};
  int stoolTotal = 0;
  for (final ReportLogPoint l in logs) {
    if (l.metric != 'stool') continue;
    final int i = dayIndex(l.occurredAt);
    if (i < 0) continue;
    stoolTotal++;
    dailyStool[i] = (dailyStool[i] ?? 0) + 1;
    final String? e = l.valueEnum;
    if (e != null && e.isNotEmpty) {
      stoolCounts[e] = (stoolCounts[e] ?? 0) + 1;
    }
  }
  final StoolMetric stool = StoolMetric(
    count: stoolTotal,
    shapes: _distribution(stoolCounts),
  );

  // ---- 用药依从率 ----
  int planned = 0;
  int given = 0;
  for (final ReportDosePoint d in input.doses) {
    if (!inPeriod(d.scheduledAt)) continue;
    planned++;
    if (d.given) given++;
  }
  final MedicationMetric medication = MedicationMetric(
    given: given,
    planned: planned,
  );

  // ---- 健康事件频次 ----
  final List<ReportEventPoint> events =
      input.events.where((ReportEventPoint e) => inPeriod(e.occurredAt)).toList();
  final Map<String, int> eventCounts = <String, int>{};
  for (final ReportEventPoint e in events) {
    eventCounts[e.typeLabel] = (eventCounts[e.typeLabel] ?? 0) + 1;
  }
  final EventMetric eventMetric = EventMetric(
    count: events.length,
    byType: _sortedCounts(eventCounts),
  );

  return PeriodSnapshot(
    period: period,
    weight: weight,
    water: water,
    appetite: appetite,
    stool: stool,
    medication: medication,
    events: eventMetric,
    logCount: logs.length,
    dailyWater: dailyWater,
    dailyStool: dailyStool,
    dailyWeight: dailyWeight,
  );
}

/// 对比方向。界面只认这四种，箭头与文案都在 [ReportRow] 里定死。
enum CompareTrend { up, down, flat, none }

/// 一行指标：本期值 + 与上期的对比。
class ReportRow {
  const ReportRow({
    required this.key,
    required this.title,
    required this.valueText,
    required this.compareText,
    this.subText = '',
    this.trend = CompareTrend.none,
    this.progress,
    this.hasData = true,
  });

  final String key;
  final String title;

  /// 本期主值。无记录时为「本期无记录」。
  final String valueText;

  /// 补充说明（期初→期末、分布明细、已打卡/应打卡）。
  final String subText;

  /// 与上期的对比文案，含 ↑ ↓ 或「无变化」「上期无记录」。
  final String compareText;

  final CompareTrend trend;

  /// 0~1，界面画进度条；null 不画。
  final double? progress;

  final bool hasData;
}

const String kNoRecordText = '本期无记录';
const String kNoPreviousText = '上期无记录';
const String kNoChangeText = '无变化';
const String kInsufficientText = '不足以计算';
const String kNoPlanText = '无用药计划';

/// 把两个周期合成六行指标。周报与月报都用它，差别只在周期对象。
List<ReportRow> buildReportRows({
  required PeriodSnapshot current,
  required PeriodSnapshot previous,
  required bool useGram,
}) {
  return <ReportRow>[
    _weightRow(current.weight, previous.weight, useGram),
    _waterRow(current.water, previous.water),
    _appetiteRow(current.appetite, previous.appetite),
    _stoolRow(current.stool, previous.stool),
    _medicationRow(current.medication, previous.medication),
    _eventRow(current.events, previous.events),
  ];
}

ReportRow _weightRow(WeightMetric c, WeightMetric p, bool useGram) {
  final double? last = c.lastGrams;
  if (last == null) {
    return ReportRow(
      key: 'weight',
      title: metricLabelOf('weight'),
      valueText: kNoRecordText,
      compareText: kNoPreviousText,
      hasData: false,
    );
  }
  final String lastText = _weightText(last, useGram);
  final double? first = c.firstGrams;
  final double? d = c.deltaGrams;
  final double? pct = c.deltaPercent;
  final double? prevLast = p.lastGrams;

  // 旧的「一位小数撞车就整行退回 g」补丁已经不需要了：kg 现在保留两位
  // （0.01 kg = 10 g），4850 g 与 4800 g 写成 4.85 / 4.80，本来就分得开。
  // 剩下的 g 场景只有两种：异宠（useGram）和差值小到 kg 两位也表达不了
  // （<100 g），后者由 formatWeightDeltaText 自己处理。
  String fmt(double grams) => formatWeightText(grams: grams, useGram: useGram);

  final String sub = first == null || c.sampleCount < 2
      ? (c.sampleCount < 2 ? kInsufficientText : '')
      : '期初 ${fmt(first)} → 期末 ${fmt(last)}';
  final String value;
  if (d == null) {
    // 只有一条：变化量算不出来，主值退回期末体重，别留空白。
    value = lastText;
  } else {
    value = formatWeightDeltaText(diffGrams: d, useGram: useGram);
  }
  final String valueWithPct = (pct == null)
      ? value
      : '$value（${pct > 0 ? '+' : (pct < 0 ? '−' : '')}'
            '${pct.abs().toStringAsFixed(1)}%）';

  // 与上期比：用两期的期末体重。上期没有体重时不给箭头。
  if (prevLast == null) {
    return ReportRow(
      key: 'weight',
      title: metricLabelOf('weight'),
      valueText: valueWithPct,
      subText: sub,
      compareText: kNoPreviousText,
    );
  }
  final double diff = last - prevLast;
  final bool flat = isWeightDeltaFlat(diff);
  return ReportRow(
    key: 'weight',
    title: metricLabelOf('weight'),
    valueText: valueWithPct,
    subText: sub,
    compareText: flat
        ? '$kNoChangeText（上期 ${fmt(prevLast)}）'
        : '较上期 ${diff > 0 ? '↑' : '↓'}'
              '${formatWeightDeltaMagnitudeText(diffGrams: diff, useGram: useGram)}',
    trend: flat ? CompareTrend.flat : (diff > 0 ? CompareTrend.up : CompareTrend.down),
  );
}

/// 体重文本：只转调全站口径，不在这里另算位数。
String _weightText(double grams, bool useGram) =>
    formatWeightText(grams: grams, useGram: useGram);

ReportRow _waterRow(DailyAverageMetric c, DailyAverageMetric p) {
  if (!c.hasData) {
    return const ReportRow(
      key: 'water',
      title: '饮水',
      valueText: kNoRecordText,
      compareText: kNoPreviousText,
      hasData: false,
    );
  }
  final double avg = c.average!;
  final String value = '日均 ${formatNumber(avg)} mL';
  final String sub = '记了 ${c.daysWithData} 天 · ${c.recordCount} 条记录';
  if (!p.hasData) {
    return ReportRow(
      key: 'water',
      title: '饮水',
      valueText: value,
      subText: sub,
      compareText: kNoPreviousText,
    );
  }
  final double diff = avg - p.average!;
  final bool flat = diff.abs() < 0.5;
  final String diffText = flat
      ? kNoChangeText
      : '较上期 ${diff > 0 ? '↑' : '↓'}${formatNumber(diff.abs())} mL';
  return ReportRow(
    key: 'water',
    title: '饮水',
    valueText: value,
    subText: sub,
    compareText: diffText,
    trend: flat ? CompareTrend.flat : (diff > 0 ? CompareTrend.up : CompareTrend.down),
  );
}

ReportRow _appetiteRow(DistributionMetric c, DistributionMetric p) {
  if (!c.hasData) {
    return const ReportRow(
      key: 'appetite',
      title: '食欲',
      valueText: kNoRecordText,
      compareText: kNoPreviousText,
      hasData: false,
    );
  }
  final String value = c.describe('appetite');
  final String sub = '共 ${c.total} 条';
  if (!p.hasData) {
    return ReportRow(
      key: 'appetite',
      title: '食欲',
      valueText: value,
      subText: sub,
      compareText: kNoPreviousText,
    );
  }
  final int diff = c.total - p.total;
  final bool flat = diff == 0;
  return ReportRow(
    key: 'appetite',
    title: '食欲',
    valueText: value,
    subText: sub,
    compareText: flat
        ? kNoChangeText
        : '较上期 ${diff > 0 ? '↑' : '↓'}${diff.abs()} 条',
    trend: flat ? CompareTrend.flat : (diff > 0 ? CompareTrend.up : CompareTrend.down),
  );
}

ReportRow _stoolRow(StoolMetric c, StoolMetric p) {
  if (!c.hasData) {
    return const ReportRow(
      key: 'stool',
      title: '排便',
      valueText: kNoRecordText,
      compareText: kNoPreviousText,
      hasData: false,
    );
  }
  final String value = '${c.count} 次';
  final String sub = c.shapes.hasData
      ? c.shapes.describe('stool')
      : '性状未记录';
  if (!p.hasData) {
    return ReportRow(
      key: 'stool',
      title: '排便',
      valueText: value,
      subText: sub,
      compareText: kNoPreviousText,
    );
  }
  final int diff = c.count - p.count;
  final bool flat = diff == 0;
  return ReportRow(
    key: 'stool',
    title: '排便',
    valueText: value,
    subText: sub,
    compareText: flat
        ? kNoChangeText
        : '较上期 ${diff > 0 ? '↑' : '↓'}${diff.abs()} 次',
    trend: flat ? CompareTrend.flat : (diff > 0 ? CompareTrend.up : CompareTrend.down),
  );
}

ReportRow _medicationRow(MedicationMetric c, MedicationMetric p) {
  if (!c.hasPlan) {
    return const ReportRow(
      key: 'medication',
      title: '用药依从率',
      valueText: kNoPlanText,
      compareText: kNoPreviousText,
      hasData: false,
    );
  }
  final double rate = c.rate!;
  final String value = '${(rate * 100).round()}%';
  final String sub = '已打卡 ${c.given} / 应打卡 ${c.planned} 次';
  if (!p.hasPlan) {
    return ReportRow(
      key: 'medication',
      title: '用药依从率',
      valueText: value,
      subText: sub,
      compareText: kNoPreviousText,
      progress: rate,
    );
  }
  final int diff = ((rate - p.rate!) * 100).round();
  final bool flat = diff == 0;
  return ReportRow(
    key: 'medication',
    title: '用药依从率',
    valueText: value,
    subText: sub,
    compareText: flat
        ? kNoChangeText
        : '较上期 ${diff > 0 ? '↑' : '↓'}${diff.abs()} 个百分点',
    trend: flat ? CompareTrend.flat : (diff > 0 ? CompareTrend.up : CompareTrend.down),
    progress: rate,
  );
}

const Map<String, String> _eventTypeLabels = <String, String>{
  'visit': '就诊',
  'exam': '检查',
  'surgery': '手术',
  'symptom': '症状',
  'vaccine': '疫苗',
  'deworming': '驱虫',
  'medication': '用药',
};

ReportRow _eventRow(EventMetric c, EventMetric p) {
  if (!c.hasData) {
    return const ReportRow(
      key: 'events',
      title: '健康事件',
      valueText: kNoRecordText,
      compareText: kNoPreviousText,
      hasData: false,
    );
  }
  final String value = '${c.count} 次';
  final String sub = c.byType
      .map(
        (MapEntry<String, int> e) =>
            '${_eventTypeLabels[e.key] ?? e.key} ${e.value}',
      )
      .join(' · ');
  if (!p.hasData) {
    return ReportRow(
      key: 'events',
      title: '健康事件',
      valueText: value,
      subText: sub,
      compareText: kNoPreviousText,
    );
  }
  final int diff = c.count - p.count;
  final bool flat = diff == 0;
  return ReportRow(
    key: 'events',
    title: '健康事件',
    valueText: value,
    subText: sub,
    compareText: flat
        ? kNoChangeText
        : '较上期 ${diff > 0 ? '↑' : '↓'}${diff.abs()} 次',
    trend: flat ? CompareTrend.flat : (diff > 0 ? CompareTrend.up : CompareTrend.down),
  );
}

DistributionMetric _distribution(Map<String, int> counts) {
  return DistributionMetric(counts: _sortedCounts(counts), total: _sum(counts));
}

List<MapEntry<String, int>> _sortedCounts(Map<String, int> counts) {
  final List<MapEntry<String, int>> out = counts.entries.toList()
    ..sort((MapEntry<String, int> a, MapEntry<String, int> b) {
      final int byCount = b.value.compareTo(a.value);
      return byCount != 0 ? byCount : a.key.compareTo(b.key);
    });
  return out;
}

int _sum(Map<String, int> counts) {
  int total = 0;
  for (final int v in counts.values) {
    total += v;
  }
  return total;
}
