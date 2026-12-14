/// 处方 → 待给剂量行（pending dose rows）的调度器。
///
/// 设计约束（卡 03FFB2FC / B 步，见 B-plan.md §2）：
/// 1. 这一层只做「时间窗展开 + 编排两个既有写口」，真实写入全部经
///    [PendingDoseSink] 注入，便于用 fake sink 零数据库单测；自身不引用
///    生成的实体类型，也不持有数据库连接字段。
/// 2. 日期展开复用 domain 的三个纯函数（[expandDailyAnchors] /
///    [expandInterval] / [doseDayAnchorOf]），**不复用**提醒模块那个按
///    「展开几个点」计数的函数：这里要的是「展开到某个时间边界」。
/// 3. 老处方（`doseUnit IS NULL`，v5 六列全空）一律跳过：不生成、不裁剪，
///    留孤儿优于误删历史行。
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../domain/dose_schedule.dart';

/// 调度器看到的一张处方快照（纯值对象，不含任何生成实体类型）。
class PrescriptionSnapshot {
  const PrescriptionSnapshot({
    required this.prescriptionId,
    required this.petId,
    required this.medicationIds,
    required this.timesPerDay,
    required this.startAtMs,
    required this.doseUnit,
    this.scheduleMode,
    this.repeatRule,
    this.doseTimesJson,
    this.endAtMs,
  });

  final String prescriptionId;
  final String petId;

  /// 处方 → 药品的反查结果（`medications.prescriptionId`）。
  final List<String> medicationIds;
  final int timesPerDay;
  final int startAtMs;

  /// NULL = 老处方（v5 六列全 NULL），入口直接跳过。
  final String? doseUnit;
  final String? scheduleMode;
  final String? repeatRule;
  final String? doseTimesJson;
  final int? endAtMs;
}

typedef PrescriptionSnapshotsLoader = Future<List<PrescriptionSnapshot>> Function();

/// 写口。两个方法签名与 `MedicationRepository` 既有方法逐字一致，
/// 因此 `implements` 不需要改那两个方法本体。
abstract class PendingDoseSink {
  Future<int> upsertPendingDoses({
    required String prescriptionId,
    required String petId,
    required List<DateTime> scheduledAts,
  });

  Future<int> pruneStalePendingDoses({
    required String medicationId,
    required Set<int> validScheduledAts,
    DateTime? now,
  });
}

class DoseScheduler {
  DoseScheduler({
    required PendingDoseSink sink,
    required PrescriptionSnapshotsLoader snapshots,
    DateTime Function()? now,
  }) {
    _sink = sink;
    _snapshots = snapshots;
    _now = now ?? DateTime.now;
  }

  late final PendingDoseSink _sink;
  late final PrescriptionSnapshotsLoader _snapshots;
  late final DateTime Function() _now;

  /// 启动补窗：遍历全部处方。
  Future<void> refreshAll() async {
    final List<PrescriptionSnapshot> all = await _snapshots();
    // D3 第 2 处（2026-11-22）：整轮只取一次 now。
    //
    // 以前每张处方各取一次 `_now()`，`refreshAll` 跨本地 00:00 时前后两张
    // 处方会落在不同的一天：后一批展开的是"新的一天起着"，而 prune 的
    // valid 集合也只含新窗口，于是**前一批当天还没打卡的 pending 行被当成
    // 过期行静默删除**。一整轮用同一个时刻，同一份数据永远得到同一个结论，
    // 测试也不必再跟真实时钟赛跑。
    final DateTime now = _now();
    for (final PrescriptionSnapshot s in all) {
      await _refreshOne(s, now);
    }
  }

  /// 建档 / 改档后补窗：只处理这一张处方。
  Future<void> refreshForPrescription(String id) async {
    final List<PrescriptionSnapshot> all = await _snapshots();
    final DateTime now = _now();
    for (final PrescriptionSnapshot s in all) {
      if (s.prescriptionId == id) {
        await _refreshOne(s, now);
      }
    }
  }

  Future<void> _refreshOne(PrescriptionSnapshot s, DateTime now) async {
    if (s.doseUnit == null) {
      debugPrint(
        'DoseScheduler: skip legacy prescription '
        '${s.prescriptionId} (doseUnit IS NULL)',
      );
      return;
    }
    if (s.medicationIds.isEmpty) return;

    final List<DateTime> ats = _expand(s, now);
    await _sink.upsertPendingDoses(
      prescriptionId: s.prescriptionId,
      petId: s.petId,
      scheduledAts: ats,
    );

    final Set<int> valid = <int>{
      for (final DateTime d in ats) d.millisecondsSinceEpoch,
    };
    // 空集合交 prune 会退化成 NOT IN () 恒真、把该药全部 pending 行删光。
    // 既有 pruneStalePendingDoses 内部也有这道保护，这里再守一次：
    // 展开异常时宁可留孤儿，也绝不触发一次数据全灭。
    if (valid.isEmpty) return;
    for (final String medId in s.medicationIds) {
      await _sink.pruneStalePendingDoses(
        medicationId: medId,
        validScheduledAts: valid,
        now: now,
      );
    }
  }

