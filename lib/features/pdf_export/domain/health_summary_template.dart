/// 健康档案摘要模板（版式规格来自 Novi 的 demo v2，2026-11-23）。
///
/// 数据段声明是全集：摘要要在同一页里横跨档案、疫苗驱虫、用药、体重、日常、
/// 就诊与应急信息，少一段就会退化成「空着的一栏」。
///
/// 化验栏按业主决定不做（无结构化数据源）：`health_events` 里只有自由文本，
/// 硬塞进来等于把一句备注排版成「检验结果」，会误导阅读者。
library;

import 'export_template.dart';

class HealthSummaryTemplate extends ExportTemplate {
  const HealthSummaryTemplate();

  @override
  String get id => 'health_summary';

  @override
  String get name => '健康档案摘要';

  @override
  String get description => '一页看清当前状况：用药完成率、体重趋势、近况与下次复查';

  @override
  Set<ExportSection> get sections => <ExportSection>{
    ExportSection.petProfile,
    ExportSection.weights,
    ExportSection.vaccines,
    ExportSection.dewormings,
    ExportSection.prescriptions,
    ExportSection.medications,
    ExportSection.timeline,
    ExportSection.dailyLogs,
    ExportSection.supplies,
  };
}
