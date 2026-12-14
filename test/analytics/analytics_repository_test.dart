import 'package:drift/drift.dart' show QueryRow, Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/analytics/data/analytics_repository.dart';

/// 本地埋点：事件落库 + 北极星口径走真实数据库。
///
/// 这一组盯两件事：
/// 1. 14 个事件真的能落库、能按事件名数出次数；
/// 2. **不存内容值** —— 表里除了 id / name / dimension / occurred_at 之外
///    没有任何一列能装下体重数字、药名、病史或用户填写的自由文本。
void main() {
  late AppDatabase db;
  late AnalyticsRepository repo;

  setUp(() {
    db = AppDatabase.memory();
    repo = AnalyticsRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> seedPet(String id) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: id,
            name: '测试宠物$id',
            species: 'cat',
            createdAt: now,
            updatedAt: now,
          ),
        );
  }

  Future<void> seedDailyLog(String petId, DateTime at) async {
    final int ts = at.millisecondsSinceEpoch;
    await db.into(db.dailyLogs).insert(
          DailyLogsCompanion.insert(
            id: 'log-${at.microsecondsSinceEpoch}',
            petId: petId,
            metric: 'water',
            occurredAt: ts,
            createdAt: ts,
            updatedAt: ts,
          ),
        );
  }

  group('事件落库', () {
    test('单个事件写入后能查回来', () async {
      await repo.log(AnalyticsEvent.appOpen);

      final List<AnalyticsEventRow> rows =
          await db.select(db.analyticsEvents).get();
      expect(rows, hasLength(1));
      expect(rows.single.name, 'app_open');
      expect(rows.single.dimension, isNull);
      expect(rows.single.occurredAt, greaterThan(0));
    });

    test('14 个事件全部落库，wireName 与枚举一一对应', () async {
      for (final AnalyticsEvent event in AnalyticsEvent.values) {
        await repo.log(event);
      }

      final List<AnalyticsEventRow> rows =
          await db.select(db.analyticsEvents).get();
      expect(rows, hasLength(14));
      expect(
        rows.map((AnalyticsEventRow r) => r.name).toSet(),
        AnalyticsEvent.values.map((AnalyticsEvent e) => e.wireName).toSet(),
      );
      // 全部是下划线命名，没有大写字母 —— 事件名是契约，格式不能漂。
      for (final String name in rows.map((AnalyticsEventRow r) => r.name)) {
        expect(name, matches(RegExp(r'^[a-z]+(_[a-z]+)*$')));
      }
    });

    test('dimension 只在需要区分「哪一项」时才有值', () async {
      await repo.log(
        AnalyticsEvent.quickRecordUsed,
        dimension: 'water',
      );
      await repo.log(AnalyticsEvent.homeView);

      final List<AnalyticsEventRow> rows =
          await db.select(db.analyticsEvents).get();
      final AnalyticsEventRow quick = rows.firstWhere(
        (AnalyticsEventRow r) => r.name == 'quick_record_used',
      );
      final AnalyticsEventRow home = rows.firstWhere(
        (AnalyticsEventRow r) => r.name == 'home_view',
      );
      expect(quick.dimension, 'water');
      expect(home.dimension, isNull);
    });

    test('occurredAt 用传入的时刻（便于口径测试）', () async {
      final DateTime at = DateTime(2026, 11, 26, 10, 30);
      await repo.log(AnalyticsEvent.appOpen, at: at);

      final AnalyticsEventRow row =
          await db.select(db.analyticsEvents).getSingle();
      expect(row.occurredAt, at.millisecondsSinceEpoch);
    });

    test('每次都生成新主键（同事件连记两条是两行）', () async {
      await repo.log(AnalyticsEvent.homeView);
      await repo.log(AnalyticsEvent.homeView);

      final List<AnalyticsEventRow> rows =
          await db.select(db.analyticsEvents).get();
      expect(rows, hasLength(2));
      expect(rows[0].id, isNot(rows[1].id));
    });
  });

  group('不存内容值', () {
    test('表里只有 id / name / dimension / occurred_at 四列', () async {
      final List<QueryRow> cols =
          await db.customSelect('PRAGMA table_info(analytics_events)').get();
      final Set<String> names =
          cols.map((QueryRow r) => r.data['name'] as String).toSet();
      expect(
        names,
        <String>{'id', 'name', 'dimension', 'occurred_at'},
        reason: '多出任何一列都可能是内容值（体重数字 / 药名 / 病史）的入口',
      );
    });

    test('体重事件不带数字：weight_logged 的 dimension 恒为空', () async {
      await seedPet('pet-a');
      await repo.log(AnalyticsEvent.weightLogged);

      final AnalyticsEventRow row =
          await db.select(db.analyticsEvents).getSingle();
      expect(row.name, 'weight_logged');
      expect(row.dimension, isNull);
      // 整行转成字符串也不该出现任何体重数字（4.2 / 4200 之类）。
      final String dumped = '${row.id}|${row.name}|${row.dimension}|'
          '${row.occurredAt}';
      expect(dumped.contains('4.2'), isFalse);
      expect(dumped.contains('4200'), isFalse);
    });

    test('record_saved 的 dimension 只取固定枚举值', () async {
      for (final RecordCategory category in RecordCategory.values) {
        await repo.log(
          AnalyticsEvent.recordSaved,
          dimension: category.wireName,
        );
      }
      final List<AnalyticsEventRow> rows =
          await db.select(db.analyticsEvents).get();
      final Set<String> allowed =
          RecordCategory.values.map((RecordCategory c) => c.wireName).toSet();
      for (final AnalyticsEventRow row in rows) {
        expect(allowed, contains(row.dimension));
      }
    });
  });

  group('counts：每个事件的累计次数', () {
    test('14 个键全部出现，没发生过的记 0', () async {
      await repo.log(AnalyticsEvent.appOpen);
      await repo.log(AnalyticsEvent.appOpen);
      await repo.log(AnalyticsEvent.homeView);

      final Map<AnalyticsEvent, int> counts = await repo.counts();
      expect(counts, hasLength(14));
      expect(counts[AnalyticsEvent.appOpen], 2);
      expect(counts[AnalyticsEvent.homeView], 1);
      expect(counts[AnalyticsEvent.pdfExportCompleted], 0);
      expect(
        counts.keys.toSet(),
        AnalyticsEvent.values.toSet(),
        reason: '统计页按固定顺序全量展示，缺键会少一行',
      );
    });

    test('空库 → 全 0 而不是空表', () async {
      final Map<AnalyticsEvent, int> counts = await repo.counts();
      expect(counts, hasLength(14));
      expect(counts.values.every((int c) => c == 0), isTrue);
    });
  });

  group('northStarCount：走真实业务表', () {
    // 2026-11-26 是周四，自然周 = 11/23（周一）– 11/30（周一）。
    final DateTime thursday = DateTime(2026, 11, 26, 10, 30);

    test('本周 3 天有日常记录 → 1 只', () async {
      await seedPet('pet-a');
      await seedDailyLog('pet-a', DateTime(2026, 11, 23, 9));
      await seedDailyLog('pet-a', DateTime(2026, 11, 24, 9));
      await seedDailyLog('pet-a', DateTime(2026, 11, 25, 9));

      expect(await repo.northStarCount(now: thursday), 1);
    });

    test('本周只有 2 天 → 0 只', () async {
      await seedPet('pet-a');
      await seedDailyLog('pet-a', DateTime(2026, 11, 23, 9));
      await seedDailyLog('pet-a', DateTime(2026, 11, 24, 9));

      expect(await repo.northStarCount(now: thursday), 0);
    });

    test('同一天 3 条只算 1 天 → 0 只', () async {
      await seedPet('pet-a');
      await seedDailyLog('pet-a', DateTime(2026, 11, 23, 8));
      await seedDailyLog('pet-a', DateTime(2026, 11, 23, 12));
      await seedDailyLog('pet-a', DateTime(2026, 11, 23, 20));

      expect(await repo.northStarCount(now: thursday), 0);
    });

    test('跨周不串：上周 2 天 + 本周 1 天 → 0 只', () async {
      await seedPet('pet-a');
      await seedDailyLog('pet-a', DateTime(2026, 11, 21, 9)); // 上周六
      await seedDailyLog('pet-a', DateTime(2026, 11, 22, 9)); // 上周日
      await seedDailyLog('pet-a', DateTime(2026, 11, 23, 9)); // 本周一

      expect(await repo.northStarCount(now: thursday), 0);
    });

    test('体重与健康事件也算「有记录」', () async {
      await seedPet('pet-a');
      final int ts = DateTime(2026, 11, 23, 9).millisecondsSinceEpoch;
      await db.into(db.weights).insert(
            WeightsCompanion.insert(
              id: 'w-1',
              petId: 'pet-a',
              grams: 4200,
              measuredAt: ts,
              createdAt: ts,
              updatedAt: ts,
            ),
          );
      final int ts2 = DateTime(2026, 11, 24, 9).millisecondsSinceEpoch;
      await db.into(db.healthEvents).insert(
            HealthEventsCompanion.insert(
              id: 'ev-1',
              petId: 'pet-a',
              type: 'visit',
              title: '复诊',
              occurredAt: ts2,
              createdAt: ts2,
              updatedAt: ts2,
            ),
          );
      await seedDailyLog('pet-a', DateTime(2026, 11, 25, 9));

      expect(await repo.northStarCount(now: thursday), 1);
    });

    test('软删的记录不给北极星贡献天数', () async {
      await seedPet('pet-a');
      final int ts = DateTime(2026, 11, 23, 9).millisecondsSinceEpoch;
      await db.into(db.dailyLogs).insert(
            DailyLogsCompanion.insert(
              id: 'log-deleted',
              petId: 'pet-a',
              metric: 'water',
              occurredAt: ts,
              createdAt: ts,
              updatedAt: ts,
              deletedAt: Value<int>(ts),
            ),
          );
      await seedDailyLog('pet-a', DateTime(2026, 11, 24, 9));
      await seedDailyLog('pet-a', DateTime(2026, 11, 25, 9));

      expect(
        await repo.northStarCount(now: thursday),
        0,
        reason: '删掉的记录只剩 2 天，不该计入',
      );
    });

    test('空库 → 0', () async {
      expect(await repo.northStarCount(now: thursday), 0);
    });
  });
}
