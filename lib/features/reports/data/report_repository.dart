import 'package:drift/drift.dart';

import '../../../data/db/app_database.dart';
import '../../dosing/data/medication_repository.dart';
import '../domain/report_metrics.dart';
import '../domain/report_period.dart';

/// 报表查询条件。做成值对象是为了能当 `StreamProvider.family` 的 key：
/// 切周/切月/翻页会生成新 key，旧订阅自动释放。
class ReportQuery {
  const ReportQuery({
    required this.petId,
    required this.kind,
    this.offset = 0,
  });

  final String petId;
  final ReportKind kind;

  /// 0 = 当前周期，-1 = 上一期，1 = 下一期。
  final int offset;

  ReportQuery shifted(int steps) =>
      ReportQuery(petId: petId, kind: kind, offset: offset + steps);

  ReportQuery withKind(ReportKind next) =>
      ReportQuery(petId: petId, kind: next, offset: 0);

  @override
  bool operator ==(Object other) =>
      other is ReportQuery &&
      other.petId == petId &&
      other.kind == kind &&
      other.offset == offset;

  @override
  int get hashCode => Object.hash(petId, kind, offset);
}

/// 一个周期的报表，含与上一期的六行对比。
class ReportView {
  const ReportView({
    required this.query,
    required this.period,
    required this.current,
    required this.previous,
    required this.rows,
    required this.useGram,
    required this.petName,
    required this.canGoNext,
  });

  final ReportQuery query;
  final ReportPeriod period;
  final PeriodSnapshot current;
  final PeriodSnapshot previous;
  final List<ReportRow> rows;
  final bool useGram;
  final String petName;

  /// 已经在当前周期时不允许再往后翻（未来没有数据可看）。
  final bool canGoNext;

  bool get isEmpty => current.isEmpty;

  /// 趋势段的逐日序列：饮水走折线，排便走折线，体重走折线。
  List<double?> get waterSeries => current.dailyWater;

  List<double?> get stoolSeries => current.dailyStool;

  List<double?> get weightSeries => current.dailyWeight;
}

/// 报表仓储：一次读完当前周期 + 上一周期的原始记录，交给域层聚合。
///
/// 不在域层直接碰数据库，域层只吃列表；也不在页面里做聚合 ——
/// 页面算出来的数字没人能测。
class ReportRepository {
  ReportRepository(this.db);

  final AppDatabase db;

  /// 报表流。显式列出所有会影响数字的表：少一张就会出现
  /// 「刚记了排便，报表还是旧数」这类幽灵 bug（首页踩过一次，见 PC-019）。
  Stream<ReportView> watch(ReportQuery query, {DateTime? now}) async* {
    yield await load(query, now: now);
    await for (final Set<TableUpdate> _ in db.tableUpdates(
      TableUpdateQuery.onAllTables(<TableInfo<Table, dynamic>>[
        db.pets,
        db.speciesProfiles,
        db.dailyLogs,
        db.weights,
        db.healthEvents,
        db.medicationDoses,
        db.medications,
        db.prescriptions,
      ]),
    )) {
      yield await load(query, now: now);
    }
  }

  Future<ReportView> load(ReportQuery query, {DateTime? now}) async {
    final DateTime at = now ?? DateTime.now();
    final ReportPeriod base = ReportPeriod.current(query.kind, now: at);
    final ReportPeriod period = base.shifted(query.offset);
    final ReportPeriod previous = period.shifted(-1);

    final Pet? pet = await (db.select(db.pets)..where(
          ($PetsTable t) =>
              t.id.equals(query.petId) & t.deletedAt.isNull(),
        ))
        .getSingleOrNull();

    final SpeciesProfile? profile = pet == null
        ? null
        : await (db.select(db.speciesProfiles)..where(
                ($SpeciesProfilesTable t) => t.code.equals(pet.species),
              ))
              .getSingleOrNull();
    final bool useGram = profile?.weightUnit == 'g';

    // 一次取跨越「上一期 + 本期」的原始记录，域层按区间自己裁。
    final int from = previous.start.millisecondsSinceEpoch;
    final int to = period.endExclusive.millisecondsSinceEpoch;

    final List<ReportLogPoint> logs = <ReportLogPoint>[
      for (final DailyLog r in await (db.select(db.dailyLogs)..where(
            ($DailyLogsTable t) =>
                t.petId.equals(query.petId) &
                t.deletedAt.isNull() &
                t.occurredAt.isBiggerOrEqualValue(from) &
                t.occurredAt.isSmallerThanValue(to),
          ))
              .get())
        ReportLogPoint(
          id: r.id,
          metric: r.metric,
          occurredAt: DateTime.fromMillisecondsSinceEpoch(r.occurredAt),
          valueNum: r.valueNum,
          valueEnum: r.valueEnum,
        ),
    ];

    final List<ReportWeightPoint> weights = <ReportWeightPoint>[
      for (final Weight r in await (db.select(db.weights)..where(
            ($WeightsTable t) =>
                t.petId.equals(query.petId) &
                t.deletedAt.isNull() &
                t.measuredAt.isBiggerOrEqualValue(from) &
                t.measuredAt.isSmallerThanValue(to),
          ))
              .get())
        ReportWeightPoint(
          grams: r.grams,
          measuredAt: DateTime.fromMillisecondsSinceEpoch(r.measuredAt),
        ),
    ];

    final List<ReportEventPoint> events = <ReportEventPoint>[
      for (final HealthEvent r in await (db.select(db.healthEvents)..where(
            ($HealthEventsTable t) =>
                t.petId.equals(query.petId) &
                t.deletedAt.isNull() &
                t.occurredAt.isBiggerOrEqualValue(from) &
                t.occurredAt.isSmallerThanValue(to),
          ))
              .get())
        ReportEventPoint(
          occurredAt: DateTime.fromMillisecondsSinceEpoch(r.occurredAt),
          type: r.type,
          title: r.title,
        ),
    ];

    final List<ReportDosePoint> doses = await _plannedDoses(
      petId: query.petId,
      from: previous.start,
      to: period.endExclusive,
    );

    final ReportInput input = ReportInput(
      logs: logs,
      weights: weights,
      doses: doses,
      events: events,
    );

    final PeriodSnapshot current = buildPeriodSnapshot(
      input: input,
      period: period,
    );
    final PeriodSnapshot prev = buildPeriodSnapshot(
      input: input,
      period: previous,
    );

    return ReportView(
      query: query,
      period: period,
      current: current,
      previous: prev,
      rows: buildReportRows(current: current, previous: prev, useGram: useGram),
      useGram: useGram,
      petName: pet?.name ?? '',
      // 「能不能往后翻」问的是「当前位置是不是本期」，不是「下一期是不是本期」。
      // 旧写法 `period.shifted(1).contains(at)` 只在 offset=-1（下一期恰好是本
      // 期）时为真，连翻两期以上右箭头就永久置灰，用户回不到中间那一期。
      // offset=0 就是本期，未来没有数据；offset<0 一律可往后翻一期。
      canGoNext: query.offset < 0,
    );
  }

