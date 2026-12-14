import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/timeline/data/timeline_repository.dart';
import 'package:petcare/features/timeline/domain/exam_category.dart';
import 'package:petcare/features/timeline/domain/timeline_entry.dart';

/// A13「检查类型分类」的领域层单测。
///
/// 口径：检查类型（血常规 / 生化 / B超 …）和文件类型（图片 / PDF）是两件事。
/// 前者落 attachments.caption，后者还是 attachments.kind。
void main() {
  group('ExamCategory 字典', () {
    test('七个常见类型都在，other 排最后', () {
      expect(
        ExamCategory.values.map((ExamCategory e) => e.label).toList(),
        <String>['血常规', '生化', '尿检', 'B超', 'X光', '镜检', '其它报告'],
      );
      expect(ExamCategory.other.index, ExamCategory.values.length - 1);
    });

    test('storage 值唯一且是 stable 的 snake_case', () {
      final Set<String> seen = <String>{};
      for (final ExamCategory c in ExamCategory.values) {
        expect(seen.add(c.storage), isTrue, reason: '${c.label} 的 storage 撞了');
        expect(c.storage, matches(RegExp(r'^[a-z_]+$')));
      }
    });

    test('pickable 覆盖全部类型且 other 固定排最后（用户也能显式选其它）', () {
      final List<ExamCategory> pickable = ExamCategory.pickable;
      expect(pickable.length, ExamCategory.values.length);
      expect(pickable.toSet().length, pickable.length);
      expect(pickable.last, ExamCategory.other);
    });

    test('fromStorage 认不了的一律落 other，不抛', () {
      expect(ExamCategory.fromStorage('blood_routine'), ExamCategory.bloodRoutine);
      expect(ExamCategory.fromStorage('xray'), ExamCategory.xray);
      expect(ExamCategory.fromStorage(null), ExamCategory.other);
      expect(ExamCategory.fromStorage(''), ExamCategory.other);
      expect(ExamCategory.fromStorage('随便什么东西'), ExamCategory.other);
    });
  });

  group('ExamCategory.fromFileName 兜底', () {
    test('中文文件名按关键词认类型', () {
      expect(ExamCategory.fromFileName('血常规-2026-03-01.pdf'), ExamCategory.bloodRoutine);
      expect(ExamCategory.fromFileName('生化全项.pdf'), ExamCategory.biochem);
      expect(ExamCategory.fromFileName('尿检报告.pdf'), ExamCategory.urinalysis);
      expect(ExamCategory.fromFileName('腹部B超.pdf'), ExamCategory.ultrasound);
      expect(ExamCategory.fromFileName('胸部X光.pdf'), ExamCategory.xray);
      expect(ExamCategory.fromFileName('细胞学镜检.pdf'), ExamCategory.cytology);
    });

    test('英文/罗马数字写法也认', () {
      expect(ExamCategory.fromFileName('CBC-0312.pdf'), ExamCategory.bloodRoutine);
      expect(ExamCategory.fromFileName('biochem-panel.pdf'), ExamCategory.biochem);
      expect(ExamCategory.fromFileName('urinalysis.pdf'), ExamCategory.urinalysis);
      expect(ExamCategory.fromFileName('ultrasound-echo.pdf'), ExamCategory.ultrasound);
      expect(ExamCategory.fromFileName('x-ray-chest.pdf'), ExamCategory.xray);
    });

    test('大小写不敏感', () {
      expect(ExamCategory.fromFileName('BLOOD-ROUTINE.PDF'), ExamCategory.bloodRoutine);
    });

    test('认不出来落 other，不因为文件名有 lab 就猜血常规', () {
      // 旧实现 kindOf() 见 "lab" 就当化验单——名字里的 lab 说明不了是哪一类。
      expect(ExamCategory.fromFileName('lab-1730.pdf'), ExamCategory.other);
      expect(ExamCategory.fromFileName('scan-001.pdf'), ExamCategory.other);
    });
  });

  group('TimelineEntry 携带检查类型', () {
    TimelineEntry entry(Map<String, ExamCategory> categories) => TimelineEntry(
      id: 'e1',
      kind: 'exam',
      title: '血检',
      occurredAt: DateTime(2026, 3, 1),
      attachmentPaths: categories.keys.toList(),
      attachmentCategories: categories,
    );

    test('examCategories 去重并按字典顺序排', () {
      final TimelineEntry e = entry(<String, ExamCategory>{
        'a.pdf': ExamCategory.xray,
        'b.pdf': ExamCategory.bloodRoutine,
        'c.pdf': ExamCategory.bloodRoutine,
      });
      expect(
        e.examCategories,
        <ExamCategory>[ExamCategory.bloodRoutine, ExamCategory.xray],
      );
    });

    test('没登记的附件不影响，默认空', () {
      final TimelineEntry e = TimelineEntry(
        id: 'e2',
        kind: 'exam',
        title: '检查',
        occurredAt: DateTime(2026, 3, 1),
      );
      expect(e.examCategories, isEmpty);
      expect(e.hasExamCategory(ExamCategory.bloodRoutine), isFalse);
    });

    test('availableExamCategories 只列真出现过的', () {
      final List<TimelineEntry> all = <TimelineEntry>[
        entry(<String, ExamCategory>{'a.pdf': ExamCategory.ultrasound}),
        entry(<String, ExamCategory>{'b.pdf': ExamCategory.bloodRoutine}),
      ];
      expect(availableExamCategories(all), <ExamCategory>[
        ExamCategory.bloodRoutine,
        ExamCategory.ultrasound,
      ]);
    });
  });

  group('TimelineFilter 按检查类型筛', () {
    final DateTime now = DateTime(2026, 3, 10);
    final List<TimelineEntry> all = <TimelineEntry>[
      TimelineEntry(
        id: 'a',
        kind: 'exam',
        title: '血检',
        occurredAt: DateTime(2026, 3, 1),
        attachmentPaths: const <String>['blood.pdf'],
        attachmentCategories: const <String, ExamCategory>{
          'blood.pdf': ExamCategory.bloodRoutine,
        },
      ),
      TimelineEntry(
        id: 'b',
        kind: 'exam',
        title: '影像',
        occurredAt: DateTime(2026, 3, 2),
        attachmentPaths: const <String>['us.pdf'],
        attachmentCategories: const <String, ExamCategory>{
          'us.pdf': ExamCategory.ultrasound,
        },
      ),
      TimelineEntry(
        id: 'c',
        kind: 'weight',
        title: '体重 4.2kg',
        occurredAt: DateTime(2026, 3, 5),
      ),
    ];

    test('不选类型 = 全部', () {
      expect(const TimelineFilter().apply(all, now: now).length, 3);
      expect(const TimelineFilter().hasExamFilter, isFalse);
    });

    test('单选血常规只留血常规那条', () {
      final TimelineFilter f = TimelineFilter(
        exams: <ExamCategory>{ExamCategory.bloodRoutine},
      );
      final List<TimelineEntry> out = f.apply(all, now: now);
      expect(out.map((TimelineEntry e) => e.id).toList(), <String>['a']);
    });

    test('多选是并集', () {
      final TimelineFilter f = TimelineFilter(
        exams: <ExamCategory>{
          ExamCategory.bloodRoutine,
          ExamCategory.ultrasound,
        },
      );
      expect(f.apply(all, now: now).length, 2);
    });

    test('没有附件的条目被类型筛排除', () {
      final TimelineFilter f = TimelineFilter(
        exams: <ExamCategory>{ExamCategory.bloodRoutine},
      );
      expect(
        f.apply(all, now: now).any((TimelineEntry e) => e.id == 'c'),
        isFalse,
      );
    });

    test('类型筛与类型 kind 筛可叠加', () {
      final TimelineFilter f = TimelineFilter(
        kinds: <String>{'exam'},
        exams: <ExamCategory>{ExamCategory.ultrasound},
      );
      final List<TimelineEntry> out = f.apply(all, now: now);
      expect(out.map((TimelineEntry e) => e.id).toList(), <String>['b']);
    });

    test('关键词能搜到检查类型名', () {
      final TimelineFilter f = const TimelineFilter(query: '血常规');
      final List<TimelineEntry> out = f.apply(all, now: now);
      expect(out.map((TimelineEntry e) => e.id).toList(), <String>['a']);
    });

    test('exams 非空会参与 isEmpty 判定（影响「清除筛选」按钮）', () {
      expect(
        const TimelineFilter(exams: <ExamCategory>{ExamCategory.bloodRoutine}).isEmpty,
        isFalse,
      );
      expect(const TimelineFilter().isEmpty, isTrue);
    });
  });

  group('附件落库：caption 存检查类型', () {
    late AppDatabase db;
    late TimelineRepository repo;

    setUp(() async {
      db = AppDatabase.memory();
      await db.into(db.pets).insert(
        PetsCompanion.insert(
          id: 'pet-1',
          name: '乔治',
          species: 'cat',
          createdAt: 1,
          updatedAt: 1,
        ),
      );
      await db.into(db.healthEvents).insert(
        HealthEventsCompanion.insert(
          id: 'ev-1',
          petId: 'pet-1',
          type: 'exam',
          title: '血检',
          occurredAt: DateTime(2026, 3, 1).millisecondsSinceEpoch,
          createdAt: 1,
          updatedAt: 1,
        ),
      );
      repo = TimelineRepository(db);
    });

    tearDown(() async => db.close());

    test('addAttachment 写了 category 就落 caption，读回来还是同一个', () async {
      await repo.addAttachment(
        petId: 'pet-1',
        eventId: 'ev-1',
        fileName: 'lab-1730.pdf',
        kind: 'pdf',
        mimeType: 'application/pdf',
        category: ExamCategory.bloodRoutine,
      );
      final Attachment row =
          await (db.select(db.attachments)..limit(1)).getSingle();
      expect(row.kind, 'pdf');
      expect(row.caption, 'blood_routine');

      final List<TimelineEntry> loaded = await repo.loadAll('pet-1');
      final TimelineEntry e = loaded.firstWhere(
        (TimelineEntry x) => x.id == 'ev-1',
      );
      expect(e.attachmentCategories['lab-1730.pdf'], ExamCategory.bloodRoutine);
      expect(e.examCategories, <ExamCategory>[ExamCategory.bloodRoutine]);
    });

    test('没给 category 时按文件名兜底，认不出落 other', () async {
      await repo.addAttachment(
        petId: 'pet-1',
        eventId: 'ev-1',
        fileName: '生化全项.pdf',
        kind: 'pdf',
      );
      await repo.addAttachment(
        petId: 'pet-1',
        eventId: 'ev-1',
        fileName: 'lab-1730.pdf',
        kind: 'pdf',
      );
      final List<TimelineEntry> loaded = await repo.loadAll('pet-1');
      final TimelineEntry e = loaded.firstWhere(
        (TimelineEntry x) => x.id == 'ev-1',
      );
      expect(e.attachmentCategories['生化全项.pdf'], ExamCategory.biochem);
      expect(e.attachmentCategories['lab-1730.pdf'], ExamCategory.other);
    });

    test('图片附件不参与检查类型（它不是报告）', () async {
      await repo.addAttachment(
        petId: 'pet-1',
        eventId: 'ev-1',
        fileName: 'photo-1.jpg',
        kind: 'image',
      );
      final List<TimelineEntry> loaded = await repo.loadAll('pet-1');
      final TimelineEntry e = loaded.firstWhere(
        (TimelineEntry x) => x.id == 'ev-1',
      );
      expect(e.attachmentCategories.containsKey('photo-1.jpg'), isFalse);
      expect(e.attachmentPaths, contains('photo-1.jpg'));
    });

    test('setAttachmentCategory 改已有附件，读回来是新的', () async {
      await repo.addAttachment(
        petId: 'pet-1',
        eventId: 'ev-1',
        fileName: 'lab-1730.pdf',
        kind: 'pdf',
        category: ExamCategory.other,
      );
      await repo.setAttachmentCategory(
        eventId: 'ev-1',
        fileName: 'lab-1730.pdf',
        category: ExamCategory.urinalysis,
      );
      final List<TimelineEntry> loaded = await repo.loadAll('pet-1');
      final TimelineEntry e = loaded.firstWhere(
        (TimelineEntry x) => x.id == 'ev-1',
      );
      expect(e.attachmentCategories['lab-1730.pdf'], ExamCategory.urinalysis);
    });

    test('不传 category 的老调用方式仍然能编译能写（向后兼容）', () async {
      await repo.addAttachment(
        petId: 'pet-1',
        eventId: 'ev-1',
        fileName: 'scan.pdf',
        kind: 'pdf',
        byteSize: 1024,
        mimeType: 'application/pdf',
      );
      final List<TimelineEntry> loaded = await repo.loadAll('pet-1');
      expect(loaded.firstWhere((TimelineEntry x) => x.id == 'ev-1').attachmentPaths,
          contains('scan.pdf'));
    });
  });
}
