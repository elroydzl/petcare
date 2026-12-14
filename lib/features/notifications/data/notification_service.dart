import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:permission_handler/permission_handler.dart' show openAppSettings;
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../../../core/crash_log.dart';
import '../domain/notification_plan.dart';

/// 一次调度实际用了哪种投递方式。返回值里必须带上，调用方据此提示用户。
enum NotificationDeliveryMode {
  /// 精确闹钟，允许在 Doze 下唤醒。
  exact,

  /// 精确闹钟权限缺失时的降级：允许在 Doze 下唤醒但时间不精确。
  inexact,

  /// 系统通知通道不可用（权限被拒 / 初始化失败），只能应用内提醒。
  inAppOnly,
}

/// 调度结果。
class ScheduleOutcome {
  const ScheduleOutcome({
    required this.notificationId,
    required this.delivered,
    required this.mode,
    this.reason,
    this.expired = false,
  });

  final int notificationId;
  final bool delivered;
  final NotificationDeliveryMode mode;

  /// 降级原因，仅用于日志与调试展示。
  final String? reason;

  /// 该时刻已经过去，根本没交给系统调度器（D3，2026-11-22）。
  ///
  /// 单独标出来是因为它和「系统通知不可用」是两件事：前者说明 sync 算完到
  /// 真正排期之间时钟滑过了该时刻，后者说明通道坏了。`ReminderSync` 会把
  /// 两者都写进可核对的漏排记录，但运维要能区分。
  final bool expired;

  bool get isExact => delivered && mode == NotificationDeliveryMode.exact;

  @override
  String toString() =>
      'ScheduleOutcome(id=$notificationId, delivered=$delivered, mode=${mode.name}'
      '${expired ? ', expired=true' : ''}'
      '${reason == null ? '' : ', reason=$reason'})';
}

/// 通知权限与精确闹钟的综合状态，设置页据此渲染三态。
class NotificationStatus {
  const NotificationStatus({
    required this.permissionGranted,
    required this.exactAlarmGranted,
    required this.inAppFallback,
    this.timezoneFallback = false,
  });

  const NotificationStatus.unknown()
      : permissionGranted = false,
        exactAlarmGranted = false,
        inAppFallback = true,
        timezoneFallback = false;

  final bool permissionGranted;
  final bool exactAlarmGranted;

  /// 曾经被拒过一次：后续静默降级，不再二次强硬请求。
  final bool inAppFallback;

  /// 系统时区解析失败，已回落 UTC 排期。提醒仍会发出，但时刻可能偏移，
  /// 设置页要明说，不能让用户以为是 App 准点发的。
  final bool timezoneFallback;

  bool get isHealthy => permissionGranted && exactAlarmGranted;

  NotificationStatus copyWith({
    bool? permissionGranted,
    bool? exactAlarmGranted,
    bool? inAppFallback,
    bool? timezoneFallback,
  }) {
    return NotificationStatus(
      permissionGranted: permissionGranted ?? this.permissionGranted,
      exactAlarmGranted: exactAlarmGranted ?? this.exactAlarmGranted,
      inAppFallback: inAppFallback ?? this.inAppFallback,
      timezoneFallback: timezoneFallback ?? this.timezoneFallback,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is NotificationStatus &&
        other.permissionGranted == permissionGranted &&
        other.exactAlarmGranted == exactAlarmGranted &&
        other.inAppFallback == inAppFallback &&
        other.timezoneFallback == timezoneFallback;
  }

  @override
  int get hashCode => Object.hash(
      permissionGranted, exactAlarmGranted, inAppFallback, timezoneFallback);
}

/// 通知通道的能力接口。
///
/// 抽成接口是为了让 Widget 测试注入假实现（不触碰真实插件），
/// 也让 settings 页可以只依赖这几个方法。
abstract class NotificationService {
  /// 初始化插件 + 时区 + 通道。可重复调用，幂等。
  Future<bool> initialize();

  Future<NotificationStatus> status();

  /// 请求 Android 13+ 的 POST_NOTIFICATIONS。被拒后返回 false 且不再重复弹。
  Future<bool> requestPermission();

  /// 请求精确闹钟权限（Android 12+ 跳系统页）。
  Future<bool> requestExactAlarms();

