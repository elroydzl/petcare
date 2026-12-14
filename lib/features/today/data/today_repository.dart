import 'dart:convert';

import 'package:drift/drift.dart';

import '../../../data/db/app_database.dart';
import '../../analytics/data/analytics_repository.dart';
import '../../dosing/domain/compute_freshness.dart';
import '../../pets/domain/senior_status.dart';

import '../domain/today_cards.dart';
import '../../../core/id.dart';

/// 首页需要的一切，一次读完。
///
/// 刻意不在页面上分别 watch 五张表：首页的每个数字都依赖"当前宠物"，
/// 分散 watch 会出现"切了宠物但卡片还是上一只"的错位。
class TodayView {
  const TodayView({
    required this.pets,
    required this.activePet,
    required this.profile,
    required this.cards,
    required this.logs,
    required this.weightText,
    required this.latestGrams,
    required this.measuredAt,
    required this.freshness,
    required this.useGram,
    this.medGiven = 0,
    this.medPlanned = 0,
    this.isSenior = false,
  });

  final List<Pet> pets;
  final Pet? activePet;
  final SpeciesProfile? profile;
  final List<TodayCard> cards;
  final List<DayLogPoint> logs;

  final String weightText;
  final double? latestGrams;
  final DateTime? measuredAt;
  final FreshnessResult freshness;
  final bool useGram;

  /// 今日已给 / 计划总次数。数据在 medication_doses，不在 daily_logs。
  final int medGiven;
  final int medPlanned;

  /// 当前宠物是否已进入老年期（FUT-001）。首页据此挂老年提示条。
  final bool isSenior;

  bool get hasPet => activePet != null;
}

class TodayRepository {
  TodayRepository(this.db);

  final AppDatabase db;

  static const String _activePetKey = 'today.active_pet';

  /// 首页数据流。
  ///
  /// 必须监听「会改变首页任何数字」的所有表，而不是只监听 pets：
  /// 之前只 watch(db.pets) 导致记了补水/排便/体重后界面毫无反应（真机 bug）。
  /// 用 tableUpdates 而不是 customSelect(...).watch()：后者会"查询结果驱动再查询"，
  /// 在 widget test 里流永不静止，pumpAndSettle 会死等。
  Stream<TodayView> watch() async* {
    yield await load();
    await for (final Set<TableUpdate> _ in db.tableUpdates(
      TableUpdateQuery.onAllTables(<TableInfo<Table, dynamic>>[
        db.pets,
        db.dailyLogs,
        db.weights,
        db.uiPrefs,
        db.speciesProfiles,
        // PC-019：load() 里读这三张表算「今日已给 x/y 次」，
        // 漏掉它们就会在给完药之后首页用药卡不动。
        db.medicationDoses,
        db.medications,
        db.prescriptions,
        // 今日记录流水同步展示今天登记的健康事件、疫苗与驱虫。
        db.healthEvents,
        db.vaccines,
        db.dewormings,
      ]),
    )) {
      yield await load();
    }
  }

