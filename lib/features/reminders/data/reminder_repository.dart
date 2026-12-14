import 'dart:async';

import 'package:drift/drift.dart';

import '../../../core/id.dart';
import '../../../data/db/app_database.dart';
import '../../notifications/data/notification_state_store.dart';
import '../../notifications/data/reminder_reschedule.dart';
import '../domain/day_times.dart';
import '../domain/repeat_rule.dart';

/// 一条待办。列表里只出现需要人看的字段，别把整行表丢给 UI。
class ReminderItem {
  const ReminderItem({
    required this.planId,
    required this.petId,
    required this.petName,
    required this.kind,
    required this.title,
    required this.dueAt,
    required this.repeatRule,
    required this.enabled,
    required this.ignoreStreak,
    this.lastDoneAt,
    this.timesOfDay = const <int>[],
  });

  final String planId;
  final String petId;
  final String petName;
  final String kind;
  final String title;
  final DateTime dueAt;
  final String? repeatRule;
  final bool enabled;

  /// 连续被忽略的次数：用来做「这条提醒可能不重要」的温和降级，而不是继续催。
  final int ignoreStreak;
  final DateTime? lastDoneAt;

  /// 一天内的多个提醒时刻（当天分钟数，升序）。空 = 一天只提醒一次。
  ///
  /// 界面上「08:00 / 16:00」那行字就是它；[labelFor] 只说明日期，
  /// 多个时刻时还要把时刻一起报出来，否则用户看不出这条今天要响几次。
  final List<int> timesOfDay;

  String labelFor(DateTime now) => dueLabel(dueAt, now);
  String get repeatLabel => describeRepeatRule(repeatRule);
  bool isOverdueFor(DateTime now) => daysFromToday(dueAt, now) < 0;
  bool isTodayFor(DateTime now) => daysFromToday(dueAt, now) <= 0;
  bool isWithin(DateTime now, int days) => daysFromToday(dueAt, now) <= days;
}

/// 一次查询的完整结果。UI 只认这个结构，不自己再分组。
class ReminderView {
  const ReminderView({
    required this.items,
    required this.petCount,
    required this.pets,
    required this.now,
  });

  final List<ReminderItem> items;
  final int petCount;

  /// 新建计划时要能选宠物：只给数量选不出对象，只给已有计划里的宠物
  /// 又会漏掉「还没有任何计划」的那只。
  final List<(String, String)> pets;
  final DateTime now;

  bool get hasAnyPlan => items.isNotEmpty;

  /// 今天要做的：含逾期（逾期不单列，避免开屏先看到一片红）。
  List<ReminderItem> get today => items
      .where((ReminderItem i) => i.isTodayFor(now))
      .toList(growable: false);

  /// 今天之后的所有计划（不再限 7 天）。用户排的下一次洗澡可能是三周后，
  /// 看不见就等于没排。
  List<ReminderItem> get upcoming =>
      items.where((ReminderItem i) => !i.isTodayFor(now)).toList();

  int get overdueCount =>
      items.where((ReminderItem i) => i.isOverdueFor(now)).length;

  /// 被连续忽略 3 次以上的提醒：界面可以问「还要继续提醒吗」，而不是无限弹。
  List<ReminderItem> get tiredItems => items
      .where((ReminderItem i) => i.ignoreStreak >= 3)
      .toList(growable: false);
}

class ReminderRepository {
  ReminderRepository(this.db);

  final AppDatabase db;

  Stream<ReminderView> watch() async* {
    yield await load();
    await for (final Set<TableUpdate> _ in db.tableUpdates(
      TableUpdateQuery.onAllTables(<TableInfo<Table, dynamic>>[
        db.plans,
        db.planLogs,
        db.pets,
      ]),
    )) {
      yield await load();
    }
  }

