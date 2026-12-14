import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/db/app_database.dart';
import '../../../core/id.dart';
import '../../../providers.dart';
import '../../dosing/domain/compute_feeding.dart';
import '../../dosing/domain/compute_freshness.dart';
import '../../dosing/domain/feeding_display.dart';
import '../../pets/domain/size_tier.dart';

/// 喂食页需要的一切，一次算完交给 UI。
class FeedingView {
  const FeedingView({
    required this.pet,
    required this.result,
    required this.display,
    required this.unit,
    required this.grams,
    required this.freshness,
    required this.food,
    required this.foods,
    required this.stage,
    required this.activity,
  });

  final Pet pet;
  final FeedingResult result;
  final FeedingDisplay display;
  final FeedUnit unit;
  final double? grams;
  final FreshnessResult? freshness;
  final FoodItem? food;
  final List<FoodItem> foods;
  final LifeStage stage;
  final ActivityLevel activity;

  /// 体重显示单位来自物种档案：异宠一律用克，猫狗用千克。
  bool get weightIsGram => pet.species != 'cat' && pet.species != 'dog';

  bool get hasFormula => pet.species == 'cat' || pet.species == 'dog';
}

class FeedingRepository {
  FeedingRepository(this.db);

  final AppDatabase db;

  static const String _unitKey = 'feeding.unit.v2';
  static const String _foodKey = 'feeding.active_food';

  Stream<FeedingView> watch(String petId) async* {
    yield await load(petId);
    final Stream<Set<TableUpdate>> changes = db.tableUpdates(
      TableUpdateQuery.onAllTables(<TableInfo<Table, dynamic>>[
        db.weights,
        db.foodItems,
        db.uiPrefs,
        db.pets,
      ]),
    );
    await for (final Set<TableUpdate> _ in changes) {
      yield await load(petId);
    }
  }

  Future<FeedingView> load(String petId) async {
    final Pet pet = await (db.select(
      db.pets,
    )..where(($PetsTable t) => t.id.equals(petId))).getSingle();

    final Weight? latest =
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

    final SpeciesProfile? profile =
        await (db.select(db.speciesProfiles)
              ..where(($SpeciesProfilesTable t) => t.code.equals(pet.species)))
            .getSingleOrNull();

    final bool useGram = profile?.weightUnit == 'g';
    final FreshnessResult? freshness = latest == null
        ? null
        : computeFreshness(
            lastMeasuredAt: DateTime.fromMillisecondsSinceEpoch(
              latest.measuredAt,
            ),
            now: DateTime.now(),
            thresholds: FreshnessThresholds(
              freshDays: profile?.weightFreshDays ?? 14,
              staleDays: profile?.weightStaleDays ?? 45,
              precisionUnitIsGram: useGram,
            ),
          );

    // 全部粮（含没启用的）。喂食页要把它们都列出来，用户才能编辑、删除、
    // 或者同时启用多款（挑食的猫常要新旧粮混着喂）。
    final List<FoodItem> foods = await (db.select(db.foodItems)
          ..where(($FoodItemsTable t) => t.deletedAt.isNull())
          ..orderBy(<OrderingTerm Function($FoodItemsTable)>[
            (t) => OrderingTerm.asc(t.createdAt),
          ]))
        .get();

    final String? activeFoodId =
        (await (db.select(db.uiPrefs)
                  ..where(($UiPrefsTable t) => t.key.equals(_foodKey)))
                .getSingleOrNull())
            ?.value;

    // 计算用哪一款：优先用户最后一次点过的那款，否则第一份启用的。
    FoodItem? food;
    final List<FoodItem> activeFoods =
        foods.where((FoodItem f) => f.isActive).toList();
    if (activeFoods.isNotEmpty) {
      food = activeFoods.firstWhere(
        (FoodItem f) => f.id == activeFoodId,
        orElse: () => activeFoods.first,
      );
    }

    final FeedUnit unit =
        (await (db.select(db.uiPrefs)
                      ..where(($UiPrefsTable t) => t.key.equals(_unitKey)))
                    .getSingleOrNull())
                ?.value ==
            'kcal'
        ? FeedUnit.kcal
        : FeedUnit.gram;

    // 物种 → 能量公式族；异宠直接判"不走公式"。
    final EnergySpecies species = pet.species == 'dog'
        ? EnergySpecies.dog
        : EnergySpecies.cat;
    final bool supportsFormula =
        profile?.supportsEnergyFormula ??
        (pet.species == 'cat' || pet.species == 'dog');

    final LifeStage stage = _stageOf(pet);
    final ActivityLevel activity = pet.neutered
        ? ActivityLevel.neutered
        : ActivityLevel.intact;

    final FeedingResult result = computeFeeding(
      species: species,
      weightG: latest?.grams ?? 0,
      stage: stage,
      activity: activity,
      neutered: pet.neutered,
      mealsPerDay: 2,
      supportsEnergyFormula: supportsFormula,
      kcalPer100g: food?.kcalPer100g,
    );

    return FeedingView(
      pet: pet,
      result: result,
      display: buildFeedingDisplay(result, preferredUnit: unit),
      unit: unit,
      grams: latest?.grams,
      freshness: freshness,
      food: food,
      foods: foods,
      stage: stage,
      activity: activity,
    );
  }

