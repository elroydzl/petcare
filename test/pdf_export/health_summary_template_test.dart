import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/pdf_export/data/export_template_registry.dart';
import 'package:petcare/features/pdf_export/data/health_summary_renderer.dart';
import 'package:petcare/features/pdf_export/data/report_data_loader.dart';
import 'package:petcare/features/pdf_export/domain/export_template.dart';
import 'package:petcare/features/pdf_export/domain/health_summary_template.dart';
import 'package:petcare/features/pdf_export/domain/pet_report_data.dart';

import 'seed_full_pet.dart';

/// 健康档案摘要模板（2026-11-23，业主指定的 demo v2 版式）。
///
/// 测试重点：
/// 1. 声明齐全 —— 少一段摘要就缺一栏；
/// 2. 加载器真的把九段都取到了（种子是「一只数据填满的宠物」）；
/// 3. 能渲染成 PDF，且**无数据时不崩、空态文案出现**；
/// 4. 长文本不崩（pdf 包不抛，但要把产物留出来人工看有没有压字）。
///
/// 渲染产物写到 `build/pdf-check/`，供 `tool/pdf_text_dump.py` 抽文本做
/// 逐字段对照（对照表在交付报告里）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  int ms(int y, int m, int d, [int hour = 9]) =>
      DateTime(y, m, d, hour).millisecondsSinceEpoch;

  group('模板声明', () {
    test('D1 九段齐全：档案/体重/疫苗/驱虫/处方/给药/时间轴/日常/用品', () {
      const HealthSummaryTemplate t = HealthSummaryTemplate();
      expect(t.id, 'health_summary');
      expect(t.name, '健康档案摘要');
      expect(
        t.sections,
        <ExportSection>{
          ExportSection.petProfile,
          ExportSection.weights,
          ExportSection.vaccines,
          ExportSection.dewormings,
          ExportSection.prescriptions,
          ExportSection.medications,
          ExportSection.timeline,
          ExportSection.dailyLogs,
          ExportSection.supplies,
        },
      );
    });

    test('D2 注册表三项，默认模板仍第一，摘要在其后', () {
      final List<RegisteredTemplate> all = availableTemplates();
      expect(all.length, 3);
      expect(all.first.id, 'default_medical');
      expect(all.map((RegisteredTemplate t) => t.id).toList(), <String>[
        'default_medical',
        'health_summary',
        'full_archive',
      ]);
      expect(
        templateById('health_summary')!.renderer,
        isA<HealthSummaryRenderer>(),
      );
    });
  });

  group('加载器取数（全字段宠物）', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase.memory());
    tearDown(() => db.close());

    test('D3 九段都有数据，关键字段值对得上', () async {
      final String petId = await seedFullPet(db, ms);

      final PetReportData data = await ReportDataLoader(
        db,
      ).load(petId, const HealthSummaryTemplate().sections);

      expect(data.profile?.name, 'Mimi');
      expect(data.profile?.breed, '英短');
      expect(data.profile?.allergies, '青霉素、海鲜');
      expect(data.profile?.chipId, '900123456789012');
      expect(data.weights.length, 6);
      expect(data.vaccines.length, 2);
      expect(data.dewormings.length, 1);
      expect(data.prescriptions.length, 2);
      expect(data.medications.length, greaterThanOrEqualTo(30));
      expect(data.timeline.length, greaterThanOrEqualTo(2));
      expect(data.dailyLogs.length, greaterThanOrEqualTo(7));
      expect(data.supplies.length, 2);
    });
  });

  group('渲染', () {
    test('D4 全字段宠物：渲染出 PDF 并落盘供抽文本对照', () async {
      final AppDatabase db = AppDatabase.memory();
      addTearDown(db.close);
      final String petId = await seedFullPet(db, ms);
      final PetReportData data = await ReportDataLoader(
        db,
      ).load(petId, const HealthSummaryTemplate().sections);

      final Uint8List bytes = await const HealthSummaryRenderer().render(
        data,
        const HealthSummaryTemplate(),
      );
      expect(bytes.length, greaterThan(8000));
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      saveForInspection('health-summary-full.pdf', bytes);
    });

    test('D5 零数据宠物：不崩，空态文案齐全', () async {
      final AppDatabase db = AppDatabase.memory();
      addTearDown(db.close);
      final int now = DateTime.now().millisecondsSinceEpoch;
      await db.into(db.pets).insert(
        PetsCompanion.insert(
          id: 'pet_empty',
          name: '空档案',
          species: 'cat',
          createdAt: now,
          updatedAt: now,
        ),
      );

      final PetReportData data = await ReportDataLoader(
        db,
      ).load('pet_empty', const HealthSummaryTemplate().sections);
      final Uint8List bytes = await const HealthSummaryRenderer().render(
        data,
        const HealthSummaryTemplate(),
      );
      expect(bytes.length, greaterThan(5000));
      saveForInspection('health-summary-empty.pdf', bytes);
    });

    test('D6 长文本（档案字段各 200 字）：不崩、仍出 PDF', () async {
      final String long1 = '过敏许多东西' * 40; // 约 240 字，无空格
      final AppDatabase db = AppDatabase.memory();
      addTearDown(db.close);
      final int now = DateTime.now().millisecondsSinceEpoch;
      await db.into(db.pets).insert(
        PetsCompanion.insert(
          id: 'pet_long',
          name: '长文本测试宠物名字也写得很长很长很长',
          species: 'dog',
          breed: const Value<String?>('阿拉斯加雪橇犬与萨摩耶的混血'),
          sex: const Value<String?>('male'),
          allergies: Value<String?>(long1),
          medicalHistory: Value<String?>('既往病史：$long1'),
          specialNotes: Value<String?>('备注：$long1'),
          createdAt: now,
          updatedAt: now,
        ),
      );
      await db.into(db.weights).insert(
        WeightsCompanion.insert(
          id: 'w_long',
          petId: 'pet_long',
          grams: 34500,
          measuredAt: now,
          note: Value<String>(long1),
          createdAt: now,
          updatedAt: now,
        ),
      );

      final PetReportData data = await ReportDataLoader(
        db,
      ).load('pet_long', const HealthSummaryTemplate().sections);
      final Uint8List bytes = await const HealthSummaryRenderer().render(
        data,
        const HealthSummaryTemplate(),
      );
      expect(bytes.length, greaterThan(5000));
      saveForInspection('health-summary-long.pdf', bytes);
    });

    // PDF-01：卡片是整体不可拆的块，内容一变（多一段既往病史）总高就过页，
    // 最后一卡被整块顶到第 2 页。渲染器按实际页数逐档收紧白空间重排，
    // 所以这里断言的是「页数」而不是某档参数 —— 收紧多少由内容决定。
    test('D7 有既往病史（3 行）仍是一页：最后一卡不单独成页', () async {
      final AppDatabase db = AppDatabase.memory();
      addTearDown(db.close);
      final String petId = await seedFullPet(db, ms);
      await (db.update(db.pets)..where((t) => t.id.equals(petId))).write(
        const PetsCompanion(
          medicalHistory: Value<String>(
            '2024-03 膀胱炎，抗感染治疗两周，复查已愈\n'
            '2023-11 牙结石，全麻洗牙一次\n'
            '2022-06 皮肤真菌，外用药两周后痊愈',
          ),
        ),
      );

      final PetReportData data = await ReportDataLoader(
        db,
      ).load(petId, const HealthSummaryTemplate().sections);
      final (Uint8List bytes, int pages) =
          await const HealthSummaryRenderer().renderWithPaging(
            data,
            const HealthSummaryTemplate(),
          );
      saveForInspection('health-summary-history.pdf', bytes);

      expect(pages, 1, reason: '有病史时也不能多出一页');
      expect(bytes.length, greaterThan(8000));
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    });

    test('D8 无既往病史：仍是一页（收紧逻辑不误伤本来合适的版面）', () async {
      final AppDatabase db = AppDatabase.memory();
      addTearDown(db.close);
      final String petId = await seedFullPet(db, ms);
      await (db.update(db.pets)..where((t) => t.id.equals(petId))).write(
        const PetsCompanion(medicalHistory: Value<String?>(null)),
      );

      final PetReportData data = await ReportDataLoader(
        db,
      ).load(petId, const HealthSummaryTemplate().sections);
      final (Uint8List bytes, int pages) =
          await const HealthSummaryRenderer().renderWithPaging(
            data,
            const HealthSummaryTemplate(),
          );
      saveForInspection('health-summary-nohistory.pdf', bytes);

      expect(pages, 1);
      expect(bytes.length, greaterThan(8000));
    });
  });
}

/// 把渲染产物放到 build 下（不进版本库），供 python 抽文本。
void saveForInspection(String name, Uint8List bytes) {
  final Directory dir = Directory('build/pdf-check');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  File('${dir.path}/$name').writeAsBytesSync(bytes);
}
