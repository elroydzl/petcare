// 0c783bc6「QA-健康周报月报」四条边界补齐（2026-11-27）。
//
// 卡片上这四条当时是 NOT RUN（只跑了手工 seed 的主路径）：
//   1. 0 条记录的空态
//   2. 单日多次记录
//   3. 跨月的 ISO 周
//   4. 依从率分母为 0
//
// 域层（`report_metrics_test.dart`）与区间层（`report_period_test.dart`）已有
// 相关的纯函数断言，这里补的是**穿过数据库的那一条链**：
// daily_logs / weights / prescriptions 真实落库 → `ReportRepository.load`
// → 六行指标文案。域层算对、取数窗口错了，界面上一样是错的数字。
//
// 不用 pumpWidget：`report_page_test.dart` 已经管界面渲染（R1/R2/R5），
// 这里只管「数对不对」，用 now 注入固定在 2026-10-31（跨月的那一周）与
// 2026-11-25（普通周），不读系统时钟。

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/reports/data/report_repository.dart';
import 'package:petcare/features/reports/domain/report_metrics.dart';
import 'package:petcare/features/reports/domain/report_period.dart';

/// 一条日常记录。
Future<void> addLog(
  AppDatabase db,
  String metric,
  DateTime at, {
  double? num,
  String? name,
}) async {
  final int ms = at.millisecondsSinceEpoch;
  await db
      .into(db.dailyLogs)
      .insert(
        DailyLogsCompanion.insert(
          id: '$metric-${at.microsecondsSinceEpoch}',
          petId: 'pet-1',
          metric: metric,
          occurredAt: ms,
          createdAt: ms,
          updatedAt: ms,
        ).copyWith(
          valueNum: Value<double?>(num),
          valueEnum: Value<String?>(name),
        ),
      );
}

/// 一份「体重按 g 显示」的宠物档案 + 宠物本体。
Future<void> seedPet(AppDatabase db, {String weightUnit = 'g'}) async {
  final int now = DateTime(2026, 11, 25, 8).millisecondsSinceEpoch;
  await db
      .into(db.speciesProfiles)
      .insert(
        SpeciesProfilesCompanion.insert(
          code: 'cat',
          displayName: '猫',
          dailyMetricsJson: '["weight","water","stool","appetite"]',
          weightUnit: Value<String>(weightUnit),
        ),
      );
  await db
      .into(db.pets)
      .insert(
        PetsCompanion.insert(
          id: 'pet-1',
          name: '乔治',
          species: 'cat',
          createdAt: now,
          updatedAt: now,
        ),
      );
}

Future<ReportView> loadWeek(
  AppDatabase db, {
  required DateTime now,
  int offset = 0,
}) =>
    ReportRepository(db).load(
      ReportQuery(petId: 'pet-1', kind: ReportKind.week, offset: offset),
      now: now,
    );

Future<ReportView> loadMonth(
  AppDatabase db, {
  required DateTime now,
  int offset = 0,
}) =>
    ReportRepository(db).load(
      ReportQuery(petId: 'pet-1', kind: ReportKind.month, offset: offset),
      now: now,
    );

