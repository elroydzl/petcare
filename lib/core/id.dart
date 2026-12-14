import 'package:uuid/uuid.dart';

const Uuid _uuid = Uuid();

/// 主键生成：UUID v7（时间有序）。
///
/// 为什么不自增：将来要上云同步，自增主键在两个设备上必然冲突；
/// 为什么不用 v4：v7 带时间前缀，索引局部性好，列表按 id 排也近似按时间排。
String generateId() => _uuid.v7();
