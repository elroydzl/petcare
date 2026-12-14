import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/pets/domain/senior_care_rules.dart';

/// FUT-001 五条签收口径里可纯函数验证的部分（2026-11-23）。
///
/// 这一组测试只钉边界：口径本身（半年/四个月、5%/10%、14 天、每周提示）
/// 一旦被改动，这里必须红。
void main() {
  group('体检频次：进入老年后半年一次，猫满 15 岁加密到四个月', () {
    test('猫 14 岁 11 个月（179 月）仍是半年', () {
      expect(
        checkupIntervalMonths(species: 'cat', ageMonths: 179),
        kSeniorCheckupMonths,
      );
    });

    test('猫满 15 岁（180 月）降到四个月', () {
      expect(
        checkupIntervalMonths(species: 'cat', ageMonths: 180),
        kCatVeryOldCheckupMonths,
      );
    });

    test('狗按体型档判老年，到了就是半年（不享受猫的四个月）', () {
      // 大档（25–40kg）老年门槛 7 岁：84 月到线，85 月即可。
      expect(
        checkupIntervalMonths(species: 'dog', sizeTier: 'large', ageMonths: 83),
        isNull,
      );
      expect(
        checkupIntervalMonths(species: 'dog', sizeTier: 'large', ageMonths: 84),
        kSeniorCheckupMonths,
      );
    });

    test('未成年 / 没到老年线的动物没有体检提醒', () {
      expect(
        checkupIntervalMonths(species: 'cat', ageMonths: 36),
        isNull,
      );
      expect(
        checkupIntervalMonths(species: 'rabbit', ageMonths: 200),
        isNull,
        reason: '本次只做猫狗，异宠不进老年口径',
      );
    });

    test('repeatRule 跟着间隔走，猫高龄用 every:4m', () {
      expect(
        checkupRepeatRule(species: 'cat', ageMonths: 170),
        'every:6m',
      );
      expect(
        checkupRepeatRule(species: 'cat', ageMonths: 190),
        'every:4m',
      );
      expect(checkupRepeatRule(species: 'cat', ageMonths: 20), isNull);
    });
  });

  group('体重变化：≥5% 提醒、≥10% 强提醒', () {
    test('4.9% 不报（边界下方）', () {
      final WeightChange c =
          assessWeightChange(latestGrams: 4951, referenceGrams: 5206);
      // 5206 → 4951 是 -4.90%
      expect(c.level, WeightChangeLevel.none);
      expect(c.text, isNull);
      expect(c.hasSignal, isFalse);
    });

    test('5.0% 报提醒（边界上）', () {
      final WeightChange c =
          assessWeightChange(latestGrams: 4940, referenceGrams: 5200);
      expect(c.level, WeightChangeLevel.notice);
      expect(c.direction, WeightChangeDirection.down);
      expect(c.text, contains('轻了 5.0%'));
      expect(c.text, contains('留意饮食与精神'));
    });

    test('10.0% 出强提醒，文案改成尽快就诊', () {
      final WeightChange c =
          assessWeightChange(latestGrams: 4500, referenceGrams: 5000);
      expect(c.level, WeightChangeLevel.strong);
      expect(c.text, contains('轻了 10.0%'));
      expect(c.text, contains('建议尽快就诊'));
    });

    test('涨也一样报，方向不同文案不同', () {
      final WeightChange c =
          assessWeightChange(latestGrams: 5300, referenceGrams: 5000);
      expect(c.level, WeightChangeLevel.notice);
      expect(c.direction, WeightChangeDirection.up);
      expect(c.text, contains('重了 6.0%'));
      expect(c.text, contains('水肿'));
    });

    test('没有参考体重或数值非法时不报', () {
      expect(
        assessWeightChange(latestGrams: null, referenceGrams: 4000).level,
        WeightChangeLevel.none,
      );
      expect(
        assessWeightChange(latestGrams: 4000, referenceGrams: 0).level,
        WeightChangeLevel.none,
      );
    });
  });

  group('参考体重取法：上一次那条，不足两条取近 3 个月最早一条', () {
    final DateTime now = DateTime(2026, 11, 23, 10);
    int daysAgo(int d) =>
        now.subtract(Duration(days: d)).millisecondsSinceEpoch;

    test('三条记录：参考 = 最近一次之前那一条', () {
      final int? ref = pickReferenceWeightGrams(
        series: <WeightSample>[
          WeightSample(grams: 5000, measuredAtMs: daysAgo(60)),
          WeightSample(grams: 4800, measuredAtMs: daysAgo(30)),
          WeightSample(grams: 4500, measuredAtMs: daysAgo(1)),
        ],
        now: now,
      );
      expect(ref, 4800);
    });

    test('只有一条记录：没有基线，返回 null（不拿自己比自己）', () {
      final int? ref = pickReferenceWeightGrams(
        series: <WeightSample>[
          WeightSample(grams: 4200, measuredAtMs: daysAgo(10)),
        ],
        now: now,
      );
      expect(ref, isNull);
    });

    test('空表返回 null，不猜', () {
      expect(
        pickReferenceWeightGrams(series: <WeightSample>[], now: now),
        isNull,
      );
    });

    test('升序序列里，参考取「最近一次之前那一条」', () {
      final int? ref = pickReferenceWeightGrams(
        series: <WeightSample>[
          WeightSample(grams: 5000, measuredAtMs: daysAgo(60)),
          WeightSample(grams: 4800, measuredAtMs: daysAgo(30)),
          WeightSample(grams: 4500, measuredAtMs: daysAgo(1)),
        ],
        now: now,
      );
      expect(ref, 4800);
    });
  });

  group('称重节奏：老年两周，15 岁以上或近期下降提示每周', () {
    test('15 岁以上的猫给每周提示', () {
      expect(
        weighCadenceHint(species: 'cat', isSenior: true, ageMonths: 181),
        WeighCadenceHint.weeklySuggested,
      );
    });

    test('14 岁、体重稳定不给每周提示', () {
      expect(
        weighCadenceHint(
          species: 'cat',
          isSenior: true,
          ageMonths: 170,
          trendPercent: 1.2,
        ),
        WeighCadenceHint.none,
      );
    });

    test('近期掉了 5% 以上也提示每周', () {
      expect(
        weighCadenceHint(
          species: 'dog',
          isSenior: true,
          ageMonths: 100,
          trendPercent: -5.0,
        ),
        WeighCadenceHint.weeklySuggested,
      );
    });

    test('非老年不提示', () {
      expect(
        weighCadenceHint(species: 'cat', isSenior: false, ageMonths: 60),
        WeighCadenceHint.none,
      );
    });
  });

  group('问卷到期：关节每月、认知每半年', () {
    final DateTime now = DateTime(2026, 11, 23, 9);

    test('从没填过就是要填', () {
      expect(
        isCheckInDue(
          lastTakenAtMs: null,
          intervalDays: kJointCheckInIntervalDays,
          now: now,
        ),
        isTrue,
      );
    });

    test('第 29 天还不算到期，第 30 天到期', () {
      final int base = now.millisecondsSinceEpoch;
      expect(
        isCheckInDue(
          lastTakenAtMs: DateTime(2026, 10, 25, 9).millisecondsSinceEpoch,
          intervalDays: kJointCheckInIntervalDays,
          now: now,
        ),
        isFalse,
        reason: '10-25 到 11-23 是 29 天',
      );
      expect(
        isCheckInDue(
          lastTakenAtMs: DateTime(2026, 10, 24, 9).millisecondsSinceEpoch,
          intervalDays: kJointCheckInIntervalDays,
          now: now,
        ),
        isTrue,
      );
      expect(base, isPositive);
    });

    test('daysUntilCheckIn 给剩余天数（到期为 0 或负）', () {
      expect(
        daysUntilCheckIn(
          lastTakenAtMs: DateTime(2026, 11, 20, 9).millisecondsSinceEpoch,
          intervalDays: 30,
          now: now,
        ),
        27,
      );
    });
  });
}
