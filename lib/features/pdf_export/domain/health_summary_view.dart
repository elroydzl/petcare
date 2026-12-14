/// 健康档案摘要的派生视图（纯 Dart，不碰数据库、不碰 PDF）。
///
/// 摘要模板要在「一页里说清这份档案现在是什么状况」，所以会做几件渲染层不该
/// 做的事：算依从率、算体重变化、推下次体检日期。这些计算全部集中在这里，
/// 渲染器只负责排版 —— 这样每一处口径都能被单测钉住，而不是藏在 painter 里。
library;

import 'pet_report_data.dart';

/// 一次用药依从率（近 [days] 天）。
///
/// 口径（写在这里而不是散在渲染器里）：应服次数 = 处方在窗口内的天数 ×
/// 每日次数；已服 = 窗口内 `givenAt` 有值、非跳过、非额外给药的记录条数。
/// 「跳过」不算已服 —— 用户主动跳过说明这一剂没吃进去；「额外给药」也不加，
/// 否则漏服后补一次会把完成率填成 100%。
class MedAdherence {
  const MedAdherence({
    required this.planned,
    required this.given,
    required this.days,
    required this.hasPrescription,
  });

  final int planned;
  final int given;
  final int days;
  final bool hasPrescription;

  /// 0..1；没有应服次数时为 null（不拿 0 冒充「没吃」）。
  double? get rate {
    if (planned <= 0) return null;
    final double r = given / planned;
    return r > 1 ? 1 : r;
  }

  /// 打印用文案，如 `24 / 30 次 · 80%`。
  String get text {
    if (!hasPrescription) return '暂无用药计划';
    if (planned <= 0) return '近 $days 天无应服剂量';
    return '$given / $planned 次 · ${((rate ?? 0) * 100).round()}%';
  }

  /// 低于 80% 时摘要里要显式提醒一句（不是判决，只是让人看见）。
  bool get needsAttention => rate != null && rate! < 0.8;
}

/// 一条续药 / 补货提醒。
class RenewalItem {
  const RenewalItem({
    required this.label,
    required this.detail,
    required this.urgent,
  });

  final String label;
  final String detail;

  /// 已过期或 ≤3 天：摘要里排在前面并加粗。
  final bool urgent;

  String get text => '$label：$detail';
}

/// 一项日常指标的近况（近 [days] 天）。
class MetricAverage {
  const MetricAverage({
    required this.label,
    required this.valueText,
    required this.count,
  });

  final String label;
  final String valueText;

  /// 参与汇总的记录条数。
  final int count;
}

/// 下次体检与下次称重的推算结果。
class CheckupPlan {
  const CheckupPlan({
    required this.checkupDueAt,
    required this.checkupBasis,
    required this.weighDueAt,
    required this.weighBasis,
  });

  final DateTime checkupDueAt;
  final String checkupBasis;
  final DateTime weighDueAt;
  final String weighBasis;
}

/// 体重变化档位。
enum WeightTrendLevel {
  /// 变化 < 5%，或不足两个点。
  none,

  /// ≥5%：摘要里提示一句。
  notice,

  /// ≥10%：摘要里加强提示。
  strong,
}

/// 体重趋势。点按时间升序，渲染器直接拿去画折线。
class WeightTrend {
  const WeightTrend({
    required this.points,
    required this.changePercent,
    required this.level,
    required this.spanText,
  });

  final List<ReportWeightPoint> points;

  /// 最近两次测量之间的变化百分比；不足两点为 null。
  final double? changePercent;
  final WeightTrendLevel level;

  /// 如 `2026-10-01 → 2026-11-20 · 6 次`。
  final String spanText;

  String get changeText {
    final double? p = changePercent;
    if (p == null) return '不足两次测量';
    final String sign = p > 0 ? '+' : '';
    final String pct = '$sign${p.toStringAsFixed(1)}%';
    return switch (level) {
      WeightTrendLevel.strong => '$pct（变化超过 10%，建议尽快复查）',
      WeightTrendLevel.notice => '$pct（变化超过 5%，建议关注）',
      WeightTrendLevel.none => pct,
    };
  }
}

