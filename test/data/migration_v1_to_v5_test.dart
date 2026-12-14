import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/pets/data/pet_repository.dart';
import 'package:sqlite3/sqlite3.dart' as raw;

/// BUG-018 回归 + v5 用药计划表单新增六列：真实旧库文件 → 升级到 v5。
///
/// 不用 drift 快照机制（工程没配 `drift_dev schema` 步骤），改用手工构造：
/// 按 v1 的 14 张表 DDL 建一个真实 SQLite 文件（PRAGMA user_version=1），
/// 塞少量旧数据，再用 AppDatabase 打开 —— drift 读到 user_version 会走
/// onUpgrade 1→5，beforeOpen 里的 quick_check 也顺带被真实执行。
/// v2、v3、v4 起点同理：表结构对应、user_version 对应。
///
/// 断言按迁移结果从外到内：表齐全 → 关键列存在 → 旧数据保留 → 完整性。
///
/// v5 的关键约束：六列全部可空，老处方保持 NULL 继续走「按体重换算」老路径。
/// 所以这里除了断言列存在，还要断言**老处方的 NOT NULL 列一个没坏、
/// 新列全是 NULL** —— 迁移是唯一会丢用户处方数据的地方。

/// SyncableTable 公共列的 DDL 片段（对应 tables.dart 的 mixin 定义）。
const String _syncCols = '''
  id TEXT NOT NULL PRIMARY KEY,
  owner_id TEXT NOT NULL DEFAULT 'local',
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER NULL,
  sync_status TEXT NOT NULL DEFAULT 'local',
  rev INTEGER NOT NULL DEFAULT 1,
  client_id TEXT NULL
''';

/// v1 的 14 张表 DDL（不含 v3 的 usage_per_day、v4 的 food_item_id）。
const List<String> _v1Tables = <String>[
  "CREATE TABLE pets ($_syncCols, name TEXT NOT NULL, species TEXT NOT NULL, "
      "breed TEXT NULL, sex TEXT NULL, birth_date INTEGER NULL, adopted_date INTEGER NULL, "
      "neutered INTEGER NOT NULL DEFAULT 0, neutered_at INTEGER NULL, avatar_path TEXT NULL, "
      "color_note TEXT NULL, chip_id TEXT NULL, allergies TEXT NULL, medical_history TEXT NULL, "
      "special_notes TEXT NULL, extra_json TEXT NULL, archived INTEGER NOT NULL DEFAULT 0)",
  "CREATE TABLE weights ($_syncCols, pet_id TEXT NOT NULL REFERENCES pets (id), "
      "grams REAL NOT NULL, measured_at INTEGER NOT NULL, source TEXT NOT NULL DEFAULT 'manual', "
      "precision_unit TEXT NOT NULL DEFAULT 'kg', note TEXT NULL)",
  "CREATE TABLE health_events ($_syncCols, pet_id TEXT NOT NULL REFERENCES pets (id), "
      "type TEXT NOT NULL, title TEXT NOT NULL, occurred_at INTEGER NOT NULL, hospital TEXT NULL, "
      "doctor TEXT NULL, detail TEXT NULL, result_text TEXT NULL, cost_cents INTEGER NULL, "
      "extra_json TEXT NULL, source_table TEXT NULL, source_id TEXT NULL)",
  "CREATE TABLE attachments ($_syncCols, pet_id TEXT NOT NULL REFERENCES pets (id), "
      "event_id TEXT NULL, kind TEXT NOT NULL DEFAULT 'image', path TEXT NOT NULL, "
      "mime_type TEXT NULL, byte_size INTEGER NULL, caption TEXT NULL)",
  "CREATE TABLE vaccines ($_syncCols, pet_id TEXT NOT NULL REFERENCES pets (id), "
      "name TEXT NOT NULL, vaccinated_at INTEGER NOT NULL, hospital TEXT NULL, batch_no TEXT NULL, "
      "next_due_at INTEGER NULL, reaction TEXT NULL, note TEXT NULL)",
  "CREATE TABLE dewormings ($_syncCols, pet_id TEXT NOT NULL REFERENCES pets (id), "
      "kind TEXT NOT NULL, drug_name TEXT NOT NULL, used_at INTEGER NOT NULL, dose_text TEXT NULL, "
      "weight_at_grams REAL NULL, next_due_at INTEGER NULL, note TEXT NULL)",
  "CREATE TABLE prescriptions ($_syncCols, pet_id TEXT NOT NULL REFERENCES pets (id), "
      "drug_name TEXT NOT NULL, dose_basis TEXT NOT NULL, mg_per_kg REAL NULL, mg_per_time REAL NULL, "
      "times_per_day INTEGER NOT NULL DEFAULT 1, strength_value REAL NOT NULL, "
      "strength_unit TEXT NOT NULL, divisible TEXT NOT NULL DEFAULT 'plain', max_daily_mg REAL NULL, "
      "weight_at_prescription_g REAL NULL, hospital TEXT NULL, doctor TEXT NULL, "
      "start_at INTEGER NOT NULL, end_at INTEGER NULL, source_image_path TEXT NULL, note TEXT NULL)",
  "CREATE TABLE medications ($_syncCols, pet_id TEXT NOT NULL REFERENCES pets (id), "
      "name TEXT NOT NULL, prescription_id TEXT NULL, active INTEGER NOT NULL DEFAULT 1, note TEXT NULL)",
  "CREATE TABLE medication_doses ($_syncCols, medication_id TEXT NOT NULL REFERENCES medications (id), "
      "pet_id TEXT NOT NULL REFERENCES pets (id), prescription_id TEXT NULL, scheduled_at INTEGER NOT NULL, "
      "given_at INTEGER NULL, planned_mg REAL NULL, actual_mg REAL NULL, unit_count REAL NULL, "
      "is_extra INTEGER NOT NULL DEFAULT 0, skipped INTEGER NOT NULL DEFAULT 0, note TEXT NULL, "
      "UNIQUE (medication_id, scheduled_at))",
  "CREATE TABLE plans ($_syncCols, pet_id TEXT NOT NULL REFERENCES pets (id), kind TEXT NOT NULL, "
      "title TEXT NOT NULL, next_due_at INTEGER NOT NULL, repeat_rule TEXT NULL, "
      "advance_minutes INTEGER NOT NULL DEFAULT 0, enabled INTEGER NOT NULL DEFAULT 1, "
      "ignore_streak INTEGER NOT NULL DEFAULT 0, last_done_at INTEGER NULL)",
  "CREATE TABLE plan_logs ($_syncCols, plan_id TEXT NOT NULL REFERENCES plans (id), "
      "pet_id TEXT NOT NULL REFERENCES pets (id), happened_at INTEGER NOT NULL, action TEXT NOT NULL, "
      "note TEXT NULL)",
  "CREATE TABLE daily_logs ($_syncCols, pet_id TEXT NOT NULL REFERENCES pets (id), "
      "metric TEXT NOT NULL, occurred_at INTEGER NOT NULL, value_num REAL NULL, value_enum TEXT NULL, "
      "note TEXT NULL)",
  "CREATE TABLE supplies ($_syncCols, pet_id TEXT NOT NULL REFERENCES pets (id), name TEXT NOT NULL, "
      "category TEXT NOT NULL DEFAULT 'other', total_units REAL NULL, remaining_units REAL NULL, "
      "unit_name TEXT NULL, expire_at INTEGER NULL)",
  "CREATE TABLE supply_purchases ($_syncCols, supply_id TEXT NOT NULL REFERENCES supplies (id), "
      "purchased_at INTEGER NOT NULL, quantity REAL NULL, price_cents INTEGER NULL, "
      "expire_at INTEGER NULL, accounted INTEGER NOT NULL DEFAULT 0)",
];

