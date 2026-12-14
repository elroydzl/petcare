import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/dosing/domain/compute_feeding.dart';
import 'package:petcare/features/dosing/domain/feeding_display.dart';

void main() {
  FeedingResult catWithFood() => computeFeeding(
        species: EnergySpecies.cat,
        weightG: 5100,
        stage: LifeStage.adult,
        activity: ActivityLevel.proneToGain,
        neutered: true,
        mealsPerDay: 2,
        kcalPer100g: 412,
      );

  FeedingResult catNoFood() => computeFeeding(
        species: EnergySpecies.cat,
        weightG: 5100,
        stage: LifeStage.adult,
        activity: ActivityLevel.proneToGain,
        neutered: true,
        mealsPerDay: 2,
      );

  group('喂食单位切换', () {
    test('U1 默认按克：主显示 g，次显示 kcal，按钮写着换算为千卡', () {
      final FeedingDisplay d = buildFeedingDisplay(catWithFood());
      expect(d.unit, FeedUnit.gram);
      expect(d.primaryLabel, 'g / 天');
      expect(d.primaryLow.round(), 52);
      expect(d.primaryHigh.round(), 63);
      expect(d.toggleLabel, '换算为千卡');
      expect(d.toggleEnabled, isTrue);
      expect(d.secondaryLabel, contains('kcal'));
    });

    test('U2 切到千卡：主显示 kcal，次显示克数供核对', () {
      final FeedingDisplay d =
          buildFeedingDisplay(catWithFood(), preferredUnit: FeedUnit.kcal);
      expect(d.unit, FeedUnit.kcal);
      expect(d.primaryLabel, 'kcal / 天');
      expect(d.primaryLow.round(), 214);
      expect(d.primaryHigh.round(), 261);
      expect(d.toggleLabel, '换算为克');
      expect(d.secondaryLabel, contains('g / 天'));
    });

    test('U3 没有粮的热量时不能切到克：按钮禁用并解释原因', () {
      final FeedingDisplay d = buildFeedingDisplay(catNoFood());
      expect(d.unit, FeedUnit.kcal, reason: '算不出克数就只能显示千卡');
      expect(d.toggleEnabled, isFalse);
      expect(d.hint, contains('kcal/100g'));
    });

    test('U4 每餐克数在两种单位下都保留（喂的时候用的就是它）', () {
      final FeedingDisplay gram = buildFeedingDisplay(catWithFood());
      final FeedingDisplay kcal =
          buildFeedingDisplay(catWithFood(), preferredUnit: FeedUnit.kcal);
      expect(gram.perMealLow!.round(), 26);
      expect(kcal.perMealLow!.round(), 26);
      expect(kcal.perMealUnitLabel, 'g / 餐');
    });

    test('U5 目标千卡反推克数', () {
      expect(gramsForKcal(targetKcal: 200, kcalPer100g: 412)!.round(), 49);
      expect(gramsForKcal(targetKcal: 0, kcalPer100g: 412), isNull);
      expect(gramsForKcal(targetKcal: 200, kcalPer100g: 0), isNull);
    });

    test('U7 不同粮热量不同时，同样的千卡对应不同克数', () {
      final double highCal = gramsForKcal(targetKcal: 238, kcalPer100g: 412)!;
      final double lowCal = gramsForKcal(targetKcal: 238, kcalPer100g: 90)!;
      expect(highCal.round(), 58);
      expect(lowCal.round(), 264);
      expect(lowCal, greaterThan(highCal * 4));
    });
  });
}
