import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/notifications/data/notification_service.dart';
import 'package:petcare/features/notifications/domain/notification_plan.dart';

import 'notification_settings_page_test.dart' show FakeNotificationService, pumpPage;

/// 点击链路与时区兜底：
/// - payload 编解码往返（点击跳转的数据契约）；
/// - NotificationStatus.timezoneFallback 字段语义；
/// - 设置页对时区兜底提示的渲染。
///
/// LocalNotificationService 的运行期点击要真插件才能跑，
/// 这里测解码契约（_dispatchPayload 用的就是同一对静态方法），
/// 运行期链路留到真机验证。

void main() {
  group('payload 编解码往返', () {
    test('medicationDose：payload 编出去能解码回同型同 id', () {
      final NotificationPlan plan = NotificationPlan(
        id: 'dose:dose-1',
        title: 't',
        body: 'b',
        scheduledAt: DateTime(2026, 3, 1, 9),
        payloadType: NotificationPayloadType.medicationDose,
        payloadId: 'dose-1',
        petId: 'pet-1',
      );

      final NotificationPayloadType? type =
          NotificationPlan.typeFromPayload(plan.payload);
      final String? id = NotificationPlan.idFromPayload(plan.payload);

      expect(type, NotificationPayloadType.medicationDose);
      expect(id, 'dose-1');
    });

    test('plan 与 feeding 同样往返', () {
      const String planPayload = 'plan:p1:1000';
      expect(NotificationPlan.typeFromPayload(planPayload),
          NotificationPayloadType.plan);
      expect(NotificationPlan.idFromPayload(planPayload), 'p1:1000');

      const String feedPayload = 'feeding:feed-pet-1-2';
      expect(NotificationPlan.typeFromPayload(feedPayload),
          NotificationPayloadType.feeding);
      expect(NotificationPlan.idFromPayload(feedPayload), 'feed-pet-1-2');
    });

    test('非法 payload 返回 null，点击链路据此静默忽略', () {
      expect(NotificationPlan.typeFromPayload(null), isNull);
      expect(NotificationPlan.typeFromPayload(''), isNull);
      expect(NotificationPlan.typeFromPayload('unknown:id-1'), isNull);
      expect(NotificationPlan.typeFromPayload('medicationDose'), isNull);
      expect(NotificationPlan.idFromPayload('medicationDose'), isNull);
    });
  });

  group('NotificationStatus.timezoneFallback', () {
    test('默认 false，unknown() 也是 false', () {
      expect(const NotificationStatus(permissionGranted: false, exactAlarmGranted: false, inAppFallback: true).timezoneFallback, isFalse);
      expect(NotificationStatus.unknown().timezoneFallback, isFalse);
    });

    test('copyWith 可以单独改时区兜底位，不影响其它字段', () {
      const NotificationStatus base = NotificationStatus(
        permissionGranted: true,
        exactAlarmGranted: true,
        inAppFallback: false,
      );
      final NotificationStatus fallback = base.copyWith(timezoneFallback: true);

      expect(fallback.timezoneFallback, isTrue);
      expect(fallback.permissionGranted, isTrue);
      expect(fallback.exactAlarmGranted, isTrue);
      expect(fallback.inAppFallback, isFalse);
    });

    test('== 参与相等判断', () {
      const NotificationStatus a = NotificationStatus(permissionGranted: true, exactAlarmGranted: true, inAppFallback: false, timezoneFallback: false);
      const NotificationStatus b = NotificationStatus(permissionGranted: true, exactAlarmGranted: true, inAppFallback: false, timezoneFallback: true);
      expect(a, isNot(equals(b)));
      expect(a, const NotificationStatus(permissionGranted: true, exactAlarmGranted: true, inAppFallback: false));
    });
  });

  group('设置页时区兜底提示', () {
    testWidgets('timezoneFallback=true 时状态行出现「时区未知，按 UTC 处理」', (
      WidgetTester tester,
    ) async {
      final FakeNotificationService service = FakeNotificationService();
      await pumpPage(
        tester,
        service: service,
        status: const NotificationStatus(
          permissionGranted: true,
          exactAlarmGranted: true,
          inAppFallback: false,
          timezoneFallback: true,
        ),
      );

      expect(find.textContaining('时区未知，按 UTC 处理'), findsOneWidget);
    });

    testWidgets('timezoneFallback=false 时没有这句提示', (WidgetTester tester) async {
      final FakeNotificationService service = FakeNotificationService();
      await pumpPage(
        tester,
        service: service,
        status: const NotificationStatus(
          permissionGranted: true,
          exactAlarmGranted: true,
          inAppFallback: false,
        ),
      );

      expect(find.textContaining('时区未知'), findsNothing);
    });
  });
}
