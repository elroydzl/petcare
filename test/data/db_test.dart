import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.memory();
  });

  tearDown(() async {
    await db.close();
  });

  Future<String> insertPet({String name = '乔治', String species = 'cat'}) async {
    final String id = 'pet_$name';
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: id,
            name: name,
            species: species,
            createdAt: DateTime.now().millisecondsSinceEpoch,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
    return id;
  }

  test('D1 建库：v1 与 v2 全部表都创建成功', () async {
    final List<QueryRow> rows = await db
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'",
        )
        .get();
    final Set<String> tables =
        rows.map((QueryRow r) => r.data['name'] as String).toSet();

    for (final String t in <String>[
      'pets',
      'weights',
      'health_events',
      'attachments',
      'vaccines',
      'dewormings',
      'prescriptions',
      'medications',
      'medication_doses',
      'plans',
      'plan_logs',
      'daily_logs',
      'supplies',
      'supply_purchases',
      'species_profiles',
      'redline_rules',
      'food_items',
      'feeding_plans',
      'ui_prefs',
      'app_meta',
      'sync_conflicts',
    ]) {
      expect(tables.contains(t), isTrue, reason: '缺表 $t');
    }
  });

  test('D2 插入宠物并读回，中文字段不乱码', () async {
    final String id = await insertPet();
    final Pet? pet = await (db.select(db.pets)..where(($PetsTable t) => t.id.equals(id)))
        .getSingleOrNull();
    expect(pet, isNotNull);
    expect(pet!.name, '乔治');
    expect(pet.species, 'cat');
    expect(pet.syncStatus, 'local');
    expect(pet.rev, 1);
    expect(pet.deletedAt, isNull);
  });

  test('D3 外键生效：体重指向不存在的宠物会被拒', () async {
    await expectLater(
      db.into(db.weights).insert(
            WeightsCompanion.insert(
              id: 'w1',
              petId: 'not_exist',
              grams: 5100,
              measuredAt: DateTime.now().millisecondsSinceEpoch,
              createdAt: DateTime.now().millisecondsSinceEpoch,
              updatedAt: DateTime.now().millisecondsSinceEpoch,
            ),
          ),
      throwsA(anything),
    );
  });

  test('D4 给药幂等：同药同计划时刻只能一条（防重复给药）', () async {
    final String petId = await insertPet();
    final int now = DateTime.now().millisecondsSinceEpoch;

    await db.into(db.medications).insert(
          MedicationsCompanion.insert(
            id: 'm1',
            petId: petId,
            name: '匹莫苯丹',
            createdAt: now,
            updatedAt: now,
          ),
        );

    MedicationDosesCompanion row(String id) => MedicationDosesCompanion.insert(
          id: id,
          medicationId: 'm1',
          petId: petId,
          scheduledAt: 1765000000000,
          createdAt: now,
          updatedAt: now,
        );

    await db.into(db.medicationDoses).insert(row('d1'));

    await expectLater(
      db.into(db.medicationDoses).insert(row('d2')),
      throwsA(anything),
      reason: '同一 scheduledAt 第二次插入必须失败 —— 这是重复给药的护栏',
    );
  });

  test('D5 食物热量库：不同粮各自记录 kcal/100g', () async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.foodItems).insert(
          FoodItemsCompanion.insert(
            id: 'f1',
            name: '某品牌全价猫粮 鸡肉味',
            category: const Value('dry'),
            kcalPer100g: const Value(412),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.foodItems).insert(
          FoodItemsCompanion.insert(
            id: 'f2',
            name: '某品牌主食罐头',
            category: const Value('wet'),
            kcalPer100g: const Value(90),
            createdAt: now,
            updatedAt: now,
          ),
        );

    final List<FoodItem> items = await db.select(db.foodItems).get();
    expect(items.length, 2);
    expect(items.firstWhere((FoodItem f) => f.id == 'f1').kcalPer100g, 412);
    expect(items.firstWhere((FoodItem f) => f.id == 'f2').kcalPer100g, 90);
  });

  test('D6 软删：deleted_at 写入后数据仍在（可同步、可恢复）', () async {
    final String id = await insertPet();
    await (db.update(db.pets)..where(($PetsTable t) => t.id.equals(id))).write(
      PetsCompanion(
        deletedAt: Value(DateTime.now().millisecondsSinceEpoch),
        syncStatus: const Value('pending'),
      ),
    );
    final List<Pet> all = await db.select(db.pets).get();
    expect(all.length, 1, reason: '软删不物理删除');
    expect(all.first.deletedAt, isNotNull);
  });

  test('D7 体重时间序列按时间排序取最近一条', () async {
    final String petId = await insertPet();
    for (final int day in <int>[1, 3, 5]) {
      await db.into(db.weights).insert(
            WeightsCompanion.insert(
              id: 'w$day',
              petId: petId,
              grams: 5000 + day * 20,
              measuredAt: day * 86400000,
              createdAt: day * 86400000,
              updatedAt: day * 86400000,
            ),
          );
    }
    final Weight latest = await (db.select(db.weights)
          ..where(($WeightsTable t) => t.petId.equals(petId))
          ..orderBy(<OrderingTerm Function($WeightsTable)>[
            ($WeightsTable t) => OrderingTerm.desc(t.measuredAt),
          ])
          ..limit(1))
        .getSingle();
    expect(latest.grams, 5100);
  });

  test('D8 seed 数据就位：物种档案与红线规则可导入', () async {
    final File speciesFile = File('assets/seed/species_profiles.json');
    final File redlineFile = File('assets/seed/redline_rules.json');
    expect(speciesFile.existsSync(), isTrue);
    expect(redlineFile.existsSync(), isTrue);

    final Map<String, dynamic> speciesJson =
        jsonDecode(speciesFile.readAsStringSync()) as Map<String, dynamic>;
    final List<dynamic> profiles = speciesJson['profiles'] as List<dynamic>;
    expect(profiles.length, greaterThanOrEqualTo(8));

    for (final dynamic raw in profiles) {
      final Map<String, dynamic> m = raw as Map<String, dynamic>;
      await db.into(db.speciesProfiles).insert(
            SpeciesProfilesCompanion.insert(
              code: m['code'] as String,
              displayName: m['displayName'] as String,
              weightUnit: Value(m['weightUnit'] as String? ?? 'kg'),
              weightFreshDays: Value(m['weightFreshDays'] as int? ?? 14),
              weightStaleDays: Value(m['weightStaleDays'] as int? ?? 45),
              supportsEnergyFormula:
                  Value(m['supportsEnergyFormula'] as bool? ?? true),
              dailyMetricsJson: jsonEncode(m['dailyMetrics'] ?? <String>[]),
              careTemplatesJson: Value(jsonEncode(m['careTemplates'] ?? [])),
              referenceCardsJson: Value(jsonEncode(m['referenceCards'] ?? [])),
            ),
          );
    }
    final List<SpeciesProfile> stored = await db.select(db.speciesProfiles).get();
    expect(stored.length, greaterThanOrEqualTo(8));

    final SpeciesProfile bird =
        stored.firstWhere((SpeciesProfile s) => s.code == 'bird');
    expect(bird.weightUnit, 'g');
    expect(bird.supportsEnergyFormula, isFalse);
    expect(bird.weightFreshDays, 7);
  });
}