/// v2 新增的 7 张表。
const List<String> _v2Tables = <String>[
  "CREATE TABLE species_profiles (code TEXT NOT NULL PRIMARY KEY, display_name TEXT NOT NULL, "
      "weight_unit TEXT NOT NULL DEFAULT 'kg', weight_fresh_days INTEGER NOT NULL DEFAULT 14, "
      "weight_stale_days INTEGER NOT NULL DEFAULT 45, supports_energy_formula INTEGER NOT NULL DEFAULT 1, "
      "daily_metrics_json TEXT NOT NULL, care_templates_json TEXT NULL, reference_cards_json TEXT NULL, "
      "extra_fields_schema_json TEXT NULL)",
  "CREATE TABLE redline_rules (rule_id TEXT NOT NULL PRIMARY KEY, species TEXT NOT NULL, "
      "substance TEXT NOT NULL, aliases_json TEXT NOT NULL, severity TEXT NOT NULL, title TEXT NOT NULL, "
      "body TEXT NOT NULL, facts_json TEXT NOT NULL, source_ref TEXT NOT NULL, rule_version TEXT NOT NULL, "
      "updated_at INTEGER NOT NULL)",
  "CREATE TABLE food_items ($_syncCols, name TEXT NOT NULL, brand TEXT NULL, "
      "category TEXT NOT NULL DEFAULT 'dry', kcal_per_100g REAL NULL, package_grams REAL NULL, "
      "opened_at INTEGER NULL, is_active INTEGER NOT NULL DEFAULT 1, note TEXT NULL)",
  "CREATE TABLE feeding_plans ($_syncCols, pet_id TEXT NOT NULL REFERENCES pets (id), "
      "food_item_id TEXT NULL, daily_grams_low REAL NULL, daily_grams_high REAL NULL, "
      "kcal_low REAL NULL, kcal_high REAL NULL, display_unit TEXT NOT NULL DEFAULT 'gram', "
      "meals_per_day INTEGER NOT NULL DEFAULT 2, weight_at_grams REAL NULL, factor REAL NULL, "
      "calculated_at INTEGER NOT NULL, active INTEGER NOT NULL DEFAULT 1, note TEXT NULL)",
  "CREATE TABLE ui_prefs (key TEXT NOT NULL PRIMARY KEY, value TEXT NOT NULL)",
  "CREATE TABLE app_meta (key TEXT NOT NULL PRIMARY KEY, value TEXT NOT NULL, "
      "updated_at INTEGER NOT NULL)",
  "CREATE TABLE sync_conflicts (id TEXT NOT NULL PRIMARY KEY, target_table TEXT NOT NULL, "
      "record_id TEXT NOT NULL, local_json TEXT NOT NULL, remote_json TEXT NOT NULL, "
      "created_at INTEGER NOT NULL, resolved_at INTEGER NULL, resolution TEXT NULL)",
];

/// v3：v2 + supplies.usage_per_day。
const String _v3Column = 'ALTER TABLE supplies ADD COLUMN usage_per_day REAL NULL';

/// v4：v3 + daily_logs.food_item_id。
const String _v4Column = 'ALTER TABLE daily_logs ADD COLUMN food_item_id TEXT NULL';

/// v5：v4 + prescriptions 六列（PRD v0.9 §12 用药计划表单重设计）。
///
/// 与 `app_database.dart` 的 `if (from < 5)` 分支逐列对应，
/// 任何一列对不上（类型、可空性）这里就会先炸。
const List<String> _v5Columns = <String>[
  'ALTER TABLE prescriptions ADD COLUMN repeat_rule TEXT NULL',
  'ALTER TABLE prescriptions ADD COLUMN schedule_mode TEXT NULL',
  'ALTER TABLE prescriptions ADD COLUMN single_dose_value REAL NULL',
  'ALTER TABLE prescriptions ADD COLUMN dose_unit TEXT NULL',
  'ALTER TABLE prescriptions ADD COLUMN unit_per_piece REAL NULL',
  'ALTER TABLE prescriptions ADD COLUMN dose_times_json TEXT NULL',
];

