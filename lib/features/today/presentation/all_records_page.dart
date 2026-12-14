import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers.dart';
import '../../../theme/app_theme.dart';
import '../../../theme/pet_icon_assets.dart';
import '../../analytics/data/analytics_repository.dart';
import '../domain/home_cards_config.dart';

/// 全部记录页：App 里真实存在的全部记录类型，按 日常 / 健康 / 护理 分类。
///
/// 主页那 6 张卡在这里也有一套，标「主页」——用户从这里也能进，
/// 但知道它同时出现在首页，不必两个地方各记一次。
///
/// 2026-11-25 改版：这里同时是主页卡片的**管理入口**（右上「调整」）。
/// 业主的要求是「不要多开一个设置页」——顺序和显隐本来就只影响首页那 6 张，
/// 放在「全部记录」里改最不容易走丢。
class AllRecordsPage extends ConsumerStatefulWidget {
  const AllRecordsPage({
    required this.homeKeys,
    required this.onPick,
    this.kinds = kRecordKinds,
    super.key,
  });

  /// 主页卡片对应的 metric key 集合（标「主页」用，也是管理列表的范围）。
  final Set<String> homeKeys;

  /// 点一块砖要做什么，由调用方注入 —— 页面本身不写库，
  /// 这样「主页点卡」与「这里点砖」走同一套记录逻辑，不会漂。
  final void Function(RecordKind kind) onPick;

  final List<RecordKind> kinds;

  @override
  ConsumerState<AllRecordsPage> createState() => _AllRecordsPageState();
}

