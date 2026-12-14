import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers.dart';
import '../../../theme/app_theme.dart';
import '../../../theme/pet_icon_assets.dart';
import '../../../widgets/skeleton.dart';
import '../data/report_repository.dart';
import '../../today/domain/today_cards.dart';
import '../domain/report_metrics.dart';
import '../domain/report_period.dart';

/// 健康报表：周报 / 月报。
///
/// 这一页只回答一个问题：这一期和上一期比，哪里变了。
/// 所以每行都是「本期值 + 与上期对比」，不放任何不带对比的数字 ——
/// 单看「本周喝水 420 mL」没人知道算多还是算少。
class ReportPage extends ConsumerStatefulWidget {
  const ReportPage({
    required this.petId,
    this.initialKind = ReportKind.week,
    super.key,
  });

  final String petId;

  /// 从首页进来默认周报；月报入口可直接传 month。
  final ReportKind initialKind;

  @override
  ConsumerState<ReportPage> createState() => _ReportPageState();
}

class _ReportPageState extends ConsumerState<ReportPage> {
  ReportKind _kind = ReportKind.week;
  int _offset = 0;

  /// 上一次成功渲染的数据。切周期时新订阅会先 loading，
  /// 用旧数据顶着就不会闪一下骨架屏（真机上那一闪很刺眼）。
  ReportView? _last;

  @override
  void initState() {
    super.initState();
    _kind = widget.initialKind;
  }

  ReportQuery get _query =>
      ReportQuery(petId: widget.petId, kind: _kind, offset: _offset);

  @override
  Widget build(BuildContext context) {
    final AsyncValue<ReportView> async = ref.watch(reportProvider(_query));

    ref.listen<AsyncValue<ReportView>>(reportProvider(_query), (
      AsyncValue<ReportView>? _,
      AsyncValue<ReportView> next,
    ) {
      if (next.hasValue) _last = next.requireValue;
    });

    final ReportView? view = async.hasValue ? async.requireValue : _last;

    return Scaffold(
      backgroundColor: T.canvas,
      appBar: AppBar(
        title: const Text('健康报表'),
        actions: <Widget>[
          if (_offset != 0)
            IconButton(
              tooltip: '回到本期',
              onPressed: () => setState(() => _offset = 0),
              icon: const PetIcon(PetIconAssets.uiToday, size: 24),
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: view == null
          ? const SkeletonList(heights: <double>[56, 72, 88, 88, 88, 88])
          : ListView(
              padding: const EdgeInsets.fromLTRB(
                T.pagePadding,
                8,
                T.pagePadding,
                32,
              ),
              children: <Widget>[
                _TopBar(
                  view: view,
                  kind: _kind,
                  onKind: (ReportKind k) => setState(() {
                    _kind = k;
                    _offset = 0;
                  }),
                  onPrev: () => setState(() => _offset -= 1),
                  onNext: view.canGoNext
                      ? () => setState(() => _offset += 1)
                      : null,
                ),
                const SizedBox(height: T.s3),
                if (view.isEmpty)
                  const _EmptyBanner()
                else
                  ...<Widget>[
                    for (final ReportRow row in view.rows)
                      if (!(row.key == 'appetite' && !row.hasData))
                        Padding(
                          padding: const EdgeInsets.only(bottom: T.s2),
                          child: _MetricRow(row: row),
                        ),
                  ],
                if (_kind == ReportKind.month) ...<Widget>[
                  const SizedBox(height: T.s4),
                  _TrendSection(view: view),
                ],
                const SizedBox(height: T.s4),
                const _Footnote(),
              ],
            ),
    );
  }
}

/// 顶部：宠物名 + 周/月切换 + 周期导航。
class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.view,
    required this.kind,
    required this.onKind,
    required this.onPrev,
    required this.onNext,
  });

