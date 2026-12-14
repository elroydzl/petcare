import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/notifications/data/notification_service.dart';
import 'package:petcare/features/notifications/domain/notification_plan.dart';
import 'package:petcare/features/notifications/presentation/notification_settings_page.dart';
import 'package:petcare/theme/app_theme.dart';

/// 这批测试一律先建页面、再写假状态、再看界面（见 docs/bug-list.md 方法论缺陷一节）。
///
/// 断言顺序按屏幕从上到下：状态卡 → 投递规则 → 国产 ROM 引导 → 打开设置按钮。
/// 假服务只记录调用，不碰真实插件；initialStatus 让页面首帧就有确定状态，
/// 不依赖异步回填，也不需要 pumpAndSettle。
class FakeNotificationService implements NotificationService {
  FakeNotificationService({
    this.permission = false,
    this.exact = false,
    this.requestPermissionResult = true,
    this.requestExactResult = true,
    this.settingsResult = true,
  });

  /// 当前权限状态；requestPermission 被调用后按返回值改写。
  bool permission;
  bool exact;
  final bool requestPermissionResult;
  final bool requestExactResult;
  final bool settingsResult;

  int initializeCalls = 0;
  int statusCalls = 0;
  int requestPermissionCalls = 0;
  int requestExactCalls = 0;
  int openSettingsCalls = 0;
  int tapHandlerCalls = 0;
  int scheduleCalls = 0;
  final List<int> cancelled = <int>[];
  int cancelAllCalls = 0;

  @override
  Future<bool> initialize() async {
    initializeCalls++;
    return true;
  }

  @override
  Future<NotificationStatus> status() async {
    statusCalls++;
    return NotificationStatus(
      permissionGranted: permission,
      exactAlarmGranted: exact,
      inAppFallback: !permission,
    );
  }

  @override
  Future<bool> requestPermission() async {
    requestPermissionCalls++;
    permission = requestPermissionResult;
    return requestPermissionResult;
  }

  @override
  Future<bool> requestExactAlarms() async {
    requestExactCalls++;
    exact = requestExactResult;
    return requestExactResult;
  }

  @override
  Future<ScheduleOutcome> schedule(NotificationPlan plan) async {
    scheduleCalls++;
    return ScheduleOutcome(
      notificationId: plan.notificationId,
      delivered: true,
      mode: NotificationDeliveryMode.exact,
    );
  }

  @override
  Future<void> cancel(int notificationId) async {
    cancelled.add(notificationId);
  }

  @override
  Future<void> cancelAll() async {
    cancelAllCalls++;
  }

  @override
  Future<bool> openSystemSettings() async {
    openSettingsCalls++;
    return settingsResult;
  }

  @override
  void setTapHandler(void Function(NotificationPlan plan) handler) {
    tapHandlerCalls++;
  }
}

/// 等待若干帧，替掉被禁用的 pumpAndSettle。
Future<void> settle(WidgetTester tester) async {
  for (int i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> pumpPage(
  WidgetTester tester, {
  required NotificationService service,
  required NotificationStatus status,
}) async {
  // 页面是 ListView，默认 800×600 视口下底部的 ROM 引导和「打开应用设置」不会被 build，
  // 断言与点击都找不到。这里把测试视口放大到 400×1600（逻辑像素），保证整页一次性布局出来，
  // 纵向顺序断言才拿得到 dy。
  tester.view.physicalSize = const Size(1200, 4800);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      home: NotificationSettingsPage(service: service, initialStatus: status),
    ),
  );
  await settle(tester);
}

const NotificationStatus denied = NotificationStatus(
  permissionGranted: false,
  exactAlarmGranted: false,
  inAppFallback: true,
);

const NotificationStatus exactMissing = NotificationStatus(
  permissionGranted: true,
  exactAlarmGranted: false,
  inAppFallback: false,
);

const NotificationStatus healthy = NotificationStatus(
  permissionGranted: true,
  exactAlarmGranted: true,
  inAppFallback: false,
);

