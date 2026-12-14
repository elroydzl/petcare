// 批次 3 真机取证：老年标识（FUT-001）与体型档自动填充（sizeTier）。
//
// 三条都不看代码，直接看真机屏幕上的东西：
// 1) 老猫的档案卡片上真的有「老年」两个字；
// 2) 今日页顶部有老年提示条（年轻的宠物不该有）；
// 3) 建档填「阿拉斯加雪橇犬」时库里的 size_tier 是 large，而界面上看不到档位。
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:petcare/app.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/pets/data/pet_repository.dart';
import 'package:petcare/providers.dart';

import '_helpers.dart';

/// 用现成的库起 App —— pumpFreshApp 每次新建内存库，预置数据就必须走这个。
Future<void> pumpWith(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [dbProvider.overrideWithValue(db)],
      child: const PetCareApp(),
    ),
  );
  await settle(tester);
}

void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('B3-01 老猫档案卡显示「老年」标识', (WidgetTester tester) async {
    await binding.convertFlutterSurfaceToImage();
    final AppDatabase db = AppDatabase.memory();
    await seedCat(db, name: '老咪');
    // 12 岁：猫的老年线是 10 岁，一定过线；档位小档（猫不按档判定，这里只是完整）。
    await (db.update(db.pets)..where(($PetsTable t) => t.id.equals('pet-1'))).write(
      PetsCompanion(
        birthDate: Value(
          DateTime.now()
              .subtract(const Duration(days: 365 * 12))
              .millisecondsSinceEpoch,
        ),
        sizeTier: const Value('small'),
      ),
    );
    await pumpWith(tester, db);
    await tapAndWait(tester, find.text('档案'));
    await settle(tester);

    expect(find.text('老咪'), findsOneWidget);
    expect(find.text('老年'), findsWidgets, reason: '老猫卡片必须挂老年标识');
    await binding.takeScreenshot('b3-01-senior-badge');
  });

  testWidgets('B3-02 今日页顶部有老年提示条，且不编造频次', (WidgetTester tester) async {
    await binding.convertFlutterSurfaceToImage();
    final AppDatabase db = AppDatabase.memory();
    await seedCat(db, name: '老咪');
    await (db.update(db.pets)..where(($PetsTable t) => t.id.equals('pet-1'))).write(
      PetsCompanion(
        birthDate: Value(
          DateTime.now()
              .subtract(const Duration(days: 365 * 12))
              .millisecondsSinceEpoch,
        ),
        sizeTier: const Value('small'),
      ),
    );
    await pumpWith(tester, db);
    await settle(tester);

    expect(find.textContaining('已进入老年期'), findsOneWidget);
    expect(find.textContaining('建议加密体检'), findsOneWidget);
    // PRD 没给频次数字，界面就不许出现「每 N 个月」这种自创口径。
    expect(find.textContaining('个月'), findsNothing);
    await binding.takeScreenshot('b3-02-senior-hint');
  });

  testWidgets('B3-03 建档按品种自动填体型档，界面不露档位', (WidgetTester tester) async {
    await binding.convertFlutterSurfaceToImage();
    final AppDatabase db = AppDatabase.memory();
    await PetRepository(db).addPet(
      name: '阿拉',
      species: 'dog',
      breed: '阿拉斯加雪橇犬',
    );

    final List<Pet> pets = await db.select(db.pets).get();
    expect(pets.single.sizeTier, 'large', reason: '阿拉斯加雪橇犬 → 大型');

    await pumpWith(tester, db);
    await tapAndWait(tester, find.text('档案'));
    await settle(tester);
    expect(find.text('阿拉'), findsOneWidget);
    // 档位只在内部用：界面上不该出现「大型」「超小」这类词。
    expect(find.text('大型'), findsNothing);
    expect(find.text('超小'), findsNothing);
    await binding.takeScreenshot('b3-03-breed-autofill');
  });

  testWidgets('B3-04 年轻猫没有老年提示（反向断言）', (WidgetTester tester) async {
    await binding.convertFlutterSurfaceToImage();
    final AppDatabase db = AppDatabase.memory();
    await seedCat(db, name: '小猫');
    await (db.update(db.pets)..where(($PetsTable t) => t.id.equals('pet-1'))).write(
      PetsCompanion(
        birthDate: Value(
          DateTime.now()
              .subtract(const Duration(days: 365 * 2))
              .millisecondsSinceEpoch,
        ),
      ),
    );
    await pumpWith(tester, db);
    await settle(tester);

    expect(find.textContaining('已进入老年期'), findsNothing);
    expect(find.text('老年'), findsNothing);
    await binding.takeScreenshot('b3-04-young-no-badge');
  });
}
