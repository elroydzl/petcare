/// 导出模板抽象与数据段声明。
///
/// 设计目标（用户原话）：「PDF导出流出数据接口以供后期我自己往里面放
/// 各种PDF模板给用户选择后将对应软件内所选择的宠物记录数据带入PDF中」。
///
/// 每个模板只声明自己**需要哪些数据段**（[ExportTemplate.sections]），
/// 数据层按声明供数（见 report_data_loader.dart），渲染层拿到的是
/// 已经填好的 [PetReportData] —— 模板之间互不知道对方的存在。
library;

/// 一份数据段。模板按需声明，loader 按声明取数——
/// 没被声明的段不会被查询，加载开销与模板需求成正比。
enum ExportSection {
  /// 宠物档案（名字/物种/生日/绝育/过敏史等）。
  petProfile('宠物档案'),

  /// 体重序列（趋势数据表用）。
  weights('体重记录'),

  /// 健康时间轴（就诊/疾病/检查/手术等事件，四来源表已归一）。
  timeline('健康时间轴'),

  /// 用药与给药记录（处方 + 已给药）。
  medications('用药记录'),

  /// 疫苗接种记录。
  vaccines('疫苗记录'),

  /// 驱虫记录（内驱/外驱）。
  dewormings('驱虫记录'),

  /// 兽医处方（剂量依据的原始出处）。
  prescriptions('处方记录'),

  /// 用品库存（v1 默认模板不用，留给后续模板）。
  supplies('用品记录'),

  /// 日常记录（饮水/进食/排便/陪伴等逐条流水，B12 全量档案用）。
  dailyLogs('日常记录');

  const ExportSection(this.label);

  /// 中文展示名。
  final String label;
}

/// 导出模板抽象。新增模板 = 实现 [ExportTemplate] + 一个
/// TemplateRenderer + 在 export_template_registry.dart 注册表加一行。
abstract class ExportTemplate {
  const ExportTemplate();

  /// 稳定 id（如 'default_medical'），注册表按它取。
  String get id;

  /// 展示名（模板选择页显示）。
  String get name;

  /// 一句话说明。
  String get description;

  /// 该模板需要的数据段声明。
  Set<ExportSection> get sections;
}
