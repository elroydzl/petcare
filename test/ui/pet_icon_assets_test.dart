import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/theme/pet_icon_assets.dart';

/// 图标资源的存在性守卫：验证全套原版水彩图标（60 张）与全身角色（4 张）声明与文件一致。
void main() {
  String diskPath(String assetPath) => assetPath;

  test('I1 声明的 60 张图标与 4 只全身萌宠都存在于磁盘', () {
    expect(PetIconAssets.all, hasLength(36));
    expect(PetIconAssets.animals, hasLength(9));
    expect(PetIconAssets.ui, hasLength(15));
    expect(PetIconAssets.allAssets, hasLength(60));
    for (final String asset in PetIconAssets.allAssets) {
      final File f = File(diskPath(asset));
      expect(f.existsSync(), isTrue, reason: '缺少 1x 文件：$asset');
    }
    expect(PetIconAssets.allCharacters, hasLength(4));
    for (final String charAsset in PetIconAssets.allCharacters) {
      expect(File(diskPath(charAsset)).existsSync(), isTrue,
          reason: '缺少角色插画：$charAsset');
    }
  });

  test('I2 每个图标都有 2.0x / 3.0x / 4.0x 分辨率变体，角色有 2.0x / 3.0x 变体', () {
    for (final String asset in PetIconAssets.allAssets) {
      final String name = asset.split('/').last;
      for (final String dpr in <String>['2.0x', '3.0x', '4.0x']) {
        final File f = File('assets/icons/$dpr/$name');
        expect(f.existsSync(), isTrue, reason: '缺少 $dpr 变体：$name');
      }
    }
    for (final String charAsset in PetIconAssets.allCharacters) {
      final String name = charAsset.split('/').last;
      for (final String dpr in <String>['2.0x', '3.0x']) {
        final File f = File('assets/characters/$dpr/$name');
        expect(f.existsSync(), isTrue, reason: '缺少角色 $dpr 变体：$name');
      }
    }
  });

  test('I3 图标路径不重复', () {
    expect(
      PetIconAssets.allAssets.toSet(),
      hasLength(PetIconAssets.allAssets.length),
    );
  });

  test('I4 全部日常与异宠指标 key 映射均对号入座返回真实资源', () {
    const List<String> coveredKeys = <String>[
      'weight',
      'medication',
      'food',
      'water',
      'stool',
      'urine',
      'companion',
      'walk',
      'appetite',
      'vomit',
      'feather',
      'uvb',
      'hay',
      'shedding',
      'humidity',
      'teeth',
    ];
    for (final String key in coveredKeys) {
      final String? asset = petIconForMetric(key);
      expect(asset, isNotNull, reason: '$key 应该有对应原版水彩图标');
      expect(PetIconAssets.all, contains(asset), reason: '$key 的图标不在 all 清单里');
    }
    expect(petIconForMetric('unknown_metric'), isNull);
  });

  test('I5 资源真被打进 bundle，且 1x 档是 56px 位图', () async {
    TestWidgetsFlutterBinding.ensureInitialized();

    for (final String asset in PetIconAssets.allAssets) {
      final ByteData data = await rootBundle.load(asset);
      expect(data.lengthInBytes, greaterThan(0), reason: 'bundle 里没有：$asset');

      final ui.Codec codec =
          await ui.instantiateImageCodec(data.buffer.asUint8List());
      final ui.FrameInfo frame = await codec.getNextFrame();
      expect(frame.image.width, 56, reason: '$asset 的 1x 档应为 56px 宽');
      expect(frame.image.height, 56, reason: '$asset 的 1x 档应为 56px 高');
      frame.image.dispose();
      codec.dispose();
    }
  });

  testWidgets('I6 PetIcon 组件能加载资源、按尺寸渲染、不留感叹号',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: PetIcon(PetIconAssets.weight, size: 40, semanticLabel: '体重'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(PetIcon), findsOneWidget);
    expect(find.bySemanticsLabel('体重'), findsOneWidget);
    final Size size = tester.getSize(find.byType(PetIcon));
    expect(size.width, 40);
    expect(size.height, 40);
  });
}