  Future<ReminderView> load({DateTime? now}) async {
    final DateTime at = now ?? DateTime.now();
    final List<Pet> pets =
        await (db.select(db.pets)..where(
              ($PetsTable t) => t.deletedAt.isNull() & t.archived.equals(false),
            ))
            .get();
    final Map<String, String> nameById = <String, String>{
      for (final Pet p in pets) p.id: p.name,
    };

    final List<Plan> rows =
        await (db.select(db.plans)
              ..where(
                ($PlansTable t) =>
                    t.deletedAt.isNull() & t.enabled.equals(true),
              )
              ..orderBy(<OrderingTerm Function($PlansTable)>[
                ($PlansTable t) => OrderingTerm.asc(t.nextDueAt),
              ]))
            .get();

    final List<ReminderItem> items = <ReminderItem>[
      for (final Plan p in rows)
        ReminderItem(
          planId: p.id,
          petId: p.petId,
          petName: nameById[p.petId] ?? '已归档宠物',
          kind: p.kind,
          title: p.title,
          dueAt: DateTime.fromMillisecondsSinceEpoch(p.nextDueAt),
          repeatRule: p.repeatRule,
          enabled: p.enabled,
          ignoreStreak: p.ignoreStreak,
          lastDoneAt: p.lastDoneAt == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(p.lastDoneAt!),
          timesOfDay: parseDayTimes(p.timesOfDayJson),
        ),
    ];

    return ReminderView(
      items: items,
      petCount: pets.length,
      pets: <(String, String)>[for (final Pet p in pets) (p.id, p.name)],
      now: at,
    );
  }

  /// 完成：写一条 done 日志，然后按规则推到下一次；规则不重复就停用。
  ///
  /// 返回下一次的时间，null 表示这条计划已经结束。
  Future<DateTime?> complete(String planId, {DateTime? now}) async {
    final DateTime at = now ?? DateTime.now();
    final Plan? plan = await (db.select(
      db.plans,
    )..where(($PlansTable t) => t.id.equals(planId))).getSingleOrNull();
    if (plan == null) return null;

    final DateTime due = DateTime.fromMillisecondsSinceEpoch(plan.nextDueAt);
    // FUT-004：一天多个时刻时，「下一次」是同一轮的下一格（08:00 做完 → 16:00），
    // 不是明天 08:00；没配多时刻时 nextOccurrenceAfter 直接走老路径。
    final DateTime? next = nextOccurrenceAfter(
      rule: plan.repeatRule,
      first: due,
      timesOfDay: parseDayTimes(plan.timesOfDayJson),
      after: at,
    );

    await db
        .into(db.planLogs)
        .insert(
          PlanLogsCompanion.insert(
            id: generateId(),
            planId: planId,
            petId: plan.petId,
            happenedAt: at.millisecondsSinceEpoch,
            action: 'done',
            createdAt: at.millisecondsSinceEpoch,
            updatedAt: at.millisecondsSinceEpoch,
          ),
        );

    await (db.update(
      db.plans,
    )..where(($PlansTable t) => t.id.equals(planId))).write(
      PlansCompanion(
        nextDueAt: Value<int>(
          next?.millisecondsSinceEpoch ?? due.millisecondsSinceEpoch,
        ),
        lastDoneAt: Value(at.millisecondsSinceEpoch),
        ignoreStreak: const Value<int>(0),
        enabled: Value<bool>(next != null),
        updatedAt: Value<int>(at.millisecondsSinceEpoch),
      ),
    );
    // PC-010：完成打卡改了 next_due_at，通知必须跟着重排，
    // 否则下一次到点还按旧时间响（或者干脆不响）。
    ReminderReschedule.request();
    return next;
  }

  /// 推迟：只推下一次时间，不记 lastDoneAt（还没做）。ignoreStreak +1。
  Future<void> snooze(
    String planId, {
    Duration by = const Duration(days: 1),
    DateTime? now,
  }) async {
    final DateTime at = now ?? DateTime.now();
    final Plan? plan = await (db.select(
      db.plans,
    )..where(($PlansTable t) => t.id.equals(planId))).getSingleOrNull();
    if (plan == null) return;

    await db
        .into(db.planLogs)
        .insert(
          PlanLogsCompanion.insert(
            id: generateId(),
            planId: planId,
            petId: plan.petId,
            happenedAt: at.millisecondsSinceEpoch,
            action: 'snooze',
            createdAt: at.millisecondsSinceEpoch,
            updatedAt: at.millisecondsSinceEpoch,
          ),
        );

    final DateTime due = DateTime.fromMillisecondsSinceEpoch(plan.nextDueAt);
    await (db.update(
      db.plans,
    )..where(($PlansTable t) => t.id.equals(planId))).write(
      PlansCompanion(
        nextDueAt: Value<int>(due.add(by).millisecondsSinceEpoch),
        ignoreStreak: Value<int>(plan.ignoreStreak + 1),
        updatedAt: Value<int>(at.millisecondsSinceEpoch),
      ),
    );
    // PC-010：推迟把下一次推到明天，系统里那条通知也得跟着挪。
    ReminderReschedule.request();
  }

