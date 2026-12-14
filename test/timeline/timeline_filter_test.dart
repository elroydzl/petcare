import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/features/timeline/domain/timeline_entry.dart';

/// PRD P0-2：类型多选 + 时间范围（7/30/90/365/自定义）+ 关键词搜索。
///
/// 全是纯函数用例：筛选的坑都在边界上（含不含当天、大小写、三条件叠加），
/// 靠页面手点截图说不清这些，回归也贵。
void main() {
  final DateTime now = DateTime(2026, 11, 22, 15, 30);

  TimelineEntry entry({
    String id = 'e',
    String kind = 'visit',
    String title = '就诊',
    DateTime? at,
    String subtitle = '',
    String? detail,
    String? hospital,
    String? doctor,
  }) {
    return TimelineEntry(
      id: id,
      kind: kind,
      title: title,
      occurredAt: at ?? now,
      subtitle: subtitle,
      detail: detail,
      hospital: hospital,
      doctor: doctor,
    );
  }

  group('类型多选', () {
    final List<TimelineEntry> all = <TimelineEntry>[
      entry(id: 'v', kind: 'vaccine', title: '狂犬疫苗'),
      entry(id: 'w', kind: 'weight', title: '体重记录'),
      entry(id: 'm', kind: 'medication', title: '喂药'),
    ];

    test('F1 选两类，两类都在，第三类消失', () {
      final TimelineFilter f = TimelineFilter(
        kinds: <String>{'vaccine', 'weight'},
      );
      final List<TimelineEntry> out = f.apply(all, now: now);
      expect(out.map((TimelineEntry e) => e.id), <String>['v', 'w']);
    });

    test('F2 空集合与 all 都等于不过滤', () {
      expect(const TimelineFilter().apply(all, now: now).length, 3);
      expect(
        const TimelineFilter(kinds: <String>{'all'}).apply(all, now: now).length,
        3,
      );
    });

    test('F3 取消其中一个后只剩另一个', () {
      final TimelineFilter f = TimelineFilter(kinds: <String>{'weight'});
      expect(f.apply(all, now: now).single.id, 'w');
    });
  });

  group('时间范围', () {
    final List<TimelineEntry> all = <TimelineEntry>[
      entry(id: 'today', at: DateTime(2026, 11, 22, 9)),
      entry(id: 'd0', at: DateTime(2026, 11, 16)),
      entry(id: 'd1', at: DateTime(2026, 11, 15, 23, 59)),
      entry(id: 'old', at: DateTime(2025, 11, 1)),
    ];

    test('F4 近 7 天含今天往前数 6 天，第 7 天 23:59 已经在外', () {
      final TimelineFilter f = TimelineFilter(
        preset: TimelineRangePreset.days7,
      );
      final Set<String> ids = f
          .apply(all, now: now)
          .map((TimelineEntry e) => e.id)
          .toSet();
      expect(ids, <String>{'today', 'd0'});
    });

    test('F5 近 365 天不含去年的今天之前', () {
      final TimelineFilter f = TimelineFilter(
        preset: TimelineRangePreset.days365,
      );
      final Set<String> ids = f
          .apply(all, now: now)
          .map((TimelineEntry e) => e.id)
          .toSet();
      expect(ids.contains('old'), isFalse);
      expect(ids.contains('today'), isTrue);
    });

    test('F6 自定义范围含起止当天整天，次日 00:00 在外', () {
      final TimelineFilter f = TimelineFilter(
        preset: TimelineRangePreset.custom,
        customRange: DateTimeRange(
          start: DateTime(2026, 11, 15),
          end: DateTime(2026, 11, 16),
        ),
      );
      final Set<String> ids = f
          .apply(all, now: now)
          .map((TimelineEntry e) => e.id)
          .toSet();
      expect(ids, <String>{'d0', 'd1'});
      expect(
        f.matches(entry(at: DateTime(2026, 11, 17)), now),
        isFalse,
        reason: '结束日的次日已经不在窗口里',
      );
    });

    test('F7 全部时间不过滤', () {
      expect(
        const TimelineFilter(preset: TimelineRangePreset.all)
            .apply(all, now: now)
            .length,
        4,
      );
    });
  });

  group('关键词', () {
    final List<TimelineEntry> all = <TimelineEntry>[
      entry(id: 't', title: '年度体检'),
      entry(id: 'd', title: '复诊', detail: '血常规白细胞偏高'),
      entry(id: 'r', title: '洗澡', subtitle: '结果：一切正常'),
      entry(id: 'h', title: '拆线', hospital: '安安宠物医院'),
      entry(id: 'doc', title: '咨询', doctor: '王医生'),
      entry(id: 'none', title: '喂食'),
    ];

    test('F8 命中 title / detail / subtitle / hospital / doctor', () {
      expect(const TimelineFilter(query: '体检').apply(all, now: now).length, 1);
      expect(const TimelineFilter(query: '白细胞').apply(all, now: now).length, 1);
      expect(const TimelineFilter(query: '一切正常').apply(all, now: now).length, 1);
      expect(const TimelineFilter(query: '安安').apply(all, now: now).length, 1);
      expect(const TimelineFilter(query: '王医生').apply(all, now: now).length, 1);
    });

    test('F9 英文不区分大小写，首尾空格忽略', () {
      final List<TimelineEntry> ascii = <TimelineEntry>[
        entry(id: 'a', title: 'CBC 血检'),
      ];
      expect(
        const TimelineFilter(query: '  cbc ').apply(ascii, now: now).length,
        1,
      );
      expect(const TimelineFilter(query: 'CbC').apply(ascii, now: now).length, 1);
    });

    test('F10 空关键词不算筛选条件', () {
      expect(const TimelineFilter(query: '   ').apply(all, now: now).length, 6);
      expect(const TimelineFilter(query: '   ').isEmpty, isTrue);
    });
  });

  group('叠加', () {
    final List<TimelineEntry> all = <TimelineEntry>[
      entry(id: 'hit', kind: 'vaccine', title: '狂犬疫苗', at: DateTime(2026, 11, 20)),
      entry(id: 'wrongKind', kind: 'weight', title: '狂犬疫苗', at: DateTime(2026, 11, 20)),
      entry(id: 'tooOld', kind: 'vaccine', title: '狂犬疫苗', at: DateTime(2026, 1, 1)),
      entry(id: 'noKeyword', kind: 'vaccine', title: '洗牙', at: DateTime(2026, 11, 20)),
    ];

    test('F11 三个条件同时生效，只剩全中的那条', () {
      final TimelineFilter f = TimelineFilter(
        kinds: <String>{'vaccine'},
        preset: TimelineRangePreset.days30,
        query: '疫苗',
      );
      expect(f.apply(all, now: now).single.id, 'hit');
    });

    test('F12 无命中返回空表而不是原表', () {
      final TimelineFilter f = TimelineFilter(query: '不存在的词');
      expect(f.apply(all, now: now), isEmpty);
    });

    test('F13 isEmpty 只在三个条件都空时为真', () {
      expect(const TimelineFilter().isEmpty, isTrue);
      expect(const TimelineFilter(query: 'x').isEmpty, isFalse);
      expect(
        const TimelineFilter(preset: TimelineRangePreset.days7).isEmpty,
        isFalse,
      );
      expect(const TimelineFilter(kinds: <String>{'vaccine'}).isEmpty, isFalse);
    });
  });
}
