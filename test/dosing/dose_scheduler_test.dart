import 'package:flutter/foundation.dart' show DebugPrintCallback, debugPrint;
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/features/dosing/data/dose_scheduler.dart';

/// 卡 03FFB2FC 第 6 步：DoseScheduler 时间窗展开与写口编排。
///
/// 这里不碰 drift：scheduler 的写口被抽象成 [PendingDoseSink]，所有窗口语义都
/// 通过 FakeSink 记录下来的 `scheduledAts` / `validScheduledAts` 验证。
final DateTime fixedNow = DateTime(2026, 3, 2, 9);
final int fixedStartMs = DateTime(2026, 3, 2).millisecondsSinceEpoch;

Future<void> runRefresh(FakeSink sink, PrescriptionSnapshot s) async {
  final DoseScheduler scheduler = DoseScheduler(
    sink: sink,
    snapshots: () async => <PrescriptionSnapshot>[s],
    now: () => fixedNow,
  );
  await scheduler.refreshAll();
}

PrescriptionSnapshot snapshot({
  String prescriptionId = 'rx-1',
  String petId = 'pet-1',
  List<String> medicationIds = const <String>['med-1'],
  int timesPerDay = 3,
  int? startAtMs,
  String? doseUnit = 'mg',
  String? scheduleMode = 'repeat',
  String? repeatRule = 'daily',
  String? doseTimesJson,
  int? endAtMs,
}) {
  return PrescriptionSnapshot(
    prescriptionId: prescriptionId,
    petId: petId,
    medicationIds: medicationIds,
    timesPerDay: timesPerDay,
    startAtMs: startAtMs ?? fixedStartMs,
    doseUnit: doseUnit,
    scheduleMode: scheduleMode,
    repeatRule: repeatRule,
    doseTimesJson: doseTimesJson,
    endAtMs: endAtMs,
  );
}