  /// 跳过这一剂（比如这次不驱虫了），同样按规则推下一次。
  Future<DateTime?> skip(String planId, {DateTime? now}) async {
    final DateTime at = now ?? DateTime.now();
    final Plan? plan = await (db.select(
      db.plans,
    )..where(($PlansTable t) => t.id.equals(planId))).getSingleOrNull();
    if (plan == null) return null;

    final DateTime due = DateTime.fromMillisecondsSinceEpoch(plan.nextDueAt);
    // 与 [complete] 同一口径：多时刻时推到同一轮的下一格。
    final DateTime? next = nextOccurrenceAfter(
      rule: plan.repeatRule,
      first: due,
      timesOfDay: parseDayTimes(plan.timesOfDayJson),
      after: at,
    );

    await db
        .into(db.planLogs)
        .insert(
          PlanLogsCompanion.insert(
            id: generateId(),
            planId: planId,
            petId: plan.petId,
            happenedAt: at.millisecondsSinceEpoch,
            action: 'skip',
            createdAt: at.millisecondsSinceEpoch,
            updatedAt: at.millisecondsSinceEpoch,
          ),
        );

    await (db.update(
      db.plans,
    )..where(($PlansTable t) => t.id.equals(planId))).write(
      PlansCompanion(
        nextDueAt: Value<int>(
          next?.millisecondsSinceEpoch ?? due.millisecondsSinceEpoch,
        ),
        enabled: Value<bool>(next != null),
        ignoreStreak: Value<int>(plan.ignoreStreak + 1),
        updatedAt: Value<int>(at.millisecondsSinceEpoch),
      ),
    );
    ReminderReschedule.request();
    return next;
  }

  /// 建计划。repeatRule 必须能被 repeat_rule.dart 解析，否则直接抛，不进库。
  ///
  /// [timesOfDay] 是 FUT-004 的「一天多个提醒时刻」（当天分钟数）。给了就
  /// 落进 `times_of_day_json`；空集合不写，保持老计划「一天一次」的样子。
  Future<String> createPlan({
    required String petId,
    required String kind,
    required String title,
    required DateTime dueAt,
    String? repeatRule,
    List<int> timesOfDay = const <int>[],
    DateTime? now,
  }) async {
    if (!isValidRepeatRule(repeatRule)) {
      throw ArgumentError('无法识别的重复规则：$repeatRule');
    }
    final DateTime at = now ?? DateTime.now();
    final String id = generateId();
    await db
        .into(db.plans)
        .insert(
          PlansCompanion.insert(
            id: id,
            petId: petId,
            kind: kind,
            title: title,
            nextDueAt: dueAt.millisecondsSinceEpoch,
            repeatRule: Value<String?>(repeatRule),
            timesOfDayJson: Value<String?>(encodeDayTimes(timesOfDay)),
            createdAt: at.millisecondsSinceEpoch,
            updatedAt: at.millisecondsSinceEpoch,
          ),
        );
    // PC-010：这是「明天 9 点喂药」那条主路径——新建完必须立刻排进系统，
    // 否则用户只有冷启动过 App 才会收到。
    ReminderReschedule.request();
    return id;
  }

