import 'package:drift/drift.dart';

import '../../../core/id.dart';
import '../../../core/weight_format.dart';
import '../../../data/db/app_database.dart';
import '../../dosing/domain/compute_freshness.dart';
import '../../dosing/domain/dose_types.dart';
import '../../reminders/domain/plan_kinds.dart';
import '../../notifications/data/reminder_reschedule.dart';
import '../domain/size_tier.dart';
import '../domain/senior_status.dart';
import 'breed_size_tiers.dart';

/// 列表页/首页要用的一条宠物卡片数据。
///
/// 刻意把「宠物 + 最新体重 + 新鲜度判定 + 显示文本」打包在一起：
/// 新鲜度不是 UI 自己算的（否则每个页面都会有一份 if/else 且迟早不一致），
/// 而是由领域层的 [computeFreshness] 统一判定，UI 只负责画。
class PetCardData {
  const PetCardData({
    required this.pet,
    required this.latestGrams,
    required this.measuredAt,
    required this.freshness,
    required this.weightText,
    required this.weightUnitIsGram,
    required this.subtitle,
    required this.speciesName,
    required this.ageLabel,
    required this.isSenior,
  });

  final Pet pet;
  final double? latestGrams;
  final DateTime? measuredAt;
  final FreshnessResult? freshness;
  final String weightText;
  final bool weightUnitIsGram;

  /// 「英短 · 公 · 3 岁 2 月 · 已绝育」这种一行副标题，species/breed 由档案拼。
  final String subtitle;

  /// 物种显示名（来自 species_profiles，异宠会是「玄凤鹦鹉」这种）。
  final String speciesName;

  /// 「3 岁 2 月」。没填生日时是空串 —— 不能写成「0 岁」。
  final String ageLabel;

  /// 是否已进入老年期（FUT-001）。按体型档阈值算，缺生日或缺档位时恒为 false。
  final bool isSenior;

  bool get hasWeight => latestGrams != null;
  bool get isWeightExpired => freshness?.state == WeightFreshness.expired;
}

class PetRepository {
  PetRepository(this.db);

  final AppDatabase db;

  /// 用药页「上次在看哪条处方」的书签键。与 `MedicationRepository._accentKey`
  /// 是同一个键（那边是 private，这里照抄字符串）；删除宠物后若书签还指着
  /// 已删处方，用药页会打开一条不存在的处方。
  static const String _accentPrescriptionKey =
      'medication.active_prescription';

  /// 未软删的宠物，按创建时间倒序（新建的排前面）。
  ///
  /// 卡片上的体重/新鲜度来自 weights 表，所以必须同时监听 weights 与
  /// species_profiles（新鲜期阈值）。只 watch(db.pets) 会出现
  /// 「刚记了体重，档案页仍显示未记录体重」的真机 bug。
  Stream<List<PetCardData>> watchCards() async* {
    yield await loadCards();
    await for (final Set<TableUpdate> _ in db.tableUpdates(
      TableUpdateQuery.onAllTables(<TableInfo<Table, dynamic>>[
        db.pets,
        db.weights,
        db.speciesProfiles,
      ]),
    )) {
      yield await loadCards();
    }
  }

