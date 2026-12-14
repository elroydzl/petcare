import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/db/app_database.dart';
import '../../../core/weight_format.dart';
import '../../../providers.dart';
import '../domain/timeline_entry.dart';
import '../domain/exam_category.dart';
import 'attachment_store.dart';
import '../../dosing/data/medication_repository.dart';
import '../../today/data/today_repository.dart';
import '../../today/domain/today_cards.dart';

/// 时间轴数据源：把四张表映射成统一的 [TimelineEntry]。
///
/// 为什么在仓储层做映射而不是 SQL UNION：
/// 四张表的字段语义不同（疫苗看 nextDueAt、体重只有数值），
/// UNION 会把"换算"埋进 SQL，而换算规则属于领域层，改一次要找 four places。
class TimelineRepository {
  TimelineRepository(this.db);

  final AppDatabase db;

  Stream<List<TimelineEntry>> watchAll(String petId) async* {
    // 先给出首屏数据，再订阅四张表的变更。
    //
    // 不用 `customSelect('SELECT 1').watch()`：那会让"查询结果"驱动"再查询"，
    // 在 widget test 里表现为流永不静止（pumpAndSettle 死等）。
    // tableUpdates 只监听写入，语义正确且不会自激。
    yield await loadAll(petId);
    final Stream<Set<TableUpdate>> changes = db.tableUpdates(
      TableUpdateQuery.onAllTables(<TableInfo<Table, dynamic>>[
        db.healthEvents,
        db.weights,
        db.vaccines,
        db.dewormings,
        db.dailyLogs,
        db.medicationDoses,
        // PC-016：loadAll() 会把 attachments 拼成每条事件的缩略图，
        // 漏监听它就会出现「新建带照片的事件，照片不显示、要重进页面才有」。
        // 新建路径是先 insert healthEvents 再循环 addAttachment，
        // 第一次刷新时照片还没写完，全靠这一条把它补上。
        db.attachments,
      ]),
    );
    await for (final Set<TableUpdate> _ in changes) {
      yield await loadAll(petId);
    }
  }

