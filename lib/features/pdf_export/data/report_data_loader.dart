/// 按模板声明的数据段从库里取数。
///
/// 复用已有查询形状（软删过滤 + 倒序），不重写时间轴归并——
/// timeline 段直接走 [TimelineRepository.loadAll] 的现成结果再平铺。
library;

import 'package:drift/drift.dart' hide isNull;

import '../../../data/db/app_database.dart';
import '../../timeline/data/timeline_repository.dart';
import '../../timeline/domain/timeline_entry.dart';
import '../domain/export_template.dart';
import '../domain/pet_report_data.dart';
import '../../dosing/domain/dose_types.dart' show describeSingleDose;
import '../../today/domain/today_cards.dart'
    show enumLabelOf, metricLabelOf, stoolLabels;

/// 数据加载器。一个实例绑一个库（跟其他 repository 一致）。
class ReportDataLoader {
  ReportDataLoader(this.db);

  final AppDatabase db;

  /// 按模板声明取数。[rangeEnd]/[rangeStart] 为 null 表示不限制时间。
  /// 范围过滤统一按「记录发生时间」判断，只影响列表段，不影响档案。
  Future<PetReportData> load(
    String petId,
    Set<ExportSection> sections, {
    DateTime? rangeStart,
    DateTime? rangeEnd,
  }) async {
    PetReportData data = PetReportData();

    if (sections.contains(ExportSection.petProfile)) {
      final ReportPetProfile? profile = await _loadProfile(petId);
      data = data.copyWith(profile: profile);
    }

    final int? startMs = rangeStart?.millisecondsSinceEpoch;
    final int? endMs = rangeEnd?.millisecondsSinceEpoch;

    if (sections.contains(ExportSection.weights)) {
      data = data.copyWith(weights: await _loadWeights(petId, startMs, endMs));
    }

    if (sections.contains(ExportSection.timeline)) {
      data = data.copyWith(timeline: await _loadTimeline(petId, startMs, endMs));
    }

    if (sections.contains(ExportSection.medications)) {
      data = data.copyWith(
        medications: await _loadDoses(petId, startMs, endMs),
      );
    }

    if (sections.contains(ExportSection.vaccines)) {
      data = data.copyWith(vaccines: await _loadVaccines(petId, startMs, endMs));
    }

    if (sections.contains(ExportSection.dewormings)) {
      data = data.copyWith(
        dewormings: await _loadDewormings(petId, startMs, endMs),
      );
    }

    if (sections.contains(ExportSection.prescriptions)) {
      data = data.copyWith(
        prescriptions: await _loadPrescriptions(petId, startMs, endMs),
      );
    }

    if (sections.contains(ExportSection.supplies)) {
      data = data.copyWith(supplies: await _loadSupplies(petId));
    }

    if (sections.contains(ExportSection.dailyLogs)) {
      data = data.copyWith(
        dailyLogs: await _loadDailyLogs(petId, startMs, endMs),
      );
    }

    return data;
  }

  Future<ReportPetProfile?> _loadProfile(String petId) async {
    final Pet? pet =
        await (db.select(db.pets)..where(($PetsTable t) => t.id.equals(petId)))
            .getSingleOrNull();
    if (pet == null) return null;

    // 物种显示名：与 pet_repository 同一查法。
    final SpeciesProfile? profile =
        await (db.select(db.speciesProfiles)
              ..where(($SpeciesProfilesTable t) => t.code.equals(pet.species)))
            .getSingleOrNull();

    final String? birth = pet.birthDate == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(pet.birthDate!)
              .toIso8601String()
              .substring(0, 10);

    return ReportPetProfile(
      name: pet.name,
      speciesName: profile?.displayName ?? pet.species,
      breed: pet.breed,
      sexLabel: pet.sex == null || pet.sex!.isEmpty
          ? null
          : switch (pet.sex!) {
              'male' => '公',
              'female' => '母',
              _ => '性别未知',
            },
      birthDate: birth == null
          ? null
          : DateTime.parse('${birth}T00:00:00'),
      neutered: pet.neutered,
      chipId: pet.chipId,
      allergies: pet.allergies,
      medicalHistory: pet.medicalHistory,
      specialNotes: pet.specialNotes,
    );
  }

  Future<List<ReportWeightPoint>> _loadWeights(
    String petId,
    int? startMs,
    int? endMs,
  ) async {
    final List<Weight> rows =
        await (db.select(db.weights)
              ..where(
                ($WeightsTable t) =>
                    t.petId.equals(petId) &
                    t.deletedAt.isNull() &
                    _range(t.measuredAt, startMs, endMs),
              )
              ..orderBy(<OrderingTerm Function($WeightsTable)>[
                ($WeightsTable t) => OrderingTerm.desc(t.measuredAt),
              ]))
            .get();
    return <ReportWeightPoint>[
      for (final Weight w in rows)
        ReportWeightPoint(
          measuredAt: DateTime.fromMillisecondsSinceEpoch(w.measuredAt),
          grams: w.grams,
          note: w.note,
        ),
    ];
  }

