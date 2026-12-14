import 'package:drift/drift.dart' hide isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/timeline/presentation/timeline_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 筛选栏的接线测试：纯函数已在 test/timeline/timeline_filter_test.dart 里测过，
/// 这里只证明按钮确实接到了那套逻辑上（多选、搜索、空态清除、范围弹层）。
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.memory();
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.pets)
        .insert(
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
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> pumpTimeline(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const TimelinePage(petId: 'pet-1', petName: '乔治'),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> seedThree(WidgetTester tester, {int oldDaysAgo = 0}) async {
    final DateTime now = DateTime.now();
    final int nowMs = now.millisecondsSinceEpoch;
    await db
        .into(db.healthEvents)
        .insert(
          HealthEventsCompanion.insert(
            id: 'ev-1',
            petId: 'pet-1',
            type: 'visit',
            title: '咳嗽加重 · 复诊',
            occurredAt: nowMs,
            hospital: const Value('安安宠物医院'),
            detail: const Value('血常规白细胞偏高'),
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
    await db
        .into(db.weights)
        .insert(
          WeightsCompanion.insert(
            id: 'w-1',
            petId: 'pet-1',
            grams: 5100,
            measuredAt: nowMs - 3600 * 1000,
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
    await db
        .into(db.vaccines)
        .insert(
          VaccinesCompanion.insert(
            id: 'v-1',
            petId: 'pet-1',
            name: '猫三联',
            vaccinatedAt: nowMs - 7200 * 1000,
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
    if (oldDaysAgo > 0) {
      await db
          .into(db.healthEvents)
          .insert(
            HealthEventsCompanion.insert(
              id: 'ev-old',
              petId: 'pet-1',
              type: 'exam',
              title: '去年体检',
              occurredAt: nowMs - oldDaysAgo * 24 * 3600 * 1000,
              createdAt: nowMs,
              updatedAt: nowMs,
            ),
          );
    }
    await pumpTimeline(tester);
  }

  testWidgets('S1 类型单选：点第二个类型会切换过去，再点一次恢复全部', (WidgetTester tester) async {
    await seedThree(tester);
    expect(find.text('咳嗽加重 · 复诊'), findsOneWidget);

    await tester.tap(find.text('体重').first);
    await settle(tester);
    expect(find.text('5.10 kg'), findsOneWidget);
    expect(find.text('咳嗽加重 · 复诊'), findsNothing);

    await tester.tap(find.text('疫苗').first);
    await settle(tester);
    expect(find.text('5.10 kg'), findsNothing, reason: '单选模式下切到疫苗应替换体重');
    expect(find.text('猫三联'), findsOneWidget);
    expect(find.text('咳嗽加重 · 复诊'), findsNothing);

    // 再点一次取消疫苗，恢复全部
    await tester.tap(find.text('疫苗').first);
    await settle(tester);
    expect(find.text('猫三联'), findsOneWidget);
    expect(find.text('5.10 kg'), findsOneWidget);
    expect(find.text('咳嗽加重 · 复诊'), findsOneWidget);
  });

  testWidgets('S2 关键词搜索命中标题与详情，清空后恢复', (WidgetTester tester) async {
    await seedThree(tester);

    await tester.enterText(find.byType(TextField), '复诊');
    await settle(tester);
    expect(find.text('咳嗽加重 · 复诊'), findsOneWidget);
    expect(find.text('5.10 kg'), findsNothing);
    expect(find.text('猫三联'), findsNothing);

    await tester.enterText(find.byType(TextField), '白细胞');
    await settle(tester);
    expect(find.text('咳嗽加重 · 复诊'), findsOneWidget, reason: '详情命中也要能搜到');

    await tester.enterText(find.byType(TextField), '');
    await settle(tester);
    expect(find.text('5.10 kg'), findsOneWidget);
    expect(find.text('猫三联'), findsOneWidget);
  });

  testWidgets('S3 筛空时给可清除的空态，而不是空白', (WidgetTester tester) async {
    await seedThree(tester);

    await tester.enterText(find.byType(TextField), '不存在的关键词');
    await settle(tester);
    expect(find.text('没有符合条件的记录'), findsOneWidget);
    expect(find.text('换个关键词，或者放宽时间范围。'), findsOneWidget);

    await tester.tap(find.text('清除筛选').last);
    await settle(tester);
    expect(find.text('咳嗽加重 · 复诊'), findsOneWidget);
    expect(find.text('没有符合条件的记录'), findsNothing);
  });

  testWidgets('S4 时间范围从底部弹层选近 30 天，旧记录消失', (
    WidgetTester tester,
  ) async {
    await seedThree(tester, oldDaysAgo: 120);
    expect(find.text('去年体检'), findsOneWidget);

    await tester.tap(find.text('全部时间'));
    await settle(tester);
    expect(find.text('近 30 天'), findsOneWidget);

    await tester.tap(find.text('近 30 天'));
    await settle(tester);
    expect(find.text('去年体检'), findsNothing);
    expect(find.text('咳嗽加重 · 复诊'), findsOneWidget);
  });
}
