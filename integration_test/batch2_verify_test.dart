import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/dosing/domain/compute_freshness.dart';
import 'package:petcare/features/dosing/domain/dose_types.dart' show WeightFreshness;
import 'package:petcare/features/dosing/presentation/medication_page.dart';
import 'package:petcare/features/pets/presentation/pet_form_page.dart';
import 'package:petcare/features/reports/domain/report_period.dart';
import 'package:petcare/features/reports/presentation/report_page.dart';
import 'package:petcare/features/settings/data/backup_crypto.dart';
import 'package:petcare/features/settings/data/backup_service.dart';
import 'package:petcare/features/timeline/presentation/timeline_page.dart';
import 'package:petcare/theme/app_theme.dart' show T;
import 'package:petcare/widgets/weight_bar.dart';

import '_helpers.dart';

/// 批次 2 真机取证（只验证，不改产品代码）：
///   ① A6 —— 触摸目标 ≥48dp：物种/性别 chip、体重条「称一次」、周/月切换
///   ② A6b —— 时间轴「清除筛选」在窄屏可见且可点（原来在横滑行尾部点不到）
///   ③ A2 —— Keystore 通道真的通：备份包里出现 `csv/*.csv.enc` 且能解回
///   ④ A5 —— 界面不再出现「取整误差」
///
/// 用法：
///   bash tool/f.sh drive --driver=test_driver/batch2_shots_driver.dart \
///     --target=integration_test/batch2_verify_test.dart -d R5CR92FRSFZ
void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> shot(WidgetTester tester, String name) async {
    await settle(tester, rounds: 4);
    await binding.takeScreenshot(name);
  }

  Future<void> waitFor(WidgetTester tester, Finder finder, {String? what}) async {
    for (int i = 0; i < 40; i++) {
      if (finder.evaluate().isNotEmpty) return;
      await tester.pump(const Duration(milliseconds: 60));
    }
    fail('等不到${what ?? finder.toString()}');
  }

  /// 48dp 是 PRD 的触摸目标下限；Material 的 48 是逻辑像素，按 baseline 判。
  void expectHit(WidgetTester tester, Finder finder, String what) {
    expect(finder, findsWidgets, reason: '$what 找不到');
    final Size size = tester.getSize(finder.first);
    expect(
      size.height,
      greaterThanOrEqualTo(47.5),
      reason: '$what 高度 ${size.height} 不到 48dp',
    );
    expect(
      size.width,
      greaterThanOrEqualTo(47.5),
      reason: '$what 宽度 ${size.width} 不到 48dp',
    );
    // ignore: avoid_print
    print('B2_HIT_$what=${size.width.toStringAsFixed(1)}x${size.height.toStringAsFixed(1)}');
  }

  testWidgets('B2-A6 触摸目标：chip / 称一次 / 周月切换都 ≥48dp', (WidgetTester tester) async {
    await binding.convertFlutterSurfaceToImage();
    final AppDatabase db = await pumpFreshApp(tester);
    await seedCat(db);

    // ① 添加宠物表单：物种与性别 chip。
    await pumpPageWith(tester, db, const PetFormPage());
    await settle(tester, rounds: 6);
    expectHit(tester, find.widgetWithText(GestureDetector, '猫'), '物种 chip「猫」');
    expectHit(tester, find.widgetWithText(GestureDetector, '公'), '性别 chip「公」');
    await shot(tester, 'b2-01-pet-form-chips');

    // ② 体重条上的「称一次」按钮（直接量组件：页面在空库时不一定渲染它）。
    await pumpPageWith(
      tester,
      db,
      Scaffold(
        backgroundColor: T.canvas,
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: WeightBar(
            // 「称一次」只出现在「还没记录体重」这一支；ACCEPT 实测 35dp 的
            // 也正是这个按钮，所以要量就量 missing 分支。
            weightText: '',
            measuredAt: null,
            freshness: const FreshnessResult(
              state: WeightFreshness.missing,
              ageDays: null,
              thresholds: FreshnessThresholds(
                freshDays: 14,
                staleDays: 45,
                precisionUnitIsGram: false,
              ),
            ),
            onUpdate: () {},
          ),
        ),
      ),
    );
    await settle(tester, rounds: 6);
    final Finder claim = find.text('称一次');
    expect(claim, findsWidgets, reason: '体重条应有「称一次」');
    final Finder claimButton =
        find.ancestor(of: claim.first, matching: find.byType(TextButton)).first;
    final Size claimSize = tester.getSize(claimButton);
    expect(claimSize.height, greaterThanOrEqualTo(47.5),
        reason: '「称一次」高 ${claimSize.height} 不到 48dp（原来 35dp）');
    // ignore: avoid_print
    print('B2_HIT_称一次=${claimSize.width.toStringAsFixed(1)}x${claimSize.height.toStringAsFixed(1)}');
    await shot(tester, 'b2-02-weight-claim-button');

    // ③ 报告页周/月切换。
    await pumpPageWith(tester, db, const ReportPage(petId: 'pet-1'));
    await settle(tester, rounds: 10);
    expectHit(tester, find.byType(SegmentedButton<ReportKind>), '周/月切换');
    await shot(tester, 'b2-03-report-segmented');
  });

  testWidgets('B2-A6b 时间轴「清除筛选」在窄屏行首可见且可点', (WidgetTester tester) async {
    await binding.convertFlutterSurfaceToImage();
    final AppDatabase db = await pumpFreshApp(tester);
    await seedCat(db);
    // 时间轴在 0 条记录时显示的是空态，压根没有筛选行 —— 先插两条真实记录。
    final int nowMs = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.healthEvents).insert(
          HealthEventsCompanion.insert(
            id: 'b2-ev-1',
            petId: 'pet-1',
            type: 'visit',
            title: '年度体检',
            occurredAt: nowMs,
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
    await db.into(db.healthEvents).insert(
          HealthEventsCompanion.insert(
            id: 'b2-ev-2',
            petId: 'pet-1',
            type: 'illness',
            title: '软便一天',
            occurredAt: nowMs - 3600 * 1000,
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );

    await pumpPageWith(
      tester,
      db,
      const TimelinePage(petId: 'pet-1', petName: 'Mimi'),
    );
    await settle(tester, rounds: 8);

    // 先等筛选行建出来（riverpod 首帧是 loading，pill 还不存在）。
    await waitFor(tester, find.text('全部'), what: '时间轴筛选行的「全部」');
    await settle(tester, rounds: 4);

    // 选一个类型 → 出现「清除筛选」。
    await tester.tap(find.text('就诊').first, warnIfMissed: false);
    await settle(tester, rounds: 8);
    expect(find.byIcon(Icons.filter_alt_off), findsWidgets,
        reason: '筛了类型之后应出现「清除筛选」');

    // 关键：必须在屏幕内。设备宽 411.4 逻辑点，原来那个 pill 在横滑行尾部 x≈459。
    final Size screen = tester.view.physicalSize / tester.view.devicePixelRatio;
    final Offset center = tester.getCenter(find.byIcon(Icons.filter_alt_off).first);
    expect(center.dx, lessThan(screen.width),
        reason: '「清除筛选」中心 x=${center.dx} 超出屏宽 ${screen.width}');
    // ignore: avoid_print
    print('B2_CLEAR_PILL_CENTER_X=${center.dx.toStringAsFixed(1)} / SCREEN=${screen.width.toStringAsFixed(1)}');
    await shot(tester, 'b2-04-timeline-clear-pill');

    // 真的能点，且点完回到全部（用图标定位：文案 finder 在重建帧里可能短暂为空）。
    final Finder clearIcon = find.byIcon(Icons.filter_alt_off);
    expect(clearIcon, findsWidgets, reason: '清除 pill 上应有 filter_alt_off 图标');
    await tester.tap(clearIcon.first);
    await settle(tester, rounds: 8);
    expect(find.byIcon(Icons.filter_alt_off), findsNothing,
        reason: '点完应回到「全部」');
    await shot(tester, 'b2-05-timeline-after-clear');
  });

  testWidgets('B2-A2 Keystore 通道真通：备份包里有加密 CSV，能解回明文', (WidgetTester tester) async {
    final AppDatabase db = await pumpFreshApp(tester);
    await seedCat(db);
    await settle(tester, rounds: 4);

    final BackupCrypto crypto = BackupCrypto();
    final bool available = await tester.runAsync(crypto.isAvailable) ?? false;
    expect(available, isTrue,
        reason: '真机上 Keystore 通道应可用（petcare/backup_crypto）');

    final BackupService svc = BackupService(db);
    final File file = await tester.runAsync(() => svc.createBackup(kind: 'manual')) ??
        (throw StateError('备份没打出来'));
    final Uint8List bytes =
        await tester.runAsync(() async => file.readAsBytes()) ?? Uint8List(0);
    final Archive archive = ZipDecoder().decodeBytes(bytes);

    final List<ArchiveFile> csvEntries = archive.files
        .where((ArchiveFile f) => f.name.startsWith('csv/'))
        .toList();
    expect(csvEntries, isNotEmpty, reason: '真机打包应写入 csv/*.csv.enc');
    expect(csvEntries.every((ArchiveFile f) => f.name.endsWith('.csv.enc')), isTrue);

    // 密文里不能出现明文表头；解回来必须有。
    final ArchiveFile petsCsv =
        csvEntries.firstWhere((ArchiveFile f) => f.name == 'csv/pets.csv.enc');
    final String raw = latin1.decode(petsCsv.content, allowInvalid: true);
    expect(raw, isNot(contains('owner_id')), reason: 'csv 条目疑似明文');

    final Uint8List plain = await tester.runAsync(
          () => crypto.decrypt(Uint8List.fromList(petsCsv.content)),
        ) ??
        Uint8List(0);
    final String decoded = utf8.decode(plain);
    expect(decoded, contains('owner_id'));
    expect(decoded, contains('Mimi'));
    // ignore: avoid_print
    print('B2_A2_CSV_ENTRIES=${csvEntries.length}');
    // ignore: avoid_print
    print('B2_A2_MANIFEST=${archive.files.firstWhere((ArchiveFile f) => f.name == 'manifest.json').content.length}');
  });

  testWidgets('B2-A5 用药页不再出现「取整误差」字样', (WidgetTester tester) async {
    await binding.convertFlutterSurfaceToImage();
    final AppDatabase db = await pumpFreshApp(tester);
    await seedCat(db); // 有体重 → 剂量卡能出执行量
    await settle(tester, rounds: 6);
    await pumpPageWith(tester, db, const MedicationPage(petId: 'pet-1'));
    await settle(tester, rounds: 10);
    expect(find.textContaining('取整误差'), findsNothing,
        reason: 'A5 裁决后界面不得再显示折算误差');
    expect(find.textContaining('%'), findsNothing);
    await shot(tester, 'b2-06-medication-no-error');
  });
}
