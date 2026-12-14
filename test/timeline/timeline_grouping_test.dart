import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/features/timeline/domain/timeline_entry.dart';

void main() {
  TimelineEntry e(String id, String kind, DateTime at, {int? cost}) {
    return TimelineEntry(
      id: id,
      kind: kind,
      title: 'T$id',
      occurredAt: at,
      costCents: cost,
    );
  }

  group('G 时间轴分组与筛选', () {
    test('G1 按月倒序分组，组内也倒序', () {
      final List<TimelineEntry> items = <TimelineEntry>[
        e('1', 'visit', DateTime(2026, 10, 3, 9, 15)),
        e('2', 'exam', DateTime(2026, 11, 2, 14, 20)),
        e('3', 'weight', DateTime(2026, 11, 1, 7, 10)),
        e('4', 'vaccine', DateTime(2026, 10, 13, 10, 30)),
      ];

      final List<MonthGroup> groups = groupByMonth(items);

      expect(groups.length, 2);
      expect(groups[0].label, '2026 年 11 月');
      expect(groups[0].entries.map((TimelineEntry x) => x.id).toList(),
          <String>['2', '3']);
      expect(groups[1].label, '2026 年 10 月');
      expect(groups[1].entries.map((TimelineEntry x) => x.id).toList(),
          <String>['4', '1']);
    });

    test('G2 跨年不会把 12 月和次年 1 月合成一组', () {
      final List<TimelineEntry> groups = <TimelineEntry>[
        e('a', 'visit', DateTime(2025, 12, 31, 23, 0)),
        e('b', 'visit', DateTime(2026, 1, 1, 1, 0)),
      ];
      final List<MonthGroup> out = groupByMonth(groups);
      expect(out.length, 2);
      expect(out[0].label, '2026 年 1 月');
      expect(out[1].label, '2025 年 12 月');
    });

    test('G3 类型筛选：空集合与 all 都表示不过滤', () {
      final List<TimelineEntry> items = <TimelineEntry>[
        e('1', 'visit', DateTime(2026, 11, 1)),
        e('2', 'weight', DateTime(2026, 11, 2)),
      ];
      expect(filterByKinds(items, <String>{}).length, 2);
      expect(filterByKinds(items, <String>{'all'}).length, 2);
      expect(
        filterByKinds(items, <String>{'weight'})
            .map((TimelineEntry x) => x.id)
            .toList(),
        <String>['2'],
      );
    });

    test('G4 出现过的类型按固定顺序排列，未知类型排在后面', () {
      final List<TimelineEntry> items = <TimelineEntry>[
        e('1', 'weight', DateTime(2026, 11, 1)),
        e('2', 'shedding_rate', DateTime(2026, 11, 2)),
        e('3', 'visit', DateTime(2026, 11, 3)),
      ];
      final List<String> kinds = availableKinds(items);
      // visit 在样式表里早于 weight
      expect(kinds, <String>['visit', 'weight', 'shedding_rate']);
    });

    test('G5 未知类型仍然显示，不静默丢弃', () {
      final TimelineEntry x = e('9', 'shedding_rate', DateTime(2026, 11, 1));
      expect(x.kindLabel, '其他');
      expect(x.style.tone, TimelineTone.neutral);
    });

    test('G6 费用文案：整数不带小数，非零补两位', () {
      expect(e('1', 'visit', DateTime(2026), cost: 52000).costText, '¥520');
      expect(e('2', 'visit', DateTime(2026), cost: 1250).costText, '¥12.50');
      expect(e('3', 'visit', DateTime(2026)).costText, '');
      expect(e('4', 'visit', DateTime(2026), cost: 0).hasCost, isFalse);
    });
  });
}