/// v8：v7 + senior_check_ins（老年问卷答案）。
const List<String> _v8Tables = <String>[
  "CREATE TABLE senior_check_ins ($_syncCols, "
      "pet_id TEXT NOT NULL REFERENCES pets (id), kind TEXT NOT NULL, "
      "taken_at INTEGER NOT NULL, item_key TEXT NOT NULL, level INTEGER NOT NULL, "
      "note TEXT NULL)",
];

/// v9：v8 + analytics_events（本地埋点，非同步表、无 rev 触发器）。
const List<String> _v9Tables = <String>[
  "CREATE TABLE analytics_events (id TEXT NOT NULL PRIMARY KEY, "
      "name TEXT NOT NULL, dimension TEXT NULL, occurred_at INTEGER NOT NULL)",
];

/// v6 起的 16 个 rev 自增触发器（与 `AppDatabase._revTables` 去掉
/// `senior_check_ins` 后一一对应；那张表 v8 才出现，单独处理）。
///
/// v6 及以上的旧库本来就带着这些触发器，所以 `buildOldDatabase` 要照着建；
/// 否则「v8 旧库升 v9 后触发器还是 17 个」这条断言会拿到 0，
/// 变成测测试脚手架而不是测迁移。
const List<String> _v6RevTables = <String>[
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
  'food_items',
  'feeding_plans',
];

const int _t1 = 1700000000000; // 固定旧时间戳，避免测试依赖 now
const int _t2 = 1700000100000;

/// 当前 `AppDatabase.schemaVersion`。迁移用例用它做**精确**版本断言：
/// 老库升上来必须一次到位，`>=` 那种写法分不清「停在中间版本」和「升完」。
/// 加新 schema 版本时同步改这里 —— 忘了改，迁移用例会立刻红。
const int kCurrentSchemaVersion = 10;

