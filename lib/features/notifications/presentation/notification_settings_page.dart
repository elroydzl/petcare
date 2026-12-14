import 'package:flutter/material.dart';

import '../../../theme/app_theme.dart';
import '../data/notification_service.dart';
import '../domain/daily_cap.dart';

/// 提醒通知设置页。
///
/// 只依赖 [NotificationService] 接口，测试里注入假实现即可，不碰真实插件。
/// 页面上不放任何诊断/剂量相关表述：这里只谈「能不能发通知」。
class NotificationSettingsPage extends StatefulWidget {
  const NotificationSettingsPage({
    super.key,
    this.service,
    this.initialStatus,
  });

  /// 为空时在 initState 里懒建真实实现（生产路径）。
  final NotificationService? service;

  /// 允许外部直接给一个状态，避免测试里等异步。
  final NotificationStatus? initialStatus;

  @override
  State<NotificationSettingsPage> createState() => _NotificationSettingsPageState();
}

class _NotificationSettingsPageState extends State<NotificationSettingsPage> {
  late final NotificationService _service =
      widget.service ?? LocalNotificationService.shared;
  NotificationStatus _status = const NotificationStatus.unknown();
  bool _busy = false;
  int? _expandedRom;

  @override
  void initState() {
    super.initState();
    if (widget.initialStatus != null) {
      _status = widget.initialStatus!;
    } else {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    final NotificationStatus next = await _service.status();
    if (!mounted) return;
    setState(() => _status = next);
  }

  Future<void> _run(Future<bool> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    await action();
    if (!mounted) return;
    setState(() => _busy = false);
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: T.canvas,
      appBar: AppBar(title: const Text('提醒通知')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          T.pagePadding,
          T.s4,
          T.pagePadding,
          T.s8,
        ),
        children: <Widget>[
          _statusCard(),
          const SizedBox(height: T.s5),
          const _SectionLabel('投递规则'),
          _rulesCard(),
          const SizedBox(height: T.s5),
          const _SectionLabel('国产系统后台限制'),
          _romCard(),
          const SizedBox(height: T.s3),
          _settingsButton(),
          const SizedBox(height: T.s4),
          const _BodyNote(
            text: '各厂商的系统页面名称与位置会随版本变化，这里不强行跳转，'
                '统一到「应用设置」里找通知与后台相关开关。',
          ),
        ],
      ),
    );
  }

  Widget _statusCard() {
    final _StatusVisual visual = _visualFor(_status);
    return Container(
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.hairline),
        boxShadow: T.elev1,
      ),
      padding: const EdgeInsets.all(T.s4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(visual.icon, size: 20, color: visual.color),
              const SizedBox(width: T.s2),
              Expanded(
                child: Text(
                  visual.title,
                  style: const TextStyle(
                    fontSize: T.h3,
                    fontWeight: FontWeight.w600,
                    color: T.ink,
                  ),
                ),
              ),
              _StateBadge(text: visual.badge, color: visual.color),
            ],
          ),
          const SizedBox(height: T.s2),
          Text(
            visual.body,
            style: const TextStyle(
              fontSize: T.bodyS,
              height: 1.5,
              color: T.ink3Text,
            ),
          ),
          if (_status.timezoneFallback) ...<Widget>[
            const SizedBox(height: T.s2),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Icon(Icons.schedule_outlined,
                    size: 16, color: T.warn),
                const SizedBox(width: T.s2),
                Expanded(
                  child: Text(
                    '时区未知，按 UTC 处理。提醒仍会发出，但时刻可能和手机时间对不上。',
                    style: const TextStyle(
                      fontSize: T.caption,
                      height: 1.5,
                      color: T.ink3Text,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (visual.actionLabel != null) ...<Widget>[
            const SizedBox(height: T.s3),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _busy ? null : visual.onPressed,
                child: Text(visual.actionLabel!),
              ),
            ),
          ],
        ],
      ),
    );
  }

  _StatusVisual _visualFor(NotificationStatus status) {
    if (!status.permissionGranted) {
      return _StatusVisual(
        title: '通知权限未授予',
        body: '系统通知发不出来，提醒会退化成应用内待办，到点不会有横幅。',
        badge: '待开启',
        icon: Icons.notifications_off_outlined,
        color: T.warn,
        actionLabel: '去开启',
        onPressed: () => _run(_service.requestPermission),
      );
    }
    if (!status.exactAlarmGranted) {
      return _StatusVisual(
        title: '精确闹钟未授予',
        body: '提醒仍会发出，但系统可能把时间推到几十分钟内任意时刻。',
        badge: '降级',
        icon: Icons.alarm_outlined,
        color: T.warn,
        actionLabel: '去设置',
        onPressed: () => _run(_service.requestExactAlarms),
      );
    }
    return _StatusVisual(
      title: '通知正常',
      body: '到点会用系统通知提醒你。',
      badge: '正常',
      icon: Icons.notifications_active_outlined,
      color: T.success,
    );
  }

  Widget _rulesCard() {
    return Container(
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.hairline),
        boxShadow: T.elev1,
      ),
      child: Column(
        children: <Widget>[
          _InfoRow(
            icon: Icons.filter_alt_outlined,
            title: '单日上限',
            value: '每只宠物最多 $dailyNotificationCap 条',
            subtitle: '同一天超出的提醒不推送，只留在应用内，避免打扰。',
          ),
          const Divider(height: 1, thickness: 1, color: T.hairline, indent: 52),
          const _InfoRow(
            icon: Icons.repeat_outlined,
            title: '连续忽略',
            value: '$ignoreStreakThreshold 次后转应用内',
            subtitle: '连续忽略的提醒不再推送，改为应用内待办。',
          ),
        ],
      ),
    );
  }

  Widget _romCard() {
    return Container(
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.hairline),
        boxShadow: T.elev1,
      ),
      child: Column(
        children: <Widget>[
          for (int i = 0; i < _romGuides.length; i++) ...<Widget>[
            if (i > 0)
              const Divider(height: 1, thickness: 1, color: T.hairline, indent: 52),
            _RomTile(
              guide: _romGuides[i],
              expanded: _expandedRom == i,
              onTap: () => setState(() => _expandedRom = _expandedRom == i ? null : i),
            ),
          ],
        ],
      ),
    );
  }

  Widget _settingsButton() {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton(
        onPressed: _busy ? null : () => _run(_service.openSystemSettings),
        style: OutlinedButton.styleFrom(
          foregroundColor: T.ink,
          side: const BorderSide(color: T.hairline),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(T.rButton),
          ),
          minimumSize: const Size(64, 50),
          textStyle: const TextStyle(
            fontSize: T.body,
            fontWeight: FontWeight.w600,
            height: 1.4,
          ),
        ),
        child: const Text('打开应用设置'),
      ),
    );
  }
}

