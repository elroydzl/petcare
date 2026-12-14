// PRD v0.10 §8 / §10 C5（业主 2026-11-22 裁决）：合并逐行按 `rev` 比较，
// **包内 rev 大于本地才覆盖**；同 rev 不覆盖；无 rev 的种子/偏好表由包内覆盖。
//
// 这是 D1 的端到端回归：v5 时代没有任何写路径把 rev 加到 2，所以 merge 的
// update 分支在真实数据上从未执行过 —— 只有把整条链路（dumpAll → 改一行 →
// 写包 → mergeWithFiles）真跑一遍，才能确认 v6 之后这段逻辑仍然按口径工作。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show QueryRow, Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/settings/data/backup_service.dart';

import '../support/fake_backup_crypto.dart';

/// 把包内 data.json 读成可变 Map，改完再写回同一路径。
///
/// 走真实的 zip 读写（而不是在内存里伪造一个 Map），因为 D1 要验的是
/// 「包 → 解析 → 裁决」整条链，跳过任何一环就等于没测。
Future<void> _mutatePack(
  File pack, {
  required void Function(Map<String, dynamic> data) mutate,
  int? schemaVersion,
}) async {
  final Archive archive = ZipDecoder().decodeBytes(await pack.readAsBytes());
  final List<int> outBytes = <int>[];
  final Archive rebuilt = Archive();
  final FakeBackupCrypto crypto = FakeBackupCrypto();
  for (final ArchiveFile f in archive.files) {
    if (f.name == BackupService.dataSealedName) {
      // 2026-11-24 起包内数据是密文：先解、改、再封回去。
      final Uint8List plain = await crypto.decrypt(
        Uint8List.fromList(f.content as List<int>),
      );
      final Map<String, dynamic> data =
          jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
      mutate(data);
      final Uint8List encoded = await crypto.encrypt(
        Uint8List.fromList(utf8.encode(jsonEncode(data))),
      );
      rebuilt.addFile(
        ArchiveFile(BackupService.dataSealedName, encoded.length, encoded),
      );
    } else if (f.name == BackupService.manifestName && schemaVersion != null) {
      final Map<String, dynamic> manifest =
          jsonDecode(utf8.decode(f.content as List<int>)) as Map<String, dynamic>;
      manifest['schemaVersion'] = schemaVersion;
      final List<int> encoded = utf8.encode(jsonEncode(manifest));
      rebuilt.addFile(ArchiveFile(BackupService.manifestName, encoded.length, encoded));
    } else {
      rebuilt.addFile(f);
    }
  }
  outBytes.addAll(ZipEncoder().encode(rebuilt));
  await pack.writeAsBytes(outBytes);
}

Map<String, dynamic> _row(Map<String, dynamic> data, String table, String id) {
  final List<dynamic> rows = (data[table] as List<dynamic>?) ?? <dynamic>[];
  return rows.cast<Map<String, dynamic>>().firstWhere(
    (Map<String, dynamic> r) => r['id'] == id,
    orElse: () => throw StateError('包里没有 $table/$id'),
  );
}

