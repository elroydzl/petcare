import 'package:flutter/material.dart';

/// 检查类型字典（A13 分类）。
///
/// 为什么单独一层而不是塞进 [AttachmentKind]：kind 是「文件是什么」
/// （图片 / PDF / 化验单 / 其它），只有 4 个值且已落库；而「这是一张什么
/// 检查」是给人找东西用的第二层语义 —— 用户翻十张化验单时要找的是
/// 「上次那张血常规」，不是「某个 PDF」。两层分开，附件表不用加列。
///
/// 落库复用 `attachments.caption`（该列 v1 就有、默认 null、此前全仓零读写），
/// 所以不需要 schema 迁移。改 [storage] 等于改数据格式，慎重。
enum ExamCategory {
  bloodRoutine('blood_routine', '血常规', Icons.bloodtype_outlined),
  biochem('biochem', '生化', Icons.biotech_outlined),
  urinalysis('urinalysis', '尿检', Icons.water_drop_outlined),
  ultrasound('ultrasound', 'B超', Icons.monitor_heart_outlined),
  xray('xray', 'X光', Icons.medical_information_outlined),
  cytology('cytology', '镜检', Icons.bubble_chart_outlined),
  other('other', '其它报告', Icons.description_outlined);

  const ExamCategory(this.storage, this.label, this.icon);

  /// 落库值（写进 `attachments.caption`）。
  final String storage;

  /// 给人看的名字，也是筛选 pill 上的字。
  final String label;

  final IconData icon;

  static ExamCategory fromStorage(String? raw) {
    if (raw == null || raw.isEmpty) return ExamCategory.other;
    for (final ExamCategory c in ExamCategory.values) {
      if (c.storage == raw) return c;
    }
    // 老数据/手工写的 caption 不是枚举值 —— 不去猜，按「其它报告」处理，
    // 但原文保留在库里，用户重新选一次就覆盖成枚举值了。
    return ExamCategory.other;
  }

  /// 从文件名猜分类。只用于「导入后用户没选」的兜底与老数据回填，
  /// 猜错不致命：用户点一下缩略图就能改。
  ///
  /// 关键词按「越具体越先」排，避免「生化全套」被「血检」这类宽词吃掉。
  static ExamCategory fromFileName(String fileName) {
    final String lower = fileName.toLowerCase();
    bool hit(List<String> words) => words.any(lower.contains);

    if (hit(<String>['血常规', 'blood', 'cbc', 'hematolog', '血检'])) {
      return ExamCategory.bloodRoutine;
    }
    if (hit(<String>['生化', 'biochem', 'chem', '肝功能', '肾功能'])) {
      return ExamCategory.biochem;
    }
    if (hit(<String>['尿检', '尿常', 'urinalysis', 'urine'])) {
      return ExamCategory.urinalysis;
    }
    if (hit(<String>['b超', '超声', 'ultrasound', 'b-ultra', 'echocardiog'])) {
      return ExamCategory.ultrasound;
    }
    if (hit(<String>['x光', 'x-ray', 'xray', 'radiograph', 'dr摄片'])) {
      return ExamCategory.xray;
    }
    if (hit(<String>['镜检', '细胞学', 'cytolog', 'microscop', 'smear'])) {
      return ExamCategory.cytology;
    }
    return ExamCategory.other;
  }

  /// 除 [other] 之外的具体类型，给「导入时选一个」用；other 固定排最后。
  static List<ExamCategory> get pickable => <ExamCategory>[
    for (final ExamCategory c in ExamCategory.values)
      if (c != ExamCategory.other) c,
    ExamCategory.other,
  ];
}
