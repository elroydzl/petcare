import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/feeding/presentation/feeding_page.dart';
import 'package:petcare/features/health/presentation/health_care_page.dart';
import 'package:petcare/features/supplies/data/supply_repository.dart';
import 'package:petcare/features/supplies/presentation/supplies_page.dart';
import 'package:petcare/features/today/presentation/today_page.dart';
import 'package:petcare/features/weights/presentation/weight_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 弹层静默关闭丢输入（卡 `e0ac4dda`）
///
/// 覆盖 A1–A5 / A8–A10（底部弹层填表面板）与 D1–D3（对话框输入框）。
/// A6 / A7 / D4 在 `timeline_page.dart`，由另一张卡覆盖，本文件不碰。
///
/// **写法约定（和 form_back_guard_test.dart / timeline_sheet_close_guard_test.dart 一致）**
/// - 不用 `pumpAndSettle`：`_QuickLogSheet` 里的 chip 一碰就写库并 pop，
///   `pumpAndSettle` 会一直转。统一 10 次 `pump(60ms)`。
/// - 系统返回键走真实平台消息（`flutter/navigation` + `popRoute`），
///   和真机返回键同一条 `handlePopRoute → WidgetsApp.didPopRoute →
///   Navigator.maybePop → route.popDisposition` 通路。直接调 `Navigator.pop`
///   绕开 `PopScope`，测了等于没测。
/// - 遮罩点击用 `tapAt(Offset(20, 20))`：弹层占下半屏，点左上角＝点遮罩。
/// - 下滑用 `drag(find.byType(BottomSheet), Offset(0, 400))`。
/// - 画布拉高到逻辑 580×3000，字段不用滚动就能全部命中；
///   不拉高就只能 `scrollUntilVisible`，而滚动会让「TextField 索引」漂移。
/// - 「有修改」一律靠真实输入制造（`enterText`），不往 state 里塞值。
/// - 确认框按钮按实际实现兜底：`放弃修改 / 放弃 / 不保存`、
///   `继续编辑 / 取消`；全都没有就 fail —— 那正是未修复的表现。
void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.memory();
  });

  tearDown(() async {
    await db.close();
  });

  /// 工程统一 pump 节奏：10 × 60ms。
  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// 画布拉高：逻辑 580 × 3000。
  void useTallCanvas(WidgetTester tester) {
    tester.view.physicalSize = const Size(1740, 9000);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  /// 模拟 Android 返回键 / 预测性返回手势。
  Future<void> pressSystemBack(WidgetTester tester) async {
    final ByteData message = const JSONMethodCodec().encodeMethodCall(
      const MethodCall('popRoute'),
    );
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/navigation',
      message,
      (ByteData? _) {},
    );
    await settle(tester);
  }

  /// 点确认框里的动作。按顺序试同义文案，全都没有就 fail。
  Future<void> tapDialogAction(
    WidgetTester tester,
    List<String> labels, {
    required String why,
  }) async {
    for (final String label in labels) {
      final Finder f = find.text(label);
      if (f.evaluate().isNotEmpty) {
        await tester.tap(f.last);
        await settle(tester);
        return;
      }
    }
    fail('$why：没出现任何可点的确认动作（试过 $labels）。输入被静默丢弃。');
  }

  Future<void> pumpPage(WidgetTester tester, Widget page) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(theme: buildAppTheme(), home: page),
      ),
    );
    await settle(tester);
  }

  /// 一只猫 + 物种档案；可选一条体重。
  Future<void> seedPet({
    String metrics = '["weight"]',
    bool withWeight = false,
    double grams = 5100,
  }) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            weightUnit: const Value('kg'),
            weightFreshDays: const Value(14),
            weightStaleDays: const Value(45),
            supportsEnergyFormula: const Value(true),
            dailyMetricsJson: metrics,
            careTemplatesJson: const Value('[]'),
            referenceCardsJson: const Value('[]'),
            extraFieldsSchemaJson: const Value('{}'),
          ),
        );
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
    if (withWeight) {
      await db.into(db.weights).insert(
            WeightsCompanion.insert(
              id: 'w-1',
              petId: 'pet-1',
              grams: grams,
              measuredAt: now - 2 * 24 * 3600 * 1000,
              createdAt: now,
              updatedAt: now,
            ),
          );
    }
  }

  /// 面板是否还在：用各面板自己的保存按钮 key 判定（标题文字可能与其他页重名）。
  const ValueKey<String> kFoodSave = ValueKey<String>('feeding-food-save');
  const ValueKey<String> kVaccineSave = ValueKey<String>('health-vaccine-save');
  const ValueKey<String> kDewormSave = ValueKey<String>('health-deworm-save');
  const ValueKey<String> kQuickLogSave =
      ValueKey<String>('today-quick-log-save');
  const ValueKey<String> kTodayWeightSave =
      ValueKey<String>('today-weight-save');
  const ValueKey<String> kFeedWeightSave =
      ValueKey<String>('feeding-weight-save');

  /// 确认框标题。
  final Finder confirmTitle = find.text('放弃修改？');


  /// A 档填表面板的 P1（点遮罩）/ P2（下拉）三态守卫。
  ///
  /// 一处 × 一种关法 × 三格：
  /// - S2 有输入 → 点遮罩/下滑不会静默丢数据，必须弹确认；
  /// - S3 继续编辑后 → 面板和输入都还在；
  /// - S4 放弃后 → 面板关掉，且一行没写库。
  Future<void> runSheetCloseGrids(
    WidgetTester tester, {
    required String tag,
    required String gesture,
    required Finder field,
    required String typed,
    required Future<void> Function() noWriteCheck,
  }) async {
    final Finder sheet = find.byType(BottomSheet);
    Future<void> closeByGesture() async {
      if (gesture == 'P1') {
        await tester.tapAt(const Offset(20, 20));
      } else {
        await tester.drag(sheet, const Offset(0, 400));
      }
      await settle(tester);
    }

    // S2/S3：有输入 → 做手势绝不静默丢数据
    await tester.enterText(field, typed);
    await settle(tester);
    await closeByGesture();
    if (gesture == 'P1') {
      // P1 点遮罩走 maybePop → PopScope 拦住弹确认
      expect(confirmTitle, findsOneWidget, reason: '$tag-$gesture-S2 有输入点遮罩没拦');
      expect(sheet, findsOneWidget, reason: '$tag-$gesture-S2 点遮罩静默把面板关了');
      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: '$tag-$gesture-S3');
      expect(sheet, findsOneWidget, reason: '$tag-$gesture-S3 继续编辑后面板关了');
      expect(confirmTitle, findsNothing, reason: '$tag-$gesture-S3 继续编辑后确认框未关');
    } else {
      // P2 表单禁用下拉，防止滚动时误触静默丢数据
      expect(sheet, findsOneWidget, reason: '$tag-$gesture-S2 下拉静默把面板关了');
      expect(confirmTitle, findsNothing, reason: '$tag-$gesture-S2 禁下拉不该弹确认');
    }
    expect(
      tester.widget<TextField>(field).controller?.text,
      typed,
      reason: '$tag-$gesture-S3 手势后输入丢了',
    );

    // S4：点遮罩或按返回 → 弹确认 → 放弃 → 面板关闭且一行不写库
    if (gesture == 'P1') {
      await closeByGesture();
    } else {
      await pressSystemBack(tester);
    }
    expect(confirmTitle, findsOneWidget, reason: '$tag-$gesture-S4 放弃前的确认框没出现');
    await tapDialogAction(tester, <String>['放弃修改', '放弃', '不保存'], why: '$tag-$gesture-S4');
    expect(sheet, findsNothing, reason: '$tag-$gesture-S4 放弃后面板还开着');
    await noWriteCheck();
  }

  // ══════════════════════════════════════════════════════════════════
  // A1 喂食页 · 加一款粮（_FoodFormSheet）
  // ══════════════════════════════════════════════════════════════════
  group('A1 喂食 · 加一款粮弹层', () {
    Future<void> openFoodSheet(WidgetTester tester) async {
      await tester.tap(find.byTooltip('加一款粮'));
      await settle(tester);
    }

    testWidgets('A1-S1 没改就按返回 → 直接关，不弹确认', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(tester, const FeedingPage(petId: 'pet-1'));
      await openFoodSheet(tester);
      expect(find.byKey(kFoodSave), findsOneWidget);

      await pressSystemBack(tester);

      expect(confirmTitle, findsNothing, reason: '没改过不该问');
      expect(find.byKey(kFoodSave), findsNothing, reason: '没改过应直接关');
      expect((await db.select(db.foodItems).get()), isEmpty);
    });

    testWidgets('A1-S2/S3/S4 有修改 → 拦下；继续编辑字还在；放弃不写库',
        (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(tester, const FeedingPage(petId: 'pet-1'));
      await openFoodSheet(tester);

      await tester.enterText(find.byType(TextField).at(0), '测试粮');
      await settle(tester);

      // S2：必须拦住
      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget, reason: 'A1-S2 有输入却没拦');
      expect(find.byKey(kFoodSave), findsOneWidget, reason: 'A1-S2 面板不该关');

      // S3：继续编辑 → 面板在，字没变
      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: 'A1-S3');
      expect(confirmTitle, findsNothing);
      expect(find.byKey(kFoodSave), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).at(0)).controller?.text,
        '测试粮',
        reason: 'A1-S3 继续编辑后输入丢了',
      );

      // S4：放弃 → 关且不写库
      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget);
      await tapDialogAction(tester, <String>['放弃修改', '放弃', '不保存'], why: 'A1-S4');
      expect(find.byKey(kFoodSave), findsNothing);
      expect(find.text('测试粮'), findsNothing);
      expect((await db.select(db.foodItems).get()), isEmpty,
          reason: 'A1-S4 放弃后不该写库');
    });

    testWidgets('A1 打字再删回去 → 不算修改，直接放行', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(tester, const FeedingPage(petId: 'pet-1'));
      await openFoodSheet(tester);

      await tester.enterText(find.byType(TextField).at(0), '测试粮');
      await settle(tester);
      await tester.enterText(find.byType(TextField).at(0), '');
      await settle(tester);

      await pressSystemBack(tester);

      expect(confirmTitle, findsNothing, reason: '改回原值应视为没修改');
      expect(find.byKey(kFoodSave), findsNothing, reason: '应直接关');
    });

    testWidgets('A1 取消按钮存在，且走同一套脏判定', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(tester, const FeedingPage(petId: 'pet-1'));
      await openFoodSheet(tester);

      final Finder cancel = find.widgetWithText(TextButton, '取消');
      expect(cancel, findsOneWidget, reason: 'A1 面板缺「取消」入口');

      // 不脏 → 直接关
      await tester.tap(cancel);
      await settle(tester);
      expect(find.byKey(kFoodSave), findsNothing);
      expect(confirmTitle, findsNothing);

      // 脏 → 先问
      await openFoodSheet(tester);
      await tester.enterText(find.byType(TextField).at(0), '测试粮');
      await settle(tester);
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await settle(tester);
      expect(confirmTitle, findsOneWidget, reason: 'A1 取消按钮没走脏判定');
      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: 'A1 取消→继续');
      expect(find.byKey(kFoodSave), findsOneWidget);
    });

    testWidgets('A1 P1 未改点遮罩可直接关闭', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(tester, const FeedingPage(petId: 'pet-1'));
      await openFoodSheet(tester);

      await tester.tapAt(const Offset(20, 20));
      await settle(tester);
      expect(find.byKey(kFoodSave), findsNothing, reason: 'A1-P1 未改点遮罩应直接关闭');
    });

    testWidgets('A1 P1×S1/S3/S4 点遮罩：没改不问、继续编辑后还在、放弃才关', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(tester, const FeedingPage(petId: 'pet-1'));
      await openFoodSheet(tester);
      await runSheetCloseGrids(
        tester,
        tag: 'A1',
        gesture: 'P1',
        field: find.byType(TextField).at(0),
        typed: '测试粮',
        noWriteCheck: () async {
          expect((await db.select(db.foodItems).get()), isEmpty, reason: 'A1-P1-S4 放弃后不该写库');
        },
      );
    });

    testWidgets('A1 P2×S1/S3/S4 下拉：没改不问、继续编辑后还在、放弃才关', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(tester, const FeedingPage(petId: 'pet-1'));
      await openFoodSheet(tester);
      await runSheetCloseGrids(
        tester,
        tag: 'A1',
        gesture: 'P2',
        field: find.byType(TextField).at(0),
        typed: '测试粮',
        noWriteCheck: () async {
          expect((await db.select(db.foodItems).get()), isEmpty, reason: 'A1-P2-S4 放弃后不该写库');
        },
      );
    });
  });

  // ══════════════════════════════════════════════════════════════════
  // A2 / A3 健康页 · 接种 / 驱虫（_VaccineForm、_DewormForm）
  // ══════════════════════════════════════════════════════════════════
  group('A2 健康 · 记一条接种弹层', () {
    Future<void> openVaccineSheet(WidgetTester tester) async {
      await tester.tap(find.text('记一条接种'));
      await settle(tester);
    }

    testWidgets('A2-S1 没改就按返回 → 直接关，不弹确认', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet();
      await pumpPage(
        tester,
        const HealthCarePage(petId: 'pet-1', petName: '乔治'),
      );
      await openVaccineSheet(tester);
      expect(find.byKey(kVaccineSave), findsOneWidget);

      await pressSystemBack(tester);

      expect(confirmTitle, findsNothing);
      expect(find.byKey(kVaccineSave), findsNothing);
      expect((await db.select(db.vaccines).get()), isEmpty);
    });

    testWidgets('A2-S2/S3/S4 有修改 → 拦下；继续编辑字还在；放弃不写库',
        (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet();
      await pumpPage(
        tester,
        const HealthCarePage(petId: 'pet-1', petName: '乔治'),
      );
      await openVaccineSheet(tester);

      await tester.enterText(find.byType(TextField).at(0), '猫三联');
      await settle(tester);

      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget, reason: 'A2-S2 有输入却没拦');
      expect(find.byKey(kVaccineSave), findsOneWidget);

      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: 'A2-S3');
      expect(confirmTitle, findsNothing);
      expect(find.byKey(kVaccineSave), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).at(0)).controller?.text,
        '猫三联',
        reason: 'A2-S3 继续编辑后输入丢了',
      );

      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget);
      await tapDialogAction(tester, <String>['放弃修改', '放弃', '不保存'], why: 'A2-S4');
      expect(find.byKey(kVaccineSave), findsNothing);
      expect((await db.select(db.vaccines).get()), isEmpty,
          reason: 'A2-S4 放弃后不该写库');
    });

    testWidgets('A2 打字再删回去 → 自动填的下次日期也退回，不算修改',
        (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet();
      await pumpPage(
        tester,
        const HealthCarePage(petId: 'pet-1', petName: '乔治'),
      );
      await openVaccineSheet(tester);

      // 「疫苗名称」里有可识别的间隔（猫三联 → 一年），onChanged 会顺手
      // 把「下次接种」填上 —— 名字删回去时这个派生值必须一起退。
      await tester.enterText(find.byType(TextField).at(0), '猫三联');
      await settle(tester);
      await tester.enterText(find.byType(TextField).at(0), '');
      await settle(tester);

      await pressSystemBack(tester);

      expect(confirmTitle, findsNothing, reason: '改回原值应视为没修改');
      expect(find.byKey(kVaccineSave), findsNothing, reason: '应直接关');
      expect((await db.select(db.vaccines).get()), isEmpty);
    });

    testWidgets('A2 取消按钮存在，且走同一套脏判定', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet();
      await pumpPage(
        tester,
        const HealthCarePage(petId: 'pet-1', petName: '乔治'),
      );
      await openVaccineSheet(tester);

      expect(find.widgetWithText(TextButton, '取消'), findsOneWidget,
          reason: 'A2 面板缺「取消」入口');
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await settle(tester);
      expect(find.byKey(kVaccineSave), findsNothing);
      expect(confirmTitle, findsNothing);

      await openVaccineSheet(tester);
      await tester.enterText(find.byType(TextField).at(0), '猫三联');
      await settle(tester);
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await settle(tester);
      expect(confirmTitle, findsOneWidget, reason: 'A2 取消按钮没走脏判定');
      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: 'A2 取消→继续');
      expect(find.byKey(kVaccineSave), findsOneWidget);
    });

    testWidgets('A2 P1 未改点遮罩可直接关闭', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet();
      await pumpPage(
        tester,
        const HealthCarePage(petId: 'pet-1', petName: '乔治'),
      );
      await openVaccineSheet(tester);

      await tester.tapAt(const Offset(20, 20));
      await settle(tester);
      expect(find.byKey(kVaccineSave), findsNothing, reason: 'A2-P1 未改点遮罩应直接关闭');
    });

    testWidgets('A2 P1×S1/S3/S4 点遮罩：没改不问、继续编辑后还在、放弃才关', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet();
      await pumpPage(tester, const HealthCarePage(petId: 'pet-1', petName: '乔治'));
      await openVaccineSheet(tester);
      await runSheetCloseGrids(
        tester,
        tag: 'A2',
        gesture: 'P1',
        field: find.byType(TextField).at(0),
        typed: '猫三联',
        noWriteCheck: () async {
          expect((await db.select(db.vaccines).get()), isEmpty, reason: 'A2-P1-S4 放弃后不该写库');
        },
      );
    });

    testWidgets('A2 P2×S1/S3/S4 下拉：没改不问、继续编辑后还在、放弃才关', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet();
      await pumpPage(tester, const HealthCarePage(petId: 'pet-1', petName: '乔治'));
      await openVaccineSheet(tester);
      await runSheetCloseGrids(
        tester,
        tag: 'A2',
        gesture: 'P2',
        field: find.byType(TextField).at(0),
        typed: '猫三联',
        noWriteCheck: () async {
          expect((await db.select(db.vaccines).get()), isEmpty, reason: 'A2-P2-S4 放弃后不该写库');
        },
      );
    });
  });

  group('A3 健康 · 记一次驱虫弹层', () {
    Future<void> openDewormSheet(WidgetTester tester) async {
      // 空态时 Tab 文案是「驱虫」（无计数后缀）。
      await tester.tap(find.text('驱虫'));
      await settle(tester);
      await tester.tap(find.text('记一次驱虫'));
      await settle(tester);
    }

    testWidgets('A3-S1 没改就按返回 → 直接关，不弹确认', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(
        tester,
        const HealthCarePage(petId: 'pet-1', petName: '乔治'),
      );
      await openDewormSheet(tester);
      expect(find.byKey(kDewormSave), findsOneWidget);

      await pressSystemBack(tester);

      expect(confirmTitle, findsNothing);
      expect(find.byKey(kDewormSave), findsNothing);
      expect((await db.select(db.dewormings).get()), isEmpty);
    });

    testWidgets('A3-S2/S3/S4 有修改 → 拦下；继续编辑字还在；放弃不写库',
        (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(
        tester,
        const HealthCarePage(petId: 'pet-1', petName: '乔治'),
      );
      await openDewormSheet(tester);

      await tester.enterText(find.byType(TextField).at(0), '塞拉菌素');
      await settle(tester);

      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget, reason: 'A3-S2 有输入却没拦');
      expect(find.byKey(kDewormSave), findsOneWidget);

      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: 'A3-S3');
      expect(confirmTitle, findsNothing);
      expect(find.byKey(kDewormSave), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).at(0)).controller?.text,
        '塞拉菌素',
        reason: 'A3-S3 继续编辑后输入丢了',
      );

      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget);
      await tapDialogAction(tester, <String>['放弃修改', '放弃', '不保存'], why: 'A3-S4');
      expect(find.byKey(kDewormSave), findsNothing);
      expect((await db.select(db.dewormings).get()), isEmpty,
          reason: 'A3-S4 放弃后不该写库');
    });

    testWidgets('A3 取消按钮存在，且走同一套脏判定', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(
        tester,
        const HealthCarePage(petId: 'pet-1', petName: '乔治'),
      );
      await openDewormSheet(tester);

      expect(find.widgetWithText(TextButton, '取消'), findsOneWidget,
          reason: 'A3 面板缺「取消」入口');
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await settle(tester);
      expect(find.byKey(kDewormSave), findsNothing);
      expect(confirmTitle, findsNothing);

      await openDewormSheet(tester);
      await tester.enterText(find.byType(TextField).at(0), '塞拉菌素');
      await settle(tester);
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await settle(tester);
      expect(confirmTitle, findsOneWidget, reason: 'A3 取消按钮没走脏判定');
      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: 'A3 取消→继续');
      expect(find.byKey(kDewormSave), findsOneWidget);
    });

    testWidgets('A3 P1 未改点遮罩可直接关闭', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(
        tester,
        const HealthCarePage(petId: 'pet-1', petName: '乔治'),
      );
      await openDewormSheet(tester);

      await tester.tapAt(const Offset(20, 20));
      await settle(tester);
      expect(find.byKey(kDewormSave), findsNothing, reason: 'A3-P1 未改点遮罩应直接关闭');
    });

    testWidgets('A3 P1×S1/S3/S4 点遮罩：没改不问、继续编辑后还在、放弃才关', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(tester, const HealthCarePage(petId: 'pet-1', petName: '乔治'));
      await openDewormSheet(tester);
      await runSheetCloseGrids(
        tester,
        tag: 'A3',
        gesture: 'P1',
        field: find.byType(TextField).at(0),
        typed: '塞拉菌素',
        noWriteCheck: () async {
          expect((await db.select(db.dewormings).get()), isEmpty, reason: 'A3-P1-S4 放弃后不该写库');
        },
      );
    });

    testWidgets('A3 P2×S1/S3/S4 下拉：没改不问、继续编辑后还在、放弃才关', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(tester, const HealthCarePage(petId: 'pet-1', petName: '乔治'));
      await openDewormSheet(tester);
      await runSheetCloseGrids(
        tester,
        tag: 'A3',
        gesture: 'P2',
        field: find.byType(TextField).at(0),
        typed: '塞拉菌素',
        noWriteCheck: () async {
          expect((await db.select(db.dewormings).get()), isEmpty, reason: 'A3-P2-S4 放弃后不该写库');
        },
      );
    });
  });

  // ══════════════════════════════════════════════════════════════════
  // A4 / A5 用品页 · 改数量与用量 / 添加用品（_SupplyForm）
  // ══════════════════════════════════════════════════════════════════
  group('A4 用品 · 改数量与用量弹层', () {
    Future<void> seedSupply(WidgetTester tester) async {
      await seedPet();
      await tester.runAsync(() async {
        await SuppliesRepository(db).addSupply(
          petId: 'pet-1',
          name: '猫粮',
          category: 'food',
          unitName: 'g',
          totalUnits: 1000,
          remainingUnits: 800,
          usagePerDay: 50,
          id: 'sup-1',
        );
      });
    }

    Future<void> openEditSheet(WidgetTester tester) async {
      await tester.tap(find.text('管理'));
      await settle(tester);
      await tester.tap(find.text('改数量与用量'));
      await settle(tester);
    }

    testWidgets('A4-S1 没改就按返回 → 直接关，不弹确认', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedSupply(tester);
      await pumpPage(tester, const SuppliesPage());
      await openEditSheet(tester);
      expect(find.text('改数量与用量'), findsWidgets);

      await pressSystemBack(tester);

      expect(confirmTitle, findsNothing);
      expect(find.text('改数量与用量'), findsNothing, reason: '没改过应直接关');
      final List<Supply> rows = await db.select(db.supplies).get();
      expect(rows.length, 1);
      expect(rows.single.remainingUnits, 800);
    });

    testWidgets('A4-S2/S3/S4 有修改 → 拦下；继续编辑字还在；放弃不写库',
        (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedSupply(tester);
      await pumpPage(tester, const SuppliesPage());
      await openEditSheet(tester);

      // 第 3 个输入框＝「现在剩」
      await tester.enterText(find.byType(TextField).at(2), '700');
      await settle(tester);

      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget, reason: 'A4-S2 有输入却没拦');

      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: 'A4-S3');
      expect(confirmTitle, findsNothing);
      expect(
        tester.widget<TextField>(find.byType(TextField).at(2)).controller?.text,
        '700',
        reason: 'A4-S3 继续编辑后输入丢了',
      );

      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget);
      await tapDialogAction(tester, <String>['放弃修改', '放弃', '不保存'], why: 'A4-S4');
      final List<Supply> rows = await db.select(db.supplies).get();
      expect(rows.length, 1, reason: 'A4-S4 放弃后不该写库');
      expect(rows.single.remainingUnits, 800, reason: 'A4-S4 剩余量被写改了');
    });

    testWidgets('A4 取消按钮存在，且走同一套脏判定', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedSupply(tester);
      await pumpPage(tester, const SuppliesPage());
      await openEditSheet(tester);

      expect(find.widgetWithText(TextButton, '取消'), findsOneWidget,
          reason: 'A4 面板缺「取消」入口');
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await settle(tester);
      expect(find.text('改数量与用量'), findsNothing, reason: '不脏时取消应直接关');
      expect(confirmTitle, findsNothing);

      await openEditSheet(tester);
      await tester.enterText(find.byType(TextField).at(2), '700');
      await settle(tester);
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await settle(tester);
      expect(confirmTitle, findsOneWidget, reason: 'A4 取消按钮没走脏判定');
      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: 'A4 取消→继续');
      expect(find.text('改数量与用量'), findsWidgets);
    });

    testWidgets('A4 P1 未改点遮罩可直接关闭', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedSupply(tester);
      await pumpPage(tester, const SuppliesPage());
      await openEditSheet(tester);

      await tester.tapAt(const Offset(20, 20));
      await settle(tester);
      expect(find.text('改数量与用量'), findsNothing, reason: 'A4-P1 未改点遮罩应直接关闭');
    });

    testWidgets('A4 P1×S1/S3/S4 点遮罩：没改不问、继续编辑后还在、放弃才关', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedSupply(tester);
      await pumpPage(tester, const SuppliesPage());
      await openEditSheet(tester);
      await runSheetCloseGrids(
        tester,
        tag: 'A4',
        gesture: 'P1',
        field: find.byType(TextField).at(2),
        typed: '700',
        noWriteCheck: () async {
          final List<Supply> rows = await db.select(db.supplies).get();
          expect(rows.length, 1, reason: 'A4-P1-S4 放弃后不该写库');
          expect(rows.single.remainingUnits, 800, reason: 'A4-P1-S4 剩余量被写改了');
        },
      );
    });

    testWidgets('A4 P2×S1/S3/S4 下拉：没改不问、继续编辑后还在、放弃才关', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedSupply(tester);
      await pumpPage(tester, const SuppliesPage());
      await openEditSheet(tester);
      await runSheetCloseGrids(
        tester,
        tag: 'A4',
        gesture: 'P2',
        field: find.byType(TextField).at(2),
        typed: '700',
        noWriteCheck: () async {
          final List<Supply> rows = await db.select(db.supplies).get();
          expect(rows.length, 1, reason: 'A4-P2-S4 放弃后不该写库');
          expect(rows.single.remainingUnits, 800, reason: 'A4-P2-S4 剩余量被写改了');
        },
      );
    });
  });

  group('A5 用品 · 添加用品弹层', () {
    // 无用品时 FAB 不渲染（showFab = petCount > 0 && !isEmpty），走空态按钮。
    Future<void> openAddSheet(WidgetTester tester) async {
      await tester.tap(find.text('添加第一件用品'));
      await settle(tester);
    }

    testWidgets('A5-S1 没改就按返回 → 直接关，不弹确认', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet();
      await pumpPage(tester, const SuppliesPage());
      await openAddSheet(tester);
      expect(find.text('添加用品'), findsOneWidget);

      await pressSystemBack(tester);

      expect(confirmTitle, findsNothing);
      expect(find.text('添加用品'), findsNothing, reason: '没改过应直接关');
      expect((await db.select(db.supplies).get()), isEmpty);
    });

    testWidgets('A5-S2/S3/S4 有修改 → 拦下；继续编辑字还在；放弃不写库',
        (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet();
      await pumpPage(tester, const SuppliesPage());
      await openAddSheet(tester);

      await tester.enterText(find.byType(TextField).at(0), '猫砂');
      await settle(tester);

      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget, reason: 'A5-S2 有输入却没拦');
      expect(find.text('添加用品'), findsOneWidget);

      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: 'A5-S3');
      expect(confirmTitle, findsNothing);
      expect(find.text('添加用品'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).at(0)).controller?.text,
        '猫砂',
        reason: 'A5-S3 继续编辑后输入丢了',
      );

      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget);
      await tapDialogAction(tester, <String>['放弃修改', '放弃', '不保存'], why: 'A5-S4');
      expect(find.text('添加用品'), findsNothing);
      expect((await db.select(db.supplies).get()), isEmpty,
          reason: 'A5-S4 放弃后不该写库');
    });

    testWidgets('A5 取消按钮存在，且走同一套脏判定', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet();
      await pumpPage(tester, const SuppliesPage());
      await openAddSheet(tester);

      expect(find.widgetWithText(TextButton, '取消'), findsOneWidget,
          reason: 'A5 面板缺「取消」入口');
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await settle(tester);
      expect(find.text('添加用品'), findsNothing);
      expect(confirmTitle, findsNothing);

      await openAddSheet(tester);
      await tester.enterText(find.byType(TextField).at(0), '猫砂');
      await settle(tester);
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await settle(tester);
      expect(confirmTitle, findsOneWidget, reason: 'A5 取消按钮没走脏判定');
      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: 'A5 取消→继续');
      expect(find.text('添加用品'), findsOneWidget);
    });

    testWidgets('A5 P1 未改点遮罩可直接关闭', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet();
      await pumpPage(tester, const SuppliesPage());
      await openAddSheet(tester);

      await tester.tapAt(const Offset(20, 20));
      await settle(tester);
      expect(find.text('添加用品'), findsNothing, reason: 'A5-P1 未改点遮罩应直接关闭');
    });

    testWidgets('A5 P1×S1/S3/S4 点遮罩：没改不问、继续编辑后还在、放弃才关', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet();
      await pumpPage(tester, const SuppliesPage());
      await openAddSheet(tester);
      await runSheetCloseGrids(
        tester,
        tag: 'A5',
        gesture: 'P1',
        field: find.byType(TextField).at(0),
        typed: '猫砂',
        noWriteCheck: () async {
          expect((await db.select(db.supplies).get()), isEmpty, reason: 'A5-P1-S4 放弃后不该写库');
        },
      );
    });

    testWidgets('A5 P2×S1/S3/S4 下拉：没改不问、继续编辑后还在、放弃才关', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet();
      await pumpPage(tester, const SuppliesPage());
      await openAddSheet(tester);
      await runSheetCloseGrids(
        tester,
        tag: 'A5',
        gesture: 'P2',
        field: find.byType(TextField).at(0),
        typed: '猫砂',
        noWriteCheck: () async {
          expect((await db.select(db.supplies).get()), isEmpty, reason: 'A5-P2-S4 放弃后不该写库');
        },
      );
    });
  });

  // ══════════════════════════════════════════════════════════════════
  // A8 / A9 今日页 · 快速记 / 记录体重
  // ══════════════════════════════════════════════════════════════════
  group('A8 今日 · 快速记弹层', () {
    const String kMetrics = '["weight","water","stool","food"]';

    Future<void> openWaterSheet(WidgetTester tester) async {
      // 只点卡片，不碰 FAB（那个开的是另一个 QuickLogSheet，不属本卡）。
      await tester.tap(find.byKey(const ValueKey<String>('today-card-water')));
      await settle(tester);
    }

    testWidgets('A8-S1 没改就按返回 → 直接关，不弹确认', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(metrics: kMetrics, withWeight: true);
      await pumpPage(tester, const TodayPage());
      await openWaterSheet(tester);
      expect(find.byKey(kQuickLogSave), findsOneWidget);

      await pressSystemBack(tester);

      expect(confirmTitle, findsNothing);
      expect(find.byKey(kQuickLogSave), findsNothing);
      expect((await db.select(db.dailyLogs).get()), isEmpty);
    });

    testWidgets('A8-S2/S3/S4 有修改 → 拦下；继续编辑字还在；放弃不写库',
        (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(metrics: kMetrics, withWeight: true);
      await pumpPage(tester, const TodayPage());
      await openWaterSheet(tester);

      // 只碰 TextField：chip / 预设档一点就直接落库并 pop。
      await tester.enterText(find.byType(TextField).first, '120');
      await settle(tester);

      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget, reason: 'A8-S2 有输入却没拦');
      expect(find.byKey(kQuickLogSave), findsOneWidget);

      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: 'A8-S3');
      expect(confirmTitle, findsNothing);
      expect(find.byKey(kQuickLogSave), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller?.text,
        '120',
        reason: 'A8-S3 继续编辑后输入丢了',
      );

      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget);
      await tapDialogAction(tester, <String>['放弃修改', '放弃', '不保存'], why: 'A8-S4');
      expect(find.byKey(kQuickLogSave), findsNothing);
      expect((await db.select(db.dailyLogs).get()), isEmpty,
          reason: 'A8-S4 放弃后不该写库');
    });

    testWidgets('A8 取消按钮存在，且走同一套脏判定', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(metrics: kMetrics, withWeight: true);
      await pumpPage(tester, const TodayPage());
      await openWaterSheet(tester);

      expect(find.widgetWithText(TextButton, '取消'), findsOneWidget,
          reason: 'A8 面板缺「取消」入口');
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await settle(tester);
      expect(find.byKey(kQuickLogSave), findsNothing);
      expect(confirmTitle, findsNothing);

      await openWaterSheet(tester);
      await tester.enterText(find.byType(TextField).first, '120');
      await settle(tester);
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await settle(tester);
      expect(confirmTitle, findsOneWidget, reason: 'A8 取消按钮没走脏判定');
      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: 'A8 取消→继续');
      expect(find.byKey(kQuickLogSave), findsOneWidget);
    });

    testWidgets('A8 P1 未改点遮罩可直接关闭', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(metrics: kMetrics, withWeight: true);
      await pumpPage(tester, const TodayPage());
      await openWaterSheet(tester);

      await tester.tapAt(const Offset(20, 20));
      await settle(tester);
      expect(find.byKey(kQuickLogSave), findsNothing, reason: 'A8-P1 未改点遮罩应直接关闭');
    });

    testWidgets('A8 P1×S1/S3/S4 点遮罩：没改不问、继续编辑后还在、放弃才关', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(metrics: kMetrics, withWeight: true);
      await pumpPage(tester, const TodayPage());
      await openWaterSheet(tester);
      await runSheetCloseGrids(
        tester,
        tag: 'A8',
        gesture: 'P1',
        field: find.byType(TextField).first,
        typed: '120',
        noWriteCheck: () async {
          expect((await db.select(db.dailyLogs).get()), isEmpty, reason: 'A8-P1-S4 放弃后不该写库');
        },
      );
    });

    testWidgets('A8 P2×S1/S3/S4 下拉：没改不问、继续编辑后还在、放弃才关', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(metrics: kMetrics, withWeight: true);
      await pumpPage(tester, const TodayPage());
      await openWaterSheet(tester);
      await runSheetCloseGrids(
        tester,
        tag: 'A8',
        gesture: 'P2',
        field: find.byType(TextField).first,
        typed: '120',
        noWriteCheck: () async {
          expect((await db.select(db.dailyLogs).get()), isEmpty, reason: 'A8-P2-S4 放弃后不该写库');
        },
      );
    });
  });

  group('A9 今日 · 记录体重弹层', () {
    Future<void> openWeightSheet(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey<String>('today-card-weight')));
      await settle(tester);
    }

    testWidgets('A9-S1 没改就按返回 → 直接关，不弹确认', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(metrics: '["weight","water"]', withWeight: true);
      await pumpPage(tester, const TodayPage());
      await openWeightSheet(tester);
      expect(find.byKey(kTodayWeightSave), findsOneWidget);

      await pressSystemBack(tester);

      expect(confirmTitle, findsNothing);
      expect(find.byKey(kTodayWeightSave), findsNothing);
      final List<Weight> rows = await db.select(db.weights).get();
      expect(rows.length, 1, reason: '本来就有 1 条体重，多出来就是写了库');
    });

    testWidgets('A9-S2/S3/S4 有修改 → 拦下；继续编辑字还在；放弃不写库',
        (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(metrics: '["weight","water"]', withWeight: true);
      await pumpPage(tester, const TodayPage());
      await openWeightSheet(tester);

      await tester.enterText(find.byType(TextField).first, '3.8');
      await settle(tester);

      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget, reason: 'A9-S2 有输入却没拦');
      expect(find.byKey(kTodayWeightSave), findsOneWidget);

      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: 'A9-S3');
      expect(confirmTitle, findsNothing);
      expect(find.byKey(kTodayWeightSave), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller?.text,
        '3.8',
        reason: 'A9-S3 继续编辑后输入丢了',
      );

      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget);
      await tapDialogAction(tester, <String>['放弃修改', '放弃', '不保存'], why: 'A9-S4');
      expect(find.byKey(kTodayWeightSave), findsNothing);
      final List<Weight> rows = await db.select(db.weights).get();
      expect(rows.length, 1, reason: 'A9-S4 放弃后不该写库');
    });

    testWidgets('A9 取消按钮存在，且走同一套脏判定', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(metrics: '["weight","water"]', withWeight: true);
      await pumpPage(tester, const TodayPage());
      await openWeightSheet(tester);

      expect(find.widgetWithText(TextButton, '取消'), findsOneWidget,
          reason: 'A9 面板缺「取消」入口');
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await settle(tester);
      expect(find.byKey(kTodayWeightSave), findsNothing);
      expect(confirmTitle, findsNothing);

      await openWeightSheet(tester);
      await tester.enterText(find.byType(TextField).first, '3.8');
      await settle(tester);
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await settle(tester);
      expect(confirmTitle, findsOneWidget, reason: 'A9 取消按钮没走脏判定');
      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: 'A9 取消→继续');
      expect(find.byKey(kTodayWeightSave), findsOneWidget);
    });

    testWidgets('A9 P1 未改点遮罩可直接关闭', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(metrics: '["weight","water"]', withWeight: true);
      await pumpPage(tester, const TodayPage());
      await openWeightSheet(tester);

      await tester.tapAt(const Offset(20, 20));
      await settle(tester);
      expect(find.byKey(kTodayWeightSave), findsNothing,
          reason: 'A9-P1 未改点遮罩应直接关闭');
    });

    testWidgets('A9 P1×S1/S3/S4 点遮罩：没改不问、继续编辑后还在、放弃才关', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(metrics: '["weight","water"]', withWeight: true);
      await pumpPage(tester, const TodayPage());
      await openWeightSheet(tester);
      await runSheetCloseGrids(
        tester,
        tag: 'A9',
        gesture: 'P1',
        field: find.byType(TextField).first,
        typed: '3.8',
        noWriteCheck: () async {
          final List<Weight> rows = await db.select(db.weights).get();
          expect(rows.length, 1, reason: 'A9-P1-S4 放弃后不该写库');
        },
      );
    });

    testWidgets('A9 P2×S1/S3/S4 下拉：没改不问、继续编辑后还在、放弃才关', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(metrics: '["weight","water"]', withWeight: true);
      await pumpPage(tester, const TodayPage());
      await openWeightSheet(tester);
      await runSheetCloseGrids(
        tester,
        tag: 'A9',
        gesture: 'P2',
        field: find.byType(TextField).first,
        typed: '3.8',
        noWriteCheck: () async {
          final List<Weight> rows = await db.select(db.weights).get();
          expect(rows.length, 1, reason: 'A9-P2-S4 放弃后不该写库');
        },
      );
    });
  });

  // ══════════════════════════════════════════════════════════════════
  // A10 体重页 · 记录体重弹层（builder 内联，StatefulBuilder）
  // ══════════════════════════════════════════════════════════════════
  group('A10 体重页 · 记录体重弹层', () {
    Future<void> openSheet(WidgetTester tester) async {
      await tester.tap(find.byTooltip('记录体重'));
      await settle(tester);
    }

    Finder sheetSave() => find.widgetWithText(FilledButton, '记下');

    testWidgets('A10-S1 预填值不算修改 → 直接关，不弹确认',
        (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(tester, const WeightPage(petId: 'pet-1'));
      await openSheet(tester);
      expect(sheetSave(), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller?.text,
        '5.10',
        reason: '预填的是上次体重（kg 两位小数口径）',
      );

      await pressSystemBack(tester);

      expect(confirmTitle, findsNothing, reason: '预填值不是「用户改的」');
      expect(sheetSave(), findsNothing);
      expect((await db.select(db.weights).get()).length, 1);
    });

    testWidgets('A10-S2/S3/S4 有修改 → 拦下；继续编辑字还在；放弃不写库',
        (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(tester, const WeightPage(petId: 'pet-1'));
      await openSheet(tester);

      await tester.enterText(find.byType(TextField).first, '6.2');
      await settle(tester);

      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget, reason: 'A10-S2 有输入却没拦');
      expect(sheetSave(), findsOneWidget);

      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: 'A10-S3');
      expect(confirmTitle, findsNothing);
      expect(sheetSave(), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller?.text,
        '6.2',
        reason: 'A10-S3 继续编辑后输入丢了',
      );

      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget);
      await tapDialogAction(tester, <String>['放弃修改', '放弃', '不保存'], why: 'A10-S4');
      expect(sheetSave(), findsNothing);
      final List<Weight> rows = await db.select(db.weights).get();
      expect(rows.length, 1, reason: 'A10-S4 放弃后不该写库');
      expect(rows.single.grams, 5100, reason: 'A10-S4 体重被写改了');
    });

    testWidgets('A10 取消按钮存在，且走同一套脏判定', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(tester, const WeightPage(petId: 'pet-1'));
      await openSheet(tester);

      expect(find.widgetWithText(TextButton, '取消'), findsOneWidget,
          reason: 'A10 面板缺「取消」入口');
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await settle(tester);
      expect(sheetSave(), findsNothing);
      expect(confirmTitle, findsNothing);

      await openSheet(tester);
      await tester.enterText(find.byType(TextField).first, '6.2');
      await settle(tester);
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await settle(tester);
      expect(confirmTitle, findsOneWidget, reason: 'A10 取消按钮没走脏判定');
      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: 'A10 取消→继续');
      expect(sheetSave(), findsOneWidget);
    });

    testWidgets('A10 P1 未改点遮罩可直接关闭', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(tester, const WeightPage(petId: 'pet-1'));
      await openSheet(tester);

      await tester.tapAt(const Offset(20, 20));
      await settle(tester);
      expect(sheetSave(), findsNothing, reason: 'A10-P1 未改点遮罩应直接关闭');
    });

    testWidgets('A10 P1×S1/S3/S4 点遮罩：没改不问、继续编辑后还在、放弃才关', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(tester, const WeightPage(petId: 'pet-1'));
      await openSheet(tester);
      await runSheetCloseGrids(
        tester,
        tag: 'A10',
        gesture: 'P1',
        field: find.byType(TextField).first,
        typed: '6.2',
        noWriteCheck: () async {
          final List<Weight> rows = await db.select(db.weights).get();
          expect(rows.length, 1, reason: 'A10-P1-S4 放弃后不该写库');
          expect(rows.single.grams, 5100, reason: 'A10-P1-S4 体重被写改了');
        },
      );
    });

    testWidgets('A10 P2×S1/S3/S4 下拉：没改不问、继续编辑后还在、放弃才关', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(tester, const WeightPage(petId: 'pet-1'));
      await openSheet(tester);
      await runSheetCloseGrids(
        tester,
        tag: 'A10',
        gesture: 'P2',
        field: find.byType(TextField).first,
        typed: '6.2',
        noWriteCheck: () async {
          final List<Weight> rows = await db.select(db.weights).get();
          expect(rows.length, 1, reason: 'A10-P2-S4 放弃后不该写库');
          expect(rows.single.grams, 5100, reason: 'A10-P2-S4 体重被写改了');
        },
      );
    });
  });

  // ══════════════════════════════════════════════════════════════════
  // D1 喂食页 · 记录体重对话框
  // ══════════════════════════════════════════════════════════════════
  group('D1 喂食 · 记录体重对话框', () {
    Future<void> openDialog(WidgetTester tester) async {
      await tester.tap(find.text('更新'));
      await settle(tester);
    }

    testWidgets('D1-S1 没改就按返回 → 直接关，不弹确认', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(tester, const FeedingPage(petId: 'pet-1'));
      await openDialog(tester);
      expect(find.byKey(kFeedWeightSave), findsOneWidget);

      await pressSystemBack(tester);

      expect(confirmTitle, findsNothing);
      expect(find.byKey(kFeedWeightSave), findsNothing);
      expect((await db.select(db.weights).get()).length, 1);
    });

    testWidgets('D1-S2/S3/S4 输入后按返回不丢，放弃不写库', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(tester, const FeedingPage(petId: 'pet-1'));
      await openDialog(tester);

      await tester.enterText(find.byType(TextField).first, '5.2');
      await settle(tester);

      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget, reason: 'D1-S2 输入后按返回被静默丢弃');
      expect(find.byKey(kFeedWeightSave), findsOneWidget);

      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: 'D1-S3');
      expect(confirmTitle, findsNothing);
      expect(find.byKey(kFeedWeightSave), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller?.text,
        '5.2',
        reason: 'D1-S3 继续编辑后输入丢了',
      );

      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget);
      await tapDialogAction(tester, <String>['放弃修改', '放弃', '不保存'], why: 'D1-S4');
      expect(find.byKey(kFeedWeightSave), findsNothing);
      final List<Weight> rows = await db.select(db.weights).get();
      expect(rows.length, 1, reason: 'D1-S4 放弃后不该写库');
      expect(rows.single.grams, 5100);
    });

    testWidgets('D1 P1 点遮罩也走确认（不会静默丢输入）', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(tester, const FeedingPage(petId: 'pet-1'));
      await openDialog(tester);

      await tester.enterText(find.byType(TextField).first, '5.2');
      await settle(tester);

      await tester.tapAt(const Offset(20, 20));
      await settle(tester);

      expect(confirmTitle, findsOneWidget, reason: 'D1-P1 点遮罩静默丢了输入');
      expect(find.byKey(kFeedWeightSave), findsOneWidget);
      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: 'D1-P1 继续');
      expect(find.byKey(kFeedWeightSave), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller?.text,
        '5.2',
      );
    });

    testWidgets('D1 P1×S1 没输入点遮罩 → 直接关，不弹确认',
        (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(tester, const FeedingPage(petId: 'pet-1'));
      await openDialog(tester);
      expect(find.byKey(kFeedWeightSave), findsOneWidget);

      await tester.tapAt(const Offset(20, 20));
      await settle(tester);

      expect(confirmTitle, findsNothing, reason: 'D1-P1-S1 没改过不该问');
      expect(find.byKey(kFeedWeightSave), findsNothing,
          reason: 'D1-P1-S1 点遮罩应直接关');
      expect((await db.select(db.weights).get()).length, 1);
    });

    testWidgets('D1 P1×S3/S4 有输入点遮罩先问：继续编辑字还在，放弃不写库',
        (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedPet(withWeight: true);
      await pumpPage(tester, const FeedingPage(petId: 'pet-1'));
      await openDialog(tester);

      await tester.enterText(find.byType(TextField).first, '5.3');
      await settle(tester);

      // S3：点遮罩 → 确认框 → 继续编辑
      await tester.tapAt(const Offset(20, 20));
      await settle(tester);
      expect(confirmTitle, findsOneWidget, reason: 'D1-P1-S2 点遮罩静默丢了输入');
      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: 'D1-P1-S3');
      expect(confirmTitle, findsNothing);
      expect(find.byKey(kFeedWeightSave), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller?.text,
        '5.3',
        reason: 'D1-P1-S3 继续编辑后输入丢了',
      );

      // S4：再点遮罩 → 放弃
      await tester.tapAt(const Offset(20, 20));
      await settle(tester);
      expect(confirmTitle, findsOneWidget);
      await tapDialogAction(tester, <String>['放弃修改', '放弃', '不保存'], why: 'D1-P1-S4');
      expect(find.byKey(kFeedWeightSave), findsNothing,
          reason: 'D1-P1-S4 放弃后对话框还开着');
      final List<Weight> rows = await db.select(db.weights).get();
      expect(rows.length, 1, reason: 'D1-P1-S4 放弃后不该写库');
      expect(rows.single.grams, 5100, reason: 'D1-P1-S4 体重被写改了');
    });
  });

  // ══════════════════════════════════════════════════════════════════
  // D2 / D3 用品页 · 补货 / 用掉一些对话框
  // ══════════════════════════════════════════════════════════════════
  group('D2 用品 · 补货对话框', () {
    Future<void> seedSupply(WidgetTester tester) async {
      await seedPet();
      await tester.runAsync(() async {
        await SuppliesRepository(db).addSupply(
          petId: 'pet-1',
          name: '猫粮',
          category: 'food',
          unitName: 'g',
          totalUnits: 1000,
          remainingUnits: 800,
          usagePerDay: 50,
          id: 'sup-1',
        );
      });
    }

    Future<void> openDialog(WidgetTester tester) async {
      await tester.tap(find.text('管理'));
      await settle(tester);
      await tester.tap(find.text('补货了'));
      await settle(tester);
    }

    Finder confirmButton() => find.widgetWithText(FilledButton, '确认');

    testWidgets('D2-S1 没填就按返回 → 直接关，不弹确认', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedSupply(tester);
      await pumpPage(tester, const SuppliesPage());
      await openDialog(tester);
      expect(find.text('补货'), findsOneWidget);

      await pressSystemBack(tester);

      expect(confirmTitle, findsNothing);
      expect(find.text('补货'), findsNothing);
      expect((await db.select(db.supplies).get()).single.remainingUnits, 800);
      expect((await db.select(db.supplyPurchases).get()), isEmpty);
    });

    testWidgets('D2-S2/S3/S4 输入后按返回不丢，放弃不写库', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedSupply(tester);
      await pumpPage(tester, const SuppliesPage());
      await openDialog(tester);

      await tester.enterText(find.byType(TextField).first, '500');
      await settle(tester);

      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget, reason: 'D2-S2 输入后按返回被静默丢弃');
      expect(confirmButton(), findsOneWidget);

      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: 'D2-S3');
      expect(confirmTitle, findsNothing);
      expect(find.text('补货'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller?.text,
        '500',
        reason: 'D2-S3 继续编辑后输入丢了',
      );

      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget);
      await tapDialogAction(tester, <String>['放弃修改', '放弃', '不保存'], why: 'D2-S4');
      expect(find.text('补货'), findsNothing);
      expect((await db.select(db.supplies).get()).single.remainingUnits, 800,
          reason: 'D2-S4 剩余量被写改了');
      expect((await db.select(db.supplyPurchases).get()), isEmpty,
          reason: 'D2-S4 放弃后不该记进货');
    });

    testWidgets('D2 P1×S1/S2 点遮罩：没填 / 填了都不关，也不问',
        (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedSupply(tester);
      await pumpPage(tester, const SuppliesPage());
      await openDialog(tester);
      expect(find.text('补货'), findsOneWidget);

      // S1：没填
      await tester.tapAt(const Offset(20, 20));
      await settle(tester);
      expect(confirmTitle, findsNothing, reason: 'D2-P1-S1 没填过不该问');
      expect(find.text('补货'), findsOneWidget,
          reason: 'D2-P1-S1 点遮罩把对话框关了');
      expect(confirmButton(), findsOneWidget);

      // S2：填了但不保存
      await tester.enterText(find.byType(TextField).first, '500');
      await settle(tester);
      await tester.tapAt(const Offset(20, 20));
      await settle(tester);
      expect(find.text('补货'), findsOneWidget,
          reason: 'D2-P1-S2 点遮罩把对话框关了');
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller?.text,
        '500',
        reason: 'D2-P1-S2 点遮罩把输入丢了',
      );
      expect(confirmButton(), findsOneWidget);
      expect((await db.select(db.supplies).get()).single.remainingUnits, 800,
          reason: 'D2-P1-S2 剩余量被写改了');
      expect((await db.select(db.supplyPurchases).get()), isEmpty,
          reason: 'D2-P1-S2 放弃后不该记进货');
    });

    testWidgets('D2 P1×S3/S4 继续编辑后点遮罩仍在；放弃后关且不写库',
        (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedSupply(tester);
      await pumpPage(tester, const SuppliesPage());
      await openDialog(tester);

      await tester.enterText(find.byType(TextField).first, '500');
      await settle(tester);

      // S3
      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget);
      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: 'D2-P1-S3');
      await tester.tapAt(const Offset(20, 20));
      await settle(tester);
      expect(find.text('补货'), findsOneWidget,
          reason: 'D2-P1-S3 继续编辑后点遮罩把对话框关了');
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller?.text,
        '500',
        reason: 'D2-P1-S3 继续编辑后输入丢了',
      );

      // S4：再点一次遮罩（仍无反应），再走显式入口放弃
      await tester.tapAt(const Offset(20, 20));
      await settle(tester);
      expect(find.text('补货'), findsOneWidget);
      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget);
      await tapDialogAction(tester, <String>['放弃修改', '放弃', '不保存'], why: 'D2-P1-S4');
      expect(find.text('补货'), findsNothing,
          reason: 'D2-P1-S4 放弃后对话框还开着');
      expect((await db.select(db.supplies).get()).single.remainingUnits, 800,
          reason: 'D2-P1-S4 放弃后剩余量被写改了');
      expect((await db.select(db.supplyPurchases).get()), isEmpty,
          reason: 'D2-P1-S4 放弃后不该记进货');
    });
  });

  group('D3 用品 · 用掉一些对话框', () {
    Future<void> seedSupply(WidgetTester tester) async {
      await seedPet();
      await tester.runAsync(() async {
        await SuppliesRepository(db).addSupply(
          petId: 'pet-1',
          name: '猫粮',
          category: 'food',
          unitName: 'g',
          totalUnits: 1000,
          remainingUnits: 800,
          usagePerDay: 50,
          id: 'sup-1',
        );
      });
    }

    Future<void> openDialog(WidgetTester tester) async {
      await tester.tap(find.text('管理'));
      await settle(tester);
      await tester.tap(find.text('记用掉一些'));
      await settle(tester);
    }

    testWidgets('D3-S1 没填就按返回 → 直接关，不弹确认', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedSupply(tester);
      await pumpPage(tester, const SuppliesPage());
      await openDialog(tester);
      expect(find.text('用掉一些'), findsOneWidget);

      await pressSystemBack(tester);

      expect(confirmTitle, findsNothing);
      expect(find.text('用掉一些'), findsNothing);
      expect((await db.select(db.supplies).get()).single.remainingUnits, 800);
    });

    testWidgets('D3-S2/S3/S4 输入后按返回不丢，放弃不写库', (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedSupply(tester);
      await pumpPage(tester, const SuppliesPage());
      await openDialog(tester);

      await tester.enterText(find.byType(TextField).first, '30');
      await settle(tester);

      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget, reason: 'D3-S2 输入后按返回被静默丢弃');
      expect(find.text('用掉一些'), findsOneWidget);

      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: 'D3-S3');
      expect(confirmTitle, findsNothing);
      expect(find.text('用掉一些'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller?.text,
        '30',
        reason: 'D3-S3 继续编辑后输入丢了',
      );

      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget);
      await tapDialogAction(tester, <String>['放弃修改', '放弃', '不保存'], why: 'D3-S4');
      expect(find.text('用掉一些'), findsNothing);
      expect((await db.select(db.supplies).get()).single.remainingUnits, 800,
          reason: 'D3-S4 剩余量被写改了');
    });

    testWidgets('D3 P1×S1/S2 点遮罩：没填 / 填了都不关，也不问',
        (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedSupply(tester);
      await pumpPage(tester, const SuppliesPage());
      await openDialog(tester);
      expect(find.text('用掉一些'), findsOneWidget);

      // S1：没填
      await tester.tapAt(const Offset(20, 20));
      await settle(tester);
      expect(confirmTitle, findsNothing, reason: 'D3-P1-S1 没填过不该问');
      expect(find.text('用掉一些'), findsOneWidget,
          reason: 'D3-P1-S1 点遮罩把对话框关了');
      expect(find.widgetWithText(FilledButton, '确认'), findsOneWidget);

      // S2：填了但不保存
      await tester.enterText(find.byType(TextField).first, '30');
      await settle(tester);
      await tester.tapAt(const Offset(20, 20));
      await settle(tester);
      expect(find.text('用掉一些'), findsOneWidget,
          reason: 'D3-P1-S2 点遮罩把对话框关了');
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller?.text,
        '30',
        reason: 'D3-P1-S2 点遮罩把输入丢了',
      );
      expect(find.widgetWithText(FilledButton, '确认'), findsOneWidget);
      expect((await db.select(db.supplies).get()).single.remainingUnits, 800,
          reason: 'D3-P1-S2 剩余量被写改了');
      expect((await db.select(db.supplyPurchases).get()), isEmpty,
          reason: 'D3-P1-S2 不该记进货');
    });

    testWidgets('D3 P1×S3/S4 继续编辑后点遮罩仍在；放弃后关且不写库',
        (WidgetTester tester) async {
      useTallCanvas(tester);
      await seedSupply(tester);
      await pumpPage(tester, const SuppliesPage());
      await openDialog(tester);

      await tester.enterText(find.byType(TextField).first, '30');
      await settle(tester);

      // S3
      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget);
      await tapDialogAction(tester, <String>['继续编辑', '取消'], why: 'D3-P1-S3');
      await tester.tapAt(const Offset(20, 20));
      await settle(tester);
      expect(find.text('用掉一些'), findsOneWidget,
          reason: 'D3-P1-S3 继续编辑后点遮罩把对话框关了');
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller?.text,
        '30',
        reason: 'D3-P1-S3 继续编辑后输入丢了',
      );

      // S4：再点一次遮罩（仍无反应），再走显式入口放弃
      await tester.tapAt(const Offset(20, 20));
      await settle(tester);
      expect(find.text('用掉一些'), findsOneWidget);
      await pressSystemBack(tester);
      expect(confirmTitle, findsOneWidget);
      await tapDialogAction(tester, <String>['放弃修改', '放弃', '不保存'], why: 'D3-P1-S4');
      expect(find.text('用掉一些'), findsNothing,
          reason: 'D3-P1-S4 放弃后对话框还开着');
      expect((await db.select(db.supplies).get()).single.remainingUnits, 800,
          reason: 'D3-P1-S4 放弃后剩余量被写改了');
      
    });
  });
}
