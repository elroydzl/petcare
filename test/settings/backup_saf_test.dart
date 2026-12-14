import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/settings/data/backup_service.dart';

import '../support/fake_backup_crypto.dart';
import 'package:petcare/features/settings/data/saf_file_bridge.dart';

/// ADR-009 备份扩展：attachments/ 打包、合并恢复（rev 高者胜）。
///
/// 滚动保留与「恢复前自动快照」在 backup_test.dart 的 S3/S5 已覆盖，
/// 这里补 SAF 扩展路径的数据层行为（MethodChannel 层不进单元测试）。
void main() {
  late AppDatabase db;
  late Directory tmp;

  late BackupService svc;

  setUp(() async {
    db = AppDatabase.memory();
    tmp = await Directory.systemTemp.createTemp('petcare_bkx_test');
    // 附件根直接用 tmp（rootOverride 同时当备份目录和文档根）。
    svc = BackupService(db, rootDir: tmp, crypto: FakeBackupCrypto());
  });

  tearDown(() async {
    await db.close();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);

  });

  Future<int> nowMs() => Future<int>.value(DateTime.now().millisecondsSinceEpoch);

  Future<void> seedPet({String? avatar, List<String> atts = const <String>[]}) async {
    final int now = await nowMs();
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
            avatarPath: Value<String?>(avatar),
            createdAt: now,
            updatedAt: now,
          ),
        );
    for (int i = 0; i < atts.length; i++) {
      await db.into(db.attachments).insert(
            AttachmentsCompanion.insert(
              id: 'att-$i',
              petId: 'pet-1',
              path: atts[i],
              createdAt: now,
              updatedAt: now,
            ),
          );
    }
  }

  /// 在模拟 documents 根下建附件文件。
  Future<void> putDoc(String sub, String name, List<int> bytes) async {
    final Directory dir = Directory(p.join(tmp.path, sub));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    await File(p.join(dir.path, name)).writeAsBytes(bytes, flush: true);
  }

  List<String> zipNames(File f) {
    final Archive arc = ZipDecoder().decodeBytes(f.readAsBytesSync());
    return arc.files.map((ArchiveFile e) => e.name).toList();
  }

  test('B1 buildBackupBytes：manifest v2 + data.json + attachments/ 三件套', () async {
    await seedPet(avatar: 'pet-1-face.jpg', atts: <String>['att-photo-1.jpg']);
    await putDoc('avatars', 'pet-1-face.jpg', utf8.encode('AVATAR_BYTES'));
    await putDoc('attachments', 'att-photo-1.jpg', utf8.encode('PHOTO_BYTES'));
    // 孤儿文件：库里没引用，不该进包
    await putDoc('attachments', 'orphan.jpg', utf8.encode('ORPHAN'));

    final Uint8List bytes = await svc.buildBackupBytes();
    final File f = File(p.join(tmp.path, 'probe.petcare'));
    await f.writeAsBytes(bytes, flush: true);

    final List<String> names = zipNames(f);
    expect(names, containsAll(<String>[
      BackupService.manifestName,
      // 2026-11-24 起包内数据是密文（业主裁决：包里也不许留明文）。
      BackupService.dataSealedName,
      'attachments/pet-1-face.jpg',
      'attachments/att-photo-1.jpg',
    ]));
    expect(
      names,
      isNot(contains(BackupService.dataName)),
      reason: '新包里不许出现明文 data.json',
    );
    expect(names, isNot(contains('attachments/orphan.jpg')),
        reason: '孤儿附件不该被拖进包');

    final Archive arc = ZipDecoder().decodeBytes(f.readAsBytesSync());
    final ArchiveFile mf = arc.files
        .firstWhere((ArchiveFile e) => e.name == BackupService.manifestName);
    final Map<String, Object?> manifest =
        jsonDecode(utf8.decode(mf.content as List<int>)) as Map<String, Object?>;
    expect(manifest['formatVersion'], 2);
    expect(manifest['schemaVersion'], db.schemaVersion);

    final ArchiveFile att = arc.files
        .firstWhere((ArchiveFile e) => e.name == 'attachments/pet-1-face.jpg');
    expect(utf8.decode(att.content as List<int>), 'AVATAR_BYTES');
  });

  test('B2 mergeFrom：缺的补上、rev 高者胜、rev 低不动本地', () async {
    await seedPet();
    final int now = await nowMs();

    // 本地：w-old rev 2（权重 5000）
    await db.into(db.weights).insert(
          WeightsCompanion.insert(
            id: 'w-old',
            petId: 'pet-1',
            grams: 5000,
            measuredAt: now,
            rev: const Value<int>(2),
            createdAt: now,
            updatedAt: now,
          ),
        );

    // 构造一个包：
    //   w-new rev 1      → 本地没有 → 插入
    //   w-old rev 5 (4000) → 包内 rev 高 → 覆盖（grams 变 4000）
    //   w-old2 rev 1 (6000) 已在本地 rev 9 → 本地赢，保留 6000
    await db.into(db.weights).insert(
          WeightsCompanion.insert(
            id: 'w-old2',
            petId: 'pet-1',
            grams: 6000,
            measuredAt: now,
            rev: const Value<int>(9),
            createdAt: now,
            updatedAt: now,
          ),
        );

    final Map<String, Object?> wNew = <String, Object?>{
      'id': 'w-new', 'owner_id': 'local', 'pet_id': 'pet-1', 'grams': 7000.0,
      'measured_at': now, 'source': 'manual', 'precision_unit': 'kg',
      'sync_status': 'local', 'rev': 1, 'created_at': now, 'updated_at': now,
    };
    final Map<String, Object?> wOldIncoming = <String, Object?>{
      'id': 'w-old', 'owner_id': 'local', 'pet_id': 'pet-1', 'grams': 4000.0,
      'measured_at': now, 'source': 'manual', 'precision_unit': 'kg',
      'sync_status': 'local', 'rev': 5, 'created_at': now, 'updated_at': now,
    };
    final Map<String, Object?> wOld2Stale = <String, Object?>{
      'id': 'w-old2', 'owner_id': 'local', 'pet_id': 'pet-1', 'grams': 100.0,
      'measured_at': now, 'source': 'manual', 'precision_unit': 'kg',
      'sync_status': 'local', 'rev': 3, 'created_at': now, 'updated_at': now,
    };

    final Archive arc = Archive();
    void add(String name, List<int> bytes) {
      arc.addFile(ArchiveFile(name, bytes.length, bytes));
    }
    add(BackupService.manifestName, utf8.encode(jsonEncode(<String, Object?>{
      'format': 'petcare-backup', 'formatVersion': 2,
      'schemaVersion': db.schemaVersion, 'createdAt': '2026-01-01T00:00:00Z',
      'kind': 'manual', 'rowCount': 3, 'tableCount': 1, 'app': 'PetCare',
    })));
    add(BackupService.dataName, utf8.encode(jsonEncode(<String, Object?>{
      'weights': <Map<String, Object?>>[wNew, wOldIncoming, wOld2Stale],
    })));
    final File pkg = File(p.join(tmp.path, 'merge.petcare'));
    await pkg.writeAsBytes(ZipEncoder().encode(arc), flush: true);

    final int merged = await svc.mergeFrom(pkg);

    final List<Weight> ws = await db.select(db.weights).get()
      ..sort((Weight a, Weight b) => a.id.compareTo(b.id));
    expect(ws.map((Weight w) => w.id), containsAll(<String>['w-new', 'w-old', 'w-old2']));
    expect(ws.length, 3, reason: '只增改不删');

    final Weight wNewRow = ws.firstWhere((Weight w) => w.id == 'w-new');
    expect(wNewRow.grams, 7000, reason: '本地没有的补上');

    final Weight wOldRow = ws.firstWhere((Weight w) => w.id == 'w-old');
    expect(wOldRow.grams, 4000, reason: '包内 rev 5 > 本地 rev 2 → 覆盖');
    expect(wOldRow.rev, 5);

    final Weight wOld2Row = ws.firstWhere((Weight w) => w.id == 'w-old2');
    expect(wOld2Row.grams, 6000, reason: '包内 rev 3 < 本地 rev 9 → 本地赢');
    expect(wOld2Row.rev, 9);

    expect(merged, 2, reason: 'w-new 插入 + w-old 覆盖 = 2 次合并动作');
  });

  test('B3 mergeFrom：来自更新版本的包同样被拦住', () async {
    await seedPet();
    final Archive arc = Archive();
    arc.addFile(ArchiveFile(BackupService.manifestName,
        512, utf8.encode(jsonEncode(<String, Object?>{
          'format': 'petcare-backup', 'formatVersion': 2,
          'schemaVersion': db.schemaVersion + 3,
          'createdAt': '2026-01-01T00:00:00Z', 'kind': 'manual',
          'rowCount': 0, 'tableCount': 0, 'app': 'PetCare',
        }))));
    arc.addFile(ArchiveFile(BackupService.dataName, 512, utf8.encode('{}')));
    final File pkg = File(p.join(tmp.path, 'future.petcare'));
    await pkg.writeAsBytes(ZipEncoder().encode(arc), flush: true);

    await expectLater(
      svc.mergeFrom(pkg),
      throwsA(predicate((Object e) =>
          e is StateError && '$e'.contains('更新版本'))),
    );
  });

  test('B4 mergeFrom：ui_prefs 无 rev 列，包内覆盖本地', () async {
    await seedPet();

    await (db.update(db.uiPrefs)..where(($UiPrefsTable t) => t.key.equals('theme')))
        .write(UiPrefsCompanion(value: const Value<String>('light')));

    final Archive arc = Archive();
    void add(String name, List<int> bytes) {
      arc.addFile(ArchiveFile(name, bytes.length, bytes));
    }
    add(BackupService.manifestName, utf8.encode(jsonEncode(<String, Object?>{
      'format': 'petcare-backup', 'formatVersion': 2,
      'schemaVersion': db.schemaVersion, 'createdAt': '2026-01-01T00:00:00Z',
      'kind': 'manual', 'rowCount': 1, 'tableCount': 1, 'app': 'PetCare',
    })));
    add(BackupService.dataName, utf8.encode(jsonEncode(<String, Object?>{
      'ui_prefs': <Map<String, Object?>>[
        <String, Object?>{'key': 'theme', 'value': 'dark'},
      ],
    })));
    final File pkg = File(p.join(tmp.path, 'prefs.petcare'));
    await pkg.writeAsBytes(ZipEncoder().encode(arc), flush: true);

    await svc.mergeFrom(pkg);

    final List<UiPref> prefs = await (db.select(db.uiPrefs)
          ..where(($UiPrefsTable t) => t.key.equals('theme')))
        .get();
    expect(prefs.single.value, 'dark', reason: '无 rev 表包内即权威');
  });

  test('B6 mergeWithFiles：DB 行在、磁盘文件全丢 → 附件与头像真写回', () async {
    // 复现 / 现场状态：数据库里 attachments=1、pets.avatar_path 有值，
    // 但 app_flutter/attachments 与 avatars 被清空（换机 / 清缓存 / 上次写盘失败）。
    await seedPet(avatar: 'pet-1-face.jpg', atts: <String>['att-photo-1.jpg']);
    await putDoc('avatars', 'pet-1-face.jpg', utf8.encode('AVATAR_BYTES'));
    await putDoc('attachments', 'att-photo-1.jpg', utf8.encode('PHOTO_BYTES'));

    // 用真实打包器出包，保证包内条目名/内容与线上一致。
    final Uint8List packed = await svc.buildBackupBytes();
    final File pkg = File(p.join(tmp.path, 'merge-files.petcare'));
    await pkg.writeAsBytes(packed, flush: true);

    // 把两个目录清空，数据库行原样留着——这就是 PC-009 的现场。
    for (final String sub in <String>['avatars', 'attachments']) {
      final Directory dir = Directory(p.join(tmp.path, sub));
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
    expect(File(p.join(tmp.path, 'avatars', 'pet-1-face.jpg')).existsSync(),
        isFalse);

    final MergeResult r = await svc.mergeWithFiles(pkg);

    expect(r.files.restoredAvatars, 1, reason: '头像要真写回 avatars/');
    expect(r.files.restoredAttachments, 1, reason: '附件要真写回 attachments/');
    expect(r.files.failedFiles, 0);
    expect(r.files.restoredTotal, greaterThanOrEqualTo(1));

    final File avatar = File(p.join(tmp.path, 'avatars', 'pet-1-face.jpg'));
    final File photo = File(p.join(tmp.path, 'attachments', 'att-photo-1.jpg'));
    expect(avatar.existsSync(), isTrue);
    expect(photo.existsSync(), isTrue);
    expect(utf8.decode(await avatar.readAsBytes()), 'AVATAR_BYTES');
    expect(utf8.decode(await photo.readAsBytes()), 'PHOTO_BYTES',
        reason: '字节要和包内完全一致');

    // 数据库行没被合并搞坏。
    final List<Attachment> atts = await db.select(db.attachments).get();
    expect(atts.single.path, 'att-photo-1.jpg');
    final Pet pet = await db.select(db.pets).getSingle();
    expect(pet.avatarPath, 'pet-1-face.jpg');
  });

  test('B7 mergeWithFiles：目标文件已存在且较新 → 保留本地不覆盖', () async {
    await seedPet(avatar: 'pet-1-face.jpg', atts: <String>['att-photo-1.jpg']);
    await putDoc('avatars', 'pet-1-face.jpg', utf8.encode('AVATAR_BYTES'));
    await putDoc('attachments', 'att-photo-1.jpg', utf8.encode('PHOTO_BYTES'));

    final Uint8List packed = await svc.buildBackupBytes();
    final File pkg = File(p.join(tmp.path, 'merge-kept.petcare'));
    await pkg.writeAsBytes(packed, flush: true);

    // 本地两个文件被用户换成了更新的内容，且时间戳明显晚于包内条目。
    final DateTime future = DateTime.now().add(const Duration(days: 1));
    final File avatar = File(p.join(tmp.path, 'avatars', 'pet-1-face.jpg'));
    final File photo = File(p.join(tmp.path, 'attachments', 'att-photo-1.jpg'));
    await avatar.writeAsBytes(utf8.encode('LOCAL_NEWER_AVATAR'), flush: true);
    await photo.writeAsBytes(utf8.encode('LOCAL_NEWER_PHOTO'), flush: true);
    avatar.setLastModifiedSync(future);
    photo.setLastModifiedSync(future);

    final MergeResult r = await svc.mergeWithFiles(pkg);

    expect(r.files.keptNewer, 2, reason: '文件都在且本地更新 → 两个都保留');
    expect(r.files.restoredTotal, 0, reason: '不该覆盖本地较新的文件');
    expect(r.files.failedFiles, 0);
    expect(utf8.decode(await avatar.readAsBytes()), 'LOCAL_NEWER_AVATAR');
    expect(utf8.decode(await photo.readAsBytes()), 'LOCAL_NEWER_PHOTO',
        reason: '旧数据不许被冲掉');
  });

  test('B8 restoreViaSaf 合并模式：返回 ImportOutcome.merged 且带文件计数',
      () async {
    // restoreViaSaf 会把字节先落到 getTemporaryDirectory()，单元测试里没有
    // 平台通道，这里把它指到 tmp。SAF 桥本身用假实现替掉。
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall call) async => tmp.path,
    );
    await seedPet(avatar: 'pet-1-face.jpg', atts: <String>['att-photo-1.jpg']);
    await putDoc('avatars', 'pet-1-face.jpg', utf8.encode('AVATAR_BYTES'));
    await putDoc('attachments', 'att-photo-1.jpg', utf8.encode('PHOTO_BYTES'));

    final Uint8List packed = await svc.buildBackupBytes();
    for (final String sub in <String>['avatars', 'attachments']) {
      final Directory dir = Directory(p.join(tmp.path, sub));
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }

    final ImportOutcome? outcome =
        await svc.restoreViaSaf(_FakeBridge(packed), merge: true);

    expect(outcome, isNotNull);
    expect(outcome!.isMerge, isTrue);
    expect(outcome.replaced, isNull);
    final MergeResult merged = outcome.merged!;
    expect(merged.files.restoredAvatars, 1);
    expect(merged.files.restoredAttachments, 1);
    expect(
      File(p.join(tmp.path, 'avatars', 'pet-1-face.jpg')).existsSync(),
      isTrue,
      reason: '合并分支也必须真落盘（PC-009 的原始症状）',
    );
  });

  test('B9 mergeWithFiles：目标文件已存在且字节一致 → 只计数不重写', () async {
    await seedPet(avatar: 'pet-1-face.jpg', atts: <String>['att-photo-1.jpg']);
    await putDoc('avatars', 'pet-1-face.jpg', utf8.encode('AVATAR_BYTES'));
    await putDoc('attachments', 'att-photo-1.jpg', utf8.encode('PHOTO_BYTES'));

    final Uint8List packed = await svc.buildBackupBytes();
    final File pkg = File(p.join(tmp.path, 'merge-same.petcare'));
    await pkg.writeAsBytes(packed, flush: true);

    final File avatar = File(p.join(tmp.path, 'avatars', 'pet-1-face.jpg'));
    final DateTime before = avatar.lastModifiedSync();

    final MergeResult r = await svc.mergeWithFiles(pkg);

    expect(r.files.unchanged, 2, reason: '内容一模一样，两个都算 unchanged');
    expect(r.files.restoredTotal, 0, reason: '不该重复写盘');
    expect(r.files.keptNewer, 0, reason: '一致 ≠ 本地较新');
    expect(r.files.failedFiles, 0);
    expect(avatar.lastModifiedSync(), before, reason: '文件没被重写');
  });

  test('B5 restoreViaSaf 覆盖模式：安全备份照旧落盘（走 restoreFrom 语义）', () async {
    await seedPet();
    final File f = await svc.createBackup();
    await db.customStatement('DELETE FROM "weights"');

    // 直接走数据层：restoreFrom 的安全备份语义在 S3 已验证，
    // 这里确认 createBackup(kind:auto) 保留 3 份的滚动在连续恢复下仍成立。
    for (int i = 0; i < 2; i++) {
      await svc.restoreFrom(f);
    }
    final List<File> autos = await svc.listBackups(kind: 'auto');
    expect(autos.length, lessThanOrEqualTo(BackupService.keepCount));
  });

  test('B10 导出返回落盘真名：SAF 补了 .zip，提示就报 .zip（S3#10）', () async {
    await seedPet();
    // 平台把建议名补成 .zip —— 这正是 S21 真机上的实际结果：
    // 建议 `petcare-backup-….petcare` 配 application/zip 到手是 `.petcare.zip`。
    final _ExportBridge bridge = _ExportBridge(
      actualName: 'petcare-backup-20261204-175500.petcare.zip',
    );

    final String? name = await svc.exportViaSaf(bridge);

    expect(name, 'petcare-backup-20261204-175500.petcare.zip',
        reason: '提示必须报用户真的能在文件管理器里看到的那个名字');
    expect(bridge.written, hasLength(1), reason: '字节要真正写进用户选的 uri');
    expect(bridge.suggested.single.endsWith('.petcare'), isTrue);
  });

  test('B11 平台答不上真名时退回建议名，不编一个名字出来', () async {
    await seedPet();
    final _ExportBridge bridge = _ExportBridge(actualName: null);

    final String? name = await svc.exportViaSaf(bridge);

    expect(name, isNotNull);
    expect(name, bridge.suggested.single);
    expect(name!.endsWith('.petcare'), isTrue);
  });

  test('B12 用户取消（createFile 返回 null）不写字节', () async {
    await seedPet();
    final _ExportBridge bridge = _ExportBridge(cancelled: true);

    expect(await svc.exportViaSaf(bridge), isNull);
    expect(bridge.written, isEmpty);
  });

  test('B13 导出的包能被 restoreViaSaf 原样解回（真名不影响内容）', () async {
    await seedPet();
    final Uint8List bytes = await svc.buildBackupBytes();

    // 同一个字节流，喂给导入侧：名字怎么被 SAF 改都不影响内容识别。
    final ImportOutcome? out = await svc.restoreViaSaf(
      _FakeBridge(bytes),
      merge: true,
    );
    expect(out, isNotNull);
    expect(out!.isMerge, isTrue, reason: 'merge 模式回 MergeResult');
  });
}

