import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/settings/data/backup_crypto.dart';
import 'package:petcare/features/settings/data/backup_service.dart';
import 'package:petcare/features/settings/data/csv_dump.dart';

/// A2（PRD §4 P0-7、§10 A6）：CSV 落盘即密文。
///
/// 三件事必须成立：
/// 1. 备份包里出现 `csv/<表>.csv.enc`，且**不含**明文表头；
/// 2. 用同一把密钥能解回原 CSV（可回滚 / 可排障）；
/// 3. 没有 Keystore 的设备上**不写 CSV**，绝不退回明文。
///
/// 真机上的 Keystore 由 `android/.../BackupCrypto.kt` 提供；这里用假实现把
/// 「格式与流程」钉住，真机部分由 integration 用例证明通道真的通。
class _FakeCrypto extends BackupCrypto {
  _FakeCrypto({this.available = true})
    : super(channel: const MethodChannel('test/never_called'));

  final bool available;

  /// 极简「加密」：反转字节。只要能证明「进包的是密文、能原样解回」就够，
  /// 真正的 AES-256-GCM 在 Android 侧，不在这层测。
  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<Uint8List> encrypt(Uint8List plain) async {
    final Uint8List out = Uint8List(plain.length);
    for (int i = 0; i < plain.length; i++) {
      out[i] = 0xFF - plain[i];
    }
    return out;
  }

  @override
  Future<Uint8List> decrypt(Uint8List blob) async => encrypt(blob);
}