  Future<List<PetCardData>> loadCards() async {
    final List<Pet> pets =
        await (db.select(db.pets)
              ..where(($PetsTable t) => t.deletedAt.isNull())
              ..orderBy(<OrderingTerm Function($PetsTable)>[
                ($PetsTable t) => OrderingTerm.desc(t.createdAt),
              ]))
            .get();

    final List<SpeciesProfile> profiles = await db
        .select(db.speciesProfiles)
        .get();
    final Map<String, SpeciesProfile> byCode = <String, SpeciesProfile>{
      for (final SpeciesProfile p in profiles) p.code: p,
    };

    final DateTime now = DateTime.now();
    final List<PetCardData> out = <PetCardData>[];

    for (final Pet pet in pets) {
      final SpeciesProfile? profile = byCode[pet.species];
      final bool useGram = profile?.weightUnit == 'g';
      final FreshnessThresholds thresholds = FreshnessThresholds(
        freshDays: profile?.weightFreshDays ?? 14,
        staleDays: profile?.weightStaleDays ?? 45,
        precisionUnitIsGram: useGram,
      );

      final Weight? latest =
          await (db.select(db.weights)
                ..where(
                  ($WeightsTable t) =>
                      t.petId.equals(pet.id) & t.deletedAt.isNull(),
                )
                ..orderBy(<OrderingTerm Function($WeightsTable)>[
                  ($WeightsTable t) => OrderingTerm.desc(t.measuredAt),
                ])
                ..limit(1))
              .getSingleOrNull();

      final FreshnessResult freshness = computeFreshness(
        lastMeasuredAt: latest == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(latest.measuredAt),
        now: now,
        thresholds: thresholds,
      );

      out.add(
        PetCardData(
          pet: pet,
          latestGrams: latest?.grams,
          measuredAt: latest == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(latest.measuredAt),
          freshness: freshness,
          weightText: latest == null
              ? '未记录体重'
              : formatWeight(grams: latest.grams, useGram: useGram),
          weightUnitIsGram: useGram,
          subtitle: _buildSubtitle(pet, profile),
          speciesName: profile?.displayName ?? pet.species,
          ageLabel: pet.birthDate == null
              ? ''
              : _ageLabel(
                  DateTime.fromMillisecondsSinceEpoch(pet.birthDate!),
                  now,
                ),
          isSenior: isSeniorPet(
            species: pet.species,
            sizeTier: pet.sizeTier,
            birthDateMs: pet.birthDate,
            now: now,
          ),
        ),
      );
    }
    return out;
  }

