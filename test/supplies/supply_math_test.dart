import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/features/supplies/domain/supply_math.dart';

/// 用品「还够用多久」的算法。
///
/// 这一层的原则：**没有用量就不给天数**，宁可不说话，也不编一个看起来很准的数字。
void main() {
  final DateTime now = DateTime(2026, 11, 5, 9, 30);

  test('A1 有总量/剩余/用量：算出天数并按 7 天分档', () {
    final SupplyForecast f = forecastSupply(
      totalUnits: 1000,
      remainingUnits: 700,
      usagePerDay: 60,
      now: now,
    );
    expect(f.daysLeft, 11); // 700 / 60 = 11.67 → 11
    expect(f.state, SupplyState.plenty);
    expect(f.note, '还够 11 天');
    expect(f.remainingRatio, closeTo(0.7, 1e-9));
  });

  test('A2 不到 7 天判「该补货了」，但天数照实说', () {
    final SupplyForecast f = forecastSupply(
      totalUnits: 500,
      remainingUnits: 120,
      usagePerDay: 30,
      now: now,
    );
    expect(f.daysLeft, 4);
    expect(f.state, SupplyState.low);
    expect(f.note, '还够 4 天');
  });

  test('A3 撑不到明天：天数给 0，文案是「今天就该补了」', () {
    final SupplyForecast f = forecastSupply(
      totalUnits: 500,
      remainingUnits: 12,
      usagePerDay: 30,
      now: now,
    );
    expect(f.state, SupplyState.runningOut);
    expect(f.daysLeft, 0);
    expect(f.note, '今天就该补了');
  });

  test('A4 剩 0 就是用完，不管有没有用量', () {
    final SupplyForecast f = forecastSupply(
      totalUnits: 500,
      remainingUnits: 0,
      usagePerDay: null,
      now: now,
    );
    expect(f.state, SupplyState.runningOut);
    expect(f.note, '已经用完了');
  });

  test('A5 没填用量：只说剩余百分比，绝不编天数', () {
    final SupplyForecast f = forecastSupply(
      totalUnits: 400,
      remainingUnits: 300,
      now: now,
    );
    expect(f.daysLeft, isNull);
    expect(f.state, SupplyState.plenty);
    expect(f.note, '剩 75%');
  });

  test('A6 没填用量但只剩 10%：按比例判该补货', () {
    final SupplyForecast f = forecastSupply(
      totalUnits: 400,
      remainingUnits: 40,
      now: now,
    );
    expect(f.daysLeft, isNull);
    expect(f.state, SupplyState.low);
  });

  test('A7 过期优先于「还够用」：剩再多也算过期', () {
    final SupplyForecast f = forecastSupply(
      totalUnits: 1000,
      remainingUnits: 900,
      usagePerDay: 30,
      expireAt: DateTime(2026, 11, 1),
      now: now,
    );
    expect(f.state, SupplyState.expired);
    expect(f.note, '已过保质期');
  });

  test('A8 保质期就是今天：仍然可用（按日历天比较，不是按小时）', () {
    final SupplyForecast f = forecastSupply(
      totalUnits: 1000,
      remainingUnits: 900,
      usagePerDay: 30,
      expireAt: DateTime(2026, 11, 5),
      now: DateTime(2026, 11, 5, 23, 59),
    );
    expect(f.state, SupplyState.plenty);
  });

  test('A9 剩余量没填：状态 unknown，不假装是 0', () {
    final SupplyForecast f = forecastSupply(
      totalUnits: 500,
      remainingUnits: null,
      usagePerDay: 30,
      now: now,
    );
    expect(f.state, SupplyState.unknown);
    expect(f.note, '还没填剩余量');
    expect(f.daysLeft, isNull);
  });

  test('A10 用量填 0 或负数：当没填，不给天数、不崩', () {
    for (final double bad in <double>[0, -5]) {
      final SupplyForecast f = forecastSupply(
        totalUnits: 500,
        remainingUnits: 200,
        usagePerDay: bad,
        now: now,
      );
      expect(f.daysLeft, isNull);
      expect(f.state, SupplyState.plenty);
    }
  });

  test('A11 总量没填但有剩余与用量：天数控，比例为空', () {
    final SupplyForecast f = forecastSupply(
      totalUnits: null,
      remainingUnits: 90,
      usagePerDay: 30,
      now: now,
    );
    expect(f.daysLeft, 3);
    expect(f.remainingRatio, isNull);
  });

  test('A12 补货把新买的量加到剩余与总量上', () {
    final RestockResult r = restock(
      currentTotal: 500,
      currentRemaining: 80,
      addedUnits: 500,
    );
    expect(r.totalUnits, 1000);
    expect(r.remainingUnits, 580);
  });

  test('A13 补货时原剩余比新买的还多（比如单位记错了）：总量不能比剩余小', () {
    final RestockResult r = restock(
      currentTotal: 100,
      currentRemaining: 900,
      addedUnits: 50,
    );
    expect(r.totalUnits, 950);
    expect(r.remainingUnits, 950);
  });

  test('A14 从补货反推每天用量：买了 500 用了 10 天', () {
    expect(usagePerDayFromRestock(addedUnits: 500, daysSince: 10), 50);
  });

  test('A15 反推的边界：数量非法或不足 1 天都不给', () {
    expect(usagePerDayFromRestock(addedUnits: null, daysSince: 10), isNull);
    expect(usagePerDayFromRestock(addedUnits: 0, daysSince: 10), isNull);
    expect(usagePerDayFromRestock(addedUnits: 500, daysSince: 0), isNull);
  });

  test('A16 状态标签与分类标签', () {
    expect(supplyStateLabel(SupplyState.expired), '已过期');
    expect(supplyStateLabel(SupplyState.runningOut), '快没了');
    expect(supplyStateLabel(SupplyState.low), '该补货了');
    expect(supplyStateLabel(SupplyState.plenty), '充足');
    expect(supplyStateLabel(SupplyState.unknown), '没记录');

    expect(supplyCategoryLabel('food'), '主食');
    expect(supplyCategoryLabel('litter'), '猫砂 / 垫材');
    // 未知分类原样返回，不悄悄改成「其他」
    expect(supplyCategoryLabel('homemade'), 'homemade');
  });

  test('A17 报警只看 runningOut 与 expired，low 不算报警', () {
    expect(
      forecastSupply(totalUnits: 100, remainingUnits: 0, now: now).isAlert,
      isTrue,
    );
    expect(
      forecastSupply(
        totalUnits: 100,
        remainingUnits: 50,
        expireAt: DateTime(2020, 1, 1),
        now: now,
      ).isAlert,
      isTrue,
    );
    expect(
      forecastSupply(totalUnits: 100, remainingUnits: 20, usagePerDay: 5, now: now)
          .isAlert,
      isFalse,
    );
  });
}
