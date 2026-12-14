import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers.dart';
import '../../../data/db/app_database.dart';
import '../../analytics/data/analytics_repository.dart';
import '../../pets/data/avatar_store.dart';
import '../../../theme/app_theme.dart';
import '../../pets/domain/senior_status.dart';
import '../../../theme/pet_icon_assets.dart';
import '../../../widgets/cream_form_controls.dart';
import '../../../widgets/skeleton.dart';
import '../../../widgets/pet_avatar.dart';
import '../../../widgets/weight_bar.dart';
import '../../../widgets/unsaved_changes_guard.dart';
import '../../dosing/presentation/medication_page.dart';
import '../../health/presentation/health_care_page.dart';
import '../../reports/presentation/report_page.dart';
import '../../timeline/presentation/calendar_page.dart';
import '../../timeline/presentation/timeline_page.dart' show AddEventSheet;

import '../../pets/data/pet_repository.dart';
import '../../pets/presentation/senior_zone_page.dart';
import '../data/today_repository.dart';
import '../domain/home_cards_config.dart';
import '../domain/today_cards.dart';
import 'all_records_page.dart';
import 'quick_log_sheet.dart';
import 'record_drawer_sheet.dart';

/// 首页「今日」。
///
/// 设计目标是 20 秒内完成一次记录，所以这一页只回答三个问题：
/// 谁、今天怎么样、还差什么没记。趋势与历史都在别的页面。
class TodayPage extends ConsumerWidget {
  const TodayPage({this.onGoToPets, super.key});