  /// 改一条已存在的计划（FUT-004 的编辑入口）。
  ///
  /// 只支持改四个东西：类型、标题、重复规则、一天多个时刻。**不改
  /// `next_due_at`** —— 那是「下一次该响的点」，它的推进归 [complete] /
  /// [skip] / [snooze]，编辑界面动它会把用户已经打卡的进度抹掉。
  ///
  /// 时刻里的「第一个」必须和 `next_due_at` 对得上，否则列表上写 08:00、
  /// 通知却在 09:00 响。所以这里按新时刻集合把 `next_due_at` 归一到
  /// 「今天或之后、且是集合里第一个还没过的点」—— 这不算改用户日程，
  /// 是把「下次从哪一格开始」重新对齐到用户刚填的那组时刻。
  Future<void> updatePlan({
    required String planId,
    required String kind,
    required String title,
    required String? repeatRule,
    required List<int> timesOfDay,
    DateTime? now,
  }) async {
    if (!isValidRepeatRule(repeatRule)) {
      throw ArgumentError('无法识别的重复规则：$repeatRule');
    }
    final DateTime at = now ?? DateTime.now();
    final Plan? plan = await (db.select(
      db.plans,
    )..where(($PlansTable t) => t.id.equals(planId))).getSingleOrNull();
    if (plan == null) return;

    final List<int> times = normalizeDayTimes(timesOfDay);
    final List<int> oldTimes = parseDayTimes(plan.timesOfDayJson);
    final DateTime oldDue = DateTime.fromMillisecondsSinceEpoch(
      plan.nextDueAt,
    );

    DateTime next = oldDue;
    if (times.isNotEmpty) {
      // 锚回「今天还没过的第一格」；今天全过了就落到明天第一格。
      int? pending = nextMinuteAfter(times, minuteOfDay(at));
      DateTime day = DateTime(at.year, at.month, at.day);
      if (pending == null) {
        pending = times.first;
        day = day.add(const Duration(days: 1));
      }
      next = DateTime(day.year, day.month, day.day, pending ~/ 60, pending % 60);
    } else if (oldTimes.isNotEmpty) {
      // 从「多时刻」退回「一天一次」：保留原来的日期与时分，不凭空造时间。
      next = oldDue;
    }

    await (db.update(
      db.plans,
    )..where(($PlansTable t) => t.id.equals(planId))).write(
      PlansCompanion(
        kind: Value<String>(kind),
        title: Value<String>(title),
        repeatRule: Value<String?>(repeatRule),
        timesOfDayJson: Value<String?>(encodeDayTimes(times)),
        nextDueAt: Value<int>(next.millisecondsSinceEpoch),
        // 改过之后这条计划重新开始算「被忽略次数」：用户刚看过它，
        // 带着旧的 3 次进新节奏会立刻被降级，那不是用户这次编辑的意思。
        ignoreStreak: const Value<int>(0),
        updatedAt: Value<int>(at.millisecondsSinceEpoch),
      ),
    );
    ReminderReschedule.request();
  }

  /// 停止提醒（保留历史 log，不删数据）。
  Future<void> disable(String planId, {DateTime? now}) async {
    final DateTime at = now ?? DateTime.now();
    await (db.update(
      db.plans,
    )..where(($PlansTable t) => t.id.equals(planId))).write(
      PlansCompanion(
        enabled: const Value<bool>(false),
        updatedAt: Value<int>(at.millisecondsSinceEpoch),
      ),
    );
    // PC-010：停用后系统里那条还挂着就是幽灵提醒，必须重排掉。
    ReminderReschedule.request();
  }

