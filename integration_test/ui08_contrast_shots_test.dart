import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:petcare/app.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/dosing/presentation/medication_page.dart';
import 'package:petcare/features/pets/presentation/pet_detail_page.dart';
import 'package:petcare/features/reports/presentation/report_page.dart';
import 'package:petcare/features/settings/presentation/settings_page.dart';
import 'package:petcare/providers.dart';

import '_helpers.dart';

/// UI-08 真机截图取证：ink2(#8A7E72, 3.96:1) / ink3(#BDB3A7, 2.06:1) 在白底上的实际观感。
///
/// 只出图，不做断言；色板一个字都不改（业主 2026-11-22 决定：先看图）。
///
/// 用法：
///   bash tool/f.sh drive \
///     --driver=test_driver/closeout_shots_driver.dart \
///     --target=integration_test/ui08_contrast_shots_test.dart \
///     -d R5CR92FRSFZ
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

  DateTime dayStart(DateTime d) => DateTime(d.year, d.month, d.day);

  Future<void> addLog(AppDatabase db, String metric, DateTime at, {double? num, String? name}) async {
    final int ms = at.millisecondsSinceEpoch;
    await db.into(db.dailyLogs).insert(
          DailyLogsCompanion.insert(
            id: '$metric-${at.microsecondsSinceEpoch}',
            petId: 'pet-1',
            metric: metric,
            occurredAt: ms,
            createdAt: ms,
            updatedAt: ms,
          ).copyWith(valueNum: Value<double?>(num), valueEnum: Value<String?>(name)),
        );
  }

  Future<void> addWeight(AppDatabase db, DateTime at, double grams) async {
    final int ms = at.millisecondsSinceEpoch;
    await db.into(db.weights).insert(
          WeightsCompanion.insert(
            id: 'w-${at.microsecondsSinceEpoch}',
            petId: 'pet-1',
            grams: grams,
            measuredAt: ms,
            createdAt: ms,
            updatedAt: ms,
          ),
        );
  }

  Future<void> addEvent(AppDatabase db, DateTime at, String type, String title) async {
    final int ms = at.millisecondsSinceEpoch;
    await db.into(db.healthEvents).insert(
          HealthEventsCompanion.insert(
            id: 'e-${at.microsecondsSinceEpoch}',
            petId: 'pet-1',
            type: type,
            title: title,
            occurredAt: ms,
            createdAt: ms,
            updatedAt: ms,
          ),
        );
  }

  Future<void> tapTab(WidgetTester tester, String label) async {
    await tapAndWait(tester, find.text(label).last);
  }

  testWidgets('UI08 真机截图：四个 Tab + 详情 / 用药 / 报告 / 设置', (WidgetTester tester) async {
    // Android 上 takeScreenshot 必须先把 Flutter 渲染从 SurfaceView 切到 ImageView，
    // 否则拿到的是黑图。只影响测试进程，不动产品代码。
    await binding.convertFlutterSurfaceToImage();

    final AppDatabase db = AppDatabase.memory();
    addTearDown(db.close);
    await seedCat(db, grams: 4850, weightDaysAgo: 2);

    final DateTime today = dayStart(DateTime.now());
    for (int i = 6; i >= 0; i--) {
      final DateTime d = today.subtract(Duration(days: i));
      await addLog(db, 'water', d.add(const Duration(hours: 8)), num: 60);
      await addLog(db, 'water', d.add(const Duration(hours: 19)), num: 40);
      await addLog(db, 'stool', d.add(const Duration(hours: 10)), name: 'normal');
      await addLog(db, 'appetite', d.add(const Duration(hours: 12)), name: 'good');
    }
    await addWeight(db, today.subtract(const Duration(days: 5)).add(const Duration(hours: 8)), 4700);
    await addEvent(db, today.subtract(const Duration(days: 2)).add(const Duration(hours: 11)), 'visit', '复查');

    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: const PetCareApp(),
      ),
    );
    await settle(tester, rounds: 16);

    // 01 今日：卡片副标题、时间、说明行都是 ink2，导航未选中是 ink3
    await waitFor(tester, find.text('今日'), what: '今日页');
    await shot(tester, '01-today');

    // 02 计划（提醒列表）
    await tapTab(tester, '计划');
    await settle(tester, rounds: 12);
    await shot(tester, '02-plan');

    // 03 用品
    await tapTab(tester, '用品');
    await settle(tester, rounds: 12);
    await shot(tester, '03-supplies');

    // 04 档案：宠物卡片上的体重状态 / 副标题是 ink2 + ink3
    await tapTab(tester, '档案');
    await waitFor(tester, find.text('Mimi'), what: '档案页宠物卡');
    await settle(tester, rounds: 12);
    await shot(tester, '04-pets');

    // 05 宠物详情：体重、生日、时间等 caption 层文字
    await pumpPageWith(tester, db, const PetDetailPage(petId: 'pet-1', petName: 'Mimi'));
    await waitFor(tester, find.text('Mimi'), what: '宠物详情页');
    await settle(tester, rounds: 16);
    await shot(tester, '05-pet-detail');

    // 06 用药：空状态说明与计划辅助文案（ink2/ink3）
    await pumpPageWith(tester, db, const MedicationPage(petId: 'pet-1'));
    await waitFor(tester, find.text('用药'), what: '用药页');
    await settle(tester, rounds: 16);
    await shot(tester, '06-medication');

    // 07 报告：指标行副标题 + 趋势对比（ink3）
    await pumpPageWith(tester, db, const ReportPage(petId: 'pet-1'));
    await waitFor(tester, find.text('用药依从率'), what: '报告指标行');
    await shot(tester, '07-report');

    // 08 设置：说明类文字
    await pumpPageWith(tester, db, const SettingsPage());
    await waitFor(tester, find.text('设置'), what: '设置页');
    await settle(tester, rounds: 16);
    await shot(tester, '08-settings');
  });
}