  /// 空态里「去建宠物」跳到档案页；由 RootShell 注入。
  final VoidCallback? onGoToPets;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<TodayView> async = ref.watch(todayProvider);
    final bool compactViewport = MediaQuery.sizeOf(context).height <= 620;
    final TodayView? activeView = async.asData?.value;
    final bool showRecordFab =
        activeView != null && activeView.hasPet && activeView.activePet != null;

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: compactViewport ? 40 : null,
        titleSpacing: T.pagePadding,
        title: async.maybeWhen(
          data: (TodayView v) => v.pets.length > 1 && v.activePet != null
              ? _PetSwitcherBar(
                  pets: v.pets,
                  activePetId: v.activePet!.id,
                  onSelect: (String id) =>
                      ref.read(todayRepositoryProvider).setActivePet(id),
                )
              : const Text('今日'),
          orElse: () => const Text('今日'),
        ),
        actions: const <Widget>[SizedBox(width: 8)],
      ),
      floatingActionButton: showRecordFab
          ? Padding(
              padding: T.fabBottomPadding(context),
              child: FloatingActionButton.extended(
                key: const ValueKey<String>('home-record-entry'),
                heroTag: 'fab-today-record',
                onPressed: () => _openRecordDrawer(context, ref, activeView),
                backgroundColor: T.brandSoft,
                foregroundColor: T.onSemantic,
                elevation: 2,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(T.rPill),
                  side: const BorderSide(color: T.honey, width: 1),
                ),
                icon: const PetIcon(PetIconAssets.uiAddPencil, size: 22),
                label: const Text(
                  '记一笔',
                  style: TextStyle(
                    fontSize: T.bodyS,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            )
          : null,
      body: async.when(
        loading: () => const SkeletonList(),
        error: (Object e, StackTrace _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(T.s6),
            child: Text(
              '读取失败：$e',
              style: const TextStyle(fontSize: T.caption, color: T.ink2),
            ),
          ),
        ),
        data: (TodayView v) {
          if (!v.hasPet) {
            return _NoPetHint(onGoToPets: onGoToPets);
          }
          // 卡片顺序与显隐：偏好存 UiPrefs（不建表），用户改完立刻生效。
          final HomeCardPrefs prefs =
              ref.watch(homeCardPrefsProvider).asData?.value ??
              const HomeCardPrefs();
          final List<TodayCard> visible = prefs.apply(
            v.cards,
            (TodayCard c) => c.key,
          );

          return RefreshIndicator(
            onRefresh: () async => ref.invalidate(todayProvider),
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                T.pagePadding,
                compactViewport ? 2 : T.s2,
                T.pagePadding,
                v.activePet != null ? T.tabPageFabBottom : T.tabPageBottom,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  if (v.activePet != null) ...<Widget>[
                    _PetHeroCard(
                      pet: v.activePet!,
                      isSenior: v.isSenior,
                      weightText: v.weightText,
                      measuredAt: v.measuredAt,
                      loggedCount: visible
                          .where((TodayCard c) => !c.isMissingData)
                          .length,
                      totalCount: visible.length,
                      compact: compactViewport,
                      onWeigh: () => _showWeightSheet(context, v),
                      onCalendar: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => CalendarPage(
                            petId: v.activePet!.id,
                            petName: v.activePet!.name,
                          ),
                        ),
                      ),
                      onReport: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => ReportPage(petId: v.activePet!.id),
                        ),
                      ),
                      nameTrailing: v.pets.length > 1
                          ? PopupMenuButton<String>(
                              key: const ValueKey('hero-switch-pet'),
                              tooltip: '切换宠物',
                              onSelected: (String id) => ref
                                  .read(todayRepositoryProvider)
                                  .setActivePet(id),
                              itemBuilder: (BuildContext ctx) =>
                                  <PopupMenuEntry<String>>[
                                    for (final Pet p in v.pets)
                                      PopupMenuItem<String>(
                                        value: p.id,
                                        child: Text(p.name),
                                      ),
                                  ],
                              child: const Icon(
                                Icons.keyboard_arrow_down,
                                size: 18,
                                color: T.ink3Text,
                              ),
                            )
                          : null,
                    ),
                    SizedBox(height: compactViewport ? 4 : T.s3),
                  ],
                  // FUT-001：老年期温和关怀提示条。
                  if (v.isSenior && v.activePet != null) ...<Widget>[
                    _SeniorHint(
                      petName: v.activePet!.name,
                      onOpen: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => SeniorZonePage(
                            db: ref.read(dbProvider),
                            petId: v.activePet!.id,
                            petName: v.activePet!.name,
                          ),
                        ),
                      ),
                    ),
                    SizedBox(height: compactViewport ? 4 : T.s3),
                  ],
                  if (v.activePet != null) ...<Widget>[
                    _MetricsHeaderRow(
                      onManage: () => _openAllRecords(context, ref, v),
                    ),
                    SizedBox(height: compactViewport ? 4 : T.s2),
                  ],
                  _CardGrid(
                    cards: visible,
                    useGram: v.useGram,
                    compact: compactViewport,
                    onTapCard: (TodayCard c) => _onCardTap(context, v, c),
                  ),
                  const SizedBox(height: T.s5),
                  _TodayLogSection(view: v),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// 右下角「记一笔」胶囊唤起的底部可上下拖拽全类型记录抽屉。
  Future<void> _openRecordDrawer(
    BuildContext context,
    WidgetRef ref,
    TodayView view,
  ) async {
    final Pet? pet = view.activePet;
    if (pet == null) return;
    unawaited(
      AnalyticsRepository(
        ref.read(dbProvider),
      ).log(AnalyticsEvent.allRecordsViewed),
    );
    final Set<String> loggedMetrics = <String>{
      for (final TodayCard c in view.cards)
        if (!c.isMissingData) c.key,
      for (final DayLogPoint p in view.logs) p.metric,
    };
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext _) => RecordDrawerSheet(
        petName: pet.name,
        quickItems: _drawerQuickItems(view),
        loggedMetrics: loggedMetrics,
        kinds: recordKindsForSpecies(pet.species),
        onQuickAct: (QuickLogItem item) => _quickAct(context, ref, view, item),
        onPickKind: (RecordKind kind) => _recordKind(context, view, kind),
      ),
    );
  }

  List<QuickLogItem> _drawerQuickItems(TodayView view) {
    final Map<String, TodayCard> byKey = <String, TodayCard>{
      for (final TodayCard c in view.cards) c.key: c,
    };
    final List<QuickLogItem> out = <QuickLogItem>[];
    final List<String> candidates = <String>[
      for (final String k in kDrawerQuickKeys)
        if (byKey.containsKey(k)) k,
      for (final TodayCard c in view.cards)
        if (c.key != 'weight' &&
            c.key != 'medication' &&
            !kDrawerQuickKeys.contains(c.key))
          c.key,
      ...kDrawerQuickKeys,
    ];
    final Set<String> seen = <String>{};
    for (final String key in candidates) {
      if (!seen.add(key)) continue;
      final String? icon = petIconForMetric(key);
      if (icon == null) continue;
      out.add(
        QuickLogItem(
          key: key,
          title: metricTitles[key] ?? key,
          status: kDrawerQuickHints[key] ?? '',
          action: kQuickLogActionLabels[key] ?? '记一次',
          icon: icon,
          done: !(byKey[key]?.isMissingData ?? true),
        ),
      );
      if (out.length >= 4) break;
    }
    return out;
  }

  /// 快速记的实际写法。
  ///
  /// 用量取「常见默认值」（一杯 200 mL、一餐 40 g、陪伴 15 分钟），因为这一栏
  /// 的设计目标是「先记下来」，精确值走卡片里的表单改。体重必须输入数值，
  /// 所以它打开称重弹层而不是直接落一条。
  Future<void> _quickAct(
    BuildContext context,
    WidgetRef ref,
    TodayView view,
    QuickLogItem item,
  ) async {
    final Pet? pet = view.activePet;
    if (pet == null) return;
    // quick_record_used：记「点了哪一项」，dimension 是代码里的 metric key，
    // 不是用户输入的内容。放在分支之前 —— 三条分支（称重 / 用药 / 直接记）
    // 都是「用了快速记」，只是后续落点不同。
    //
    // 不 await：埋点是旁路，等它落库再往下走会给这一下点击凭空加一次
    // 异步间隙（analyzer 也会因此报 use_build_context_synchronously）。
    unawaited(
      AnalyticsRepository(
        ref.read(dbProvider),
      ).log(AnalyticsEvent.quickRecordUsed, dimension: item.key),
    );
    if (item.key == 'weight') {
      await _showWeightSheet(context, view);
      return;
    }
    if (item.key == 'medication') {
      // 用药要选处方与次数，一键记会记错处方 —— 进用药页点「已给」，
      // 那一步同样是一下点击，但不至于记错。
      await openMedicationPage(context, pet.id);
      return;
    }
    final TodayRepository repo = ref.read(todayRepositoryProvider);
    try {
      switch (item.key) {
        case 'water':
          await repo.addLog(petId: pet.id, metric: 'water', valueNum: 200);
        case 'stool':
          await repo.addLog(
            petId: pet.id,
            metric: 'stool',
            valueNum: 1,
            valueEnum: 'normal',
          );
        case 'food':
          await repo.addLog(petId: pet.id, metric: 'food', valueNum: 40);
        case 'companion':
          await repo.addLog(petId: pet.id, metric: 'companion', valueNum: 15);
        default:
          await repo.addLog(petId: pet.id, metric: item.key, valueNum: 1);
      }
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text('已记下：${item.title}'),
            duration: const Duration(seconds: 2),
          ),
        );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text('没记上：$e')));
    }
  }

  /// 全部记录页：类型清单来自 `kRecordKinds`（与代码能力一一对应）。
  Future<void> _openAllRecords(
    BuildContext context,
    WidgetRef ref,
    TodayView view,
  ) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AllRecordsPage(
          homeKeys: <String>{for (final TodayCard c in view.cards) c.key},
          kinds: recordKindsForSpecies(view.activePet?.species ?? 'cat'),
          onPick: (RecordKind kind) => _recordKind(context, view, kind),
        ),
      ),
    );
  }

  Future<void> _recordKind(
    BuildContext context,
    TodayView view,
    RecordKind kind,
  ) async {
    final Pet? pet = view.activePet;
    if (pet == null) return;

    final String? metric = kind.metricKey;
    if (metric != null) {
      await _openDailyKind(context, view, metric);
      return;
    }

    // 护理：护理有自己的工具名（梳毛/洗澡/换猫砂…），走护理表单。
    // 以前这里借 companion / teeth / water 这些日常指标，结果点「梳毛」看见
    // 的是「快速记 · 补水」，点「刷牙」因为 teeth 不在快速记的可选项里，
    // 直接落到兜底的「补水」（REPORT 2026-12-04 S2#1）。
    final String? tool = kind.careTool;
    if (tool != null) {
      await _showCareLog(context, view, initialTool: tool);
      return;
    }

    final String? eventType = kind.eventType;
    if (eventType == null) {
      // 疫苗/驱虫没有 health_event type：它们的表单在「疫苗与驱虫」页的两个 Tab
      // 里，进页面就能看到「记一条接种 / 记一次驱虫」。
      final int tab = kind.key == 'event:deworming' ? 1 : 0;
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => HealthCarePage(
            petId: pet.id,
            petName: pet.name,
            initialTab: tab,
          ),
        ),
      );
      return;
    }

    // 就诊/检查/手术/疾病/过敏：直接落到登记表单，并且预选对应的类型 ——
    // 以前先跳日历页，用户还得自己找加号、再选类型（REPORT S3#6）。
    await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      isDismissible: true,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (_) => AddEventSheet(petId: pet.id, initialType: eventType),
    );
  }

  /// 日常类：体重/用药有专门页面，其余进快速记。
  Future<void> _openDailyKind(
    BuildContext context,
    TodayView view,
    String metric,
  ) async {
    if (metric == 'weight') {
      await _showWeightSheet(context, view);
      return;
    }
    if (metric == 'medication') {
      await openMedicationPage(context, view.activePet!.id);
      return;
    }
    await _showQuickLog(context, view, initialMetric: metric);
  }

  /// 护理表单：选工具、一键记完。护理记录不带数值，落
  /// `daily_logs(metric='care', value_enum=<tool>, value_num=1)`。
  Future<void> _showCareLog(
    BuildContext context,
    TodayView view, {
    required String initialTool,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      isDismissible: true,
      enableDrag: false,
      backgroundColor: T.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(T.rCard)),
      ),
      builder: (BuildContext ctx) =>
          _CareLogSheet(view: view, initialTool: initialTool),
    );
  }

  Future<void> _showQuickLog(
    BuildContext context,
    TodayView view, {
    String? initialMetric,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      isDismissible: true,
      enableDrag: false,
      backgroundColor: T.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(T.rCard)),
      ),
      builder: (BuildContext ctx) =>
          _QuickLogSheet(view: view, initialMetric: initialMetric),
    );
  }

  Future<void> _showWeightSheet(BuildContext context, TodayView view) async {
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      isDismissible: true,
      enableDrag: false,
      backgroundColor: T.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(T.rCard)),
      ),
      builder: (BuildContext ctx) => _WeightSheet(view: view),
    );
  }

  /// 点卡片＝立刻能记这一项。之前卡片只有展示作用，用户想补一条
  /// 补水还得点右下角 FAB 再从七个里面挑，等于两步换一步。
  Future<void> _onCardTap(
    BuildContext context,
    TodayView view,
    TodayCard card,
  ) async {
    switch (card.key) {
      case 'weight':
        await _showWeightSheet(context, view);
      case 'medication':
        final Pet? pet = view.activePet;
        if (pet == null) return;
        await openMedicationPage(context, pet.id);
      case 'food':
      case 'water':
      case 'stool':
      case 'urine':
      case 'companion':
      case 'walk':
      case 'sleep':
      case 'humidity':
      case 'breath':
      case 'uvb':
      case 'hay':
      case 'feather':
        await _showQuickLog(context, view, initialMetric: card.key);
      default:
        await _showQuickLog(context, view);
    }
  }
}

