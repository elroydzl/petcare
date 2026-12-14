import 'dart:convert';

import '../../../data/db/app_database.dart';

/// 主页卡片的顺序与显隐偏好，以及「全部记录」页用的类型清单。
///
/// 为什么单独放一层：顺序与显隐是**用户偏好**，不建表、不进迁移、
/// 不参与 C5 合并（与 `record_templates` 同一原则），而「有哪些记录类型」
/// 必须与代码/数据库里真实存在的类型一一对应 —— 凭空发明类型会让
/// 「点了进不去」变成常驻缺陷。

/// 记录分类。全部记录页按这三段排。
enum RecordGroup {
  daily('日常'),
  health('健康'),
  care('护理');

  const RecordGroup(this.label);
  final String label;
}

/// 一条可记录的类型。
class RecordKind {
  const RecordKind({
    required this.key,
    required this.title,
    required this.group,
    required this.icon,
    this.metricKey,
    this.eventType,
    this.careTool,
  });

  /// 稳定标识：`daily:<metric>` 或 `event:<type>` 或 `care:<tool>`。
  final String key;
  final String title;
  final RecordGroup group;

  /// 图标一律取自冻结资产（`PetIconAssets`），不重画、不用 Material 图标顶替。
  final String icon;

  /// 日常类：写入 `daily_logs.metric`。
  final String? metricKey;

  /// 健康类：写入 `health_events.type`。
  final String? eventType;

  /// 护理类：写入 `daily_logs.value_enum`（`metric = 'care'`）。
  ///
  /// 以前护理项是借 `companion` / `teeth` / `water` 这些日常指标记的，
  /// 结果点是「梳毛」进去看见的是「补水」，点是「刷牙」直接落到兜底的
  /// 「补水」（teeth 不在快速记的可选项里）。护理有自己的一套工具名，
  /// 就不该再借别人的指标 —— 见 REPORT 2026-12-04 S2#1。
  final String? careTool;
}

