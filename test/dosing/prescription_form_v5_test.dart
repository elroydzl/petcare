// drift 也导出一个叫 `Column` 的类型（SQL 列），与 Flutter 的 Column widget
// 撞名。测试里只用 Value / Companion，所以把 drift 的那个 Column 挡在门外。
import 'package:drift/drift.dart' hide isNull, isNotNull, Column;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/dosing/presentation/prescription_form_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// PRD v0.9 §12「用药计划」表单的界面行为用例（卡 B80CC154）。
///
/// 分工（2026-11-24 业主裁决「剂量只记用户填的」之后重写）：
/// - 换算模块（`compute_dose.dart`）与红线（`redline.dart`）已整体删除，
///   原来守「1 片合多少 mg」的三条约束随字段一起消失；
/// - 现在这里测**表单现行的两条约束** + 老处方回填：
///   1. 只填「药名 / 单次剂量 / 单位」三项（+ 勾核对）就能保存，
///      不再要求任何规格或片含量 —— 用户填 0.3 片就存 0.3；
///   2. 老处方（`doseUnit == null`）打开时能还原出可编辑的状态，并给出提示。

/// 已删除的用例（见 runs/20261124-dose-remove/round-report.md）：
/// - 「选了「片」并填了 1 片合 1 mg，切到「ml」后该值消失」（V1）
/// - 「片含量填 0 也不行」（V2 第二条）
///
/// 约定同其它 UI 用例：不用 `pumpAndSettle`，8 × `pump(60ms)`。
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

  /// 把测试视口调高，让整张表单一次全部建出来。
  ///
  /// 两个原因，都不是「图省事」：
  /// 1. `ListView` 是懒构建的 —— 默认 800×600 视口下，折叠区之后的复选框和
  ///    保存按钮根本没被 build，`find.text` 会直接找不到，测试就变成在测
  ///    「有没有滚到底」而不是「保存按钮该不该亮」。
  /// 2. 滚动的副作用会污染断言：滚到复选框时它可能顺手把上面的下拉框带出
  ///    可视区，随后按坐标点会 miss。
  ///
  /// 视口拉高后一切都可见，断言与坐标都稳定；结束时由 `addTearDown` 复原。
  void useTallViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1000, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  Future<void> seedPet() async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.speciesProfiles)
        .insert(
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
    await db
        .into(db.pets)
        .insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '乔治',
            species: 'cat',
            breed: const Value('英国短毛猫'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db
        .into(db.weights)
        .insert(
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

  /// 一条**老路径**处方：只有 mg/kg + 规格，`doseUnit` 等 v5 六列全 NULL。
  Future<void> seedLegacyPrescription({
    String strengthUnit = 'mg_per_tablet',
    double strengthValue = 1.25,
    double? mgPerTime,
    int? endAt,
  }) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.prescriptions)
        .insert(
          PrescriptionsCompanion.insert(
            id: 'rx-legacy',
            petId: 'pet-1',
            drugName: '匹莫苯丹',
            doseBasis: 'per_kg',
            mgPerKg: const Value(0.25),
            mgPerTime: Value(mgPerTime),
            timesPerDay: const Value(2),
            strengthValue: strengthValue,
            strengthUnit: strengthUnit,
            divisible: const Value('scored'),
            hospital: const Value('安安宠物医院'),
            doctor: const Value('李医生'),
            startAt: now,
            endAt: Value(endAt),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db
        .into(db.medications)
        .insert(
          MedicationsCompanion.insert(
            id: 'med-1',
            petId: 'pet-1',
            name: '匹莫苯丹',
            prescriptionId: const Value('rx-legacy'),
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

  Future<void> mountEdit(WidgetTester tester) async {
    useTallViewport(tester);
    await seedPet();
    await seedLegacyPrescription();
    final Prescription rx = await db.select(db.prescriptions).getSingle();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: PrescriptionFormPage(petId: 'pet-1', existing: rx),
        ),
      ),
    );
    await settle(tester);
  }

  /// 按控件在屏幕上的位置找 TextField：表单里文本框不止一个（药名 / 剂量 /
  /// 次数 / 片含量 / 单位名），按 `find.byType(TextField).at(n)` 取号会随布局
  /// 变化而错位。这里用 label 文案定位到那一行，再取行内的输入框。
  Finder fieldByLabel(String label) {
    return find.descendant(
      of: find
          .ancestor(
            of: find.text(label),
            matching: find.byType(Column),
          )
          .first,
      matching: find.byType(TextField),
    );
  }

  /// 保存按钮的可点性 —— 表单的硬约束最终都收敛到这一个开关上。
  bool saveEnabled(WidgetTester tester) {
    final FilledButton b = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '保存计划'),
    );
    return b.onPressed != null;
  }

  group('V2 只填三项即可保存（不再要求片含量）', () {
    testWidgets('填了药名、单次剂量、单位并勾核对 → 保存按钮可点', (
      WidgetTester tester,
    ) async {
      await mountNew(tester);

      await tester.enterText(fieldByLabel('药品名称'), '匹莫苯丹');
      await settle(tester);
      await tester.enterText(fieldByLabel('兽医处方的单次剂量'), '0.13');
      await settle(tester);

      await tester.tap(find.text('mg'));
      await settle(tester);
      await tester.tap(find.text('片').last);
      await settle(tester);

      // 页面上根本没有「1 片合多少 mg」这个字段 —— 换算没了，规格也不再问。
      expect(find.text('1 片合多少 mg'), findsNothing,
          reason: '剂量换算已随模块删除，表单不该再问片含量');

      // 只勾「已核对」就能存：三项就是全部输入。
      await tester.tap(find.text('我已按处方单原文核对过剂量'));
      await settle(tester);
      expect(saveEnabled(tester), isTrue,
          reason: '业主裁决：剂量只记用户填的，不换算、不判规格');

      await tester.tap(find.widgetWithText(FilledButton, '保存计划'));
      await settle(tester);
      final List<Prescription> rows = await db.select(db.prescriptions).get();
      expect(rows.single.singleDoseValue, closeTo(0.13, 0.0001),
          reason: '0.13 片要原样落库，不许被取整成 0.25');
      expect(rows.single.doseUnit, 'piece');
      expect(rows.single.unitPerPiece, isNull,
          reason: '片含量字段已删除，落库应为空');
    });

    testWidgets('选 mg 时同样只填三项就能保存', (WidgetTester tester) async {
      await mountNew(tester);
      await tester.enterText(fieldByLabel('药品名称'), '匹莫苯丹');
      await tester.enterText(fieldByLabel('兽医处方的单次剂量'), '2');
      await tester.tap(find.text('我已按处方单原文核对过剂量'));
      await settle(tester);

      expect(find.text('1 片合多少 mg'), findsNothing);
      expect(saveEnabled(tester), isTrue);
    });
  });

  group('V3 「其他」单位必须填名字', () {
    testWidgets('选「其他」但不填名字 → 不可保存；填了就放行', (WidgetTester tester) async {
      await mountNew(tester);
      await tester.enterText(fieldByLabel('药品名称'), '匹莫苯丹');
      await tester.enterText(fieldByLabel('兽医处方的单次剂量'), '1');
      await settle(tester);

      await tester.tap(find.text('mg'));
      await settle(tester);
      await tester.tap(find.text('其他').last);
      await settle(tester);
      await tester.tap(find.text('我已按处方单原文核对过剂量'));
      await settle(tester);

      expect(
        saveEnabled(tester),
        isFalse,
        reason: '选「其他」不填名词会显示成「1 份」，等于没填',
      );

      await tester.enterText(fieldByLabel('单位名称'), '勺');
      await settle(tester);
      expect(saveEnabled(tester), isTrue);
    });
  });

  group('V4 老处方（doseUnit 为 NULL）回填', () {
    testWidgets('mg_per_tablet 老处方 → 单位回到「片」，不再问片含量', (
      WidgetTester tester,
    ) async {
      await mountEdit(tester);

      expect(
        find.text('这张处方是旧版按体重算的，单次剂量已经填好；'
            '如果处方单写的是「每公斤多少 mg」，请按处方单自己换算成一次的量再填。'
            '保存后会改用「单次剂量」口径。'),
        findsOneWidget,
        reason: '老处方必须提示口径变了，否则用户会以为 mg/kg 还生效',
      );

      expect(find.text('片'), findsWidgets, reason: '单位要回到「片」');
      expect(find.text('1 片合多少 mg'), findsNothing,
          reason: '规格/片含量字段已随换算模块删除，老处方也不再问');
    });

    testWidgets('mg_per_ml 老处方 → 单位回到「ml」，不问片含量', (WidgetTester tester) async {
      useTallViewport(tester);
      await seedPet();
      await seedLegacyPrescription(strengthUnit: 'mg_per_ml', strengthValue: 50);
      final Prescription rx = await db.select(db.prescriptions).getSingle();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [dbProvider.overrideWithValue(db)],
          child: MaterialApp(
            theme: buildAppTheme(),
            home: PrescriptionFormPage(petId: 'pet-1', existing: rx),
          ),
        ),
      );
      await settle(tester);

      expect(
        find.text('1 片合多少 mg'),
        findsNothing,
        reason: 'ml 是液体，不该问片含量',
      );
      expect(find.text('ml'), findsWidgets);
    });

    testWidgets('老处方有 mgPerTime 时单次剂量能回填', (WidgetTester tester) async {
      useTallViewport(tester);
      await seedPet();
      await seedLegacyPrescription(mgPerTime: 1.275);
      final Prescription rx = await db.select(db.prescriptions).getSingle();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [dbProvider.overrideWithValue(db)],
          child: MaterialApp(
            theme: buildAppTheme(),
            home: PrescriptionFormPage(petId: 'pet-1', existing: rx),
          ),
        ),
      );
      await settle(tester);

      final TextField d = tester.widget<TextField>(
        fieldByLabel('兽医处方的单次剂量'),
      );
      expect(d.controller?.text, '1.275');
    });
  });
}
