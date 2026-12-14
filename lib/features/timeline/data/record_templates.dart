import 'dart:convert';

import '../../../data/db/app_database.dart';

/// 一条「常用模板」：把上次填过的类型、标题、医院、医生、费用存下来，
/// 下次新增记录点一下就填好。
///
/// 为什么不入库表：这是**偏好**，不是业务数据。和记住的宠物、单位选择
/// 同一性质（UiPrefs），装进备份包跟着走，但绝不进数据迁移与合并逻辑。
/// 也正因为它在 UiPrefs 里，撤销模板不会产生 rev，不影响 C5 合并裁决。
class RecordTemplate {
  const RecordTemplate({
    required this.kind,
    required this.title,
    this.hospital,
    this.doctor,
    this.costCents,
  });

  /// 记录类型：visit / exam / surgery / illness / allergy / other。
  final String kind;
  final String title;
  final String? hospital;
  final String? doctor;
  final int? costCents;

  /// 界面上那一行 chip 的文字：标题为主，医院作副（标题为空时用医院）。
  String get label {
    final String main = title.trim();
    final String hosp = (hospital ?? '').trim();
    if (main.isEmpty) return hosp.isEmpty ? '未命名' : hosp;
    if (hosp.isEmpty) return main;
    return '$main · $hosp';
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'kind': kind,
    'title': title,
    if (hospital != null && hospital!.isNotEmpty) 'hospital': hospital,
    if (doctor != null && doctor!.isNotEmpty) 'doctor': doctor,
    if (costCents != null) 'costCents': costCents,
  };

  static RecordTemplate? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final Object? kind = raw['kind'];
    final Object? title = raw['title'];
    if (kind is! String || kind.isEmpty) return null;
    if (title is! String) return null;
    final Object? cost = raw['costCents'];
    return RecordTemplate(
      kind: kind,
      title: title,
      hospital: raw['hospital'] is String ? raw['hospital'] as String : null,
      doctor: raw['doctor'] is String ? raw['doctor'] as String : null,
      costCents: cost is int ? cost : null,
    );
  }

  /// 同一条模板的判等依据：类型 + 标题 + 医院。
  /// 费用/医生改了点一次会覆盖旧的，不新增重复项。
  String get signature => '$kind|${title.trim()}|${(hospital ?? '').trim()}';
}

/// 模板的读写。存在 `ui_prefs` 的 `record_templates` 键里，JSON 数组。
///
/// 上限 [maxCount] 条（PRD §4 P1-4 定的是 3 条）：超了丢最旧的。
/// 数量写死在这里而不是做成设置项 —— 三个 chip 正好一行放得下，
/// 第四个开始就要折叠，交互收益抵不过复杂度。
class RecordTemplateStore {
  RecordTemplateStore(this.db);

  final AppDatabase db;

  static const String prefKey = 'record_templates';
  static const int maxCount = 3;

  Future<List<RecordTemplate>> load() async {
    final UiPref? row = await (db.select(
      db.uiPrefs,
    )..where(($UiPrefsTable t) => t.key.equals(prefKey))).getSingleOrNull();
    final String? raw = row?.value;
    if (raw == null || raw.isEmpty) return const <RecordTemplate>[];
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      // 存坏了就当没有，不要让一条坏 JSON 把新增记录整页搞崩。
      return const <RecordTemplate>[];
    }
    if (decoded is! List) return const <RecordTemplate>[];
    final List<RecordTemplate> out = <RecordTemplate>[];
    for (final Object? item in decoded) {
      final RecordTemplate? t = RecordTemplate.fromJson(item);
      if (t != null) out.add(t);
    }
    return out.length <= maxCount ? out : out.sublist(0, maxCount);
  }

  /// 存一条模板到最前面；同 signature 的旧项被替换（不产生重复）。
  /// 返回保存后的完整列表，方便界面直接用。
  Future<List<RecordTemplate>> save(RecordTemplate template) async {
    final String sig = template.signature;
    final List<RecordTemplate> current = await load();
    final List<RecordTemplate> next = <RecordTemplate>[
      template,
      ...current.where((RecordTemplate t) => t.signature != sig),
    ];
    if (next.length > maxCount) next.removeRange(maxCount, next.length);
    await _write(next);
    return next;
  }

  /// 删掉第 [index] 条（界面上的「×」）。
  Future<List<RecordTemplate>> removeAt(int index) async {
    final List<RecordTemplate> current = await load();
    if (index < 0 || index >= current.length) return current;
    final List<RecordTemplate> next = List<RecordTemplate>.of(current)
      ..removeAt(index);
    await _write(next);
    return next;
  }

  Future<void> clear() async {
    await _write(const <RecordTemplate>[]);
  }

  Future<void> _write(List<RecordTemplate> templates) async {
    final String value = jsonEncode(
      templates.map((RecordTemplate t) => t.toJson()).toList(),
    );
    await db
        .into(db.uiPrefs)
        .insertOnConflictUpdate(
          UiPrefsCompanion.insert(key: prefKey, value: value),
        );
  }
}
