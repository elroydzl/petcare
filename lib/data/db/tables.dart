import 'package:drift/drift.dart';

/// 所有业务表的公共列。云同步字段今天就埋进去，否则以后加要重建表。
///
/// 约定（见 docs/database-design.md §1）：
/// - id 用 UUIDv7 文本，设备本地生成，不依赖服务端自增
/// - 时间一律存 UTC 毫秒（INTEGER），显示时再转本地
/// - 删除用 deleted_at 软删，否则同步时无法传播"这条被删了"
/// - rev 每次写入 +1，供冲突检测用
mixin SyncableTable on Table {
  TextColumn get id => text()();
  TextColumn get ownerId => text().withDefault(const Constant('local'))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();
  TextColumn get syncStatus => text().withDefault(const Constant('local'))();
  IntColumn get rev => integer().withDefault(const Constant(1))();
  TextColumn get clientId => text().nullable()();
}

/// 宠物档案。物种用字符串编码，具体差异由 species_profiles 提供。
class Pets extends Table with SyncableTable {
  TextColumn get name => text()();
  TextColumn get species =>
      text()(); // cat/dog/bird/rabbit/rodent/reptile/fish/other
  TextColumn get breed => text().nullable()();
  TextColumn get sex => text().nullable()(); // male/female/unknown
  IntColumn get birthDate => integer().nullable()();
  IntColumn get adoptedDate => integer().nullable()();
  BoolColumn get neutered => boolean().withDefault(const Constant(false))();
  IntColumn get neuteredAt => integer().nullable()();
  TextColumn get avatarPath => text().nullable()();
  TextColumn get colorNote => text().nullable()();
  TextColumn get chipId => text().nullable()();
  TextColumn get allergies => text().nullable()();
  TextColumn get medicalHistory => text().nullable()();
  TextColumn get specialNotes => text().nullable()();
  TextColumn get extraJson => text().nullable()();
  BoolColumn get archived => boolean().withDefault(const Constant(false))();

