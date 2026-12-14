import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/settings/data/backup_crypto.dart';
import 'package:petcare/features/settings/data/backup_service.dart';
import 'package:petcare/features/settings/data/saf_file_bridge.dart';

/// JSON 导出加密（2026-11-23 业主决定：与 CSV 同规格，AES-256-GCM + Keystore）。
///
/// 要钉住四件事：
/// 1. 导出的字节是**密文**（带魔数头、不含任何可读字段名）；
/// 2. 密文能被本 App 导入还原（替换与合并两种模式都通）；
/// 3. 用户以前导出的**明文** JSON 仍能导入（自动识别，不让旧文件作废）；
/// 4. 没有 Keystore 的设备上导出**直接失败**，绝不悄悄落明文。
///
/// 真机的 Keystore 由 `android/.../BackupCrypto.kt` 提供，这里用假实现把
/// 「格式与流程」钉死；通道是否真通由 `integration_test/json_export_test.dart`
/// 在真机上证明。
class _FakeCrypto extends BackupCrypto {
  _FakeCrypto({this.available = true})
    : super(channel: const MethodChannel('test/never_called'));

  final bool available;

  /// 「加密」= 魔数头 + 逐字节取反。只要头与体都在，就够证明
  /// 「落盘的是密文、能原样解回、导入侧认得出新格式」。
  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<Uint8List> encrypt(Uint8List plain) async {
    final Uint8List out = Uint8List(BackupCrypto.magic.length + plain.length);
    out.setRange(0, BackupCrypto.magic.length, BackupCrypto.magic);
    for (int i = 0; i < plain.length; i++) {
      out[BackupCrypto.magic.length + i] = 0xFF - plain[i];
    }
    return out;
  }

  @override
  Future<Uint8List> decrypt(Uint8List blob) async {
    if (!BackupCrypto.looksSealed(blob)) {
      throw const FormatException('不是密文');
    }
    final Uint8List body = blob.sublist(BackupCrypto.magic.length);
    final Uint8List out = Uint8List(body.length);
    for (int i = 0; i < body.length; i++) {
      out[i] = 0xFF - body[i];
    }
    return out;
  }
}

class _FakeBridge extends SafFileBridge {
  _FakeBridge(this.bytes);

  final Uint8List bytes;

  @override
  Future<String?> pickFile() async => 'content://petcare/test/export';

  @override
  Future<Uint8List> readBytes(String uri, {int? maxBytes}) async => bytes;

  @override
  Future<void> writeBytes(String uri, Uint8List bytes) async {}
}

