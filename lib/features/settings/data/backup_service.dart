import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../data/db/app_database.dart';
import 'backup_crypto.dart';
import 'csv_dump.dart';
import 'saf_file_bridge.dart';

/// 备份包格式（ADR-005）：
///
/// ```
/// petcare-20261105-2300.petcare      ← 其实是 ZIP，扩展名只是给人看的
/// ├── manifest.json   版本、表数量、校验和
/// └── data.json       每张表一个数组，字段名与列名一致
/// ```
///
/// 为什么不是「复制 .sqlite 文件」：数据库文件在升级前后结构不同，
/// 而 JSON 里带 schemaVersion，恢复时可以判断「这个包比当前 App 新」并拦住。
class BackupService {
  BackupService(this.db, {Directory? rootDir, BackupCrypto? crypto})
    : _rootOverride = rootDir,
      _crypto = crypto ?? BackupCrypto();

  final AppDatabase db;
  final Directory? _rootOverride;

  /// CSV 落盘加密（PRD §4 P0-7）。测试里可以换成假实现。
  final BackupCrypto _crypto;

  /// 串行化 `_crypto` 的口令写入与加解密，避免并发备份/恢复互相覆写 `_crypto.passphrases`。
  Future<void> _cryptoGate = Future<void>.value();

  Future<T> _runCryptoLocked<T>(Future<T> Function() action) {
    final Completer<T> completer = Completer<T>();
    final Future<void> previous = _cryptoGate;
    final Completer<void> nextGate = Completer<void>();
    _cryptoGate = nextGate.future;
    previous.whenComplete(() async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      } finally {
        nextGate.complete();
      }
    });
    return completer.future;
  }

  /// 加密后的 CSV 在包内的目录名。带 `.enc` 后缀，让「这不是文本」一眼可见。
  static const String csvPrefix = 'csv/';

  static const String manifestName = 'manifest.json';
  static const String dataName = 'data.json';

  /// 加密后的数据条目（2026-11-24 业主裁决：包内数据也加密）。
  ///
  /// 新包只写这一个条目；读包时两者都认 —— 老包（明文 `data.json`）
  /// 仍然能导入，否则用户手里已有的备份全作废。
  static const String dataSealedName = 'data.json.enc';
  static const int keepCount = 3;

  /// 用户口令存在 `ui_prefs`（键值表，不建表、不加迁移）。
  ///
  /// 存明文是刻意的取舍：备份的机密性本来就不靠「本机藏口令」——写死的
  /// [BackupCrypto.fallbackPassphrase] 谁都知道，用户口令只是一道「不知情
  /// 屏障」。把口令藏起来既换不来安全，又会让「换机后本机自动恢复」变成
  /// 每次手输。真正的边界写在设置页文案里：知道 123 的人就能解开这份备份。
  static const String passphrasePrefKey = 'backup.passphrase';

  /// 用户设的备份口令；没设过返回 null。
  Future<String?> storedPassphrase() async {
    final UiPref? pref =
        await (db.select(db.uiPrefs)
              ..where(($UiPrefsTable t) => t.key.equals(passphrasePrefKey)))
            .getSingleOrNull();
    final String value = pref?.value.trim() ?? '';
    return value.isEmpty ? null : value;
  }

  /// 设/清用户口令（传空串等于清掉）。只影响**之后**产的包，旧包不动。
  Future<void> setPassphrase(String value) async {
    final String trimmed = value.trim();
    if (trimmed.isEmpty) {
      await (db.delete(db.uiPrefs)
            ..where(($UiPrefsTable t) => t.key.equals(passphrasePrefKey)))
          .go();
      return;
    }
    await db.into(db.uiPrefs).insertOnConflictUpdate(
      UiPrefsCompanion.insert(key: passphrasePrefKey, value: trimmed),
    );
  }

  /// 口令的输入规则：4–64 位，不能与写死的备用口令相同。
  ///
  /// 允许 4 位是因为这层口令只提供「不知情屏障」，不是主密码；不允许等于
  /// `123` 是因为那与「没设口令」等价，却会让用户以为自己设过了。
  static String? validatePassphrase(String value) {
    final String trimmed = value.trim();
    if (trimmed.isEmpty) return '口令不能为空';
    if (trimmed.length < 4) return '口令至少 4 位';
    if (trimmed.length > 64) return '口令最多 64 位';
    if (trimmed == BackupCrypto.fallbackPassphrase) {
      return '这个口令是内置的备用口令，换一个';
    }
    return null;
  }

  /// 加密时要写进包里的口令槽：用户口令（若设过）+ 写死的备用口令。
  ///
  /// 顺序即槽位顺序，但**解密不依赖顺序**：候选口令 × 所有槽位全试一遍。
  Future<List<String>> _applySealPassphrases() async {
    final String? stored = await storedPassphrase();
    final List<String> slots = <String>[
      ?stored,
      BackupCrypto.fallbackPassphrase,
    ];
    _crypto.passphrases = slots;
    return slots;
  }

  /// 解密时的候选口令：显式输入 → 本机已存 → 写死的 123。
  ///
  /// 这就是业主定的恢复顺序：先试用户口令，失败再试 123，都失败才报错。
  Future<List<String>> _candidatePassphrases({String? explicit}) async {
    final String? stored = await storedPassphrase();
    final String typed = explicit?.trim() ?? '';
    final List<String> candidates = <String>[
      if (typed.isNotEmpty) typed,
      ?stored,
      BackupCrypto.fallbackPassphrase,
    ];
    _crypto.passphrases = candidates;
    return candidates;
  }

  /// 恢复时先删、后插的顺序。不关外键也不至于炸，但顺序对了报错更少。
  static const List<String> tableOrder = <String>[
    'app_meta',
    'ui_prefs',
    'sync_conflicts',
    'species_profiles',
    'redline_rules',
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
    // v8：老年问卷答案表（带 pet_id 外键，必须排在 pets 之后，
    // 否则替换恢复与 CSV 导出都会漏掉老年评估记录）。
    'senior_check_ins',
    // v9：本地埋点事件。备份里带着（换机后统计不断档），
    // 但它没有 rev 列 —— 合并时由包内覆盖本地，见 [_mergeTables]。
    'analytics_events',
  ];

  Future<Directory> backupDir() async {
    final Directory? root = _rootOverride;
    if (root != null) {
      final Directory d = Directory(p.join(root.path, 'backups'));
      if (!d.existsSync()) d.createSync(recursive: true);
      return d;
    }
    final Directory base = await getApplicationDocumentsDirectory();
    final Directory d = Directory(p.join(base.path, 'backups'));
    if (!d.existsSync()) await d.create(recursive: true);
    return d;
  }

  /// 全库导出成 Map（表名 → 行列表）。恢复与「导出 JSON」共用这一个函数，
  /// 免得两条路径各写一遍、慢慢长歪。
  Future<Map<String, List<Map<String, Object?>>>> dumpAll() async {
    final Map<String, List<Map<String, Object?>>> out =
        <String, List<Map<String, Object?>>>{};
    for (final TableInfo<Table, dynamic> t in db.allTables) {
      final List<QueryRow> rows = await db
          .customSelect('SELECT * FROM ${t.actualTableName}')
          .get();
      out[t.actualTableName] = rows
          .map((QueryRow r) => Map<String, Object?>.from(r.data))
          .toList();
    }
    return out;
  }

  /// 建一个 .petcare 包。返回写好的文件。
  ///
  /// PC-009：日常备份（含「清空数据」前的保险备份）原来只会打 manifest +
  /// data.json，附件与头像根本不在包里 —— 恢复后照片全丢。这里改成和
  /// [buildBackupBytes] 共用同一套打包逻辑（[_packArchive]），两条路径再也
  /// 不会一边含图、一边不含图。
  Future<File> createBackup({String kind = 'manual', DateTime? now}) async {
    final DateTime stamp = now ?? DateTime.now();
    final Map<String, List<Map<String, Object?>>> data = await dumpAll();

    final Archive archive = await _packArchive(
      kind: kind,
      stamp: stamp,
      data: data,
    );

    final List<int> zipped = ZipEncoder().encode(archive);
    if (zipped.isEmpty) {
      throw StateError('打包失败：ZIP 编码返回空');
    }

    final Directory dir = await backupDir();
    final String stampText = _stamp(stamp);
    final String suffix = kind == 'auto' ? 'auto' : 'manual';
    final File file = File(p.join(dir.path, 'petcare-$suffix-$stampText.petcare'));

    // 先写临时文件再改名：写到一半断电不会留下半个包。
    final File tmp = File('${file.path}.tmp');
    await tmp.writeAsBytes(zipped, flush: true);
    await tmp.rename(file.path);

    await _rotate(kind);
    return file;
  }

  /// 打包的唯一实现：manifest + data.json + 被引用的附件/头像。
  ///
  /// 结构（ADR-009）：
  /// ```
  /// petcare-20261105-2300.petcare
  /// ├── manifest.json
  /// ├── data.json
  /// └── attachments/    ← pets.avatar_path 与 attachments.path 引用的文件
  /// ```
  ///
  /// **PC-009 的关键点**：条目名一律扁平 `attachments/<文件名>`，不带子目录。
  /// 库里存的也只有相对文件名（`AvatarStore` / `MediaStore` 都只返回 basename），
  /// 所以「这个文件是头像还是附件」只能在恢复时按 data.json 反查，不能靠条目名。
  Future<Archive> _packArchive({
    required String kind,
    required DateTime stamp,
    required Map<String, List<Map<String, Object?>>> data,
  }) async {
    final int rowCount = data.values.fold<int>(
      0,
      (int sum, List<Map<String, Object?>> rows) => sum + rows.length,
    );

    final Map<String, Object?> manifest = <String, Object?>{
      'format': 'petcare-backup',
      'formatVersion': 2,
      'schemaVersion': db.schemaVersion,
      'createdAt': stamp.toIso8601String(),
      'kind': kind,
      'rowCount': rowCount,
      'tableCount': data.length,
      'app': 'PetCare 0.2',
    };

    // 包内数据先加密：manifest 要自报加密方式，所以必须在写 manifest 之前。
    //
    // S13 起改成「口令双槽」的 v2 容器（PBKDF2 + AES-256-GCM，见
    // [BackupCrypto]）：用户口令与写死的备用口令各包一层同一把 DEK，任一口令
    // 都能在换机后解开。**加密失败就整次备份失败**，不落明文 —— 备份包是最
    // 容易被拷走的东西（U 盘、网盘、传给自己），它比导出更值得这条硬线。
    final (
      List<String> sealSlots,
      Uint8List sealedData,
      List<MapEntry<String, List<int>>> csvEntries,
    ) = await _runCryptoLocked(() async {
      final List<String> slots = await _applySealPassphrases();
      final Uint8List sealed = await _sealDataOrThrow(
        Uint8List.fromList(utf8.encode(jsonEncode(data))),
      );
      // CSV 密文先算好：manifest 里要写进条目数量，所以必须在写 manifest 之前。
      final List<MapEntry<String, List<int>>> csv = await _buildEncryptedCsv(
        data,
      );
      return (slots, sealed, csv);
    });

    final Map<String, Object?> withCsv = <String, Object?>{
      ...manifest,
      'dataCipher': 'AES-256-GCM/PBKDF2',
      // kdf 段是给「换机后到底能不能解」这个问题留的书面答案：恢复界面据此
      // 判断要不要问口令，也让人拿到包能自己看出来这是双槽、不是绑机密钥。
      'kdf': <String, Object?>{
        'alg': 'PBKDF2-HMAC-SHA256',
        'iterations': BackupCrypto.kdfIterations,
        'saltBytes': 16,
        'keyBits': 256,
        'slots': sealSlots.length,
        'note': '任一槽口令均可解开（用户口令 / 内置备用口令）；'
            '旧版 v1 包没有这一段，说明它绑在原机 Keystore 上',
      },
      'csvTables': csvEntries.length,
      if (csvEntries.isNotEmpty) 'csvCipher': 'AES-256-GCM/PBKDF2',
    };

    final Archive archive = Archive();
    void add(String name, List<int> bytes) {
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    add(
      manifestName,
      utf8.encode(const JsonEncoder.withIndent('  ').convert(withCsv)),
    );
    add(dataSealedName, sealedData);

    for (final MapEntry<String, List<int>> e in csvEntries) {
      add('$csvPrefix${e.key}', e.value);
    }

    // 附件：库里引用的相对文件名 → documents/{attachments,avatars}/ 下找。
    final Set<String> referenced = _referencedFiles(data);
    if (referenced.isNotEmpty) {
      final Directory base = await _documentsRoot();
      for (final String sub in <String>['attachments', 'avatars']) {
        final Directory dir = Directory(p.join(base.path, sub));
        if (!dir.existsSync()) continue;
        for (final File f in dir.listSync().whereType<File>()) {
          final String name = p.basename(f.path);
          if (referenced.contains(name)) {
            add('attachments/$name', await f.readAsBytes());
          }
        }
      }
    }
    return archive;
  }

  /// 替换语义的写库内核：清空 [tableOrder] 全表（外加 data 里出现但表顺序
  /// 里没有的新表，否则会留孤儿数据），再逐表插入。
  ///
  /// 只负责「写」：安全备份、自检、附件落盘、通知刷新都由调用方按顺序做 ——
  /// ZIP 包恢复与 JSON 导入共用这一份，免得两条路径慢慢长歪。
  Future<int> _replaceTables(
    Map<String, List<Map<String, Object?>>> data,
  ) async {
    int rowCount = 0;
    await db.transaction(() async {
      for (final String table in tableOrder) {
        await db.customStatement('DELETE FROM $table');
      }
      for (final String table in data.keys) {
        if (!tableOrder.contains(table)) {
          await db.customStatement('DELETE FROM $table');
        }
      }
      for (final String table in tableOrder) {
        final List<Map<String, Object?>>? rows = data[table];
        if (rows == null) continue;
        for (final Map<String, Object?> row in rows) {
          if (row.isEmpty) continue;
          final String cols = row.keys.map(_quote).join(', ');
          final String marks = List<String>.filled(row.length, '?').join(', ');
          await db.customInsert(
            'INSERT INTO ${_quote(table)} ($cols) VALUES ($marks)',
            variables: row.values.map(Variable.new).toList(),
          );
          rowCount++;
        }
      }
    });
    return rowCount;
  }

  /// 合并语义的写库内核：逐表 upsert，同一行按 `rev` 高者胜（无 rev 的表
  /// 由包内覆盖本地）。只增改不删。与 [_replaceTables] 一样只负责「写」。
  Future<int> _mergeTables(
    Map<String, List<Map<String, Object?>>> data,
  ) async {
    // 每张表的主键列：SyncableTable 系是 id，其余按 schema 逐个写死。
    const Map<String, String> pkByTable = <String, String>{
      'species_profiles': 'code',
      'redline_rules': 'rule_id',
      'ui_prefs': 'key',
      'app_meta': 'key',
      'sync_conflicts': 'id',
    };
    bool hasRev(String table) => !const <String>[
      'species_profiles',
      'redline_rules',
      'ui_prefs',
      'app_meta',
      'sync_conflicts',
      // v9：埋点表没有 rev 列，`SELECT rev, *` 会直接报 no such column。
      'analytics_events',
    ].contains(table);

    int merged = 0;
    await db.transaction(() async {
      for (final String table in data.keys) {
        final List<Map<String, Object?>> rows = data[table]!;
        final String pk = pkByTable[table] ?? 'id';
        final bool rev = hasRev(table);
        for (final Map<String, Object?> row in rows) {
          if (row.isEmpty) continue;
          final Object? key = row[pk];
          if (key == null) continue;

          final List<QueryRow> local = await db.customSelect(
            'SELECT ${rev ? 'rev, ' : ''}* FROM ${_quote(table)} '
            'WHERE ${_quote(pk)} = ?',
            variables: <Variable>[Variable(key)],
          ).get();

          if (local.isEmpty) {
            await _insertRow(table, row);
            merged++;
          } else if (rev) {
            final int localRev = local.first.data['rev'] is int
                ? local.first.data['rev'] as int
                : int.tryParse('${local.first.data['rev']}') ?? 1;
            final int incomingRev =
                row['rev'] is int ? row['rev'] as int : int.tryParse('${row['rev']}') ?? 1;
            if (incomingRev > localRev) {
              await _updateRow(table, pk, key, row);
              merged++;
            }
          } else {
            // 无 rev 的表：包内覆盖本地（种子表/偏好表，包里就是权威）。
            await _updateRow(table, pk, key, row);
            merged++;
          }
        }
      }
    });
    return merged;
  }

  /// 把每张表转成 CSV、加密后作为包内条目（`csv/<表名>.csv.enc`）。
  ///
  /// 三个「不做」都写在这里，免得以后有人顺手加：
  /// 1. **不落明文**：CSV 只在内存里生成，加密后立刻进 ZIP，磁盘上没有中间文件；
  /// 2. **不给导出入口**：这层结果只进备份包，界面上没有「导出 CSV」按钮；
  /// 3. **失败不阻断备份**：没有 Keystore（测试环境 / 非 Android）时返回空表，
  ///    manifest 里 `csvTables: 0`，**绝不退回明文**。
  Future<List<MapEntry<String, List<int>>>> _buildEncryptedCsv(
    Map<String, List<Map<String, Object?>>> data,
  ) async {
    if (!await _crypto.isAvailable()) return const <MapEntry<String, List<int>>>[];
    final List<MapEntry<String, List<int>>> out =
        <MapEntry<String, List<int>>>[];
    for (final String table in tableOrder) {
      final List<Map<String, Object?>>? rows = data[table];
      if (rows == null || rows.isEmpty) continue;
      final String csv = encodeCsv(rows);
      try {
        final Uint8List sealed = await _crypto.encrypt(
          Uint8List.fromList(utf8.encode(csv)),
        );
        out.add(MapEntry<String, List<int>>('$table.csv.enc', sealed));
      } catch (_) {
        // 单表加密失败就跳过这张表，别把整次备份拖死 —— 也没有明文退路。
        continue;
      }
    }
    return out;
  }

  /// 把数据条目加封：没有可用密钥就抛错（**不落明文**）。
  ///
  /// 用「抛错」而不是「跳过加密」：静默产出一个看起来成功的明文包，
  /// 等于把数据送出去 —— 备份失败必须是用户能看见的失败。
  Future<Uint8List> _sealDataOrThrow(Uint8List plain) async {
    if (!await _crypto.isAvailable()) {
      throw StateError('这台设备上没有可用的加密密钥，备份已取消（不会落明文）。');
    }
    return _crypto.encrypt(plain);
  }

  /// 读包里的数据：新包是 `data.json.enc`（口令双槽，解密后才是 JSON），
  /// 老包是明文 `data.json`。**两者都认** —— 不让用户手里已有的备份作废。
  ///
  /// 解密顺序（业主定）：显式输入的口令 → 本机已存的口令 → 写死的 123。
  /// 三个都开不了时，如果调用方给了 [askPassphrase]，就问一次再试；用户取消
  /// 或仍失败才把 [BackupPassphraseException] 往上抛。
  Future<Map<String, List<Map<String, Object?>>>> _readArchiveData(
    Archive archive, {
    String? passphrase,
    Future<String?> Function()? askPassphrase,
  }) async {
    ArchiveFile? find(String name) {
      for (final ArchiveFile f in archive.files) {
        if (f.name == name) return f;
      }
      return null;
    }

    final ArchiveFile? sealed = find(dataSealedName);
    final ArchiveFile? plain = find(dataName);
    final Uint8List bytes;
    if (sealed != null) {
      bytes = await _openSealed(
        Uint8List.fromList(sealed.content as List<int>),
        passphrase: passphrase,
        askPassphrase: askPassphrase,
      );
    } else if (plain != null) {
      bytes = Uint8List.fromList(plain.content as List<int>);
    } else {
      throw const FormatException(
        '这个包里没有数据（data.json.enc 与 data.json 都没有）',
      );
    }

    final Object? decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map) throw const FormatException('包内数据格式不对');
    final Map<String, List<Map<String, Object?>>> data =
        <String, List<Map<String, Object?>>>{};
    for (final MapEntry<Object?, Object?> e in decoded.entries) {
      final Object? table = e.key;
      final Object? rows = e.value;
      if (table is! String || rows is! List) continue;
      data[table] = rows
          .whereType<Map<Object?, Object?>>()
          .map(
            (Map<Object?, Object?> r) => r.map(
              (Object? k, Object? v) => MapEntry<String, Object?>('$k', v),
            ),
          )
          .toList();
    }
    return data;
  }

  /// 解开一个密文块：先按既有候选口令试，失败了再问一次用户。
  Future<Uint8List> _openSealed(
    Uint8List blob, {
    String? passphrase,
    Future<String?> Function()? askPassphrase,
  }) async {
    try {
      return await _runCryptoLocked(() async {
        await _candidatePassphrases(explicit: passphrase);
        return _crypto.decrypt(blob);
      });
    } on BackupPassphraseException {
      if (askPassphrase == null) rethrow;
      final String? typed = await askPassphrase();
      final String trimmed = typed?.trim() ?? '';
      if (trimmed.isEmpty) rethrow;
      return _runCryptoLocked(() async {
        await _candidatePassphrases(explicit: trimmed);
        return _crypto.decrypt(blob);
      });
    }
  }

  /// data.json 里被引用的文件集合：头像在 pets.avatar_path，附件在 attachments.path。
  static Set<String> _referencedFiles(
    Map<String, List<Map<String, Object?>>> data,
  ) {
    final Set<String> referenced = <String>{};
    for (final Map<String, Object?> pet
        in data['pets'] ?? const <Map<String, Object?>>[]) {
      final Object? avatar = pet['avatar_path'];
      if (avatar is String && avatar.isNotEmpty) referenced.add(avatar);
    }
    for (final Map<String, Object?> att
        in data['attachments'] ?? const <Map<String, Object?>>[]) {
      final Object? path = att['path'];
      if (path is String && path.isNotEmpty) referenced.add(path);
    }
    return referenced;
  }

  /// 文档根：生产走 documents 目录，测试用 rootOverride。
  Future<Directory> _documentsRoot() async =>
      _rootOverride ?? await getApplicationDocumentsDirectory();

  /// 自动备份滚动保留 3 份（ADR-005）。手动备份不删，用户自己删。
  Future<void> _rotate(String kind) async {
    if (kind != 'auto') return;
    final List<File> autos = await listBackups(kind: 'auto');
    if (autos.length <= keepCount) return;
    for (final File f in autos.skip(keepCount)) {
      try {
        await f.delete();
      } on FileSystemException {
        // 删不掉就算了，不值得因为清理失败让备份整体失败。
      }
    }
  }

  Future<List<File>> listBackups({String? kind}) async {
    final Directory dir = await backupDir();
    if (!dir.existsSync()) return <File>[];
    final List<File> files = dir
        .listSync()
        .whereType<File>()
        .where((File f) => f.path.endsWith('.petcare'))
        .toList();
    if (kind != null) {
      files.retainWhere((File f) => p.basename(f.path).contains('-$kind-'));
    }
    files.sort((File a, File b) => b.path.compareTo(a.path));
    return files;
  }

  /// 读一个包，只看 manifest，不写库。用于恢复前的确认弹窗。
  Future<Map<String, Object?>> readManifest(File file) async {
    final Archive archive = ZipDecoder().decodeBytes(await file.readAsBytes());
    final ArchiveFile? entry = archive.files
        .where((ArchiveFile f) => f.name == manifestName)
        .cast<ArchiveFile?>()
        .firstWhere((ArchiveFile? f) => f != null, orElse: () => null);
    if (entry == null) {
      throw const FormatException('这个文件里没有 manifest.json，可能不是 PetCare 的备份包');
    }
    final Object? decoded = jsonDecode(utf8.decode(entry.content as List<int>));
    if (decoded is! Map) throw const FormatException('manifest.json 格式不对');
    return Map<String, Object?>.from(decoded);
  }

  /// 从包恢复。**恢复前会先给当前数据做一份 auto 备份**，给「恢复错了」留后路。
  ///
  /// [passphrase] 是用户在恢复框里输入的口令（可空）；空则按
  /// 「本机已存口令 → 写死的 123」依次试。[askPassphrase] 只在候选口令全失败
  /// 时被调用一次（换机场景：本机没存过口令，而用户设过自己的口令）。
  Future<RestoreResult> restoreFrom(
    File file, {
    String? passphrase,
    Future<String?> Function()? askPassphrase,
  }) async {
    final Map<String, Object?> manifest = await readManifest(file);
    final Object? schema = manifest['schemaVersion'];
    if (schema is int && schema > db.schemaVersion) {
      throw StateError(
        '这个包来自更新版本的 App（schema v$schema，当前 v${db.schemaVersion}）。'
        '先把 App 升级再恢复，否则会丢字段。',
      );
    }

    final Archive archive = ZipDecoder().decodeBytes(await file.readAsBytes());
    final Map<String, List<Map<String, Object?>>> data = await _readArchiveData(
      archive,
      passphrase: passphrase,
      askPassphrase: askPassphrase,
    );

    // 先备份当前状态：恢复失败还能回到恢复前。
    final File safety = await createBackup(kind: 'auto');

    final int rowCount;
    await db.customStatement('PRAGMA foreign_keys = OFF');
    try {
      rowCount = await _replaceTables(data);
    } finally {
      await db.customStatement('PRAGMA foreign_keys = ON');
    }

    // PC-018：transaction 内用的是 customStatement / customInsert，drift 不会
    // 通知 select 流。事务提交后统一补发一次，界面才会自己刷新。
    notifyAllTables();

    final List<QueryRow> check = await db
        .customSelect('PRAGMA quick_check')
        .get();
    final String status = '${check.first.data.values.first}';
    if (status != 'ok') {
      throw StateError(
        '恢复后数据库自检失败（$status）。恢复前的数据已备份在 '
        '${p.basename(safety.path)}，可以再恢复回去。',
      );
    }

    // PC-009：附件必须在「事务已提交 + 自检通过」之后才落盘。
    // 反过来先写文件，事务一旦回滚就留下一堆没有主人的孤儿图片。
    final FileRestoreReport files = await _restoreAttachments(archive, data);

    return RestoreResult(
      rowCount: rowCount,
      tableCount: data.length,
      restoredFiles: files.restored,
      failedFiles: files.failed,
      safetyBackup: safety,
      createdAt: manifest['createdAt'] is String
          ? DateTime.tryParse(manifest['createdAt']! as String)
          : null,
    );
  }

  /// 把包里的 `attachments/<文件名>` 解回 documents/attachments/ 与 documents/avatars/。
  ///
  /// 包内条目名是扁平的（两目录都写在同一前缀下），所以归属只能反查 data.json：
  /// - `pets.avatar_path` 里的文件名 → documents/avatars/
  /// - `attachments.path` 里的文件名 → documents/attachments/
  ///
  /// 反查不到归属的条目（例如库里那行已被硬删）静默跳过并计数：
  /// 猜目录会把附件写到错误的位置，比丢掉更糟。
  /// v1 老包根本没有 attachments 条目，这里自然得到 0/0，不报错。
  Future<FileRestoreReport> _restoreAttachments(
    Archive archive,
    Map<String, List<Map<String, Object?>>> data,
  ) async {
    final List<ArchiveFile> entries = archive.files
        .where((ArchiveFile f) => f.isFile)
        .where((ArchiveFile f) => f.name.startsWith('attachments/'))
        .toList();
    if (entries.isEmpty) return const FileRestoreReport(restored: 0, failed: 0);

    final Set<String> avatarNames = <String>{};
    for (final Map<String, Object?> pet
        in data['pets'] ?? const <Map<String, Object?>>[]) {
      final Object? avatar = pet['avatar_path'];
      if (avatar is String && avatar.isNotEmpty) {
        avatarNames.add(p.basename(avatar));
      }
    }

    final Directory base = await _documentsRoot();
    int restored = 0;
    int failed = 0;

    for (final ArchiveFile entry in entries) {
      // 只认 basename：ZIP 条目可以带 ../，直接拼会把文件写到文档根之外。
      final String name = p.basename(entry.name);
      if (name.isEmpty) continue;
      final String sub = avatarNames.contains(name) ? 'avatars' : 'attachments';
      try {
        final Directory dir = Directory(p.join(base.path, sub));
        if (!dir.existsSync()) await dir.create(recursive: true);
        final File target = File(p.join(dir.path, name));
        await target.writeAsBytes(entry.content as List<int>, flush: true);
        restored++;
      } catch (_) {
        // 单个文件失败（磁盘满 / 无权限）不回滚已恢复的数据库：
        // 数据库已经 commit 了，退回旧状态只会把用户刚恢复的数据也弄没。
        // 失败数交给调用方展示，让用户知道「图没全回来」。
        failed++;
      }
    }
    return FileRestoreReport(restored: restored, failed: failed);
  }

  /// 把「本服务写过的所有表」的表更新一次性补发出去。
  ///
  /// 为什么不用 `customStatement(..., updates: ...)`：DELETE 与 UPDATE 都走
  /// customStatement，drift 明确说明它不更新流查询；而且一次恢复要写 21 张表，
  /// 逐句补 updates 会触发几十次重查。统一在事务提交后发一次，既覆盖全部
  /// 三处写路径（restore / merge / clear），也只让界面刷新一遍。
  void notifyAllTables() {
    db.notifyUpdates(<TableUpdate>{
      for (final TableInfo<Table, dynamic> t in db.allTables)
        TableUpdate(t.actualTableName),
    });
  }

  /// 导出可读 JSON（明文）。
  ///
  /// **只给测试与排障用**：界面上的「导出」走 [exportSealedJson]（密文），
  /// 明文出口留在 API 上只是为了构造旧版文件、核对结构与读断言。加
  /// `@visibleForTesting` 就是把这层意思写进类型系统 —— 以后谁想从界面
  /// 再调它，analyze 会直接报 `invalid_use_of_visible_for_testing_member`。
  @visibleForTesting
  Future<String> exportJson() async => _buildExportJson(await dumpAll());

  /// 导出文件的格式名。明文与密文都是这个格式，只是密文要解开才看得到。
  static const String exportFormat = 'petcare-export';

  /// 导出文件的密文后缀 —— 与改加密之前的明文导出**同名同后缀**。
  ///
  /// 业主 2026-11-23 决定「导出文件名 / 入口位置不变、用户操作路径不变」，
  /// 所以这里不加 `.enc`：文件名里的时间戳让人能按时间找到自己那份，
  /// 后缀只是给系统的。内容是不是密文由字节头（`BackupCrypto.magic`）
  /// 判定，与文件名无关；导出弹窗里已经写明这是密文、拷到电脑上是乱码，
  /// 不要靠改后缀来暗示。
  static const String sealedExportSuffix = '.json';

  /// 字节头是不是 ZIP（`.petcare` 包）。不是 ZIP 就按导出文件处理。
  static bool looksLikeZip(List<int> bytes) =>
      bytes.length >= 2 && bytes[0] == 0x50 && bytes[1] == 0x4B;

  String _buildExportJson(Map<String, List<Map<String, Object?>>> data) =>
      const JsonEncoder.withIndent('  ').convert(<String, Object?>{
        'format': exportFormat,
        'exportedAt': DateTime.now().toIso8601String(),
        'schemaVersion': db.schemaVersion,
        'data': data,
      });

  /// 「导出全部数据」的密文快照落盘名。
  ///
  /// 纯函数、给 UI 与 SAF 共用：两个入口（系统选择器 / 私有目录兜底）
  /// 必须喊同一个名字，否则弹窗里写着 `petcare-export-….json`、用户
  /// 在文件管理器里看到的却是另一个（REPORT S3#10 的同一个毛病）。
  static String sealedExportName(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return 'petcare-export-${t.year}${two(t.month)}${two(t.day)}-'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}'
        '$sealedExportSuffix';
  }

  /// 导出「全库 JSON 快照」的密文字节（PRD v0.9 §4 P0-7 的 JSON 侧）。
  ///
  /// 与备份包里的 CSV 加密**同一把密钥、同一套算法**（Android Keystore
  /// AES-256-GCM），不另起一套：一台设备只该有一个备份密钥，否则用户
  /// 换机或卸载后两套数据一起报废。
  ///
  /// 三条底线：
  /// 1. 没有 Keystore（纯 Dart 测试 / 非 Android）时**直接失败**，不落明文；
  /// 2. 明文只在内存里存在，写完密文就没有引用；
  /// 3. 密文头部带魔数，导入侧据它区分新旧两种导出文件。
  Future<Uint8List> exportSealedJson() async {
    if (!await _crypto.isAvailable()) {
      throw StateError('这台设备上没有可用的加密密钥，导出已取消（不会落明文）');
    }
    // 与备份包同一套口令双槽：导出文件也要能在换机后打开，否则「换机带走
    // 数据」这句话在 JSON 这条路上仍然是假的。
    final Uint8List plain = Uint8List.fromList(
      utf8.encode(_buildExportJson(await dumpAll())),
    );
    return _runCryptoLocked(() async {
      await _applySealPassphrases();
      return _crypto.encrypt(plain);
    });
  }

  /// 解开一个导出文件：新格式密文先解密，旧版明文直接解析。
  ///
  /// 返回表数据与文件里自带的 schemaVersion（旧版可能没有这一项）。
  Future<ExportFilePayload> decodeExportFile(
    Uint8List bytes, {
    String? passphrase,
    Future<String?> Function()? askPassphrase,
  }) async {
    Uint8List body = bytes;
    bool sealed = false;
    if (BackupCrypto.looksSealed(bytes)) {
      body = await _openSealed(
        bytes,
        passphrase: passphrase,
        askPassphrase: askPassphrase,
      );
      sealed = true;
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(body));
    } on FormatException {
      // 口令问题走 [BackupPassphraseException]，能走到这里的只有「解开了但
      // 里面不是 JSON」与「本来就不是密文」两种，所以文案不再提密钥。
      throw FormatException(
        sealed
            ? '这个文件解开了，但里面不是 PetCare 的数据（可能被改过）'
            : '这个文件不是 PetCare 的导出文件',
      );
    }
    if (decoded is! Map) {
      throw const FormatException('导出文件格式不对');
    }
    final Object? format = decoded['format'];
    if (format is String && format != exportFormat) {
      throw FormatException('不认识的导出格式：$format');
    }
    final Object? rawData = decoded['data'];
    if (rawData is! Map) {
      throw const FormatException('导出文件里没有 data');
    }
    final Map<String, List<Map<String, Object?>>> data =
        <String, List<Map<String, Object?>>>{};
    rawData.forEach((Object? table, Object? rows) {
      if (table is! String || rows is! List) return;
      data[table] = rows
          .whereType<Map<Object?, Object?>>()
          .map(
            (Map<Object?, Object?> r) => r.map(
              (Object? k, Object? v) => MapEntry<String, Object?>('$k', v),
            ),
          )
          .toList();
    });
    final Object? schema = decoded['schemaVersion'];
    return ExportFilePayload(
      data: data,
      schemaVersion: schema is int ? schema : null,
      sealed: sealed,
    );
  }

  /// 从导出文件导入（[merge] 决定替换还是合并）。
  ///
  /// 与 `.petcare` 包的两条路径共用同一份写库内核，差别只在「文件里有没有
  /// 附件字节」—— JSON 快照不含附件，所以文件明细恒为 0，界面要如实说明。
  Future<ImportOutcome> importExportBytes(
    Uint8List bytes, {
    required bool merge,
    String? passphrase,
    Future<String?> Function()? askPassphrase,
  }) async {
    final ExportFilePayload payload = await decodeExportFile(
      bytes,
      passphrase: passphrase,
      askPassphrase: askPassphrase,
    );
    final int? schema = payload.schemaVersion;
    if (schema != null && schema > db.schemaVersion) {
      throw StateError(
        '这个文件来自更新版本的 App（schema v$schema，当前 v${db.schemaVersion}）。'
        '先把 App 升级再导入，否则会丢字段。',
      );
    }

    if (merge) {
      final int merged = await _mergeTables(payload.data);
      notifyAllTables();
      // JSON 快照不含附件字节，文件明细恒为空 —— 用现成的 [MergeFileReport.empty]。
      return ImportOutcome.merged(
        MergeResult(mergedRows: merged, files: const MergeFileReport.empty()),
      );
    }

    final File safety = await createBackup(kind: 'auto');
    final int rowCount;
    await db.customStatement('PRAGMA foreign_keys = OFF');
    try {
      rowCount = await _replaceTables(payload.data);
    } finally {
      await db.customStatement('PRAGMA foreign_keys = ON');
    }
    notifyAllTables();

    final List<QueryRow> check = await db
        .customSelect('PRAGMA quick_check')
        .get();
    final String status = '${check.first.data.values.first}';
    if (status != 'ok') {
      throw StateError(
        '导入后数据库自检失败（$status）。导入前的数据已备份在 '
        '${p.basename(safety.path)}，可以再恢复回去。',
      );
    }
    return ImportOutcome.replaced(
      RestoreResult(
        rowCount: rowCount,
        tableCount: payload.data.length,
        safetyBackup: safety,
        createdAt: null,
      ),
    );
  }

  /// 打一个含 attachments/ 的完整包，返回 ZIP 字节（不落盘）。
  ///
  /// 与 [createBackup] 共用 [_packArchive]：只差「字节给调用方还是写文件」。
  Future<Uint8List> buildBackupBytes({String kind = 'manual'}) async {
    final Map<String, List<Map<String, Object?>>> data = await dumpAll();
    final Archive archive = await _packArchive(
      kind: kind,
      stamp: DateTime.now(),
      data: data,
    );

    final List<int> zipped = ZipEncoder().encode(archive);
    if (zipped.isEmpty) {
      throw StateError('打包失败：ZIP 编码返回空');
    }
    return Uint8List.fromList(zipped);
  }

  /// 经 SAF 把备份包写到用户选的位置。返回**实际落盘的文件名**（取消返回 null）。
  ///
  /// 为什么返回实际名而不是自己建议的名：SAF 按 MIME 补后缀，建议名
  /// `petcare-backup-….petcare` 配 `application/zip` 到手是
  /// `petcare-backup-….petcare.zip`。以前提示里报的是前者，用户在文件
  /// 管理器里找不到同名文件（REPORT S3#10）。现在写完回查一次，
  /// 有真名就用真名，查不到才退回建议名。
  Future<String?> exportViaSaf(SafFileBridge bridge) async {
    final String suggested = 'petcare-backup-${_stamp(DateTime.now())}.petcare';
    final String? uri = await bridge.createFile(suggestedName: suggested);
    if (uri == null) return null;
    final Uint8List bytes = await buildBackupBytes();
    await bridge.writeBytes(uri, bytes);
    final PickedDocument? actual = await bridge.describe(uri);
    return actual?.displayName ?? suggested;
  }

  /// 「导出全部数据」走 SAF：把密文 JSON 快照写到用户选的位置。
  ///
  /// 与 [exportSealedJson] 的分工：那个只产字节，这个负责「落到用户拿得到
  /// 的地方」。以前设置页把字节写进应用私有目录，再在弹窗里告诉用户
  /// 「这个目录是私有的，得连电脑才能拷出来」—— 那等于没导出
  /// （REPORT S2#2）。返回实际落盘名，取消返回 null。
  Future<String?> exportSealedViaSaf(SafFileBridge bridge) async {
    final Uint8List sealed = await exportSealedJson();
    final String suggested = sealedExportName(DateTime.now());
    final String? uri = await bridge.createFile(
      suggestedName: suggested,
      mimeType: safJsonMimeType,
    );
    if (uri == null) return null;
    await bridge.writeBytes(uri, sealed);
    final PickedDocument? actual = await bridge.describe(uri);
    return actual?.displayName ?? suggested;
  }

  /// 从 SAF 选中文件读字节并恢复。返回 null = 用户取消。
  ///
  /// 两种模式走的是两条不同语义的路径，返回结构也不同，
  /// 统一包成 [ImportOutcome]：调用方不用再靠 `null` 猜是哪一种。
  Future<ImportOutcome?> restoreViaSaf(
    SafFileBridge bridge, {
    required bool merge,
    String? passphrase,
    Future<String?> Function()? askPassphrase,
  }) async {
    final String? uri = await bridge.pickFile();
    if (uri == null) return null;
    final Uint8List bytes = await bridge.readBytes(uri);

    // 导出文件（新格式密文，或用户以前导出的明文 JSON）与 `.petcare` 包
    // 走同一个入口：用户不该为了「导入以前的 JSON」再去找第二个按钮。
    // 判定只看字节头 —— 文件选择器不给可靠 mime，扩展名也可能是用户改过的。
    if (!looksLikeZip(bytes)) {
      return importExportBytes(
        bytes,
        merge: merge,
        passphrase: passphrase,
        askPassphrase: askPassphrase,
      );
    }

    final File tmp = File(
      '${(await getTemporaryDirectory()).path}'
      '/restore-${DateTime.now().millisecondsSinceEpoch}.petcare',
    );
    await tmp.writeAsBytes(bytes, flush: true);
    try {
      if (merge) {
        // PC-009 补漏：合并分支过去直接 return，附件永远不落盘。
        // 这里改走 mergeWithFiles，把附件/头像写盘明细一并带回给界面。
        return ImportOutcome.merged(
          await mergeWithFiles(
            tmp,
            passphrase: passphrase,
            askPassphrase: askPassphrase,
          ),
        );
      }
      return ImportOutcome.replaced(
        await restoreFrom(
          tmp,
          passphrase: passphrase,
          askPassphrase: askPassphrase,
        ),
      );
    } finally {
      if (tmp.existsSync()) tmp.deleteSync();
    }
  }

  /// 合并恢复：逐表 upsert，同一行（同 id）按 rev 高者胜。
  ///
  /// - 包里有、本地没有 → 插入；
  /// - 本地有、包里没有 → 保留；
  /// - 都有 → 包内行 rev > 本地 rev 才覆盖，否则保留本地。
  /// - 无 rev 列的表（species_profiles/redline_rules/ui_prefs/app_meta/
  ///   sync_conflicts）按主键 upsert，包内覆盖本地。
  ///
  /// 只增改不删，软删行照插（软删本来就是数据）。不先做安全备份——
  /// 这条路径设计上就是「补数据」而不是「换数据」，出问题也只是多几行。
  ///
  /// 返回值只报「合并了多少行」，附件/头像的落盘明细在 [mergeWithFiles]。
  /// 保留这个薄壳是为了不破坏既有调用点与既有测试语义。
  Future<int> mergeFrom(
    File file, {
    String? passphrase,
    Future<String?> Function()? askPassphrase,
  }) async =>
      (await mergeWithFiles(
        file,
        passphrase: passphrase,
        askPassphrase: askPassphrase,
      )).mergedRows;

  /// 合并恢复（PC-009 补漏版）：逐表 upsert 之后再写附件，返回含文件明细的结果。
  ///
  /// 与 [mergeFrom] 的差别只有返回值：过去合并分支在落盘之前就 return，
  /// `_restoreAttachments()` 永远轮不到调用，用户看到「已合并导入」但
  /// `attachments/`、`avatars/` 里一个文件都没有。
  Future<MergeResult> mergeWithFiles(
    File file, {
    String? passphrase,
    Future<String?> Function()? askPassphrase,
  }) async {
    final Map<String, Object?> manifest = await readManifest(file);
    final Object? schema = manifest['schemaVersion'];
    if (schema is int && schema > db.schemaVersion) {
      throw StateError(
        '这个包来自更新版本的 App（schema v$schema，当前 v${db.schemaVersion}）。'
        '先把 App 升级再恢复，否则会丢字段。',
      );
    }

    final Archive archive = ZipDecoder().decodeBytes(await file.readAsBytes());
    final Map<String, List<Map<String, Object?>>> data = await _readArchiveData(
      archive,
      passphrase: passphrase,
      askPassphrase: askPassphrase,
    );

    final int merged = await _mergeTables(data);

    // PC-009 补漏：合并路径过去在写盘之前就 return，附件永远落不了地。
    // 顺序与整体替换一致——先事务提交，再写文件，免得多出一堆没有主人的孤儿图。
    final MergeFileReport files = await _mergeAttachments(archive, data);

    // PC-018：merge 走的是 customInsert/customStatement，同样不会通知流。
    notifyAllTables();
    return MergeResult(mergedRows: merged, files: files);
  }

  /// 合并模式下的附件落盘：只写「目标缺失」或「包内更新」的文件。
  ///
  /// 合并语义是「按新旧保留，缺的补上」，所以这里**不能**无条件覆盖：
  /// 目标已存在且字节一致 → 记 [MergeFileReport.unchanged] 不重写；
  /// 目标已存在且比包内新 → 记 [MergeFileReport.keptNewer] 保留本地。
  ///
  /// 真正写字节仍然交给 [_restoreAttachments]——按 avatars/attachments 分流、
  /// 单文件失败不回滚数据库这些语义都在那里，这里只负责挑条目和不重复造轮子。
  /// 为了让「附件」「头像」两个口径都能给出准确数字，分两批各调一次。
  Future<MergeFileReport> _mergeAttachments(
    Archive archive,
    Map<String, List<Map<String, Object?>>> data,
  ) async {
    final List<ArchiveFile> entries = archive.files
        .where((ArchiveFile f) => f.isFile)
        .where((ArchiveFile f) => f.name.startsWith('attachments/'))
        .toList();
    if (entries.isEmpty) return const MergeFileReport.empty();

    final Directory base = await _documentsRoot();
    final Set<String> avatarNames = _avatarFileNames(data);

    final Archive pendingAvatars = Archive();
    final Archive pendingAttachments = Archive();
    int keptNewer = 0;
    int unchanged = 0;

    for (final ArchiveFile entry in entries) {
      // 只认 basename：ZIP 条目可以带 ../，直接拼会把文件写到文档根之外
      //（与 [_restoreAttachments] 同一口径）。
      final String name = p.basename(entry.name);
      if (name.isEmpty) continue;
      final String sub = avatarNames.contains(name) ? 'avatars' : 'attachments';
      final File local = File(p.join(base.path, sub, name));
      final _MergeFileState state = _compareWithLocal(entry, local);
      if (state == _MergeFileState.identical) {
        unchanged++;
        continue;
      }
      if (state == _MergeFileState.localNewer) {
        keptNewer++;
        continue;
      }
      (sub == 'avatars' ? pendingAvatars : pendingAttachments).addFile(entry);
    }

    final FileRestoreReport avatars =
        await _restoreAttachments(pendingAvatars, data);
    final FileRestoreReport attachments =
        await _restoreAttachments(pendingAttachments, data);

    return MergeFileReport(
      restoredAvatars: avatars.restored,
      restoredAttachments: attachments.restored,
      failedFiles: avatars.failed + attachments.failed,
      keptNewer: keptNewer,
      unchanged: unchanged,
    );
  }

  /// 目标缺失 / 内容一致 / 本地更新 / 包内更新——合并语义要区分的四种情形。
  ///
  /// 「内容一致」单列，是因为它既不该覆盖写一遍，也不该被说成「本地较新已保留」，
  /// 否则提示里的数字对不上用户看到的文件。
  static _MergeFileState _compareWithLocal(ArchiveFile entry, File local) {
    if (!local.existsSync()) return _MergeFileState.missing;
    final List<int> incoming = entry.content;
    DateTime? localTime;
    try {
      final List<int> existing = local.readAsBytesSync();
      if (existing.length == incoming.length) {
        bool same = true;
        for (int i = 0; i < existing.length; i++) {
          if (existing[i] != incoming[i]) {
            same = false;
            break;
          }
        }
        if (same) return _MergeFileState.identical;
      }
      localTime = local.statSync().modified;
    } on FileSystemException {
      // 读不出来（同名目录 / 权限 / 竞态删除）就当本地不可信，走覆盖分支，
      // 让真实的写入结果去报成功或失败，别在这里悄悄吞掉一个没回来的附件。
      return _MergeFileState.packageNewer;
    }
    // ZIP 时间戳只到秒；本地不更旧时保留本地，宁可少覆盖一次也不要冲掉
    // 用户手上更新的图片。
    return entry.lastModTime * 1000 > localTime.millisecondsSinceEpoch
        ? _MergeFileState.packageNewer
        : _MergeFileState.localNewer;
  }

  /// data.json 里 `pets.avatar_path` 指向的文件名集合（只看 basename）。
  static Set<String> _avatarFileNames(
    Map<String, List<Map<String, Object?>>> data,
  ) {
    final Set<String> names = <String>{};
    for (final Map<String, Object?> pet
        in data['pets'] ?? const <Map<String, Object?>>[]) {
      final Object? avatar = pet['avatar_path'];
      if (avatar is String && avatar.isNotEmpty) names.add(p.basename(avatar));
    }
    return names;
  }

  Future<void> _insertRow(String table, Map<String, Object?> row) async {
    final String cols = row.keys.map(_quote).join(', ');
    final String marks = List<String>.filled(row.length, '?').join(', ');
    await db.customInsert(
      'INSERT INTO ${_quote(table)} ($cols) VALUES ($marks)',
      variables: row.values.map(Variable.new).toList(),
    );
  }

  Future<void> _updateRow(
    String table,
    String pk,
    Object? key,
    Map<String, Object?> row,
  ) async {
    final String sets =
        row.keys.map((String c) => '${_quote(c)} = ?').join(', ');
    await db.customStatement(
      'UPDATE ${_quote(table)} SET $sets WHERE ${_quote(pk)} = ?',
      <Object?>[...row.values, key],
    );
  }

  static String _quote(String name) => '"$name"';

  static String _stamp(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}${two(t.month)}${two(t.day)}-'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}';
  }
}

