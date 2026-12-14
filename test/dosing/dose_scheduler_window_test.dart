import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/features/dosing/data/dose_scheduler.dart';

/// §12.8 第 4 条（2026-11-22）：预生成窗口不许再写死。
///
/// 老行为：daily/weekly 固定 14 天、interval 固定 7 天，`endAt` 只当上界用。
/// 于是结束日在三个月后的处方只生成两周待办，剩下的必须等下一次冷启动补窗
/// —— 用户不重启 App 就没有提醒。这组用例钉住新口径：
/// 窗口至少覆盖到结束日（含结束日当天），并保留两道防爆上限。
///
/// 另钉 D3 第 2 处：`refreshAll` 整轮只取一次 now，避免跨本地 00:00 时
/// 前后两张处方落在不同的一天、后批把前批当天的 pending 当过期删掉。
final DateTime fixedNow = DateTime(2026, 3, 2, 9);
final int fixedStartMs = DateTime(2026, 3, 2).millisecondsSinceEpoch;

PrescriptionSnapshot snapshot({
  String prescriptionId = 'rx-1',
  List<String> medicationIds = const <String>['med-1'],
  int timesPerDay = 3,
  String? repeatRule = 'daily',
  int? endAtMs,
}) {
  return PrescriptionSnapshot(
    prescriptionId: prescriptionId,
    petId: 'pet-1',
    medicationIds: medicationIds,
    timesPerDay: timesPerDay,
    startAtMs: fixedStartMs,
    doseUnit: 'mg',
    scheduleMode: 'repeat',
    repeatRule: repeatRule,
    endAtMs: endAtMs,
  );
}

class WindowSink implements PendingDoseSink {
  final List<List<DateTime>> upserts = <List<DateTime>>[];
  final List<DateTime?> pruneNows = <DateTime?>[];

  @override
  Future<int> upsertPendingDoses({
    required String prescriptionId,
    required String petId,
    required List<DateTime> scheduledAts,
  }) async {
    upserts.add(List<DateTime>.unmodifiable(scheduledAts));
    return scheduledAts.length;
  }

  @override
  Future<int> pruneStalePendingDoses({
    required String medicationId,
    required Set<int> validScheduledAts,
    DateTime? now,
  }) async {
    pruneNows.add(now);
    return 0;
  }
}

Future<WindowSink> run(
  List<PrescriptionSnapshot> snapshots, {
  DateTime Function()? now,
}) async {
  final WindowSink sink = WindowSink();
  final DoseScheduler scheduler = DoseScheduler(
    sink: sink,
    snapshots: () async => snapshots,
    now: now ?? () => fixedNow,
  );
  await scheduler.refreshAll();
  return sink;
}

