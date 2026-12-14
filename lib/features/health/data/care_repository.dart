import 'package:drift/drift.dart';

import '../../../data/db/app_database.dart';
import '../../../core/weight_format.dart';
import '../../analytics/data/analytics_repository.dart';
import '../../notifications/data/reminder_reschedule.dart';
import '../domain/care_schedule.dart';

/// 一条疫苗记录 + 算好的到期状态。
class VaccineItem {
  const VaccineItem({
    required this.id,
    required this.name,
    required this.vaccinatedAt,
    required this.hospital,
    required this.batchNo,
    required this.nextDueAt,
    required this.reaction,
    required this.dueState,
    required this.dueLabel,
    required this.daysUntil,
  });

  final String id;
  final String name;
  final DateTime vaccinatedAt;
  final String hospital;
  final String batchNo;
  final DateTime? nextDueAt;
  final String reaction;
  final DueState dueState;
  final String dueLabel;
  final int? daysUntil;

  String get vaccinatedLabel => formatDate(vaccinatedAt);
  bool get hasReaction => reaction.trim().isNotEmpty;
}

/// 一条驱虫记录。内驱外驱用 kind 区分，不再开两张表。
class DewormItem {
  const DewormItem({
    required this.id,
    required this.kind,
    required this.drugName,
    required this.usedAt,
    required this.doseText,
    required this.weightAtGrams,
    required this.nextDueAt,
    required this.dueState,
    required this.dueLabel,
    required this.daysUntil,
  });

  final String id;
  final String kind;
  final String drugName;
  final DateTime usedAt;
  final String doseText;
  final double? weightAtGrams;
  final DateTime? nextDueAt;
  final DueState dueState;
  final String dueLabel;
  final int? daysUntil;

  String get kindLabel => kind == 'external' ? '外驱' : '内驱';
  String get usedLabel => formatDate(usedAt);

  /// 剂量必须带着当时的体重一起看，否则「0.5 mL」在三个月后没有意义。
  ///
  /// 精度走全站口径（core/weight_format.dart）：<1 kg 用 g，否则 kg 两位。
  String? get weightLabel => weightAtGrams == null
      ? null
      : formatWeightText(grams: weightAtGrams!, useGram: weightAtGrams! < 1000);
}

class CareView {
  const CareView({
    required this.petId,
    required this.petName,
    required this.species,
    required this.vaccines,
    required this.deworms,
    required this.now,
  });

  final String petId;
  final String petName;
  final String species;
  final List<VaccineItem> vaccines;
  final List<DewormItem> deworms;
  final DateTime now;

  bool get isExotic => species != 'cat' && species != 'dog';
  int get overdueCount =>
      vaccines.where((VaccineItem v) => v.dueState == DueState.overdue).length +
      deworms.where((DewormItem d) => d.dueState == DueState.overdue).length;
}

class CareRepository {
  CareRepository(this.db);

  final AppDatabase db;

  /// 监听疫苗/驱虫/宠物三张表。写法与其它仓库一致：先给首值，再逐次写入推送，
  /// 不用 customSelect(...).watch()（那个会让测试里的流永不静止）。
  Stream<CareView> watch(String petId) async* {
    yield await load(petId);
    await for (final Set<TableUpdate> _ in db.tableUpdates(
      TableUpdateQuery.onAllTables(<TableInfo<Table, dynamic>>[
        db.pets,
        db.vaccines,
        db.dewormings,
      ]),
    )) {
      yield await load(petId);
    }
  }

