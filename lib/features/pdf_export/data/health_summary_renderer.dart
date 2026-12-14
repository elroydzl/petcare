/// 健康档案摘要渲染器（A4，一页为设计目标；内容超长由 MultiPage 续页）。
///
/// 与 B12 全量档案的区别：全量档案是「把库里的东西倒出来」（清点），
/// 摘要回答的是「现在什么状况、下一步做什么」（决策）。所以它只印最近的
/// 几次体重、只列进 30 天的用药完成率、只给临期的续药提醒。
///
/// 化验栏按业主决定不做（无结构化数据源）。
library;

import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/weight_format.dart';
import '../domain/export_template.dart';
import '../domain/health_summary_template.dart';
import '../domain/health_summary_view.dart';
import '../domain/pet_report_data.dart';
import 'template_renderer.dart';

class HealthSummaryRenderer extends TemplateRenderer {
  const HealthSummaryRenderer() : _k = _Metrics.normal;

  /// 页头两行之间的空当（pt）。
  ///
  /// 原来是 2，而 pdf 包排文本时不吃 `TextStyle.height`，行距只由前行字身加这个
  /// 空当决定：上一行 16pt 的底线在 785.89 - 16×0.288 ≈ 781.28，下一行 9pt 的顶线
  /// 在 771.69 + 9×1.16 ≈ 782.13 —— 顶线已越过上一行的底线，两行笔画交叠 0.85pt
  /// （报告 qa/full-e2e-20261204 K-04 / S2#5，证据 P-06-header-zoom5.png）。
  /// 16pt 与 9pt 两行不碰头的最小基线距是 15.05pt，原来只有 14.2pt。
  /// 取 5 后基线距 17.2pt，留 2.1pt 余量，页头只长高 3pt，不影响一页装下。
  static const double headerLineGap = 5;

  /// 指定密度档位（仅内部重排用）。
  const HealthSummaryRenderer._density(this._k);

  /// 本次排版的密度档位。渲染时按实际页数逐档收紧白空间，见 [renderWithPaging]。
  final _Metrics _k;

  /// 折线图最多画这么多个点：再多横轴就挤成一个黑块，看不清趋势。
  static const int maxChartPoints = 12;

  @override
  ExportTemplate get template => const HealthSummaryTemplate();

  @override
  Future<Uint8List> render(PetReportData data, ExportTemplate template) async {
    final (Uint8List bytes, int _) = await renderWithPaging(data, template);
    return bytes;
  }

  /// 渲染并同时给出实际页数。
  ///
  /// 「一页打完」是设计目标，但内容随档案变化（多一段既往病史、多几条续药），
  /// 而卡片是整体不可拆的块 —— 总高只要过一点，最后一卡就被整块顶到第 2 页
  /// 唱独角戏。所以排完要数页数：超过一页就换更紧的一档白空间重排，直到落回
  /// 一页；各档都放不下（内容真的超过一页）时按最后一档出，由 MultiPage 正常续页。
  Future<(Uint8List, int)> renderWithPaging(
    PetReportData data,
    ExportTemplate template,
  ) async {
    await ensureFontsLoaded();
    final DateTime now = DateTime.now();
    final HealthSummaryView view = HealthSummaryView.build(data, now: now);

    (Uint8List, int) last = (Uint8List(0), 0);
    for (final _Metrics k in _Metrics.ladder) {
      last = await HealthSummaryRenderer._density(k)._renderOnce(data, view);
      if (last.$2 <= 1) return last;
    }
    return last;
  }

