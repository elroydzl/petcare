import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/pets/domain/senior_home_care.dart';
import 'package:petcare/features/pets/domain/senior_questionnaire.dart';

/// FUT-001 口径③④⑤：问卷条目、趋势判定、居家照护清单。
void main() {
  group('问卷条目按物种分两套', () {
    test('猫的关节问卷是 6 项（FMPI 思路）', () {
      final List<CheckInItem> items =
          checkInItems(kind: CheckInKind.joint, species: 'cat');
      expect(items, hasLength(6));
      expect(
        items.map((CheckInItem i) => i.key),
        containsAll(<String>[
          'jump_up',
          'jump_down',
          'stairs',
          'litter_box',
          'grooming',
          'play',
        ]),
      );
    });

    test('狗的关节问卷是 5 项（LOAD 思路）', () {
      final List<CheckInItem> items =
          checkInItems(kind: CheckInKind.joint, species: 'dog');
      expect(items, hasLength(5));
      expect(
        items.map((CheckInItem i) => i.key),
        containsAll(<String>[
          'walk_willing',
          'stairs',
          'rising',
          'lameness',
          'activity',
        ]),
      );
    });

    test('狗的认知问卷 6 类（DISHAA），猫 7 类（VISHDAAL）', () {
      expect(
        checkInItems(kind: CheckInKind.cognitive, species: 'dog'),
        hasLength(6),
      );
      final List<CheckInItem> catItems =
          checkInItems(kind: CheckInKind.cognitive, species: 'cat');
      expect(catItems, hasLength(7));
      expect(
        catItems.map((CheckInItem i) => i.key),
        contains('vocalization'),
        reason: '猫的 VISHDAAL 以叫声异常起头，狗没有这一项',
      );
    });

    test('异宠不给老年问卷（本次只做猫狗）', () {
      expect(
        checkInItems(kind: CheckInKind.joint, species: 'rabbit'),
        isEmpty,
      );
    });

    test('程度四档，正常为 0、做不到为 3', () {
      expect(CheckInLevel.normal.score, 0);
      expect(CheckInLevel.unable.score, 3);
      expect(CheckInLevel.fromScore(2), CheckInLevel.marked);
    });
  });

  group('趋势：只比最近两期，恶化到 2 项就建议就医', () {
    CheckInSession session(int atMs, Map<String, int> levels) =>
        CheckInSession(
          kind: CheckInKind.joint,
          takenAtMs: atMs,
          levels: levels,
        );

    test('两期恶化 2 项 → 建议就诊', () {
      final CheckInTrend t = computeCheckInTrend(<CheckInSession>[
        session(1000, <String, int>{'a': 0, 'b': 0, 'c': 0}),
        session(2000, <String, int>{'a': 2, 'b': 1, 'c': 0}),
      ]);
      expect(t.worsenedKeys, hasLength(2));
      expect(t.hasComparison, isTrue);
      expect(t.advice, contains('建议带去给兽医看一次'));
    });

    test('只恶化 1 项 → 下次复查提一句', () {
      final CheckInTrend t = computeCheckInTrend(<CheckInSession>[
        session(1000, <String, int>{'a': 0, 'b': 0}),
        session(2000, <String, int>{'a': 3, 'b': 0}),
      ]);
      expect(t.worsenedKeys, hasLength(1));
      expect(t.advice, contains('下次复查时提一句'));
    });

    test('有改善时不算恶化', () {
      final CheckInTrend t = computeCheckInTrend(<CheckInSession>[
        session(1000, <String, int>{'a': 3, 'b': 2}),
        session(2000, <String, int>{'a': 1, 'b': 0}),
      ]);
      expect(t.worsenedKeys, isEmpty);
      expect(t.improvedKeys, hasLength(2));
    });

    test('只有一期时不编趋势', () {
      final CheckInTrend t = computeCheckInTrend(<CheckInSession>[
        session(1000, <String, int>{'a': 3}),
      ]);
      expect(t.hasComparison, isFalse);
      expect(t.advice, isNull);
    });

    test('条目在两期之间增删不会崩（缺失的 key 跳过）', () {
      final CheckInTrend t = computeCheckInTrend(<CheckInSession>[
        session(1000, <String, int>{'a': 0}),
        session(2000, <String, int>{'a': 1, 'brand_new': 3}),
      ]);
      expect(t.worsenedKeys, <String>['a']);
    });
  });

  group('居家照护清单', () {
    test('猫狗各 10 条，含防滑与「别喂人药」', () {
      for (final String species in <String>['cat', 'dog']) {
        final List<HomeCareTip> tips = homeCareTipsFor(species);
        expect(tips, hasLength(10));
        expect(
          tips.map((HomeCareTip t) => t.key),
          containsAll(<String>['non_slip', 'no_human_painkiller']),
        );
        for (final HomeCareTip t in tips) {
          expect(t.detail, isNotEmpty, reason: '${t.key} 没有说明文字');
        }
      }
    });

    test('异宠拿到的只有通用条目（物种专属条目不外溢）', () {
      // 入口本身对异宠不开放（`isSeniorAtMonths` 只认猫狗），这里只保证
      // 就算被调到，也不会塞进猫狗专属的建议。
      final List<HomeCareTip> tips = homeCareTipsFor('rabbit');
      expect(tips, isNotEmpty);
      for (final HomeCareTip t in tips) {
        expect(t.species, isNull);
      }
    });

    test('被舍弃的 4 条候选留着说明，避免下次又被提出来', () {
      expect(kDroppedHomeCareCandidates, hasLength(4));
      for (final String reason in kDroppedHomeCareCandidates) {
        expect(reason, isNotEmpty);
      }
    });
  });
}
