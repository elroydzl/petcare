// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/settings/data/backup_crypto.dart';
import 'package:petcare/features/settings/data/backup_service.dart';

/// S13 换机恢复的真机核对（2026-11-27）。
///
/// 这一组必须跨「卸载→重装」跑，因为要证的正是**钥匙不再绑本机**：
/// 老实现把密钥放在 Android Keystore（ALIAS=petcare_backup_v1，不可导出），
/// 卸载即销毁，备份文件从此打不开。新实现把密钥从口令派生，口令在人脑子里。
///
/// 于是流程被设备安装/卸载切成两半，包文件必须离开沙箱再回来：
///   S1 备份（真 Kotlin 侧 v2 加封）→ 包写到外部私有目录 → 宿主 adb pull
///   ── adb uninstall（Keystore 随包销毁）→ adb install ──
///   S2 恢复（只给用户口令）→ 宿主把包 adb push 回外部私有目录
///   S3/S4 再来一轮，恢复时**只输内置口令 123**（模拟忘掉自己的口令）
///
/// `flutter test integration_test/...` 每次跑完会把包卸掉，所以 S2/S4 会先建目录
/// 再等宿主的 push（最多 120 秒），而不是假设文件已经在。
///
/// 为什么用 `print` 不用 `debugPrint`：debugPrint 有节流，一次几千字节的
/// base64 会被吞掉，宿主侧就拼不回物证了。
const String kUserPass = 'cat-lover-9';
const String kUserPass2 = 'another-pass-8';
const String kDirName = 's13';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<Directory> externalS13() async {
    final Directory ext = (await getExternalStorageDirectory())!;
    final Directory d = Directory(p.join(ext.path, kDirName))
      ..createSync(recursive: true);
    return d;
  }

  Future<Directory> docsDir(String name) async {
    final Directory base = await getApplicationDocumentsDirectory();
    final Directory d = Directory(p.join(base.path, 's13-$name'))
      ..createSync(recursive: true);
    return d;
  }

  Future<void> writeAt(Directory dir, String rel, List<int> bytes) async {
    final File f = File(p.join(dir.path, rel));
    await f.parent.create(recursive: true);
    await f.writeAsBytes(bytes, flush: true);
  }

  /// 造一套「值得恢复」的数据：宠物 + 体重 + 疫苗 + 一张头像 + 一张附件照片。
  Future<void> seed(
    AppDatabase db,
    Directory docs, {
    required String petId,
    required String name,
    required String avatar,
    required String photo,
  }) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.speciesProfiles).insertOnConflictUpdate(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            dailyMetricsJson: '["weight","water","stool","appetite"]',
            weightUnit: const Value<String>('g'),
          ),
        );
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: petId,
            name: name,
            species: 'cat',
            avatarPath: Value<String?>(avatar),
            medicalHistory: const Value<String?>('2025 年泌尿处方粮；2026-03 皮肤过敏'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.weights).insert(
          WeightsCompanion.insert(
            id: '$petId-w1',
            petId: petId,
            grams: 5100,
            measuredAt: now - 86400000,
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.weights).insert(
          WeightsCompanion.insert(
            id: '$petId-w2',
            petId: petId,
            grams: 4950,
            measuredAt: now,
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.vaccines).insert(
          VaccinesCompanion.insert(
            id: '$petId-vx1',
            petId: petId,
            name: '猫三联',
            vaccinatedAt: now - 30 * 86400000,
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.attachments).insert(
          AttachmentsCompanion.insert(
            id: '$petId-att1',
            petId: petId,
            path: photo,
            createdAt: now,
            updatedAt: now,
          ),
        );
    // 照片本体：备份要收的就是这两个目录里的文件。
    await writeAt(docs, p.join('avatars', avatar), utf8.encode('AVATAR-$petId'));
    await writeAt(docs, p.join('attachments', photo), utf8.encode('PHOTO-$petId'));
  }

  /// 只读 manifest，不解密（`readManifest` 不碰 data.json.enc）。
  Future<Map<String, Object?>> manifestOf(File pack) async {
    final BackupService probe = BackupService(
      AppDatabase.memory(),
      rootDir: Directory.systemTemp,
    );
    return probe.readManifest(pack);
  }

  void dumpPack(String tag, File pack) {
    final List<int> bytes = pack.readAsBytesSync();
    final String b64 = base64Encode(bytes);
    const int chunk = 512;
    final int chunks = (b64.length / chunk).ceil();
    for (int i = 0; i < chunks; i++) {
      final int start = i * chunk;
      final int end = start + chunk < b64.length ? start + chunk : b64.length;
      print('${tag}_B64 ${i.toString().padLeft(3, '0')}=${b64.substring(start, end)}');
    }
    print('${tag}_B64_CHUNKS=$chunks');
    print('${tag}_BYTES=${bytes.length}');
  }

  Future<File> waitForPushed(String fileName) async {
    final Directory ext = await externalS13();
    final File target = File(p.join(ext.path, fileName));
    print('WAIT_PUSH path=${target.path}');
    for (int i = 0; i < 60; i++) {
      if (target.existsSync() && target.lengthSync() > 0) {
        print('PUSH_OK path=${target.path} bytes=${target.lengthSync()}');
        return target;
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    fail('等不到宿主推上来的包：${target.path}');
  }

  testWidgets('S1 备份：真 Kotlin v2 加封，两个口令槽，包含照片', (WidgetTester tester) async {
    final AppDatabase db = AppDatabase.memory();
    final Directory docs = await docsDir('r1');
    final BackupService svc = BackupService(db, rootDir: docs);
    expect(await BackupCrypto().isAvailable(), isTrue, reason: '真机上加密通道必须可用');

    await seed(
      db,
      docs,
      petId: 'pet-r1',
      name: '乔治',
      avatar: 'pet-r1-face.jpg',
      photo: 'pet-r1-photo.jpg',
    );
    await svc.setPassphrase(kUserPass);
    expect(await svc.storedPassphrase(), kUserPass);

    final File pack = await svc.createBackup();
    final Map<String, Object?> mf = await manifestOf(pack);
    final Map<String, Object?> kdf = Map<String, Object?>.from(mf['kdf']! as Map);
    final Directory ext = await externalS13();
    final File parked = File(p.join(ext.path, 'round1.petcare'));
    parked.writeAsBytesSync(pack.readAsBytesSync());

    print('S1_MANIFEST format=${mf['format']} fv=${mf['formatVersion']} '
        'rows=${mf['rowCount']} tables=${mf['tableCount']} '
        'cipher=${mf['dataCipher']} kdf=${kdf['alg']} iters=${kdf['iterations']} '
        'slots=${kdf['slots']}');
    print('S1_PARKED path=${parked.path} bytes=${parked.lengthSync()}');
    dumpPack('S1_PACK', pack);

    expect(kdf['alg'], 'PBKDF2-HMAC-SHA256');
    expect(kdf['iterations'], BackupCrypto.kdfIterations);
    expect(kdf['slots'], 2, reason: '用户口令 + 内置 123');
    expect(mf['dataCipher'], 'AES-256-GCM/PBKDF2');

    // 包停在这里等宿主 adb pull —— 用例一结束 `flutter test` 就会卸包，
    // /Android/data/com.petcare.app/ 整个消失，文件就没得拉了。
    print('S1_HOLD_START path=${parked.path}');
    await Future<void>.delayed(const Duration(seconds: 25));
    print('S1_HOLD_END');
    await db.close();
  });

  testWidgets('S2 恢复（换机后只给用户口令）', (WidgetTester tester) async {
    final File pack = await waitForPushed('round1.petcare');
    final AppDatabase db = AppDatabase.memory();
    final Directory docs = await docsDir('r2');
    final BackupService svc = BackupService(db, rootDir: docs);
    expect(await svc.storedPassphrase(), isNull, reason: '重装后本机没有任何口令残留');

    // 先证明「什么都不输」也能恢复：候选口令表 = 本机存的（空）+ 内置 123，
    // 也就是说这一条走的就是忘口令那条路，只是发生在用户口令恢复之前。
    //
    // 注：这里**不能**拿一个错口令去断言「必须报错」—— 按设计，候选里永远带
    // 123，所以错口令后面还会试 123 并成功。要证「两个口令都开不了」只能用
    // 单元测试里的替身（造一个不含 123 槽的包），真机造不出这种包。
    final Directory fallbackDocs = await docsDir('r2-fallback');
    final AppDatabase fallbackDb = AppDatabase.memory();
    final BackupService fallback = BackupService(
      fallbackDb,
      rootDir: fallbackDocs,
    );
    final RestoreResult viaFallback = await fallback.restoreFrom(pack);
    print('S2_NOINPUT rows=${viaFallback.rowCount} files=${viaFallback.restoredFiles} '
        'pet=${(await fallbackDb.select(fallbackDb.pets).getSingle()).name}');
    expect(viaFallback.rowCount, greaterThan(0));
    await fallbackDb.close();

    final RestoreResult r = await svc.restoreFrom(pack, passphrase: kUserPass);
    final Pet pet = await db.select(db.pets).getSingle();
    final List<Weight> weights = await db.select(db.weights).get();
    final Vaccine vx = await db.select(db.vaccines).getSingle();
    final File avatar = File(p.join(docs.path, 'avatars', 'pet-r1-face.jpg'));
    final File photo = File(p.join(docs.path, 'attachments', 'pet-r1-photo.jpg'));

    print('S2_RESTORED rows=${r.rowCount} tables=${r.tableCount} '
        'files=${r.restoredFiles} failed=${r.failedFiles}');
    print('S2_ROWS pet=${pet.name} history=${pet.medicalHistory} '
        'weights=${weights.map((Weight w) => w.grams).toList()} vx=${vx.name} '
        'avatar=${pet.avatarPath}');
    print('S2_FILES avatar=${avatar.existsSync()} ${avatar.existsSync() ? avatar.readAsStringSync() : ''} '
        'photo=${photo.existsSync()} ${photo.existsSync() ? photo.readAsStringSync() : ''}');

    expect(pet.name, '乔治');
    expect(pet.medicalHistory, contains('泌尿处方粮'));
    expect(weights.map((Weight w) => w.grams).toList()..sort(), <int>[4950, 5100]);
    expect(vx.name, '猫三联');
    expect(pet.avatarPath, 'pet-r1-face.jpg');
    expect(avatar.existsSync(), isTrue, reason: '头像要跟着数据库一起回来');
    expect(avatar.readAsStringSync(), 'AVATAR-pet-r1');
    expect(photo.existsSync(), isTrue, reason: '附件照片在恢复范围内');
    expect(photo.readAsStringSync(), 'PHOTO-pet-r1');
    expect(r.failedFiles, 0);
    await db.close();
  });

  testWidgets('S3 第二轮备份（换了另一个用户口令）', (WidgetTester tester) async {
    final AppDatabase db = AppDatabase.memory();
    final Directory docs = await docsDir('r3');
    final BackupService svc = BackupService(db, rootDir: docs);
    await seed(
      db,
      docs,
      petId: 'pet-r3',
      name: '娜娜',
      avatar: 'pet-r3-face.jpg',
      photo: 'pet-r3-photo.jpg',
    );
    await svc.setPassphrase(kUserPass2);
    final File pack = await svc.createBackup();
    final Directory ext = await externalS13();
    final File parked = File(p.join(ext.path, 'round2.petcare'));
    parked.writeAsBytesSync(pack.readAsBytesSync());
    final Map<String, Object?> kdf =
        Map<String, Object?>.from((await manifestOf(pack))['kdf']! as Map);
    print('S3_PARKED path=${parked.path} bytes=${parked.lengthSync()} '
        'slots=${kdf['slots']}');
    dumpPack('S3_PACK', pack);
    expect(kdf['slots'], 2);
    print('S3_HOLD_START path=${parked.path}');
    await Future<void>.delayed(const Duration(seconds: 25));
    print('S3_HOLD_END');
    await db.close();
  });

  testWidgets('S4 恢复（忘了自己的口令，只输 123）', (WidgetTester tester) async {
    final File pack = await waitForPushed('round2.petcare');
    final AppDatabase db = AppDatabase.memory();
    final Directory docs = await docsDir('r4');
    final BackupService svc = BackupService(db, rootDir: docs);
    expect(await svc.storedPassphrase(), isNull);

    final RestoreResult r = await svc.restoreFrom(
      pack,
      passphrase: BackupCrypto.fallbackPassphrase,
    );
    final Pet pet = await db.select(db.pets).getSingle();
    final List<Weight> weights = await db.select(db.weights).get();
    final File avatar = File(p.join(docs.path, 'avatars', 'pet-r3-face.jpg'));
    final File photo = File(p.join(docs.path, 'attachments', 'pet-r3-photo.jpg'));
    print('S4_RESTORED rows=${r.rowCount} files=${r.restoredFiles} '
        'failed=${r.failedFiles} pet=${pet.name} '
        'weights=${weights.map((Weight w) => w.grams).toList()} '
        'avatar=${avatar.existsSync()} photo=${photo.existsSync()}');
    expect(pet.name, '娜娜');
    expect(weights, isNotEmpty);
    expect(avatar.readAsStringSync(), 'AVATAR-pet-r3');
    expect(photo.readAsStringSync(), 'PHOTO-pet-r3');
    expect(r.failedFiles, 0);
    await db.close();
  });
}
