import 'package:drift/drift.dart';

import '../../../core/id.dart';
import '../../../core/weight_format.dart';
import '../../../data/db/app_database.dart';
import '../../notifications/data/notification_state_store.dart';
import '../../notifications/data/reminder_reschedule.dart';
import '../domain/compute_freshness.dart';
import 'dose_scheduler.dart';

/// 一个计划给药时刻。
class DoseSlot {
  const DoseSlot({
    required this.scheduledAt,
    required this.given,
    this.givenAt,
    this.isExtra = false,
    this.skipped = false,
    this.isAnchorSlot = false,
    this.slotIndex = 0,
  });

  final DateTime scheduledAt;
  final bool given;
  final DateTime? givenAt;
  final bool isExtra;
  final bool skipped;

  /// daily / weekly 的 00:00+i ms 锚点行没有真实时刻，用药页按「第 N 次」展示（PRD §12.5）。
  final bool isAnchorSlot;
  final int slotIndex;

  String get timeLabel {
    if (isAnchorSlot) return '第 ${slotIndex + 1} 次';
    return '${scheduledAt.hour.toString().padLeft(2, '0')}:'
        '${scheduledAt.minute.toString().padLeft(2, '0')}';
  }

  bool get isPending => !given && !skipped;
}

/// 用药页需要的一切。
///
/// 这一层只负责「取数 + 调用纯函数」，不做任何医学判断：
class MedicationView {
  const MedicationView({
    required this.hasPet,
    required this.havePrescription,
    required this.weightGrams,
    required this.freshness,
    required this.weightIsGram,
    required this.timesPerDay,
    required this.givenToday,
    required this.slots,
    this.petName = '',
    this.species = '',
    this.prescription,
    this.medicationId,
    this.weightMeasuredAt,
  });

  final bool hasPet;

  /// 有没有在用处方。false 时页面引导去建档，不显示任何数字。
  final bool havePrescription;

  final String petName;
  final String species;
  final double? weightGrams;
  final DateTime? weightMeasuredAt;
  final FreshnessResult freshness;
  final bool weightIsGram;

  final Prescription? prescription;
  final String? medicationId;

  final int timesPerDay;
  final int givenToday;
  final List<DoseSlot> slots;

  String get weightText {
    final double? g = weightGrams;
    if (g == null) return '未记录体重';
    return formatWeightText(grams: g, useGram: weightIsGram);
  }

  /// 今天第一个还没给的剂次；全给完了返回 null。
  DoseSlot? get pendingSlot {
    for (final DoseSlot s in slots) {
      if (s.isPending) return s;
    }
    return null;
  }

  int get plannedCount => slots.length;

  bool get allDone =>
      slots.isNotEmpty && slots.every((DoseSlot s) => !s.isPending);

  bool get overGiven => timesPerDay > 0 && givenToday >= timesPerDay;
}

class MedicationRepository implements PendingDoseSink {
  MedicationRepository(this.db, {NotificationStateStore? stateStore})
    : state = stateStore ?? NotificationStateStore(db) {
    doseScheduler = DoseScheduler(
      sink: this,
      snapshots: _doseSnapshots,
      now: DateTime.now,
    );
  }

  /// 预生成剂量行的调度器；构造体里注入 this 作为写口，避免 late 字段初始化器访问 this 的歧义。
  late final DoseScheduler doseScheduler;

  final AppDatabase db;

  /// 通知侧的小状态（忽略连击 / 降级标记）。`giveDose` 打卡后要清掉这一剂的
  /// 连击，否则用户打了卡、降级标记还在，提醒继续被静默（D-03）。
  ///
  /// 走构造注入而不是在方法里 new：`ReminderSync` 也是这么拿的
  /// （`stateStore ?? NotificationStateStore(db)`），测试可以塞同一个实例
  /// 观察副作用，生产走 `providers.dart` 默认值，行为不变。
  final NotificationStateStore state;

  static const String _accentKey = 'medication.active_prescription';

  /// 监听所有相关表。**不要只监听 pets** —— BUG-001/002 就是这么来的：
  /// 写 daily_logs / weights 不触发刷新，界面停在首帧。
  Stream<MedicationView> watch(String petId) async* {
    yield await load(petId);
    await for (final Set<TableUpdate> _ in db.tableUpdates(
      TableUpdateQuery.onAllTables(<TableInfo<Table, dynamic>>[
        db.pets,
        db.prescriptions,
        db.medications,
        db.medicationDoses,
        db.weights,
        // redline_rules 的监听 2026-11-25 删除：剂量换算与红线已整块拆掉，
        // 这条流再没有任何消费方（表与 13 条种子保留，业主还没定清表）。
        db.speciesProfiles,
        db.uiPrefs,
      ]),
    )) {
      yield await load(petId);
    }
  }

