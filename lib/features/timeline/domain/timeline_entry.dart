import 'package:flutter/material.dart';

import 'exam_category.dart';

/// 时间轴条目类型的展示语义。
///
/// 类型只影响「显示成什么颜色的点、什么字」，不影响数据 ——
/// 数据里的 kind 是自由字符串（体检、手术、异常都可能有新类型），
/// 新增类型只在这里加一行，不要在页面里写 switch。
enum TimelineTone { brand, mint, sky, danger, neutral }

class TimelineKindStyle {
  const TimelineKindStyle(this.label, this.tone);
  final String label;
  final TimelineTone tone;
}

const Map<String, TimelineKindStyle> timelineKindStyles =
    <String, TimelineKindStyle>{
      'visit': TimelineKindStyle('就诊', TimelineTone.brand),
      'illness': TimelineKindStyle('疾病', TimelineTone.danger),
      'vaccine': TimelineKindStyle('疫苗', TimelineTone.mint),
      'deworm': TimelineKindStyle('驱虫', TimelineTone.mint),
      'medication': TimelineKindStyle('用药', TimelineTone.brand),
      'exam': TimelineKindStyle('检查', TimelineTone.sky),
      'surgery': TimelineKindStyle('手术', TimelineTone.danger),
      'allergy': TimelineKindStyle('过敏', TimelineTone.danger),
      'weight': TimelineKindStyle('体重', TimelineTone.mint),
      'daily': TimelineKindStyle('日常', TimelineTone.sky),
      'other': TimelineKindStyle('其他', TimelineTone.neutral),
    };

/// 一条时间轴记录。四个来源表（health_events / weights / vaccines /
/// dewormings）在仓储层被映射成同一形状，页面只需要认识它。
class TimelineEntry {
  const TimelineEntry({
    required this.id,
    required this.kind,
    required this.title,
    required this.occurredAt,
    this.subtitle = '',
    this.costCents,
    this.attachmentCount = 0,
    this.attachmentPaths = const <String>[],
    this.attachmentCategories = const <String, ExamCategory>{},
    this.sourceTable,
    this.sourceId,
    this.hospital,
    this.doctor,
    this.detail,
  });
  final String id;

  /// 与 [timelineKindStyles] 的键对应；未知值按 other 显示但保留原文。
  final String kind;
  final String title;
  final String subtitle;
  final DateTime occurredAt;
  final int? costCents;
  final int attachmentCount;

  /// 附件文件的相对文件名（MediaStore 负责还原绝对路径）。
  ///
  /// 只存文件名不存绝对路径：iOS 的沙盒目录升级后会变，
  /// 把绝对路径写进库里等于把附件全部弄丢。
  final List<String> attachmentPaths;

  /// 文件名 → 检查类型。只对 PDF 附件有意义（A13 分类）。
  ///
  /// 为什么挂在条目上而不是去查库：缩略图区与筛选都要用，
  /// 每次重建再查一遍库没必要；loadAll 已经顺手把 attachments 读出来了。
  /// 没登记的文件名当作 [ExamCategory.other]。
  final Map<String, ExamCategory> attachmentCategories;

  /// 这条记录上所有 PDF 附件的检查类型（去重，按字典顺序）。
  ///
  /// 筛选「有血常规的记录」用：一条记录可能挂了血常规 + B超两张单子，
  /// 任一张命中就算这条命中。
  List<ExamCategory> get examCategories {
    if (attachmentCategories.isEmpty) return const <ExamCategory>[];
    final Set<ExamCategory> hit = <ExamCategory>{};
    for (final String path in attachmentPaths) {
      final ExamCategory? c = attachmentCategories[path];
      if (c != null) hit.add(c);
    }
    final List<ExamCategory> out = hit.toList()..sort(
      (ExamCategory a, ExamCategory b) => a.index.compareTo(b.index),
    );
    return out;
  }

  /// 这条记录算不算 [category] 这一类检查。
  bool hasExamCategory(ExamCategory category) =>
      examCategories.contains(category);

  /// 反查用：'health_events' / 'weights' / 'vaccines' / 'dewormings'。
  /// 原始行的主键（去掉 'w-'/'v-'/'d-' 前缀后的真实 id），编辑与删除都要它。
  final String? sourceId;

  /// 反查来源表，编辑与删除按它分发。
  final String? sourceTable;

  /// 只有 health_events 有这几列。编辑时要回填，否则用户会以为改一次就丢一次。
  final String? hospital;
  final String? doctor;
  final String? detail;