  Future<ScheduleOutcome> schedule(NotificationPlan plan);

  Future<void> cancel(int notificationId);

  Future<void> cancelAll();

  /// 打开本应用的系统设置页（国产 ROM 白名单引导的落点）。
  Future<bool> openSystemSettings();

  /// 注册「用户点开了通知」的回调。payload 解码成功才回调；
  /// 没注册或 payload 不合法时点击被静默忽略，绝不崩。
  void setTapHandler(void Function(NotificationPlan plan) handler);
}

/// Android 通道常量，测试与文案都从这里取，避免多处写字符串。
const String reminderChannelId = 'petcare_reminders';
const String reminderChannelName = '用药与照护提醒';
const String reminderChannelDescription = '用药、照护与喂食的到时提醒';
const String notificationSmallIcon = 'ic_notification';

/// 基于 flutter_local_notifications 的实现。
///
/// 所有插件调用都包在 try/catch 里：任何一步失败都退化为「应用内提醒」，
/// 让 App 继续可用——通知是增强能力，不是启动前提。
class LocalNotificationService implements NotificationService {
  LocalNotificationService({FlutterLocalNotificationsPlugin? plugin})
      : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  /// 应用内唯一共享的生产实例。
  ///
  /// 启动（main.dart）、Riverpod（providers.dart）与通知设置页必须共享同一实例：
  /// 重复创建实例并调用 `initialize()` 会覆写底层插件的 `onDidReceiveNotificationResponse`，
  /// 导致没有注册 `_tapHandler` 的新实例把通知点击跳转静默覆盖掉。
  static final LocalNotificationService shared = LocalNotificationService();

  final FlutterLocalNotificationsPlugin _plugin;

  bool _initialized = false;
  Future<bool>? _initFuture;
  bool _permissionDenied = false;
  bool _timezoneFallback = false;
  String? _timeZoneName;
  void Function(NotificationPlan plan)? _tapHandler;

  @override
  void setTapHandler(void Function(NotificationPlan plan) handler) {
    _tapHandler = handler;
  }

  @override
  Future<bool> initialize() {
    if (_initialized) return Future<bool>.value(true);
    final Future<bool>? pending = _initFuture;
    if (pending != null) return pending;

    final Future<bool> future = _doInitialize();
    _initFuture = future;
    return future;
  }

  Future<bool> _doInitialize() async {
    try {
      tzdata.initializeTimeZones();
      tz.setLocalLocation(await _resolveLocalLocation());

      const AndroidInitializationSettings android =
          AndroidInitializationSettings(notificationSmallIcon);
      const DarwinInitializationSettings darwin = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestSoundPermission: false,
        requestBadgePermission: false,
      );

      final bool? ok = await _plugin.initialize(
        settings: const InitializationSettings(android: android, iOS: darwin),
        onDidReceiveNotificationResponse: _onNotificationResponse,
      );
      await _ensureChannel();
      _initialized = ok ?? true;
      // 冷启动：App 是因为用户点了通知才被拉起来的，插件不会触发
      // onDidReceiveNotificationResponse，必须单独问一次启动详情。
      await _deliverColdStartTap();
      return _initialized;
    } catch (error, stack) {
      CrashLog.recordError(error, stack, context: 'notifications.initialize');
      return false;
    } finally {
      if (!_initialized) {
        _initFuture = null;
      }
    }
  }

  /// 运行期点击：payload 解码成功才交给 handler，失败只记日志。
  void _onNotificationResponse(NotificationResponse response) {
    _dispatchPayload(response.payload);
  }

  /// 冷启动补偿：由通知拉起 App 时补发一次点击。
  Future<void> _deliverColdStartTap() async {
    try {
      final NotificationAppLaunchDetails? launch =
          await _plugin.getNotificationAppLaunchDetails();
      if (launch == null || !launch.didNotificationLaunchApp) return;
      final NotificationResponse? response = launch.notificationResponse;
      if (response == null) return;
      _dispatchPayload(response.payload);
    } catch (error, stack) {
      CrashLog.recordError(error, stack, context: 'notifications.cold_start_tap');
    }
  }