/// 摘要用的一次完整聚合。
class HealthSummaryView {
  const HealthSummaryView({
    required this.generatedAt,
    required this.adherence,
    required this.renewals,
    required this.metricAverages,
    required this.trend,
    required this.plan,
    required this.lastVisit,
    required this.emergencyLines,
    required this.vetQuestions,
    required this.overdueVaccines,
    required this.overdueDewormings,
    required this.medicalHistory,
  });

  final DateTime generatedAt;
  final MedAdherence adherence;
  final List<RenewalItem> renewals;
  final List<MetricAverage> metricAverages;
  final WeightTrend trend;
  final CheckupPlan plan;
  final ReportTimelineEvent? lastVisit;

  /// 应急信息（过敏 / 特殊备注 / 常用医院医生），按「急救时先看什么」排序。
  final List<String> emergencyLines;
  final List<String> vetQuestions;

  /// 档案里的既往病史自由文本。老档案可能为空，空则不印这一段。
  final String? medicalHistory;

  /// 已过期或 30 天内到期的疫苗名（去重）。
  final List<String> overdueVaccines;
  final List<String> overdueDewormings;

  /// 从各数据段推出摘要视图。[adherenceDays] 与 [dailyAvgDays] 由模板定。
  static HealthSummaryView build(
    PetReportData data, {
    required DateTime now,
    int adherenceDays = 30,
    int dailyAvgDays = 7,
    int renewalHorizonDays = 14,
  }) {
    final List<ReportWeightPoint> asc = <ReportWeightPoint>[...data.weights]
      ..sort(
        (ReportWeightPoint a, ReportWeightPoint b) =>
            a.measuredAt.compareTo(b.measuredAt),
      );

    return HealthSummaryView(
      generatedAt: now,
      adherence: computeAdherence(
        prescriptions: data.prescriptions,
        doses: data.medications,
        now: now,
        days: adherenceDays,
      ),
      renewals: computeRenewals(
        prescriptions: data.prescriptions,
        supplies: data.supplies,
        now: now,
        horizonDays: renewalHorizonDays,
      ),
      metricAverages: computeDailyAverages(
        logs: data.dailyLogs,
        now: now,
        days: dailyAvgDays,
      ),
      trend: computeWeightTrend(asc),
      plan: computeCheckupPlan(
        profile: data.profile,
        weights: asc,
        timeline: data.timeline,
        now: now,
      ),
      lastVisit: lastVisitEvent(data.timeline),
      emergencyLines: emergencyInfo(
        profile: data.profile,
        timeline: data.timeline,
      ),
      vetQuestions: buildVetQuestions(
        adherence: computeAdherence(
          prescriptions: data.prescriptions,
          doses: data.medications,
          now: now,
          days: adherenceDays,
        ),
        renewals: computeRenewals(
          prescriptions: data.prescriptions,
          supplies: data.supplies,
          now: now,
          horizonDays: renewalHorizonDays,
        ),
        trend: computeWeightTrend(asc),
        plan: computeCheckupPlan(
          profile: data.profile,
          weights: asc,
          timeline: data.timeline,
          now: now,
        ),
        overdueVaccines: overdueNames(
          <DateTime?>[
            for (final ReportVaccine v in data.vaccines) v.nextDueAt,
          ],
          now: now,
          labels: <String>[for (final ReportVaccine v in data.vaccines) v.name],
        ),
      ),
      overdueVaccines: overdueNames(
        <DateTime?>[for (final ReportVaccine v in data.vaccines) v.nextDueAt],
        now: now,
        labels: <String>[for (final ReportVaccine v in data.vaccines) v.name],
      ),
      overdueDewormings: overdueNames(
        <DateTime?>[
          for (final ReportDeworming d in data.dewormings) d.nextDueAt,
        ],
        now: now,
        labels: <String>[
          for (final ReportDeworming d in data.dewormings)
            '${d.kindLabel}·${d.drugName}',
        ],
      ),
      medicalHistory: data.profile?.medicalHistory,
    );
  }
}

