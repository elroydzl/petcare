/// 全量档案模板（B12）。
///
/// 与默认病历模板的区别不是版式，而是**覆盖面**：默认模板服务「带去医院
/// 看病」这一个场景，只取病历性质的段；这一个服务「把这只宠物的记录整体
/// 打包留档/交接」，六类数据都要有——
///
/// 1. 日常记录（饮水/进食/排便/陪伴…，最高频、最能说明日常状态）
/// 2. 体重
/// 3. 用药（处方 + 已给药）
/// 4. 健康事件
/// 5. 疫苗与驱虫
/// 6. 用品库存
///
/// 数据段声明是硬约束：模板不声明，loader 就不会去查那张表，
/// 所以这里必须把 [sections] 写全，不能靠渲染时再补。
library;

import 'export_template.dart';

class FullArchiveTemplate extends ExportTemplate {
  const FullArchiveTemplate();

  static const String templateId = 'full_archive';

  @override
  String get id => templateId;

  @override
  String get name => '全量档案汇总';

  @override
  String get description => '日常记录 + 体重 + 用药 + 健康事件 + 疫苗驱虫 + 用品，六类一次汇总';

  @override
  Set<ExportSection> get sections => const <ExportSection>{
    ExportSection.petProfile,
    ExportSection.dailyLogs,
    ExportSection.weights,
    ExportSection.timeline,
    ExportSection.medications,
    ExportSection.vaccines,
    ExportSection.dewormings,
    ExportSection.prescriptions,
    ExportSection.supplies,
  };
}
