import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'db/app_database.dart';

/// 把 `assets/seed/` 里的物种档案与红线规则导入本地库。
///
/// 两条纪律：
/// 1. **只在表为空时导入**。用户改过的数据不能被下一次启动覆盖。
/// 2. 导入失败不静默吞掉：种子里缺 sourceRef、物种码不认识、JSON 写坏，
///    都必须报出来，否则等于安全数据缺失而界面看起来一切正常。
class SeedLoader {
  SeedLoader(this.db);

  final AppDatabase db;

  static const String _speciesPath = 'assets/seed/species_profiles.json';
  static const String _redlinePath = 'assets/seed/redline_rules.json';

  Future<void> ensureSeeded() async {
    await _seedSpecies();
    await _syncSpecies();
    await _seedRedlines();
  }

  Future<void> _seedSpecies() async {
    final int existing = await db.speciesProfiles.count().getSingle();
    if (existing > 0) return;

    final List<dynamic> rows = await _readJsonArray(_speciesPath);
    if (rows.isEmpty) {
      throw StateError('物种档案种子为空：$_speciesPath');
    }

    await db.batch((Batch b) {
      b.insertAll(
        db.speciesProfiles,
        rows.map((dynamic row) {
          final Map<String, dynamic> m = row as Map<String, dynamic>;
          return SpeciesProfilesCompanion.insert(
            code: m['code'] as String,
            displayName: m['displayName'] as String,
            weightUnit: Value(m['weightUnit'] as String? ?? 'kg'),
            weightFreshDays: Value(
              (m['weightFreshDays'] as num?)?.toInt() ?? 14,
            ),
            weightStaleDays: Value(
              (m['weightStaleDays'] as num?)?.toInt() ?? 45,
            ),
            supportsEnergyFormula: Value(
              m['supportsEnergyFormula'] as bool? ?? true,
            ),
            dailyMetricsJson: jsonEncode(m['dailyMetrics'] ?? <String>[]),
            careTemplatesJson: Value(
              jsonEncode(m['careTemplates'] ?? <String>[]),
            ),
            referenceCardsJson: Value(
              jsonEncode(m['referenceCards'] ?? <String>[]),
            ),
            extraFieldsSchemaJson: Value(
              jsonEncode(m['extraFields'] ?? <String, dynamic>{}),
            ),
          );
        }).toList(),
      );
    });
  }

  /// 内置物种档案跟着 App 版本走：每次启动按 code 覆盖写一次。
  ///
  /// 这些字段（新鲜期阈值、指标集、护理模板、参考卡）属于"产品知识"，
  /// 不是用户数据。用户改不了它们，但我们需要在版本升级后让新内容生效
  /// —— 否则改了 seed 也只有全新安装的用户能看到。
  Future<void> _syncSpecies() async {
    final List<dynamic> rows = await _readJsonArray(_speciesPath);
    if (rows.isEmpty) return;
    await db.batch((Batch b) {
      for (final dynamic row in rows) {
        final Map<String, dynamic> m = row as Map<String, dynamic>;
        final String code = m['code'] as String;
        b.insert(
          db.speciesProfiles,
          SpeciesProfilesCompanion.insert(
            code: code,
            displayName: m['displayName'] as String,
            weightUnit: Value(m['weightUnit'] as String? ?? 'kg'),
            weightFreshDays: Value(
              (m['weightFreshDays'] as num?)?.toInt() ?? 14,
            ),
            weightStaleDays: Value(
              (m['weightStaleDays'] as num?)?.toInt() ?? 45,
            ),
            supportsEnergyFormula: Value(
              m['supportsEnergyFormula'] as bool? ?? true,
            ),
            dailyMetricsJson: jsonEncode(m['dailyMetrics'] ?? <String>[]),
            careTemplatesJson: Value(
              jsonEncode(m['careTemplates'] ?? <String>[]),
            ),
            referenceCardsJson: Value(
              jsonEncode(m['referenceCards'] ?? <String>[]),
            ),
            extraFieldsSchemaJson: Value(
              jsonEncode(m['extraFields'] ?? <String, dynamic>{}),
            ),
          ),
          onConflict: DoUpdate(
            (_) => SpeciesProfilesCompanion(
              displayName: Value(m['displayName'] as String),
              weightUnit: Value(m['weightUnit'] as String? ?? 'kg'),
              weightFreshDays: Value(
                (m['weightFreshDays'] as num?)?.toInt() ?? 14,
              ),
              weightStaleDays: Value(
                (m['weightStaleDays'] as num?)?.toInt() ?? 45,
              ),
              supportsEnergyFormula: Value(
                m['supportsEnergyFormula'] as bool? ?? true,
              ),
              dailyMetricsJson: Value(
                jsonEncode(m['dailyMetrics'] ?? <String>[]),
              ),
              careTemplatesJson: Value(
                jsonEncode(m['careTemplates'] ?? <String>[]),
              ),
              referenceCardsJson: Value(
                jsonEncode(m['referenceCards'] ?? <String>[]),
              ),
              extraFieldsSchemaJson: Value(
                jsonEncode(m['extraFields'] ?? <String, dynamic>{}),
              ),
            ),
            target: <Column<Object>>[db.speciesProfiles.code],
          ),
        );
      }
    });
  }

