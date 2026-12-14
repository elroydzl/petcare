import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/dosing/presentation/medication_page.dart';
import 'package:petcare/features/supplies/data/supply_repository.dart';
import 'package:petcare/features/feeding/presentation/feeding_page.dart';
import 'package:petcare/features/pets/presentation/archived_pets_page.dart';
import 'package:petcare/features/pets/presentation/pet_detail_page.dart';
import 'package:petcare/features/reminders/presentation/reminder_page.dart';
import 'package:petcare/features/today/presentation/today_page.dart';
import 'package:petcare/features/supplies/presentation/supplies_page.dart';
import 'package:petcare/features/timeline/presentation/timeline_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// A11Y-03：可点区域不得低于 Material 3 的 48×48dp。
///
/// 卡面列的 8 处，逐一在本文件里量「实际渲染出来的那个盒子」，而不是看源码
/// 里写了多少 —— 源码写 48、被外层 SizedBox 压回 36 这种事真发生过
/// （`archived_pets_page.dart` 的「恢复」就是 `SizedBox(height: 36)` 包着
/// 一个 minimumSize 更大的按钮）。所以这里一律用 `tester.getSize`。
///
/// 有 3 处刻意不在这里断言，理由见文件末尾「豁免清单」。
void main() {
  late AppDatabase db;

  setUp(() async {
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

  Future<void> seedSpecies() async {
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            weightUnit: const Value<String>('kg'),
            weightFreshDays: const Value<int>(14),
            weightStaleDays: const Value<int>(45),
            supportsEnergyFormula: const Value<bool>(true),
            dailyMetricsJson: '["weight","water","stool","food"]',
            careTemplatesJson: const Value<String>('[]'),
            referenceCardsJson: const Value<String>('[]'),
            extraFieldsSchemaJson: const Value<String>('{}'),
          ),
        );
  }

  Future<void> seedPet({bool archived = false, int? weightGrams}) async {
    await seedSpecies();
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '乔治',
            species: 'cat',
            archived: Value<bool>(archived),
            deletedAt: Value<int?>(archived ? now : null),
            createdAt: now,
            updatedAt: now,
          ),
        );
    if (weightGrams != null) {
      await db.into(db.weights).insert(
            WeightsCompanion.insert(
              id: 'w-1',
              petId: 'pet-1',
              grams: weightGrams.toDouble(),
              measuredAt: now - 2 * 24 * 3600 * 1000,
              createdAt: now,
              updatedAt: now,
            ),
          );
    }
  }

  Future<void> pump(WidgetTester tester, Widget page) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(theme: buildAppTheme(), home: page),
      ),
    );
    await settle(tester);
  }

  /// 量一个 finder 命中的盒子的「短边」。
  ///
  /// 用短边而不是高度：48×48 是面积下限的近似，宽 100 高 30 的按钮点起来
  /// 一样难受。卡面允许「宽度可小于 48 仅当高度补偿」，这里取严格口径 ——
  /// 短边必须 ≥48，除非在豁免清单里写明。
  void expectMinTapTarget(
    WidgetTester tester,
    Finder finder, {
    required String what,
    double min = 48,
  }) {
    expect(finder, findsWidgets, reason: '$what：finder 一个都没命中，前提不成立');
    final Size size = tester.getSize(finder.first);
    final double shortSide = size.width < size.height ? size.width : size.height;
    expect(
      shortSide,
      greaterThanOrEqualTo(min),
      reason: '$what 的实际可点区域只有 '
          '${size.width.toStringAsFixed(1)}×${size.height.toStringAsFixed(1)}dp，'
          '短边 ${shortSide.toStringAsFixed(1)} 低于 ${min}dp（A11Y-03）',
    );
  }

  group('A 喂食页', () {
    testWidgets('A1 粮食勾选框 ≥48（原来是 32×32 + shrinkWrap）',
        (WidgetTester tester) async {
      await seedPet(weightGrams: 5100);
      final int now = DateTime.now().millisecondsSinceEpoch;
      await db.into(db.foodItems).insert(
            FoodItemsCompanion.insert(
              id: 'f-1',
              name: '皇家成猫粮',
              category: const Value<String>('dry'),
              kcalPer100g: const Value<double>(412),
              createdAt: now,
              updatedAt: now,
            ),
          );

      await pump(tester, const FeedingPage(petId: 'pet-1'));

      expect(find.byType(Checkbox), findsOneWidget,
          reason: '前提不成立：没渲染出勾选框，后面的尺寸断言无效');
      expectMinTapTarget(tester, find.byType(Checkbox), what: '粮食勾选框');

      final Checkbox checkbox = tester.widget<Checkbox>(find.byType(Checkbox));
      expect(
        checkbox.materialTapTargetSize,
        isNot(MaterialTapTargetSize.shrinkWrap),
        reason: 'Checkbox 又写回 shrinkWrap 了 —— 那会把 48 的命中区压回视觉尺寸',
      );
    });

    testWidgets('A2 「历史喂食 / 编辑 / 删除」三个行内按钮 ≥48（原来 34）',
        (WidgetTester tester) async {
      await seedPet(weightGrams: 5100);
      final int now = DateTime.now().millisecondsSinceEpoch;
      await db.into(db.foodItems).insert(
            FoodItemsCompanion.insert(
              id: 'f-1',
              name: '皇家成猫粮',
              category: const Value<String>('dry'),
              kcalPer100g: const Value<double>(412),
              createdAt: now,
              updatedAt: now,
            ),
          );

      await pump(tester, const FeedingPage(petId: 'pet-1'));

      for (final String label in <String>['历史喂食', '编辑', '删除']) {
        final Finder btn = find.widgetWithText(TextButton, label);
        expect(btn, findsOneWidget, reason: '前提不成立：没找到「$label」按钮');
        expectMinTapTarget(tester, btn, what: '喂食页「$label」');
      }
    });
  });

  group('B 计划（提醒）页', () {
    testWidgets('B1 「改」按钮 ≥48（原来 56×32）', (WidgetTester tester) async {
      await seedPet();
      final int now = DateTime.now().millisecondsSinceEpoch;
      await db.into(db.plans).insert(
            PlansCompanion.insert(
              id: 'plan-1',
              petId: 'pet-1',
              kind: 'vaccine',
              title: '猫三联第 2 针',
              nextDueAt: now + 3 * 24 * 3600 * 1000,
              createdAt: now,
              updatedAt: now,
            ),
          );

      await pump(tester, const ReminderPage());

      final Finder edit = find.widgetWithText(OutlinedButton, '改');
      expect(edit, findsOneWidget, reason: '前提不成立：没找到「改」按钮');
      expectMinTapTarget(tester, edit, what: '提醒卡「改」');
    });
  });

  group('C 档案', () {
    testWidgets('C1 归档页「恢复」≥48（原来被 SizedBox(height: 36) 压着）',
        (WidgetTester tester) async {
      await seedPet(archived: true);
      await pump(tester, const ArchivedPetsPage());

      final Finder restore = find.widgetWithText(OutlinedButton, '恢复');
      expect(restore, findsOneWidget, reason: '前提不成立：没找到「恢复」按钮');
      expectMinTapTarget(tester, restore, what: '归档页「恢复」');
    });

    testWidgets('C2 宠物详情页每一条入口行 ≥48（原来行首图标 32×32）',
        (WidgetTester tester) async {
      // 默认测试窗口 800×600，详情页的入口行排在健康要点下面，会被挤出
      // 可视区而变成 offstage —— find.text 默认跳过 offstage，量不到。
      // 这里把窗口撑高，让六条入口行都真的排进去。
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await seedPet();
      await pump(tester, const PetDetailPage(petId: 'pet-1', petName: '乔治'));

      // 只量 _EntryRow 这六条入口行：用行标题反查它所在的 InkWell。
      // 不遍历全部 InkWell —— 页面上还有「补上健康信息」这种 OutlinedButton，
      // 它内部也有 InkWell，高度由 Material 的按钮默认值决定（40dp），
      // 那是全 App 的按钮基线问题，不是这张卡说的「8 处」。
      const List<String> entryTitles = <String>[
        '健康时间轴',
        '疫苗与驱虫',
        '用药',
        '体重趋势',
        '喂食计划',
      ];
      for (final String title in entryTitles) {
        final Finder text = find.text(title);
        expect(text, findsOneWidget, reason: '前提不成立：没找到入口行「$title」');
        final Finder row = find.ancestor(
          of: text,
          matching: find.byType(InkWell),
        );
        expect(row, findsOneWidget);
        final Size size = tester.getSize(row);
        expect(
          size.height,
          greaterThanOrEqualTo(48),
          reason: '入口行「$title」只有 ${size.height.toStringAsFixed(1)}dp 高',
        );
      }
    });
  });

  group('D 用品页', () {
    testWidgets('D1 「管理」≥48（原来 32 + shrinkWrap）', (WidgetTester tester) async {
      await seedPet();
      await pump(tester, const SuppliesPage());

      await tester.runAsync(() async {
        await SuppliesRepository(db).addSupply(
          petId: 'pet-1',
          name: '猫粮',
          unitName: 'g',
          totalUnits: 1000,
          remainingUnits: 800,
        );
      });
      await settle(tester);

      final Finder manage = find.widgetWithText(TextButton, '管理');
      expect(manage, findsOneWidget, reason: '前提不成立：没找到「管理」按钮');
      expectMinTapTarget(tester, manage, what: '用品页「管理」');
    });
  });

  group('E 时间轴', () {
    testWidgets('E1 类型 pill 命中高 ≥48，且外面必须是能出水波的 InkWell',
        (WidgetTester tester) async {
      await seedPet();
      // 时间轴一条记录都没有时走的是 _EmptyTimeline，筛选栏整个不渲染，
      // 所以必须先塞一条，才谈得上量 pill。
      final int now = DateTime.now().millisecondsSinceEpoch;
      await db.into(db.healthEvents).insert(
            HealthEventsCompanion.insert(
              id: 'ev-1',
              petId: 'pet-1',
              type: 'visit',
              title: '复诊',
              occurredAt: now,
              createdAt: now,
              updatedAt: now,
            ),
          );
      await pump(tester, const TimelinePage(petId: 'pet-1', petName: '乔治'));

      final Finder pillText = find.text('全部');
      expect(pillText, findsOneWidget, reason: '前提不成立：没找到「全部」这个 pill');
      final Finder pill = find.ancestor(
        of: pillText,
        matching: find.byType(InkWell),
      );
      expect(pill, findsOneWidget,
          reason: 'pill 外面不是 InkWell —— 用 GestureDetector 时按下没有任何反馈，'
              '连点三下都不知道自己点到了没');
      expectMinTapTarget(tester, pill, what: '时间轴「全部」pill');
    });
  });

  group('G 今日页宠物卡右上角', () {
    testWidgets('G1「日历」「报表」两个图标命中区 ≥48（原来是 32 的 Container）',
        (WidgetTester tester) async {
      await seedPet(weightGrams: 4200);
      await pump(tester, const TodayPage());

      // 真机语义树上量到 36.6×36.6dp —— 这是这一屏唯一不达标的地方，
      // 卡面 8 处清单里没写，是按「硬性 48dp」判据自己扫出来的。
      expectMinTapTarget(tester, find.byKey(const ValueKey('hero-calendar')),
          what: '今日页「日历」');
      expectMinTapTarget(tester, find.byKey(const ValueKey('hero-report')),
          what: '今日页「报表」');
      // 同一行右边的「所有 >」真机量到 47.2dp，差 0.8dp 也算不达标。
      expectMinTapTarget(tester, find.byKey(const ValueKey('home-all-entry')),
          what: '今日页「所有」');
      // 左半边整行「记录」真机量到 272×44dp。
      expectMinTapTarget(tester, find.byKey(const ValueKey('home-record-entry')),
          what: '今日页「记录」');
    });
  });

  group('F 用药页', () {
    testWidgets('F1 右上角「改处方」IconButton ≥48（锁住别被改小）',
        (WidgetTester tester) async {
      await seedPet();
      final int now = DateTime.now().millisecondsSinceEpoch;
      await db.into(db.prescriptions).insert(
            PrescriptionsCompanion.insert(
              id: 'rx-1',
              petId: 'pet-1',
              drugName: '阿莫西林',
              doseBasis: 'direct',
              // 老列仍是 notNull，给占位值；页面已不再读它们。
              strengthValue: 0,
              strengthUnit: 'mg_per_tablet',
              singleDoseValue: const Value<double>(0.5),
              doseUnit: const Value<String>('片'),
              timesPerDay: const Value<int>(2),
              startAt: now - 24 * 3600 * 1000,
              endAt: const Value<int?>(null),
              createdAt: now,
              updatedAt: now,
            ),
          );

      await pump(tester, const MedicationPage(petId: 'pet-1'));

      // 用 IconButton 而不是 byTooltip：tooltip 命中的是 RawTooltip（40×40），
      // 它是提示文字的宿主，不是可点区域，量它会一直报 40。
      final Finder tune = find.widgetWithIcon(IconButton, Icons.tune_rounded);
      expect(tune, findsOneWidget, reason: '前提不成立：没有处方时右上角不出现这个按钮');
      expectMinTapTarget(tester, tune, what: '用药页「改处方」');
    });
  });
}

// ── 豁免清单（卡面 8 处里没在本文件断言的 3 处）──
//
// 1. `lib/app.dart` `_NavSelectedIcon` 的 `Container(38×30)`：
//    它是 `NavigationDestination.selectedIcon` 的**视觉胶囊**，不承载点击。
//    点击区由 NavigationBar 自己给（每个 destination 的语义节点 ≥48dp，
//    2026-11-22 那次真机 dump 量过 19 个 clickable 全部达标）。
//    给它套 48 会把图标撑大，反而破坏视觉。
//
// 2. `lib/features/timeline/presentation/timeline_page.dart` 的
//    `SizedBox(width: 22)` 轴线：里面是 10dp 圆点 + 1dp 竖线，
//    **没有 onTap，不是可点目标**。宽度 22 是为了让圆点居中偏左。
//
// 3. `lib/features/dosing/presentation/medication_page.dart` 卡面写的
//    `:847` 34×34：当前 main 上不存在这个尺寸。该文件里唯一的可点小控件
//    是右上角 IconButton（F1 已断言）与右下角 FAB（Material 默认 ≥48）。
//    卡面这行是旧快照留下的，本轮按现网代码核对，无对应物。
