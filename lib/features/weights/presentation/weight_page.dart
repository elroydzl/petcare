import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers.dart';
import '../../../core/weight_format.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/skeleton.dart';
import '../../../widgets/weight_bar.dart';
import '../../../widgets/cream_form_controls.dart';
import '../../../widgets/unsaved_changes_guard.dart';
import '../../analytics/data/analytics_repository.dart';
import '../data/weight_repository.dart';

final weightViewProvider = StreamProvider.family<WeightView, String>(
  (Ref ref, String petId) => ref.watch(weightRepositoryProvider).watch(petId),
);

/// 体重趋势。为什么单独一页：体重是唯一一个"单看某一次没有意义"的指标，
/// 5.1 kg 到底好不好只能看它怎么变。今日页只够放一个数字，趋势必须给足宽度。
class WeightPage extends ConsumerStatefulWidget {
  const WeightPage({required this.petId, super.key});

  final String petId;

  @override
  ConsumerState<WeightPage> createState() => _WeightPageState();
}

class _WeightPageState extends ConsumerState<WeightPage> {
  /// 0=7 天 1=15 天 2=30 天 3=全部。默认 7 天：最近一周的变化最能对上
  /// "刚换了粮 / 刚调了量"这类动作，长区间点一下就有。
  int _range = 0;

  int get _days => switch (_range) {
    0 => 7,
    1 => 15,
    2 => 30,
    _ => 0,
  };

  @override
  void initState() {
    super.initState();
    // weight_chart_viewed（PRD §7）：只记「打开了趋势页」。
    AnalyticsRepository(ref.read(dbProvider)).log(
      AnalyticsEvent.weightChartViewed,
    );
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<WeightView> async = ref.watch(
      weightViewProvider(widget.petId),
    );

    return Scaffold(
      backgroundColor: T.canvas,
      appBar: AppBar(
        title: const Text('体重'),
        actions: <Widget>[
          IconButton(
            tooltip: '记录体重',
            icon: const Icon(Icons.add),
            onPressed: () => _record(context),
          ),
        ],
      ),
      body: async.when(
        loading: () => const SkeletonList(heights: <double>[104, 210, 64, 64]),
        error: (Object error, StackTrace stack) => _ErrorBox(
          message: '体重数据读取失败',
          detail: '$error',
          onRetry: () => ref.invalidate(weightViewProvider(widget.petId)),
        ),
        data: (WeightView v) {
          if (!v.hasAny) return _Empty(onAdd: () => _record(context));
          return ListView(
            padding: const EdgeInsets.fromLTRB(
              T.pagePadding,
              12,
              T.pagePadding,
              32,
            ),
            children: <Widget>[
              WeightBar(
                weightText: v.latest?.valueText ?? '',
                measuredAt: v.latest?.measuredAt,
                freshness: v.freshness,
                onUpdate: () => _record(context),
              ),
              const SizedBox(height: 12),
              _ChartCard(
                view: v,
                days: _days,
                range: _range,
                onRange: _setRange,
              ),
              const SizedBox(height: 12),
              _StatsCard(view: v),
              const SizedBox(height: 20),
              const _SectionLabel('记录明细'),
              const SizedBox(height: 8),
              _ListCard(view: v),
              const SizedBox(height: 16),
              const Text(
                '体重要在同一条件下称才有可比性：晨起、空腹、排便前。'
                '医院称的那次会单独标注，混着看容易被秤的误差带偏。',
                style: TextStyle(fontSize: T.caption, height: 1.6, color: T.ink3Text),
              ),
            ],
          );
        },
      ),
    );
  }

  void _setRange(int i) {
    if (_range == i) return;
    setState(() => _range = i);
  }

  Future<void> _record(BuildContext context) async {
    final WeightView v = await ref.read(
      weightViewProvider(widget.petId).future,
    );
    if (!context.mounted) return;

    final (double, DateTime?)? picked =
        await showModalBottomSheet<(double, DateTime?)>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      // 未填内容点遮罩可直接退出；已填内容由内部 PopScope 弹放弃确认。
      isDismissible: true,
      enableDrag: false,
      backgroundColor: T.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(T.rCard)),
      ),
      builder: (BuildContext ctx) => _WeightRecordSheet(
        petName: v.petName,
        useGram: v.useGram,
        initial: v.latest == null
            ? ''
            : (v.useGram
                  ? formatGramNumber(v.latest!.grams)
                  : formatKilogramNumber(v.latest!.grams)),
      ),
    );
    if (picked == null) return;
    await ref
        .read(weightRepositoryProvider)
        .add(petId: widget.petId, grams: picked.$1, measuredAt: picked.$2);
  }
}

