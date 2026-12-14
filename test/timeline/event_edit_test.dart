import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/timeline/data/timeline_repository.dart';
import 'package:petcare/features/timeline/domain/timeline_entry.dart';

/// 「改这条记录」不是半截功能。
///
/// 就诊记录里最常改错的是医生和费用（名字打错、金额算错）。原来
/// updateEvent 只回写标题/类型/日期/医院，改了医生再打开还是旧的。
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
        name: 'Mimi',
        species: 'cat',
        createdAt: now,
        updatedAt: now,
      ),
    );
    await db.into(db.healthEvents).insert(
      HealthEventsCompanion.insert(
        id: 'ev-1',
        petId: 'pet-1',
        type: 'visit',
        title: '咳嗽复诊',
        occurredAt: now,
        hospital: const Value<String>('老医院'),
        doctor: const Value<String>('王医生'),
        costCents: const Value<int>(52000),
        createdAt: now,
        updatedAt: now,
      ),
    );
  });

  tearDown(() async {
    await db.close();
  });

  test('E1 医生与费用能改，不是改完还是旧值', () async {
    await repo.updateEvent(
      eventId: 'ev-1',
      type: 'visit',
      title: '咳嗽复诊',
      occurredAt: DateTime.now(),
      hospital: '新医院',
      doctor: '李医生',
      costCents: 12850,
    );

    final HealthEvent row = await db.select(db.healthEvents).getSingle();
    expect(row.hospital, '新医院');
    expect(row.doctor, '李医生');
    expect(row.costCents, 12850);
  });

  test('E2 编辑时不清空没传的字段以外的内容', () async {
    await repo.updateEvent(
      eventId: 'ev-1',
      type: 'exam',
      title: '血常规',
      occurredAt: DateTime.now(),
      hospital: null,
      doctor: null,
      costCents: null,
    );

    final HealthEvent row = await db.select(db.healthEvents).getSingle();
    expect(row.type, 'exam');
    expect(row.title, '血常规');
    // 显式传 null 表示用户清空了这几栏
    expect(row.hospital, isNull);
    expect(row.doctor, isNull);
    expect(row.costCents, isNull);
  });

  test('E3 编辑后时间轴上读到的是新值，且费用文案正确', () async {
    await repo.updateEvent(
      eventId: 'ev-1',
      type: 'visit',
      title: '咳嗽复诊',
      occurredAt: DateTime.now(),
      hospital: '新医院',
      doctor: '李医生',
      costCents: 12850,
    );

    final List<TimelineEntry> all = await repo.loadAll('pet-1');
    final TimelineEntry e = all.firstWhere(
      (TimelineEntry x) => x.sourceId == 'ev-1',
    );
    expect(e.doctor, '李医生');
    expect(e.costText, '¥128.50');
    expect(e.subtitle, contains('新医院'));
    expect(e.subtitle, contains('李医生'));
  });
}
