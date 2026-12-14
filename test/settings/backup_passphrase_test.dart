import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/settings/data/backup_crypto.dart';
import 'package:petcare/features/settings/data/backup_service.dart';

/// S13：换机恢复（口令双槽）。
///
/// 这一组的每一条都对应一个真实会发生的场景，全部在**两个不同的 AppDatabase
/// 实例**之间跑 —— 「换机」在测试里就是这个意思：源库做包，目标库（新的
/// crypto 实例、新的 rootDir、没有任何本机存的口令）去解。
///
/// 真 AES-256-GCM + PBKDF2 在 `android/.../BackupCrypto.kt`，由 S21 真机用例
/// 证明；这里用可复现的替身证明**协议语义**：几个槽、谁能开、改口令后旧包
/// 还能不能开、旧 v1 包在新机上给什么错误。
void main() {
  late Directory tmp;
  late Directory srcDocs;
  late Directory dstDocs;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('petcare_s13_test');
    srcDocs = Directory(p.join(tmp.path, 'src'))..createSync(recursive: true);
    dstDocs = Directory(p.join(tmp.path, 'dst'))..createSync(recursive: true);
  });

  tearDown(() async {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<void> seedPet(
    AppDatabase db, {
    String name = '乔治',
    String? avatar,
    List<String> attachments = const <String>[],
    Directory? docs,
  }) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.speciesProfiles).insertOnConflictUpdate(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            dailyMetricsJson: '["weight"]',
          ),
        );
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: name,
            species: 'cat',
            avatarPath: Value<String?>(avatar),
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
    await db.into(db.vaccines).insert(
          VaccinesCompanion.insert(
            id: 'vx-1',
            petId: 'pet-1',
            name: '猫三联',
            vaccinatedAt: now,
            createdAt: now,
            updatedAt: now,
          ),
        );
    for (int i = 0; i < attachments.length; i++) {
      await db.into(db.attachments).insert(
            AttachmentsCompanion.insert(
              id: 'att-${i + 1}',
              petId: 'pet-1',
              path: attachments[i],
              createdAt: now,
              updatedAt: now,
            ),
          );
    }
    if (docs != null) {
      if (avatar != null) {
        final Directory dir = Directory(p.join(docs.path, 'avatars'))
          ..createSync(recursive: true);
        await File(p.join(dir.path, avatar)).writeAsBytes(
          utf8.encode('AVATAR-$avatar'),
          flush: true,
        );
      }
      if (attachments.isNotEmpty) {
        final Directory dir = Directory(p.join(docs.path, 'attachments'))
          ..createSync(recursive: true);
        for (final String name in attachments) {
          await File(p.join(dir.path, name)).writeAsBytes(
            utf8.encode('PHOTO-$name'),
            flush: true,
          );
        }
      }
    }
  }

  Map<String, Object?> manifestOf(File pack) {
    final Archive arc = ZipDecoder().decodeBytes(pack.readAsBytesSync());
    final ArchiveFile mf =
        arc.files.firstWhere((ArchiveFile f) => f.name == BackupService.manifestName);
    return Map<String, Object?>.from(
      jsonDecode(utf8.decode(mf.content as List<int>)) as Map,
    );
  }

  test('T1 manifest 带 kdf 段：两个口令槽，PBKDF2 参数写清', () async {
    final AppDatabase db = AppDatabase.memory();
    final BackupService svc = BackupService(
      db,
      rootDir: srcDocs,
      crypto: _PassphraseCrypto(),
    );
    await seedPet(db);
    await svc.setPassphrase('cat-lover-9');

    final Map<String, Object?> manifest = manifestOf(await svc.createBackup());
    expect(manifest['dataCipher'], 'AES-256-GCM/PBKDF2');
    final Map<String, Object?> kdf =
        Map<String, Object?>.from(manifest['kdf']! as Map);
    expect(kdf['alg'], 'PBKDF2-HMAC-SHA256');
    expect(kdf['iterations'], BackupCrypto.kdfIterations);
    expect(kdf['saltBytes'], 16);
    expect(kdf['keyBits'], 256);
    expect(kdf['slots'], 2, reason: '用户口令 + 写死的 123，两个槽');
    expect('${kdf['note']}', contains('任一槽口令均可解开'));
    await db.close();
  });

  test('T2 没设用户口令时只写一个 123 槽，仍然可恢复', () async {
    final AppDatabase db = AppDatabase.memory();
    final BackupService svc = BackupService(
      db,
      rootDir: srcDocs,
      crypto: _PassphraseCrypto(),
    );
    await seedPet(db);
    final Map<String, Object?> manifest = manifestOf(await svc.createBackup());
    expect(Map<String, Object?>.from(manifest['kdf']! as Map)['slots'], 1);
    await db.close();
  });

  test('T3 换机 + 只输内置口令 123：数据逐项恢复', () async {
    final AppDatabase src = AppDatabase.memory();
    final BackupService srcSvc = BackupService(
      src,
      rootDir: srcDocs,
      crypto: _PassphraseCrypto(),
    );
    await seedPet(src, name: '乔治');
    await srcSvc.setPassphrase('cat-lover-9');
    final File pack = await srcSvc.createBackup();
    await src.close();

    // 换机：新的库、新的 crypto 实例、没有任何本机存的口令。
    final AppDatabase dst = AppDatabase.memory();
    final BackupService dstSvc = BackupService(
      dst,
      rootDir: dstDocs,
      crypto: _PassphraseCrypto(),
    );
    expect(await dstSvc.storedPassphrase(), isNull);

    final RestoreResult r = await dstSvc.restoreFrom(
      pack,
      passphrase: BackupCrypto.fallbackPassphrase,
    );
    expect(r.rowCount, greaterThan(0));
    expect(r.tableCount, greaterThan(1));

    final Pet pet = await (dst.select(dst.pets)
          ..where(($PetsTable t) => t.id.equals('pet-1')))
        .getSingle();
    expect(pet.name, '乔治');
    final Weight w = await dst.select(dst.weights).getSingle();
    expect(w.grams, 5100);
    expect((await dst.select(dst.vaccines).getSingle()).name, '猫三联');
    await dst.close();
  });

  test('T4 换机 + 输用户口令：也能开同一份包', () async {
    final AppDatabase src = AppDatabase.memory();
    final BackupService srcSvc = BackupService(
      src,
      rootDir: srcDocs,
      crypto: _PassphraseCrypto(),
    );
    await seedPet(src);
    await srcSvc.setPassphrase('cat-lover-9');
    final File pack = await srcSvc.createBackup();
    await src.close();

    final AppDatabase dst = AppDatabase.memory();
    final BackupService dstSvc = BackupService(
      dst,
      rootDir: dstDocs,
      crypto: _PassphraseCrypto(),
    );
    final RestoreResult r = await dstSvc.restoreFrom(pack, passphrase: 'cat-lover-9');
    expect(r.rowCount, greaterThan(0));
    expect((await dst.select(dst.pets).getSingle()).name, '乔治');
    await dst.close();
  });

  test('T5 两个口令都开不了：报 BackupPassphraseException，数据不被替换', () async {
    final AppDatabase src = AppDatabase.memory();
    final BackupService srcSvc = BackupService(
      src,
      rootDir: srcDocs,
      // 这个包的槽位只有一个谁都不知道的口令：模拟「用户口令自己也记错了、
      // 又恰好不是 123」的最坏情况。
      crypto: _PassphraseCrypto(forcedSlots: <String>['nobody-knows-this']),
    );
    await seedPet(src, name: '乔治');
    final File pack = await srcSvc.createBackup();
    await src.close();

    final AppDatabase dst = AppDatabase.memory();
    final BackupService dstSvc = BackupService(
      dst,
      rootDir: dstDocs,
      crypto: _PassphraseCrypto(),
    );
    await seedPet(dst, name: '本地原有');

    await expectLater(
      dstSvc.restoreFrom(pack),
      throwsA(isA<BackupPassphraseException>()),
    );
    // 失败发生在读数据阶段，替换前的 auto 备份都没走到 —— 本地数据原封不动。
    expect((await dst.select(dst.pets).getSingle()).name, '本地原有');
    await dst.close();
  });

  test('T6 旧 v1 包（Keystore）在新机上给出可操作错误', () async {
    // 旧包：crypto 没有口令表，走 v1 分支，key 只在这台「旧机」实例上。
    final _PassphraseCrypto oldMachine =
        _PassphraseCrypto(legacyKey: 'OLD-KEY', forceLegacy: true);
    final AppDatabase src = AppDatabase.memory();
    final BackupService srcSvc = BackupService(
      src,
      rootDir: srcDocs,
      crypto: oldMachine,
    );
    // 强制不写口令槽 → 走 v1（Keystore）分支，等价于老版本 App 产的包。
    // 今天的代码不会再产出 v1，所以这里只能靠替身把这条路造出来。
    await seedPet(src);
    final File pack = await srcSvc.createBackup();
    final Archive arc = ZipDecoder().decodeBytes(pack.readAsBytesSync());
    final ArchiveFile sealed =
        arc.files.firstWhere((ArchiveFile f) => f.name == BackupService.dataSealedName);
    expect(
      BackupCrypto.sealedVersion(sealed.content as List<int>),
      1,
      reason: 'v1 密文头 version=1，没有口令槽',
    );
    await src.close();

    final AppDatabase dst = AppDatabase.memory();
    final BackupService dstSvc = BackupService(
      dst,
      rootDir: dstDocs,
      crypto: _PassphraseCrypto(), // 新机上没有旧钥匙
    );
    await expectLater(
      dstSvc.restoreFrom(pack),
      throwsA(isA<BackupLegacyKeyException>()),
    );
    await dst.close();
  });

  test('T7 照片在恢复范围内：头像 + 附件随包到新机', () async {
    final AppDatabase src = AppDatabase.memory();
    final BackupService srcSvc = BackupService(
      src,
      rootDir: srcDocs,
      crypto: _PassphraseCrypto(),
    );
    await seedPet(
      src,
      avatar: 'pet-1-face.jpg',
      attachments: <String>['att-photo.jpg'],
      docs: srcDocs,
    );
    await srcSvc.setPassphrase('cat-lover-9');
    final File pack = await srcSvc.createBackup();

    final Archive arc = ZipDecoder().decodeBytes(pack.readAsBytesSync());
    final List<String> names = arc.files.map((ArchiveFile f) => f.name).toList();
    expect(
      names,
      containsAll(<String>['attachments/pet-1-face.jpg', 'attachments/att-photo.jpg']),
      reason: '照片必须进包（否则「恢复」只是恢复了一半的数据）',
    );
    await src.close();

    final AppDatabase dst = AppDatabase.memory();
    final BackupService dstSvc = BackupService(
      dst,
      rootDir: dstDocs,
      crypto: _PassphraseCrypto(),
    );
    final RestoreResult r = await dstSvc.restoreFrom(
      pack,
      passphrase: BackupCrypto.fallbackPassphrase,
    );
    expect(r.restoredFiles, 2);
    expect(r.failedFiles, 0);
    expect(
      File(p.join(dstDocs.path, 'avatars', 'pet-1-face.jpg')).readAsStringSync(),
      'AVATAR-pet-1-face.jpg',
    );
    expect(
      File(p.join(dstDocs.path, 'attachments', 'att-photo.jpg')).readAsStringSync(),
      'PHOTO-att-photo.jpg',
    );
    final Pet pet = await dst.select(dst.pets).getSingle();
    expect(pet.avatarPath, 'pet-1-face.jpg');
    await dst.close();
  });

  test('T8 改口令只影响新包：旧包仍可用旧口令或 123 打开', () async {
    final AppDatabase src = AppDatabase.memory();
    final BackupService srcSvc = BackupService(
      src,
      rootDir: srcDocs,
      crypto: _PassphraseCrypto(),
    );
    await seedPet(src, name: '乔治');
    await srcSvc.setPassphrase('old-pass-1');
    final File oldPack = await srcSvc.createBackup();

    await srcSvc.setPassphrase('new-pass-2');
    final File newPack = await srcSvc.createBackup();
    await src.close();

    Future<String> restoredName(File pack, {String? passphrase}) async {
      final AppDatabase dst = AppDatabase.memory();
      final BackupService dstSvc = BackupService(
        dst,
        rootDir: dstDocs,
        crypto: _PassphraseCrypto(),
      );
      await dstSvc.restoreFrom(pack, passphrase: passphrase);
      final String name = (await dst.select(dst.pets).getSingle()).name;
      await dst.close();
      return name;
    }

    expect(await restoredName(oldPack, passphrase: 'old-pass-1'), '乔治');
    expect(await restoredName(oldPack, passphrase: 'new-pass-2'), '乔治',
        reason: '两个槽都在，新口令打不开旧包也没关系，123 仍然兜得住');
    expect(
      await restoredName(oldPack, passphrase: BackupCrypto.fallbackPassphrase),
      '乔治',
    );
    expect(await restoredName(newPack, passphrase: 'new-pass-2'), '乔治');
  });

  test('T9 口令输入规则：太短、为空、等于内置口令都被挡', () {
    expect(BackupService.validatePassphrase(''), isNotNull);
    expect(BackupService.validatePassphrase('abc'), isNotNull);
    expect(BackupService.validatePassphrase(BackupCrypto.fallbackPassphrase), isNotNull);
    expect(BackupService.validatePassphrase('ok-pass'), isNull);
    expect(BackupCrypto.fallbackPassphrase, '123');
  });

  test('T10 口令存在 ui_prefs，重开 App 还在，清空后回到 null', () async {
    final AppDatabase db = AppDatabase.memory();
    final BackupService svc = BackupService(
      db,
      rootDir: srcDocs,
      crypto: _PassphraseCrypto(),
    );
    expect(await svc.storedPassphrase(), isNull);
    await svc.setPassphrase('  cat-lover-9  ');
    expect(await svc.storedPassphrase(), 'cat-lover-9');
    await svc.setPassphrase('');
    expect(await svc.storedPassphrase(), isNull);
    await db.close();
  });
}