class _CardGrid extends StatelessWidget {
  const _CardGrid({
    required this.cards,
    required this.useGram,
    required this.onTapCard,
    this.compact = false,
  });

  final List<TodayCard> cards;
  final bool useGram;
  final void Function(TodayCard card) onTapCard;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (cards.isEmpty) {
      return const SizedBox.shrink();
    }
    // 2026-11-25 主页改版：从「固定高度网格」改成「两列 + IntrinsicHeight」。
    //
    // 固定 `mainAxisExtent` 是之前两次溢出的根因（156 → 160 一路往上打补丁）：
    // 卡片内容随字号与文案折行变化，任何常量迟早被某档组合顶破。改成
    // 由内容决定行高、行内两卡等高之后，**不存在"裁切"这个失败模式**，
    // 代价只是每屏能放的卡略少。
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        // 两列等宽：内容宽 =（可用宽 − 列间距）/ 2。图标大小按这个宽度决定。
        final double cellWidth = (constraints.maxWidth - T.s3) / 2;
        final List<Widget> rows = <Widget>[];
        for (int i = 0; i < cards.length; i += 2) {
          final TodayCard a = cards[i];
          final TodayCard? b = i + 1 < cards.length ? cards[i + 1] : null;
          rows.add(
            Padding(
              padding: EdgeInsets.only(
                top: i == 0 ? 0 : (compact ? 6 : T.s3),
              ),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Expanded(
                      child: _MetricCard(
                        key: ValueKey<String>('today-card-${a.key}'),
                        card: a,
                        width: cellWidth,
                        onTap: () => onTapCard(a),
                      ),
                    ),
                    const SizedBox(width: T.s3),
                    Expanded(
                      child: b == null
                          ? const SizedBox.shrink()
                          : _MetricCard(
                              key: ValueKey<String>('today-card-${b.key}'),
                              card: b,
                              width: cellWidth,
                              onTap: () => onTapCard(b),
                            ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }
        return Column(children: rows);
      },
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    super.key,
    required this.card,
    required this.width,
    required this.onTap,
  });

  final TodayCard card;

  /// 卡片内容宽，由 `_CardGrid` 算好传进来。
  ///
  /// 这里**不能**用 LayoutBuilder 自己量：外层为了「行内两卡等高」要
  /// `IntrinsicHeight`，而 LayoutBuilder 不支持返回 intrinsic 尺寸
  /// （`LayoutBuilder does not support returning intrinsic dimensions`），
  /// 一量就在 performLayout 里抛断言、整页白屏。宽度由父级算好是等价做法。
  final double width;

  final VoidCallback onTap;

  /// 卡片标题行的图标直径。
  ///
  /// 定稿原图的描边只有约 1.7 单位宽（13px/363 画布），缩到 24dp＠3x 只剩
  /// 2.6 物理像素，抗锯齿后描边淡掉约一半，肉眼就是「糊」；56dp 下描边回到
  /// 7.4 物理像素，药瓶标签线、针梳细齿、疫苗刻度全部立得住。
  /// 资源档位按 56dp 基准生成（1x=56 / 2x=112 / 3x=168 / 4x=224），
  /// 所以 56dp 在 3x 屏用的是原生 168px，没有放大。
  static const double _iconSize = 40;

  /// 窄卡片（320dp 屏两列时内容宽只有 106dp）下的图标直径。
  ///
  /// 56dp 图标 + 8dp 间距 + 4dp 间距 + 14dp 加号一共吃掉 82dp，标题只剩
  /// 22dp —— 一个汉字都放不下，只能靠 ellipsis 吃掉，用户看到的是认不出
  /// 的卡片（QA B1）。降到 40dp 后标题拿到 58dp，2.0x 下「体重」两字
  /// 52dp 也排得进一行。
  static const double _narrowIconSize = 30;

  /// 卡片内容宽低于这个值就认为「窄」，缩小图标。
  ///
  /// 320dp 屏 → 106dp、360dp 屏 → 126dp（都窄）；430dp 屏 → 161dp（不窄）。
  static const double _narrowWidth = 150;

  @override
  Widget build(BuildContext context) {
    // 素材库没有该指标对应图标时返回 null —— 宁可不画，也不拿近似图标顶替。
    final String? metricIcon = petIconForMetric(card.key);
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.all(T.s3 + 2),
        decoration: BoxDecoration(
          color: T.surface,
          borderRadius: BorderRadius.circular(T.rCardLg),
          boxShadow: T.softShadow,
        ),
        child: Builder(
          builder: (BuildContext context) {
            final double iconSize =
                width < _narrowWidth ? _narrowIconSize : _iconSize;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // 标题行：图标 + 标题。图标是卡片的第一视觉锚点。
                //
                // 加号已经移到卡片底部 —— 它是「可补记录」的动作提示，不是
                // 标题的一部分；留在标题行等于从标题嘴里抢 18dp。整张卡片
                // 本来就是可点的（`HitTestBehavior.opaque`），加号只是提示。
                Row(
                  children: <Widget>[
                    if (metricIcon != null) ...<Widget>[
                      PetIcon(
                        metricIcon,
                        size: iconSize,
                        semanticLabel: card.title,
                      ),
                      const SizedBox(width: T.s2),
                    ],
                    Expanded(
                      child: Text(
                        card.title,
                        // 标题必须完整可读：宁可两行，也**不许** ellipsis 吃字。
                        // 上一轮用 maxLines:1 + ellipsis 把纵向溢出换成了静默
                        // 横向截断，QA 判 FAIL —— 溢出没了但卡片认不出。
                        maxLines: 2,
                        style: const TextStyle(
                          fontSize: T.caption,
                          color: T.ink2,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: T.s1),
                if (card.isMissingData)
                  const Text(
                    '未记录',
                    style: TextStyle(fontSize: T.h3, color: T.ink3Text),
                  )
                else
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          card.value,
                          // 2.0x 字号下 132dp 宽放不下「5.10 kg」：宁可折行，
                          // 也不许 ellipsis 吃掉数字 —— 数值被截断比折行难看得多。
                          // 卡片行高由内容决定，折行不会溢出。
                          //
                          // 2026-11-29 体重口径统一到 kg 两位小数（PDF-04）后，
                          // 「5.1 kg」变成「5.10 kg」，2.0x 下多出一个字符宽度，
                          // 两行装不下（T11 实测需要的行数从 2 变 3）。变化量
                          // 「−0.25 kg」更长，同理。所以这里给到三行。
                          maxLines: 3,
                          style: const TextStyle(
                            fontFeatures: T.tabular,
                            fontSize: T.h3,
                            fontWeight: FontWeight.w700,
                            color: T.ink,
                            letterSpacing: -0.5,
                          ),
                        ),
                      ),
                      if (card.unit.isNotEmpty) ...<Widget>[
                        const SizedBox(width: 2),
                        Text(
                          card.unit,
                          style: const TextStyle(
                            fontSize: T.caption,
                            color: T.ink2,
                          ),
                        ),
                      ],
                    ],
                  ),
                const SizedBox(height: T.s1),
                // 底部行：提示（折线 / 胶囊 / 说明）+ 「可补记录」加号。
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    Expanded(child: _hint()),
                    const SizedBox(width: T.s1),
                    Container(
                      width: 24,
                      height: 24,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(
                        color: T.oatSubtle,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.add,
                        size: 15,
                        color: T.brandInk,
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// 卡片底部的「提示」位：折线 / 胶囊 / 一句说明，三选一。
  Widget _hint() {
    if (card.spark.length >= 2) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SparkLine(points: card.spark, height: 26),
          if (card.caption != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                card.caption!,
                // 说明行允许两行，但不许半词截断（QA B2：「今天还没记」
                // 在 320dp/2.0x 被截成「今天还…」）。
                maxLines: 2,
                style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
              ),
            ),
        ],
      );
    }
    if (card.chip != null) {
      // 胶囊自己定宽，不能让 Expanded 把它拉满整行。
      return Align(alignment: Alignment.centerLeft, child: _chip(card));
    }
    return Text(
      card.caption ?? '',
      maxLines: 2,
      style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
    );
  }

  Widget _chip(TodayCard card) {
    final (Color bg, Color fg) = switch (card.chipTone) {
      ChipTone.good => (const Color(0xFFEDF3EE), const Color(0xFF4E7A5F)),
      ChipTone.warn => (const Color(0xFFFBF0DF), const Color(0xFFA9712F)),
      ChipTone.danger => (const Color(0xFFFBE9E6), const Color(0xFFC05348)),
      ChipTone.neutral => (T.surfaceAlt, T.ink2),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(T.rPill),
      ),
      child: Text(
        card.chip!,
        // 胶囊文案同样不许截断：2.0x 下「都记完了」正好等于可用宽度，
        // 留一行余量比留省略号安全。
        maxLines: 2,
        style: TextStyle(fontSize: T.caption, color: fg),
      ),
    );
  }
}

class _TodayLogSection extends ConsumerWidget {
  const _TodayLogSection({required this.view});

