import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:petcare/app.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/pets/presentation/pet_detail_page.dart';
import 'package:petcare/features/timeline/presentation/timeline_page.dart';
import 'package:petcare/providers.dart';

import '_helpers.dart';

/// 批次 1 真机取证：
///   ① A3 —— 健康摘要「日均」按 7 个自然日算 + 当日次数（档案页周卡片）
///   ② A1 —— 时间轴筛选：类型多选、关键词搜索、空态、时间范围
///
/// 只出图 + 关键断言，不改产品代码。
///
/// 用法：
///   bash tool/f.sh drive \
///     --driver=test_driver/batch1_shots_driver.dart \
///     --target=integration_test/batch1_timeline_shots_test.dart \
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

  Future<void> addWater(AppDatabase db, DateTime at, double ml) async {
    final int ms = at.millisecondsSinceEpoch;
    await db.into(db.dailyLogs).insert(
          DailyLogsCompanion.insert(
            id: 'water-${at.microsecondsSinceEpoch}',
            petId: 'pet-1',
            metric: 'water',
            occurredAt: ms,
            createdAt: ms,
            updatedAt: ms,
          ).copyWith(valueNum: Value<double?>(ml)),
        );
  }

  Future<void> addEvent(
    AppDatabase db,
    DateTime at,
    String type,
    String title, {
    String? hospital,
    String? detail,
  }) async {
    final int ms = at.millisecondsSinceEpoch;
    await db.into(db.healthEvents).insert(
          HealthEventsCompanion.insert(
            id: 'e-${at.microsecondsSinceEpoch}',
            petId: 'pet-1',
            type: type,
            title: title,
            occurredAt: ms,
            hospital: Value<String?>(hospital),
            detail: Value<String?>(detail),
            createdAt: ms,
            updatedAt: ms,
          ),
        );
  }

  testWidgets('批次1 真机取证：周卡片日均 / 时间轴筛选', (WidgetTester tester) async {
    await binding.convertFlutterSurfaceToImage();

    final AppDatabase db = AppDatabase.memory();
    addTearDown(db.close);
    await seedCat(db, grams: 5100, weightDaysAgo: 1);

    final DateTime today = dayStart(DateTime.now());
    // 只有今天有饮水记录（每天两条共 240）→ 日均按 7 个自然日算：240 / 7 ≈ 34。
    // 再放一条 8 天前的记录，用来证明窗口外的数据不参与计算。
    await addWater(db, today.add(const Duration(hours: 9)), 120);
    await addWater(db, today.add(const Duration(hours: 12)), 120);
    await addWater(db, today.subtract(const Duration(days: 8)), 500);

    await addEvent(
      db,
      today.add(const Duration(hours: 10)),
      'visit',
      '咳嗽加重 · 复诊',
      hospital: '安安宠物医院',
      detail: '血常规白细胞偏高，先观察三天',
    );
    await addEvent(
      db,
      today.subtract(const Duration(days: 120)).add(const Duration(hours: 11)),
      'exam',
      '去年体检',
    );
    await db.into(db.vaccines).insert(
          VaccinesCompanion.insert(
            id: 'v-1',
            petId: 'pet-1',
            name: '猫三联',
            vaccinatedAt: today.subtract(const Duration(days: 3)).millisecondsSinceEpoch,
            createdAt: today.millisecondsSinceEpoch,
            updatedAt: today.millisecondsSinceEpoch,
          ),
        );

    // ── A3：档案页周卡片 ──────────────────────────────────────────────
    await pumpPageWith(tester, db, const PetDetailPage(petId: 'pet-1'));
    await waitFor(tester, find.text('Mimi'), what: '档案页');
    expect(find.text('今天记了 2 次'), findsOneWidget, reason: '当日次数要单独显示');
    expect(find.text('日均 34 mL'), findsOneWidget, reason: '240 / 7 个自然日 ≈ 34');
    await shot(tester, '01-pet-detail-daily-avg');

    // ── A1：时间轴筛选 ───────────────────────────────────────────────
    await pumpPageWith(
      tester,
      db,
      const TimelinePage(petId: 'pet-1', petName: 'Mimi'),
    );
    await waitFor(tester, find.text('咳嗽加重 · 复诊'), what: '时间轴记录');
    await shot(tester, '02-timeline-all');

    // 类型多选：先体重，再加疫苗，两条都在
    await tapAndWait(tester, find.text('体重').first);
    expect(find.text('5.1 kg'), findsOneWidget);
    expect(find.text('咳嗽加重 · 复诊'), findsNothing);
    await shot(tester, '03-timeline-kind-weight');

    await tapAndWait(tester, find.text('疫苗').first);
    expect(find.text('5.1 kg'), findsOneWidget, reason: '先选的类型不能被顶掉');
    expect(find.text('猫三联'), findsOneWidget);
    await shot(tester, '04-timeline-kind-multi');

    // 取消两个已选类型，回到全部（pill 在横滑行里，靠左的点得到）
    await tapAndWait(tester, find.text('体重').first);
    await tapAndWait(tester, find.text('疫苗').first);
    await waitFor(tester, find.text('咳嗽加重 · 复诊'), what: '取消类型后恢复');

    // 关键词搜索：详情里的词也要能搜到
    await tester.enterText(
      find.byKey(const Key('timeline-filter-search')),
      '白细胞',
    );
    await settle(tester, rounds: 6);
    expect(find.text('咳嗽加重 · 复诊'), findsOneWidget);
    expect(find.text('5.1 kg'), findsNothing);
    await shot(tester, '05-timeline-search-detail');

    // 空态
    await tester.enterText(
      find.byKey(const Key('timeline-filter-search')),
      '不存在的关键词',
    );
    await settle(tester, rounds: 6);
    expect(find.text('没有符合条件的记录'), findsOneWidget);
    await shot(tester, '06-timeline-nomatch');

    await tapAndWait(
      tester,
      find.widgetWithText(TextButton, '清除筛选'),
    );
    await waitFor(tester, find.text('咳嗽加重 · 复诊'), what: '清除筛选后恢复列表');

    // 时间范围：先看「近 365 天」能包容 120 天前那条，再用「近 30 天」把它挡掉
    await tapAndWait(tester, find.text('全部时间'));
    await waitFor(tester, find.text('近 365 天'), what: '范围弹层');
    await shot(tester, '07-timeline-range-sheet');

    await tapAndWait(tester, find.text('近 365 天'));
    await settle(tester, rounds: 8);
    await tester.scrollUntilVisible(
      find.text('去年体检'),
      220,
      scrollable: find.byType(Scrollable).last,
    );
    await shot(tester, '08-timeline-range-365d-has-old');

    await tapAndWait(tester, find.text('近 365 天'));
    await waitFor(tester, find.text('近 30 天'), what: '范围弹层二次');
    await tapAndWait(tester, find.text('近 30 天'));
    await settle(tester, rounds: 8);
    expect(
      find.text('去年体检'),
      findsNothing,
      reason: '120 天前的记录应在近 30 天之外',
    );
    expect(find.text('咳嗽加重 · 复诊'), findsOneWidget);
    await shot(tester, '09-timeline-range-30d-excludes-old');
  });

  testWidgets('批次1 真机取证：主 App 内的今日页与档案页入口', (WidgetTester tester) async {
    await binding.convertFlutterSurfaceToImage();

    final AppDatabase db = AppDatabase.memory();
    addTearDown(db.close);
    await seedCat(db, grams: 5100, weightDaysAgo: 1);

    final DateTime today = dayStart(DateTime.now());
    await addWater(db, today.add(const Duration(hours: 9)), 120);
    await addWater(db, today.add(const Duration(hours: 20)), 120);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: const PetCareApp(),
      ),
    );
    await settle(tester, rounds: 16);
    await waitFor(tester, find.text('今日'), what: '今日页');
    await shot(tester, '10-app-today');

    await tapAndWait(tester, find.text('档案').last);
    await waitFor(tester, find.text('Mimi'), what: '档案列表');
    await tapAndWait(tester, find.text('Mimi'));
    await settle(tester, rounds: 8);
    await shot(tester, '11-app-pet-detail');
  });
}
