import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/health/domain/care_schedule.dart';

/// 到期判定的边界用例。这些数字决定界面上标「已到期」还是「即将到期」，
/// 错一天就会让用户以为还没到时间。
void main() {
  final DateTime now = DateTime(2026, 11, 5, 14, 30);

  group('daysUntil 按日历天算', () {
    test('B1 今天 23:00 是 0 天，不是 0.35 天', () {
      expect(
        daysUntil(nextDueAt: DateTime(2026, 11, 5, 23, 0), now: now),
        0,
      );
    });

    test('B2 明天 09:00 是 1 天（只差 18.5 小时）', () {
      expect(
        daysUntil(nextDueAt: DateTime(2026, 11, 6, 9, 0), now: now),
        1,
      );
    });

    test('B3 昨天是 −1 天', () {
      expect(
        daysUntil(nextDueAt: DateTime(2026, 11, 4, 23, 0), now: now),
        -1,
      );
    });

    test('B4 没设下次时间返回 null', () {
      expect(daysUntil(nextDueAt: null, now: now), isNull);
    });
  });

  group('dueState 四态', () {
    test('B5 过了几天算 overdue', () {
      expect(
        dueState(nextDueAt: DateTime(2026, 10, 3), now: now),
        DueState.overdue,
      );
    });

    test('B6 就是今天算 dueSoon（还来得及做，不吓人）', () {
      expect(
        dueState(nextDueAt: DateTime(2026, 11, 5), now: now),
        DueState.dueSoon,
      );
    });

    test('B7 第 14 天仍算 dueSoon，第 15 天转 normal', () {
      expect(
        dueState(nextDueAt: DateTime(2026, 11, 19), now: now),
        DueState.dueSoon,
      );
      expect(
        dueState(nextDueAt: DateTime(2026, 11, 20), now: now),
        DueState.normal,
      );
    });

    test('B8 自定义提前天数生效', () {
      expect(
        dueState(nextDueAt: DateTime(2026, 11, 10), now: now, dueSoonDays: 3),
        DueState.normal,
      );
    });

    test('B9 没设下次时间是 none，不是 overdue', () {
      expect(dueState(nextDueAt: null, now: now), DueState.none);
    });
  });

  group('dueLabel 文案', () {
    test('B10 五种形态', () {
      expect(dueLabel(nextDueAt: null, now: now), '未设定');
      expect(dueLabel(nextDueAt: DateTime(2026, 10, 3), now: now), '已过 33 天');
      expect(dueLabel(nextDueAt: DateTime(2026, 11, 5), now: now), '就是今天');
      expect(dueLabel(nextDueAt: DateTime(2026, 11, 6), now: now), '明天');
      expect(dueLabel(nextDueAt: DateTime(2026, 11, 8), now: now), '还有 3 天');
    });

    test('B11 超过 60 天直接给日期，不给「还有 332 天」', () {
      expect(
        dueLabel(nextDueAt: DateTime(2027, 10, 3), now: now),
        '2027-10-03',
      );
    });
  });

  group('周期预填', () {
    test('B12 狂犬/猫三联给 365 天，未知疫苗不猜', () {
      expect(suggestedIntervalDays('狂犬疫苗'), 365);
      expect(suggestedIntervalDays('猫三联（FVRCP）'), 365);
      expect(suggestedIntervalDays('某种新疫苗'), isNull);
    });

    test('B13 外驱 30 天、内驱 90 天', () {
      expect(suggestedDewormIntervalDays('external'), 30);
      expect(suggestedDewormIntervalDays('internal'), 90);
      expect(suggestedDewormIntervalDays('unknown'), isNull);
    });
  });
}
