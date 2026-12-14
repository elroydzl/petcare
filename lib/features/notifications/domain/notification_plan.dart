/// 一条待调度的本地通知。
///
/// 纯 Dart：不 import flutter / drift / dart:io，测试里可以直接构造与比较。
/// 业务侧（用药剂量、计划、喂食餐次）先聚合成 [NotificationPlan]，
/// 再由 NotificationService 翻译成系统通知——这样调度策略与数据类型互不污染。
library;

/// 通知来自哪一类业务对象，payload 里会被序列化成字符串。
enum NotificationPayloadType {
  /// 用药剂量（medication_doses 的一行）。
  medicationDose,

  /// 计划提醒（plans 的一行）。
  plan,

  /// 喂食餐次（feeding_plans 派生出的占位时刻）。
  feeding,
}

class NotificationPlan {
  const NotificationPlan({
    required this.id,
    required this.title,
    required this.body,
    required this.scheduledAt,
    required this.payloadType,
    required this.payloadId,
    this.petId,
  });

  /// 业务对象 id（可能带日期/时刻后缀），也是幂等通知 id 的来源。
  final String id;

  final String title;
  final String body;

  /// 期望投递时刻（本地时间）。
  final DateTime scheduledAt;

  final NotificationPayloadType payloadType;

  /// 点开通知后要跳转的业务对象 id（用药 / 计划 / 喂食的主键）。
  final String payloadId;

  /// 归属宠物；单宠物单日上限按这个字段分组。为空时归到「无宠物」组。
  final String? petId;

  /// 稳定幂等通知 id：同一业务对象无论调度多少次都是同一个 int。
  ///
  /// 用 FNV-1a 而不是 String.hashCode——后者的取值不保证跨进程/跨版本一致，
  /// 重启后重排可能算出不同 id，从而留下去不掉的僵尸通知。
  int get notificationId => stableNotificationId(id);

  /// 系统通知里携带的字符串负载，形如 `medicationDose:xxx`。
  String get payload => '${payloadType.name}:$payloadId';

  NotificationPlan copyWith({
    String? id,
    String? title,
    String? body,
    DateTime? scheduledAt,
    NotificationPayloadType? payloadType,
    String? payloadId,
    String? petId,
  }) {
    return NotificationPlan(
      id: id ?? this.id,
      title: title ?? this.title,
      body: body ?? this.body,
      scheduledAt: scheduledAt ?? this.scheduledAt,
      payloadType: payloadType ?? this.payloadType,
      payloadId: payloadId ?? this.payloadId,
      petId: petId ?? this.petId,
    );
  }

  /// 从 payload 还原类型；解析不出来时返回 null，调用方按「忽略」处理。
  static NotificationPayloadType? typeFromPayload(String? payload) {
    if (payload == null || payload.isEmpty) return null;
    final int at = payload.indexOf(':');
    if (at <= 0) return null;
    final String head = payload.substring(0, at);
    for (final NotificationPayloadType type in NotificationPayloadType.values) {
      if (type.name == head) return type;
    }
    return null;
  }

  /// 从 payload 还原业务 id；格式不对时返回 null。
  static String? idFromPayload(String? payload) {
    if (payload == null) return null;
    final int at = payload.indexOf(':');
    if (at <= 0 || at == payload.length - 1) return null;
    return payload.substring(at + 1);
  }

  @override
  bool operator ==(Object other) {
    return other is NotificationPlan &&
        other.id == id &&
        other.title == title &&
        other.body == body &&
        other.scheduledAt == scheduledAt &&
        other.payloadType == payloadType &&
        other.payloadId == payloadId &&
        other.petId == petId;
  }

  @override
  int get hashCode => Object.hash(
        id,
        title,
        body,
        scheduledAt,
        payloadType,
        payloadId,
        petId,
      );

  @override
  String toString() =>
      'NotificationPlan($id @ $scheduledAt, ${payloadType.name}:$payloadId)';
}

/// 32 位 FNV-1a，取低 31 位保证是 Android 接受的非负 int。
///
/// 空字符串也返回确定值（不会返回 0 之外的随机数），因此同一业务对象
/// 在任何一次运行里都得到同一个通知 id——重复调度只会覆盖，不会叠加。
int stableNotificationId(String businessId) {
  int hash = 0x811c9dc5;
  for (final int unit in businessId.codeUnits) {
    hash ^= unit & 0xff;
    hash = (hash * 0x01000193) & 0xffffffff;
    // 处理非 ASCII 字符的高位字节，保证中文 id 也能稳定散列。
    final int high = unit >> 8;
    if (high != 0) {
      hash ^= high & 0xff;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
  }
  return hash & 0x7fffffff;
}
