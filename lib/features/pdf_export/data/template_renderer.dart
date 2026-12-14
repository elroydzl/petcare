/// 渲染抽象与默认病历渲染器。
///
/// 新增模板 = 实现 [ExportTemplate] + 实现 [TemplateRenderer] +
/// 在 export_template_registry.dart 注册表加一行（模板与渲染器一一对应）。
library;

import 'dart:typed_data';

import 'package:flutter/services.dart' show ByteData, rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/weight_format.dart';
import '../domain/default_medical_template.dart' show DefaultMedicalTemplate;
import '../domain/full_archive_template.dart' show FullArchiveTemplate;
import '../domain/export_template.dart';
import '../domain/pet_report_data.dart';

/// 渲染器抽象。输入是已按声明填好的数据，输出 PDF 字节。
abstract class TemplateRenderer {
  const TemplateRenderer();
  /// 渲染哪个模板（渲染器与模板一一对应）。
  ExportTemplate get template;

  Future<Uint8List> render(PetReportData data, ExportTemplate template);
}

/// 中文字体加载。TTF 放 assets/fonts，pdf 包运行时子集化，
/// 产物里只嵌入用到的 glyph。
pw.Font? _baseFont;

Future<void> ensureFontsLoaded() async {
  if (_baseFont != null) return;
  final ByteData base = await rootBundle.load(
    // A9：子集字体（GB2312 + 源码用字），由 tool/subset_font.py 生成。
    'assets/fonts/NotoSansSC-Subset.ttf',
  );
  _baseFont = pw.Font.ttf(base);
}

/// 测试注入用：允许替换字体字节来源。
void setFontsForTest(pw.Font font) {
  _baseFont = font;
}

/// 已加载的中文字体（未加载时为 null）。供同目录其它渲染器复用，
/// 免得每个模板各自维护一份字体缓存。
pw.Font? get pdfBaseFont => _baseFont;

/// PDF 里的日期格式（`yyyy-MM-dd`）。模板间共用一份，避免各写一遍。
String pdfFmtDate(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// PDF 里的数字格式：整数不带小数，其余两位。
String pdfNum(double v) =>
    v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

/// 共用页脚：红线文案 + 页码。
///
/// 提到文件级是因为三个渲染器都要一模一样的页脚 —— 复制的后果是某天只改一份，
/// 同一次导出里两页的红线文案就不一致了。
pw.Widget pdfFooter(pw.Context ctx) {
  return pw.Container(
    margin: const pw.EdgeInsets.only(top: 8),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: <pw.Widget>[
        pw.Divider(color: PdfColors.grey400, thickness: 0.5),
        pw.SizedBox(height: 4),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: <pw.Widget>[
            pw.Expanded(
              child: pw.Text(
                '本文件为护理记录整理，医疗判断请以执业兽医意见为准。',
                style: const pw.TextStyle(fontSize: 8),
              ),
            ),
            pw.Text(
              '第 ${ctx.pageNumber} 页 / 共 ${ctx.pagesCount} 页',
              style: const pw.TextStyle(fontSize: 8),
            ),
          ],
        ),
      ],
    ),
  );
}

/// 默认病历渲染器：
/// 页眉（宠物名 + 生成日期）+ 档案摘要 + 倒序事件表 + 用药 + 疫苗/驱虫 +
/// 体重数据表；每页页脚带页码与红线文案。
class DefaultMedicalRenderer extends TemplateRenderer {
  const DefaultMedicalRenderer();

  @override
  ExportTemplate get template => const DefaultMedicalTemplate();

