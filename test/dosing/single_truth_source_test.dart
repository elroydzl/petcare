import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/dosing/data/medication_repository.dart';

/// 卡 03FFB2FC / B 步 ④：单真相源（修前红窗草稿，不进 test/）。
///
/// 新处方（doseUnit != null）当天的剂次直接读 medication_doses 行：
/// 原样透传 scheduledAt / given / givenAt / isExtra / skipped，
/// daily/weekly 的 00:00+ms 锚点行 timeLabel 显示「第 N 次」；
/// 老处方（v5 六列全 NULL）继续走 plannedSlots + 精确匹配，逐字不变。
void main() {
  late AppDatabase db;
  late MedicationRepository repo;

  final DateTime now = DateTime(2026, 3, 2, 9);
  final DateTime day = DateTime(2026, 3, 2);

  setUp(() {
    db = AppDatabase.memory();
    repo = MedicationRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> seedPet() async {
    final int at = now.millisecondsSinceEpoch;
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '豆豆',
            species: 'cat',
            createdAt: at,
            updatedAt: at,
          ),
        );
  }

  Future<void> seedNewPrescription() async {
    final int at = now.millisecondsSinceEpoch;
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
            startAt: at,
            repeatRule: const Value<String?>('daily'),
            scheduleMode: const Value<String?>('repeat'),
            doseUnit: const Value<String?>('mg'),
            singleDoseValue: const Value<double?>(250),
            createdAt: at,
            updatedAt: at,
          ),
        );
    await db.into(db.medications).insert(
          MedicationsCompanion.insert(
            id: 'med-1',
            petId: 'pet-1',
            name: '阿莫西林',
            prescriptionId: const Value<String>('rx-1'),
            createdAt: at,
            updatedAt: at,
          ),
        );
  }

  Future<void> seedLegacyPrescription() async {
    final int at = now.millisecondsSinceEpoch;
    await db.into(db.prescriptions).insert(
          PrescriptionsCompanion.insert(
            id: 'rx-1',
            petId: 'pet-1',
            drugName: '匹莫苯丹',
            doseBasis: 'per_kg',
            mgPerKg: const Value<double>(0.25),
            timesPerDay: const Value<int>(2),
            strengthValue: 1.25,
            strengthUnit: 'mg_per_tablet',
            divisible: const Value<String>('scored'),
            startAt: at,
            createdAt: at,
            updatedAt: at,
          ),
        );
    await db.into(db.medications).insert(
          MedicationsCompanion.insert(
            id: 'med-1',
            petId: 'pet-1',
            name: '匹莫苯丹',
            prescriptionId: const Value<String>('rx-1'),
            createdAt: at,
            updatedAt: at,
          ),
        );
  }

  Future<String> seedDose(
    DateTime scheduledAt, {
    int? givenAt,
    bool isExtra = false,
    bool skipped = false,
    int? deletedAt,
    String? id,
  }) async {
    final int at = now.millisecondsSinceEpoch;
    final String doseId = id ?? 'dose-${scheduledAt.millisecondsSinceEpoch}';
    await db.into(db.medicationDoses).insert(
          MedicationDosesCompanion.insert(
            id: doseId,
            medicationId: 'med-1',
            petId: 'pet-1',
            scheduledAt: scheduledAt.millisecondsSinceEpoch,
            givenAt: Value<int?>(givenAt),
            isExtra: Value<bool>(isExtra),
            skipped: Value<bool>(skipped),
            deletedAt: Value<int?>(deletedAt),
            prescriptionId: const Value<String>('rx-1'),
            createdAt: at,
            updatedAt: at,
          ),
        );
    return doseId;
  }

  Future<List<DoseSlot>> slots() async {
    final MedicationView view = await repo.load('pet-1', now: now);
    return view.slots;
  }

  group('单真相源：新处方直读 medication_doses 当日行', () {
    test('S1 3 条 00:00+ms 锚点 pending 行 → 原样透传，timeLabel 第 1/2/3 次', () async {
      await seedPet();
      await seedNewPrescription();
      for (int i = 0; i < 3; i++) {
        await seedDose(day.add(Duration(milliseconds: i)));
      }

      final List<DoseSlot> got = await slots();
      expect(got, hasLength(3));
      expect(
        got.map((DoseSlot s) => s.scheduledAt.millisecondsSinceEpoch).toList(),
        <int>[
          day.millisecondsSinceEpoch,
          day.millisecondsSinceEpoch + 1,
          day.millisecondsSinceEpoch + 2,
        ],
      );
      expect(
        got.map((DoseSlot s) => s.timeLabel).toList(),
        <String>['第 1 次', '第 2 次', '第 3 次'],
      );
      expect(got.every((DoseSlot s) => s.isPending), isTrue);
    });

    test('S2 第 2 条已给 → load 立刻反映 given/givenAt，其余仍 pending', () async {
      await seedPet();
      await seedNewPrescription();
      final int givenMs = now.add(const Duration(hours: 1)).millisecondsSinceEpoch;
      for (int i = 0; i < 3; i++) {
        await seedDose(
          day.add(Duration(milliseconds: i)),
          givenAt: i == 1 ? givenMs : null,
        );
      }

      final List<DoseSlot> got = await slots();
      expect(got, hasLength(3));
      expect(got[0].given, isFalse);
      expect(got[1].given, isTrue);
      expect(got[1].givenAt, DateTime.fromMillisecondsSinceEpoch(givenMs));
      expect(got[2].given, isFalse);
    });

    test('S3 行上的 isExtra / skipped 标记原样透传，不被 plannedSlots 抹掉', () async {
      await seedPet();
      await seedNewPrescription();
      final int givenMs = now.millisecondsSinceEpoch;
      await seedDose(day, givenAt: givenMs, isExtra: true);
      await seedDose(day.add(const Duration(milliseconds: 1)));
      await seedDose(day.add(const Duration(milliseconds: 2)), skipped: true);

      final List<DoseSlot> got = await slots();
      expect(got, hasLength(3));
      expect(got[0].isExtra, isTrue);
      expect(got[2].skipped, isTrue);
      expect(got[1].isExtra, isFalse);
      expect(got[1].skipped, isFalse);
    });

    test('S4 新处方当日无任何行 → slots 为空，不退化回 plannedSlots', () async {
      await seedPet();
      await seedNewPrescription();

      expect(await slots(), isEmpty);
    });

    test('S5 老处方（六列全 NULL）保持 plannedSlots + 精确匹配，timeLabel 仍 HH:MM', () async {
      await seedPet();
      await seedLegacyPrescription();
      // startAt 09:00、timesPerDay 2 → plannedSlots 09:00 / 21:00。
      await seedDose(DateTime(2026, 3, 2, 9), givenAt: now.millisecondsSinceEpoch);

      final List<DoseSlot> got = await slots();
      expect(got, hasLength(2));
      expect(got[0].timeLabel, '09:00');
      expect(got[0].given, isTrue);
      expect(got[1].timeLabel, '21:00');
      expect(got[1].given, isFalse);
      expect(got.every((DoseSlot s) => !s.timeLabel.startsWith('第 ')), isTrue);
    });

    test('S6 giveDose 命中锚点行后 load 立刻显示已给，且行数不变', () async {
      await seedPet();
      await seedNewPrescription();
      for (int i = 0; i < 3; i++) {
        await seedDose(day.add(Duration(milliseconds: i)));
      }

      final bool created = await repo.giveDose(
        petId: 'pet-1',
        medicationId: 'med-1',
        scheduledAt: day.add(const Duration(milliseconds: 1)),
        plannedMg: 250,
        actualMg: 250,
        unitCount: 0.5,
      );
      expect(created, isFalse);

      final List<DoseSlot> got = await slots();
      expect(got, hasLength(3));
      expect(got[1].given, isTrue);
      final List<MedicationDose> rows = await db.select(db.medicationDoses).get();
      expect(rows, hasLength(3));
    });

    test('S7 槽序号不连续的锚点行仍按行序渲染，不与 plannedSlots 对齐', () async {
      await seedPet();
      await seedNewPrescription();
      final DateTime odd = day.add(const Duration(milliseconds: 5));
      await seedDose(odd);

      final List<DoseSlot> got = await slots();
      expect(got, hasLength(1));
      expect(got.single.scheduledAt, odd);
      expect(got.single.timeLabel, '第 1 次');
    });
  });
}
