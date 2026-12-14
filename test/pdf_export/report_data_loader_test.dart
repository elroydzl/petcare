import 'package:flutter_test/flutter_test.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:petcare/features/pdf_export/domain/default_medical_template.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/pdf_export/data/report_data_loader.dart';
import 'package:petcare/features/pdf_export/domain/export_template.dart';
import 'package:petcare/features/pdf_export/domain/pet_report_data.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.memory();
  });

  tearDown(() async {
    await db.close();
  });

  int ms(int y, int m, int d) => DateTime(y, m, d).millisecondsSinceEpoch;

  Future<String> seedPet() async {
    const String id = 'pet_export';
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: id,
            name: '年糕',
            species: 'cat',
            breed: const Value<String?>('英短'),
            sex: const Value<String?>('female'),
            birthDate: Value<int?>(ms(2021, 5, 20)),
            neutered: const Value<bool>(true),
            allergies: const Value<String?>('鸡肉'),
            createdAt: DateTime.now().millisecondsSinceEpoch,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            weightUnit: const Value('kg'),
            dailyMetricsJson: '[]',
          ),
        );
    return id;
  }

  Future<void> seedRecords(String petId) async {
    await db.into(db.weights).insert(
          WeightsCompanion.insert(
            id: 'w1',
            petId: petId,
            grams: 4200,
            measuredAt: ms(2026, 1, 10),
            createdAt: DateTime.now().millisecondsSinceEpoch,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
    await db.into(db.healthEvents).insert(
          HealthEventsCompanion.insert(
            id: 'e1',
            petId: petId,
            type: 'visit',
            title: '常规体检',
            occurredAt: ms(2026, 1, 15),
            hospital: const Value<String?>('安心宠物医院'),
            doctor: const Value<String?>('李医生'),
            createdAt: DateTime.now().millisecondsSinceEpoch,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
    await db.into(db.vaccines).insert(
          VaccinesCompanion.insert(
            id: 'v1',
            petId: petId,
            name: '猫三联',
            vaccinatedAt: ms(2025, 11, 2),
            createdAt: DateTime.now().millisecondsSinceEpoch,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
    await db.into(db.dewormings).insert(
          DewormingsCompanion.insert(
            id: 'd1',
            petId: petId,
            kind: 'internal',
            drugName: '吡喹酮',
            usedAt: ms(2025, 12, 1),
            createdAt: DateTime.now().millisecondsSinceEpoch,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
    await db.into(db.prescriptions).insert(
          PrescriptionsCompanion.insert(
            id: 'p1',
            petId: petId,
            drugName: '阿莫西林',
            doseBasis: 'direct',
            strengthValue: 0,
            strengthUnit: 'mg_per_tablet',
            singleDoseValue: const Value<double?>(0.5),
            doseUnit: const Value<String?>('piece'),
            startAt: ms(2026, 1, 16),
            createdAt: DateTime.now().millisecondsSinceEpoch,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
    await db.into(db.medications).insert(
          MedicationsCompanion.insert(
            id: 'm1',
            petId: petId,
            name: '阿莫西林',
            createdAt: DateTime.now().millisecondsSinceEpoch,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
    await db.into(db.medicationDoses).insert(
          MedicationDosesCompanion.insert(
            id: 'md1',
            medicationId: 'm1',
            petId: petId,
            scheduledAt: ms(2026, 1, 16),
            givenAt: Value<int?>(ms(2026, 1, 16) + 3600000),
            createdAt: DateTime.now().millisecondsSinceEpoch,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
    // 软删一条，loader 必须过滤掉。
    await db.into(db.weights).insert(
          WeightsCompanion.insert(
            id: 'w_deleted',
            petId: petId,
            grams: 9999,
            measuredAt: ms(2026, 1, 20),
            deletedAt: Value<int?>(DateTime.now().millisecondsSinceEpoch),
            createdAt: DateTime.now().millisecondsSinceEpoch,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
  }

  test('按默认模板全段取数', () async {
    final String petId = await seedPet();
    await seedRecords(petId);

    final ReportDataLoader loader = ReportDataLoader(db);
    final PetReportData data = await loader.load(
      petId,
      const DefaultMedicalTemplate().sections,
    );

    expect(data.profile, isNotNull);
    expect(data.profile!.name, '年糕');
    expect(data.profile!.speciesName, '猫');
    expect(data.profile!.breed, '英短');
    expect(data.profile!.sexLabel, '母');
    expect(data.profile!.neutered, isTrue);
    expect(data.profile!.allergies, '鸡肉');

    expect(data.weights, hasLength(1), reason: '软删的体重不能出现');
    expect(data.weights.first.grams, 4200);

    expect(data.timeline, isNotEmpty);
    expect(
      data.timeline.any((t) => t.title == '常规体检'),
      isTrue,
    );
    expect(
      data.timeline.any((t) => t.kindLabel == '体重'),
      isTrue,
      reason: 'timeline 复用归并结果，体重也进事件表',
    );

    expect(data.vaccines, hasLength(1));
    expect(data.vaccines.first.name, '猫三联');

    expect(data.dewormings, hasLength(1));
    expect(data.dewormings.first.kindLabel, '内驱');

    expect(data.prescriptions, hasLength(1));
    expect(data.prescriptions.first.doseBasisLabel, '每次');
    // v0.16：处方文案只用用户填的单次剂量与单位，不再有「规格 mg」。
    expect(data.prescriptions.first.strengthText, '每次 0.5 片');

    expect(data.medications, hasLength(1));
    expect(data.medications.first.medicationName, '阿莫西林');
  });

  test('只声明 petProfile 时其他段为空', () async {
    final String petId = await seedPet();
    await seedRecords(petId);

    final ReportDataLoader loader = ReportDataLoader(db);
    final PetReportData data = await loader.load(
      petId,
      const <ExportSection>{ExportSection.petProfile},
    );

    expect(data.profile, isNotNull);
    expect(data.weights, isEmpty);
    expect(data.timeline, isEmpty);
    expect(data.vaccines, isEmpty);
    expect(data.dewormings, isEmpty);
    expect(data.prescriptions, isEmpty);
    expect(data.medications, isEmpty);
  });

  test('时间范围过滤：只取最近一段', () async {
    final String petId = await seedPet();
    await seedRecords(petId);

    final ReportDataLoader loader = ReportDataLoader(db);
    final PetReportData data = await loader.load(
      petId,
      const <ExportSection>{
        ExportSection.weights,
        ExportSection.timeline,
        ExportSection.vaccines,
      },
      rangeStart: DateTime(2026, 1, 1),
      rangeEnd: DateTime(2026, 2, 1),
    );

    // 2025 年的疫苗被范围挡掉，2026-01 的体重与体检保留。
    expect(data.vaccines, isEmpty);
    expect(data.weights, hasLength(1));
    expect(data.timeline.any((t) => t.title == '常规体检'), isTrue);
  });

  test('宠物不存在：profile 为 null，其余为空列表', () async {
    final ReportDataLoader loader = ReportDataLoader(db);
    final PetReportData data = await loader.load(
      'ghost',
      const DefaultMedicalTemplate().sections,
    );
    expect(data.profile, isNull);
    expect(data.weights, isEmpty);
    expect(data.timeline, isEmpty);
  });

  test('copyWith 只覆盖传入的段', () {
    final PetReportData base = PetReportData(
      profile: const ReportPetProfile(name: 'A', speciesName: '猫'),
    );
    final PetReportData patched = base.copyWith(
      weights: <ReportWeightPoint>[
        ReportWeightPoint(
          measuredAt: DateTime(2026, 1, 1),
          grams: 4000,
        ),
      ],
    );
    expect(patched.profile!.name, 'A');
    expect(patched.weights, hasLength(1));
    expect(patched.timeline, isEmpty);
  });
}