void main() {
  test('daily 14 天窗口按次数生成锚点', () async {
    final FakeSink sink = FakeSink();
    await runRefresh(sink, snapshot());

    final List<DateTime> ats = sink.upserts.single.scheduledAts;
    expect(ats, hasLength(42));
    expect(
      ats.sublist(0, 3),
      orderedEquals(<DateTime>[
        DateTime(2026, 3, 2),
        DateTime(2026, 3, 2).add(const Duration(milliseconds: 1)),
        DateTime(2026, 3, 2).add(const Duration(milliseconds: 2)),
      ]),
    );
    expect(ats.last, DateTime(2026, 3, 15).add(const Duration(milliseconds: 2)));
    expect(sink.prunes, hasLength(1));
    expect(sink.prunes.single.medicationId, 'med-1');
    expect(sink.prunes.single.validScheduledAts, hasLength(42));
  });

  test('daily 窗口严格 [from,to)', () async {
    final FakeSink sink = FakeSink();
    await runRefresh(sink, snapshot());

    final List<DateTime> ats = sink.upserts.single.scheduledAts;
    expect(ats.first, DateTime(2026, 3, 2));
    expect(ats.any((DateTime d) => d.isBefore(DateTime(2026, 3, 2))), isFalse);
    expect(ats.any((DateTime d) => !d.isBefore(DateTime(2026, 3, 16))), isFalse);
    expect(ats.last, DateTime(2026, 3, 15).add(const Duration(milliseconds: 2)));
  });

  test('weekly:1,3,5 只展开指定星期', () async {
    final FakeSink sink = FakeSink();
    await runRefresh(sink, snapshot(repeatRule: 'weekly:1,3,5', timesPerDay: 2));

    final List<DateTime> ats = sink.upserts.single.scheduledAts;
    expect(ats, hasLength(12));
    expect(ats.every((DateTime d) => <int>{1, 3, 5}.contains(d.weekday)), isTrue);
    expect(ats.map((DateTime d) => '${d.year}-${d.month}-${d.day}').toSet(), hasLength(6));
    expect(ats.first.millisecond, 0);
    expect(ats[1].millisecond, 1);
  });

  test('timesPerDay<=0 或空 weekdays 不生成行', () async {
    final FakeSink zeroTimes = FakeSink();
    await runRefresh(zeroTimes, snapshot(timesPerDay: 0));
    expect(zeroTimes.upserts.single.scheduledAts, isEmpty);
    expect(zeroTimes.prunes, isEmpty);

    final FakeSink emptyWeekdays = FakeSink();
    await runRefresh(emptyWeekdays, snapshot(repeatRule: 'weekly:9'));
    expect(emptyWeekdays.upserts.single.scheduledAts, isEmpty);
    expect(emptyWeekdays.prunes, isEmpty);
  });

  test('interval every:8h 生成 7 天真实时刻', () async {
    final FakeSink sink = FakeSink();
    final int firstDoseMs = DateTime(2026, 3, 2).millisecondsSinceEpoch;
    await runRefresh(
      sink,
      snapshot(
        scheduleMode: 'repeat',
        repeatRule: 'every:8h',
        doseTimesJson: '[$firstDoseMs]',
        timesPerDay: 1,
      ),
    );

    final List<DateTime> ats = sink.upserts.single.scheduledAts;
    expect(ats, hasLength(21));
    expect(ats.first, DateTime(2026, 3, 2));
    expect(ats[1], DateTime(2026, 3, 2, 8));
    expect(ats.last, DateTime(2026, 3, 8, 16));
    for (int i = 1; i < ats.length; i++) {
      expect(ats[i].difference(ats[i - 1]), const Duration(hours: 8));
    }
  });

  test('every:Nh 的 N 参与步进', () async {
    final FakeSink sink = FakeSink();
    final int firstDoseMs = DateTime(2026, 3, 2).millisecondsSinceEpoch;
    await runRefresh(
      sink,
      snapshot(
        scheduleMode: 'repeat',
        repeatRule: 'every:12h',
        doseTimesJson: '[$firstDoseMs]',
        timesPerDay: 1,
      ),
    );

    final List<DateTime> ats = sink.upserts.single.scheduledAts;
    expect(ats, hasLength(14));
    expect(ats.first, DateTime(2026, 3, 2));
    expect(ats[1], DateTime(2026, 3, 2, 12));
    for (int i = 1; i < ats.length; i++) {
      expect(ats[i].difference(ats[i - 1]), const Duration(hours: 12));
    }
  });

  test('firstDose 早于 from 时向前对齐但不搬原点', () async {
    final FakeSink sink = FakeSink();
    final DateTime early = DateTime(2026, 2, 28, 6);
    await runRefresh(
      sink,
      snapshot(
        scheduleMode: 'repeat',
        repeatRule: 'every:8h',
        startAtMs: early.millisecondsSinceEpoch,
        doseTimesJson: '[${early.millisecondsSinceEpoch}]',
        timesPerDay: 1,
      ),
    );

    final List<DateTime> ats = sink.upserts.single.scheduledAts;
    expect(ats.first, DateTime(2026, 3, 2, 6));
    for (int i = 1; i < ats.length; i++) {
      expect(ats[i].difference(ats[i - 1]), const Duration(hours: 8));
    }
    expect(ats.any((DateTime d) => d.isBefore(DateTime(2026, 3, 2))), isFalse);
  });

  test('once 处方只生成 1 条真实时刻', () async {
    final FakeSink sink = FakeSink();
    final DateTime onceAt = DateTime(2026, 3, 3, 14, 30);
    await runRefresh(
      sink,
      snapshot(
        scheduleMode: 'once',
        repeatRule: null,
        startAtMs: onceAt.millisecondsSinceEpoch,
        timesPerDay: 1,
      ),
    );

    final List<DateTime> ats = sink.upserts.single.scheduledAts;
    expect(ats, orderedEquals(<DateTime>[onceAt]));
    expect(
      sink.prunes.single.validScheduledAts,
      <int>{onceAt.millisecondsSinceEpoch},
    );
  });

  test('endAt 与展开窗口取交集', () async {
    final FakeSink sink = FakeSink();
    await runRefresh(
      sink,
      snapshot(
        timesPerDay: 1,
        endAtMs: DateTime(2026, 3, 4, 12).millisecondsSinceEpoch,
      ),
    );

    final List<DateTime> ats = sink.upserts.single.scheduledAts;
    expect(ats, hasLength(3));
    expect(ats.first, DateTime(2026, 3, 2));
    expect(ats.last, DateTime(2026, 3, 4));
    expect(ats.any((DateTime d) => !d.isBefore(DateTime(2026, 3, 4, 12))), isFalse);
  });

  test('startAt 的日下界过滤更早日期', () async {
    final FakeSink sink = FakeSink();
    final int firstDoseMs = DateTime(2026, 3, 2).millisecondsSinceEpoch;
    await runRefresh(
      sink,
      snapshot(
        scheduleMode: 'repeat',
        repeatRule: 'every:24h',
        startAtMs: DateTime(2026, 3, 4).millisecondsSinceEpoch,
        doseTimesJson: '[$firstDoseMs]',
        timesPerDay: 1,
      ),
    );

    final List<DateTime> ats = sink.upserts.single.scheduledAts;
    expect(ats.first, DateTime(2026, 3, 4));
    expect(ats, hasLength(5));
    expect(ats.any((DateTime d) => d.isBefore(DateTime(2026, 3, 4))), isFalse);
  });

  test('doseUnit IS NULL 的老处方跳过补窗', () async {
    final DebugPrintCallback original = debugPrint;
    final List<String> logs = <String>[];
    debugPrint = (String? message, {int? wrapWidth}) {
      logs.add(message ?? '');
    };
    addTearDown(() {
      debugPrint = original;
    });

    final FakeSink sink = FakeSink();
    await runRefresh(sink, snapshot(prescriptionId: 'rx-legacy', doseUnit: null));

    expect(sink.upserts, isEmpty);
    expect(sink.prunes, isEmpty);
    expect(logs.join('\n'), contains('skip legacy prescription rx-legacy'));
    expect(logs.join('\n'), contains('doseUnit IS NULL'));
  });

  test('坏 doseTimesJson 回退 startAtMs 作首剂', () async {
    final FakeSink sink = FakeSink();
    final DateTime startAt = DateTime(2026, 3, 2, 6);
    await runRefresh(
      sink,
      snapshot(
        scheduleMode: 'repeat',
        repeatRule: 'every:24h',
        startAtMs: startAt.millisecondsSinceEpoch,
        doseTimesJson: '{oops',
        timesPerDay: 1,
      ),
    );

    final List<DateTime> ats = sink.upserts.single.scheduledAts;
    expect(ats, hasLength(7));
    expect(ats.first, startAt);
    for (int i = 1; i < ats.length; i++) {
      expect(ats[i].difference(ats[i - 1]), const Duration(hours: 24));
    }
  });

  test('未知 repeatRule 不生成行且不 prune', () async {
    final FakeSink sink = FakeSink();
    await runRefresh(sink, snapshot(scheduleMode: 'repeat', repeatRule: 'monthly:1'));

    expect(sink.upserts.single.scheduledAts, isEmpty);
    expect(sink.prunes, isEmpty);
  });

  test('重复刷新 validScheduledAts 幂等不变', () async {
    final FakeSink sink = FakeSink();
    final PrescriptionSnapshot s = snapshot(timesPerDay: 2);
    final DoseScheduler scheduler = DoseScheduler(
      sink: sink,
      snapshots: () async => <PrescriptionSnapshot>[s],
      now: () => fixedNow,
    );

    await scheduler.refreshAll();
    await scheduler.refreshAll();

    expect(sink.upserts, hasLength(2));
    expect(sink.prunes, hasLength(2));
    expect(sink.upserts[0].scheduledAts, orderedEquals(sink.upserts[1].scheduledAts));
    expect(
      sink.prunes[0].validScheduledAts,
      unorderedEquals(sink.prunes[1].validScheduledAts),
    );
  });
}

