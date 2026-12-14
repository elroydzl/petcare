import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/dosing/data/medication_repository.dart';
import 'package:petcare/features/timeline/data/timeline_repository.dart';
import 'package:petcare/features/timeline/domain/timeline_entry.dart';
import 'package:petcare/features/today/data/today_repository.dart';

/// 卡 03FFB2FC 验收第 6 条：**删除处方 → 该处方名下 medication_doses 全部行消失**。
///
/// 这一条和「结束这个疗程」是两件事，用例把它们钉死成两个方向：
/// - 删除（D1–D5）：处方 + 它名下**全部**剂量行（含已给、含没有
///   `prescription_id` 的额外给药行）一起从六处读取面消失；
/// - 结束（D6）：只写 `endAt = now`，**一行都不删**，历史照旧留在
///   用药历史 / 时间轴 / 周报里。
///
/// 软删口径（`deletedAt`）而不是物理删：六处读到剂量行的地方（D1 逐个断言）
/// 本来就都带 `deletedAt.isNull()`，软删能让它们同时消失，同时保留同步需要的
/// "这行被删了"这个事实。
void main() {
  late AppDatabase db;
  late MedicationRepository repo;

  setUp(() {
    db = AppDatabase.memory();
    repo = MedicationRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  final int nowMs = DateTime(2026, 3, 2, 9).millisecondsSinceEpoch;
  final DateTime day0 = DateTime(2026, 3, 2);

  Future<void> seedPet() async {
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            dailyMetricsJson: '["weight","water"]',
          ),
        );
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '豆豆',
            species: 'cat',
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
  }

  Future<void> seedRx(String rxId, String medId, {String drug = '阿莫西林'}) async {
    await db.into(db.prescriptions).insert(
          PrescriptionsCompanion.insert(
            id: rxId,
            petId: 'pet-1',
            drugName: drug,
            doseBasis: 'direct',
            strengthValue: 0,
            strengthUnit: 'mg_per_tablet',
            singleDoseValue: const Value<double>(0.5),
            doseUnit: const Value<String>('piece'),
            timesPerDay: const Value<int>(2),
            startAt: nowMs,
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
    await db.into(db.medications).insert(
          MedicationsCompanion.insert(
            id: medId,
            petId: 'pet-1',
            name: drug,
            prescriptionId: Value<String>(rxId),
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
  }

  /// `withRx=false` 模拟 `giveDose` 窗口外额外给药那条 INSERT 分支 —— 那条路径
  /// **不写** `prescription_id`，只能靠 `medication_id` 兜住。
  Future<void> seedDose(
    String id, {
    required String medId,
    required int hourOffset,
    bool given = false,
    bool withRx = true,
    String rxId = 'rx-1',
  }) async {
    final int at = day0.add(Duration(hours: hourOffset)).millisecondsSinceEpoch;
    await db.into(db.medicationDoses).insert(
          MedicationDosesCompanion.insert(
            id: id,
            medicationId: medId,
            petId: 'pet-1',
            prescriptionId: withRx ? Value<String?>(rxId) : const Value<String?>(null),
            scheduledAt: at,
            givenAt: given ? Value<int>(at) : const Value<int?>(null),
            plannedMg: const Value<double>(0.5),
            actualMg: given ? const Value<double?>(0.5) : const Value<double?>(null),
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
  }

  Future<List<MedicationDose>> allDoseRows() =>
      (db.select(db.medicationDoses)
            ..orderBy(<OrderingTerm Function($MedicationDosesTable)>[
              ($MedicationDosesTable t) => OrderingTerm.asc(t.id),
            ]))
          .get();

  test('D1 删处方 → 该处方名下剂量行全部消失，其余处方的行不受影响', () async {
    await seedPet();
    await seedRx('rx-1', 'med-1');
    await seedRx('rx-2', 'med-2', drug: '泼尼松');

    await seedDose('dose-1', medId: 'med-1', hourOffset: -12, given: true);
    await seedDose('dose-2', medId: 'med-1', hourOffset: 9);
    await seedDose('dose-3', medId: 'med-1', hourOffset: 21, given: true);
    await seedDose('dose-other', medId: 'med-2', hourOffset: 9, rxId: 'rx-2');

    final int deleted =
        await repo.deletePrescription('rx-1', now: DateTime(2026, 3, 2, 22));

    expect(deleted, 3, reason: '返回值是这次软删掉的剂量行数');

    final Map<String, MedicationDose> byId = <String, MedicationDose>{
      for (final MedicationDose d in await allDoseRows()) d.id: d,
    };
    expect(byId.length, 4, reason: '软删不物理删行，同步还需要这条"被删了"的记录');
    for (final String id in <String>['dose-1', 'dose-2', 'dose-3']) {
      expect(byId[id]!.deletedAt, isNotNull, reason: '$id 应被软删');
    }
    expect(byId['dose-other']!.deletedAt, isNull, reason: '别的处方的行不许动');

    // ① 用药页 load()：rx-1 不再是在用处方，页面回退到另一条 rx-2。
    final MedicationView view = await repo.load('pet-1', now: DateTime(2026, 3, 2, 22));
    expect(view.prescription?.id, 'rx-2', reason: 'rx-1 已删，在用的只剩 rx-2');

    // ② 用药历史：已给且属于本处方的两条，现在一条都不剩。
    expect(await repo.history('pet-1'), isEmpty);

    // ③ 时间轴：给药条目本只来自已给行，本处方的两条都软删了。
    final List<TimelineEntry> entries = await TimelineRepository(db).loadAll('pet-1');
    expect(
      entries.where((TimelineEntry e) => e.sourceTable == 'medication_doses'),
      isEmpty,
    );

    // ④ 首页今日用药：已给数归零（计划数不在本文件断，见 D6 注）。
    final TodayView today = await TodayRepository(db).load();
    expect(today.medGiven, 0);
  });

  test('D2 没有 prescription_id 的额外给药行也一起删（两跳匹配）', () async {
    await seedPet();
    await seedRx('rx-1', 'med-1');
    await seedDose('dose-extra',
        medId: 'med-1', hourOffset: 15, given: true, withRx: false);
    await seedDose('dose-normal', medId: 'med-1', hourOffset: 9);

    final int deleted =
        await repo.deletePrescription('rx-1', now: DateTime(2026, 3, 2, 22));

    expect(
      deleted,
      2,
      reason: '只按 prescription_id 匹配会漏掉 dose-extra，必须再用 medication_id 兜一层',
    );
    final List<MedicationDose> rows = await allDoseRows();
    expect(rows.every((MedicationDose d) => d.deletedAt != null), isTrue);
  });

  test('D3 删处方顺带软删药品行、清掉「当前处方」书签', () async {
    await seedPet();
    await seedRx('rx-1', 'med-1');
    await db.into(db.uiPrefs).insertOnConflictUpdate(
          UiPrefsCompanion.insert(
              key: 'medication.active_prescription', value: 'rx-1'),
        );

    await repo.deletePrescription('rx-1', now: DateTime(2026, 3, 2, 22));

    final Prescription rx = await (db.select(db.prescriptions)
          ..where(($PrescriptionsTable t) => t.id.equals('rx-1')))
        .getSingle();
    expect(rx.deletedAt, isNotNull);

    final Medication med = await (db.select(db.medications)
          ..where(($MedicationsTable t) => t.id.equals('med-1')))
        .getSingle();
    expect(med.deletedAt, isNotNull);
    expect(med.active, isFalse, reason: '药品行不能物理删（剂量行有 NOT NULL 外键），置停用');

    final List<UiPref> prefs = await (db.select(db.uiPrefs)
          ..where(($UiPrefsTable t) => t.key.equals('medication.active_prescription')))
        .get();
    expect(prefs, isEmpty, reason: '书签指着已删处方，会指到空行');
  });

  test('D4 重复删除是幂等的：第二次返回 0，不抛也不重复计数', () async {
    await seedPet();
    await seedRx('rx-1', 'med-1');
    await seedDose('dose-1', medId: 'med-1', hourOffset: 9);

    final DateTime at = DateTime(2026, 3, 2, 22);
    expect(await repo.deletePrescription('rx-1', now: at), 1);
    expect(await repo.deletePrescription('rx-1', now: at), 0);
  });

  test('D5 处方不存在时删除不抛异常、返回 0', () async {
    await seedPet();
    expect(await repo.deletePrescription('rx-none', now: DateTime(2026, 3, 2, 22)),
        0);
  });

  // ── 第 6 条 vs「结束这个疗程」的边界 ────────────────────────────────
  test('D6 结束疗程只写 endAt，一行剂量记录都不删', () async {
    await seedPet();
    await seedRx('rx-1', 'med-1');
    await seedDose('dose-given', medId: 'med-1', hourOffset: -12, given: true);
    await seedDose('dose-pending', medId: 'med-1', hourOffset: 9);

    await repo.stopPrescription('rx-1');

    final Prescription rx = await (db.select(db.prescriptions)
          ..where(($PrescriptionsTable t) => t.id.equals('rx-1')))
        .getSingle();
    expect(rx.endAt, isNotNull, reason: '结束的语义是"到此为止不再排期"');
    expect(rx.deletedAt, isNull, reason: '结束不是删除');

    // 卡面必须写清的这一句：**结束不删行**。
    final List<MedicationDose> rows = await allDoseRows();
    expect(rows.length, 2);
    expect(
      rows.every((MedicationDose d) => d.deletedAt == null),
      isTrue,
      reason: '结束疗程不动 medication_doses，行数与 deletedAt 都不变',
    );

    // 已给的那一剂仍在用药历史与时间轴里 —— 周报上还要看到它。
    expect((await repo.history('pet-1')).length, 1);
    final List<TimelineEntry> entries = await TimelineRepository(db).loadAll('pet-1');
    expect(
      entries
          .where((TimelineEntry e) => e.sourceTable == 'medication_doses')
          .length,
      1,
    );

    // 但 endAt 一到，用药页就不再把它当"在用"（只写 endAt 的效果就是这个）。
    final MedicationView view = await repo.load(
      'pet-1',
      now: DateTime.fromMillisecondsSinceEpoch(rx.endAt!).add(
        const Duration(minutes: 1),
      ),
    );
    expect(view.havePrescription, isFalse);
  });
}
