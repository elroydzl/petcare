// FUT-001 老年管理的仓库层测试（2026-11-23 签收口径）。
//
// 守四条：
// 1. 计划只对老年宠物种，且四类齐全（体检/称重/关节问卷/认知问卷）；
// 2. ensurePlans 幂等 —— 反复进老年专区不会堆出一串重复提醒；
// 3. 问卷按「期次 × 条目」落行，读回来能拼成趋势；
// 4. 非老年宠物一条计划都不种（不打扰）。
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/pets/data/senior_repository.dart';
import 'package:petcare/features/pets/domain/senior_care_rules.dart';
import 'package:petcare/features/pets/domain/senior_questionnaire.dart';

void main() {
  late AppDatabase db;
  late SeniorRepository repo;

  /// 2026-11-23 10:00 固定「现在」，边界才好钉。
  final DateTime now = DateTime(2026, 11, 23, 10);

  setUp(() {
    db = AppDatabase.memory();
    repo = SeniorRepository(db);
  });

  tearDown(() => db.close());

  Future<void> seedPet({
    required String id,
    required String species,
    required DateTime birth,
    String? sizeTier,
  }) async {
    final int ms = now.millisecondsSinceEpoch;
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: id,
            name: id,
            species: species,
            birthDate: Value<int>(birth.millisecondsSinceEpoch),
            sizeTier: Value<String?>(sizeTier),
            createdAt: ms,
            updatedAt: ms,
          ),
        );
  }

  Future<void> seedWeight(String petId, int grams, int daysAgo) async {
    final int ms = now.millisecondsSinceEpoch;
    await db.into(db.weights).insert(
          WeightsCompanion.insert(
            id: '$petId-w-$daysAgo',
            petId: petId,
            grams: grams.toDouble(),
            measuredAt: now
                .subtract(Duration(days: daysAgo))
                .millisecondsSinceEpoch,
            createdAt: ms,
            updatedAt: ms,
          ),
        );
  }

  group('ensurePlans：四类计划只对老年宠物种', () {
    test('15 岁半的猫：种出 4 条，kind 与间隔正确', () async {
      await seedPet(
        id: 'oldcat',
        species: 'cat',
        birth: DateTime(2011, 5, 20),
      );
      final int created = await repo.ensurePlans('oldcat', now: now);
      expect(created, 4);

      final List<Plan> plans = await (db.select(
        db.plans,
      )..where(($PlansTable t) => t.petId.equals('oldcat'))).get();
      expect(plans, hasLength(4));
      final Map<String, Plan> byKind = <String, Plan>{
        for (final Plan p in plans) p.kind: p,
      };
      expect(byKind.keys, containsAll(<String>[
        SeniorPlanKind.checkup,
        SeniorPlanKind.weigh,
        SeniorPlanKind.jointCheckIn,
        SeniorPlanKind.cognitiveCheckIn,
      ]));
      // 15 岁半 → 体检加密到 4 个月
      expect(byKind[SeniorPlanKind.checkup]!.repeatRule, 'every:4m');
      expect(byKind[SeniorPlanKind.weigh]!.repeatRule, 'every:14d');
      expect(byKind[SeniorPlanKind.jointCheckIn]!.repeatRule, 'every:1m');
      expect(byKind[SeniorPlanKind.cognitiveCheckIn]!.repeatRule, 'every:6m');
    });

    test('第二次调用不再新增（幂等）', () async {
      await seedPet(
        id: 'oldcat2',
        species: 'cat',
        birth: DateTime(2011, 5, 20),
      );
      expect(await repo.ensurePlans('oldcat2', now: now), 4);
      expect(await repo.ensurePlans('oldcat2', now: now), 0);
    });

    test('3 岁的猫：一条都不种', () async {
      await seedPet(
        id: 'youngcat',
        species: 'cat',
        birth: DateTime(2023, 5, 20),
      );
      expect(await repo.ensurePlans('youngcat', now: now), 0);
      final List<Plan> plans = await db.select(db.plans).get();
      expect(plans, isEmpty);
    });

    test('老年狗按体型档判：中档 9 岁到线，8 岁不到', () async {
      await seedPet(
        id: 'middog',
        species: 'dog',
        birth: DateTime(2018, 11, 1),
        sizeTier: 'medium',
      );
      final SeniorSnapshot snap = await repo.load('middog', now: now);
      expect(snap.isSenior, isFalse, reason: '2018-11 到 2026-11 是 8 岁，中档要 9 岁才到线');

      await seedPet(
        id: 'middog2',
        species: 'dog',
        birth: DateTime(2017, 11, 1),
        sizeTier: 'medium',
      );
      expect((await repo.load('middog2', now: now)).isSenior, isTrue);
    });
  });

  group('问卷：按期次存条目级答案', () {
    test('保存一期 6 项 → 落 6 行，读回合成一期', () async {
      await seedPet(
        id: 'cat1',
        species: 'cat',
        birth: DateTime(2011, 5, 20),
      );
      final Map<String, int> levels = <String, int>{
        'jump_up': 2,
        'jump_down': 1,
        'stairs': 0,
        'litter_box': 0,
        'grooming': 0,
        'play': 3,
      };
      await repo.saveSession(
        petId: 'cat1',
        kind: CheckInKind.joint,
        levels: levels,
        takenAt: now,
      );

      final List<SeniorCheckIn> rows = await (db.select(
        db.seniorCheckIns,
      )..where(($SeniorCheckInsTable t) => t.petId.equals('cat1'))).get();
      expect(rows, hasLength(6));
      expect(rows.every((SeniorCheckIn r) => r.kind == 'joint'), isTrue);
      expect(
        rows.map((SeniorCheckIn r) => r.takenAt).toSet(),
        hasLength(1),
        reason: '一期共用一个 takenAt，靠它分组',
      );

      final CheckInSession? last = await repo.lastSession(
        'cat1',
        CheckInKind.joint,
      );
      expect(last, isNotNull);
      expect(last!.levels['jump_up'], 2);
      expect(last.abnormalCount, 3, reason: '2/1/3 三项不正常');
    });

    test('两期之间能算出恶化项', () async {
      await seedPet(
        id: 'cat2',
        species: 'cat',
        birth: DateTime(2011, 5, 20),
      );
      final DateTime first = now.subtract(const Duration(days: 40));
      await repo.saveSession(
        petId: 'cat2',
        kind: CheckInKind.joint,
        levels: <String, int>{'jump_up': 0, 'stairs': 0, 'play': 0},
        takenAt: first,
      );
      await repo.saveSession(
        petId: 'cat2',
        kind: CheckInKind.joint,
        levels: <String, int>{'jump_up': 2, 'stairs': 1, 'play': 0},
        takenAt: now,
      );
      final List<CheckInSession> sessions =
          await repo.sessions('cat2', CheckInKind.joint);
      expect(sessions, hasLength(2));
      final CheckInTrend trend = computeCheckInTrend(sessions);
      expect(trend.worsenedKeys, <String>['jump_up', 'stairs']);
      expect(trend.advice, contains('建议带去给兽医看一次'));
    });

    test('保存问卷会把对应计划标成已完成', () async {
      await seedPet(
        id: 'cat3',
        species: 'cat',
        birth: DateTime(2011, 5, 20),
      );
      await repo.ensurePlans('cat3', now: now);
      await repo.saveSession(
        petId: 'cat3',
        kind: CheckInKind.joint,
        levels: <String, int>{'jump_up': 0},
        takenAt: now,
      );
      final SeniorSnapshot snap = await repo.load('cat3', now: now);
      expect(snap.jointDue, isFalse, reason: '刚填过，不该再说本月没填');
      expect(snap.lastJoint, isNotNull);
    });

    test('异宠不种计划也不给问卷条目', () async {
      await seedPet(
        id: 'bunny',
        species: 'rabbit',
        birth: DateTime(2019, 1, 1),
      );
      final SeniorSnapshot snap = await repo.load('bunny', now: now);
      expect(snap.isSenior, isFalse);
      expect(await repo.ensurePlans('bunny', now: now), 0);
    });
  });

  group('体重变化进快照', () {
    test('6 条里最后两条 -5.7% → 出提醒，参考取「上次」', () async {
      await seedPet(
        id: 'cat4',
        species: 'cat',
        birth: DateTime(2011, 5, 20),
      );
      await seedWeight('cat4', 4200, 20);
      await seedWeight('cat4', 4250, 15);
      await seedWeight('cat4', 4300, 10);
      await seedWeight('cat4', 4400, 5);
      await seedWeight('cat4', 4150, 1);

      final SeniorSnapshot snap = await repo.load('cat4', now: now);
      expect(snap.weightChange.latestGrams, 4150);
      expect(snap.weightChange.referenceGrams, 4400);
      expect(snap.weightChange.level, WeightChangeLevel.notice);
      expect(snap.weightChange.text, contains('轻了 5.7%'));
    });

    test('只有一条体重时不报变化', () async {
      await seedPet(
        id: 'cat5',
        species: 'cat',
        birth: DateTime(2011, 5, 20),
      );
      await seedWeight('cat5', 4000, 3);
      final SeniorSnapshot snap = await repo.load('cat5', now: now);
      expect(snap.weightChange.level, WeightChangeLevel.none);
      expect(snap.weightChange.text, isNull);
    });
  });
}
