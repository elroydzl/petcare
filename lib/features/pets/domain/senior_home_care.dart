/// 老年居家照护清单（FUT-001 口径⑤，业主 2026-11-23 签收）。
///
/// 从调研报告列的 14 条候选里落 10 条，取舍理由写在每条下面 —— 目的是
/// 「老年宠物的主人今天就能动手做」的十条，不是一份宠物医疗百科。
///
/// 与既有模块的关系：口腔与体重已经在日常指标里（teeth / weight），这里
/// 只做「提醒你去看」的措辞，不重复造记录项；疫苗驱虫在各自的模块里，
/// 不在这份清单里再列一遍（重复列会让人以为要在这里打卡）。
library;

/// 一条照护建议。
class HomeCareTip {
  const HomeCareTip({
    required this.key,
    required this.title,
    required this.detail,
    this.species,
  });

  final String key;
  final String title;
  final String detail;

  /// 只对某个物种适用时写明（`cat` / `dog`）；null = 通用。
  final String? species;
}

/// 最终落地的 10 条。顺序 = 界面上从上到下的顺序 = 从环境到观察再到禁忌。
const List<HomeCareTip> kSeniorHomeCareTips = <HomeCareTip>[
  HomeCareTip(
    key: 'non_slip',
    title: '地面防滑，必经处加坡道',
    detail: '瓷砖上铺防滑垫，沙发、床边放一个小坡道 —— 老年关节最怕打滑和跳上跳下。',
  ),
  HomeCareTip(
    key: 'easy_access',
    title: '进食与如厕降低门槛',
    detail: '抬高食盆、换低边猫砂盆（或给狗留出不用跨的入口），让它不用勉强跨跳。',
  ),
  HomeCareTip(
    key: 'water_everywhere',
    title: '多处放水',
    detail: '每个常待的房间都放一处水，减少它为了喝水走长路；水碗每天换。',
  ),
  HomeCareTip(
    key: 'night_light',
    title: '夜里留一盏小灯',
    detail: '感官退化后夜里容易迷路、撞到东西，走廊和猫砂盆附近留低亮度灯。',
  ),
  HomeCareTip(
    key: 'weight_muscle',
    title: '盯体重，也盯肌肉',
    detail: '两周称一次；腰背、后腿的肌肉是否变薄，比体重数字更早提示问题。',
  ),
  HomeCareTip(
    key: 'pain_activity',
    title: '观察疼痛与活动变化',
    detail: '起身慢、不愿跳、走路姿势变了，都先当作疼痛信号，而不是「老了就这样」。',
  ),
  HomeCareTip(
    key: 'dental',
    title: '口腔护理',
    detail: '每周看一次牙龈与牙结石；口臭、流涎、只吃软食都要查牙。',
  ),
  HomeCareTip(
    key: 'grooming_nails',
    title: '梳理与指甲',
    detail: '老年宠物自己清理变少，帮它梳毛、剪指甲，顺带摸一遍身上有没有新肿块。',
  ),
  HomeCareTip(
    key: 'litter_monitor',
    title: '排泄监测',
    detail: '尿量、尿团大小、排便次数与性状的变化，往往比精神变差更早出现。',
  ),
  HomeCareTip(
    key: 'no_human_painkiller',
    title: '绝不喂人的止痛药',
    detail: '布洛芬、对乙酰氨基酚对猫狗有致死风险；疼痛请找兽医开宠物专用药。',
  ),
];

/// 按物种过滤后的清单（`species` 为 null 的条目所有宠物都有）。
List<HomeCareTip> homeCareTipsFor(String species) => kSeniorHomeCareTips
    .where((HomeCareTip t) => t.species == null || t.species == species)
    .toList();

/// 被舍掉的 4 条候选与理由 —— 写在这里是为了下次有人问「调研里明明有 14 条」。
///
/// * 猫少食多餐、优质蛋白：属物种专属的喂养方案，已由喂养模块的「每日次数 /
///   热量」承载，放这里会与那里给出两个口径；
/// * 感官与认知支持（益智玩具、固定作息）：认知问卷 + 「夜里留灯」已覆盖
///   「发现变化」，具体干预属行为训练，不在提醒范围内；
/// * 全年驱虫：驱虫在疫苗/驱虫模块里按周期提醒，重复列会造出第二个打卡口；
/// * 抬高食盆：并入「进食与如厕降低门槛」，单独一条会让 10 条里出现两条只讲碗。
const List<String> kDroppedHomeCareCandidates = <String>[
  '猫少食多餐、优质蛋白（并入喂养模块）',
  '感官与认知支持（认知问卷 + 夜灯覆盖）',
  '全年驱虫（疫苗/驱虫模块已提醒）',
  '抬高食盆（并入「进食与如厕降低门槛」）',
];
