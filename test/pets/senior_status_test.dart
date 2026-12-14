// FUT-001（老年宠物健康管理）触发条件的回归。
//
// 这里守的是「什么时候算老」：阈值来自 PRD §10 A2 的体型分档，
// 而档位是自动推算的（品种表 → 体重 → 无）。任何一环缺数据就**不判老** ——
// 给年轻犬贴上「老年」比漏标更糟，用户会据此改变喂养与就医决策。
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/pets/data/pet_repository.dart';
import 'package:petcare/features/pets/domain/senior_status.dart';

int _ms(DateTime t) => t.millisecondsSinceEpoch;

void main() {
  final DateTime now = DateTime(2026, 11, 22);

  group('F1 犬按体型档阈值判定', () {
    test('大型犬 7 岁整 → 老年；差一个月不算', () {
      expect(
        isSeniorPet(
          species: 'dog',
          sizeTier: 'large',
          birthDateMs: _ms(DateTime(2019, 11, 22)),
          now: now,
        ),
        isTrue,
      );
      expect(
        isSeniorPet(
          species: 'dog',
          sizeTier: 'large',
          birthDateMs: _ms(DateTime(2019, 12, 22)),
          now: now,
        ),
        isFalse,
      );
    });

    test('同一只狗换档位，结论跟着变（超小 11 岁才算老）', () {
      final int birth = _ms(DateTime(2017, 11, 22)); // 9 岁
      expect(
        isSeniorPet(
          species: 'dog',
          sizeTier: 'large',
          birthDateMs: birth,
          now: now,
        ),
        isTrue,
      );
      expect(
        isSeniorPet(
          species: 'dog',
          sizeTier: 'tiny',
          birthDateMs: birth,
          now: now,
        ),
        isFalse,
      );
    });

    test('生日当天未到日号时按上一整月算（不许提前判老）', () {
      // 2019-10-25 出生 → 2026-11-22 满 7 岁 28 天；换成 2019-11-25 出生，
      // 到 2026-11-22 只差 3 天没满 7 周岁，月份要减 1。
      expect(
        isSeniorPet(
          species: 'dog',
          sizeTier: 'large',
          birthDateMs: _ms(DateTime(2019, 11, 25)),
          now: now,
        ),
        isFalse,
      );
      expect(
        isSeniorPet(
          species: 'dog',
          sizeTier: 'large',
          birthDateMs: _ms(DateTime(2019, 11, 22)),
          now: now,
        ),
        isTrue,
      );
    });
  });

  group('F2 猫统一 10 岁，不跟体型档走', () {
    test('猫 10 岁 1 月 → 老年，无论档位是 tiny 还是 giant', () {
      for (final String tier in <String>['tiny', 'giant']) {
        expect(
          isSeniorPet(
            species: 'cat',
            sizeTier: tier,
            birthDateMs: _ms(DateTime(2016, 10, 1)),
            now: now,
          ),
          isTrue,
        );
      }
    });

    test('猫 9 岁 11 月 → 还不是', () {
      expect(
        isSeniorPet(
          species: 'cat',
          sizeTier: 'small',
          birthDateMs: _ms(DateTime(2016, 12, 1)),
          now: now,
        ),
        isFalse,
      );
    });
  });

  group('F3 数据不全时一律不判老', () {
    test('无生日', () {
      expect(
        isSeniorPet(species: 'dog', sizeTier: 'large', now: now),
        isFalse,
      );
    });

    test('犬无档位（品种表没覆盖、也没体重）', () {
      expect(
        isSeniorPet(
          species: 'dog',
          birthDateMs: _ms(DateTime(2010, 1, 1)),
          now: now,
        ),
        isFalse,
      );
    });

    test('异宠（兔）即使高龄也不判老', () {
      expect(
        isSeniorPet(
          species: 'rabbit',
          sizeTier: 'small',
          birthDateMs: _ms(DateTime(2015, 1, 1)),
          now: now,
        ),
        isFalse,
      );
    });

    test('档位字符串不认识（脏数据）不猜', () {
      expect(
        isSeniorPet(
          species: 'dog',
          sizeTier: 'huge',
          birthDateMs: _ms(DateTime(2010, 1, 1)),
          now: now,
        ),
        isFalse,
      );
    });
  });

  group('F4 文案', () {
    test('标识只有一个词，两处界面共用', () {
      expect(seniorBadgeLabel, '老年');
    });

    test('提示正文给出方向但不编体重/频次数字', () {
      final String hint = seniorCareHint('Mimi');
      expect(hint, contains('Mimi'));
      expect(hint, contains('老年期'));
      expect(hint, contains('体检'));
      // PRD 没给频次数字，这里就不许出现「每 6 个月」「每年 2 次」这类自创口径。
      expect(hint.contains('个月'), isFalse);
      expect(hint.contains('每年'), isFalse);
    });
  });

  group('F5 档案卡片接上老年标识', () {
    test('老猫的卡片 isSenior 为真，年轻猫为假', () async {
      final AppDatabase db = AppDatabase.memory();
      final int nowMs = now.millisecondsSinceEpoch;
      await db.into(db.pets).insert(
        PetsCompanion.insert(
          id: 'pet-old',
          name: '老猫',
          species: 'cat',
          birthDate: Value(_ms(DateTime(2014, 3, 1))),
          sizeTier: const Value('small'),
          createdAt: nowMs,
          updatedAt: nowMs,
        ),
      );
      await db.into(db.pets).insert(
        PetsCompanion.insert(
          id: 'pet-young',
          name: '小猫',
          species: 'cat',
          birthDate: Value(_ms(DateTime(2025, 3, 1))),
          sizeTier: const Value('small'),
          createdAt: nowMs + 1,
          updatedAt: nowMs + 1,
        ),
      );

      // loadCards 内部取 DateTime.now()，所以这里用真实时间也能成立的生日：
      // 2014 年的猫到 2026 年一定超过 10 岁，2025 年的猫一定不到。
      final List<PetCardData> cards = await PetRepository(db).loadCards();
      final Map<String, bool> byName = <String, bool>{
        for (final PetCardData c in cards) c.pet.name: c.isSenior,
      };
      expect(byName['老猫'], isTrue);
      expect(byName['小猫'], isFalse);
      await db.close();
    });
  });
}