  Future<TodayView> load() async {
    final List<Pet> pets =
        await (db.select(db.pets)
              ..where(
                ($PetsTable t) =>
                    t.deletedAt.isNull() & t.archived.equals(false),
              )
              ..orderBy(<OrderingTerm Function($PetsTable)>[
                ($PetsTable t) => OrderingTerm.asc(t.createdAt),
              ]))
            .get();

    if (pets.isEmpty) {
      return TodayView(
        pets: const <Pet>[],
        activePet: null,
        profile: null,
        cards: const <TodayCard>[],
        logs: const <DayLogPoint>[],
        weightText: '',
        latestGrams: null,
        measuredAt: null,
        freshness: computeFreshness(lastMeasuredAt: null, now: DateTime.now()),
        useGram: false,
      );
    }

    final String? savedId = await _readPref(_activePetKey);
    Pet active = pets.first;
    for (final Pet p in pets) {
      if (p.id == savedId) active = p;
    }

    final SpeciesProfile? profile =
        await (db.select(db.speciesProfiles)..where(
              ($SpeciesProfilesTable t) => t.code.equals(active.species),
            ))
            .getSingleOrNull();

    final bool useGram = profile?.weightUnit == 'g';
    final FreshnessThresholds thresholds = FreshnessThresholds(
      freshDays: profile?.weightFreshDays ?? 14,
      staleDays: profile?.weightStaleDays ?? 45,
      precisionUnitIsGram: useGram,
    );

    final List<Weight> weights =
        await (db.select(db.weights)
              ..where(
                ($WeightsTable t) =>
                    t.petId.equals(active.id) & t.deletedAt.isNull(),
              )
              ..orderBy(<OrderingTerm Function($WeightsTable)>[
                ($WeightsTable t) => OrderingTerm.desc(t.measuredAt),
              ])
              ..limit(12))
            .get();

    final List<Weight> ascending = weights.reversed.toList();
    final Weight? latest = weights.isEmpty ? null : weights.first;
    final DateTime now = DateTime.now();
    final DateTime? measuredAt = latest == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(latest.measuredAt);

    final List<DailyLog> todayRows = await _todayRows(active.id, now);
    final List<DayLogPoint> points = todayRows
        .map(
          (DailyLog r) => DayLogPoint(
            id: r.id,
            metric: r.metric,
            occurredAt: DateTime.fromMillisecondsSinceEpoch(r.occurredAt),
            valueNum: r.valueNum,
            valueEnum: r.valueEnum,
          ),
        )
        .toList();

    final FreshnessResult freshness = computeFreshness(
      lastMeasuredAt: measuredAt,
      now: now,
      thresholds: thresholds,
    );

    final String weightText = latest == null
        ? ''
        : formatWeight(grams: latest.grams, useGram: useGram);

    final List<String> metricKeys = _parseMetricKeys(profile?.dailyMetricsJson);

    final Weight? previous = ascending.length >= 2
        ? ascending[ascending.length - 2]
        : null;
    // 用药次数：首页卡片要显示「今日 1/2 次」。给药记录在 medication_doses，
    // 计划次数在 prescriptions.timesPerDay（一只宠物可能同时有多条在用处方）。
    final DateTime dayStart = DateTime(now.year, now.month, now.day);
    int medGiven = 0;
    int medPlanned = 0;
    final List<MedicationDose> doseRows = await (db.select(db.medicationDoses)
          ..where(($MedicationDosesTable t) =>
              t.petId.equals(active.id) &
              t.deletedAt.isNull() &
              t.givenAt.isNotNull()))
        .get();
    for (final MedicationDose d in doseRows) {
      final DateTime g = DateTime.fromMillisecondsSinceEpoch(d.givenAt!);
      // 比的是"是不是今天"，不是"在不在此刻之前"——下午看首页时，上午给的药也得算进去。
      if (!g.isBefore(dayStart)) medGiven++;
    }
    final List<Medication> medRows = await (db.select(db.medications)
          ..where(($MedicationsTable t) =>
              t.petId.equals(active.id) &
              t.deletedAt.isNull() &
              t.active.equals(true)))
        .get();
    if (medRows.isNotEmpty) {
      final Set<String> rxIds = <String>{
        for (final Medication m in medRows)
          if (m.prescriptionId != null) m.prescriptionId!,
      };
      // A8 同族：已结束（endAt 已过）或已软删的处方不再算进「今日计划次数」。
      //
      // 为什么只按 medications 反查不够：`stopPrescription` 只把处方的
      // `endAt` 写成 now，`medications` 行仍是 `active = true`、`deletedAt`
      // 为空。只按 medications 反查就会把一个已经停掉的疗程算成
      // 「今天该吃 N 次 · 去记录」，而用药页（`_activePrescription` 已按
      // endAt 过滤）此时显示的是「没有在用处方」—— 两个页面自相矛盾，
      // 且首页在催用户给一个已经结束的疗程喂药。
      //
      // `endAt` 为空 = 无期限，照旧计入；`endAt` 是当天 23:59:59.999
      // （表单口径），所以「结束日当天」仍然算在疗程内。
      final int nowMs = now.millisecondsSinceEpoch;
      final List<Prescription> rxs =
          await (db.select(db.prescriptions)..where(
                ($PrescriptionsTable t) =>
                    t.deletedAt.isNull() &
                    (t.endAt.isNull() | t.endAt.isBiggerThanValue(nowMs)),
              ))
              .get();
      for (final Prescription r in rxs) {
        if (rxIds.contains(r.id)) medPlanned += r.timesPerDay;
      }
    }


    final int dayStartMs = dayStart.millisecondsSinceEpoch;
    final int dayEndMs = dayStart
        .add(const Duration(days: 1))
        .millisecondsSinceEpoch;

    // 合并今天登记的健康事件、疫苗与驱虫到「今日记录」流水，
    // 保证用户刚保存就诊/检查/手术/症状/疫苗/驱虫后，首页立刻可见。
    final List<DayLogPoint> mergedLogs = List<DayLogPoint>.of(points);
    final List<HealthEvent> todayEvents =
        await (db.select(db.healthEvents)..where(
              ($HealthEventsTable t) =>
                  t.petId.equals(active.id) &
                  t.deletedAt.isNull() &
                  t.occurredAt.isBiggerOrEqualValue(dayStartMs) &
                  t.occurredAt.isSmallerThanValue(dayEndMs),
            ))
            .get();
    for (final HealthEvent e in todayEvents) {
      mergedLogs.add(
        DayLogPoint(
          metric: 'event:${e.type}',
          occurredAt: DateTime.fromMillisecondsSinceEpoch(e.occurredAt),
          valueEnum: e.title,
        ),
      );
    }
    final List<Vaccine> todayVaccines =
        await (db.select(db.vaccines)..where(
              ($VaccinesTable t) =>
                  t.petId.equals(active.id) &
                  t.deletedAt.isNull() &
                  t.vaccinatedAt.isBiggerOrEqualValue(dayStartMs) &
                  t.vaccinatedAt.isSmallerThanValue(dayEndMs),
            ))
            .get();
    for (final Vaccine v in todayVaccines) {
      mergedLogs.add(
        DayLogPoint(
          metric: 'event:vaccine',
          occurredAt: DateTime.fromMillisecondsSinceEpoch(v.vaccinatedAt),
          valueEnum: v.name,
        ),
      );
    }
    final List<Deworming> todayDeworms =
        await (db.select(db.dewormings)..where(
              ($DewormingsTable t) =>
                  t.petId.equals(active.id) &
                  t.deletedAt.isNull() &
                  t.usedAt.isBiggerOrEqualValue(dayStartMs) &
                  t.usedAt.isSmallerThanValue(dayEndMs),
            ))
            .get();
    for (final Deworming d in todayDeworms) {
      mergedLogs.add(
        DayLogPoint(
          metric: 'event:deworming',
          occurredAt: DateTime.fromMillisecondsSinceEpoch(d.usedAt),
          valueEnum: d.drugName,
        ),
      );
    }
    mergedLogs.sort(
      (DayLogPoint a, DayLogPoint b) => b.occurredAt.compareTo(a.occurredAt),
    );

    return TodayView(
      pets: pets,
      activePet: active,
      isSenior: isSeniorPet(
        species: active.species,
        sizeTier: active.sizeTier,
        birthDateMs: active.birthDate,
        now: now,
      ),
      profile: profile,
      cards: buildTodayCards(
        metricKeys: metricKeys,
        todayLogs: points,
        latestWeightGrams: latest?.grams,
        weightText: weightText,
        weightSpark: weightSparkline(
          ascending.map((Weight w) => w.grams).toList(),
        ),
        isWeightUnitGram: useGram,
        medGiven: medGiven,
        medPlanned: medPlanned,
        weightDeltaText: latest == null
            ? null
            : weightDeltaText(
                previousGrams: previous?.grams,
                currentGrams: latest.grams,
                useGram: useGram,
              ),
        weightCaption: previous == null
            ? null
            : '上次 ${formatWeight(grams: previous.grams, useGram: useGram)}',
        now: now,
      ),
      logs: mergedLogs,
      weightText: weightText,
      latestGrams: latest?.grams,
      measuredAt: measuredAt,
      freshness: freshness,
      useGram: useGram,
      medGiven: medGiven,
      medPlanned: medPlanned,
    );
  }