class UpsertCall {
  const UpsertCall({
    required this.prescriptionId,
    required this.petId,
    required this.scheduledAts,
  });

  final String prescriptionId;
  final String petId;
  final List<DateTime> scheduledAts;
}

class PruneCall {
  const PruneCall({
    required this.medicationId,
    required this.validScheduledAts,
    required this.now,
  });

  final String medicationId;
  final Set<int> validScheduledAts;
  final DateTime? now;
}

class FakeSink implements PendingDoseSink {
  final List<UpsertCall> upserts = <UpsertCall>[];
  final List<PruneCall> prunes = <PruneCall>[];

  @override
  Future<int> upsertPendingDoses({
    required String prescriptionId,
    required String petId,
    required List<DateTime> scheduledAts,
  }) async {
    upserts.add(
      UpsertCall(
        prescriptionId: prescriptionId,
        petId: petId,
        scheduledAts: List<DateTime>.unmodifiable(scheduledAts),
      ),
    );
    return scheduledAts.length;
  }

  @override
  Future<int> pruneStalePendingDoses({
    required String medicationId,
    required Set<int> validScheduledAts,
    DateTime? now,
  }) async {
    prunes.add(
      PruneCall(
        medicationId: medicationId,
        validScheduledAts: Set<int>.unmodifiable(validScheduledAts),
        now: now,
      ),
    );
    return 0;
  }
}
