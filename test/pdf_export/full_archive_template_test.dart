import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/pdf_export/data/export_template_registry.dart';
import 'package:petcare/features/pdf_export/data/report_data_loader.dart';
import 'package:petcare/features/pdf_export/data/template_renderer.dart';
import 'package:petcare/features/pdf_export/domain/export_template.dart';
import 'package:petcare/features/pdf_export/domain/full_archive_template.dart';
import 'package:petcare/features/pdf_export/domain/pet_report_data.dart';

/// B12 全量档案模板。
///
/// 这张模板的价值在于「六类数据都在一份里」，所以测试重点不是版式好看，
/// 而是：声明全不全、加载器真的按声明取到了、日常记录的单位拼对了、
/// 空数据不炸。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('模板声明', () {
    test('B12-1 六类数据全部声明，且不改动默认模板', () {
      const FullArchiveTemplate t = FullArchiveTemplate();
      expect(t.id, 'full_archive');
      expect(t.name, isNotEmpty);
      expect(
        t.sections,
        containsAll(<ExportSection>[
          ExportSection.petProfile,
          ExportSection.dailyLogs,
          ExportSection.weights,
          ExportSection.medications,
          ExportSection.timeline,
          ExportSection.vaccines,
          ExportSection.dewormings,
          ExportSection.supplies,
        ]),
      );
      // 默认模板不受 B12 影响：它不声明日常记录段。
      final RegisteredTemplate? def = templateById('default_medical');
      expect(def, isNotNull);
      expect(def!.template.sections, isNot(contains(ExportSection.dailyLogs)));
    });

    test('B12-2 注册表三项（默认在前、摘要在中、全量在后）', () {
      final List<RegisteredTemplate> all = availableTemplates();
      // 2026-11-23 新增「健康档案摘要」，项数由 2 变 3；顺序即导出页展示顺序。
      expect(all.length, 3);
      expect(all.first.id, 'default_medical');
      expect(
        all.map((RegisteredTemplate t) => t.id).toList(),
        <String>['default_medical', 'health_summary', 'full_archive'],
      );
      expect(templateById('full_archive')!.renderer, isA<FullArchiveRenderer>());
    });
  });

  group('加载器', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase.memory());
    tearDown(() => db.close());

    int ms(int y, int m, int d) => DateTime(y, m, d).millisecondsSinceEpoch;

    Future<String> seed(String species) async {
      const String id = 'pet_b12';
      final int now = DateTime.now().millisecondsSinceEpoch;
      await db.into(db.pets).insert(
            PetsCompanion.insert(
              id: id,
              name: '年糕',
              species: species,
              createdAt: now,
              updatedAt: now,
            ),
          );
      return id;
    }

    Future<void> log(
      String petId,
      String metric,
      int occurredAt, {
      double? num,
      String? enumValue,
      String? note,
    }) async {
      await db.into(db.dailyLogs).insert(
            DailyLogsCompanion.insert(
              id: 'log_${metric}_$occurredAt${enumValue ?? ''}',
              petId: petId,
              metric: metric,
              occurredAt: occurredAt,
              valueNum: Value<double?>(num),
              valueEnum: Value<String?>(enumValue),
              note: Value<String?>(note),
              createdAt: occurredAt,
              updatedAt: occurredAt,
            ),
          );
    }

    test('B12-3 只声明日常记录时，别段为空、日常记录有值', () async {
      final String petId = await seed('cat');
      await log(petId, 'water', ms(2026, 3, 2), num: 120);
      await log(petId, 'food', ms(2026, 3, 2), num: 35);

      final PetReportData data = await ReportDataLoader(
        db,
      ).load(petId, <ExportSection>{ExportSection.dailyLogs});

      expect(data.dailyLogs.length, 2);
      expect(data.weights, isEmpty);
      expect(data.timeline, isEmpty);
      expect(data.profile, isNull); // 没声明 petProfile 就不查
    });

    test('B12-4 单位与指标名：补水 mL / 进食 g / 排便枚举 / 其它裸数值', () async {
      final String petId = await seed('cat');
      await log(petId, 'water', ms(2026, 3, 2), num: 120);
      await log(petId, 'food', ms(2026, 3, 1), num: 35.5);
      await log(petId, 'stool', ms(2026, 2, 28), enumValue: 'soft');
      await log(petId, 'companion', ms(2026, 2, 27), num: 30);
      await log(petId, 'vomit', ms(2026, 2, 26));

      final PetReportData data = await ReportDataLoader(
        db,
      ).load(petId, <ExportSection>{ExportSection.dailyLogs});

      String? byMetric(String label) => data.dailyLogs
          .firstWhere((ReportDailyLog r) => r.metricLabel == label)
          .valueText;

      expect(byMetric('补水'), '120 mL');
      expect(byMetric('进食'), '35.50 g');
      expect(byMetric('排便'), '偏软');
      expect(byMetric('陪伴'), '30');
      expect(byMetric('呕吐'), isNull); // 只记了次数、没填值 → 渲染层显示「—」
    });

    test('B12-5 时间范围过滤生效', () async {
      final String petId = await seed('cat');
      await log(petId, 'water', ms(2026, 3, 1), num: 100);
      await log(petId, 'water', ms(2026, 1, 1), num: 100);

      final PetReportData data = await ReportDataLoader(db).load(
        petId,
        <ExportSection>{ExportSection.dailyLogs},
        rangeStart: DateTime(2026, 2, 1),
      );
      expect(data.dailyLogs.length, 1);
    });
  });

  group('渲染', () {
    test('B12-6 六段齐全时能产出合法 PDF', () async {
      final PetReportData data = PetReportData(
        profile: const ReportPetProfile(
          name: '年糕',
          speciesName: '猫',
          breed: '英短',
          sexLabel: '母',
          neutered: true,
        ),
        dailyLogs: <ReportDailyLog>[
          ReportDailyLog(
            metricLabel: '补水',
            occurredAt: DateTime(2026, 3, 2),
            valueText: '120 mL',
            note: '加了点温水',
          ),
        ],
        weights: <ReportWeightPoint>[
          ReportWeightPoint(measuredAt: DateTime(2026, 3, 1), grams: 4300),
        ],
        timeline: <ReportTimelineEvent>[
          ReportTimelineEvent(
            kindLabel: '就诊',
            title: '常规体检',
            occurredAt: DateTime(2026, 2, 20),
            hospital: '安心宠物医院',
          ),
        ],
        medications: <ReportMedicationDose>[
          ReportMedicationDose(
            medicationName: '阿莫西林',
            givenAt: DateTime(2026, 2, 21),
            actualMg: 62.5,
          ),
        ],
        vaccines: <ReportVaccine>[
          ReportVaccine(name: '猫三联', vaccinatedAt: DateTime(2025, 11, 2)),
        ],
        dewormings: <ReportDeworming>[
          ReportDeworming(
            kindLabel: '内驱',
            drugName: '海乐妙',
            usedAt: DateTime(2026, 1, 5),
          ),
        ],
        supplies: <ReportSupply>[
          ReportSupply(
            name: '豆腐砂',
            category: 'cat_litter',
            remainingUnits: 1.5,
            unitName: '袋',
          ),
        ],
      );

      final Uint8List bytes = await const FullArchiveRenderer().render(
        data,
        const FullArchiveTemplate(),
      );

      expect(String.fromCharCodes(bytes.sublist(0, 4)), '%PDF');
      expect(bytes.lengthInBytes, greaterThan(5000));
    });

    test('B12-7 空数据也能渲染（各段给空提示，不炸）', () async {
      final Uint8List bytes = await const FullArchiveRenderer().render(
        PetReportData(profile: const ReportPetProfile(name: '空空', speciesName: '猫')),
        const FullArchiveTemplate(),
      );
      expect(String.fromCharCodes(bytes.sublist(0, 4)), '%PDF');
    });
  });
}
