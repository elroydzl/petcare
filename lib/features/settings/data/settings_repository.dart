import 'dart:io';

import 'package:drift/drift.dart';

import '../../../data/db/app_database.dart';
import '../data/backup_service.dart';

/// 设置页要显示的东西：本地有多少数据、上次备份是什么时候、自动备份开没开。
class LocalStats {
  const LocalStats({
    required this.petCount,
    required this.recordCount,
    required this.attachmentCount,
    required this.lastAutoBackupAt,
    required this.lastManualBackupAt,
    required this.autoBackupEnabled,
  });

  final int petCount;
  final int recordCount;
  final int attachmentCount;
  final DateTime? lastAutoBackupAt;
  final DateTime? lastManualBackupAt;
  final bool autoBackupEnabled;

  String get lastBackupText {
    final DateTime? latest = _later(lastAutoBackupAt, lastManualBackupAt);
    if (latest == null) return '还没备份过';
    final DateTime now = DateTime.now();
    final Duration gap = now.difference(latest);
    if (gap.inMinutes < 1) return '刚刚';
    if (gap.inHours < 1) return '${gap.inMinutes} 分钟前';
    if (gap.inHours < 24) return '${gap.inHours} 小时前';
    return '${gap.inDays} 天前';
  }

  static DateTime? _later(DateTime? a, DateTime? b) {
    if (a == null) return b;
    if (b == null) return a;
    return a.isAfter(b) ? a : b;
  }
}

class SettingsRepository {
  SettingsRepository(this.db, [BackupService? backup])
    : backup = backup ?? BackupService(db);

  final AppDatabase db;
  final BackupService backup;

  static const String _autoBackupKey = 'backup.auto_enabled';

  Future<LocalStats> loadStats() async {
    final int petCount = await _countWhere(
      db.pets,
      ($PetsTable t) => t.deletedAt.isNull(),
    );
    final int weights = await _countWhere(
      db.weights,
      ($WeightsTable t) => t.deletedAt.isNull(),
    );
    final int events = await _countWhere(
      db.healthEvents,
      ($HealthEventsTable t) => t.deletedAt.isNull(),
    );
    final int doses = await _countWhere(
      db.medicationDoses,
      ($MedicationDosesTable t) => t.deletedAt.isNull(),
    );
    final int logs = await _countWhere(
      db.dailyLogs,
      ($DailyLogsTable t) => t.deletedAt.isNull(),
    );
    final int planLogs = await _countWhere(
      db.planLogs,
      ($PlanLogsTable t) => t.deletedAt.isNull(),
    );
    final int vaccines = await _countWhere(
      db.vaccines,
      ($VaccinesTable t) => t.deletedAt.isNull(),
    );
    final int dewormings = await _countWhere(
      db.dewormings,
      ($DewormingsTable t) => t.deletedAt.isNull(),
    );
    final int attachments = await _countWhere(
      db.attachments,
      ($AttachmentsTable t) => t.deletedAt.isNull(),
    );

    final List<File> autos = await backup.listBackups(kind: 'auto');
    final List<File> manuals = await backup.listBackups(kind: 'manual');

    return LocalStats(
      petCount: petCount,
      recordCount:
          weights + events + doses + logs + planLogs + vaccines + dewormings,
      attachmentCount: attachments,
      lastAutoBackupAt: autos.isEmpty ? null : _mtime(autos.first),
      lastManualBackupAt: manuals.isEmpty ? null : _mtime(manuals.first),
      autoBackupEnabled: await autoBackupEnabled(),
    );
  }

  Future<bool> autoBackupEnabled() async {
    final UiPref? pref =
        await (db.select(db.uiPrefs)
              ..where(($UiPrefsTable t) => t.key.equals(_autoBackupKey)))
            .getSingleOrNull();
    // 默认开：本地优先的产品，用户丢掉数据是不可接受的默认结果。
    return pref?.value != 'off';
  }