void main() {
  /// 在临时目录里建一个指定版本的旧库文件，塞少量旧数据后关闭。
  /// 返回库文件路径；调用方负责用 AppDatabase 重新打开触发迁移。
  Future<File> buildOldDatabase({
    required int userVersion,
    String? petName,
  }) async {
    final Directory dir = await Directory.systemTemp.createTemp('petcare_mig');
    addTearDown(() => dir.delete(recursive: true));
    final File file = File('${dir.path}${Platform.pathSeparator}petcare.sqlite');

    final raw.Database raw_ = raw.sqlite3.open(file.path);
    try {
      raw_.execute('PRAGMA foreign_keys = OFF');
      raw_.execute('BEGIN');
      for (final String ddl in _v1Tables) {
        raw_.execute(ddl);
      }
      if (userVersion >= 2) {
        for (final String ddl in _v2Tables) {
          raw_.execute(ddl);
        }
      }
      if (userVersion >= 3) {
        raw_.execute(_v3Column);
      }
      if (userVersion >= 4) {
        raw_.execute(_v4Column);
      }
      if (userVersion >= 5) {
        for (final String ddl in _v5Columns) {
          raw_.execute(ddl);
        }
      }
      if (userVersion >= 7) {
        // v7 的 pets.size_tier（可空，老库升级时由 addColumn 加、这里手工补上）。
        raw_.execute('ALTER TABLE pets ADD COLUMN size_tier TEXT');
      }
      if (userVersion >= 8) {
        // v8 的 senior_check_ins（v9 起点必须带着它，否则测不到 v9 那条分支）。
        for (final String ddl in _v8Tables) {
          raw_.execute(ddl);
        }
      }
      if (userVersion >= 9) {
        // v9 的 analytics_events（v10 起点必须带着它，否则测不到 v10 那条分支）。
        for (final String ddl in _v9Tables) {
          raw_.execute(ddl);
        }
      }
      if (userVersion >= 6) {
        // 真实 v6+ 旧库带 rev 自增触发器，这里照着建（senior_check_ins 要 v8 才有）。
        final List<String> revTables = <String>[
          ..._v6RevTables,
          if (userVersion >= 8) 'senior_check_ins',
        ];
        for (final String table in revTables) {
          raw_.execute(
            'CREATE TRIGGER ${table}_rev_bump AFTER UPDATE ON $table '
            'WHEN NEW.rev = OLD.rev '
            'BEGIN UPDATE $table SET rev = OLD.rev + 1 WHERE id = NEW.id; END',
          );
        }
      }
      raw_.execute('COMMIT');
      raw_.execute('PRAGMA user_version = $userVersion');

      // 塞旧数据：一只宠物带体重/剂量/计划/用品/进食记录（起点越老塞得越多）。
      raw_.execute(
        "INSERT INTO pets (id, created_at, updated_at, name, species, neutered) "
        "VALUES ('pet-1', $_t1, $_t1, '$petName', 'cat', 1)",
      );
      raw_.execute(
        "INSERT INTO weights (id, created_at, updated_at, pet_id, grams, measured_at) "
        "VALUES ('w-1', $_t1, $_t1, 'pet-1', 4200.0, $_t1)",
      );
      raw_.execute(
        "INSERT INTO medications (id, created_at, updated_at, pet_id, name) "
        "VALUES ('med-1', $_t1, $_t1, 'pet-1', '驱虫药')",
      );
      // v5 专门要验的一条：老处方（只有「按体重换算」字段）迁上来之后
      // 17 个老列一个不动，新加的六列全是 NULL。
      raw_.execute(
        "INSERT INTO prescriptions (id, created_at, updated_at, pet_id, drug_name, "
        "dose_basis, mg_per_kg, times_per_day, strength_value, strength_unit, divisible, "
        "max_daily_mg, weight_at_prescription_g, hospital, doctor, start_at) "
        "VALUES ('rx-1', $_t1, $_t1, 'pet-1', '匹莫苯丹', 'per_kg', 0.25, 2, 1.25, "
        "'mg_per_tablet', 'scored', 5.0, 4200.0, '安安宠物医院', '李医生', $_t1)",
      );
      raw_.execute(
        "INSERT INTO medication_doses (id, created_at, updated_at, medication_id, pet_id, "
        "scheduled_at, planned_mg) VALUES ('dose-1', $_t1, $_t1, 'med-1', 'pet-1', $_t1, 12.5)",
      );
      raw_.execute(
        "INSERT INTO plans (id, created_at, updated_at, pet_id, kind, title, next_due_at) "
        "VALUES ('plan-1', $_t1, $_t1, 'pet-1', 'vaccine', '狂犬疫苗', $_t2)",
      );
      raw_.execute(
        "INSERT INTO daily_logs (id, created_at, updated_at, pet_id, metric, occurred_at, value_num) "
        "VALUES ('log-1', $_t1, $_t1, 'pet-1', 'food_grams', $_t1, 60.0)",
      );
      raw_.execute(
        "INSERT INTO supplies (id, created_at, updated_at, pet_id, name, total_units) "
        "VALUES ('sup-1', $_t1, $_t1, 'pet-1', '猫砂', 7000.0)",
      );
      if (userVersion >= 2) {
        raw_.execute(
          "INSERT INTO food_items (id, created_at, updated_at, name, kcal_per_100g) "
          "VALUES ('food-1', $_t1, $_t1, '成猫粮', 380.0)",
        );
        raw_.execute(
          "INSERT INTO ui_prefs (key, value) VALUES ('weight.unit', 'kg')",
        );
        raw_.execute(
          "INSERT INTO app_meta (key, value, updated_at) VALUES ('seed.version', '1', $_t1)",
        );
      }
    } finally {
      raw_.close();
    }
    return file;
  }

  /// 用 AppDatabase 打开旧库文件触发迁移，返回打开后的库。
  /// 用同步 NativeDatabase（测试内直接跑，避免后台 isolate 生命周期问题）。
  Future<AppDatabase> migrate(File file) async {
    final AppDatabase db = AppDatabase(NativeDatabase(file));
    // 打开即触发 onUpgrade + beforeOpen（quick_check），任何一步坏掉都会抛。
    await db.customSelect('SELECT 1').get();
    return db;
  }

  /// 断言 21 张表齐全。
  Future<Set<String>> tableNames(AppDatabase db) async {
    final List<QueryRow> rows = await db.customSelect(
      "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'",
    ).get();
    return rows.map((QueryRow r) => r.data['name'] as String).toSet();
  }

  /// 断言某表有某列。
  Future<void> expectColumn(AppDatabase db, String table, String column) async {
    final List<QueryRow> rows = await db
        .customSelect('PRAGMA table_info($table)')
        .get();
    final Set<String> cols = rows
        .map((QueryRow r) => r.data['name'] as String)
        .toSet();
    expect(cols, contains(column), reason: '$table 应有列 $column');
  }

  /// 断言 quick_check 通过（beforeOpen 已跑过一次，这里再显式断言一次）。
  Future<void> expectQuickCheckOk(AppDatabase db) async {
    final List<QueryRow> rows = await db.customSelect('PRAGMA quick_check').get();
    expect(rows.first.data.values.first, 'ok');
  }

  const Set<String> allTables = <String>{
    // v1
    'pets', 'weights', 'health_events', 'attachments', 'vaccines',
    'dewormings', 'prescriptions', 'medications', 'medication_doses',
    'plans', 'plan_logs', 'daily_logs', 'supplies', 'supply_purchases',
    // v2
    'species_profiles', 'redline_rules', 'food_items', 'feeding_plans',
    'ui_prefs', 'app_meta', 'sync_conflicts',
    // v8
    'senior_check_ins',
    // v9
    'analytics_events',
  };

  Future<void> expectOldDataKept(AppDatabase db) async {
    final List<QueryRow> pet =
        await db.customSelect("SELECT name, neutered FROM pets WHERE id='pet-1'").get();
    expect(pet, hasLength(1));
    expect(pet.first.data['name'], isNotNull);
    expect(pet.first.data['neutered'], 1);

    final List<QueryRow> weight =
        await db.customSelect("SELECT grams FROM weights WHERE id='w-1'").get();
    expect(weight.first.data['grams'], 4200.0);

    final List<QueryRow> dose = await db
        .customSelect("SELECT planned_mg FROM medication_doses WHERE id='dose-1'")
        .get();
    expect(dose.first.data['planned_mg'], 12.5);

    final List<QueryRow> plan = await db
        .customSelect("SELECT title FROM plans WHERE id='plan-1'")
        .get();
    expect(plan.first.data['title'], '狂犬疫苗');

    final List<QueryRow> log = await db
        .customSelect("SELECT value_num FROM daily_logs WHERE id='log-1'")
        .get();
    expect(log.first.data['value_num'], 60.0);

    final List<QueryRow> supply = await db
        .customSelect("SELECT total_units FROM supplies WHERE id='sup-1'")
        .get();
    expect(supply.first.data['total_units'], 7000.0);
  }

  /// 断言 v5 的六列都在 `prescriptions` 上。
  Future<void> expectV5Columns(AppDatabase db) async {
    for (final String col in <String>[
      'repeat_rule',
      'schedule_mode',
      'single_dose_value',
      'dose_unit',
      'unit_per_piece',
      'dose_times_json',
    ]) {
      await expectColumn(db, 'prescriptions', col);
    }
  }

  /// 断言老处方 17 个原列一个没坏，六个新列全是 NULL。
  ///
  /// 这是本文件最重要的一条：迁移会碰 `prescriptions` 表，
  /// 一旦 ALTER 写错（错表、错类型、加了 NOT NULL 默认值），
  /// 用户已有的处方会静默变成不可读或被填充成假值。
  Future<void> expectOldPrescriptionIntact(AppDatabase db) async {
    final List<QueryRow> rx = await db.customSelect(
      "SELECT drug_name, dose_basis, mg_per_kg, mg_per_time, times_per_day, "
      "strength_value, strength_unit, divisible, max_daily_mg, "
      "weight_at_prescription_g, hospital, doctor, start_at, end_at, "
      "repeat_rule, schedule_mode, single_dose_value, dose_unit, "
      "unit_per_piece, dose_times_json "
      "FROM prescriptions WHERE id='rx-1'",
    ).get();
    expect(rx, hasLength(1), reason: '老处方不能丢');

    final Map<String, Object?> r = rx.first.data;
    // 原列：值与插入时一致。
    expect(r['drug_name'], '匹莫苯丹');
    expect(r['dose_basis'], 'per_kg');
    expect(r['mg_per_kg'], 0.25);
    expect(r['mg_per_time'], isNull);
    expect(r['times_per_day'], 2);
    expect(r['strength_value'], 1.25);
    expect(r['strength_unit'], 'mg_per_tablet');
    expect(r['divisible'], 'scored');
    expect(r['max_daily_mg'], 5.0);
    expect(r['weight_at_prescription_g'], 4200.0);
    expect(r['hospital'], '安安宠物医院');
    expect(r['doctor'], '李医生');
    expect(r['start_at'], _t1);
    expect(r['end_at'], isNull);

    // 新列：全部 NULL —— 老处方继续走「按体重换算」老路径。
    expect(r['repeat_rule'], isNull);
    expect(r['schedule_mode'], isNull);
    expect(r['single_dose_value'], isNull);
    expect(r['dose_unit'], isNull);
    expect(r['unit_per_piece'], isNull);
    expect(r['dose_times_json'], isNull);
  }

  group('v1 → v5（BUG-018 + §12 新六列）', () {
    late AppDatabase db;

    setUp(() async {});

    test('真实 v1 旧库升级：22 表齐全、v3/v4/v5 新列存在、旧数据保留、quick_check 通过', () async {
      final File file = await buildOldDatabase(userVersion: 1, petName: '阿橘');
      db = await migrate(file);

      expect(await tableNames(db), allTables);
      await expectColumn(db, 'supplies', 'usage_per_day');
      await expectColumn(db, 'daily_logs', 'food_item_id');
      await expectV5Columns(db);
      await expectOldDataKept(db);
      await expectOldPrescriptionIntact(db);
      await expectQuickCheckOk(db);
      await db.close();
    });

    test('升级后新列允许读写（老行保持 NULL）', () async {
      final File file = await buildOldDatabase(userVersion: 1, petName: '小白');
      db = await migrate(file);

      await db.customStatement(
        "UPDATE supplies SET usage_per_day = 100.0 WHERE id = 'sup-1'",
      );
      final List<QueryRow> row = await db
          .customSelect("SELECT usage_per_day FROM supplies WHERE id='sup-1'")
          .get();
      expect(row.first.data['usage_per_day'], 100.0);

      await db.customStatement(
        "UPDATE daily_logs SET food_item_id = 'food-1' WHERE id = 'log-1'",
      );
      final List<QueryRow> row2 = await db
          .customSelect("SELECT food_item_id FROM daily_logs WHERE id='log-1'")
          .get();
      expect(row2.first.data['food_item_id'], 'food-1');
      await db.close();
    });
  });

  group('v2 → v5', () {
    test('真实 v2 旧库升级：七张 v2 表已有数据也保留，v3/v4/v5 列补齐', () async {
      final File file = await buildOldDatabase(userVersion: 2, petName: '阿黄');
      final AppDatabase db = await migrate(file);

      expect(await tableNames(db), allTables);
      await expectColumn(db, 'supplies', 'usage_per_day');
      await expectColumn(db, 'daily_logs', 'food_item_id');
      await expectV5Columns(db);

      // v2 期旧数据保留。
      final List<QueryRow> food =
          await db.customSelect("SELECT name FROM food_items WHERE id='food-1'").get();
      expect(food.first.data['name'], '成猫粮');
      final List<QueryRow> pref =
          await db.customSelect("SELECT value FROM ui_prefs WHERE key='weight.unit'").get();
      expect(pref.first.data['value'], 'kg');
      final List<QueryRow> meta =
          await db.customSelect("SELECT value FROM app_meta WHERE key='seed.version'").get();
      expect(meta.first.data['value'], '1');

      await expectOldDataKept(db);
      await expectOldPrescriptionIntact(db);
      await expectQuickCheckOk(db);
      await db.close();
    });
  });

  group('v3 → v5', () {
    test('真实 v3 旧库升级：usage_per_day 已有数据不动，只补 food_item_id 与 §12 六列', () async {
      final File file = await buildOldDatabase(userVersion: 3, petName: '阿黑');
      // v3 起点：supplies.usage_per_day 已有值。
      final raw.Database raw_ = raw.sqlite3.open(file.path);
      raw_.execute("UPDATE supplies SET usage_per_day = 50.0 WHERE id = 'sup-1'");
      raw_.close();

      final AppDatabase db = await migrate(file);

      expect(await tableNames(db), allTables);
      await expectColumn(db, 'daily_logs', 'food_item_id');
      await expectV5Columns(db);

      final List<QueryRow> usage = await db
          .customSelect("SELECT usage_per_day FROM supplies WHERE id='sup-1'")
          .get();
      expect(usage.first.data['usage_per_day'], 50.0);

      await expectOldDataKept(db);
      await expectOldPrescriptionIntact(db);
      await expectQuickCheckOk(db);
      await db.close();
    });
  });

  group('v4 → v5（§12 用药计划表单，只加列不动数据）', () {
    test('真实 v4 旧库升级：老处方 17 列原样保留，六列新列补上且为 NULL', () async {
      final File file = await buildOldDatabase(userVersion: 4, petName: '阿花');
      // v4 起点：v3 的 supplies.usage_per_day 与 v4 的 daily_logs.food_item_id 都已有值。
      final raw.Database raw_ = raw.sqlite3.open(file.path);
      raw_.execute("UPDATE supplies SET usage_per_day = 50.0 WHERE id = 'sup-1'");
      raw_.execute("UPDATE daily_logs SET food_item_id = 'food-v4' WHERE id = 'log-1'");
      raw_.close();

      final AppDatabase db = await migrate(file);

      expect(await tableNames(db), allTables);
      await expectV5Columns(db);
      await expectOldPrescriptionIntact(db);
      await expectOldDataKept(db);

      // v4 已有值不被 v5 覆盖。
      final List<QueryRow> usage = await db
          .customSelect("SELECT usage_per_day FROM supplies WHERE id='sup-1'")
          .get();
      expect(usage.first.data['usage_per_day'], 50.0);
      final List<QueryRow> food = await db
          .customSelect("SELECT food_item_id FROM daily_logs WHERE id='log-1'")
          .get();
      expect(food.first.data['food_item_id'], 'food-v4');

      await expectQuickCheckOk(db);
      await db.close();
    });

    test('v5 新列可写可读：新表单路径能把六列填满，老行仍为 NULL', () async {
      final File file = await buildOldDatabase(userVersion: 4, petName: '阿灰');
      final AppDatabase db = await migrate(file);

      // 模拟新表单写入一条「每隔 8 小时」的处方。
      await db.customStatement(
        "UPDATE prescriptions SET repeat_rule = 'every:8h', schedule_mode = 'repeat', "
        "single_dose_value = 0.13, dose_unit = 'piece', unit_per_piece = 1.0, "
        "dose_times_json = '[1700000000000,1700028800000]' WHERE id = 'rx-1'",
      );
      final List<QueryRow> row = await db.customSelect(
        "SELECT repeat_rule, schedule_mode, single_dose_value, dose_unit, "
        "unit_per_piece, dose_times_json FROM prescriptions WHERE id='rx-1'",
      ).get();
      final Map<String, Object?> r = row.first.data;
      expect(r['repeat_rule'], 'every:8h');
      expect(r['schedule_mode'], 'repeat');
      expect(r['single_dose_value'], 0.13);
      expect(r['dose_unit'], 'piece');
      expect(r['unit_per_piece'], 1.0);
      expect(r['dose_times_json'], '[1700000000000,1700028800000]');

      // 老列没被这次写入碰到。
      final List<QueryRow> old = await db.customSelect(
        "SELECT drug_name, dose_basis, mg_per_kg FROM prescriptions WHERE id='rx-1'",
      ).get();
      expect(old.first.data['drug_name'], '匹莫苯丹');
      expect(old.first.data['dose_basis'], 'per_kg');
      expect(old.first.data['mg_per_kg'], 0.25);

      await expectQuickCheckOk(db);
      await db.close();
    });
  });

  group('v5 → v6（rev 自增触发器，C5 合并语义的前提）', () {
    test('真实 v5 旧库升级：17 个 rev 触发器补齐，旧数据一行不动，更新从 1 涨到 2', () async {
      final File file = await buildOldDatabase(userVersion: 5, petName: '阿白');
      final AppDatabase db = await migrate(file);

      // 17 张同步表各一个触发器；五张无 rev 的表不该有。
      final List<QueryRow> triggers = await db.customSelect(
        "SELECT name FROM sqlite_master WHERE type='trigger' "
        "AND name NOT LIKE 'sqlite_%'",
      ).get();
      final Set<String> names = triggers
          .map((QueryRow r) => r.data['name'] as String)
          .toSet();
      expect(names.length, 17, reason: '触发器数量应为 17');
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
        'food_items',
        'feeding_plans',
      ]) {
        expect(names, contains('${t}_rev_bump'), reason: '$t 缺 rev 触发器');
      }
      for (final String t in <String>[
        'species_profiles',
        'redline_rules',
        'ui_prefs',
        'app_meta',
        'sync_conflicts',
      ]) {
        expect(names, isNot(contains('${t}_rev_bump')));
      }

      // 旧数据原样保留，rev 仍是历史值 1。
      await expectOldDataKept(db);
      final List<QueryRow> before = await db
          .customSelect("SELECT name, rev FROM pets WHERE id='pet-1'")
          .get();
      expect(before.first.data['name'], '阿白');
      expect((before.first.data['rev'] as num).toInt(), 1);

      // 迁移之后普通更新真的会 +1 —— 这正是 C5「rev 高者胜」缺的那一环。
      await db.customStatement("UPDATE pets SET name='阿白2' WHERE id='pet-1'");
      final List<QueryRow> after = await db
          .customSelect("SELECT rev FROM pets WHERE id='pet-1'")
          .get();
      expect((after.first.data['rev'] as num).toInt(), 2);

      // 库版本推进到当前最新 schema（v8）。这里断言**精确等于**，不是
      // `>= 6`：v5 起点本来就该一次走完所有版本，写宽了就分不清
      // 「升到 6 就停了」和「升到 8」。加新版本时同步改这个常量。
      final QueryRow uv = await db.customSelect('PRAGMA user_version').getSingle();
      expect((uv.data.values.first as num).toInt(), kCurrentSchemaVersion);
      await expectQuickCheckOk(db);
      await db.close();
    });
  });

  group('v6 → v7（pets.size_tier 体型档，PRD §10 A2）', () {
    test('真实 v6 旧库升级：pets 多出 size_tier 列且全为 NULL，回填按体重补上', () async {
      final File file = await buildOldDatabase(userVersion: 6, petName: '阿黑');
      final AppDatabase db = await migrate(file);

      final List<QueryRow> cols = await db
          .customSelect('PRAGMA table_info(pets)')
          .get();
      final Set<String> colNames = cols
          .map((QueryRow r) => r.data['name'] as String)
          .toSet();
      expect(colNames, contains('size_tier'), reason: 'v7 要新加体型档列');

      // 迁移只做加法：旧数据一行不动，新列全是 NULL（不猜档位）。
      await expectOldDataKept(db);
      final QueryRow row = await db
          .customSelect("SELECT name, size_tier FROM pets WHERE id='pet-1'")
          .getSingle();
      expect(row.data['name'], '阿黑');
      expect(row.data['size_tier'] == null, isTrue,
          reason: '迁移不许自己算档位，留空等回填');

      // 回填走真实链路：老档案里的猫 4.2 kg，按左闭右开边界落超小档。
      final PetRepository repo = PetRepository(db);
      expect(await repo.backfillSizeTiers(), 1);
      final QueryRow after = await db
          .customSelect("SELECT size_tier FROM pets WHERE id='pet-1'")
          .getSingle();
      expect(after.data['size_tier'], 'tiny');

      final QueryRow uv = await db.customSelect('PRAGMA user_version').getSingle();
      expect((uv.data.values.first as num).toInt(), kCurrentSchemaVersion);
      await expectQuickCheckOk(db);
      await db.close();
    });
  });

  group('v7 → v8（senior_check_ins 与 17 个 rev 触发器）', () {
    test('真实 v7 旧库升级：新表建出来、触发器一起补齐、旧行不动', () async {
      // 为什么单独有这一组：`from < 6` 那条分支以前也调 `_createRevTriggers()`，
      // 而 senior_check_ins 要到 `from < 8` 才 createTable —— 老库升上来会
      // 直接撞 `no such table: main.senior_check_ins`。v5/v6 起点升上来时
      // 中间会顺带跑完所有分支，恰好掩盖了这个顺序问题，所以必须用
      // 「只差一步」的 v7 起点才压得住。
      final File file = await buildOldDatabase(userVersion: 7, petName: '年糕');
      final AppDatabase db = await migrate(file);

      // 1) 新表在，且带 rev 列（触发器靠它自增）。
      final List<QueryRow> cols = await db
          .customSelect('PRAGMA table_info(senior_check_ins)')
          .get();
      final Set<String> colNames =
          cols.map((QueryRow r) => r.data['name'] as String).toSet();
      expect(colNames,
          containsAll(<String>['id', 'pet_id', 'kind', 'taken_at', 'item_key', 'level', 'note', 'rev']),
          reason: 'v8 的新表列必须齐，rev 是触发器要用的');

      // 2) 触发器 17 个，且包含新表的那个（顺序修复的正面证据）。
      final List<QueryRow> triggers = await db
          .customSelect(
              "SELECT name FROM sqlite_master WHERE type='trigger' AND name LIKE '%_rev_bump'")
          .get();
      final Set<String> names =
          triggers.map((QueryRow r) => r.data['name'] as String).toSet();
      expect(names.length, 17, reason: 'v8 之后同步表共 17 张');
      expect(names, contains('senior_check_ins_rev_bump'));

      // 3) 旧数据一行不动，老行的 rev 仍是 1（迁移不写业务数据）。
      final QueryRow pet = await db
          .customSelect('SELECT name, size_tier, rev FROM pets WHERE id=\'pet-1\'')
          .getSingle();
      expect(pet.data['name'], '年糕');
      expect((pet.data['rev'] as num).toInt(), 1);

      // 4) 新表真的能用：插一行、更新一次，rev 从 1 涨到 2。
      await db.customStatement(
        "INSERT INTO senior_check_ins (id, created_at, updated_at, pet_id, kind, taken_at, item_key, level, rev) "
        "VALUES ('ci-1', $_t1, $_t1, 'pet-1', 'joint', $_t1, 'jump_up', 2, 1)",
      );
      await db.customStatement(
          "UPDATE senior_check_ins SET level=3 WHERE id='ci-1'");
      final QueryRow ci = await db
          .customSelect("SELECT level, rev FROM senior_check_ins WHERE id='ci-1'")
          .getSingle();
      expect((ci.data['level'] as num).toInt(), 3);
      expect((ci.data['rev'] as num).toInt(), 2, reason: '新表也在自增清单里');

      final QueryRow uv = await db.customSelect('PRAGMA user_version').getSingle();
      expect((uv.data.values.first as num).toInt(), kCurrentSchemaVersion);
      await expectQuickCheckOk(db);
      await db.close();
    });
  });

  group('v8 → v9（analytics_events 本地埋点表）', () {
    test('真实 v8 旧库升级：新表建出来、无 rev 触发器、旧数据一行不动、新表可写', () async {
      // 为什么单独有这一组：v9 是**纯新增表**，最容易出的错是「表建了但
      // 备份/清空没带上」或者「顺手给它也建了 rev 触发器」。前者在这里测不到
      // （那是 backup_service 的职责，见 test/settings/backup_test.dart），
      // 后者在这里测 —— 触发器数量必须还是 17。
      final File file = await buildOldDatabase(userVersion: 8, petName: '豆豆');
      final AppDatabase db = await migrate(file);

      // 1) 新表在，列就是那四个（多一列都可能是内容值的入口）。
      final List<QueryRow> cols = await db
          .customSelect('PRAGMA table_info(analytics_events)')
          .get();
      final Set<String> colNames =
          cols.map((QueryRow r) => r.data['name'] as String).toSet();
      expect(colNames, <String>{'id', 'name', 'dimension', 'occurred_at'});

      // 2) 埋点表不同步：没有 rev 触发器，触发器总数仍是 17。
      final List<QueryRow> triggers = await db
          .customSelect(
              "SELECT name FROM sqlite_master WHERE type='trigger' AND name LIKE '%_rev_bump'")
          .get();
      final Set<String> names =
          triggers.map((QueryRow r) => r.data['name'] as String).toSet();
      expect(names.length, 17, reason: 'v9 是纯新增表，不该多出触发器');
      expect(names, isNot(contains('analytics_events_rev_bump')));

      // 3) 旧数据一行不动（迁移只做加法）。
      await expectOldDataKept(db);
      final QueryRow pet = await db
          .customSelect("SELECT name, rev FROM pets WHERE id='pet-1'")
          .getSingle();
      expect(pet.data['name'], '豆豆');
      expect((pet.data['rev'] as num).toInt(), 1);

      // 4) 新表真的能用：写一条、读回来、能按事件名聚合。
      await db.customStatement(
        "INSERT INTO analytics_events (id, name, dimension, occurred_at) "
        "VALUES ('ae-1', 'app_open', NULL, $_t1)",
      );
      await db.customStatement(
        "INSERT INTO analytics_events (id, name, dimension, occurred_at) "
        "VALUES ('ae-2', 'quick_record_used', 'water', $_t1)",
      );
      final QueryRow grouped = await db
          .customSelect(
              "SELECT COUNT(*) AS c FROM analytics_events WHERE name='app_open'")
          .getSingle();
      expect((grouped.data['c'] as num).toInt(), 1);
      final QueryRow dim = await db
          .customSelect(
              "SELECT dimension FROM analytics_events WHERE id='ae-2'")
          .getSingle();
      expect(dim.data['dimension'], 'water');

      final QueryRow uv = await db.customSelect('PRAGMA user_version').getSingle();
      expect((uv.data.values.first as num).toInt(), kCurrentSchemaVersion);
      await expectQuickCheckOk(db);
      await db.close();
    });
  });

  group('v9 → v10（plans.times_of_day_json，FUT-004 一天多个提醒时刻）', () {
    test('真实 v9 旧库升级：新列加上、老计划是 NULL、单点路径语义不变、多时刻可写可读', () async {
      // v10 是**纯加可空列**，最容易出的两种错：
      //  a) 迁移给老计划补了时刻 —— 那等于迁移在替用户改日程，用户会突然
      //     收到自己没排过的提醒；
      //  b) 加了列但老计划读不出来 —— 老的「next_due_at 一个点」路径断了。
      // 两条都在这里测。
      final File file = await buildOldDatabase(userVersion: 9, petName: '奶糖');
      final AppDatabase db = await migrate(file);

      // 1) 列在，且是可空 TEXT（类型/可空性写错会让老行读成 '' 而不是 NULL）。
      final List<QueryRow> cols = await db
          .customSelect('PRAGMA table_info(plans)')
          .get();
      final QueryRow timesCol = cols.firstWhere(
        (QueryRow r) => r.data['name'] == 'times_of_day_json',
      );
      expect(timesCol.data['type'], 'TEXT');
      expect((timesCol.data['notnull'] as num).toInt(), 0);

      // 2) 老计划一个字节没动：title 还在、times_of_day_json 是 NULL。
      final QueryRow old = await db
          .customSelect(
              "SELECT title, next_due_at, repeat_rule, times_of_day_json "
              "FROM plans WHERE id='plan-1'")
          .getSingle();
      expect(old.data['title'], '狂犬疫苗');
      expect((old.data['next_due_at'] as num).toInt(), _t2);
      expect(old.data['repeat_rule'], isNull);
      expect(old.data['times_of_day_json'], isNull,
          reason: '迁移不许给老计划凭空补时刻（那是在改用户日程）');

      // 3) 多时刻真的能写能读：[480, 960] = 08:00 / 16:00。
      await db.customStatement(
        "INSERT INTO plans (id, created_at, updated_at, pet_id, kind, title, "
        "next_due_at, repeat_rule, times_of_day_json) "
        "VALUES ('plan-2', $_t1, $_t1, 'pet-1', 'medication', '甲亢药', $_t2, "
        "'daily', '[480,960]')",
      );
      final QueryRow multi = await db
          .customSelect(
              "SELECT times_of_day_json, repeat_rule FROM plans WHERE id='plan-2'")
          .getSingle();
      expect(multi.data['times_of_day_json'], '[480,960]');
      expect(multi.data['repeat_rule'], 'daily');

      // 4) 其余老数据照样在、触发器数量不变（plans 本来就有 rev 触发器，
      //    addColumn 不会动它；这里是为了抓「顺手重建表」那类改法）。
      await expectOldDataKept(db);
      final List<QueryRow> triggers = await db
          .customSelect(
              "SELECT name FROM sqlite_master WHERE type='trigger' AND name LIKE '%_rev_bump'")
          .get();
      expect(triggers.length, 17, reason: 'v10 只加列，触发器数量不该变');

      // 5) plans 的 rev 触发器仍然有效（addColumn 之后仍然自增）。
      await db.customStatement(
        "UPDATE plans SET title='甲亢药（改）' WHERE id='plan-2'",
      );
      final QueryRow rev = await db
          .customSelect("SELECT rev FROM plans WHERE id='plan-2'")
          .getSingle();
      expect((rev.data['rev'] as num).toInt(), 2);

      final QueryRow uv = await db.customSelect('PRAGMA user_version').getSingle();
      expect((uv.data.values.first as num).toInt(), kCurrentSchemaVersion);
      await expectQuickCheckOk(db);
      await db.close();
    });
  });
}
