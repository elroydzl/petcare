/// 默认病历模板。
///
/// v1 唯一内置模板。后续用户自放模板：
/// 实现 [ExportTemplate] + 一个 TemplateRenderer + 注册表加一行。
library;

import 'export_template.dart';

/// 默认病历模板：档案摘要 + 倒序事件表 + 用药 + 疫苗驱虫 + 体重数据表。
class DefaultMedicalTemplate extends ExportTemplate {
  const DefaultMedicalTemplate();

  static const String templateId = 'default_medical';

  @override
  String get id => templateId;

  @override
  String get name => '默认病历整理';

  @override
  String get description => '档案摘要 + 健康事件 + 用药疫苗驱虫 + 体重数据';

  @override
  Set<ExportSection> get sections => const <ExportSection>{
    ExportSection.petProfile,
    ExportSection.weights,
    ExportSection.timeline,
    ExportSection.medications,
    ExportSection.vaccines,
    ExportSection.dewormings,
    ExportSection.prescriptions,
  };
}
