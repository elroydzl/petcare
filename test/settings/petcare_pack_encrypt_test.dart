import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/settings/data/backup_crypto.dart';
import 'package:petcare/features/settings/data/backup_service.dart';

/// 2026-11-24 业主裁决：`.petcare` 包内数据也要加密。
///
/// 备份包是最容易被拷走的东西（U 盘、网盘、微信传给自己），所以它比导出
/// 更值得这条硬线：包里不许有明文 data.json。
class _FakeCrypto extends BackupCrypto {
  _FakeCrypto() : super(channel: const MethodChannel('test/never_called'));

  bool available = true;
  int encryptCalls = 0;

  @override
  Future<bool> isAvailable() async => available;

  /// 极简「加密」：逐字节取反。只证明「进包的是密文、能原样解回」。
  /// 真 AES-256-GCM 在 `android/.../BackupCrypto.kt`，由真机用例证明。
  @override
  Future<Uint8List> encrypt(Uint8List plain) async {
    encryptCalls++;
    final Uint8List out = Uint8List(plain.length);
    for (int i = 0; i < plain.length; i++) {
      out[i] = 0xFF - plain[i];
    }
    return out;
  }

  @override
  Future<Uint8List> decrypt(Uint8List sealed) async {
    final Uint8List out = Uint8List(sealed.length);
    for (int i = 0; i < sealed.length; i++) {
      out[i] = 0xFF - sealed[i];
    }
    return out;
  }
}

Future<AppDatabase> _newDb({String petName = '乔治'}) async {
  final AppDatabase db = AppDatabase(NativeDatabase.memory());
  final int now = DateTime.now().millisecondsSinceEpoch;
  await db
      .into(db.pets)
      .insert(
        PetsCompanion.insert(
          id: 'pet-1',
          ownerId: const Value<String>('o'),
          name: petName,
          species: 'cat',
          createdAt: now,
          updatedAt: now,
        ),
      );
  return db;
}

/// 造一个「旧格式」包：manifest + 明文 data.json（没有 data.json.enc）。
Future<File> _legacyPack(AppDatabase db, Directory root) async {
  final Map<String, List<Map<String, Object?>>> data =
      <String, List<Map<String, Object?>>>{
        'pets': <Map<String, Object?>>[
          <String, Object?>{
            'id': 'pet-1',
            'owner_id': 'o',
            'name': '老包',
            'species': 'cat',
            'created_at': DateTime.now().millisecondsSinceEpoch,
            'updated_at': DateTime.now().millisecondsSinceEpoch,
          },
        ],
      };
  final Map<String, Object?> manifest = <String, Object?>{
    'format': 'petcare-backup',
    'formatVersion': 2,
    'schemaVersion': db.schemaVersion,
    'createdAt': DateTime.now().toIso8601String(),
    'kind': 'manual',
    'rowCount': 1,
    'tableCount': 1,
    'app': 'PetCare 0.2',
  };
  final Archive archive = Archive();
  void add(String name, List<int> bytes) =>
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
  add(
    BackupService.manifestName,
    utf8.encode(const JsonEncoder.withIndent('  ').convert(manifest)),
  );
  add(BackupService.dataName, utf8.encode(jsonEncode(data)));
  final Directory dir = Directory('${root.path}/legacy')..createSync(recursive: true);
  final File file = File('${dir.path}/legacy.petcare');
  await file.writeAsBytes(ZipEncoder().encode(archive));
  return file;
}

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('petcare-pack-'));
  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  Archive open(Uint8List bytes) => ZipDecoder().decodeBytes(bytes);

  ArchiveFile? entry(Archive a, String name) {
    for (final ArchiveFile f in a.files) {
      if (f.name == name) return f;
    }
    return null;
  }

  group('P 组：.petcare 包内 data 加密', () {
    test('P1 新包里没有明文 data.json，只有 data.json.enc，且明文关键字段不可见', () async {
      final AppDatabase db = await _newDb();
      final BackupService svc = BackupService(
        db,
        rootDir: root,
        crypto: _FakeCrypto(),
      );
      final File file = await svc.createBackup(kind: 'manual');
      final Archive a = open(await file.readAsBytes());

      expect(
        entry(a, BackupService.dataName),
        isNull,
        reason: '包内不该再有明文 data.json',
      );
      final ArchiveFile? sealed = entry(a, BackupService.dataSealedName);
      expect(sealed, isNotNull, reason: '应写入 data.json.enc');

      final String asText = latin1.decode(sealed!.content as List<int>, allowInvalid: true);
      for (final String marker in <String>['petcare', 'owner_id', '乔治', 'pets']) {
        expect(
          asText.contains(marker),
          isFalse,
          reason: '密文里不该出现明文片段：$marker',
        );
      }

      final ArchiveFile mf = entry(a, BackupService.manifestName)!;
      final Map<String, Object?> manifest =
          Map<String, Object?>.from(jsonDecode(utf8.decode(mf.content as List<int>)) as Map);
      // S13：密钥来源从 Keystore 换成口令双槽，载荷仍是 AES-256-GCM。
      expect(manifest['dataCipher'], 'AES-256-GCM/PBKDF2');

      await db.close();
    });

    test('P2 密文包能恢复：解回来数据一致', () async {
      final AppDatabase src = await _newDb(petName: '乔治');
      final BackupService out = BackupService(src, rootDir: root, crypto: _FakeCrypto());
      final File file = await out.createBackup(kind: 'manual');

      final AppDatabase dst = await _newDb(petName: '占位');
      final BackupService into = BackupService(dst, rootDir: root, crypto: _FakeCrypto());
      final RestoreResult r = await into.restoreFrom(file);
      expect(r.rowCount, greaterThan(0));

      final Pet row = await (dst.select(dst.pets)..where((t) => t.id.equals('pet-1')))
          .getSingle();
      expect(row.name, '乔治');

      await src.close();
      await dst.close();
    });

    test('P3 旧明文包仍然能导入（向后兼容）', () async {
      final AppDatabase src = await _newDb();
      final File old = await _legacyPack(src, root);

      final AppDatabase dst = await _newDb(petName: '占位');
      final BackupService into = BackupService(dst, rootDir: root, crypto: _FakeCrypto());
      final RestoreResult r = await into.restoreFrom(old);
      expect(r.rowCount, greaterThan(0));

      final Pet row = await (dst.select(dst.pets)..where((t) => t.id.equals('pet-1')))
          .getSingle();
      expect(row.name, '老包');

      await src.close();
      await dst.close();
    });

    test('P4 没有 Keystore 时整次备份硬失败，不留半成品包', () async {
      final AppDatabase db = await _newDb();
      final _FakeCrypto crypto = _FakeCrypto()..available = false;
      final BackupService svc = BackupService(db, rootDir: root, crypto: crypto);

      final List<String> before = root
          .listSync(recursive: true)
          .whereType<File>()
          .map((File f) => f.path)
          .where((String p) => p.endsWith('.petcare'))
          .toList();

      await expectLater(
        svc.createBackup(kind: 'manual'),
        throwsA(
          isA<StateError>().having(
            (StateError e) => e.message,
            'message',
            contains('不会落明文'),
          ),
        ),
      );

      final List<String> after = root
          .listSync(recursive: true)
          .whereType<File>()
          .map((File f) => f.path)
          .where((String p) => p.endsWith('.petcare'))
          .toList();
      expect(after, before, reason: '失败路径不该留下新的包');
      expect(crypto.encryptCalls, 0, reason: '不可用时不该走到加密调用');
      await db.close();
    });
  });
}
