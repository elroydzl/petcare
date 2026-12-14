import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/today/domain/today_cards.dart';
import 'package:petcare/features/today/presentation/today_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 今日页显示哪些指标由 `species_profiles.daily_metrics_json` 决定；
/// 没有这行时只显示「体重」卡，点不到排便。
Future<void> _seedProfile(AppDatabase db) async {
  await db.into(db.speciesProfiles).insertOnConflictUpdate(
        SpeciesProfilesCompanion.insert(
          code: 'cat',
          displayName: '猫',
          dailyMetricsJson: '["weight","stool"]',
        ),
      );
}

/// 排便次数（2026-11-25 业主口径）。
///
/// 一次排便记 1 次，一天可以记多回；卡片显示的是**次数合计**，不是「有几条
/// 记录」。历史数据（EC-2 之前）没有 valueNum，按 1 次算——不能因为老数据
/// 少个字段就把那天的次数算成 0。
void main() {
  DateTime at(int hour, int minute) => DateTime(2026, 11, 25, hour, minute);

  group('S 组：次数口径', () {
    test('S1 没有 valueNum 的老记录按 1 次算', () {
      final List<DayLogPoint> logs = <DayLogPoint>[
        DayLogPoint(metric: 'stool', occurredAt: at(8, 10)),
        DayLogPoint(metric: 'stool', occurredAt: at(15, 30)),
      ];
      expect(countSum(logs, 'stool'), 2);
    });

    test('S2 valueNum 记 2 次的那条算 2 次', () {
      final List<DayLogPoint> logs = <DayLogPoint>[
        DayLogPoint(metric: 'stool', occurredAt: at(8, 10)),
        DayLogPoint(metric: 'stool', occurredAt: at(12, 0), valueNum: 2),
        DayLogPoint(metric: 'stool', occurredAt: at(19, 40)),
      ];
      expect(countSum(logs, 'stool'), 4);
    });

    test('S3 别的指标不混进来', () {
      final List<DayLogPoint> logs = <DayLogPoint>[
        DayLogPoint(metric: 'stool', occurredAt: at(8, 10)),
        DayLogPoint(metric: 'urine', occurredAt: at(9, 0), valueNum: 3),
        DayLogPoint(metric: 'water', occurredAt: at(10, 0), valueNum: 120),
      ];
      expect(countSum(logs, 'stool'), 1);
      expect(countSum(logs, 'urine'), 3);
    });

    test('S4 valueNum 是 0 或负数时按 1 次算，不能把那次吞掉', () {
      final List<DayLogPoint> logs = <DayLogPoint>[
        DayLogPoint(metric: 'stool', occurredAt: at(8, 10), valueNum: 0),
        DayLogPoint(metric: 'stool', occurredAt: at(9, 10), valueNum: -1),
      ];
      expect(countSum(logs, 'stool'), 2);
    });
  });

  group('S 组：今日卡', () {
    List<TodayCard> cards(List<DayLogPoint> logs) => buildTodayCards(
          metricKeys: <String>['stool'],
          todayLogs: logs,
          latestWeightGrams: null,
          weightText: '',
          weightSpark: <double>[],
          isWeightUnitGram: false,
          now: at(20, 0),
        );

    test('S5 三条记录、其中一条记 2 次 → 合计 4 次', () {
      final List<TodayCard> built = cards(<DayLogPoint>[
        DayLogPoint(
          metric: 'stool',
          occurredAt: at(8, 10),
          valueEnum: 'normal',
        ),
        DayLogPoint(
          metric: 'stool',
          occurredAt: at(12, 0),
          valueNum: 2,
          valueEnum: 'soft',
        ),
        DayLogPoint(
          metric: 'stool',
          occurredAt: at(19, 40),
          valueEnum: 'normal',
        ),
      ]);
      final TodayCard stool =
          built.firstWhere((TodayCard c) => c.key == 'stool');
      expect(stool.value, '4');
      expect(stool.unit, '次');
      expect(stool.caption, '今日累计');
      expect(stool.isMissingData, isFalse);
    });

    test('S6 一次没记仍是空值，不显示 0', () {
      final TodayCard stool =
          cards(<DayLogPoint>[]).firstWhere((TodayCard c) => c.key == 'stool');
      expect(stool.value, '');
      expect(stool.unit, '');
      expect(stool.caption, '今天还没记');
    });
  });

  group('S 组：落库与界面', () {
    late AppDatabase db;

    setUp(() async {
      db = AppDatabase.memory();
    });

    tearDown(() async {
      await db.close();
    });

    Future<void> pumpToday(WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [dbProvider.overrideWithValue(db)],
          child: MaterialApp(
            theme: buildAppTheme(),
            home: const TodayPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('S7 用性状按钮记一次排便，落库 valueNum 为 1', (WidgetTester tester) async {
      final int now = DateTime.now().millisecondsSinceEpoch;
      await _seedProfile(db);
      await db.into(db.pets).insert(
            PetsCompanion.insert(
              id: 'pet-s7',
              name: '年糕',
              species: 'cat',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await _seedProfile(db);
      await pumpToday(tester);

      // 先点「排便」卡打开记录弹层，再点性状按钮「正常」= 记一次。
      await tester.tap(find.text('排便').first);
      await tester.pumpAndSettle();
        await tester.tap(find.text('正常').last);
      await tester.pumpAndSettle();

      final List<DailyLog> rows = await db.select(db.dailyLogs).get();
      final List<DailyLog> stool =
          rows.where((DailyLog r) => r.metric == 'stool').toList();
      expect(stool.length, 1, reason: '点一次只该落一条记录');
      expect(stool.single.valueNum, 1.0, reason: '一次排便记 1 次');
      expect(stool.single.valueEnum, 'normal');
    });

    testWidgets('S8 连点两次落两条记录，各记 1 次', (WidgetTester tester) async {
      final int now = DateTime.now().millisecondsSinceEpoch;
      await _seedProfile(db);
      await db.into(db.pets).insert(
            PetsCompanion.insert(
              id: 'pet-s8',
              name: '年糕',
              species: 'cat',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await _seedProfile(db);
      await pumpToday(tester);

      for (int i = 0; i < 2; i++) {
        await tester.tap(find.text('排便').first);
        await tester.pumpAndSettle();
          await tester.tap(find.text('正常').last);
        await tester.pumpAndSettle();
      }

      final List<DailyLog> rows = await db.select(db.dailyLogs).get();
      expect(
        rows.where((DailyLog r) => r.metric == 'stool').length,
        2,
        reason: '记两次就是两条记录，每条各算 1 次',
      );
      // 落库口径：两次点击 = 两条 stool 记录，各记 1 次。
      // 「卡片显示几次」由 S5 用 buildTodayCards 纯函数钉住（不经过列表刷新，
      // 更稳）；这里只保证点击真的把次数写进了库。
      for (final DailyLog r in rows.where((DailyLog r) => r.metric == 'stool')) {
        expect(r.valueNum, 1.0, reason: '每条 1 次，次数靠 value_num 累加');
        expect(r.valueEnum, 'normal');
      }
    });
  });
}
