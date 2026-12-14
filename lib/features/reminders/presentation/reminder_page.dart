import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers.dart';
import '../../../theme/app_theme.dart';
import '../../../theme/pet_icon_assets.dart';
import '../../../widgets/skeleton.dart';
import '../../../widgets/cream_form_controls.dart';
import '../../../widgets/unsaved_changes_guard.dart';
import '../data/reminder_repository.dart';
import '../domain/day_times.dart';
import '../domain/repeat_rule.dart';

/// 计划页：今天 / 接下来 7 天两段。逾期不单独开一片红，混在今天里加个「逾期 N 天」。
class ReminderPage extends ConsumerWidget {
  const ReminderPage({this.onGoToPets, super.key});

  /// 空态里「去建宠物」要能跳到档案页；由 RootShell 注入。
  final VoidCallback? onGoToPets;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<ReminderView> async = ref.watch(reminderProvider);

    // 空数据时不给 FAB：空态里已有「新建一个计划」主按钮，两个添加入口会让人犹豫。
    // 与档案页 pet_list_page.dart 的 showFab 写法保持一致。
    final bool showFab = async.maybeWhen(
      data: (ReminderView v) => v.petCount > 0 && v.hasAnyPlan,
      orElse: () => false,
    );

    return Scaffold(
      backgroundColor: T.canvas,
      appBar: AppBar(
        title: const Text('计划'),
        actions: <Widget>[
          IconButton(
            tooltip: '历史记录',
            icon: const PetIcon(PetIconAssets.uiCalendar, size: 24),
            onPressed: () => _openHistory(context, ref),
          ),
          const SizedBox(width: 4),
        ],
      ),
      floatingActionButton: showFab
          ? Padding(
              padding: T.fabBottomPadding(context),
              child: FloatingActionButton.extended(
                heroTag: 'fab-reminder',
                onPressed: () => _openCreate(context, ref),
                backgroundColor: T.brandSoft,
                foregroundColor: T.onSemantic,
                elevation: 1,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(T.rPill),
                ),
                icon: const PetIcon(PetIconAssets.uiAddPencil, size: 22),
                label: const Text(
                  '新建',
                  style: TextStyle(
                    fontSize: T.bodyS,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            )
          : null,
      body: async.when(
        loading: () => const SkeletonList(heights: <double>[44, 88, 88, 88]),
        error: (Object e, StackTrace s) => Center(child: Text('读取失败：$e')),
        data: (ReminderView v) => _Body(
          view: v,
          onGoToPets: onGoToPets,
          onCreate: () => _openCreate(context, ref),
        ),
      ),
    );
  }

  /// 历史：这段时间做过哪些、推迟过哪些。计划页右上角日历进来。
  Future<void> _openHistory(BuildContext context, WidgetRef ref) async {
    final List<ReminderHistoryRow> rows = await ref
        .read(reminderRepositoryProvider)
        .historyAll();
    if (!context.mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      backgroundColor: T.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (BuildContext ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                '计划历史',
                style: TextStyle(
                  fontSize: T.h3,
                  fontWeight: FontWeight.w600,
                  color: T.ink,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                rows.isEmpty ? '还没有历史记录' : '最近 ${rows.length} 条（完成 / 推迟 / 跳过）',
                style: const TextStyle(fontSize: T.bodyS, color: T.ink3Text),
              ),
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 420),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: rows.length,
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, color: T.hairline),
                  itemBuilder: (BuildContext c, int i) {
                    final ReminderHistoryRow r = rows[i];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      child: Row(
                        children: <Widget>[
                          SizedBox(
                            width: 84,
                            child: Text(
                              r.dateText,
                              style: const TextStyle(
                                fontSize: T.caption,
                                color: T.ink3Text,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              r.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: T.bodyS,
                                color: T.ink,
                              ),
                            ),
                          ),
                          Text(
                            r.actionLabel,
                            style: const TextStyle(
                              fontSize: T.caption,
                              color: T.ink2,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openCreate(BuildContext context, WidgetRef ref) async {
    final ReminderView v = await ref.read(reminderProvider.future);
    if (!context.mounted) return;
    if (v.petCount == 0) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('先在「档案」里建一只宠物')));
      return;
    }

    // 多宠物时必须先选对象：之前取 items.first.petId，等于把计划静默
    // 挂到"最近有记录的那只"身上，用户根本不知道挂错了。
    String? petId;
    if (v.pets.length == 1) {
      petId = v.pets.first.$1;
    } else {
      petId = await showModalBottomSheet<String>(
        context: context,
        useSafeArea: true,
        // B3（卡 e0ac4dda）：这是「新建计划」的第一步。误触遮罩 / 下滑 / 返回键
        // 会让整个表单根本没打开，用户以为点了没反应，只能再点一次。
        // 三条静默关闭路径一起堵，标题行右侧留了「不用了」这个显式出口，
        // 不会把用户关在面板里。
        isDismissible: true,
        enableDrag: false,
        // 宠物多的家庭（5 只以上）选项会超过默认半屏高度，不放开高度限制
        // 后面的宠物直接被裁掉，「不用了」也跟着被顶出屏幕。
        isScrollControlled: true,
        backgroundColor: T.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(T.rCard)),
        ),
        builder: (BuildContext ctx) => PopScope<Object?>(
          // 卡面验收第 6 条：误触返回键不得关闭。出口只有「不用了」。
          canPop: false,
          onPopInvokedWithResult: (bool didPop, Object? result) {},
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.85,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      const Expanded(
                        child: Text(
                          '给谁排计划',
                          style: TextStyle(
                            fontSize: T.h3,
                            fontWeight: FontWeight.w600,
                            color: T.ink,
                          ),
                        ),
                      ),
                      // 「取消」和「不用了」是同一个出口，两个按钮会让用户
                      // 站在这儿想「区别在哪」，所以只留一个。
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: const Text('不用了'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          for (final (String id, String name) p in v.pets)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: OutlinedButton(
                                onPressed: () => Navigator.of(ctx).pop(p.$1),
                                child: Text(p.$2),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    if (petId == null || !context.mounted) return;

    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _PlanFormSheet(petId: petId!),
        fullscreenDialog: true,
      ),
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.view, this.onGoToPets, required this.onCreate});

  final ReminderView view;
  final VoidCallback? onGoToPets;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (view.petCount == 0) {
      return _Empty(
        title: '还没有宠物',
        note: '先在「档案」里建一只宠物，提醒才有对象。',
        actionLabel: '去「档案」建宠物',
        onAction: onGoToPets,
      );
    }
    if (!view.hasAnyPlan) {
      return _Empty(
        title: '还没有计划',
        note: '疫苗、驱虫、复诊都能排进计划。到日子这里会提醒你。',
        actionLabel: '新建一个计划',
        onAction: onCreate,
      );
    }

    final List<ReminderItem> today = view.today;
    final List<ReminderItem> later = view.upcoming;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        T.pagePadding,
        T.s2,
        T.pagePadding,
        T.tabPageBottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _WeekStripCard(
            now: view.now,
            items: <ReminderItem>[...today, ...later],
          ),
          const SizedBox(height: 14),
          if (view.overdueCount > 0) _OverdueNote(count: view.overdueCount),
          if (view.tiredItems.isNotEmpty) _TiredNote(items: view.tiredItems),
          _SectionHead(
            title: '今天',
            count: today.length,
            subtitle: _todaySubtitle(view.now),
          ),
          if (today.isEmpty)
            const _InlineEmpty(text: '今天没有要做的')
          else
            for (final ReminderItem item in today)
              _PlanCard(item: item, now: view.now, isToday: true),
          const SizedBox(height: 18),
          _SectionHead(title: '之后', count: later.length, subtitle: null),
          if (later.isEmpty)
            const _InlineEmpty(text: '7 天内没有安排')
          else
            for (final ReminderItem item in later)
              _PlanCard(item: item, now: view.now, isToday: false),
          const SizedBox(height: 20),
          Center(
            child: Text(
              '提醒时间以系统闹钟为准。部分安卓机型的省电策略会延后提醒，'
              '建议在系统设置里允许本应用后台运行。',
              style: TextStyle(fontSize: T.caption, color: T.ink3Text, height: 1.6),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }

  static String _todaySubtitle(DateTime now) {
    const List<String> week = <String>['一', '二', '三', '四', '五', '六', '日'];
    return '${now.month} 月 ${now.day} 日 · 周${week[now.weekday - 1]}';
  }
}

/// 计划页顶部水彩图标周日历卡片（对齐 UI 2.0 视觉样板）。
class _WeekStripCard extends StatelessWidget {
  const _WeekStripCard({required this.now, required this.items});

  final DateTime now;
  final List<ReminderItem> items;

  @override
  Widget build(BuildContext context) {
    final DateTime todayDate = DateTime(now.year, now.month, now.day);
    final DateTime monday = todayDate.subtract(
      Duration(days: todayDate.weekday - 1),
    );
    const List<String> labels = <String>['一', '二', '三', '四', '五', '六', '日'];

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCardLg),
        boxShadow: T.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '${now.year} 年 ${now.month} 月',
                  style: const TextStyle(
                    fontSize: T.h3,
                    fontWeight: FontWeight.w700,
                    color: T.ink,
                  ),
                ),
              ),
              const Text(
                '本周日程',
                style: TextStyle(fontSize: T.caption, color: T.ink2),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              for (int i = 0; i < 7; i++)
                Expanded(
                  child: _buildDayCell(
                    day: monday.add(Duration(days: i)),
                    label: labels[i],
                    todayDate: todayDate,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDayCell({
    required DateTime day,
    required String label,
    required DateTime todayDate,
  }) {
    final bool isToday =
        day.year == todayDate.year &&
        day.month == todayDate.month &&
        day.day == todayDate.day;
    final List<String> dayIcons = <String>[];
    for (final ReminderItem item in items) {
      final DateTime d = DateTime(
        item.dueAt.year,
        item.dueAt.month,
        item.dueAt.day,
      );
      if (d == day || (isToday && d.isBefore(todayDate))) {
        final String asset = _PlanCardState._kindAsset(item.kind);
        if (!dayIcons.contains(asset) && dayIcons.length < 2) {
          dayIcons.add(asset);
        }
      }
    }

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 2),
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: isToday ? T.oatSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isToday ? T.honey : Colors.transparent,
          width: 1.4,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            label,
            style: const TextStyle(fontSize: T.caption, color: T.ink2),
          ),
          const SizedBox(height: 4),
          Text(
            '${day.day}',
            style: TextStyle(
              fontSize: T.body,
              fontWeight: isToday ? FontWeight.w800 : FontWeight.w600,
              color: T.ink,
              fontFeatures: T.tabular,
            ),
          ),
          const SizedBox(height: 4),
          SizedBox(
            height: 14,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                for (int i = 0; i < dayIcons.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(width: 2),
                  PetIcon(dayIcons[i], size: 13),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHead extends StatelessWidget {
  const _SectionHead({required this.title, required this.count, this.subtitle});

  final String title;
  final int count;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 6, 2, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: <Widget>[
          Text(
            title,
            style: TextStyle(
              fontSize: T.h2,
              fontWeight: FontWeight.w700,
              color: T.ink,
            ),
          ),
          if (subtitle != null) ...<Widget>[
            const SizedBox(width: 8),
            Text(
              subtitle!,
              style: TextStyle(fontSize: T.bodyS, color: T.ink3Text),
            ),
          ],
          const Spacer(),
          if (count > 0)
            Text(
              '$count 项',
              style: TextStyle(fontSize: T.bodyS, color: T.ink2),
            ),
        ],
      ),
    );
  }
}

class _PlanCard extends ConsumerStatefulWidget {
  const _PlanCard({
    required this.item,
    required this.now,
    required this.isToday,
  });

  final ReminderItem item;
  final DateTime now;
  final bool isToday;

  @override
  ConsumerState<_PlanCard> createState() => _PlanCardState();
}

class _PlanCardState extends ConsumerState<_PlanCard> {
  bool _busy = false;

  ReminderItem get item => widget.item;

  @override
  Widget build(BuildContext context) {
    final bool overdue = item.isOverdueFor(widget.now);
    final String timeText = widget.isToday
        ? _hhmm(item.dueAt)
        : '${item.dueAt.month}-${item.dueAt.day.toString().padLeft(2, '0')}';

    return GestureDetector(
      // 卡片本体点一下 = 打开同一个动作菜单（原来的入口只有「今天」卡上的
      // 「完成」和之后卡上的「改」，今天卡的菜单根本进不去，删除也就没处放）。
      // 按钮自己会吃掉命中测试，所以点「完成」不会顺带弹菜单。
      behavior: HitTestBehavior.opaque,
      onTap: _busy ? null : () => _menu(context),
      child: Container(
        margin: const EdgeInsets.only(bottom: 11),
        padding: const EdgeInsets.fromLTRB(15, 13, 13, 13),
        decoration: BoxDecoration(
          color: T.surface,
          borderRadius: BorderRadius.circular(T.rCardLg),
          border: overdue
              ? Border.all(color: const Color(0xFFEBCF9E), width: 1.2)
              : null,
          boxShadow: T.softShadow,
        ),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 44,
              child: Text(
                timeText,
                style: TextStyle(fontSize: T.bodyS, color: T.ink2, height: 1.3),
              ),
            ),
            // 位图图标自带配色，原先「accent 14% 底 + accent 描边」是为了给
            // 单色 Material 图标上色；换成位图后底衬会让图标糊成一团，去掉。
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: PetIcon(_kindAsset(item.kind), size: 28),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: T.body,
                      fontWeight: FontWeight.w500,
                      color: T.ink,
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    <String>[
                      item.petName,
                      overdue ? item.labelFor(widget.now) : item.repeatLabel,
                      // FUT-004：一天多个时刻时把这几个时刻报出来，
                      // 否则列表只显示第一个时刻，用户看不出今天还要响几次。
                      if (item.timesOfDay.length > 1)
                        item.timesOfDay.map(formatMinuteOfDay).join(' / '),
                    ].join(' · '),
                    style: TextStyle(
                      fontSize: T.caption,
                      color: overdue ? T.warn : T.ink3,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            _actionButton(context),
          ],
        ),
      ),
    );
  }

  Widget _actionButton(BuildContext context) {
    if (_busy) {
      // 里面那个 SizedBox 的 height 原本写的是 1.45 —— 那是 TextStyle 的行高
      // 倍数写法，被误填进了 SizedBox 的尺寸参数。1.45dp 高的盒子会把 spinner
      // 压成一条横线，用户看到的是「点了没反应」，于是反复点。
      // spinner 要的是一个看得见的方块：16（与 width 同宽，圆环需要正方形）。
      //
      // 注释写在这里而不是写进 SizedBox 的参数列表里：参数列表里一旦夹了注释，
      // test/ui/reminder_spinner_test.dart 的扫描器就解析不到那个参数了
      // （它要求单个顶层参数以 `height:` 开头），守卫会对这一处失明。
      // 高度跟下面两个按钮的 minimumSize 对齐（48）：忙碌态不能比静态矮一截，
      // 否则点下去整行会跳一下（A11Y-03）。
      return const SizedBox(
        width: 56,
        height: 48,
        child: Center(
          child: SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (!widget.isToday) {
      return OutlinedButton(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(56, 48),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          backgroundColor: T.oatSubtle,
          side: BorderSide.none,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(T.rPill),
          ),
          foregroundColor: T.ink,
        ),
        onPressed: () => _menu(context),
        child: const Text(
          '改',
          style: TextStyle(fontSize: T.bodyS, fontWeight: FontWeight.w600),
        ),
      );
    }
    return FilledButton(
      style: FilledButton.styleFrom(
        minimumSize: const Size(68, 48),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        backgroundColor: T.brandSoft,
        foregroundColor: T.onSemantic,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(T.rPill),
        ),
      ),
      onPressed: _done,
      child: const Text(
        '完成',
        style: TextStyle(fontSize: T.bodyS, fontWeight: FontWeight.w700),
      ),
    );
  }

  Future<void> _menu(BuildContext context) async {
    final String? action = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      // B4（卡 e0ac4dda）：这个菜单是「选完立刻写库」，没有二次确认 ——
      // 想点「推迟」点到「停止这条提醒」就直接生效了。误触的代价比多按一次大，
      // 所以遮罩 / 下滑 / 返回键三条静默关闭路径都堵掉，只留底部的「取消」。
      isDismissible: true,
      enableDrag: false,
      // 六项（五动作 + 取消）超过默认的半屏高度上限，不加这句最后两项会被
      // 压在可视区外：用户既滚不到「删除」，也点不到「取消」，面板彻底锁死。
      // 高度仍由下面的 0.85 屏上限与滚动区约束，不会真的铺满整屏。
      isScrollControlled: true,
      backgroundColor: T.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext c) => PopScope<Object?>(
        // 返回键不关闭菜单（卡面验收第 6 条：误触返回键不得关闭）。
        // 出口只有列表底部的「取消」，它是显式动作，不会和上面五条混在一起。
        canPop: false,
        onPopInvokedWithResult: (bool didPop, Object? result) {},
        child: SafeArea(
          // 五个动作项在小屏 / 大字号下会超出 bottom sheet 的默认高度
          // （屏幕一半），实测 800×600 视口下溢 6.5px。包一层滚动，
          // 宁可让用户滚一下，也不能让「删除」这一项被裁掉看不见。
          //
          // 「取消」放在滚动区**外面**（见下方 Divider 之后）：它是加了守卫之后
          // 唯一的出口，滚动区里的话在 800×600 上正好被推出屏幕，用户看到的是
          // 「面板关不掉也没法退」——那比原来的静默关闭更糟。
          child: ConstrainedBox(
            // isScrollControlled 之后 sheet 高度由内容决定，内容多高就多高；
            // 给个 0.85 屏上限，既容得下六项，又不至于把整个页面盖光，
            // 用户还能看见被遮住的那部分卡片，知道自己在哪个计划上操作。
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(c).height * 0.85,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        ListTile(
                          title: const Text('完成这一次'),
                          subtitle: Text('记一条完成，并推到下一次'),
                          onTap: () => Navigator.pop(c, 'done'),
                        ),
                        ListTile(
                          // FUT-004：改标题 / 改节奏 / 改一天里的几个时刻都从这儿进。
                          // 放在「完成」之后、写库动作之前 —— 它是唯一不改数据的出口，
                          // 紧挨着完成按钮，用户想改时间时第一眼就看见。
                          title: const Text('编辑'),
                          subtitle: const Text('改标题、多久一次、一天几次'),
                          onTap: () => Navigator.pop(c, 'edit'),
                        ),
                        ListTile(
                          title: const Text('推迟 1 天'),
                          onTap: () => Navigator.pop(c, 'snooze'),
                        ),
                        ListTile(
                          title: const Text('跳过这一次'),
                          subtitle: const Text('不记录完成，只推下一次'),
                          onTap: () => Navigator.pop(c, 'skip'),
                        ),
                        ListTile(
                          title: Text('停止这条提醒',
                              style: TextStyle(color: T.danger)),
                          subtitle: const Text('历史记录会保留'),
                          onTap: () => Navigator.pop(c, 'disable'),
                        ),
                        ListTile(
                          title: Text('删除这条计划',
                              style: TextStyle(color: T.danger)),
                          // 与上面一条的区别必须写在副标题里：两个红字项挨着，
                          // 只靠标题分不清「停掉提醒」和「连记录一起删」。
                          subtitle: const Text('计划和它的完成记录一起删掉'),
                          onTap: () => Navigator.pop(c, 'delete'),
                        ),
                      ],
                    ),
                  ),
                ),
                const Divider(height: 1),
                // 唯一出口，固定不随内容滚动。上面五条都会写库，
                // 「什么都不做」必须是个一直看得见、点得到的选项。
                ListTile(
                  title: const Text('取消'),
                  onTap: () => Navigator.pop(c),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (action == null || !context.mounted) return;
    // 「编辑」不改任何数据，直接开表单页；不能走下面那段 _busy + 写库，
    // 否则表单页开着的时候卡片一直转圈。
    if (action == 'edit') {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => _PlanFormSheet(petId: item.petId, initial: item),
          fullscreenDialog: true,
        ),
      );
      return;
    }
    // 删除不可撤销，必须过一道确认框；样式照「删除这条处方」同一套。
    if (action == 'delete') {
      final bool? ok = await showDialog<bool>(
        context: context,
        builder: (BuildContext d) => AlertDialog(
          title: const Text('删除这条计划？'),
          content: Text(
            '「${item.title}」和它的完成记录都会从计划列表里消失。\n'
            '只是想让它以后不再提醒，用「停止这条提醒」——那个会留下历史。',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(d).pop(false),
              child: const Text('不删'),
            ),
            TextButton(
              onPressed: () => Navigator.of(d).pop(true),
              child: Text('删除', style: TextStyle(color: T.danger)),
            ),
          ],
        ),
      );
      if (ok != true || !context.mounted) return;
    }
    setState(() => _busy = true);
    final ReminderRepository repo = ref.read(reminderRepositoryProvider);
    // 先取 messenger 再 await：删除后卡片本身可能已经随列表消失，
    // 那时再去 of(context) 就是拿一个已经 unmount 的 context。
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    try {
      switch (action) {
        case 'done':
          await repo.complete(item.planId);
        case 'snooze':
          await repo.snooze(item.planId);
        case 'skip':
          await repo.skip(item.planId);
        case 'disable':
          await repo.disable(item.planId);
        case 'delete':
          await repo.deletePlan(item.planId);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (action == 'delete') {
      messenger.showSnackBar(
        SnackBar(content: Text('已删除「${item.title}」')),
      );
    }
  }

  Future<void> _done() async {
    setState(() => _busy = true);
    final ReminderRepository repo = ref.read(reminderRepositoryProvider);
    DateTime? next;
    try {
      next = await repo.complete(item.planId);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          next == null
              ? '已记一条完成，这条计划结束'
              : '已记一条完成，下次 ${dueLabel(next, DateTime.now())}',
        ),
      ),
    );
  }

