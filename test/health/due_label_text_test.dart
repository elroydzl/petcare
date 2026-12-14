import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/health/domain/care_schedule.dart';

/// 疫苗/驱虫卡片的「下次日期」文案。
///
/// 真机上出现过「下次接种：2027-11-06（2027-11-06）」——因为超过 60 天时
/// dueLabel 返回的就是日期本身，界面又把它当相对说明拼在括号里。这不是显示
/// 小瑕疵：同一句话里同一个日期出现两次，用户会以为是两条不同的信息。
void main() {
  group('dueLabel 在远期直接给日期', () {
    test('超过 60 天返回 yyyy-MM-dd', () {
      final DateTime now = DateTime(2026, 11, 6);
      final DateTime due = DateTime(2027, 11, 6);
      expect(dueLabel(nextDueAt: due, now: now), '2027-11-06');
    });

    test('60 天以内仍是相对说法', () {
      final DateTime now = DateTime(2026, 11, 6);
      expect(dueLabel(nextDueAt: DateTime(2026, 12, 6), now: now), '还有 30 天');
    });
  });

  group('拼装规则（与 health_care_page 的 _dueSuffix 同口径）', () {
    String compose(DateTime due, DateTime now) {
      final String label = dueLabel(nextDueAt: due, now: now);
      final String date = formatDate(due);
      return '下次接种：$date${label == date ? '' : '（$label）'}';
    }

    test('远期只出现一次日期', () {
      final String s = compose(DateTime(2027, 11, 6), DateTime(2026, 11, 6));
      expect(s, '下次接种：2027-11-06');
      expect('2027-11-06'.allMatches(s).length, 1, reason: '日期不该重复出现');
    });

    test('近期保留括号里的相对说明', () {
      final String s = compose(DateTime(2026, 11, 9), DateTime(2026, 11, 6));
      expect(s, '下次接种：2026-11-09（还有 3 天）');
    });

    test('当天显示「就是今天」', () {
      final String s = compose(DateTime(2026, 11, 6), DateTime(2026, 11, 6));
      expect(s, '下次接种：2026-11-06（就是今天）');
    });
  });
}
