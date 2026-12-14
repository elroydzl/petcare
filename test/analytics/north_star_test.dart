import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/analytics/domain/north_star.dart';

/// 北极星 A 的口径边界。
///
/// 口径：自然周（周一–周日）内，一只宠物有记录的**天数** >= 3 即计入；
/// 同一天多条只算 1 天；跨周的记录不串。
///
/// 这一组测试是「口径」这件事唯一的可执行定义 —— 换周界、把「天数」写成
/// 「条数」、或者让上周的记录漏进本周，四个用例里至少有一个会红。
///
/// 固定参照日：2026-11-26 是**周四**，所在自然周 = 11/23（周一）– 11/30（周一）。
void main() {
  final DateTime thursday = DateTime(2026, 11, 26, 10, 30);
  final DateTime monday = DateTime(2026, 11, 23);

  group('weekStartOf：自然周以周一为界', () {
    test('周四 → 本周一 00:00', () {
      expect(weekStartOf(thursday), DateTime(2026, 11, 23));
    });

    test('周一当天 → 就是它自己（00:00）', () {
      expect(weekStartOf(DateTime(2026, 11, 23, 0, 0)), DateTime(2026, 11, 23));
      expect(
        weekStartOf(DateTime(2026, 11, 23, 23, 59, 59)),
        DateTime(2026, 11, 23),
      );
    });

    test('周日 → 回退到本周一（不是「下周」）', () {
      // 2026-11-29 是周日。ISO 的 weekday=7，回退 6 天。
      expect(weekStartOf(DateTime(2026, 11, 29, 23, 0)), DateTime(2026, 11, 23));
    });

    test('周界另一侧：下周一 00:00 属于下一周', () {
      expect(weekStartOf(DateTime(2026, 11, 30)), DateTime(2026, 11, 30));
    });

    test('weekEndOf 是下周一 00:00（开区间）', () {
      expect(weekEndOf(monday), DateTime(2026, 11, 30));
    });
  });

  group('activeDaysInWeek：按本地自然日去重', () {
    test('2 天 → 2', () {
      expect(
        activeDaysInWeek(<DateTime>[
          DateTime(2026, 11, 23, 9),
          DateTime(2026, 11, 24, 9),
        ], monday),
        2,
      );
    });

    test('同一天多条只算 1 天', () {
      expect(
        activeDaysInWeek(<DateTime>[
          DateTime(2026, 11, 23, 1),
          DateTime(2026, 11, 23, 12),
          DateTime(2026, 11, 23, 23, 59),
        ], monday),
        1,
      );
    });

    test('周界：周一 00:00 算本周，下周一 00:00 不算', () {
      expect(
        activeDaysInWeek(<DateTime>[
          DateTime(2026, 11, 23, 0, 0),
          DateTime(2026, 11, 29, 23, 59, 59),
        ], monday),
        2,
      );
      expect(
        activeDaysInWeek(<DateTime>[DateTime(2026, 11, 30, 0, 0)], monday),
        0,
        reason: '下周一 00:00 属于下一周，不能漏进本周',
      );
    });

    test('上周的记录不算', () {
      expect(
        activeDaysInWeek(<DateTime>[
          DateTime(2026, 11, 22, 23, 59), // 上周日
        ], monday),
        0,
      );
    });
  });

  group('northStarCount：有记录天数 >= 3 的宠物数', () {
    test('2 天不算', () {
      expect(
        northStarCount(<String, Iterable<DateTime>>{
          'pet-a': <DateTime>[
            DateTime(2026, 11, 23, 9),
            DateTime(2026, 11, 24, 9),
          ],
        }, now: thursday),
        0,
      );
    });

    test('3 天算', () {
      expect(
        northStarCount(<String, Iterable<DateTime>>{
          'pet-a': <DateTime>[
            DateTime(2026, 11, 23, 9),
            DateTime(2026, 11, 24, 9),
            DateTime(2026, 11, 25, 9),
          ],
        }, now: thursday),
        1,
      );
    });

    test('同一天多条算 1 天：3 条记录落在 2 天里仍然不算', () {
      expect(
        northStarCount(<String, Iterable<DateTime>>{
          'pet-a': <DateTime>[
            DateTime(2026, 11, 23, 8),
            DateTime(2026, 11, 23, 12),
            DateTime(2026, 11, 23, 20),
            DateTime(2026, 11, 24, 8),
          ],
        }, now: thursday),
        0,
        reason: '条数是 4 条，但只有 2 天 —— 北极星数的是天数',
      );
    });

    test('跨周不串：上周 1 天 + 本周 2 天 = 本周仍是 2 天', () {
      expect(
        northStarCount(<String, Iterable<DateTime>>{
          'pet-a': <DateTime>[
            DateTime(2026, 11, 22, 9), // 上周日
            DateTime(2026, 11, 23, 9), // 本周一
            DateTime(2026, 11, 24, 9), // 本周二
          ],
        }, now: thursday),
        0,
        reason: '上周日不参与本周计数',
      );
    });

    test('跨周不串（正向）：上周 1 天 + 本周 3 天 = 1 只', () {
      expect(
        northStarCount(<String, Iterable<DateTime>>{
          'pet-a': <DateTime>[
            DateTime(2026, 11, 22, 9),
            DateTime(2026, 11, 23, 9),
            DateTime(2026, 11, 24, 9),
            DateTime(2026, 11, 25, 9),
          ],
        }, now: thursday),
        1,
      );
    });

    test('多只宠物各算各的', () {
      expect(
        northStarCount(<String, Iterable<DateTime>>{
          'pet-a': <DateTime>[
            DateTime(2026, 11, 23, 9),
            DateTime(2026, 11, 24, 9),
            DateTime(2026, 11, 25, 9),
          ],
          'pet-b': <DateTime>[
            DateTime(2026, 11, 23, 9),
            DateTime(2026, 11, 24, 9),
          ],
          'pet-c': <DateTime>[
            DateTime(2026, 11, 23, 9),
            DateTime(2026, 11, 24, 9),
            DateTime(2026, 11, 25, 9),
            DateTime(2026, 11, 26, 9),
          ],
        }, now: thursday),
        2,
      );
    });

    test('没有任何记录 → 0', () {
      expect(
        northStarCount(<String, Iterable<DateTime>>{}, now: thursday),
        0,
      );
      expect(
        northStarCount(<String, Iterable<DateTime>>{
          'pet-a': <DateTime>[],
        }, now: thursday),
        0,
      );
    });

    test('kNorthStarMinDays 就是 3（改口径必须先改这条）', () {
      expect(kNorthStarMinDays, 3);
    });
  });
}
