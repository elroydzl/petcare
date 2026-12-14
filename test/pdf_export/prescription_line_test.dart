import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/features/pdf_export/domain/pet_report_data.dart';

/// 处方行的展示口径（2026-11-25 修「0 mg」）。
///
/// 老处方只有 `strengthValue`（剂量换算时代的列，默认 0）没有 `singleDoseValue`，
/// 一旦拿 strengthValue 去拼「规格」就会印出「阿莫西林 0 mg」——那是默认值，
/// 不是用户填的东西。现在的规则是：只用单次剂量与单位，拿不到就整段不拼。
void main() {
  ReportPrescription rx({
    String drugName = '阿莫西林',
    String strengthText = '',
    int timesPerDay = 1,
    DateTime? endAt,
  }) =>
      ReportPrescription(
        drugName: drugName,
        doseBasisLabel: '每次',
        strengthText: strengthText,
        timesPerDay: timesPerDay,
        startAt: DateTime(2026, 11, 20),
        endAt: endAt,
      );

  group('P 组：处方行', () {
    test('P1 新处方印单次剂量与单位', () {
      expect(
        reportPrescriptionLine(rx(strengthText: '每次 0.5 片')),
        '· 阿莫西林 每次 0.5 片',
      );
    });

    test('P2 老处方没有单次剂量时只印药名，绝不出现 0 mg', () {
      final String line = reportPrescriptionLine(rx());
      expect(line, '· 阿莫西林');
      expect(line.contains('0 mg'), isFalse);
      expect(line.contains('mg'), isFalse);
    });

    test('P3 每天多次与结束日', () {
      final String line = reportPrescriptionLine(
        rx(
          strengthText: '每次 0.0082 ml',
          timesPerDay: 2,
          endAt: DateTime(2026, 12, 4),
        ),
      );
      expect(line, '· 阿莫西林 每次 0.0082 ml · 每天 2 次 · 至 2026-12-04');
    });

    test('P4 每天 1 次不写「每天 1 次」', () {
      expect(
        reportPrescriptionLine(rx(strengthText: '每次 1 袋')),
        '· 阿莫西林 每次 1 袋',
      );
    });
  });
}
