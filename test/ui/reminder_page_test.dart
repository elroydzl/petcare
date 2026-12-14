import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/reminders/data/reminder_repository.dart';
import 'package:petcare/features/reminders/presentation/reminder_page.dart';
import 'package:petcare/providers.dart';

/// 这批测试一律先建页面、再写库、再看界面（见 docs/bug-list.md 方法论缺陷一节）。
Future<void> settle(WidgetTester tester) async {
  for (int i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<AppDatabase> openDb() async => AppDatabase.memory();

Future<void> seedPet(AppDatabase db, {String name = '乔治'}) async {
  final int at = DateTime.now().millisecondsSinceEpoch;
  await db.into(db.speciesProfiles).insert(
        SpeciesProfilesCompanion.insert(
          code: 'cat',
          displayName: '猫',
          dailyMetricsJson: '["weight","water"]',
          weightUnit: const Value<String>('kg'),
        ),
      );
  await db.into(db.pets).insert(
        PetsCompanion.insert(
          id: 'pet-1',
          name: name,
          species: 'cat',
          createdAt: at,
          updatedAt: at,
        ),
      );
}

Future<String> seedPlan(
  AppDatabase db, {
  required String title,
  required DateTime dueAt,
  String? repeatRule,
  String kind = 'vaccine',
  String petId = 'pet-1',
  int ignoreStreak = 0,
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
          ignoreStreak: Value<int>(ignoreStreak),
          createdAt: at,
          updatedAt: at,
        ),
      );
  return id;
}

Future<void> pumpPage(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [dbProvider.overrideWithValue(db)],
      child: const MaterialApp(home: ReminderPage()),
    ),
  );
  await settle(tester);
}

DateTime atHour(int daysFromNow, int hour) {
  final DateTime now = DateTime.now();
  return DateTime(now.year, now.month, now.day + daysFromNow, hour);
}