  final ReportView view;
  final ReportKind kind;
  final ValueChanged<ReportKind> onKind;
  final VoidCallback onPrev;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            if (view.petName.isNotEmpty)
              Flexible(
                child: Text(
                  view.petName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: T.bodyS, color: T.ink2),
                ),
              ),
            const Spacer(),
            SegmentedButton<ReportKind>(
              style: ButtonStyle(
                // 原来用 VisualDensity(-2,-2) 收高度，真机语义树上只剩 40dp，
                // 低于 48dp 触摸目标下限（ACCEPT 2026-11-22 实测 78.5×40.0）。
                // 改成显式最小高度 48，视觉高度只多 8dp，命名与配色不动。
                minimumSize: const WidgetStatePropertyAll<Size>(Size(0, 48)),
                tapTargetSize: MaterialTapTargetSize.padded,
              ),
              segments: const <ButtonSegment<ReportKind>>[
                // label 自己带上下内边距：这版 Flutter 的 SegmentedButton 高度取
                // 「内容高」与默认 40 的较大者，minimumSize 撑不起子按钮，
                // 实测 vertical 4 仍是 40；vertical 14 才能让渲染高度到 48。
                ButtonSegment<ReportKind>(
                  value: ReportKind.week,
                  label: Padding(
                    padding: EdgeInsets.symmetric(vertical: 15),
                    child: Text('周报'),
                  ),
                ),
                ButtonSegment<ReportKind>(
                  value: ReportKind.month,
                  label: Padding(
                    padding: EdgeInsets.symmetric(vertical: 15),
                    child: Text('月报'),
                  ),
                ),
              ],
              selected: <ReportKind>{kind},
              onSelectionChanged: (Set<ReportKind> s) => onKind(s.first),
            ),
          ],
        ),
        const SizedBox(height: T.s3),
        Container(
          decoration: BoxDecoration(
            color: T.surface,
            borderRadius: BorderRadius.circular(T.rCard),
            border: Border.all(color: T.hairline),
          ),
          padding: const EdgeInsets.symmetric(horizontal: T.s2, vertical: 6),
          child: Row(
            children: <Widget>[
              IconButton(
                tooltip: '上一${view.period.kindLabel}',
                onPressed: onPrev,
                icon: const Icon(Icons.chevron_left, size: 22),
                color: T.ink2,
              ),
              Expanded(
                child: Column(
                  children: <Widget>[
                    Text(
                      view.period.label,
                      style: const TextStyle(
                        fontSize: T.h3,
                        fontWeight: FontWeight.w700,
                        color: T.ink,
                        fontFeatures: T.tabular,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      view.period.rangeText,
                      style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '下一${view.period.kindLabel}',
                onPressed: onNext,
                icon: const Icon(Icons.chevron_right, size: 22),
                color: T.ink2,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 六类指标的一行。
class _MetricRow extends StatelessWidget {
  const _MetricRow({required this.row});

  final ReportRow row;

  @override
  Widget build(BuildContext context) {
    // 趋势色只表达「变了」，不表达「变坏了」。
    //
    // 域层六行指标统一是 `diff > 0 → CompareTrend.up`（report_metrics.dart
    // 的 weight/water/appetite/stool/medication/events 六处），它只知道
    // 数值往哪边动，**不知道哪边是好**：饮水变多、用药依从率上升都是好事，
    // 健康事件变多才是坏事。原来把 up 画成警示橙 T.warn、down 画成中性蓝
    // T.info，等于给「依从率上升」贴上危险标签，语义正好反了。
    //
    // 方向交给 ↑/↓ 字形承担，颜色只做中性强调 —— 两个方向同色，
    // 任何「上升＝危险」的误读都不成立。要按指标好坏上色必须先给
    // ReportRow 加方向字段（域层改动），不在本轮范围内。
    final Color trendColor = switch (row.trend) {
      CompareTrend.up => T.info,
      CompareTrend.down => T.info,
      CompareTrend.flat => T.ink3Text,
      CompareTrend.none => T.ink3Text,
    };

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.hairline),
      ),
      padding: const EdgeInsets.fromLTRB(T.s4, T.s3, T.s4, T.s3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                row.title,
                style: const TextStyle(fontSize: T.bodyS, color: T.ink2),
              ),
              const Spacer(),
              if (row.trend == CompareTrend.up)
                Text('↑', style: TextStyle(fontSize: T.bodyS, color: trendColor))
              else if (row.trend == CompareTrend.down)
                Text('↓', style: TextStyle(fontSize: T.bodyS, color: trendColor)),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            row.valueText,
            style: TextStyle(
              fontFeatures: T.tabular,
              fontSize: row.hasData ? T.h2 : T.body,
              fontWeight: FontWeight.w700,
              color: row.hasData ? T.ink : T.ink3Text,
            ),
          ),
          if (row.subText.isNotEmpty) ...<Widget>[
            const SizedBox(height: 2),
            Text(
              row.subText,
              style: const TextStyle(fontSize: T.caption, color: T.ink2),
            ),
          ],
          if (row.progress != null) ...<Widget>[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(T.rPill),
              child: LinearProgressIndicator(
                value: row.progress!.clamp(0.0, 1.0),
                minHeight: 6,
                backgroundColor: T.surfaceAlt,
                valueColor: const AlwaysStoppedAnimation<Color>(T.brand),
              ),
            ),
          ],
          const SizedBox(height: 6),
          Text(
            row.compareText,
            style: TextStyle(fontSize: T.caption, color: trendColor),
          ),
        ],
      ),
    );
  }
}

class _EmptyBanner extends StatelessWidget {
  const _EmptyBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: T.surfaceAlt,
        borderRadius: BorderRadius.circular(T.rCard),
      ),
      padding: const EdgeInsets.all(T.s4),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '本期无记录',
            style: TextStyle(
              fontSize: T.body,
              fontWeight: FontWeight.w600,
              color: T.ink2,
            ),
          ),
          SizedBox(height: 4),
          Text(
            '这一段时间没有记任何指标，六项都是空的。'
            '记录攒够一周再回来看，对比才有意义。',
            style: TextStyle(fontSize: T.caption, height: 1.6, color: T.ink3Text),
          ),
        ],
      ),
    );
  }
}