  /// 用当前档位排一版，返回字节与实际页数。
  ///
  /// `Document.save()` 只能调一次（内部 assert 已落盘），所以每换一档都得重建
  /// 文档，不能复用同一个 [pw.Document]。
  Future<(Uint8List, int)> _renderOnce(
    PetReportData data,
    HealthSummaryView view,
  ) async {
    final pw.Font? font = pdfBaseFont;

    final pw.Document doc = pw.Document(
      theme: pw.ThemeData.withFont(
        base: font,
        bold: font,
        fontFallback: font != null ? <pw.Font>[font] : null,
      ),
    );

    final String petName = data.profile?.name ?? '';

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(36, 40, 36, 48),
        header: (pw.Context ctx) => _header(petName, view.generatedAt),
        footer: (pw.Context ctx) => pdfFooter(ctx),
        build: (pw.Context ctx) => _body(data, view),
      ),
    );

    final Uint8List bytes = await doc.save();
    return (bytes, doc.document.pdfPageList.pages.length);
  }

  pw.Widget _header(String petName, DateTime generated) {
    return pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 10),
      padding: const pw.EdgeInsets.only(bottom: 6),
      decoration: const pw.BoxDecoration(
        border: pw.Border(bottom: pw.BorderSide(color: PdfColors.grey400, width: 0.6)),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.end,
        children: <pw.Widget>[
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: <pw.Widget>[
              pw.Text(
                '宠物健康档案',
                style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
              ),
              pw.SizedBox(height: headerLineGap),
              pw.Text(
                petName.isEmpty ? 'PetCare' : 'PetCare · $petName',
                style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
              ),
            ],
          ),
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: <pw.Widget>[
              pw.Text(
                '生成日期 ${pdfFmtDate(generated)}',
                style: const pw.TextStyle(fontSize: 9),
              ),
              pw.SizedBox(height: headerLineGap),
              pw.Text(
                '数据来自本机记录，未上传',
                style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<pw.Widget> _body(PetReportData data, HealthSummaryView view) {
    // 目标是 A4 一页。第一版竖排六段在第 2 页只剩「下次复查」一张卡，
    // 于是把「应急信息」并进右侧列、间距从 10 收到 7、折线图从 108 收到 96 ——
    // 只调版面，不删任何一栏（业主指定的栏目一个都不能少）。
    return <pw.Widget>[
      _profileCard(data.profile, view),
      pw.SizedBox(height: _k.gap),
      pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: <pw.Widget>[
          pw.Expanded(child: _vaccineCard(data, view)),
          pw.SizedBox(width: 8),
          pw.Expanded(child: _medicationCard(data, view)),
        ],
      ),
      pw.SizedBox(height: _k.gap),
      _weightCard(view, data.weights),
      pw.SizedBox(height: _k.gap),
      pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: <pw.Widget>[
          pw.Expanded(child: _dailyCard(view)),
          pw.SizedBox(width: 8),
          pw.Expanded(
            child: pw.Column(
              children: <pw.Widget>[
                _visitCard(view),
                pw.SizedBox(height: _k.gap),
                _emergencyCard(view),
              ],
            ),
          ),
        ],
      ),
      pw.SizedBox(height: _k.gap),
      // 病史在「下次复查」之前：它属于"医生要知道的背景"，而不是待办。
      // 老档案没写病史时整段不印，免得留一张空卡。
      if (_historyCard(view) case final pw.Widget card) ...<pw.Widget>[
        card,
        pw.SizedBox(height: _k.gap),
      ],
      _planCard(view),
    ];
  }

  /// 既往病史：档案里那段自由文本，原样印，不加工、不摘要。
  pw.Widget? _historyCard(HealthSummaryView view) {
    final String text = (view.medicalHistory ?? '').trim();
    if (text.isEmpty) return null;
    return _card(
      title: '既往病史',
      children: <pw.Widget>[_line(text)],
    );
  }

  // ---- 各卡片 ----

  pw.Widget _card({
    required String title,
    required List<pw.Widget> children,
    PdfColor? border,
    PdfColor? background,
  }) {
    return pw.Container(
      padding: pw.EdgeInsets.all(_k.cardPad),
      decoration: pw.BoxDecoration(
        color: background ?? PdfColors.grey100,
        borderRadius: pw.BorderRadius.circular(6),
        border: border == null ? null : pw.Border.all(color: border, width: 0.8),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: <pw.Widget>[
          pw.Text(
            title,
            style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: _k.titleGap),
          ...children,
        ],
      ),
    );
  }

  pw.Widget _line(String text, {bool bold = false, PdfColor? color}) {
    return pw.Padding(
      padding: pw.EdgeInsets.only(bottom: _k.lineGap),
      child: pw.Text(
        text,
        style: pw.TextStyle(
          fontSize: 9,
          color: color,
          fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        ),
      ),
    );
  }

  pw.Widget _profileCard(ReportPetProfile? p, HealthSummaryView view) {
    if (p == null) {
      return _card(
        title: '宠物档案',
        children: <pw.Widget>[_line('暂无档案')],
      );
    }
    final List<String> cells = <String>[
      '名字 ${p.name}',
      '物种 ${_speciesLabel(p.speciesName)}',
      if (p.breed != null && p.breed!.isNotEmpty) '品种 ${p.breed}',
      if (p.sexLabel != null) '性别 ${p.sexLabel}',
      if (p.birthDate != null) '生日 ${pdfFmtDate(p.birthDate!)}',
      if (p.birthDate != null) '年龄 ${_ageText(p.birthDate!, view.generatedAt)}',
      if (p.neutered) '已绝育',
      if (p.chipId != null && p.chipId!.isNotEmpty) '芯片号 ${p.chipId}',
      if (view.trend.points.isNotEmpty)
        '最新体重 ${formatKilogramNumber(view.trend.points.last.grams)} kg'
            '（${pdfFmtDate(view.trend.points.last.measuredAt)}）',
    ];

    return _card(
      title: '宠物档案',
      children: <pw.Widget>[
        pw.Wrap(
          spacing: 14,
          runSpacing: 4,
          children: <pw.Widget>[
            for (final String c in cells)
              pw.Text(c, style: const pw.TextStyle(fontSize: 9)),
          ],
        ),
      ],
    );
  }

  pw.Widget _vaccineCard(PetReportData data, HealthSummaryView view) {
    final List<pw.Widget> rows = <pw.Widget>[];
    if (data.vaccines.isEmpty) {
      rows.add(_line('暂无疫苗记录'));
    } else {
      final ReportVaccine last = data.vaccines.first;
      rows.add(
        _line(
          '最近：${last.name} · ${pdfFmtDate(last.vaccinatedAt)}'
          '${last.nextDueAt == null ? '' : ' · 下次 ${pdfFmtDate(last.nextDueAt!)}'}',
        ),
      );
    }
    rows.add(
      _line(
        data.dewormings.isEmpty
            ? '驱虫：暂无记录'
            : '驱虫：最近 ${data.dewormings.first.kindLabel}'
                  '（${data.dewormings.first.drugName}）'
                  '${data.dewormings.first.nextDueAt == null ? '' : ' · 下次 ${pdfFmtDate(data.dewormings.first.nextDueAt!)}'}',
      ),
    );
    if (view.overdueVaccines.isNotEmpty) {
      rows.add(
        _line(
          '疫苗到期：${view.overdueVaccines.join('、')}',
          bold: true,
          color: PdfColors.red800,
        ),
      );
    }
    if (view.overdueDewormings.isNotEmpty) {
      rows.add(
        _line(
          '驱虫到期：${view.overdueDewormings.join('、')}',
          bold: true,
          color: PdfColors.red800,
        ),
      );
    }
    return _card(title: '疫苗与驱虫', children: rows);
  }

  pw.Widget _medicationCard(PetReportData data, HealthSummaryView view) {
    final List<pw.Widget> rows = <pw.Widget>[];
    if (data.prescriptions.isEmpty) {
      rows.add(_line('暂无用药计划'));
    } else {
      rows.add(
        _line('当前 ${data.prescriptions.length} 个计划', bold: true),
      );
      for (final ReportPrescription p in data.prescriptions.take(3)) {
        rows.add(
          _line(
            reportPrescriptionLine(p),
          ),
        );
      }
    }
    rows.add(
      _line(
        '近 ${view.adherence.days} 天完成率：${view.adherence.text}',
        bold: view.adherence.needsAttention,
        color: view.adherence.needsAttention ? PdfColors.red800 : null,
      ),
    );
    if (view.renewals.isEmpty) {
      rows.add(_line('续药：近期无需续药'));
    } else {
      for (final RenewalItem r in view.renewals.take(3)) {
        rows.add(
          _line(
            r.text,
            bold: r.urgent,
            color: r.urgent ? PdfColors.red800 : null,
          ),
        );
      }
    }
    return _card(title: '当前用药计划', children: rows);
  }

  pw.Widget _weightCard(HealthSummaryView view, List<ReportWeightPoint> raw) {
    final List<ReportWeightPoint> pts = view.trend.points.length >
            maxChartPoints
        ? view.trend.points.sublist(view.trend.points.length - maxChartPoints)
        : view.trend.points;

    if (pts.isEmpty) {
      return _card(
        title: '体重趋势',
        children: <pw.Widget>[_line('暂无体重记录')],
      );
    }

    final double minG = pts
        .map((ReportWeightPoint p) => p.grams)
        .reduce((double a, double b) => a < b ? a : b);
    final double maxG = pts
        .map((ReportWeightPoint p) => p.grams)
        .reduce((double a, double b) => a > b ? a : b);

    return _card(
      title: '体重趋势',
      children: <pw.Widget>[
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: <pw.Widget>[
            pw.Text(view.trend.spanText, style: const pw.TextStyle(fontSize: 8)),
            pw.Text(
              // 这是「范围」而不是趋势方向：写清楚免得读成「从 4.40 掉到 4.15」。
              '范围 ${formatKilogramNumber(minG)} – '
              '${formatKilogramNumber(maxG)} kg',
              style: const pw.TextStyle(fontSize: 8),
            ),
          ],
        ),
        pw.SizedBox(height: 4),
        pw.Container(
          height: _k.chartHeight,
          padding: const pw.EdgeInsets.symmetric(horizontal: 2, vertical: 4),
          decoration: pw.BoxDecoration(
            color: PdfColors.white,
            border: pw.Border.all(color: PdfColors.grey300, width: 0.4),
            borderRadius: pw.BorderRadius.circular(4),
          ),
          child: pw.CustomPaint(
            // 宽度必须是无穷大交给约束去收（= 卡片内宽）。
            // 传 0 会被 `constraints.constrain(size)` 收成 0 宽，painter 拿到的
            // box.size.x 就是 0：所有点挤在同一条竖线上，等于没画。
            size: PdfPoint(double.infinity, _k.chartHeight),
            painter: (PdfGraphics canvas, PdfPoint size) {
              _paintWeightChart(canvas, size, pts, minG, maxG);
            },
          ),
        ),
        pw.SizedBox(height: 3),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: <pw.Widget>[
            pw.Text(
              pdfFmtDate(pts.first.measuredAt),
              style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey700),
            ),
            pw.Text(
              view.trend.changeText,
              style: pw.TextStyle(
                fontSize: 8,
                fontWeight: view.trend.level == WeightTrendLevel.strong
                    ? pw.FontWeight.bold
                    : pw.FontWeight.normal,
                color: view.trend.level == WeightTrendLevel.none
                    ? PdfColors.grey800
                    : PdfColors.red800,
              ),
            ),
            pw.Text(
              pdfFmtDate(pts.last.measuredAt),
              style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey700),
            ),
          ],
        ),
      ],
    );
  }

  /// 折线 + 数据点（业主明确要求：折线图带点，不许条形图）。
  ///
  /// 纯矢量：横向网格线、一条 polyline、每点一个实心圆。这样在 PDF 内容流里
  /// 能查到 `m`/`l`/`S`（路径）与 `c`（曲线）算子，可作为「确实画了图」
  /// 的物证 —— 不是拿字符拼出来的假图。
  void _paintWeightChart(
    PdfGraphics canvas,
    PdfPoint size,
    List<ReportWeightPoint> pts,
    double minG,
    double maxG,
  ) {
    const double padL = 8;
    const double padR = 8;
    const double padT = 8;
    const double padB = 8;
    final double w = size.x - padL - padR;
    final double h = size.y - padT - padB;
    if (w <= 0 || h <= 0) return;

    // 网格（4 条横线，含上下边界）。
    canvas
      ..setStrokeColor(PdfColors.grey300)
      ..setLineWidth(0.3);
    for (int i = 0; i <= 3; i++) {
      final double y = padT + h * i / 3;
      canvas
        ..moveTo(padL, y)
        ..lineTo(padL + w, y)
        ..strokePath();
    }

    final double span = maxG - minG;
    double yOf(double grams) {
      if (span <= 0) return padT + h / 2;
      return padT + h * (1 - (grams - minG) / span);
    }

    double xOf(int i) {
      if (pts.length == 1) return padL + w / 2;
      return padL + w * i / (pts.length - 1);
    }

    // 折线。
    if (pts.length >= 2) {
      canvas
        ..setStrokeColor(PdfColors.blue700)
        ..setLineWidth(1.2);
      canvas.moveTo(xOf(0), yOf(pts.first.grams));
      for (int i = 1; i < pts.length; i++) {
        canvas.lineTo(xOf(i), yOf(pts[i].grams));
      }
      canvas.strokePath();
    }

    // 数据点（空心描边 + 实心填充，保证在白底与网格上都看得见）。
    for (int i = 0; i < pts.length; i++) {
      final double x = xOf(i);
      final double y = yOf(pts[i].grams);
      canvas
        ..setFillColor(PdfColors.white)
        ..drawEllipse(x, y, 3, 3)
        ..fillPath()
        ..setStrokeColor(PdfColors.blue700)
        ..setLineWidth(0.9)
        ..drawEllipse(x, y, 3, 3)
        ..strokePath()
        ..setFillColor(PdfColors.blue700)
        ..drawEllipse(x, y, 1.6, 1.6)
        ..fillPath();
    }
  }

  pw.Widget _dailyCard(HealthSummaryView view) {
    final List<pw.Widget> rows = <pw.Widget>[];
    if (view.metricAverages.isEmpty) {
      rows.add(_line('近 7 天暂无日常记录'));
    } else {
      for (final MetricAverage m in view.metricAverages.take(6)) {
        rows.add(_line('${m.label}：${m.valueText}'));
      }
    }
    return _card(title: '日常指标近况', children: rows);
  }

  pw.Widget _visitCard(HealthSummaryView view) {
    final ReportTimelineEvent? v = view.lastVisit;
    if (v == null) {
      return _card(
        title: '最近就诊',
        children: <pw.Widget>[_line('暂无就诊记录')],
      );
    }
    return _card(
      title: '最近就诊',
      children: <pw.Widget>[
        _line('${pdfFmtDate(v.occurredAt)} · ${v.title}', bold: true),
        if (v.detail != null && v.detail!.isNotEmpty) _line(v.detail!),
        if ((v.hospital ?? '').isNotEmpty || (v.doctor ?? '').isNotEmpty)
          _line(
            <String?>[v.hospital, v.doctor]
                .whereType<String>()
                .where((String s) => s.isNotEmpty)
                .join(' / '),
          ),
      ],
    );
  }

  pw.Widget _emergencyCard(HealthSummaryView view) {
    return _card(
      title: '应急信息',
      background: PdfColors.red50,
      border: PdfColors.red200,
      children: <pw.Widget>[
        for (final String line in view.emergencyLines)
          _line(
            line,
            bold: line.startsWith('过敏史') && !line.contains('暂无'),
            color: line.startsWith('过敏史') && !line.contains('暂无')
                ? PdfColors.red900
                : null,
          ),
      ],
    );
  }

  pw.Widget _planCard(HealthSummaryView view) {
    return _card(
      title: '下次复查与就诊准备',
      children: <pw.Widget>[
        // 两列而不是一列竖排：整份摘要的目标是 A4 **一页**打完，
        // 底部这几行竖排会把问兽医清单顶到第二页（只有六行，很难看）。
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: <pw.Widget>[
            pw.Expanded(
              flex: 5,
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: <pw.Widget>[
                  _line('下次体检', bold: true),
                  _line(
                    '${pdfFmtDate(view.plan.checkupDueAt)}'
                    '（${view.plan.checkupBasis}）',
                  ),
                  pw.SizedBox(height: 3),
                  _line('下次称重', bold: true),
                  _line(
                    '${pdfFmtDate(view.plan.weighDueAt)}'
                    '（${view.plan.weighBasis}）',
                  ),
                ],
              ),
            ),
            pw.SizedBox(width: 12),
            pw.Expanded(
              flex: 6,
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: <pw.Widget>[
                  _line('就诊时问兽医', bold: true),
                  for (final String q in view.vetQuestions) _line('· $q'),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// 物种名的中文兜底。
  ///
  /// 档案表里 `pets.species` 存的是代码（cat/dog/...），报告的名目值优先取
  /// `species_profiles.display_name`；这张表没种上时（测试库、被清空的机器）
  /// 报告就会直接印出 `cat`。这里给一份静态映射兜底，仅影响显示，不动数据。
  static const Map<String, String> _speciesLabels = <String, String>{
    'cat': '猫',
    'dog': '狗',
    'bird': '鸟',
    'rabbit': '兔',
    'rodent': '啮齿类',
    'reptile': '爬行类',
    'fish': '鱼',
    'other': '其他',
  };

  String _speciesLabel(String raw) => _speciesLabels[raw] ?? raw;

  String _ageText(DateTime birth, DateTime now) {
    final int months = (now.year - birth.year) * 12 + (now.month - birth.month) -
        (now.day < birth.day ? 1 : 0);
    if (months < 0) return '—';
    if (months < 12) return '$months 个月';
    final int years = months ~/ 12;
    final int rest = months % 12;
    return rest == 0 ? '$years 岁' : '$years 岁 $rest 个月';
  }
}

/// 版面密度档位：只收白空间，不动正文字号、不删栏目。
///
/// 一页打不满就依次收紧：卡片内边距 → 卡间距 → 标题与正文间距 → 行距 →
/// 折线图高度。这些都不影响可读性（字号 9pt 起保持不变），只是把「多一段
/// 病史就多出一页」这类内容差异吸收掉。
class _Metrics {
  const _Metrics({
    required this.gap,
    required this.cardPad,
    required this.titleGap,
    required this.lineGap,
    required this.chartHeight,
  });

  /// 卡与卡之间的竖向间距。
  final double gap;

  /// 卡片内边距（四边同值）。
  final double cardPad;

  /// 卡片标题与正文之间的间距。
  final double titleGap;

  /// 每行正文下方的间距。
  final double lineGap;

  /// 体重折线图容器高度。
  final double chartHeight;

  /// 正常档：未做任何收紧时的原值。
  static const _Metrics normal = _Metrics(
    gap: 7,
    cardPad: 10,
    titleGap: 5,
    lineGap: 2,
    chartHeight: 96,
  );

  /// 收紧一档。
  static const _Metrics compact = _Metrics(
    gap: 5,
    cardPad: 8,
    titleGap: 4,
    lineGap: 1.2,
    chartHeight: 82,
  );

  /// 最紧一档：内容逼近一页时的兜底，仍不缩字号。
  static const _Metrics tight = _Metrics(
    gap: 3.5,
    cardPad: 6.5,
    titleGap: 3,
    lineGap: 0.6,
    chartHeight: 68,
  );

  /// 依次尝试的档位顺序（松 → 紧）。
  static const List<_Metrics> ladder = <_Metrics>[normal, compact, tight];
}
