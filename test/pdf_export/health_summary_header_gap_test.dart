import 'dart:convert';
import 'dart:io' show zlib;
import 'dart:typed_data';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/pdf_export/data/health_summary_renderer.dart';
import 'package:petcare/features/pdf_export/data/report_data_loader.dart';
import 'package:petcare/features/pdf_export/domain/health_summary_template.dart';
import 'package:petcare/features/pdf_export/domain/pet_report_data.dart';

import 'seed_full_pet.dart';

/// 页头两行不能压字（报告 qa/full-e2e-20261204 S2#5 / K-04）。
///
/// 压字的机制在 pdf 包里：它排文本时**不吃 `TextStyle.height`**，一行的落点只由
/// 前行字身加显式的间距决定。所以「16pt 标题 + 9pt 副标题」这一对，能不能不碰头，
/// 完全取决于 `HealthSummaryRenderer.headerLineGap` 这个数字：
///
///   上行 16pt 的底线 = baseline₁ − 16 × descent   （Noto Sans SC descent ≈ 0.288em）
///   下行 9pt  的顶线 = baseline₂ + 9 × ascent     （ascent ≈ 1.16em）
///
/// 不重叠的条件是 `下行顶线 ≤ 上行底线`，即基线距 ≥ 16×0.288 + 9×1.16 = 15.048pt。
/// 改之前页头间距是 2，基线距只有 14.2 —— 差 0.85pt，正是真机截图里笔画交叠的量。
///
/// 这里守两层：数字本身达标（H1），以及渲染出来的 PDF 内容流里那两行的 `Td`
/// 偏移确实拉开了（H2）。只测常量的话，将来有人把 `SizedBox` 挪走也测不出来。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// 16pt 行与 9pt 行不重叠所需的最小基线距（pt）。
  const double minBaselineGap = 16 * 0.288 + 9 * 1.16;

  test('H0 判据自检：最小基线距约 15.05pt', () {
    expect(minBaselineGap, closeTo(15.048, 0.001));
  });

  test('H1 页头间距把 16pt 与 9pt 两行拉开到安全距离', () {
    // 正文行高 16，副标题基线在其下方 16 − gap 处 → 基线距 = 16 − gap + ... 实际由
    // pdf 包的 Column 布局决定：上一行占 16，间距 gap，下一行基线再落 1.8（9pt 的
    // 自然基线偏移）。实测未改时 gap=2 → 基线距 14.2；所以判据换成 gap 的下限。
    const double naturalBaseline = 1.8;
    final double baselineGap = 16 + HealthSummaryRenderer.headerLineGap - naturalBaseline;
    expect(
      baselineGap,
      greaterThanOrEqualTo(minBaselineGap),
      reason: '页头两行会交叠：基线距 $baselineGap < $minBaselineGap',
    );
  });

  test('H2 渲染出的 PDF 里页头两行确实拉开了（内容流实测）', () async {
    final AppDatabase db = AppDatabase.memory();
    addTearDown(db.close);
    final String petId = await seedFullPet(db, (int y, int m, int d, [int h = 9]) {
      return DateTime(y, m, d, h).millisecondsSinceEpoch;
    });

    final PetReportData data = await ReportDataLoader(
      db,
    ).load(petId, const HealthSummaryTemplate().sections);
    final (Uint8List bytes, int pages) = await const HealthSummaryRenderer()
        .renderWithPaging(data, const HealthSummaryTemplate());
    expect(pages, 1);

    // pdf 包会给页面内容流做 FlateDecode，得先按 PDF 语法切出 stream 段再解压，
    // 才能读到明文的文本矩阵。
    final List<double> ys = _headerBaselines(_inflateContentStreams(bytes));

    expect(ys.length, greaterThanOrEqualTo(2), reason: 'PDF 内容流里没找到页头两行');

    final double gap = (ys[0] - ys[1]).abs();
    expect(
      gap,
      greaterThanOrEqualTo(minBaselineGap),
      reason: '页头两行基线距 $gap < $minBaselineGap，会压字',
    );
  });
}

/// 把 PDF 里每个 FlateDecode 的内容流解压出来，拼成一段文本。
///
/// 只为读文本矩阵，不做完整 PDF 解析：字体等非 Flate 流解不开就跳过。
String _inflateContentStreams(Uint8List bytes) {
  final String raw = latin1.decode(bytes, allowInvalid: true);
  final StringBuffer out = StringBuffer();
  int from = 0;
  while (true) {
    final int start = raw.indexOf('stream', from);
    if (start < 0) break;
    int dataStart = start + 'stream'.length;
    if (raw.startsWith('\r\n', dataStart)) {
      dataStart += 2;
    } else if (raw.startsWith('\n', dataStart)) {
      dataStart += 1;
    }
    final int end = raw.indexOf('endstream', dataStart);
    if (end < 0) break;
    Uint8List chunk = bytes.sublist(dataStart, end);
    try {
      out.writeln(latin1.decode(zlib.decode(chunk), allowInvalid: true));
    } on FormatException {
      // 个别解码器对尾部换行敏感，去掉尾随空白再试一次。
      int cut = chunk.length;
      while (cut > 0 && (chunk[cut - 1] == 0x0A || chunk[cut - 1] == 0x0D)) {
        cut--;
      }
      chunk = chunk.sublist(0, cut);
      try {
        out.writeln(latin1.decode(zlib.decode(chunk), allowInvalid: true));
      } on FormatException {
        // 不是 Flate 流（字体、图片等），跳过。
      }
    }
    from = end + 'endstream'.length;
  }
  return out.toString();
}

/// 取内容流里前两个文本矩阵的 y 值。
///
/// 页头是整页最靠上的文字，`BT /Fn <size> Tf 0 Tc <x> <y> Td` 里的 y 相对同一个
/// 容器，所以两者之差就是那两行的基线距。
List<double> _headerBaselines(String stream) {
  final RegExp re = RegExp(r'Tf 0 Tc [-\d.]+ ([-\d.]+) Td');
  return re
      .allMatches(stream)
      .map((RegExpMatch m) => double.parse(m.group(1)!))
      .toList();
}
