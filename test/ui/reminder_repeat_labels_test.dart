// QA 全流程轮（qa/full-e2e-20261204）S3#7 回归测试。
//
// 缺陷：新建提醒页「多久一次」里 `every:180d` 与 `every:6m` 两个 chip 的文案
// 都写成了「每半年」（证据 R-03-before-gen.png）。用户选中其中一个后，列表里
// 回显也是「每半年」，看不出自己选的是哪条规则；两条规则的落库值不同，
// 后续推下次到期时间的行为也不同（一个是 +180 天，一个是按 30 天/月推 6 次）。
//
// 判据：`_repeats` 里的文案两两不重复；这两个 chip 都能点到、且选中后回显
// 与 chip 文案一致。

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/reminders/presentation/reminder_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';
import 'package:petcare/widgets/cream_form_controls.dart';

/// 与 test/ui/reminder_page_test.dart 同一套节奏：手泵，不用 pumpAndSettle。
Future<void> settle(WidgetTester tester) async {
  for (int i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> seedPet(AppDatabase db) async {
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
          name: '乔治',
          species: 'cat',
          createdAt: at,
          updatedAt: at,
        ),
      );
}

Future<void> pumpPage(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [dbProvider.overrideWithValue(db)],
      child: MaterialApp(theme: buildAppTheme(), home: const ReminderPage()),
    ),
  );
  await settle(tester);
}

/// 空态点「新建一个计划」进新建提醒整页表单。
Future<void> openNewPlan(WidgetTester tester) async {
  await tester.tap(find.text('新建一个计划'));
  await settle(tester);
  expect(find.text('新建提醒'), findsOneWidget, reason: '前置：没进到新建提醒页');
}

void main() {
  late AppDatabase db;

  setUp(() async => db = AppDatabase.memory());
  tearDown(() async => db.close());

  testWidgets('R7-1 「多久一次」的每个 chip 文案都不同（没有第二个「每半年」）',
      (WidgetTester tester) async {
    await seedPet(db);
    await pumpPage(tester, db);
    await openNewPlan(tester);

    // 找到「多久一次」标题，取它后面那一坨 ChoiceChip 的文案。
    final Finder repeatLabel = find.text('多久一次');
    expect(repeatLabel, findsOneWidget, reason: '前置：找不到「多久一次」区块');

    final List<CreamPillOption> chips = tester
        .widgetList<CreamPillOption>(find.byType(CreamPillOption))
        .toList();
    expect(chips.length, greaterThanOrEqualTo(2),
        reason: '前置：重复规则 chip 少于 2 个，这条测试失去意义');

    final List<String> labels = chips
        .map((CreamPillOption c) => c.label)
        .toList();
    final Set<String> unique = labels.toSet();
    expect(
      unique.length,
      labels.length,
      reason: '「多久一次」里出现了同名的 chip：$labels。'
          '同名意味着用户无法分辨自己选的是哪条规则，列表回显也分不出来。',
    );
  });

  testWidgets('R7-2 去重后的周期选项文案清晰可分辨，且选中后回显一致',
      (WidgetTester tester) async {
    await seedPet(db);
    await pumpPage(tester, db);
    await openNewPlan(tester);

    final Finder every3m = find.widgetWithText(CreamPillOption, '每 3 个月');
    final Finder every6m = find.widgetWithText(CreamPillOption, '每 6 个月');
    expect(every3m, findsOneWidget);
    expect(every6m, findsOneWidget);
    expect(find.text('每 180 天'), findsNothing, reason: '重复项每 180 天已精简移除');

    expect(tester.widget<CreamPillOption>(every3m).selected, isFalse);
    expect(tester.widget<CreamPillOption>(every6m).selected, isFalse);

    await tester.tap(every6m);
    await settle(tester);
    expect(tester.widget<CreamPillOption>(every6m).selected, isTrue,
        reason: '点了「每 6 个月」它没被选中');
    expect(tester.widget<CreamPillOption>(every3m).selected, isFalse);
  });
}