  /// payload → plan → handler。任何一步不合法都只落日志，点击链路永不崩。
  void _dispatchPayload(String? payload) {
    final void Function(NotificationPlan plan)? handler = _tapHandler;
    if (handler == null) return;
    try {
      final NotificationPayloadType? type =
          NotificationPlan.typeFromPayload(payload);
      final String? id = NotificationPlan.idFromPayload(payload);
      if (type == null || id == null) return;
      handler(NotificationPlan(
        id: 'tap:$id',
        title: '',
        body: '',
        // 点击时刻未知，占位 now；跳转逻辑只用 type 和 payloadId。
        scheduledAt: DateTime.now(),
        payloadType: type,
        payloadId: id,
      ));
    } catch (error, stack) {
      CrashLog.recordError(error, stack, context: 'notifications.tap_dispatch');
    }
  }

  /// 拿不到系统时区就退回 UTC，绝不让初始化抛出去。
  /// 回落要留痕：CrashLog 记 warning 之外，状态里带 timezoneFallback，
  /// 设置页据此提示「时刻可能偏移」。
  Future<tz.Location> _resolveLocalLocation() async {
    try {
      final TimezoneInfo info = await FlutterTimezone.getLocalTimezone();
      _timeZoneName = info.identifier;
      _timezoneFallback = false;
      return tz.getLocation(info.identifier);
    } catch (error, stack) {
      CrashLog.recordError(error, stack, context: 'notifications.timezone');
      _timeZoneName = DateTime.now().timeZoneName;
      _timezoneFallback = true;
      return tz.UTC;
    }
  }

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  Future<void> _ensureChannel() async {
    final AndroidFlutterLocalNotificationsPlugin? android = _android;
    if (android == null) return;
    try {
      await android.createNotificationChannel(
        const AndroidNotificationChannel(
          reminderChannelId,
          reminderChannelName,
          description: reminderChannelDescription,
          importance: Importance.high,
          enableVibration: true,
          playSound: true,
        ),
      );
    } catch (error, stack) {
      CrashLog.recordError(error, stack, context: 'notifications.channel');
    }
  }

  @override
  Future<NotificationStatus> status() async {
    final bool ready = await initialize();
    if (!ready) return const NotificationStatus.unknown();
    final AndroidFlutterLocalNotificationsPlugin? android = _android;
    if (android == null) {
      // 非 Android（或其他平台）：不算「已授权」，但也不宣称坏了。
      return NotificationStatus(
        permissionGranted: false,
        exactAlarmGranted: false,
        inAppFallback: _permissionDenied,
        timezoneFallback: _timezoneFallback,
      );
    }
    try {
      final bool enabled = await android.areNotificationsEnabled() ?? false;
      final bool exact = await android.canScheduleExactNotifications() ?? false;
      return NotificationStatus(
        permissionGranted: enabled,
        exactAlarmGranted: exact,
        inAppFallback: _permissionDenied,
        timezoneFallback: _timezoneFallback,
      );
    } catch (error, stack) {
      CrashLog.recordError(error, stack, context: 'notifications.status');
      return const NotificationStatus.unknown();
    }
  }

  @override
  Future<bool> requestPermission() async {
    final bool ready = await initialize();
    if (!ready) {
      _permissionDenied = true;
      return false;
    }
    final AndroidFlutterLocalNotificationsPlugin? android = _android;
    if (android == null) return false;
    if (_permissionDenied) return false; // 已经拒过一次，静默降级，不再弹。
    try {
      final bool? granted = await android.requestNotificationsPermission();
      final bool ok = granted ?? false;
      _permissionDenied = !ok;
      return ok;
    } catch (error, stack) {
      CrashLog.recordError(error, stack, context: 'notifications.permission');
      _permissionDenied = true;
      return false;
    }
  }

  @override
  Future<bool> requestExactAlarms() async {
    final bool ready = await initialize();
    if (!ready) return false;
    final AndroidFlutterLocalNotificationsPlugin? android = _android;
    if (android == null) return false;
    try {
      return await android.requestExactAlarmsPermission() ?? false;
    } catch (error, stack) {
      CrashLog.recordError(error, stack, context: 'notifications.exact_alarm');
      return false;
    }
  }