  Future<MedicationView> load(String petId, {DateTime? now}) async {
    final DateTime current = now ?? DateTime.now();
    final Pet? pet = await _pet(petId);
    if (pet == null) {
      return MedicationView(
        hasPet: false,
        havePrescription: false,
        weightGrams: null,
        freshness: computeFreshness(lastMeasuredAt: null, now: current),
        weightIsGram: false,
        timesPerDay: 0,
        givenToday: 0,
        slots: const <DoseSlot>[],
      );
    }

    final SpeciesProfile? profile = await _profile(pet.species);
    final bool useGram = (profile?.weightUnit ?? 'kg') == 'g';
    final FreshnessThresholds thresholds = FreshnessThresholds(
      freshDays: profile?.weightFreshDays ?? 14,
      staleDays: profile?.weightStaleDays ?? 45,
      precisionUnitIsGram: useGram,
    );

    final Weight? latest = await _latestWeight(petId);
    final FreshnessResult fresh = computeFreshness(
      lastMeasuredAt: latest == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(latest.measuredAt),
      now: current,
      thresholds: thresholds,
    );

    final Prescription? rx = await _activePrescription(petId, current);

    if (rx == null) {
      return MedicationView(
        hasPet: true,
        havePrescription: false,
        petName: pet.name,
        species: pet.species,
        weightGrams: latest?.grams,
        weightMeasuredAt: latest == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(latest.measuredAt),
        freshness: fresh,
        weightIsGram: useGram,
        timesPerDay: 0,
        givenToday: 0,
        slots: const <DoseSlot>[],
      );
    }

    final String? medicationId = await _medicationId(rx.id);

    final List<DoseSlot> slots = await _slotsWithState(
      petId: petId,
      medicationId: medicationId,
      timesPerDay: rx.timesPerDay,
      anchor: DateTime.fromMillisecondsSinceEpoch(rx.startAt),
      day: current,
      singleTruthSource: rx.doseUnit != null,
      repeatRule: rx.repeatRule,
    );


    final int givenToday = slots
        .where((DoseSlot s) => s.given && !s.isExtra)
        .length;

    return MedicationView(
      hasPet: true,
      havePrescription: true,
      petName: pet.name,
      species: pet.species,
      weightGrams: latest?.grams,
      weightMeasuredAt: latest == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(latest.measuredAt),
      freshness: fresh,
      weightIsGram: useGram,
      prescription: rx,
      medicationId: medicationId,
      timesPerDay: rx.timesPerDay,
      givenToday: givenToday,
      slots: slots,
    );
  }

  /// 建档。命中红线时**不写库**，直接返回命中结果由页面阻断。
  ///
  /// v5 起支持两条互斥的路径（PRD v0.9 §12）：
  /// - **直给量**（新表单）：传 [singleDoseValue] + [doseUnit]，用户抄的就是每次的量；
  /// - **按体重换算**（老路径）：传 [mgPerKg] / [mgPerTime]，由体重乘出毫克数。
  ///
  /// 两条路径写的是**同一张表的不同列**：新路径把 [doseBasis] / [strengthUnit]
  /// 落成占位值 `'direct'`、[strengthValue] 落 0，老路径的新列留 NULL。
  /// 判断走哪条路的唯一依据是 `doseUnit` 是否为 NULL，不是 `doseBasis` ——
  /// 后者是老字段，新路径下不承载信息。
  Future<void> createPrescription({
    required Pet pet,
    required String drugName,
    // ---- v5 直给量路径 ----
    String? scheduleMode,
    double? singleDoseValue,
    String? doseUnit,
    double? unitPerPiece,
    String? repeatRule,
    /// 仅「每隔一段时间」有值：首剂时刻数组的 JSON。其余模式传 null。
    String? doseTimesJson,
    /// 计划开始时刻（毫秒）。null 时取当前时刻。
    int? startAtMs,
    /// 计划结束时刻（毫秒）。null = 长期。优先于 [durationDays]。
    int? endAtMs,
    // ---- 老路径（按体重换算），新表单不再传 ----
    String doseBasis = 'direct',
    double? mgPerKg,
    double? mgPerTime,
    int timesPerDay = 1,
    double strengthValue = 0,
    String strengthUnit = 'direct',
    String divisible = 'plain',
    double? maxDailyMg,
    double? weightAtPrescriptionG,
    String? hospital,
    String? doctor,
    int? durationDays,
    String? note,
  }) async {

    final DateTime now = DateTime.now();
    final String rxId = generateId();
    final int startMs = startAtMs ?? now.millisecondsSinceEpoch;
    // endAtMs 优先；老路径仍可用 durationDays 表达「从今天起 N 天」。
    final int? endMs = endAtMs ??
        (durationDays == null
            ? null
            : now.add(Duration(days: durationDays)).millisecondsSinceEpoch);
    await db
        .into(db.prescriptions)
        .insert(
          PrescriptionsCompanion.insert(
            id: rxId,
            petId: pet.id,
            drugName: drugName.trim(),
            doseBasis: doseBasis,
            mgPerKg: Value(mgPerKg),
            mgPerTime: Value(mgPerTime),
            timesPerDay: Value(timesPerDay),
            strengthValue: strengthValue,
            strengthUnit: strengthUnit,
            divisible: Value(divisible),
            maxDailyMg: Value(maxDailyMg),
            weightAtPrescriptionG: Value(weightAtPrescriptionG),
            hospital: Value(hospital),
            doctor: Value(doctor),
            startAt: startMs,
            endAt: Value(endMs),
            note: Value(note),
            // v5 六列：老路径全 NULL，新路径填值。
            repeatRule: Value(repeatRule),
            scheduleMode: Value(scheduleMode),
            singleDoseValue: Value(singleDoseValue),
            doseUnit: Value(doseUnit),
            unitPerPiece: Value(unitPerPiece),
            doseTimesJson: Value(doseTimesJson),
            createdAt: now.millisecondsSinceEpoch,
            updatedAt: now.millisecondsSinceEpoch,
          ),
        );

    await db
        .into(db.medications)
        .insert(
          MedicationsCompanion.insert(
            id: generateId(),
            petId: pet.id,
            name: drugName.trim(),
            prescriptionId: Value(rxId),
            createdAt: now.millisecondsSinceEpoch,
            updatedAt: now.millisecondsSinceEpoch,
          ),
        );

    await db
        .into(db.uiPrefs)
        .insertOnConflictUpdate(
          UiPrefsCompanion.insert(key: _accentKey, value: rxId),
        );
    // PC-010：新处方会衍生出给药提醒，排进系统调度器。
    await doseScheduler.refreshForPrescription(rxId);
    ReminderReschedule.request();
  }



