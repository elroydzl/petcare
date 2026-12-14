import '../../../data/db/app_database.dart';

/// PDF 导出的付费闸门。
///
/// 现状（2026-11-26）：App 里没有内购、没有账号，所以这里只落一个**本地开关**：
/// 默认免费（`pro.enabled` 不存在 = 免费），免费用户点「导出到…」先看到付费墙。
/// 开关入口在设置页「档案导出」区的「手动解锁 PDF 导出」，只改这个偏好键；
/// 导出页每次点导出都现读，所以拨完开关立即生效，重启后仍保持。
/// 真接内购时把 [isPro] 换成读购买凭证即可，调用点不用改。
class ProGate {
  ProGate._();

  static const String proKey = 'pro.enabled';

  static Future<bool> isPro(AppDatabase db) async {
    final UiPref? row = await (db.select(
      db.uiPrefs,
    )..where(($UiPrefsTable t) => t.key.equals(proKey))).getSingleOrNull();
    return row?.value == '1';
  }

  static Future<void> setPro(AppDatabase db, bool value) async {
    await db
        .into(db.uiPrefs)
        .insertOnConflictUpdate(
          UiPrefsCompanion.insert(key: proKey, value: value ? '1' : '0'),
        );
  }

  /// 导出前调用：true 放行，false 表示要弹付费墙。
  static Future<bool> canExport(AppDatabase db) => isPro(db);
}