  Future<void> _seedRedlines() async {
    final int existing = await db.redlineRules.count().getSingle();
    if (existing > 0) return;

    final List<dynamic> rows = await _readJsonArray(_redlinePath);
    if (rows.isEmpty) {
      throw StateError('红线规则种子为空：$_redlinePath');
    }

    final List<String> problems = <String>[];
    final List<RedlineRulesCompanion> companions = <RedlineRulesCompanion>[];
    final Set<String> seenIds = <String>{};

    for (final dynamic raw in rows) {
      final Map<String, dynamic> m = raw as Map<String, dynamic>;
      final String id = (m['ruleId'] as String? ?? '').trim();
      final String species = (m['species'] as String? ?? '').trim();
      final String sourceRef = (m['sourceRef'] as String? ?? '').trim();
      final String severity = (m['severity'] as String? ?? '').trim();
      final List<dynamic> aliases =
          (m['aliases'] as List<dynamic>?) ?? <dynamic>[];

      if (id.isEmpty) problems.add('规则缺 ruleId: ${m['substance']}');
      if (!seenIds.add(id)) problems.add('规则 id 重复: $id');
      if (species.isEmpty) problems.add('规则缺 species: $id');
      if (sourceRef.isEmpty) problems.add('规则缺 sourceRef: $id（红线必须可溯源）');
      if (severity != 'fatal' && severity != 'severe') {
        problems.add('规则 severity 非法: $id = "$severity"');
      }
      if (aliases.isEmpty) problems.add('规则无别名: $id');

      companions.add(
        RedlineRulesCompanion.insert(
          ruleId: id,
          species: species,
          substance: (m['substance'] as String? ?? '').trim(),
          aliasesJson: jsonEncode(aliases),
          severity: severity,
          title: (m['title'] as String? ?? '').trim(),
          body: (m['body'] as String? ?? '').trim(),
          factsJson: jsonEncode(m['facts'] ?? <String>[]),
          sourceRef: sourceRef,
          ruleVersion: m['ruleVersion'] as String? ?? '2026.11',
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }

    if (problems.isNotEmpty) {
      throw StateError('红线种子校验失败：\n${problems.join('\n')}');
    }

    await db.batch((Batch b) => b.insertAll(db.redlineRules, companions));
  }

  Future<List<dynamic>> _readJsonArray(String path) async {
    final String text = await rootBundle.loadString(path);
    final dynamic decoded = jsonDecode(text);
    if (decoded is List) return decoded;
    if (decoded is Map<String, dynamic>) {
      final dynamic list = decoded['rules'] ?? decoded['profiles'];
      if (list is List) return list;
    }
    throw StateError('种子 JSON 结构不是数组：$path');
  }
}
