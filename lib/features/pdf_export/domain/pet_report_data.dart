/// 按数据段分组的报表数据容器（纯 Dart）。
///
/// loader 只填模板声明过的段；没填的列表就是空的。
/// 渲染器拿到的是「一次渲染所需的一切」，不再接触数据库。
library;

import 'export_template.dart';

/// 宠物档案摘要。字段从 Pets 表平铺，渲染层不需要认识 drift 的 Pet 类。
class ReportPetProfile {
  const ReportPetProfile({
    required this.name,
    required this.speciesName,
    this.breed,
    this.sexLabel,
    this.birthDate,
    this.neutered = false,
    this.chipId,
    this.allergies,
    this.medicalHistory,
    this.specialNotes,
  });

  final String name;

  /// 物种显示名（来自 species_profiles，如「猫」/「玄凤鹦鹉」）。
  final String speciesName;
  final String? breed;

  /// 「公」/「母」/「性别未知」；未填写为 null。
  final String? sexLabel;

  /// 生日，yyyymmdd 整数已转成 DateTime；未填写为 null。
  final DateTime? birthDate;
  final bool neutered;
  final String? chipId;
  final String? allergies;
  final String? medicalHistory;
  final String? specialNotes;
}

/// 一次体重测量。
class ReportWeightPoint {
  const ReportWeightPoint({
    required this.measuredAt,
    required this.grams,
    this.note,
  });

  final DateTime measuredAt;
  final double grams;
  final String? note;
}

/// 一条健康时间轴事件（复用 timeline 的归一形状，纯 Dart 平铺）。
class ReportTimelineEvent {
  const ReportTimelineEvent({
    required this.kindLabel,
    required this.title,
    required this.occurredAt,
    this.subtitle = '',
    this.hospital,
    this.doctor,
    this.detail,
  });

  /// 中文类型名（就诊/疫苗/体重…），由 timelineKindStyles 映射。
  final String kindLabel;
  final String title;
  final DateTime occurredAt;
  final String subtitle;
  final String? hospital;
  final String? doctor;
  final String? detail;
}

/// 一条疫苗接种记录。
class ReportVaccine {
  const ReportVaccine({
    required this.name,
    required this.vaccinatedAt,
    this.hospital,
    this.batchNo,
    this.nextDueAt,
    this.reaction,
    this.note,
  });

  final String name;
  final DateTime vaccinatedAt;
  final String? hospital;
  final String? batchNo;
  final DateTime? nextDueAt;
  final String? reaction;
  final String? note;
}

/// 一条驱虫记录。
class ReportDeworming {
  const ReportDeworming({
    required this.kindLabel,
    required this.drugName,
    required this.usedAt,
    this.doseText,
    this.weightAtGrams,
    this.nextDueAt,
    this.note,
  });

  /// 「内驱」/「外驱」。
  final String kindLabel;
  final String drugName;
  final DateTime usedAt;
  final String? doseText;
  final double? weightAtGrams;
  final DateTime? nextDueAt;
  final String? note;
}

/// 一条兽医处方（原文呈现，不做换算结论）。
class ReportPrescription {
  const ReportPrescription({
    required this.drugName,
    required this.doseBasisLabel,
    required this.timesPerDay,
    required this.strengthText,
    required this.startAt,
    this.mgPerKg,
    this.mgPerTime,
    this.maxDailyMg,
    this.weightAtPrescriptionG,
    this.hospital,
    this.doctor,
    this.endAt,
    this.note,
  });

  final String drugName;

  /// 「每公斤体重」/「每次」。
  final String doseBasisLabel;
  final int timesPerDay;

  /// 「5 mg/片」这类规格文案。
  final String strengthText;
  final DateTime startAt;
  final double? mgPerKg;
  final double? mgPerTime;
  final double? maxDailyMg;
  final double? weightAtPrescriptionG;
  final String? hospital;
  final String? doctor;
  final DateTime? endAt;
  final String? note;
}

/// 一次给药记录（只含已给药）。
class ReportMedicationDose {
  const ReportMedicationDose({
    required this.medicationName,
    required this.givenAt,
    this.actualMg,
    this.plannedMg,
    this.isExtra = false,
    this.skipped = false,
    this.note,
  });

  final String medicationName;
  final DateTime givenAt;
  final double? actualMg;
  final double? plannedMg;
  final bool isExtra;
  final bool skipped;
  final String? note;
}

/// 一条用品库存。
class ReportSupply {
  const ReportSupply({
    required this.name,
    required this.category,
    this.totalUnits,
    this.remainingUnits,
    this.unitName,
    this.expireAt,
    this.usagePerDay,
  });

