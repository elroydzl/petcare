import 'package:drift/drift.dart' hide isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/pets/presentation/senior_zone_page.dart';
import 'package:petcare/features/today/presentation/today_page.dart';
import 'package:petcare/providers.dart';

/// 老年专区的接线测试（FUT-001，2026-11-23 口径）。
///
/// 这里只验「能不能到达、看不看得到、填了会不会落库」；
/// 频次与阈值的边界在 test/pets/senior_care_rules_test.dart。
void main() {
  late AppDatabase db;
  final DateTime now = DateTime.now();

  setUp(() async {
    db = AppDatabase.memory();
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> seedPet({
    required String id,
    required String species,
    required DateTime birth,
  }) async {
    final int ms = now.millisecondsSinceEpoch;
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: id,
            name: id == 'oldcat' ? '年糕' : '奶糖',
            species: species,
            birthDate: Value<int>(birth.millisecondsSinceEpoch),
            createdAt: ms,
            updatedAt: ms,
          ),
        );
  }

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> pumpZone(WidgetTester tester, {required String petId}) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: SeniorZonePage(db: db, petId: petId, petName: '年糕'),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('Z1 老猫：四张卡都在，居家照护 10 条列出来', (WidgetTester tester) async {
    await seedPet(
      id: 'oldcat',
      species: 'cat',
      birth: DateTime(now.year - 14, now.month, now.day),
    );
    await pumpZone(tester, petId: 'oldcat');

    expect(find.text('年糕 · 老年照护'), findsOneWidget);
    expect(find.text('体重'), findsOneWidget);
    expect(find.text('该做的事'), findsOneWidget);
    expect(find.text('居家照护 10 条'), findsOneWidget);
    // 频次说明必须出现，且猫高龄的口径要能被读到
    expect(find.textContaining('体检约每 6 个月一次'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('居家照护 10 条'), 200);
    expect(find.text('绝不喂人的止痛药'), findsOneWidget);
  });

  testWidgets('Z2 点关节问卷 → 选档 → 保存，条目真的落库', (
    WidgetTester tester,
  ) async {
    await seedPet(
      id: 'oldcat',
      species: 'cat',
      birth: DateTime(now.year - 14, now.month, now.day),
    );
    await pumpZone(tester, petId: 'oldcat');

    expect(find.text('本月还没填'), findsOneWidget);
    await tester.tap(find.text('填写').first);
    await settle(tester);

    // 猫的关节问卷 = 6 项，至少第一项要出现
    expect(find.text('跳下'), findsOneWidget);

    // 把第一项改成「明显困难」（score 2）
    await tester.tap(find.byKey(const Key('senior-level-jump_down-2')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('senior-checkin-save')));
    await settle(tester);

    final List<SeniorCheckIn> rows = await db.select(db.seniorCheckIns).get();
    expect(rows, isNotEmpty);
    expect(
      rows.where((SeniorCheckIn r) => r.itemKey == 'jump_down').single.level,
      2,
    );
    // 填过之后不再提示「本月还没填」
    expect(find.text('本月还没填'), findsNothing);
  });

  testWidgets('Z3 非老年宠物：今日页没有老年提示条，也就没有入口', (
    WidgetTester tester,
  ) async {
    await seedPet(
      id: 'youngcat',
      species: 'cat',
      birth: DateTime(now.year - 2, now.month, now.day),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: const MaterialApp(home: TodayPage()),
      ),
    );
    await settle(tester);

    expect(find.byKey(const Key('senior-hint-open')), findsNothing);
  });
}