  Future<void> setActivePet(String petId) async {
    await db
        .into(db.uiPrefs)
        .insertOnConflictUpdate(
          UiPrefsCompanion.insert(key: _activePetKey, value: petId),
        );
  }

  /// 记录一条日常数据。这是"20 秒记录"的唯一写入口。
  Future<void> addLog({
    required String petId,
    required String metric,
    double? valueNum,
    String? valueEnum,
    String? note,
    DateTime? occurredAt,
  }) async {
    final int ts = (occurredAt ?? DateTime.now()).millisecondsSinceEpoch;
    await db
        .into(db.dailyLogs)
        .insert(
          DailyLogsCompanion.insert(
            id: generateId(),
            petId: petId,
            metric: metric,
            occurredAt: ts,
            valueNum: Value(valueNum),
            valueEnum: Value(valueEnum),
            note: Value(note),
            createdAt: ts,
            updatedAt: ts,
          ),
        );
    // 埋点：一条日常记录落库了。dimension 是记录类别，不是内容值。
    await AnalyticsRepository(
      db,
    ).log(AnalyticsEvent.recordSaved, dimension: RecordCategory.dailyLog.wireName);
  }

  Future<void> addWeight({
    required String petId,
    required double grams,
    String source = 'manual',
    DateTime? measuredAt,
  }) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    final int ts = (measuredAt ?? DateTime.now()).millisecondsSinceEpoch;
    await db
        .into(db.weights)
        .insert(
          WeightsCompanion.insert(
            id: generateId(),
            petId: petId,
            grams: grams,
            measuredAt: ts,
            source: Value(source),
            createdAt: now,
            updatedAt: now,
          ),
        );
    // 体重是唯一同时有「专门事件」和「记录类别」的一项：weight_logged 回答
    // 「称了几次」，record_saved 回答「记录总量里体重占多少」，两个都要。
    final AnalyticsRepository analytics = AnalyticsRepository(db);
    await analytics.log(AnalyticsEvent.weightLogged);
    await analytics.log(
      AnalyticsEvent.recordSaved,
      dimension: RecordCategory.weight.wireName,
    );
  }

  /// 记错了要能改。快速记是一个按钮级别的操作，按错的概率不低，而 daily_logs
  /// 不出现在健康时间轴里（时间轴只读四张业务表），不在这里给退路就等于永久错。
  /// 软删：导出的备份里还找得到，同步实现后也不会被另一端当新数据补回来。
  Future<void> deleteLog(String id) async {
    await (db.update(
      db.dailyLogs,
    )..where(($DailyLogsTable t) => t.id.equals(id))).write(
      DailyLogsCompanion(
        deletedAt: Value<int>(DateTime.now().millisecondsSinceEpoch),
        updatedAt: Value<int>(DateTime.now().millisecondsSinceEpoch),
      ),
    );
  }

  Future<List<DailyLog>> _todayRows(String petId, DateTime now) async {
    final DateTime start = DateTime(now.year, now.month, now.day);
    final int from = start.millisecondsSinceEpoch;
    final int to = start.add(const Duration(days: 1)).millisecondsSinceEpoch;
    return (db.select(db.dailyLogs)
          ..where(
            ($DailyLogsTable t) =>
                t.petId.equals(petId) &
                t.deletedAt.isNull() &
                t.occurredAt.isBiggerOrEqualValue(from) &
                t.occurredAt.isSmallerThanValue(to),
          )
          ..orderBy(<OrderingTerm Function($DailyLogsTable)>[
            ($DailyLogsTable t) => OrderingTerm.desc(t.occurredAt),
          ]))
        .get();
  }

  Future<String?> _readPref(String key) async {
    final UiPref? row = await (db.select(
      db.uiPrefs,
    )..where(($UiPrefsTable t) => t.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  List<String> _parseMetricKeys(String? json) {
    if (json == null || json.isEmpty) return const <String>['weight'];
    try {
      final Object? decoded = jsonDecode(json);
      if (decoded is List) {
        return decoded.map((Object? e) => '$e').toList();
      }
    } on FormatException {
      return const <String>['weight'];
    }
    return const <String>['weight'];
  }
}
