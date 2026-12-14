import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers.dart';
import '../../../theme/app_theme.dart';
import '../data/analytics_repository.dart';
import '../domain/north_star.dart';

/// 本地统计页（PRD §7）。
///
/// 只读本机 `analytics_events` 与现有业务表，**没有任何网络请求** ——
/// 这一页存在的意义就是让「不上传」这句话可被验证：用户自己就能看到
/// 全部被记下来的东西。
///
/// 入口在设置页「本地统计」分组。
class AnalyticsStatsPage extends ConsumerStatefulWidget {
  const AnalyticsStatsPage({super.key});

  @override
  ConsumerState<AnalyticsStatsPage> createState() => _AnalyticsStatsPageState();
}

class _AnalyticsStatsPageState extends ConsumerState<AnalyticsStatsPage> {
  int? _northStar;
  Map<AnalyticsEvent, int>? _counts;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final AnalyticsRepository repo = AnalyticsRepository(ref.read(dbProvider));
    final int northStar = await repo.northStarCount();
    final Map<AnalyticsEvent, int> counts = await repo.counts();
    if (!mounted) return;
    setState(() {
      _northStar = northStar;
      _counts = counts;
    });
  }

  @override
  Widget build(BuildContext context) {
    final int? northStar = _northStar;
    final Map<AnalyticsEvent, int>? counts = _counts;
    return Scaffold(
      backgroundColor: T.canvas,
      appBar: AppBar(
        backgroundColor: T.canvas,
        surfaceTintColor: Colors.transparent,
        title: const Text('本地统计'),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          T.pagePadding,
          16,
          T.pagePadding,
          40,
        ),
        children: <Widget>[
          _NorthStarCard(
            count: northStar,
            weekStart: weekStartOf(DateTime.now()),
          ),
          const SizedBox(height: T.s5),
          const _SectionLabel('事件累计'),
          _EventCard(counts: counts),
          const SizedBox(height: T.s4),
          const _BodyNote(
            '这些数字只存在这台手机的本地数据库里：不上传、不接后端、'
            '不接第三方统计 SDK、不依赖云同步。埋点只记「做了哪个动作」，'
            '不记体重数字、药名、病史或任何你填写的内容。'
            '「清空所有数据」会连这份统计一起清掉。',
          ),
        ],
      ),
    );
  }
}

/// 北极星 A 的展示卡：一个数字 + 口径。
class _NorthStarCard extends StatelessWidget {
  const _NorthStarCard({required this.count, required this.weekStart});

  final int? count;
  final DateTime weekStart;

  @override
  Widget build(BuildContext context) {
    final DateTime end = weekEndOf(weekStart);
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.hairline),
        boxShadow: T.elev1,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '北极星 A',
            style: TextStyle(
              fontSize: T.bodyS,
              color: T.ink3Text,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(height: T.s2),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: <Widget>[
              Text(
                count == null ? '—' : '$count',
                key: const ValueKey<String>('north-star-count'),
                style: TextStyle(
                  fontSize: T.metric,
                  fontWeight: FontWeight.w700,
                  color: T.ink,
                  height: 1.1,
                ),
              ),
              const SizedBox(width: T.s2),
              Text(
                '只宠物',
                style: TextStyle(fontSize: T.bodyS, color: T.ink2),
              ),
            ],
          ),
          const SizedBox(height: T.s2),
          Text(
            '本周至少记了 $kNorthStarMinDays 天的宠物档案数',
            style: TextStyle(
              fontSize: T.body,
              color: T.ink,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: T.s2),
          Text(
            '统计周：${_fmtDate(weekStart)} – ${_fmtDate(end.subtract(const Duration(days: 1)))}'
            '（周一到周日）\n'
            '一只宠物一周内有记录的天数 ≥ $kNorthStarMinDays 天即计入；'
            '同一天记多条只算 1 天。',
            style: TextStyle(fontSize: T.caption, color: T.ink3Text, height: 1.7),
          ),
        ],
      ),
    );
  }
}

/// 14 个事件的累计次数。
class _EventCard extends StatelessWidget {
  const _EventCard({required this.counts});

  final Map<AnalyticsEvent, int>? counts;

  @override
  Widget build(BuildContext context) {
    final Map<AnalyticsEvent, int>? data = counts;
    return Container(
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.hairline),
        boxShadow: T.elev1,
      ),
      child: Column(
        children: <Widget>[
          for (int i = 0; i < AnalyticsEvent.values.length; i++) ...<Widget>[
            if (i > 0)
              const Padding(
                padding: EdgeInsets.only(left: 16),
                child: Divider(height: 1, thickness: 1, color: T.hairline),
              ),
            _EventRow(
              event: AnalyticsEvent.values[i],
              count: data?[AnalyticsEvent.values[i]],
            ),
          ],
        ],
      ),
    );
  }
}

class _EventRow extends StatelessWidget {
  const _EventRow({required this.event, required this.count});

  final AnalyticsEvent event;
  final int? count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  event.label,
                  style: TextStyle(
                    fontSize: T.body,
                    color: T.ink,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  event.wireName,
                  style: TextStyle(
                    fontSize: T.caption,
                    color: T.ink3Text,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: T.s3),
          Text(
            count == null ? '—' : '$count',
            key: ValueKey<String>('event-count-${event.wireName}'),
            style: TextStyle(
              fontSize: T.h3,
              fontWeight: FontWeight.w600,
              color: count == null || count == 0 ? T.ink3Text : T.ink,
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
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: T.bodyS,
          color: T.ink3Text,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}

class _BodyNote extends StatelessWidget {
  const _BodyNote(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 0),
      child: Text(
        text,
        style: TextStyle(fontSize: T.caption, color: T.ink3Text, height: 1.7),
      ),
    );
  }
}

String _fmtDate(DateTime d) =>
    '${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}';
