import 'package:drift/drift.dart';

import '../../../data/db/app_database.dart';
import '../../reminders/domain/day_times.dart';
import '../../reminders/domain/plan_kinds.dart';
import '../../reminders/domain/repeat_rule.dart';
import '../domain/daily_cap.dart';
import '../domain/notification_plan.dart';
import 'notification_service.dart';
import 'notification_state_store.dart';

/// 聚合窗口：未来 7 天。
const Duration reminderHorizon = Duration(days: 7);

/// 重排结果，便于启动日志与测试断言。
class ReminderSyncResult {
  const ReminderSyncResult({
    required this.planned,
    required this.scheduled,
    required this.skippedByCap,
    this.exactCount = 0,
    this.inexactCount = 0,
    this.missedCount = 0,
    this.expiredCount = 0,
  });

  final int planned;
  final int scheduled;
  final int skippedByCap;
  final int exactCount;
  final int inexactCount;

  /// 本该排上但没排上的条数（时刻已过 + 通道失败），全部写进漏排记录。
  final int missedCount;

  /// 其中「时刻已过」的条数（D3 的原始症状）。
  final int expiredCount;

  @override
  String toString() => 'ReminderSyncResult(planned=$planned, scheduled=$scheduled, '
      'cap=$skippedByCap, '
      'exact=$exactCount, inexact=$inexactCount, '
      'missed=$missedCount, expired=$expiredCount)';
}

/// 把三类业务对象聚合成待调度通知，并整体重排。
///
/// 每次 App 启动（或数据变化）调用一次：先 cancelAll() 再重建，
/// 避免数据改了之后留下无法取消的僵尸通知。
class ReminderSync {
  ReminderSync({
    required this.db,
    required this.service,
    NotificationStateStore? stateStore,
  }) : state = stateStore ?? NotificationStateStore(db);

  final AppDatabase db;
  final NotificationService service;
  final NotificationStateStore state;

  /// 只聚合，不落库、不发通知——方便单测。
  Future<List<NotificationPlan>> collect({DateTime? now}) async {
    final DateTime base = now ?? DateTime.now();
    final DateTime until = base.add(reminderHorizon);

    final Map<String, String> petNames = <String, String>{
      for (final Pet pet in await db.select(db.pets).get()) pet.id: pet.name,
    };
    final Set<String> degraded = await state.degradedIds();
    final List<NotificationPlan> plans = <NotificationPlan>[];

    plans.addAll(await _medicationPlans(
      from: base,
      until: until,
      petNames: petNames,
      degraded: degraded,
    ));
    plans.addAll(await _planPlans(
      from: base,
      until: until,
      petNames: petNames,
      degraded: degraded,
    ));
    plans.addAll(await _feedPlans(
      from: base,
      until: until,
      petNames: petNames,
      degraded: degraded,
    ));

    plans.sort((NotificationPlan a, NotificationPlan b) {
      final int byTime = a.scheduledAt.compareTo(b.scheduledAt);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });

    // 同 id 只保留最早一条（数据层唯一约束之外的第二道保险）。
    final Map<String, NotificationPlan> unique = <String, NotificationPlan>{};
    for (final NotificationPlan plan in plans) {
      unique.putIfAbsent(plan.id, () => plan);
    }
    return unique.values.toList()
      ..sort((NotificationPlan a, NotificationPlan b) => a.scheduledAt.compareTo(b.scheduledAt));
  }