  final String name;
  final String category;
  final double? totalUnits;
  final double? remainingUnits;
  final String? unitName;
  final DateTime? expireAt;
  final double? usagePerDay;
}

/// 一条日常记录（饮水/进食/排便/陪伴/呕吐等）。
///
/// B12 全量档案要把「每天记了什么」也算进汇总，而日常记录不是健康事件：
/// 它是高频、无标题、以数值或枚举为主的流水，塞进 [ReportTimelineEvent]
/// 会让时间轴段变成噪声，所以单独一段。
class ReportDailyLog {
  const ReportDailyLog({
    required this.metricLabel,
    required this.occurredAt,
    this.valueText,
    this.note,
  });

  /// 指标中文名（补水/进食/排便…）。
  final String metricLabel;
  final DateTime occurredAt;

  /// 已经带好单位的显示文本（`120 mL` / `3 次` / `正常`），null 表示没填值。
  final String? valueText;
  final String? note;
}

/// 报表数据容器。字段按 [ExportSection] 分组，未声明的段保持空列表。
class PetReportData {
  PetReportData({
    this.profile,
    List<ReportWeightPoint>? weights,
    List<ReportTimelineEvent>? timeline,
    List<ReportMedicationDose>? medications,
    List<ReportVaccine>? vaccines,
    List<ReportDeworming>? dewormings,
    List<ReportPrescription>? prescriptions,
    List<ReportSupply>? supplies,
    List<ReportDailyLog>? dailyLogs,
  }) : weights = weights ?? <ReportWeightPoint>[],
       timeline = timeline ?? <ReportTimelineEvent>[],
       medications = medications ?? <ReportMedicationDose>[],
       vaccines = vaccines ?? <ReportVaccine>[],
       dewormings = dewormings ?? <ReportDeworming>[],
       prescriptions = prescriptions ?? <ReportPrescription>[],
       supplies = supplies ?? <ReportSupply>[],
       dailyLogs = dailyLogs ?? <ReportDailyLog>[];

  /// 宠物档案；null 表示 petProfile 段未被声明（或宠物不存在）。
  final ReportPetProfile? profile;
  final List<ReportWeightPoint> weights;
  final List<ReportTimelineEvent> timeline;
  final List<ReportMedicationDose> medications;
  final List<ReportVaccine> vaccines;
  final List<ReportDeworming> dewormings;
  final List<ReportPrescription> prescriptions;
  final List<ReportSupply> supplies;
  final List<ReportDailyLog> dailyLogs;

  /// 只覆盖传入的段，其余保持原样——渲染前补数、测试里局部改数都靠它。
  PetReportData copyWith({
    ReportPetProfile? profile,
    List<ReportWeightPoint>? weights,
    List<ReportTimelineEvent>? timeline,
    List<ReportMedicationDose>? medications,
    List<ReportVaccine>? vaccines,
    List<ReportDeworming>? dewormings,
    List<ReportPrescription>? prescriptions,
    List<ReportSupply>? supplies,
    List<ReportDailyLog>? dailyLogs,
  }) {
    return PetReportData(
      profile: profile ?? this.profile,
      weights: weights ?? this.weights,
      timeline: timeline ?? this.timeline,
      medications: medications ?? this.medications,
      vaccines: vaccines ?? this.vaccines,
      dewormings: dewormings ?? this.dewormings,
      prescriptions: prescriptions ?? this.prescriptions,
      supplies: supplies ?? this.supplies,
      dailyLogs: dailyLogs ?? this.dailyLogs,
    );
  }
}

/// 一条处方的展示行（PDF 各模板共用）。
///
/// v0.16 的口径：只写用户填的单次剂量与单位。老处方没有单次剂量时
/// [ReportPrescription.strengthText] 是空串 —— 这时**整段不拼**，
/// 否则会印出「阿莫西林 0 mg」这种由 strengthValue 默认 0 造出来的假规格。
String reportPrescriptionLine(ReportPrescription p) {
  return <String>[
    '· ${p.drugName}',
    if (p.strengthText.isNotEmpty) ' ${p.strengthText}',
    if (p.timesPerDay > 1) ' · 每天 ${p.timesPerDay} 次',
    if (p.endAt != null) ' · 至 ${_ymd(p.endAt!)}',
  ].join();
}

/// `yyyy-MM-dd`。domain 层不能反向依赖 data 层的 `pdfFmtDate`，这里留一份
/// 同格式实现（两处都不许变格式，否则同一份 PDF 里日期会不一致）。
String _ymd(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';