  final TodayView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<DayLogPoint> logs = view.logs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            const Text(
              '今日记录',
              style: TextStyle(
                fontSize: T.h3,
                fontWeight: FontWeight.w600,
                color: T.ink,
              ),
            ),
            const SizedBox(width: T.s2),
            // 右侧提示原来靠 `Spacer()` 顶到最右，但它是定宽文本：
            // 320dp/2.0x 下「12 条 · 长按可删」比剩余空间宽 80px，
            // 直接顶破整行。改成 Expanded + 右对齐 —— 放不下就换行，
            // 不用 ellipsis，因为「长按可删」是这条记录的发现性入口，
            // 截掉一半等于没有。
            Expanded(
              child: Text(
                '${logs.length} 条 · 长按可删',
                textAlign: TextAlign.end,
                style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
              ),
            ),
          ],
        ),
        const SizedBox(height: T.s2),
        if (logs.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(T.s5),
            decoration: BoxDecoration(
              color: T.surface,
              borderRadius: BorderRadius.circular(T.rCardLg),
              boxShadow: T.softShadow,
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '今天还没有记录',
                  style: TextStyle(
                    fontSize: T.bodyS,
                    fontWeight: FontWeight.w600,
                    color: T.ink2,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  '点上方近况卡或右下角「记一笔」，10 秒即可记完一条',
                  style: TextStyle(fontSize: T.caption, color: T.ink3Text),
                ),
              ],
            ),
          )
        else
          Container(
            decoration: BoxDecoration(
              color: T.surface,
              borderRadius: BorderRadius.circular(T.rCardLg),
              boxShadow: T.softShadow,
            ),
            child: Column(
              children: <Widget>[
                for (int i = 0; i < logs.length; i++)
                  _logRow(context, ref, logs[i], isLast: i == logs.length - 1),
              ],
            ),
          ),
      ],
    );
  }

  Widget _logRow(
    BuildContext context,
    WidgetRef ref,
    DayLogPoint p, {
    required bool isLast,
  }) {
    final String time =
        '${p.occurredAt.hour.toString().padLeft(2, '0')}:${p.occurredAt.minute.toString().padLeft(2, '0')}';
    final String? icon = petIconForLog(p.metric, p.valueEnum);
    return InkWell(
      onLongPress: p.id.isEmpty
          ? null
          : () => _confirmDeleteLog(context, ref, p),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: T.s4, vertical: T.s3),
        decoration: BoxDecoration(
          border: isLast
              ? null
              : const Border(bottom: BorderSide(color: T.hairline)),
        ),
        child: Row(
          children: <Widget>[
            if (icon != null) ...<Widget>[
              PetIcon(icon, size: 28),
              const SizedBox(width: T.s3),
            ],
            Expanded(
              child: Text(
                _describe(p),
                style: const TextStyle(
                  fontSize: T.bodyS,
                  fontWeight: FontWeight.w600,
                  color: T.ink,
                ),
              ),
            ),
            const SizedBox(width: T.s2),
            Text(
              time,
              style: const TextStyle(
                fontFeatures: T.tabular,
                fontSize: T.caption,
                color: T.ink3Text,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDeleteLog(
    BuildContext context,
    WidgetRef ref,
    DayLogPoint p,
  ) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('删掉这条记录？'),
        content: Text('${_describe(p)} —— 记错了就删掉，不留着算错。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('留着'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(todayRepositoryProvider).deleteLog(p.id);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('已删除')));
  }

  String _describe(DayLogPoint p) {
    // 指标名走 today_cards 里的同一份映射，不在页面里另抄一份 ——
    // 抄两份的代价是「陪伴」界面显示 companion，这是真机上抓到的。
    final String label = metricLabelOf(p.metric);

    if (p.valueEnum != null) {
      return '$label · ${enumLabelOf(p.metric, p.valueEnum!)}';
    }
    if (p.valueNum != null) {
      final String unit = metricUnitOf(p.metric);
      return '$label ${formatNumber(p.valueNum)}$unit';
    }
    return label;
  }
}

/// 老年期提示条。
///
/// 只提示「该做什么方向」，不给频次数字 —— PRD §11 FUT-001 要点③要求
/// 「建议体检频次与项目提示」，但正文没有给出具体频次，编一个数字就是自创口径。
class _SeniorHint extends StatelessWidget {
  const _SeniorHint({required this.petName, required this.onOpen});

  final String petName;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onOpen,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: T.s4, vertical: T.s3),
        decoration: BoxDecoration(
          color: T.oatSoft,
          borderRadius: BorderRadius.circular(T.rCard),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            const PetIcon(PetIconAssets.heartRate, size: 24),
            const SizedBox(width: T.s2 + 2),
            Expanded(
              child: Text(
                seniorCareHint(petName),
                style:
                    const TextStyle(fontSize: T.bodyS, color: T.ink2, height: 1.5),
              ),
            ),
            const SizedBox(width: T.s2),
            // 老年专区：体检/称重/关节与认知问卷、居家照护 10 条都在里面。
            // 放在提示条右侧而不是另开入口 —— 老年宠物只需要一个能点的位置。
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Text(
                  '查看',
                  key: Key('senior-hint-open'),
                  style: TextStyle(
                    fontSize: T.caption,
                    color: T.brandInk,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Icon(Icons.chevron_right, size: 16, color: T.brandInk),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _NoPetHint extends StatelessWidget {
  const _NoPetHint({this.onGoToPets});

  final VoidCallback? onGoToPets;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 112,
              height: 112,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: T.oatSoft,
                borderRadius: BorderRadius.circular(32),
              ),
              child: Image.asset(
                PetIconAssets.charCat,
                width: 88,
                height: 88,
                fit: BoxFit.contain,
              ),
            ),
            const SizedBox(height: 18),
            const Text(
              '还没有宠物档案',
              style: TextStyle(
                fontSize: T.h3,
                fontWeight: FontWeight.w700,
                color: T.ink,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              '先建一只，这里就会显示它今天的用药、补水、排便和体重。',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: T.bodyS, color: T.ink2, height: 1.6),
            ),
            if (onGoToPets != null) ...<Widget>[
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: T.brand,
                    foregroundColor: T.onSemantic,
                  ),
                  onPressed: onGoToPets,
                  child: const Text('去「档案」建宠物'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 快速记：先选项目，再填数值。默认值就是"刚才"，不让用户改时间。
class _QuickLogSheet extends ConsumerStatefulWidget {
  const _QuickLogSheet({required this.view, this.initialMetric});

  final String? initialMetric;

  final TodayView view;

  @override
  ConsumerState<_QuickLogSheet> createState() => _QuickLogSheetState();
}

class _QuickLogSheetState extends ConsumerState<_QuickLogSheet> {
  late String _metric = _resolveInitial();

  String _resolveInitial() {
    final String? m = widget.initialMetric;
    if (m != null && _allowedKeys.contains(m)) return m;
    return 'water';
  }

  final TextEditingController _num = TextEditingController();

  /// 陪伴的项目类型。默认「玩耍」，用户可在弹层里改。
  String _playKind = 'play';

  /// 弹层能记哪些指标、以及它们的顺序。名字与单位一律问 today_cards，
  /// 别在这里再写一份 —— 之前就是抄了多份，新加的「陪伴」只改了一处，
  /// 真机上露出的是 companion。
  static const List<String> _optionKeys = <String>[
    'water',
    'food',
    'stool',
    'urine',
    'companion',
    'walk',
    'sleep',
    'appetite',
    'vomit',
    'breath',
    'uvb',
    'humidity',
    'hay',
    'feather',
    'shedding',
    'teeth',
  ];

  static (String, String) _optOf(String metric) =>
      (metricLabelOf(metric), metricUnitOf(metric).trim());


  /// 只给这只宠物档案里配置过的指标出选项（若从全类型抽屉显式指定了某项，也一并纳入）：
  /// 猫的弹层里默认不该出现「UVB 灯」「干草」，那是鹦鹉和兔子的日常。
  List<MapEntry<String, (String, String)>> get _allowedEntries {
    final Set<String> allowed = <String>{
      ...widget.view.cards.map((TodayCard c) => c.key),
      if (widget.initialMetric != null) widget.initialMetric!,
    };
    final List<MapEntry<String, (String, String)>> all =
        <MapEntry<String, (String, String)>>[
      for (final String k in _optionKeys) MapEntry<String, (String, String)>(k, _optOf(k)),
    ];
    final List<MapEntry<String, (String, String)>> list =
        <MapEntry<String, (String, String)>>[
      for (final MapEntry<String, (String, String)> e in all)
        if (allowed.contains(e.key)) e,
    ];
    // 档案里一个可记指标都没配时，至少别让弹层空着。
    return list.isEmpty ? all : list;
  }

  Set<String> get _allowedKeys =>
      _allowedEntries.map((MapEntry<String, (String, String)> e) => e.key).toSet();

  /// 进面板那一刻的快照。用户改回原样就不该再拦（打字再删掉算没改）。
  late final String _snapMetric;
  late final String _snapPlayKind;
  late final String _snapNum;
  DateTime _when = DateTime.now();
  bool _isNow = true;

  bool get _dirty =>
      _metric != _snapMetric ||
      _playKind != _snapPlayKind ||
      _num.text != _snapNum ||
      !_isNow;

  @override
  void initState() {
    super.initState();
    _snapMetric = _metric;
    _snapPlayKind = _playKind;
    _snapNum = _num.text;
  }

  Future<void> _requestClose() async {
    if (!_dirty) {
      Navigator.of(context).pop();
      return;
    }
    final bool discard = await confirmDiscard(context);
    if (discard && mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _num.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final (String label, String unit) = _optOf(_metric);
    final bool isEnum = _metric == 'stool';
    final bool isCount = _metric == 'stool' || _metric == 'urine';

    return PopScope<Object?>(
      // 系统返回键 / 边缘滑动在路由层先拦下，改成「问一句再走」。
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) return;
        _requestClose();
      },
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(T.pagePadding),
          child: Column(
            // stretch：弹层确认按钮要撑满（BUG-005）。
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      widget.initialMetric != null
                          ? '记$label · ${widget.view.activePet!.name}'
                          : '快速记 · ${widget.view.activePet!.name}',
                      style: const TextStyle(
                        fontSize: T.h2,
                        fontWeight: FontWeight.w700,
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
            const SizedBox(height: T.s4),
            // 点特定指标卡或抽屉单格进入时，只显示当前这一项，不再列出其他指标切换芯片。
            if (widget.initialMetric == null) ...<Widget>[
              Wrap(
                spacing: T.s2,
                runSpacing: T.s2,
                children: <Widget>[
                  for (final MapEntry<String, (String, String)> e
                      in _allowedEntries)
                    CreamPillOption(
                      label: e.value.$1,
                      selected: _metric == e.key,
                      onTap: () => setState(() {
                        _metric = e.key;
                        _num.clear();
                      }),
                    ),
                ],
              ),
              const SizedBox(height: T.s4),
            ],
            if (_metric == 'companion') ...<Widget>[
              const Text(
                '互动方式',
                style: TextStyle(fontSize: T.caption, color: T.ink3Text),
              ),
              const SizedBox(height: T.s2),
              Wrap(
                spacing: T.s2,
                runSpacing: T.s2,
                children: <Widget>[
                  for (final MapEntry<String, String> e in _playKinds.entries)
                    CreamPillOption(
                      label: e.value,
                      selected: _playKind == e.key,
                      onTap: () => setState(() => _playKind = e.key),
                    ),
                ],
              ),
              const SizedBox(height: T.s4),
            ],
            if (!isEnum && _presets.containsKey(_metric)) ...<Widget>[
              Text(
                _metric == 'companion' ? '时长（点一下即记录）' : '常用量（点一下即记录）',
                style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
              ),
              const SizedBox(height: T.s2),
              Wrap(
                spacing: T.s2,
                runSpacing: T.s2,
                children: <Widget>[
                  for (final double v in _presets[_metric]!)
                    CreamPillOption(
                      label: '${_fmtNum(v)} $unit',
                      selected: false,
                      onTap: () async {
                        await ref
                            .read(todayRepositoryProvider)
                            .addLog(
                              petId: widget.view.activePet!.id,
                              metric: _metric,
                              valueNum: v,
                              valueEnum: _metric == 'companion'
                                  ? _playKind
                                  : null,
                              occurredAt: _isNow ? null : _when,
                            );
                        if (!context.mounted) return;
                        Navigator.of(context).pop();
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('记下了：$label ${_fmtNum(v)} $unit'),
                          ),
                        );
                      },
                    ),
                ],
              ),
              const SizedBox(height: T.s3),
            ],
            if (isEnum) ...<Widget>[
              Wrap(
                spacing: T.s2,
                runSpacing: T.s2,
                children: <Widget>[
                  for (final (String value, String text) in <(String, String)>[
                    ('normal', '正常'),
                    ('soft', '偏软'),
                    ('dry', '干燥'),
                    ('diarrhea', '拉稀'),
                  ])
                    CreamPillOption(
                      label: text,
                      selected: false,
                      onTap: () async {
                        await ref
                            .read(todayRepositoryProvider)
                            .addLog(
                              petId: widget.view.activePet!.id,
                              metric: _metric,
                              valueEnum: value,
                              valueNum: _metric == 'stool' ? 1 : null,
                              occurredAt: _isNow ? null : _when,
                            );
                        if (context.mounted) Navigator.of(context).pop();
                      },
                    ),
                ],
              ),
              const SizedBox(height: T.s3),
              RecordTimeField(
                value: _when,
                isNow: _isNow,
                onChanged: (DateTime dt, bool asNow) => setState(() {
                  _when = dt;
                  _isNow = asNow;
                }),
              ),
              const SizedBox(height: T.s2),
            ] else ...<Widget>[
              // 不要 autofocus：预设档位点一下就直接存了，那才是主路径。
              TextField(
                controller: _num,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: '$label（$unit）',
                ),
              ),
              const SizedBox(height: T.s3),
              RecordTimeField(
                value: _when,
                isNow: _isNow,
                onChanged: (DateTime dt, bool asNow) => setState(() {
                  _when = dt;
                  _isNow = asNow;
                }),
              ),
              const SizedBox(height: T.s4),
              FilledButton(
                key: const ValueKey('today-quick-log-save'),
                onPressed: () async {
                  final String raw = _num.text.trim();
                  if (raw.isEmpty) return;
                  final double? value = double.tryParse(raw);
                  if (value == null) return;
                  await ref
                      .read(todayRepositoryProvider)
                      .addLog(
                        petId: widget.view.activePet!.id,
                        metric: _metric,
                        valueNum: isCount ? (value <= 0 ? 1 : value) : value,
                        valueEnum: _metric == 'companion' ? _playKind : null,
                        occurredAt: _isNow ? null : _when,
                      );
                  if (context.mounted) Navigator.of(context).pop();
                },
                child: const Text('保存'),
              ),
              const SizedBox(height: T.s2),
            ],
          ],
        ),
        ),
      ),
    );
  }
}

/// 护理记录：选一个工具，一键记完。
///
/// 护理不是「某个指标的数值」，是「做了什么」，所以它不带输入框、不带档位，
/// 只让用户确认工具名 —— 从「全部记录」点「梳毛」进来时已经预选好了，
/// 直接点保存就是一次记录。
class _CareLogSheet extends ConsumerStatefulWidget {
  const _CareLogSheet({required this.view, required this.initialTool});

  final TodayView view;
  final String initialTool;

  @override
  ConsumerState<_CareLogSheet> createState() => _CareLogSheetState();
}

class _CareLogSheetState extends ConsumerState<_CareLogSheet> {
  late final String _tool = widget.initialTool;
  DateTime _when = DateTime.now();
  bool _isNow = true;

  bool get _dirty => !_isNow;

  Future<void> _requestClose() async {
    if (!_dirty) {
      Navigator.of(context).pop();
      return;
    }
    final bool discard = await confirmDiscard(context);
    if (discard && mounted) Navigator.of(context).pop();
  }

  Future<void> _save() async {
    await ref
        .read(todayRepositoryProvider)
        .addLog(
          petId: widget.view.activePet!.id,
          metric: 'care',
          // 一次护理记「1 次」：今日累计与时间轴都靠这个数，
          // 与排便/排尿的计数语义一致。
          valueNum: 1,
          valueEnum: _tool,
          occurredAt: _isNow ? null : _when,
        );
    if (!mounted) return;
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('记下了：${careToolLabels[_tool] ?? _tool}')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final double bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final String toolLabel = careToolLabels[_tool] ?? _tool;
    return PopScope<Object?>(
      // 系统返回键 / 边缘滑动在路由层先拦下，改成「问一句再走」。
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) return;
        _requestClose();
      },
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(T.pagePadding),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  PetIcon(
                    petIconForLog('care', _tool) ?? PetIconAssets.groomingBrush,
                    size: 32,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '记$toolLabel · ${widget.view.activePet!.name}',
                      style: const TextStyle(
                        fontSize: T.h2,
                        fontWeight: FontWeight.w700,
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
              const SizedBox(height: T.s4),
              RecordTimeField(
                value: _when,
                isNow: _isNow,
                onChanged: (DateTime dt, bool asNow) => setState(() {
                  _when = dt;
                  _isNow = asNow;
                }),
              ),
              const SizedBox(height: T.s4),
              FilledButton(
                key: const ValueKey('today-care-log-save'),
                onPressed: _save,
                child: Text('记一次$toolLabel'),
              ),
              const SizedBox(height: T.s2),
            ],
          ),
        ),
      ),
    );
  }
}

