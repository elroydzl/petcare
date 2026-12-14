import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/timeline/data/timeline_repository.dart';
import 'package:petcare/features/timeline/domain/timeline_entry.dart';

/// 日常摘要里一个指标只能出现一次。
///
/// 真机原始症状：`陪伴 15 分钟 · 陪伴 玩耍` —— 数值与枚举各拼了一句。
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
  });

  tearDown(() async {
    await db.close();
  });

  test('D4 有数值又有枚举时只写一段「陪伴 15 分钟 · 玩耍」', () async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.dailyLogs).insert(
      DailyLogsCompanion.insert(
        id: 'd-1',
        petId: 'pet-1',
        metric: 'companion',
        occurredAt: now,
        createdAt: now,
        updatedAt: now,
        valueNum: const Value<double>(15),
        valueEnum: const Value<String>('play'),
      ),
    );

    final List<TimelineEntry> all = await repo.loadAll('pet-1');
    final TimelineEntry e = all.firstWhere(
      (TimelineEntry x) => x.kind == 'daily',
    );

    expect(e.subtitle, contains('陪伴 15 分钟'));
    expect(e.subtitle, contains('玩耍'));
    // 同一指标不应该被写两遍
    expect('陪伴'.allMatches(e.subtitle).length, 1);
  });

  test('D5 只有枚举没有数值时写「排便 偏软」', () async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.dailyLogs).insert(
      DailyLogsCompanion.insert(
        id: 'd-1',
        petId: 'pet-1',
        metric: 'stool',
        occurredAt: now,
        createdAt: now,
        updatedAt: now,
        valueEnum: const Value<String>('soft'),
      ),
    );

    final List<TimelineEntry> all = await repo.loadAll('pet-1');
    final TimelineEntry e = all.firstWhere(
      (TimelineEntry x) => x.kind == 'daily',
    );
    expect(e.subtitle, '排便 偏软');
  });
}
