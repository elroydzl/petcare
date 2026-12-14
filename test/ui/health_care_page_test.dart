import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/health/data/care_repository.dart';
import 'package:petcare/features/health/presentation/health_care_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 疫苗与驱虫页。
/// 按 bug-list.md 的第一条规则写：**先建页面、再写库、再看界面**，
/// 这样才抓得到「写了数据但页面不刷新」这类问题。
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

  Future<void> seedPet() async {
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
        overrides: [
          dbProvider.overrideWithValue(db),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const HealthCarePage(petId: 'pet-1', petName: '乔治'),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('H1 没有记录时给引导，而不是空白页', (WidgetTester tester) async {
    await seedPet();
    await pumpPage(tester);

    expect(find.text('还没有接种记录'), findsOneWidget);
    expect(find.text('记一条接种'), findsOneWidget);
  });

  testWidgets('H2 建好页面之后再写库，列表自己出现', (WidgetTester tester) async {
    await seedPet();
    await pumpPage(tester);
    expect(find.text('还没有接种记录'), findsOneWidget);

    await tester.runAsync(() async {
      await CareRepository(db).addVaccine(
        petId: 'pet-1',
        name: '猫三联（FVRCP）',
        vaccinatedAt: DateTime(2026, 10, 3),
        hospital: '安安宠物医院',
        batchNo: '20260518A',
        nextDueAt: DateTime(2027, 10, 3),
      );
    });
    await settle(tester);

    expect(find.text('还没有接种记录'), findsNothing);
    expect(find.text('猫三联（FVRCP）'), findsOneWidget);
    expect(find.textContaining('接种于 2026-10-03'), findsOneWidget);
    // 下次日期超过 60 天，直接给日期而不是「还有 332 天」
    expect(find.textContaining('2027-10-03'), findsOneWidget);
  });

  testWidgets('H3 过期的疫苗标「已到期」并说明过了多久', (WidgetTester tester) async {
    await seedPet();
    final DateTime overdue = DateTime.now().subtract(const Duration(days: 48));
    await tester.runAsync(() async {
      await CareRepository(db).addVaccine(
        petId: 'pet-1',
        name: '狂犬疫苗',
        vaccinatedAt: DateTime(2025, 9, 18),
        nextDueAt: overdue,
      );
    });
    await pumpPage(tester);

    expect(find.text('已到期'), findsOneWidget);
    expect(find.textContaining('已过 48 天'), findsOneWidget);
  });

  testWidgets('H4 驱虫记在另一个 Tab，用量与当时体重一起显示',
      (WidgetTester tester) async {
    await seedPet();
    await tester.runAsync(() async {
      await CareRepository(db).addDeworm(
        petId: 'pet-1',
        kind: 'external',
        drugName: '塞拉菌素',
        usedAt: DateTime(2026, 10, 6),
        doseText: '0.5 mL',
        weightAtGrams: 5100,
        nextDueAt: DateTime.now().add(const Duration(days: 3)),
      );
    });
    await pumpPage(tester);

    // 先切到驱虫 Tab
    await tester.tap(find.text('驱虫 1'));
    await settle(tester);

    expect(find.text('外驱'), findsWidgets);
    expect(find.text('塞拉菌素'), findsOneWidget);
    expect(find.text('0.5 mL'), findsOneWidget);
    expect(find.text('5.10 kg'), findsOneWidget);
    expect(find.text('快到期'), findsOneWidget);
  });

  testWidgets('H5 删除是软删：列表消失，行还在库里', (WidgetTester tester) async {
    await seedPet();
    await tester.runAsync(() async {
      await CareRepository(db).addVaccine(
        petId: 'pet-1',
        name: '猫三联',
        vaccinatedAt: DateTime(2026, 10, 3),
        id: 'vx-1',
      );
    });
    await pumpPage(tester);
    expect(find.text('猫三联'), findsOneWidget);

    await tester.tap(find.text('删除'));
    await settle(tester);
    expect(find.text('删除这条记录？'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await settle(tester);

    expect(find.text('猫三联'), findsNothing);

    final List<Vaccine> rows = await db.select(db.vaccines).get();
    expect(rows.length, 1, reason: '物理删会让将来同步的另一端把它当新数据传回来');
    expect(rows.single.deletedAt, isNotNull);
  });
}
