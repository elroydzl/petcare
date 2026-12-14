import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/dosing/presentation/medication_page.dart';

import '_helpers.dart';

/// 用药流程：建档 → 应给量 → 点已给 → 计数变化 → 落库 → 红线拦截。
///
/// 这一条盯的是安全关键路径。剂量换算领域层有 39 个单测，但单测只证明
/// "算得对"，证明不了"界面把算出来的东西正确交给用户、并且按钮真的写库"。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  /// 起一个内存库 + 猫 + 体重，之后所有写入都落到这个库里。
  Future<AppDatabase> freshDb(WidgetTester tester) async {
    final AppDatabase db = AppDatabase.memory();
    addTearDown(db.close);
    await seedCat(db, grams: 5100);
    await pumpPageWith(tester, db, const MedicationPage(petId: 'pet-1'));
    return db;
  }

  Future<void> seedPrescription(
    AppDatabase db, {
    String drug = '匹莫苯丹',
    double mgPerKg = 0.25,
    int timesPerDay = 2,
    double strength = 1.25,
  }) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.prescriptions).insert(
          PrescriptionsCompanion.insert(
            id: 'rx-1',
            petId: 'pet-1',
            drugName: drug,
            doseBasis: 'per_kg',
            mgPerKg: Value<double>(mgPerKg),
            timesPerDay: Value<int>(timesPerDay),
            strengthValue: strength,
            strengthUnit: 'mg_per_tablet',
            divisible: const Value<String>('scored'),
            hospital: const Value<String>('安安宠物医院'),
            doctor: const Value<String>('李医生'),
            startAt: now,
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.medications).insert(
          MedicationsCompanion.insert(
            id: 'med-1',
            petId: 'pet-1',
            name: drug,
            prescriptionId: const Value<String>('rx-1'),
            createdAt: now,
            updatedAt: now,
          ),
        );
  }

  Future<void> seedRedline(AppDatabase db) async {
    await db.into(db.redlineRules).insert(
          RedlineRulesCompanion.insert(
            ruleId: 'rl_acetaminophen_cat',
            species: 'cat',
            substance: '对乙酰氨基酚',
            aliasesJson: '["扑热息痛","泰诺","Paracetamol"]',
            severity: 'fatal',
            title: '对乙酰氨基酚对猫有致死风险',
            body: '会造成高铁血红蛋白血症与肝坏死，即使很小剂量也可能致命。',
            factsJson: '["常见于人的感冒药与退烧药","误食后立即就医，不要催吐"]',
            sourceRef: 'ASPCA APCC',
            ruleVersion: '2026.11',
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
  }

  testWidgets('MD1 有处方时显示应给量与可执行量，点「已给」后计数与库里都变',
      (WidgetTester tester) async {
    final AppDatabase db = await freshDb(tester);

    // 先建页面、再写库、再看界面 —— 这样才验证得到刷新链路
    await seedPrescription(db);
    await settle(tester);

    // 0.25 mg/kg × 5.1 kg = 1.275 mg；1.25 mg/片 有刻痕 → 1 片
    expect(find.textContaining('应给'), findsOneWidget);
    expect(find.textContaining('≈ 1 片'), findsOneWidget);
    expect(find.textContaining('共 2 次'), findsOneWidget);
    expect(find.textContaining('已给 0 次'), findsOneWidget);

    // 展开算式应给出可核对的推导链
    await tester.tap(find.text('怎么算的'));
    await settle(tester);
    expect(find.textContaining('mg/kg'), findsWidgets);

    await tapAndWait(tester, find.widgetWithText(FilledButton, '已给'));

    // 界面：给了以后有两种正常终态，取决于今天还剩不剩计划时刻。
    //   · 每日 2 次、上午建档 → 还剩一次，「已给 1 次」的 chip 在；
    //   · 每日 2 次、下午两点以后建档 → 第二个时刻跨天被丢掉，今天只有这一次，
    //     给完就进「都记完了」态，chip 不再渲染。
    // 之前把断言钉死在「已给 1 次」上，等于让测试在下午必然失败，
    // 而且报错长得像功能坏了。库层面的断言在下面，那才是真正的证据。
    expect(
      find.textContaining('已给 1 次').evaluate().isNotEmpty ||
          find.textContaining('都记完了').evaluate().isNotEmpty,
      isTrue,
      reason: '给完一次后界面必须明确表示已给过一次或今天都记完了',
    );

    // 库：一条 medication_doses，givenAt 非空，plannedMg ≈ 1.275
    final List<MedicationDose> doses =
        await db.select(db.medicationDoses).get();
    expect(doses.length, 1);
    expect(doses.single.givenAt, isNotNull);
    expect(doses.single.plannedMg, closeTo(1.275, 0.01));
  });

  testWidgets('MD2 红线药名在表单里当场拦截，且保存不落库',
      (WidgetTester tester) async {
    final AppDatabase db = await freshDb(tester);
    await seedRedline(db);
    await settle(tester);

    // 无处方 → 引导页有「建立处方」
    expect(find.text('建立处方'), findsOneWidget);
    await tapAndWait(tester, find.text('建立处方'));

    // 表单已打开，输入一个红线药名
    await tester.enterText(find.byType(TextField).first, '泰诺');
    await settle(tester);

    // 拦截提示出现
    expect(find.textContaining('对乙酰氨基酚'), findsWidgets);
    expect(find.textContaining('不能保存'), findsWidgets);

    // 「保存计划」在表单最底部（v5 表单重设计后按钮文案从「保存处方」改为
    // 「保存计划」），真机屏幕上要先滚动到它。
    // 顺带验证一条可用性事实：拦截出现在药品名下方，用户不用滚到底就能看见。
    await tester.scrollUntilVisible(
      find.text('保存计划'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(tester);
    // 点保存不应该落库
    await tester.tap(find.text('保存计划'));
    await settle(tester);
    expect(await db.select(db.prescriptions).get(), isEmpty,
        reason: '红线命中时绝不允许写出处方');
  });
}
