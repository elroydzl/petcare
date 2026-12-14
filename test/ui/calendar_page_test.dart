import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/timeline/presentation/calendar_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 日历页（主页大改第 2 条）：上面日历、下面时间轴。
///
/// 两条口径要钉住：**没有计划的日子置灰但仍可点**（点了给一句提示，
/// 不是静默无反应）；有记录的日子点进去直接看到那天的时间轴。
void main() {
  late AppDatabase db;
  final DateTime today = DateTime.now();
  final int nowMs = today.millisecondsSinceEpoch;

  setUp(() async => db = AppDatabase.memory());
  tearDown(() async => db.close());

  Future<void> pumpCalendar(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const CalendarPage(petId: 'pet-1', petName: '年糕'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 150));
  }

  Future<void> seedTodayEvent() async {
    // health_events 对 pets 有外键：先有这只猫，才记得了它的事。
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '年糕',
            species: 'cat',
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
    await db.into(db.healthEvents).insert(
          HealthEventsCompanion.insert(
            id: 'ev-1',
            petId: 'pet-1',
            type: 'visit',
            title: '复查',
            occurredAt: nowMs,
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
  }

  testWidgets('C1 默认展示紧凑周视图，展开月历后渲染当月全部日期且无搜索栏', (
    WidgetTester tester,
  ) async {
    await pumpCalendar(tester);

    expect(find.textContaining('${today.year}'), findsWidgets);
    // 默认收起为 1 行周视图，今天那一格在，且不显示搜索栏。
    expect(
      find.byKey(ValueKey<String>('calendar-day-${today.day}')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('timeline-filter-search')), findsNothing);

    // 点展开月历后渲染整月 28-31 格。
    await tester.tap(find.byKey(const ValueKey<String>('calendar-toggle-expand')));
    await tester.pumpAndSettle();

    final int cells = find
        .byWidgetPredicate(
          (Widget w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith('calendar-day-'),
        )
        .evaluate()
        .length;
    expect(cells, inInclusiveRange(28, 31));
  });

  testWidgets('C2 点没有记录的日子：给出提示，不是静默无反应', (
    WidgetTester tester,
  ) async {
    await pumpCalendar(tester);
    await tester.tap(find.byKey(const ValueKey<String>('calendar-toggle-expand')));
    await tester.pumpAndSettle();

    // 找一个肯定不是今天、也肯定在这个月里的日子。
    final int otherDay = today.day == 1 ? 2 : 1;
    await tester.tap(
      find.byKey(ValueKey<String>('calendar-day-$otherDay')),
    );
    await tester.pump();

    expect(find.textContaining('没有记录'), findsOneWidget);
  });

  testWidgets('C3 有记录的日子点进去，下方时间轴跟着换到那天', (
    WidgetTester tester,
  ) async {
    await seedTodayEvent();
    await pumpCalendar(tester);

    await tester.tap(
      find.byKey(ValueKey<String>('calendar-day-${today.day}')),
    );
    await tester.pumpAndSettle();

    expect(find.text('复查'), findsWidgets);
  });
}
