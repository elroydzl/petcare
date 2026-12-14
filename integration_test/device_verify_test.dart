import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/pdf_export/data/health_summary_renderer.dart';
import 'package:petcare/features/pdf_export/data/report_data_loader.dart';
import 'package:petcare/features/pdf_export/domain/health_summary_template.dart';
import 'package:petcare/features/pdf_export/domain/health_summary_view.dart';
import 'package:petcare/features/pdf_export/domain/pet_report_data.dart';
import 'package:petcare/features/pets/data/senior_repository.dart';
import 'package:petcare/features/pets/domain/senior_care_rules.dart';
import 'package:petcare/features/settings/data/backup_crypto.dart';
import 'package:petcare/features/settings/data/backup_service.dart';
import 'package:petcare/features/today/data/today_repository.dart';
import 'package:petcare/features/today/presentation/today_page.dart';

import '../test/pdf_export/seed_full_pet.dart';
import '_helpers.dart';

/// 真机补验（2026-11-24）：总验收里记为 CANNOT-VERIFY 的 4 项。
///
/// 四项都不靠「看起来对」，而是让设备自己产出物证，再用 adb 拉到宿主侧复核：
/// D1 导出密文写进外部私有目录 → adb pull → hexdump 里不许有明文；
/// D2 PDF 同样落盘 → pypdf 抽文本 + 查矢量操作（折线图）；
/// D3 老年专区四卡 + 问卷提交 + 非老年不触发，断言打库不打眼睛；
/// D4 三点人工确认里能自动化的部分（Keystore 真可用、导出后缀 .json）在此闭环，
///    异机被拒交给宿主侧「无密钥解不开」实测 + 报告里写明复现方式。
///
/// 所有用例都用测试宠物（Mimi / 年糕），不碰设备上已有的真实数据：
/// `pumpFreshApp` 用的是内存库，跑完即丢。
void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  /// 外部私有目录：`/storage/emulated/0/Android/data/com.petcare.app/files/...`，
  /// adb pull 能直接读，不需要 root、也不需要 run-as。
  /// 把字节切成 base64 片段打到日志里。
  ///
  /// 为什么不用落盘 + adb pull：`flutter drive` 跑完会把 debug 包卸掉，
  /// 包一卸 `/Android/data/com.petcare.app/` 整个目录跟着消失，pull 必然
  /// `No such file or directory`（本轮实测）。日志能活下来，所以物证走日志，
  /// 宿主侧再拼回原文件验字节。
  void dumpBase64(String tag, List<int> bytes, {int chunk = 512}) {
    final String b64 = base64Encode(bytes);
    final int chunks = (b64.length / chunk).ceil();
    for (int i = 0; i < chunks; i++) {
      final int start = i * chunk;
      final int end = start + chunk < b64.length ? start + chunk : b64.length;
      debugPrint('$tag ${i.toString().padLeft(3, '0')}=${b64.substring(start, end)}');
    }
    debugPrint('${tag}_CHUNKS=$chunks');
    debugPrint('${tag}_BYTES=${bytes.length}');
  }

  Future<Directory> artifactDir() async {
    final Directory? ext = await getExternalStorageDirectory();
    final Directory dir = Directory(p.join(ext!.path, 'device-verify'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  testWidgets('D1 JSON 导出：真 Keystore 密文 → 本机还原 → 旧明文兼容 → 无密钥硬失败', (
    WidgetTester tester,
  ) async {
    // 只做数据与通道，不截图 → 不调 convertFlutterSurfaceToImage。
    // 教训：在同一个 run 里「转换了 surface 却不截图」，后面用例的 takeScreenshot 会挂住
    // （本轮 D3 就卡在第一次截图，日志停在 D3_PLANS 之后再无输出）。
    final AppDatabase db = await pumpFreshApp(tester);
    await seedCat(db, grams: 4200);
    final BackupService svc = BackupService(db);
    final Directory dir = await artifactDir();

    // ---- 1) Keystore 真的在（不是假实现） ----
    expect(
      await BackupCrypto().isAvailable(),
      isTrue,
      reason: '真机上 Keystore 必须可用，否则导出只能失败',
    );

    // ---- 2) 导出 → 密文 ----
    final Uint8List sealed = await svc.exportSealedJson();
    expect(
      String.fromCharCodes(sealed.take(8)),
      'PETCSVBK',
      reason: '密文头部要带魔数（BackupCrypto.kt 定死的格式）',
    );
    expect(sealed.length, greaterThan(64));
    final String asText = String.fromCharCodes(sealed);
    for (final String marker in <String>[
      'owner_id',
      'petcare-export',
      'Mimi',
      '"pets"',
    ]) {
      expect(
        asText.contains(marker),
        isFalse,
        reason: '密文里不该出现明文标记 $marker',
      );
    }

    // ---- 3) 落盘（后缀必须是 .json，内容是密文） ----
    final File sealedFile =
        File(p.join(dir.path, 'json-export-sealed.json'));
    await sealedFile.writeAsBytes(sealed, flush: true);
    expect(p.extension(sealedFile.path), '.json');
    debugPrint('D1_SEALED_PATH=${sealedFile.path}');
    debugPrint('D1_SEALED_BYTES=${sealed.length}');
    debugPrint(
      'D1_SEALED_HEAD=${sealed.take(8).map((int b) => b.toRadixString(16).padLeft(2, '0')).join()}',
    );
    debugPrint('D1_SEALED_SUFFIX=${p.extension(sealedFile.path)}');
    debugPrint(
      'D1_PLAINTEXT_HITS=${<String>['owner_id', 'petcare-export', 'Mimi', '"pets"'].where(asText.contains).length}',
    );
    dumpBase64('D1_B64', sealed);

    // ---- 4) 从磁盘读回来 == 用户在文件管理器里选中这个文件 ----
    final Uint8List fromDisk = await sealedFile.readAsBytes();
    final ExportFilePayload payload = await svc.decodeExportFile(fromDisk);
    expect(payload.sealed, isTrue, reason: '要按密文走解密路径，不是当明文解析');
    expect(payload.data['pets']!.single['name'], 'Mimi');

    // ---- 5) 清库 → 导入还原 ----
    // pets 被 weights / daily_logs 等子表引用，直接删会撞外键（真机上首次跑就报了
    // `FOREIGN KEY constraint failed (code 787)`），所以按依赖顺序先清子表。
    await db.customStatement('DELETE FROM weights');
    await db.customStatement('DELETE FROM pets');
    expect(await db.select(db.pets).get(), isEmpty);
    final ImportOutcome restored =
        await svc.importExportBytes(fromDisk, merge: false);
    expect(restored.replaced, isNotNull);
    expect(restored.replaced!.rowCount, greaterThan(0));
    expect((await db.select(db.pets).get()).single.name, 'Mimi');
    debugPrint('D1_RESTORED_NAME=Mimi');

    // ---- 6) 旧版**明文** JSON 仍能导入（不能让人以前导出的作废） ----
    final List<Map<String, Object?>> petRows =
        await svc.dumpAll().then((Map<String, List<Map<String, Object?>>> m) =>
            m['pets']!);
    final Map<String, Object?> legacyRow =
        Map<String, Object?>.from(petRows.single)
          ..['id'] = 'pet-legacy'
          ..['name'] = '旧明文猫';
    final String legacyJson = const JsonEncoder.withIndent('  ')
        .convert(<String, Object?>{
      'format': BackupService.exportFormat,
      'exportedAt': DateTime.now().toIso8601String(),
      'schemaVersion': db.schemaVersion,
      'data': <String, Object?>{
        'pets': <Map<String, Object?>>[legacyRow],
      },
    });
    expect(legacyJson.contains('旧明文猫'), isTrue,
        reason: '这就是旧格式的样子：明文可读');
    final File legacyFile =
        File(p.join(dir.path, 'json-export-legacy-plain.json'));
    await legacyFile.writeAsBytes(utf8.encode(legacyJson), flush: true);
    debugPrint('D1_LEGACY_PATH=${legacyFile.path}');
    debugPrint('D1_LEGACY_BYTES=${legacyJson.length}');
    dumpBase64('D1_LEGACY_B64', utf8.encode(legacyJson), chunk: 400);

    await db.customStatement('DELETE FROM weights');
    await db.customStatement('DELETE FROM pets');
    final ImportOutcome legacy =
        await svc.importExportBytes(legacyFile.readAsBytesSync(), merge: false);
    expect(legacy.replaced, isNotNull);
    expect((await db.select(db.pets).get()).single.name, '旧明文猫');
    debugPrint('D1_LEGACY_IMPORTED=旧明文猫');

    // ---- 7) 无 Keystore 时必须硬失败，绝不落明文 ----
    final BackupService noKey = BackupService(db, crypto: _NoKeyCrypto());
    Object? thrown;
    try {
      await noKey.exportSealedJson();
    } catch (e) {
      thrown = e;
    }
    expect(thrown, isA<StateError>(),
        reason: '没有密钥要抛 StateError，而不是悄悄导出明文');
    expect('$thrown'.contains('不会落明文'), isTrue);
    debugPrint('D1_NO_KEY_THROWN=${'$thrown'.replaceAll('\n', ' ')}');
    debugPrint('D1_NO_KEY_FILE_COUNT=${dir.listSync().whereType<File>().where((File f) => f.path.contains('no-key')).length}');
  });

  testWidgets('D2 PDF 健康档案摘要：真机生成 → 字段与库一致 → 落盘备抽检', (
    WidgetTester tester,
  ) async {
    final AppDatabase db = await pumpFreshApp(tester);
    await seedCat(db);

    // 种子：6 条体重（最近两次 −5.7%）、近 7 天日常、一条就诊。
    // 注意：这里 seedCat 不带 grams —— 它会顺手插一条「1 天前」的体重，
    // 那一条会变成「最近一次」，把这组刻意的序列冲掉（第一次跑实际算出 +1%）。

    final int now = DateTime.now().millisecondsSinceEpoch;
    const int day = 86400000;
    final List<List<double>> weights = <List<double>>[
      <double>[4400, 80],
      <double>[4250, 61],
      <double>[4300, 40],
      <double>[4280, 20],
      <double>[4400, 12],
      <double>[4150, 4],
    ];
    for (int i = 0; i < weights.length; i++) {
      await db.into(db.weights).insert(
            WeightsCompanion.insert(
              id: 'w-d2-$i',
              petId: 'pet-1',
              grams: weights[i][0],
              measuredAt: now - weights[i][1].toInt() * day,
              createdAt: now,
              updatedAt: now,
            ),
          );
    }
    for (int i = 0; i < 7; i++) {
      final int at = now - i * day;
      for (final List<Object> row in <List<Object>>[
        <Object>['water', 120.0],
        <Object>['food', 38.0],
      ]) {
        await db.into(db.dailyLogs).insert(
              DailyLogsCompanion.insert(
                id: 'log-d2-${row[0]}-$i',
                petId: 'pet-1',
                metric: row[0] as String,
                occurredAt: at,
                valueNum: Value(row[1] as double),
                createdAt: now,
                updatedAt: now,
              ),
            );
      }
      await db.into(db.dailyLogs).insert(
            DailyLogsCompanion.insert(
              id: 'log-d2-stool-$i',
              petId: 'pet-1',
              metric: 'stool',
              occurredAt: at,
              valueEnum: const Value('normal'),
              createdAt: now,
              updatedAt: now,
            ),
          );
    }
    await db.into(db.healthEvents).insert(
          HealthEventsCompanion.insert(
            id: 'ev-d2-visit',
            petId: 'pet-1',
            type: 'visit',
            title: '复查',
            detail: const Value('膀胱炎复查，B超未见异常'),
            hospital: const Value('安心宠物医院'),
            doctor: const Value('李医生'),
            occurredAt: now - 19 * day,
            createdAt: now,
            updatedAt: now,
          ),
        );

    // ---- 1) 真机生成 PDF ----
    final HealthSummaryTemplate template = HealthSummaryTemplate();
    final PetReportData data =
        await ReportDataLoader(db).load('pet-1', template.sections);
    final Uint8List pdf =
        await HealthSummaryRenderer().render(data, template);
    expect(pdf.length, greaterThan(10000), reason: '一份有内容的摘要不该这么小');
    expect(String.fromCharCodes(pdf.take(4)), '%PDF');
    debugPrint('D2_PDF_BYTES=${pdf.length}');

    // ---- 2) 字段抽查：与库里、与规则各算一遍 ----
    final HealthSummaryView view =
        HealthSummaryView.build(data, now: DateTime.now());
    // 体重变化：4150 vs 4400 → -5.68%
    expect(view.trend.changePercent, isNotNull);
    expect(view.trend.changePercent!.round(), -6);
    expect(view.trend.points.length, 6);
    // spanText 是「起 → 止 · N 次」，不带克数（克数在 PDF 的表格与图里）。
    expect(view.trend.spanText, contains('6 次'));
    expect(view.trend.points.first.grams, 4400);
    expect(view.trend.points.last.grams, 4150);
    // 日均补水 120、进食 38
    final MetricAverage water = view.metricAverages
        .firstWhere((MetricAverage m) => m.label.contains('补水'));
    expect(water.valueText, contains('120'));
    expect(water.count, 7);
    final MetricAverage food = view.metricAverages
        .firstWhere((MetricAverage m) => m.label.contains('进食'));
    expect(food.valueText, contains('38'));
    // 排便众数 normal
    expect(view.metricAverages.map((MetricAverage m) => m.label).join(','),
        contains('排便'));
    // 下次体检：老猫（13 岁 6 个月，未满 15 岁）→ 6 个月
    final int months = checkupIntervalMonths(
      species: 'cat',
      sizeTier: null,
      ageMonths: 162,
    )!;
    expect(months, 6);
    // 下次称重：最近一次称重 + 14 天
    expect(view.plan.weighDueAt.isAfter(DateTime.now().subtract(const Duration(days: 20))), isTrue);
    expect(view.plan.weighBasis, contains('2 周'));
    // 最近就诊来自那条 health_event
    expect(view.lastVisit, isNotNull);
    expect(view.lastVisit!.occurredAt.isBefore(DateTime.now()), isTrue);
    debugPrint(
      'D2_FIELDS trend=${view.trend.changePercent} points=${view.trend.points.length} '
      'water=${water.valueText} food=${food.valueText} '
      'checkup=${view.plan.checkupDueAt.toIso8601String().substring(0, 10)} '
      'weigh=${view.plan.weighDueAt.toIso8601String().substring(0, 10)}',
    );

    // ---- 3) 落盘供 adb pull ----
    final Directory dir = await artifactDir();
    final File f = File(p.join(dir.path, 'health-summary.pdf'));
    await f.writeAsBytes(pdf, flush: true);
    debugPrint('D2_PDF_PATH=${f.path}');
    dumpBase64('D2_PDF_B64', pdf, chunk: 512);
    expect(p.extension(f.path), '.pdf');
  });

  testWidgets('D3 老年专区：四卡齐、6/4 个月切换、称重提示、问卷可提交、非老年不触发', (
    WidgetTester tester,
  ) async {
    // D3 要一张专区截图（业主看的是界面），所以在用例开头转 surface；
    // D1 那种「转了却不截图」的写法才是会挂住的那种。
    await binding.convertFlutterSurfaceToImage();
    final AppDatabase db = await pumpFreshApp(tester);
    // 同样不带 grams：seedCat 的「1 天前 4200」会落在 90 天窗口末尾，
    // 让首尾差从 −5.7% 变成 −4.5%，weighHint 就不触发了。
    await seedCat(db, name: '年糕');

    // 老猫：2013-05-20 出生 → 13 岁半
    final int oldBirth = DateTime(2013, 5, 20).millisecondsSinceEpoch;
    await (db.update(db.pets)
          ..where(($PetsTable t) => t.id.equals('pet-1')))
        .write(PetsCompanion(birthDate: Value(oldBirth)));

    // 体重下降 6% 的序列，触发「可以每周称」提示
    final int now = DateTime.now().millisecondsSinceEpoch;
    const int day = 86400000;
    for (final List<Object> row in <List<Object>>[
      <Object>['w-d3-0', 4400.0, 12],
      <Object>['w-d3-1', 4150.0, 3],
    ]) {
      await db.into(db.weights).insert(
            WeightsCompanion.insert(
              id: row[0] as String,
              petId: 'pet-1',
              grams: row[1] as double,
              measuredAt: now - (row[2] as int) * day,
              createdAt: now,
              updatedAt: now,
            ),
          );
    }

    // ensurePlans 由专区打开时自动跑；这里先验规则层
    expect(
      checkupIntervalMonths(species: 'cat', sizeTier: null, ageMonths: 162),
      6,
    );
    expect(
      checkupIntervalMonths(species: 'cat', sizeTier: null, ageMonths: 181),
      4,
      reason: '猫满 15 岁后加密到 4 个月',
    );

    // ---- 进专区：从今日页的老年提示条进（顺带验入口本身）----
    await TodayRepository(db).setActivePet('pet-1');
    await pumpPageWith(tester, db, const TodayPage());
    final Finder openZone = find.byKey(const Key('senior-hint-open'));
    expect(openZone, findsOneWidget, reason: '今日页要有老年条的「查看」入口');
    await tester.tap(openZone);
    await settle(tester);

    expect(find.text('年糕 · 老年照护'), findsOneWidget);
    expect(find.text('体重'), findsWidgets);
    expect(find.text('该做的事'), findsOneWidget);
    expect(find.text('居家照护 10 条'), findsOneWidget);
    expect(find.textContaining('体检约每 6 个月'), findsWidgets);

    // 称重提示在体重卡下面，先滚过去（ListView 懒加载，不滚就找不到）。
    final Finder weeklyHint = find.textContaining('可以考虑每周称一次');
    for (int i = 0; i < 8 && weeklyHint.evaluate().isEmpty; i++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
      await settle(tester);
    }
    expect(weeklyHint, findsOneWidget,
        reason: '近 90 天下降 6% 要给「可以考虑每周称一次」的提示');

    // 四类计划真被种下（断言打库）
    final List<Plan> plans = await db.select(db.plans).get();
    final Set<String> kinds = plans.map((Plan x) => x.kind).toSet();
    expect(kinds, containsAll(<String>[
      'checkup',
      'weigh',
      'joint_checkin',
      'cognitive_checkin',
    ]));
    final Plan checkup = plans.firstWhere((Plan x) => x.kind == 'checkup');
    expect(checkup.repeatRule, 'every:6m');
    final Plan weigh = plans.firstWhere((Plan x) => x.kind == 'weigh');
    expect(weigh.repeatRule, 'every:14d');
    final Plan joint = plans.firstWhere((Plan x) => x.kind == 'joint_checkin');
    expect(joint.repeatRule, 'every:1m');
    final Plan cognitive =
        plans.firstWhere((Plan x) => x.kind == 'cognitive_checkin');
    expect(cognitive.repeatRule, 'every:6m');
    debugPrint(
      'D3_PLANS=${plans.map((Plan x) => '${x.kind}:${x.repeatRule}').join(',')}',
    );
    await binding.takeScreenshot('d3-senior-zone-top');

    // ---- 关节问卷：打开 → 选一档 → 保存 → 库里落条目 ----
    // 「填写」不是按钮组件，是卡片尾部的一段可点文本（外层 GestureDetector）。
    // 所以按文本找；关节卡在认知卡上面，`.first` 就是关节。
    final Finder jointFill = find.text('填写');
    expect(jointFill, findsWidgets);
    await tester.tap(jointFill.first);
    await settle(tester);
    expect(find.text('关节与活动问卷'), findsWidgets);

    final Finder levelChip = find.byKey(const Key('senior-level-jump_down-2'));
    for (int i = 0; i < 10 && levelChip.evaluate().isEmpty; i++) {
      await tester.drag(find.byType(Scrollable).last, const Offset(0, -240));
      await settle(tester);
    }
    expect(levelChip, findsOneWidget);
    await tester.tap(levelChip);
    await settle(tester);
    await tester.tap(find.byKey(const Key('senior-checkin-save')));
    await settle(tester);

    final List<SeniorCheckIn> saved = await db.select(db.seniorCheckIns).get();
    expect(saved, isNotEmpty, reason: '保存必须真的写库');
    expect(saved.where((SeniorCheckIn r) => r.itemKey == 'jump_down').single.level,
        2);
    debugPrint('D3_CHECKIN_ROWS=${saved.length}');
    debugPrint(
      'D3_CHECKIN_KINDS=${saved.map((SeniorCheckIn r) => r.kind).toSet().join(',')}',
    );

    // ---- 10 条照护清单完整（放在问卷之后：清单在页尾，先滚到底会找不到顶部的「填写」）----
    final Finder lastTip = find.text('绝不喂人的止痛药');
    for (int i = 0; i < 16 && lastTip.evaluate().isEmpty; i++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -320));
      await settle(tester);
    }
    expect(lastTip, findsOneWidget, reason: '10 条要能滚到底');

    // ---- 非老年不触发 ----
    final AppDatabase db2 = await pumpFreshApp(tester);
    await seedCat(db2, petId: 'pet-2', name: '小二', grams: 3000);
    await (db2.update(db2.pets)
          ..where(($PetsTable t) => t.id.equals('pet-2')))
        .write(
          PetsCompanion(
            birthDate: Value(
              DateTime(DateTime.now().year - 2, 5, 1).millisecondsSinceEpoch,
            ),
          ),
        );
    final SeniorRepository repo2 = SeniorRepository(db2);
    expect(await repo2.ensurePlans('pet-2'), 0,
        reason: '非老年不许种任何老年计划');
    expect(await db2.select(db2.plans).get(), isEmpty);
    final SeniorSnapshot snap = await repo2.load('pet-2');
    expect(snap.isSenior, isFalse);
    debugPrint('D3_YOUNG_IS_SENIOR=${snap.isSenior} PLANS=${(await db2.select(db2.plans).get()).length}');
  });

  testWidgets('D4 设置页导出入口：文案写明加密口径，后缀与入口不变', (
    WidgetTester tester,
  ) async {
    await binding.convertFlutterSurfaceToImage();
    final AppDatabase db = await pumpFreshApp(tester);
    await seedCat(db);

    // 「设置」是档案页 AppBar 上 IconButton 的 tooltip（不是可见文本），
    // 所以先切到档案 tab，再按 tooltip 点进去。
    final Finder archiveTab = find.text('档案');
    expect(archiveTab, findsWidgets);
    await tester.tap(archiveTab.last);
    await settle(tester);
    final Finder settingsBtn = find.byTooltip('设置');
    expect(settingsBtn, findsWidgets);
    await tester.tap(settingsBtn.first);
    await settle(tester);

    final Finder row = find.text('导出全部数据');
    for (int i = 0; i < 12 && row.evaluate().isEmpty; i++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -260));
      await settle(tester);
    }
    expect(row, findsOneWidget);
    expect(
      find.text('加密的 JSON 快照，只有这台手机能解开'),
      findsOneWidget,
      reason: '界面必须写明「拷出去打不开」，否则用户以为是坏文件',
    );
    expect(BackupService.sealedExportSuffix, '.json',
        reason: '业主定的是「文件名与入口不变」，不加 .enc');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -140));
    await settle(tester);
    await binding.takeScreenshot('d4-settings-export');
    debugPrint('D4_SUFFIX=${BackupService.sealedExportSuffix}');
  });

  // PDF-01 真机补验：病史 3 行把「下次复查与就诊准备」顶到第 2 页。
  // 用与单测同一个「填满的宠物」种子，保证版面量级和真实档案一致；
  // 断言页数只用 renderWithPaging 的返回值，最后一卡是否落在第 1 页由
  // 宿主侧对还原出来的 PDF 抽文本确认（`tool/pdf_text_dump.py`）。
  testWidgets('D5 分页（PDF-01）：有病史与无病史都排成一页', (WidgetTester tester) async {
    // 为什么不用外面的 dumpBase64：`debugPrint` 走的是 throttled 实现，
    // 一次 5 万字节的 PDF 会在第 12 个分块之后被整段丢弃（本轮实测只拿到
    // 23/131 块）。`print` 不节流，几十 KB 的 base64 能完整落到 `flutter test`
    // 的日志里，宿主侧再拼回来。
    void dumpRaw(String tag, List<int> bytes) {
      const int chunk = 512;
      final String b64 = base64Encode(bytes);
      for (int i = 0; i * chunk < b64.length; i++) {
        final int start = i * chunk;
        final int end = start + chunk < b64.length ? start + chunk : b64.length;
        // ignore: avoid_print
        print('$tag ${i.toString().padLeft(3, '0')}=${b64.substring(start, end)}');
      }
      // 这两行是宿主侧拼接时的校验位，不是给人看的日志。
      // ignore: avoid_print
      print('${tag}_CHUNKS=${(b64.length / chunk).ceil()}');
      // ignore: avoid_print
      print('${tag}_BYTES=${bytes.length}');
    }

    final AppDatabase db = await pumpFreshApp(tester);
    int ms(int y, int m, int d, [int hour = 9]) =>
        DateTime(y, m, d, hour).millisecondsSinceEpoch;
    final String petId = await seedFullPet(db, ms);
    const HealthSummaryTemplate template = HealthSummaryTemplate();

    const String history = '2024-03 膀胱炎，已治愈\n'
        '2025-06 牙结石，全麻洁牙\n'
        '2026-01 皮肤真菌，外用药两周';
    await (db.update(db.pets)..where(($PetsTable t) => t.id.equals(petId)))
        .write(const PetsCompanion(medicalHistory: Value<String>(history)));

    PetReportData data = await ReportDataLoader(
      db,
    ).load(petId, template.sections);
    final HealthSummaryView view = HealthSummaryView.build(
      data,
      now: DateTime.now(),
    );
    // 铁律相关：体重仍按点画折线，6 点 = 5 段。
    expect(view.trend.points.length, 6, reason: '体重折线必须有 6 个点');
    debugPrint(
      'D5_TREND points=${view.trend.points.length} '
      'segments=${view.trend.points.length - 1} span=${view.trend.spanText}',
    );

    final (Uint8List withHistory, int pagesWithHistory) =
        await const HealthSummaryRenderer().renderWithPaging(data, template);
    debugPrint(
      'D5_PAGES_HISTORY=$pagesWithHistory BYTES=${withHistory.length}',
    );
    expect(pagesWithHistory, 1, reason: '有病史时最后一卡不能单独成第 2 页');
    dumpRaw('D5_HISTORY_PDF_B64', withHistory);

    await (db.update(db.pets)..where(($PetsTable t) => t.id.equals(petId)))
        .write(const PetsCompanion(medicalHistory: Value<String?>(null)));
    data = await ReportDataLoader(db).load(petId, template.sections);
    final (Uint8List noHistory, int pagesNoHistory) =
        await const HealthSummaryRenderer().renderWithPaging(data, template);
    debugPrint('D5_PAGES_NOHISTORY=$pagesNoHistory BYTES=${noHistory.length}');
    expect(pagesNoHistory, 1, reason: '清空病史后仍应是一页');
    dumpRaw('D5_NOHISTORY_PDF_B64', noHistory);
  });
}

/// 模拟「这台设备没有 Keystore」：`isAvailable` 恒 false。
/// 只用来验 `exportSealedJson` 的硬失败分支，不参与任何真实导出。
class _NoKeyCrypto extends BackupCrypto {
  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<Uint8List> encrypt(Uint8List plain) async =>
      throw UnsupportedError('不该被调用：没有密钥时 exportSealedJson 要先拦住');

  @override
  Future<Uint8List> decrypt(Uint8List sealed) async =>
      throw UnsupportedError('不该被调用');
}