  @override
  Future<ScheduleOutcome> schedule(NotificationPlan plan) async {
    final int id = plan.notificationId;
    final bool ready = await initialize();
    if (!ready) {
      return ScheduleOutcome(
        notificationId: id,
        delivered: false,
        mode: NotificationDeliveryMode.inAppOnly,
        reason: '初始化失败',
      );
    }

    final AndroidFlutterLocalNotificationsPlugin? android = _android;
    bool exactAllowed = false;
    if (android != null) {
      try {
        exactAllowed = await android.canScheduleExactNotifications() ?? false;
      } catch (error, stack) {
        CrashLog.recordError(error, stack, context: 'notifications.can_exact');
      }
    }

    final NotificationDetails details = NotificationDetails(
      android: AndroidNotificationDetails(
        reminderChannelId,
        reminderChannelName,
        channelDescription: reminderChannelDescription,
        importance: Importance.high,
        priority: Priority.high,
        icon: notificationSmallIcon,
        enableVibration: true,
        category: AndroidNotificationCategory.reminder,
      ),
      iOS: const DarwinNotificationDetails(),
    );

    final tz.TZDateTime when = tz.TZDateTime.from(plan.scheduledAt, tz.local);

    // D3（2026-11-22）：先自己判过期，别把过去的时刻交给插件。
    //
    // 插件内部用**活的**时钟校验 `scheduledDate`，时刻一滑过就抛
    // `ArgumentError`；那个异常会落到下面两个 catch 里，被压成
    // `delivered:false / reason:'系统通知不可用'` —— 看起来像"通道坏了"，
    // 实际是"这条已经来不及了"，而且下一轮 sync 的窗口已过该刻，永久不补。
    // 在这里提前挡下来，返回可辨识的 `expired:true`，让上层写进漏排记录。
    if (!when.isAfter(tz.TZDateTime.now(tz.local))) {
      return ScheduleOutcome(
        notificationId: id,
        delivered: false,
        mode: NotificationDeliveryMode.inAppOnly,
        expired: true,
        reason: '时刻已过',
      );
    }

    Future<void> send(AndroidScheduleMode mode) {
      return _plugin.zonedSchedule(
        id: id,
        title: plan.title,
        body: plan.body,
        payload: plan.payload,
        scheduledDate: when,
        notificationDetails: details,
        androidScheduleMode: mode,
      );
    }

    if (exactAllowed) {
      try {
        await send(AndroidScheduleMode.exactAllowWhileIdle);
        return ScheduleOutcome(
          notificationId: id,
          delivered: true,
          mode: NotificationDeliveryMode.exact,
        );
      } catch (error, stack) {
        // 权限刚被撤销、或 ROM 拒绝精确闹钟：降级而不是崩。
        CrashLog.recordError(error, stack, context: 'notifications.schedule.exact');
      }
    }

    try {
      await send(AndroidScheduleMode.inexactAllowWhileIdle);
      return ScheduleOutcome(
        notificationId: id,
        delivered: true,
        mode: NotificationDeliveryMode.inexact,
        reason: exactAllowed ? '精确闹钟调用失败' : '精确闹钟未授权',
      );
    } catch (error, stack) {
      CrashLog.recordError(error, stack, context: 'notifications.schedule.inexact');
      return ScheduleOutcome(
        notificationId: id,
        delivered: false,
        mode: NotificationDeliveryMode.inAppOnly,
        reason: '系统通知不可用',
      );
    }
  }

  @override
  Future<void> cancel(int notificationId) async {
    if (!_initialized) return;
    try {
      await _plugin.cancel(id: notificationId);
    } catch (error, stack) {
      CrashLog.recordError(error, stack, context: 'notifications.cancel');
    }
  }

  @override
  Future<void> cancelAll() async {
    if (!_initialized) return;
    try {
      await _plugin.cancelAll();
    } catch (error, stack) {
      CrashLog.recordError(error, stack, context: 'notifications.cancel_all');
    }
  }

  @override
  Future<bool> openSystemSettings() async {
    try {
      return await openAppSettings();
    } catch (error, stack) {
      CrashLog.recordError(error, stack, context: 'notifications.open_settings');
      return false;
    }
  }

  /// 当前解析到的时区名，仅用于诊断展示。
  String? get timeZoneName => _timeZoneName;

  /// 平台实现（供诊断使用），非 Android 返回 null。
  @visibleForTesting
  AndroidFlutterLocalNotificationsPlugin? get androidImplementation => _android;
}
