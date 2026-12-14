import 'package:drift/drift.dart' hide isNull, isNotNull, Column;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/dosing/presentation/prescription_form_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// §12.8 第 5 条（2026-11-22）：结束日开关的口径与它的第一份测试。
///
/// 老逻辑 `_endDate.isAfter(_startDate) ? _endDate : def` 看着像"别覆盖用户
/// 已经选的日期"，实际把上一次的默认值带了过来：先开开关（得到 today+7），
/// 把开始日改到 11-25（此时 11-29 仍在开始日之后，_setStartDate 不会顺延），
/// 关掉再开 —— 结束日还是 11-29，而 PRD 要求从开始日推一周 = 12-02。
/// 这块逻辑此前**零测试**。
///
/// 口径落在 [defaultEndDateFor]：只接受开始日，
/// 结构上就不存在"沿用旧结束日"这条路径。
void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.memory();
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  void useTallViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1000, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  Future<void> seedPet() async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            weightUnit: const Value('kg'),
            weightFreshDays: const Value(14),
            weightStaleDays: const Value(45),
            supportsEnergyFormula: const Value(true),
            dailyMetricsJson: '["weight","water","stool","food"]',
          ),
        );
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '乔治',
            species: 'cat',
            breed: const Value('英国短毛猫'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.weights).insert(
          WeightsCompanion.insert(
            id: 'w-1',
            petId: 'pet-1',
            grams: 5100,
            measuredAt: now,
            createdAt: now,
            updatedAt: now,
          ),
        );
  }

  Future<void> mountNew(WidgetTester tester) async {
    useTallViewport(tester);
    await seedPet();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const PrescriptionFormPage(petId: 'pet-1'),
        ),
      ),
    );
    await settle(tester);
  }

  /// 结束日开关只在「重复」模式下出现（单次模式只有一个时刻）。
  Future<void> pickRepeat(WidgetTester tester) async {
    await tester.tap(find.text('重复').last);
    await settle(tester);
  }

  Finder fieldByLabel(String label) {
    return find.descendant(
      of: find
          .ancestor(of: find.text(label), matching: find.byType(Column))
          .first,
      matching: find.byType(TextField),
    );
  }

  String dateText(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  DateTime today() {
    final DateTime now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  group('口径（纯函数）', () {
    test('E0 默认结束日 = 开始日 + 7 天，与"今天"无关', () {
      expect(
        defaultEndDateFor(DateTime(2026, 11, 25)),
        DateTime(2026, 12, 2),
      );
      expect(
        defaultEndDateFor(DateTime(2026, 1, 30)),
        DateTime(2026, 2, 6),
      );
      // 跨年也要对。
      expect(
        defaultEndDateFor(DateTime(2026, 12, 30)),
        DateTime(2027, 1, 6),
      );
    });
  });

  group('界面', () {
    testWidgets('E1 打开结束日开关：出现「结束于」，值 = 开始日 + 7', (WidgetTester tester) async {
      await mountNew(tester);

      await pickRepeat(tester);
      expect(find.text('结束于'), findsNothing, reason: '没开开关时不该有这一行');

      await tester.tap(find.byType(Switch));
      await settle(tester);

      expect(find.text('结束于'), findsOneWidget);
      expect(
        find.text(dateText(today().add(const Duration(days: 7)))),
        findsWidgets,
        reason: '结束日应是开始日（默认今天）+ 7',
      );
    });

    testWidgets('E2 关掉开关：结束行消失，回到长期', (WidgetTester tester) async {
      await mountNew(tester);
      await pickRepeat(tester);

      await tester.tap(find.byType(Switch));
      await settle(tester);
      expect(find.text('结束于'), findsOneWidget);

      await tester.tap(find.byType(Switch));
      await settle(tester);
      expect(find.text('结束于'), findsNothing);
      expect(find.textContaining('不开就是长期'), findsOneWidget);
    });

    testWidgets('E3 开开关后保存：落库 endAt = 开始日 + 7 的 23:59:59.999', (
      WidgetTester tester,
    ) async {
      await mountNew(tester);

      await tester.enterText(fieldByLabel('药品名称'), '匹莫苯丹');
      await settle(tester);
      await tester.enterText(fieldByLabel('兽医处方的单次剂量'), '1');
      await settle(tester);
      await tester.tap(find.text('我已按处方单原文核对过剂量'));
      await settle(tester);
      await pickRepeat(tester);
      await tester.tap(find.byType(Switch));
      await settle(tester);

      await tester.tap(find.widgetWithText(FilledButton, '保存计划'));
      await settle(tester);

      final List<Prescription> rows = await db.select(db.prescriptions).get();
      expect(rows, hasLength(1), reason: '填齐后应该能保存成功');

      final DateTime endDay = today().add(const Duration(days: 7));
      final DateTime expected = DateTime(
        endDay.year,
        endDay.month,
        endDay.day,
        23,
        59,
        59,
        999,
      );
      expect(rows.single.endAt, expected.millisecondsSinceEpoch);
    });
  });
}