/// 全部记录类型 —— 与代码实际能力对齐（2026-11-25 核对）：
///
/// * 日常：`metricTitles` 里 14 个指标，全部能写 `daily_logs`；
/// * 健康：`_AddEventSheet` 的六个 event type（visit/exam/surgery/illness/allergy/other）
///   ＋ 疫苗/驱虫（各自的表与表单）；
/// * 护理：写 `daily_logs`（`metric = 'care'`、`value_enum = careTool`），
///   用 `careTool` 区分工具，不再借 companion / teeth / water 这些日常指标。
///   借指标的那版真机上点「梳毛」进的是「快速记 · 补水」（REPORT S2#1）。
const List<RecordKind> kRecordKinds = <RecordKind>[
  // ── 日常 ──
  RecordKind(
    key: 'daily:weight',
    title: '体重',
    group: RecordGroup.daily,
    icon: 'assets/icons/health.weight.png',
    metricKey: 'weight',
  ),
  RecordKind(
    key: 'daily:medication',
    title: '用药',
    group: RecordGroup.daily,
    icon: 'assets/icons/health.medication.png',
    metricKey: 'medication',
  ),
  RecordKind(
    key: 'daily:food',
    title: '进食',
    group: RecordGroup.daily,
    icon: 'assets/icons/daily.feeding.png',
    metricKey: 'food',
  ),
  RecordKind(
    key: 'daily:water',
    title: '补水',
    group: RecordGroup.daily,
    icon: 'assets/icons/daily.hydration.png',
    metricKey: 'water',
  ),
  RecordKind(
    key: 'daily:stool',
    title: '排便',
    group: RecordGroup.daily,
    icon: 'assets/icons/daily.defecation.png',
    metricKey: 'stool',
  ),
  RecordKind(
    key: 'daily:urine',
    title: '排尿',
    group: RecordGroup.daily,
    icon: 'assets/icons/daily.urination.png',
    metricKey: 'urine',
  ),
  RecordKind(
    key: 'daily:companion',
    title: '陪伴',
    group: RecordGroup.daily,
    icon: 'assets/icons/daily.play.png',
    metricKey: 'companion',
  ),
  RecordKind(
    key: 'daily:walk',
    title: '遛弯',
    group: RecordGroup.daily,
    icon: 'assets/icons/daily.walk.png',
    metricKey: 'walk',
  ),
  RecordKind(
    key: 'daily:sleep',
    title: '睡眠',
    group: RecordGroup.daily,
    icon: 'assets/icons/daily.sleep.png',
    metricKey: 'sleep',
  ),
  RecordKind(
    key: 'daily:feather',
    title: '羽毛状态',
    group: RecordGroup.daily,
    icon: 'assets/icons/exotic.feather.png',
    metricKey: 'feather',
  ),
  RecordKind(
    key: 'daily:uvb',
    title: 'UVB 灯',
    group: RecordGroup.daily,
    icon: 'assets/icons/exotic.uvb.png',
    metricKey: 'uvb',
  ),
  RecordKind(
    key: 'daily:humidity',
    title: '温湿度',
    group: RecordGroup.daily,
    icon: 'assets/icons/exotic.humidity.png',
    metricKey: 'humidity',
  ),
  RecordKind(
    key: 'daily:hay',
    title: '干草',
    group: RecordGroup.daily,
    icon: 'assets/icons/exotic.hay.png',
    metricKey: 'hay',
  ),
  RecordKind(
    key: 'daily:shedding',
    title: '蜕皮',
    group: RecordGroup.daily,
    icon: 'assets/icons/exotic.shedding.png',
    metricKey: 'shedding',
  ),
  RecordKind(
    key: 'daily:teeth',
    title: '牙齿',
    group: RecordGroup.daily,
    icon: 'assets/icons/exotic.teeth.png',
    metricKey: 'teeth',
  ),

  // ── 健康（严格一图一项，对应 png_v11 健康医疗图标）──
  RecordKind(
    key: 'event:visit',
    title: '就诊',
    group: RecordGroup.health,
    icon: 'assets/icons/health.visit.png',
    eventType: 'visit',
  ),
  RecordKind(
    key: 'event:exam',
    title: '检查',
    group: RecordGroup.health,
    icon: 'assets/icons/health.checkup.png',
    eventType: 'exam',
  ),
  RecordKind(
    key: 'event:surgery',
    title: '手术',
    group: RecordGroup.health,
    icon: 'assets/icons/health.treatment.png',
    eventType: 'surgery',
  ),
  RecordKind(
    key: 'event:symptom',
    title: '症状',
    group: RecordGroup.health,
    icon: 'assets/icons/health.symptom.png',
    eventType: 'illness',
  ),
  RecordKind(
    key: 'event:vaccine',
    title: '疫苗',
    group: RecordGroup.health,
    icon: 'assets/icons/health.vaccine.png',
  ),
  RecordKind(
    key: 'event:deworming',
    title: '驱虫',
    group: RecordGroup.health,
    icon: 'assets/icons/health.deworming.png',
  ),

  // ── 护理 ──
  RecordKind(
    key: 'care:groom',
    title: '梳毛',
    group: RecordGroup.care,
    icon: 'assets/icons/care.grooming-brush.png',
    careTool: 'groom',
  ),
  RecordKind(
    key: 'care:grooming',
    title: '美容',
    group: RecordGroup.care,
    icon: 'assets/icons/care.grooming.png',
    careTool: 'grooming',
  ),
  RecordKind(
    key: 'care:bath',
    title: '洗澡',
    group: RecordGroup.care,
    icon: 'assets/icons/care.bath.png',
    careTool: 'bath',
  ),
  RecordKind(
    key: 'care:nails',
    title: '剪指甲',
    group: RecordGroup.care,
    icon: 'assets/icons/care.nails.png',
    careTool: 'nails',
  ),
  RecordKind(
    key: 'care:teeth',
    title: '刷牙',
    group: RecordGroup.care,
    icon: 'assets/icons/care.toothbrushing.png',
    careTool: 'brush_teeth',
  ),
  RecordKind(
    key: 'care:litter',
    title: '换猫砂',
    group: RecordGroup.care,
    icon: 'assets/icons/care.litter-clean.png',
    careTool: 'litter',
  ),
  RecordKind(
    key: 'care:bowl',
    title: '洗碗',
    group: RecordGroup.care,
    icon: 'assets/icons/care.bowl-wash.png',
    careTool: 'bowl',
  ),
  RecordKind(
    key: 'care:water',
    title: '换水',
    group: RecordGroup.care,
    icon: 'assets/icons/care.water-change.png',
    careTool: 'change_water',
  ),
];