  /// 体型档：tiny/small/medium/large/giant（PRD §10 A2）。
  ///
  /// 由内置品种表或最近一次体重自动推算，**界面不展示、不给用户选择**
  /// （业主 2026-11-22 拍板）。老档案迁移后为 NULL，由回填补齐。
  TextColumn get sizeTier => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// 体重记录。表的唯一职责是"时间 + 克数 + 来源"，不缓存派生值。
class Weights extends Table with SyncableTable {
  TextColumn get petId => text().references(Pets, #id)();
  RealColumn get grams => real()();
  IntColumn get measuredAt => integer()();
  TextColumn get source => text().withDefault(const Constant('manual'))();
  TextColumn get precisionUnit => text().withDefault(const Constant('kg'))();
  TextColumn get note => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// 健康事件时间轴。九类事件共用一张表，靠 type 区分。
class HealthEvents extends Table with SyncableTable {
  TextColumn get petId => text().references(Pets, #id)();
  TextColumn get type => text()();
  TextColumn get title => text()();
  IntColumn get occurredAt => integer()();
  TextColumn get hospital => text().nullable()();
  TextColumn get doctor => text().nullable()();
  TextColumn get detail => text().nullable()();
  TextColumn get resultText => text().nullable()();
  IntColumn get costCents => integer().nullable()();
  TextColumn get extraJson => text().nullable()();
  TextColumn get sourceTable => text().nullable()();
  TextColumn get sourceId => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// 附件。只存路径与元数据，二进制在文件系统里。
class Attachments extends Table with SyncableTable {
  TextColumn get petId => text().references(Pets, #id)();
  TextColumn get eventId => text().nullable()();
  TextColumn get kind => text().withDefault(const Constant('image'))();
  TextColumn get path => text()();
  TextColumn get mimeType => text().nullable()();
  IntColumn get byteSize => integer().nullable()();
  TextColumn get caption => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class Vaccines extends Table with SyncableTable {
  TextColumn get petId => text().references(Pets, #id)();
  TextColumn get name => text()();
  IntColumn get vaccinatedAt => integer()();
  TextColumn get hospital => text().nullable()();
  TextColumn get batchNo => text().nullable()();
  IntColumn get nextDueAt => integer().nullable()();
  TextColumn get reaction => text().nullable()();
  TextColumn get note => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class Dewormings extends Table with SyncableTable {
  TextColumn get petId => text().references(Pets, #id)();
  TextColumn get kind => text()(); // internal / external
  TextColumn get drugName => text()();
  IntColumn get usedAt => integer()();
  TextColumn get doseText => text().nullable()();
  RealColumn get weightAtGrams => real().nullable()();
  IntColumn get nextDueAt => integer().nullable()();
  TextColumn get note => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// 兽医处方。剂量辅助的唯一合法来源：没有处方就只做换算器，不做计划。
class Prescriptions extends Table with SyncableTable {
  TextColumn get petId => text().references(Pets, #id)();
  TextColumn get drugName => text()();
  TextColumn get doseBasis => text()(); // per_kg | per_time
  RealColumn get mgPerKg => real().nullable()();
  RealColumn get mgPerTime => real().nullable()();
  IntColumn get timesPerDay => integer().withDefault(const Constant(1))();
  RealColumn get strengthValue => real()();
  TextColumn get strengthUnit =>
      text()(); // mg_per_tablet|mg_per_ml|mg_per_sachet
  TextColumn get divisible => text().withDefault(const Constant('plain'))();
  RealColumn get maxDailyMg => real().nullable()();
  RealColumn get weightAtPrescriptionG => real().nullable()();
  TextColumn get hospital => text().nullable()();
  TextColumn get doctor => text().nullable()();
  IntColumn get startAt => integer()();
  IntColumn get endAt => integer().nullable()();
  TextColumn get sourceImagePath => text().nullable()();
  TextColumn get note => text().nullable()();

  // ---- v5：用药计划表单重设计（PRD v0.9 §12）新增列 ----
  //
  // 全部可空：老数据的这些列保持 NULL，走「按体重换算」老路径，
  // 新表单写入的处方才有值。迁移因此是纯前向兼容，不重写任何老行。

  /// 处方自己的重复规则，`daily` / `weekly:1,3,5` / `every:Nh`，由 DoseScheduler 读。
  ///
  /// 与 `plans.repeatRule` **同格式但不同宿主**：这里存处方自己的重复规则，
  /// 由 DoseScheduler 读；`plans.repeatRule` 存通用提醒的重复规则，两者不互相同步。
  /// 解析统一走 `features/reminders/domain/repeat_rule.dart`，不另写一套。
  TextColumn get repeatRule => text().nullable()();

  /// 用药模式：`once`（单次）/ `repeat`（重复）。NULL = 老数据。
  TextColumn get scheduleMode => text().nullable()();

  /// 用户填的单次剂量，单位见 [doseUnit]。
  ///
  /// 与 `mgPerKg` / `mgPerTime` 互斥：新表单只写这一列，
  /// 老的「按体重换算」处方只有 `mgPerKg` / `mgPerTime`。
  RealColumn get singleDoseValue => real().nullable()();

  /// 用户这次填的量是什么单位：mg / g / μg / ml / piece / capsule / sachet /
  /// drop / spray / patch / iu / time / other。
  ///
  /// 与 `strengthUnit` 语义不同，两者不可互相顶替：
  /// - `strengthUnit` 是**药品属性**（每片含多少 mg），老路径换算用
  /// - `doseUnit` 是**给药属性**（用户这次填的量以什么计），新路径展示用
  TextColumn get doseUnit => text().nullable()();

  /// 1 片 / 粒 / 袋合多少 mg。仅当 [doseUnit] 是片 / 粒 / 袋时有值。
  ///
  /// 有了它才能做「0.13 mg ÷ 1 mg/片 → 0.25 片」这类折算（PRD §12.8 第 8 条）。
  RealColumn get unitPerPiece => real().nullable()();

  /// 首剂时刻（毫秒时间戳的 JSON 数组），**仅 `scheduleMode == 'interval'` 有值**。
  ///
  /// 契约（消费方必读）：存的是 `[首剂毫秒]`，**数组长度恒为 1**，
  /// 不是「今天/未来所有给药时刻」的全量列表。DoseScheduler 负责从这一个首剂
  /// 出发、按 `repeatRule` 的 `every:Nh` 逐步展开出后续时刻 —— 展开是纯函数，
  /// 把可推导的东西写进库只会制造「库里的时刻表与规则不一致」这种新麻烦。
  ///
  /// 因此：**不要遍历这个数组当作给药计划**。要某一天的给药时刻，用首剂 +
  /// 规则现算；要「已经生成的行」，读 `medication_doses`。
  ///
  /// 「每天」「每周指定日」两种重复方式下为 NULL —— 那两种不定时刻，
  /// `medication_doses.scheduled_at` 取当天 00:00 作日期锚点（PRD §12.5）。
  TextColumn get doseTimesJson => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class Medications extends Table with SyncableTable {
  TextColumn get petId => text().references(Pets, #id)();
  TextColumn get name => text()();
  TextColumn get prescriptionId => text().nullable()();
  BoolColumn get active => boolean().withDefault(const Constant(true))();
  TextColumn get note => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// 每一次给药。唯一索引 (medication_id, scheduled_at) 用来做幂等，
/// 防止重复点"已给"生成两条记录。
class MedicationDoses extends Table with SyncableTable {
  TextColumn get medicationId => text().references(Medications, #id)();
  TextColumn get petId => text().references(Pets, #id)();
  TextColumn get prescriptionId => text().nullable()();
  IntColumn get scheduledAt => integer()();
  IntColumn get givenAt => integer().nullable()();
  RealColumn get plannedMg => real().nullable()();
  RealColumn get actualMg => real().nullable()();
  RealColumn get unitCount => real().nullable()();
  BoolColumn get isExtra => boolean().withDefault(const Constant(false))();
  BoolColumn get skipped => boolean().withDefault(const Constant(false))();
  TextColumn get note => text().nullable()();

  /// 幂等关键：同一计划时刻只能有一条给药记录。
  /// 用户连点两次"已给"不应该变成两次给药 —— 这是最危险的重复给药路径。
  @override
  List<String> get customConstraints => <String>[
    'UNIQUE (medication_id, scheduled_at)',
  ];

  @override
  Set<Column> get primaryKey => {id};
}

/// 计划（疫苗/驱虫/用药/复诊/体检/护理/自定义）。
class Plans extends Table with SyncableTable {
  TextColumn get petId => text().references(Pets, #id)();
  TextColumn get kind => text()();
  TextColumn get title => text()();
  IntColumn get nextDueAt => integer()();
  TextColumn get repeatRule => text().nullable()(); // 每周一三五 / 每 30 天 / 不重复
  IntColumn get advanceMinutes => integer().withDefault(const Constant(0))();
  BoolColumn get enabled => boolean().withDefault(const Constant(true))();
  IntColumn get ignoreStreak => integer().withDefault(const Constant(0))();
  IntColumn get lastDoneAt => integer().nullable()();

  /// 一天内的多个提醒时刻（FUT-004），存当天分钟数的 JSON 数组，见
  /// `features/reminders/domain/day_times.dart`。
  ///
  /// NULL / 空表示「一天只提醒一次」，走 [nextDueAt] + [repeatRule] 老路径。
  /// 有值时不替代 [repeatRule]，两者叠加：`daily` + `[480, 960]` 是
  /// 「每天 08:00 和 16:00 各提醒一次」。
  TextColumn get timesOfDayJson => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class PlanLogs extends Table with SyncableTable {
  TextColumn get planId => text().references(Plans, #id)();
  TextColumn get petId => text().references(Pets, #id)();
  IntColumn get happenedAt => integer()();
  TextColumn get action => text()(); // done / snooze / skip
  TextColumn get note => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// 日常记录长表：一个 metric 一行，避免为每个指标加一列。
class DailyLogs extends Table with SyncableTable {
  TextColumn get petId => text().references(Pets, #id)();
  TextColumn get metric => text()();
  IntColumn get occurredAt => integer()();
  RealColumn get valueNum => real().nullable()();
  TextColumn get valueEnum => text().nullable()();
  TextColumn get note => text().nullable()();
  /// 这条进食记录对应哪款粮（食品库里的一条）。为空表示只记了克数没选粮。
  TextColumn get foodItemId => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class Supplies extends Table with SyncableTable {
  TextColumn get petId => text().references(Pets, #id)();
  TextColumn get name => text()();
  TextColumn get category => text().withDefault(const Constant('other'))();
  RealColumn get totalUnits => real().nullable()();
  RealColumn get remainingUnits => real().nullable()();
  TextColumn get unitName => text().nullable()(); // 片 / mL / 袋 / g
  IntColumn get expireAt => integer().nullable()();

  /// 每天大概用掉多少单位（用户自己填，或按最近一次补货反推）。
  /// 没有它就算不出「还够用多久」，界面只能给一个剩余百分比。
  RealColumn get usagePerDay => real().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class SupplyPurchases extends Table with SyncableTable {
  TextColumn get supplyId => text().references(Supplies, #id)();
  IntColumn get purchasedAt => integer()();
  RealColumn get quantity => real().nullable()();
  IntColumn get priceCents => integer().nullable()();
  IntColumn get expireAt => integer().nullable()();
  BoolColumn get accounted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

/// 老年问卷的答案（FUT-001 口径③④，v8）。
///
/// 一行 = 一期问卷里的一个条目，不是一个条目只留最后一次：业主口径要求
/// 「趋势记录」，所以按 `takenAt` 分期存全量 —— 覆盖上次答案就把趋势抹掉了。
///
/// `itemKey` 对应 `senior_questionnaire.dart` 里的条目 key；**改 key 等于
/// 让历史断掉**，要改就新加 key，不要原地改名。
class SeniorCheckIns extends Table with SyncableTable {
  TextColumn get petId => text().references(Pets, #id)();

  /// `joint` / `cognitive`，见 CheckInKind.storage。
  TextColumn get kind => text()();

  /// 这一期的时刻（同一期所有条目共用一个值，靠它分组）。
  IntColumn get takenAt => integer()();

  TextColumn get itemKey => text()();

  /// 程度：0 正常 / 1 轻微困难 / 2 明显困难 / 3 做不到。
  IntColumn get level => integer()();

  TextColumn get note => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}