/// 口令双槽的可复现替身（不是真 AES）。
///
/// 帧格式与真实现同构：`MAGIC || version || slotCount || slot* || body`。
/// 语义上要证明的三件事：多个槽都能开同一份 body、候选口令决定能不能开、
/// v1（没有口令槽）在新机上必失败。
class _PassphraseCrypto extends BackupCrypto {
  _PassphraseCrypto({
    this.legacyKey,
    this.forcedSlots,
    this.forceLegacy = false,
  }) : super(channel: const MethodChannel('test/s13_passphrase'));

  /// 强制产出 v1（Keystore）密文 —— 用来造「老版本 App 留下来的包」。
  final bool forceLegacy;

  /// v1（Keystore）钥匙：只有「旧机」那个实例持有，模拟不可导出。
  final String? legacyKey;

  /// 强行指定要写的槽（用来造「两个口令都不知道」的包）。
  final List<String>? forcedSlots;

  static final int _versionIndex = BackupCrypto.magic.length;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<Uint8List> encrypt(Uint8List plain) async {
    final List<String> slots = forcedSlots ?? passphrases;
    final int version = forceLegacy || slots.isEmpty ? 1 : 2;
    final Uint8List body = Uint8List.fromList(
      plain.map((int b) => 0xFF - b).toList(),
    );
    final BytesBuilder out = BytesBuilder();
    out.add(BackupCrypto.magic);
    out.addByte(version);
    if (version == 2) {
      out.addByte(slots.length);
      for (final String slot in slots) {
        final List<int> bytes = utf8.encode(slot);
        out.addByte(bytes.length);
        out.add(bytes);
      }
    }
    out.add(body);
    return out.toBytes();
  }

  @override
  Future<Uint8List> decrypt(Uint8List blob) async {
    expect(BackupCrypto.looksSealed(blob), isTrue, reason: '不该拿到非密文');
    final int version = blob[_versionIndex];
    int offset = _versionIndex + 1;
    if (version == 1) {
      if (legacyKey == null) throw const BackupLegacyKeyException('no key here');
      final Uint8List body = blob.sublist(offset);
      return Uint8List.fromList(body.map((int b) => 0xFF - b).toList());
    }
    final int slotCount = blob[offset++];
    final List<String> slots = <String>[];
    for (int i = 0; i < slotCount; i++) {
      final int len = blob[offset++];
      slots.add(utf8.decode(blob.sublist(offset, offset + len)));
      offset += len;
    }
    final List<String> candidates = passphrases;
    if (!slots.any(candidates.contains)) {
      throw BackupPassphraseException(candidates);
    }
    final Uint8List body = blob.sublist(offset);
    return Uint8List.fromList(body.map((int b) => 0xFF - b).toList());
  }
}
