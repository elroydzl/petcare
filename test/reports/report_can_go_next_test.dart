import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/reports/data/report_repository.dart';
import 'package:petcare/features/reports/domain/report_period.dart';

/// `canGoNext` 的真值表。
///
/// 这个布尔值曾经写成 `period.shifted(1).contains(now)`，语义是「下一期是不是
/// 本期」，于是只有 offset=-1 时为真：用户往左连翻两期后右箭头永久置灰，
/// 中间的周期再也回不去，只能退出页面重进。用户 2026-11-08 在真机上撞到。
///
/// 正确语义是「当前位置是不是本期」：只有 offset=0 禁止往后翻（未来没数据），
/// 其余一律可回翻一期。下面的表把 offset 和日历边界一起钉死 —— 跨年、跨月、
/// 周一、周日各测一遍，因为 `shifted()` 用的是 `DateTime(y, m, d + 7*steps)`
/// 与 `DateTime(y, m + steps)` 这类构造式运算，边界最容易出偏差。

Future<AppDatabase> seedDb() async {
  final AppDatabase db = AppDatabase.memory();
  final int now = DateTime.now().millisecondsSinceEpoch;
  await db
      .into(db.speciesProfiles)
      .insert(
        SpeciesProfilesCompanion.insert(
          code: 'cat',
          displayName: '猫',
          dailyMetricsJson: '["weight","water","stool","appetite"]',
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
  return db;
}

/// 在给定「当前时间」下取某个 offset 的 canGoNext。
Future<bool> canGo(
  ReportRepository repo,
  ReportKind kind,
  int offset,
  DateTime now,
) async {
  final ReportView view = await repo.load(
    ReportQuery(petId: 'pet-1', kind: kind, offset: offset),
    now: now,
  );
  return view.canGoNext;
}

void main() {
  late AppDatabase db;
  late ReportRepository repo;

  setUp(() async {
    db = await seedDb();
    repo = ReportRepository(db);
  });
  tearDown(() async => db.close());

  group('真值表：只有本期禁止往后翻', () {
    // 2026-11-08 是周日，属 ISO 2026-W45。
    final DateTime sunday = DateTime(2026, 11, 8, 10);
    // 2026-11-02 是 W45 的周一。
    final DateTime monday = DateTime(2026, 11, 2, 0, 5);

    for (final DateTime now in <DateTime>[sunday, monday]) {
      final String tag = now == sunday ? '周日' : '周一';
      test('周报 / $tag：offset 0 为 false，-1 及更早一律 true', () async {
        expect(await canGo(repo, ReportKind.week, 0, now), isFalse);
        expect(await canGo(repo, ReportKind.week, -1, now), isTrue);
        expect(await canGo(repo, ReportKind.week, -2, now), isTrue);
        expect(await canGo(repo, ReportKind.week, -5, now), isTrue);
        expect(await canGo(repo, ReportKind.week, -10, now), isTrue);
      });

      test('月报 / $tag：offset 0 为 false，-1 及更早一律 true', () async {
        expect(await canGo(repo, ReportKind.month, 0, now), isFalse);
        expect(await canGo(repo, ReportKind.month, -1, now), isTrue);
        expect(await canGo(repo, ReportKind.month, -2, now), isTrue);
        expect(await canGo(repo, ReportKind.month, -5, now), isTrue);
        expect(await canGo(repo, ReportKind.month, -10, now), isTrue);
      });
    }
  });

  group('月边界：月初与月末', () {
    // 11 月 1 日是月初；11 月 30 日是月末。
    for (final DateTime now in <DateTime>[
      DateTime(2026, 11, 1, 0, 0),
      DateTime(2026, 11, 30, 23, 59),
    ]) {
      test('${now.day} 日：月报 offset -2 / -3 仍可往后翻', () async {
        expect(await canGo(repo, ReportKind.month, 0, now), isFalse);
        expect(await canGo(repo, ReportKind.month, -2, now), isTrue);
        expect(await canGo(repo, ReportKind.month, -3, now), isTrue);
      });
    }

    test('月报往回 5 期跨到 6 月，仍可往前推', () async {
      final DateTime now = DateTime(2026, 11, 15);
      final ReportView view = await repo.load(
        const ReportQuery(petId: 'pet-1', kind: ReportKind.month, offset: -5),
        now: now,
      );
      expect(view.period.start, DateTime(2026, 6, 1));
      expect(view.canGoNext, isTrue);
    });
  });

  group('跨年：12 月 31 日与 1 月 1 日', () {
    // 2027-01-01 是周五，属 ISO 2026-W53（12/28–1/3）。
    final DateTime newYear = DateTime(2027, 1, 1, 9);
    final DateTime yearEnd = DateTime(2026, 12, 31, 23, 30);

    for (final DateTime now in <DateTime>[newYear, yearEnd]) {
      test('${now.year}-${now.month}-${now.day}：周报连翻 3 期后 canGoNext 仍为真', () async {
        expect(await canGo(repo, ReportKind.week, 0, now), isFalse);
        expect(await canGo(repo, ReportKind.week, -1, now), isTrue);
        expect(await canGo(repo, ReportKind.week, -2, now), isTrue);
        expect(await canGo(repo, ReportKind.week, -3, now), isTrue);
      });

      test('${now.year}-${now.month}-${now.day}：月报连翻 3 期后 canGoNext 仍为真', () async {
        expect(await canGo(repo, ReportKind.month, 0, now), isFalse);
        expect(await canGo(repo, ReportKind.month, -1, now), isTrue);
        expect(await canGo(repo, ReportKind.month, -2, now), isTrue);
        expect(await canGo(repo, ReportKind.month, -3, now), isTrue);
      });
    }

    test('周报跨年往回 3 期落到 12 月中旬，周期不漂', () async {
      final DateTime now = DateTime(2027, 1, 1, 9);
      final ReportPeriod base = ReportPeriod.current(ReportKind.week, now: now);
      final ReportView view = await repo.load(
        const ReportQuery(petId: 'pet-1', kind: ReportKind.week, offset: -3),
        now: now,
      );
      expect(view.period, base.shifted(-3));
      expect(view.period.dayCount, 7);
      expect(view.canGoNext, isTrue);
    });

    test('月报跨年往回 2 期落到上一年 11 月', () async {
      final DateTime now = DateTime(2027, 1, 1, 9);
      final ReportView view = await repo.load(
        const ReportQuery(petId: 'pet-1', kind: ReportKind.month, offset: -2),
        now: now,
      );
      expect(view.period.start, DateTime(2026, 11, 1));
      expect(view.period.endExclusive, DateTime(2026, 12, 1));
      expect(view.canGoNext, isTrue);
    });
  });

  group('与左箭头对称：往回翻多少期都能原路返回', () {
    test('周报从 0 连翻到 -10，再逐期 +1 回来，每一期都允许往后翻', () async {
      final DateTime now = DateTime(2026, 11, 8, 10);
      for (int offset = -1; offset >= -10; offset--) {
        expect(
          await canGo(repo, ReportKind.week, offset, now),
          isTrue,
          reason: 'week offset=$offset 应该能往后翻',
        );
      }
      // 回到 0 立即禁止。
      expect(await canGo(repo, ReportKind.week, 0, now), isFalse);
    });

    test('月报同样', () async {
      final DateTime now = DateTime(2026, 11, 8, 10);
      for (int offset = -1; offset >= -10; offset--) {
        expect(
          await canGo(repo, ReportKind.month, offset, now),
          isTrue,
          reason: 'month offset=$offset 应该能往后翻',
        );
      }
      expect(await canGo(repo, ReportKind.month, 0, now), isFalse);
    });
  });
}
