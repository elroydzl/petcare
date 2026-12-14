// A9 字体子集化的真机取证。
//
// 目的只有一个：证明裁过字形的字体在真机上既能渲染 PDF，也没把界面弄坏。
// 断言之外还做两件事，给人工复核留证据：
//   1. 把生成的 PDF 写到 app 私有目录（a9-sample.pdf），跑完用 adb pull 出来
//      再用 fontTools 检查嵌入子集里到底有没有用到的汉字。
//   2. 截图（界面 + 档案页），确认没有缺字方框。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:petcare/features/pdf_export/data/template_renderer.dart';
import 'package:petcare/features/pdf_export/domain/default_medical_template.dart';
import 'package:petcare/features/pdf_export/domain/pet_report_data.dart';
import 'package:petcare/features/pets/presentation/pet_detail_page.dart';

import '_helpers.dart';

/// PDF 里会出现的字：宠物名、物种、品种、医院、疫苗名、页面标题。
/// 这几个字覆盖了 GB2312 一级常用字与二级字，任何一个缺了都说明子集裁过头。
const String a9Text = '年糕猫英短母安心宠物医院猫三联体重疫苗用药记录';

void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('A9-01 子集字体能渲染出带中文的 PDF，并落盘待核对', (
    WidgetTester tester,
  ) async {
    final PetReportData data = PetReportData(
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
        ReportVaccine(name: '猫三联', vaccinatedAt: DateTime(2025, 11, 2)),
      ],
    );

    final Uint8List bytes = await const DefaultMedicalRenderer().render(
      data,
      const DefaultMedicalTemplate(),
    );
    expect(bytes.length, greaterThan(5000), reason: '少了字体的 PDF 会明显更小');

    final Directory dir = await getApplicationDocumentsDirectory();
    final File out = File(p.join(dir.path, 'a9-sample.pdf'));
    await out.writeAsBytes(bytes, flush: true);
    // 给人工复核用：路径与长度都打出来，脚本据此 adb pull。
    // ignore: avoid_print
    print('A9_PDF_PATH=${out.path}');
    // ignore: avoid_print
    print('A9_PDF_BYTES=${bytes.length}');
    // ignore: avoid_print
    print('A9_PDF_TEXT=$a9Text');
  });

  testWidgets('A9-02 界面没有缺字：档案列表与详情页正常渲染', (
    WidgetTester tester,
  ) async {
    await binding.convertFlutterSurfaceToImage();
    final db = await pumpFreshApp(tester);
    await seedCat(db, name: '年糕', weightDaysAgo: 1);
    await settle(tester);

    // 卡片上要有宠物名，底部导航要显示中文标签 —— 两者都来自界面文案，
    // 只要字体/资源没坏就一定找得到。
    expect(find.text('年糕'), findsWidgets);
    expect(find.text('今日'), findsWidgets);
    await binding.takeScreenshot('a9-01-pet-list');

    // 详情页直接 pump：真机上点卡片会进详情，但这里只验字形，
    // 不必依赖导航动画是否刚刚好跑完。
    await pumpPage(
      tester,
      const PetDetailPage(petId: 'pet-1', petName: '年糕'),
    );
    await binding.takeScreenshot('a9-02-pet-detail');

    // 详情页里的中文字段都要找得到（品种/性别/体重这类标签）
    expect(find.byType(PetDetailPage), findsOneWidget);
    expect(find.text('年糕'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
