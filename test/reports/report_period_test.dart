import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/reports/domain/report_period.dart';

/// 周报区间的口径测试。
///
/// 区间算错是报表里最难发现的一类错误：数字看起来都合理，只是把两周的
/// 数据混在了一起。所以这里把边界一条条钉死，尤其是跨月周和跨年周。
void main() {
  group('ISO 周：周一到周日', () {
    test('周三落在本周，起止是本周一和下周一', () {
      final ReportPeriod p = ReportPeriod.weekOf(DateTime(2026, 11, 4));
      expect(p.kind, ReportKind.week);
      expect(p.start, DateTime(2026, 11, 2));
      expect(p.endExclusive, DateTime(2026, 11, 9));
      expect(p.dayCount, 7);
    });

    test('周日仍属本周，不是下一周的第一天', () {
      // 最容易写错的一天：Dart 的 weekday 里周日是 7，直接减 weekday 会把
      // 周日算到下一周去，于是周报永远少一天。
      final ReportPeriod p = ReportPeriod.weekOf(DateTime(2026, 11, 8));
      expect(p.start, DateTime(2026, 11, 2));
      expect(p.endExclusive, DateTime(2026, 11, 9));
    });

    test('周一就是本周第一天', () {
      final ReportPeriod p = ReportPeriod.weekOf(DateTime(2026, 11, 2));
      expect(p.start, DateTime(2026, 11, 2));
    });

    test('跨月周不串月：2026-W44 是 10/26–11/1', () {
      // 2026-11-01 是周日，属于 ISO 2026-W44，那一周从 10/26 开始。
      // 如果按"自然周 + 当月裁剪"实现，这一周会被切成两半。
      final ReportPeriod p = ReportPeriod.weekOf(DateTime(2026, 11, 1));
      expect(p.start, DateTime(2026, 10, 26));
      expect(p.endExclusive, DateTime(2026, 11, 2));
      expect(p.rangeText, '10月26日 – 11月1日');
      expect(p.contains(DateTime(2026, 10, 31, 23, 59)), isTrue);
      expect(p.contains(DateTime(2026, 11, 2)), isFalse);
    });

    test('跨年周：2027-01-01 属 2026-W53', () {
      final ReportPeriod p = ReportPeriod.weekOf(DateTime(2027, 1, 1));
      expect(p.start, DateTime(2026, 12, 28));
      expect(p.endExclusive, DateTime(2027, 1, 4));
      // 周号跟周四走：周四 2026-12-31 属 2026 年。
      expect(p.isoWeekYear, 2026);
      expect(p.isoWeekNumber, 53);
      expect(p.label, '2026年第53周');
    });

    test('周号抽样：2026-11-02 是 W45，2026-12-01 是 W49', () {
      expect(ReportPeriod.weekOf(DateTime(2026, 11, 2)).isoWeekNumber, 45);
      expect(ReportPeriod.weekOf(DateTime(2026, 12, 1)).isoWeekNumber, 49);
      expect(ReportPeriod.weekOf(DateTime(2026, 1, 1)).isoWeekNumber, 1);
    });
  });

  group('自然月', () {
    test('月报起止是 1 日 00:00 到下月 1 日 00:00', () {
      final ReportPeriod p = ReportPeriod.monthOf(DateTime(2026, 11, 17, 9, 30));
      expect(p.kind, ReportKind.month);
      expect(p.start, DateTime(2026, 11, 1));
      expect(p.endExclusive, DateTime(2026, 12, 1));
      expect(p.dayCount, 30);
      expect(p.label, '2026年11月');
    });

    test('12 月的下一月是次年 1 月', () {
      final ReportPeriod p = ReportPeriod.monthOf(DateTime(2026, 12, 5));
      expect(p.next.start, DateTime(2027, 1, 1));
      expect(p.next.endExclusive, DateTime(2027, 2, 1));
    });

    test('1 月的上一月是上一年 12 月', () {
      final ReportPeriod p = ReportPeriod.monthOf(DateTime(2026, 1, 5));
      expect(p.previous.start, DateTime(2025, 12, 1));
      expect(p.previous.endExclusive, DateTime(2026, 1, 1));
    });

    test('闰年 2 月有 29 天，平年 28 天', () {
      expect(ReportPeriod.monthOf(DateTime(2024, 2, 10)).dayCount, 29);
      expect(ReportPeriod.monthOf(DateTime(2026, 2, 10)).dayCount, 28);
    });
  });

  group('平移与包含', () {
    test('周平移一周正好是 7 天，连着翻不会漂', () {
      ReportPeriod p = ReportPeriod.weekOf(DateTime(2026, 11, 4));
      for (int i = 0; i < 5; i++) {
        p = p.shifted(-1);
      }
      expect(p.start, DateTime(2026, 9, 28));
      expect(p.endExclusive, DateTime(2026, 10, 5));
      expect(p.shifted(5), ReportPeriod.weekOf(DateTime(2026, 11, 4)));
    });

    test('区间左闭右开：终点那一刻不属于本期', () {
      final ReportPeriod p = ReportPeriod.monthOf(DateTime(2026, 11, 3));
      expect(p.contains(DateTime(2026, 11, 1)), isTrue);
      expect(p.contains(DateTime(2026, 11, 30, 23, 59, 59)), isTrue);
      expect(p.contains(DateTime(2026, 12, 1)), isFalse);
      expect(p.contains(DateTime(2026, 10, 31, 23, 59)), isFalse);
    });

    test('days 与 dayCount 一致，且首尾对得上', () {
      final ReportPeriod p = ReportPeriod.monthOf(DateTime(2026, 11, 3));
      expect(p.days.length, p.dayCount);
      expect(p.days.first, DateTime(2026, 11, 1));
      expect(p.days.last, DateTime(2026, 11, 30));
      expect(p.lastDay, DateTime(2026, 11, 30));
    });

    test('isCurrent 用来判断「能不能再往后翻」', () {
      final DateTime now = DateTime(2026, 11, 8, 10);
      expect(ReportPeriod.weekOf(now).isCurrent(now), isTrue);
      expect(ReportPeriod.weekOf(now).next.isCurrent(now), isFalse);
      expect(ReportPeriod.monthOf(now).isCurrent(now), isTrue);
    });

    test('current 用注入的 now，不读系统时钟', () {
      final DateTime now = DateTime(2026, 11, 8, 10);
      expect(
        ReportPeriod.current(ReportKind.week, now: now).start,
        DateTime(2026, 11, 2),
      );
      expect(
        ReportPeriod.current(ReportKind.month, now: now).start,
        DateTime(2026, 11, 1),
      );
    });

    test('相等性按值判断，便于当 provider 的 key', () {
      expect(
        ReportPeriod.weekOf(DateTime(2026, 11, 3, 8)),
        ReportPeriod.weekOf(DateTime(2026, 11, 7, 22)),
      );
      expect(
        ReportPeriod.weekOf(DateTime(2026, 11, 3)).hashCode,
        ReportPeriod.weekOf(DateTime(2026, 11, 6)).hashCode,
      );
    });
  });
}