class _WeightSheet extends ConsumerStatefulWidget {
  const _WeightSheet({required this.view});

  final TodayView view;

  @override
  ConsumerState<_WeightSheet> createState() => _WeightSheetState();
}

class _WeightSheetState extends ConsumerState<_WeightSheet> {
  final TextEditingController _v = TextEditingController();
  DateTime _when = DateTime.now();
  bool _isNow = true;

  /// 进面板那一刻的快照。改回原样就不该再拦（打字再删掉算没改）。
  late final String _snapV;

  bool get _dirty => _v.text != _snapV || !_isNow;

  @override
  void initState() {
    super.initState();
    _snapV = _v.text;
  }

  Future<void> _requestClose() async {
    if (!_dirty) {
      Navigator.of(context).pop();
      return;
    }
    final bool discard = await confirmDiscard(context);
    if (discard && mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _v.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool useGram = widget.view.useGram;
    final double bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return PopScope<Object?>(
      // 系统返回键 / 边缘滑动在路由层先拦下，改成「问一句再走」。
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) return;
        _requestClose();
      },
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(T.pagePadding),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Expanded(
                    child: Text(
                      '记录体重',
                      style: TextStyle(
                        fontSize: T.h2,
                        fontWeight: FontWeight.w700,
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
              const SizedBox(height: T.s1),
              Text(
                useGram ? '异宠按克记录，误差更小' : '按 kg 记录，最多两位小数',
                style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
              ),
              const SizedBox(height: T.s4),
              TextField(
                controller: _v,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                autofocus: true,
                decoration: InputDecoration(
                  labelText: useGram ? '体重（g）' : '体重（kg）',
                ),
              ),
              const SizedBox(height: T.s3),
              RecordTimeField(
                value: _when,
                isNow: _isNow,
                onChanged: (DateTime dt, bool asNow) => setState(() {
                  _when = dt;
                  _isNow = asNow;
                }),
              ),
              const SizedBox(height: T.s4),
              FilledButton(
                key: const ValueKey('today-weight-save'),
                onPressed: () async {
                  final double? raw = double.tryParse(_v.text.trim());
                  if (raw == null || raw <= 0) return;
                  // 统一存克：异宠输 g，猫狗输 kg —— 换算只在一个地方做。
                  final double grams = useGram ? raw : raw * 1000;
                  await ref
                      .read(todayRepositoryProvider)
                      .addWeight(
                        petId: widget.view.activePet!.id,
                        grams: grams,
                        measuredAt: _isNow ? null : _when,
                      );
                  if (context.mounted) Navigator.of(context).pop();
                },
                child: const Text('保存'),
              ),
              const SizedBox(height: T.s2),
            ],
          ),
        ),
      ),
    );
  }
}

