import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/pets/domain/breeds.dart';

/// 品种清单与匹配规则。
///
/// 这里测的是「用户已经存下来的品种，能不能被正确认成清单里的哪一项」。
/// 认错了的后果不是崩溃，而是用户打开表单发现自己填的品种被换掉了 —— 属于
/// 数据层面的静默篡改，比崩溃更难被发现，所以值得逐条钉住。
void main() {
  group('breedOptionsFor', () {
    test('猫狗都有清单', () {
      expect(breedOptionsFor('cat'), isNotEmpty);
      expect(breedOptionsFor('dog'), isNotEmpty);
      expect(breedOptionsFor('cat'), contains('布偶猫'));
    });

    test('未知物种返回空列表，不抛', () {
      expect(breedOptionsFor('dragon'), isEmpty);
      expect(breedOptionsFor(''), isEmpty);
    });

    test('清单内没有重复项', () {
      for (final MapEntry<String, List<String>> e in kBreedsBySpecies.entries) {
        expect(
          e.value.toSet().length,
          e.value.length,
          reason: '${e.key} 的清单里有重复项',
        );
      }
    });
  });

  group('matchBreed 精确匹配', () {
    test('完全相等直接命中', () {
      expect(matchBreed('cat', '布偶猫'), '布偶猫');
      expect(matchBreed('dog', '柯基'), '柯基');
    });

    test('空值与 null 返回 null', () {
      expect(matchBreed('cat', null), isNull);
      expect(matchBreed('cat', ''), isNull);
      expect(matchBreed('cat', '   '), isNull);
    });
  });

  group('matchBreed 模糊匹配', () {
    test('存量包含清单项时取最长的那个', () {
      // 「英国短毛猫（蓝白）」既包含「英国短毛猫」也包含「猫」，必须选长的。
      expect(matchBreed('cat', '英国短毛猫（蓝白）'), '英国短毛猫');
    });

    test('清单项包含存量时取最短的那个', () {
      // 用户只写了「金渐」，清单里「金渐层」包含它。
      expect(matchBreed('cat', '金渐'), '金渐层');
    });

    test('长度不足 2 的值不去反查，避免「猫」命中一堆', () {
      expect(matchBreed('cat', '猫'), isNull);
    });

    test('物种对不上时返回 null，不跨物种乱认', () {
      // 布偶猫是猫的清单项，拿狗去问就不该命中。
      expect(matchBreed('dog', '布偶猫'), isNull);
    });

    test('认不出来就返回 null，交给「其他」', () {
      expect(matchBreed('cat', '美短加白特别版'), isNull);
    });
  });
}
