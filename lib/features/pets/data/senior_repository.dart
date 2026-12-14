import 'package:drift/drift.dart';

import '../../../data/db/app_database.dart';
import '../../reminders/data/reminder_repository.dart';
import '../domain/senior_care_rules.dart';
import '../domain/senior_questionnaire.dart';
import '../domain/senior_status.dart';

/// 老年专区的数据入口（FUT-001，2026-11-23 签收口径）。
///
/// 为什么放在 pets/ 下：老年状态、体型档、体重都属宠物维度；提醒本身复用
/// `plans` / `plan_logs` / `notify` 那套（不另造调度），这里只负责
/// 「该有什么计划」与「问卷答案怎么存」。
class SeniorRepository {
  SeniorRepository(this.db);

  final AppDatabase db;

  /// 一次读全老年专区要的东西。`isSenior` 为假时其余字段没有意义，
  /// 界面据此不渲染入口（非老年宠物不出现问卷入口、也不发老年提醒）。
  Future<SeniorSnapshot> load(String petId, {DateTime? now}) async {
    final DateTime at = now ?? DateTime.now();
    final Pet? pet = await (db.select(
      db.pets,
    )..where(($PetsTable t) => t.id.equals(petId))).getSingleOrNull();
    if (pet == null) {
      return SeniorSnapshot.empty(now: at);
    }
    final int? ageMonths = ageMonthsOf(pet.birthDate, at);
    final bool senior = isSeniorAtMonths(
      species: pet.species,
      sizeTier: pet.sizeTier,
      ageMonths: ageMonths ?? 0,
    );

    final List<WeightSample> weights = await _weightSeries(petId);
    final int? referenceG = pickReferenceWeightGrams(series: weights, now: at);
    final WeightChange change = assessWeightChange(
      latestGrams: weights.isEmpty ? null : weights.last.grams,
      referenceGrams: referenceG,
    );
    final double? trendPercent = _trendPercent(weights, at);

    final Map<String, Plan> plans = <String, Plan>{};
    final List<Plan> rows = await (db.select(db.plans)..where(
          ($PlansTable t) =>
              t.petId.equals(petId) &
              t.deletedAt.isNull() &
              t.enabled.equals(true),
        ))
        .get();
    for (final Plan p in rows) {
      plans.putIfAbsent(p.kind, () => p);
    }

    final CheckInSession? lastJoint = await lastSession(
      petId,
      CheckInKind.joint,
    );
    final CheckInSession? lastCognitive = await lastSession(
      petId,
      CheckInKind.cognitive,
    );

    return SeniorSnapshot(
      now: at,
      petId: petId,
      petName: pet.name,
      species: pet.species,
      isSenior: senior,
      ageMonths: ageMonths,
      checkupIntervalMonths: senior
          ? checkupIntervalMonths(
              species: pet.species,
              sizeTier: pet.sizeTier,
              ageMonths: ageMonths ?? 0,
            )
          : null,
      checkupPlan: plans[SeniorPlanKind.checkup],
      weighPlan: plans[SeniorPlanKind.weigh],
      jointPlan: plans[SeniorPlanKind.jointCheckIn],
      cognitivePlan: plans[SeniorPlanKind.cognitiveCheckIn],
      lastJoint: lastJoint,
      lastCognitive: lastCognitive,
      weightChange: change,
      weighHint: weighCadenceHint(
        species: pet.species,
        isSenior: senior,
        ageMonths: ageMonths ?? 0,
        trendPercent: trendPercent,
      ),
    );
  }