/// 常用档位：一键记完，不用调键盘。
///
/// 记录型产品最大的流失点不是功能少，是"每次都要敲数字"。
/// 这些档位来自真实用量（一次喝多少、一顿吃多少），点一下就算记完。
const Map<String, List<double>> _presets = <String, List<double>>{
  'water': <double>[10, 20, 50, 100],
  'food': <double>[10, 20, 30, 50],
  'hay': <double>[10, 20, 30],
  'companion': <double>[5, 10, 15, 30, 60],
  'walk': <double>[15, 30, 45, 60],
  'sleep': <double>[1, 2, 4, 8],
  'uvb': <double>[2, 4, 6],
  'humidity': <double>[40, 50, 60, 70],
};

String _fmtNum(double v) {
  if (v == v.roundToDouble()) return v.toStringAsFixed(0);
  return v.toStringAsFixed(1);
}
/// 陪伴项目。只放这几项，不追求穷举 —— 记不下来比记得不全更糟。
const Map<String, String> _playKinds = <String, String>{
  'play': '玩耍',
  'walk': '遛弯',
  'groom': '梳毛',
  'train': '训练',
  'talk': '陪说话',
};

/// 顶部多宠水彩头像切换胶囊栏（多于 1 只宠物时展示）。
class _PetSwitcherBar extends StatelessWidget {
  const _PetSwitcherBar({
    required this.pets,
    required this.activePetId,
    required this.onSelect,
  });