Future<AppDatabase> _newDb(Directory dir, String name) async {
  final AppDatabase db = AppDatabase.memory();
  final int now = DateTime.now().millisecondsSinceEpoch;
  await db.into(db.pets).insert(
    PetsCompanion.insert(
      id: 'pet-1',
      name: name,
      species: 'dog',
      createdAt: now,
      updatedAt: now,
    ),
  );
  return db;
}

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('petcare_d1_');
  });

  tearDown(() async {
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  /// 用「源库」生成一份真实备份包。
  Future<File> makePack(AppDatabase source, String name) async {
    final BackupService svc = BackupService(
      source,
      rootDir: Directory(p.join(tmp.path, 'src_$name')),
      crypto: FakeBackupCrypto(),
    );
    return svc.createBackup(kind: 'manual');
  }

  test('D1 本地 rev 高 → 保留本地（包内 rev 小不覆盖）', () async {
    final AppDatabase local = await _newDb(tmp, '本地名');
    // 本地改两次：rev 1 → 2 → 3（触发器负责自增）。
    await local.customStatement("UPDATE pets SET name='本地名2' WHERE id='pet-1'");
    await local.customStatement("UPDATE pets SET name='本地名3' WHERE id='pet-1'");

    final AppDatabase source = await _newDb(tmp, '包内名');
    final File pack = await makePack(source, 'low');
    await _mutatePack(
      pack,
      mutate: (Map<String, dynamic> d) {
        _row(d, 'pets', 'pet-1')['name'] = '包内名';
        _row(d, 'pets', 'pet-1')['rev'] = 1;
      },
    );

    final MergeResult r = await BackupService(
      local,
      rootDir: Directory(p.join(tmp.path, 'dst_low')),
      crypto: FakeBackupCrypto(),
    ).mergeWithFiles(pack);

    final List<QueryRow> rows = await local
        .customSelect("SELECT name, rev FROM pets WHERE id='pet-1'")
        .get();
    expect(rows.first.data['name'], '本地名3', reason: 'rev 1 < 3，包内不许覆盖');
    expect((rows.first.data['rev'] as num).toInt(), 3);
    expect(r.mergedRows, 0, reason: '被拒绝的行不能算进「已合并」');
    await local.close();
    await source.close();
  });

  test('D2 包内 rev 高 → 取包内（v6 之后真正走得通的分支）', () async {
    final AppDatabase local = await _newDb(tmp, '本地名');

    final AppDatabase source = await _newDb(tmp, '包内名');
    final File pack = await makePack(source, 'high');
    await _mutatePack(
      pack,
      mutate: (Map<String, dynamic> d) {
        _row(d, 'pets', 'pet-1')['name'] = '包内更名';
        _row(d, 'pets', 'pet-1')['rev'] = 3;
      },
    );

    final MergeResult r = await BackupService(
      local,
      rootDir: Directory(p.join(tmp.path, 'dst_high')),
      crypto: FakeBackupCrypto(),
    ).mergeWithFiles(pack);

    final QueryRow row = await local
        .customSelect("SELECT name, rev FROM pets WHERE id='pet-1'")
        .getSingle();
    expect(row.data['name'], '包内更名');
    expect((row.data['rev'] as num).toInt(), 3, reason: '覆盖时 rev 取包内的值');
    expect(r.mergedRows, 1);
    await local.close();
    await source.close();
  });

  test('D3 同 rev → 不覆盖（口径写死：本地优先）', () async {
    final AppDatabase local = await _newDb(tmp, '本地名');
    final AppDatabase source = await _newDb(tmp, '包内名');
    final File pack = await makePack(source, 'same');
    // 两边都是 rev 1（新建行就是 1），包内换了名字。
    await _mutatePack(
      pack,
      mutate: (Map<String, dynamic> d) {
        _row(d, 'pets', 'pet-1')['name'] = '包内同名版本';
      },
    );

    final MergeResult r = await BackupService(
      local,
      rootDir: Directory(p.join(tmp.path, 'dst_same')),
      crypto: FakeBackupCrypto(),
    ).mergeWithFiles(pack);

    final QueryRow row = await local
        .customSelect("SELECT name FROM pets WHERE id='pet-1'")
        .getSingle();
    expect(row.data['name'], '本地名', reason: '同 rev 不覆盖，本地保留');
    expect(r.mergedRows, 0);
    await local.close();
    await source.close();
  });

  test('D4 老包形态（全 rev 1）合进 rev 1 的本地库：本地全保留，且不虚报合并行数', () async {
    final AppDatabase local = await _newDb(tmp, '本地名');
    final AppDatabase source = await _newDb(tmp, '包内名');
    final File pack = await makePack(source, 'old');
    // v5 时代造出来的包：所有行 rev 都是 1，没有任何一次「改过两次」的痕迹。
    await _mutatePack(
      pack,
      mutate: (Map<String, dynamic> d) {
        for (final String table in <String>['pets']) {
          for (final dynamic raw in (d[table] as List<dynamic>)) {
            (raw as Map<String, dynamic>)['rev'] = 1;
          }
        }
      },
    );

    final MergeResult r = await BackupService(
      local,
      rootDir: Directory(p.join(tmp.path, 'dst_old')),
      crypto: FakeBackupCrypto(),
    ).mergeWithFiles(pack);

    final QueryRow row = await local
        .customSelect("SELECT name, rev FROM pets WHERE id='pet-1'")
        .getSingle();
    expect(row.data['name'], '本地名');
    expect((row.data['rev'] as num).toInt(), 1);
    // 关键断言：报告不能说「合并了 N 行」却一行没改 ——
    // 这正是 D1 里最容易被用户当成「导入成功」的误导。
    expect(r.mergedRows, 0);
    await local.close();
    await source.close();
  });

  test('D5 无 rev 的表（species_profiles）由包内无条件覆盖', () async {
    final AppDatabase local = AppDatabase.memory();
    final AppDatabase source = AppDatabase.memory();
    for (final AppDatabase db in <AppDatabase>[local, source]) {
      await db.into(db.speciesProfiles).insert(
        SpeciesProfilesCompanion.insert(
          code: 'dog',
          displayName: '狗',
          dailyMetricsJson: '["weight","water"]',
          weightFreshDays: const Value(14),
          weightStaleDays: const Value(45),
          supportsEnergyFormula: const Value(true),
        ),
      );
    }

    final File pack = await BackupService(
      source,
      rootDir: Directory(p.join(tmp.path, 'src_species')),
      crypto: FakeBackupCrypto(),
    ).createBackup(kind: 'manual');
    await _mutatePack(
      pack,
      mutate: (Map<String, dynamic> d) {
        final List<dynamic> rows = d['species_profiles'] as List<dynamic>;
        (rows.first as Map<String, dynamic>)['display_name'] = '狗狗（包内）';
      },
    );

    await BackupService(
      local,
      rootDir: Directory(p.join(tmp.path, 'dst_species')),
      crypto: FakeBackupCrypto(),
    ).mergeWithFiles(pack);

    final QueryRow row = await local
        .customSelect("SELECT display_name FROM species_profiles WHERE code='dog'")
        .getSingle();
    expect(row.data['display_name'], '狗狗（包内）');
    await local.close();
    await source.close();
  });

  test('D6 包内 schema 比当前新 → 直接拒绝，不许半合并', () async {
    final AppDatabase local = await _newDb(tmp, '本地名');
    final AppDatabase source = await _newDb(tmp, '包内名');
    final File pack = await makePack(source, 'future');
    await _mutatePack(
      pack,
      mutate: (Map<String, dynamic> d) {},
      schemaVersion: local.schemaVersion + 1,
    );

    await expectLater(
      BackupService(
        local,
        rootDir: Directory(p.join(tmp.path, 'dst_future')),
        crypto: FakeBackupCrypto(),
      ).mergeWithFiles(pack),
      throwsA(isA<StateError>()),
    );
    final QueryRow row = await local
        .customSelect("SELECT name FROM pets WHERE id='pet-1'")
        .getSingle();
    expect(row.data['name'], '本地名', reason: '拒绝之后本地一行都不许变');
    await local.close();
    await source.close();
  });
}
