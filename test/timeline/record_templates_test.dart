import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/timeline/data/record_templates.dart';

/// 常用模板的存取与上限（PRD §4 P1-4：3 条，存 ui_prefs，不入业务表）。
void main() {
  late AppDatabase db;
  late RecordTemplateStore store;

  setUp(() {
    db = AppDatabase.memory();
    store = RecordTemplateStore(db);
  });

  tearDown(() async {
    await db.close();
  });

  RecordTemplate t(String title, {String kind = 'visit', String? hospital}) =>
      RecordTemplate(kind: kind, title: title, hospital: hospital);

  test('T1 空库读出空表，不报错', () async {
    expect(await store.load(), isEmpty);
  });

  test('T2 存一条读回一个，字段不丢', () async {
    await store.save(
      RecordTemplate(
        kind: 'exam',
        title: '血常规',
        hospital: '安心动物医院',
        doctor: '王医生',
        costCents: 28050,
      ),
    );
    final List<RecordTemplate> list = await store.load();
    expect(list, hasLength(1));
    expect(list.single.kind, 'exam');
    expect(list.single.title, '血常规');
    expect(list.single.hospital, '安心动物医院');
    expect(list.single.doctor, '王医生');
    expect(list.single.costCents, 28050);
  });

  test('T3 最多 3 条：第 4 条挤掉最旧的那条', () async {
    await store.save(t('第一条'));
    await store.save(t('第二条'));
    await store.save(t('第三条'));
    expect((await store.load()).map((RecordTemplate e) => e.title),
        <String>['第三条', '第二条', '第一条']);

    await store.save(t('第四条'));
    final List<RecordTemplate> list = await store.load();
    expect(list, hasLength(RecordTemplateStore.maxCount));
    expect(list.map((RecordTemplate e) => e.title),
        <String>['第四条', '第三条', '第二条']);
  });

  test('T4 同类型同标题同医院：覆盖而不是新增，且提到最前', () async {
    await store.save(t('复诊'));
    await store.save(t('体检', kind: 'exam'));
    await store.save(t('复诊'));

    final List<RecordTemplate> list = await store.load();
    expect(list.where((RecordTemplate e) => e.title == '复诊'), hasLength(1));
    expect(list.first.title, '复诊', reason: '重复保存要提到最前');
  });

  test('T5 标题或医院不同就是两条（signature 不撞）', () async {
    await store.save(t('复诊'));
    await store.save(t('复诊', hospital: '安心动物医院'));
    expect(await store.load(), hasLength(2));
  });

  test('T6 删单条与清空', () async {
    await store.save(t('A'));
    await store.save(t('B'));
    final List<RecordTemplate> afterRemove = await store.removeAt(0);
    expect(afterRemove.map((RecordTemplate e) => e.title), <String>['A']);

    await store.clear();
    expect(await store.load(), isEmpty);
  });

  test('T7 越界下标不炸，原样返回', () async {
    await store.save(t('A'));
    final List<RecordTemplate> list = await store.removeAt(9);
    expect(list, hasLength(1));
  });

  test('T8 存的 JSON 坏掉时当空表，不让新增记录整页崩', () async {
    await db.into(db.uiPrefs).insertOnConflictUpdate(
          UiPrefsCompanion.insert(
            key: RecordTemplateStore.prefKey,
            value: '{这不是 JSON',
          ),
        );
    expect(await store.load(), isEmpty);

    // 坏数据之后还能正常写入。
    await store.save(t('修好了'));
    expect(await store.load(), hasLength(1));
  });

  test('T9 超过 3 条的老数据读出来也截到 3 条', () async {
    await db.into(db.uiPrefs).insertOnConflictUpdate(
          UiPrefsCompanion.insert(
            key: RecordTemplateStore.prefKey,
            value: '[{"kind":"visit","title":"a"},'
                '{"kind":"visit","title":"b"},'
                '{"kind":"visit","title":"c"},'
                '{"kind":"visit","title":"d"}]',
          ),
        );
    final List<RecordTemplate> list = await store.load();
    expect(list, hasLength(3));
    expect(list.map((RecordTemplate e) => e.title), <String>['a', 'b', 'c']);
  });

  test('T10 label 优先标题，标题空时退医院，都空给「未命名」', () {
    expect(t('复诊', hospital: '安心').label, '复诊 · 安心');
    expect(t('').label, '未命名');
    expect(t('', hospital: '安心').label, '安心');
  });

  test('T11 模板存在 ui_prefs 不进业务表：写模板不产生 rev 变动', () async {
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
    final Pet before = await (db.select(db.pets)
          ..where(($PetsTable p) => p.id.equals('pet-1')))
        .getSingle();
    await store.save(t('复诊'));
    final Pet after = await (db.select(db.pets)
          ..where(($PetsTable p) => p.id.equals('pet-1')))
        .getSingle();
    expect(after.rev, before.rev, reason: '模板是偏好，不该碰业务表的 rev');
    expect(after.updatedAt, before.updatedAt);
  });
}
