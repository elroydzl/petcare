import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/features/today/domain/today_cards.dart';

/// 首页卡片的四条产品规则，用测试钉死：
/// 1. 没记录就说没记录，绝不显示 0（0 是"记了但数值是零"，含义完全不同）。
/// 2. 没有目标值就不画进度条，不编造"目标 100 mL"。
/// 3. 同一天多条摄入类记录要累加，计数类记录要数条数。
/// 4. 种子数据里出现未知指标时，界面要暴露出来，而不是静默丢弃。
void main() {
  DayLogPoint log(
    String metric, {
    double? num,
    String? enumValue,
    int minuteOffset = 0,
  }) {
    return DayLogPoint(
      metric: metric,
      occurredAt: DateTime(2026, 11, 5, 8).add(Duration(minutes: minuteOffset)),
      valueNum: num,
      valueEnum: enumValue,
    );
  }

  test('C1 猫的新鲜体重与空记录：没数据时值为空串且标记 missing', () {
    final List<TodayCard> cards = buildTodayCards(
      metricKeys: <String>['weight', 'water', 'stool'],
      todayLogs: <DayLogPoint>[],
      latestWeightGrams: 5100,
      weightText: '5.10 kg',
      weightSpark: <double>[5.2, 5.1],
      isWeightUnitGram: false,
    );

    expect(cards, hasLength(3));
    expect(cards[0].value, '5.10 kg');
    expect(cards[0].isMissingData, isFalse);
    // 补水：没记录 → 空串，不是 0
    expect(cards[1].value, '');
    expect(cards[1].isMissingData, isTrue);
    expect(cards[1].progress, isNull);
    expect(cards[2].value, '');
  });

  test('C2 同一天多条补水和进食累加，计数类数条数', () {
    final List<TodayCard> cards = buildTodayCards(
      metricKeys: <String>['water', 'food', 'stool'],
      todayLogs: <DayLogPoint>[
        log('water', num: 20, minuteOffset: 0),
        log('water', num: 30, minuteOffset: 60),
        log('water', num: 30, minuteOffset: 120),
        log('food', num: 30, minuteOffset: 0),
        log('food', num: 35, minuteOffset: 600),
        log('stool', enumValue: 'normal', minuteOffset: 30),
        log('stool', enumValue: 'soft', minuteOffset: 300),
      ],
      latestWeightGrams: null,
      weightText: '',
      weightSpark: const <double>[],
      isWeightUnitGram: false,
    );

    expect(cards[0].value, '80'); // 20+30+30
    expect(cards[0].unit, 'mL');
    expect(cards[1].value, '65'); // 30+35
    expect(cards[1].caption, '已记 2 次');
    expect(cards[2].value, '2');
    // 取最近一条的性状，不是第一条
    expect(cards[2].chip, '偏软');
    expect(cards[2].chipTone, ChipTone.warn);
  });

  test('C3 排便异常给 danger 而不是 warn', () {
    final List<TodayCard> cards = buildTodayCards(
      metricKeys: <String>['stool'],
      todayLogs: <DayLogPoint>[log('stool', enumValue: 'diarrhea')],
      latestWeightGrams: null,
      weightText: '',
      weightSpark: const <double>[],
      isWeightUnitGram: false,
    );

    expect(cards.single.chip, '拉稀');
    expect(cards.single.chipTone, ChipTone.danger);
  });

  test('C4 未知指标暴露出来，不静默丢弃', () {
    final List<TodayCard> cards = buildTodayCards(
      metricKeys: <String>['weight', 'shedding_rate'],
      todayLogs: <DayLogPoint>[],
      latestWeightGrams: null,
      weightText: '',
      weightSpark: const <double>[],
      isWeightUnitGram: false,
    );

    expect(cards, hasLength(2));
    expect(cards[1].caption, '指标未定义');
    expect(cards[1].chipTone, ChipTone.warn);
  });

  test('C5 异宠指标按档案顺序生成，UVB 与羽毛卡片存在', () {
    final List<TodayCard> cards = buildTodayCards(
      metricKeys: <String>['weight', 'feather', 'uvb'],
      todayLogs: <DayLogPoint>[
        log('feather', enumValue: 'molting'),
        log('uvb', num: 4),
      ],
      latestWeightGrams: 82,
      weightText: '82 g',
      weightSpark: <double>[83, 82],
      isWeightUnitGram: true,
    );

    expect(cards.map((TodayCard c) => c.key), <String>['weight', 'feather', 'uvb']);
    expect(cards[1].value, '换羽中');
    expect(cards[2].value, '4');
    expect(cards[2].unit, 'h');
  });

  test('C6 折线只取最近 N 个点，且不重排', () {
    final List<double> spark = weightSparkline(
      <double>[5.6, 5.5, 5.5, 5.4, 5.3, 5.2, 5.1, 5.1, 5.0],
      maxPoints: 7,
    );
    expect(spark, hasLength(7));
    expect(spark.first, 5.5);
    expect(spark.last, 5.0);
    expect(weightSparkline(const <double>[]), isEmpty);
  });

  test('C7 数字格式化：整数不带小数点，半位数保留一位', () {
    expect(formatNumber(80), '80');
    expect(formatNumber(80.0), '80');
    expect(formatNumber(1.275), '1.3');
    expect(formatNumber(null), '');
  });
}