/// 应服次数与实际服药次数对比。
MedAdherence computeAdherence({
  required List<ReportPrescription> prescriptions,
  required List<ReportMedicationDose> doses,
  required DateTime now,
  int days = 30,
}) {
  final DateTime today = DateTime(now.year, now.month, now.day);
  final DateTime from = today.subtract(Duration(days: days - 1));
  final DateTime to = today.add(const Duration(days: 1));

  int planned = 0;
  for (final ReportPrescription p in prescriptions) {
    final DateTime start = p.startAt.isAfter(from) ? p.startAt : from;
    final DateTime end = p.endAt == null || p.endAt!.isAfter(to)
        ? to
        : p.endAt!;
    if (!end.isAfter(start)) continue;
    final int spanDays = _daySpan(start, end);
    planned += spanDays * (p.timesPerDay <= 0 ? 1 : p.timesPerDay);
  }

  int given = 0;
  for (final ReportMedicationDose d in doses) {
    if (d.skipped || d.isExtra) continue;
    final DateTime at = d.givenAt;
    if (at.isBefore(from) || !at.isBefore(to)) continue;
    given++;
  }

  return MedAdherence(
    planned: planned,
    given: given,
    days: days,
    hasPrescription: prescriptions.isNotEmpty,
  );
}

/// 续药与补货：处方临期/过期、用品按日均用量推算快用完。
List<RenewalItem> computeRenewals({
  required List<ReportPrescription> prescriptions,
  required List<ReportSupply> supplies,
  required DateTime now,
  int horizonDays = 14,
}) {
  final List<RenewalItem> out = <RenewalItem>[];

  for (final ReportPrescription p in prescriptions) {
    final DateTime? end = p.endAt;
    if (end == null) continue;
    final int daysLeft = _daySpan(DateTime(now.year, now.month, now.day), end) - 1;
    if (daysLeft < 0) {
      out.add(
        RenewalItem(
          label: '续药',
          detail: '${p.drugName} 已于 ${_fmt(end)} 到期，需要复诊续方',
          urgent: true,
        ),
      );
    } else if (daysLeft <= horizonDays) {
      out.add(
        RenewalItem(
          label: '续药',
          detail: '${p.drugName} ${daysLeft == 0 ? '今天' : '$daysLeft 天后'}'
              '（${_fmt(end)}）到期',
          urgent: daysLeft <= 3,
        ),
      );
    }
  }

  for (final ReportSupply s in supplies) {
    final double? left = s.remainingUnits;
    final double? perDay = s.usagePerDay;
    if (left == null || perDay == null || perDay <= 0) continue;
    final int daysLeft = (left / perDay).floor();
    if (daysLeft < 0 || daysLeft > horizonDays) continue;
    out.add(
      RenewalItem(
        label: '补货',
        detail: '${s.name} 按每天 ${_num(perDay)}'
            '${s.unitName == null ? '' : ' ${s.unitName}'} 估算，'
            '还能用 $daysLeft 天',
        urgent: daysLeft <= 3,
      ),
    );
  }

  out.sort((RenewalItem a, RenewalItem b) {
    if (a.urgent != b.urgent) return a.urgent ? -1 : 1;
    return a.detail.compareTo(b.detail);
  });
  return out;
}

/// 日常指标近 [days] 天汇总：数值取均值（保留单位），枚举取最常见值。
List<MetricAverage> computeDailyAverages({
  required List<ReportDailyLog> logs,
  required DateTime now,
  int days = 7,
}) {
  final DateTime today = DateTime(now.year, now.month, now.day);
  final DateTime from = today.subtract(Duration(days: days - 1));

  final Map<String, List<ReportDailyLog>> byMetric =
      <String, List<ReportDailyLog>>{};
  for (final ReportDailyLog l in logs) {
    final DateTime at = DateTime(l.occurredAt.year, l.occurredAt.month, l.occurredAt.day);
    if (at.isBefore(from) || at.isAfter(today)) continue;
    byMetric.putIfAbsent(l.metricLabel, () => <ReportDailyLog>[]).add(l);
  }

  final List<MetricAverage> out = <MetricAverage>[];
  byMetric.forEach((String label, List<ReportDailyLog> rows) {
    final List<double> nums = <double>[];
    String? unit;
    final Map<String, int> enumCounts = <String, int>{};
    for (final ReportDailyLog r in rows) {
      final String? v = r.valueText;
      if (v == null || v.isEmpty) continue;
      final RegExpMatch? m = RegExp(r'^([0-9]+(?:\.[0-9]+)?)\s*(.*)$').firstMatch(v);
      if (m != null) {
        nums.add(double.parse(m.group(1)!));
        final String u = (m.group(2) ?? '').trim();
        if (u.isNotEmpty) unit ??= u;
      } else {
        enumCounts[v] = (enumCounts[v] ?? 0) + 1;
      }
    }

    if (nums.isNotEmpty) {
      final double avg = nums.reduce((double a, double b) => a + b) / nums.length;
      out.add(
        MetricAverage(
          label: label,
          valueText: '${_num(avg)}${unit == null ? '' : ' $unit'}'
              '（$days 天 ${nums.length} 条均值）',
          count: nums.length,
        ),
      );
      return;
    }
    if (enumCounts.isNotEmpty) {
      final List<MapEntry<String, int>> sorted = enumCounts.entries.toList()
        ..sort((MapEntry<String, int> a, MapEntry<String, int> b) =>
            b.value.compareTo(a.value));
      out.add(
        MetricAverage(
          label: label,
          valueText: '${sorted.first.key}（最常见，$days 天 ${rows.length} 条）',
          count: rows.length,
        ),
      );
    }
  });

  out.sort((MetricAverage a, MetricAverage b) => a.label.compareTo(b.label));
  return out;
}

