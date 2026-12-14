import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/pdf_export/domain/health_summary_view.dart';
import 'package:petcare/features/pdf_export/domain/pet_report_data.dart';

/// 健康档案摘要的派生口径（纯函数）。
///
/// 这些数字会直接印在给兽医看的纸上，所以每条口径都要有测试钉住：
/// 完成率怎么算、续药什么时候算急、下次体检从哪天起算。
void main() {
  final DateTime now = DateTime(2026, 11, 23, 10, 30);

  /// 处方：从 [start] 起、每天 [timesPerDay] 次，[end] 截止（null = 无上限）。
  ReportPrescription rx({
    String drug = '阿莫西林',
    int timesPerDay = 2,
    required DateTime start,
    DateTime? end,
  }) {
    return ReportPrescription(
      drugName: drug,
      doseBasisLabel: '每次',
      timesPerDay: timesPerDay,
      strengthText: '50 mg/片',
      startAt: start,
      endAt: end,
    );
  }

  ReportMedicationDose dose(
    DateTime at, {
    bool skipped = false,
    bool extra = false,
    String name = '阿莫西林',
  }) {
    return ReportMedicationDose(
      medicationName: name,
      givenAt: at,
      actualMg: 50,
      skipped: skipped,
      isExtra: extra,
    );
  }

  group('用药完成率', () {
    test('V1 30 天每天 2 次、给了 48 条 → 80%', () {
      final MedAdherence a = computeAdherence(
        prescriptions: <ReportPrescription>[
          rx(start: DateTime(2026, 10, 25), end: DateTime(2026, 11, 23)),
        ],
        doses: <ReportMedicationDose>[
          for (int i = 0; i < 48; i++) dose(DateTime(2026, 11, 1, 8)),
        ],
        now: now,
      );
      // 10-25..11-23 含首尾 = 30 天 × 2 次 = 60。
      expect(a.planned, 60);
      expect(a.given, 48);
      expect((a.rate! * 100).round(), 80);
      expect(a.text, '48 / 60 次 · 80%');
      expect(a.needsAttention, isFalse); // 80% 不算触发
    });

    test('V2 跳过与额外给药都不计入完成率', () {
      final MedAdherence a = computeAdherence(
        prescriptions: <ReportPrescription>[
          rx(start: DateTime(2026, 11, 20), end: DateTime(2026, 11, 23)),
        ],
        doses: <ReportMedicationDose>[
          dose(DateTime(2026, 11, 22, 8)),
          dose(DateTime(2026, 11, 22, 20), skipped: true),
          dose(DateTime(2026, 11, 23, 9), extra: true),
        ],
        now: now,
      );
      expect(a.given, 1);
      expect(a.planned, 8);
    });

    test('V3 没有处方时不是 0%，是「暂无用药计划」', () {
      final MedAdherence a = computeAdherence(
        prescriptions: const <ReportPrescription>[],
        doses: const <ReportMedicationDose>[],
        now: now,
      );
      expect(a.hasPrescription, isFalse);
      expect(a.rate, isNull);
      expect(a.text, '暂无用药计划');
    });

    test('V4 完成率 < 80% 触发提醒标记', () {
      final MedAdherence a = computeAdherence(
        prescriptions: <ReportPrescription>[
          rx(start: DateTime(2026, 11, 20), end: DateTime(2026, 11, 23)),
        ],
        doses: <ReportMedicationDose>[dose(DateTime(2026, 11, 22, 8))],
        now: now,
      );
      expect(a.needsAttention, isTrue);
    });

    test('V5 处方只与窗口部分重叠时按重叠天数算', () {
      final MedAdherence a = computeAdherence(
        prescriptions: <ReportPrescription>[
          rx(start: DateTime(2026, 11, 13), end: DateTime(2026, 11, 18)), // 6 天
        ],
        doses: const <ReportMedicationDose>[],
        now: now,
      );
      expect(a.planned, 12);
      expect(a.given, 0);
      expect(a.rate, 0);
    });
  });

  group('续药与补货', () {
    test('V6 处方 3 天后到期 → 急；20 天后到期 → 不列', () {
      final List<RenewalItem> items = computeRenewals(
        prescriptions: <ReportPrescription>[
          rx(drug: '阿莫西林', start: DateTime(2026, 11, 1), end: DateTime(2026, 11, 26)),
          rx(drug: '泼尼松龙', start: DateTime(2026, 11, 1), end: DateTime(2026, 12, 13)),
        ],
        supplies: const <ReportSupply>[],
        now: now,
      );
      expect(items.length, 1);
      expect(items.first.label, '续药');
      expect(items.first.detail, contains('阿莫西林'));
      expect(items.first.detail, contains('3 天后'));
      expect(items.first.urgent, isTrue);
    });

    test('V7 已过期的处方单独提示且排在最前', () {
      final List<RenewalItem> items = computeRenewals(
        prescriptions: <ReportPrescription>[
          rx(drug: '已过期的药', start: DateTime(2026, 10, 1), end: DateTime(2026, 11, 10)),
        ],
        supplies: const <ReportSupply>[],
        now: now,
      );
      expect(items.single.detail, contains('已于 2026-11-10 到期'));
      expect(items.single.urgent, isTrue);
    });

    test('V8 用品按日均用量推算：8 天不算紧急、2 天算紧急', () {
      final List<RenewalItem> items = computeRenewals(
        prescriptions: const <ReportPrescription>[],
        supplies: <ReportSupply>[
          const ReportSupply(
            name: '豆腐砂',
            category: '清洁',
            remainingUnits: 2,
            unitName: '袋',
            usagePerDay: 0.25,
          ),
          const ReportSupply(
            name: '湿粮',
            category: '食品',
            remainingUnits: 0.5,
            unitName: '盒',
            usagePerDay: 0.25,
          ),
        ],
        now: now,
      );
      expect(items.length, 2);
      expect(items.first.urgent, isTrue); // 湿粮 2 天
      expect(items.first.detail, contains('湿粮'));
      expect(items.last.urgent, isFalse); // 豆腐砂 8 天
      expect(items.last.detail, contains('还能用 8 天'));
    });

    test('V9 没有日均用量时不算（不猜）', () {
      final List<RenewalItem> items = computeRenewals(
        prescriptions: const <ReportPrescription>[],
        supplies: const <ReportSupply>[
          ReportSupply(name: '玩具', category: '其它', remainingUnits: 1),
        ],
        now: now,
      );
      expect(items, isEmpty);
    });
  });

  group('日常指标近况', () {
    test('V10 数值型取均值并保留单位，条数如实写', () {
      final List<MetricAverage> out = computeDailyAverages(
        logs: <ReportDailyLog>[
          ReportDailyLog(
            metricLabel: '补水',
            occurredAt: DateTime(2026, 11, 22),
            valueText: '120 mL',
          ),
          ReportDailyLog(
            metricLabel: '补水',
            occurredAt: DateTime(2026, 11, 23),
            valueText: '150 mL',
          ),
        ],
        now: now,
      );
      expect(out.single.label, '补水');
      expect(out.single.valueText, '135 mL（7 天 2 条均值）');
      expect(out.single.count, 2);
    });

    test('V11 枚举型取最常见值', () {
      final List<MetricAverage> out = computeDailyAverages(
        logs: <ReportDailyLog>[
          ReportDailyLog(
            metricLabel: '排便',
            occurredAt: DateTime(2026, 11, 22),
            valueText: '偏软',
          ),
          ReportDailyLog(
            metricLabel: '排便',
            occurredAt: DateTime(2026, 11, 22),
            valueText: '偏软',
          ),
          ReportDailyLog(
            metricLabel: '排便',
            occurredAt: DateTime(2026, 11, 23),
            valueText: '正常',
          ),
        ],
        now: now,
      );
      expect(out.single.valueText, '偏软（最常见，7 天 3 条）');
    });

    test('V12 窗口外的记录不参与（7 天前的数据不外溢到近况）', () {
      final List<MetricAverage> out = computeDailyAverages(
        logs: <ReportDailyLog>[
          ReportDailyLog(
            metricLabel: '补水',
            occurredAt: DateTime(2026, 11, 1),
            valueText: '999 mL',
          ),
        ],
        now: now,
      );
      expect(out, isEmpty);
    });
  });

  group('体重趋势', () {
    ReportWeightPoint w(int y, int m, int d, double grams) =>
        ReportWeightPoint(measuredAt: DateTime(y, m, d), grams: grams);

    test('V13 两次测量 -5.68% → 提示档', () {
      final WeightTrend t = computeWeightTrend(<ReportWeightPoint>[
        w(2026, 11, 1, 4400),
        w(2026, 11, 20, 4150),
      ]);
      expect(t.level, WeightTrendLevel.notice);
      expect(t.changeText, contains('-5.7%'));
      expect(t.changeText, contains('超过 5%'));
    });

    test('V14 -12% → 强提示档；+3% → 无提示', () {
      expect(
        computeWeightTrend(<ReportWeightPoint>[
          w(2026, 11, 1, 5000),
          w(2026, 11, 20, 4400),
        ]).level,
        WeightTrendLevel.strong,
      );
      expect(
        computeWeightTrend(<ReportWeightPoint>[
          w(2026, 11, 1, 4400),
          w(2026, 11, 20, 4532),
        ]).level,
        WeightTrendLevel.none,
      );
    });

    test('V15 只有一个点：不算变化，但仍要画图', () {
      final WeightTrend t = computeWeightTrend(<ReportWeightPoint>[
        w(2026, 11, 20, 4150),
      ]);
      expect(t.changePercent, isNull);
      expect(t.changeText, '不足两次测量');
      expect(t.points.length, 1);
      expect(t.spanText, contains('1 次'));
    });

    test('V16 空表：points 为空且文案明确', () {
      final WeightTrend t = computeWeightTrend(const <ReportWeightPoint>[]);
      expect(t.points, isEmpty);
      expect(t.spanText, '暂无体重记录');
    });
  });

  group('下次体检与称重', () {
    ReportPetProfile profile({DateTime? birth, String species = '猫'}) =>
        ReportPetProfile(name: 'Mimi', speciesName: species, birthDate: birth);

    test('V17 无就诊记录：从今天起算 6 个月，并说明这是推算', () {
      final CheckupPlan p = computeCheckupPlan(
        profile: profile(birth: DateTime(2020, 5, 20)),
        weights: const <ReportWeightPoint>[],
        timeline: const <ReportTimelineEvent>[],
        now: now,
      );
      expect(p.checkupDueAt, DateTime(2027, 5, 23));
      expect(p.checkupBasis, contains('尚无就诊记录'));
      expect(p.weighBasis, contains('两周内称一次'));
    });

    test('V18 猫满 15 岁：复查周期 4 个月', () {
      final CheckupPlan p = computeCheckupPlan(
        profile: profile(birth: DateTime(2011, 1, 10)),
        weights: const <ReportWeightPoint>[],
        timeline: const <ReportTimelineEvent>[],
        now: now,
      );
      expect(p.checkupDueAt, DateTime(2027, 3, 23));
      expect(p.checkupBasis, contains('15 岁'));
      expect(p.checkupBasis, contains('4 个月'));
    });

    test('V19 最近一次就诊日 + 6 个月；称重按最近体重 + 14 天', () {
      final CheckupPlan p = computeCheckupPlan(
        profile: profile(birth: DateTime(2020, 5, 20)),
        weights: <ReportWeightPoint>[
          ReportWeightPoint(measuredAt: DateTime(2026, 11, 20), grams: 4150),
        ],
        timeline: <ReportTimelineEvent>[
          ReportTimelineEvent(
            kindLabel: '就诊',
            title: '复查',
            occurredAt: DateTime(2026, 11, 5),
          ),
        ],
        now: now,
      );
      expect(p.checkupDueAt, DateTime(2027, 5, 5));
      expect(p.checkupBasis, contains('2026-11-05'));
      expect(p.weighDueAt, DateTime(2026, 12, 4));
    });
  });

  group('应急信息与就诊清单', () {
    test('V20 过敏史排第一，有值时不写「暂无」；无值三行都降级', () {
      final List<String> withAllergy = emergencyInfo(
        profile: const ReportPetProfile(
          name: 'Mimi',
          speciesName: '猫',
          allergies: '青霉素',
          specialNotes: '应激强',
        ),
        timeline: <ReportTimelineEvent>[
          ReportTimelineEvent(
            kindLabel: '就诊',
            title: '复查',
            occurredAt: DateTime(2026, 11, 5),
            hospital: '安心宠物医院',
            doctor: '李医生',
          ),
        ],
      );
      expect(withAllergy.first, '过敏史：青霉素');
      expect(withAllergy[1], '特殊备注：应激强');
      expect(withAllergy.last, '常用医院：安心宠物医院 / 李医生');

      final List<String> empty = emergencyInfo(
        profile: const ReportPetProfile(name: 'Mimi', speciesName: '猫'),
        timeline: const <ReportTimelineEvent>[],
      );
      expect(empty.first, '过敏史：暂无记录');
      expect(empty.last, '常用医院：暂无记录');
    });

    test('V21 体重强提示与低完成率都会生成对应的提问', () {
      final List<String> qs = buildVetQuestions(
        adherence: const MedAdherence(
          planned: 60,
          given: 30,
          days: 30,
          hasPrescription: true,
        ),
        renewals: <RenewalItem>[
          const RenewalItem(label: '续药', detail: '阿莫西林 3 天后到期', urgent: true),
        ],
        trend: computeWeightTrend(<ReportWeightPoint>[
          ReportWeightPoint(measuredAt: DateTime(2026, 11, 1), grams: 5000),
          ReportWeightPoint(measuredAt: DateTime(2026, 11, 20), grams: 4400),
        ]),
        plan: CheckupPlan(
          checkupDueAt: DateTime(2027, 5, 5),
          checkupBasis: '常规 6 个月',
          weighDueAt: DateTime(2026, 12, 4),
          weighBasis: '每 2 周一次',
        ),
        overdueVaccines: <String>['猫三联'],
      );
      expect(qs.any((String q) => q.contains('体重最近变化')), isTrue);
      expect(qs.any((String q) => q.contains('漏服') || q.contains('30 / 60')), isTrue);
      expect(qs.any((String q) => q.contains('一并开好')), isTrue);
      expect(qs.any((String q) => q.contains('猫三联')), isTrue);
      expect(qs.last, contains('2027-05-05'));
    });

    test('V22 到期清单：已过与 30 天内算，远期不算，重名去重', () {
      final List<String> out = overdueNames(
        <DateTime?>[
          DateTime(2026, 11, 2),
          DateTime(2026, 12, 1),
          DateTime(2027, 6, 1),
          null,
          DateTime(2026, 11, 2),
        ],
        now: now,
        labels: <String>['猫三联', '狂犬', '远处', '无值', '猫三联'],
      );
      expect(out, <String>['猫三联', '狂犬']);
    });
  });
}