  Future<List<TimelineEntry>> loadAll(String petId) async {
    final List<TimelineEntry> out = <TimelineEntry>[];

    // 1. 健康事件（主来源）
    final List<HealthEvent> events =
        await (db.select(db.healthEvents)..where(
              ($HealthEventsTable t) =>
                  t.petId.equals(petId) & t.deletedAt.isNull(),
            ))
            .get();
    // 附件按 eventId 分组，一次查完再拼，避免每条记录各查一次库
    final Map<String, List<String>> filesByEvent = <String, List<String>>{};
    // A13：附件 → 检查类型（落库在 attachments.caption）。
    final Map<String, Map<String, ExamCategory>> categoriesByEvent =
        <String, Map<String, ExamCategory>>{};
    final List<Attachment> files =
        await (db.select(db.attachments)..where(
              ($AttachmentsTable t) =>
                  t.petId.equals(petId) & t.deletedAt.isNull(),
            ))
            .get();
    for (final Attachment a in files) {
      final String? key = a.eventId;
      if (key == null) continue;
      (filesByEvent[key] ??= <String>[]).add(a.path);
      final ExamCategory? category = _categoryOf(a);
      if (category != null) {
        (categoriesByEvent[key] ??= <String, ExamCategory>{})[a.path] = category;
      }
    }

    for (final HealthEvent e in events) {
      final List<String> attached = filesByEvent[e.id] ?? const <String>[];
      out.add(
        TimelineEntry(
          id: e.id,
          kind: e.type,
          title: e.title,
          subtitle: _eventSubtitle(e) ?? '',
          occurredAt: DateTime.fromMillisecondsSinceEpoch(e.occurredAt),
          costCents: e.costCents,
          attachmentCount: attached.length,
          attachmentPaths: attached,
          attachmentCategories:
              categoriesByEvent[e.id] ?? const <String, ExamCategory>{},
          sourceTable: 'health_events',
          sourceId: e.id,
          hospital: e.hospital,
          doctor: e.doctor,
          detail: e.detail,
        ),
      );
    }

    // 2. 体重：单独成条，因为趋势页要的是序列，时间轴要的是"那天称了"
    final List<Weight> weights =
        await (db.select(db.weights)..where(
              ($WeightsTable t) => t.petId.equals(petId) & t.deletedAt.isNull(),
            ))
            .get();
    for (final Weight w in weights) {
      out.add(
        TimelineEntry(
          id: 'w-${w.id}',

          sourceId: w.id,
          kind: 'weight',
          // 标题就是这条记录在时间轴上的显示值，也走全站统一口径
          // （core/weight_format.dart）。编辑弹窗从 title 反解数值与单位，
          // 所以两边的位数必须一致，否则改体重会把 3 位小数截成 1 位。
          title: formatWeightText(
            grams: w.grams,
            useGram: w.precisionUnit == 'g',
          ),
          subtitle: w.note ?? (w.source == 'hospital' ? '医院称重' : '手动记录'),
          occurredAt: DateTime.fromMillisecondsSinceEpoch(w.measuredAt),
          sourceTable: 'weights',
        ),
      );
    }

    // 3. 疫苗
    final List<Vaccine> vaccines =
        await (db.select(db.vaccines)..where(
              ($VaccinesTable t) =>
                  t.petId.equals(petId) & t.deletedAt.isNull(),
            ))
            .get();
    for (final Vaccine v in vaccines) {
      out.add(
        TimelineEntry(
          id: 'v-${v.id}',

          sourceId: v.id,
          kind: 'vaccine',
          title: v.name,
          subtitle: <String?>[
            v.hospital,
            v.batchNo == null ? null : '批次 ${v.batchNo}',
          ].whereType<String>().join(' · '),
          occurredAt: DateTime.fromMillisecondsSinceEpoch(v.vaccinatedAt),
          sourceTable: 'vaccines',
        ),
      );
    }

    // 4. 驱虫
    final List<Deworming> deworms =
        await (db.select(db.dewormings)..where(
              ($DewormingsTable t) =>
                  t.petId.equals(petId) & t.deletedAt.isNull(),
            ))
            .get();
    for (final Deworming d in deworms) {
      out.add(
        TimelineEntry(
          id: 'd-${d.id}',

          sourceId: d.id,
          kind: 'deworm',
          title: '${d.kind == 'internal' ? '内驱' : '外驱'} · ${d.drugName}',
          subtitle: d.doseText ?? '',
          occurredAt: DateTime.fromMillisecondsSinceEpoch(d.usedAt),
          sourceTable: 'dewormings',
        ),
      );
    }

    // 5. 日常记录（按天汇总成一条）
    //
    // 为什么不逐条进时间轴：补水/进食一天十几条，逐条会把就诊、疫苗
    // 这些真正重要的事件挤到看不见。按天汇总既保留了"那天记了什么"，
    // 又不会让时间轴变成流水账。单条删除仍在「今日」页长按。
    final List<DailyLog> daily =
        await (db.select(db.dailyLogs)..where(
              ($DailyLogsTable t) =>
                  t.petId.equals(petId) & t.deletedAt.isNull(),
            ))
            .get();
    final Map<String, List<DailyLog>> byDay = <String, List<DailyLog>>{};
    for (final DailyLog l in daily) {
      final DateTime d = DateTime.fromMillisecondsSinceEpoch(l.occurredAt);
      final String key =
          '${d.year}-${d.month.toString().padLeft(2, '0')}-'
          '${d.day.toString().padLeft(2, '0')}';
      byDay.putIfAbsent(key, () => <DailyLog>[]).add(l);
    }
    byDay.forEach((String key, List<DailyLog> rows) {
      rows.sort(
        (DailyLog a, DailyLog b) => a.occurredAt.compareTo(b.occurredAt),
      );
      out.add(
        TimelineEntry(
          id: 'dl-$key',
          kind: 'daily',
          title: '日常记录 · ${rows.length} 条',
          subtitle: _dailySummary(rows),
          occurredAt: DateTime.fromMillisecondsSinceEpoch(rows.last.occurredAt),
          sourceTable: 'daily_logs',
          sourceId: null,
        ),
      );
    });

    // 5. 给药记录（含超出计划次数的额外给药）
    //
    // 为什么要进时间轴：用户翻时间轴是想知道"那天到底做了什么"，
    // 给药是这里信息量最大的一类，缺了它时间轴就没有说服力。
    final List<MedicationDose> doses = await (db.select(db.medicationDoses)
          ..where(($MedicationDosesTable t) =>
              t.petId.equals(petId) &
              t.deletedAt.isNull() &
              t.givenAt.isNotNull())
          ..orderBy(<OrderingTerm Function($MedicationDosesTable)>[
            (t) => OrderingTerm.desc(t.givenAt),
          ]))
        .get();
    if (doses.isNotEmpty) {
      final List<Medication> meds = await db.select(db.medications).get();
      final Map<String, Medication> medById = <String, Medication>{
        for (final Medication m in meds) m.id: m,
      };
      for (final MedicationDose d in doses) {
        final Medication? m = medById[d.medicationId];
        final double? mg = d.actualMg ?? d.plannedMg;
        final String amount = mg == null
            ? ''
            : ' ${mg == mg.roundToDouble() ? mg.toStringAsFixed(0) : mg.toStringAsFixed(2)} mg';
        out.add(
          TimelineEntry(
            id: 'md-${d.id}',
            kind: 'medication',
            title: '${m?.name ?? '用药'}$amount',
            subtitle: d.isExtra ? '超出计划次数 · 额外给药' : '按处方给药',
            occurredAt: DateTime.fromMillisecondsSinceEpoch(
              d.givenAt ?? d.scheduledAt,
            ),
            sourceTable: 'medication_doses',
            sourceId: d.id,
          ),
        );
      }
    }

    return out;
  }