class _StatusVisual {
  const _StatusVisual({
    required this.title,
    required this.body,
    required this.badge,
    required this.icon,
    required this.color,
    this.actionLabel,
    this.onPressed,
  });

  final String title;
  final String body;
  final String badge;
  final IconData icon;
  final Color color;
  final String? actionLabel;
  final VoidCallback? onPressed;
}

class _RomGuide {
  const _RomGuide({required this.name, required this.steps});

  final String name;
  final List<String> steps;
}

const List<_RomGuide> _romGuides = <_RomGuide>[
  _RomGuide(
    name: '小米 / Redmi',
    steps: <String>[
      '设置 → 应用设置 → 应用管理 → 找到本应用',
      '省电策略改为「无限制」',
      '通知管理里打开「允许通知」，并关闭「通知过滤」',
      '最近任务列表里长按本应用卡片 → 加锁，避免被一键清理',
    ],
  ),
  _RomGuide(
    name: '华为 / 荣耀',
    steps: <String>[
      '设置 → 应用和服务 → 应用启动管理 → 找到本应用',
      '关闭「自动管理」，手动勾选「允许自启动」「允许关联启动」「允许后台活动」',
      '设置 → 通知 → 找到本应用 → 允许通知',
      '电池 → 更多电池设置 → 关闭「休眠时始终保持网络连接」以外的省电限制',
    ],
  ),
  _RomGuide(
    name: 'OPPO / 一加 / realme',
    steps: <String>[
      '设置 → 电池 → 耗电管理 → 找到本应用 → 允许后台运行',
      '设置 → 应用管理 → 本应用 → 通知管理 → 允许通知',
      '设置 → 应用管理 → 本应用 → 省电策略 → 允许完全后台行为',
      '最近任务里下拉本应用卡片 → 锁定',
    ],
  ),
  _RomGuide(
    name: 'vivo / iQOO',
    steps: <String>[
      '设置 → 电池 → 后台耗电管理 → 本应用 → 允许后台高耗电',
      '设置 → 应用与权限 → 权限管理 → 自启动 → 打开本应用',
      '设置 → 通知与状态栏 → 应用通知管理 → 本应用 → 允许通知',
      'i管家 → 应用管理 → 权限管理 → 自启动，确认已开启',
    ],
  ),
];

class _RomTile extends StatelessWidget {
  const _RomTile({
    required this.guide,
    required this.expanded,
    required this.onTap,
  });

  final _RomGuide guide;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(T.rCard),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(T.s4, T.s3, T.s4, T.s3),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Icon(Icons.phone_android_outlined, size: 20, color: T.ink2),
                const SizedBox(width: T.s3),
                Expanded(
                  child: Text(
                    guide.name,
                    style: const TextStyle(
                      fontSize: T.body,
                      fontWeight: FontWeight.w500,
                      color: T.ink,
                    ),
                  ),
                ),
                Icon(
                  expanded ? Icons.expand_less : Icons.expand_more,
                  size: 18,
                  color: T.ink3Text,
                ),
              ],
            ),
            if (expanded) ...<Widget>[
              const SizedBox(height: T.s2),
              for (int i = 0; i < guide.steps.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: T.s1, left: T.s5),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '${i + 1}.',
                        style: const TextStyle(
                          fontSize: T.bodyS,
                          height: 1.6,
                          color: T.ink3Text,
                        ),
                      ),
                      const SizedBox(width: T.s2),
                      Expanded(
                        child: Text(
                          guide.steps[i],
                          style: const TextStyle(
                            fontSize: T.bodyS,
                            height: 1.6,
                            color: T.ink2,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.title,
    required this.value,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String value;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(T.s4, T.s3, T.s4, T.s3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 20, color: T.ink2),
          const SizedBox(width: T.s3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: T.body,
                          fontWeight: FontWeight.w500,
                          color: T.ink,
                        ),
                      ),
                    ),
                    Text(
                      value,
                      style: const TextStyle(
                        fontSize: T.bodyS,
                        fontWeight: FontWeight.w600,
                        color: T.brandInk,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: T.s1),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: T.caption,
                    height: 1.5,
                    color: T.ink3Text,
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

class _StateBadge extends StatelessWidget {
  const _StateBadge({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: T.s2, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(T.rPill),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: T.caption,
          fontWeight: FontWeight.w600,
          color: color,
        ),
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
      padding: const EdgeInsets.only(left: T.s1, bottom: T.s2),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: T.bodyS,
          color: T.ink3Text,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}

class _BodyNote extends StatelessWidget {
  const _BodyNote({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: T.s4),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: T.caption,
          height: 1.7,
          color: T.ink3Text,
        ),
      ),
    );
  }
}
