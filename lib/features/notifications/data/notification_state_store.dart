import 'dart:convert';

import 'package:drift/drift.dart';

import '../../../data/db/app_database.dart';
import '../domain/daily_cap.dart';

/// 一条「本该弹出但没排上」的提醒记录（D3，2026-11-22）。
///
/// 为什么要有它：调度器只在内存里数 `scheduled`，排不上就 `continue` ——
/// 时刻滑过该点、插件抛错被吞、ROM 拒绝精确闹钟，三种情况在用户看来
/// 都是「这次就是没响」，事后无从核对。业主给的底线是「任何提醒时刻
/// 不许静默丢失」，所以把这些时刻落到 UiPrefs 里，留最近若干条可查。
class MissedReminder {
  const MissedReminder({
    required this.id,
    required this.title,
    required this.scheduledAtMs,
    required this.reason,
  });

  factory MissedReminder.fromJson(Map<String, dynamic> json) {
    return MissedReminder(
      id: '${json['id'] ?? ''}',
      title: '${json['title'] ?? ''}',
      scheduledAtMs: (json['scheduledAtMs'] as num?)?.toInt() ?? 0,
      reason: '${json['reason'] ?? ''}',
    );
  }

  final String id;
  final String title;
  final int scheduledAtMs;
  final String reason;

  DateTime get scheduledAt => DateTime.fromMillisecondsSinceEpoch(scheduledAtMs);

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'title': title,
        'scheduledAtMs': scheduledAtMs,
        'reason': reason,
      };

  @override
  String toString() => 'MissedReminder($id, ${scheduledAt.toIso8601String()}, $reason)';
}

/// 通知相关的小状态：当日投递计数、连续忽略连击、降级标记。
///
/// 全部落在既有 UiPrefs（键值表）里，**不新增表、不加列**，因此 schemaVersion
/// 保持 4，不需要迁移。写入方式照抄 SettingsRepository 的 upsert 写法。
class NotificationStateStore {
  NotificationStateStore(this.db);

  final AppDatabase db;

  static const String _capPrefix = 'notify.cap.';
  static const String _ignorePrefix = 'notify.ignore.';
  static const String _degradedPrefix = 'notify.degraded.';

  /// 漏排记录的键与保留条数。留 20 条足够回答「昨晚那次为什么没响」，
  /// 又不会把 UiPrefs 撑大（一条约 120 字节）。
  static const String missedKey = 'notify.missed';
  static const int maxMissedKept = 20;

  /// 读取当天已有的投递计数（跨启动保持上限）。
  Future<DailyCapState> loadCapState(DateTime day) async {
    final String suffix = dailyCapKey(petId: null, day: day).split('|').last;
    final List<UiPref> rows = await (db.select(db.uiPrefs)
          ..where((t) => t.key.like('$_capPrefix%|$suffix')))
        .get();
    final Map<String, int> counts = <String, int>{};
    for (final UiPref row in rows) {
      final String key = row.key.substring(_capPrefix.length);
      final int? value = int.tryParse(row.value);
      if (value != null) counts[key] = value;
    }
    return DailyCapState(counts);
  }

  /// 把过滤后的计数状态写回，并顺手清掉昨天及更早的键。
  Future<void> saveCapState(DailyCapState state, DateTime day) async {
    final String suffix = dailyCapKey(petId: null, day: day).split('|').last;
    final List<UiPref> stale = await (db.select(db.uiPrefs)
          ..where((t) => t.key.like('$_capPrefix%')))
        .get();
    await db.transaction(() async {
      for (final UiPref row in stale) {
        if (!row.key.endsWith('|$suffix')) {
          await (db.delete(db.uiPrefs)..where((t) => t.key.equals(row.key))).go();
        }
      }
      for (final MapEntry<String, int> entry in state.counts.entries) {
        await db.into(db.uiPrefs).insertOnConflictUpdate(
              UiPrefsCompanion.insert(
                key: '$_capPrefix${entry.key}',
                value: entry.value.toString(),
              ),
            );
      }
    });
  }

  /// 某个计划/剂量被连续忽略了几次。
  Future<int> loadIgnoreStreak(String businessId) async {
    final UiPref? row = await (db.select(db.uiPrefs)
          ..where((t) => t.key.equals('$_ignorePrefix$businessId')))
        .getSingleOrNull();
    return int.tryParse(row?.value ?? '') ?? 0;
  }