  /// 生成 [from, to) 区间内的用药计划槽，并把已有打卡记录合并进来。
  ///
  /// 「应打卡」由处方推导（timesPerDay × 在处方有效期内的天数），不是数
  /// medication_doses 的行数 —— 没打卡的那一剂根本没有行，数行只会得到 100%。
  Future<List<ReportDosePoint>> _plannedDoses({
    required String petId,
    required DateTime from,
    required DateTime to,
  }) async {
    final List<Prescription> rxs = await (db.select(db.prescriptions)..where(
          ($PrescriptionsTable t) =>
              t.petId.equals(petId) & t.deletedAt.isNull(),
        ))
        .get();
    if (rxs.isEmpty) return const <ReportDosePoint>[];

    final List<Medication> meds = await (db.select(db.medications)..where(
          ($MedicationsTable t) =>
              t.petId.equals(petId) & t.deletedAt.isNull(),
        ))
        .get();
    final Map<String, String> medByRx = <String, String>{
      for (final Medication m in meds)
        if (m.prescriptionId != null) m.prescriptionId!: m.id,
    };

    final List<MedicationDose> taken = await (db.select(db.medicationDoses)..where(
          ($MedicationDosesTable t) =>
              t.petId.equals(petId) &
              t.deletedAt.isNull() &
              t.scheduledAt.isBiggerOrEqualValue(
                from.millisecondsSinceEpoch,
              ) &
              t.scheduledAt.isSmallerThanValue(to.millisecondsSinceEpoch),
        ))
        .get();
    final Set<String> givenKeys = <String>{
      for (final MedicationDose d in taken)
        if (d.givenAt != null) '${d.medicationId}@${d.scheduledAt}',
    };

    final List<ReportDosePoint> out = <ReportDosePoint>[];
    for (final Prescription rx in rxs) {
      final DateTime rxStart = DateTime.fromMillisecondsSinceEpoch(rx.startAt);
      final DateTime? rxEnd = rx.endAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(rx.endAt!);
      // 与查询区间无交集就跳过：老处方不该被算进这一周的分母。
      if (!rxStart.isBefore(to)) continue;
      if (rxEnd != null && !rxEnd.isAfter(from)) continue;

      final String? medId = medByRx[rx.id];
      DateTime cursor = DateTime(rxStart.year, rxStart.month, rxStart.day);
      // 从区间起点或处方起点中较晚的那天开始，防长处方逐日遍历整段历史。
      if (cursor.isBefore(DateTime(from.year, from.month, from.day))) {
        cursor = DateTime(from.year, from.month, from.day);
      }
      while (cursor.isBefore(to)) {
        final List<DateTime> slots = plannedSlots(
          timesPerDay: rx.timesPerDay,
          anchor: rxStart,
          day: cursor,
        );
        for (final DateTime slot in slots) {
          if (slot.isBefore(from) || !slot.isBefore(to)) continue;
          if (rxEnd != null && slot.isAfter(rxEnd)) continue;
          // 没有用药档案时用 rx 前缀，和 `medicationId@槽` 的键空间隔开，
          // 避免多条无档案处方互相顶掉 key 造成误判「已打卡」。
          final String key = medId == null
              ? 'rx:${rx.id}@${slot.millisecondsSinceEpoch}'
              : '$medId@${slot.millisecondsSinceEpoch}';
          out.add(
            ReportDosePoint(scheduledAt: slot, given: givenKeys.contains(key)),
          );
        }
        cursor = DateTime(cursor.year, cursor.month, cursor.day + 1);
      }
    }
    out.sort(
      (ReportDosePoint a, ReportDosePoint b) =>
          a.scheduledAt.compareTo(b.scheduledAt),
    );
    return out;
  }
}