/// 记录体重面板。
///
/// 为什么单独一个 StatefulWidget，而不是 builder 里现搭 + 外面 `dispose()`：
/// `await showModalBottomSheet` 返回后，退场动画还没播完、TextField 还在构建，
/// 这时候 dispose 掉 controller 会抛 "TextEditingController was used after
/// being disposed"。controller 交给 State 持有，跟着面板一起生一起灭。
class _WeightRecordSheet extends StatefulWidget {
  const _WeightRecordSheet({
    required this.petName,
    required this.useGram,
    required this.initial,
  });

  final String petName;
  final bool useGram;

  /// 预填的上次体重。改回原值就算没改 —— 快照语义，不是 onChanged 标记。
  final String initial;

  @override
  State<_WeightRecordSheet> createState() => _WeightRecordSheetState();
}

class _WeightRecordSheetState extends State<_WeightRecordSheet> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initial);
  DateTime _when = DateTime.now();
  bool _isNow = true;

  bool get _dirty => _controller.text != widget.initial || !_isNow;

  Future<void> _requestClose() async {
    if (!_dirty) {
      Navigator.of(context).pop();
      return;
    }
    final bool discard = await confirmDiscard(context);
    if (discard && mounted) Navigator.of(context).pop();
  }

  void _submit() {
    final double? raw = double.tryParse(
      _controller.text.trim().replaceAll(',', '.'),
    );
    if (raw == null || raw <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('填一个大于 0 的数')),
      );
      return;
    }
    Navigator.of(context).pop((
      widget.useGram ? raw : raw * 1000,
      _isNow ? null : _when,
    ));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<Object?>(
      // 系统返回键 / 边缘滑动在路由层先拦下，改成「问一句再走」。
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) return;
        _requestClose();
      },
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          20 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '记录${widget.petName}的体重',
                    style: const TextStyle(
                      fontSize: T.h3,
                      fontWeight: FontWeight.w600,
                      color: T.ink,
                    ),
                  ),
                ),
                // 显式关闭入口：和返回键走同一套脏判定。
                TextButton(
                  onPressed: _requestClose,
                  child: const Text('取消'),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              widget.useGram ? '单位：g（小型宠物按克记才看得出变化）' : '单位：kg，最多两位小数',
              style: const TextStyle(fontSize: T.bodyS, color: T.ink2),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _controller,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                suffixText: widget.useGram ? 'g' : 'kg',
                hintText: widget.useGram ? '82' : '5.10',
              ),
            ),
            const SizedBox(height: 12),
            RecordTimeField(
              value: _when,
              isNow: _isNow,
              onChanged: (DateTime dt, bool asNow) => setState(() {
                _when = dt;
                _isNow = asNow;
              }),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _submit,
                child: const Text('记下'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChartCard extends StatelessWidget {
  const _ChartCard({
    required this.view,
    required this.days,
    required this.range,
    required this.onRange,
  });

  final WeightView view;
  final int days;
  final int range;
  final void Function(int) onRange;

  @override
  Widget build(BuildContext context) {
    final List<WeightPoint> pts = view.recent(days);
    final String unit = view.useGram ? 'g' : 'kg';

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.hairline),
        boxShadow: T.elev1,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: <Widget>[
              Text(
                view.latest?.valueText ?? '',
                style: const TextStyle(
                  fontSize: T.metric,
                  fontWeight: FontWeight.w700,
                  color: T.ink,
                  fontFeatures: T.tabular,
                ),
              ),
              if (view.deltaText.isNotEmpty) ...<Widget>[
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    view.deltaText,
                    style: const TextStyle(
                      fontSize: T.bodyS,
                      color: T.ink2,
                      fontFeatures: T.tabular,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 148,
            child: pts.length < 2
                ? const Center(
                    child: Text(
                      '再记一次就有曲线了',
                      style: TextStyle(fontSize: T.bodyS, color: T.ink3Text),
                    ),
                  )
                : CustomPaint(
                    painter: _TrendPainter(
                      values: <double>[
                        for (final WeightPoint p in pts) p.grams,
                      ],
                      useGram: view.useGram,
                    ),
                    child: const SizedBox.expand(),
                  ),
          ),
          const SizedBox(height: 6),
          if (pts.length >= 2)
            Builder(
              builder: (BuildContext context) {
                final DateTime a = pts.first.measuredAt;
                final DateTime b = pts.last.measuredAt;
                final bool sameDay =
                    a.year == b.year && a.month == b.month && a.day == b.day;
                String hm(DateTime d) =>
                    '${d.hour.toString().padLeft(2, '0')}:'
                    '${d.minute.toString().padLeft(2, '0')}';
                final String leftText = sameDay ? hm(a) : pts.first.dateText;
                final String rightText = sameDay ? hm(b) : pts.last.dateText;
                return Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Text(
                      leftText,
                      style: const TextStyle(
                        fontSize: T.caption,
                        color: T.ink3Text,
                      ),
                    ),
                    Text(
                      '${pts.length} 次 · $unit',
                      style: const TextStyle(
                        fontSize: T.caption,
                        color: T.ink3Text,
                      ),
                    ),
                    Text(
                      rightText,
                      style: const TextStyle(
                        fontSize: T.caption,
                        color: T.ink3Text,
                      ),
                    ),
                  ],
                );
              },
            ),
          const SizedBox(height: 10),
          // 四个档位在 360dp 屏上比三个更容易挤，用 Wrap 而不是 Row：
          // 换行总好过 RenderFlex overflow 的黄黑条。
          Wrap(
            spacing: T.s2,
            runSpacing: T.s2,
            children: <Widget>[
              for (final (int i, String label) in <(int, String)>[
                (0, '7 天'),
                (1, '15 天'),
                (2, '30 天'),
                (3, '全部'),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: range == i,
                  onSelected: (_) => onRange(i),
                  
                  labelStyle: TextStyle(
                    fontSize: T.bodyS,
                    color: range == i ? T.brandInk : T.ink2,
                  ),
                  
                  
                  side: BorderSide(color: range == i ? T.brand : T.hairline),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TrendPainter extends CustomPainter {
  _TrendPainter({required this.values, required this.useGram});

  final List<double> values;
  final bool useGram;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;

    const double padL = 34;
    const double padR = 6;
    const double padT = 10;
    const double padB = 16;

    double lo = values.first;
    double hi = values.first;
    for (final double v in values) {
      if (v < lo) lo = v;
      if (v > hi) hi = v;
    }
    // 上下各留 12% 空白：贴边的折线看起来像被截断，也看不出是不是还在降。
    final double span = (hi - lo).abs() < 0.001
        ? (hi.abs() < 1 ? 1 : hi * 0.1)
        : hi - lo;
    final double top = hi + span * 0.12;
    final double bottom = lo - span * 0.12;

    double x(int i) =>
        padL + (size.width - padL - padR) * (i / (values.length - 1));
    double y(double v) =>
        padT +
        (size.height - padT - padB) * (1 - (v - bottom) / (top - bottom));

    final Offset labelAtBottom = Offset(0, size.height - 2);

    // 三条横向参考线 + 右侧刻度（只用最高/最低两条，中间一条不给数字：
    // 体重图上数字太多反而看不清趋势）。
    final Paint grid = Paint()
      ..color = T.hairline
      ..strokeWidth = 1;
    for (final double v in <double>[top, (top + bottom) / 2, bottom]) {
      final double yy = y(v);
      canvas.drawLine(Offset(padL, yy), Offset(size.width - padR, yy), grid);
    }

    final Path line = Path();
    for (int i = 0; i < values.length; i++) {
      final Offset p = Offset(x(i), y(values[i]));
      if (i == 0) {
        line.moveTo(p.dx, p.dy);
      } else {
        line.lineTo(p.dx, p.dy);
      }
    }

    final Path fill = Path.from(line)
      ..lineTo(x(values.length - 1), size.height - padB)
      ..lineTo(padL, size.height - padB)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            T.brand.withValues(alpha: 0.18),
            T.brand.withValues(alpha: 0.01),
          ],
        ).createShader(Rect.fromLTWH(0, 0, size.width, size.height)),
    );

    canvas.drawPath(
      line,
      Paint()
        ..color = T.brand
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );

    // 末点加重：用户最关心的就是"现在多少"。
    canvas.drawCircle(
      Offset(x(values.length - 1), y(values.last)),
      3.4,
      Paint()..color = T.brand,
    );

    _drawText(canvas, _fmt(top), Offset(0, y(top) - 7), T.ink3);
    _drawText(canvas, _fmt(bottom), Offset(0, y(bottom) - 7), T.ink3);
    assert(labelAtBottom.dy > 0);
  }

  /// 折线图左右刻度上的数字。与全站口径同步（kg 两位），
  /// 否则图上写 5.1、旁边的列表写 5.10，用户会以为图错了。
  String _fmt(double grams) =>
      useGram ? formatGramNumber(grams) : formatKilogramNumber(grams);

  void _drawText(Canvas canvas, String text, Offset at, Color color) {
    final TextPainter tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontSize: T.caption, color: color),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, at);
  }

  @override
  bool shouldRepaint(_TrendPainter old) =>
      old.useGram != useGram ||
      old.values.length != values.length ||
      (old.values.isNotEmpty &&
          values.isNotEmpty &&
          old.values.last != values.last);
}

class _StatsCard extends StatelessWidget {
  const _StatsCard({required this.view});

  final WeightView view;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(child: _stat('最低', view.minText)),
        const SizedBox(width: 10),
        Expanded(child: _stat('最高', view.maxText)),
        const SizedBox(width: 10),
        Expanded(child: _stat('记录', '${view.points.length} 次')),
      ],
    );
  }

  Widget _stat(String label, String value) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: T.h3,
              fontWeight: FontWeight.w600,
              color: T.ink,
              fontFeatures: T.tabular,
            ),
          ),
        ],
      ),
    );
  }
}