  /// 哪些 medication 属于 daily / weekly 的 00:00+i ms 锚点处方。
  ///
  /// 按处方字段分类（repeatRule == 'daily' || startsWith('weekly:')），
  /// 不看 scheduledAt 是不是 00:00，也不看时间戳——interval 首剂恰好落在
  /// 00:00:00.000 也照样保留通知，once 单次处方更是必须保住（PRD §12.5、
  /// prescription_form_page.dart「单次计划到点会提醒你一次」）。
  /// 空集合表示没有锚点处方，调用方一条 where 都不加，队列全保留。
  /// 本判据不看 endAt：已结束处方由 [_medicationPlans] 的行级 endAt 判定兜住
  ///（A8，2026-11-19 修：endAt 之后的行不再排提醒）。
  Future<Set<String>> _anchorMedicationIds() async {
    final List<Prescription> rxRows = await (db.select(db.prescriptions)
          ..where((t) => t.deletedAt.isNull())
          ..where((t) => t.repeatRule.isNotNull()))
        .get();
    final Set<String> anchorRxIds = <String>{
      for (final Prescription rx in rxRows)
        if (rx.repeatRule == 'daily' || rx.repeatRule!.startsWith('weekly:'))
          rx.id,
    };
    final List<Medication> anchorMeds = anchorRxIds.isEmpty
        ? const <Medication>[]
        : await (db.select(db.medications)
              ..where((t) => t.prescriptionId.isIn(anchorRxIds)))
            .get();
    return <String>{for (final Medication m in anchorMeds) m.id};
  }
  Future<List<NotificationPlan>> _medicationPlans({
    required DateTime from,
    required DateTime until,
    required Map<String, String> petNames,
    required Set<String> degraded,
  }) async {
    final JoinedSelectStatement<HasResultSet, dynamic> query =
        db.select(db.medicationDoses).join(<Join<HasResultSet, dynamic>>[
      innerJoin(db.medications, db.medications.id.equalsExp(db.medicationDoses.medicationId)),
    ]);
    query.where(db.medicationDoses.deletedAt.isNull());
    query.where(db.medicationDoses.givenAt.isNull());
    query.where(db.medicationDoses.skipped.equals(false));
    query.where(db.medicationDoses.scheduledAt.isBiggerOrEqualValue(from.millisecondsSinceEpoch));
    query.where(db.medicationDoses.scheduledAt.isSmallerThanValue(until.millisecondsSinceEpoch));

    // 黑名单：daily / weekly 的 00:00+i ms 锚点行不是真实时刻，不排「该吃药了」。
    // 空集合 = 全保留（once / interval 一条不少），绝不短路 return []。
    final Set<String> anchorMedIds = await _anchorMedicationIds();
    if (anchorMedIds.isNotEmpty) {
      query.where(db.medicationDoses.medicationId.isNotIn(anchorMedIds));
    }

    // A8：处方结束（endAt 已过）后，即便剂量行还留在表里也不该再排提醒。
    // 调度器（dose_scheduler）生成时已按 endAt 裁剪，这里兜的是旧数据与
    // 「处方事后补填 endAt」两种情况；endAt 为空 = 无期限，全保留。
    final Map<String, int> endAtByRxId = <String, int>{
      for (final Prescription rx in await (db.select(db.prescriptions)
            ..where((t) => t.deletedAt.isNull())
            ..where((t) => t.endAt.isNotNull()))
          .get())
        rx.id: rx.endAt!,
    };

    final List<TypedResult> rows = await query.get();
    final List<NotificationPlan> out = <NotificationPlan>[];
    for (final TypedResult row in rows) {
      final MedicationDose dose = row.readTable(db.medicationDoses);
      final Medication med = row.readTable(db.medications);
      final String businessId = 'dose:${dose.id}';
      if (degraded.contains(businessId)) continue;
      final String? rxId = med.prescriptionId;
      final int? endMs = rxId == null ? null : endAtByRxId[rxId];
      if (endMs != null && dose.scheduledAt >= endMs) continue;
      final String petName = petNames[dose.petId] ?? '宠物';
      final DateTime at = DateTime.fromMillisecondsSinceEpoch(dose.scheduledAt);
      out.add(NotificationPlan(
        id: businessId,
        title: '$petName · 该吃药了',
        body: '${med.name}　到点提醒，请在用药页记录。',
        scheduledAt: at,
        payloadType: NotificationPayloadType.medicationDose,
        payloadId: dose.id,
        petId: dose.petId,
      ));
    }
    return out;
  }

