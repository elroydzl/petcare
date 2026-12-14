import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/health/data/care_repository.dart';
import 'package:petcare/features/health/presentation/health_care_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 疫苗 / 驱虫记录的编辑（BUG-013）。
void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase.memory());
  tearDown(() => db.close());

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> seed() async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            dailyMetricsJson: '["weight"]',
          ),
        );
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '乔治',
            species: 'cat',
            createdAt: now,
            updatedAt: now,
          ),
        );
  }

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const HealthCarePage(petId: 'pet-1', petName: '乔治'),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('Z1 疫苗卡片有「编辑」按钮，点开表单已经填好原值',
      (WidgetTester tester) async {
    await seed();
    await pumpPage(tester);

    await tester.runAsync(() async {
      await CareRepository(db).addVaccine(
        petId: 'pet-1',
        name: '猫三联',
        vaccinatedAt: DateTime(2026, 10, 3),
        hospital: '安安宠物医院',
        batchNo: '20260518A',
        nextDueAt: DateTime(2027, 10, 3),
      );
    });
    await settle(tester);
    expect(find.text('猫三联'), findsOneWidget);

    await tester.tap(find.text('编辑'));
    await settle(tester);

    // 表单里应该已经带着原来的药名与医院
    expect(find.text('改接种记录'), findsOneWidget);
    expect(find.widgetWithText(TextField, '猫三联'), findsOneWidget);
    expect(find.widgetWithText(TextField, '安安宠物医院'), findsOneWidget);
  });

  testWidgets('Z2 改名保存：只更新原记录，不新增一条',
      (WidgetTester tester) async {
    await seed();
    await pumpPage(tester);

    await tester.runAsync(() async {
      await CareRepository(db).addVaccine(
        petId: 'pet-1',
        name: '猫三联',
        vaccinatedAt: DateTime(2026, 10, 3),
      );
    });
    await settle(tester);

    await tester.tap(find.text('编辑'));
    await settle(tester);

    final Finder nameField = find.widgetWithText(TextField, '猫三联');
    await tester.enterText(nameField, '猫三联（加强）');
    await settle(tester);

    await tester.tap(find.text('保存'));
    await settle(tester);

    final List<Vaccine> rows = await db.select(db.vaccines).get();
    expect(rows.length, 1, reason: '编辑不该留下第二条');
    expect(rows.single.name, '猫三联（加强）');
    expect(rows.single.deletedAt, isNull);
    expect(find.text('猫三联（加强）'), findsWidgets);
  });

  testWidgets('Z3 驱虫记录也能改：药名与用量同步更新',
      (WidgetTester tester) async {
    await seed();
    await pumpPage(tester);

    await tester.runAsync(() async {
      await CareRepository(db).addDeworm(
        petId: 'pet-1',
        kind: 'external',
        drugName: '塞拉菌素',
        usedAt: DateTime(2026, 10, 6),
        doseText: '0.5 mL',
      );
    });
    await settle(tester);

    // 切到驱虫 Tab
    await tester.tap(find.text('驱虫 1'));
    await settle(tester);
    expect(find.text('塞拉菌素'), findsOneWidget);

    await tester.tap(find.text('编辑'));
    await settle(tester);

    await tester.enterText(find.widgetWithText(TextField, '塞拉菌素'), '塞拉菌素（滴剂）');
    await tester.enterText(find.widgetWithText(TextField, '0.5 mL'), '0.8 mL');
    await settle(tester);
    await tester.tap(find.text('保存'));
    await settle(tester);

    final List<Deworming> rows = await db.select(db.dewormings).get();
    expect(rows.length, 1);
    expect(rows.single.drugName, '塞拉菌素（滴剂）');
    expect(rows.single.doseText, '0.8 mL');
  });
}
