// e0ac4dda · 时间轴侧三处「弹层静默关闭丢输入」的守卫。
//
// 覆盖卡面验收清单里分给 timeline_page.dart 的三格：
//   A6 新增记录弹层 `_AddEventSheet`
//   A7 编辑记录弹层（同一个类，existing != null）
//   D4 改体重对话框 `_WeightEditDialog`（showDialog，不是 bottomSheet）
//
// 写法约定与 test/ui/form_back_guard_test.dart 一致：
// - 不用 pumpAndSettle，固定 10 × pump(60ms)；
// - 系统返回键走真实平台消息 `flutter/navigation` + `popRoute`
//   （handlePopRoute → didPopRoute → Navigator.maybePop），
//   直接调 Navigator.pop 会绕开 PopScope，测了等于没测；
// - 「有修改」一律靠 enterText 制造；
// - 画布拉到 580×3000 逻辑像素，否则表单弹层在 800×600 默认画布上会溢出报 RangeError。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/timeline/presentation/timeline_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

void main() {
  late AppDatabase db;
  late int at;

  setUp(() async {
    db = AppDatabase.memory();
    at = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.pets)
        .insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '乔治',
            species: 'cat',
            createdAt: at,
            updatedAt: at,
          ),
        );
    await db
        .into(db.weights)
        .insert(
          WeightsCompanion.insert(
            id: 'w-1',
            petId: 'pet-1',
            grams: 5100,
            measuredAt: at - 3 * 24 * 3600 * 1000,
            createdAt: at,
            updatedAt: at,
          ),
        );
    await db
        .into(db.healthEvents)
        .insert(
          HealthEventsCompanion.insert(
            id: 'ev-1',
            petId: 'pet-1',
            type: 'visit',
            title: '咳嗽加重 · 复诊',
            occurredAt: at - 5 * 24 * 3600 * 1000,
            createdAt: at,
            updatedAt: at,
          ),
        );
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// 把画布拉到手机长屏尺寸，否则弹层内容撑破 800×600 默认画布。
  void useTallCanvas(WidgetTester tester) {
    tester.view.physicalSize = const Size(1740, 9000);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  /// 系统返回键：和 Android 实体/虚拟返回键同一条通路。
  Future<void> pressSystemBack(WidgetTester tester) async {
    final ByteData message = const JSONMethodCodec().encodeMethodCall(
      const MethodCall('popRoute'),
    );
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/navigation',
      message,
      (ByteData? _) {},
    );
    await settle(tester);
  }

  /// 按顺序试同义文案点确认框里的按钮；一个都没有就 fail（说明框根本没出来）。
  Future<void> tapAnyText(
    WidgetTester tester,
    List<String> labels, {
    required String why,
  }) async {
    for (final String label in labels) {
      final Finder f = find.text(label);
      if (f.evaluate().isNotEmpty) {
        await tester.tap(f.first);
        await settle(tester);
        return;
      }
    }
    fail('$why：没找到任何一个可点的动作（试过 $labels）');
  }

  Future<void> pumpTimeline(WidgetTester tester) async {
    useTallCanvas(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const TimelinePage(petId: 'pet-1', petName: '乔治'),
        ),
      ),
    );
    await settle(tester);
  }

  group('A6 新增记录弹层 · 返回键', () {
    testWidgets('A6-S1 没改就按返回 → 直接关，不弹确认', (WidgetTester tester) async {
      await pumpTimeline(tester);
      await tester.tap(find.byTooltip('新增记录'));
      await settle(tester);
      expect(find.text('新增记录'), findsWidgets);

      await pressSystemBack(tester);

      expect(find.text('放弃修改？'), findsNothing, reason: '没改过不该问');
      expect(find.byKey(const Key('timeline-add-event-save')), findsNothing);
    });

    testWidgets('A6-S2 改了标题按返回 → 弹确认，弹层不消失', (
      WidgetTester tester,
    ) async {
      await pumpTimeline(tester);
      await tester.tap(find.byTooltip('新增记录'));
      await settle(tester);
      await tester.enterText(
        find.byKey(const Key('record-field-title')),
        '咳嗽加重',
      );
      await settle(tester);

      await pressSystemBack(tester);

      expect(
        find.text('放弃修改？'),
        findsOneWidget,
        reason: '改了内容按返回必须问一句（卡面核心格 2）',
      );
      expect(
        find.byKey(const Key('timeline-add-event-save')),
        findsOneWidget,
        reason: '确认框还没答，弹层不能被关掉',
      );
    });

    testWidgets('A6-S3 选「继续编辑」→ 弹层与已填内容都还在', (
      WidgetTester tester,
    ) async {
      await pumpTimeline(tester);
      await tester.tap(find.byTooltip('新增记录'));
      await settle(tester);
      await tester.enterText(
        find.byKey(const Key('record-field-title')),
        '咳嗽加重',
      );
      await settle(tester);
      await pressSystemBack(tester);

      await tapAnyText(
        tester,
        const <String>['继续编辑', '取消'],
        why: 'A6-S3',
      );

      expect(find.byKey(const Key('timeline-add-event-save')), findsOneWidget);
      expect(find.text('咳嗽加重'), findsOneWidget, reason: '刚敲的字被清掉了');
    });

    testWidgets('A6-S4 选「放弃修改」→ 弹层关掉', (WidgetTester tester) async {
      await pumpTimeline(tester);
      await tester.tap(find.byTooltip('新增记录'));
      await settle(tester);
      await tester.enterText(
        find.byKey(const Key('record-field-title')),
        '咳嗽加重',
      );
      await settle(tester);
      await pressSystemBack(tester);

      await tapAnyText(
        tester,
        const <String>['放弃修改', '放弃', '不保存'],
        why: 'A6-S4',
      );

      expect(find.byKey(const Key('timeline-add-event-save')), findsNothing);
    });

    testWidgets('A6-S5 改了又改回原值 → 视为没改，直接关', (
      WidgetTester tester,
    ) async {
      await pumpTimeline(tester);
      await tester.tap(find.byTooltip('新增记录'));
      await settle(tester);
      await tester.enterText(
        find.byKey(const Key('record-field-title')),
        '咳嗽加重',
      );
      await settle(tester);
      await tester.enterText(find.byKey(const Key('record-field-title')), '');
      await settle(tester);

      await pressSystemBack(tester);

      expect(
        find.text('放弃修改？'),
        findsNothing,
        reason: '快照语义：内容回到打开时的样子就不该拦（卡面「改回原值应放行」）',
      );
      expect(find.byKey(const Key('timeline-add-event-save')), findsNothing);
    });

    testWidgets('A6-S6 未修改点遮罩直接关闭，有修改点遮罩弹确认不丢数据', (
      WidgetTester tester,
    ) async {
      await pumpTimeline(tester);
      await tester.tap(find.byTooltip('新增记录'));
      await settle(tester);

      // 未填内容时，点顶部空白遮罩直接退出
      await tester.tapAt(const Offset(60, 60));
      await settle(tester);
      expect(find.byKey(const Key('timeline-add-event-save')), findsNothing);

      // 填了内容再点顶部遮罩，必须拦住弹确认
      await tester.tap(find.byTooltip('新增记录'));
      await settle(tester);
      await tester.enterText(
        find.byKey(const Key('record-field-title')),
        '咳嗽加重',
      );
      await settle(tester);
      await tester.tapAt(const Offset(60, 60));
      await settle(tester);
      expect(find.text('放弃修改？'), findsOneWidget);
      expect(find.byKey(const Key('timeline-add-event-save')), findsOneWidget);
    });

    testWidgets('A6-S7 下滑不会静默关掉弹层', (WidgetTester tester) async {
      await pumpTimeline(tester);
      await tester.tap(find.byTooltip('新增记录'));
      await settle(tester);

      await tester.drag(
        find.byType(BottomSheet),
        const Offset(0, 400),
      );
      await settle(tester);
      expect(find.byKey(const Key('timeline-add-event-save')), findsOneWidget);
    });

    testWidgets('A6-S8 标题行有「取消」，点了走同一套判定', (
      WidgetTester tester,
    ) async {
      await pumpTimeline(tester);
      await tester.tap(find.byTooltip('新增记录'));
      await settle(tester);

      expect(find.byKey(const Key('timeline-add-event-cancel')), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('record-field-title')),
        '咳嗽加重',
      );
      await settle(tester);
      await tester.tap(find.byKey(const Key('timeline-add-event-cancel')));
      await settle(tester);

      expect(
        find.text('放弃修改？'),
        findsOneWidget,
        reason: '「取消」也是退出路径，必须同样问一句',
      );
    });
  });

  group('A7 编辑记录弹层 · 返回键', () {
    Future<void> openEdit(WidgetTester tester) async {
      await tester.longPress(find.text('咳嗽加重 · 复诊'));
      await settle(tester);
      await tester.tap(find.text('改这条记录'));
      await settle(tester);
    }

    testWidgets('A7-S1 回填值没动就返回 → 直接关，不弹确认', (
      WidgetTester tester,
    ) async {
      await pumpTimeline(tester);
      await openEdit(tester);

      await pressSystemBack(tester);

      expect(
        find.text('放弃修改？'),
        findsNothing,
        reason: '编辑模式基线是回填值本身，没动过就不该拦',
      );
      expect(find.byKey(const Key('timeline-add-event-save')), findsNothing);
    });

    testWidgets('A7-S2 改了医院再返回 → 弹确认', (WidgetTester tester) async {
      await pumpTimeline(tester);
      await openEdit(tester);

      await tester.enterText(
        find.byKey(const Key('record-field-hospital')),
        '仁心动物医院',
      );
      await settle(tester);
      await pressSystemBack(tester);

      expect(find.text('放弃修改？'), findsOneWidget);
      expect(find.byKey(const Key('timeline-add-event-save')), findsOneWidget);
    });

    testWidgets('A7-S3 选「继续编辑」→ 改过的医院还在', (WidgetTester tester) async {
      await pumpTimeline(tester);
      await openEdit(tester);

      await tester.enterText(
        find.byKey(const Key('record-field-hospital')),
        '仁心动物医院',
      );
      await settle(tester);
      await pressSystemBack(tester);
      await tapAnyText(tester, const <String>['继续编辑', '取消'], why: 'A7-S3');

      expect(find.text('仁心动物医院'), findsOneWidget);
    });
  });

  group('D4 改体重对话框 · 返回键', () {
    /// 长按体重条目 → 菜单里「改体重」→ 打开 `_WeightEditDialog`。
    Future<void> openWeightDialog(WidgetTester tester) async {
      await tester.longPress(find.text('5.10 kg'));
      await settle(tester);
      final Finder edit = find.text('改体重');
      expect(edit, findsOneWidget, reason: '长按体重条目应给出「改体重」入口');
      await tester.tap(edit);
      await settle(tester);
      expect(
        find.byKey(const ValueKey('timeline-edit-weight-save')),
        findsOneWidget,
        reason: '改体重对话框应已打开',
      );
    }

    testWidgets('D4-S1 没改就按返回 → 直接关，不弹确认', (
      WidgetTester tester,
    ) async {
      await pumpTimeline(tester);
      await openWeightDialog(tester);

      await pressSystemBack(tester);

      expect(find.text('放弃修改？'), findsNothing, reason: '没改过不该问');
      expect(
        find.byKey(const ValueKey('timeline-edit-weight-save')),
        findsNothing,
      );
    });

    testWidgets('D4-S2 改了数字后按返回 → 弹确认，对话框不消失', (
      WidgetTester tester,
    ) async {
      await pumpTimeline(tester);
      await openWeightDialog(tester);

      await tester.enterText(find.byType(TextField).last, '6.2');
      await settle(tester);
      await pressSystemBack(tester);

      expect(find.text('放弃修改？'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('timeline-edit-weight-save')),
        findsOneWidget,
        reason: '确认框还没答，对话框不能被关掉',
      );
    });

    testWidgets('D4-S3 选「继续编辑」→ 对话框与刚敲的数字都还在', (
      WidgetTester tester,
    ) async {
      await pumpTimeline(tester);
      await openWeightDialog(tester);

      await tester.enterText(find.byType(TextField).last, '6.2');
      await settle(tester);
      await pressSystemBack(tester);
      await tapAnyText(tester, const <String>['继续编辑', '取消'], why: 'D4-S3');

      expect(
        find.byKey(const ValueKey('timeline-edit-weight-save')),
        findsOneWidget,
      );
      expect(find.text('6.2'), findsOneWidget, reason: '刚敲的数字被清掉了');
    });

    testWidgets('D4-S4 点遮罩不会关掉对话框', (WidgetTester tester) async {
      await pumpTimeline(tester);
      await openWeightDialog(tester);

      await tester.tapAt(const Offset(10, 10));
      await settle(tester);

      expect(
        find.byKey(const ValueKey('timeline-edit-weight-save')),
        findsOneWidget,
        reason: 'showDialog 的 barrierDismissible 也要关掉，否则点外面就丢输入',
      );
    });
  });
}
