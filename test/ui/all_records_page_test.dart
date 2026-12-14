import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/today/domain/home_cards_config.dart';
import 'package:petcare/features/today/presentation/all_records_page.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

/// 全部记录页 + 主页卡片管理（主页大改第 4、5 条）。
///
/// 两件事都在这一页上：左边是「App 真能记的全部类型」，右边（点「调整」）
/// 是主页那 6 张卡的顺序与显隐。业主明确不要为此再开一个设置页。
void main() {
  late AppDatabase db;

  setUp(() async => db = AppDatabase.memory());
  tearDown(() async => db.close());

  /// 主页当日六张卡（与生产一致：六卡由 species_profiles 决定）。
  const Set<String> homeKeys = <String>{
    'weight',
    'medication',
    'food',
    'water',
    'stool',
    'companion',
  };

  Future<void> pumpPage(
    WidgetTester tester, {
    void Function(RecordKind)? onPick,
    List<RecordKind>? kinds,
  }) async {
    // 页面是懒构建的 ListView：把视口放宽放高，整页一次建完，
    // 免得每条断言前都要滚动（砖块本身没有需要滚动的交互）。
    tester.view.physicalSize = const Size(1400, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: AllRecordsPage(
            homeKeys: homeKeys,
            onPick: onPick ?? (RecordKind _) {},
            kinds: kinds ?? kRecordKinds,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('全部记录页', () {
    testWidgets('A1 三段分类齐全，主页那 6 类标着「主页」', (WidgetTester tester) async {
      await pumpPage(tester);

      for (final RecordGroup g in RecordGroup.values) {
        expect(find.text(g.label), findsOneWidget, reason: '${g.label} 这一段必须有');
      }
      // 主页的 6 张卡在这里各有一块「主页」标记。
      expect(find.text('主页'), findsNWidgets(6));
      for (final String k in <String>['daily:weight', 'daily:water', 'daily:stool']) {
        expect(
          find.byKey(ValueKey<String>('record-brick-$k')),
          findsOneWidget,
          reason: '$k 的砖块必须在',
        );
      }
    });

    testWidgets('A2 点一块砖把类型回传给调用方（页面自己不写库）', (
      WidgetTester tester,
    ) async {
      RecordKind? picked;
      await pumpPage(tester, onPick: (RecordKind k) => picked = k);

      await tester.tap(
        find.byKey(const ValueKey<String>('record-brick-event:visit')),
      );
      await tester.pump();

      expect(picked?.key, 'event:visit');
      expect(picked?.group, RecordGroup.health);
    });

    testWidgets('A3 类型清单来自代码，不是硬编在页面里', (WidgetTester tester) async {
      // 只喂两个类：页面照它渲染，说明清单是注入的。
      await pumpPage(
        tester,
        kinds: const <RecordKind>[
          RecordKind(
            key: 'daily:weight',
            title: '体重',
            group: RecordGroup.daily,
            icon: 'assets/icons/health.weight.png',
            metricKey: 'weight',
          ),
        ],
      );

      expect(
        find.byKey(const ValueKey<String>('record-brick-daily:weight')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('record-brick-daily:water')),
        findsNothing,
      );
      expect(find.text('健康'), findsOneWidget, reason: '空分组标题仍要显示');
    });
  });

  group('主页卡片管理', () {
    testWidgets('B1 「调整」打开管理区，六张卡各一行', (WidgetTester tester) async {
      await pumpPage(tester);
      expect(find.byKey(const ValueKey<String>('manage-show-weight')), findsNothing);

      await tester.tap(find.byKey(const ValueKey<String>('home-manage-toggle')));
      await tester.pumpAndSettle();

      expect(find.text('主页卡片'), findsOneWidget);
      for (final String k in homeKeys) {
        expect(
          find.byKey(ValueKey<String>('manage-show-$k')),
          findsOneWidget,
          reason: '$k 要有一行管理项',
        );
      }
    });

    testWidgets('B2 下移一格会写进偏好，首页顺序跟着变', (WidgetTester tester) async {
      await pumpPage(tester);
      await tester.tap(find.byKey(const ValueKey<String>('home-manage-toggle')));
      await tester.pumpAndSettle();

      // 默认顺序是 homeKeys 的插入序：weight 在最前，把它下移一格。
      await tester.tap(find.byKey(const ValueKey<String>('manage-down-weight')));
      await tester.pumpAndSettle();

      final HomeCardPrefs saved = await HomeCardPrefStore(db).load();
      expect(saved.order.indexOf('weight'), greaterThan(0),
          reason: '下移之后 weight 不该还排第一');
    });

    testWidgets('B3 关掉一张卡：偏好记 hidden，首页就不再出现它', (
      WidgetTester tester,
    ) async {
      await pumpPage(tester);
      await tester.tap(find.byKey(const ValueKey<String>('home-manage-toggle')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey<String>('manage-show-stool')));
      await tester.pumpAndSettle();

      final HomeCardPrefs saved = await HomeCardPrefStore(db).load();
      expect(saved.isHidden('stool'), isTrue);
      // 隐藏只影响主页，这里不隐藏砖块本身（用户还能从全部记录进）。
      expect(
        find.byKey(const ValueKey<String>('record-brick-daily:stool')),
        findsOneWidget,
      );
    });

    testWidgets('B4 再点「完成」收起管理区', (WidgetTester tester) async {
      await pumpPage(tester);
      final Finder toggle = find.byKey(
        const ValueKey<String>('home-manage-toggle'),
      );
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.text('主页卡片'), findsOneWidget);

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.text('主页卡片'), findsNothing);
    });
  });

  group('HomeCardPrefs 纯函数', () {
    test('C1 没排过的卡保持原始顺序，排过的优先', () {
      const HomeCardPrefs prefs = HomeCardPrefs(order: <String>['stool']);
      final List<String> out = prefs.apply<String>(
        <String>['weight', 'water', 'stool', 'companion'],
        (String k) => k,
      );
      expect(out, <String>['stool', 'weight', 'water', 'companion']);
    });

    test('C2 隐藏的卡被跳过', () {
      const HomeCardPrefs prefs = HomeCardPrefs(
        order: <String>['water', 'weight'],
        hidden: <String>{'weight'},
      );
      final List<String> out = prefs.apply<String>(
        <String>['weight', 'water'],
        (String k) => k,
      );
      expect(out, <String>['water']);
    });

    test('C3 偏好里存了不存在的 key 不影响结果（升级/降级都安全）', () {
      const HomeCardPrefs prefs = HomeCardPrefs(order: <String>['ghost', 'water']);
      final List<String> out = prefs.apply<String>(
        <String>['weight', 'water'],
        (String k) => k,
      );
      expect(out, <String>['water', 'weight']);
    });

    test('C4 移动到头/到尾都不动', () {
      const HomeCardPrefs prefs = HomeCardPrefs();
      const List<String> keys = <String>['a', 'b'];
      expect(prefs.moveUp('a', keys).order, isEmpty);
      expect(prefs.moveDown('b', keys).order, isEmpty);
    });

    test('C5 JSON 往返与坏数据兜底', () {
      const HomeCardPrefs prefs = HomeCardPrefs(
        order: <String>['b', 'a'],
        hidden: <String>{'a'},
      );
      final HomeCardPrefs back = HomeCardPrefs.parse(
        HomeCardPrefs.parse(prefs.toJson().toString()).toJson().toString(),
      );
      // 直接走 jsonEncode 更贴近真实存储路径。
      expect(HomeCardPrefs.parse('{"order":["b","a"],"hidden":["a"]}').order, prefs.order);
      expect(HomeCardPrefs.parse('not json').order, isEmpty);
      expect(back.order, isEmpty, reason: 'toString 不是 JSON，必须被当成坏数据');
    });

    test('C6 偏好写 UiPrefs，不新建表', () async {
      await HomeCardPrefStore(db).save(
        const HomeCardPrefs(order: <String>['water']),
      );
      final List<UiPref> rows = await db.select(db.uiPrefs).get();
      expect(rows.length, 1);
      expect(rows.single.key, HomeCardPrefStore.key);
      expect(rows.single.value, contains('water'));
    });
  });
}
