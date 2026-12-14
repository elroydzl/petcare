import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/settings/data/backup_service.dart';

import '../support/fake_backup_crypto.dart';
import 'package:petcare/features/settings/data/settings_repository.dart';

/// 备份 / 恢复 / 导出。
///
/// 这一组是「数据在你自己手里」这句话的兑现凭证：
/// 备份包能被打出来、能被读回来、能被恢复，且恢复前后行数对得上。
void main() {
  late AppDatabase db;
  late Directory tmp;
  late BackupService svc;

  setUp(() async {
    db = AppDatabase.memory();
    tmp = await Directory.systemTemp.createTemp('petcare_backup_test');
    svc = BackupService(db, rootDir: tmp, crypto: FakeBackupCrypto());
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
  }

  test('S1 备份包能被写出来，manifest 内容对得上', () async {
    await seed();
    final File f = await svc.createBackup();

    expect(f.existsSync(), isTrue);
    expect(p.basename(f.path).endsWith('.petcare'), isTrue);

    final Map<String, Object?> manifest = await svc.readManifest(f);
    expect(manifest['format'], 'petcare-backup');
    expect(manifest['schemaVersion'], db.schemaVersion);
    expect(manifest['tableCount'], greaterThan(10));
    expect(manifest['rowCount'], greaterThan(0));
  });

  test('S2 备份 → 清空 → 恢复，数据回来且中文不乱码', () async {
    await seed();
    final File f = await svc.createBackup();
    final int before = (await db.select(db.pets).get()).length;

    // 清掉
    await db.customStatement('DELETE FROM "weights"');
    await db.customStatement('DELETE FROM "vaccines"');
    await db.customStatement('DELETE FROM "pets"');
    expect((await db.select(db.pets).get()), isEmpty);

    final RestoreResult r = await svc.restoreFrom(f);
    expect(r.rowCount, greaterThan(0));

    final List<Pet> pets = await db.select(db.pets).get();
    expect(pets.length, before);
    expect(pets.single.name, '乔治', reason: '中文必须原样回来');

    final List<Weight> ws = await db.select(db.weights).get();
    expect(ws.single.grams, 5100);

    final List<Vaccine> vs = await db.select(db.vaccines).get();
    expect(vs.single.name, '猫三联');
  });

  test('S3 恢复前会先留一份自动备份，恢复错了还能回去', () async {
    await seed();
    final File f = await svc.createBackup();
    // 外键要求先删子表
    await db.customStatement('DELETE FROM "weights"');
    await db.customStatement('DELETE FROM "vaccines"');
    await db.customStatement('DELETE FROM "pets"');

    final RestoreResult r = await svc.restoreFrom(f);
    expect(r.safetyBackup.existsSync(), isTrue);
    expect(p.basename(r.safetyBackup.path).contains('-auto-'), isTrue);
  });

  test('S4 来自更新版本的包会被拦住，而不是硬灌进去', () async {
    await seed();
    final File f = await svc.createBackup();

    final Archive arc = ZipDecoder().decodeBytes(f.readAsBytesSync());
    final ArchiveFile mf = arc.files
        .firstWhere((ArchiveFile e) => e.name == BackupService.manifestName);
    final Map<String, Object?> manifest =
        jsonDecode(utf8.decode(mf.content as List<int>))
            as Map<String, Object?>;
    manifest['schemaVersion'] = db.schemaVersion + 5;

    // arc.files 不可修改，重新组一个包
    final Archive out = Archive();
    for (final ArchiveFile e in arc.files) {
      if (e.name == BackupService.manifestName) continue;
      out.addFile(e);
    }
    final List<int> bytes = utf8.encode(jsonEncode(manifest));
    out.addFile(ArchiveFile(BackupService.manifestName, bytes.length, bytes));

    final File fake = File(p.join(tmp.path, 'future.petcare'));
    await fake.writeAsBytes(ZipEncoder().encode(out), flush: true);

    await expectLater(
      svc.restoreFrom(fake),
      throwsA(predicate((Object e) =>
          e is StateError && '$e'.contains('更新版本'))),
    );
  });

  test('S5 自动备份滚动只留 3 份', () async {
    await seed();
    for (int i = 0; i < 5; i++) {
      await svc.createBackup(kind: 'auto');
      // 文件名精确到秒，同一秒内会重名，等一下让时间戳变化
      await Future<void>.delayed(const Duration(milliseconds: 1100));
    }
    final List<File> autos = await svc.listBackups(kind: 'auto');
    expect(autos.length, lessThanOrEqualTo(BackupService.keepCount));
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('S6 导出的 JSON 带上关键字段，人能直接读', () async {
    await seed();
    final String json = await svc.exportJson();
    expect(json, contains('petcare-export'));
    expect(json, contains('乔治'));
    expect(json, contains('"grams"'));
    expect(json, contains('猫三联'));
  });

  test('S7 清空数据保留种子，且清空前留了备份', () async {
    await seed();
    final SettingsRepository repo = SettingsRepository(db, svc);
    final File safety = await repo.clearAllData();

    expect(safety.existsSync(), isTrue);
    expect((await db.select(db.pets).get()), isEmpty);
    expect((await db.select(db.weights).get()), isEmpty);
    expect((await db.select(db.speciesProfiles).get()).length, 1,
        reason: '物种档案是内置数据，不该被当成用户数据清掉');
  });

  test('S8 自动备份默认开，可以关掉并读回', () async {
    final SettingsRepository repo = SettingsRepository(db, svc);
    expect(await repo.autoBackupEnabled(), isTrue);
    await repo.setAutoBackupEnabled(false);
    expect(await repo.autoBackupEnabled(), isFalse);
  });

  test('S9 每周快照：无备份时启动补一份', () async {
    await seed();
    final SettingsRepository repo = SettingsRepository(db, svc);
    final bool made = await repo.maybeWeeklyBackup();
    expect(made, isTrue);
    final List<File> autos = await svc.listBackups(kind: 'auto');
    expect(autos, isNotEmpty);
  });

  test('S10 每周快照：上次备份在 7 天内，不重复做', () async {
    await seed();
    final SettingsRepository repo = SettingsRepository(db, svc);
    await svc.createBackup(kind: 'auto');
    final List<File> before = await svc.listBackups(kind: 'auto');
    final bool made = await repo.maybeWeeklyBackup(
      now: DateTime.now().add(const Duration(days: 3)),
    );
    expect(made, isFalse);
    final List<File> after = await svc.listBackups(kind: 'auto');
    expect(after.length, before.length);
  });

  test('S11 每周快照：超过 7 天窗口，补一份', () async {
    await seed();
    final SettingsRepository repo = SettingsRepository(db, svc);
    await svc.createBackup(kind: 'auto');
    final List<File> before = await svc.listBackups(kind: 'auto');
    final bool made = await repo.maybeWeeklyBackup(
      now: DateTime.now().add(const Duration(days: 8)),
    );
    expect(made, isTrue);
    final List<File> after = await svc.listBackups(kind: 'auto');
    expect(after.length, before.length + 1);
  });

  test('S12 每周快照：开关关闭时不做，即使超窗', () async {
    await seed();
    final SettingsRepository repo = SettingsRepository(db, svc);
    await repo.setAutoBackupEnabled(false);
    final bool made = await repo.maybeWeeklyBackup(
      now: DateTime.now().add(const Duration(days: 30)),
    );
    expect(made, isFalse);
    expect(await svc.listBackups(kind: 'auto'), isEmpty);
  });

  // ── PC-009：备份带图、恢复把图放回去 ────────────────────────────────────
  //
  // 这条是 PC-009 唯一的自动化防线。改之前有两个口子：
  //   ① createBackup() 打 formatVersion:1，包里根本没有 attachments 条目；
  //   ② restoreFrom() 只读 data.json，从来不往磁盘写回文件。
  // 两个口子任意一个还在，用户「导出再恢复」之后照片就没了，界面回落成破图标。
  // 所以这里必须同时断言「打出来的包里有图」和「恢复后磁盘上真的有图」。
  test('S13 附件往返：备份包含图片，恢复后文件回到磁盘', () async {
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
            avatarPath: const Value<String?>('pet-1-face.jpg'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.attachments).insert(
          AttachmentsCompanion.insert(
            id: 'att-1',
            petId: 'pet-1',
            path: 'att-photo.jpg',
            createdAt: now,
            updatedAt: now,
          ),
        );

    // rootDir 同时当文档根，所以附件要放在 <tmp>/attachments 与 <tmp>/avatars。
    final Directory avatarDir = Directory(p.join(tmp.path, 'avatars'));
    final Directory attDir = Directory(p.join(tmp.path, 'attachments'));
    avatarDir.createSync(recursive: true);
    attDir.createSync(recursive: true);
    final File avatarFile = File(p.join(avatarDir.path, 'pet-1-face.jpg'));
    final File attFile = File(p.join(attDir.path, 'att-photo.jpg'));
    await avatarFile.writeAsBytes(utf8.encode('AVATAR'), flush: true);
    await attFile.writeAsBytes(utf8.encode('PHOTO'), flush: true);

    final File backup = await svc.createBackup();
    final Archive arc = ZipDecoder().decodeBytes(backup.readAsBytesSync());
    final List<String> names =
        arc.files.map((ArchiveFile e) => e.name).toList();
    expect(
      names,
      containsAll(<String>[
        'attachments/pet-1-face.jpg',
        'attachments/att-photo.jpg',
      ]),
      reason: '日常备份也必须把库里引用的图片打进去（PC-009 第二口子）',
    );
    final ArchiveFile mf = arc.files
        .firstWhere((ArchiveFile e) => e.name == BackupService.manifestName);
    final Map<String, Object?> manifest =
        jsonDecode(utf8.decode(mf.content as List<int>)) as Map<String, Object?>;
    expect(manifest['formatVersion'], 2);
    expect(manifest['kind'], 'manual');

    // 模拟「换了手机 / 清了缓存」：图片文件全没了，库里引用还在。
    avatarFile.deleteSync();
    attFile.deleteSync();
    expect(avatarFile.existsSync(), isFalse);

    final RestoreResult r = await svc.restoreFrom(backup);

    expect(r.restoredFiles, 2, reason: '两个文件都该写回磁盘');
    expect(r.failedFiles, 0);
    expect(avatarFile.existsSync(), isTrue, reason: '头像要回到 documents/avatars/');
    expect(attFile.existsSync(), isTrue, reason: '附件要回到 documents/attachments/');
    expect(utf8.decode(await avatarFile.readAsBytes()), 'AVATAR');
    expect(utf8.decode(await attFile.readAsBytes()), 'PHOTO');
  });

  test('S14 老格式 v1 包（无附件条目）恢复时静默跳过，不报错', () async {
    await seed();
    // 手工拼一个 v1 包：只有 manifest.json + data.json，formatVersion 1。
    final Map<String, List<Map<String, Object?>>> data = await svc.dumpAll();
    final Map<String, Object?> manifest = <String, Object?>{
      'format': 'petcare-backup',
      'formatVersion': 1,
      'schemaVersion': db.schemaVersion,
      'createdAt': DateTime.now().toIso8601String(),
      'kind': 'manual',
      'rowCount': data.values.fold<int>(
        0,
        (int s, List<Map<String, Object?>> rows) => s + rows.length,
      ),
      'tableCount': data.length,
    };
    final Archive arc = Archive();
    final List<int> mfBytes =
        utf8.encode(const JsonEncoder.withIndent('  ').convert(manifest));
    arc.addFile(
      ArchiveFile(BackupService.manifestName, mfBytes.length, mfBytes),
    );
    final List<int> dataBytes = utf8.encode(jsonEncode(data));
    arc.addFile(
      ArchiveFile(BackupService.dataName, dataBytes.length, dataBytes),
    );
    final File old = File(p.join(tmp.path, 'legacy-v1.petcare'));
    await old.writeAsBytes(ZipEncoder().encode(arc), flush: true);

    final RestoreResult r = await svc.restoreFrom(old);

    expect(r.restoredFiles, 0);
    expect(r.failedFiles, 0);
    expect(r.rowCount, greaterThan(0));
  });

  // 附件写盘失败必须计数上报，不许静默吞掉：数据库已经 commit，用户至少要
  // 知道「图没全回来」。这里把 attachments/ 与 avatars/ 换成同名普通文件，
  // 让 create(recursive:) 必然抛 FileSystemException。
  test('S15 附件写盘失败：failed 计数累加，已恢复的数据库不回滚', () async {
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
            avatarPath: const Value<String?>('pet-1-face.jpg'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.attachments).insert(
          AttachmentsCompanion.insert(
            id: 'att-1',
            petId: 'pet-1',
            path: 'att-photo.jpg',
            createdAt: now,
            updatedAt: now,
          ),
        );
    final Directory avatarDir = Directory(p.join(tmp.path, 'avatars'));
    final Directory attDir = Directory(p.join(tmp.path, 'attachments'));
    avatarDir.createSync(recursive: true);
    attDir.createSync(recursive: true);
    await File(p.join(avatarDir.path, 'pet-1-face.jpg'))
        .writeAsBytes(utf8.encode('AVATAR'), flush: true);
    await File(p.join(attDir.path, 'att-photo.jpg'))
        .writeAsBytes(utf8.encode('PHOTO'), flush: true);

    final File backup = await svc.createBackup();

    // 清掉目录与文件，用同名普通文件占位，逼写盘失败。
    avatarDir.deleteSync(recursive: true);
    attDir.deleteSync(recursive: true);
    File(p.join(tmp.path, 'avatars')).createSync();
    File(p.join(tmp.path, 'attachments')).createSync();

    final RestoreResult r = await svc.restoreFrom(backup);

    expect(r.rowCount, greaterThan(0), reason: '数据库仍要恢复，不因附件失败回滚');
    expect(r.restoredFiles, 0);
    expect(r.failedFiles, 2, reason: '两个文件都写不进去，必须如实计数');
  });
}
