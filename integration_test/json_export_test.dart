import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/settings/data/backup_crypto.dart';
import 'package:petcare/features/settings/data/backup_service.dart';

import '_helpers.dart';

/// 真机证据：JSON 导出走的是**真 Keystore**（不是假实现），且导出的字节是密文。
///
/// 单元测试（`test/settings/json_export_encrypt_test.dart`）用假 crypto 钉格式，
/// 这里证明通道真的通：`BackupCrypto.kt` 拿得到 Keystore 密钥、加得开、解得回。
///
/// 断言与打印各一半：
/// - 断言保证「密文 / 可还原」这两件事成立；
/// - 打印（`J1_SEALED_*`）把路径、长度、文件头、明文探测结果交给 adb 侧核对，
///   因为设备上的文件是唯一能证明「拷出去也打不开」的物证。
void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('J-真机 1：Keystore 加密导出 → 字节是密文 → 本机导入还原', (
    WidgetTester tester,
  ) async {
    final AppDatabase db = await pumpFreshApp(tester);
    await seedCat(db);
    final BackupService svc = BackupService(db);

    expect(
      await BackupCrypto().isAvailable(),
      isTrue,
      reason: '真机上 Keystore 必须可用，否则导出只能失败',
    );

    final Uint8List sealed = await svc.exportSealedJson();
    expect(BackupCrypto.looksSealed(sealed), isTrue, reason: '密文要带魔数头');

    final String asText = String.fromCharCodes(sealed);
    expect(asText, isNot(contains('owner_id')));
    expect(asText, isNot(contains('petcare-export')));
    expect(asText, isNot(contains('Mimi')));

    // 落到真实私有目录：这个文件就是「用户拷出去的那个文件」。
    final Directory base = await getApplicationDocumentsDirectory();
    final File f = File(p.join(base.path, 'json-export-verify.json'));
    await f.writeAsBytes(sealed, flush: true);

    final String head = sealed
        .take(8)
        .map((int b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    debugPrint('J1_SEALED_PATH=${f.path}');
    debugPrint('J1_SEALED_BYTES=${sealed.length}');
    debugPrint('J1_SEALED_HEAD=$head');
    debugPrint(
      'J1_SEALED_PLAINTEXT_HITS='
      '${<String>['owner_id', 'petcare-export', 'Mimi'].where(asText.contains).length}',
    );

    // 从磁盘读回来（等于用户在文件管理器里选中这个文件）→ 本机可解并还原。
    final Uint8List fromDisk = await f.readAsBytes();
    expect(fromDisk.length, sealed.length);

    final ExportFilePayload payload = await svc.decodeExportFile(fromDisk);
    expect(payload.sealed, isTrue);
    expect(payload.data['pets'], isNotEmpty);

    await db.customStatement('DELETE FROM pets');
    expect(await db.select(db.pets).get(), isEmpty);

    final ImportOutcome outcome =
        await svc.importExportBytes(fromDisk, merge: false);
    expect(outcome.replaced, isNotNull);
    expect(outcome.replaced!.rowCount, greaterThan(0));
    expect(outcome.replaced!.restoredFiles, 0);

    final List<Pet> pets = await db.select(db.pets).get();
    debugPrint('J1_RESTORED_PETS=${pets.map((Pet x) => x.name).join(",")}');
    expect(pets.single.name, 'Mimi');

    // 收尾：这个验证文件不该留在「用户导出目录」里冒充真实导出。
    if (f.existsSync()) f.deleteSync();
  });

  testWidgets('J-真机 2：设置页导出入口写明加密口径', (WidgetTester tester) async {
    // takeScreenshot 之前必须先把 Flutter 面转成图像，否则 Android 上抓到的是黑图。
    await binding.convertFlutterSurfaceToImage();
    final AppDatabase db = await pumpFreshApp(tester);
    await seedCat(db);

    // 进设置：底部导航第四格 → 设置行在档案页。
    final Finder settings = find.text('设置');
    expect(settings, findsWidgets);
    await tester.tap(settings.first);
    await settle(tester);

    final Finder row = find.text('导出全部数据');
    for (int i = 0; i < 12 && row.evaluate().isEmpty; i++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -260));
      await settle(tester);
    }
    expect(row, findsOneWidget);
    expect(find.text('加密的 JSON 快照，只有这台手机能解开'), findsOneWidget);

    await tester.drag(find.byType(Scrollable).first, const Offset(0, -140));
    await settle(tester);
    await binding.takeScreenshot('j2-settings-export-row');
  });
}