  String _dailySummary(List<DailyLog> rows) {
    // 按指标汇总，一个指标只出一句：`陪伴 15 分钟 · 玩耍`。
    // 之前 sums 与 lastEnums 分别拼，同一个指标会出现两次
    //（真机上是「陪伴 15 分钟 · 陪伴 玩耍」）。
    final Map<String, double> sums = <String, double>{};
    final Map<String, String> lastEnums = <String, String>{};
    final List<String> order = <String>[];

    for (final DailyLog r in rows) {
      if (!order.contains(r.metric)) order.add(r.metric);
      final double? v = r.valueNum;
      if (v != null) {
        sums[r.metric] = (sums[r.metric] ?? 0) + v;
      }
      final String? e = r.valueEnum;
      if (e != null) lastEnums[r.metric] = e;
    }

    final List<String> parts = <String>[];
    for (final String m in order) {
      // 标签与单位统一问 today_cards，别再在这里抄一份：陪伴那次就是把
      // 「指标 → 中文名」抄了第三遍才漏成英文的。
      final String label = metricLabelOf(m);
      final double? v = sums[m];
      final String? e = lastEnums[m];
      if (v != null) {
        final String num = v == v.roundToDouble()
            ? v.toStringAsFixed(0)
            : v.toStringAsFixed(1);
        parts.add(
          e == null
              ? '$label $num${metricUnitOf(m)}'
              : '$label $num${metricUnitOf(m)} · ${enumLabelOf(m, e)}',
        );
      } else if (e != null) {
        parts.add('$label ${enumLabelOf(m, e)}');
      }
    }
    return parts.join(' · ');
  }

  String? _eventSubtitle(HealthEvent e) {
    final List<String> parts = <String>[];
    if (e.hospital != null && e.hospital!.isNotEmpty) parts.add(e.hospital!);
    if (e.doctor != null && e.doctor!.isNotEmpty) parts.add(e.doctor!);
    if (e.detail != null && e.detail!.isNotEmpty) parts.add(e.detail!);
    if (parts.isEmpty) return null;
    return parts.join(' · ');
  }

  /// 附件 → 检查类型。返回 null 表示「这张不是检查单」，不参与分类筛选
  /// （普通照片、随手拍的病历都属这一类）。
  ///
  /// 读的是 `caption` 列：老数据（A13 之前）这一列全是 null，此时用文件名
  /// 关键词兜底猜一次 —— 猜错也不写库，用户重新选过就以库里的为准。
  ExamCategory? _categoryOf(Attachment a) {
    if (a.kind != AttachmentKind.pdf.storage &&
        a.kind != AttachmentKind.lab.storage) {
      return null;
    }
    final String? raw = a.caption;
    if (raw != null && raw.isNotEmpty) {
      final ExamCategory stored = ExamCategory.fromStorage(raw);
      // 存的是枚举值就直接信；存的是早期手工写的自由文本，退回猜。
      if (ExamCategory.values.any((ExamCategory c) => c.storage == raw)) {
        return stored;
      }
    }
    return ExamCategory.fromFileName(a.path);
  }
}