  /// 展开窗口上限（§12.8 第 4 条，2026-11-22）。
  ///
  /// 窗口以前是写死的：daily/weekly 14 天、interval 7 天，`endAt` 只当上界用。
  /// 于是「结束日在三个月后」的处方只会生成两周的待办，后面的时刻要等下一次
  /// 冷启动补窗才出现 —— 用户一键停药/改档之后不再重启 App，远期就没有提醒。
  /// 现在窗口至少覆盖到结束日（含结束日当天），只保留两道防爆上限：
  /// daily/weekly 最多一年；interval 最多 31 天（每小时一次的处方一年是 8760
  /// 行，没必要为了远期把首次建档拖成几十秒）。超上限的部分仍按老办法滚动补窗。
  static const int maxDailyWindowDays = 365;
  static const int maxIntervalWindowDays = 31;

  List<DateTime> _expand(PrescriptionSnapshot s, DateTime now) {
    final DateTime from = doseDayAnchorOf(now);
    final String? rule = s.repeatRule;
    final bool isInterval = rule != null && rule.startsWith('every:');
    final int capDays = isInterval ? maxIntervalWindowDays : maxDailyWindowDays;

    DateTime windowTo = from.add(Duration(days: isInterval ? 7 : 14));
    final int? endMs = s.endAtMs;
    if (endMs != null) {
      // 结束日当天仍算在疗程内（与 _endAtMs 的 23:59:59.999 口径一致），
      // 所以窗口要开到结束日的次日 0 点。
      final DateTime endDay = doseDayAnchorOf(
        DateTime.fromMillisecondsSinceEpoch(endMs),
      );
      final DateTime endWindow = endDay.add(const Duration(days: 1));
      if (endWindow.isAfter(windowTo)) {
        final DateTime cap = from.add(Duration(days: capDays));
        windowTo = endWindow.isAfter(cap) ? cap : endWindow;
      }
    }

    late final List<DateTime> ats;
    if (isInterval) {
      // interval 走真实时刻；窗口已按结束日/上限算好（原 D6 的 7 天是下限）。
      ats = expandInterval(
        from: from,
        to: windowTo,
        everyHours: _everyHoursOf(rule),
        firstDose: DateTime.fromMillisecondsSinceEpoch(_firstDoseOf(s)),
      );
    } else if (s.scheduleMode == 'once' || rule == null) {
      // once：1 条真实时刻（用户选的日期 + 时刻），保留定时提醒。
      ats = <DateTime>[DateTime.fromMillisecondsSinceEpoch(s.startAtMs)];
    } else {
      // daily / weekly：00:00 + 槽序号毫秒锚点，不排定时推送。
      ats = expandDailyAnchors(
        from: from,
        to: windowTo,
        weekdays: _weekdaysOf(rule),
        timesPerDay: s.timesPerDay,
      );
    }

    final DateTime startDay = doseDayAnchorOf(
      DateTime.fromMillisecondsSinceEpoch(s.startAtMs),
    );
    return ats.where((DateTime d) {
      if (doseDayAnchorOf(d).isBefore(startDay)) return false;
      if (endMs != null &&
          !d.isBefore(DateTime.fromMillisecondsSinceEpoch(endMs))) {
        return false;
      }
      return true;
    }).toList();
  }

  Set<int> _weekdaysOf(String? rule) {
    if (rule == null || rule == 'daily') {
      return <int>{1, 2, 3, 4, 5, 6, 7};
    }
    if (rule.startsWith('weekly:')) {
      final Set<int> days = <int>{};
      for (final String part in rule.substring('weekly:'.length).split(',')) {
        final int? d = int.tryParse(part.trim());
        if (d != null && d >= 1 && d <= 7) days.add(d);
      }
      return days;
    }
    // 不认识的 repeatRule：返回空集 → expandDailyAnchors 出空表 →
    // valid 空 → 不生成、不裁剪，绝不按 daily 排满 14 天。
    return <int>{};
  }

  int _everyHoursOf(String rule) {
    final String body = rule.startsWith('every:')
        ? rule.substring('every:'.length)
        : rule;
    final String digits = body.endsWith('h')
        ? body.substring(0, body.length - 1)
        : body;
    final int parsed = int.tryParse(digits) ?? 24;
    return parsed > 0 ? parsed : 24;
  }

  int _firstDoseOf(PrescriptionSnapshot s) {
    final String? raw = s.doseTimesJson;
    if (raw == null) return s.startAtMs;
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is List<dynamic> && decoded.isNotEmpty) {
        final Object? first = decoded.first;
        if (first is num) return first.toInt();
      }
    } on FormatException {
      // 坏 JSON：退回处方起始日，不让启动补窗整段抛。
    }
    return s.startAtMs;
  }
}
