import 'package:drift/drift.dart' show QueryRow;
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';

/// C5「合并时 rev 高者胜」的前提：rev 真的会自增。
///
/// v6 之前 `SyncableTable` 的注释写着「rev 每次写入 +1」，但全仓没有一处
/// 真的自增，新写入一律是默认值 1 —— 于是合并的 update 分支从未执行过，
/// 老包合并会「全部本地赢却报已合并 N 行」。这批改成数据库触发器兜住。
void main() {
  /// 带 rev 的 17 张表（与 app_database.dart 的 `_revTables` 一一对应）。
  const List<String> revTables = <String>[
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
    'senior_check_ins',
  ];

  late AppDatabase db;
  setUp(() => db = AppDatabase.memory());
  tearDown(() => db.close());

  Future<int> revOf(String table, String id) async {
    final QueryRow r = await db
        .customSelect("SELECT rev FROM $table WHERE id = '$id'")
        .getSingle();
    return (r.data['rev'] as num).toInt();
  }

  test('R1 建库后 17 张同步表的 rev 自增触发器齐全，非同步表没有', () async {
    final List<QueryRow> rows = await db.customSelect(
      "SELECT name FROM sqlite_master WHERE type='trigger' AND name LIKE '%_rev_bump'",
    ).get();
    final Set<String> names = rows
        .map((QueryRow r) => r.data['name'] as String)
        .toSet();
    expect(names.length, revTables.length, reason: '触发器数量应与同步表数量一致');
    for (final String t in revTables) {
      expect(names, contains('${t}_rev_bump'), reason: '$t 缺 rev 触发器');
    }
    // 五张无 rev 的表不该有触发器（它们整包覆盖，不看 rev）。
    for (final String t in <String>[
      'species_profiles',
      'redline_rules',
      'ui_prefs',
      'app_meta',
      'sync_conflicts',
    ]) {
      expect(names, isNot(contains('${t}_rev_bump')));
    }
  });

  test('R2 普通更新自动 rev +1，连更两次变 3', () async {
    await db.customStatement(
      "INSERT INTO pets (id, created_at, updated_at, name, species, neutered) "
      "VALUES ('p1', 1, 1, '咪', 'cat', 0)",
    );
    expect(await revOf('pets', 'p1'), 1, reason: '新写入是默认值 1');

    await db.customStatement("UPDATE pets SET name = '喵' WHERE id = 'p1'");
    expect(await revOf('pets', 'p1'), 2);

    await db.customStatement("UPDATE pets SET name = '喵喵' WHERE id = 'p1'");
    expect(await revOf('pets', 'p1'), 3);
  });

  test('R3 调用方显式写 rev 时不被覆盖（合并 / 恢复靠这条）', () async {
    await db.customStatement(
      "INSERT INTO pets (id, created_at, updated_at, name, species, neutered) "
      "VALUES ('p1', 1, 1, '咪', 'cat', 0)",
    );
    await db.customStatement("UPDATE pets SET rev = 7, name = '喵' WHERE id = 'p1'");
    expect(await revOf('pets', 'p1'), 7, reason: '显式 rev 必须原样保留');

    // 显式写完之后的普通更新，从 7 继续 +1，而不是回到 2。
    await db.customStatement("UPDATE pets SET name = '喵喵' WHERE id = 'p1'");
    expect(await revOf('pets', 'p1'), 8);
  });

  test('R4 插入不触发自增（新行仍是 1）', () async {
    await db.customStatement(
      "INSERT INTO pets (id, created_at, updated_at, name, species, neutered) "
      "VALUES ('p1', 1, 1, '咪', 'cat', 0)",
    );
    await db.customStatement(
      "INSERT INTO pets (id, created_at, updated_at, name, species, neutered) "
      "VALUES ('p2', 1, 1, '豆', 'dog', 0)",
    );
    expect(await revOf('pets', 'p2'), 1);
  });

  test('R5 触发器不递归：一次更新只 +1', () async {
    await db.customStatement(
      "INSERT INTO pets (id, created_at, updated_at, name, species, neutered) "
      "VALUES ('p1', 1, 1, '咪', 'cat', 0)",
    );
    await db.customStatement(
      "INSERT INTO weights (id, created_at, updated_at, pet_id, grams, measured_at) "
      "VALUES ('w1', 1, 1, 'p1', 4200.0, 1)",
    );
    await db.customStatement("UPDATE weights SET grams = 4300.0 WHERE id = 'w1'");
    expect(await revOf('weights', 'w1'), 2, reason: '递归会让它变成很大的数');
  });
}