  /// 时间轴复用现有归并结果（四来源表 + 日常汇总），再按范围过滤平铺。
  Future<List<ReportTimelineEvent>> _loadTimeline(
    String petId,
    int? startMs,
    int? endMs,
  ) async {
    final List<TimelineEntry> entries = await TimelineRepository(
      db,
    ).loadAll(petId);
    return <ReportTimelineEvent>[
      for (final TimelineEntry e in entries)
        if (_inRange(e.occurredAt.millisecondsSinceEpoch, startMs, endMs))
          ReportTimelineEvent(
            kindLabel: e.kindLabel,
            title: e.title,
            occurredAt: e.occurredAt,
            subtitle: e.subtitle,
            hospital: e.hospital,
            doctor: e.doctor,
            detail: e.detail,
          ),
    ];
  }

  Future<List<ReportMedicationDose>> _loadDoses(
    String petId,
    int? startMs,
    int? endMs,
  ) async {
    final List<MedicationDose> doses =
        await (db.select(db.medicationDoses)
              ..where(
                ($MedicationDosesTable t) =>
                    t.petId.equals(petId) &
                    t.deletedAt.isNull() &
                    t.givenAt.isNotNull() &
                    _range(t.givenAt, startMs, endMs),
              )
              ..orderBy(<OrderingTerm Function($MedicationDosesTable)>[
                ($MedicationDosesTable t) => OrderingTerm.desc(t.givenAt),
              ]))
            .get();
    if (doses.isEmpty) return const <ReportMedicationDose>[];

    final List<Medication> meds = await db.select(db.medications).get();
    final Map<String, Medication> medById = <String, Medication>{
      for (final Medication m in meds) m.id: m,
    };

    return <ReportMedicationDose>[
      for (final MedicationDose d in doses)
        ReportMedicationDose(
          medicationName: medById[d.medicationId]?.name ?? '用药',
          givenAt: DateTime.fromMillisecondsSinceEpoch(d.givenAt ?? d.scheduledAt),
          actualMg: d.actualMg,
          plannedMg: d.plannedMg,
          isExtra: d.isExtra,
          skipped: d.skipped,
          note: d.note,
        ),
    ];
  }

  Future<List<ReportVaccine>> _loadVaccines(
    String petId,
    int? startMs,
    int? endMs,
  ) async {
    final List<Vaccine> rows =
        await (db.select(db.vaccines)
              ..where(
                ($VaccinesTable t) =>
                    t.petId.equals(petId) &
                    t.deletedAt.isNull() &
                    _range(t.vaccinatedAt, startMs, endMs),
              )
              ..orderBy(<OrderingTerm Function($VaccinesTable)>[
                ($VaccinesTable t) => OrderingTerm.desc(t.vaccinatedAt),
              ]))
            .get();
    return <ReportVaccine>[
      for (final Vaccine v in rows)
        ReportVaccine(
          name: v.name,
          vaccinatedAt: DateTime.fromMillisecondsSinceEpoch(v.vaccinatedAt),
          hospital: v.hospital,
          batchNo: v.batchNo,
          nextDueAt: v.nextDueAt == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(v.nextDueAt!),
          reaction: v.reaction,
          note: v.note,
        ),
    ];
  }

  Future<List<ReportDeworming>> _loadDewormings(
    String petId,
    int? startMs,
    int? endMs,
  ) async {
    final List<Deworming> rows =
        await (db.select(db.dewormings)
              ..where(
                ($DewormingsTable t) =>
                    t.petId.equals(petId) &
                    t.deletedAt.isNull() &
                    _range(t.usedAt, startMs, endMs),
              )
              ..orderBy(<OrderingTerm Function($DewormingsTable)>[
                ($DewormingsTable t) => OrderingTerm.desc(t.usedAt),
              ]))
            .get();
    return <ReportDeworming>[
      for (final Deworming d in rows)
        ReportDeworming(
          kindLabel: d.kind == 'internal' ? '内驱' : '外驱',
          drugName: d.drugName,
          usedAt: DateTime.fromMillisecondsSinceEpoch(d.usedAt),
          doseText: d.doseText,
          weightAtGrams: d.weightAtGrams,
          nextDueAt: d.nextDueAt == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(d.nextDueAt!),
          note: d.note,
        ),
    ];
  }