  @override
  Future<Uint8List> render(PetReportData data, ExportTemplate template) async {
    await ensureFontsLoaded();
    final pw.Font? font = _baseFont;

    final pw.Document doc = pw.Document(
      theme: pw.ThemeData.withFont(
        base: font,
        bold: font,
        fontFallback: font != null ? <pw.Font>[font] : null,
      ),
    );

    final String petName = data.profile?.name ?? '';
    final String generated = _fmtDate(DateTime.now());

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(40, 48, 40, 56),
        header: (pw.Context ctx) => _header(petName, generated),
        footer: (pw.Context ctx) => _footer(ctx),
        build: (pw.Context ctx) => _body(data),
      ),
    );

    return doc.save();
  }

  pw.Widget _header(String petName, String generated) {
    return pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 12),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: <pw.Widget>[
          pw.Text(
            petName.isEmpty ? '护理记录' : '$petName · 护理记录',
            style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
          ),
          pw.Text('生成日期 $generated', style: const pw.TextStyle(fontSize: 9)),
        ],
      ),
    );
  }

  pw.Widget _footer(pw.Context ctx) {
    return pw.Container(
      margin: const pw.EdgeInsets.only(top: 8),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: <pw.Widget>[
          pw.Divider(color: PdfColors.grey400, thickness: 0.5),
          pw.SizedBox(height: 4),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: <pw.Widget>[
              pw.Expanded(
                child: pw.Text(
                  '本文件为护理记录整理，医疗判断请以执业兽医意见为准。',
                  style: const pw.TextStyle(fontSize: 8),
                ),
              ),
              pw.Text(
                '第 ${ctx.pageNumber} 页 / 共 ${ctx.pagesCount} 页',
                style: const pw.TextStyle(fontSize: 8),
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<pw.Widget> _body(PetReportData data) {
    return <pw.Widget>[
      if (data.profile != null) _profileSection(data.profile!),
      _sectionTitle('健康事件'),
      if (data.timeline.isEmpty)
        _emptyHint('暂无健康事件记录')
      else
        _eventsTable(data.timeline),
      _sectionTitle('用药记录'),
      if (data.medications.isEmpty)
        _emptyHint('暂无给药记录')
      else
        _dosesTable(data.medications),
      _sectionTitle('疫苗记录'),
      if (data.vaccines.isEmpty)
        _emptyHint('暂无疫苗记录')
      else
        _vaccinesTable(data.vaccines),
      _sectionTitle('驱虫记录'),
      if (data.dewormings.isEmpty)
        _emptyHint('暂无驱虫记录')
      else
        _dewormingsTable(data.dewormings),
      _sectionTitle('体重数据'),
      if (data.weights.isEmpty)
        _emptyHint('暂无体重记录')
      else
        _weightsTable(data.weights),
    ];
  }

  pw.Widget _profileSection(ReportPetProfile p) {
    final List<String> rows = <String>[
      '名字：${p.name}',
      '物种：${p.speciesName}',
      if (p.breed != null && p.breed!.isNotEmpty) '品种：${p.breed}',
      if (p.sexLabel != null) '性别：${p.sexLabel}',
      if (p.birthDate != null) '出生日期：${_fmtDate(p.birthDate!)}',
      if (p.neutered) '绝育：已绝育',
      if (p.chipId != null && p.chipId!.isNotEmpty) '芯片号：${p.chipId}',
      if (p.allergies != null && p.allergies!.isNotEmpty) '过敏：${p.allergies}',
      if (p.medicalHistory != null && p.medicalHistory!.isNotEmpty)
        '既往记录：${p.medicalHistory}',
      if (p.specialNotes != null && p.specialNotes!.isNotEmpty)
        '特殊备注：${p.specialNotes}',
    ];

    return pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 16),
      padding: const pw.EdgeInsets.all(12),
      decoration: pw.BoxDecoration(
        color: PdfColors.grey100,
        borderRadius: pw.BorderRadius.circular(8),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: <pw.Widget>[
          pw.Text(
            '宠物档案',
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 6),
          for (final String line in rows)
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 2),
              child: pw.Text(line, style: const pw.TextStyle(fontSize: 10)),
            ),
        ],
      ),
    );
  }

  pw.Widget _sectionTitle(String text) {
    return pw.Container(
      margin: const pw.EdgeInsets.only(top: 12, bottom: 6),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: <pw.Widget>[
          pw.Text(
            text,
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
          ),
          pw.Divider(color: PdfColors.grey400, thickness: 0.5),
        ],
      ),
    );
  }

  pw.Widget _emptyHint(String text) {
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 6),
      child: pw.Text(text, style: const pw.TextStyle(fontSize: 9)),
    );
  }

  pw.Widget _eventsTable(List<ReportTimelineEvent> events) {
    return pw.TableHelper.fromTextArray(
      headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
      cellStyle: const pw.TextStyle(fontSize: 9),
      headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
      border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
      headers: <String>['日期', '类型', '内容', '医院/医生'],
      data: <List<String>>[
        for (final ReportTimelineEvent e in events)
          <String>[
            _fmtDate(e.occurredAt),
            e.kindLabel,
            e.detail == null || e.detail!.isEmpty
                ? e.title
                : '${e.title}：${e.detail}',
            <String?>[e.hospital, e.doctor]
                .whereType<String>()
                .where((String s) => s.isNotEmpty)
                .join(' / '),
          ],
      ],
    );
  }

  pw.Widget _dosesTable(List<ReportMedicationDose> doses) {
    return pw.TableHelper.fromTextArray(
      headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
      cellStyle: const pw.TextStyle(fontSize: 9),
      headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
      border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
      headers: <String>['日期', '药名', '剂量', '备注'],
      data: <List<String>>[
        for (final ReportMedicationDose d in doses)
          <String>[
            _fmtDate(d.givenAt),
            d.medicationName,
            _doseAmount(d),
            <String>[
              if (d.isExtra) '额外给药',
              if (d.skipped) '跳过',
              if (d.note != null && d.note!.isNotEmpty) d.note!,
            ].join(' · '),
          ],
      ],
    );
  }

  pw.Widget _vaccinesTable(List<ReportVaccine> rows) {
    return pw.TableHelper.fromTextArray(
      headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
      cellStyle: const pw.TextStyle(fontSize: 9),
      headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
      border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
      headers: <String>['日期', '疫苗', '医院', '批次', '下次到期'],
      data: <List<String>>[
        for (final ReportVaccine v in rows)
          <String>[
            _fmtDate(v.vaccinatedAt),
            v.name,
            v.hospital ?? '',
            v.batchNo ?? '',
            v.nextDueAt == null ? '' : _fmtDate(v.nextDueAt!),
          ],
      ],
    );
  }

  pw.Widget _dewormingsTable(List<ReportDeworming> rows) {
    return pw.TableHelper.fromTextArray(
      headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
      cellStyle: const pw.TextStyle(fontSize: 9),
      headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
      border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
      headers: <String>['日期', '类型', '药物', '剂量', '下次到期'],
      data: <List<String>>[
        for (final ReportDeworming d in rows)
          <String>[
            _fmtDate(d.usedAt),
            d.kindLabel,
            d.drugName,
            d.doseText ?? '',
            d.nextDueAt == null ? '' : _fmtDate(d.nextDueAt!),
          ],
      ],
    );
  }

  pw.Widget _weightsTable(List<ReportWeightPoint> rows) {
    return pw.TableHelper.fromTextArray(
      headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
      cellStyle: const pw.TextStyle(fontSize: 9),
      headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
      border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
      headers: <String>['日期', '体重', '备注'],
      data: <List<String>>[
        for (final ReportWeightPoint w in rows)
          <String>[
            _fmtDate(w.measuredAt),
            '${formatKilogramNumber(w.grams)} kg',
            w.note ?? '',
          ],
      ],
    );
  }

  String _doseAmount(ReportMedicationDose d) {
    final double? mg = d.actualMg ?? d.plannedMg;
    if (mg == null) return '';
    return '${_num(mg)} mg';
  }

  String _num(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  String _fmtDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}