/// 体重趋势：升序点、最近两次的变化百分比、变化档位。
WeightTrend computeWeightTrend(List<ReportWeightPoint> ascending) {
  if (ascending.isEmpty) {
    return const WeightTrend(
      points: <ReportWeightPoint>[],
      changePercent: null,
      level: WeightTrendLevel.none,
      spanText: '暂无体重记录',
    );
  }
  double? pct;
  if (ascending.length >= 2) {
    final double prev = ascending[ascending.length - 2].grams;
    final double last = ascending.last.grams;
    if (prev > 0) pct = (last - prev) / prev * 100;
  }
  final double absPct = (pct ?? 0).abs();
  final WeightTrendLevel level = absPct >= 10
      ? WeightTrendLevel.strong
      : absPct >= 5
      ? WeightTrendLevel.notice
      : WeightTrendLevel.none;

  return WeightTrend(
    points: ascending,
    changePercent: pct,
    level: level,
    spanText: '${_fmt(ascending.first.measuredAt)} → '
        '${_fmt(ascending.last.measuredAt)} · ${ascending.length} 次',
  );
}

/// 最近一次就诊事件（时间轴里 kindLabel 含「就诊」的最新一条）。
ReportTimelineEvent? lastVisitEvent(List<ReportTimelineEvent> timeline) {
  ReportTimelineEvent? found;
  for (final ReportTimelineEvent e in timeline) {
    if (!e.kindLabel.contains('就诊')) continue;
    if (found == null || e.occurredAt.isAfter(found.occurredAt)) found = e;
  }
  return found;
}

/// 下次体检与下次称重。
///
/// 周期口径（业主 2026-11-22 签收）：常规 6 个月；猫满 15 岁改为 4 个月；
/// 称重每 2 周。基准日取「最近一次就诊」，没有就诊记录就从今天起算，
/// 并把这件事写进 [CheckupPlan.checkupBasis] —— 让人看得出这是推算不是医嘱。
CheckupPlan computeCheckupPlan({
  required ReportPetProfile? profile,
  required List<ReportWeightPoint> weights,
  required List<ReportTimelineEvent> timeline,
  required DateTime now,
}) {
  final ReportTimelineEvent? visit = lastVisitEvent(timeline);
  final DateTime base = visit?.occurredAt ?? now;
  final bool cat = (profile?.speciesName ?? '').contains('猫') ||
      (profile?.speciesName ?? '').toLowerCase() == 'cat';
  final int ageMonths = _ageMonths(profile?.birthDate, now);
  final bool seniorCat = cat && ageMonths >= 15 * 12;
  final int months = seniorCat ? 4 : 6;
  final DateTime due = DateTime(base.year, base.month + months, base.day);

  final String basis = seniorCat
      ? '猫已满 15 岁，复查周期 4 个月'
      : visit == null
      ? '尚无就诊记录，按今天起算，常规 6 个月'
      : '最近一次就诊 ${_fmt(visit.occurredAt)} 起算，常规 6 个月';

  final DateTime weighDue;
  final String weighBasis;
  if (weights.isEmpty) {
    weighDue = now.add(const Duration(days: 14));
    weighBasis = '还没有体重记录，建议两周内称一次';
  } else {
    weighDue = weights.last.measuredAt.add(const Duration(days: 14));
    weighBasis = '最近一次称重 ${_fmt(weights.last.measuredAt)}，每 2 周一次';
  }

  return CheckupPlan(
    checkupDueAt: due,
    checkupBasis: basis,
    weighDueAt: weighDue,
    weighBasis: weighBasis,
  );
}