  Future<CareView> load(String petId, {DateTime? now}) async {
    final DateTime at = now ?? DateTime.now();

    final Pet? pet =
        await (db.select(db.pets)..where(
              ($PetsTable t) => t.id.equals(petId) & t.deletedAt.isNull(),
            ))
            .getSingleOrNull();

    final List<Vaccine> vs =
        await (db.select(db.vaccines)
              ..where(
                ($VaccinesTable t) =>
                    t.petId.equals(petId) & t.deletedAt.isNull(),
              )
              ..orderBy(<OrderingTerm Function($VaccinesTable)>[
                ($VaccinesTable t) => OrderingTerm.desc(t.vaccinatedAt),
              ]))
            .get();

    final List<Deworming> ds =
        await (db.select(db.dewormings)
              ..where(
                ($DewormingsTable t) =>
                    t.petId.equals(petId) & t.deletedAt.isNull(),
              )
              ..orderBy(<OrderingTerm Function($DewormingsTable)>[
                ($DewormingsTable t) => OrderingTerm.desc(t.usedAt),
              ]))
            .get();

    return CareView(
      petId: petId,
      petName: pet?.name ?? '这只宠物',
      species: pet?.species ?? 'other',
      now: at,
      vaccines: vs.map((Vaccine v) {
        final DateTime? next = v.nextDueAt == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(v.nextDueAt!);
        return VaccineItem(
          id: v.id,
          name: v.name,
          vaccinatedAt: DateTime.fromMillisecondsSinceEpoch(v.vaccinatedAt),
          hospital: v.hospital ?? '',
          batchNo: v.batchNo ?? '',
          nextDueAt: next,
          reaction: v.reaction ?? '',
          dueState: dueState(nextDueAt: next, now: at),
          dueLabel: dueLabel(nextDueAt: next, now: at),
          daysUntil: daysUntil(nextDueAt: next, now: at),
        );
      }).toList(),
      deworms: ds.map((Deworming d) {
        final DateTime? next = d.nextDueAt == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(d.nextDueAt!);
        return DewormItem(
          id: d.id,
          kind: d.kind,
          drugName: d.drugName,
          usedAt: DateTime.fromMillisecondsSinceEpoch(d.usedAt),
          doseText: d.doseText ?? '',
          weightAtGrams: d.weightAtGrams,
          nextDueAt: next,
          dueState: dueState(nextDueAt: next, now: at),
          dueLabel: dueLabel(nextDueAt: next, now: at),
          daysUntil: daysUntil(nextDueAt: next, now: at),
        );
      }).toList(),
    );
  }

  /// 新增疫苗。下次日期留空就是「不按周期提醒」，不算缺失。
  Future<void> addVaccine({
    required String petId,
    required String name,
    required DateTime vaccinatedAt,
    String? hospital,
    String? batchNo,
    DateTime? nextDueAt,
    String? reaction,
    String? note,
    String? id,
  }) async {
    final DateTime now = DateTime.now();
    await db
        .into(db.vaccines)
        .insert(
          VaccinesCompanion.insert(
            id: id ?? 'vx-${now.microsecondsSinceEpoch}',
            petId: petId,
            name: name,
            vaccinatedAt: vaccinatedAt.millisecondsSinceEpoch,
            hospital: Value(hospital),
            batchNo: Value(batchNo),
            nextDueAt: Value(nextDueAt?.millisecondsSinceEpoch),
            reaction: Value(reaction),
            note: Value(note),
            createdAt: now.millisecondsSinceEpoch,
            updatedAt: now.millisecondsSinceEpoch,
          ),
        );
    // PC-010：新增疫苗（带下次日期）应当马上进通知排程。
    ReminderReschedule.request();
    await AnalyticsRepository(
      db,
    ).log(AnalyticsEvent.recordSaved, dimension: RecordCategory.vaccine.wireName);
  }

  Future<void> addDeworm({
    required String petId,
    required String kind,
    required String drugName,
    required DateTime usedAt,
    String? doseText,
    double? weightAtGrams,
    DateTime? nextDueAt,
    String? id,
  }) async {
    final DateTime now = DateTime.now();
    await db
        .into(db.dewormings)
        .insert(
          DewormingsCompanion.insert(
            id: id ?? 'dw-${now.microsecondsSinceEpoch}',
            petId: petId,
            kind: kind,
            drugName: drugName,
            usedAt: usedAt.millisecondsSinceEpoch,
            doseText: Value(doseText),
            weightAtGrams: Value(weightAtGrams),
            nextDueAt: Value(nextDueAt?.millisecondsSinceEpoch),
            createdAt: now.millisecondsSinceEpoch,
            updatedAt: now.millisecondsSinceEpoch,
          ),
        );
    ReminderReschedule.request();
    await AnalyticsRepository(
      db,
    ).log(AnalyticsEvent.recordSaved, dimension: RecordCategory.deworming.wireName);
  }

