/// 计划 kind 常量 —— 与 `plans.kind` 落库值一一对应，改这里等于改数据。
///
/// 喂食计划（卡 f6392016）不再是独立的 `feeding_plans` 表，而是 `plans` 里
/// `kind = 'feed'` 的一行：和疫苗 / 驱虫 / 护理同一套表、同一个到点机制、
/// 同一条通知重排链路。
///
/// 这两个值原先挂在已经删掉的 `feed_plan_migration.dart` 上（历史搬迁那套
/// 代码随「老表在真实库里恒为空」的结论一并移除），但**落库值本身不变**：
/// UiPrefs 里既有的 `feed:<planId>` 连击键、历史 rows 的 kind 都还是 `feed`。
class PlanKind {
  /// 喂食计划。
  static const String feed = 'feed';

  /// 喂食计划落库后的默认标题。喂食对用户就一个名字，不像疫苗 / 驱虫要分品类。
  static const String feedTitle = '喂食';
}
