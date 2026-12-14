import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/today/domain/today_cards.dart';

/// 指标与枚举值的显示名。
///
/// 这些函数存在的唯一理由：**界面上不能出现英文枚举**。
/// 曾经 `today_page.dart` 自己抄了一份映射，漏了 `companion`，
/// 于是真机上「陪伴」那条记录显示成 `companion · 15 分钟`。
/// 现在映射只有一份，用测试把它钉住。
void main() {
  group('metricLabelOf', () {
    test('常见指标都有中文名', () {
      expect(metricLabelOf('water'), '补水');
      expect(metricLabelOf('food'), '进食');
      expect(metricLabelOf('stool'), '排便');
      expect(metricLabelOf('weight'), '体重');
      expect(metricLabelOf('companion'), '陪伴');
      expect(metricLabelOf('medication'), '用药');
    });

    test('未知指标原样返回，不变成空字符串', () {
      // 宁可显示一个陌生的英文词，也不能显示空白让用户以为没记上。
      expect(metricLabelOf('shedding_rate'), 'shedding_rate');
    });

    test('全部注册的指标名都不是英文小写下划线形式', () {
      const List<String> keys = <String>[
        'weight',
        'medication',
        'food',
        'water',
        'stool',
        'urine',
        'companion',
        'feather',
        'uvb',
        'hay',
        'shedding',
        'teeth',
        'appetite',
        'vomit',
      ];
      for (final String k in keys) {
        final String label = metricLabelOf(k);
        expect(
          label,
          isNot(k),
          reason: '指标 $k 没有中文名，界面上会直接显示英文',
        );
      }
    });
  });

  group('enumLabelOf', () {
    test('陪伴项目走 playLabelOf', () {
      expect(enumLabelOf('companion', 'play'), '玩耍');
      expect(enumLabelOf('companion', 'walk'), '遛弯');
      expect(enumLabelOf('companion', 'groom'), '梳毛');
      expect(enumLabelOf('companion', 'train'), '训练');
      expect(enumLabelOf('companion', 'talk'), '陪说话');
    });

    test('排便性状有中文名', () {
      expect(enumLabelOf('stool', 'normal'), '正常');
      expect(enumLabelOf('stool', 'soft'), '偏软');
      expect(enumLabelOf('stool', 'diarrhea'), '拉稀');
    });

    test('羽毛状态有中文名', () {
      expect(enumLabelOf('feather', 'molting'), '换羽中');
    });

    test('食欲有中文名：报表里不能出现 good / poor', () {
      // 周报的食欲行是 `good 5 · poor 2` 直接印在真机截图上的，
      // 因为 enumLabelOf 当时只认得排便和羽毛两套映射。
      expect(enumLabelOf('appetite', 'good'), '良好');
      expect(enumLabelOf('appetite', 'fair'), '一般');
      expect(enumLabelOf('appetite', 'poor'), '较差');
      expect(enumLabelOf('appetite', 'none'), '拒食');
      for (final String v in <String>['good', 'fair', 'poor', 'none']) {
        expect(
          enumLabelOf('appetite', v),
          isNot(v),
          reason: '食欲枚举 $v 没有中文名，报表会直接显示英文',
        );
      }
    });

    test('认不出的枚举原样返回，不吞掉', () {
      expect(enumLabelOf('stool', 'weird'), 'weird');
      expect(enumLabelOf('appetite', 'weird'), 'weird');
    });
  });

  group('metricUnitOf', () {
    test('有单位的指标给单位', () {
      expect(metricUnitOf('water'), ' mL');
      expect(metricUnitOf('food'), ' g');
      expect(metricUnitOf('hay'), ' g');
      expect(metricUnitOf('uvb'), ' h');
      expect(metricUnitOf('companion'), ' 分钟');
    });

    test('计数类指标带「次」，没单位的返回空串', () {
      // 弹层预设按钮原来是「1」，没有量纲；统一到 metricUnitOf 后
      // 显示「1 次」，与首页卡片的「2 次」一致。
      expect(metricUnitOf('stool'), ' 次');
      expect(metricUnitOf('urine'), ' 次');
      expect(metricUnitOf('weight'), '');
      expect(metricUnitOf('medication'), '');
    });
  });
}
