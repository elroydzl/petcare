import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/reminders/presentation/reminder_page.dart';
import 'package:petcare/providers.dart';

/// FUT-004：一天多个提醒时刻 —— 界面这一侧的护栏。
///
/// 方案里被产品/设计反复确认过的五条口径，这里每条至少钉一个用例，
/// 因为「提醒」这类功能的错法都不是崩溃，而是**静默少响 / 多响**：
/// 少响用户以为忘记、多响用户会关掉整个提醒。
///
/// 覆盖面：
///   U1 不做日级入口 —— 页面上根本没有「每天提醒一次」这种东西
///   U2/U3 手输：逐个加时刻、能一个个删、唯一一行不给删
///   U4 间隔按钮：+/- 步进 0.5h，点「生成」按锚点铺开当天各格
///   U5 间隔手输：0.9 这种一位小数收下，12.1 拒掉并回退
///   U6 新建存盘：预览里的时刻原样落到 plans.times_of_day_json
///   U7 编辑：卡片「改」进得去、字段回填、改完写回同一行
void main() {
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
    String title = '甲亢药',
    required DateTime dueAt,
    String? repeatRule = 'daily',
    List<int> timesOfDay = const <int>[],
  }) async {
    final int at = DateTime.now().millisecondsSinceEpoch;
    final String id = 'plan-${title.hashCode}';
    await db.into(db.plans).insert(
          PlansCompanion.insert(
            id: id,
            petId: 'pet-1',
            kind: 'medication',
            title: title,
            nextDueAt: dueAt.millisecondsSinceEpoch,
            repeatRule: Value<String?>(repeatRule),
            timesOfDayJson: Value<String?>(
              timesOfDay.isEmpty ? null : '[${timesOfDay.join(',')}]',
            ),
            createdAt: at,
            updatedAt: at,
          ),
        );
    return id;
  }

  /// 画布给足高度：新建页现在多了一整块「一天里提醒几次」，
  /// 默认 800x600 会把保存按钮挤出屏幕，`tap` 直接打空。
  Future<void> pumpPage(WidgetTester tester, AppDatabase db) async {
    tester.view.physicalSize = const Size(1740, 4200);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: const MaterialApp(home: ReminderPage()),
      ),
    );
    await settle(tester);
  }

  /// 从提醒页走到「新建提醒」表单。单宠物时跳过选宠面板。
  Future<void> openCreate(WidgetTester tester) async {
    await tester.tap(find.byType(FloatingActionButton));
    await settle(tester);
    expect(find.text('新建提醒'), findsOneWidget,
        reason: '前提不成立：没进到新建提醒页');
  }

  /// 从卡片进编辑：点卡片本身打开动作菜单，再选「编辑」。
  ///
  /// 不用卡片右侧那个按钮：今天的计划是「完成」（FilledButton），
  /// 非今天的才是「改」（OutlinedButton），按文案定位会随日期飘。
  Future<void> openEdit(WidgetTester tester, {String title = '甲亢药'}) async {
    await tester.tap(find.text(title).first);
    await settle(tester);
    await tester.tap(find.text('编辑'));
    await settle(tester);
    expect(find.text('编辑提醒'), findsOneWidget,
        reason: '前提不成立：没进到编辑提醒页');
  }

  DateTime todayAt(int hour, [int minute = 0]) {
    final DateTime now = DateTime.now();
    return DateTime(now.year, now.month, now.day, hour, minute);
  }

  String hhmm(int minute) =>
      '${(minute ~/ 60).toString().padLeft(2, '0')}:'
      '${(minute % 60).toString().padLeft(2, '0')}';

  /// 预览区里的删除按钮（按 key 定位，避开 AppBar 的关闭按钮）。
  Finder removeButtons() => find.byWidgetPredicate(
        (Widget w) =>
            w is IconButton &&
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('day-time-remove-'),
      );

  Finder intervalField() =>
      find.byKey(const ValueKey<String>('day-time-interval'));

  String intervalText(WidgetTester tester) =>
      tester.widget<TextField>(intervalField()).controller!.text;

  /// 预览区里是否存在某个时刻那一行。
  ///
  /// 不用 `find.text('09:00')`：底层被路由盖住的卡片副标题里也可能出现同一个
  /// 时刻串（Finder 会遍历整棵树），断言会莫名其妙 findsNWidgets(2)。
  /// 删除按钮的 key 只存在于预览行上，用它判断「这一行在不在」最准。
  void expectRow(int minute) {
    expect(find.byKey(ValueKey<String>('day-time-remove-$minute')),
        findsOneWidget,
        reason: '预览里该有 ${hhmm(minute)} 这一行');
  }

  void expectNoRow(int minute) {
    expect(find.byKey(ValueKey<String>('day-time-remove-$minute')), findsNothing,
        reason: '预览里不该有 ${hhmm(minute)} 这一行');
  }

  /// 新建表单的默认锚点：`_due = now + 1 天`，时分就是「此刻」。
  /// 新建时预览里那一行就是它，测试要按实算，不能假设 09:00。
  int defaultAnchorMinute() {
    final DateTime now = DateTime.now();
    return now.hour * 60 + now.minute;
  }

  testWidgets('U1 不做日级提醒入口：没有「每天提醒一次」这类开关',
      (WidgetTester tester) async {
    final AppDatabase db = (await tester.runAsync(openDb))!;
    addTearDown(db.close);
    await tester.runAsync(() async {
      await seedPet(db);
      await seedPlan(db, dueAt: todayAt(20));
    });

    await pumpPage(tester, db);
    await openCreate(tester);

    // 区块在。
    expect(find.text('一天里提醒几次'), findsOneWidget);
    // 日级入口不在 —— 这是 Sophia 明确否掉的那一版。
    expect(find.text('每天提醒一次'), findsNothing);
    expect(find.byType(Switch), findsNothing,
        reason: '日级提醒入口会以开关形式出现；本卡明确不做');
    expect(find.text('每天固定时间'), findsNothing);
    // 一天多次的两个入口加起来：手输 + 间隔。
    expect(find.text('加一个时间'), findsOneWidget);
    expect(find.widgetWithText(TextButton, '生成'), findsOneWidget);
    expect(intervalField(), findsOneWidget);
  });

  testWidgets('U2/U3 手输：逐个加时刻、能一个个删、唯一一行不给删',
      (WidgetTester tester) async {
    final AppDatabase db = (await tester.runAsync(openDb))!;
    addTearDown(db.close);
    await tester.runAsync(() async {
      await seedPet(db);
      await seedPlan(db, dueAt: todayAt(20));
    });

    await pumpPage(tester, db);
    await openCreate(tester);

    // 新建时还没配多时刻：预览里只有一行，就是日期卡上的时分，标着「第一个」。
    final String firstLabel = hhmm(defaultAnchorMinute());
    expect(find.text('第一个'), findsOneWidget);
    expect(removeButtons(), findsOneWidget);
    expect(tester.widget<IconButton>(removeButtons()).onPressed, isNull,
        reason: '只剩一行时删除按钮必须 disabled：删到零行会静默退化成旧时分');
    expectRow(defaultAnchorMinute());

    // 点「加一个时间」→ TimePicker 默认落在「上一行 + 1 小时」，直接确定。
    await tester.tap(find.text('加一个时间'));
    await settle(tester);
    expect(find.byType(TimePickerDialog), findsOneWidget);
    await tester.tap(find.text('OK'));
    await settle(tester);

    // 现在两行，删除按钮都能点了。
    expect(find.text('第一个'), findsOneWidget);
    expect(removeButtons(), findsNWidgets(2));
    expect(
      tester
          .widgetList<IconButton>(removeButtons())
          .every((IconButton b) => b.onPressed != null),
      isTrue,
      reason: '两行时每一行都该能删',
    );
    expect(find.text(firstLabel), findsOneWidget, reason: '删之前第一行不该被动过');

    // 删掉第二行 → 回到一行、且第一行还是原来那个时刻。
    await tester.tap(removeButtons().last);
    await settle(tester);
    expect(removeButtons(), findsOneWidget);
    expect(find.text(firstLabel), findsOneWidget);
  });

  testWidgets('U4 间隔按钮：+/- 步进 0.5h，点「生成」按第一个时刻铺开当天各格',
      (WidgetTester tester) async {
    final AppDatabase db = (await tester.runAsync(openDb))!;
    addTearDown(db.close);
    await tester.runAsync(() async {
      await seedPet(db);
      // 已经配好的 09:00 单点计划 —— 进编辑页锚点就确定是 09:00。
      await seedPlan(db, dueAt: todayAt(9), timesOfDay: <int>[540]);
    });

    await pumpPage(tester, db);
    await openEdit(tester);

    expectRow(540);

    // 间隔默认 8 小时；点一次「+」变 8.5，再点一次回到 8。
    final Finder plus = find.byTooltip('增加 0.5 小时');
    final Finder minus = find.byTooltip('减少 0.5 小时');
    expect(plus, findsOneWidget);
    expect(minus, findsOneWidget);
    expect(intervalText(tester), '8');

    await tester.tap(plus);
    await settle(tester);
    expect(intervalText(tester), '8.5', reason: '+ 一次是 0.5，不是 1');
    await tester.tap(minus);
    await settle(tester);
    expect(intervalText(tester), '8');

    // 生成：09:00 起每 8 小时 → 09:00 与 17:00，第三个点 25:00 不生成。
    await tester.tap(find.widgetWithText(TextButton, '生成'));
    await settle(tester);
    expectRow(540);
    expectRow(1020);
    expectNoRow(60);
    expect(removeButtons(), findsNWidgets(2));
  });

  testWidgets('U5 间隔手输：0.9 收下，12.1 拒掉并回退到上一个合法值',
      (WidgetTester tester) async {
    final AppDatabase db = (await tester.runAsync(openDb))!;
    addTearDown(db.close);
    await tester.runAsync(() async {
      await seedPet(db);
      await seedPlan(db, dueAt: todayAt(9), timesOfDay: <int>[540]);
    });

    await pumpPage(tester, db);
    await openCreate(tester);

    expect(intervalField(), findsOneWidget);

    // 一位小数：合法。
    await tester.enterText(intervalField(), '0.9');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(intervalText(tester), '0.9');

    // 超过 12：拒掉，输入框回到上一个合法值，并给一句人话。
    await tester.enterText(intervalField(), '12.1');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(intervalText(tester), '0.9',
        reason: '12.1 超上限，拒掉后要回退到上一个合法值');
    expect(find.textContaining('0.5 到 12 小时'), findsOneWidget);
  });

  testWidgets('U6 新建存盘：预览里的时刻原样落库、dueAt 锚到第一格',
      (WidgetTester tester) async {
    final AppDatabase db = (await tester.runAsync(openDb))!;
    addTearDown(db.close);
    await tester.runAsync(() async {
      await seedPet(db);
      // 占位计划，只为让 FAB 出现；标题刻意与下面新建的不同，
      // 否则 U6 按标题查库会查到两行。
      await seedPlan(db, title: '占位', dueAt: todayAt(20));
    });

    await pumpPage(tester, db);
    await openCreate(tester);

    await tester.enterText(find.byType(TextField).first, '甲亢药');
    await settle(tester);

    // 锚点 = 新建页那一行（此刻的时分），+8 小时；越 24:00 的点不生成。
    final int anchor = defaultAnchorMinute();
    final List<int> expected = <int>[
      anchor,
      if (anchor + 480 < 1440) anchor + 480,
    ];
    await tester.tap(find.widgetWithText(TextButton, '生成'));
    await settle(tester);
    if (expected.length > 1) {
      expectRow(expected[1]);
      expect(removeButtons(), findsNWidgets(2));
    } else {
      expect(removeButtons(), findsOneWidget);
    }

    // 新建默认是「只这一次」，这里要的是每天的多个时刻，先把重复切成「每天」。
    await tester.tap(find.text('每天'));
    await settle(tester);

    await tester.tap(find.widgetWithText(FilledButton, '保存提醒'));
    await settle(tester);

    final QueryRow row = (await tester.runAsync(
      () => db
          .customSelect(
              "SELECT times_of_day_json, next_due_at, repeat_rule FROM plans "
              "WHERE title='甲亢药'")
          .getSingle(),
    ))!;
    expect(row.data['times_of_day_json'], '[${expected.join(',')}]',
        reason: '界面上看到几个点，库里就该是那几个点，顺序按分钟升序');
    expect(row.data['repeat_rule'], 'daily');
    final DateTime due = DateTime.fromMillisecondsSinceEpoch(
        (row.data['next_due_at'] as num).toInt());
    expect(due.hour, expected.first ~/ 60);
    expect(due.minute, expected.first % 60,
        reason: 'next_due_at 必须锚到第一个时刻，否则列表写 X 点、通知在 Y 点响');
    expect(due.isAfter(DateTime.now()), isTrue);
  });

  testWidgets('U7 编辑：卡片「改」进得去、字段回填、改完写回同一行',
      (WidgetTester tester) async {
    final AppDatabase db = (await tester.runAsync(openDb))!;
    addTearDown(db.close);
    late String planId;
    await tester.runAsync(() async {
      await seedPet(db);
      planId = await seedPlan(
        db,
        title: '甲亢药',
        dueAt: todayAt(8),
        timesOfDay: <int>[480, 960],
      );
    });

    await pumpPage(tester, db);

    // 卡片副标题里应该已经能看到两个时刻（否则用户不知道这计划一天两次）。
    expect(find.textContaining('08:00 / 16:00'), findsOneWidget);

    await openEdit(tester);

    // 回填：标题、两个时刻都在。
    expect(find.widgetWithText(TextField, '甲亢药'), findsOneWidget);
    expectRow(480);
    expectRow(960);
    expect(find.text('第一个'), findsOneWidget);

    // 改标题后保存。
    await tester.enterText(
        find.widgetWithText(TextField, '甲亢药'), '甲亢药（加量）');
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, '保存修改'));
    await settle(tester);

    // 库里仍然是同一行、时刻没丢、标题更新了。
    final List<QueryRow> rows = (await tester.runAsync(
      () => db
          .customSelect(
              'SELECT id, title, times_of_day_json FROM plans WHERE deleted_at IS NULL')
          .get(),
    ))!;
    expect(rows.length, 1, reason: '编辑不许新增一行计划');
    expect(rows.single.data['id'], planId);
    expect(rows.single.data['title'], '甲亢药（加量）');
    expect(rows.single.data['times_of_day_json'], '[480,960]');
  });
}
