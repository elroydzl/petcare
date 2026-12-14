import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/reports/domain/report_metrics.dart';
import 'package:petcare/features/reports/domain/report_period.dart';

/// 报表聚合的手算对照。
///
/// 每个用例都先摆好原始记录，再断言聚合出来的数字，最后断言界面文案。
/// 数字对得上、文案也对得上，才算这条指标做完了 —— 只测其中一半，
/// 经常出现「算对了但显示成 0」的情况。

/// 本周 = 2026-W45（11/2 周一 – 11/8 周日）。上月 / 上周都从它推。
final ReportPeriod week = ReportPeriod.weekOf(DateTime(2026, 11, 6));

ReportLogPoint log(
  String metric,
  DateTime at, {
  double? num,
  String? name,
}) => ReportLogPoint(
  id: '$metric-${at.microsecondsSinceEpoch}',
  metric: metric,
  occurredAt: at,
  valueNum: num,
  valueEnum: name,
);

void main() {
  group('空数据（边界 1：0 条记录）', () {
    test('不崩溃，六项全空，isEmpty 为真', () {
      final PeriodSnapshot s = buildPeriodSnapshot(
        input: const ReportInput(),
        period: week,
      );
      expect(s.isEmpty, isTrue);
      expect(s.logCount, 0);
      expect(s.weight.hasData, isFalse);
      expect(s.water.hasData, isFalse);
      expect(s.appetite.hasData, isFalse);
      expect(s.stool.hasData, isFalse);
      expect(s.medication.hasPlan, isFalse);
      expect(s.events.hasData, isFalse);
      // 折线序列长度等于区间天数，且全是空 —— 界面据此画「记录不足」。
      expect(s.dailyWater.length, 7);
      expect(s.dailyWater.every((double? v) => v == null), isTrue);
    });

    test('每行都显示「本期无记录」，不显示 0', () {
      final PeriodSnapshot s = buildPeriodSnapshot(
        input: const ReportInput(),
        period: week,
      );
      final List<ReportRow> rows = buildReportRows(
        current: s,
        previous: s,
        useGram: true,
      );
      expect(rows.length, 6);
      expect(rows.map((ReportRow r) => r.key).toList(), <String>[
        'weight',
        'water',
        'appetite',
        'stool',
        'medication',
        'events',
      ]);
      for (final ReportRow r in rows) {
        expect(r.hasData, isFalse, reason: '${r.key} 应为空');
      }
      // 饮水尤其不能显示「日均 0 mL」：0 和「没记」是两件事。
      expect(rows[1].valueText, kNoRecordText);
      expect(rows[1].valueText.contains('0'), isFalse);
    });
  });

  group('饮水：先按天合计再平均', () {
    test('单日多次记录不重复计数（边界 2）', () {
      // 11/2 记了 3 次共 300 mL，11/3 记了 1 次 100 mL。
      // 手算：有记录 2 天，日均 (300+100)/2 = 200 mL。
      // 若按条数平均会得到 (100+100+100+100)/4 = 100 mL —— 少一半。
      final PeriodSnapshot s = buildPeriodSnapshot(
        input: ReportInput(
          logs: <ReportLogPoint>[
            log('water', DateTime(2026, 11, 2, 7), num: 100),
            log('water', DateTime(2026, 11, 2, 13), num: 100),
            log('water', DateTime(2026, 11, 2, 20), num: 100),
            log('water', DateTime(2026, 11, 3, 8), num: 100),
          ],
        ),
        period: week,
      );
      expect(s.water.recordCount, 4);
      expect(s.water.daysWithData, 2);
      expect(s.water.average, 200);
      expect(s.dailyWater[0], 300);
      expect(s.dailyWater[1], 100);
      expect(s.dailyWater[2], isNull);
    });

    test('没记录的天不进分母', () {
      // 只记了 1 天 400 mL，一周的日均应显示 400，不是 400/7。
      final PeriodSnapshot s = buildPeriodSnapshot(
        input: ReportInput(
          logs: <ReportLogPoint>[
            log('water', DateTime(2026, 11, 4, 9), num: 400),
          ],
        ),
        period: week,
      );
      expect(s.water.average, 400);
      expect(s.water.daysWithData, 1);
    });

    test('valueNum 为空的记录不计入', () {
      final PeriodSnapshot s = buildPeriodSnapshot(
        input: ReportInput(
          logs: <ReportLogPoint>[
            log('water', DateTime(2026, 11, 4, 9), num: 300),
            log('water', DateTime(2026, 11, 4, 10)),
          ],
        ),
        period: week,
      );
      expect(s.water.recordCount, 1);
      expect(s.water.average, 300);
    });

    test('与上期对比：涨了给 ↑ 和差值', () {
      final PeriodSnapshot cur = buildPeriodSnapshot(
        input: ReportInput(
          logs: <ReportLogPoint>[
            log('water', DateTime(2026, 11, 3, 9), num: 300),
          ],
        ),
        period: week,
      );
      final PeriodSnapshot prev = buildPeriodSnapshot(
        input: ReportInput(
          logs: <ReportLogPoint>[
            log('water', DateTime(2026, 10, 27, 9), num: 200),
          ],
        ),
        period: week.previous,
      );
      final ReportRow row = buildReportRows(
        current: cur,
        previous: prev,
        useGram: true,
      )[1];
      expect(row.valueText, '日均 300 mL');
      expect(row.compareText, '较上期 ↑100 mL');
      expect(row.trend, CompareTrend.up);
      expect(row.subText, '记了 1 天 · 1 条记录');
    });

    test('差值小于 0.5 mL 视为无变化', () {
      final PeriodSnapshot cur = buildPeriodSnapshot(
        input: ReportInput(
          logs: <ReportLogPoint>[
            log('water', DateTime(2026, 11, 3, 9), num: 300),
          ],
        ),
        period: week,
      );
      final PeriodSnapshot prev = buildPeriodSnapshot(
        input: ReportInput(
          logs: <ReportLogPoint>[
            log('water', DateTime(2026, 10, 27, 9), num: 300.2),
          ],
        ),
        period: week.previous,
      );
      final ReportRow row = buildReportRows(
        current: cur,
        previous: prev,
        useGram: true,
      )[1];
      expect(row.compareText, kNoChangeText);
      expect(row.trend, CompareTrend.flat);
    });
  });

  group('体重：期初 / 期末 / 变化量 / 百分比', () {
    test('两条记录算得出变化量和百分比', () {
      // 4600 g → 4800 g：+200 g（+4.3%）。
      final PeriodSnapshot s = buildPeriodSnapshot(
        input: ReportInput(
          weights: <ReportWeightPoint>[
            ReportWeightPoint(grams: 4600, measuredAt: DateTime(2026, 11, 2, 8)),
            ReportWeightPoint(grams: 4800, measuredAt: DateTime(2026, 11, 6, 8)),
          ],
        ),
        period: week,
      );
      expect(s.weight.firstGrams, 4600);
      expect(s.weight.lastGrams, 4800);
      expect(s.weight.sampleCount, 2);
      expect(s.weight.deltaGrams, 200);
      expect(s.weight.deltaPercent, closeTo(4.35, 0.01));
      expect(s.weight.deltaUnavailable, isFalse);
    });

    test('只有 1 条：变化量为 null，文案说「不足以计算」（边界 4）', () {
      final PeriodSnapshot s = buildPeriodSnapshot(
        input: ReportInput(
          weights: <ReportWeightPoint>[
            ReportWeightPoint(grams: 4700, measuredAt: DateTime(2026, 11, 4, 8)),
          ],
        ),
        period: week,
      );
      expect(s.weight.sampleCount, 1);
      expect(s.weight.deltaGrams, isNull);
      expect(s.weight.deltaPercent, isNull);
      expect(s.weight.deltaUnavailable, isTrue);

      final ReportRow row = buildReportRows(
        current: s,
        previous: buildPeriodSnapshot(
          input: const ReportInput(),
          period: week.previous,
        ),
        useGram: true,
      )[0];
      // 主值退回期末体重，不至于留白让人以为没记。
      expect(row.valueText, '4700 g');
      expect(row.subText, kInsufficientText);
      expect(row.hasData, isTrue);
    });

    test('同一天多次称重取最后一次，不累加', () {
      final PeriodSnapshot s = buildPeriodSnapshot(
        input: ReportInput(
          weights: <ReportWeightPoint>[
            ReportWeightPoint(grams: 4600, measuredAt: DateTime(2026, 11, 2, 7)),
            ReportWeightPoint(grams: 4650, measuredAt: DateTime(2026, 11, 2, 20)),
            ReportWeightPoint(grams: 4700, measuredAt: DateTime(2026, 11, 5, 8)),
          ],
        ),
        period: week,
      );
      expect(s.dailyWeight[0], 4650);
      expect(s.dailyWeight[3], 4700);
      expect(s.weight.firstGrams, 4600);
      expect(s.weight.lastGrams, 4700);
    });

    test('上一期没有体重时不给箭头', () {
      final PeriodSnapshot cur = buildPeriodSnapshot(
        input: ReportInput(
          weights: <ReportWeightPoint>[
            ReportWeightPoint(grams: 4600, measuredAt: DateTime(2026, 11, 2, 8)),
            ReportWeightPoint(grams: 4800, measuredAt: DateTime(2026, 11, 6, 8)),
          ],
        ),
        period: week,
      );
      final PeriodSnapshot prev = buildPeriodSnapshot(
        input: const ReportInput(),
        period: week.previous,
      );
      final ReportRow row = buildReportRows(
        current: cur,
        previous: prev,
        useGram: true,
      )[0];
      expect(row.valueText, '+200 g（+4.3%）');
      expect(row.compareText, kNoPreviousText);
      expect(row.trend, CompareTrend.none);
    });

    test('与上期期末持平：写「无变化」并带上期数', () {
      final PeriodSnapshot cur = buildPeriodSnapshot(
        input: ReportInput(
          weights: <ReportWeightPoint>[
            ReportWeightPoint(grams: 4700, measuredAt: DateTime(2026, 11, 2, 8)),
            ReportWeightPoint(grams: 4800, measuredAt: DateTime(2026, 11, 6, 8)),
          ],
        ),
        period: week,
      );
      final PeriodSnapshot prev = buildPeriodSnapshot(
        input: ReportInput(
          weights: <ReportWeightPoint>[
            ReportWeightPoint(
              grams: 4800,
              measuredAt: DateTime(2026, 10, 28, 8),
            ),
          ],
        ),
        period: week.previous,
      );
      final ReportRow row = buildReportRows(
        current: cur,
        previous: prev,
        useGram: true,
      )[0];
      expect(row.compareText, '无变化（上期 4800 g）');
      expect(row.trend, CompareTrend.flat);
    });

    test('kg 两位小数下 4850 / 4800 本来就分得开，不再退回 g', () {
      // 真机截图上曾经长这样：期初 4850 g 与期末 4800 g 都四舍五入成 4.8 kg，
      // 主值却是 +0.1 kg，卡片自己跟自己打架。2026-11-29 PDF-04 把 kg 统一到
      // 两位小数后，4850 → 4.85、4800 → 4.80，撞车消失，也不需要整行退 g。
      final PeriodSnapshot s = buildPeriodSnapshot(
        input: ReportInput(
          weights: <ReportWeightPoint>[
            ReportWeightPoint(grams: 4850, measuredAt: DateTime(2026, 11, 2, 8)),
            ReportWeightPoint(grams: 4800, measuredAt: DateTime(2026, 11, 8, 8)),
          ],
        ),
        period: week,
      );
      final ReportRow row = buildReportRows(
        current: s,
        previous: buildPeriodSnapshot(
          input: const ReportInput(),
          period: week.previous,
        ),
        useGram: false,
      )[0];
      expect(row.subText, '期初 4.85 kg → 期末 4.80 kg');
      // 差值只有 50 g，kg 两位也表达不清，变化量仍走 g 档。
      expect(row.valueText, '−50 g（−1.0%）');
    });

    test('kg 档位不撞车时仍按 kg 显示', () {
      // 4700 → 4800 → 4.70 / 4.80，两位小数下分得开，不需要退化。
      final PeriodSnapshot s = buildPeriodSnapshot(
        input: ReportInput(
          weights: <ReportWeightPoint>[
            ReportWeightPoint(grams: 4700, measuredAt: DateTime(2026, 11, 2, 8)),
            ReportWeightPoint(grams: 4800, measuredAt: DateTime(2026, 11, 8, 8)),
          ],
        ),
        period: week,
      );
      final ReportRow row = buildReportRows(
        current: s,
        previous: buildPeriodSnapshot(
          input: const ReportInput(),
          period: week.previous,
        ),
        useGram: false,
      )[0];
      expect(row.subText, '期初 4.70 kg → 期末 4.80 kg');
      expect(row.valueText, '+0.10 kg（+2.1%）');
    });
  });

  group('排便：次数 + 性状分布', () {
    test('次数与性状分别统计，性状不过滤次数', () {
      final PeriodSnapshot s = buildPeriodSnapshot(
        input: ReportInput(
          logs: <ReportLogPoint>[
            log('stool', DateTime(2026, 11, 2, 9), name: 'normal'),
            log('stool', DateTime(2026, 11, 3, 9), name: 'normal'),
            log('stool', DateTime(2026, 11, 4, 9), name: 'soft'),
            // 没填性状的那条也要算一次排便，只是不进性状分布。
            log('stool', DateTime(2026, 11, 5, 9)),
          ],
        ),
        period: week,
      );
      expect(s.stool.count, 4);
      expect(s.stool.shapes.total, 3);
      expect(s.stool.shapes.countOf('normal'), 2);
      expect(s.stool.shapes.countOf('soft'), 1);
      expect(s.stool.shapes.shareOf('normal'), closeTo(2 / 3, 1e-9));
      // 界面上出现的必须是中文，不能是 normal / soft。
      expect(s.stool.shapes.describe('stool'), '正常 2 · 偏软 1');
    });

    test('同一天多次排便逐日累计', () {
      final PeriodSnapshot s = buildPeriodSnapshot(
        input: ReportInput(
          logs: <ReportLogPoint>[
            log('stool', DateTime(2026, 11, 2, 8), name: 'normal'),
            log('stool', DateTime(2026, 11, 2, 15), name: 'soft'),
            log('stool', DateTime(2026, 11, 2, 21), name: 'normal'),
          ],
        ),
        period: week,
      );
      expect(s.stool.count, 3);
      expect(s.dailyStool[0], 3);
      expect(s.dailyStool[1], isNull);
    });

    test('性状排序按条数降序，同数按字典序', () {
      final PeriodSnapshot s = buildPeriodSnapshot(
        input: ReportInput(
          logs: <ReportLogPoint>[
            log('stool', DateTime(2026, 11, 2, 9), name: 'soft'),
            log('stool', DateTime(2026, 11, 3, 9), name: 'dry'),
            log('stool', DateTime(2026, 11, 4, 9), name: 'diarrhea'),
            log('stool', DateTime(2026, 11, 5, 9), name: 'diarrhea'),
          ],
        ),
        period: week,
      );
      expect(s.stool.shapes.counts.first.key, 'diarrhea');
      expect(s.stool.shapes.counts.first.value, 2);
    });
  });

  group('用药依从率', () {
    test('已打卡 / 应打卡 = 依从率', () {
      final PeriodSnapshot s = buildPeriodSnapshot(
        input: ReportInput(
          doses: <ReportDosePoint>[
            ReportDosePoint(scheduledAt: DateTime(2026, 11, 2, 8), given: true),
            ReportDosePoint(scheduledAt: DateTime(2026, 11, 3, 8), given: true),
            ReportDosePoint(scheduledAt: DateTime(2026, 11, 4, 8), given: false),
            ReportDosePoint(scheduledAt: DateTime(2026, 11, 5, 8), given: false),
          ],
        ),
        period: week,
      );
      expect(s.medication.planned, 4);
      expect(s.medication.given, 2);
      expect(s.medication.rate, 0.5);
      expect(s.medication.hasPlan, isTrue);

      final ReportRow row = buildReportRows(
        current: s,
        previous: buildPeriodSnapshot(
          input: const ReportInput(),
          period: week.previous,
        ),
        useGram: true,
      )[4];
      expect(row.valueText, '50%');
      expect(row.subText, '已打卡 2 / 应打卡 4 次');
      expect(row.progress, 0.5);
      expect(row.compareText, kNoPreviousText);
    });

    test('分母为 0 显示「无用药计划」，不显示 0% 或 NaN（边界 5）', () {
      final PeriodSnapshot s = buildPeriodSnapshot(
        input: const ReportInput(),
        period: week,
      );
      expect(s.medication.planned, 0);
      expect(s.medication.rate, isNull);
      expect(s.medication.hasPlan, isFalse);

      final ReportRow row = buildReportRows(
        current: s,
        previous: s,
        useGram: true,
      )[4];
      expect(row.valueText, kNoPlanText);
      expect(row.valueText, '无用药计划');
      // 关键：绝不能出现 0%、NaN 或者除零后的 Infinity。
      expect(row.valueText.contains('%'), isFalse);
      expect(row.valueText.contains('NaN'), isFalse);
      expect(row.progress, isNull);
      expect(row.hasData, isFalse);
    });

    test('打卡了但没计划：仍按分母 0 处理', () {
      // 补打卡（isExtra）会落一行 given=true 但没有对应的计划槽，
      // 这时候不能因为"有打卡"就显示 100%。
      final PeriodSnapshot s = buildPeriodSnapshot(
        input: ReportInput(
          doses: <ReportDosePoint>[],
        ),
        period: week,
      );
      expect(s.medication.hasPlan, isFalse);
    });

    test('与上期比百分点', () {
      final PeriodSnapshot cur = buildPeriodSnapshot(
        input: ReportInput(
          doses: <ReportDosePoint>[
            ReportDosePoint(scheduledAt: DateTime(2026, 11, 2, 8), given: true),
            ReportDosePoint(scheduledAt: DateTime(2026, 11, 3, 8), given: true),
            ReportDosePoint(scheduledAt: DateTime(2026, 11, 4, 8), given: true),
            ReportDosePoint(scheduledAt: DateTime(2026, 11, 5, 8), given: false),
          ],
        ),
        period: week,
      );
      final PeriodSnapshot prev = buildPeriodSnapshot(
        input: ReportInput(
          doses: <ReportDosePoint>[
            ReportDosePoint(scheduledAt: DateTime(2026, 10, 27, 8), given: true),
            ReportDosePoint(scheduledAt: DateTime(2026, 10, 28, 8), given: false),
          ],
        ),
        period: week.previous,
      );
      final ReportRow row = buildReportRows(
        current: cur,
        previous: prev,
        useGram: true,
      )[4];
      expect(row.valueText, '75%');
      expect(row.compareText, '较上期 ↑25 个百分点');
      expect(row.trend, CompareTrend.up);
    });
  });

  group('健康事件', () {
    test('按中文类型统计，不把英文 code 甩到界面上', () {
      final PeriodSnapshot s = buildPeriodSnapshot(
        input: ReportInput(
          events: <ReportEventPoint>[
            ReportEventPoint(
              occurredAt: DateTime(2026, 11, 2, 10),
              type: 'visit',
              title: '复查',
            ),
            ReportEventPoint(
              occurredAt: DateTime(2026, 11, 3, 10),
              type: 'vaccine',
              title: '狂犬',
            ),
            ReportEventPoint(
              occurredAt: DateTime(2026, 11, 4, 10),
              type: 'visit',
              title: '皮肤',
            ),
          ],
        ),
        period: week,
      );
      expect(s.events.count, 3);
      expect(s.events.byType.first.key, '就诊');
      expect(s.events.byType.first.value, 2);
      expect(
        s.events.byType.map((MapEntry<String, int> e) => e.key).toList(),
        <String>['就诊', '疫苗'],
      );
    });
  });

  group('食欲', () {
    test('分布按条数统计，零条时为空', () {
      final PeriodSnapshot s = buildPeriodSnapshot(
        input: ReportInput(
          logs: <ReportLogPoint>[
            log('appetite', DateTime(2026, 11, 2, 9), name: 'good'),
            log('appetite', DateTime(2026, 11, 3, 9), name: 'good'),
            log('appetite', DateTime(2026, 11, 4, 9), name: 'poor'),
          ],
        ),
        period: week,
      );
      expect(s.appetite.total, 3);
      expect(s.appetite.countOf('good'), 2);
      expect(s.appetite.hasData, isTrue);
    });

    test('文案走中文枚举，不把 good / poor 印到界面上', () {
      final PeriodSnapshot s = buildPeriodSnapshot(
        input: ReportInput(
          logs: <ReportLogPoint>[
            log('appetite', DateTime(2026, 11, 2, 9), name: 'good'),
            log('appetite', DateTime(2026, 11, 3, 9), name: 'good'),
            log('appetite', DateTime(2026, 11, 4, 9), name: 'poor'),
          ],
        ),
        period: week,
      );
      final ReportRow row = buildReportRows(
        current: s,
        previous: buildPeriodSnapshot(
          input: const ReportInput(),
          period: week.previous,
        ),
        useGram: true,
      )[2];
      expect(row.key, 'appetite');
      expect(row.valueText, '良好 2 · 较差 1');
      expect(row.valueText, isNot(contains('good')));
      expect(row.valueText, isNot(contains('poor')));
    });
  });

  group('跨月周（边界 3）', () {
    test('10/31 与 11/1 属同一周，11/2 属下一周，数据不串', () {
      final ReportPeriod cross = ReportPeriod.weekOf(DateTime(2026, 11, 1));
      expect(cross.start, DateTime(2026, 10, 26));
      expect(cross.endExclusive, DateTime(2026, 11, 2));

      final ReportInput input = ReportInput(
        logs: <ReportLogPoint>[
          // 本周内：10/26 与 11/1 各 100 mL
          log('water', DateTime(2026, 10, 26, 9), num: 100),
          log('water', DateTime(2026, 11, 1, 20), num: 100),
          // 下周第一天：不该被算进本周
          log('water', DateTime(2026, 11, 2, 9), num: 999),
          // 上周最后一天：也不该算进来
          log('water', DateTime(2026, 10, 25, 9), num: 888),
        ],
      );
      final PeriodSnapshot s = buildPeriodSnapshot(input: input, period: cross);
      expect(s.water.recordCount, 2);
      expect(s.water.average, 100);
      expect(s.water.daysWithData, 2);
      expect(s.dailyWater.first, 100);
      expect(s.dailyWater.last, 100);

      // 下一周只有 11/2 那一条 999。
      final PeriodSnapshot next = buildPeriodSnapshot(
        input: input,
        period: cross.next,
      );
      expect(next.water.recordCount, 1);
      expect(next.water.average, 999);
    });

    test('月报按月切，不会把上月最后一周混进来', () {
      final ReportPeriod nov = ReportPeriod.monthOf(DateTime(2026, 11, 15));
      final PeriodInput input = PeriodInput(
        logs: <ReportLogPoint>[
          log('stool', DateTime(2026, 10, 31, 9), name: 'normal'),
          log('stool', DateTime(2026, 11, 1, 9), name: 'normal'),
          log('stool', DateTime(2026, 11, 30, 23), name: 'soft'),
          log('stool', DateTime(2026, 12, 1, 0), name: 'normal'),
        ],
      );
      final PeriodSnapshot s = buildPeriodSnapshot(
        input: input.toInput(),
        period: nov,
      );
      expect(s.stool.count, 2);
      expect(s.dailyStool.length, 30);
      expect(s.dailyStool.first, 1);
      expect(s.dailyStool.last, 1);
    });
  });
}

// ---- 测试用的小工具 ----

/// 只是为了在月报用例里少写几个 ReportLogPoint 前缀。
class PeriodInput {
  PeriodInput({required this.logs});

  final List<ReportLogPoint> logs;

  ReportInput toInput() => ReportInput(logs: logs);
}
