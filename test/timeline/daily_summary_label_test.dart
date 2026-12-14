import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/timeline/data/timeline_repository.dart';
import 'package:petcare/features/timeline/domain/timeline_entry.dart';

/// 时间轴的日常摘要不能出现英文键。
///
/// 真机上的原始症状是 `日常记录 · 6 条` 下面写着
/// `补水 70mL · companion 25 · 排便 正常 · companion groom` —— 用户看到的
/// 是 `companion`，因为摘要自己抄了一份「指标 → 中文名」的映射、没跟上新指标。
/// 这组测试锁住「摘要里不出现任何下划线/英文键」这条底线。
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

  Future<TimelineEntry> singleDaily() async {
    final List<TimelineEntry> all = await repo.loadAll('pet-1');
    return all.firstWhere((TimelineEntry e) => e.kind == 'daily');
  }

  test('D1 陪伴的摘要写中文，不写 companion / play', () async {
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

    final TimelineEntry e = await singleDaily();
    expect(e.subtitle, contains('陪伴'));
    expect(e.subtitle, contains('15'));
    expect(e.subtitle, isNot(contains('companion')));
    expect(e.subtitle, isNot(contains('play')));
  });

  test('D2 补水与排便的摘要仍是中文并带单位', () async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.dailyLogs).insert(
      DailyLogsCompanion.insert(
        id: 'd-1',
        petId: 'pet-1',
        metric: 'water',
        occurredAt: now,
        createdAt: now,
        updatedAt: now,
        valueNum: const Value<double>(70),
      ),
    );
    await db.into(db.dailyLogs).insert(
      DailyLogsCompanion.insert(
        id: 'd-2',
        petId: 'pet-1',
        metric: 'stool',
        occurredAt: now + 1000,
        createdAt: now,
        updatedAt: now,
        valueEnum: const Value<String>('soft'),
      ),
    );

    final TimelineEntry e = await singleDaily();
    expect(e.subtitle, contains('补水 70 mL'));
    expect(e.subtitle, contains('排便 偏软'));
    expect(e.subtitle, isNot(contains('water')));
    expect(e.subtitle, isNot(contains('soft')));
  });

  test('D3 未注册的指标至少不会渲染成空字符串', () async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.dailyLogs).insert(
      DailyLogsCompanion.insert(
        id: 'd-1',
        petId: 'pet-1',
        metric: 'shedding_rate',
        occurredAt: now,
        createdAt: now,
        updatedAt: now,
        valueNum: const Value<double>(3),
      ),
    );

    final TimelineEntry e = await singleDaily();
    // 认不出就原样显示键名，比吞掉更利于我们发现漏改
    expect(e.subtitle, contains('shedding_rate'));
    expect(e.subtitle, contains('3'));
  });
}
