import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/pets/presentation/pet_form_page.dart';
import 'package:petcare/providers.dart';

/// 编辑档案时的字段回填。
///
/// BUG：`_name` 这个 controller 在 initState 里从来没被赋过值，于是「编辑档案」
/// 打开后名字框是空的，用户不动名字直接点保存，会被「名字不能空着」拦住 ——
/// 看起来像保存坏了，实际是回填漏了一行。这条测试专门盯住它。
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

  testWidgets('F1 编辑档案：名字与品种都回填，不用重填就能保存', (WidgetTester tester) async {
    await db
        .into(db.pets)
        .insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: 'Nana',
            species: 'cat',
            breed: const Value('美国短毛猫'),
            createdAt: DateTime.now().millisecondsSinceEpoch,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
    final Pet pet = await (db.select(db.pets).getSingle());

    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(home: PetFormPage(existing: pet)),
      ),
    );
    await settle(tester);

    // 标题要说清是编辑，不是新增。
    expect(find.text('编辑档案'), findsOneWidget);

    // 名字必须已经在框里；这是 BUG 的核心。
    final TextField nameField = tester.widget<TextField>(
      find.byType(TextField).first,
    );
    expect(
      nameField.controller?.text,
      'Nana',
      reason: '编辑档案时名字没回填，用户不动名字就保存会被「名字不能空着」拦住',
    );

    // 品种下拉要显示库里的值，而不是「选品种」占位。
    expect(find.text('美国短毛猫'), findsOneWidget);
    expect(find.text('选品种（不知道可以空着）'), findsNothing);
  });

  testWidgets('F2 新增档案：名字框是空的，占位文案在', (WidgetTester tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: PetFormPage()),
      ),
    );
    await settle(tester);

    expect(find.text('添加宠物'), findsOneWidget);
    expect(find.text('选品种（不知道可以空着）'), findsOneWidget);

    final TextField nameField = tester.widget<TextField>(
      find.byType(TextField).first,
    );
    expect(nameField.controller?.text, isEmpty);
  });

  /// 头像只允许「换」，不允许「删」——删了详情页/列表/首页会一起退回物种 emoji，
  /// 用户会以为照片丢了。这一条同时盯住文案、点按尺寸和「没有删除入口」。
  testWidgets('F3 头像只能更换：按钮 ≥48dp，点开进同一套选图流程', (
    WidgetTester tester,
  ) async {
    await db
        .into(db.pets)
        .insert(
          PetsCompanion.insert(
            id: 'pet-2',
            name: 'Nana',
            species: 'cat',
            avatarPath: const Value('pet-2-1700000000000.jpg'),
            createdAt: DateTime.now().millisecondsSinceEpoch,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
    final Pet pet = await (db.select(db.pets).getSingle());

    await tester.pumpWidget(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: MaterialApp(home: PetFormPage(existing: pet)),
      ),
    );
    await settle(tester);

    expect(find.text('更换头像'), findsOneWidget);
    expect(find.text('移除头像'), findsNothing);

    final Finder button = find.widgetWithText(TextButton, '更换头像');
    final Size size = tester.getSize(button);
    expect(
      size.width,
      greaterThanOrEqualTo(48),
      reason: '点按宽度不足 48dp，手指偏一点就点不上',
    );
    expect(
      size.height,
      greaterThanOrEqualTo(48),
      reason: '点按高度不足 48dp，手指偏一点就点不上',
    );

    // 点按钮 = 点圆形头像：先弹相册/拍照二选一，没有第三条「移除」。
    await tester.tap(button);
    await settle(tester);
    expect(find.text('从相册选'), findsOneWidget);
    expect(find.text('拍一张'), findsOneWidget);
    expect(find.textContaining('移除'), findsNothing);
    expect(find.textContaining('删除'), findsNothing);

    // 把选择面板关掉（等于用户取消）：原头像还在，档案仍是「头像已设置」。
    Navigator.of(tester.element(find.text('从相册选'))).pop();
    await settle(tester);
    expect(find.text('头像已设置'), findsOneWidget);
    expect(find.text('更换头像'), findsOneWidget);
  });

  /// 静态兜底：以后谁把「移除」路径加回来，这条会先炸。
  test('F4 源码里不存在把头像清空的入口', () {
    const String path = 'lib/features/pets/presentation/pet_form_page.dart';
    final String src = File(path).readAsStringSync();
    expect(src.contains('移除头像'), isFalse, reason: '$path 里不该再出现移除头像');
    expect(src.contains('onChanged(null)'), isFalse, reason: '$path 里不该再有清空头像的回调');
    expect(src.contains('ValueChanged<String>'), isTrue, reason: '头像回调应只接受非空文件名');
  });
}