void main() {
  group('§12.8 第 4 条 预生成窗口覆盖到结束日', () {
    test('W1 daily 结束日在 60 天后：一次展开到结束日当天，不是 14 天', () async {
      final DateTime end = DateTime(2026, 5, 1, 23, 59, 59, 999); // fixedNow + 60 天
      final WindowSink sink = await run(
        <PrescriptionSnapshot>[snapshot(endAtMs: end.millisecondsSinceEpoch)],
      );

      final List<DateTime> ats = sink.upserts.single;
      // 3 月 2 日 → 5 月 1 日共 61 天，每天 3 次。
      expect(ats, hasLength(61 * 3));
      expect(ats.first, DateTime(2026, 3, 2));
      // 末条落在结束日当天第一个槽位（毫秒锚点 +2ms），说明结束日整天都在疗程内。
      expect(ats.last, DateTime(2026, 5, 1).add(const Duration(milliseconds: 2)));
    });

    test('W2 结束日在 20 天后的 interval：展开到结束日，不再停在 7 天', () async {
      final DateTime end = DateTime(2026, 3, 22, 23, 59, 59, 999);
      final WindowSink sink = await run(
        <PrescriptionSnapshot>[
          snapshot(repeatRule: 'every:12h', endAtMs: end.millisecondsSinceEpoch),
        ],
      );

      final List<DateTime> ats = sink.upserts.single;
      expect(ats, isNotEmpty);
      // 12 小时一剂、20 天 → 40 条左右；关键是越过老窗口第 7 天。
      expect(ats.length, greaterThan(40));
      expect(ats.last.isBefore(end), isTrue);
      expect(ats.last.difference(end).inHours.abs(), lessThanOrEqualTo(12));
    });

    test('W3 interval 结束日在一年后：受 31 天上限保护，不生成上千行', () async {
      final DateTime end = DateTime(2027, 3, 2, 23, 59, 59, 999);
      final WindowSink sink = await run(
        <PrescriptionSnapshot>[
          snapshot(repeatRule: 'every:1h', endAtMs: end.millisecondsSinceEpoch),
        ],
      );

      final List<DateTime> ats = sink.upserts.single;
      // 31 天 × 24 小时 ≈ 744 条，而不是 8760 条。
      expect(ats.length, lessThanOrEqualTo(31 * 24));
      expect(ats.length, greaterThan(30 * 24 - 24));
      expect(ats.last.isBefore(DateTime(2026, 4, 3)), isTrue);
    });

    test('W4 daily 结束日在一年后：受 365 天上限保护', () async {
      final DateTime end = DateTime(2028, 1, 1, 23, 59, 59, 999);
      final WindowSink sink = await run(
        <PrescriptionSnapshot>[snapshot(endAtMs: end.millisecondsSinceEpoch)],
      );

      final List<DateTime> ats = sink.upserts.single;
      expect(ats.length, lessThanOrEqualTo(365 * 3));
      expect(ats.length, greaterThan(364 * 3));
    });

    test('W5 没有结束日：仍是 14 天默认窗口（不因改动放大）', () async {
      final WindowSink sink = await run(<PrescriptionSnapshot>[snapshot()]);

      final List<DateTime> ats = sink.upserts.single;
      expect(ats, hasLength(14 * 3));
      expect(ats.last.isBefore(DateTime(2026, 3, 17)), isTrue);
    });

    test('W6 结束日早于默认窗口：按结束日收窄（不多生成）', () async {
      final DateTime end = DateTime(2026, 3, 5, 23, 59, 59, 999);
      final WindowSink sink = await run(
        <PrescriptionSnapshot>[snapshot(endAtMs: end.millisecondsSinceEpoch)],
      );

      final List<DateTime> ats = sink.upserts.single;
      // 3 月 2/3/4/5 四天，每天 3 次。
      expect(ats, hasLength(4 * 3));
      expect(ats.last.day, 5);
    });
  });

  group('D3 第 2 处：整轮只取一次 now', () {
    test('W7 两张处方用同一时刻展开，不因遍历而跨日', () async {
      int calls = 0;
      // 模拟"每取一次时钟就跨过 00:00"：调用次数越多时刻越晚。
      DateTime ticking() {
        calls++;
        // 第一次 03-02 09:00；若被再取一次就跨到 03-03 —— 于是"取几次"直接
        // 变成可断言的日期差，不再靠计时器。
        return DateTime(2026, 3, 2, 9).add(Duration(days: calls - 1));
      }

      final WindowSink sink = await run(
        <PrescriptionSnapshot>[
          snapshot(prescriptionId: 'rx-1', medicationIds: const <String>['med-1']),
          snapshot(prescriptionId: 'rx-2', medicationIds: const <String>['med-2']),
        ],
        now: ticking,
      );

      expect(sink.upserts, hasLength(2));
      // 两张处方展开出来的第一天必须相同 —— 同一次 refreshAll 里没有"跨日"。
      expect(sink.upserts[0].first, sink.upserts[1].first);
      expect(sink.upserts[0].first, DateTime(2026, 3, 2));
      // prune 收到的 now 也必须是同一个。
      expect(sink.pruneNows[0], sink.pruneNows[1]);
      // 时钟只被取了一次。
      expect(calls, 1);
    });
  });
}
