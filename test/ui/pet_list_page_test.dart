import 'package:drift/drift.dart' hide isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/pets/presentation/pet_list_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// UI 层的三条底线，用 widget test 钉住：
/// 1. 空库时给的是"可操作的引导"，不是空白页。
/// 2. 有宠物时卡片上必须出现名字与体重文案。
/// 3. 体重过期时列表必须把这件事说出来（不能只在详情页里）。
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.memory();
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(theme: buildAppTheme(), home: const PetListPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('W1 空库显示引导而不是白屏', (WidgetTester tester) async {
    await pumpPage(tester);
    expect(find.text('先建一只宠物的档案'), findsOneWidget);
    expect(find.text('添加宠物'), findsOneWidget);
  });

  testWidgets('W2 有宠物时显示名字、副标题与体重', (WidgetTester tester) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '乔治',
            species: 'cat',
            breed: const Value('英国短毛猫'),
            sex: const Value('male'),
            neutered: const Value(true),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.weights).insert(
          WeightsCompanion.insert(
            id: 'w-1',
            petId: 'pet-1',
            grams: 5100,
            measuredAt: now - 3 * 24 * 3600 * 1000,
            createdAt: now,
            updatedAt: now,
          ),
        );

    await pumpPage(tester);

    expect(find.text('乔治'), findsOneWidget);
    expect(find.textContaining('英国短毛猫'), findsOneWidget);
    expect(find.text('5.10 kg'), findsOneWidget);
    expect(find.text('体重有效'), findsOneWidget);
  });

  testWidgets('W3 体重过期必须在列表上明说', (WidgetTester tester) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-2',
            name: '饼干',
            species: 'dog',
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.weights).insert(
          WeightsCompanion.insert(
            id: 'w-2',
            petId: 'pet-2',
            grams: 12400,
            measuredAt: now - 52 * 24 * 3600 * 1000,
            createdAt: now,
            updatedAt: now,
          ),
        );

    await pumpPage(tester);

    expect(find.textContaining('体重过期'), findsOneWidget);
    expect(find.text('12.40 kg'), findsOneWidget);
  });

  testWidgets('W4 异宠按克显示，不写成 0.082 kg', (WidgetTester tester) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'bird',
            displayName: '鸟类',
            weightUnit: const Value('g'),
            weightFreshDays: const Value(7),
            weightStaleDays: const Value(21),
            supportsEnergyFormula: const Value(false),
            dailyMetricsJson: '[]',
          ),
        );
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-3',
            name: '阿蓝',
            species: 'bird',
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.weights).insert(
          WeightsCompanion.insert(
            id: 'w-3',
            petId: 'pet-3',
            grams: 82,
            measuredAt: now - 24 * 3600 * 1000,
            createdAt: now,
            updatedAt: now,
          ),
        );

    await pumpPage(tester);

    expect(find.text('82 g'), findsOneWidget);
    expect(find.text('0.10 kg'), findsNothing);
  });
}
