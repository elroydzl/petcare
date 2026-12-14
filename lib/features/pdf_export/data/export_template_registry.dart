/// 模板注册表。
///
/// 新增模板的三步（都只动这一个文件加一行 + 新建两个文件）：
/// 1. 新建一个 `XxxTemplate implements/extends ExportTemplate`（domain/），
///    用 [ExportSection] 声明需要的数据段；
/// 2. 新建一个 `XxxRenderer implements TemplateRenderer`（data/）；
/// 3. 在下面 [availableTemplates] 的列表里加一行
///    `(template, renderer)`。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/default_medical_template.dart';
import '../domain/full_archive_template.dart';
import '../domain/export_template.dart';
import '../domain/health_summary_template.dart';
import 'health_summary_renderer.dart';
import 'template_renderer.dart';

/// 一个模板 + 它的渲染器。渲染器与模板一一对应，注册时绑定。
class RegisteredTemplate {
  const RegisteredTemplate(this.template, this.renderer);

  final ExportTemplate template;
  final TemplateRenderer renderer;

  String get id => template.id;
}

/// 可选模板列表。用户在导出页看到的就是它。
/// 顺序即导出页的展示顺序，第一项是默认选中项。
List<RegisteredTemplate> availableTemplates() {
  return <RegisteredTemplate>[
    RegisteredTemplate(
      const DefaultMedicalTemplate(),
      const DefaultMedicalRenderer(),
    ),
    RegisteredTemplate(
      const HealthSummaryTemplate(),
      const HealthSummaryRenderer(),
    ),
    RegisteredTemplate(
      const FullArchiveTemplate(),
      const FullArchiveRenderer(),
    ),
  ];
}

/// 按 id 取注册项；不存在返回 null（导出页据此兜底到第一个模板）。
RegisteredTemplate? templateById(String id) {
  for (final RegisteredTemplate t in availableTemplates()) {
    if (t.id == id) return t;
  }
  return null;
}

/// provider 化，页面经 ref 读；测试里无法 override（纯函数），直接调用即可。
final Provider<List<RegisteredTemplate>> exportTemplatesProvider =
    Provider<List<RegisteredTemplate>>((Ref ref) => availableTemplates());