/// 只负责「导出」的假桥：记住建议名与写进来的字节，按预置回报真名。
class _ExportBridge extends SafFileBridge {
  _ExportBridge({this.actualName, this.cancelled = false});

  final String? actualName;
  final bool cancelled;

  final List<String> suggested = <String>[];
  final List<Uint8List> written = <Uint8List>[];

  @override
  Future<String?> createFile({
    required String suggestedName,
    String mimeType = safZipMimeType,
  }) async {
    suggested.add(suggestedName);
    if (cancelled) return null;
    return 'content://petcare/test/export';
  }

  @override
  Future<void> writeBytes(String uri, Uint8List bytes) async {
    written.add(bytes);
  }

  @override
  Future<PickedDocument?> describe(String uri) async {
    final String? name = actualName;
    if (name == null) return null;
    return PickedDocument(uri: uri, displayName: name, byteSize: null);
  }
}

/// SAF 桥的假实现：绕开 MethodChannel，直接把预置字节交给 restoreViaSaf。
class _FakeBridge extends SafFileBridge {
  _FakeBridge(this.bytes);

  final Uint8List bytes;
  static const String _uri = 'content://petcare/test/backup.petcare';

  @override
  Future<String?> pickFile() async => _uri;

  @override
  Future<Uint8List> readBytes(String uri, {int? maxBytes}) async => bytes;

  @override
  Future<void> writeBytes(String uri, Uint8List bytes) async {}
}
