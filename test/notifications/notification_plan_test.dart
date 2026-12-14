import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/notifications/domain/notification_plan.dart';

/// 通知模型：幂等 id 稳定性、payload 编解码、值相等。
/// 这里不碰插件也不碰数据库。
void main() {
  NotificationPlan make({
    String id = 'dose:abc',
    DateTime? at,
    NotificationPayloadType type = NotificationPayloadType.medicationDose,
    String payloadId = 'abc',
    String? petId = 'pet-1',
    String title = '小橘 · 该吃药了',
    String body = '头孢　到点提醒，请在用药页记录。',
  }) {
    return NotificationPlan(
      id: id,
      title: title,
      body: body,
      scheduledAt: at ?? DateTime(2026, 3, 1, 8, 30),
      payloadType: type,
      payloadId: payloadId,
      petId: petId,
    );
  }

  group('stableNotificationId', () {
    test('同一业务 id 任何一次调用都得到同一个值', () {
      final int a = stableNotificationId('dose:abc');
      final int b = stableNotificationId('dose:abc');
      expect(a, b);
    });

    test('非负且在 32 位有符号正数范围内', () {
      for (final String id in <String>[
        'dose:abc',
        'plan:xyz',
        '喂食:小橘:2026-03-01-8',
        '',
        'a',
      ]) {
        final int value = stableNotificationId(id);
        expect(value, greaterThanOrEqualTo(0), reason: 'id=$id');
        expect(value, lessThanOrEqualTo(0x7fffffff), reason: 'id=$id');
      }
    });

    test('不同业务 id 落到不同值是绝大多数情况（抽 200 条看碰撞）', () {
      final Set<int> ids = <int>{
        for (int i = 0; i < 200; i++) stableNotificationId('dose:$i'),
      };
      expect(ids.length, 200);
    });

    test('前缀只差一个字符也会分开', () {
      expect(
        stableNotificationId('dose:1') == stableNotificationId('dose:2'),
        isFalse,
      );
    });

    test('顺序敏感：ab 与 ba 不同值', () {
      expect(stableNotificationId('ab') == stableNotificationId('ba'), isFalse);
    });

    test('中文 id 也稳定（走高位字节分支）', () {
      const String id = '喂食:小橘:2026-03-01-8';
      expect(stableNotificationId(id), stableNotificationId(id));
      expect(stableNotificationId(id) == stableNotificationId('喂食:小橘:2026-03-02-8'), isFalse);
    });
  });

  group('NotificationPlan.notificationId', () {
    test('同一 id 的两条计划通知 id 相同（重复调度只覆盖不叠加）', () {
      final NotificationPlan a = make(at: DateTime(2026, 3, 1, 8));
      final NotificationPlan b = make(at: DateTime(2026, 3, 1, 20));
      expect(a.notificationId, b.notificationId);
      expect(a.notificationId, stableNotificationId('dose:abc'));
    });

    test('不同业务对象得到不同通知 id', () {
      expect(make().notificationId == make(id: 'dose:other').notificationId, isFalse);
    });
  });

  group('payload 编解码', () {
    test('payload 形如 type:id', () {
      expect(make().payload, 'medicationDose:abc');
      expect(
        make(type: NotificationPayloadType.plan, payloadId: 'p9').payload,
        'plan:p9',
      );
      expect(
        make(type: NotificationPayloadType.feeding, payloadId: 'f3').payload,
        'feeding:f3',
      );
    });

    test('typeFromPayload 能还原三种类型', () {
      expect(
        NotificationPlan.typeFromPayload('medicationDose:abc'),
        NotificationPayloadType.medicationDose,
      );
      expect(
        NotificationPlan.typeFromPayload('plan:abc'),
        NotificationPayloadType.plan,
      );
      expect(
        NotificationPlan.typeFromPayload('feeding:abc'),
        NotificationPayloadType.feeding,
      );
    });

    test('idFromPayload 能还原业务 id', () {
      expect(NotificationPlan.idFromPayload('medicationDose:dose-1'), 'dose-1');
      expect(NotificationPlan.idFromPayload('plan:p-1'), 'p-1');
    });

    test('payload 里的冒号后面整体都是 id', () {
      expect(
        NotificationPlan.idFromPayload('plan:a:b:c'),
        'a:b:c',
      );
    });

    test('坏 payload 一律返回 null，不抛', () {
      for (final String? bad in <String?>[
        null,
        '',
        'nocolon',
        ':headless',
        'plan:',
      ]) {
        expect(NotificationPlan.idFromPayload(bad), isNull, reason: 'id=$bad');
      }
      for (final String? bad in <String?>[
        null,
        '',
        'nocolon',
        ':headless',
        'unknownType:x',
      ]) {
        expect(NotificationPlan.typeFromPayload(bad), isNull, reason: 'type=$bad');
      }
    });

    test('未知类型仍然能取出业务 id（id 解析与类型校验解耦）', () {
      // 将来加新 payload 类型时，旧版本 App 仍能拿到 id 做降级跳转。
      expect(NotificationPlan.idFromPayload('unknownType:x'), 'x');
      expect(NotificationPlan.typeFromPayload('unknownType:x'), isNull);
    });

    test('payload 往返一致', () {
      for (final NotificationPayloadType type in NotificationPayloadType.values) {
        final NotificationPlan plan =
            make(type: type, payloadId: 'id-42', id: 'x');
        expect(NotificationPlan.typeFromPayload(plan.payload), type);
        expect(NotificationPlan.idFromPayload(plan.payload), 'id-42');
      }
    });
  });

  group('copyWith', () {
    test('只改时间，其他字段保持', () {
      final NotificationPlan base = make();
      final NotificationPlan moved =
          base.copyWith(scheduledAt: DateTime(2026, 3, 2, 7));
      expect(moved.scheduledAt, DateTime(2026, 3, 2, 7));
      expect(moved.id, base.id);
      expect(moved.title, base.title);
      expect(moved.body, base.body);
      expect(moved.payloadType, base.payloadType);
      expect(moved.payloadId, base.payloadId);
      expect(moved.petId, base.petId);
      // 业务 id 不变 → 通知 id 也不变，顺延不会产生第二条通知。
      expect(moved.notificationId, base.notificationId);
    });

    test('不传参数时等价于原对象', () {
      final NotificationPlan base = make();
      expect(base.copyWith(), base);
    });
  });

  group('值相等', () {
    test('字段全等时相等且 hashCode 一致', () {
      final NotificationPlan a = make();
      final NotificationPlan b = make();
      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('任一字段不同就不相等', () {
      final NotificationPlan a = make();
      expect(a == make(title: 'x'), isFalse);
      expect(a == make(id: 'dose:other'), isFalse);
      expect(a == make(petId: 'pet-2'), isFalse);
      expect(a == make(at: DateTime(2026, 3, 1, 9)), isFalse);
    });

    test('toString 带上 id 与时间，便于日志排查', () {
      final String text = make().toString();
      expect(text, contains('dose:abc'));
      expect(text, contains('medicationDose'));
    });
  });
}