  /// 这一类记录能不能在这里直接改。体重能改，其余先只给删。
  bool get isEditable => kind == 'weight' || sourceTable == 'health_events';

  bool get hasCost => costCents != null && costCents! > 0;

  TimelineKindStyle get style =>
      timelineKindStyles[kind] ??
      const TimelineKindStyle('其他', TimelineTone.neutral);

  String get kindLabel => style.label;

  /// 「¥520」/「¥12.50」—— 分转元，整数不带小数。
  String get costText {
    if (!hasCost) return '';
    final int yuan = costCents! ~/ 100;
    final int cents = costCents! % 100;
    if (cents == 0) return '¥$yuan';
    return '¥$yuan.${cents.toString().padLeft(2, '0')}';
  }
}

/// 一个月分组。
class MonthGroup {
  const MonthGroup(this.year, this.month, this.entries);
  final int year;
  final int month;
  final List<TimelineEntry> entries;

  String get label => '$year 年 $month 月';
}

/// 按「年-月」倒序分组，组内按时间倒序。
///
/// 时间轴必须倒序：最近发生的事在最上面，否则每次打开都要往下翻。
List<MonthGroup> groupByMonth(List<TimelineEntry> entries) {
  final List<TimelineEntry> sorted = List<TimelineEntry>.of(entries)
    ..sort(
      (TimelineEntry a, TimelineEntry b) =>
          b.occurredAt.compareTo(a.occurredAt),
    );

  final List<MonthGroup> groups = <MonthGroup>[];
  int? currentYear;
  int? currentMonth;
  List<TimelineEntry> bucket = <TimelineEntry>[];

  void flush() {
    if (bucket.isEmpty) return;
    groups.add(
      MonthGroup(currentYear!, currentMonth!, List<TimelineEntry>.of(bucket)),
    );
    bucket = <TimelineEntry>[];
  }

  for (final TimelineEntry e in sorted) {
    if (currentYear != e.occurredAt.year ||
        currentMonth != e.occurredAt.month) {
      flush();
      currentYear = e.occurredAt.year;
      currentMonth = e.occurredAt.month;
    }
    bucket.add(e);
  }
  flush();
  return groups;
}

/// 类型筛选。'all' 表示不过滤。
///
/// 用「命中集合」而不是逐个 if：调用方拿 kind 列表直接喂进来，
/// 多选题将来不用改签名。
List<TimelineEntry> filterByKinds(
  List<TimelineEntry> entries,
  Set<String> kinds,
) {
  if (kinds.isEmpty || kinds.contains('all')) return entries;
  return entries.where((TimelineEntry e) => kinds.contains(e.kind)).toList();
}

/// 时间轴里出现过的类型（按固定顺序，未知类型排在后面）。
List<String> availableKinds(List<TimelineEntry> entries) {
  final Set<String> present = entries.map((TimelineEntry e) => e.kind).toSet();
  final List<String> ordered = <String>[
    for (final String k in timelineKindStyles.keys)
      if (present.contains(k)) k,
  ];
  ordered.addAll(
    present.where((String k) => !timelineKindStyles.containsKey(k)).toList()
      ..sort(),
  );
  return ordered;
}

/// 时间轴里出现过的检查类型（A13，按字典顺序）。
///
/// 和 [availableKinds] 同一个思路：只把真正有单子的类型摆出来，
/// 免得筛选栏上挂一排点了没结果的空档。
List<ExamCategory> availableExamCategories(List<TimelineEntry> entries) {
  final Set<ExamCategory> present = <ExamCategory>{
    for (final TimelineEntry e in entries) ...e.examCategories,
  };
  return present.toList()
    ..sort((ExamCategory a, ExamCategory b) => a.index.compareTo(b.index));
}

/// 时间范围筛选档位（PRD P0-2：7 / 30 / 90 / 365 天 + 自定义）。
enum TimelineRangePreset { all, days7, days30, days90, days365, custom }

extension TimelineRangePresetX on TimelineRangePreset {
  String get label {
    switch (this) {
      case TimelineRangePreset.all:
        return '全部时间';
      case TimelineRangePreset.days7:
        return '近 7 天';
      case TimelineRangePreset.days30:
        return '近 30 天';
      case TimelineRangePreset.days90:
        return '近 90 天';
      case TimelineRangePreset.days365:
        return '近 365 天';
      case TimelineRangePreset.custom:
        return '自定义';
    }
  }