class _AllRecordsPageState extends ConsumerState<AllRecordsPage> {
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    // all_records_viewed（PRD §7）：只记「打开了这一页」。
    AnalyticsRepository(ref.read(dbProvider)).log(
      AnalyticsEvent.allRecordsViewed,
    );
  }

  @override
  Widget build(BuildContext context) {
    final HomeCardPrefs prefs =
        ref.watch(homeCardPrefsProvider).asData?.value ??
        const HomeCardPrefs();
    final List<String> order = _homeOrder(prefs);

    return Scaffold(
      backgroundColor: T.canvas,
      appBar: AppBar(
        title: const Text('全部记录'),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('home-manage-toggle'),
            onPressed: () => setState(() => _editing = !_editing),
            child: Text(
              _editing ? '完成' : '调整',
              style: const TextStyle(
                fontSize: T.bodyS,
                color: T.brandInk,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          T.pagePadding,
          T.s3,
          T.pagePadding,
          T.s8,
        ),
        children: <Widget>[
          if (_editing) ...<Widget>[
            ..._manager(prefs, order),
            const SizedBox(height: T.s5),
            const Divider(color: T.hairline, height: 1),
            const SizedBox(height: T.s5),
          ],
          for (final RecordGroup g in RecordGroup.values) ...<Widget>[
            _sectionTitle(g.label),
            const SizedBox(height: T.s2),
            Wrap(
              spacing: T.s3,
              runSpacing: T.s3,
              children: <Widget>[
                for (final RecordKind k
                    in widget.kinds.where((RecordKind k) => k.group == g))
                  _brick(context, k),
              ],
            ),
            const SizedBox(height: T.s5),
          ],
          const Text(
            '这里只列 App 真能记的类型。新类型要先进数据层，再出现在这里。',
            style: TextStyle(fontSize: T.caption, color: T.ink3Text, height: 1.6),
          ),
        ],
      ),
    );
  }

  /// 主页卡片的顺序：偏好里排过的按偏好，其余按当天卡片原始顺序补在后面。
  ///
  /// 只认 [widget.homeKeys] 里的 key —— 不能让用户把一张「今天没出现」
  /// 的卡（比如换物种后不再有的指标）排进首页。
  List<String> _homeOrder(HomeCardPrefs prefs) {
    final List<String> out = <String>[
      for (final String k in prefs.order)
        if (widget.homeKeys.contains(k)) k,
    ];
    for (final String k in widget.homeKeys) {
      if (!out.contains(k)) out.add(k);
    }
    return out;
  }

  List<Widget> _manager(HomeCardPrefs prefs, List<String> order) {
    return <Widget>[
      const Text(
        '主页卡片',
        style: TextStyle(
          fontSize: T.bodyS,
          color: T.ink,
          fontWeight: FontWeight.w600,
        ),
      ),
      const SizedBox(height: 2),
      const Text(
        '上下箭头调顺序，开关控制是否显示在主页。改完立刻生效。',
        style: TextStyle(fontSize: T.caption, color: T.ink3Text, height: 1.6),
      ),
      const SizedBox(height: T.s2),
      for (int i = 0; i < order.length; i++)
        _manageRow(prefs, order, order[i], i),
    ];
  }

  Widget _manageRow(
    HomeCardPrefs prefs,
    List<String> order,
    String key,
    int index,
  ) {
    final RecordKind? kind = _kindOf(key);
    final bool shown = !prefs.isHidden(key);
    final bool canUp = index > 0;
    final bool canDown = index < order.length - 1;
    return SizedBox(
      height: 52,
      child: Row(
        children: <Widget>[
          if (kind != null)
            PetIcon(kind.icon, size: 26, semanticLabel: kind.title)
          else
            const SizedBox(width: 26),
          const SizedBox(width: T.s3),
          Expanded(
            child: Text(
              kind?.title ?? key,
              style: TextStyle(
                fontSize: T.bodyS,
                color: shown ? T.ink : T.ink3Text,
              ),
            ),
          ),
          _arrow(
            key: 'manage-up-$key',
            icon: Icons.keyboard_arrow_up,
            enabled: canUp,
            onTap: () => _save(prefs.moveUp(key, order)),
          ),
          _arrow(
            key: 'manage-down-$key',
            icon: Icons.keyboard_arrow_down,
            enabled: canDown,
            onTap: () => _save(prefs.moveDown(key, order)),
          ),
          Switch(
            key: ValueKey<String>('manage-show-$key'),
            value: shown,
            activeThumbColor: T.brand,
            onChanged: (_) => _save(prefs.toggleHidden(key)),
          ),
        ],
      ),
    );
  }

  Widget _arrow({
    required String key,
    required IconData icon,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return IconButton(
      key: ValueKey<String>(key),
      onPressed: enabled ? onTap : null,
      icon: Icon(icon, size: 20),
      color: T.ink2,
      disabledColor: T.hairline,
      tooltip: icon == Icons.keyboard_arrow_up ? '上移' : '下移',
    );
  }

  RecordKind? _kindOf(String metricKey) {
    for (final RecordKind k in widget.kinds) {
      if (k.metricKey == metricKey) return k;
    }
    return null;
  }

  Future<void> _save(HomeCardPrefs next) async {
    await ref.read(homeCardPrefStoreProvider).save(next);
    // 首页用 FutureProvider 读偏好，写完让它重读；不 invalidate 的话
    // 用户得退到别的 tab 再回来才看到效果。
    ref.invalidate(homeCardPrefsProvider);
  }

  Widget _sectionTitle(String label) => Text(
    label,
    style: const TextStyle(
      fontSize: T.caption,
      color: T.ink2,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.4,
    ),
  );

  Widget _brick(BuildContext context, RecordKind kind) {
    // 只有「日常」组才可能出现在主页：主页那 6 张卡来自
    // species_profiles 的 daily metrics。护理项写的是 `care` 指标，
    // 名字与日常指标不通用，本来就不该标成「主页」。
    final bool onHome =
        kind.group == RecordGroup.daily &&
        kind.metricKey != null &&
        widget.homeKeys.contains(kind.metricKey);
    return SizedBox(
      width: 84,
      child: GestureDetector(
        key: ValueKey<String>('record-brick-${kind.key}'),
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onPick(kind),
        child: Column(
          children: <Widget>[
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                color: T.surface,
                borderRadius: BorderRadius.circular(22),
                boxShadow: T.softShadow,
              ),
              alignment: Alignment.center,
              child: PetIcon(kind.icon, size: 36, semanticLabel: kind.title),
            ),
            const SizedBox(height: 6),
            Text(
              kind.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: T.caption, color: T.ink),
            ),
            const SizedBox(height: 2),
            Text(
              onHome ? '主页' : ' ',
              style: const TextStyle(fontSize: T.micro, color: T.ink3Text),
            ),
          ],
        ),
      ),
    );
  }
}
