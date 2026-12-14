import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/dosing/domain/dose_types.dart';

/// 单位解析的历史别名（S21 真机轮 PDF-03）。
///
/// 真机现象：报告里印「贝那普利 每次 1」，片字没了。库里那一行是
/// `dose_unit='tablet'` —— v5 时期的写法，来自已删除的 `ExecutableUnit.tablet`。
/// `doseUnitFromCode` 只认现行的 13 个 code，于是解析成 null、标签为空，
/// `describeSingleDose` 只能吐出数字。
void main() {
  group('doseUnitFromCode 认历史别名', () {
    test('tablet → 片（真机那条脏数据的原样回放）', () {
      expect(doseUnitFromCode('tablet'), DoseUnit.piece);
      expect(doseUnitLabelFromCode('tablet'), isNull);
    });

    test('大小写不敏感', () {
      expect(doseUnitFromCode('Tablet'), DoseUnit.piece);
      expect(doseUnitFromCode('TABLET'), DoseUnit.piece);
    });

    test('其余同义老值收敛到同一枚举，不新增枚举值', () {
      expect(doseUnitFromCode('pill'), DoseUnit.piece);
      expect(doseUnitFromCode('tab'), DoseUnit.piece);
      expect(doseUnitFromCode('cap'), DoseUnit.capsule);
      expect(doseUnitFromCode('packet'), DoseUnit.sachet);
      expect(doseUnitFromCode('puff'), DoseUnit.spray);
      expect(doseUnitFromCode('drops'), DoseUnit.drop);
    });

    test('现行 code 不受影响', () {
      expect(doseUnitFromCode('piece'), DoseUnit.piece);
      expect(doseUnitFromCode('ml'), DoseUnit.ml);
      expect(doseUnitFromCode('ug'), DoseUnit.microgram);
    });

    test('含义不明确的未知值仍然给 null —— 不凭空安单位', () {
      expect(doseUnitFromCode('whatever'), isNull);
      expect(doseUnitFromCode(''), isNull);
      expect(doseUnitFromCode(null), isNull);
    });

    test('other:自由文本 的后缀逻辑不变', () {
      expect(doseUnitFromCode('other:勺'), DoseUnit.other);
      expect(doseUnitLabelFromCode('other:勺'), '勺');
      expect(describeSingleDose(value: 1, doseUnitCode: 'other:勺'), '1 勺');
    });
  });

  group('describeSingleDose 在别名数据上的输出', () {
    test("tablet + 1.0 → '1 片'（原来只有一个 '1'）", () {
      expect(describeSingleDose(value: 1.0, doseUnitCode: 'tablet'), '1 片');
    });

    test("tablet + 1.5 → '1.5 片'", () {
      expect(describeSingleDose(value: 1.5, doseUnitCode: 'tablet'), '1.5 片');
    });

    test('别名不影响数值位数口径：0.0082 仍是 4 位', () {
      // 历史 code `milliliter`（`ExecutableUnit` 那套老枚举）现在收敛到 `ml`，
      // 标签跟着走现行口径「ml」，位数规则与原生 `ml` 完全一致。
      expect(
        describeSingleDose(value: 0.0082, doseUnitCode: 'milliliter'),
        '0.0082 ml',
      );
      expect(
        describeSingleDose(value: 0.0082, doseUnitCode: 'ml'),
        '0.0082 ml',
      );
    });
  });
}
