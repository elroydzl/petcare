import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/reminders/presentation/reminder_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 弹层静默关闭丢输入 · B 档（卡 `e0ac4dda`）
///
/// 只有 B3 / B4 两处被裁定要拦，其余 7 处 B 档保持原样（见
/// `ai-team/runs/20261113-1930-plat01-qa/e0ac4dda-card-draft.md` §B）。
///
/// - B3 `reminder_page.dart` 多宠物「给谁排计划」：新建计划流程的第一步。
/// - B4 同文件提醒条目菜单：**选完立即写库**，误触没有二次确认。
///
/// 写法沿用 `sheet_close_guard_test.dart`：不用 `pumpAndSettle`；系统返回键走
/// 真实平台消息（`flutter/navigation` + `popRoute`），不直接调 `Navigator.pop`。
void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.memory();
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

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

  Future<void> seedSpecies() async {
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            weightUnit: const Value('kg'),
            dailyMetricsJson: '["weight"]',
            careTemplatesJson: const Value('[]'),
            referenceCardsJson: const Value('[]'),
            extraFieldsSchemaJson: const Value('{}'),
          ),
        );
  }

  Future<void> seedPet(String id, String name) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: id,
            name: name,
            species: 'cat',
            createdAt: now,
            updatedAt: now,
          ),
        );
  }

  Future<String> seedPlan({
    required String title,
    required DateTime dueAt,
    String repeatRule = 'every:30d',
    String kind = 'vaccine',
    String petId = 'pet-1',
  }) async {
    final int at = DateTime.now().millisecondsSinceEpoch;
    final String id = 'plan-$title';
    await db.into(db.plans).insert(
          PlansCompanion.insert(
            id: id,
            petId: petId,
            kind: kind,
            title: title,
            nextDueAt: dueAt.millisecondsSinceEpoch,
            repeatRule: Value<String?>(repeatRule),
            createdAt: at,
            updatedAt: at,
          ),
        );
    return id;
  }

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(theme: buildAppTheme(), home: const ReminderPage()),
      ),
    );
    await settle(tester);
  }

  // ══════════════════════════════════════════════════════════════════
  // B3 多宠物「给谁排计划」—— 新建计划的第一步
  // ══════════════════════════════════════════════════════════════════
  group('B3 给谁排计划', () {
    /// 两只宠物才会弹这一步（单宠物直接跳过）。
    /// 没有任何计划时 FAB 不出现，走空态的「新建一个计划」主按钮。
    Future<void> openPicker(WidgetTester tester) async {
      await seedSpecies();
      await seedPet('pet-1', '乔治');
      await seedPet('pet-2', '豆豆');
      await pumpPage(tester);
      await tester.tap(find.text('新建一个计划'));
      await settle(tester);
    }

    testWidgets('B3 点遮罩关不掉，面板还在', (WidgetTester tester) async {
      await openPicker(tester);
      expect(find.text('给谁排计划'), findsOneWidget);

      await tester.tapAt(const Offset(20, 20));
      await settle(tester);

      expect(find.text('给谁排计划'), findsOneWidget,
          reason: 'B3 点遮罩静默关掉了新建计划的入口');
    });

    testWidgets('B3 下滑关不掉，面板还在', (WidgetTester tester) async {
      await openPicker(tester);

      await tester.drag(find.byType(BottomSheet), const Offset(0, 400));
      await settle(tester);

      expect(find.text('给谁排计划'), findsOneWidget,
          reason: 'B3 下滑静默关掉了新建计划的入口');
    });

    testWidgets('B3 系统返回键关不掉，面板还在', (WidgetTester tester) async {
      await openPicker(tester);

      await pressSystemBack(tester);

      expect(find.text('给谁排计划'), findsOneWidget,
          reason: 'B3 返回键静默关掉了新建计划的入口');
    });

    testWidgets('B3 点「不用了」能正常退出', (WidgetTester tester) async {
      await openPicker(tester);

      await tester.tap(find.text('不用了'));
      await settle(tester);

      expect(find.text('给谁排计划'), findsNothing, reason: 'B3 没有退出路径，被关死');
      expect(find.text('新建一个计划'), findsWidgets);
    });

    testWidgets('B3 选宠物后照旧进下一步', (WidgetTester tester) async {
      await openPicker(tester);

      await tester.tap(find.text('豆豆'));
      await settle(tester);

      expect(find.text('给谁排计划'), findsNothing);
      expect(find.text('新建提醒'), findsOneWidget, reason: 'B3 选完进不了表单');
    });
  });

  // ══════════════════════════════════════════════════════════════════
  // B4 提醒条目菜单 —— 选完立即写库
  // ══════════════════════════════════════════════════════════════════
  group('B4 提醒条目菜单', () {
    Future<String> openMenu(WidgetTester tester) async {
      await seedSpecies();
      await seedPet('pet-1', '乔治');
      final String id = await seedPlan(
        title: '外驱',
        dueAt: DateTime.now().add(const Duration(hours: 2)),
        kind: 'deworm',
      );
      await pumpPage(tester);
      await tester.tap(find.text('外驱'));
      await settle(tester);
      expect(find.text('停止这条提醒'), findsOneWidget);
      return id;
    }

    testWidgets('B4 点遮罩关不掉，菜单还在', (WidgetTester tester) async {
      await openMenu(tester);

      await tester.tapAt(const Offset(20, 20));
      await settle(tester);

      expect(find.text('停止这条提醒'), findsOneWidget,
          reason: 'B4 点遮罩静默关掉了菜单（菜单里每个动作都会写库，'
              '用户会以为没点到、然后重复点）');
    });

    testWidgets('B4 下滑关不掉，菜单还在', (WidgetTester tester) async {
      await openMenu(tester);

      await tester.drag(find.byType(BottomSheet), const Offset(0, 400));
      await settle(tester);

      expect(find.text('停止这条提醒'), findsOneWidget,
          reason: 'B4 下滑静默关掉了菜单');
    });

    testWidgets('B4 系统返回键关不掉，菜单还在', (WidgetTester tester) async {
      await openMenu(tester);

      await pressSystemBack(tester);

      expect(find.text('停止这条提醒'), findsOneWidget,
          reason: 'B4 返回键静默关掉了菜单');
    });

    testWidgets('B4 关不掉也必须能取消，且不写库', (WidgetTester tester) async {
      final String id = await openMenu(tester);

      await tester.tap(find.text('取消').last);
      await settle(tester);

      expect(find.text('停止这条提醒'), findsNothing, reason: 'B4 没有退出路径');
      final Plan plan = await (db.select(db.plans)
            ..where(($PlansTable t) => t.id.equals(id)))
          .getSingle();
      expect(plan.enabled, isTrue, reason: 'B4 取消不该停用计划');
      expect(plan.deletedAt, isNull);
    });

    testWidgets('B4 原操作不受影响：点「完成这一次」照旧落库', (WidgetTester tester) async {
      final String id = await openMenu(tester);

      await tester.tap(find.text('完成这一次'));
      await settle(tester);

      final List<PlanLog> logs = await db.select(db.planLogs).get();
      expect(logs.length, 1, reason: 'B4 加了守卫之后原操作走不通了');
      expect(logs.single.planId, id);
      expect(logs.single.action, 'done');
    });
  });
}
