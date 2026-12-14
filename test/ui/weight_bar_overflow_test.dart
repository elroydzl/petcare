import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/features/dosing/domain/compute_freshness.dart';
import 'package:petcare/features/dosing/domain/dose_types.dart';
import 'package:petcare/theme/app_theme.dart';
import 'package:petcare/widgets/weight_bar.dart';

/// 体重条的大字号回归防线。
///
/// uiux 走查（`qa/runs/ui-walkthrough-20261119/`）在 320dp 下量到
/// `_present` 内层 Row 在 1.3x 溢 13px、2.0x 溢 139px：
/// `Text(weightText) + SizedBox(6) + Text(ageLabel)` 三段都不许伸缩，
/// 大字号一上来就顶破。修法是整段改 `Wrap` —— 放不下就换行，
/// **体重数值本身一个字都不许截断**（它是所有剂量换算的分母）。
///
/// 矩阵取 320/360dp × 1.0/1.3/2.0：320 是走查用的最窄屏，
/// 360 是主流安卓宽度，2.0 是系统无障碍字号的常见上限。
void main() {
  /// 把视口钉死。`physicalSize` 用逻辑像素（`devicePixelRatio = 1`），
  /// 这样 320 就是 320dp，和走查报告里的数字一一对应。
  void setViewport(WidgetTester tester, double width, double scale) {
    tester.view.physicalSize = Size(width, 2000);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  /// 收集一次 pump 期间所有 RenderFlex 溢出。
  ///
  /// 不用 `tester.takeException()`：它只留第一条，而这里要的是
  /// 「一条都不许有」。`informationCollector` 里的 `debugCreator`
  /// 会带上出错 widget 的类名链，失败时能直接定位到行。
  Future<List<String>> collectOverflows(
    WidgetTester tester,
    Widget widget,
  ) async {
    final List<String> overflows = <String>[];
    final void Function(FlutterErrorDetails)? previous = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      final StringBuffer buf = StringBuffer(details.exceptionAsString());
      final Iterable<DiagnosticsNode>? info =
          details.informationCollector?.call();
      if (info != null) {
        for (final DiagnosticsNode node in info) {
          buf.write('\n${node.toString()}');
        }
      }
      overflows.add(buf.toString());
    };
    try {
      await tester.pumpWidget(widget);
      await tester.pump();
    } finally {
      FlutterError.onError = previous;
    }
    return overflows;
  }

  /// 按真实调用点复刻：体重条永远躺在页面左右各 `T.pagePadding` 的
  /// 内容区里，宽度不是整屏宽。
  Widget host(Widget child) => MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(T.pagePadding),
            child: child,
          ),
        ),
      );

  const FreshnessResult fresh = FreshnessResult(
    state: WeightFreshness.fresh,
    ageDays: 3,
    thresholds: FreshnessThresholds.catDog,
  );

  const FreshnessResult expired = FreshnessResult(
    state: WeightFreshness.expired,
    ageDays: 60,
    thresholds: FreshnessThresholds.catDog,
  );

  for (final double width in <double>[320, 360]) {
    for (final double scale in <double>[1.0, 1.3, 2.0]) {
      final String id = '${width.toInt()}dp × ${scale}x';

      testWidgets('W1 $id：新鲜体重条不溢出', (WidgetTester tester) async {
        setViewport(tester, width, scale);
        final List<String> overflows = await collectOverflows(
          tester,
          host(
            WeightBar(
              weightText: '5.10 kg',
              measuredAt: DateTime(2026, 11, 16),
              freshness: fresh,
              onUpdate: () {},
            ),
          ),
        );

        expect(
          overflows,
          isEmpty,
          reason: '$id 下体重条出现 RenderFlex 溢出:\n${overflows.join('\n')}',
        );
        // 换行不等于丢内容。
        expect(find.text('5.10 kg'), findsOneWidget);
        expect(find.text('3 天前'), findsOneWidget);
        expect(find.text('更新'), findsOneWidget);
      });

      testWidgets('W2 $id：过期体重条（带「已过期」胶囊）不溢出', (
        WidgetTester tester,
      ) async {
        setViewport(tester, width, scale);
        final List<String> overflows = await collectOverflows(
          tester,
          host(
            WeightBar(
              weightText: '5.10 kg',
              measuredAt: DateTime(2026, 9, 20),
              freshness: expired,
              onUpdate: () {},
            ),
          ),
        );

        expect(
          overflows,
          isEmpty,
          reason: '$id 下过期体重条出现 RenderFlex 溢出:\n${overflows.join('\n')}',
        );
        // 过期是闸门，这句话必须完整可读 —— 它是「不能用于换算」的唯一出口。
        expect(find.text('已过期 · 不能用于换算'), findsOneWidget);
        expect(find.text('60 天前'), findsOneWidget);
      });
    }
  }
}