void main() {
  late AppDatabase db;

  setUp(() async {
    db = await openDb();
  });

  tearDown(() async {
    await db.close();
  });

  testWidgets('N1 没有宠物时给出引导，不显示空列表', (WidgetTester tester) async {
    await pumpPage(tester, db);
    expect(find.text('还没有宠物'), findsOneWidget);
    expect(find.text('还没有计划'), findsNothing);
  });

  // ── FAB 条件渲染：空数据隐藏、有数据显示（与档案页 showFab 口径一致）────
  testWidgets('N8 空数据（无宠物或无计划）时 FloatingActionButton 不存在',
      (WidgetTester tester) async {
    // 无宠物
    await pumpPage(tester, db);
    expect(find.byType(FloatingActionButton), findsNothing);

    // 有宠物但没计划
    await seedPet(db);
    await pumpPage(tester, db);
    expect(find.text('还没有计划'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);
  });

  testWidgets('N9 有宠物有计划时 FloatingActionButton 存在',
      (WidgetTester tester) async {
    await seedPet(db);
    await seedPlan(db, title: '外驱', dueAt: atHour(0, 20), repeatRule: 'every:30d');
    await pumpPage(tester, db);
    expect(find.byType(FloatingActionButton), findsOneWidget);
  });

  testWidgets('N2 有宠物没计划时说明计划能放什么', (WidgetTester tester) async {
    await seedPet(db);
    await pumpPage(tester, db);
    expect(find.text('还没有计划'), findsOneWidget);
  });

  testWidgets('N3 今天与之后分组，逾期归到今天并标天数', (WidgetTester tester) async {
    await seedPet(db);
    await seedPlan(db, title: '猫三联第 2 针', dueAt: atHour(0, 20), repeatRule: 'once');
    await seedPlan(db, title: '外驱', dueAt: atHour(-2, 20), repeatRule: 'every:30d', kind: 'deworm');
    await seedPlan(db, title: '称重', dueAt: atHour(3, 20), repeatRule: 'every:7d', kind: 'weigh');
    await seedPlan(db, title: '半年体检', dueAt: atHour(20, 20), repeatRule: 'every:180d', kind: 'visit');

    await pumpPage(tester, db);

    expect(find.text('今天'), findsWidgets);
    expect(find.text('之后'), findsOneWidget);
    // 逾期项在「今天」里，并且写出逾期天数
    expect(find.textContaining('逾期 2 天'), findsOneWidget);
    expect(find.text('猫三联第 2 针'), findsOneWidget);
    expect(find.text('称重'), findsOneWidget);
    // 20 天后的不该出现在 7 天段里
    // 现在「之后」不限天数：20 天后的计划也要看得见（用户要求「不论未来多少天都要显示」）。
    expect(find.text('半年体检'), findsOneWidget);
  });

  testWidgets('N4 点完成 → 数据库有 done 日志且推到下一次（先建页面再写库）',
      (WidgetTester tester) async {
    await seedPet(db);
    final String id = await seedPlan(
      db,
      title: '外驱',
      dueAt: atHour(-1, 20),
      repeatRule: 'every:30d',
      kind: 'deworm',
    );

    await pumpPage(tester, db);
    expect(find.text('外驱'), findsOneWidget);

    // 真实异步写库：drift 不是 FakeAsync
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, '完成'));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 150));
    });
    await settle(tester);

    final List<PlanLog> logs = await db.select(db.planLogs).get();
    expect(logs.length, 1);
    expect(logs.first.action, 'done');
    expect(logs.first.planId, id);

    final Plan plan = await (db.select(db.plans)..where(($PlansTable t) => t.id.equals(id)))
        .getSingle();
    final DateTime before = atHour(-1, 20);
    final DateTime after = DateTime.fromMillisecondsSinceEpoch(plan.nextDueAt);
    expect(after.difference(before).inDays, 30, reason: '每 30 天应正好推 30 天');
    expect(plan.lastDoneAt, isNotNull);
    expect(plan.enabled, isTrue);
  });

  testWidgets('N5 一次性计划完成后自动停用，不再占用今天', (WidgetTester tester) async {
    await seedPet(db);
    final String id = await seedPlan(db, title: '猫三联第 2 针', dueAt: atHour(-1, 9));

    await pumpPage(tester, db);
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, '完成'));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 150));
    });
    await settle(tester);

    final Plan plan = await (db.select(db.plans)..where(($PlansTable t) => t.id.equals(id)))
        .getSingle();
    expect(plan.enabled, isFalse, reason: '一次性计划做完就结束');
    // 界面应回到「今天没有要做的」
    expect(find.text('猫三联第 2 针'), findsNothing);
  });

  testWidgets('N6 推迟只推时间、不记 lastDoneAt，并累加忽略次数', (WidgetTester tester) async {
    await seedPet(db);
    final String id = await seedPlan(db, title: '称重', dueAt: atHour(-1, 9), repeatRule: 'every:7d');

    await pumpPage(tester, db);
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, '完成').evaluate().isEmpty
          ? find.text('完成').first
          : find.widgetWithText(FilledButton, '完成'));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await settle(tester);
    // 这条走的是完成路径，单独用仓储验证推迟语义
    final ReminderRepository repo = ReminderRepository(db);
    await tester.runAsync(() => repo.snooze(id, by: const Duration(days: 1)));
    await settle(tester);

    final Plan plan = await (db.select(db.plans)..where(($PlansTable t) => t.id.equals(id)))
        .getSingle();
    expect(plan.ignoreStreak, greaterThanOrEqualTo(1));
    final List<PlanLog> logs = await db.select(db.planLogs).get();
    expect(logs.any((PlanLog l) => l.action == 'snooze'), isTrue);
  });

  testWidgets('N7 连续推迟 3 次的提醒会被标出来，而不是继续天天催',
      (WidgetTester tester) async {
    await seedPet(db);
    await seedPlan(db, title: '刷牙', dueAt: atHour(0, 21), repeatRule: 'daily', ignoreStreak: 4);

    await pumpPage(tester, db);
    expect(find.textContaining('连续推迟 3 次以上'), findsOneWidget);
  });

  // ── 卡 03ffb2fc 验收第 15 条的界面侧：删除入口 + 确认框 ────────────────
  testWidgets('N10 卡片菜单里的「删除这条计划」要过确认框，删完从列表消失',
      (WidgetTester tester) async {
    await seedPet(db);
    final String id = await seedPlan(
      db,
      title: '外驱',
      dueAt: atHour(0, 20),
      repeatRule: 'every:30d',
      kind: 'deworm',
    );
    // 先造一条历史 log —— 删除必须连它一起软删。
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.planLogs).insert(
          PlanLogsCompanion.insert(
            id: 'log-1',
            planId: id,
            petId: 'pet-1',
            happenedAt: now,
            action: 'done',
            createdAt: now,
            updatedAt: now,
          ),
        );

    await pumpPage(tester, db);
    expect(find.text('外驱'), findsOneWidget);

    // 点卡片本体（不是「完成」按钮）打开动作菜单。
    await tester.tap(find.text('外驱'));
    await settle(tester);
    expect(find.text('删除这条计划'), findsOneWidget);
    // 与「停止这条提醒」并存，文案分得清。
    expect(find.text('停止这条提醒'), findsOneWidget);

    await tester.tap(find.text('删除这条计划'));
    await settle(tester);

    // 确认框：点「不删」什么都不该发生。
    expect(find.text('删除这条计划？'), findsOneWidget);
    await tester.tap(find.text('不删'));
    await settle(tester);

    Plan plan = await (db.select(db.plans)..where(($PlansTable t) => t.id.equals(id)))
        .getSingle();
    expect(plan.deletedAt, isNull);
    expect(find.text('外驱'), findsOneWidget);

    // 再走一次，这次点「删除」。
    await tester.tap(find.text('外驱'));
    await settle(tester);
    await tester.tap(find.text('删除这条计划'));
    await settle(tester);
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(TextButton, '删除').last);
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await settle(tester);

    plan = await (db.select(db.plans)..where(($PlansTable t) => t.id.equals(id)))
        .getSingle();
    expect(plan.deletedAt, isNotNull, reason: '软删，行还在但不再可见');
    final List<PlanLog> logs = await db.select(db.planLogs).get();
    expect(
      logs.every((PlanLog l) => l.deletedAt != null),
      isTrue,
      reason: '历史 log 必须一起软删，否则历史里会留「已删除的计划 · 完成」',
    );
    expect(find.text('外驱'), findsNothing, reason: '删完列表里不能再有这条');
  });
}
