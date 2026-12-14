import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/theme/app_theme.dart';
import 'package:petcare/theme/pet_icon_assets.dart';

/// 图标接入的真实渲染冒烟：把 38 个图标（30 语义 + 8 界面）按 App 里的
/// 三种实际尺寸（首页卡片标题行 56 / 列表项 26–28 / 导航 26）画在白卡上，
/// 存成 golden。
///
/// 用 `--update-goldens` 生成，进 CI 断言：`matchesGoldenFile` 逐像素
/// 比对 `_goldens/home_icons.png`，不一致即失败。基线只在图标定稿
/// 并获单独授权后重出，不得以接受新 golden 消化失败。
void main() {
  testWidgets('G1 30 个图标在真实尺寸下的渲染', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1740, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          backgroundColor: T.canvas,
          body: Builder(
            builder: (BuildContext context) {
              ctx = context;
              return SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (final String asset in PetIconAssets.allAssets)
                      Container(
                        width: 140,
                        height: 108,
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: T.surface,
                          borderRadius: BorderRadius.circular(T.rCard),
                          border: Border.all(color: T.hairline),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              asset
                                  .split('/')
                                  .last
                                  .replaceAll('.png', '')
                                  .replaceAll('.', ' '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 9,
                                color: T.ink2,
                              ),
                            ),
                            const Spacer(),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: <Widget>[
                                PetIcon(asset, size: 26),
                                const SizedBox(width: 4),
                                PetIcon(asset, size: 28),
                                const SizedBox(width: 4),
                                PetIcon(asset, size: 56),
                              ],
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );

    // 位图解码是真实 I/O，testWidgets 的 fake-async 时钟不会推进它
    // （不预加载的话 golden 里全是空白框，实测过）。必须放进 runAsync。
    await tester.runAsync(() async {
      for (final String asset in PetIconAssets.allAssets) {
        await precacheImage(AssetImage(asset), ctx);
      }
    });
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await expectLater(
      find.byType(SingleChildScrollView),
      matchesGoldenFile('_goldens/home_icons.png'),
    );
  });
}
