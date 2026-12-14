import 'package:drift/drift.dart' hide isNull;

import '../../dosing/domain/compute_freshness.dart';
import '../../../core/weight_format.dart';
import '../../analytics/data/analytics_repository.dart';
import '../../../core/id.dart';
import '../../../data/db/app_database.dart';

/// 一条体重记录，已经算好显示用的文本。
///
/// 为什么不直接在页面里 format：同理重量的显示规则（kg 一位小数 / 异宠整数 g）
/// 只能有一处，否则某天改了规则会出现"列表 5.1 kg、图表 5.10 kg"这种事。
class WeightPoint {
  const WeightPoint({
    required this.id,
    required this.grams,
    required this.measuredAt,
    required this.source,
    required this.note,
    required this.valueText,
    required this.dateText,
    required this.sourceText,
  });

  final String id;
  final double grams;
  final DateTime measuredAt;
  final String source;
  final String? note;
  final String valueText;
  final String dateText;
  final String sourceText;

  bool get isHospital => source == 'hospital';
}

/// 体重页需要的一切。一次算完，视图层不做逻辑。
class WeightView {
  const WeightView({
    required this.petId,
    required this.petName,
    required this.useGram,
    required this.points,
    required this.latest,
    required this.deltaText,
    required this.minText,
    required this.maxText,
    required this.freshness,
    required this.now,
  });

  final String petId;
  final String petName;
  final bool useGram;

  /// 时间升序。
  final List<WeightPoint> points;
  final WeightPoint? latest;

  /// 「30 天 −0.1 kg」这种；不足两次记录时为空串。
  final String deltaText;
  final String minText;
  final String maxText;
  final FreshnessResult freshness;
  final DateTime now;

  bool get hasAny => points.isNotEmpty;
  bool get hasTrend => points.length >= 2;

  /// 最近 N 天的点（含端点）。用于 30 天 / 90 天切换。
  List<WeightPoint> recent(int days) {
    if (days <= 0) return points;
    final DateTime from = now.subtract(Duration(days: days));
    final List<WeightPoint> out = <WeightPoint>[
      for (final WeightPoint p in points)
        if (!p.measuredAt.isBefore(from)) p,
    ];
    // 只剩一个点画不出趋势，把区间前最近的一次也带上，线才有起点。
    if (out.length == 1) {
      final int idx = points.indexOf(out.first);
      if (idx > 0) out.insert(0, points[idx - 1]);
    }
    return out;
  }
}

class WeightRepository {
  WeightRepository(this.db);

  final AppDatabase db;

  /// 先给首值再订阅写入。只 watch 一张表不够：物种决定单位，宠物决定名字。
  Stream<WeightView> watch(String petId) async* {
    yield await load(petId);
    await for (final Set<TableUpdate> _ in db.tableUpdates(
      TableUpdateQuery.onAllTables(<TableInfo<Table, dynamic>>[
        db.weights,
        db.pets,
        db.speciesProfiles,
      ]),
    )) {
      yield await load(petId);
    }
  }

  Future<WeightView> load(String petId, {DateTime? now}) async {
    final DateTime at = now ?? DateTime.now();
    final Pet? pet = await (db.select(
      db.pets,
    )..where(($PetsTable t) => t.id.equals(petId))).getSingleOrNull();

    final SpeciesProfile? profile = pet == null
        ? null
        : await (db.select(
                db.speciesProfiles,
              )..where(($SpeciesProfilesTable t) => t.code.equals(pet.species)))
              .getSingleOrNull();

    final bool useGram = (profile?.weightUnit ?? 'kg') == 'g';

    final List<Weight> rows =
        await (db.select(db.weights)
              ..where(
                ($WeightsTable t) =>
                    t.petId.equals(petId) & t.deletedAt.isNull(),
              )
              ..orderBy(<OrderingTerm Function($WeightsTable)>[
                ($WeightsTable t) => OrderingTerm.asc(t.measuredAt),
              ]))
            .get();

    final List<WeightPoint> points = <WeightPoint>[
      for (final Weight w in rows)
        WeightPoint(
          id: w.id,
          grams: w.grams,
          measuredAt: DateTime.fromMillisecondsSinceEpoch(w.measuredAt),
          source: w.source,
          note: w.note,
          valueText: formatWeight(grams: w.grams, useGram: useGram),
          dateText: _dateText(
            DateTime.fromMillisecondsSinceEpoch(w.measuredAt),
          ),
          sourceText: w.source == 'hospital'
              ? '医院称重'
              : (w.source == 'clinic' ? '医院称重' : '自己称的'),
        ),
    ];

    final WeightPoint? latest = points.isEmpty ? null : points.last;

    String delta = '';
    if (points.length >= 2 && latest != null) {
      final WeightPoint prev = points[points.length - 2];
      final double? pct = weightChangePercent(
        previousGrams: prev.grams,
        currentGrams: latest.grams,
      );
      final double diff = latest.grams - prev.grams;
      // 变化量走同一条口径（core/weight_format.dart）：≥100 g 用 kg 两位，
      // 更小的差值退回 g。4150 → 4400 是「+0.25 kg」，不再被抹成「+0.3 kg」。
      final String amount = formatWeightDeltaText(
        diffGrams: diff,
        useGram: useGram,
      );
      delta = isWeightDeltaFlat(diff)
          ? '与上次持平'
          : '$amount${pct == null ? '' : '（${pct > 0 ? '+' : '−'}${pct.abs().toStringAsFixed(1)}%）'}';
    }

    double? min;
    double? max;
    for (final WeightPoint p in points) {
      min = min == null || p.grams < min ? p.grams : min;
      max = max == null || p.grams > max ? p.grams : max;
    }

    return WeightView(
      petId: petId,
      petName: pet?.name ?? '',
      useGram: useGram,
      points: points,
      latest: latest,
      deltaText: delta,
      minText: min == null ? '' : formatWeight(grams: min, useGram: useGram),
      maxText: max == null ? '' : formatWeight(grams: max, useGram: useGram),
      freshness: computeFreshness(
        lastMeasuredAt: latest?.measuredAt,
        now: at,
        thresholds: FreshnessThresholds(
          freshDays: profile?.weightFreshDays ?? 14,
          staleDays: profile?.weightStaleDays ?? 45,
          precisionUnitIsGram: useGram,
        ),
      ),
      now: at,
    );
  }

  Future<void> add({
    required String petId,
    required double grams,
    DateTime? measuredAt,
    String source = 'manual',
    String? note,
  }) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.weights)
        .insert(
          WeightsCompanion.insert(
            id: generateId(),
            petId: petId,
            grams: grams,
            measuredAt: (measuredAt ?? DateTime.now()).millisecondsSinceEpoch,
            source: Value(source),
            note: Value(note),
            createdAt: now,
            updatedAt: now,
          ),
        );
    // 体重页是第二条称重入口（另一条是今日页的快速记），两条都要记，
    // 否则「称重次数」会漏掉从趋势页补录的那部分。
    final AnalyticsRepository analytics = AnalyticsRepository(db);
    await analytics.log(AnalyticsEvent.weightLogged);
    await analytics.log(
      AnalyticsEvent.recordSaved,
      dimension: RecordCategory.weight.wireName,
    );
  }

  static String _dateText(DateTime d) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)}';
  }
}