  final List<Pet> pets;
  final String activePetId;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
          decoration: BoxDecoration(
            color: T.surface,
            borderRadius: BorderRadius.circular(T.rPill),
            boxShadow: T.softShadow,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (final Pet p in pets)
                _PetSwitchPill(
                  pet: p,
                  selected: p.id == activePetId,
                  onTap: () => onSelect(p.id),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PetSwitchPill extends StatelessWidget {
  const _PetSwitchPill({
    required this.pet,
    required this.selected,
    required this.onTap,
  });

  final Pet pet;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.fromLTRB(5, 3, 11, 3),
        decoration: BoxDecoration(
          color: selected ? T.brandSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(T.rPill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            PetAvatar(
              species: pet.species,
              breed: pet.breed,
              avatarPath: pet.avatarPath,
              size: 26,
              radius: 13,
            ),
            const SizedBox(width: 6),
            Text(
              pet.name,
              maxLines: 1,
              style: TextStyle(
                fontSize: T.caption + 1,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? T.ink : T.ink2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 顶部宠物大相框 + 档案信息主视觉大卡（UI 2.0 融合版）。
///
/// 上方：全宽圆润宠物相框（有实拍照全幅展示实拍照；无实拍照展示原版全身萌宠角色插画 + 温暖状态气泡）；
/// 下方：一体衔接宠物名、日历/趋势入口、品种年龄、今日完成度与内嵌体重胶囊条。
class _PetHeroCard extends StatelessWidget {
  const _PetHeroCard({
    required this.pet,
    required this.isSenior,
    required this.weightText,
    required this.measuredAt,
    required this.loggedCount,
    required this.totalCount,
    required this.onWeigh,
    required this.onCalendar,
    required this.onReport,
    this.compact = false,
    this.nameTrailing,
  });

  final Pet pet;
  final bool isSenior;
  final String weightText;
  final DateTime? measuredAt;
  final int loggedCount;
  final int totalCount;
  final VoidCallback onWeigh;
  final VoidCallback onCalendar;
  final VoidCallback onReport;
  final bool compact;
  final Widget? nameTrailing;

  static String _sexText(String? sex) => switch (sex) {
    'male' => '弟弟',
    'female' => '妹妹',
    _ => '',
  };

  @override
  Widget build(BuildContext context) {
    final DateTime now = DateTime.now();
    final String age = pet.birthDate == null
        ? ''
        : ageLabelOf(
            DateTime.fromMillisecondsSinceEpoch(pet.birthDate!),
            now,
          );
    final String sex = _sexText(pet.sex);
    final String breed = (pet.breed ?? '').trim();
    final String metaLine = <String>[
      if (breed.isNotEmpty) breed,
      if (age.isNotEmpty) age,
      if (sex.isNotEmpty) sex,
    ].join(' · ');

    final int daysAgo = measuredAt == null
        ? -1
        : now
              .difference(
                DateTime(
                  measuredAt!.year,
                  measuredAt!.month,
                  measuredAt!.day,
                ),
              )
              .inDays;
    final String weightLine =
        '${weightText.isEmpty ? '还没称过' : weightText}'
        '${daysAgo < 0 ? '' : (daysAgo == 0 ? ' · 今天' : ' · $daysAgo 天前')}';
    final double progress = totalCount == 0
        ? 0
        : (loggedCount / totalCount).clamp(0.0, 1.0);

    final String moodText = isSenior
        ? '☀️ 慢时光温柔守护'
        : (loggedCount >= totalCount && totalCount > 0
              ? '✨ 今日打卡圆满完成'
              : '✨ 今天也要元气满满');

    return Container(
      padding: EdgeInsets.all(compact ? 8 : T.s3),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCardLg + 2),
        boxShadow: T.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          // 上方：大幅圆角宠物照片 / 全身治愈角色插画画框（矮分屏视口自适应收紧）
          SizedBox(
            key: const ValueKey<String>('hero-photo'),
            width: double.infinity,
            height: compact ? 32 : 188,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(T.rCard),
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  _HeroPhotoVisual(pet: pet, compact: compact),
                  Positioned(
                    top: compact ? 6 : 10,
                    left: 10,
                    right: 10,
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: compact ? 3 : 5,
                        ),
                        decoration: BoxDecoration(
                          color: T.glassFill,
                          borderRadius: BorderRadius.circular(T.rPill),
                          border: Border.all(color: T.glassBorder),
                        ),
                        child: Text(
                          moodText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: T.caption,
                            fontWeight: FontWeight.w700,
                            color: T.ink,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SizedBox(height: compact ? 4 : T.s2 + 2),
          // 标题行：宠物名（FittedBox 保证 1.3x/2.0x 不断行且不压右侧图标）+ 日历 & 趋势报表
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        pet.name,
                        maxLines: 1,
                        softWrap: false,
                        style: const TextStyle(
                          fontSize: T.h2,
                          fontWeight: FontWeight.w800,
                          color: T.ink,
                        ),
                      ),
                    ),
                  ),
                ),
                ?nameTrailing,
                _heroIcon(
                  PetIconAssets.uiCalendar,
                  '日历',
                  onCalendar,
                  const ValueKey('hero-calendar'),
                ),
                _heroIcon(
                  PetIconAssets.stats,
                  '报表',
                  onReport,
                  const ValueKey('hero-report'),
                ),
              ],
            ),
          ),
          if (metaLine.isNotEmpty)
            Padding(
              padding: EdgeInsets.fromLTRB(4, 0, 4, compact ? 3 : 6),
              child: Text(
                metaLine,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: T.caption, color: T.ink2),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: <Widget>[
                Flexible(
                  child: Text(
                    '今日已记 $loggedCount/$totalCount',
                    maxLines: 2,
                    style: const TextStyle(
                      fontSize: T.caption,
                      fontWeight: FontWeight.w600,
                      color: T.ink2,
                    ),
                  ),
                ),
                const SizedBox(width: T.s2),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 6,
                      backgroundColor: T.oatSubtle,
                      valueColor: const AlwaysStoppedAnimation<Color>(T.honey),
                    ),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(height: compact ? 6 : T.s3),
          // 内嵌柔和燕麦体重胶囊条
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onWeigh,
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: compact ? 5 : 9,
              ),
              decoration: BoxDecoration(
                color: T.oatSubtle,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: <Widget>[
                  const PetIcon(PetIconAssets.weight, size: 22),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      weightLine,
                      maxLines: 2,
                      style: const TextStyle(
                        fontSize: T.bodyS,
                        fontWeight: FontWeight.w700,
                        color: T.ink,
                        fontFeatures: T.tabular,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: T.brandSoft,
                      borderRadius: BorderRadius.circular(T.rPill),
                    ),
                    child: const Text(
                      '称重',
                      style: TextStyle(
                        fontSize: T.caption,
                        fontWeight: FontWeight.w700,
                        color: T.brandInk,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _heroIcon(
    String asset,
    String tooltip,
    VoidCallback onTap,
    Key key,
  ) {
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: T.minTapTarget,
        height: T.minTapTarget,
        child: Center(
          child: PetIcon(asset, size: 24, semanticLabel: tooltip),
        ),
      ),
    );
  }
}

/// 宠物相框内容：有实拍照全幅填充，无实拍照在奶油光晕底上展示原版全身萌宠插画。
class _HeroPhotoVisual extends StatelessWidget {
  const _HeroPhotoVisual({required this.pet, this.compact = false});

  final Pet pet;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final String? avatarName = pet.avatarPath;
    if (avatarName == null || avatarName.isEmpty) {
      return _characterFallback();
    }
    return FutureBuilder<File>(
      future: AvatarStore().avatarFile(avatarName),
      builder: (BuildContext context, AsyncSnapshot<File> snap) {
        final File? f = snap.data;
        if (f == null) return _characterFallback();
        return Image.file(
          f,
          fit: BoxFit.cover,
          errorBuilder: (BuildContext _, Object _, StackTrace? _) =>
              _characterFallback(),
        );
      },
    );
  }

  Widget _characterFallback() {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0, -0.1),
          radius: 0.9,
          colors: <Color>[T.surfaceAlt, T.oatSoft],
        ),
      ),
      child: Center(
        child: Padding(
          padding: compact
              ? const EdgeInsets.symmetric(vertical: 4)
              : const EdgeInsets.only(top: 14, bottom: 8),
          child: Image.asset(
            petHeroCharacterForSpecies(pet.species, breed: pet.breed),
            height: compact ? 24 : 156,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
            isAntiAlias: true,
          ),
        ),
      ),
    );
  }
}

/// 「今日近况」区块标题行：左「今日近况」、右「全部记录 / 卡片管理」轻入口。
class _MetricsHeaderRow extends StatelessWidget {
  const _MetricsHeaderRow({required this.onManage});

  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        const Expanded(
          child: Text(
            '今日近况',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: T.h3,
              fontWeight: FontWeight.w700,
              color: T.ink,
            ),
          ),
        ),
        GestureDetector(
          key: const ValueKey('home-all-entry'),
          behavior: HitTestBehavior.opaque,
          onTap: onManage,
          child: Container(
            height: T.minTapTarget,
            constraints: const BoxConstraints(minWidth: T.minTapTarget),
            alignment: Alignment.centerRight,
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '卡片管理',
                  style: TextStyle(
                    fontSize: T.caption + 1,
                    fontWeight: FontWeight.w600,
                    color: T.ink2,
                  ),
                ),
                Icon(Icons.chevron_right, size: 16, color: T.ink2),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
