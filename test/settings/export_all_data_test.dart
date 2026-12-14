import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/settings/data/backup_service.dart';
import 'package:petcare/features/settings/data/saf_file_bridge.dart';
import 'package:petcare/features/settings/data/settings_repository.dart';
import 'package:petcare/features/settings/presentation/settings_page.dart';
import 'package:petcare/providers.dart'
    show dbProvider, safFileBridgeProvider, settingsRepositoryProvider;
import 'package:petcare/theme/app_theme.dart';

import '../support/fake_backup_crypto.dart';

/// 「导出全部数据」要落到用户拿得到的地方（REPORT 2026-12-04 S2#2）。
///
/// 真机现象：点「导出全部数据」，文件写进 `/data/.../app_flutter/`，然后
/// 弹窗自己写着「这个目录是应用私有空间，要用文件管理器或连电脑才能拷出来。
/// 导出到手机公共目录需要接系统文件选择器，还没做」—— 用户点了导出，
/// 文件不在他能打开的任何地方，这条等于没实现。
///
/// 修法：走已经存在的 SAF 通路（`ACTION_CREATE_DOCUMENT`），让用户自己挑
/// 位置。这里守三件事：
/// 1. 有 SAF 时**不写应用私有目录**，只写进用户选的那个 uri；
/// 2. 落盘名以 SAF 回查的真名为准（S3#10 的同一根因：SAF 会按 MIME 补后缀）；
/// 3. 没有 SAF 时才退回私有目录 —— 那是兜底，不是主路径。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late Directory tmp;
  late BackupService svc;

  setUp(() async {
    db = AppDatabase.memory();
    tmp = await Directory.systemTemp.createTemp('petcare_export_all_test');
    svc = BackupService(db, rootDir: tmp, crypto: FakeBackupCrypto());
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
  });

  tearDown(() async {
    await db.close();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('E1 有 SAF：写进用户选的位置，不落应用私有目录', () async {
    final _RecordingBridge bridge = _RecordingBridge();

    final String? name = await svc.exportSealedViaSaf(bridge);

    expect(name, isNotNull, reason: '导出成功要回报落盘名');
    expect(bridge.createdName, hasLength(1), reason: '只该弹一次文件选择器');
    expect(
      bridge.createdMime.first,
      safJsonMimeType,
      reason: 'JSON 快照要报 application/json，SAF 才不会补成 .zip',
    );
    expect(bridge.createdName.first.endsWith('.json'), isTrue);
    expect(bridge.written, hasLength(1), reason: '字节要交给用户选的那个 uri');

    // 导出的是密文，不是明文 JSON —— 业主裁决不落明文。
    final Uint8List bytes = bridge.written.single;
    expect(bytes, isNotEmpty);

    // 主路径不该在应用私有目录里留下文件。
    final List<String> leftOver = tmp
        .listSync(recursive: true)
        .whereType<File>()
        .map((File f) => f.uri.pathSegments.last)
        .where((String n) => n.startsWith('petcare-export-'))
        .toList();
    expect(leftOver, isEmpty, reason: 'SAF 路径不该再写私有目录');
  });

  test('E2 落盘名以 SAF 回查的真名为准（SAF 会按 MIME 补后缀）', () async {
    // 模拟系统把建议名补成 .json：建议名与真名不一致时，
    // 提示必须说真名，否则用户按提示找不到文件（S3#10 同一根因）。
    final _RecordingBridge bridge = _RecordingBridge(
      actualName: 'petcare-export-20261204-175500.json',
    );

    final String? name = await svc.exportSealedViaSaf(bridge);

    expect(name, 'petcare-export-20261204-175500.json');
    expect(
      name,
      isNot(bridge.suggested.single),
      reason: '平台回报的真名优先于我们建议的名字',
    );
  });

  test('E3 没有 SAF（返回 null）时不抛异常，交给调用方兜底', () async {
    final _RecordingBridge bridge = _RecordingBridge(uri: null);

    expect(await svc.exportSealedViaSaf(bridge), isNull);
    expect(bridge.written, isEmpty);
  });

  test('E4 导出名带秒，连续两次不撞名', () {
    final DateTime t = DateTime(2026, 12, 4, 17, 55, 30);
    expect(BackupService.sealedExportName(t), 'petcare-export-20261204-175530.json');
    expect(
      BackupService.sealedExportName(t.add(const Duration(seconds: 1))),
      isNot(BackupService.sealedExportName(t)),
      reason: '同名会覆盖上一次导出',
    );
  });

  testWidgets('E6 UI：点「导出全部数据」弹系统文件选择器并写字节，弹窗不再自陈「还没做」',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 4800);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final _RecordingBridge bridge = _RecordingBridge(
      actualName: 'petcare-export-20261204-175500.json',
    );
    // 设置页从 settingsRepositoryProvider 取 backup，这里换成临时目录 +
    // 假 Keystore，才能把「点一下 → 选择器 → 写字节 → 弹提示」走完整。
    final SettingsRepository repo = SettingsRepository(
      db,
      BackupService(db, rootDir: tmp, crypto: FakeBackupCrypto()),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          safFileBridgeProvider.overrideWithValue(bridge),
          settingsRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(theme: buildAppTheme(), home: const SettingsPage()),
      ),
    );
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final Finder row = find.text('导出全部数据');
    expect(row, findsOneWidget, reason: '前置：设置页没有这个入口');

    await tester.tap(row);
    for (int i = 0; i < 40 && find.text('已导出').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    expect(
      bridge.suggested,
      hasLength(1),
      reason: 'SAF 选择器必须被拉起 —— 以前这里直接往私有目录写，'
          '然后在弹窗里承认「接系统文件选择器还没做」（S2#2）',
    );
    expect(bridge.suggested.single.endsWith('.json'), isTrue);
    expect(bridge.createdMime.single, safJsonMimeType);
    expect(bridge.written, hasLength(1), reason: '字节要写进用户选的位置');

    // 弹窗报的是 SAF 回查的真名，且不再自陈「还没做」。
    expect(find.text('已导出'), findsOneWidget);
    expect(find.text('文件：petcare-export-20261204-175500.json'), findsOneWidget);
    expect(find.textContaining('还没做'), findsNothing);
    expect(find.textContaining('应用私有空间'), findsNothing);

    // 私有目录里不该再留同名导出文件。
    final List<String> leftOver = tmp
        .listSync(recursive: true)
        .whereType<File>()
        .map((File f) => f.uri.pathSegments.last)
        .where((String n) => n.startsWith('petcare-export-'))
        .toList();
    expect(leftOver, isEmpty, reason: 'SAF 路径不该再写私有目录');
  });

  test('E5 没有密钥时硬失败，不落明文（回归）', () async {
    final BackupService noKey = BackupService(
      db,
      rootDir: tmp,
      crypto: FakeBackupCrypto(available: false),
    );

    await expectLater(
      noKey.exportSealedViaSaf(_RecordingBridge()),
      throwsA(anything),
    );
  });
}

/// 记录 SAF 调用的假桥。`uri == null` 模拟用户取消 / 平台没有选择器。
class _RecordingBridge extends SafFileBridge {
  _RecordingBridge({this.uri = 'content://petcare/test/export', this.actualName});

  final String? uri;

  /// 回查 `describe` 时平台回报的真名；null 表示平台答不上来。
  final String? actualName;

  final List<String> suggested = <String>[];
  final List<String> createdName = <String>[];
  final List<String> createdMime = <String>[];
  final List<Uint8List> written = <Uint8List>[];

  @override
  Future<String?> createFile({
    required String suggestedName,
    String mimeType = safZipMimeType,
  }) async {
    suggested.add(suggestedName);
    if (uri == null) return null;
    createdName.add(suggestedName);
    createdMime.add(mimeType);
    return uri;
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
