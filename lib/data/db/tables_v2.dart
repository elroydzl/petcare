import 'package:drift/drift.dart';

import 'tables.dart';

/// 物种档案：驱动首页卡片集、体重精度、新鲜度阈值、护理模板。
///
/// 这张表存在的意义：新增一个物种不需要改代码，只要加一行数据。
class SpeciesProfiles extends Table {
  TextColumn get code =>
      text()(); // cat / dog / bird / rabbit / rodent / reptile / fish / other
  TextColumn get displayName => text()();
  TextColumn get weightUnit =>
      text().withDefault(const Constant('kg'))(); // kg | g
  IntColumn get weightFreshDays => integer().withDefault(const Constant(14))();
  IntColumn get weightStaleDays => integer().withDefault(const Constant(45))();
  BoolColumn get supportsEnergyFormula =>
      boolean().withDefault(const Constant(true))();
  TextColumn get dailyMetricsJson => text()();
  TextColumn get careTemplatesJson => text().nullable()();
  TextColumn get referenceCardsJson => text().nullable()();
  TextColumn get extraFieldsSchemaJson => text().nullable()();

  @override
  Set<Column> get primaryKey => {code};
}

/// 红线规则（从 assets/seed 导入到本地表，便于版本更新与离线使用）。
///
/// source_ref 不允许为空 —— 这条约束在表结构层面就立住，
/// 因为"说不出出处的规则"在医疗场景等于没有规则。
/// 行类改名：领域层的 RedlineRule 带行为方法，这里只是数据库行，两者不能同名。
@DataClassName('RedlineRuleRow')
class RedlineRules extends Table {
  TextColumn get ruleId => text()();
  TextColumn get species =>
      text()(); // cat / dog / bird / rabbit / rodent / reptile / *
  TextColumn get substance => text()();
  TextColumn get aliasesJson => text()();
  TextColumn get severity => text()(); // fatal | severe
  TextColumn get title => text()();
  TextColumn get body => text()();
  TextColumn get factsJson => text()();
  TextColumn get sourceRef => text()();
  TextColumn get ruleVersion => text()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {ruleId};
}

/// 食物/用品热量库。
///
/// 用户的核心痛点：每袋猫粮热量都不一样，换算千卡太麻烦。
/// 所以把"这袋是多少 kcal/100g"记一次，之后只按克喂、按克算。
class FoodItems extends Table with SyncableTable {
  TextColumn get name => text()();
  TextColumn get brand => text().nullable()();

  /// dry 干粮 / wet 湿粮罐头 / treat 零食 / milk 奶 / other
  TextColumn get category => text().withDefault(const Constant('dry'))();
  RealColumn get kcalPer100g => real().nullable()();
  RealColumn get packageGrams => real().nullable()();
  IntColumn get openedAt => integer().nullable()();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  TextColumn get note => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// 喂食计划：快照式保存计算时的体重与区间，
/// 之后体重变了只提示，不自动改已存计划（和处方同一原则）。
class FeedingPlans extends Table with SyncableTable {
  TextColumn get petId => text().references(Pets, #id)();
  TextColumn get foodItemId => text().nullable()();
  RealColumn get dailyGramsLow => real().nullable()();
  RealColumn get dailyGramsHigh => real().nullable()();
  RealColumn get kcalLow => real().nullable()();
  RealColumn get kcalHigh => real().nullable()();

  /// 用户偏好显示单位：gram | kcal
  TextColumn get displayUnit => text().withDefault(const Constant('gram'))();
  IntColumn get mealsPerDay => integer().withDefault(const Constant(2))();
  RealColumn get weightAtGrams => real().nullable()();
  RealColumn get factor => real().nullable()();
  IntColumn get calculatedAt => integer()();
  BoolColumn get active => boolean().withDefault(const Constant(true))();
  TextColumn get note => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// 键值偏好：单位切换、通知开关、上次选中的宠物等。
class UiPrefs extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

/// 应用元信息：schema 版本、seed 版本、上次备份时间等。
class AppMeta extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {key};
}

/// 本地埋点事件（PRD §7，2026-11-26 定稿口径）。
///
/// 只记「动作」，不记「内容」：这张表里没有任何一列能装下体重数字、药名、
/// 病史或用户填写的自由文本。需要区分「哪一项 / 哪一类」的少数事件，只存
/// 一个由代码固定枚举出来的维度值（如 `quick_record_used` 的 metric key），
/// 那是代码里的常量，不是用户输入。
///
/// 不上传、不同步、不接第三方统计 SDK：所以它既不是 [SyncableTable]
/// （没有 rev / syncStatus / clientId），也不参与备份合并的 rev 裁决 ——
/// 与 [SyncConflicts] 同一类「非同步表 + id 主键」。
///
/// 行类改名：领域层的 `AnalyticsEvent` 是那 14 个事件的枚举（带 wireName），
/// 这里只是数据库行，两者不能同名。
@DataClassName('AnalyticsEventRow')
class AnalyticsEvents extends Table {
  TextColumn get id => text()();

  /// 事件名。取值来自 `AnalyticsEvent.wireName` 的 14 个固定值。
  TextColumn get name => text()();

  /// 维度：只有需要区分「哪一项 / 哪一类」的事件才有值，其余留 NULL。
  TextColumn get dimension => text().nullable()();

  /// 发生时刻（毫秒时间戳）。北极星按本地自然日去重，所以只存时刻、不存日期。
  IntColumn get occurredAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

/// 同步冲突留痕。第一版不产生数据，但表先建好，
/// 免得将来加表要做一次"空表迁移"。
class SyncConflicts extends Table {
  TextColumn get id => text()();
  TextColumn get targetTable => text()();
  TextColumn get recordId => text()();
  TextColumn get localJson => text()();
  TextColumn get remoteJson => text()();
  IntColumn get createdAt => integer()();
  IntColumn get resolvedAt => integer().nullable()();
  TextColumn get resolution => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}
