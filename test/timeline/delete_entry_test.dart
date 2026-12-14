import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/timeline/data/timeline_repository.dart';
import 'package:petcare/features/timeline/domain/timeline_entry.dart';

/// PC-020：时间轴删除不能再"假成功"。
///
/// 改之前 [TimelineRepository.deleteEntry] 是 `void`，switch 只覆盖
/// health_events / weights / vaccines / dewormings，遇到日常记录与给药记录
/// 直接静默 return；页面却无条件弹「已删除」。用户删一条日常记录，看起来
/// 删掉了，其实库里什么都没变。
///
/// 现在返回 bool，且六类来源都能真的删：日常记录走今日页的软删、给药记录
/// 走 undoDose（清 given_at，不删排程行）。
void main() {
  late AppDatabase db;
  late TimelineRepository repo;

  setUp(() async {
    db = AppDatabase.memory();
    repo = TimelineRepository(db);
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '乔治',
            species: 'cat',
            createdAt: now,
            updatedAt: now,
          ),
        );
  });

  tearDown(() async {
    await db.close();
  });

  Future<String> seedLog() async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.dailyLogs).insert(
          DailyLogsCompanion.insert(
            id: 'log-1',
            petId: 'pet-1',
            metric: 'water',
            occurredAt: now,
            valueNum: const Value<double?>(80),
            createdAt: now,
            updatedAt: now,
          ),
        );
    return 'log-1';
  }

  Future<String> seedGivenDose() async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.medications).insert(
          MedicationsCompanion.insert(
            id: 'm-1',
            petId: 'pet-1',
            name: '头孢',
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.medicationDoses).insert(
          MedicationDosesCompanion.insert(
            id: 'dose-1',
            medicationId: 'm-1',
            petId: 'pet-1',
            scheduledAt: now,
            givenAt: Value<int?>(now),
            createdAt: now,
            updatedAt: now,
          ),
        );
    return 'dose-1';
  }

  test('D1 日常记录：传真实主键时返回 true，库里那行被软删（PC-020）', () async {
    final String id = await seedLog();

    // 时间轴上那条是"按天汇总"，自身没有主键；真正能删的是单条日志，
    // 所以这里用同一个 sourceTable + 真实 id 构造条目。
    final TimelineEntry entry = TimelineEntry(
      id: 'dl-x',
      kind: 'daily',
      title: '日常记录 · 1 条',
      occurredAt: DateTime.now(),
      sourceTable: 'daily_logs',
      sourceId: id,
    );

    expect(await repo.deleteEntry(entry), isTrue);

    final DailyLog row = await (db.select(
      db.dailyLogs,
    )..where(($DailyLogsTable t) => t.id.equals(id))).getSingle();
    expect(row.deletedAt, isNotNull);
  });

  test('D2 日常记录汇总条（没有主键）返回 false，界面据此提示去今日页删（PC-020）',
      () async {
    await seedLog();

    final List<TimelineEntry> entries = await repo.loadAll('pet-1');
    final TimelineEntry summary = entries.firstWhere(
      (TimelineEntry e) => e.sourceTable == 'daily_logs',
    );
    expect(summary.sourceId, isNull, reason: '汇总条本来就没有单行主键');

    expect(await repo.deleteEntry(summary), isFalse);

    // 未删除，数据还在
    final DailyLog row = (await db.select(db.dailyLogs).get()).single;
    expect(row.deletedAt, isNull);
  });

  test('D3 给药记录：返回 true，given_at 被清空但排程行还在（PC-020）', () async {
    final String id = await seedGivenDose();

    final List<TimelineEntry> entries = await repo.loadAll('pet-1');
    final TimelineEntry dose = entries.firstWhere(
      (TimelineEntry e) => e.sourceTable == 'medication_doses',
    );
    expect(dose.sourceId, id);

    expect(await repo.deleteEntry(dose), isTrue);

    final MedicationDose row = await (db.select(
      db.medicationDoses,
    )..where(($MedicationDosesTable t) => t.id.equals(id))).getSingle();
    expect(row.givenAt, isNull, reason: '撤销给药 = 清 given_at');
    expect(row.deletedAt, isNull, reason: '排程行要留着，否则明天的提醒也没了');
  });

  test('D4 没有来源信息的条目返回 false，不会假装删成功（PC-020）', () async {
    final TimelineEntry orphan = TimelineEntry(
      id: 'x-1',
      kind: 'unknown',
      title: '来源未知',
      occurredAt: DateTime.fromMillisecondsSinceEpoch(0),
    );
    expect(await repo.deleteEntry(orphan), isFalse);
  });
}
