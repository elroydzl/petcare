import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/today/domain/today_cards.dart';

/// 首页体重卡的值。
///
/// 真机上发现：第一次称重后，体重卡是空白的（只有标题和「+」），而上面的体重条
/// 明明写着 4.8 kg。原因是卡片优先显示"较上次变化"，而第一次没有上一次，变化量
/// 算出来是空串，就什么都没画。空白卡片比显示绝对值更糟 —— 用户会以为数据没存。
void main() {
  TodayCard weightCard({
    required double? latestGrams,
    double? previousGrams,
    String weightText = '',
    String? weightCaption,
  }) {
    final List<TodayCard> cards = buildTodayCards(
      metricKeys: const <String>['weight'],
      todayLogs: const <DayLogPoint>[],
      latestWeightGrams: latestGrams,
      weightText: weightText,
      weightSpark: const <double>[],
      isWeightUnitGram: false,
      weightDeltaText: latestGrams == null
          ? null
          : weightDeltaText(
              previousGrams: previousGrams,
              currentGrams: latestGrams,
              useGram: false,
            ),
      weightCaption: weightCaption,
    );
    return cards.single;
  }

  test('P1 第一次称重：没有上一次就显示绝对值，不留空白', () {
    final TodayCard c = weightCard(
      latestGrams: 4800,
      weightText: '4.80 kg',
    );
    expect(c.value, '4.80 kg', reason: '空白卡片会让用户以为没存进去');
    expect(c.isMissingData, isFalse);
    expect(c.caption, '第一次称重');
  });

  test('P2 有两次记录：显示变化量而不是绝对值', () {
    final TodayCard c = weightCard(
      latestGrams: 4800,
      previousGrams: 4900,
      weightText: '4.80 kg',
      weightCaption: '上次 4.90 kg',
    );
    // 2026-11-29 PDF-04：全站 kg 统一两位小数。4800 与 4900 差 100 g，按
    // 阈值走 kg 档，于是「−0.1 kg」变「−0.10 kg」—— 首页、体重页、报告一致。
    expect(c.value, '−0.10 kg');
    expect(c.caption, '上次 4.90 kg');
  });

  test('P3 两次一样重：说「与上次持平」，不是空白', () {
    final TodayCard c = weightCard(
      latestGrams: 4800,
      previousGrams: 4800,
      weightText: '4.80 kg',
    );
    expect(c.value, '与上次持平');
  });

  test('P4 完全没有体重记录：仍是"未记录"', () {
    final TodayCard c = weightCard(latestGrams: null);
    expect(c.isMissingData, isTrue);
    expect(c.value, isEmpty);
  });
}