  /// 历史用药：跨天的给药流水。时间轴上也有，但这里要的是「这只宠物打过什么药、
  /// 每次多少 mg、有没有超次数」一屏看完，不用按月翻。
  Future<List<MedHistoryRow>> history(String petId, {int limit = 40}) async {
    final List<MedicationDose> rows = await (db.select(db.medicationDoses)
          ..where(($MedicationDosesTable t) =>
              t.petId.equals(petId) &
              t.deletedAt.isNull() &
              t.givenAt.isNotNull())
          ..orderBy(<OrderingTerm Function($MedicationDosesTable)>[
            (t) => OrderingTerm.desc(t.givenAt),
          ])
          ..limit(limit))
        .get();
    if (rows.isEmpty) return const <MedHistoryRow>[];

    final List<Medication> meds = await db.select(db.medications).get();
    final Map<String, String> nameById = <String, String>{
      for (final Medication m in meds) m.id: m.name,
    };

    return <MedHistoryRow>[
      for (final MedicationDose d in rows)
        MedHistoryRow(
          at: DateTime.fromMillisecondsSinceEpoch(d.givenAt!),
          drugName: nameById[d.medicationId] ?? '已删除的药品',
          mg: d.actualMg ?? d.plannedMg,
          isExtra: d.isExtra,
        ),
    ];
  }
  /// 改已存在的处方：只改处方本身与药品名，不动已有给药记录。
  /// 红线照旧拦一次——规则库更新后，昨天能存的药今天未必能存。
  ///
  /// v5：改处方一律写直给量六列（新表单是唯一入口）。老路径的
  /// `doseBasis` / `mgPerKg` / `mgPerTime` 保持默认值不覆盖 —— 若这是一条
  /// 老处方被改过一次，它从此走新路径，老列留着只是历史痕迹。
  Future<void> updatePrescription({
    required String prescriptionId,
    required Pet pet,
    required String drugName,
    String? scheduleMode,
    double? singleDoseValue,
    String? doseUnit,
    double? unitPerPiece,
    String? repeatRule,
    String? doseTimesJson,
    int? startAtMs,
    int? endAtMs,
    String doseBasis = 'direct',
    double? mgPerKg,
    double? mgPerTime,
    int timesPerDay = 1,
    double strengthValue = 0,
    String strengthUnit = 'direct',
    String divisible = 'plain',
    double? maxDailyMg,
    double? weightAtPrescriptionG,
    String? hospital,
    String? doctor,
    int? durationDays,
    String? note,
  }) async {

    final int now = DateTime.now().millisecondsSinceEpoch;
    final int? endMs = endAtMs ??
        (durationDays == null
            ? null
            : DateTime.now()
                  .add(Duration(days: durationDays))
                  .millisecondsSinceEpoch);
    await (db.update(db.prescriptions)
          ..where(($PrescriptionsTable t) => t.id.equals(prescriptionId)))
        .write(
      PrescriptionsCompanion(
        drugName: Value<String>(drugName.trim()),
        doseBasis: Value<String>(doseBasis),
        mgPerKg: Value<double?>(mgPerKg),
        mgPerTime: Value<double?>(mgPerTime),
        timesPerDay: Value<int>(timesPerDay),
        strengthValue: Value<double>(strengthValue),
        strengthUnit: Value<String>(strengthUnit),
        divisible: Value<String>(divisible),
        maxDailyMg: Value<double?>(maxDailyMg),
        weightAtPrescriptionG: Value<double?>(weightAtPrescriptionG),
        hospital: Value<String?>(hospital),
        doctor: Value<String?>(doctor),
        startAt: startAtMs == null ? const Value.absent() : Value<int>(startAtMs),
        endAt: Value<int?>(endMs),
        note: Value<String?>(note),
        // v5 六列：全部显式覆盖，避免「改了单位但旧 unitPerPiece 还留着」。
        repeatRule: Value<String?>(repeatRule),
        scheduleMode: Value<String?>(scheduleMode),
        singleDoseValue: Value<double?>(singleDoseValue),
        doseUnit: Value<String?>(doseUnit),
        unitPerPiece: Value<double?>(unitPerPiece),
        doseTimesJson: Value<String?>(doseTimesJson),
        updatedAt: Value<int>(now),
      ),
    );

    // 药品名与处方是两份数据，改一处要同步另一处，否则时间轴上还会显示旧药名。
    await (db.update(db.medications)
          ..where(($MedicationsTable t) => t.prescriptionId.equals(prescriptionId)))
        .write(
      MedicationsCompanion(
        name: Value<String>(drugName.trim()),
        updatedAt: Value<int>(now),
      ),
    );
    // PC-010：剂量/次数改了，接下来的提醒时间也变了（会重新生成剂量行）。
    await doseScheduler.refreshForPrescription(prescriptionId);
    ReminderReschedule.request();
  }
  /// 记录一次给药。返回 false 表示该时刻已经记过（幂等，防连点重复给药）。
  ///
  /// 两条路径的分界只有一条：**按 `(medicationId, scheduledAt)` 能不能查到行**。
  ///
  /// - 查得到 → 这是 DoseScheduler 预生成的 pending 行（或者之前补录过的行），
  ///   **只 UPDATE `given_at`，不 INSERT**。靠 `UNIQUE (medication_id,
  ///   scheduled_at)` 天然幂等，连点两次也只是同一行被写两次。
  /// - 查不到 → 窗口外打卡（处方预生成只覆盖 14 天 / 7 天，第 15 天点「已给」
  ///   时那一行不存在）。此时才 INSERT，`isExtra` 由调用方决定。
  ///
  /// **不要另加时间比较来判断「是不是窗口外」。** 行在不在就是唯一判据：
  /// 加一条 `scheduledAt > 某时刻` 的判据，会和「用户把处方从 14 天窗口里
  /// 改成 7 天」这类改动打架，而且两套判据迟早不一致。
  Future<bool> giveDose({
    required String petId,
    required String medicationId,
    required DateTime scheduledAt,
    required double? plannedMg,
    double? actualMg,
    double? unitCount,
    bool isExtra = false,
  }) async {
    final DateTime now = DateTime.now();
    final int nowMs = now.millisecondsSinceEpoch;
    final List<MedicationDose> existing =
        await (db.select(db.medicationDoses)..where(
              ($MedicationDosesTable t) =>
                  t.medicationId.equals(medicationId) &
                  t.scheduledAt.equals(scheduledAt.millisecondsSinceEpoch),
            ))
            .get();

    if (existing.isNotEmpty) {
      final MedicationDose row = existing.first;
      // 已经记过：只补 given_at（用户可能点了「已给」两次），不新增行。
      if (row.givenAt == null) {
        await (db.update(db.medicationDoses)
              ..where(($MedicationDosesTable t) => t.id.equals(row.id)))
            .write(
              MedicationDosesCompanion(
                givenAt: Value<int>(nowMs),
                // 计划量也补上：scheduler 造 pending 行时不知道剂量
                // （处方上只有一个数），打卡这一刻才知道，顺手写进去，
                // 历史列表与周报才有「这一次本来该多少」。
                plannedMg: Value<double?>(plannedMg),
                actualMg: Value<double?>(actualMg),
                unitCount: Value<double?>(unitCount),
                // **故意不写 isExtra。** 这一行是计划内的 pending 行，用户点了
                // 「已给」它仍然是计划内的一剂；把 isExtra 跟着调用方参数一起
                // 改，会让「计划内」变成「额外」，页面分组和周报分子都会错位。
                updatedAt: Value<int>(nowMs),
              ),
            );
      }
      // D-03：打卡后清掉这一剂的忽略连击与降级标记。
      // key 与 `reminder_sync.dart` 用的 `'dose:${dose.id}'` 必须完全一致 ——
      // 用的是 dose.id（行主键），不是 medicationId。
      await state.resetIgnoreStreak('dose:${row.id}');
      // 补写 given_at 也算状态变化：那一剂的通知该撤了。
      ReminderReschedule.request();
      return false;
    }

    final String newId = generateId();
    await db
        .into(db.medicationDoses)
        .insert(
          MedicationDosesCompanion.insert(
            id: newId,
            medicationId: medicationId,
            petId: petId,
            scheduledAt: scheduledAt.millisecondsSinceEpoch,
            givenAt: Value<int>(nowMs),
            plannedMg: Value<double?>(plannedMg),
            actualMg: Value<double?>(actualMg),
            unitCount: Value<double?>(unitCount),
            isExtra: Value<bool>(isExtra),
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
    // D-03：窗口外打卡同样要清连击（这一行没有预生成行，也就没有历史连击，
    // 但清一次是幂等的空操作，比「这里不用清」的分支判断更不容易漏）。
    await state.resetIgnoreStreak('dose:$newId');
    // PC-010：已给的这一剂不该再响；额外给药也可能影响后续排程。
    ReminderReschedule.request();
    return true;
  }

  /// 撤销一次给药（记错了）。只清除 given_at，保留计划行。
  Future<void> undoDose(String doseId) async {
    await (db.update(
      db.medicationDoses,
    )..where(($MedicationDosesTable t) => t.id.equals(doseId))).write(
      MedicationDosesCompanion(
        givenAt: const Value(null),
        updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
      ),
    );
    // PC-010：撤销给药等于「这一剂又没吃」，提醒要重新排回去。
    ReminderReschedule.request();
  }

  Future<void> stopPrescription(String prescriptionId) async {
    await (db.update(
      db.prescriptions,
    )..where(($PrescriptionsTable t) => t.id.equals(prescriptionId))).write(
      PrescriptionsCompanion(
        endAt: Value(DateTime.now().millisecondsSinceEpoch),
        updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
      ),
    );
    // PC-010：停药后所有衍生提醒都要撤掉。
    ReminderReschedule.request();
  }

  /// 删除处方，并级联清掉它名下的**全部**剂量行。返回软删的剂量行数。
  ///
  /// 卡 03ffb2fc 验收第 6 条：「删除处方 → medication_doses 该处方全部行消失」。
  ///
  /// 与 [stopPrescription] 的边界（两条都保留，语义不重叠）：
  /// - **结束这个疗程**：只写 `endAt = now`，**一行都不删**。历史给药记录
  ///   留在表里（时间轴、用药历史、周报继续看得到），只是不再往下排提醒。
  /// - **删除这条处方**：用户明确要求「这条从我的记录里消失」，处方名下
  ///   全部剂量行一起软删 —— 含已给、已跳过、`isExtra` 额外给药。
  ///
  /// 三条实现口径：
  ///
  /// 1. **软删，不物理删。** 与 `deleteSupply` / `deleteVaccine` /
  ///    `deleteDeworm` / 时间轴 `deleteEntry` 一致：物理删会让将来同步的
  ///    另一端把它当成「我这边缺数据」再传回来。软删足够让六处读取点同时
  ///    看不见 —— `reminder_sync.dart:156`、`timeline_repository.dart:212`、
  ///    `today_repository.dart:190`、`report_repository.dart:242`、
  ///    `report_data_loader.dart:184`、`history()` 全部带
  ///    `deletedAt.isNull()`，无需改任何读取点。
  ///
  /// 2. **剂量行按「处方 → 药品 → 剂量」两跳匹配，不只按 `prescription_id`。**
  ///    `giveDose` 在窗口外打卡时插入的行走 `prescription_id = NULL` 分支
  ///    （见 `:523` 附近的 `MedicationDosesCompanion.insert`），只按
  ///    `prescription_id` 删会漏掉这批额外给药行 —— 用户看到的是
  ///    「处方删了，时间轴里还挂着两次给药」。
  ///
  /// 3. **不删 `medications` 行，只软删 + 置 `active = false`。**
  ///    `medication_doses.medication_id` 是 NOT NULL 外键
  ///    （`PRAGMA foreign_keys = ON`），物理删药品行会撞外键约束。
  ///    软删后 `_activePrescription` 已按 `deletedAt.isNull()` 过滤，
  ///    用药页自然回到「没有在用处方」。
  Future<int> deletePrescription(
    String prescriptionId, {
    DateTime? now,
  }) async {
    final DateTime at = now ?? DateTime.now();
    final int nowMs = at.millisecondsSinceEpoch;

    final List<Medication> meds =
        await (db.select(db.medications)..where(
              ($MedicationsTable t) =>
                  t.prescriptionId.equals(prescriptionId) &
                  t.deletedAt.isNull(),
            ))
            .get();
    final List<String> medIds = <String>[
      for (final Medication m in meds) m.id,
    ];

    final int doses = await db.transaction<int>(() async {
      // 剂量行：prescription_id 命中，或挂在本次要删的药品下
      //（`isExtra` 行的 prescription_id 是 NULL，只能靠 medication_id 兜住）。
      // 已软删的行不重复计数，所以带 `deletedAt.isNull()`。
      final Expression<bool> byRx =
          db.medicationDoses.prescriptionId.equals(prescriptionId);
      final Expression<bool> match = medIds.isEmpty
          ? byRx
          : byRx | db.medicationDoses.medicationId.isIn(medIds);
      final int hit =
          await (db.update(db.medicationDoses)..where(
                ($MedicationDosesTable t) =>
                    match & t.deletedAt.isNull(),
              ))
              .write(
                MedicationDosesCompanion(
                  deletedAt: Value<int>(nowMs),
                  updatedAt: Value<int>(nowMs),
                ),
              );

      await (db.update(db.prescriptions)..where(
            ($PrescriptionsTable t) =>
                t.id.equals(prescriptionId) & t.deletedAt.isNull(),
          ))
          .write(
            PrescriptionsCompanion(
              deletedAt: Value<int>(nowMs),
              updatedAt: Value<int>(nowMs),
            ),
          );

      if (medIds.isNotEmpty) {
        await (db.update(db.medications)
              ..where(($MedicationsTable t) => t.id.isIn(medIds)))
            .write(
              MedicationsCompanion(
                deletedAt: Value<int>(nowMs),
                active: const Value<bool>(false),
                updatedAt: Value<int>(nowMs),
              ),
            );
      }

      // 用药页的「当前处方」书签（`_accentKey`）：留着指向已删处方，
      // 下次建档时 `insertOnConflictUpdate` 会把同一个 id 写回去，指到空行。
      await (db.delete(db.uiPrefs)..where(
            ($UiPrefsTable t) =>
                t.key.equals(_accentKey) & t.value.equals(prescriptionId),
          ))
          .go();

      return hit;
    });

    // PC-010：处方与剂量行都没了，系统里那批提醒必须撤掉。
    ReminderReschedule.request();
    return doses;
  }

  /// 建档页需要 Pet 本体（物种、生日）。
  Future<Pet?> petById(String petId) => _pet(petId);

  // ── 内部 ───────────────────────────────────────────────

  Future<Pet?> _pet(String petId) async {
    final List<Pet> rows =
        await (db.select(db.pets)..where(
              ($PetsTable t) => t.id.equals(petId) & t.deletedAt.isNull(),
            ))
            .get();
    return rows.isEmpty ? null : rows.first;
  }

  Future<SpeciesProfile?> _profile(String code) async {
    final List<SpeciesProfile> rows = await (db.select(
      db.speciesProfiles,
    )..where(($SpeciesProfilesTable t) => t.code.equals(code))).get();
    return rows.isEmpty ? null : rows.first;
  }

  Future<Weight?> _latestWeight(String petId) async {
    final List<Weight> rows =
        await (db.select(db.weights)
              ..where(
                ($WeightsTable t) =>
                    t.petId.equals(petId) & t.deletedAt.isNull(),
              )
              ..orderBy(<OrderingTerm Function($WeightsTable)>[
                ($WeightsTable t) => OrderingTerm.desc(t.measuredAt),
              ])
              ..limit(1))
            .get();
    return rows.isEmpty ? null : rows.first;
  }

  Future<Prescription?> _activePrescription(String petId, DateTime now) async {
    final int nowMs = now.millisecondsSinceEpoch;
    final List<Prescription> rows =
        await (db.select(db.prescriptions)
              ..where(
                ($PrescriptionsTable t) =>
                    t.petId.equals(petId) &
                    t.deletedAt.isNull() &
                    (t.endAt.isNull() | t.endAt.isBiggerThanValue(nowMs)),
              )
              ..orderBy(<OrderingTerm Function($PrescriptionsTable)>[
                ($PrescriptionsTable t) => OrderingTerm.desc(t.startAt),
              ]))
            .get();
    return rows.isEmpty ? null : rows.first;
  }

  Future<String?> _medicationId(String prescriptionId) async {
    final List<Medication> rows =
        await (db.select(db.medications)..where(
              ($MedicationsTable t) => t.prescriptionId.equals(prescriptionId),
            ))
            .get();
    return rows.isEmpty ? null : rows.first.id;
  }

  /// 把一批计划时刻落成 pending 剂量行。**已存在的行一律不动。**
  /// 返回实际新插入的行数。
  ///
  /// 三条不能改的实现约束：
  ///
  /// 1. **必须 `InsertMode.insertOrIgnore`，绝不能 `insertOnConflictUpdate`。**
  ///    后者撞 `UNIQUE (medication_id, scheduled_at)` 时会把整行覆盖成新值，
  ///    而新行的 `givenAt` 是 null —— 用户打了卡、下次启动重算，记录就没了。
  ///    这是本卡最危险的路径：症状是「打卡记录偶尔消失」，且只在重算后才显形。
  ///
  /// 2. **整批一个事务。** 42 行若逐条 await，中途崩溃会留下半截窗口：
  ///    页面上前 20 天有格子、后 22 天空白，且下一轮补窗也看不出是坏的。
  ///
  /// 3. **返回值用「事务前后行数差」算，不用 `insertOrIgnore` 的返回值。**
  ///    实测（drift 2.35.3 + sqlite3）：`insertOrIgnore` 成功插入返回 1，
  ///    但**撞 UNIQUE 或撞主键时返回的是 `last_insert_rowid()` 的值（2），
  ///    不是受影响行数 0**。直接拿它当「插入数」会把幂等重跑报成「又插了 N 行」，
  ///    测试断言也就跟着假绿。所以这里自己前后数一次。
  ///
  /// **一个处方可能对应多条 medication**（schema 上 `medications.prescriptionId`
  /// 没有 UNIQUE 约束，虽然当前唯一写入点 `createPrescription` 只写一条）。
  /// 所以这里按 prescriptionId 查出全部 medication 行逐条落库，而不是假设 1:1 ——
  /// 否则将来一旦出现多条，会出现「页面上有药、提醒永远不响」。
  /// DoseScheduler 只读快照：把生成实体转成纯值对象，scheduler 侧不出现 AppDatabase。
  Future<List<PrescriptionSnapshot>> _doseSnapshots() async {
    final List<Prescription> rxRows =
        await (db.select(db.prescriptions)
              ..where((t) => t.deletedAt.isNull()))
            .get();
    final List<Medication> medRows = await db.select(db.medications).get();
    return <PrescriptionSnapshot>[
      for (final Prescription rx in rxRows)
        PrescriptionSnapshot(
          prescriptionId: rx.id,
          petId: rx.petId,
          medicationIds: <String>[
            for (final Medication m in medRows)
              if (m.prescriptionId == rx.id) m.id,
          ],
          timesPerDay: rx.timesPerDay,
          startAtMs: rx.startAt,
          doseUnit: rx.doseUnit,
          scheduleMode: rx.scheduleMode,
          repeatRule: rx.repeatRule,
          doseTimesJson: rx.doseTimesJson,
          endAtMs: rx.endAt,
        ),
    ];
  }

  @override
  Future<int> upsertPendingDoses({
    required String prescriptionId,
    required String petId,
    required List<DateTime> scheduledAts,
  }) async {
    if (scheduledAts.isEmpty) return 0;

    // 处方 → 药品的映射：`prescriptions` 表**没有** medicationId 列，
    // 关系反着存在 `medications.prescriptionId` 上。
    final List<Medication> meds = await (db.select(db.medications)
          ..where(($MedicationsTable t) =>
              t.prescriptionId.equals(prescriptionId)))
        .get();
    // 取不到说明药品行被删了。此时不该硬造一行指向不存在的 medicationId ——
    // 外键是开着的（PRAGMA foreign_keys = ON），插进去会直接抛。
    if (meds.isEmpty) return 0;

    final int now = DateTime.now().millisecondsSinceEpoch;

    return db.transaction<int>(() async {
      int inserted = 0;
      for (final Medication med in meds) {
        final int before = await _doseRowCount(med.id);
        await db.batch((Batch batch) {
          for (final DateTime at in scheduledAts) {
            batch.insert(
              db.medicationDoses,
              MedicationDosesCompanion.insert(
                id: generateId(),
                medicationId: med.id,
                petId: petId,
                prescriptionId: Value<String>(prescriptionId),
                scheduledAt: at.millisecondsSinceEpoch,
                // 关键：pending 行的 givenAt 必须是 null，否则提醒侧
                // `givenAt.isNull()` 的过滤会把它当「已给」直接跳过。
                givenAt: const Value<int?>(null),
                isExtra: const Value<bool>(false),
                skipped: const Value<bool>(false),
                createdAt: now,
                updatedAt: now,
              ),
              mode: InsertMode.insertOrIgnore,
            );
          }
        });
        inserted += await _doseRowCount(med.id) - before;
      }
      return inserted;
    });
  }

  /// 删掉该处方下「窗口内不该存在」的 pending 行。返回删除行数。
  ///
  /// 删除条件必须**同时**满足六条（少一条都会删掉不该删的东西）：
  /// 1. `medication_id` 匹配；
  /// 2. `given_at IS NULL` —— 已打卡的绝不删；
  /// 3. `skipped = false` —— 已跳过的绝不删（用户标记过，是历史）；
  /// 4. `is_extra = false` —— 手动补录的绝不删；
  /// 5. `scheduled_at NOT IN validScheduledAts` —— 只清本轮没生成的行；
  /// 6. `scheduled_at >= todayStartMs` —— **过去的行一律保留**。
  ///
  /// 第 6 条不是优化，是防线。不加它的后果：用户 3 天没开 App，启动时窗口是
  /// `[今天, 今天+14]`，而库里有 `[3天前, 今天+11]` 的行 —— 3 天前到今天的
  /// 那些行不在 `validScheduledAts` 里，会被当成「多余」删掉。
  /// 用户「3 天前那剂没吃」的历史记录凭空消失，而这是喂给周报的数据。
  ///
  /// `todayStartMs` 与 `ReminderSync._bumpOverdueStreaks` 的下界同一个算法：
  /// `DateTime(now.y, now.m, now.d)` 的毫秒值。用「今日 00:00」而不是
  /// `now - N 小时`，是因为后者随执行时刻漂移，同一份数据在不同时间跑出
  /// 不同结论，测试无法复现。
  @override
  Future<int> pruneStalePendingDoses({
    required String medicationId,
    required Set<int> validScheduledAts,
    DateTime? now,
  }) async {
    // 空集合意味着上游展开异常（处方没规则、窗口算错、或者调用方传了默认值）。
    // 此时 NOT IN () 会退化成恒真、把该药品全部 pending 行删光 —— 一次数据全灭。
    // 不动比全删安全：多几行孤儿下一轮能清掉，删掉的历史行永远回不来。
    //
    // 实测（drift 2.35.3）：`isNotIn(<int>[])` 确实把该药品的行删到 0 行。
    // 别把它「优化」成不判空 —— 这不是防御性编程的洁癖，是这条 SQL 的语义。
    if (validScheduledAts.isEmpty) return 0;

    final DateTime current = now ?? DateTime.now();
    final int todayStartMs =
        DateTime(current.year, current.month, current.day)
            .millisecondsSinceEpoch;

    return (db.delete(db.medicationDoses)..where(
          ($MedicationDosesTable t) =>
              t.medicationId.equals(medicationId) &
              t.givenAt.isNull() &
              t.skipped.equals(false) &
              t.isExtra.equals(false) &
              t.scheduledAt.isBiggerOrEqualValue(todayStartMs) &
              t.scheduledAt.isNotIn(validScheduledAts),
        ))
        .go();
  }

  /// 数某药品名下的剂量行数（含已给 / 已跳过 / **已软删**）。
  /// 只服务 `upsertPendingDoses` 的前后差值，别处不要用。
  ///
  /// **这里故意不带 `deletedAt IS NULL`。** 数的是「这个药品占了几个
  /// `UNIQUE (medication_id, scheduled_at)` 槽位」，软删行照样占槽位、
  /// 照样会让 `insertOrIgnore` 跳过 —— 把它排除在计数外，差值就会把
  /// 「因软删行挡路而没插进去」算成「插进去了」，幂等判定当场失效。
  ///
  /// 已实测：把 `deletedAt.isNull()` 加进来，现有 16 条用例全绿（软删行在
  /// 事务内数量不变，两端同时排除，差值恰好不变），也就是说**这行过滤
  /// 是当前测试钉不住的**。钉不住不等于可以加 —— 一旦 upsert 内部引入
  /// 软删语义，或者将来有人给这条查询加时间窗过滤，差值立刻错。
  Future<int> _doseRowCount(String medicationId) {
    return (db.selectOnly(db.medicationDoses)
          ..addColumns(<Expression<Object>>[db.medicationDoses.id.count()])
          ..where(db.medicationDoses.medicationId.equals(medicationId)))
        .map((TypedResult row) => row.read(db.medicationDoses.id.count()) ?? 0)
        .getSingle();
  }

  Future<List<DoseSlot>> _slotsWithState({
    required String petId,
    required String? medicationId,
    required int timesPerDay,
    required DateTime anchor,
    required DateTime day,
    required bool singleTruthSource,
    String? repeatRule,
  }) async {
    final List<DateTime> planned = plannedSlots(
      timesPerDay: timesPerDay,
      anchor: anchor,
      day: day,
    );
    if (medicationId == null) {
      return planned
          .map((DateTime d) => DoseSlot(scheduledAt: d, given: false))
          .toList();
    }

    final DateTime dayStart = DateTime(day.year, day.month, day.day);
    final List<MedicationDose> rows =
        await (db.select(db.medicationDoses)..where(
              ($MedicationDosesTable t) =>
                  t.medicationId.equals(medicationId) &
                  t.scheduledAt.isBiggerOrEqualValue(
                    dayStart.millisecondsSinceEpoch,
                  ) &
                  t.scheduledAt.isSmallerThanValue(
                    dayStart
                        .add(const Duration(days: 1))
                        .millisecondsSinceEpoch,
                  ),
            ))
            .get();

    final Map<int, MedicationDose> byScheduled = <int, MedicationDose>{
      for (final MedicationDose d in rows) d.scheduledAt: d,
    };

    if (singleTruthSource) {
      final bool isAnchor =
          repeatRule == 'daily' ||
          (repeatRule != null && repeatRule.startsWith('weekly:'));
      final List<MedicationDose> live = rows
          .where((MedicationDose d) => d.deletedAt == null)
          .toList()
        ..sort((MedicationDose a, MedicationDose b) =>
            a.scheduledAt.compareTo(b.scheduledAt));
      return <DoseSlot>[
        for (int i = 0; i < live.length; i++)
          DoseSlot(
            scheduledAt:
                DateTime.fromMillisecondsSinceEpoch(live[i].scheduledAt),
            given: live[i].givenAt != null,
            givenAt: live[i].givenAt == null
                ? null
                : DateTime.fromMillisecondsSinceEpoch(live[i].givenAt!),
            isExtra: live[i].isExtra,
            skipped: live[i].skipped,
            isAnchorSlot: isAnchor,
            slotIndex: isAnchor ? i : 0,
          ),
      ];
    }

    return planned.map((DateTime d) {
      final MedicationDose? row = byScheduled[d.millisecondsSinceEpoch];
      return DoseSlot(
        scheduledAt: d,
        given: row?.givenAt != null,
        givenAt: row?.givenAt == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(row!.givenAt!),
        isExtra: row?.isExtra ?? false,
        skipped: row?.skipped ?? false,
      );
    }).toList();
  }


}

/// 按「每日 N 次」把一天均分。锚点取处方开立时刻的时:分。
///
/// 这是**给药时刻的排布**，不是剂量建议 —— 剂量永远来自兽医处方。
List<DateTime> plannedSlots({
  required int timesPerDay,
  required DateTime anchor,
  required DateTime day,
}) {
  if (timesPerDay <= 0) return const <DateTime>[];
  final int stepHours = 24 ~/ timesPerDay;
  final List<DateTime> out = <DateTime>[];
  for (int i = 0; i < timesPerDay; i++) {
    final DateTime slot = DateTime(
      day.year,
      day.month,
      day.day,
      anchor.hour,
      anchor.minute,
    ).add(Duration(hours: stepHours * i));
    if (slot.year == day.year &&
        slot.month == day.month &&
        slot.day == day.day) {
      out.add(slot);
    }
  }
  return out;
}

/// 历史用药的一行。
class MedHistoryRow {
  const MedHistoryRow({
    required this.at,
    required this.drugName,
    required this.mg,
    required this.isExtra,
  });

  final DateTime at;
  final String drugName;
  final double? mg;
  final bool isExtra;

  String get dateText {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${at.year}-${two(at.month)}-${two(at.day)} '
        '${two(at.hour)}:${two(at.minute)}';
  }

  String get mgText {
    final double? v = mg;
    if (v == null) return '';
    return v == v.roundToDouble()
        ? '${v.toStringAsFixed(0)} mg'
        : '${v.toStringAsFixed(2)} mg';
  }

  String get note => isExtra ? '超出计划次数' : '';
}