/// 全量档案渲染器（B12）。
///
/// 版式上**故意不复用默认模板的 body**：那套顺序是病历叙事（事件→用药→
/// 疫苗→体重），而全量档案是清点（日常→体重→事件→用药→疫苗→用品）。
/// 但页眉页脚、段落标题、各张表都直接调 [DefaultMedicalRenderer] 的私有
/// 实现（同库可见），样式不会因为多了个模板而漂移。
class FullArchiveRenderer extends TemplateRenderer {
  const FullArchiveRenderer();

  /// 只借用它的排版方法，不跑它的 render。
  static const DefaultMedicalRenderer _parts = DefaultMedicalRenderer();

  @override
  ExportTemplate get template => const FullArchiveTemplate();

  @override
  Future<Uint8List> render(PetReportData data, ExportTemplate template) async {
    await ensureFontsLoaded();
    final pw.Font? font = _baseFont;

    final pw.Document doc = pw.Document(
      theme: pw.ThemeData.withFont(
        base: font,
        bold: font,
        fontFallback: font != null ? <pw.Font>[font] : null,
      ),
    );

    final String petName = data.profile?.name ?? '';
    final String generated = _parts._fmtDate(DateTime.now());

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(40, 48, 40, 56),
        header: (pw.Context ctx) => _parts._header(petName, generated),
        footer: (pw.Context ctx) => _parts._footer(ctx),
        build: (pw.Context ctx) => _body(data),
      ),
    );

    return doc.save();
  }

  List<pw.Widget> _body(PetReportData data) {
    return <pw.Widget>[
      if (data.profile != null) _parts._profileSection(data.profile!),
      _parts._sectionTitle('日常记录'),
      if (data.dailyLogs.isEmpty)
        _parts._emptyHint('暂无日常记录')
      else
        _dailyLogsTable(data.dailyLogs),
      _parts._sectionTitle('体重数据'),
      if (data.weights.isEmpty)
        _parts._emptyHint('暂无体重记录')
      else
        _parts._weightsTable(data.weights),
      _parts._sectionTitle('健康事件'),
      if (data.timeline.isEmpty)
        _parts._emptyHint('暂无健康事件记录')
      else
        _parts._eventsTable(data.timeline),
      _parts._sectionTitle('用药记录'),
      if (data.medications.isEmpty)
        _parts._emptyHint('暂无给药记录')
      else
        _parts._dosesTable(data.medications),
      _parts._sectionTitle('疫苗记录'),
      if (data.vaccines.isEmpty)
        _parts._emptyHint('暂无疫苗记录')
      else
        _parts._vaccinesTable(data.vaccines),
      _parts._sectionTitle('驱虫记录'),
      if (data.dewormings.isEmpty)
        _parts._emptyHint('暂无驱虫记录')
      else
        _parts._dewormingsTable(data.dewormings),
      _parts._sectionTitle('用品库存'),
      if (data.supplies.isEmpty)
        _parts._emptyHint('暂无用品记录')
      else
        _suppliesTable(data.supplies),
    ];
  }

  pw.Widget _dailyLogsTable(List<ReportDailyLog> rows) {
    return pw.TableHelper.fromTextArray(
      headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
      cellStyle: const pw.TextStyle(fontSize: 9),
      headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
      border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
      headers: <String>['日期', '项目', '数值', '备注'],
      data: <List<String>>[
        for (final ReportDailyLog r in rows)
          <String>[
            _parts._fmtDate(r.occurredAt),
            r.metricLabel,
            r.valueText ?? '—',
            r.note ?? '',
          ],
      ],
    );
  }

  pw.Widget _suppliesTable(List<ReportSupply> rows) {
    return pw.TableHelper.fromTextArray(
      headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
      cellStyle: const pw.TextStyle(fontSize: 9),
      headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
      border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
      headers: <String>['名称', '分类', '余量', '有效期'],
      data: <List<String>>[
        for (final ReportSupply s in rows)
          <String>[
            s.name,
            s.category,
            s.remainingUnits == null
                ? ''
                : '${_parts._num(s.remainingUnits!)}'
                      '${s.unitName == null ? '' : ' ${s.unitName}'}',
            s.expireAt == null ? '' : _parts._fmtDate(s.expireAt!),
          ],
      ],
    );
  }
}
