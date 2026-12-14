import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/pets/data/pet_repository.dart';
import 'package:petcare/features/pets/presentation/archived_pets_page.dart';
import 'package:petcare/providers.dart';

Future<void> settle(WidgetTester tester) async {
  for (int i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> seed(AppDatabase db, {bool archived = true}) async {
  final int at = DateTime.now().millisecondsSinceEpoch;
  await db
      .into(db.speciesProfiles)
      .insert(
        SpeciesProfilesCompanion.insert(
          code: 'cat',
          displayName: '猫',
          dailyMetricsJson: '["weight"]',
        ),
      );
  await db
      .into(db.pets)
      .insert(
        PetsCompanion.insert(
          id: 'pet-1',
          name: '乔治',
          species: 'cat',
          createdAt: at,
          updatedAt: at,
          archived: Value(archived),
          deletedAt: Value(archived ? at : null),
        ),
      );
}

Future<void> pumpArchived(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [dbProvider.overrideWithValue(db)],
      child: const MaterialApp(home: ArchivedPetsPage()),
    ),
  );
  await settle(tester);
}

void main() {
  late AppDatabase db;

  setUp(() async => db = AppDatabase.memory());
  tearDown(() async => db.close());

  testWidgets('K1 归档的宠物出现在这一页，说明它不是删除', (WidgetTester tester) async {
    await seed(db);
    await pumpArchived(tester, db);
    expect(find.text('乔治'), findsOneWidget);
    expect(find.textContaining('归档不等于删除'), findsOneWidget);
    expect(find.text('恢复'), findsOneWidget);
  });

  testWidgets('K2 没有归档时给空态而不是空白页', (WidgetTester tester) async {
    await seed(db, archived: false);
    await pumpArchived(tester, db);
    expect(find.text('没有归档的宠物'), findsOneWidget);
  });

  testWidgets('K3 点恢复 → 库里的 archived 与 deleted_at 都清掉', (
    WidgetTester tester,
  ) async {
    await seed(db);
    await pumpArchived(tester, db);
    await tester.runAsync(() async {
      await tester.tap(find.text('恢复'));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await settle(tester);

    final Pet row = await db.select(db.pets).getSingle();
    expect(row.archived, isFalse);
    expect(row.deletedAt, isNull);
    expect(find.text('没有归档的宠物'), findsOneWidget, reason: '恢复后应从这一页消失');
  });

  testWidgets('K4 恢复后档案列表能重新看到它', (WidgetTester tester) async {
    await seed(db);
    final PetRepository repo = PetRepository(db);
    expect(await repo.loadCards(), isEmpty, reason: '归档状态下列表里不该有它');
    await repo.restorePet('pet-1');
    final List<PetCardData> cards = await repo.loadCards();
    expect(cards.length, 1);
    expect(cards.single.pet.name, '乔治');
  });
}
