import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/today/data/today_repository.dart';
import 'package:petcare/features/today/presentation/today_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 「快速记」是一键操作，按错的概率不低。daily_logs 不进健康时间轴
/// （时间轴只读 health_events / weights / vaccines / dewormings 四张表），
/// 所以今日页必须自己能撤销，否则记错就是永久的。
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.memory();
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> seed() async {
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            weightUnit: const Value('kg'),
            weightFreshDays: const Value(14),
            weightStaleDays: const Value(45),
            supportsEnergyFormula: const Value(true),
            dailyMetricsJson: '["weight","water","stool"]',
            careTemplatesJson: const Value('[]'),
            referenceCardsJson: const Value('[]'),
            extraFieldsSchemaJson: const Value('{}'),
          ),
        );
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '乔治',
            species: 'cat',
            neutered: const Value(true),
            createdAt: now,
            updatedAt: now,
          ),
        );
  }

  testWidgets('L1 长按今日记录可以删掉，库内是软删', (WidgetTester tester) async {
    await seed();
    await TodayRepository(db).addLog(
      petId: 'pet-1',
      metric: 'water',
      valueNum: 80,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(theme: buildAppTheme(), home: const TodayPage()),
      ),
    );
    await settle(tester);

    expect(find.textContaining('补水 80 mL'), findsOneWidget);

    // 主页改版后今日记录被宠物卡 + 六张指标卡推到首屏之外，
    // 先滚到它可见再长按（否则 getCenter 落在视口外，事件打空）。
    await tester.ensureVisible(find.textContaining('补水 80 mL'));
    await settle(tester);
    await tester.longPress(find.textContaining('补水 80 mL'));
    // 长按的判定窗口是 500ms，`settle` 只推进 8×60=480ms —— 差 20ms
    // 弹层就不会出现。这里显式跨过长按判定窗口再等弹层动画。
    await tester.pump(const Duration(milliseconds: 600));
    await settle(tester);
    expect(find.text('删掉这条记录？'), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.text('删除'));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 400));
    });
    await settle(tester);

    expect(find.textContaining('补水 80 mL'), findsNothing);
    final DailyLog row = await db.select(db.dailyLogs).getSingle();
    expect(row.deletedAt, isNotNull, reason: '软删：备份里还找得到');
  });
}

Future<void> settle(WidgetTester tester) async {
  for (int i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}