class _ListCard extends StatelessWidget {
  const _ListCard({required this.view});

  final WeightView view;

  @override
  Widget build(BuildContext context) {
    final List<WeightPoint> desc = view.points.reversed.toList();
    return Container(
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.hairline),
        boxShadow: T.elev1,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: <Widget>[
          for (int i = 0; i < desc.length; i++)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                border: i == 0
                    ? null
                    : const Border(top: BorderSide(color: T.hairline)),
              ),
              child: Row(
                children: <Widget>[
                  SizedBox(
                    width: 92,
                    child: Text(
                      desc[i].dateText,
                      style: const TextStyle(
                        fontSize: T.bodyS,
                        color: T.ink2,
                        fontFeatures: T.tabular,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      desc[i].sourceText,
                      style: const TextStyle(fontSize: T.bodyS, color: T.ink3Text),
                    ),
                  ),
                  Text(
                    desc[i].valueText,
                    style: const TextStyle(
                      fontSize: T.body,
                      fontWeight: FontWeight.w600,
                      color: T.ink,
                      fontFeatures: T.tabular,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: T.h2,
        fontWeight: FontWeight.w600,
        color: T.ink,
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 72,
              height: 72,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: T.brandSoft,
                borderRadius: BorderRadius.circular(24),
              ),
              child: const Text('⚖️', style: TextStyle(fontSize: 30)),
            ),
            const SizedBox(height: 16),
            const Text(
              '还没有体重记录',
              style: TextStyle(
                fontSize: T.h3,
                fontWeight: FontWeight.w600,
                color: T.ink,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              '称一次记一次，几周后就能看出它是胖了还是瘦了 —— '
              '猫狗很多病最早就是从体重掉的。',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: T.bodyS, height: 1.6, color: T.ink2),
            ),
            const SizedBox(height: 22),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: onAdd,
                child: const Text('记第一次体重'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorBox extends StatelessWidget {
  const _ErrorBox({
    required this.message,
    required this.detail,
    required this.onRetry,
  });

  final String message;
  final String detail;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text('😿', style: TextStyle(fontSize: 30)),
            const SizedBox(height: 12),
            Text(
              message,
              style: const TextStyle(
                fontSize: T.body,
                fontWeight: FontWeight.w600,
                color: T.ink,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              detail,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
            ),
            const SizedBox(height: 18),
            OutlinedButton(onPressed: onRetry, child: const Text('重试')),
          ],
        ),
      ),
    );
  }
}
