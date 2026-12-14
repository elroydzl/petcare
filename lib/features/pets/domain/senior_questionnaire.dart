/// 老年问卷的条目定义与趋势计算（FUT-001 口径③④）。
///
/// 纯 Dart：不读库、不依赖 Flutter。条目顺序就是界面上从上到下的顺序，
/// 也就是「主人最容易看出来」的顺序 —— 我们把最能早期发现问题的放前面。
///
/// 设计底线（业主 2026-11-23 签收）：
/// * 只记趋势、只提示就医，**不出诊断分数、不给严重度分级**；
/// * 猫狗用各自的条目集，不混用（猫的跳高与狗的散步不是一回事）；
/// * 条目 key 落库后就不再改 —— 改 key 等于让历史趋势断掉。
library;

/// 问卷种类。
enum CheckInKind {
  /// 关节 / 活动能力（每月一次）。猫按 FMPI 思路，狗按 LOAD 思路。
  joint,

  /// 认知（每 6 个月一次）。狗按 DISHAA 类别，猫按 VISHDAAL 类别。
  cognitive;

  /// 落库值。改这个值等于改数据格式。
  String get storage => name;

  static CheckInKind? fromStorage(String? v) {
    for (final CheckInKind k in CheckInKind.values) {
      if (k.storage == v) return k;
    }
    return null;
  }

  String get label => this == CheckInKind.joint ? '关节与活动' : '认知与行为';
}

/// 程度选项。**顺序即严重度**：0 正常 → 3 做不到。
///
/// 不给「1-10 分」那种量表：主人记不清上周是 6 分还是 7 分，四档能记住。
enum CheckInLevel {
  normal(0, '正常'),
  mild(1, '轻微困难'),
  marked(2, '明显困难'),
  unable(3, '做不到');

  const CheckInLevel(this.score, this.label);

  final int score;
  final String label;

  static CheckInLevel? fromScore(int? v) {
    for (final CheckInLevel l in CheckInLevel.values) {
      if (l.score == v) return l;
    }
    return null;
  }
}

/// 一个条目。`key` 落库，`label` 显示，`hint` 是给主人看的判断依据。
class CheckInItem {
  const CheckInItem({required this.key, required this.label, this.hint});

  final String key;
  final String label;
  final String? hint;
}

// ---------------------------------------------------------------------------
// 关节 / 活动能力
// ---------------------------------------------------------------------------

/// 猫：按 FMPI（Feline Musculoskeletal Pain Index）的观察维度取 6 项。
///
/// FMPI 原表是主人问卷式的条目集，这里只取「能从行为上直接看出来」的六类，
/// 不搬它的打分权重 —— 我们不做指数，只做趋势。
const List<CheckInItem> kJointItemsCat = <CheckInItem>[
  CheckInItem(
    key: 'jump_up',
    label: '跳上高处',
    hint: '还能不能跳上以前的柜子、窗台',
  ),
  CheckInItem(
    key: 'jump_down',
    label: '跳下',
    hint: '跳下时是否犹豫、落地是否僵硬',
  ),
  CheckInItem(
    key: 'stairs',
    label: '上下楼 / 台阶',
    hint: '上楼是否变慢、是否只上一半',
  ),
  CheckInItem(
    key: 'litter_box',
    label: '进出猫砂盆',
    hint: '跨进跨出是否困难、是否改在盆外排泄',
  ),
  CheckInItem(
    key: 'grooming',
    label: '梳理毛发',
    hint: '腰背部是否梳理不到位、毛结增多',
  ),
  CheckInItem(
    key: 'play',
    label: '玩耍意愿',
    hint: '对逗猫棒、玩具的兴趣是否下降',
  ),
];

/// 狗：按 LOAD（Liverpool Osteoarthritis in Dogs）的观察维度取 5 项。
const List<CheckInItem> kJointItemsDog = <CheckInItem>[
  CheckInItem(
    key: 'walk_willing',
    label: '散步意愿',
    hint: '出门是否还要主动、走一段是否想回头',
  ),
  CheckInItem(
    key: 'stairs',
    label: '上下楼 / 台阶',
    hint: '上楼是否变慢、下楼是否不敢',
  ),
  CheckInItem(
    key: 'rising',
    label: '起身',
    hint: '从趴卧到站起是否费劲、是否先坐着缓一下',
  ),
  CheckInItem(
    key: 'lameness',
    label: '跛行',
    hint: '走路是否有点瘸、跑起来是否三条腿',
  ),
  CheckInItem(
    key: 'activity',
    label: '整体活动量',
    hint: '一天里走动、嗅闻的时间是否明显变少',
  ),
];

// ---------------------------------------------------------------------------
// 认知
// ---------------------------------------------------------------------------

/// 狗：DISHAA 的六个类别（定向、社交、睡眠、家内排泄、活动、焦虑）。
const List<CheckInItem> kCognitiveItemsDog = <CheckInItem>[
  CheckInItem(
    key: 'disorientation',
    label: '定向',
    hint: '是否对着墙站、找不到门、在熟悉的屋里迷路',
  ),
  CheckInItem(
    key: 'social',
    label: '社交互动',
    hint: '是否不再迎接家人、对抚摸反应变淡',
  ),
  CheckInItem(
    key: 'sleep',
    label: '睡眠与觉醒',
    hint: '夜里是否来回走、白天睡得多',
  ),
  CheckInItem(
    key: 'house_soiling',
    label: '家内排泄',
    hint: '是否在屋里排泄、是否忘了要出门',
  ),
  CheckInItem(
    key: 'activity',
    label: '活动',
    hint: '是否漫无目的地走、对玩具失去兴趣',
  ),
  CheckInItem(
    key: 'anxiety',
    label: '焦虑',
    hint: '是否黏人、易惊、分离时叫闹',
  ),
];

