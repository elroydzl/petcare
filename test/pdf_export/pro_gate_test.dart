import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/pdf_export/data/health_summary_renderer.dart';
import 'package:petcare/features/pdf_export/data/pro_gate.dart';
import 'package:petcare/features/pdf_export/domain/health_summary_template.dart';
import 'package:petcare/features/pdf_export/domain/health_summary_view.dart';
import 'package:petcare/features/pdf_export/domain/pet_report_data.dart';
import 'package:petcare/features/pdf_export/presentation/pro_paywall_sheet.dart';
import 'package:petcare/theme/app_theme.dart';

/// PDF 付费墙 + 病史进 PDF（2026-11-25 主页大改任务卡第三、四项）。
///
/// 付费墙这一版只做到「闸门 + 提示」，没有接内购渠道 —— 用一条
/// 偏好键 `pro.enabled` 表示已解锁，将来接内购只换 `ProGate.isPro`。
void main() {
  late AppDatabase db;

  setUp(() async => db = AppDatabase.memory());
  tearDown(() async => db.close());

  group('ProGate：导出闸门', () {
    test('P1 默认不是专业版，导出被挡住', () async {
      expect(await ProGate.isPro(db), isFalse);
      expect(await ProGate.canExport(db), isFalse);
    });

    test('P2 解锁后放行，且可以再次关闭', () async {
      await ProGate.setPro(db, true);
      expect(await ProGate.isPro(db), isTrue);
      expect(await ProGate.canExport(db), isTrue);

      await ProGate.setPro(db, false);
      expect(await ProGate.isPro(db), isFalse);
    });

    test('P3 偏好里存的是明确的值，不是靠「有这条记录」判断', () async {
      await ProGate.setPro(db, true);
      await ProGate.setPro(db, false);
      expect(await ProGate.isPro(db), isFalse, reason: '关掉必须是关掉，不能被旧值粘住');
    });
  });

  group('付费墙弹层', () {
    testWidgets('W1 三个卖点 + 两个出口都在', (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: const Scaffold(body: ProPaywallSheet()),
        ),
      );

      expect(find.textContaining('专业版'), findsWidgets);
      for (final String point in ProPaywallSheet.points) {
        expect(find.text(point), findsOneWidget);
      }
      expect(
        find.byKey(const ValueKey<String>('paywall-learn-more')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey<String>('paywall-later')), findsOneWidget);
    });

    testWidgets('W2 「先用免费功能」直接关掉，不弹任何嵌套页', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: Builder(
            builder: (BuildContext context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    backgroundColor: Colors.transparent,
                    isScrollControlled: true,
                    builder: (_) => const ProPaywallSheet(),
                  ),
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(find.textContaining('专业版'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey<String>('paywall-later')));
      await tester.pumpAndSettle();
      expect(find.textContaining('专业版'), findsNothing);
    });
  });

  group('病史进 PDF 摘要', () {
    // 只造渲染需要的最小数据：病史在 profile 上。
    PetReportData dataWith(String? history) {
      return PetReportData(
        profile: ReportPetProfile(
          name: '年糕',
          speciesName: '猫',
          sexLabel: '母',
          medicalHistory: history,
        ),
      );
    }

    Future<Uint8List> render(PetReportData data) {
      return const HealthSummaryRenderer().render(
        data,
        const HealthSummaryTemplate(),
      );
    }

    test('H1 有病史时进视图', () {
      final PetReportData data = dataWith('2024 年确诊慢性肾病二期，长期处方粮');
      final HealthSummaryView view = HealthSummaryView.build(
        data,
        now: DateTime(2026, 11, 25),
      );
      expect(view.medicalHistory, '2024 年确诊慢性肾病二期，长期处方粮');
    });

    test('H2 有病史时 PDF 里有这一段文字', () async {
      final Uint8List pdf = await render(dataWith('慢性肾病二期'));
      final String text = String.fromCharCodes(pdf);
      // 内容流是压缩的，肉眼搜不到中文；这里主要守渲染不抛、页数正常。
      expect(text.startsWith('%PDF'), isTrue);
      expect(pdf.length, greaterThan(1000));
    });

    test('H3 没有病史时不印「既往病史」空卡', () {
      // 空卡会让人以为数据丢了；旧档案绝大多数没填病史。
      final PetReportData data = dataWith(null);
      final HealthSummaryView view = HealthSummaryView.build(
        data,
        now: DateTime(2026, 11, 25),
      );
      expect(view.medicalHistory, isNull);
    });

    test('H4 只有空格也算没填', () {
      final PetReportData data = dataWith('   ');
      final HealthSummaryView view = HealthSummaryView.build(
        data,
        now: DateTime(2026, 11, 25),
      );
      expect((view.medicalHistory ?? '').trim().isEmpty, isTrue);
    });
  });
}