  /// 生命阶段。老年判定按体型分档（PRD §10 A2，业主 2026-11-22 拍板）：
  /// 犬 超小 11 / 小 10 / 中 9 / 大 7 / 巨型 6 岁；猫统一 >10 岁。
  ///
  /// 老口径是「months >= 96」一刀切 8 岁 —— 大丹 7 岁就该按老年配方喂，
  /// 吉娃娃 8 岁还正当年，一刀切两头都错。档位来自 pets.size_tier
  /// （品种表或体重自动推算，用户看不到也不能改）。
  /// 没有档位时（表外品种且无体重）**不做老年判定**，返回 adult：
  /// 与其猜一个档，不如按成年处理，避免把年轻犬误判成老年。
  LifeStage _stageOf(Pet pet) {
    final DateTime? birth = _birthOf(pet);
    if (birth == null) return LifeStage.adult;
    final int months = (DateTime.now().difference(birth).inDays / 30.44)
        .floor();
    if (months < 4) return LifeStage.kittenPuppyUnder4M;
    if (months < 12) return LifeStage.juniorUnder12M;
    final int? seniorMonths = seniorThresholdMonths(
      species: pet.species,
      tier: sizeTierFromStorage(pet.sizeTier),
    );
    if (seniorMonths != null && months >= seniorMonths) {
      return LifeStage.senior;
    }
    return LifeStage.adult;
  }

  Future<void> setUnit(FeedUnit unit) async {
    await db
        .into(db.uiPrefs)
        .insertOnConflictUpdate(
          UiPrefsCompanion.insert(
            key: _unitKey,
            value: unit == FeedUnit.kcal ? 'kcal' : 'gram',
          ),
        );
  }

  Future<void> setActiveFood(String foodId) async {
    await db
        .into(db.uiPrefs)
        .insertOnConflictUpdate(
          UiPrefsCompanion.insert(key: _foodKey, value: foodId),
        );
  }

  /// 加一款粮。用户从包装背面抄一次热量密度，之后所有换算都靠它。
  Future<void> addFood({
    required String name,
    required String category,
    required double kcalPer100g,
  }) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    final String id = generateId();
    await db
        .into(db.foodItems)
        .insert(
          FoodItemsCompanion.insert(
            id: id,
            name: name,
            category: Value(category),
            kcalPer100g: Value(kcalPer100g),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await setActiveFood(id);
  }

  /// 改一款粮：名字、干湿、热量密度。改的是同一条记录，
  /// 历史喂食记录挂在 daily_logs 上，不受影响。
  Future<void> updateFood({
    required String id,
    required String name,
    required String category,
    required double kcalPer100g,
  }) async {
    await (db.update(db.foodItems)
          ..where(($FoodItemsTable t) => t.id.equals(id)))
        .write(
          FoodItemsCompanion(
            name: Value(name),
            category: Value(category),
            kcalPer100g: Value(kcalPer100g),
            updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
          ),
        );
  }

  /// 删除一款粮只是把它从列表里拿掉（软删）。已经喂过的记录留在
  /// daily_logs 里不跟着消失；以后再建一份一模一样名字和热量的粮，
  /// 也是新的一条记录，不会把旧的历史接过去。
  Future<void> deleteFood(String id) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await (db.update(db.foodItems)
          ..where(($FoodItemsTable t) => t.id.equals(id)))
        .write(
          FoodItemsCompanion(
            deletedAt: Value(now),
            isActive: const Value(false),
            updatedAt: Value(now),
          ),
        );
  }