  /// 记录忽略次数；达到阈值时置降级标记。
  Future<int> bumpIgnoreStreak(String businessId) async {
    final int next = nextIgnoreStreak(await loadIgnoreStreak(businessId));
    await db.into(db.uiPrefs).insertOnConflictUpdate(
          UiPrefsCompanion.insert(
            key: '$_ignorePrefix$businessId',
            value: next.toString(),
          ),
        );
    if (shouldDegradeToInApp(next)) {
      await markDegraded(businessId);
    }
    return next;
  }

  /// 完成/跳过之后清零连击并撤销降级。
  ///
  /// **两条 delete 必须包在同一个事务里**：分开写会连发两次
  /// `tableUpdates`，而 `MedicationRepository.watch()` 监听了 `uiPrefs`。
  /// 在 widget 测试 `runAsync` 的真实异步域里，两次通知会把那条 `async*`
  /// 流连续唤醒重入 `load()`，实测 `flutter_tester` 直接进程级退出
  /// （EXIT=127，Dart 侧 try/catch 捕不到，是 native/sqlite 层的重入）。
  /// 事务把两条写合成一次通知，同时保证「连击与降级要么一起清、要么都
  /// 不清」，不留半状态。别拆回两条独立 await。
  Future<void> resetIgnoreStreak(String businessId) async {
    await db.transaction(() async {
      await (db.delete(db.uiPrefs)
            ..where((t) => t.key.equals('$_ignorePrefix$businessId')))
          .go();
      await (db.delete(db.uiPrefs)
            ..where((t) => t.key.equals('$_degradedPrefix$businessId')))
          .go();
    });
  }

  Future<void> markDegraded(String businessId) async {
    await db.into(db.uiPrefs).insertOnConflictUpdate(
          UiPrefsCompanion.insert(
            key: '$_degradedPrefix$businessId',
            value: '1',
          ),
        );
  }

  /// 该业务对象是否已降级为应用内待办（不再发系统通知）。
  Future<bool> isDegraded(String businessId) async {
    final UiPref? row = await (db.select(db.uiPrefs)
          ..where((t) => t.key.equals('$_degradedPrefix$businessId')))
        .getSingleOrNull();
    return row != null;
  }

  /// 一次性取出所有降级 id，供聚合时批量排除。
  Future<Set<String>> degradedIds() async {
    final List<UiPref> rows = await (db.select(db.uiPrefs)
          ..where((t) => t.key.like('$_degradedPrefix%')))
        .get();
    return <String>{
      for (final UiPref row in rows) row.key.substring(_degradedPrefix.length),
    };
  }

  /// 追加漏排记录，只留最近 [maxMissedKept] 条（新的在前）。
  ///
  /// 这里**不抛异常**：调用点在 `sync()` 的收尾路径上，记流水账失败不能
  /// 反过来把已经排好的通知弄成失败。
  Future<void> appendMissed(List<MissedReminder> missed) async {
    if (missed.isEmpty) return;
    try {
      final List<MissedReminder> kept = <MissedReminder>[
        ...missed,
        ...await loadMissed(),
      ];
      final List<MissedReminder> trimmed = kept.length > maxMissedKept
          ? kept.sublist(0, maxMissedKept)
          : kept;
      await db.into(db.uiPrefs).insertOnConflictUpdate(
            UiPrefsCompanion.insert(
              key: missedKey,
              value: jsonEncode(<Map<String, dynamic>>[
                for (final MissedReminder m in trimmed) m.toJson(),
              ]),
            ),
          );
    } catch (_) {
      // 记录流水账不该影响排期结果。
    }
  }

  /// 读出漏排记录（新的在前）。坏 JSON 当空表，不让一行脏数据打穿页面。
  Future<List<MissedReminder>> loadMissed() async {
    final UiPref? row = await (db.select(db.uiPrefs)
          ..where((t) => t.key.equals(missedKey)))
        .getSingleOrNull();
    final String? raw = row?.value;
    if (raw == null || raw.isEmpty) return const <MissedReminder>[];
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! List) return const <MissedReminder>[];
      return <MissedReminder>[
        for (final Object? item in decoded)
          if (item is Map<String, dynamic>) MissedReminder.fromJson(item),
      ];
    } on FormatException {
      return const <MissedReminder>[];
    }
  }

  /// 清空漏排记录（排障 / 测试用）。
  Future<void> clearMissed() async {
    await (db.delete(db.uiPrefs)..where((t) => t.key.equals(missedKey))).go();
  }
}
