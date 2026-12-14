import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/reminders/domain/day_times.dart';

/// FUT-004 一天多个提醒时刻：纯计算层的护栏。
///
/// 这一层不碰数据库、不碰界面，所以可以逐条钉死「锚点 / 只在当天内 /
/// 精度 / 归一化」这些容易被顺手改坏的口径。
void main() {
  group('解析与归一化', () {
    test('空值 / 空串 / 坏 JSON 都当「没有多时刻」，不抛', () {
      expect(parseDayTimes(null), isEmpty);
      expect(parseDayTimes(''), isEmpty);
      expect(parseDayTimes('   '), isEmpty);
      expect(parseDayTimes('not json'), isEmpty);
      expect(parseDayTimes('{"a":1}'), isEmpty);
      expect(parseDayTimes('[]'), isEmpty);
    });

    test('解析时去重、升序、丢掉越界值', () {
      expect(parseDayTimes('[960,480,960,1440,-5]'), <int>[480, 960]);
      expect(parseDayTimes('[480.4, 960.6]'), <int>[480, 961]);
    });

    test('编码：空集合写 null（与老库 NULL 语义一致），非空才是 JSON', () {
      expect(encodeDayTimes(const <int>[]), isNull);
      expect(encodeDayTimes(<int>[960, 480, 480]), '[480,960]');
      // 往返。
      expect(parseDayTimes(encodeDayTimes(<int>[0, 720, 1439])),
          <int>[0, 720, 1439]);
    });

    test('格式化成 HH:mm，跨零点不出 24:xx', () {
      expect(formatMinuteOfDay(0), '00:00');
      expect(formatMinuteOfDay(480), '08:00');
      expect(formatMinuteOfDay(965), '16:05');
      expect(formatMinuteOfDay(1439), '23:59');
      expect(minuteOfDay(DateTime(2026, 12, 2, 16, 5)), 965);
    });
  });

  group('间隔展开（锚定第一个时刻、只在当天内）', () {
    test('08:00 起每 8 小时 → 08:00、16:00，24:00 不生成', () {
      expect(
        expandInterval(anchorMinute: 480, intervalTenths: 80),
        <int>[480, 960],
      );
    });

    test('08:00 起每 12 小时 → 只有 08:00、20:00（上限 12h 仍可展开两点）', () {
      expect(
        expandInterval(anchorMinute: 480, intervalTenths: 120),
        <int>[480, 1200],
      );
    });

    test('0.5 小时步进：08:00 起每 0.5h，贴到 23:30 封顶', () {
      final List<int> out = expandInterval(anchorMinute: 480, intervalTenths: 5);
      expect(out.first, 480);
      expect(out.length, 32); // 08:00 … 23:30
      expect(out.last, 1410);
      expect(out[1], 510); // 08:30
      // 严格等差，没有重复点。
      for (int i = 1; i < out.length; i++) {
        expect(out[i] - out[i - 1], 30);
      }
    });

    test('0.9 小时这种非 0.5 倍数也精确：08:00 起每 0.9h → 08:00/08:54/09:48', () {
      final List<int> out = expandInterval(anchorMinute: 480, intervalTenths: 9);
      expect(out.take(3).toList(), <int>[480, 534, 588]);
      // 整数运算，不存在浮点漂移：每个点都是 54 分钟的整数倍。
      for (final int m in out) {
        expect((m - 480) % 54, 0);
      }
    });

    test('锚点不在整点也照样锚住：16:05 起每 6h → 16:05、22:05', () {
      expect(
        expandInterval(anchorMinute: 965, intervalTenths: 60),
        <int>[965, 1325],
      );
    });

    test('越界的间隔不展开（0 / 0.4 / 12.1 小时）', () {
      expect(expandInterval(anchorMinute: 480, intervalTenths: 0), isEmpty);
      expect(expandInterval(anchorMinute: 480, intervalTenths: 4), isEmpty);
      expect(expandInterval(anchorMinute: 480, intervalTenths: 121), isEmpty);
    });
  });

  group('间隔的手输解析（≤12h、可到 0.1h）', () {
    test('合法值：0.5 / 0.9 / 8 / 12', () {
      expect(parseIntervalTenths('0.5'), 5);
      expect(parseIntervalTenths('0.9'), 9);
      expect(parseIntervalTenths('8'), 80);
      expect(parseIntervalTenths(' 12 '), 120);
    });

    test('非法值返回 null，不替用户四舍五入', () {
      expect(parseIntervalTenths(''), isNull);
      expect(parseIntervalTenths('abc'), isNull);
      expect(parseIntervalTenths('0.4'), isNull);
      expect(parseIntervalTenths('12.1'), isNull);
      expect(parseIntervalTenths('0'), isNull);
      // 0.94 会被 round 成 0.9，与输入不一致 —— 宁可拒，不静默改数。
      expect(parseIntervalTenths('0.94'), isNull);
      expect(parseIntervalTenths('8.55'), isNull);
    });

    test('人话说明：整点不带小数', () {
      expect(describeInterval(80), '8 小时');
      expect(describeInterval(5), '0.5 小时');
      expect(describeInterval(9), '0.9 小时');
      expect(describeInterval(120), '12 小时');
    });
  });

  group('取下一个时刻', () {
    test('同一天里找下一格', () {
      expect(nextMinuteAfter(<int>[480, 960], 500), 960);
      expect(nextMinuteAfter(<int>[480, 960], 960), isNull);
      expect(nextMinuteAfter(<int>[480, 960], 100), 480);
    });
  });

  group('按窗口展开（多时刻 × 重复规则）', () {
    final DateTime first = DateTime(2026, 12, 2, 8);
    final DateTime from = DateTime(2026, 12, 2);
    final DateTime until = DateTime(2026, 12, 5);

    test('daily + 两格：每天各两个点', () {
      final List<DateTime> out = expandDayTimesWithinWindow(
        rule: 'daily',
        first: first,
        timesOfDay: <int>[480, 960],
        from: from,
        until: until,
      );
      expect(out.length, 6); // 12/2、12/3、12/4 各 2
      expect(out.first, DateTime(2026, 12, 2, 8));
      expect(out[1], DateTime(2026, 12, 2, 16));
      expect(out.last, DateTime(2026, 12, 4, 16));
    });

    test('once + 两格：只有首日两个点', () {
      final List<DateTime> out = expandDayTimesWithinWindow(
        rule: 'once',
        first: first,
        timesOfDay: <int>[480, 960],
        from: from,
        until: until,
      );
      expect(out, <DateTime>[
        DateTime(2026, 12, 2, 8),
        DateTime(2026, 12, 2, 16),
      ]);
    });

    test('窗口从当天中间开始：已经过去的那个点不生成', () {
      final List<DateTime> out = expandDayTimesWithinWindow(
        rule: 'daily',
        first: first,
        timesOfDay: <int>[480, 960],
        from: DateTime(2026, 12, 2, 12),
        until: DateTime(2026, 12, 3),
      );
      expect(out, <DateTime>[DateTime(2026, 12, 2, 16)]);
    });

    test('空时刻集合 = 不展开（老单点路径的地盘）', () {
      expect(
        expandDayTimesWithinWindow(
          rule: 'daily',
          first: first,
          timesOfDay: const <int>[],
          from: from,
          until: until,
        ),
        isEmpty,
      );
    });
  });

  group('nextOccurrenceAfter（完成 / 跳过之后推的下一次）', () {
    test('没配多时刻时与老路径完全一致', () {
      final DateTime due = DateTime(2026, 12, 2, 9);
      expect(
        nextOccurrenceAfter(
          rule: 'daily',
          first: due,
          timesOfDay: const <int>[],
          after: DateTime(2026, 12, 2, 10),
        ),
        DateTime(2026, 12, 3, 9),
      );
    });

    test('配了多时刻：08:00 做完 → 当天 16:00（不是明天 08:00）', () {
      expect(
        nextOccurrenceAfter(
          rule: 'daily',
          first: DateTime(2026, 12, 2, 8),
          timesOfDay: <int>[480, 960],
          after: DateTime(2026, 12, 2, 8, 30),
        ),
        DateTime(2026, 12, 2, 16),
      );
    });

    test('当天的格子都过完 → 落到次日第一格', () {
      expect(
        nextOccurrenceAfter(
          rule: 'daily',
          first: DateTime(2026, 12, 2, 8),
          timesOfDay: <int>[480, 960],
          after: DateTime(2026, 12, 2, 17),
        ),
        DateTime(2026, 12, 3, 8),
      );
    });

    test('once 打完最后一个格子 → null（这条计划结束）', () {
      expect(
        nextOccurrenceAfter(
          rule: 'once',
          first: DateTime(2026, 12, 2, 8),
          timesOfDay: <int>[480, 960],
          after: DateTime(2026, 12, 2, 16),
        ),
        isNull,
      );
    });
  });
}