  /// 删除计划：这条计划连同它的历史动作一起从记录里消失。
  ///
  /// 卡 03ffb2fc 验收第 15 条：「删除计划 → 剂量、通知、日历、时间轴同步消失」。
  ///
  /// 与 [disable] 的边界（菜单里两条并列，语义不重叠）：
  /// - **停止这条提醒**（[disable]）：只写 `enabled = false`，计划行与历史
  ///   log 都留着 —— 用户可能只是「这个月先别催我」，还能翻回历史。
  /// - **删除这条计划**（本方法）：计划行与 `plan_logs` 一起软删 —— 用户
  ///   明确要求「这条别再出现在我记录里」。
  ///
  /// 「四处同步消失」在这一条上的**真实情况**（照实写清，不硬造关联）：
  /// - **通知**：`reminder_sync.dart` 的 `_planPlans` / overduePlans 都按
  ///   `deletedAt.isNull() & enabled == true` 筛计划，软删后重排即撤销。
  ///   末尾的 `ReminderReschedule.request()` 就是这条路径。
  /// - **提醒列表 / 提醒历史**：`load()` 按 `deletedAt.isNull()` 筛；
  ///   `historyAll` 按 `planLogs.deletedAt.isNull()` 筛，所以 log 也要一起删。
  /// - **剂量行**：计划**不产生**剂量行 —— 剂量行只由 DoseScheduler 从
  ///   `prescriptions` 生成（`plans` 表里没有 `prescriptionId` 列，
  ///   `kind = 'medication'` 的计划只是一条提醒条目）。这里如果按 kind 去
  ///   猜一条处方来删，会误删别的疗程的给药记录，所以不猜。
  /// - **日历 / 时间轴**：两侧本来就不含计划条目 ——
  ///   `timeline_repository.dart` 的 sourceTable 只有 health_events /
  ///   weights / vaccines / dewormings / daily_logs / medication_doses 六种，
  ///   `calendar_page.dart` 的 `_load()` 只读 healthEvents / dailyLogs /
  ///   weights。所以这两处对计划恒为空集，删计划时行数必然不变。
  ///
  /// 剂量行与时间轴真正会「跟着消失」的是第 6 条那条路径：
  /// [MedicationRepository.deletePrescription] 软删处方名下全部剂量行，
  /// 时间轴 / 今日 / 周报 / 导出四处读取点全部带 `deletedAt.isNull()`。
  Future<void> deletePlan(String planId, {DateTime? now}) async {
    final DateTime at = now ?? DateTime.now();
    final int nowMs = at.millisecondsSinceEpoch;

    await db.transaction(() async {
      // 历史动作跟着计划一起删：historyAll 里挂着一条「已删除的计划 · 完成」
      // 会让用户以为这条计划还在，只是今天没到期。
      await (db.update(db.planLogs)..where(
            ($PlanLogsTable t) =>
                t.planId.equals(planId) & t.deletedAt.isNull(),
          ))
          .write(
            PlanLogsCompanion(
              deletedAt: Value<int>(nowMs),
              updatedAt: Value<int>(nowMs),
            ),
          );

      await (db.update(db.plans)..where(
            ($PlansTable t) => t.id.equals(planId) & t.deletedAt.isNull(),
          ))
          .write(
            PlansCompanion(
              deletedAt: Value<int>(nowMs),
              updatedAt: Value<int>(nowMs),
            ),
          );
    });

    // 这条计划连续被忽略的连击 / 降级标记：计划都没了，留着只会让
    // UiPrefs 堆一堆永远不会再被读到的键。键名带业务 id，不会误伤别的计划。
    //
    // 两个前缀都清：卡 f6392016 之后喂食提醒也是 `plans` 里的一行
    // （kind = 'feed'），但它的业务 id 前缀是 `feed:` 而不是 `plan:`
    // （见 `reminder_sync.dart` 的 `_feedPlans`）。删一条喂食计划时，
    // `plan:<id>` 那个键本来就不存在 —— `resetIgnoreStreak` 是 delete，
    // 清一个不存在的键无副作用，所以这里不做 kind 判断，直接两个都清。
    for (final String prefix in <String>['plan', 'feed']) {
      await NotificationStateStore(db).resetIgnoreStreak('$prefix:$planId');
    }

    // PC-010：软删只是让查询看不见，系统里那条通知还挂着就是幽灵提醒。
    ReminderReschedule.request();
  }

  /// 计划的历史动作，给「这条提醒后来怎样了」用。
  /// 已经做过 / 推迟 / 跳过的记录，最近的在前。计划页右上角日历入口用它。
  Future<List<ReminderHistoryRow>> historyAll({int limit = 60}) async {
    final List<PlanLog> logs = await (db.select(db.planLogs)
          ..where(($PlanLogsTable t) => t.deletedAt.isNull())
          ..orderBy(<OrderingTerm Function($PlanLogsTable)>[
            (t) => OrderingTerm.desc(t.createdAt),
          ])
          ..limit(limit))
        .get();
    final List<Plan> plans = await db.select(db.plans).get();
    final Map<String, String> titles = <String, String>{
      for (final Plan p in plans) p.id: p.title,
    };
    return <ReminderHistoryRow>[
      for (final PlanLog l in logs)
        ReminderHistoryRow(
          at: DateTime.fromMillisecondsSinceEpoch(l.createdAt),
          title: titles[l.planId] ?? '已删除的计划',
          action: l.action,
        ),
    ];
  }

  Future<List<PlanLog>> history(String planId, {int limit = 20}) {
    return (db.select(db.planLogs)
          ..where(($PlanLogsTable t) => t.planId.equals(planId))
          ..orderBy(<OrderingTerm Function($PlanLogsTable)>[
            ($PlanLogsTable t) => OrderingTerm.desc(t.happenedAt),
          ])
          ..limit(limit))
        .get();
  }
}

/// 一条计划历史（完成 / 推迟 / 跳过）。
class ReminderHistoryRow {
  const ReminderHistoryRow({
    required this.at,
    required this.title,
    required this.action,
  });

  final DateTime at;
  final String title;
  final String action;

  String get actionLabel {
    switch (action) {
      case 'done':
        return '完成';
      case 'snooze':
        return '推迟';
      case 'skip':
        return '跳过';
      default:
        return action;
    }
  }

  String get dateText {
    final String m = at.month.toString().padLeft(2, '0');
    final String d = at.day.toString().padLeft(2, '0');
    final String hh = at.hour.toString().padLeft(2, '0');
    final String mm = at.minute.toString().padLeft(2, '0');
    return '$m-$d $hh:$mm';
  }
}