ReportRow rowOf(ReportView view, String key) =>
    view.rows.firstWhere((ReportRow r) => r.key == key);

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.memory();
    await seedPet(db);
  });

  tearDown(() async => db.close());

  // ── 边界 1：0 条记录 ────────────────────────────────────────────────
  group('边界 1：0 条记录的空态', () {
    test('周报：空库不崩，六行全是「本期无记录 / 无用药计划」，不吐 0', () async {
      final ReportView view = await loadWeek(db, now: DateTime(2026, 11, 25));

      expect(view.isEmpty, isTrue);
      expect(view.current.logCount, 0);
      expect(view.current.water.average, isNull);
      expect(view.current.stool.count, 0);
      expect(view.current.medication.planned, 0);
      expect(view.current.medication.rate, isNull);

      for (final ReportRow row in view.rows) {
        expect(
          row.valueText,
          row.key == 'medication' ? kNoPlanText : kNoRecordText,
          reason: '边界 1：${row.title} 在空数据库下应写"没记"，'
              '不能写 0（0 和"没记"是两件事）',
        );
        expect(row.valueText, isNot(contains('NaN')));
        expect(row.valueText, isNot(contains('0%')));
        expect(row.hasData, isFalse);
      }
      // 趋势段：整周都是空值，不是一排 0。
      expect(view.waterSeries.length, 7);
      expect(view.waterSeries.whereType<double>(), isEmpty);
    });

    test('月报：空库同样不崩，趋势段长度等于当月天数', () async {
      final ReportView view = await loadMonth(db, now: DateTime(2026, 11, 25));

      expect(view.isEmpty, isTrue);
      expect(view.waterSeries.length, 30); // 2026 年 11 月 = 30 天
      expect(view.waterSeries.whereType<double>(), isEmpty);
      expect(view.rows.every((ReportRow r) => !r.hasData), isTrue);
    });

    test('空态翻到上一期也不崩：本期无记录 + 上期无记录', () async {
      final ReportView view =
          await loadWeek(db, now: DateTime(2026, 11, 25), offset: -1);
      expect(view.period.label, '2026年第47周');
      expect(view.isEmpty, isTrue);
      // 上期对比文案不能出现 NaN / null。
      for (final ReportRow row in view.rows) {
        expect(row.compareText, isNot(contains('NaN')));
      }
    });
  });

  // ── 边界 2：单日多次 ────────────────────────────────────────────────
  group('边界 2：单日多次记录先按天合计，再取平均', () {
    test('同一天 3 条饮水 = 一天一次合计，日均不被条数放大', () async {
      final DateTime now = DateTime(2026, 11, 25); // 周三，本周 11/23–11/29
      // 11/23：三条 100 mL（一天）。
      await addLog(db, 'water', DateTime(2026, 11, 23, 8), num: 100);
      await addLog(db, 'water', DateTime(2026, 11, 23, 13), num: 100);
      await addLog(db, 'water', DateTime(2026, 11, 23, 20), num: 100);
      // 11/24：一条 100 mL（另一天）。
      await addLog(db, 'water', DateTime(2026, 11, 24, 9), num: 100);

      final ReportView view = await loadWeek(db, now: now);
      final DailyAverageMetric water = view.current.water;

      expect(water.recordCount, 4, reason: '边界 2：四条原始记录都要数清');
      expect(water.daysWithData, 2, reason: '边界 2：只有 2 天有记录，不是 4 天');
      // 手算：(300 + 100) / 2 = 200。按条平均会错成 100。
      expect(water.average, 200);
      expect(
        view.waterSeries.toList(),
        <double?>[300, 100, null, null, null, null, null],
        reason: '边界 2：折线每天一个点，同一天的三条要合成一个 300',
      );

      final ReportRow row = rowOf(view, 'water');
      expect(row.valueText, contains('200'));
      expect(row.subText, contains('2'), reason: '边界 2：副标要说明「记了几天」');
    });

    test('同一天多次排便：次数逐条累计，折线按天合计', () async {
      final DateTime now = DateTime(2026, 11, 25);
      await addLog(db, 'stool', DateTime(2026, 11, 23, 7), name: 'normal');
      await addLog(db, 'stool', DateTime(2026, 11, 23, 12), name: 'soft');
      await addLog(db, 'stool', DateTime(2026, 11, 23, 21), name: 'normal');
      await addLog(db, 'stool', DateTime(2026, 11, 25, 9), name: 'normal');

      final ReportView view = await loadWeek(db, now: now);

      expect(view.current.stool.count, 4, reason: '边界 2：次数是条数，不是天数');
      expect(view.current.stool.shapes.total, 4);
      expect(view.current.stool.shapes.countOf('normal'), 3);
      expect(view.current.stool.shapes.countOf('soft'), 1);
      expect(
        view.stoolSeries.toList(),
        <double?>[3, null, 1, null, null, null, null],
        reason: '边界 2：排便折线也是按天合计（11/23 三条合为 3）',
      );
    });
  });

  // ── 边界 3：跨月 ISO 周 ─────────────────────────────────────────────
  group('边界 3：跨月的 ISO 周', () {
    // 2026-10-31 是周六；ISO 第 44 周 = 10/26（周一）– 11/1（周日）。
    final DateTime now = DateTime(2026, 10, 31, 12);

    test('周期本身：10/26–11/1，左闭右开，月份变了周号不变', () async {
      final ReportView view = await loadWeek(db, now: now);

      expect(view.period.label, '2026年第44周');
      expect(view.period.rangeText, '10月26日 – 11月1日');
      expect(view.period.start, DateTime(2026, 10, 26));
      expect(view.period.endExclusive, DateTime(2026, 11, 2));
      expect(view.period.dayCount, 7);
      expect(view.period.days.first.month, 10);
      expect(view.period.days.last.month, 11);
    });

    test('10 月与 11 月的记录进同一份周报，越界两天不进', () async {
      await addLog(db, 'water', DateTime(2026, 10, 26, 9), num: 100); // 周一，10 月
      await addLog(db, 'water', DateTime(2026, 10, 31, 12), num: 50); // 周六，10 月
      await addLog(db, 'water', DateTime(2026, 11, 1, 23, 30), num: 30); // 周日，11 月
      await addLog(db, 'water', DateTime(2026, 10, 25, 23, 59), num: 999); // 上周日
      await addLog(db, 'water', DateTime(2026, 11, 2, 0, 0), num: 888); // 下周一

      final ReportView view = await loadWeek(db, now: now);

      expect(view.current.water.recordCount, 3,
          reason: '边界 3：跨月周必须同时收下 10/26–11/1，'
              '并把 10/25 与 11/2 00:00 排除（左闭右开）');
      expect(view.current.water.average, 60); // (100+50+30)/3
      expect(
        view.waterSeries.toList(),
        <double?>[100, null, null, null, null, 50, 30],
        reason: '边界 3：折线第 1 天是 10/26，最后一天是 11/1，跨月不断线',
      );
      expect(view.waterSeries.contains(999), isFalse);
      expect(view.waterSeries.contains(888), isFalse);
    });

    test('同一批记录按月报看是两段：10 月 2 条、11 月 1 条', () async {
      await addLog(db, 'water', DateTime(2026, 10, 26, 9), num: 100);
      await addLog(db, 'water', DateTime(2026, 10, 31, 12), num: 50);
      await addLog(db, 'water', DateTime(2026, 11, 1, 23, 30), num: 30);

      final ReportView oct = await loadMonth(db, now: DateTime(2026, 10, 31));
      final ReportView nov = await loadMonth(db, now: DateTime(2026, 11, 15));

      expect(oct.period.dayCount, 31);
      expect(oct.current.water.recordCount, 2);
      expect(nov.period.dayCount, 30);
      expect(nov.current.water.recordCount, 1);
      expect(nov.current.water.average, 30);
    });
  });

  // ── 边界 4：依从率分母为 0 ──────────────────────────────────────────
  group('边界 4：依从率分母为 0', () {
    test('完全没有处方：写「无用药计划」，不写 0%，也不画进度条', () async {
      await addLog(db, 'water', DateTime(2026, 11, 23, 9), num: 100);

      final ReportView view = await loadWeek(db, now: DateTime(2026, 11, 25));
      final ReportRow row = rowOf(view, 'medication');

      expect(view.current.medication.planned, 0);
      expect(view.current.medication.rate, isNull,
          reason: '边界 4：分母 0 的比率必须是 null，不是 0 或 NaN');
      expect(row.valueText, kNoPlanText);
      expect(row.valueText, isNot(contains('%')));
      expect(row.progress, isNull);
      expect(row.hasData, isFalse);
    });

    test('有处方但一剂未打卡：分母来自处方天数，0/7 = 0% 而不是无计划', () async {
      // 处方 11/23 起、每日 1 次、不设结束日 → 本周 7 天共 7 剂。
      final int now = DateTime(2026, 11, 25, 8).millisecondsSinceEpoch;
      await db.into(db.prescriptions).insert(
            PrescriptionsCompanion.insert(
              id: 'rx-1',
              petId: 'pet-1',
              drugName: '泼尼松',
              doseBasis: 'direct',
              strengthValue: 5,
              strengthUnit: 'mg_per_tablet',
              timesPerDay: const Value<int>(1),
              startAt: DateTime(2026, 11, 23).millisecondsSinceEpoch,
              createdAt: now,
              updatedAt: now,
            ),
          );

      final ReportView view = await loadWeek(db, now: DateTime(2026, 11, 25));
      final ReportRow row = rowOf(view, 'medication');

      expect(view.current.medication.planned, 7,
          reason: '边界 4：应打卡数由处方推导（1 次/天 × 7 天），'
              '不是数 medication_doses 的行数（那一剂没打卡根本没有行）');
      expect(view.current.medication.given, 0);
      expect(view.current.medication.rate, 0);
      expect(row.valueText, '0%');
      expect(row.subText, '已打卡 0 / 应打卡 7 次');
      expect(row.progress, 0);
      expect(view.isEmpty, isFalse,
          reason: '边界 4：有处方就不算「本期无记录」—— 六项里 medication 有数据');
    });
  });
}