  Future<List<NotificationPlan>> _planPlans({
    required DateTime from,
    required DateTime until,
    required Map<String, String> petNames,
    required Set<String> degraded,
  }) async {
    final List<Plan> rows = await (db.select(db.plans)
          ..where((t) => t.deletedAt.isNull())
          ..where((t) => t.enabled.equals(true))
          // 喂食计划也住在 plans 里（kind = 'feed'）。它有自己的一路
          // [_feedPlans]：文案、payloadType、businessId 前缀都不一样，
          // 在这里再排一遍就是同一条计划响两次。
          ..where((t) => t.kind.equals(PlanKind.feed).not()))
        .get();

    final List<NotificationPlan> out = <NotificationPlan>[];
    for (final Plan plan in rows) {
      final String businessId = 'plan:${plan.id}';
      if (degraded.contains(businessId)) continue;

      final DateTime due = DateTime.fromMillisecondsSinceEpoch(plan.nextDueAt);
      final List<int> timesOfDay = parseDayTimes(plan.timesOfDayJson);
      final List<DateTime> occurrences;
      if (timesOfDay.isEmpty) {
        // 老计划（没有「一天多个时刻」）走原路：按次数展开 8 个点。
        occurrences = plan.repeatRule != null
            ? expandRule(rule: plan.repeatRule, first: due, count: 8)
            : <DateTime>[due];
      } else {
        // FUT-004：配了多时刻就按**窗口**铺满，不是按次数 ——
        // 「每天 2 次」按次数展开 8 个点只覆盖 4 天，7 天窗口会静默缺 3 天。
        occurrences = expandDayTimesWithinWindow(
          rule: plan.repeatRule,
          first: due,
          timesOfDay: timesOfDay,
          from: from,
          until: until,
        );
      }

      for (final DateTime at in occurrences) {
        if (at.isBefore(from) || !at.isBefore(until)) continue;
        final String petName = petNames[plan.petId] ?? '宠物';
        out.add(NotificationPlan(
          id: '$businessId:${at.millisecondsSinceEpoch}',
          title: '$petName · ${plan.title}',
          body: '到点提醒，做完记得在计划页打卡。',
          scheduledAt: at,
          payloadType: NotificationPayloadType.plan,
          payloadId: plan.id,
          petId: plan.petId,
        ));
      }
    }
    return out;
  }

  /// 喂食提醒：读 `plans` 里 `kind = 'feed'` 的行（方案 C2(b)）。
  ///
  /// ## 为什么不再按 `mealsPerDay` 排餐次
  ///
  /// 老的 `feeding_plans` 只有「一天几餐」，没有「几点吃」，于是
  /// `feedingSlotHours` 编了一套 8/12/17/21 的固定槽位 —— 那是猜的作息。
  /// 现在 feed plan 就是一条普通计划：`nextDueAt` 是**第一餐时刻**，
  /// `repeatRule` 决定后续重复（`daily` 每天同一时刻、`every:1d` 之类），
  /// 展开逻辑与 [_planPlans] 完全同一套，用户选什么就是什么。
  ///
  /// ## 口径保持不变的两样东西
  ///
  /// - `businessId` 仍是 `feed:<planId>`：UiPrefs 里已经存在的
  ///   `notify.ignore.feed:*` / `notify.degraded.feed:*` 键继续有效，
  ///   老用户升级后不会突然被重新计入连击。
  /// - `payloadType` 仍是 [NotificationPayloadType.feeding]：点通知跳的还是
  ///   喂食页（见 `main.dart` 的 tap 处理器）。
  Future<List<NotificationPlan>> _feedPlans({
    required DateTime from,
    required DateTime until,
    required Map<String, String> petNames,
    required Set<String> degraded,
  }) async {
    final List<Plan> rows = await (db.select(db.plans)
          ..where((t) => t.deletedAt.isNull())
          ..where((t) => t.enabled.equals(true))
          ..where((t) => t.kind.equals(PlanKind.feed)))
        .get();

    final List<NotificationPlan> out = <NotificationPlan>[];
    for (final Plan plan in rows) {
      final String businessId = 'feed:${plan.id}';
      if (degraded.contains(businessId)) continue;

      final DateTime due = DateTime.fromMillisecondsSinceEpoch(plan.nextDueAt);
      // 按时间窗展开、不按次数：`every:6h` 只展开 8 次仅覆盖 2 天，而这里要
      // 铺满 [from, until) 的整段窗口（7 天）。计数口径见 expandWithinWindow。
      final List<DateTime> occurrences = expandWithinWindow(
        rule: plan.repeatRule,
        first: due,
        from: from,
        until: until,
      );

      for (final DateTime at in occurrences) {
        final String petName = petNames[plan.petId] ?? '宠物';
        out.add(NotificationPlan(
          id: '$businessId:${at.millisecondsSinceEpoch}',
          title: '$petName · 该吃饭了',
          body: '按计划喂食，重量与配比见用品页。',
          scheduledAt: at,
          payloadType: NotificationPayloadType.feeding,
          payloadId: plan.id,
          petId: plan.petId,
        ));
      }
    }
    return out;
  }