final Provider<TimelineRepository> timelineRepositoryProvider =
    Provider<TimelineRepository>(
      (Ref ref) => TimelineRepository(ref.watch(dbProvider)),
    );

final timelineProvider = StreamProvider.family<List<TimelineEntry>, String>(
  (Ref ref, String petId) =>
      ref.watch(timelineRepositoryProvider).watchAll(petId),
);

extension TimelineWrites on TimelineRepository {
  /// 软删一条时间轴记录：按 sourceTable 落到对应的表，保留行与 sync 字段。
  /// 给某条健康事件挂一张附件。
  Future<void> addAttachment({
    required String petId,
    required String eventId,
    required String fileName,
    int? byteSize,
    // A13：附件分四类（image/pdf/lab/other）。列在 v1 就有、默认 'image'，
    // 所以这里只是开始写真值，不需要改表结构。
    String kind = 'image',
    String? mimeType,
    // A13 分类：检查类型写进 caption（枚举的 storage 值）。同样不用改表结构 ——
    // caption 列 v1 就有、此前全仓零读写。
    ExamCategory? category,
  }) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.attachments).insert(
      AttachmentsCompanion.insert(
        id: 'att-$eventId-$now-${fileName.hashCode}',
        petId: petId,
        eventId: Value<String>(eventId),
        path: fileName,
        kind: Value<String>(kind),
        mimeType: Value<String?>(mimeType),
        byteSize: Value<int?>(byteSize),
        caption: Value<String?>(category?.storage),
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  /// 改一张附件的检查类型。缩略图上点一下就用它。
  Future<void> setAttachmentCategory({
    required String eventId,
    required String fileName,
    required ExamCategory category,
  }) async {
    await (db.update(db.attachments)..where(
          ($AttachmentsTable t) =>
              t.eventId.equals(eventId) & t.path.equals(fileName),
        ))
        .write(
          AttachmentsCompanion(
            caption: Value<String>(category.storage),
            updatedAt: Value<int>(DateTime.now().millisecondsSinceEpoch),
          ),
        );
  }

  /// 删掉一条附件（软删）。文件本体先留着——恢复备份时还要用得上。
  Future<void> removeAttachment(String attachmentId) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await (db.update(db.attachments)
          ..where(($AttachmentsTable t) => t.id.equals(attachmentId)))
        .write(
      AttachmentsCompanion(
        deletedAt: Value<int>(now),
        updatedAt: Value<int>(now),
      ),
    );
  }

  /// 按「事件 + 文件名」摘掉附件，返回真正被软删的行数（PC-021）。
  ///
  /// 编辑表单里用户点掉的那张图只有文件名，没有行 id（[TimelineEntry]
  /// 对外只暴露 `attachmentPaths`），所以这里按 eventId + path 反查。
  /// 已经软删过的行不重复写，返回值让调用方能判断「有没有真的变化」。
  Future<int> removeAttachmentsByFile({
    required String eventId,
    required Iterable<String> fileNames,
  }) async {
    final List<String> names = fileNames.toList();
    if (names.isEmpty) return 0;
    final int now = DateTime.now().millisecondsSinceEpoch;
    final List<Attachment> rows =
        await (db.select(db.attachments)..where(
              ($AttachmentsTable t) =>
                  t.eventId.equals(eventId) &
                  t.deletedAt.isNull() &
                  t.path.isIn(names),
            ))
            .get();
    for (final Attachment row in rows) {
      await (db.update(db.attachments)
            ..where(($AttachmentsTable t) => t.id.equals(row.id)))
          .write(
        AttachmentsCompanion(
          deletedAt: Value<int>(now),
          updatedAt: Value<int>(now),
        ),
      );
    }
    return rows.length;
  }

  /// 库里所有**还活着**的附件文件名（未软删）。
  ///
  /// 给存储回收当白名单用：盘上有、但这张表里没有的文件就是孤儿。
  /// 只比文件名不比路径 —— 附件目录是唯一的，文件名本身带 owner+epoch
  /// 已经保证全局不重名。
  Future<Set<String>> liveAttachmentFiles() async {
    final List<Attachment> rows =
        await (db.select(db.attachments)
              ..where(($AttachmentsTable t) => t.deletedAt.isNull()))
            .get();
    return rows.map((Attachment a) => a.path).toSet();
  }

  Future<void> updateEvent({
    required String eventId,
    required String type,
    required String title,
    required DateTime occurredAt,
    String? hospital,
    String? doctor,
    String? detail,
    int? costCents,
  }) async {
    await (db.update(
      db.healthEvents,
    )..where(($HealthEventsTable t) => t.id.equals(eventId))).write(
      HealthEventsCompanion(
        type: Value<String>(type),
        title: Value<String>(title),
        occurredAt: Value<int>(occurredAt.millisecondsSinceEpoch),
        hospital: Value<String?>(hospital),
        // 医生与费用是最常改错的两项（名字打错、金额算错），
        // 只回写医院等于让「改这条记录」变成半截功能。
        doctor: Value<String?>(doctor),
        detail: Value<String?>(detail),
        costCents: Value<int?>(costCents),
        updatedAt: Value<int>(DateTime.now().millisecondsSinceEpoch),
      ),
    );
  }

  ///
  /// 不物理删除的理由：将来同步要能告诉服务器"这条被删了"，
  /// 物理删会让另一端把它当成新数据再传回来。
  ///
  /// 返回值是**真的删掉了没有**（PC-020）。之前这里 `void` + 静默 return，
  /// 页面却无条件弹「已删除」——删一条日常记录时用户以为删成功，其实什么
  /// 都没发生。现在调用方按返回值决定文案。
  ///
  /// - `daily_logs` 在时间轴里是**按天汇总**的一条，没有单行主键
  ///   （`sourceId == null`），删不了，返回 false，提示去今日页删单条；
  /// - `medication_doses` 交给 [MedicationRepository.undoDose]：清 given_at
  ///   而不是软删行——那行是排程的一部分，删了明天的提醒就没了。
  Future<bool> deleteEntry(TimelineEntry entry, {DateTime? now}) async {
    final String? id = entry.sourceId;
    final String? table = entry.sourceTable;
    if (table == null) return false;
    final int at = (now ?? DateTime.now()).millisecondsSinceEpoch;

    switch (table) {
      case 'health_events':
        await (db.update(
          db.healthEvents,
        )..where(($HealthEventsTable t) => t.id.equals(id!))).write(
          HealthEventsCompanion(
            deletedAt: Value<int>(at),
            updatedAt: Value<int>(at),
          ),
        );
        return true;
      case 'weights':
        await (db.update(
          db.weights,
        )..where(($WeightsTable t) => t.id.equals(id!))).write(
          WeightsCompanion(
            deletedAt: Value<int>(at),
            updatedAt: Value<int>(at),
          ),
        );
        return true;
      case 'vaccines':
        await (db.update(
          db.vaccines,
        )..where(($VaccinesTable t) => t.id.equals(id!))).write(
          VaccinesCompanion(
            deletedAt: Value<int>(at),
            updatedAt: Value<int>(at),
          ),
        );
        return true;
      case 'dewormings':
        await (db.update(db.dewormings)
              ..where(($DewormingsTable t) => t.id.equals(id!)))
            .write(
          DewormingsCompanion(
            deletedAt: Value<int>(at),
            updatedAt: Value<int>(at),
          ),
        );
        return true;
      case 'daily_logs':
        // 汇总条没有单行 id，只有从「今日」页长按才能删一条。
        if (id == null) return false;
        await TodayRepository(db).deleteLog(id);
        return true;
      case 'medication_doses':
        if (id == null) return false;
        await MedicationRepository(db).undoDose(id);
        return true;
      default:
        return false;
    }
  }
  /// 改体重：只有这一类支持就地编辑（其余需要整张表单，交给后续的编辑页）。
  Future<void> updateWeight(
    String weightId, {
    required double grams,
    DateTime? measuredAt,
    String? note,
  }) async {
    final int at = DateTime.now().millisecondsSinceEpoch;
    await (db.update(
      db.weights,
    )..where(($WeightsTable t) => t.id.equals(weightId))).write(
      WeightsCompanion(
        grams: Value<double>(grams),
        measuredAt: measuredAt == null
            ? const Value<int>.absent()
            : Value<int>(measuredAt.millisecondsSinceEpoch),
        note: note == null
            ? const Value<String?>.absent()
            : Value<String?>(note),
        updatedAt: Value<int>(at),
      ),
    );
  }
}
