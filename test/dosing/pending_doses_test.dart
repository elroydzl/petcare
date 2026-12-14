import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/dosing/data/medication_repository.dart';

/// 卡 03FFB2FC 第 3 步：pending 剂量的幂等落库与过期清理。
///
/// 这是本卡第一次真正往 `medication_doses` 写 pending 行，所以每条用例都针对
/// 一个具体的「写错了会怎样」：
/// - 用 `insertOnConflictUpdate` → 已打卡的记录被覆盖回 null（用例 3）；
/// - 返回值取 `insertOrIgnore` 的返回 → 幂等重跑被报成「又插了 N 行」（用例 2）；
/// - prune 少了 `given_at IS NULL` → 打卡记录被删（用例 5a）；
/// - prune 少了 `scheduled_at >= todayStartMs` → 历史漏服记录凭空消失（用例 6）；
/// - prune 少了空集合保护 → `NOT IN ()` 恒真，整表删光（用例 8）。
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

  Future<void> seedPet() async {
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

  /// 处方 + 药品两行。`medications.prescriptionId` 是处方→药品的唯一关联，
  /// `prescriptions` 表本身没有 medicationId 列。
  Future<void> seedPrescription() async {
    await db.into(db.prescriptions).insert(
          PrescriptionsCompanion.insert(
            id: 'rx-1',
            petId: 'pet-1',
            drugName: '阿莫西林',
            doseBasis: 'direct',
            timesPerDay: const Value<int>(3),
            strengthValue: 250,
            strengthUnit: 'mgPerTablet',
            divisible: const Value<String>('scored'),
            startAt: nowMs,
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
    await db.into(db.medications).insert(
          MedicationsCompanion.insert(
            id: 'med-1',
            petId: 'pet-1',
            name: '阿莫西林',
            prescriptionId: const Value<String>('rx-1'),
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
  }

  /// 14 天 × 每天 3 次，槽序号毫秒 0/1/2（与 dose_schedule 同口径）。
  List<DateTime> fourteenDays() {
    final List<DateTime> out = <DateTime>[];
    final DateTime day0 = DateTime(2026, 3, 2);
    for (int d = 0; d < 14; d++) {
      final DateTime day = DateTime(day0.year, day0.month, day0.day + d);
      for (int s = 0; s < 3; s++) {
        out.add(day.add(Duration(milliseconds: s)));
      }
    }
    return out;
  }

  Future<List<MedicationDose>> allDoses() =>
      (db.select(db.medicationDoses)..orderBy(<OrderingTerm Function($MedicationDosesTable)>[
          ($MedicationDosesTable t) => OrderingTerm.asc(t.scheduledAt),
        ]))
          .get();

  group('upsertPendingDoses', () {
    test('空库插入 42 行 → 返回 42，行数 42，全部 pending', () async {
      await seedPet();
      await seedPrescription();

      final int inserted = await repo.upsertPendingDoses(
        prescriptionId: 'rx-1',
        petId: 'pet-1',
        scheduledAts: fourteenDays(),
      );

      expect(inserted, 42);
      final List<MedicationDose> rows = await allDoses();
      expect(rows, hasLength(42));
      // pending 行的 givenAt 必须全为 null —— 否则提醒侧 givenAt.isNull()
      // 会把它们当「已给」直接跳过，症状是「行都在，但一个提醒都不响」。
      expect(rows.every((MedicationDose d) => d.givenAt == null), isTrue);
      expect(rows.every((MedicationDose d) => d.skipped == false), isTrue);
      expect(rows.every((MedicationDose d) => d.isExtra == false), isTrue);
      expect(rows.every((MedicationDose d) => d.medicationId == 'med-1'), isTrue);
      expect(rows.every((MedicationDose d) => d.petId == 'pet-1'), isTrue);
      expect(rows.every((MedicationDose d) => d.prescriptionId == 'rx-1'), isTrue);
      // id 必须是 generateId() 产出的 UUID v7（36 字符含 4 个连字符），
      // 不是手拼的 "dose-xxx"。
      expect(rows.every((MedicationDose d) => d.id.length == 36), isTrue);
      expect(rows.map((MedicationDose d) => d.id).toSet(), hasLength(42));
    });

    test('重复调用同一批 → 返回 0，行数仍 42（幂等）', () async {
      await seedPet();
      await seedPrescription();
      final List<DateTime> slots = fourteenDays();

      expect(
        await repo.upsertPendingDoses(
          prescriptionId: 'rx-1',
          petId: 'pet-1',
          scheduledAts: slots,
        ),
        42,
      );
      // 第二、三次必须都报 0。若这里报 42，说明返回值取了
      // insertOrIgnore 的 last_insert_rowid（实测撞 UNIQUE 时返回 2），
      // 而不是真实插入行数。
      expect(
        await repo.upsertPendingDoses(
          prescriptionId: 'rx-1',
          petId: 'pet-1',
          scheduledAts: slots,
        ),
        0,
      );
      expect(
        await repo.upsertPendingDoses(
          prescriptionId: 'rx-1',
          petId: 'pet-1',
          scheduledAts: slots,
        ),
        0,
      );
      expect(await allDoses(), hasLength(42));
    });

    test('已打卡的行不被覆盖：重跑后 givenAt 仍在（本步核心）', () async {
      await seedPet();
      await seedPrescription();
      final List<DateTime> slots = fourteenDays();
      await repo.upsertPendingDoses(
        prescriptionId: 'rx-1',
        petId: 'pet-1',
        scheduledAts: slots,
      );

      // 给第 0 天第 0 槽打卡。
      final MedicationDose target = (await allDoses()).first;
      final int givenAt = nowMs + 1234;
      await (db.update(db.medicationDoses)
            ..where(($MedicationDosesTable t) => t.id.equals(target.id)))
          .write(MedicationDosesCompanion(
        givenAt: Value<int>(givenAt),
        actualMg: const Value<double>(250),
        updatedAt: Value<int>(nowMs),
      ));

      // 重跑（模拟下次启动重算）。
      final int inserted = await repo.upsertPendingDoses(
        prescriptionId: 'rx-1',
        petId: 'pet-1',
        scheduledAts: slots,
      );

      expect(inserted, 0);
      final List<MedicationDose> rows = await allDoses();
      expect(rows, hasLength(42));
      final MedicationDose after =
          rows.firstWhere((MedicationDose d) => d.id == target.id);
      // 若这里变 null，说明用了 insertOnConflictUpdate —— 用户打卡记录消失。
      expect(after.givenAt, givenAt);
      expect(after.actualMg, 250);
    });

    test('已软删的行同样不被复活：deletedAt 保持，givenAt 不被改写', () async {
      await seedPet();
      await seedPrescription();
      final List<DateTime> slots = fourteenDays();
      await repo.upsertPendingDoses(
        prescriptionId: 'rx-1',
        petId: 'pet-1',
        scheduledAts: slots,
      );

      final MedicationDose target = (await allDoses()).first;
      await (db.update(db.medicationDoses)
            ..where(($MedicationDosesTable t) => t.id.equals(target.id)))
          .write(MedicationDosesCompanion(
        deletedAt: Value<int>(nowMs),
        givenAt: Value<int>(nowMs + 99),
        updatedAt: Value<int>(nowMs),
      ));

      expect(
        await repo.upsertPendingDoses(
          prescriptionId: 'rx-1',
          petId: 'pet-1',
          scheduledAts: slots,
        ),
        0,
      );
      final MedicationDose after = (await allDoses())
          .firstWhere((MedicationDose d) => d.id == target.id);
      expect(after.deletedAt, nowMs);
      expect(after.givenAt, nowMs + 99);
    });

    test('空列表 → 返回 0，不写库也不抛', () async {
      await seedPet();
      await seedPrescription();
      expect(
        await repo.upsertPendingDoses(
          prescriptionId: 'rx-1',
          petId: 'pet-1',
          scheduledAts: const <DateTime>[],
        ),
        0,
      );
      expect(await allDoses(), isEmpty);
    });

    test('处方不存在（药品行缺失）→ 返回 0，不硬造指向不存在外键的行', () async {
      await seedPet();
      // 没有处方、没有药品行。外键是开着的（PRAGMA foreign_keys = ON），
      // 硬插会抛；这里必须安静返回 0。
      expect(
        await repo.upsertPendingDoses(
          prescriptionId: 'rx-missing',
          petId: 'pet-1',
          scheduledAts: fourteenDays(),
        ),
        0,
      );
      expect(await allDoses(), isEmpty);
    });

    test('部分重叠：只补差集，返回差集行数', () async {
      await seedPet();
      await seedPrescription();
      final List<DateTime> slots = fourteenDays();

      await repo.upsertPendingDoses(
        prescriptionId: 'rx-1',
        petId: 'pet-1',
        scheduledAts: slots.take(20).toList(),
      );
      // 换成完整 42 个：新增 22 行。
      expect(
        await repo.upsertPendingDoses(
          prescriptionId: 'rx-1',
          petId: 'pet-1',
          scheduledAts: slots,
        ),
        22,
      );
      expect(await allDoses(), hasLength(42));
    });
  });

  group('pruneStalePendingDoses', () {
    /// 建 5 行：第 0/1 槽在第 0 天，其余 3 行在未来。
    Future<void> seedFive() async {
      await seedPet();
      await seedPrescription();
      await repo.upsertPendingDoses(
        prescriptionId: 'rx-1',
        petId: 'pet-1',
        scheduledAts: <DateTime>[
          DateTime(2026, 3, 2, 0, 0, 0, 0),
          DateTime(2026, 3, 2, 0, 0, 0, 1),
          DateTime(2026, 3, 3, 0, 0, 0, 0),
          DateTime(2026, 3, 4, 0, 0, 0, 0),
          DateTime(2026, 3, 5, 0, 0, 0, 0),
        ],
      );
    }

    test('删掉「未来 + 不在 validScheduledAts」的行', () async {
      await seedFive();
      // 只保留 3-03 与 3-04；3-05 未来且不在集合里 → 删。
      final int deleted = await repo.pruneStalePendingDoses(
        medicationId: 'med-1',
        validScheduledAts: <int>{
          DateTime(2026, 3, 2).millisecondsSinceEpoch,
          DateTime(2026, 3, 2, 0, 0, 0, 1).millisecondsSinceEpoch,
          DateTime(2026, 3, 3).millisecondsSinceEpoch,
          DateTime(2026, 3, 4).millisecondsSinceEpoch,
        },
        now: DateTime(2026, 3, 2, 9),
      );

      expect(deleted, 1);
      final List<MedicationDose> rows = await allDoses();
      expect(rows, hasLength(4));
      expect(
        rows.any((MedicationDose d) => d.scheduledAt ==
            DateTime(2026, 3, 5).millisecondsSinceEpoch),
        isFalse,
      );
    });

    test('不删已打卡的行（即使不在 validScheduledAts 里）', () async {
      await seedFive();
      final MedicationDose taken = (await allDoses()).last; // 3-05，未来
      await (db.update(db.medicationDoses)
            ..where(($MedicationDosesTable t) => t.id.equals(taken.id)))
          .write(MedicationDosesCompanion(
        givenAt: Value<int>(nowMs),
        updatedAt: Value<int>(nowMs),
      ));

      final int deleted = await repo.pruneStalePendingDoses(
        medicationId: 'med-1',
        validScheduledAts: <int>{
          DateTime(2026, 3, 2).millisecondsSinceEpoch,
        },
        now: DateTime(2026, 3, 2, 9),
      );

      // 3-02 的 .001 / 3-03 / 3-04 被删（未来且不在集合），3-05 已打卡 → 保留。
      // 3-02 的 .000 在集合里 → 保留。
      expect(deleted, 3);
      final List<MedicationDose> rows = await allDoses();
      expect(rows.map((MedicationDose d) => d.scheduledAt).toList(),
          contains(taken.scheduledAt));
      expect(rows, hasLength(2)); // 3-02 .000 + 3-05 已打卡
    });

    test('不删已跳过的行（用户标记过，是历史）', () async {
      await seedFive();
      final MedicationDose skipped = (await allDoses()).last; // 3-05
      await (db.update(db.medicationDoses)
            ..where(($MedicationDosesTable t) => t.id.equals(skipped.id)))
          .write(MedicationDosesCompanion(
        skipped: const Value<bool>(true),
        updatedAt: Value<int>(nowMs),
      ));

      await repo.pruneStalePendingDoses(
        medicationId: 'med-1',
        validScheduledAts: <int>{DateTime(2026, 3, 2).millisecondsSinceEpoch},
        now: DateTime(2026, 3, 2, 9),
      );

      final List<MedicationDose> rows = await allDoses();
      expect(rows.any((MedicationDose d) => d.id == skipped.id), isTrue);
    });

    test('不删 isExtra 的手动补录行', () async {
      await seedFive();
      final MedicationDose extra = (await allDoses()).last; // 3-05
      await (db.update(db.medicationDoses)
            ..where(($MedicationDosesTable t) => t.id.equals(extra.id)))
          .write(MedicationDosesCompanion(
        isExtra: const Value<bool>(true),
        updatedAt: Value<int>(nowMs),
      ));

      await repo.pruneStalePendingDoses(
        medicationId: 'med-1',
        validScheduledAts: <int>{DateTime(2026, 3, 2).millisecondsSinceEpoch},
        now: DateTime(2026, 3, 2, 9),
      );

      final List<MedicationDose> rows = await allDoses();
      expect(rows.any((MedicationDose d) => d.id == extra.id), isTrue);
    });

    test('不删过去的行（本步核心：3 天没开 App 后历史漏服记录必须还在）', () async {
      await seedPet();
      await seedPrescription();
      // 库里有 [3天前, 今天+11]，但启动时窗口是 [今天, 今天+14]。
      final DateTime today = DateTime(2026, 3, 5);
      final List<DateTime> stale = <DateTime>[
        DateTime(2026, 3, 2), // 3 天前
        DateTime(2026, 3, 3), // 2 天前
        DateTime(2026, 3, 4), // 1 天前
        today, // 今天
        DateTime(2026, 3, 6), // 明天
      ];
      await repo.upsertPendingDoses(
        prescriptionId: 'rx-1',
        petId: 'pet-1',
        scheduledAts: stale,
      );

      // 本轮生成的窗口是 [今天, 今天+2]，只有今天和明天。
      final int deleted = await repo.pruneStalePendingDoses(
        medicationId: 'med-1',
        validScheduledAts: <int>{
          today.millisecondsSinceEpoch,
          DateTime(2026, 3, 6).millisecondsSinceEpoch,
        },
        now: DateTime(2026, 3, 5, 9),
      );

      // 3-02 / 3-03 / 3-04 都不在 validScheduledAts 里，但都早于今日 00:00
      // → 一行都不许删。若 deleted == 3，说明少了 todayStartMs 下界，
      // 用户「这三天那剂没吃」的历史凭空消失，周报分子分母同时错。
      expect(deleted, 0);
      expect(await allDoses(), hasLength(5));
      final List<MedicationDose> rows = await allDoses();
      expect(rows.map((MedicationDose d) => d.scheduledAt).toList(),
          stale.map((DateTime d) => d.millisecondsSinceEpoch).toList());
    });

    test('边界：恰好今日 00:00 的行参与清理，早 1 毫秒的保留', () async {
      await seedPet();
      await seedPrescription();
      final DateTime todayStart = DateTime(2026, 3, 5);
      await repo.upsertPendingDoses(
        prescriptionId: 'rx-1',
        petId: 'pet-1',
        scheduledAts: <DateTime>[
          todayStart.subtract(const Duration(milliseconds: 1)),
          todayStart,
        ],
      );

      final int deleted = await repo.pruneStalePendingDoses(
        medicationId: 'med-1',
        // 两个都不在集合里。
        validScheduledAts: <int>{DateTime(2026, 4, 1).millisecondsSinceEpoch},
        now: DateTime(2026, 3, 5, 9),
      );

      // 只有 todayStart 那一行被删（`>=` 而非 `>`）。
      expect(deleted, 1);
      final List<MedicationDose> rows = await allDoses();
      expect(rows, hasLength(1));
      expect(rows.single.scheduledAt,
          todayStart.subtract(const Duration(milliseconds: 1))
              .millisecondsSinceEpoch);
    });

    test('空 validScheduledAts → 一行都不删（防 NOT IN () 恒真）', () async {
      await seedFive();
      // 实测过：`isNotIn(<int>[])` 在 SQL 里退化成 `NOT IN ()`，条件恒真，
      // 会把该药品的全部 pending 行删光。调用方传空集合通常意味着上游展开
      // 失败，此时什么都不做比全删安全。
      expect(
        await repo.pruneStalePendingDoses(
          medicationId: 'med-1',
          validScheduledAts: const <int>{},
          now: DateTime(2026, 3, 2, 9),
        ),
        0,
      );
      expect(await allDoses(), hasLength(5));
    });

    test('只清指定药品，别的药品的行不受影响', () async {
      await seedFive();
      // 第二张处方 + 药品，另有自己的行。
      await db.into(db.prescriptions).insert(
            PrescriptionsCompanion.insert(
              id: 'rx-2',
              petId: 'pet-1',
              drugName: '益生菌',
              doseBasis: 'direct',
              timesPerDay: const Value<int>(1),
              strengthValue: 1,
              strengthUnit: 'mgPerTablet',
              divisible: const Value<String>('plain'),
              startAt: nowMs,
              createdAt: nowMs,
              updatedAt: nowMs,
            ),
          );
      await db.into(db.medications).insert(
            MedicationsCompanion.insert(
              id: 'med-2',
              petId: 'pet-1',
              name: '益生菌',
              prescriptionId: const Value<String>('rx-2'),
              createdAt: nowMs,
              updatedAt: nowMs,
            ),
          );
      await repo.upsertPendingDoses(
        prescriptionId: 'rx-2',
        petId: 'pet-1',
        scheduledAts: <DateTime>[DateTime(2026, 3, 20)],
      );

      await repo.pruneStalePendingDoses(
        medicationId: 'med-1',
        validScheduledAts: <int>{DateTime(2026, 3, 2).millisecondsSinceEpoch},
        now: DateTime(2026, 3, 2, 9),
      );

      final List<MedicationDose> med2 = (await allDoses())
          .where((MedicationDose d) => d.medicationId == 'med-2')
          .toList();
      expect(med2, hasLength(1));
    });
  });

  group('事务性', () {
    test('批内某行违反外键 → 整批回滚，行数不变', () async {
      await seedPet();
      await seedPrescription();
      // 先落一批干净的。
      await repo.upsertPendingDoses(
        prescriptionId: 'rx-1',
        petId: 'pet-1',
        scheduledAts: <DateTime>[DateTime(2026, 3, 2)],
      );
      expect(await allDoses(), hasLength(1));

      // petId 指向不存在的宠物 → 外键失败。整批必须回滚，
      // 不能出现「前 10 行进去了、第 11 行炸了」的半截窗口。
      await expectLater(
        () => repo.upsertPendingDoses(
          prescriptionId: 'rx-1',
          petId: 'pet-missing',
          scheduledAts: <DateTime>[
            DateTime(2026, 3, 10),
            DateTime(2026, 3, 11),
            DateTime(2026, 3, 12),
          ],
        ),
        throwsA(anything),
      );

      // 回滚后仍是原来那 1 行，3-10/3-11/3-12 一行都没留下。
      final List<MedicationDose> rows = await allDoses();
      expect(rows, hasLength(1));
      expect(rows.single.scheduledAt, DateTime(2026, 3, 2).millisecondsSinceEpoch);
    });
  });
}