  static String _hhmm(DateTime d) =>
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  /// 提醒类型 → 语义图标。素材库没有的（supply 之外的用品类）退回日历本，
  /// 不用 Material Icons 混排 —— 混排会让两种描边粗细同屏出现。
  static String _kindAsset(String kind) {
    switch (kind) {
      case 'vaccine':
        return PetIconAssets.vaccine;
      case 'deworm':
        return PetIconAssets.deworming;
      case 'medication':
        return PetIconAssets.medication;
      case 'visit':
        return PetIconAssets.visit;
      case 'grooming':
        return PetIconAssets.grooming;
      case 'weigh':
        return PetIconAssets.weight;
      case 'supply':
        return PetIconAssets.purchase;
      default:
        return PetIconAssets.plan;
    }
  }
}

class _OverdueNote extends StatelessWidget {
  const _OverdueNote({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFBF0DF),
        borderRadius: BorderRadius.circular(T.rButton),
        border: Border.all(color: const Color(0xFFEBCF9E)),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.schedule, size: 15, color: T.warn),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '$count 项已经过了计划时间，还留在「今天」里没有自动消失。',
              style: TextStyle(
                fontSize: T.caption,
                color: const Color(0xFF8A6520),
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TiredNote extends StatelessWidget {
  const _TiredNote({required this.items});

  final List<ReminderItem> items;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: T.surfaceAlt,
        borderRadius: BorderRadius.circular(T.rButton),
        border: Border.all(color: T.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '有 ${items.length} 项已连续推迟 3 次以上',
            style: TextStyle(
              fontSize: T.bodyS,
              fontWeight: FontWeight.w600,
              color: T.ink,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '这类提醒可能不太重要。可以点右侧「改」把它停掉，免得天天占着今天。',
            style: TextStyle(fontSize: T.caption, color: T.ink2, height: 1.5),
          ),
        ],
      ),
    );
  }
}