/// 应急信息：过敏史排第一（急救时最先要知道），其次特殊备注，最后常用医院。
List<String> emergencyInfo({
  required ReportPetProfile? profile,
  required List<ReportTimelineEvent> timeline,
}) {
  final List<String> lines = <String>[];
  final String? allergies = profile?.allergies;
  lines.add(
    allergies == null || allergies.trim().isEmpty
        ? '过敏史：暂无记录'
        : '过敏史：$allergies',
  );

  final String? notes = profile?.specialNotes;
  if (notes != null && notes.trim().isNotEmpty) {
    lines.add('特殊备注：$notes');
  }

  String? hospital;
  String? doctor;
  for (final ReportTimelineEvent e in timeline) {
    if (hospital == null && (e.hospital ?? '').isNotEmpty) hospital = e.hospital;
    if (doctor == null && (e.doctor ?? '').isNotEmpty) doctor = e.doctor;
    if (hospital != null && doctor != null) break;
  }
  lines.add(
    hospital == null && doctor == null
        ? '常用医院：暂无记录'
        : '常用医院：${<String?>[hospital, doctor].whereType<String>().join(' / ')}',
  );
  return lines;
}

/// 就诊时该问的问题。前三条是固定项（总该问），其余按数据现况追加。
List<String> buildVetQuestions({
  required MedAdherence adherence,
  required List<RenewalItem> renewals,
  required WeightTrend trend,
  required CheckupPlan plan,
  required List<String> overdueVaccines,
}) {
  final List<String> out = <String>[
    '目前的体重与体况是否需要调整喂养量',
    '常用药与保健品之间有没有需要避开的组合',
  ];

  if (trend.level == WeightTrendLevel.strong) {
    out.add('体重最近变化 ${trend.changePercent!.toStringAsFixed(1)}%，是否需要复查');
  } else if (trend.level == WeightTrendLevel.notice) {
    out.add('体重最近变化 ${trend.changePercent!.toStringAsFixed(1)}%，是否需要调整');
  }
  if (adherence.needsAttention) {
    out.add(
      '近 ${adherence.days} 天服药 ${adherence.given} / ${adherence.planned} 次，'
      '漏服的部分要不要补',
    );
  }
  if (renewals.any((RenewalItem r) => r.urgent)) {
    out.add('在用的药即将用完，能否这次一并开好');
  }
  if (overdueVaccines.isNotEmpty) {
    out.add('疫苗（${overdueVaccines.join('、')}）到期，本次是否补种');
  }
  out.add('下次复查时间按 ${_fmt(plan.checkupDueAt)} 安排是否合适');
  return out;
}

/// 从一组到期日里挑出「已过期或 30 天内到期」的名字（去重、保序）。
List<String> overdueNames(
  List<DateTime?> dues, {
  required DateTime now,
  required List<String> labels,
  int horizonDays = 30,
}) {
  final DateTime today = DateTime(now.year, now.month, now.day);
  final Set<String> out = <String>{};
  for (int i = 0; i < dues.length; i++) {
    final DateTime? due = dues[i];
    if (due == null) continue;
    final int daysLeft = _daySpan(today, due) - 1;
    if (daysLeft <= horizonDays) out.add(labels[i]);
  }
  return out.toList();
}

/// 含首尾的日历天数差（同一毫秒时间戳换到本地日期后再比）。
int _daySpan(DateTime a, DateTime b) {
  final DateTime da = DateTime(a.year, a.month, a.day);
  final DateTime db = DateTime(b.year, b.month, b.day);
  return db.difference(da).inDays + 1;
}

int _ageMonths(DateTime? birth, DateTime now) {
  if (birth == null) return -1;
  int months = (now.year - birth.year) * 12 + (now.month - birth.month);
  if (now.day < birth.day) months -= 1;
  return months < 0 ? 0 : months;
}

String _fmt(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

String _num(double v) =>
    v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