  Future<List<ReportPrescription>> _loadPrescriptions(
    String petId,
    int? startMs,
    int? endMs,
  ) async {
    final List<Prescription> rows =
        await (db.select(db.prescriptions)
              ..where(
                ($PrescriptionsTable t) =>
                    t.petId.equals(petId) &
                    t.deletedAt.isNull() &
                    _range(t.startAt, startMs, endMs),
              )
              ..orderBy(<OrderingTerm Function($PrescriptionsTable)>[
                ($PrescriptionsTable t) => OrderingTerm.desc(t.startAt),
              ]))
            .get();
    return <ReportPrescription>[
      for (final Prescription p in rows)
        ReportPrescription(
          drugName: p.drugName,
          doseBasisLabel: p.doseBasis == 'per_kg' ? '每公斤体重' : '每次',
          timesPerDay: p.timesPerDay,
          // v0.16：处方只记用户填的单次剂量，不再有「规格 mg」的概念。
          // 老处方没有单次剂量时给空串，由渲染层决定不拼（否则会印出
          // 「药名 0 mg」——strengthValue 默认 0 造成的假象）。
          strengthText: _doseText(p),
          startAt: DateTime.fromMillisecondsSinceEpoch(p.startAt),
          // 不再从库里读换算类老列（mgPerKg / mgPerTime / maxDailyMg /
          // weightAtPrescriptionG）：2026-11-25 口径是"只记录用户填的单次
          // 剂量"。列留在库表里不迁移，但 PDF 不再取用。
          hospital: p.hospital,
          doctor: p.doctor,
          endAt: p.endAt == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(p.endAt!),
          note: p.note,
        ),
    ];
  }

  /// 处方的「单次剂量」展示文本：「每次 0.3 片」。
  ///
  /// 老处方（v0.15 之前）没有单次剂量，[describeSingleDose] 会返回 `—`，
  /// 这里返回空串让渲染层整段不拼 —— 印一个「0 mg」比不印更误导。
  String _doseText(Prescription p) {
    final String text = describeSingleDose(
      value: p.singleDoseValue,
      doseUnitCode: p.doseUnit,
    );
    return text == '—' ? '' : '每次 $text';
  }

  /// 日常记录：高频流水，按时间倒序；每条的显示值在这里拼好
  /// （页面层的单位规则：补水 mL、进食 g、排便「N 次 + 性状」，
  /// 其它指标数值不带单位 —— 与 today_cards 保持一致）。
  Future<List<ReportDailyLog>> _loadDailyLogs(
    String petId,
    int? startMs,
    int? endMs,
  ) async {
    final List<DailyLog> rows =
        await (db.select(db.dailyLogs)
              ..where(
                ($DailyLogsTable t) =>
                    t.petId.equals(petId) &
                    t.deletedAt.isNull() &
                    _range(t.occurredAt, startMs, endMs),
              )
              ..orderBy(<OrderingTerm Function($DailyLogsTable)>[
                ($DailyLogsTable t) => OrderingTerm.desc(t.occurredAt),
              ]))
            .get();

    return <ReportDailyLog>[
      for (final DailyLog l in rows)
        ReportDailyLog(
          metricLabel: metricLabelOf(l.metric),
          occurredAt: DateTime.fromMillisecondsSinceEpoch(l.occurredAt),
          valueText: _dailyLogValue(l),
          note: l.note,
        ),
    ];
  }

  /// 一条日常记录的显示值。枚举优先（「正常」比「1」有意义），
  /// 数值按指标带单位；两者都没有就返回 null，渲染层显示「—」。
  String? _dailyLogValue(DailyLog l) {
    final String? rawEnum = l.valueEnum;
    if (rawEnum != null && rawEnum.isNotEmpty) {
      // 枚举全交给 enumLabelOf：护理（梳毛/换猫砂…）以前在这里原样印英文，
      // 因为这份只映射了 stool（REPORT 2026-12-04 S2#1 的连带问题）。
      if (l.metric == 'stool') return stoolLabels[rawEnum] ?? rawEnum;
      return enumLabelOf(l.metric, rawEnum);
    }
    final double? v = l.valueNum;
    if (v == null) return null;
    return switch (l.metric) {
      'water' => '${_num(v)} mL',
      'food' => '${_num(v)} g',
      _ => _num(v),
    };
  }

  Future<List<ReportSupply>> _loadSupplies(String petId) async {
    final List<Supply> rows =
        await (db.select(db.supplies)
              ..where(($SuppliesTable t) => t.petId.equals(petId) & t.deletedAt.isNull())
              ..orderBy(<OrderingTerm Function($SuppliesTable)>[
                ($SuppliesTable t) => OrderingTerm.desc(t.createdAt),
              ]))
            .get();
    return <ReportSupply>[
      for (final Supply s in rows)
        ReportSupply(
          name: s.name,
          category: s.category,
          totalUnits: s.totalUnits,
          remainingUnits: s.remainingUnits,
          unitName: s.unitName,
          expireAt: s.expireAt == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(s.expireAt!),
          usagePerDay: s.usagePerDay,
        ),
    ];
  }

  /// 列范围条件；start/end 都为 null 时返回恒真（drift 需要 Expression）。
  Expression<bool> _range(Expression<int> col, int? startMs, int? endMs) {
    Expression<bool> cond = const Constant(true);
    if (startMs != null) {
      cond = cond & col.isBiggerOrEqualValue(startMs);
    }
    if (endMs != null) {
      cond = cond & col.isSmallerOrEqualValue(endMs);
    }
    return cond;
  }

  bool _inRange(int ms, int? startMs, int? endMs) {
    if (startMs != null && ms < startMs) return false;
    if (endMs != null && ms > endMs) return false;
    return true;
  }

  String _num(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
}
