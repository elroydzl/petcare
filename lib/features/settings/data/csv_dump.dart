import 'dart:convert';

/// 把一张表的数据序列化成 RFC 4180 CSV。
///
/// 只做序列化，不管落盘 —— 落盘一律是密文（见 [BackupCrypto] 与
/// `BackupService._buildEncryptedCsv`）。放在这里是因为它是纯函数，可以在
/// 单元测试里把转义边界（逗号 / 引号 / 换行 / null / 数字）一次钉死。
///
/// 列顺序：
/// 1. 显式给了 [columns] 就用它（表结构顺序，稳定）；
/// 2. 否则用第一行出现过的 key，按出现顺序，后面行里冒出的新 key 追加到末尾。
///    这样即使某些行缺列，也不会把某列的数据静默丢掉。
String encodeCsv(
  List<Map<String, Object?>> rows, {
  List<String>? columns,
}) {
  final List<String> header = <String>[...?columns];
  if (header.isEmpty) {
    final Set<String> seen = <String>{};
    for (final Map<String, Object?> row in rows) {
      for (final String k in row.keys) {
        if (seen.add(k)) header.add(k);
      }
    }
  }
  final StringBuffer out = StringBuffer();
  out.writeln(header.map(_cell).join(','));
  for (final Map<String, Object?> row in rows) {
    out.writeln(header.map((String k) => _cell(row[k])).join(','));
  }
  return out.toString();
}

/// 单个单元格：null → 空；布尔 → 1/0（SQLite 里本来就是整数）；
/// 其余走 `toString()`，需要时加引号。
String _cell(Object? value) {
  if (value == null) return '';
  if (value is bool) return value ? '1' : '0';
  final String text = value is List<int>
      ? base64Encode(value) // BLOB 列（如 redline_rules 的 JSON 用 TEXT 存，这里兜底）
      : value.toString();
  final bool needsQuote =
      text.contains(',') ||
      text.contains('"') ||
      text.contains('\n') ||
      text.contains('\r');
  if (!needsQuote) return text;
  return '"${text.replaceAll('"', '""')}"';
}