  /// 新增宠物。只填必填项，其余留空 —— 不逼用户一上来填 12 个字段。
  Future<String> addPet({
    required String name,
    required String species,
    String? breed,
    String? sex,
    DateTime? birthDate,
    bool? neutered,
  }) async {
    final String id = generateId();
    await db
        .into(db.pets)
        .insert(
          PetsCompanion.insert(
            id: id,
            name: name.trim(),
            species: species,
            breed: Value(breed),
            sex: Value(sex),
            birthDate: Value(birthDate?.millisecondsSinceEpoch),
            neutered: Value(neutered ?? false),
            // 新建时还没有体重，只能按品种表定档；表外品种先留空，
            // 等第一条体重记录进来由 refreshSizeTier 补。
            sizeTier: Value(
              resolveSizeTier(species: species, breed: breed)?.storageValue,
            ),
            createdAt: DateTime.now().millisecondsSinceEpoch,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
    return id;
  }

  /// 记录体重。同一天重复录入不拦截（医院称与家用秤本来就会差），
  /// 但保留 source 字段，趋势图上能看出数据来源。
  Future<void> addWeight({
    required String petId,
    required double grams,
    DateTime? measuredAt,
    String source = 'manual',
    String? note,
  }) async {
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
            createdAt: DateTime.now().millisecondsSinceEpoch,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
    // 体重是表外品种/混血唯一能用的档位依据，记完顺手把档位补齐。
    await refreshSizeTier(petId);
  }

  /// 最近一次体重（kg），没有则 null。档位兜底与回填共用。
  Future<double?> _latestWeightKg(String petId) async {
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
    if (latest == null) return null;
    return latest.grams / 1000;
  }

  /// 重算单只宠物的体型档。品种命中内置表时以表为准；表外才用体重兜底。
  ///
  /// 只在档位真的变化时写库 —— 无意义的 UPDATE 会把 rev 白白推高，
  /// 而 rev 是 C5 合并裁决的依据。
  Future<void> refreshSizeTier(String petId) async {
    final Pet? pet =
        await (db.select(db.pets)
              ..where(($PetsTable t) => t.id.equals(petId))
              ..limit(1))
            .getSingleOrNull();
    if (pet == null) return;
    final SizeTier? tier = resolveSizeTier(
      species: pet.species,
      breed: pet.breed,
      latestWeightKg: await _latestWeightKg(petId),
    );
    if (tier == null || tier.storageValue == pet.sizeTier) return;
    await (db.update(
      db.pets,
    )..where(($PetsTable t) => t.id.equals(petId))).write(
      PetsCompanion(
        sizeTier: Value(tier.storageValue),
        updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
      ),
    );
  }

  /// 老档案回填体型档（schemaVersion 6→7 之后跑一次）。返回补齐的行数。
  ///
  /// 优先级同 [resolveSizeTier]：先按品种表，再按最近体重。两者都没有的行
  /// 保持 NULL —— 宁可不给档位，也不拿一个猜出来的档位去影响老年判定。
  Future<int> backfillSizeTiers() async {
    final List<Pet> pets =
        await (db.select(db.pets)..where(
              ($PetsTable t) => t.deletedAt.isNull() & t.sizeTier.isNull(),
            ))
            .get();
    int filled = 0;
    for (final Pet pet in pets) {
      final SizeTier? tier = resolveSizeTier(
        species: pet.species,
        breed: pet.breed,
        latestWeightKg: await _latestWeightKg(pet.id),
      );
      if (tier == null) continue;
      await (db.update(
        db.pets,
      )..where(($PetsTable t) => t.id.equals(pet.id))).write(
        PetsCompanion(
          sizeTier: Value(tier.storageValue),
          updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
        ),
      );
      filled++;
    }
    return filled;
  }

  /// 改档案。全量写回 —— 表单本来就是全字段的，

  /// 单只宠物的卡片数据（详情页用）。宠物不存在时给 null，由页面出空态。
  ///
  /// 复用 loadCards 而不是再写一遍查询：新鲜度阈值、单位、副标题的规则
  /// 只该有一份，复制一次迟早会分叉。
  Stream<PetCardData?> watchCard(String petId) async* {
    yield await loadCard(petId);
    await for (final Set<TableUpdate> _ in db.tableUpdates(
      TableUpdateQuery.onAllTables(<TableInfo<Table, dynamic>>[
        db.pets,
        db.weights,
        db.speciesProfiles,
      ]),
    )) {
      yield await loadCard(petId);
    }
  }

  Future<PetCardData?> loadCard(String petId) async {
    final List<PetCardData> all = await loadCards();
    for (final PetCardData c in all) {
      if (c.pet.id == petId) return c;
    }
    return null;
  }

  /// 单独做「改一个字段」会让空值语义变含糊（空串 vs 没改）。
  Future<void> updatePet({
    required String petId,
    required String name,
    required String species,
    String? breed,
    String? sex,
    DateTime? birthDate,
    DateTime? adoptedDate,
    required bool neutered,
    DateTime? neuteredAt,
    String? colorNote,
    String? chipId,
    String? allergies,
    String? medicalHistory,
    String? specialNotes,
    String? avatarPath,
  }) async {
    // 品种或物种改了，档位要跟着重算；表外品种按最近体重兜底。
    final SizeTier? tier = resolveSizeTier(
      species: species,
      breed: breed,
      latestWeightKg: await _latestWeightKg(petId),
    );
    await (db.update(
      db.pets,
    )..where(($PetsTable t) => t.id.equals(petId))).write(
      PetsCompanion(
        name: Value(name.trim()),
        species: Value(species),
        sizeTier: Value(tier?.storageValue),
        breed: Value(blankToNull(breed)),
        sex: Value(blankToNull(sex)),
        birthDate: Value(birthDate?.millisecondsSinceEpoch),
        adoptedDate: Value(adoptedDate?.millisecondsSinceEpoch),
        neutered: Value(neutered),
        neuteredAt: Value(neuteredAt?.millisecondsSinceEpoch),
        colorNote: Value(blankToNull(colorNote)),
        chipId: Value(blankToNull(chipId)),
        allergies: Value(blankToNull(allergies)),
        medicalHistory: Value(blankToNull(medicalHistory)),
        specialNotes: Value(blankToNull(specialNotes)),
        avatarPath: Value(blankToNull(avatarPath)),
        updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
      ),
    );
  }

  /// 软删。归档而不是物理删除 —— 健康档案一旦有了就诊记录，
  /// 硬删会让历史事件变成孤儿。
  Future<void> archivePet(String petId) async {
    await (db.update(
      db.pets,
    )..where(($PetsTable t) => t.id.equals(petId))).write(
      PetsCompanion(
        archived: const Value(true),
        deletedAt: Value(DateTime.now().millisecondsSinceEpoch),
        updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
      ),
    );
  }

  /// 彻底删除一只宠物的档案（软删）。
  ///
  /// 与 [archivePet] 的区别：归档是可逆的（`PetArchive.restorePet` 能把记录
  /// 原样找回来），删除是用户明确表示「这只宠物我不再记录了」。所以删除后
  /// 详情页、档案列表、首页、时间轴、日历、用药、体重、用品、周报、PDF
  /// 全都看不到它，**归档页也不会出现它** —— `archivedPets()` 只按
  /// `archived == true` 取，这里刻意不动 `archived`，删掉的档案没有「恢复」
  /// 这个出口。
  ///
  /// 为什么仍然写 `deleted_at` 而不是 `DELETE FROM`：
  /// 1. 同步端按 id 对齐，物理删会让对端以为「这条没有过」而重新推回来；
  /// 2. 十几张子表以 `pets.id` 作外键且 `PRAGMA foreign_keys = ON`，
  ///    物理删主表要么被拒、要么留下孤儿行；
  /// 3. 全仓读取点早已按 `deleted_at IS NULL` 过滤，软删就是既有的消失口径。
  ///
  /// 跟着消失的：体重、健康事件（连同附件行）、疫苗、驱虫、处方、用药、
  /// 给药记录、提醒计划与执行记录、每日记录、用品与补货记录、老年体检、
  /// 喂食计划。保留的：`species_profiles` / `redline_rules` / `food_items`
  /// 这些全局字典、别的宠物的任何数据；磁盘上的头像与附件文件也不删
  /// （备份仍会打包它们），只是 App 里再也引用不到。
  ///
  /// 事务末尾清掉所有指向这只宠物的 UiPrefs（首页选中的宠物、老年提示已读、
  /// 当日推送配额、用药页书签、被删剂量/计划的连击与降级状态），事务外请求
  /// 一次提醒重排 —— 否则系统里会留下永远不会再被确认的幽灵提醒。
  Future<void> deletePet(String petId, {DateTime? now}) async {
    final int nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;

    // 先把「提醒业务 id」要用到的行 id 取出来：连击/降级状态存在 UiPrefs 里，
    // 键名由 id 拼成（`dose:<id>` / `plan:<id>` / `feed:<id>`），子表一旦软删
    // 就再也拼不出这些键，只能在删之前取。
    final List<String> doseIds = <String>[
      for (final MedicationDose r in await (db.select(db.medicationDoses)..where(
            ($MedicationDosesTable t) =>
                t.petId.equals(petId) & t.deletedAt.isNull(),
          ))
        .get())
        r.id,
    ];
    final List<String> planIds = <String>[
      for (final Plan r in await (db.select(db.plans)..where(
            ($PlansTable t) => t.petId.equals(petId) & t.deletedAt.isNull(),
          ))
        .get())
        r.id,
    ];
    // 喂食计划（卡 f6392016，方案 C2(b)）：`feeding_plans` 的读路径已全部
    // 停用，数据搬进了 `plans`（kind = 'feed'）。原来这里那句
    // `db.select(db.feedingPlans)` 整段删掉 —— 迁移后它恒为空集，
    // 留着只会让人以为还有一条活着的读路径。
    // 迁移前的历史行连击键 `feed:<id>` 也不会漏：上面 planIds 里已经包含
    // 它们的计划 id，`feed:` 前缀在下面 businessIds 里单独拼。
    final List<String> feedPlanIds = <String>[
      for (final Plan r in await (db.select(db.plans)..where(
            ($PlansTable t) =>
                t.petId.equals(petId) &
                t.deletedAt.isNull() &
                t.kind.equals(PlanKind.feed),
          ))
        .get())
        r.id,
    ];
    final List<String> rxIds = <String>[
      for (final Prescription r in await (db.select(db.prescriptions)..where(
            ($PrescriptionsTable t) =>
                t.petId.equals(petId) & t.deletedAt.isNull(),
          ))
        .get())
        r.id,
    ];
    final List<String> supplyIds = <String>[
      for (final Supply r in await (db.select(db.supplies)..where(
            ($SuppliesTable t) => t.petId.equals(petId) & t.deletedAt.isNull(),
          ))
        .get())
        r.id,
    ];

    await db.transaction(() async {
      final Value<int> at = Value<int>(nowMs);

      // —— 简单子表：只写 deleted_at / updated_at ——
      await (db.update(db.weights)..where(
            ($WeightsTable t) => t.petId.equals(petId) & t.deletedAt.isNull(),
          ))
          .write(WeightsCompanion(deletedAt: at, updatedAt: at));
      await (db.update(db.healthEvents)..where(
            ($HealthEventsTable t) =>
                t.petId.equals(petId) & t.deletedAt.isNull(),
          ))
          .write(HealthEventsCompanion(deletedAt: at, updatedAt: at));
      await (db.update(db.attachments)..where(
            ($AttachmentsTable t) =>
                t.petId.equals(petId) & t.deletedAt.isNull(),
          ))
          .write(AttachmentsCompanion(deletedAt: at, updatedAt: at));
      await (db.update(db.vaccines)..where(
            ($VaccinesTable t) => t.petId.equals(petId) & t.deletedAt.isNull(),
          ))
          .write(VaccinesCompanion(deletedAt: at, updatedAt: at));
      await (db.update(db.dewormings)..where(
            ($DewormingsTable t) =>
                t.petId.equals(petId) & t.deletedAt.isNull(),
          ))
          .write(DewormingsCompanion(deletedAt: at, updatedAt: at));
      await (db.update(db.prescriptions)..where(
            ($PrescriptionsTable t) =>
                t.petId.equals(petId) & t.deletedAt.isNull(),
          ))
          .write(PrescriptionsCompanion(deletedAt: at, updatedAt: at));
      await (db.update(db.medicationDoses)..where(
            ($MedicationDosesTable t) =>
                t.petId.equals(petId) & t.deletedAt.isNull(),
          ))
          .write(MedicationDosesCompanion(deletedAt: at, updatedAt: at));
      await (db.update(db.planLogs)..where(
            ($PlanLogsTable t) =>
                t.petId.equals(petId) & t.deletedAt.isNull(),
          ))
          .write(PlanLogsCompanion(deletedAt: at, updatedAt: at));
      await (db.update(db.plans)..where(
            ($PlansTable t) => t.petId.equals(petId) & t.deletedAt.isNull(),
          ))
          .write(PlansCompanion(deletedAt: at, updatedAt: at));
      await (db.update(db.dailyLogs)..where(
            ($DailyLogsTable t) =>
                t.petId.equals(petId) & t.deletedAt.isNull(),
          ))
          .write(DailyLogsCompanion(deletedAt: at, updatedAt: at));
      await (db.update(db.supplies)..where(
            ($SuppliesTable t) => t.petId.equals(petId) & t.deletedAt.isNull(),
          ))
          .write(SuppliesCompanion(deletedAt: at, updatedAt: at));
      await (db.update(db.seniorCheckIns)..where(
            ($SeniorCheckInsTable t) =>
                t.petId.equals(petId) & t.deletedAt.isNull(),
          ))
          .write(SeniorCheckInsCompanion(deletedAt: at, updatedAt: at));
      // legacy 清理：`feeding_plans` 表已停用（数据搬进 `plans`，kind='feed'），
      // 全 App 只剩这一处写。留着它只为把「迁移前就存在、且没赶上迁移」的
      // 历史行一起软删 —— 删掉这段不会漏功能，只会让极少数行成为死数据。
      // 新逻辑不要再往这张表写任何东西。
      await (db.update(db.feedingPlans)..where(
            ($FeedingPlansTable t) =>
                t.petId.equals(petId) & t.deletedAt.isNull(),
          ))
          .write(FeedingPlansCompanion(deletedAt: at, updatedAt: at));

      // —— 用药：除了软删还要 active=false，否则任何漏了 deleted_at 判断的
      // 读取点（`MedicationRepository` 有几处只按 petId 取）仍会把它们当
      // 在用的药。与 deletePrescription 的处理保持一致。
      await (db.update(db.medications)..where(
            ($MedicationsTable t) =>
                t.petId.equals(petId) & t.deletedAt.isNull(),
          ))
          .write(
            MedicationsCompanion(
              deletedAt: at,
              active: const Value<bool>(false),
              updatedAt: at,
            ),
          );

      // —— 补货记录只挂 supply_id，没有 pet_id，按上面取到的用品 id 清 ——
      if (supplyIds.isNotEmpty) {
        await (db.update(db.supplyPurchases)..where(
              ($SupplyPurchasesTable t) =>
                  t.supplyId.isIn(supplyIds) & t.deletedAt.isNull(),
            ))
            .write(SupplyPurchasesCompanion(deletedAt: at, updatedAt: at));
      }

      // —— 档案本体 ——
      await (db.update(db.pets)..where(
            ($PetsTable t) => t.id.equals(petId) & t.deletedAt.isNull(),
          ))
          .write(PetsCompanion(deletedAt: at, updatedAt: at));

      // —— UiPrefs：指向这只宠物、或者指向它名下已删行的状态 ——
      await (db.delete(db.uiPrefs)..where(
            ($UiPrefsTable t) =>
                (t.key.equals('today.active_pet') & t.value.equals(petId)) |
                t.key.equals('senior.tip.$petId'),
          ))
          .go();
      // 当日推送配额按 `notify.cap.<petId>|<日期>` 一格一格存，只能按前缀清。
      await (db.delete(db.uiPrefs)..where(
            ($UiPrefsTable t) => t.key.like('notify.cap.$petId|%'),
          ))
          .go();
      // 用药页书签记的是「上次看的处方」，处方删了就不能留着。
      if (rxIds.isNotEmpty) {
        await (db.delete(db.uiPrefs)..where(
              ($UiPrefsTable t) =>
                  t.key.equals(_accentPrescriptionKey) &
                  t.value.isIn(rxIds),
            ))
            .go();
      }
      // 连击与降级状态按业务 id 存，删掉对应剂量/计划后这些键再没人能读到。
      final List<String> businessIds = <String>[
        for (final String id in doseIds) 'dose:$id',
        for (final String id in planIds) 'plan:$id',
        for (final String id in feedPlanIds) 'feed:$id',
      ];
      if (businessIds.isNotEmpty) {
        final List<String> staleKeys = <String>[
          for (final String b in businessIds) ...<String>[
            'notify.ignore.$b',
            'notify.degraded.$b',
          ],
        ];
        await (db.delete(db.uiPrefs)..where(
              ($UiPrefsTable t) => t.key.isIn(staleKeys),
            ))
            .go();
      }
    });

    // 事务外：重排系统提醒。不重排的话，这只宠物的剂量提醒、计划提醒、
    // 喂食提醒会留在系统通知队列里 —— 点了没入口、也永远不会再被确认，
    // 就是幽灵提醒。
    ReminderReschedule.request();
  }

  String _buildSubtitle(Pet pet, SpeciesProfile? profile) {
    final List<String> parts = <String>[];
    final String speciesName = profile?.displayName ?? pet.species;
    parts.add(
      pet.breed == null || pet.breed!.isEmpty ? speciesName : '${pet.breed}',
    );
    if (pet.sex != null && pet.sex!.isNotEmpty) parts.add(_sexLabel(pet.sex!));
    if (pet.birthDate != null) {
      final String age = _ageLabel(
        DateTime.fromMillisecondsSinceEpoch(pet.birthDate!),
        DateTime.now(),
      );
      if (age.isNotEmpty) parts.add(age);
    }
    if (pet.neutered == true) parts.add('已绝育');
    return parts.join(' · ');
  }

  String _sexLabel(String sex) => switch (sex) {
    'male' => '公',
    'female' => '母',
    _ => '性别未知',
  };

  /// 年龄按「X 岁 Y 月」显示，实现放在文件末尾的 ageLabelOf，供多处复用。
  String _ageLabel(DateTime birth, DateTime now) => ageLabelOf(birth, now);
}

/// 空串一律存 null —— 否则「未填写」和「填了个空」在库里是两种值，
/// 展示与判断都要写两遍。
String? blankToNull(String? s) {
  final String? v = s?.trim();
  return (v == null || v.isEmpty) ? null : v;
}

/// 归档（软删）宠物的找回入口。
///
/// 归档时同时写了 archived=true 与 deleted_at，列表就看不到它了；
/// 但**记录都还在**。没有这个出口，用户误点一下就再也找不回来，
/// 这在"数据归用户"的产品里是不能接受的。
extension PetArchive on PetRepository {
  Future<List<Pet>> archivedPets() async {
    final List<Pet> rows = await (db.select(db.pets)
          ..where(($PetsTable t) => t.archived.equals(true))
          ..orderBy(<OrderingTerm Function($PetsTable)>[
            ($PetsTable t) => OrderingTerm.desc(t.deletedAt),
          ]))
        .get();
    return rows;
  }

  Future<void> restorePet(String petId) async {
    await (db.update(db.pets)..where(($PetsTable t) => t.id.equals(petId))).write(
      PetsCompanion(
        archived: const Value(false),
        deletedAt: const Value(null),
        updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
      ),
    );
  }
}

/// 近 7 天概览：让"记了几天"这件事看得见。
///
/// 这一块是留存第二层的核心——用户每天记两笔，一周后要能看到
/// "这周平均喝了 90 mL、体重掉 60 g"，否则记录的价值永远是抽象的。
/// 全部现算，不落统计表：数据量小（一周几十行），多一张表就多一个对不上的机会。
class SevenDaySummary {
  const SevenDaySummary({
    required this.loggedDays,
    required this.waterAvgMl,
    required this.foodAvgG,
    required this.waterDays,
    required this.foodDays,
    required this.waterCountToday,
    required this.foodCountToday,
    required this.stoolCount,
    required this.weightDeltaG,
    required this.todayEntryCount,
    required this.hasAny,
  });

  /// 日均的分母是「该指标有记录的自然日数」（PRD v0.8 §10 B2 = DECIDED (a)）。
  ///
  /// 不是记录条数：一天喂 10 次、每次 20 mL 记成 10 条，按条数当分母会算出
  /// 日均 20 mL，把这一天的真实 200 mL 抹掉十分之九。也不是恒定的 7：没有
  /// 记录的空白日不该拉低日均（记了 3 天每天 60 mL，日均就是 60，不是 26）。
  /// 所以按 metric 分别数「出现过这个指标的自然日」。
  ///
  /// 「当天记了几次」是个独立的数，走 [waterCountToday] / [foodCountToday]，
  /// 跟日均并排显示 —— 用户既能看见节奏，也能看见今天有没有在记。
  final int waterDays;
  final int foodDays;

  /// 今天（统计时刻当天 0 点起）喝了 / 吃了几条记录。
  final int waterCountToday;
  final int foodCountToday;

  /// 这 7 天里有记录的天数（0~7），不分指标。
  final int loggedDays;
  final double? waterAvgMl;
  final double? foodAvgG;
  final int stoolCount;

  /// 近 7 天首末两次体重的差值，克。只有一个点或没有时为 null。
  final double? weightDeltaG;

  /// 今天（统计时刻当天 0 点起）记了几条日常记录 —— 「当日次数」。
  ///
  /// 分母改成 7 之后，日均不再随记录稀疏度跳，用户会想知道「今天到底记没记」，
  /// 这个字段就是给那句话用的。
  final int todayEntryCount;

  final bool hasAny;

  String get loggedDaysText => loggedDays == 0 ? '还没有记录' : '记了 $loggedDays 天';

  String get todayText =>
      todayEntryCount == 0 ? '今天还没记' : '今天记了 $todayEntryCount 次';

  /// 「日均 X · 今日 N 次」两段并排。
  ///
  /// 一个是节奏、一个是今天有没有在记，缺任一段用户都对不上账：
  /// 只有日均时，一天喂 10 次会以为「我家猫每天才喝 20 毫升」；
  /// 只有次数时，看不见这一周的走势。
  String get waterText {
    final double? v = waterAvgMl;
    if (v == null) return '今日未记录';
    final String avg = '日均 ${v.round()} mL';
    return waterCountToday == 0 ? '$avg · 今日未记' : '$avg · 今日 $waterCountToday 次';
  }

  String get foodText {
    final double? v = foodAvgG;
    if (v == null) return '今日未记录';
    final String avg = '日均 ${v.round()} g';
    return foodCountToday == 0 ? '$avg · 今日未记' : '$avg · 今日 $foodCountToday 次';
  }

  String? get stoolText => stoolCount == 0 ? null : '$stoolCount 次';

  String? get weightText {
    final double? d = weightDeltaG;
    if (d == null) return null;
    // 走全站口径：持平阈值 5 g、<100 g 用 g、否则 kg 两位。
    return formatWeightDeltaText(diffGrams: d, useGram: false, flatText: '持平');
  }
}

extension PetWeekly on PetRepository {
  Future<SevenDaySummary> weeklySummary(String petId, {DateTime? now}) async {
    final DateTime end = now ?? DateTime.now();
    final DateTime start = end.subtract(const Duration(days: 7));
    final int startMs = start.millisecondsSinceEpoch;

    final List<DailyLog> logs =
        await (db.select(db.dailyLogs)..where(
              ($DailyLogsTable t) =>
                  t.petId.equals(petId) &
                  t.deletedAt.isNull() &
                  t.occurredAt.isBiggerOrEqualValue(startMs),
            ))
            .get();

    final Set<int> days = <int>{};
    final Set<int> waterDayKeys = <int>{};
    final Set<int> foodDayKeys = <int>{};
    final int todayStart =
        DateTime(end.year, end.month, end.day).millisecondsSinceEpoch;
    int today = 0;
    double water = 0;
    int waterToday = 0;
    double food = 0;
    int foodToday = 0;
    int stool = 0;
    for (final DailyLog l in logs) {
      final DateTime t = DateTime.fromMillisecondsSinceEpoch(l.occurredAt);
      final int dayKey =
          DateTime(t.year, t.month, t.day).millisecondsSinceEpoch ~/ 86400000;
      days.add(dayKey);
      final bool isToday = l.occurredAt >= todayStart;
      if (isToday) today++;
      if (l.metric == 'water' && l.valueNum != null) {
        water += l.valueNum!;
        waterDayKeys.add(dayKey);
        if (isToday) waterToday++;
      }
      if (l.metric == 'food' && l.valueNum != null) {
        food += l.valueNum!;
        foodDayKeys.add(dayKey);
        if (isToday) foodToday++;
      }
      if (l.metric == 'stool') stool++;
    }

    final List<Weight> weights =
        await (db.select(db.weights)
              ..where(
                ($WeightsTable t) =>
                    t.petId.equals(petId) &
                    t.deletedAt.isNull() &
                    t.measuredAt.isBiggerOrEqualValue(startMs),
              )
              ..orderBy(<OrderingTerm Function($WeightsTable)>[
                ($WeightsTable t) => OrderingTerm.asc(t.measuredAt),
              ]))
            .get();

    double? delta;
    if (weights.length >= 2) {
      delta =
          weights.last.grams - weights.first.grams; // 首末两点，不取平均
    }

    return SevenDaySummary(
      loggedDays: days.length,
      waterAvgMl: waterDayKeys.isEmpty ? null : water / waterDayKeys.length,
      foodAvgG: foodDayKeys.isEmpty ? null : food / foodDayKeys.length,
      waterDays: waterDayKeys.length,
      foodDays: foodDayKeys.length,
      waterCountToday: waterToday,
      foodCountToday: foodToday,
      stoolCount: stool,
      weightDeltaG: delta,
      todayEntryCount: today,
      hasAny: logs.isNotEmpty || weights.isNotEmpty,
    );
  }
}

/// 年龄文案：「3 岁 2 月」/「8 月」/「12 天」/「刚出生」。
///
/// 放在顶层是因为主页顶部、档案卡、详情页都要用它 —— 三处各写一遍
/// 迟早在「按月进位」这种细节上对不齐。
String ageLabelOf(DateTime birth, DateTime now) {
  int months = (now.year - birth.year) * 12 + (now.month - birth.month);
  if (now.day < birth.day) months -= 1;
  if (months < 0) return '';
  if (months == 0) {
    final int days = now.difference(birth).inDays;
    return days <= 0 ? '刚出生' : '$days 天';
  }
  final int years = months ~/ 12;
  final int rest = months % 12;
  if (years == 0) return '$rest 月';
  return rest == 0 ? '$years 岁' : '$years 岁 $rest 月';
}