  Future<void> setAutoBackupEnabled(bool enabled) async {
    await db
        .into(db.uiPrefs)
        .insertOnConflictUpdate(
          UiPrefsCompanion.insert(
            key: _autoBackupKey,
            value: enabled ? 'on' : 'off',
          ),
        );
  }

  /// 启动时的每周自动快照（BUG-017 / ADR-009）。
  ///
  /// 不引 WorkManager：Local-first 的备份不要求"准点"，只要求"不丢"。
  /// App 启动时看一眼最近一份 auto 备份的文件名时间戳，超过 [intervalDays]
  /// 天就补一份——用户一周内至少会被提醒拉回来一次，这个检查点足够。
  /// 零原生代码、零新依赖、不开后台进程；任何一步失败都只影响这一次，
  /// 由调用方兜底记 CrashLog，绝不阻断启动。
  ///
  /// 返回本次是否新建了备份。
  Future<bool> maybeWeeklyBackup({DateTime? now, int intervalDays = 7}) async {
    final DateTime stamp = now ?? DateTime.now();
    if (!await autoBackupEnabled()) return false;
    final List<File> autos = await backup.listBackups(kind: 'auto');
    if (autos.isNotEmpty) {
      final DateTime last = _mtime(autos.first);
      if (stamp.difference(last).inDays < intervalDays) {
        return false; // 上次备份还在窗口内，什么都不用做
      }
    }
    await backup.createBackup(kind: 'auto', now: stamp);
    return true;
  }

  /// 清空业务数据，保留物种档案与红线规则（那是种子数据，不是用户数据）。
  /// 清空前先做一次 auto 备份，属于「危险操作前留后路」。
  Future<File> clearAllData() async {
    final File safety = await backup.createBackup(kind: 'auto');
    await db.transaction(() async {
      for (final String table in <String>[
        'medication_doses',
        'medications',
        'prescriptions',
        'plan_logs',
        'plans',
        'daily_logs',
        'attachments',
        'health_events',
        'weights',
        'vaccines',
        'dewormings',
        'supplies',
        'supply_purchases',
        'feeding_plans',
        'food_items',
        // v8：带 pets(id) 外键约束，必须在 DELETE FROM "pets" 之前清空，
        // 否则在 PRAGMA foreign_keys = ON 下会触发 FOREIGN KEY constraint failed。
        'senior_check_ins',
        'sync_conflicts',
        // v9：埋点也属于「用户数据」，清空要一起清 —— 否则清完还留着
        // 一份「清空之前用过什么」的记录，与「清空」的语义相悖。
        'analytics_events',
        'pets',
      ]) {
        await db.customStatement('DELETE FROM "$table"');
      }
    });
    // PC-018：DELETE 走的是 customStatement，drift 明确不通知流查询。
    // 事务提交后补发一次表更新，首页/计划页/时间轴的 watch 才会自己刷新，
    // 不用等用户冷启动 App。
    backup.notifyAllTables();
    return safety;
  }

  Future<int> _countWhere<T extends Table, D>(
    TableInfo<T, D> table,
    Expression<bool> Function(T t) filter,
  ) async {
    final List<D> rows = await (db.select(table)..where(filter)).get();
    return rows.length;
  }

  static DateTime _mtime(File f) {
    final String name = f.path.split(RegExp(r'[\\/]')).last;
    // 文件名里带了时间戳（petcare-auto-20261105-230011.petcare），
    // 比 file stat 更可靠：拷贝过之后 mtime 会变，但内容时间不变。
    final RegExpMatch? m = RegExp(r'(\d{8})-(\d{6})').firstMatch(name);
    if (m != null) {
      final String d = m.group(1)!;
      final String t = m.group(2)!;
      final DateTime? parsed = DateTime.tryParse(
        '${d.substring(0, 4)}-${d.substring(4, 6)}-${d.substring(6, 8)}T'
        '${t.substring(0, 2)}:${t.substring(2, 4)}:${t.substring(4, 6)}',
      );
      if (parsed != null) return parsed;
    }
    return f.statSync().modified;
  }
}
