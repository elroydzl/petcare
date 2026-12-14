import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/pdf_export/data/export_template_registry.dart';
import 'package:petcare/features/pdf_export/domain/default_medical_template.dart';
import 'package:petcare/features/pdf_export/domain/export_template.dart';

void main() {
  group('ExportSection', () {
    test('八个数据段都有中文 label', () {
      expect(ExportSection.values.length, 9);
      for (final ExportSection s in ExportSection.values) {
        expect(s.label, isNotEmpty, reason: '${s.name} 缺 label');
      }
      expect(ExportSection.petProfile.label, '宠物档案');
      expect(ExportSection.timeline.label, '健康时间轴');
      expect(ExportSection.supplies.label, '用品记录');
    });
  });

  group('DefaultMedicalTemplate', () {
    const DefaultMedicalTemplate t = DefaultMedicalTemplate();

    test('稳定 id 与展示字段', () {
      expect(t.id, 'default_medical');
      expect(t.name, isNotEmpty);
      expect(t.description, isNotEmpty);
    });

    test('声明了七个数据段（不含 supplies）', () {
      expect(t.sections, contains(ExportSection.petProfile));
      expect(t.sections, contains(ExportSection.weights));
      expect(t.sections, contains(ExportSection.timeline));
      expect(t.sections, contains(ExportSection.medications));
      expect(t.sections, contains(ExportSection.vaccines));
      expect(t.sections, contains(ExportSection.dewormings));
      expect(t.sections, contains(ExportSection.prescriptions));
      expect(t.sections, isNot(contains(ExportSection.supplies)));
    });
  });

  group('template registry', () {
    test('availableTemplates 至少有默认模板', () {
      final List<RegisteredTemplate> list = availableTemplates();
      expect(list, isNotEmpty);
      expect(
        list.map((RegisteredTemplate r) => r.id),
        contains('default_medical'),
      );
      // 注册项的 renderer 与 template 一一对应。
      for (final RegisteredTemplate r in list) {
        expect(r.renderer.template.id, r.template.id);
      }
    });

    test('templateById 按 id 取，未知 id 返回 null', () {
      expect(templateById('default_medical'), isNotNull);
      expect(templateById('no_such_template'), isNull);
    });
  });
}
