import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/dosing/presentation/medication_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 卡 03FFB2FC / B 步 B 闭环：daily/weekly 锚点行在用药页显示「第 N 次」，
/// 不再出现 N 个相同 00:00；老处方四处 timeLabel 逐字不变。
///
/// 修前红窗草稿，放 _tmp/ 跑；不 tap、不 runAsync、不 Future.delayed
/// （规避 13:07 第 4 步 D-03 曾出现的 widget 层真实异步域 hang）。
void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase.memory());
  tearDown(() => db.close());

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> mount(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const MedicationPage(petId: 'pet-1'),
        ),
      ) as Widget,
    );
    await settle(tester);
  }

  final DateTime today = DateTime(
    DateTime.now().year,
    DateTime.now().month,
    DateTime.now().day,
  );
  final DateTime anchor = DateTime(today.year, today.month, today.day, 8);

  Future<void> seedPet() async {
    final int nowMs = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            weightUnit: const Value<String>('kg'),
            weightFreshDays: const Value<int>(14),
            weightStaleDays: const Value<int>(45),
            supportsEnergyFormula: const Value<bool>(true),
            dailyMetricsJson: '["weight","water","stool","food"]',
          ),
        );
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '乔治',
            species: 'cat',
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
    await db.into(db.weights).insert(
          WeightsCompanion.insert(
            id: 'w-1',
            petId: 'pet-1',
            grams: 5100,
            measuredAt: nowMs - const Duration(days: 3).inMilliseconds,
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
  }

  Future<void> seedNewPrescription(String repeatRule) async {
    final int at = anchor.millisecondsSinceEpoch;
    await db.into(db.prescriptions).insert(
          PrescriptionsCompanion.insert(
            id: 'rx-1',
            petId: 'pet-1',
            drugName: '阿莫西林',
            doseBasis: 'direct',
            timesPerDay: const Value<int>(3),
            strengthValue: 250,
            strengthUnit: 'mgPerTablet',
            divisible: const Value<String>('scored'),
            startAt: at,
            repeatRule: Value<String?>(repeatRule),
            scheduleMode: const Value<String?>('repeat'),
            doseUnit: const Value<String?>('mg'),
            singleDoseValue: const Value<double?>(250),
            createdAt: at,
            updatedAt: at,
          ),
        );
    await db.into(db.medications).insert(
          MedicationsCompanion.insert(
            id: 'med-1',
            petId: 'pet-1',
            name: '阿莫西林',
            prescriptionId: const Value<String>('rx-1'),
            createdAt: at,
            updatedAt: at,
          ),
        );
  }

  Future<void> seedLegacyPrescription() async {
    final int at = anchor.millisecondsSinceEpoch;
    await db.into(db.prescriptions).insert(
          PrescriptionsCompanion.insert(
            id: 'rx-1',
            petId: 'pet-1',
            drugName: '匹莫苯丹',
            doseBasis: 'per_kg',
            mgPerKg: const Value<double>(0.25),
            timesPerDay: const Value<int>(2),
            strengthValue: 1.25,
            strengthUnit: 'mg_per_tablet',
            divisible: const Value<String>('scored'),
            startAt: at,
            createdAt: at,
            updatedAt: at,
          ),
        );
    await db.into(db.medications).insert(
          MedicationsCompanion.insert(
            id: 'med-1',
            petId: 'pet-1',
            name: '匹莫苯丹',
            prescriptionId: const Value<String>('rx-1'),
            createdAt: at,
            updatedAt: at,
          ),
        );
  }

  Future<void> seedDose(
    DateTime scheduledAt, {
    int? givenAt,
  }) async {
    final int at = anchor.millisecondsSinceEpoch;
    await db.into(db.medicationDoses).insert(
          MedicationDosesCompanion.insert(
            id: 'dose-${scheduledAt.millisecondsSinceEpoch}',
            medicationId: 'med-1',
            petId: 'pet-1',
            scheduledAt: scheduledAt.millisecondsSinceEpoch,
            givenAt: Value<int?>(givenAt),
            prescriptionId: const Value<String>('rx-1'),
            createdAt: at,
            updatedAt: at,
          ),
        );
  }

  Finder hhmmWith(String suffix) => find.byWidgetPredicate(
        (Widget w) =>
            w is Text &&
            w.data != null &&
            RegExp(r'^\d{2}:\d{2} ' + suffix + r'$').hasMatch(w.data!),
      );

  testWidgets('W1 新处方 3 条锚点全已给 → 「今天 3 次都记完了」，无重复 00:00',
      (WidgetTester tester) async {
    await seedPet();
    await seedNewPrescription('daily');
    final int givenMs = DateTime.now().millisecondsSinceEpoch;
    for (int i = 0; i < 3; i++) {
      await seedDose(today.add(Duration(milliseconds: i)), givenAt: givenMs);
    }

    await mount(tester);

    expect(find.text('今天 3 次都记完了'), findsOneWidget);
    expect(find.textContaining('00:00'), findsNothing);
  });

  testWidgets('W2 老处方全 pending → 仍是 HH:MM 待给，不出现「第 N 次」',
      (WidgetTester tester) async {
    await seedPet();
    await seedLegacyPrescription();

    await mount(tester);

    expect(find.text('第 1 次 待给'), findsNothing);
    expect(hhmmWith('待给'), findsWidgets);
  });

  testWidgets('W3 新处方 daily 3 条锚点待给 → 「第 1 次 待给」，无重复 00:00',
      (WidgetTester tester) async {
    await seedPet();
    await seedNewPrescription('daily');
    for (int i = 0; i < 3; i++) {
      await seedDose(today.add(Duration(milliseconds: i)));
    }

    await mount(tester);

    expect(find.text('第 1 次 待给'), findsOneWidget);
    expect(find.text('第 2 次 待给'), findsNothing);
    expect(find.text('00:00 待给'), findsNothing);
    expect(find.textContaining('00:00'), findsNothing);
  });

  testWidgets('W4 老处方一剂已给 → timeLabel 保持 HH:MM，不出现「第 N 次 已给」',
      (WidgetTester tester) async {
    await seedPet();
    await seedLegacyPrescription();
    await seedDose(anchor, givenAt: anchor.millisecondsSinceEpoch);

    await mount(tester);

    expect(find.text('第 1 次 已给'), findsNothing);
    expect(find.text('第 1 次 待给'), findsNothing);
    expect(hhmmWith('待给'), findsWidgets);
  });
}