  /// 关掉老年宠物该有的四条提醒（体检 / 称重 / 关节 / 认知）。
  ///
  /// 幂等：同一个 kind 已经有启用的计划就跳过 —— 重复种会让同一个提醒
  /// 在系统里排两条，用户点掉一条还剩一条。
  ///
  /// 首次种下时到期日都取「今天」：进老年要做的第一件事是建立基线
  /// （体检一次、称一次、填一次问卷），之后靠 `repeatRule` 自动往后推。
  Future<int> ensurePlans(String petId, {DateTime? now}) async {
    final DateTime at = now ?? DateTime.now();
    final SeniorSnapshot snap = await load(petId, now: at);
    if (!snap.isSenior) return 0;

    final Set<String> existing = <String>{};
    final List<Plan> rows = await (db.select(db.plans)..where(
          ($PlansTable t) =>
              t.petId.equals(petId) &
              t.deletedAt.isNull() &
              t.enabled.equals(true),
        ))
        .get();
    for (final Plan p in rows) {
      existing.add(p.kind);
    }

    final ReminderRepository reminders = ReminderRepository(db);
    int created = 0;
    final int months = snap.checkupIntervalMonths ?? kSeniorCheckupMonths;

    if (!existing.contains(SeniorPlanKind.checkup)) {
      await reminders.createPlan(
        petId: petId,
        kind: SeniorPlanKind.checkup,
        title: '全面体检（约每 $months 个月）',
        dueAt: at,
        repeatRule: 'every:${months}m',
        now: at,
      );
      created++;
    }
    if (!existing.contains(SeniorPlanKind.weigh)) {
      await reminders.createPlan(
        petId: petId,
        kind: SeniorPlanKind.weigh,
        title: '称重（每 $kSeniorWeighIntervalDays 天）',
        dueAt: at,
        repeatRule: 'every:${kSeniorWeighIntervalDays}d',
        now: at,
      );
      created++;
    }
    if (!existing.contains(SeniorPlanKind.jointCheckIn)) {
      await reminders.createPlan(
        petId: petId,
        kind: SeniorPlanKind.jointCheckIn,
        title: '关节与活动问卷（每月）',
        dueAt: at,
        repeatRule: 'every:1m',
        now: at,
      );
      created++;
    }
    if (!existing.contains(SeniorPlanKind.cognitiveCheckIn)) {
      await reminders.createPlan(
        petId: petId,
        kind: SeniorPlanKind.cognitiveCheckIn,
        title: '认知与行为问卷（每半年）',
        dueAt: at,
        repeatRule: 'every:6m',
        now: at,
      );
      created++;
    }
    return created;
  }

  /// 存一期问卷：同一批 `levels` 共用 `takenAt`，一期一行一个条目。
  Future<void> saveSession({
    required String petId,
    required CheckInKind kind,
    required Map<String, int> levels,
    String? note,
    DateTime? takenAt,
  }) async {
    if (levels.isEmpty) return;
    final DateTime at = takenAt ?? DateTime.now();
    final int ms = at.millisecondsSinceEpoch;
    await db.batch((Batch b) {
      for (final MapEntry<String, int> e in levels.entries) {
        final CheckInLevel? level = CheckInLevel.fromScore(e.value);
        if (level == null) continue;
        b.insert(
          db.seniorCheckIns,
          SeniorCheckInsCompanion.insert(
            id: '${kind.storage}-$ms-${e.key}',
            petId: petId,
            kind: kind.storage,
            takenAt: ms,
            itemKey: e.key,
            level: level.score,
            note: Value<String?>(note),
            createdAt: ms,
            updatedAt: ms,
          ),
        );
      }
    });
    // 做完一期等于把计划往后推一次；重排通知与「提醒页打卡」一个口径。
    final List<Plan> plans = await (db.select(db.plans)..where(
          ($PlansTable t) =>
              t.petId.equals(petId) &
              t.kind.equals(
                kind == CheckInKind.joint
                    ? SeniorPlanKind.jointCheckIn
                    : SeniorPlanKind.cognitiveCheckIn,
              ) &
              t.deletedAt.isNull() &
              t.enabled.equals(true),
        ))
        .get();
    for (final Plan p in plans) {
      await ReminderRepository(db).complete(p.id, now: at);
    }
  }

  /// 某一期最近一次（用于「上次填写于 …」与趋势对比）。
  Future<CheckInSession?> lastSession(String petId, CheckInKind kind) async {
    final List<SeniorCheckIn> rows = await (db.select(db.seniorCheckIns)..where(
          ($SeniorCheckInsTable t) =>
              t.petId.equals(petId) &
              t.kind.equals(kind.storage) &
              t.deletedAt.isNull(),
        ))
        .get();
    if (rows.isEmpty) return null;
    final Map<int, Map<String, int>> bySession = <int, Map<String, int>>{};
    for (final SeniorCheckIn r in rows) {
      bySession.putIfAbsent(r.takenAt, () => <String, int>{})[r.itemKey] =
          r.level;
    }
    final int latest = bySession.keys.reduce((int a, int b) => a > b ? a : b);
    return CheckInSession(
      kind: kind,
      takenAtMs: latest,
      levels: bySession[latest]!,
    );
  }

