
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/pdf_export/data/template_renderer.dart';
import 'package:petcare/features/pdf_export/domain/default_medical_template.dart';
import 'package:petcare/features/pdf_export/domain/pet_report_data.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('DefaultMedicalRenderer 生成合法 PDF 字节', () async {
    // 真 render 走 rootBundle 读 assets/fonts。
    final PetReportData filled = PetReportData(
      profile: const ReportPetProfile(
        name: '年糕',
        speciesName: '猫',
        breed: '英短',
        sexLabel: '母',
        neutered: true,
        allergies: '鸡肉',
      ),
      timeline: <ReportTimelineEvent>[
        ReportTimelineEvent(
          kindLabel: '就诊',
          title: '常规体检',
          occurredAt: DateTime(2026, 1, 15),
          hospital: '安心宠物医院',
        ),
      ],
      weights: <ReportWeightPoint>[
        ReportWeightPoint(measuredAt: DateTime(2026, 1, 10), grams: 4200),
      ],
      vaccines: <ReportVaccine>[
        ReportVaccine(
          name: '猫三联',
          vaccinatedAt: DateTime(2025, 11, 2),
        ),
      ],
    );

    final Uint8List bytes = await const DefaultMedicalRenderer().render(
      filled,
      const DefaultMedicalTemplate(),
    );

    expect(bytes, isNotEmpty);
    // PDF 头部魔数。
    expect(String.fromCharCodes(bytes.sublist(0, 4)), '%PDF');
    // 一页 A4 加表格与中文字体嵌入，合理大小下限。
    expect(bytes.lengthInBytes, greaterThan(5000));
  });

  test('空数据也能渲染（各段全空）', () async {
    final Uint8List bytes = await const DefaultMedicalRenderer().render(
      PetReportData(
        profile: const ReportPetProfile(name: '空空', speciesName: '猫'),
      ),
      const DefaultMedicalTemplate(),
    );
    expect(String.fromCharCodes(bytes.sublist(0, 4)), '%PDF');
  });

  test('assets 里的字体文件存在且是 TTF', () async {
    final ByteData font = await rootBundle.load(
      'assets/fonts/NotoSansSC-Subset.ttf',
    );
    expect(font.lengthInBytes, greaterThan(1000000));
    // TTF 魔数 0x00010000。
    final Uint8List head = font.buffer.asUint8List(0, 4);
    expect((head[0] << 24) | (head[1] << 16) | (head[2] << 8) | head[3], 0x00010000);
  });

  tearDownAll(() {
    // 渲染测试在 CI/本机都可能产生临时文件，这里不做额外清理，
    // pdf 包的 Document.save 只在内存里拼字节。
  });
}
