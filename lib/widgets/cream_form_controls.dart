import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// 治愈奶油风统一选项胶囊，用于替代生硬的默认 ChoiceChip / 灰框按钮。
///
/// 选中态：浅杏底 + 暖琥珀描边 + 深焦糖文字；
/// 未选中态：纯白卡面 + 极淡暖灰描边 + 次级墨色文字。
class CreamPillOption extends StatelessWidget {
  const CreamPillOption({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.compact = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? T.brandSoft : T.surface,
      shape: StadiumBorder(
        side: BorderSide(
          color: selected ? T.brand : T.hairline,
          width: selected ? 1.4 : 1.0,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        splashColor: T.brandSoft,
        highlightColor: T.oatSubtle,
        child: Container(
          constraints: BoxConstraints(minHeight: compact ? 40 : 44),
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 14 : 16,
            vertical: compact ? 8 : 10,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (icon != null) ...<Widget>[
                Icon(
                  icon,
                  size: 16,
                  color: selected ? T.brandInk : T.ink2,
                ),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: T.bodyS,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? T.brandInk : T.ink2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 所有记录弹层统一的「记录时间」选择栏。
///
/// - 默认显示「现在」（[isNow] 为 true）；
/// - 点击后弹出轻量时间选择面板：提供「现在 / 15分钟前 / 1小时前 / 今天 08:00」
///   快捷胶囊，以及自定义日期与自定义时分入口。
class RecordTimeField extends StatelessWidget {
  const RecordTimeField({
    super.key,
    required this.value,
    required this.isNow,
    required this.onChanged,
  });

  final DateTime value;
  final bool isNow;
  final void Function(DateTime picked, bool asNow) onChanged;

  String _formatLabel() {
    if (isNow) return '现在';
    final DateTime now = DateTime.now();
    final String hh = value.hour.toString().padLeft(2, '0');
    final String mm = value.minute.toString().padLeft(2, '0');
    final bool sameDay =
        value.year == now.year &&
        value.month == now.month &&
        value.day == now.day;
    if (sameDay) return '今天 $hh:$mm';
    final DateTime yesterday = now.subtract(const Duration(days: 1));
    final bool isYesterday =
        value.year == yesterday.year &&
        value.month == yesterday.month &&
        value.day == yesterday.day;
    if (isYesterday) return '昨天 $hh:$mm';
    if (value.year == now.year) {
      return '${value.month}月${value.day}日 $hh:$mm';
    }
    return '${value.year}-${value.month.toString().padLeft(2, '0')}-'
        '${value.day.toString().padLeft(2, '0')} $hh:$mm';
  }

  Future<void> _openPicker(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      backgroundColor: T.canvas,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (BuildContext ctx) => _RecordTimePickerSheet(
        initial: value,
        isNow: isNow,
        onPicked: (DateTime dt, bool asNow) {
          Navigator.of(ctx).pop();
          onChanged(dt, asNow);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: T.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: T.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey<String>('record-time-field'),
        onTap: () => _openPicker(context),
        splashColor: T.brandSoft,
        highlightColor: T.oatSubtle,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: <Widget>[
              const Icon(Icons.schedule_rounded, size: 18, color: T.ink2),
              const SizedBox(width: 8),
              const Text(
                '记录时间',
                style: TextStyle(
                  fontSize: T.bodyS,
                  fontWeight: FontWeight.w500,
                  color: T.ink,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: isNow ? T.oatSubtle : T.brandSoft,
                  borderRadius: BorderRadius.circular(T.rPill),
                ),
                child: Text(
                  _formatLabel(),
                  style: TextStyle(
                    fontSize: T.caption,
                    fontWeight: FontWeight.w600,
                    color: isNow ? T.ink2 : T.brandInk,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.chevron_right_rounded, size: 18, color: T.ink3Text),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecordTimePickerSheet extends StatefulWidget {
  const _RecordTimePickerSheet({
    required this.initial,
    required this.isNow,
    required this.onPicked,
  });

  final DateTime initial;
  final bool isNow;
  final void Function(DateTime dt, bool asNow) onPicked;

  @override
  State<_RecordTimePickerSheet> createState() => _RecordTimePickerSheetState();
}

class _RecordTimePickerSheetState extends State<_RecordTimePickerSheet> {
  late DateTime _draft;

  @override
  void initState() {
    super.initState();
    _draft = widget.initial;
  }

  Future<void> _pickDate() async {
    final DateTime now = DateTime.now();
    final DateTime? d = await showDatePicker(
      context: context,
      initialDate: _draft.isAfter(now) ? now : _draft,
      firstDate: DateTime(2000),
      lastDate: now.add(const Duration(days: 1)),
    );
    if (d == null || !mounted) return;
    setState(() {
      _draft = DateTime(d.year, d.month, d.day, _draft.hour, _draft.minute);
    });
  }

  Future<void> _pickTime() async {
    final TimeOfDay? t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_draft),
    );
    if (t == null || !mounted) return;
    setState(() {
      _draft = DateTime(_draft.year, _draft.month, _draft.day, t.hour, t.minute);
    });
  }

  @override
  Widget build(BuildContext context) {
    final DateTime now = DateTime.now();
    final String dateText =
        '${_draft.year}-${_draft.month.toString().padLeft(2, '0')}-'
        '${_draft.day.toString().padLeft(2, '0')}';
    final String timeText =
        '${_draft.hour.toString().padLeft(2, '0')}:'
        '${_draft.minute.toString().padLeft(2, '0')}';

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: T.hairline,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              const Expanded(
                child: Text(
                  '选择记录时间',
                  style: TextStyle(
                    fontSize: T.h3,
                    fontWeight: FontWeight.w600,
                    color: T.ink,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('取消'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              CreamPillOption(
                label: '现在',
                selected: widget.isNow,
                compact: true,
                onTap: () => widget.onPicked(DateTime.now(), true),
              ),
              CreamPillOption(
                label: '15 分钟前',
                selected: false,
                compact: true,
                onTap: () => widget.onPicked(
                  now.subtract(const Duration(minutes: 15)),
                  false,
                ),
              ),
              CreamPillOption(
                label: '1 小时前',
                selected: false,
                compact: true,
                onTap: () => widget.onPicked(
                  now.subtract(const Duration(hours: 1)),
                  false,
                ),
              ),
              CreamPillOption(
                label: '今天 08:00',
                selected: false,
                compact: true,
                onTap: () => widget.onPicked(
                  DateTime(now.year, now.month, now.day, 8, 0),
                  false,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              Expanded(
                child: _pickerBox(
                  icon: Icons.calendar_today_rounded,
                  label: '日期',
                  value: dateText,
                  onTap: _pickDate,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _pickerBox(
                  icon: Icons.access_time_rounded,
                  label: '时间',
                  value: timeText,
                  onTap: _pickTime,
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          FilledButton(
            onPressed: () => widget.onPicked(_draft, false),
            child: const Text('确定时间'),
          ),
        ],
      ),
    );
  }

  Widget _pickerBox({
    required IconData icon,
    required String label,
    required String value,
    required VoidCallback onTap,
  }) {
    return Material(
      color: T.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: T.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        splashColor: T.brandSoft,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(icon, size: 14, color: T.ink3Text),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                value,
                style: const TextStyle(
                  fontSize: T.body,
                  fontWeight: FontWeight.w600,
                  color: T.ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