/// 附件/头像落盘的结果。单独一个类，跟着 [RestoreResult] 一起返回。
class FileRestoreReport {
  const FileRestoreReport({required this.restored, required this.failed});

  /// 成功写回磁盘的文件数。
  final int restored;

  /// 写失败的文件数（磁盘满 / 无权限）。数据库已经提交，不因它回滚。
  final int failed;

  bool get isEmpty => restored == 0 && failed == 0;
}

/// 一个导出文件解出来的内容（新格式密文或旧版明文都走这一个结构）。
class ExportFilePayload {
  const ExportFilePayload({
    required this.data,
    required this.sealed,
    this.schemaVersion,
  });

  /// 表名 → 行列表，与 `dumpAll()` 同形。
  final Map<String, List<Map<String, Object?>>> data;

  /// 是否来自密文文件（旧版明文为 false）。
  final bool sealed;

  /// 文件里自带的 schema 版本；旧版明文可能没有这一项。
  final int? schemaVersion;
}

class RestoreResult {
  const RestoreResult({
    required this.rowCount,
    required this.tableCount,
    required this.safetyBackup,
    required this.createdAt,
    this.restoredFiles = 0,
    this.failedFiles = 0,
  });

  final int rowCount;
  final int tableCount;
  final File safetyBackup;
  final DateTime? createdAt;