  /// 全量重排：聚合 → 单日上限 → 先清后建。
  ///
  /// 返回统计，方便启动日志与测试；任何一步失败都不抛给调用方。
  Future<ReminderSyncResult> sync({DateTime? now, bool requestPermission = false}) async {
    final DateTime base = now ?? DateTime.now();

    if (requestPermission) {
      await service.requestPermission();
    }
    final NotificationStatus status = await service.status();
    if (!status.permissionGranted) {
      // 权限没给：不再调度，界面走应用内提醒。已排的旧通知仍清掉，避免过期堆积。
      await service.cancelAll();
      return const ReminderSyncResult(
        planned: 0,
        scheduled: 0,
        skippedByCap: 0,
      );
    }

    final List<NotificationPlan> collected = await collect(now: base);

    // 忽略连击：上一轮提醒过、到现在还没被完成的对象，视为「被划掉没理」。
    // 连续 ignoreStreakThreshold 次后 markDegraded，聚合时就被排除，
    // 提醒退化为应用内待办（Today/计划页里本来就有这些待办）。
    final int degradedNow = await _bumpOverdueStreaks(base);
    if (degradedNow > 0) {
      // 有新变化（可能降级也可能只是 +1）：重新聚合，让排除/清零立即生效。
      collected.clear();
      collected.addAll(await collect(now: base));
    }

    // 变量名沿用历史，实际只做 7 天窗口过滤（静默顺延已于 A1 删除）。
    final List<NotificationPlan> adjusted = <NotificationPlan>[];
    for (final NotificationPlan plan in collected) {
      // 越出 7 天窗口的不再排，免得醒来收到一堆过期提醒。
      if (plan.scheduledAt.isAfter(base.add(reminderHorizon))) continue;
      adjusted.add(plan);
    }

    final DailyCapState seed = await state.loadCapState(base);
    final DailyCapResult capped = applyDailyCap(plans: adjusted, seed: seed);
    await state.saveCapState(capped.state, base);

    await service.cancelAll();

    int exact = 0;
    int inexact = 0;
    int scheduled = 0;
    // D3（2026-11-22）：排不上的不再静默继续，逐条留痕。
    //
    // 触发窗口很窄但真实：`base` 是 sync 开始时刻，collect 按 base 算出
    // 精确到秒的时刻，等跑到 `service.schedule` 时可能已滑过该秒。
    // 以前这里 `continue` 掉，用户只知道"没响"；现在每一条都进 UiPrefs 的
    // 漏排记录（[NotificationStateStore.appendMissed]），可事后核对，
    // 计数也随 result 返回给调用方。
    final List<MissedReminder> missed = <MissedReminder>[];
    int expired = 0;
    for (final NotificationPlan plan in capped.kept) {
      final ScheduleOutcome outcome = await service.schedule(plan);
      if (!outcome.delivered) {
        if (outcome.expired) expired++;
        missed.add(
          MissedReminder(
            id: plan.id,
            title: plan.title,
            scheduledAtMs: plan.scheduledAt.millisecondsSinceEpoch,
            reason: outcome.reason ?? (outcome.expired ? '时刻已过' : '排期失败'),
          ),
        );
        continue;
      }
      scheduled++;
      if (outcome.mode == NotificationDeliveryMode.exact) {
        exact++;
      } else {
        inexact++;
      }
    }

    await state.appendMissed(missed);

    return ReminderSyncResult(
      planned: adjusted.length,
      scheduled: scheduled,
      skippedByCap: capped.droppedCount,
      exactCount: exact,
      inexactCount: inexact,
      missedCount: missed.length,
      expiredCount: expired,
    );
  }

