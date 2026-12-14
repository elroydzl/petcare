import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/notifications/domain/daily_cap.dart';
import 'package:petcare/features/notifications/domain/notification_plan.dart';

/// 单宠物单日上限 + 忽略连击降级判定，全是纯函数。
void main() {
  NotificationPlan plan({
    required String id,
    required String petId,
    required DateTime at,
    NotificationPayloadType type = NotificationPayloadType.plan,
    String payloadId = 'p1',
  }) {
    return NotificationPlan(
      id: id,
      title: 't',
      body: 'b',
      scheduledAt: at,
      payloadType: type,
      payloadId: payloadId,
      petId: petId,
    );
  }

  /// 生成同一宠物同一天的 n 条，从 8 点起每小时一条。
  /// id 里带日期，避免不同天算出同一个通知 id 被去重。
  List<NotificationPlan> sameDay(String petId, int n, {DateTime? on}) {
    final DateTime base = on ?? DateTime(2026, 3, 1, 8);
    return <NotificationPlan>[
      for (int i = 0; i < n; i++)
        plan(
          id: '$petId-${base.month}-${base.day}-$i',
          petId: petId,
          at: DateTime(base.year, base.month, base.day, 8 + i),
        ),
    ];
  }

  group('常量', () {
    test('单日上限是 3，忽略阈值也是 3', () {
      expect(dailyNotificationCap, 3);
      expect(ignoreStreakThreshold, 3);
    });
  });

  group('applyDailyCap 基础', () {
    test('3 条以内全保留，不丢弃', () {
      final DailyCapResult result = applyDailyCap(plans: sameDay('pet-a', 3));
      expect(result.kept.length, 3);
      expect(result.droppedCount, 0);
    });

    test('第 4 条被丢弃，且丢弃的是最晚那条', () {
      final DailyCapResult result = applyDailyCap(plans: sameDay('pet-a', 4));
      expect(result.kept.length, 3);
      expect(result.droppedCount, 1);
      expect(result.dropped.single.id, 'pet-a-3-1-3');
      expect(
        result.kept.map((NotificationPlan p) => p.id),
        <String>['pet-a-3-1-0', 'pet-a-3-1-1', 'pet-a-3-1-2'],
      );
    });

    test('10 条只保留最早 3 条', () {
      final DailyCapResult result = applyDailyCap(plans: sameDay('pet-a', 10));
      expect(result.kept.length, 3);
      expect(result.dropped.length, 7);
    });

    test('空输入不炸', () {
      final DailyCapResult result =
          applyDailyCap(plans: const <NotificationPlan>[]);
      expect(result.kept, isEmpty);
      expect(result.dropped, isEmpty);
      expect(result.state.counts, isEmpty);
    });
  });

  group('计数以「单宠物单日」为准', () {
    test('不同宠物各自 3 条，互不挤占', () {
      final List<NotificationPlan> plans = <NotificationPlan>[
        ...sameDay('pet-a', 4),
        ...sameDay('pet-b', 4),
      ];
      final DailyCapResult result = applyDailyCap(plans: plans);
      expect(
        result.kept.where((NotificationPlan p) => p.petId == 'pet-a').length,
        3,
      );
      expect(
        result.kept.where((NotificationPlan p) => p.petId == 'pet-b').length,
        3,
      );
      expect(result.droppedCount, 2);
    });

    test('同一宠物换一天重新计数', () {
      final List<NotificationPlan> plans = <NotificationPlan>[
        ...sameDay('pet-a', 3, on: DateTime(2026, 3, 1, 8)),
        ...sameDay('pet-a', 3, on: DateTime(2026, 3, 2, 8)),
      ];
      final DailyCapResult result = applyDailyCap(plans: plans);
      expect(result.kept.length, 6);
      expect(result.droppedCount, 0);
    });

    test('petId 为空的归到同一组，仍守 3 条上限', () {
      final List<NotificationPlan> plans = <NotificationPlan>[
        for (int i = 0; i < 5; i++)
          plan(
            id: 'no-pet-$i',
            petId: '',
            at: DateTime(2026, 3, 1, 9 + i),
          ),
      ];
      final DailyCapResult result = applyDailyCap(plans: plans);
      expect(result.kept.length, 3);
      expect(result.droppedCount, 2);
    });

    test('同宠物跨天数据里，只有超限那天被砍', () {
      final List<NotificationPlan> plans = <NotificationPlan>[
        ...sameDay('pet-a', 5, on: DateTime(2026, 3, 1, 8)),
        ...sameDay('pet-a', 2, on: DateTime(2026, 3, 2, 8)),
      ];
      final DailyCapResult result = applyDailyCap(plans: plans);
      final Iterable<NotificationPlan> day1 = result.kept
          .where((NotificationPlan p) => p.scheduledAt.day == 1);
      final Iterable<NotificationPlan> day2 = result.kept
          .where((NotificationPlan p) => p.scheduledAt.day == 2);
      expect(day1.length, 3);
      expect(day2.length, 2);
      expect(result.droppedCount, 2);
    });
  });

  group('跨启动计数（seed）', () {
    test('seed 已有 2 条，本次只放行 1 条', () {
      const DailyCapState seed = DailyCapState(<String, int>{
        'pet-a|2026-03-01': 2,
      });
      final DailyCapResult result =
          applyDailyCap(plans: sameDay('pet-a', 3), seed: seed);
      expect(result.kept.length, 1);
      expect(result.droppedCount, 2);
    });

    test('seed 已满 3 条，本次全丢', () {
      const DailyCapState seed = DailyCapState(<String, int>{
        'pet-a|2026-03-01': 3,
      });
      final DailyCapResult result =
          applyDailyCap(plans: sameDay('pet-a', 2), seed: seed);
      expect(result.kept, isEmpty);
      expect(result.droppedCount, 2);
    });

    test('seed 是别的日子，不影响今天', () {
      const DailyCapState seed = DailyCapState(<String, int>{
        'pet-a|2026-02-28': 3,
      });
      final DailyCapResult result =
          applyDailyCap(plans: sameDay('pet-a', 3), seed: seed);
      expect(result.kept.length, 3);
    });

    test('seed 里的其他宠物不影响本宠物', () {
      const DailyCapState seed = DailyCapState(<String, int>{
        'pet-b|2026-03-01': 3,
      });
      final DailyCapResult result =
          applyDailyCap(plans: sameDay('pet-a', 3), seed: seed);
      expect(result.kept.length, 3);
    });
  });

  group('幂等去重', () {
    test('同 id 重复出现只算一次，不重复吃配额', () {
      final NotificationPlan one = plan(
        id: 'dup',
        petId: 'pet-a',
        at: DateTime(2026, 3, 1, 8),
      );
      final DailyCapResult result =
          applyDailyCap(plans: <NotificationPlan>[one, one, one]);
      expect(result.kept.length, 1);
      expect(result.droppedCount, 0);
      expect(
        result.state.countFor(petId: 'pet-a', day: DateTime(2026, 3, 1)),
        1,
      );
    });
  });

  group('DailyCapState 自身', () {
    test('consume 到上限后不再递增', () {
      DailyCapState state = const DailyCapState();
      final DateTime at = DateTime(2026, 3, 1, 9);
      for (int i = 0; i < 6; i++) {
        state = state.consume(petId: 'pet-a', day: at);
      }
      expect(state.countFor(petId: 'pet-a', day: at), dailyNotificationCap);
      expect(state.canDeliver(petId: 'pet-a', day: at), isFalse);
    });

    test('prunedTo 只留当天键', () {
      const DailyCapState state = DailyCapState(<String, int>{
        'pet-a|2026-03-01': 2,
        'pet-a|2026-02-28': 3,
        'pet-b|2026-02-27': 1,
      });
      final DailyCapState pruned = state.prunedTo(DateTime(2026, 3, 1));
      expect(pruned.counts.keys, <String>['pet-a|2026-03-01']);
    });
  });

  group('dailyCapKey', () {
    test('格式是 petId|yyyy-MM-dd，月日补零', () {
      expect(
        dailyCapKey(petId: 'abc', day: DateTime(2026, 1, 5)),
        'abc|2026-01-05',
      );
    });

    test('空 petId 归到 - 组', () {
      expect(dailyCapKey(petId: null, day: DateTime(2026, 3, 1)), '-|2026-03-01');
      expect(dailyCapKey(petId: '', day: DateTime(2026, 3, 1)), '-|2026-03-01');
    });
  });

  group('忽略连击降级', () {
    test('连击 < 3 不降级', () {
      expect(shouldDegradeToInApp(0), isFalse);
      expect(shouldDegradeToInApp(1), isFalse);
      expect(shouldDegradeToInApp(2), isFalse);
    });

    test('连击 >= 3 降级为应用内', () {
      expect(shouldDegradeToInApp(3), isTrue);
      expect(shouldDegradeToInApp(4), isTrue);
    });

    test('nextIgnoreStreak 每次 +1', () {
      expect(nextIgnoreStreak(0), 1);
      expect(nextIgnoreStreak(2), 3);
    });
  });
}