  /// 勾上 / 取消「现在在喂这款」。可以同时启用多款（换粮期、加零食都要）。
  Future<void> setFoodActive(String id, bool active) async {
    await (db.update(db.foodItems)
          ..where(($FoodItemsTable t) => t.id.equals(id)))
        .write(
          FoodItemsCompanion(
            isActive: Value(active),
            updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
          ),
        );
  }

  /// 某款粮的历次喂食，最近的在前。第一次没有粮的历史时返回空表，
  /// 界面显示「还没用这款粮喂过」而不是编一条。
  Future<List<FoodLogEntry>> foodHistory(String foodId) async {
    final List<DailyLog> rows = await (db.select(db.dailyLogs)
          ..where(
            ($DailyLogsTable t) =>
                t.metric.equals('food') &
                t.foodItemId.equals(foodId) &
                t.deletedAt.isNull(),
          )
          ..orderBy(<OrderingTerm Function($DailyLogsTable)>[
            (t) => OrderingTerm.desc(t.occurredAt),
          ]))
        .get();
    return <FoodLogEntry>[
      for (final DailyLog r in rows)
        FoodLogEntry(
          occurredAt: DateTime.fromMillisecondsSinceEpoch(r.occurredAt),
          grams: r.valueNum,
          note: r.note,
        ),
    ];
  }

  /// 导出当前建议（调试与分享用），不含宠主身份信息。
  String debugSummary(FeedingView v) {
    return jsonEncode(<String, Object?>{
      'species': v.pet.species,
      'grams': v.grams,
      'kcalLow': v.result.kcalLow,
      'kcalHigh': v.result.kcalHigh,
      'unit': v.unit.name,
    });
  }
}

final Provider<FeedingRepository> feedingRepositoryProvider =
    Provider<FeedingRepository>(
      (Ref ref) => FeedingRepository(ref.watch(dbProvider)),
    );

final feedingProvider = StreamProvider.family<FeedingView, String>(
  (Ref ref, String petId) => ref.watch(feedingRepositoryProvider).watch(petId),
);

/// pets.birthDate 在表里存的是毫秒整数，领域层要 DateTime。
DateTime? _birthOf(Pet pet) {
  final int? ms = pet.birthDate;
  if (ms == null) return null;
  return DateTime.fromMillisecondsSinceEpoch(ms);
}

extension FeedingWrites on FeedingRepository {
  Future<void> addWeight({
    required String petId,
    required double grams,
    String source = 'manual',
  }) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.weights)
        .insert(
          WeightsCompanion.insert(
            id: generateId(),
            petId: petId,
            grams: grams,
            measuredAt: now,
            source: Value(source),
            createdAt: now,
            updatedAt: now,
          ),
        );
  }
}

/// 一条历史喂食记录。
class FoodLogEntry {
  const FoodLogEntry({
    required this.occurredAt,
    required this.grams,
    this.note,
  });

  final DateTime occurredAt;
  final double? grams;
  final String? note;

  String get dateText {
    final String m = occurredAt.month.toString().padLeft(2, '0');
    final String d = occurredAt.day.toString().padLeft(2, '0');
    final String hh = occurredAt.hour.toString().padLeft(2, '0');
    final String mm = occurredAt.minute.toString().padLeft(2, '0');
    return '${occurredAt.year}-$m-$d $hh:$mm';
  }

  String get gramsText =>
      grams == null ? '没记克数' : '${grams!.toStringAsFixed(grams! % 1 == 0 ? 0 : 1)} g';
}