void main() {
  late AppDatabase db;
  late Directory tmp;
  late BackupService svc;

  setUp(() async {
    db = AppDatabase.memory();
    tmp = await Directory.systemTemp.createTemp('petcare_json_export_test');
    svc = BackupService(db, rootDir: tmp, crypto: _FakeCrypto());
  });

  tearDown(() async {
    await db.close();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<void> seed() async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            dailyMetricsJson: '["weight"]',
          ),
        );
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '乔治',
            species: 'cat',
            createdAt: now,
            updatedAt: now,
          ),
        );
  }

  group('J 组：JSON 导出加密（AES-256-GCM 同规格）', () {
    test('J1 导出的是密文：带魔数头，且不含任何可读字段', () async {
      await seed();
      final Uint8List sealed = await svc.exportSealedJson();

      expect(BackupCrypto.looksSealed(sealed), isTrue);
      final String asText = String.fromCharCodes(sealed);
      expect(asText, isNot(contains('owner_id')));
      expect(asText, isNot(contains('petcare-export')));
      expect(asText, isNot(contains('乔治')));
    });

    test('J2 密文能被本 App 替换导入还原', () async {
      await seed();
      final Uint8List sealed = await svc.exportSealedJson();

      await db.customStatement('DELETE FROM pets');
      expect(await db.select(db.pets).get(), isEmpty);

      final ImportOutcome outcome =
          await svc.importExportBytes(sealed, merge: false);
      expect(outcome.replaced, isNotNull);
      expect(outcome.replaced!.rowCount, greaterThan(0));
      // JSON 快照不含附件字节：文件明细必须如实为 0，不能让界面以为图回来了。
      expect(outcome.replaced!.restoredFiles, 0);
      expect(outcome.replaced!.failedFiles, 0);

      final List<Pet> pets = await db.select(db.pets).get();
      expect(pets.length, 1);
      expect(pets.first.name, '乔治');
    });

    test('J3 密文能按合并模式导入（只增改、不删本地）', () async {
      await seed();
      final Uint8List sealed = await svc.exportSealedJson();

      // 本地删掉那只宠物，合并应当把它补回来。
      await db.customStatement('DELETE FROM pets');
      final ImportOutcome outcome =
          await svc.importExportBytes(sealed, merge: true);
      expect(outcome.merged, isNotNull);
      expect(outcome.merged!.mergedRows, greaterThan(0));
      expect(outcome.merged!.files.restoredTotal, 0);

      final List<Pet> pets = await db.select(db.pets).get();
      expect(pets.map((Pet p) => p.name), contains('乔治'));
    });

    test('J4 旧版明文 JSON 仍能导入（自动识别，文件不作废）', () async {
      await seed();
      // 手工构造旧版导出文件：明文、结构与 exportJson() 一致。
      final Map<String, List<Map<String, Object?>>> data = await svc.dumpAll();
      final String legacy = const JsonEncoder.withIndent('  ').convert(
        <String, Object?>{
          'format': 'petcare-export',
          'exportedAt': '2026-11-20T10:00:00.000',
          'schemaVersion': db.schemaVersion,
          'data': data,
        },
      );
      expect(legacy, contains('petcare-export'));

      final ExportFilePayload payload =
          await svc.decodeExportFile(Uint8List.fromList(utf8.encode(legacy)));
      expect(payload.sealed, isFalse);
      expect(payload.data['pets'], isNotEmpty);

      await db.customStatement('DELETE FROM pets');
      final ImportOutcome outcome = await svc.importExportBytes(
        Uint8List.fromList(utf8.encode(legacy)),
        merge: false,
      );
      expect(outcome.replaced!.rowCount, greaterThan(0));
      expect((await db.select(db.pets).get()).first.name, '乔治');
    });

    test('J5 没有 Keystore 时导出直接失败，不退回明文', () async {
      final BackupService noCrypto = BackupService(
        db,
        rootDir: tmp,
        crypto: _FakeCrypto(available: false),
      );
      await seed();
      await expectLater(
        noCrypto.exportSealedJson(),
        throwsA(isA<StateError>()),
      );
    });

    test('J6 文件来自更新版本的 App：拒绝导入并说明原因', () async {
      final String future = const JsonEncoder.withIndent('  ').convert(
        <String, Object?>{
          'format': 'petcare-export',
          'schemaVersion': db.schemaVersion + 1,
          'data': <String, Object?>{'pets': <Object?>[]},
        },
      );
      await expectLater(
        svc.importExportBytes(Uint8List.fromList(utf8.encode(future)), merge: false),
        throwsA(isA<StateError>()),
      );
    });

    test('J7 不是 PetCare 导出文件：给可读错误而不是崩在 decode', () async {
      await expectLater(
        svc.importExportBytes(
          Uint8List.fromList(utf8.encode('{"hello":"world"}')),
          merge: false,
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('J8 导入入口按字节分流：选中导出文件就走 JSON 路径', () async {
      await seed();
      final Uint8List sealed = await svc.exportSealedJson();
      await db.customStatement('DELETE FROM pets');

      final ImportOutcome? outcome = await svc.restoreViaSaf(
        _FakeBridge(sealed),
        merge: false,
      );
      expect(outcome, isNotNull);
      expect(outcome!.replaced, isNotNull);
      expect((await db.select(db.pets).get()).first.name, '乔治');
    });

    test('J9 导入入口仍认得 .petcare 包（ZIP 分流没被改坏）', () async {
      // ZIP 分支会把字节先落到 getTemporaryDirectory()，单元测试里没有平台
      // 通道 —— 与 backup_saf_test 一样把它指到 tmp，SAF 桥用假实现。
      TestWidgetsFlutterBinding.ensureInitialized();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (MethodCall call) async => tmp.path,
      );
      await seed();
      final Uint8List zip = await svc.buildBackupBytes();
      expect(BackupService.looksLikeZip(zip), isTrue);

      await db.customStatement('DELETE FROM pets');
      final ImportOutcome? outcome = await svc.restoreViaSaf(
        _FakeBridge(zip),
        merge: false,
      );
      expect(outcome!.replaced, isNotNull);
      expect((await db.select(db.pets).get()).first.name, '乔治');
    });
  });
}