  /// 找出「已过点但对应记录还没产生」的提醒，各记一次忽略。
  ///
  /// 三类业务各自的「完成」判据：
  /// - 用药：medication_doses.given_at 仍为空（且没跳过、没软删），
  ///   **且计划时刻落在今天 00:00 之后**（昨天的漏服不再参与连击，见方法内下界注释），
  ///   **且这一行属于 interval 处方**（daily/weekly 的锚点行不参与，见下方 D-01 注释）；
  /// - 计划：plans.next_due_at 还停在原值（complete 会推到下一轮）；
  /// - 喂食：与计划同一判据 —— `plans` 里 `kind = 'feed'` 的行 next_due_at
  ///   已过点且仍 enabled。喂食没有逐餐回执，所以「到点没确认」就是只判时刻
  ///   （方案 C2(b) 口径 2，不再按 `feedingSlotHours(mealsPerDay)` 算最后一餐）。
  ///
  /// 返回本次新降级的对象数，供测试断言。
  Future<int> _bumpOverdueStreaks(DateTime now) async {
    final int nowMs = now.millisecondsSinceEpoch;
    // 逾期判定的下界：**今日 00:00 本地时区**。
    //
    // 为什么必须有这条下界（这不是优化，是防线）：`medication_doses` 里现在可能
    // 躺着任意久远的历史 pending 行 —— 批量预生成（DoseScheduler 14 天窗口）一旦
    // 把过去某天漏打卡的行补进来，或者用户导入/合并了一份旧库，没有下界的查询会把
    // **历史上所有未打卡的剂量**一次性判为逾期，同一轮里各自 +1 连击。
    // 连击到 ignoreStreakThreshold(3) 就 markDegraded，而 degrade 状态是持久化在
    // UiPrefs 里的 —— 结果不是「多响了几次」，是**用户所有用药提醒被静默且不自愈**。
    //
    // 为什么用「今日 00:00」而不是 `now - N 小时`：后者随执行时刻漂移，
    // 同一份数据在不同时间跑出不同结论，测试无法复现、线上无法解释。
    // 「今日 00:00」是 `now` 的纯函数，同一个 now 永远得到同一个下界。
    final int todayStartMs =
        DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;

    int newlyDegraded = 0;

    // ── D-01：只有 interval 处方的行才可能「逾期」 ──────────────────────
    //
    // 下界挡不住的是**今天自己的锚点行**：daily/weekly 的 `scheduledAt` 是
    // `当日 00:00 + 槽序号(ms)`，它必然 `< nowMs`。也就是说任何时刻打开 App，
    // 当天的锚点行全部立刻满足「已过点且未给」，同一轮各 +1；打开三次就齐刷刷
    // 降级，用户所有用药提醒被静默。下界对它无效 —— 锚点就在今天。
    //
    // 根因是量纲错配：「逾期」需要一个**应到时刻**，而锚点是日期不是时刻，
    // 拿日期和 nowMs 比大小本身就没有意义。daily/weekly 的产品承诺是
    // 「App 内看到今日待完成 x/N」，**没有定时推送**（PRD §12.5）——不推就
    // 不存在「没响应」，也就不该记连击。
    //
    // 所以先查出「哪些 medication 属于 interval 处方」，再用它过滤。
    // 判据取三者同时成立：`scheduleMode == 'repeat'`、`repeatRule` 非空、
    // 且以 `every:` 开头。只写 `startsWith('every:')` 会把「用户从 daily 改成
    // interval 但 scheduleMode 没同步」的行误判进来，三个条件一起才稳。
    //
    // 为什么不用 join：`prescriptions` 表很小（每只宠物几条），两次小查询比
    // 一次 join 更好读，而且这条查询在 sync 热路径上，可维护性优先。
    //
    // A8 同族（QA 实测）：这里原来只过滤 deletedAt / scheduleMode /
    // repeatRule，漏了 endAt —— 停药（stopPrescription 只写 endAt = now）
    // 之后，历史上没打卡的 pending 行仍然留在 medication_doses 里，
    // 每轮 sync 各 +1 连击，到 3 就 markDegraded，用户所有提醒被静默。
    // 判据与 A8、与 `today_repository.dart` 的「今日计划次数」同口径：
    // endAt 为空＝长期处方（不过滤），否则只认 endAt 之后的行。
    final List<Prescription> intervalRx = await (db.select(db.prescriptions)
          ..where((t) => t.deletedAt.isNull())
          ..where((t) => t.scheduleMode.equals('repeat'))
          ..where((t) => t.repeatRule.isNotNull())
          ..where((t) => t.endAt.isNull() | t.endAt.isBiggerThanValue(nowMs)))
        .get();
    final Set<String> intervalRxIds = <String>{
      for (final Prescription rx in intervalRx)
        if (rx.repeatRule!.startsWith('every:')) rx.id,
    };

    // 处方 → 药品是反查（`prescriptions` 没有 medicationId 列，
    // 关系存在 `medications.prescriptionId` 上）。
    final List<Medication> intervalMeds = intervalRxIds.isEmpty
        ? const <Medication>[]
        : await (db.select(db.medications)
              ..where((t) => t.prescriptionId.isIn(intervalRxIds)))
            .get();
    final Set<String> intervalMedIds = <String>{
      for (final Medication m in intervalMeds) m.id,
    };

    // 用药：过点未给药、未跳过、未软删的剂量。
    // 只看今天（下界见上）+ 只属于 interval 处方（D-01）。
    // 集合为空时**跳过整个查询**：`isIn(<String>{})` 在 SQL 里是恒假，
    // 虽然不会误删/误判，但省掉一次全表扫，也避免读者以为这里在查全部。
    final List<MedicationDose> overdueDoses = intervalMedIds.isEmpty
        ? const <MedicationDose>[]
        : await (db.select(db.medicationDoses)
              ..where((t) => t.deletedAt.isNull())
              ..where((t) => t.givenAt.isNull())
              ..where((t) => t.skipped.equals(false))
              ..where((t) => t.medicationId.isIn(intervalMedIds))
              ..where((t) => t.scheduledAt.isBiggerOrEqualValue(todayStartMs))
              ..where((t) => t.scheduledAt.isSmallerThanValue(nowMs)))
            .get();
    for (final MedicationDose dose in overdueDoses) {
      if (await _bumpIfNotDegraded('dose:${dose.id}')) newlyDegraded++;
    }

    // 计划：next_due_at 已过点（complete 会推走 next_due_at，所以还停在
    // 过去时刻就说明没被完成过）。
    //
    // 排除 kind = 'feed'：喂食计划住在同一张表里，但连击键是 `feed:<id>`
    // 而不是 `plan:<id>`。若这里不排除，一条喂食计划会在**同一轮里被记两次**
    // （`plan:` 一次、下面 feed 那段一次），连击阈值 3 天就变 1.5 天。
    final List<Plan> overduePlans = await (db.select(db.plans)
          ..where((t) => t.deletedAt.isNull())
          ..where((t) => t.enabled.equals(true))
          ..where((t) => t.kind.equals(PlanKind.feed).not())
          ..where((t) => t.nextDueAt.isSmallerThanValue(nowMs)))
        .get();
    for (final Plan plan in overduePlans) {
      if (await _bumpIfNotDegraded('plan:${plan.id}')) newlyDegraded++;
    }

    // 喂食：判据与上面完全一致 —— `plans.next_due_at` 已过点且计划仍启用。
    //
    // 以前这段按 `feedingSlotHours(mealsPerDay)` 算「今天最后一餐过没过」，
    // 那是「一天几餐」硬编出来的作息。现在 feed plan 自己带第一餐时刻和
    // 重复规则，逾期就是逾期，不需要再猜槽位（方案 C2(b) 口径 2）。
    final List<Plan> overdueFeeds = await (db.select(db.plans)
          ..where((t) => t.deletedAt.isNull())
          ..where((t) => t.enabled.equals(true))
          ..where((t) => t.kind.equals(PlanKind.feed))
          ..where((t) => t.nextDueAt.isSmallerThanValue(nowMs)))
        .get();
    for (final Plan plan in overdueFeeds) {
      if (await _bumpIfNotDegraded('feed:${plan.id}')) newlyDegraded++;
    }

    return newlyDegraded;
  }

  /// 记一次忽略；仅在**本次首次触发降级**时返回 true，避免第 1、2 次连击无意义重跑全库聚合。
  Future<bool> _bumpIfNotDegraded(String businessId) async {
    final bool already = await state.isDegraded(businessId);
    await state.bumpIgnoreStreak(businessId);
    return !already && await state.isDegraded(businessId);
  }
}