  /// 全部期次（升序），趋势图与「比上次」用它。
  Future<List<CheckInSession>> sessions(String petId, CheckInKind kind) async {
    final List<SeniorCheckIn> rows = await (db.select(db.seniorCheckIns)..where(
          ($SeniorCheckInsTable t) =>
              t.petId.equals(petId) &
              t.kind.equals(kind.storage) &
              t.deletedAt.isNull(),
        ))
        .get();
    final Map<int, Map<String, int>> bySession = <int, Map<String, int>>{};
    for (final SeniorCheckIn r in rows) {
      bySession.putIfAbsent(r.takenAt, () => <String, int>{})[r.itemKey] =
          r.level;
    }
    final List<int> keys = bySession.keys.toList()..sort();
    return <CheckInSession>[
      for (final int k in keys)
        CheckInSession(kind: kind, takenAtMs: k, levels: bySession[k]!),
    ];
  }

  Future<List<WeightSample>> _weightSeries(String petId) async {
    final List<Weight> rows = await (db.select(db.weights)
          ..where(($WeightsTable t) => t.petId.equals(petId) & t.deletedAt.isNull())
          ..orderBy(<OrderingTerm Function($WeightsTable)>[
            (t) => OrderingTerm.asc(t.measuredAt),
          ]))
        .get();
    return <WeightSample>[
      for (final Weight w in rows)
        WeightSample(grams: w.grams.round(), measuredAtMs: w.measuredAt),
    ];
  }

  /// 近 3 个月首末两条的百分比变化；不足两点返回 null（不猜趋势）。
  double? _trendPercent(List<WeightSample> series, DateTime now) {
    final int startMs = now
        .subtract(const Duration(days: kWeightReferenceWindowDays))
        .millisecondsSinceEpoch;
    final List<WeightSample> window = series
        .where((WeightSample s) => s.measuredAtMs >= startMs)
        .toList();
    if (window.length < 2) return null;
    final int first = window.first.grams;
    if (first <= 0) return null;
    return (window.last.grams - first) / first * 100;
  }
}

/// 档案里的生日 → 月龄（按日号修正，与 `isSeniorPet` 同一算法）。
int? ageMonthsOf(int? birthDateMs, DateTime now) {
  if (birthDateMs == null) return null;
  final DateTime birth = DateTime.fromMillisecondsSinceEpoch(birthDateMs);
  int months = (now.year - birth.year) * 12 + (now.month - birth.month);
  if (now.day < birth.day) months -= 1;
  return months < 0 ? 0 : months;
}

/// 老年专区的只读快照。
class SeniorSnapshot {
  const SeniorSnapshot({
    required this.now,
    required this.petId,
    required this.petName,
    required this.species,
    required this.isSenior,
    required this.ageMonths,
    required this.checkupIntervalMonths,
    required this.checkupPlan,
    required this.weighPlan,
    required this.jointPlan,
    required this.cognitivePlan,
    required this.lastJoint,
    required this.lastCognitive,
    required this.weightChange,
    required this.weighHint,
  });

  const SeniorSnapshot.empty({required this.now})
      : petId = '',
        petName = '',
        species = '',
        isSenior = false,
        ageMonths = null,
        checkupIntervalMonths = null,
        checkupPlan = null,
        weighPlan = null,
        jointPlan = null,
        cognitivePlan = null,
        lastJoint = null,
        lastCognitive = null,
        weightChange = const WeightChange(
          level: WeightChangeLevel.none,
          direction: WeightChangeDirection.unknown,
          percent: null,
          latestGrams: null,
          referenceGrams: null,
        ),
        weighHint = WeighCadenceHint.none;

  final DateTime now;
  final String petId;
  final String petName;
  final String species;
  final bool isSenior;
  final int? ageMonths;
  final int? checkupIntervalMonths;
  final Plan? checkupPlan;
  final Plan? weighPlan;
  final Plan? jointPlan;
  final Plan? cognitivePlan;
  final CheckInSession? lastJoint;
  final CheckInSession? lastCognitive;
  final WeightChange weightChange;
  final WeighCadenceHint weighHint;

  bool get jointDue => isCheckInDue(
        lastTakenAtMs: lastJoint?.takenAtMs,
        intervalDays: kJointCheckInIntervalDays,
        now: now,
      );

  bool get cognitiveDue => isCheckInDue(
        lastTakenAtMs: lastCognitive?.takenAtMs,
        intervalDays: kCognitiveCheckInIntervalDays,
        now: now,
      );

  /// 年龄文案：`7 岁 3 个月`；没有生日时 null（不猜）。
  String? get ageText {
    final int? m = ageMonths;
    if (m == null) return null;
    final int years = m ~/ 12;
    final int rest = m % 12;
    if (years == 0) return '$rest 个月';
    return rest == 0 ? '$years 岁' : '$years 岁 $rest 个月';
  }
}
