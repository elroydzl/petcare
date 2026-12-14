import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/timeline/data/timeline_repository.dart';
import 'package:petcare/features/timeline/domain/timeline_entry.dart';

/// 健康事件附件。
///
/// PRD 的 P0 写「每条记录可以包含图片及附件」，attachments 表建了三周
/// 一次都没被读写过 —— 这一组测试保证它真的接上了，而不是又一张空表。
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
        type: 'exam',
        title: '血常规',
        occurredAt: now,
        createdAt: now,
        updatedAt: now,
      ),
    );
  });

  tearDown(() async {
    await db.close();
  });

  test('A1 挂上两张附件后，时间轴条目带两个文件名', () async {
    await repo.addAttachment(
      petId: 'pet-1',
      eventId: 'ev-1',
      fileName: 'ev-1-100.jpg',
    );
    await repo.addAttachment(
      petId: 'pet-1',
      eventId: 'ev-1',
      fileName: 'ev-1-200.jpg',
    );

    final List<TimelineEntry> entries = await repo.loadAll('pet-1');
    final TimelineEntry ev = entries.firstWhere(
      (TimelineEntry e) => e.sourceId == 'ev-1',
    );

    expect(ev.attachmentPaths.length, 2);
    expect(ev.attachmentCount, 2);
    expect(ev.attachmentPaths, contains('ev-1-100.jpg'));
  });

  test('A2 没有附件的记录给出空列表而不是 null', () async {
    final List<TimelineEntry> entries = await repo.loadAll('pet-1');
    final TimelineEntry ev = entries.firstWhere(
      (TimelineEntry e) => e.sourceId == 'ev-1',
    );

    expect(ev.attachmentPaths, isEmpty);
    expect(ev.attachmentCount, 0);
  });

  test('A3 软删附件后它不再出现在时间轴上，但行还在库里', () async {
    await repo.addAttachment(
      petId: 'pet-1',
      eventId: 'ev-1',
      fileName: 'ev-1-100.jpg',
    );
    final Attachment row = await db.select(db.attachments).getSingle();

    await repo.removeAttachment(row.id);

    final List<TimelineEntry> entries = await repo.loadAll('pet-1');
    final TimelineEntry ev = entries.firstWhere(
      (TimelineEntry e) => e.sourceId == 'ev-1',
    );
    expect(ev.attachmentPaths, isEmpty);

    // 物删会让同步另一端把它当新数据再传回来，所以必须是软删
    final List<Attachment> rows = await db.select(db.attachments).get();
    expect(rows.length, 1);
    expect(rows.single.deletedAt, isNotNull);
  });

  test('A4 附件只属于自己那场就诊，不会串到别的记录上', () async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.healthEvents).insert(
      HealthEventsCompanion.insert(
        id: 'ev-2',
        petId: 'pet-1',
        type: 'visit',
        title: '复诊',
        occurredAt: now,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await repo.addAttachment(
      petId: 'pet-1',
      eventId: 'ev-1',
      fileName: 'only-ev1.jpg',
    );

    final List<TimelineEntry> entries = await repo.loadAll('pet-1');
    final TimelineEntry first = entries.firstWhere(
      (TimelineEntry e) => e.sourceId == 'ev-1',
    );
    final TimelineEntry second = entries.firstWhere(
      (TimelineEntry e) => e.sourceId == 'ev-2',
    );

    expect(first.attachmentPaths, <String>['only-ev1.jpg']);
    expect(second.attachmentPaths, isEmpty);
  });

  test('A5 附件按 petId 隔离，别的宠物的图不会混进来', () async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.pets).insert(
      PetsCompanion.insert(
        id: 'pet-2',
        name: 'Nana',
        species: 'dog',
        createdAt: now,
        updatedAt: now,
      ),
    );
    await db.into(db.attachments).insert(
      AttachmentsCompanion.insert(
        id: 'att-other',
        petId: 'pet-2',
        eventId: const Value<String>('ev-1'),
        path: 'other-pet.jpg',
        createdAt: now,
        updatedAt: now,
      ),
    );

    final List<TimelineEntry> entries = await repo.loadAll('pet-1');
    final TimelineEntry ev = entries.firstWhere(
      (TimelineEntry e) => e.sourceId == 'ev-1',
    );
    expect(ev.attachmentPaths, isEmpty);
  });

  test('A6 按文件名批量软删：只删被移除的那张，留着的还是好的（PC-021）',
      () async {
    await repo.addAttachment(
      petId: 'pet-1',
      eventId: 'ev-1',
      fileName: 'ev-1-100.jpg',
    );
    await repo.addAttachment(
      petId: 'pet-1',
      eventId: 'ev-1',
      fileName: 'ev-1-200.jpg',
    );

    // 页面保存时算的是 `before.difference(after)`，也就是"原来有、现在没了"。
    final int removed = await repo.removeAttachmentsByFile(
      eventId: 'ev-1',
      fileNames: <String>['ev-1-100.jpg'],
    );

    expect(removed, 1);

    final List<Attachment> rows = await db.select(db.attachments).get();
    final Attachment gone =
        rows.firstWhere((Attachment r) => r.path == 'ev-1-100.jpg');
    final Attachment kept =
        rows.firstWhere((Attachment r) => r.path == 'ev-1-200.jpg');
    expect(gone.deletedAt, isNotNull, reason: '被移除的图要软删');
    expect(kept.deletedAt, isNull, reason: '没被移除的图不能跟着一起没');

    final List<TimelineEntry> entries = await repo.loadAll('pet-1');
    final TimelineEntry ev = entries.firstWhere(
      (TimelineEntry e) => e.sourceId == 'ev-1',
    );
    expect(ev.attachmentPaths, <String>['ev-1-200.jpg']);
  });

  test('A7 批量软删不碰别的记录、也不重复删已经删掉的', () async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.healthEvents).insert(
      HealthEventsCompanion.insert(
        id: 'ev-2',
        petId: 'pet-1',
        type: 'visit',
        title: '复诊',
        occurredAt: now,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await repo.addAttachment(
      petId: 'pet-1',
      eventId: 'ev-1',
      fileName: 'same-name.jpg',
    );
    await repo.addAttachment(
      petId: 'pet-1',
      eventId: 'ev-2',
      fileName: 'same-name.jpg',
    );

    final int removed = await repo.removeAttachmentsByFile(
      eventId: 'ev-1',
      fileNames: <String>['same-name.jpg'],
    );
    expect(removed, 1);

    final List<Attachment> rows = await db.select(db.attachments).get();
    final Attachment other =
        rows.firstWhere((Attachment r) => r.eventId == 'ev-2');
    expect(other.deletedAt, isNull);

    // 再删一次：已经软删的行不再计入，返回 0 而不是 1。
    final int again = await repo.removeAttachmentsByFile(
      eventId: 'ev-1',
      fileNames: <String>['same-name.jpg'],
    );
    expect(again, 0);
  });

  test('A7 liveAttachmentFiles 只回未软删的路径，给孤儿清理当白名单', () async {
    await repo.addAttachment(
      petId: 'pet-1',
      eventId: 'ev-1',
      fileName: 'ev-1-100.jpg',
    );
    await repo.addAttachment(
      petId: 'pet-1',
      eventId: 'ev-1',
      fileName: 'ev-1-200.jpg',
    );
    await repo.removeAttachmentsByFile(
      eventId: 'ev-1',
      fileNames: <String>['ev-1-200.jpg'],
    );

    final Set<String> live = await repo.liveAttachmentFiles();
    expect(live.contains('ev-1-100.jpg'), isTrue);
    expect(
      live.contains('ev-1-200.jpg'),
      isFalse,
      reason: '软删的算孤儿：盘上还在但库里不要它了',
    );
  });
}