  /// 恢复出来的附件/头像文件数（PC-009）。v1 老包里没有附件条目，恒为 0。
  final int restoredFiles;

  /// 写盘失败的文件数。>0 时界面要告诉用户「图没全回来」。
  final int failedFiles;
}

/// 合并模式下附件/头像写盘的明细（PC-009 补漏）。
///
/// 与 [FileRestoreReport] 的差别：合并语义下「目标已存在且不比包内旧」是**正常结果**，
/// 不是失败，所以单列 [keptNewer]；附件与头像也拆开计数，因为界面文案要分别说
/// 「恢复附件 2 个、头像 1 个」。
class MergeFileReport {
  const MergeFileReport({
    required this.restoredAvatars,
    required this.restoredAttachments,
    required this.failedFiles,
    required this.keptNewer,
    this.unchanged = 0,
  });

  const MergeFileReport.empty()
      : restoredAvatars = 0,
        restoredAttachments = 0,
        failedFiles = 0,
        keptNewer = 0,
        unchanged = 0;

  /// 写回磁盘的头像数。
  final int restoredAvatars;

  /// 写回磁盘的附件数。
  final int restoredAttachments;

  /// 写失败的文件数（磁盘满 / 无权限），附件与头像合计。
  final int failedFiles;

  /// 本地已有、且比包内新而保留原样的文件数（合并语义的正常结果）。
  final int keptNewer;

