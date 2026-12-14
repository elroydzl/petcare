import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/app.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/providers.dart';

/// ADAPT-02：系统字号放大到 1.3 / 2.0 时，每一屏都不许裁切、不许溢出。
///
/// 做法是在 App 根部把系统字号封顶到 [maxTextScale]：用户设 1.3 及以下
/// 完全跟随，设更大就按 1.3 渲染。这套用例钉四件事：
///   1. 封顶真的生效（2.0 进来，渲染出来是 1.3）；
///   2. 没越界时一个字都不改（用户设 1.1，渲染还是 1.1）；
///   3. 用户设得比 1 小也照样跟随（只封上限，不封下限）；
///   4. 四个 Tab 在 2.0 下真的渲染完，日志里没有 RenderFlex overflow。
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.memory();
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> seed() async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.speciesProfiles).insert(
          SpeciesProfilesCompanion.insert(
            code: 'cat',
            displayName: '猫',
            weightUnit: const Value<String>('kg'),
            dailyMetricsJson:
                '["weight","medication","food","water","stool","companion"]',
            careTemplatesJson: const Value<String>('[]'),
            referenceCardsJson: const Value<String>('[]'),
            extraFieldsSchemaJson: const Value<String>('{}'),
          ),
        );
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '乔治',
            species: 'cat',
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.weights).insert(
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

  /// 把系统字号设成 scale 再启动整个 App。
  Future<void> pumpApp(WidgetTester tester, double scale) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        // 系统字号是从外层 MediaQuery 灌进来的，和真机上 Window 给的
        // textScaler 同一条路径，所以这里包一层就等价于「用户调了字号」。
        child: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: const PetCareApp(),
        ),
      ),
    );
    await settle(tester);
  }

  /// 取根 MediaQuery 实际生效的 textScaler 缩放值。
  double renderedScale(WidgetTester tester) {
    final BuildContext ctx = tester.element(find.byType(Scaffold).first);
    return MediaQuery.textScalerOf(ctx).scale(10) / 10;
  }

  testWidgets('T1 系统设 2.0 时渲染封顶在 maxTextScale', (WidgetTester tester) async {
    await seed();
    await pumpApp(tester, 2.0);

    expect(renderedScale(tester), closeTo(maxTextScale, 0.001),
        reason: '2.0 没有被封顶 —— 固定高度的容器会被撑破');
    expect(maxTextScale, 1.3, reason: '封顶值是 ADAPT-02 的验收口径，改它要重走真机验证');
  });

  testWidgets('T2 系统设 1.1 时原样跟随，不做任何缩放', (WidgetTester tester) async {
    await seed();
    await pumpApp(tester, 1.1);

    expect(renderedScale(tester), closeTo(1.1, 0.001),
        reason: '用户只设了 1.1，被抬到 1.3 就是篡改用户的设置');
  });

  testWidgets('T3 系统设 0.85 时也跟随（只封上限，不封下限）',
      (WidgetTester tester) async {
    await seed();
    await pumpApp(tester, 0.85);

    expect(renderedScale(tester), closeTo(0.85, 0.001),
        reason: '把字号调小是合法偏好，不该被拉回 1.0');
  });

  testWidgets('T4 2.0 下四个 Tab 都能渲染完，日志里没有 RenderFlex overflow',
      (WidgetTester tester) async {
    await seed();

    // overflow 是 FlutterError.reportError 报出来的，默认在测试里会直接把
    // 用例判红；但这里要的是「把它收集起来逐条看清楚」，所以接管一次。
    final List<String> overflow = <String>[];
    final void Function(FlutterErrorDetails)? old = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails d) {
      final String text = d.exceptionAsString();
      if (text.contains('overflowed')) {
        overflow.add(text.split('\n').first);
        return;
      }
      old?.call(d);
    };
    addTearDown(() => FlutterError.onError = old);

    await pumpApp(tester, 2.0);

    // 用 NavigationDestination 的 label 点：同一个「今日」在页面标题里
    // 也有一份，直接 find.text 会命中两个。
    for (final String tab in <String>['今日', '计划', '用品', '档案']) {
      await tester.tap(find.text(tab).last);
      await settle(tester);
    }

    expect(overflow, isEmpty,
        reason: '2.0 下这些地方溢出了（封顶若生效，说明这些不是字号撑的，'
            '而是布局本身有问题）：\n${overflow.join('\n')}');
  });
}
