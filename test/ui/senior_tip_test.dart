import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/pets/presentation/pet_detail_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 老年提示弹窗（2026-11-25 业主口径）。
///
/// 档案页**不设**常驻的老年入口：判定到老年宠物时弹一次温和的提示，引导去
/// 老年专区。一只宠物只说一次，标记写进 UiPrefs（`senior.tip.<petId>`），
/// 所以卸载重装也不会天天弹。
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.memory();
  });

  tearDown(() async {
    await db.close();
  });

  /// 建一只猫；[birthYear] 决定它老不老（猫的门槛是 10 岁 = 120 个月）。
  Future<void> seedCat(String id, {required int birthYear}) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: id,
            name: '年糕',
            species: 'cat',
            birthDate: Value<int?>(
              DateTime(birthYear, 5, 20).millisecondsSinceEpoch,
            ),
            createdAt: now,
            updatedAt: now,
          ),
        );
  }

  Future<void> pumpDetail(WidgetTester tester, String petId) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: PetDetailPage(petId: petId, petName: '年糕'),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('N1 老年猫进档案页弹一次提示', (WidgetTester tester) async {
    await seedCat('pet-n1', birthYear: 2013); // 13 岁
    await pumpDetail(tester, 'pet-n1');

    expect(find.text('年糕 已经是老年猫了'), findsOneWidget);
    expect(find.text('知道了'), findsOneWidget);
    expect(find.text('去老年专区'), findsOneWidget);
  });

  testWidgets('N2 点「知道了」关掉，并且标记写进 UiPrefs', (WidgetTester tester) async {
    await seedCat('pet-n2', birthYear: 2013);
    await pumpDetail(tester, 'pet-n2');

    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    expect(find.text('年糕 已经是老年猫了'), findsNothing);

    final UiPref? mark = await (db.select(db.uiPrefs)
          ..where(($UiPrefsTable t) => t.key.equals('senior.tip.pet-n2')))
        .getSingleOrNull();
    expect(mark, isNotNull, reason: '提示过就要留痕，否则换页面又弹');
    expect(mark!.value, '1');
  });

  testWidgets('N3 同一只宠物再次进入不再弹', (WidgetTester tester) async {
    await seedCat('pet-n3', birthYear: 2013);
    await pumpDetail(tester, 'pet-n3');
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();

    // 重建整棵树 = 用户退出再进来。UiPrefs 里已经有标记，不该再弹。
    await tester.pumpWidget(const SizedBox());
    await pumpDetail(tester, 'pet-n3');
    expect(find.text('年糕 已经是老年猫了'), findsNothing);
  });

  testWidgets('N4 没到门槛的猫不弹', (WidgetTester tester) async {
    await seedCat('pet-n4', birthYear: 2024); // 2 岁
    await pumpDetail(tester, 'pet-n4');

    expect(find.text('年糕 已经是老年猫了'), findsNothing);
    final List<UiPref> marks = await (db.select(db.uiPrefs)
          ..where(($UiPrefsTable t) => t.key.equals('senior.tip.pet-n4')))
        .get();
    expect(marks, isEmpty, reason: '不弹就不该写标记');
  });

  testWidgets('N5 弹窗里点「去老年专区」能到专区页', (WidgetTester tester) async {
    await seedCat('pet-n5', birthYear: 2013);
    await pumpDetail(tester, 'pet-n5');

    await tester.tap(find.text('去老年专区'));
    await tester.pumpAndSettle();

    // 专区页的四张卡标题之一出现即算跳转成功。
    expect(find.textContaining('老年照护'), findsWidgets);
  });
}
