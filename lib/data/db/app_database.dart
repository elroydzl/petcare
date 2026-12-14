import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'tables.dart';
import 'tables_v2.dart';

part 'app_database.g.dart';

/// 数据库版本历史：
/// v1 = 核心 13 张业务表（宠物/事件/疫苗/驱虫/用药/体重/计划/日常/用品…）
/// v2 = 剂量与喂食四表 + 食物热量库 + 同步冲突留痕
/// v3 = supplies.usage_per_day（每天用量）
/// v4 = daily_logs.food_item_id（进食记录挂到具体粮）
/// v5 = prescriptions 六列：用药计划表单重设计（PRD v0.9 §12）
/// v6 = 16 张同步表的 rev 自增触发器（C5「rev 高者胜」真正成立）
/// v7 = pets.size_tier：体型档（PRD §10 A2，品种表/体重自动推算，界面不展示）
///
/// v8 = senior_check_ins：老年问卷答案（FUT-001 口径③④，按 `taken_at` 分期存）
///
/// v9 = analytics_events：本地埋点事件（PRD §7，14 个事件，只记动作不记内容值）
///
/// v10 = plans.times_of_day_json：一天多个提醒时刻（FUT-004）。可空列，
///       老计划保持 NULL 继续走「一天一次」单点路径。
///
/// 每次 schema 变更必须：改表定义 → version+1 → 写 onUpgrade 分支 →
/// 在 test/data/migration_v1_to_v5_test.dart 里加一个"旧库升新库"用例。
@DriftDatabase(
  tables: <Type>[
    // v1
    Pets,
    Weights,
    HealthEvents,
    Attachments,
    Vaccines,
    Dewormings,
    Prescriptions,
    Medications,
    MedicationDoses,
    Plans,
    PlanLogs,
    DailyLogs,
    Supplies,
    SupplyPurchases,
    // v2
    SpeciesProfiles,
    RedlineRules,
    FoodItems,
    FeedingPlans,
    UiPrefs,
    AppMeta,
    SyncConflicts,
    // v8
    SeniorCheckIns,
    // v9
    AnalyticsEvents,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  /// 打开设备上的真实数据库文件（Android 走应用私有目录）。
  static Future<AppDatabase> open() async {
    final Directory dir = await getApplicationDocumentsDirectory();
    final File file = File(p.join(dir.path, 'petcare.sqlite'));
    return AppDatabase(_openConnection(file));
  }

  /// 测试用：内存库，每次都是干净 schema。
  factory AppDatabase.memory() => AppDatabase(NativeDatabase.memory());

  @override
  int get schemaVersion => 10;

  /// 带 `rev` 列的 17 张业务表：tables.dart 15 张 + tables_v2.dart 2 张。
  ///
  /// [SyncableTable] 的注释写着「rev 每次写入 +1」，但在 v5 之前全仓没有
  /// 任何一处真的自增 —— 新写入一律是默认值 1。于是 C5 裁决的「合并时 rev
  /// 高者胜」实际退化成「本地永远赢，包内只补新增行」。
  ///
  /// v6 把这条约定落到数据库层：任何 UPDATE 只要没显式改 rev，就自动 +1。
  /// 用触发器而不是改每个 repository，是因为写路径有十几处、还包含
  /// `customUpdate` 与导入恢复，改 repository 一定会漏。
  static const List<String> _revTables = <String>[
    'pets',
    'weights',
    'health_events',
    'attachments',
    'vaccines',
    'dewormings',
    'prescriptions',
    'medications',
    'medication_doses',
    'plans',
    'plan_logs',
    'daily_logs',
    'supplies',
    'supply_purchases',
    'food_items',
    'feeding_plans',
    // v8
    'senior_check_ins',
  ];

  /// 建 17 个 rev 自增触发器。onCreate 与每次升级到新版本时各调一次。
  ///
  /// 必须先 DROP 再 CREATE：`CREATE TRIGGER IF NOT EXISTS` 遇到同名触发器
  /// 会直接跳过，定义改了也不生效，升级时就变成「以为改了其实没改」。
  ///
  /// `WHEN NEW.rev = OLD.rev` 同时起两个作用：
  /// 1. 调用方显式写了新 rev（合并 / 恢复 / 回滚）时不动它；
  /// 2. 触发器自己那条 UPDATE 把 rev 改成 OLD+1 后条件不再成立，
  ///    所以不会递归。
  Future<void> _createRevTriggers() async {
    for (final String table in _revTables) {
      await customStatement('DROP TRIGGER IF EXISTS ${table}_rev_bump');
      await customStatement('''
CREATE TRIGGER ${table}_rev_bump
AFTER UPDATE ON $table
WHEN NEW.rev = OLD.rev
BEGIN
  UPDATE $table SET rev = OLD.rev + 1 WHERE id = NEW.id;
END''');
    }
  }

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (Migrator m) async {
      await m.createAll();
      await _createRevTriggers();
    },
    onUpgrade: (Migrator m, int from, int to) async {
      if (from < 2) {
        // v1 → v2：只新增表，不动已有列，所以是纯前向兼容迁移。
        await m.createTable(speciesProfiles);
        await m.createTable(redlineRules);
        await m.createTable(foodItems);
        await m.createTable(feedingPlans);
        await m.createTable(uiPrefs);
        await m.createTable(appMeta);
        await m.createTable(syncConflicts);
      }
      if (from < 3) {
        // v2 → v3：用品表加「每天用量」，用来算「还够用多久」。
        // 只加可空列，老数据仍是 NULL，界面会退化成只显示剩余百分比。
        await m.addColumn(supplies, supplies.usagePerDay);
      }
      if (from < 4) {
        // v3 → v4：进食记录挂到具体某款粮上，喂食页才能按粮查历史。
        // 只加可空列，老记录仍是 NULL，历史列表里不会凭空多出东西。
        await m.addColumn(dailyLogs, dailyLogs.foodItemId);
      }
      if (from < 5) {
        // v4 → v5：用药计划表单重设计（PRD v0.9 §12）。
        //
        // 六列全部可空，老处方保持 NULL 继续走「按体重换算」老路径，
        // 新表单写入的处方才有值。**不重写、不搬迁任何老行** ——
        // 迁移写错是唯一会丢用户数据的地方，所以这里只做加法。
        await m.addColumn(prescriptions, prescriptions.repeatRule);
        await m.addColumn(prescriptions, prescriptions.scheduleMode);
        await m.addColumn(prescriptions, prescriptions.singleDoseValue);
        await m.addColumn(prescriptions, prescriptions.doseUnit);
        await m.addColumn(prescriptions, prescriptions.unitPerPiece);
        await m.addColumn(prescriptions, prescriptions.doseTimesJson);
      }
      // v5 → v6 本来是「在这里建 rev 触发器」。从 v8 起这条挪到了迁移链末尾：
      // 触发器要覆盖 `_revTables` 的全部表，而 v8 的表是在 `from < 8` 里才创建的，
      // 先在 `from < 6` 建就会对还不存在的 senior_check_ins 报
      // 「no such table」。现在只在一个地方建，且那时所有表都已就位。
      if (from < 7) {
        // v6 → v7：pets 加体型档。只加可空列，老档案保持 NULL，
        // 由 PetRepository.backfillSizeTiers() 按品种表/体重补 —— 迁移里
        // 不查业务表（迁移期读数据是丢数据的主要来源）。
        await m.addColumn(pets, pets.sizeTier);
      }
      if (from < 8) {
        // v7 → v8：老年问卷答案表（FUT-001 口径③④）。纯新增表，不动老数据；
        // 新表带 rev 列，所以触发器要连这张一起重建（_createRevTriggers 里
        // 已经包含它，DROP + CREATE 对已存在的那 16 个是幂等的）。
        await m.createTable(seniorCheckIns);
        await _createRevTriggers();
      }
      if (from < 9) {
        // v8 → v9：本地埋点事件表（PRD §7）。纯新增表，不动老数据。
        //
        // 它不在 `_revTables` 里：埋点只追加、不合并、不同步，没有「rev 高者胜」
        // 这回事，建触发器只会让每次写入多一次无意义的 UPDATE。
        await m.createTable(analyticsEvents);
      }
      if (from < 10) {
        // v9 → v10：plans 加「一天多个提醒时刻」（FUT-004）。只加可空列，
        // 老计划保持 NULL —— 它们的语义仍然是「next_due_at 那一个点」，
        // 迁移不给任何一条老计划凭空补时刻（那会变成迁移在改用户日程）。
        await m.addColumn(plans, plans.timesOfDayJson);
      }
    },
    beforeOpen: (OpeningDetails details) async {
      // 外键默认关闭，必须显式打开，否则 references 只是注释。
      await customStatement('PRAGMA foreign_keys = ON');
      // 每次启动做一次轻量完整性检查：上次异常退出留下的损坏能早发现。
      final List<QueryRow> check = await customSelect('PRAGMA quick_check')
          .get();
      if (check.isNotEmpty &&
          check.first.data.values.first.toString() != 'ok') {
        throw StateError('数据库完整性检查失败：${check.first.data.values.first}');
      }
    },
  );
}

LazyDatabase _openConnection(File file) {
  return LazyDatabase(() async {
    return NativeDatabase.createInBackground(file);
  });
}