void main() {
  group('CSV 序列化（纯函数）', () {
    test('逗号 / 引号 / 换行都按 RFC 4180 转义', () {
      final String csv = encodeCsv(<Map<String, Object?>>[
        <String, Object?>{
          'id': 'p1',
          'note': '医生说,"少吃"',
          'multi': '第一行\n第二行',
          'empty': null,
        },
      ]);
      final List<String> lines = csv.split('\n');
      expect(lines.first, 'id,note,multi,empty');
      expect(csv, contains('"医生说,""少吃"""'));
      expect(csv, contains('"第一行\n第二行"'));
      // null 就是空列，不写 "null"。
      expect(csv, isNot(contains('null')));
    });

    test('缺列的行不会吞掉后面的新列', () {
      final String csv = encodeCsv(<Map<String, Object?>>[
        <String, Object?>{'a': 1},
        <String, Object?>{'a': 2, 'b': 3},
      ]);
      final List<String> lines = csv.trim().split('\n');
      expect(lines[0], 'a,b');
      expect(lines[1], '1,');
      expect(lines[2], '2,3');
    });

    test('布尔转 1/0，数字不带多余小数', () {
      final String csv = encodeCsv(<Map<String, Object?>>[
        <String, Object?>{'flag': true, 'off': false, 'grams': 4200.0},
      ]);
      final List<String> lines = csv.trim().split('\n');
      expect(lines[1], '1,0,4200.0');
    });
  });

  group('备份包里的 CSV 是密文', () {
    late AppDatabase db;
    late Directory tmp;

    setUp(() async {
      db = AppDatabase.memory();
      tmp = await Directory.systemTemp.createTemp('petcare_csv_enc');
    });

    tearDown(() async {
      await db.close();
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    Future<void> seed() async {
      final int now = DateTime.now().millisecondsSinceEpoch;
      await db.into(db.pets).insert(
            PetsCompanion.insert(
              id: 'pet-1',
              name: '乔治',
              species: 'cat',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db.into(db.weights).insert(
            WeightsCompanion.insert(
              id: 'w-1',
              petId: 'pet-1',
              grams: 5100,
              measuredAt: now,
              createdAt: now,
              updatedAt: now,
            ),
          );
    }

    Archive openArchive(List<int> bytes) =>
        ZipDecoder().decodeBytes(bytes);

    test('A2-1 有 Keystore：出现 csv/*.csv.enc，包里没有任何明文 CSV', () async {
      await seed();
      final BackupService svc = BackupService(
        db,
        rootDir: tmp,
        crypto: _FakeCrypto(),
      );
      final File file = await svc.createBackup(kind: 'manual');
      final Archive archive = openArchive(await file.readAsBytes());

      final List<String> names = archive.files.map((ArchiveFile f) => f.name).toList();
      final List<String> csvEntries =
          names.where((String n) => n.startsWith('csv/')).toList();
      expect(csvEntries, isNotEmpty, reason: '应该有加密 CSV 条目');
      expect(csvEntries.every((String n) => n.endsWith('.csv.enc')), isTrue);
      expect(csvEntries, contains('csv/pets.csv.enc'));
      expect(csvEntries, contains('csv/weights.csv.enc'));
      // 明文 CSV 绝不能出现在包里。
      expect(names.any((String n) => n.endsWith('.csv') && !n.endsWith('.enc')), isFalse);

      // 全包扫一遍：明文表头 "id,owner_id" 只可能出现在 data.json 里，
      // 不能出现在 csv 条目中。
      for (final String entry in csvEntries) {
        final Uint8List body = Uint8List.fromList(
          archive.files.firstWhere((ArchiveFile f) => f.name == entry).content,
        );
        final String asText = latin1.decode(body, allowInvalid: true);
        expect(asText, isNot(contains('owner_id')), reason: '$entry 疑似明文');
        expect(asText, isNot(contains('乔治')), reason: '$entry 疑似含明文数据');
      }

      // manifest 记录了口径，便于以后排查「这个包为什么没有 CSV」。
      final ArchiveFile manifestFile =
          archive.files.firstWhere((ArchiveFile f) => f.name == 'manifest.json');
      final Map<String, dynamic> manifest =
          jsonDecode(utf8.decode(manifestFile.content)) as Map<String, dynamic>;
      expect(manifest['csvTables'], csvEntries.length);
      // S13 起 CSV 与 data 同步改成口令双槽（PBKDF2 派生 + AES-256-GCM），
      // 不再是绑在 Keystore 上的密钥。
      expect(manifest['csvCipher'], 'AES-256-GCM/PBKDF2');
    });

    test('A2-2 同一把密钥能解回原 CSV', () async {
      await seed();
      final _FakeCrypto crypto = _FakeCrypto();
      final BackupService svc = BackupService(db, rootDir: tmp, crypto: crypto);
      final File file = await svc.createBackup(kind: 'manual');
      final Archive archive = openArchive(await file.readAsBytes());

      final ArchiveFile petsEntry =
          archive.files.firstWhere((ArchiveFile f) => f.name == 'csv/pets.csv.enc');
      final Uint8List plain = await crypto.decrypt(
        Uint8List.fromList(petsEntry.content),
      );
      final String csv = utf8.decode(plain);
      expect(csv.split('\n').first, contains('id,owner_id'));
      expect(csv, contains('乔治'));
    });

    // 2026-11-24 语义变更（业主裁决：包里数据也加密）：一旦没有可用密钥，
    // 整次备份硬失败、不落任何包 —— 早先这条用例断言的「备份照做、只是不写
    // CSV」已经不存在了，因为那样必然要落一份明文 data.json 才能保住备份可用。
    // 这里改成钉住新的硬失败契约，原有「不写 CSV」由 A2-1（有密钥时写密文）
    // 与 P4（文件层：无密钥不落包）共同覆盖。
    test('A2-3 没有 Keystore：整次备份硬失败，不落包、不留明文', () async {
      await seed();
      final BackupService svc = BackupService(
        db,
        rootDir: tmp,
        crypto: _FakeCrypto(available: false),
      );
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
      final List<File> packs = tmp
          .listSync()
          .whereType<File>()
          .where((File f) => f.path.endsWith('.petcare'))
          .toList();
      expect(packs, isEmpty, reason: '失败时不许留半成品包');
    });
  });
}