/// 猫：VISHDAAL 的七个类别（叫声、互动、睡眠、排泄、定向、活动、焦虑）。
const List<CheckInItem> kCognitiveItemsCat = <CheckInItem>[
  CheckInItem(
    key: 'vocalization',
    label: '叫声',
    hint: '是否夜里叫、叫声变大或变频繁',
  ),
  CheckInItem(
    key: 'social',
    label: '互动',
    hint: '是否不再蹭人、躲起来的时间变长',
  ),
  CheckInItem(
    key: 'sleep',
    label: '睡眠',
    hint: '昼夜颠倒、夜里走动',
  ),
  CheckInItem(
    key: 'elimination',
    label: '排泄',
    hint: '是否在盆外排泄、是否忘了猫砂盆在哪',
  ),
  CheckInItem(
    key: 'disorientation',
    label: '定向',
    hint: '是否对着墙叫、找不到食盆',
  ),
  CheckInItem(
    key: 'activity',
    label: '活动',
    hint: '是否无目的地来回走、不再玩耍',
  ),
  CheckInItem(
    key: 'anxiety',
    label: '焦虑',
    hint: '是否过度舔毛、易惊',
  ),
];

/// 取某个物种的条目集。非犬猫返回空表（建档范围只有猫狗）。
List<CheckInItem> checkInItems({
  required CheckInKind kind,
  required String species,
}) {
  if (species == 'cat') {
    return kind == CheckInKind.joint ? kJointItemsCat : kCognitiveItemsCat;
  }
  if (species == 'dog') {
    return kind == CheckInKind.joint ? kJointItemsDog : kCognitiveItemsDog;
  }
  return const <CheckInItem>[];
}

// ---------------------------------------------------------------------------
// 趋势
// ---------------------------------------------------------------------------

/// 一期答案（一次填写 = 一期）。`levels` 的 key 是条目 key。
class CheckInSession {
  const CheckInSession({
    required this.kind,
    required this.takenAtMs,
    required this.levels,
  });

  final CheckInKind kind;
  final int takenAtMs;
  final Map<String, int> levels;

  /// 这期多少项「不正常」（level > 0）—— 只用于列表上的一句话，不是分数。
  int get abnormalCount =>
      levels.values.where((int v) => v >= CheckInLevel.mild.score).length;

  int get itemCount => levels.length;
}

/// 趋势结论。**不做诊断**，只回答「比上次好 / 差 / 一样」。
class CheckInTrend {
  const CheckInTrend({
    required this.current,
    required this.previous,
    required this.worsenedKeys,
    required this.improvedKeys,
  });

  /// 空趋势：只有一期或没有数据。
  const CheckInTrend.empty()
      : current = null,
        previous = null,
        worsenedKeys = const <String>[],
        improvedKeys = const <String>[];

  final CheckInSession? current;
  final CheckInSession? previous;
  final List<String> worsenedKeys;
  final List<String> improvedKeys;

  bool get hasComparison => current != null && previous != null;

  /// 有恶化条目时给一句提示；否则 null（不渲染空行）。
  String? get advice {
    if (!hasComparison) return null;
    if (worsenedKeys.isEmpty) return null;
    if (worsenedKeys.length >= 2) {
      return '有 ${worsenedKeys.length} 项比上次更差，建议带去给兽医看一次。';
    }
    return '有 1 项比上次更差，下次复查时提一句。';
  }
}

/// 从按期次排好序（升序）的会话里算最近两期的差异。
///
/// 只回答趋势，不出总分、不给严重度分级 —— 业主口径明确「不要诊断打分」。
CheckInTrend computeCheckInTrend(List<CheckInSession> sessions) {
  if (sessions.isEmpty) return const CheckInTrend.empty();
  final List<CheckInSession> sorted = <CheckInSession>[...sessions]
    ..sort((CheckInSession a, CheckInSession b) =>
        a.takenAtMs.compareTo(b.takenAtMs));
  final CheckInSession current = sorted.last;
  final CheckInSession? previous =
      sorted.length >= 2 ? sorted[sorted.length - 2] : null;
  if (previous == null) {
    return CheckInTrend(
      current: current,
      previous: null,
      worsenedKeys: const <String>[],
      improvedKeys: const <String>[],
    );
  }
  final List<String> worse = <String>[];
  final List<String> better = <String>[];
  for (final MapEntry<String, int> e in current.levels.entries) {
    final int? before = previous.levels[e.key];
    if (before == null) continue; // 条目换了（版本升级）就不比，避免误报
    if (e.value > before) worse.add(e.key);
    if (e.value < before) better.add(e.key);
  }
  worse.sort();
  better.sort();
  return CheckInTrend(
    current: current,
    previous: previous,
    worsenedKeys: worse,
    improvedKeys: better,
  );
}

/// 条目 key → 显示名；找不到就回显 key（宁可露出英文也不吞掉一行）。
String checkInItemLabel({
  required CheckInKind kind,
  required String species,
  required String key,
}) {
  for (final CheckInItem item in checkInItems(kind: kind, species: species)) {
    if (item.key == key) return item.label;
  }
  return key;
}