  /// 软删。物理删会让将来同步的另一端把它当成「我这边缺数据」再传回来。
  Future<void> deleteVaccine(String id) async {
    final DateTime now = DateTime.now();
    await (db.update(
      db.vaccines,
    )..where(($VaccinesTable t) => t.id.equals(id))).write(
      VaccinesCompanion(
        deletedAt: Value(now.millisecondsSinceEpoch),
        updatedAt: Value(now.millisecondsSinceEpoch),
      ),
    );
    // PC-010：记录删了，衍生的到期提醒也要撤。
    ReminderReschedule.request();
  }

  Future<void> deleteDeworm(String id) async {
    final DateTime now = DateTime.now();
    await (db.update(
      db.dewormings,
    )..where(($DewormingsTable t) => t.id.equals(id))).write(
      DewormingsCompanion(
        deletedAt: Value(now.millisecondsSinceEpoch),
        updatedAt: Value(now.millisecondsSinceEpoch),
      ),
    );
    ReminderReschedule.request();
  }

  /// 最近一次体重，用于预填驱虫的「当时体重」。
  /// 改疫苗记录。只改用户真的动了的部分（这里宁可全量覆盖，也别猜哪一格没改）。
  Future<void> updateVaccine({
    required String id,
    required String name,
    required DateTime vaccinatedAt,
    String? hospital,
    String? batchNo,
    DateTime? nextDueAt,
    String? reaction,
    String? note,
  }) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await (db.update(
      db.vaccines,
    )..where(($VaccinesTable t) => t.id.equals(id))).write(
      VaccinesCompanion(
        name: Value(name),
        vaccinatedAt: Value(vaccinatedAt.millisecondsSinceEpoch),
        hospital: Value(hospital),
        batchNo: Value(batchNo),
        nextDueAt: Value(nextDueAt?.millisecondsSinceEpoch),
        reaction: Value(reaction),
        note: Value(note),
        updatedAt: Value(now),
      ),
    );
    // PC-010：改了下次日期，提醒得跟着改。
    ReminderReschedule.request();
  }

  /// 改驱虫记录。
  Future<void> updateDeworm({
    required String id,
    required String kind,
    required String drugName,
    required DateTime usedAt,
    String? doseText,
    double? weightAtGrams,
    DateTime? nextDueAt,
  }) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await (db.update(
      db.dewormings,
    )..where(($DewormingsTable t) => t.id.equals(id))).write(
      DewormingsCompanion(
        kind: Value(kind),
        drugName: Value(drugName),
        usedAt: Value(usedAt.millisecondsSinceEpoch),
        doseText: Value(doseText),
        weightAtGrams: Value(weightAtGrams),
        nextDueAt: Value(nextDueAt?.millisecondsSinceEpoch),
        updatedAt: Value(now),
      ),
    );
    ReminderReschedule.request();
  }

  Future<double?> latestWeightGrams(String petId) async {
    final Weight? w =
        await (db.select(db.weights)
              ..where(
                ($WeightsTable t) =>
                    t.petId.equals(petId) & t.deletedAt.isNull(),
              )
              ..orderBy(<OrderingTerm Function($WeightsTable)>[
                ($WeightsTable t) => OrderingTerm.desc(t.measuredAt),
              ])
              ..limit(1))
            .getSingleOrNull();
    return w?.grams;
  }
}

// provider 统一放在 lib/providers.dart，避免同一实例被两处各建一次。