class _InlineEmpty extends StatelessWidget {
  const _InlineEmpty({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(vertical: 14),
      alignment: Alignment.center,
      child: Text(
        text,
        style: TextStyle(fontSize: T.bodyS, color: T.ink3Text),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({
    required this.title,
    required this.note,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String note;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: T.brandSoft,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Center(
                child: PetIcon(
                  PetIconAssets.plan,
                  size: 44,
                  semanticLabel: '计划',
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              style: TextStyle(
                fontSize: T.h3,
                fontWeight: FontWeight.w600,
                color: T.ink,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              note,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: T.bodyS, color: T.ink2, height: 1.6),
            ),
            if (actionLabel != null) ...<Widget>[
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: onAction,
                  child: Text(actionLabel!),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 新建 / 编辑计划。
///
/// FUT-004 之后它多了一层：除了「哪一天、多久一次」，还能配**一天里的多个
/// 时刻**（08:00 / 16:00 …）。两种输入方式可以混用：逐个手输，或者给一个
/// 「每隔 X 小时」让界面按第一个时刻铺开，铺出来的点照样能一个个删。
class _PlanFormSheet extends ConsumerStatefulWidget {
  const _PlanFormSheet({required this.petId, this.initial});

  final String petId;

  /// 为空 = 新建；给了就是编辑这条计划（[ReminderItem.planId] 是主键）。
  final ReminderItem? initial;

  @override
  ConsumerState<_PlanFormSheet> createState() => _PlanFormSheetState();
}

class _PlanFormSheetState extends ConsumerState<_PlanFormSheet> {
  final TextEditingController _title = TextEditingController();
  String _kind = 'vaccine';
  DateTime _due = DateTime.now().add(const Duration(days: 1));
  String _repeat = 'once';
  bool _saving = false;

  /// 一天里的多个时刻（当天分钟数，升序）。空 = 一天一次，就用 [_due] 的时分。
  ///
  /// 不变式：非空时 `_due` 的时分恒等于 `_times.first` —— 落库的
  /// `next_due_at` 是「下一次该响的点」，它和列表第一行必须是同一个时刻，
  /// 否则列表写 08:00、通知却在 09:00 响。
  List<int> _times = <int>[];

  /// 「每隔 X 小时」的当前值，单位十分之一小时（5 = 0.5h，120 = 12h）。
  ///
  /// 它只是**输入草稿**：点「生成」之后才展开进 [_times]，落库不存它。
  /// 不存的原因见 domain/day_times.dart 的注释：删掉一个自动生成的点之后，
  /// 规则若还在，下次展开又会把它变回来。
  int _intervalTenths = 80;

  /// 间隔手输框。与 [_intervalTenths] 双向同步，但只在提交时回写，
  /// 免得用户打到一半（"0."）就被判成非法值而清空。
  late final TextEditingController _intervalText = TextEditingController(
    text: _formatTenths(_intervalTenths),
  );

  /// 正在编辑的计划 id；新建时为 null。
  String? get _editingId => widget.initial?.planId;

  /// 「这页改过没有」，交给 [UnsavedChangesGuard] 拦返回、也交给左上角关闭按钮。
  ///
  /// 用快照比对而不是「onChanged 触发过」：用户打一个字又删掉、切了 chip 又切回来，
  /// 内容与打开时一模一样，此时拦下来问「放弃修改？」是在问一个不存在的问题。
  /// 改回原值就该放行。
  final ValueNotifier<bool> _dirty = ValueNotifier<bool>(false);
  String _baseline = '';

  /// 可丢的东西有五个 —— 只快照 _title 时，用户点「驱虫」+ 选「每天」
  /// + 改日期，标题为空，脏标记仍是 false，点关闭会静默丢三项。
  ///
  /// 间隔草稿 `_intervalTenths` 不在里面：它没点「生成」就什么也没改，
  /// 走的时候不该被问「要放弃吗」。
  String _snapshot() => <String>[
    _title.text,
    _kind,
    '${_due.millisecondsSinceEpoch}',
    _repeat,
    _times.join(','),
  ].join('\u0000');

  void _refreshDirty() {
    final bool next = _snapshot() != _baseline;
    if (next != _dirty.value) {
      _dirty.value = next;
    }
  }

  /// 改状态 + 重算脏标记。所有会改这五项（含 [_times]）的入口都走这里。
  void _edit(VoidCallback fn) {
    setState(fn);
    _refreshDirty();
  }

  /// 界面上真实显示的那几行时刻。
  ///
  /// [_times] 为空时也要显示一行 —— 就是 [_due] 的时分。否则「一天几次」
  /// 这一块在只看一次的计划上是空的，用户不知道现在这个计划到底几点响。
  List<int> get _rows =>
      _times.isEmpty ? <int>[minuteOfDay(_due)] : _times;

  /// 写时刻集合，并把 [_due] 的时分锚到第一个点上（维持上面的不变式）。
  ///
  /// 传空集合 = 退回「一天一次」：[_due] 的时分保持原样，行数变回一行。
  void _setTimes(List<int> next) {
    final List<int> t = normalizeDayTimes(next);
    _times = t;
    if (t.isNotEmpty) {
      _due = DateTime(_due.year, _due.month, _due.day, t.first ~/ 60, t.first % 60);
    }
  }

  static const Map<String, String> _kinds = <String, String>{
    'vaccine': '疫苗',
    'deworm': '驱虫',
    'medication': '用药',
    'visit': '复诊',
    'grooming': '护理',
    'weigh': '称重',
    // FUT-001 老年管理：这三类计划由老年专区自动种下
    // （`SeniorRepository.ensurePlans`），列在这里是为了提醒页能显示
    // 中文类型名，也让用户手动补一条时选得到。
    'checkup': '体检',
    'joint_checkin': '关节问卷',
    'cognitive_checkin': '认知问卷',
    // 喂食计划由计划表（plans.kind='feed'）承载，落库值和 PlanKind.feed 一致。
    // 不带这一项时它会落到 _kinds 之外的默认，列表上显示成「其他」。
    'feed': '喂食',
    'other': '其他',
  };

  static const Map<String, String> _repeats = <String, String>{
    'once': '只这一次',
    'daily': '每天',
    'weekly:1,3,5': '每周一、三、五',
    'every:7d': '每 7 天',
    'every:14d': '每 14 天',
    'every:1m': '每月',
    'every:3m': '每 3 个月',
    'every:6m': '每 6 个月',
  };

  @override
  void initState() {
    super.initState();
    final ReminderItem? init = widget.initial;
    if (init != null) {
      _title.text = init.title;
      _kind = init.kind;
      _due = init.dueAt;
      _repeat = init.repeatRule ?? 'once';
      _times = normalizeDayTimes(init.timesOfDay);
    }
    _intervalText.text = _formatTenths(_intervalTenths);
    // 快照必须拍在「打开时的初始状态」上，之后所有改动都跟它比。
    _baseline = _snapshot();
  }

  @override
  void dispose() {
    _title.dispose();
    _intervalText.dispose();
    _dirty.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool canSave = _title.text.trim().isNotEmpty && !_saving;
    return UnsavedChangesGuard(
      hasUnsavedChanges: _dirty,
      child: Scaffold(
        backgroundColor: T.canvas,
        appBar: AppBar(
          title: Text(_editingId == null ? '新建提醒' : '编辑提醒'),
          leading: IconButton(
            icon: const Icon(Icons.close, size: 24),
            // 这一行是整个卡的关键：confirmation 不能只靠外面的
            // UnsavedChangesGuard。`PopScope.canPop` 落在
            // `Route.popDisposition` 上，而 `Navigator.pop()` 走的是
            // `_RouteEntry.pop`，**不查 popDisposition** —— canPop:false 被无视，
            // onPopInvokedWithResult 补调时 didPop 已是 true，guard 里
            // `if (didPop) return;` 直接返回，拦截逻辑整个不执行。
            // 所以这个按钮必须自己先问、再退。改成 maybePop 也等价，但显式
            // 调 confirmDiscard 更容易读：看这一行就知道它问了。
            onPressed: () async {
              if (_dirty.value) {
                final bool leave = await confirmDiscard(context);
                if (!leave) return;
                // 用 context.mounted 而不是 State.mounted：这里的 context 是
                // build 的形参，不是 State.context，analyzer 的
                // use_build_context_synchronously 认为 State.mounted 与它
                // 「无关」，会报 info。
                if (!context.mounted) return;
              }
              Navigator.of(context).pop();
            },
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(T.pagePadding, 8, T.pagePadding, 24),
          children: <Widget>[
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              color: T.surfaceAlt,
              borderRadius: BorderRadius.circular(T.rButton),
            ),
            child: Text(
              '提醒只是把时间排在前面。疫苗和驱虫的具体周期以说明书与兽医建议为准。',
              style: TextStyle(fontSize: T.caption, color: T.ink2, height: 1.6),
            ),
          ),
          const SizedBox(height: 14),
          _label('做什么'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final MapEntry<String, String> e in _kinds.entries)
                CreamPillOption(
                  label: e.value,
                  selected: _kind == e.key,
                  compact: true,
                  onTap: () => _edit(() => _kind = e.key),
                ),
            ],
          ),
          const SizedBox(height: 14),
          _label('标题'),
          TextField(
            controller: _title,
            textInputAction: TextInputAction.done,
            // 必须挂 onChanged：脏标记靠快照比对，而快照读的是 controller.text。
            // 不重算的话 _dirty 会永远停在首帧那个 false，左上角关闭按钮与
            // 系统返回键都拦不住（验收第 1/5 条直接失败）。
            onChanged: (_) => _edit(() {}),
            style: TextStyle(fontSize: T.body, color: T.ink),
            decoration: InputDecoration(
              hintText: '例如：猫三联第 2 针',
              hintStyle: TextStyle(fontSize: T.body, color: T.ink3Text),
            ),
          ),
          const SizedBox(height: 14),
          _label('什么时候'),
          InkWell(
            borderRadius: BorderRadius.circular(T.rInput),
            onTap: _pickDate,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              decoration: BoxDecoration(
                color: T.surface,
                borderRadius: BorderRadius.circular(T.rInput),
                border: Border.all(color: T.hairline),
              ),
              child: Row(
                children: <Widget>[
                  Text(
                    '${_due.year}-${_due.month.toString().padLeft(2, '0')}-${_due.day.toString().padLeft(2, '0')}',
                    style: TextStyle(fontSize: T.body, color: T.ink),
                  ),
                  const Spacer(),
                  Text(
                    daysFromToday(_due, DateTime.now()) <= 0
                        ? '今天'
                        : dueLabel(_due, DateTime.now()),
                    style: TextStyle(fontSize: T.bodyS, color: T.ink2),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          _label('多久一次'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final MapEntry<String, String> e in _repeats.entries)
                CreamPillOption(
                  label: e.value,
                  selected: _repeat == e.key,
                  compact: true,
                  onTap: () => _edit(() => _repeat = e.key),
                ),
            ],
          ),
          const SizedBox(height: 20),
          Text(
            '每天 / 每周这类规则会一直按节奏推下去，随时可以在列表里停掉。',
            style: TextStyle(fontSize: T.caption, color: T.ink3Text, height: 1.6),
          ),
          const SizedBox(height: 18),
          _dayTimesSection(),
        ],
      ),
      bottomNavigationBar: Container(
        padding: const EdgeInsets.fromLTRB(
          T.pagePadding,
          10,
          T.pagePadding,
          20,
        ),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[T.canvas.withValues(alpha: 0), T.canvas, T.canvas],
          ),
        ),
        child: SizedBox(
          width: double.infinity,
          child: FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(64, 50),
              backgroundColor: canSave ? T.brand : T.disabledFill,
              // 可保存时是品牌橙底，白字只有 2.09:1，换深棕后 7.75:1。
              // 不可保存时（onPressed: null，真 disabled）保持 T.ink3 退后 ——
              // WCAG 1.4.3 对 inactive 控件豁免，且改深会让禁用态看起来可点。
              foregroundColor: canSave ? T.onSemantic : T.ink3,
            ),
            onPressed: canSave ? _save : null,
            // 保存中那个 SizedBox 的 height 原本是 1.6 —— 同样是行高倍数误填进
            // 尺寸参数，1.6dp 高的 spinner 在按钮里就是一条几乎看不见的细线。
            // 取 18（与 width 同宽）。注释放在 SizedBox 外面，理由同上：
            // 参数列表里夹注释会让 spinner 守卫的扫描器解析不到 height。
            child: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      // 原来这里是白色。_saving 时 canSave 为 false，按钮底色
                      // 退成 T.disabledFill，白 spinner 压在上面只有 1.32:1，几乎看不见。
                      // spinner 是「正在写库」的活跃指示、不是禁用控件本身，
                      // 用 T.ink（9.46:1）保证看得清，同时不影响按钮的禁用观感。
                      color: T.ink,
                    ),
                  )
                : Text(
                    _editingId == null ? '保存提醒' : '保存修改',
                    style: const TextStyle(
                      fontSize: T.body,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6, left: 2),
    child: Text(
      text,
      style: TextStyle(fontSize: T.bodyS, color: T.ink2),
    ),
  );

  // ══════════════════════════════════════════════════════════════════
  // FUT-004 一天里的多个提醒时刻
  // ══════════════════════════════════════════════════════════════════

  /// 「一天里提醒几次」整块：预览列表 + 两个输入方式（手输 / 每隔 X 小时）。
  ///
  /// 刻意**没有**「每天提醒一次」这种日级开关：一天几次这件事本来就是
  /// 「时刻集合」的规模，多一个日级入口会让「每天」和「08:00、16:00」
  /// 变成两套互相打架的说法。要一天一次就是集合里只有一个点。
  Widget _dayTimesSection() {
    final List<int> rows = _rows;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _label('一天里提醒几次'),
        Container(
          decoration: BoxDecoration(
            color: T.surface,
            borderRadius: BorderRadius.circular(T.rInput),
            border: Border.all(color: T.hairline),
          ),
          child: Column(
            children: <Widget>[
              for (int i = 0; i < rows.length; i++)
                _timeRow(minute: rows[i], index: i, count: rows.length),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
                child: Row(
                  children: <Widget>[
                    TextButton.icon(
                      // 手输入口：逐个加时刻，精度到分钟。
                      onPressed: _addTimeByPicker,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('加一个时间'),
                      style: TextButton.styleFrom(
                        foregroundColor: T.brandInk,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _intervalRow(),
        const SizedBox(height: 8),
        Text(
          '间隔从第一个时间（${formatMinuteOfDay(rows.first)}）起算，只在当天内生成，'
          '过了 24:00 的不再往后排。生成出来的时间可以一个个删。',
          style: TextStyle(fontSize: T.caption, color: T.ink3Text, height: 1.6),
        ),
      ],
    );
  }

  /// 预览列表里的一行：时刻 + 删除按钮。
  ///
  /// 唯一一行时不给删：删到零行会退化成「用 _due 的时分」，用户看到的是
  /// 点了一下「×」时间没变（09:00 变 09:00），像是按钮坏了。要换时间就点时刻本身。
  Widget _timeRow({
    required int minute,
    required int index,
    required int count,
  }) {
    final bool canDelete = count > 1;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (index > 0) const Divider(height: 1, color: T.hairline),
        Row(
        children: <Widget>[
          Expanded(
            child: InkWell(
              onTap: () => _editTimeAt(index),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 8, 14),
                child: Row(
                  children: <Widget>[
                    Text(
                      formatMinuteOfDay(minute),
                      style: TextStyle(fontSize: T.body, color: T.ink),
                    ),
                    if (index == 0) ...<Widget>[
                      const SizedBox(width: 8),
                      Text(
                        '第一个',
                        style: TextStyle(fontSize: T.caption, color: T.ink3Text),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            key: ValueKey<String>('day-time-remove-$minute'),
            onPressed: canDelete ? () => _removeTimeAt(index) : null,
            icon: const Icon(Icons.close, size: 18),
            color: T.ink2,
            disabledColor: T.ink3,
            tooltip: canDelete ? '删掉 ${formatMinuteOfDay(minute)}' : null,
          ),
        ],
        ),
      ],
    );
  }

  /// 「每隔 X 小时」：+/- 步进 0.5h，也能直接把小时数打进去（0.9 这种也行）。
  Widget _intervalRow() {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: T.surfaceAlt,
        borderRadius: BorderRadius.circular(T.rInput),
      ),
      child: Row(
        children: <Widget>[
          Text(
            '每隔',
            style: TextStyle(fontSize: T.bodyS, color: T.ink2),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 56,
            child: TextField(
              key: const ValueKey<String>('day-time-interval'),
              controller: _intervalText,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: T.body, color: T.ink),
              decoration: const InputDecoration(
                isDense: true,
                contentPadding: EdgeInsets.symmetric(vertical: 6),
              ),
              // 只在提交时回写：用户打到一半（"0." / ""）不该被判非法。
              onSubmitted: _commitIntervalText,
              onTapOutside: (_) => _commitIntervalText(_intervalText.text),
            ),
          ),
          const SizedBox(width: 6),
          Text('小时', style: TextStyle(fontSize: T.bodyS, color: T.ink2)),
          const Spacer(),
          IconButton(
            onPressed: _intervalTenths > kMinIntervalTenths ? _stepDown : null,
            icon: const Icon(Icons.remove_circle_outline, size: 22),
            color: T.brandInk,
            disabledColor: T.ink3,
            tooltip: '减少 0.5 小时',
          ),
          IconButton(
            onPressed: _intervalTenths < kMaxIntervalTenths ? _stepUp : null,
            icon: const Icon(Icons.add_circle_outline, size: 22),
            color: T.brandInk,
            disabledColor: T.ink3,
            tooltip: '增加 0.5 小时',
          ),
          TextButton(
            onPressed: _applyInterval,
            style: TextButton.styleFrom(
              foregroundColor: T.brandInk,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: const Text('生成'),
          ),
        ],
      ),
    );
  }

  /// 十分之一小时 → 输入框里的字符串（80 → "8"，85 → "8.5"）。
  static String _formatTenths(int tenths) => describeInterval(
    tenths,
  ).replaceAll(' 小时', '');

  void _stepUp() => _edit(() {
    _intervalTenths = (_intervalTenths + kIntervalStepTenths)
        .clamp(kMinIntervalTenths, kMaxIntervalTenths);
    _intervalText.text = _formatTenths(_intervalTenths);
  });

  void _stepDown() => _edit(() {
    _intervalTenths = (_intervalTenths - kIntervalStepTenths)
        .clamp(kMinIntervalTenths, kMaxIntervalTenths);
    _intervalText.text = _formatTenths(_intervalTenths);
  });

  /// 手输的间隔：12 小时以内、可精确到 0.1h。非法就退回上一个合法值并提示，
  /// 不静默改成别的数（用户输 0.94 时不偷偷变成 0.9 —— 那是在改用户的数据）。
  void _commitIntervalText(String raw) {
    final int? parsed = parseIntervalTenths(raw);
    if (parsed == null) {
      _intervalText.text = _formatTenths(_intervalTenths);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('间隔要在 0.5 到 12 小时之间，最多一位小数')),
      );
      return;
    }
    _edit(() {
      _intervalTenths = parsed;
      _intervalText.text = _formatTenths(parsed);
    });
  }

  /// 按当前间隔从**第一个时刻**（没有就用 [_due] 的时分）铺开，替换掉整组时刻。
  ///
  /// 替而不是追加：用户改了间隔再说「生成」，意图是「按这个间隔重排」，
  /// 追加会得到 08:00/16:00 + 每 6 小时的 08:00/14:00/20:00 一堆重复点。
  /// 生成出来的点照样能一个个删 —— 因为落库的是时刻集合，不是这条规则。
  void _applyInterval() {
    final int anchor = _rows.first;
    final List<int> generated = expandInterval(
      anchorMinute: anchor,
      intervalTenths: _intervalTenths,
    );
    if (generated.isEmpty) return;
    _edit(() => _setTimes(generated));
  }

  /// 手点预览里某一行改时间。改完仍按升序归一，行序不会乱。
  Future<void> _editTimeAt(int index) async {
    final List<int> rows = _rows;
    if (index < 0 || index >= rows.length) return;
    final int minute = rows[index];
    final TimeOfDay? picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
    );
    if (picked == null || !mounted) return;
    final int newMinute = picked.hour * 60 + picked.minute;
    final List<int> next = <int>[...rows]..[index] = newMinute;
    _edit(() => _setTimes(next));
  }

  /// 「加一个时间」：默认落在最后一个时刻 + 1 小时（不越过 23:59）上，
  /// 比默认 09:00 更接近用户正在编辑的这组节奏。
  Future<void> _addTimeByPicker() async {
    final List<int> rows = _rows;
    final int seed = (rows.last + 60).clamp(0, kMinutesPerDay - 1);
    final TimeOfDay? picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: seed ~/ 60, minute: seed % 60),
    );
    if (picked == null || !mounted) return;
    final int minute = picked.hour * 60 + picked.minute;
    _edit(() => _setTimes(<int>[...rows, minute]));
  }

  /// 删掉预览里的一行。最后一个点不允许删（见 [_timeRow] 的注释）。
  void _removeTimeAt(int index) {
    final List<int> rows = _rows;
    if (rows.length <= 1) return;
    if (index < 0 || index >= rows.length) return;
    final List<int> next = <int>[...rows]..removeAt(index);
    _edit(() => _setTimes(next));
  }

  Future<void> _pickDate() async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _due,
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now().add(const Duration(days: 365 * 5)),
    );
    if (picked == null || !mounted) return;
    _edit(() {
      // 配了多时刻时，时分由第一个时刻决定，不能被日期选择器改成 09:00 ——
      // 否则「08:00 那个点」会在用户只改日期之后悄悄跳到 09:00。
      final int minute = _times.isEmpty ? 9 * 60 : _times.first;
      _due = DateTime(picked.year, picked.month, picked.day, minute ~/ 60, minute % 60);
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final ReminderRepository repo = ref.read(reminderRepositoryProvider);
    final String title = _title.text.trim();
    final String? editingId = _editingId;
    try {
      if (editingId == null) {
        await repo.createPlan(
          petId: widget.petId,
          kind: _kind,
          title: title,
          dueAt: _due,
          repeatRule: _repeat,
          timesOfDay: _times,
        );
      } else {
        await repo.updatePlan(
          planId: editingId,
          kind: _kind,
          title: title,
          repeatRule: _repeat,
          timesOfDay: _times,
        );
      }
      if (!mounted) return;
      // 保存成功 → 这页的内容已经进库了，不再算「未保存的改动」。
      // 先清脏标记再 pop：这样即使将来有人把下面这行改成 maybePop，
      // 也不会在保存成功之后再弹一次「放弃修改？」（验收第 7 条）。
      _dirty.value = false;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${editingId == null ? '已加入计划' : '已保存修改'}：'
            '${dueLabel(_due, DateTime.now())}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('保存失败：$e')));
    }
  }
}