  /// 本地已有且字节与包内完全一致的文件数——不重写、也不算「保留较新」。
  final int unchanged;

  int get restoredTotal => restoredAvatars + restoredAttachments;
}

/// 合并模式下单个附件条目与本地文件的比对结论。
enum _MergeFileState {
  /// 本地没有这个文件 → 必须写回。
  missing,

  /// 字节完全一致 → 跳过，不重复写盘。
  identical,

  /// 本地文件比包内条目新 → 保留本地，不覆盖。
  localNewer,

  /// 包内条目更新 → 覆盖本地。
  packageNewer,
}

/// 合并恢复的完整结果：合并行数 + 附件落盘明细。
class MergeResult {
  const MergeResult({required this.mergedRows, required this.files});

  /// 插入或覆盖的行数（与老 [BackupService.mergeFrom] 的返回值同义）。
  final int mergedRows;

  /// 附件/头像落盘明细。
  final MergeFileReport files;
}

/// 导入结果：两种模式语义不同，包一层让调用方不必靠 `null` 猜。
class ImportOutcome {
  const ImportOutcome._({this.merged, this.replaced});

  /// 合并模式的结果。
  final MergeResult? merged;

  /// 整体替换模式的结果。
  final RestoreResult? replaced;

  factory ImportOutcome.merged(MergeResult r) => ImportOutcome._(merged: r);
  factory ImportOutcome.replaced(RestoreResult r) =>
      ImportOutcome._(replaced: r);

  bool get isMerge => merged != null;
}