/// 按宠物物种过滤抽屉中展示的记录类型：
/// 猫狗不展示异宠专属项（羽毛/UVB/温湿度/干草/蜕皮/牙齿），
/// 狗不展示换猫砂，猫不展示遛弯；异宠只展示与该物种匹配的专属项。
List<RecordKind> recordKindsForSpecies(String species) {
  final String s = species.toLowerCase();
  const Set<String> exoticMetrics = <String>{
    'feather',
    'uvb',
    'humidity',
    'hay',
    'shedding',
    'teeth',
  };
  final Set<String> allowedExotic = switch (s) {
    'bird' => <String>{'feather', 'uvb'},
    'rabbit' || 'hamster' || 'guinea_pig' || 'chinchilla' => <String>{
      'hay',
      'teeth',
    },
    'reptile' || 'turtle' || 'lizard' => <String>{'uvb', 'humidity', 'shedding'},
    _ => <String>{},
  };
  return <RecordKind>[
    for (final RecordKind k in kRecordKinds)
      if (k.metricKey != null && exoticMetrics.contains(k.metricKey))
        if (allowedExotic.contains(k.metricKey)) k else ...const <RecordKind>[]
      else if (k.key == 'care:litter' && s != 'cat')
        ...const <RecordKind>[]
      else
        k,
  ];
}

/// 主页卡片的顺序与显隐。
class HomeCardPrefs {
  const HomeCardPrefs({
    this.order = const <String>[],
    this.hidden = const <String>{},
  });

  /// 用户排过的 metric key 顺序；没排过的 key 排在后面并保持原始顺序。
  final List<String> order;
  final Set<String> hidden;

  HomeCardPrefs copyWith({List<String>? order, Set<String>? hidden}) =>
      HomeCardPrefs(order: order ?? this.order, hidden: hidden ?? this.hidden);

  bool isHidden(String key) => hidden.contains(key);

  /// 按偏好重排并过滤卡片。未知 key 不会让卡片消失。
  List<T> apply<T>(List<T> cards, String Function(T) keyOf) {
    final Map<String, T> byKey = <String, T>{
      for (final T c in cards) keyOf(c): c,
    };
    final List<T> out = <T>[];
    for (final String k in order) {
      final T? c = byKey.remove(k);
      if (c != null && !isHidden(k)) out.add(c);
    }
    for (final T c in cards) {
      final String k = keyOf(c);
      if (byKey.containsKey(k) && !isHidden(k)) out.add(byKey[k] as T);
    }
    return out;
  }

  HomeCardPrefs toggleHidden(String key) {
    final Set<String> next = <String>{...hidden};
    if (!next.remove(key)) next.add(key);
    return copyWith(hidden: next);
  }

  /// 上移一格；到顶不动。
  HomeCardPrefs moveUp(String key, List<String> visibleKeys) {
    final List<String> list = <String>[...visibleKeys];
    final int i = list.indexOf(key);
    if (i <= 0) return this;
    list.removeAt(i);
    list.insert(i - 1, key);
    return copyWith(order: list);
  }

  HomeCardPrefs moveDown(String key, List<String> visibleKeys) {
    final List<String> list = <String>[...visibleKeys];
    final int i = list.indexOf(key);
    if (i < 0 || i >= list.length - 1) return this;
    list.removeAt(i);
    list.insert(i + 1, key);
    return copyWith(order: list);
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'order': order,
    'hidden': hidden.toList()..sort(),
  };

  static HomeCardPrefs fromJson(Object? raw) {
    if (raw is! Map) return const HomeCardPrefs();
    final List<String> order = <String>[
      for (final Object? o in (raw['order'] as List<Object?>? ?? const <Object?>[]))
        if (o is String && o.isNotEmpty) o,
    ];
    final Set<String> hidden = <String>{
      for (final Object? o in (raw['hidden'] as List<Object?>? ?? const <Object?>[]))
        if (o is String && o.isNotEmpty) o,
    };
    return HomeCardPrefs(order: order, hidden: hidden);
  }

  static HomeCardPrefs parse(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const HomeCardPrefs();
    try {
      return fromJson(jsonDecode(raw));
    } catch (_) {
      // 坏 JSON 当没设置过：宁可回到默认顺序，也不要让首页空掉。
      return const HomeCardPrefs();
    }
  }
}

/// 偏好的持久化。键只有两条，走 UiPrefs，不建表。
class HomeCardPrefStore {
  HomeCardPrefStore(this.db);

  final AppDatabase db;

  static const String key = 'home.cards';

  Future<HomeCardPrefs> load() async {
    final UiPref? row = await (db.select(
      db.uiPrefs,
    )..where(($UiPrefsTable t) => t.key.equals(key))).getSingleOrNull();
    return HomeCardPrefs.parse(row?.value);
  }

  Future<void> save(HomeCardPrefs prefs) async {
    await db
        .into(db.uiPrefs)
        .insertOnConflictUpdate(
          UiPrefsCompanion.insert(key: key, value: jsonEncode(prefs.toJson())),
        );
  }
}