/// 月报额外的一段：本月逐日趋势 + 与上月对比。
class _TrendSection extends StatelessWidget {
  const _TrendSection({required this.view});

  final ReportView view;

  @override
  Widget build(BuildContext context) {
    final PeriodSnapshot c = view.current;
    final PeriodSnapshot p = view.previous;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Text(
          '趋势对比',
          style: TextStyle(
            fontSize: T.h3,
            fontWeight: FontWeight.w600,
            color: T.ink,
          ),
        ),
        const SizedBox(height: T.s2),
        Container(
          decoration: BoxDecoration(
            color: T.surface,
            borderRadius: BorderRadius.circular(T.rCard),
            border: Border.all(color: T.hairline),
          ),
          padding: const EdgeInsets.fromLTRB(T.s4, T.s3, T.s4, T.s4),
          child: Column(
            children: <Widget>[
              _TrendLine(
                title: '饮水（每日合计 mL）',
                current: c.dailyWater,
                previousLabel: '上期日均 ${_avgText(p.water.average, 'mL')}',
                currentLabel: '本期日均 ${_avgText(c.water.average, 'mL')}',
              ),
              const SizedBox(height: T.s4),
              _TrendLine(
                title: '排便（每日次数）',
                current: c.dailyStool,
                previousLabel: '上期${_weekly(p.stool.count, p.period.dayCount)}',
                currentLabel: '本期${_weekly(c.stool.count, c.period.dayCount)}',
              ),
              if (c.weight.sampleCount >= 1) ...<Widget>[
                const SizedBox(height: T.s4),
                _TrendLine(
                  title: '体重（每次称重 g）',
                  current: c.dailyWeight,
                  previousLabel: '上期称了 ${p.weight.sampleCount} 次',
                  currentLabel: '本期称了 ${c.weight.sampleCount} 次',
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  String _avgText(double? value, String unit) =>
      value == null ? '无记录' : '${formatNumber(value)} $unit';

  /// 周频次：月报里「本月 20 次」和「上月 20 次」的天数不同，得先折成每周。
  String _weekly(int count, int days) {
    if (count == 0) return '无记录';
    final double perWeek = count / math.max(days, 1) * 7;
    return '折算每周 ${formatNumber(perWeek)} 次';
  }
}

class _TrendLine extends StatelessWidget {
  const _TrendLine({
    required this.title,
    required this.current,
    required this.previousLabel,
    required this.currentLabel,
  });

  final String title;
  final List<double?> current;
  final String previousLabel;
  final String currentLabel;

  @override
  Widget build(BuildContext context) {
    final int points = current.whereType<double>().length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(title, style: const TextStyle(fontSize: T.caption, color: T.ink2)),
        const SizedBox(height: 6),
        SizedBox(
          height: 56,
          width: double.infinity,
          child: points < 2
              ? const Center(
                  child: Text(
                    '记录不足两天，画不出趋势',
                    style: TextStyle(fontSize: T.caption, color: T.ink3Text),
                  ),
                )
              : CustomPaint(painter: _TrendPainter(values: current)),
        ),
        const SizedBox(height: 6),
        Row(
          children: <Widget>[
            Flexible(
              child: Text(
                previousLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
              ),
            ),
            const SizedBox(width: T.s2),
            Flexible(
              child: Text(
                currentLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: T.caption, color: T.ink2),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 逐日折线。空值（没记录的那天）断开，不连成假趋势。
class _TrendPainter extends CustomPainter {
  _TrendPainter({required this.values});

  final List<double?> values;

  @override
  void paint(Canvas canvas, Size size) {
    final List<double> finite = <double>[
      for (final double? v in values) ?v,
    ];
    if (finite.length < 2) return;

    double lo = finite.first;
    double hi = finite.first;
    for (final double v in finite) {
      if (v < lo) lo = v;
      if (v > hi) hi = v;
    }
    final double span = (hi - lo).abs() < 0.001
        ? (hi.abs() < 1 ? 1 : hi * 0.1)
        : hi - lo;
    // 上下各留 15%，贴边的线看起来像被裁掉。
    final double top = hi + span * 0.15;
    final double bottom = lo - span * 0.15;

    double x(int i) =>
        values.length == 1 ? 0 : size.width * (i / (values.length - 1));
    double y(double v) => size.height * (1 - (v - bottom) / (top - bottom));

    final Paint grid = Paint()
      ..color = T.hairline
      ..strokeWidth = 1;
    for (final double v in <double>[top, (top + bottom) / 2, bottom]) {
      final double yy = y(v);
      canvas.drawLine(Offset(0, yy), Offset(size.width, yy), grid);
    }

    final Path line = Path();
    bool started = false;
    for (int i = 0; i < values.length; i++) {
      final double? v = values[i];
      if (v == null) {
        started = false;
        continue;
      }
      final Offset p = Offset(x(i), y(v));
      if (!started) {
        line.moveTo(p.dx, p.dy);
        started = true;
      } else {
        line.lineTo(p.dx, p.dy);
      }
    }

    canvas.drawPath(
      line,
      Paint()
        ..color = T.brand
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    // 最后一个有值的点加重。
    for (int i = values.length - 1; i >= 0; i--) {
      final double? v = values[i];
      if (v == null) continue;
      canvas.drawCircle(Offset(x(i), y(v)), 3, Paint()..color = T.brand);
      break;
    }
  }

  @override
  bool shouldRepaint(covariant _TrendPainter old) => old.values != values;
}

class _Footnote extends StatelessWidget {
  const _Footnote();

  @override
  Widget build(BuildContext context) {
    return const Text(
      '平均数只按「有记录的天」算：没记的那天不进分母，否则连着几天没记会把'
      '日均拖成一半。用药依从率的分母来自处方推算的应打卡次数，不是打过几次卡。',
      style: TextStyle(fontSize: T.caption, height: 1.6, color: T.ink3Text),
    );
  }
}
