import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/dosing/domain/dose_schedule.dart';

/// 卡 03FFB2FC 第 2 步：用药排程展开的纯函数用例。
///
/// 这层是 DoseScheduler 的唯一算术来源，它错了后面全部错，所以这里的断言
/// 尽量钉死「点的个数」和「每个点的绝对时刻」，不只测「非空」。
///
/// 为什么不复用 `repeat_rule.dart` 的 `expandRule`：它的 `count` 语义是
/// 「展开几个点」，而这里要的是「展开到某个时间边界」。详见
/// `lib/features/dosing/domain/dose_schedule.dart` 文件头第 2 条。
void main() {
  // 全部用例以周一 2026-03-02 00:00 为起点：周一是 weekday 1，
  // 星期几断言不会因为「碰巧从周二开始」而蒙对。
  final DateTime mon = DateTime(2026, 3, 2);

  group('expandDailyAnchors · daily', () {
    test('每天 3 次 × 14 天 = 42 个点，同日三点的偏移是 0/1/2 毫秒', () {
      final List<DateTime> slots = expandDailyAnchors(
        from: mon,
        to: DateTime(2026, 3, 16),
        weekdays: const <int>{1, 2, 3, 4, 5, 6, 7},
        timesPerDay: 3,
      );

      expect(slots, hasLength(42));

      // 第一天三个点：同一天，但毫秒偏移必须是 0/1/2。
      // 若三个点完全相同，medication_doses 的 UNIQUE(medication_id, scheduled_at)
      // 会让同一天只剩一行，用户「每天 3 次」变成「每天 1 次」。
      expect(slots[0], DateTime(2026, 3, 2, 0, 0, 0, 0));
      expect(slots[1], DateTime(2026, 3, 2, 0, 0, 0, 1));
      expect(slots[2], DateTime(2026, 3, 2, 0, 0, 0, 2));
      expect(slots[0].millisecondsSinceEpoch + 1,
          slots[1].millisecondsSinceEpoch);
      expect(slots[1].millisecondsSinceEpoch + 1,
          slots[2].millisecondsSinceEpoch);

      // 第 14 天最后一格（2026-03-15）也在，第 15 天（03-16）不含。
      expect(slots.last, DateTime(2026, 3, 15, 0, 0, 0, 2));

      // 全表严格升序且无重复 —— 排序错了页面就乱序，重复了就会撞 UNIQUE。
      for (int i = 1; i < slots.length; i++) {
        expect(slots[i].isAfter(slots[i - 1]), isTrue,
            reason: '第 $i 个点没有严格大于前一个');
      }
    });

    test('每天 1 次时偏移恒为 0，锚点就是整日 00:00', () {
      final List<DateTime> slots = expandDailyAnchors(
        from: mon,
        to: DateTime(2026, 3, 5),
        weekdays: const <int>{1, 2, 3, 4, 5, 6, 7},
        timesPerDay: 1,
      );

      expect(slots, <DateTime>[
        DateTime(2026, 3, 2),
        DateTime(2026, 3, 3),
        DateTime(2026, 3, 4),
      ]);
      for (final DateTime at in slots) {
        expect(at.millisecondsSinceEpoch % 1000, 0,
            reason: '单个槽位不该带毫秒偏移');
      }
    });

    test('timesPerDay <= 0 或 weekdays 为空时返回空表，不抛异常', () {
      expect(
        expandDailyAnchors(
          from: mon,
          to: DateTime(2026, 3, 16),
          weekdays: const <int>{1, 2, 3, 4, 5, 6, 7},
          timesPerDay: 0,
        ),
        isEmpty,
      );
      expect(
        expandDailyAnchors(
          from: mon,
          to: DateTime(2026, 3, 16),
          weekdays: const <int>{},
          timesPerDay: 3,
        ),
        isEmpty,
      );
    });
  });

  group('expandDailyAnchors · weekly', () {
    test('周一/三/五 × 每天 2 次，只在 1/3/5 出点，其它日子一个都没有', () {
      // 2026-03-02 周一 → 覆盖 03-02 ~ 03-15（两周）。
      final List<DateTime> slots = expandDailyAnchors(
        from: mon,
        to: DateTime(2026, 3, 16),
        weekdays: const <int>{1, 3, 5},
        timesPerDay: 2,
      );

      // 两周内周一/三/五各 2 天 = 6 天 × 2 次 = 12 个点。
      expect(slots, hasLength(12));

      final Set<int> days = slots.map((DateTime d) => d.weekday).toSet();
      expect(days, <int>{1, 3, 5});
      expect(days.contains(2), isFalse, reason: '周二不该出现');
      expect(days.contains(6), isFalse, reason: '周六不该出现');
      expect(days.contains(7), isFalse, reason: '周日不该出现');

      // 逐日核对日期，避免「weekday 判对了但日期错位」。
      expect(slots.map(doseDayAnchorOf).toSet(), <DateTime>{
        DateTime(2026, 3, 2), // 周一
        DateTime(2026, 3, 4), // 周三
        DateTime(2026, 3, 6), // 周五
        DateTime(2026, 3, 9), // 周一
        DateTime(2026, 3, 11), // 周三
        DateTime(2026, 3, 13), // 周五
      });
    });

    test('只有周日（weekday 7）时正确落在周日', () {
      final List<DateTime> slots = expandDailyAnchors(
        from: mon,
        to: DateTime(2026, 3, 16),
        weekdays: const <int>{7},
        timesPerDay: 1,
      );

      expect(slots, <DateTime>[
        DateTime(2026, 3, 8),
        DateTime(2026, 3, 15),
      ]);
      expect(slots.every((DateTime d) => d.weekday == 7), isTrue);
    });
  });

  group('expandDailyAnchors · 半开区间 [from, to)', () {
    test('to 那一刻的锚点不出现', () {
      // to 恰好是 03-04 00:00，那一天的槽位必须整日排除。
      final List<DateTime> slots = expandDailyAnchors(
        from: DateTime(2026, 3, 2),
        to: DateTime(2026, 3, 4),
        weekdays: const <int>{1, 2, 3, 4, 5, 6, 7},
        timesPerDay: 2,
      );

      expect(slots, hasLength(4)); // 03-02 两个 + 03-03 两个
      expect(slots.any((DateTime d) => doseDayAnchorOf(d) == DateTime(2026, 3, 4)),
          isFalse);
      expect(slots.last.isBefore(DateTime(2026, 3, 4)), isTrue);
    });

    test('相邻两个区间拼起来不重叠也不留缝', () {
      List<DateTime> range(DateTime a, DateTime b) => expandDailyAnchors(
            from: a,
            to: b,
            weekdays: const <int>{1, 2, 3, 4, 5, 6, 7},
            timesPerDay: 3,
          );

      final List<DateTime> first = range(DateTime(2026, 3, 2), DateTime(2026, 3, 9));
      final List<DateTime> second =
          range(DateTime(2026, 3, 9), DateTime(2026, 3, 16));
      final List<DateTime> whole = range(DateTime(2026, 3, 2), DateTime(2026, 3, 16));

      expect(<DateTime>[...first, ...second], whole);
      expect(first.toSet().intersection(second.toSet()), isEmpty);
    });

    test('from 落在日中间时，当日锚点全部被排除（from 侧过滤生效）', () {
      // 锚点永远在 00:00，所以 from = 03-02 12:00 会把 03-02 的三个槽全排除。
      // 这条钉的是 from 侧的 `!at.isBefore(from)`：删掉它，03-02 的三个
      // 00:00 锚点会漏进来，症状是「处方从今天中午开始，但今天也算三个待办」。
      final List<DateTime> slots = expandDailyAnchors(
        from: DateTime(2026, 3, 2, 12),
        to: DateTime(2026, 3, 4),
        weekdays: const <int>{1, 2, 3, 4, 5, 6, 7},
        timesPerDay: 3,
      );

      expect(slots, hasLength(3)); // 只有 03-03 的三个
      expect(slots.every((DateTime d) => doseDayAnchorOf(d) == DateTime(2026, 3, 3)),
          isTrue);
    });

    test('to 落在日中间时，内层过滤是唯一屏障：只保留 < to 的槽', () {
      // 上面那条用例的 to 恰好是整日 00:00，外层 while 在 day == to 时就退出，
      // 内层的 at.isBefore(to) 根本没被考验 —— 把内外任一处的半开改成闭合，
      // 测试都还是绿的（已用变异验证过）。这条用例把 to 塞到日中间，
      // 强制外层循环走进 03-04，让内层过滤成为唯一屏障。
      //
      // to = 03-04 00:00:00.002，timesPerDay = 3 → 03-04 三个槽是 .000/.001/.002。
      // 预期：.000 与 .001 保留（严格 < to），.002 必须被排除。
      final List<DateTime> slots = expandDailyAnchors(
        from: DateTime(2026, 3, 2),
        to: DateTime(2026, 3, 4, 0, 0, 0, 2),
        weekdays: const <int>{1, 2, 3, 4, 5, 6, 7},
        timesPerDay: 3,
      );

      expect(slots, hasLength(8)); // 03-02 三个 + 03-03 三个 + 03-04 两个
      expect(slots.last, DateTime(2026, 3, 4, 0, 0, 0, 1));
      expect(
        slots.contains(DateTime(2026, 3, 4, 0, 0, 0, 2)),
        isFalse,
        reason: '槽位恰好等于 to 时必须排除，否则半开区间变成闭合',
      );
      // 全表都严格小于 to。
      for (final DateTime at in slots) {
        expect(at.isBefore(DateTime(2026, 3, 4, 0, 0, 0, 2)), isTrue);
      }
    });
  });

  group('expandInterval', () {
    test('每 8 小时 × 7 天：21 个点，时刻是 08/16/00 循环', () {
      final DateTime firstDose = DateTime(2026, 3, 2, 8);
      final List<DateTime> slots = expandInterval(
        from: firstDose,
        to: DateTime(2026, 3, 9, 8),
        everyHours: 8,
        firstDose: firstDose,
      );

      // 7 天 = 168 小时 ÷ 8 = 21 个点，首剂在 0 点位置，末点在 3-09 00:00。
      expect(slots, hasLength(21));
      expect(slots.first, DateTime(2026, 3, 2, 8));

      // 逐点核对小时数：只允许 8 / 16 / 0 三种。
      for (final DateTime at in slots) {
        expect(<int>{8, 16, 0}.contains(at.hour), isTrue,
            reason: '$at 的小时不在 08/16/00 里，说明步进被写成了按日对齐');
        expect(at.minute, 0);
        expect(at.second, 0);
        expect(at.millisecond, 0);
      }
      // 相邻点间隔恒为 8 小时。
      for (int i = 1; i < slots.length; i++) {
        expect(slots[i].difference(slots[i - 1]), const Duration(hours: 8));
      }
      expect(slots.last, DateTime(2026, 3, 9, 0));
    });

    test('firstDose 早于 from 时向前对齐到第一个 >= from，不从 from 重新起算', () {
      // 卡片里点名的反例：
      // firstDose = 08:00, everyHours = 8, from = 次日 10:00
      // 正确：08/16/00/08/16… → 首个 >= 次日 10:00 的是 次日 16:00
      // 错误：从 from 起算 → 10:00 / 18:00 / 02:00（首剂时刻被丢掉）
      final DateTime firstDose = DateTime(2026, 3, 2, 8);
      final List<DateTime> slots = expandInterval(
        from: DateTime(2026, 3, 3, 10),
        to: DateTime(2026, 3, 4, 0),
        everyHours: 8,
        firstDose: firstDose,
      );

      // 起点必须是 次日16:00（即 firstDose + 32h），而不是 次日10:00。
      expect(slots.first, DateTime(2026, 3, 3, 16));
      expect(slots.first.hour, 16);
      expect(slots.first.isAtSameMomentAs(DateTime(2026, 3, 3, 10)), isFalse);
      // 且必须与 firstDose 的整数倍间隔严格同余。
      expect(slots.first.difference(firstDose), const Duration(hours: 32));
    });

    test('firstDose 早于 from 时跨多天仍保持同余（长窗口不漂）', () {
      final DateTime firstDose = DateTime(2026, 3, 2, 8);
      final List<DateTime> slots = expandInterval(
        from: DateTime(2026, 3, 8, 9),
        to: DateTime(2026, 3, 10),
        everyHours: 8,
        firstDose: firstDose,
      );

      // from = 第 7 天 09:00，首个 >= 的是第 7 天 16:00。
      expect(slots.first, DateTime(2026, 3, 8, 16));
      for (final DateTime at in slots) {
        final int hours = at.difference(firstDose).inHours;
        expect(hours % 8, 0, reason: '$at 与首剂不同余，说明原点被 from 顶掉了');
      }
      expect(slots, <DateTime>[
        DateTime(2026, 3, 8, 16),
        DateTime(2026, 3, 9, 0),
        DateTime(2026, 3, 9, 8),
        DateTime(2026, 3, 9, 16),
      ]);
    });

    test('everyHours <= 0 返回空表，不抛异常也不死循环', () {
      expect(
        expandInterval(
          from: mon,
          to: DateTime(2026, 3, 9),
          everyHours: 0,
          firstDose: mon,
        ),
        isEmpty,
      );
      expect(
        expandInterval(
          from: mon,
          to: DateTime(2026, 3, 9),
          everyHours: -8,
          firstDose: mon,
        ),
        isEmpty,
      );
    });

    test('from 不早于 to 时返回空表', () {
      expect(
        expandInterval(
          from: DateTime(2026, 3, 9),
          to: DateTime(2026, 3, 9),
          everyHours: 8,
          firstDose: DateTime(2026, 3, 2, 8),
        ),
        isEmpty,
      );
    });
  });

  group('doseDayAnchorOf', () {
    test('抹掉槽序号：00:00:02 → 当日 00:00:00', () {
      expect(
        doseDayAnchorOf(DateTime(2026, 3, 2, 0, 0, 0, 2)),
        DateTime(2026, 3, 2),
      );
    });

    test('真实时刻也归到当日 00:00：08:00 → 当日 00:00:00', () {
      expect(doseDayAnchorOf(DateTime(2026, 3, 2, 8)), DateTime(2026, 3, 2));
      expect(
        doseDayAnchorOf(DateTime(2026, 3, 2, 23, 59, 59, 999)),
        DateTime(2026, 3, 2),
      );
    });

    test('跨月边界不串日：03-31 23:59 → 03-31 00:00', () {
      expect(
        doseDayAnchorOf(DateTime(2026, 3, 31, 23, 59)),
        DateTime(2026, 3, 31),
      );
    });
  });
}
