import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/reminders/domain/repeat_rule.dart';

DateTime d(int y, int m, int day, [int h = 9]) => DateTime(y, m, day, h);

void main() {
  group('P 重复规则换算', () {
    test('P1 daily 推到次日同一时刻', () {
      expect(nextDueAfter(rule: 'daily', dueAt: d(2026, 1, 31)), d(2026, 2, 1));
    });

    test('P2 weekly 从周三推到周五（含跳跃，不是加 2 天这么简单）', () {
      // 2026-11-04 是周三
      expect(d(2026, 11, 4).weekday, 3);
      expect(nextDueAfter(rule: 'weekly:1,3,5', dueAt: d(2026, 11, 4)), d(2026, 11, 6));
    });

    test('P3 weekly 从周五跨到下周一', () {
      expect(d(2026, 11, 6).weekday, 5);
      expect(nextDueAfter(rule: 'weekly:1,3,5', dueAt: d(2026, 11, 6)), d(2026, 11, 9));
    });

    test('P4 every:30d 与 every:2w', () {
      expect(nextDueAfter(rule: 'every:30d', dueAt: d(2026, 1, 1)), d(2026, 1, 31));
      expect(nextDueAfter(rule: 'every:2w', dueAt: d(2026, 1, 1)), d(2026, 1, 15));
    });

    test('P5 once / null 不重复，返回 null', () {
      expect(nextDueAfter(rule: 'once', dueAt: d(2026, 1, 1)), isNull);
      expect(nextDueAfter(rule: null, dueAt: d(2026, 1, 1)), isNull);
      expect(nextDueAfter(rule: '   ', dueAt: d(2026, 1, 1)), isNull);
    });

    test('P6 非法规则一律返回 null，不做"看起来差不多"的猜测', () {
      expect(nextDueAfter(rule: 'weekly:9', dueAt: d(2026, 1, 1)), isNull);
      expect(nextDueAfter(rule: 'every:0d', dueAt: d(2026, 1, 1)), isNull);
      expect(nextDueAfter(rule: 'every:3x', dueAt: d(2026, 1, 1)), isNull);
      expect(nextDueAfter(rule: '每周三次', dueAt: d(2026, 1, 1)), isNull);
    });

    test('P7 isValidRepeatRule 与 describeRepeatRule', () {
      expect(isValidRepeatRule(null), isTrue);
      expect(isValidRepeatRule('once'), isTrue);
      expect(isValidRepeatRule('weekly:1,3,5'), isTrue);
      expect(isValidRepeatRule('weekly:0'), isFalse);
      expect(isValidRepeatRule('every:30d'), isTrue);
      expect(isValidRepeatRule('every:30'), isFalse);

      expect(describeRepeatRule(null), '一次性');
      expect(describeRepeatRule('daily'), '每天');
      expect(describeRepeatRule('weekly:1,3,5'), '每周一、三、五');
      expect(describeRepeatRule('every:30d'), '每 30 天');
      expect(describeRepeatRule('every:1m'), '每 1 个月（按 30 天算）');
      // 解析不了就原样回显，不编
      expect(describeRepeatRule('每月第一个周一'), '每月第一个周一');
    });

    test('P8 expandRule 遇到不重复立即停止', () {
      final List<DateTime> daily = expandRule(rule: 'daily', first: d(2026, 12, 30), count: 4);
      expect(daily.length, 4);
      expect(daily.last, d(2027, 1, 2));

      final List<DateTime> once = expandRule(rule: 'once', first: d(2026, 12, 30), count: 4);
      expect(once.length, 1);
    });
  });

  group('Q 日期标签', () {
    final DateTime now = d(2026, 11, 5, 14);

    test('Q1 daysFromToday 以日历天为准，不看时刻', () {
      expect(daysFromToday(d(2026, 11, 5, 23), now), 0);
      expect(daysFromToday(d(2026, 11, 5, 0), now), 0);
      expect(daysFromToday(d(2026, 11, 6, 1), now), 1);
      expect(daysFromToday(d(2026, 11, 3), now), -2);
    });

    test('Q2 dueLabel 四种形态', () {
      expect(dueLabel(d(2026, 11, 5, 8), now), '今天');
      expect(dueLabel(d(2026, 11, 6), now), '明天');
      expect(dueLabel(d(2026, 11, 3), now), '逾期 2 天');
      expect(dueLabel(d(2026, 11, 9), now), '4 天后');
      expect(dueLabel(d(2026, 12, 20), now), '12 月 20 日');
    });
  });
}