  /// 固定档位的天数；all 与 custom 没有固定天数。
  int? get days {
    switch (this) {
      case TimelineRangePreset.days7:
        return 7;
      case TimelineRangePreset.days30:
        return 30;
      case TimelineRangePreset.days90:
        return 90;
      case TimelineRangePreset.days365:
        return 365;
      case TimelineRangePreset.all:
      case TimelineRangePreset.custom:
        return null;
    }
  }
}

/// 时间轴筛选条件：类型多选 + 时间范围 + 关键词，三者可叠加。
///
/// 抽成不可变值对象是为了让「筛选」这件事能被纯函数单测覆盖 ——
/// 靠页面上手点四个组合再截图，回归成本太高，也说不清边界日到底含不含。
class TimelineFilter {
  const TimelineFilter({
    this.kinds = const <String>{},
    this.exams = const <ExamCategory>{},
    this.preset = TimelineRangePreset.all,
    this.customRange,
    this.query = '',
  });

  /// 命中类型集合。空集或含 'all' 表示不按类型过滤。
  final Set<String> kinds;

  /// 检查类型（A13）。空集表示不按检查类型过滤。
  ///
  /// 与 [kinds] 是两层：kinds 过滤「这是就诊还是检查」，
  /// exams 过滤「这张检查单是血常规还是 B超」。两层可叠加。
  final Set<ExamCategory> exams;
  final TimelineRangePreset preset;

  /// 仅 [preset] == custom 时生效。
  final DateTimeRange? customRange;
  final String query;

  static const String all = 'all';

  bool get hasKindFilter => kinds.isNotEmpty && !kinds.contains(all);

  bool get hasExamFilter => exams.isNotEmpty;

  bool get hasTimeFilter =>
      preset != TimelineRangePreset.all &&
      (preset != TimelineRangePreset.custom || customRange != null);

  String get keyword => query.trim();

  bool get hasKeyword => keyword.isNotEmpty;

  bool get isEmpty =>
      !hasKindFilter && !hasExamFilter && !hasTimeFilter && !hasKeyword;

  /// 窗口起点（含当天）：近 7 天 = 从今天 0 点往前数 6 天，共 7 个自然日。
  DateTime? startOf(DateTime now) {
    final int? d = preset.days;
    if (d != null) {
      final DateTime today = DateTime(now.year, now.month, now.day);
      return today.subtract(Duration(days: d - 1));
    }
    final DateTimeRange? r = customRange;
    if (preset == TimelineRangePreset.custom && r != null) {
      return DateTime(r.start.year, r.start.month, r.start.day);
    }
    return null;
  }

  /// 窗口终点（不含）：自定义结束日当天整天都算在内，所以往后推一天。
  DateTime? endExclusive(DateTime now) {
    if (preset != TimelineRangePreset.custom) return null;
    final DateTimeRange? r = customRange;
    if (r == null) return null;
    return DateTime(
      r.end.year,
      r.end.month,
      r.end.day,
    ).add(const Duration(days: 1));
  }

  bool matches(TimelineEntry e, DateTime now) {
    if (hasKindFilter && !kinds.contains(e.kind)) return false;
    if (hasExamFilter && !exams.any(e.hasExamCategory)) return false;
    final DateTime? from = startOf(now);
    if (from != null && e.occurredAt.isBefore(from)) return false;
    final DateTime? to = endExclusive(now);
    if (to != null && !e.occurredAt.isBefore(to)) return false;
    if (hasKeyword) {
      final String q = keyword.toLowerCase();
      final List<String?> fields = <String?>[
        e.title,
        e.subtitle,
        e.detail,
        e.hospital,
        e.doctor,
        // 搜索「血常规」「B超」也要能搜到这条件：类型名不在标题里。
        for (final ExamCategory c in e.examCategories) c.label,
      ];
      final bool hit = fields.any(
        (String? f) => f != null && f.toLowerCase().contains(q),
      );
      if (!hit) return false;
    }
    return true;
  }

  List<TimelineEntry> apply(
    List<TimelineEntry> entries, {
    required DateTime now,
  }) {
    if (isEmpty) return entries;
    return entries
        .where((TimelineEntry e) => matches(e, now))
        .toList(growable: false);
  }
}

/// 时间轴点的颜色。
Color toneColor(TimelineTone tone) {
  switch (tone) {
    case TimelineTone.brand:
      return const Color(0xFFF2A15E);
    case TimelineTone.mint:
      return const Color(0xFF7FB98A);
    case TimelineTone.sky:
      return const Color(0xFF8FA9C0);
    case TimelineTone.danger:
      return const Color(0xFFD9756B);
    case TimelineTone.neutral:
      return const Color(0xFFBDB3A7);
  }
}