void main() {
  group('三态渲染', () {
    testWidgets('权限未授予：先看到状态标题，再看到「去开启」，规则区在下面', (WidgetTester tester) async {
      final FakeNotificationService service = FakeNotificationService();
      await pumpPage(tester, service: service, status: denied);

      // 1. 状态卡标题在最上面。
      expect(find.text('通知权限未授予'), findsOneWidget);
      expect(find.text('待开启'), findsOneWidget);

      // 2. 状态卡里的动作按钮。
      expect(find.widgetWithText(FilledButton, '去开启'), findsOneWidget);

      // 3. 往下才是规则区。
      expect(find.text('投递规则'), findsOneWidget);
      expect(find.text('单日上限'), findsOneWidget);
      expect(find.text('每只宠物最多 3 条'), findsOneWidget);
      expect(find.text('连续忽略'), findsOneWidget);
      expect(find.text('3 次后转应用内'), findsOneWidget);

      // 4. 最下面是 ROM 引导与打开设置。
      expect(find.text('国产系统后台限制'), findsOneWidget);
      expect(find.text('小米 / Redmi'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, '打开应用设置'), findsOneWidget);

      // 从上到下的纵向顺序。
      double top(String label) => tester.getTopLeft(find.text(label)).dy;
      expect(top('通知权限未授予'), lessThan(top('投递规则')));
      expect(top('投递规则'), lessThan(top('单日上限')));
      expect(top('单日上限'), lessThan(top('连续忽略')));
      expect(top('连续忽略'), lessThan(top('国产系统后台限制')));
      expect(top('国产系统后台限制'), lessThan(top('小米 / Redmi')));
      expect(top('小米 / Redmi'), lessThan(top('打开应用设置')));
    });

    testWidgets('精确闹钟未授予：状态变成「降级」，给「去设置」', (WidgetTester tester) async {
      final FakeNotificationService service = FakeNotificationService();
      await pumpPage(tester, service: service, status: exactMissing);

      expect(find.text('精确闹钟未授予'), findsOneWidget);
      expect(find.text('降级'), findsOneWidget);
      expect(find.text('通知权限未授予'), findsNothing);
      expect(find.widgetWithText(FilledButton, '去设置'), findsOneWidget);
      expect(find.text('去开启'), findsNothing);

      // 规则区依然在，且排在状态卡下面。
      expect(
        tester.getTopLeft(find.text('精确闹钟未授予')).dy,
        lessThan(tester.getTopLeft(find.text('投递规则')).dy),
      );
    });

    testWidgets('正常：绿徽章「正常」，不出现任何动作按钮', (WidgetTester tester) async {
      final FakeNotificationService service = FakeNotificationService();
      await pumpPage(tester, service: service, status: healthy);

      expect(find.text('通知正常'), findsOneWidget);
      expect(find.text('正常'), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);
      expect(find.text('去开启'), findsNothing);
      expect(find.text('去设置'), findsNothing);
      expect(
        tester.getTopLeft(find.text('通知正常')).dy,
        lessThan(tester.getTopLeft(find.text('投递规则')).dy),
      );
    });
  });

  group('交互', () {
    testWidgets('点「去开启」调用一次 requestPermission，成功后状态刷新为已授权', (WidgetTester tester) async {
      final FakeNotificationService service = FakeNotificationService(
        permission: false,
        exact: false,
        requestPermissionResult: true,
      );
      await pumpPage(tester, service: service, status: denied);

      await tester.tap(find.widgetWithText(FilledButton, '去开启'));
      await settle(tester);

      expect(service.requestPermissionCalls, 1);
      // 刷新后权限有了、但精确闹钟还没有 → 落到「精确闹钟未授予」。
      expect(find.text('精确闹钟未授予'), findsOneWidget);
      expect(find.text('通知权限未授予'), findsNothing);
    });

    testWidgets('点「去设置」只请求精确闹钟，不重复要通知权限', (WidgetTester tester) async {
      final FakeNotificationService service = FakeNotificationService(
        permission: true,
        exact: false,
        requestExactResult: true,
      );
      await pumpPage(tester, service: service, status: exactMissing);

      await tester.tap(find.widgetWithText(FilledButton, '去设置'));
      await settle(tester);

      expect(service.requestExactCalls, 1);
      expect(service.requestPermissionCalls, 0);
      expect(find.text('通知正常'), findsOneWidget);
    });

    testWidgets('点「打开应用设置」只调用一次，不跳转发请求', (WidgetTester tester) async {
      final FakeNotificationService service = FakeNotificationService();
      await pumpPage(tester, service: service, status: healthy);

      await tester.tap(find.widgetWithText(OutlinedButton, '打开应用设置'));
      await settle(tester);

      expect(service.openSettingsCalls, 1);
    });

    testWidgets('展开小米引导后出现步骤文案，再点收起', (WidgetTester tester) async {
      final FakeNotificationService service = FakeNotificationService();
      await pumpPage(tester, service: service, status: healthy);

      const String step = '省电策略改为「无限制」';
      expect(find.text(step), findsNothing);

      await tester.tap(find.text('小米 / Redmi'));
      await settle(tester);
      expect(find.text(step), findsOneWidget);
      expect(find.text('设置 → 应用设置 → 应用管理 → 找到本应用'), findsOneWidget);

      await tester.tap(find.text('小米 / Redmi'));
      await settle(tester);
      expect(find.text(step), findsNothing);
    });

    testWidgets('四条国产 ROM 引导都在，且默认全部收起', (WidgetTester tester) async {
      final FakeNotificationService service = FakeNotificationService();
      await pumpPage(tester, service: service, status: healthy);

      expect(find.text('小米 / Redmi'), findsOneWidget);
      expect(find.text('华为 / 荣耀'), findsOneWidget);
      expect(find.text('OPPO / 一加 / realme'), findsOneWidget);
      expect(find.text('vivo / iQOO'), findsOneWidget);
      expect(find.byIcon(Icons.expand_more), findsNWidgets(4));
      expect(find.byIcon(Icons.expand_less), findsNothing);
    });
  });

  group('注入即问：页面只依赖接口', () {
    testWidgets('给了 initialStatus 就不在首帧之外多问一次 status', (WidgetTester tester) async {
      final FakeNotificationService service = FakeNotificationService();
      await pumpPage(tester, service: service, status: healthy);

      expect(service.statusCalls, 0);
      expect(service.initializeCalls, 0);
    });

    testWidgets('文案里不出现诊断、剂量、劝就医一类表述', (WidgetTester tester) async {
      final FakeNotificationService service = FakeNotificationService();
      await pumpPage(tester, service: service, status: denied);

      for (final String banned in <String>[
        '诊断',
        '剂量',
        '就医',
        '遵医嘱',
        '用药建议',
      ]) {
        expect(
          find.textContaining(banned),
          findsNothing,
          reason: '页面不得出现「$banned」',
        );
      }
    });
  });
}
