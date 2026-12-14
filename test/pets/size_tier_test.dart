// 体型档（PRD §10 A2，业主 2026-11-22 拍板）的领域与仓库层测试。
//
// 这里要守的底线有三条：
// 1. 档位只由品种表或体重推算，**没有用户手选入口**（所以没有任何 setter 可测）；
// 2. 表外品种/混血按最近一次体重定档，两者都没有就留空 —— 不允许猜；
// 3. 老年阈值按档位走，犬 6–11 岁、猫统一 10 岁，异宠不做。
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/pets/data/breed_size_tiers.dart';
import 'package:petcare/features/pets/data/pet_repository.dart';
import 'package:petcare/features/pets/domain/size_tier.dart';

void main() {
  group('品种表数据（内置，来自 BREED-SIZE-TIERS.md v1.0）', () {
    test('覆盖量：犬 80、猫 28，且每条都有档位与体重区间的一端', () {
      expect(kDogBreedSizeTiers.length, 80);
      expect(kCatBreedSizeTiers.length, 28);
      for (final BreedSizeEntry e in <BreedSizeEntry>[
        ...kDogBreedSizeTiers,
        ...kCatBreedSizeTiers,
      ]) {
        expect(e.en, isNotEmpty);
        expect(e.zh, isNotEmpty);
        expect(
          e.minKg != null || e.maxKg != null,
          isTrue,
          reason: '${e.zh} 两端都空，说明解析漏了体重区间',
        );
      }
    });

    test('阿拉斯加雪橇犬归大档（业主举的例子）', () {
      final BreedSizeEntry? hit = findBreedSizeEntry(
        species: 'dog',
        breed: '阿拉斯加雪橇犬',
      );
      expect(hit, isNotNull);
      expect(hit!.tier, SizeTier.large);
    });

    test('英文名、中文名、带「犬」后缀、全小写都能命中', () {
      for (final String breed in <String>[
        'Labrador Retriever',
        'labrador retriever',
        '拉布拉多寻回犬',
        '拉布拉多',
      ]) {
        final BreedSizeEntry? hit = findBreedSizeEntry(
          species: 'dog',
          breed: breed,
        );
        expect(hit?.tier, SizeTier.large, reason: '「$breed」没命中拉布拉多');
      }
    });

    test('吉娃娃只给上限也归超小档', () {
      expect(
        findBreedSizeEntry(species: 'dog', breed: 'Chihuahua')?.tier,
        SizeTier.tiny,
      );
    });

    test('猫表能命中（缅因猫），但猫不按档做老年判定', () {
      final BreedSizeEntry? hit = findBreedSizeEntry(
        species: 'cat',
        breed: '缅因猫',
      );
      expect(hit, isNotNull);
      expect(seniorThresholdMonths(species: 'cat', tier: hit!.tier), 120);
    });

    test('物种错配不跨表命中：拿犬的品种去查猫表', () {
      expect(findBreedSizeEntry(species: 'cat', breed: 'Labrador Retriever'), isNull);
    });

    test('非犬猫物种不做档位（裁决③：先只做猫狗）', () {
      expect(findBreedSizeEntry(species: 'rabbit', breed: '垂耳兔'), isNull);
      expect(
        resolveSizeTier(species: 'rabbit', breed: '垂耳兔', latestWeightKg: 2),
        isNull,
      );
    });
  });

  group('公斤边界（左闭右开，PRD §10 A2）', () {
    test('四个边界各有唯一解', () {
      expect(tierForWeightKg(4.99), SizeTier.tiny);
      expect(tierForWeightKg(5), SizeTier.small);
      expect(tierForWeightKg(9.99), SizeTier.small);
      expect(tierForWeightKg(10), SizeTier.medium);
      expect(tierForWeightKg(24.99), SizeTier.medium);
      expect(tierForWeightKg(25), SizeTier.large);
      expect(tierForWeightKg(39.99), SizeTier.large);
      expect(tierForWeightKg(40), SizeTier.giant);
      expect(tierForWeightKg(86.2), SizeTier.giant);
    });

    test('非法体重一律不推档：0 / 负数 / NaN 不许被当成「超小」', () {
      expect(tierForWeightKg(null), isNull);
      expect(tierForWeightKg(0), isNull);
      expect(tierForWeightKg(-3), isNull);
      expect(tierForWeightKg(double.nan), isNull);
    });
  });

  group('兜底规则（源文件 §5.2，命中即止）', () {
    test('表内品种优先于体重：拉布拉多 6 kg 仍是大档', () {
      expect(
        resolveSizeTier(
          species: 'dog',
          breed: '拉布拉多寻回犬',
          latestWeightKg: 6,
        ),
        SizeTier.large,
        reason: '品种表是权威档位，体重只给表外品种用',
      );
    });

    test('表外品种 / 混血按体重定档', () {
      expect(
        resolveSizeTier(species: 'dog', breed: '中华田园犬', latestWeightKg: 30),
        SizeTier.large,
      );
      expect(
        resolveSizeTier(species: 'dog', breed: '混血', latestWeightKg: 12),
        SizeTier.medium,
      );
    });

    test('表外且无体重 → null（功能降级，不猜）', () {
      expect(resolveSizeTier(species: 'dog', breed: '混血'), isNull);
      expect(resolveSizeTier(species: 'dog'), isNull);
    });
  });

  group('老年阈值（PRD §10 A2）', () {
    test('犬按档：超小 11 / 小 10 / 中 9 / 大 7 / 巨型 6 岁', () {
      expect(seniorThresholdMonths(species: 'dog', tier: SizeTier.tiny), 132);
      expect(seniorThresholdMonths(species: 'dog', tier: SizeTier.small), 120);
      expect(seniorThresholdMonths(species: 'dog', tier: SizeTier.medium), 108);
      expect(seniorThresholdMonths(species: 'dog', tier: SizeTier.large), 84);
      expect(seniorThresholdMonths(species: 'dog', tier: SizeTier.giant), 72);
    });

    test('猫统一 120 个月（>10 岁），与档位无关', () {
      expect(seniorThresholdMonths(species: 'cat'), 120);
      expect(
        seniorThresholdMonths(species: 'cat', tier: SizeTier.tiny),
        120,
      );
    });

    test('犬没有档位 / 异宠 → null（不做老年判定）', () {
      expect(seniorThresholdMonths(species: 'dog'), isNull);
      expect(seniorThresholdMonths(species: 'rabbit'), isNull);
    });
  });

  group('仓库层：建档自动填档、记体重后补档、老档案回填', () {
    late AppDatabase db;
    late PetRepository repo;

    setUp(() {
      db = AppDatabase.memory();
      repo = PetRepository(db);
    });

    tearDown(() async {
      await db.close();
    });

    test('S1 建档按品种自动填档，且没有手选入口', () async {
      final String id = await repo.addPet(
        name: '大毛',
        species: 'dog',
        breed: '阿拉斯加雪橇犬',
      );
      final Pet pet =
          await (db.select(db.pets)..where(($PetsTable t) => t.id.equals(id)))
              .getSingle();
      expect(pet.sizeTier, 'large');
    });

    test('S2 表外品种建档先留空，第一条体重进来后补上', () async {
      final String id = await repo.addPet(
        name: '小土',
        species: 'dog',
        breed: '中华田园犬',
      );
      Pet pet =
          await (db.select(db.pets)..where(($PetsTable t) => t.id.equals(id)))
              .getSingle();
      expect(pet.sizeTier, isNull, reason: '没有品种命中也没有体重，只能留空');

      await repo.addWeight(petId: id, grams: 30000);
      pet =
          await (db.select(db.pets)..where(($PetsTable t) => t.id.equals(id)))
              .getSingle();
      expect(pet.sizeTier, 'large');
    });

    test('S3 改档案把品种改掉，档位跟着重算', () async {
      final String id = await repo.addPet(
        name: '豆豆',
        species: 'dog',
        breed: '吉娃娃',
      );
      await repo.updatePet(petId: id, name: '豆豆', species: 'dog', breed: '大丹犬', neutered: false);
      final Pet pet =
          await (db.select(db.pets)..where(($PetsTable t) => t.id.equals(id)))
              .getSingle();
      expect(pet.sizeTier, 'giant');
    });

    test('S4 老档案回填：品种命中优先，其次体重，两者都无保持 NULL', () async {
      // 模拟 v6 老库：三行 size_tier 全是 NULL。
      final int now = DateTime.now().millisecondsSinceEpoch;
      for (final (String id, String breed) in <(String, String)>[
        ('old-1', '金毛寻回犬'), // 品种可命中
        ('old-2', '混血'), // 只能靠体重
        ('old-3', '混血'), // 都没有 → 不动
      ]) {
        await db.into(db.pets).insert(
              PetsCompanion.insert(
                id: id,
                name: id,
                species: 'dog',
                breed: Value(breed),
                createdAt: now,
                updatedAt: now,
              ),
            );
      }
      await db.into(db.weights).insert(
            WeightsCompanion.insert(
              id: 'w-old-2',
              petId: 'old-2',
              grams: 15000,
              measuredAt: now,
              createdAt: now,
              updatedAt: now,
            ),
          );

      final int filled = await repo.backfillSizeTiers();
      expect(filled, 2, reason: 'old-1 按品种、old-2 按体重，old-3 没有依据');

      Future<String?> tierOf(String id) async {
        final Pet p =
            await (db.select(db.pets)..where(($PetsTable t) => t.id.equals(id)))
                .getSingle();
        return p.sizeTier;
      }

      expect(await tierOf('old-1'), 'large');
      expect(await tierOf('old-2'), 'medium');
      expect(await tierOf('old-3'), isNull);
    });

    test('S5 回填幂等：第二次跑不再写库，也不会把 rev 白推高', () async {
      final int now = DateTime.now().millisecondsSinceEpoch;
      await db.into(db.pets).insert(
            PetsCompanion.insert(
              id: 'idem-1',
              name: 'idem',
              species: 'dog',
              breed: const Value('金毛寻回犬'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      expect(await repo.backfillSizeTiers(), 1);
      final int revAfterFirst = (await (db.select(db.pets)
                    ..where(($PetsTable t) => t.id.equals('idem-1')))
                  .getSingle())
              .rev;
      expect(await repo.backfillSizeTiers(), 0);
      final int revAfterSecond = (await (db.select(db.pets)
                    ..where(($PetsTable t) => t.id.equals('idem-1')))
                  .getSingle())
              .rev;
      expect(revAfterSecond, revAfterFirst);
    });
  });
}
