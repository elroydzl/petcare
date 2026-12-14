import 'package:drift/drift.dart' show Value;

import 'package:petcare/data/db/app_database.dart';

/// 一只「数据填满」的宠物：档案全字段、6 条体重、疫苗驱虫、2 个用药计划
/// 与 30+ 给药记录、2 条就诊、7 天日常、2 条物资。
Future<String> seedFullPet(
  AppDatabase db,
  int Function(int y, int m, int d, [int hour]) ms,
) async {
  const String petId = 'pet_full';
  final int created = ms(2025, 1, 1);

  await db.into(db.pets).insert(
    PetsCompanion.insert(
      id: petId,
      name: 'Mimi',
      species: 'cat',
      breed: Value<String>('英短'),
      sex: const Value<String>('female'),
      birthDate: Value<int>(ms(2013, 5, 20)),
      adoptedDate: Value<int>(ms(2015, 8, 1)),
      neutered: const Value<bool>(true),
      colorNote: const Value<String>('蓝白'),
      chipId: const Value<String>('900123456789012'),
      allergies: const Value<String>('青霉素、海鲜'),
      medicalHistory: const Value<String>('2024-03 膀胱炎，已治愈'),
      specialNotes: const Value<String>('应激强，就诊前需用加巴喷丁'),
      createdAt: created,
      updatedAt: created,
    ),
  );

  // 6 条体重：4400 → 4150（-5.68%，触发 5% 提示档）。
  final List<List<dynamic>> weightRows = <List<dynamic>>[
    <dynamic>[1, 2026, 9, 1, 4200.0],
    <dynamic>[2, 2026, 9, 15, 4250.0],
    <dynamic>[3, 2026, 10, 1, 4300.0],
    <dynamic>[4, 2026, 10, 15, 4280.0],
    <dynamic>[5, 2026, 11, 1, 4400.0],
    <dynamic>[6, 2026, 11, 20, 4150.0],
  ];
  for (final List<dynamic> r in weightRows) {
    final int at = ms(r[1] as int, r[2] as int, r[3] as int);
    await db.into(db.weights).insert(
      WeightsCompanion.insert(
        id: 'w_${r[0]}',
        petId: petId,
        grams: r[4] as double,
        measuredAt: at,
        note: Value<String?>(r[0] == 6 ? '换粮后掉秤' : null),
        createdAt: at,
        updatedAt: at,
      ),
    );
  }

  await db.into(db.vaccines).insert(
    VaccinesCompanion.insert(
      id: 'v_1',
      petId: petId,
      name: '猫三联',
      vaccinatedAt: ms(2025, 11, 2),
      hospital: const Value<String>('安心宠物医院'),
      batchNo: const Value<String>('20251012A'),
      nextDueAt: Value<int>(ms(2026, 11, 2)),
      reaction: const Value<String>('当天嗜睡'),
      createdAt: created,
      updatedAt: created,
    ),
  );
  await db.into(db.vaccines).insert(
    VaccinesCompanion.insert(
      id: 'v_2',
      petId: petId,
      name: '狂犬',
      vaccinatedAt: ms(2026, 3, 8),
      hospital: const Value<String>('安心宠物医院'),
      nextDueAt: Value<int>(ms(2027, 3, 8)),
      createdAt: created,
      updatedAt: created,
    ),
  );
  await db.into(db.dewormings).insert(
    DewormingsCompanion.insert(
      id: 'dw_1',
      petId: petId,
      kind: 'internal',
      drugName: '海乐妙',
      usedAt: ms(2026, 10, 5),
      doseText: const Value<String>('半片'),
      weightAtGrams: const Value<double>(4300),
      nextDueAt: Value<int>(ms(2027, 1, 5)),
      createdAt: created,
      updatedAt: created,
    ),
  );

  // 两个用药计划：阿莫西林（10-25 至 11-10）、泼尼松龙（11-15 至 12-15）。
  await db.into(db.prescriptions).insert(
    PrescriptionsCompanion.insert(
      id: 'rx_1',
      petId: petId,
      drugName: '阿莫西林',
      doseBasis: 'per_time',
      timesPerDay: const Value<int>(2),
      strengthValue: 50,
      strengthUnit: 'mg_per_tablet',
      divisible: const Value<String>('scored'),
      hospital: const Value<String>('安心宠物医院'),
      doctor: const Value<String>('李医生'),
      startAt: ms(2026, 10, 25),
      endAt: Value<int>(ms(2026, 11, 10)),
      createdAt: created,
      updatedAt: created,
    ),
  );
  await db.into(db.prescriptions).insert(
    PrescriptionsCompanion.insert(
      id: 'rx_2',
      petId: petId,
      drugName: '泼尼松龙',
      doseBasis: 'per_time',
      timesPerDay: const Value<int>(1),
      strengthValue: 5,
      strengthUnit: 'mg_per_tablet',
      divisible: const Value<String>('scored'),
      hospital: const Value<String>('安心宠物医院'),
      doctor: const Value<String>('李医生'),
      startAt: ms(2026, 11, 15),
      endAt: Value<int>(ms(2026, 12, 15)),
      createdAt: created,
      updatedAt: created,
    ),
  );

  await db.into(db.medications).insert(
    MedicationsCompanion.insert(
      id: 'med_1',
      petId: petId,
      name: '阿莫西林',
      prescriptionId: const Value<String>('rx_1'),
      createdAt: created,
      updatedAt: created,
    ),
  );
  await db.into(db.medications).insert(
    MedicationsCompanion.insert(
      id: 'med_2',
      petId: petId,
      name: '泼尼松龙',
      prescriptionId: const Value<String>('rx_2'),
      createdAt: created,
      updatedAt: created,
    ),
  );

  // 给药记录：阿莫西林 10-25..11-10 每天 2 次（34 条）+ 泼尼松龙 11-15..11-23 每天 1 次（9 条）。
  int seq = 0;
  Future<void> addDose(String medId, String rxId, int at, {bool skipped = false}) async {
    seq++;
    await db.into(db.medicationDoses).insert(
      MedicationDosesCompanion.insert(
        id: 'dose_$seq',
        medicationId: medId,
        petId: petId,
        prescriptionId: Value<String?>(rxId),
        scheduledAt: at,
        givenAt: Value<int?>(skipped ? null : at),
        plannedMg: const Value<double>(50),
        actualMg: Value<double?>(skipped ? null : 50),
        skipped: Value<bool>(skipped),
        note: Value<String?>(skipped ? '吐了，跳过一次' : null),
        createdAt: created,
        updatedAt: created,
      ),
    );
  }

  for (int d = 25; d <= 31; d++) {
    await addDose('med_1', 'rx_1', ms(2026, 10, d, 8));
    await addDose('med_1', 'rx_1', ms(2026, 10, d, 20));
  }
  for (int d = 1; d <= 10; d++) {
    await addDose('med_1', 'rx_1', ms(2026, 11, d, 8), skipped: d == 3);
    await addDose('med_1', 'rx_1', ms(2026, 11, d, 20));
  }
  for (int d = 15; d <= 23; d++) {
    await addDose('med_2', 'rx_2', ms(2026, 11, d, 8));
  }

  // 两条就诊：11-05 复查（最近）、08-12 疫苗。
  await db.into(db.healthEvents).insert(
    HealthEventsCompanion.insert(
      id: 'he_1',
      petId: petId,
      type: 'visit',
      title: '复查',
      occurredAt: ms(2026, 11, 5),
      hospital: const Value<String>('安心宠物医院'),
      doctor: const Value<String>('李医生'),
      detail: const Value<String>('膀胱炎复查，B 超未见异常'),
      resultText: const Value<String>('恢复良好，继续观察饮水'),
      createdAt: created,
      updatedAt: created,
    ),
  );
  await db.into(db.healthEvents).insert(
    HealthEventsCompanion.insert(
      id: 'he_2',
      petId: petId,
      type: 'vaccine',
      title: '年度疫苗',
      occurredAt: ms(2026, 8, 12),
      hospital: const Value<String>('安心宠物医院'),
      createdAt: created,
      updatedAt: created,
    ),
  );

  // 近 7 天日常记录：补水/进食/排便/陪伴。
  Future<void> addLog(String metric, int at, {double? num, String? enumValue}) async {
    await db.into(db.dailyLogs).insert(
      DailyLogsCompanion.insert(
        id: 'log_${metric}_$at${enumValue ?? ''}',
        petId: petId,
        metric: metric,
        occurredAt: at,
        valueNum: Value<double?>(num),
        valueEnum: Value<String?>(enumValue),
        createdAt: at,
        updatedAt: at,
      ),
    );
  }

  for (int d = 17; d <= 23; d++) {
    await addLog('water', ms(2026, 11, d, 9), num: d.isEven ? 150 : 120);
    await addLog('food', ms(2026, 11, d, 9), num: 38);
    await addLog('stool', ms(2026, 11, d, 10), enumValue: d == 19 ? 'soft' : 'normal');
    await addLog('companion', ms(2026, 11, d, 21), num: 30);
  }

  // 两条物资：豆腐砂 8 天用完、湿粮 2 天用完。
  await db.into(db.supplies).insert(
    SuppliesCompanion.insert(
      id: 'sp_1',
      petId: petId,
      name: '豆腐砂',
      category: const Value<String>('清洁'),
      totalUnits: const Value<double>(10),
      remainingUnits: const Value<double>(2),
      unitName: const Value<String>('袋'),
      expireAt: Value<int>(ms(2027, 6, 1)),
      usagePerDay: const Value<double>(0.25),
      createdAt: created,
      updatedAt: created,
    ),
  );
  await db.into(db.supplies).insert(
    SuppliesCompanion.insert(
      id: 'sp_2',
      petId: petId,
      name: '肾脏处方湿粮',
      category: const Value<String>('食品'),
      totalUnits: const Value<double>(24),
      remainingUnits: const Value<double>(0.5),
      unitName: const Value<String>('盒'),
      usagePerDay: const Value<double>(0.25),
      createdAt: created,
      updatedAt: created,
    ),
  );

  return petId;
}
