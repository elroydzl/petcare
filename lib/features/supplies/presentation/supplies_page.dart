import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/db/app_database.dart';
import '../../../theme/app_theme.dart';
import '../../../theme/pet_icon_assets.dart';
import '../../../widgets/skeleton.dart';
import '../data/supply_repository.dart';
import '../domain/supply_math.dart';
import '../../../widgets/app_dropdown.dart';
import '../../../widgets/cream_form_controls.dart';
import '../../../widgets/unsaved_changes_guard.dart';

/// 用品：还剩多少、还够用多久、该不该补。
///
/// 这一页的立场：**只算用户填的数字，不推荐品牌、不猜消耗速度**。
/// 没填每天用量就只说「剩 35%」，不假装知道「还够 12 天」。
class SuppliesPage extends ConsumerWidget {
  const SuppliesPage({this.onGoToPets, super.key});

  /// 空态里「去建宠物」要能跳到档案页；由 RootShell 注入。
  final VoidCallback? onGoToPets;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<SuppliesView> async = ref.watch(suppliesProvider);

    // 空数据时不给 FAB：空态里已有「添加第一件用品」主按钮，两个添加入口会让人犹豫。
    // 与档案页 pet_list_page.dart 的 showFab 写法保持一致。
    final bool showFab = async.maybeWhen(
      data: (SuppliesView v) => v.petCount > 0 && !v.isEmpty,
      orElse: () => false,
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('用品'),
        actions: <Widget>[
          IconButton(
            tooltip: '补货记录',
            onPressed: () => _openSupplyHistory(context, ref),
            icon: const PetIcon(PetIconAssets.uiCalendar, size: 24),
          ),
          const SizedBox(width: 4),
        ],
      ),
      floatingActionButton: showFab
          ? Padding(
              padding: T.fabBottomPadding(context),
              child: FloatingActionButton.extended(
                heroTag: 'fab-supplies',
                onPressed: () => _openAddSheet(context, ref),
                backgroundColor: T.brandSoft,
                foregroundColor: T.onSemantic,
                elevation: 1,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(T.rPill),
                ),
                icon: const PetIcon(PetIconAssets.uiAdd, size: 22),
                label: const Text(
                  '添加',
                  style: TextStyle(
                    fontSize: T.bodyS,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            )
          : null,
      body: async.when(
        loading: () => const SkeletonList(heights: <double>[32, 96, 96]),
        error: (Object e, StackTrace _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('读取出错：$e', textAlign: TextAlign.center),
          ),
        ),
        data: (SuppliesView v) {
          if (v.petCount == 0) {
            return _EmptyHint(
              title: '还没有宠物档案',
              body: '先在「档案」里建一只宠物，用品才能挂在它名下。',
              actionLabel: '去「档案」建宠物',
              onAction: onGoToPets,
            );
          }
          if (v.isEmpty) {
            return _EmptyHint(
              title: '还没有记录用品',
              body: '粮、猫砂、药、零食都可以记。填了总量和每天用量，就能算出还够用多久。',
              actionLabel: '添加第一件用品',
              onAction: () => _openAddSheet(context, ref),
            );
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(
              T.pagePadding,
              T.s3,
              T.pagePadding,
              T.tabPageBottom,
            ),
            children: <Widget>[
              _SuppliesSummaryCard(items: v.items, alertCount: v.alerts.length),
              const SizedBox(height: 10),
              if (v.alerts.isNotEmpty) ...<Widget>[
                const _SectionLabel('该处理'),
                ...v.alerts.map((SupplyItem e) => _SupplyCard(item: e)),
                const SizedBox(height: 8),
              ],
              if (v.ok.isNotEmpty) ...<Widget>[
                _SectionLabel(v.alerts.isEmpty ? '全部用品' : '还够用'),
                ...v.ok.map((SupplyItem e) => _SupplyCard(item: e)),
              ],
              const SizedBox(height: 12),
              const Text(
                '用量是你自己填的，我不替你决定补货周期。'
                '记录只存这台手机。',
                style: TextStyle(fontSize: T.caption, color: T.ink3Text, height: 1.55),
                textAlign: TextAlign.center,
              ),
            ],
          );
        },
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
      padding: const EdgeInsets.only(top: 8, bottom: 8),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: T.bodyS,
          fontWeight: FontWeight.w600,
          color: T.ink2,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

/// 用品页顶部马卡龙分类环形概览卡（融合 UI 2.0 视觉样板）。
class _SuppliesSummaryCard extends StatelessWidget {
  const _SuppliesSummaryCard({required this.items, required this.alertCount});

  final List<SupplyItem> items;
  final int alertCount;

  @override
  Widget build(BuildContext context) {
    final Map<String, int> byCat = <String, int>{};
    for (final SupplyItem it in items) {
      byCat[it.categoryLabel] = (byCat[it.categoryLabel] ?? 0) + 1;
    }
    final List<MapEntry<String, int>> entries = byCat.entries.toList();
    const List<Color> palette = <Color>[
      T.honey,
      T.sky,
      T.mint,
      T.peach,
      T.lilac,
    ];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCardLg),
        boxShadow: T.softShadow,
      ),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 84,
            height: 84,
            child: CustomPaint(
              painter: _DonutPainter(
                counts: entries.map((MapEntry<String, int> e) => e.value).toList(),
                colors: palette,
              ),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    const Text(
                      '在用',
                      style: TextStyle(fontSize: T.micro, color: T.ink2),
                    ),
                    Text(
                      '${items.length} 件',
                      style: const TextStyle(
                        fontSize: T.body,
                        fontWeight: FontWeight.w800,
                        color: T.ink,
                        fontFeatures: T.tabular,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (int i = 0; i < entries.length && i < 4; i++)
                  Padding(
                    padding: EdgeInsets.only(top: i == 0 ? 0 : 5),
                    child: Row(
                      children: <Widget>[
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: palette[i % palette.length],
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            entries[i].key,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: T.caption + 1,
                              color: T.ink2,
                            ),
                          ),
                        ),
                        Text(
                          '${entries[i].value} 件',
                          style: const TextStyle(
                            fontSize: T.caption + 1,
                            fontWeight: FontWeight.w700,
                            color: T.ink,
                            fontFeatures: T.tabular,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (alertCount > 0) ...<Widget>[
                  const SizedBox(height: 6),
                  Text(
                    '其中 $alertCount 件需留意补货或保质期',
                    style: const TextStyle(
                      fontSize: T.caption,
                      fontWeight: FontWeight.w600,
                      color: T.brandInk,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DonutPainter extends CustomPainter {
  const _DonutPainter({required this.counts, required this.colors});

  final List<int> counts;
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    final int total = counts.fold<int>(0, (int a, int b) => a + b);
    final Rect rect = Offset.zero & size;
    final Rect arcRect = rect.deflate(6);
    if (total <= 0) {
      canvas.drawArc(
        arcRect,
        0,
        6.28318,
        false,
        Paint()
          ..color = T.oatSubtle
          ..style = PaintingStyle.stroke
          ..strokeWidth = 11,
      );
      return;
    }
    double start = -1.5708;
    for (int i = 0; i < counts.length; i++) {
      final double sweep = (counts[i] / total) * 6.28318;
      canvas.drawArc(
        arcRect,
        start + 0.03,
        (sweep - 0.06).clamp(0.05, 6.28318),
        false,
        Paint()
          ..color = colors[i % colors.length]
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 11,
      );
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter oldDelegate) =>
      oldDelegate.counts != counts;
}

class _SupplyCard extends ConsumerWidget {
  const _SupplyCard({required this.item});

  final SupplyItem item;

  static String _categoryIcon(String category) {
    switch (category) {
      case 'food':
      case 'treat':
        return PetIconAssets.feeding;
      case 'med':
      case 'medicine':
        return PetIconAssets.medication;
      case 'litter':
        return PetIconAssets.litterClean;
      default:
        return PetIconAssets.purchase;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Color tone = _toneColor(item.forecast.state);
    final double ratio = item.forecast.remainingRatio ?? 0;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCardLg),
        border: item.isAlert
            ? Border.all(color: tone.withValues(alpha: 0.35))
            : null,
        boxShadow: T.softShadow,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              PetIcon(_categoryIcon(item.category), size: 30),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  item.name,
                  style: const TextStyle(
                    fontSize: T.body,
                    fontWeight: FontWeight.w700,
                    color: T.ink,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: tone.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(T.rPill),
                ),
                child: Text(
                  item.stateLabel,
                  style: TextStyle(
                    fontSize: T.caption,
                    color: tone,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            '${item.petName} · ${item.categoryLabel} · ${item.amountText}',
            style: const TextStyle(fontSize: T.bodyS, color: T.ink2, height: 1.5),
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 5,
              backgroundColor: T.hairline,
              valueColor: AlwaysStoppedAnimation<Color>(tone),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  item.forecast.note ?? item.usageText,
                  style: TextStyle(
                    fontSize: T.bodyS,
                    color: item.isAlert ? tone : T.ink2,
                    fontWeight: item.isAlert
                        ? FontWeight.w500
                        : FontWeight.w400,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => _openActions(context, ref),
                style: TextButton.styleFrom(
                  foregroundColor: T.brandInk,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  // 同喂食页：padded 撑命中区不撑视觉（A11Y-03）。
                  minimumSize: const Size(0, 48),
                ),
                child: const Text('管理', style: TextStyle(fontSize: T.bodyS)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _openActions(BuildContext context, WidgetRef ref) async {
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      backgroundColor: T.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (BuildContext ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      item.name,
                      style: const TextStyle(
                        fontSize: T.h3,
                        fontWeight: FontWeight.w600,
                        color: T.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      item.expireText.isEmpty
                          ? item.usageText
                          : '${item.usageText} · ${item.expireText}',
                      style: const TextStyle(fontSize: T.bodyS, color: T.ink3Text),
                    ),
                  ],
                ),
              ),
              ListTile(
                leading: const PetIcon(PetIconAssets.purchase, size: 26),
                title: const Text('补货了', style: TextStyle(fontSize: T.body)),
                subtitle: const Text(
                  '加上这次买的量，并记一条进货',
                  style: TextStyle(fontSize: T.bodyS, color: T.ink3Text),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _openRestockDialog(context, ref);
                },
              ),
              ListTile(
                leading: const PetIcon(PetIconAssets.uiMinus, size: 26),
                title: const Text('记用掉一些', style: TextStyle(fontSize: T.body)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _openConsumeDialog(context, ref);
                },
              ),
              ListTile(
                leading: const PetIcon(PetIconAssets.uiEdit, size: 26),
                title: const Text('改数量与用量', style: TextStyle(fontSize: T.body)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _openEditSheet(context, ref);
                },
              ),
              ListTile(
                leading: const PetIcon(PetIconAssets.uiDelete, size: 26),
                title: Text(
                  '删除这条',
                  style: TextStyle(fontSize: T.body, color: T.danger),
                ),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  final bool? ok = await showDialog<bool>(
                    context: context,
                    builder: (BuildContext d) => AlertDialog(
                      title: const Text('删除这条用品？'),
                      content: const Text('删掉后这里不再显示。这条记录不会真的消失，导出的备份里还能找到。'),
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
                  if (ok != true) return;
                  await ref
                      .read(suppliesRepositoryProvider)
                      .deleteSupply(item.id);
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  Future<void> _openRestockDialog(BuildContext context, WidgetRef ref) async {
    final double? added = await showDialog<double>(
      context: context,
      // 点遮罩 = 静默关掉对话框，刚敲的数字就没了。和 PopScope 一起两条路都堵。
      barrierDismissible: false,
      builder: (BuildContext d) => _NumberDialog(
        title: '补货',
        labelText: '这次买了多少 ${item.unitName}',
        hintText: '例如 500',
        note: '会加到剩余量上，并记一条进货记录。',
      ),
    );
    if (added == null) return;
    await ref
        .read(suppliesRepositoryProvider)
        .restock(item: item, addedUnits: added);
  }

  Future<void> _openConsumeDialog(BuildContext context, WidgetRef ref) async {
    final double? used = await showDialog<double>(
      context: context,
      // 点遮罩 = 静默关掉对话框，刚敲的数字就没了。和 PopScope 一起两条路都堵。
      barrierDismissible: false,
      builder: (BuildContext d) => _NumberDialog(
        title: '用掉一些',
        labelText: '用掉多少 ${item.unitName}',
        hintText: '例如 30',
      ),
    );
    if (used == null) return;
    await ref.read(suppliesRepositoryProvider).consume(item, used);
  }

  Future<void> _openEditSheet(BuildContext context, WidgetRef ref) async {
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      // 这层是填表面板：点遮罩 / 下滑都会静默关掉、丢输入，只能走显式关闭。
      isDismissible: true,
      enableDrag: false,
      backgroundColor: T.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (BuildContext ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: _SupplyForm(petId: item.petId, existing: item),
      ),
    );
  }
}

/// 新增 / 编辑表单。新增时先选宠物，编辑时宠物固定。
class _SupplyForm extends ConsumerStatefulWidget {
  const _SupplyForm({required this.petId, this.existing});

  final String petId;
  final SupplyItem? existing;

  @override
  ConsumerState<_SupplyForm> createState() => _SupplyFormState();
}

class _SupplyFormState extends ConsumerState<_SupplyForm> {
  late final TextEditingController _name;
  late final TextEditingController _total;
  late final TextEditingController _remaining;
  late final TextEditingController _usage;
  late final TextEditingController _unit;
  late String _category;
  late String _petId;
  DateTime? _expire;
  List<Pet> _pets = const <Pet>[];

  /// 进面板那一刻的字段快照（initState 里立刻取值，不能懒求值）。
  late final String _snapName;
  late final String _snapTotal;
  late final String _snapRemaining;
  late final String _snapUsage;
  late final String _snapUnit;
  late final String _snapCategory;
  late String _snapPetId;
  late final DateTime? _snapExpire;

  bool get _dirty =>
      _name.text != _snapName ||
      _total.text != _snapTotal ||
      _remaining.text != _snapRemaining ||
      _usage.text != _snapUsage ||
      _unit.text != _snapUnit ||
      _category != _snapCategory ||
      _petId != _snapPetId ||
      _expire != _snapExpire;

  Future<void> _requestClose() async {
    if (!_dirty) {
      Navigator.of(context).pop();
      return;
    }
    final bool discard = await confirmDiscard(context);
    if (discard && mounted) Navigator.of(context).pop();
  }

  @override
  void initState() {
    super.initState();
    final SupplyItem? e = widget.existing;
    _name = TextEditingController(text: e?.name ?? '');
    _total = TextEditingController(text: _fmt(e?.totalUnits));
    _remaining = TextEditingController(text: _fmt(e?.remainingUnits));
    _usage = TextEditingController(text: _fmt(e?.usagePerDay));
    _unit = TextEditingController(text: e?.unitName ?? 'g');
    _category = e?.category ?? 'food';
    _petId = widget.petId;
    _expire = e?.expireAt;
    _snapName = _name.text;
    _snapTotal = _total.text;
    _snapRemaining = _remaining.text;
    _snapUsage = _usage.text;
    _snapUnit = _unit.text;
    _snapCategory = _category;
    _snapPetId = _petId;
    _snapExpire = _expire;
    _loadPets();
  }

  static String _fmt(double? v) {
    if (v == null) return '';
    return v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
  }

  Future<void> _loadPets() async {
    final List<Pet> list = await ref.read(suppliesRepositoryProvider).pets();
    if (!mounted) return;
    setState(() {
      _pets = list;
      if (list.isNotEmpty && !list.any((Pet p) => p.id == _petId)) {
        _petId = list.first.id;
        // 加载时的兜底选中不是用户改的，快照跟着走，否则一进面板就判脏。
        _snapPetId = _petId;
      }
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _total.dispose();
    _remaining.dispose();
    _usage.dispose();
    _unit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool isEdit = widget.existing != null;
    return PopScope<Object?>(
      // 系统返回键 / 边缘滑动在路由层先拦下，改成「问一句再走」。
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) return;
        _requestClose();
      },
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      isEdit ? '改数量与用量' : '添加用品',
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
              const Text(
                '总量、剩余、每天用量都填了，才能算出「还够用几天」。',
                style: TextStyle(fontSize: T.caption, color: T.ink3Text, height: 1.5),
              ),
              const SizedBox(height: 14),
              if (!isEdit && _pets.length > 1) ...<Widget>[
                const Text('属于哪只宠物', style: _labelStyle),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (final Pet p in _pets)
                      CreamPillOption(
                        label: p.name,
                        selected: _petId == p.id,
                        compact: true,
                        onTap: () => setState(() => _petId = p.id),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: _name,
                decoration: const InputDecoration(
                  labelText: '名称',
                  hintText: '例如 猫粮 · 渴望六种鱼',
                ),
              ),
              const SizedBox(height: 12),
              const Text('分类', style: _labelStyle),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final MapEntry<String, String> e in const <String, String>{
                    'food': '主食',
                    'litter': '猫砂 / 垫材',
                    'medicine': '药品',
                    'treat': '零食',
                    'care': '护理',
                    'other': '其他',
                  }.entries)
                    CreamPillOption(
                      label: e.value,
                      selected: _category == e.key,
                      compact: true,
                      onTap: () => setState(() => _category = e.key),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _total,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(labelText: '总量'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _remaining,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(labelText: '现在剩'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 96,
                    child: AppDropdown<String>(
                      value: _unit.text.isEmpty
                          ? supplyDefaultUnit(_category)
                          : _unit.text,
                      items: <String, String>{
                        for (final String u in supplyUnitOptions(_category))
                          u: u,
                      },
                      onChanged: (String? v) {
                        if (v != null) {
                          setState(() => _unit.text = v);
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _usage,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: '每天大概用多少（可留空）',
                  hintText: '例如 60',
                  suffixText: _unit.text,
                  helperText: '留空就只能看剩余百分比，算不出天数',
                ),
              ),
              const SizedBox(height: 6),
              _ExpireRow(
                value: _expire,
                onPick: () async {
                  final DateTime now = DateTime.now();
                  final DateTime? picked = await showDatePicker(
                    context: context,
                    initialDate: _expire ?? now.add(const Duration(days: 180)),
                    firstDate: DateTime(now.year - 1),
                    lastDate: DateTime(now.year + 10),
                  );
                  if (picked != null) setState(() => _expire = picked);
                },
                onClear: _expire == null
                    ? null
                    : () => setState(() => _expire = null),
              ),
              const SizedBox(height: 16),
              FilledButton(onPressed: _save, child: Text(isEdit ? '保存' : '添加')),
            ],
          ),
        ),
      ),
    );
  }

  static const TextStyle _labelStyle = TextStyle(
    fontSize: T.bodyS,
    color: T.ink2,
    fontWeight: FontWeight.w500,
  );

  Future<void> _save() async {
    final String name = _name.text.trim();
    if (name.isEmpty) return;
    final double? total = double.tryParse(_total.text.trim());
    final double? remaining = double.tryParse(_remaining.text.trim());
    final double? usage = double.tryParse(_usage.text.trim());
    final String unit = _unit.text.trim().isEmpty ? '份' : _unit.text.trim();
    final SuppliesRepository repo = ref.read(suppliesRepositoryProvider);

    if (widget.existing == null) {
      await repo.addSupply(
        petId: _petId,
        name: name,
        category: _category,
        unitName: unit,
        totalUnits: total,
        remainingUnits: remaining ?? total,
        usagePerDay: usage,
        expireAt: _expire,
      );
    } else {
      await repo.updateSupply(
        id: widget.existing!.id,
        name: name,
        category: _category,
        unitName: unit,
        totalUnits: total,
        remainingUnits: remaining,
        usagePerDay: usage,
        expireAt: _expire,
        clearExpire: _expire == null,
      );
    }
    if (!mounted) return;
    Navigator.of(context).pop();
  }
}

class _ExpireRow extends StatelessWidget {
  const _ExpireRow({required this.value, required this.onPick, this.onClear});

  final DateTime? value;
  final Future<void> Function() onPick;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final String text = value == null
        ? '没设保质期'
        : '保质期至 ${value!.year}-'
              '${value!.month.toString().padLeft(2, '0')}-'
              '${value!.day.toString().padLeft(2, '0')}';
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontSize: T.bodyS, color: T.ink2),
          ),
        ),
        TextButton(
          onPressed: onPick,
          style: TextButton.styleFrom(
            foregroundColor: T.brandInk,
            minimumSize: const Size(0, 32),
          ),
          child: Text(value == null ? '选日期' : '改日期'),
        ),
        if (onClear != null)
          TextButton(
            onPressed: onClear,
            style: TextButton.styleFrom(
              foregroundColor: T.ink3Text,
              minimumSize: const Size(0, 32),
            ),
            child: const Text('清除'),
          ),
      ],
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint({
    required this.title,
    required this.body,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String body;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(36, 0, 36, 64),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 72,
              height: 72,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: T.brandSoft,
                shape: BoxShape.circle,
              ),
              child: const PetIcon(PetIconAssets.purchase, size: 40),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              style: const TextStyle(
                fontSize: T.body,
                fontWeight: FontWeight.w600,
                color: T.ink,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              body,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: T.bodyS, color: T.ink2, height: 1.5),
            ),
            if (actionLabel != null) ...<Widget>[
              const SizedBox(height: 20),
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

Color _toneColor(SupplyState state) {
  switch (state) {
    case SupplyState.expired:

      return T.danger;
    case SupplyState.runningOut:
      return T.danger;
    case SupplyState.low:
      return T.warn;
    case SupplyState.plenty:
      return T.success;
    case SupplyState.unknown:
      return T.ink3Text;
  }
}

Future<void> _openAddSheet(BuildContext context, WidgetRef ref) async {
  final List<Pet> pets = await ref.read(suppliesRepositoryProvider).pets();
  if (pets.isEmpty) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('先在「档案」里建一只宠物')));
    return;
  }
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    // 这层是填表面板：点遮罩 / 下滑都会静默关掉、丢输入，只能走显式关闭。
    isDismissible: true,
    enableDrag: false,
    backgroundColor: T.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (BuildContext ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: _SupplyForm(petId: pets.first.id),
    ),
  );
}
/// 补货记录：这段时间补过什么、补了多少。
Future<void> _openSupplyHistory(BuildContext context, WidgetRef ref) async {
  final List<SupplyHistoryRow> rows =
      await ref.read(suppliesRepositoryProvider).historyAll();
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
              '补货记录',
              style: TextStyle(
                fontSize: T.h3,
                fontWeight: FontWeight.w600,
                color: T.ink,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              rows.isEmpty ? '还没有补货记录' : '最近 ${rows.length} 条',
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
                  final SupplyHistoryRow r = rows[i];
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    child: Row(
                      children: <Widget>[
                        SizedBox(
                          width: 128,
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
                            r.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: T.bodyS,
                              color: T.ink,
                            ),
                          ),
                        ),
                        Text(
                          r.quantityText,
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

/// 「补货 / 用掉一些」共用的数字输入对话框。
///
/// controller 由 State 持有：`await showDialog` 返回时对话框还在播退场动画，
/// 在外面 `dispose()` 会抛 "TextEditingController was used after being disposed"。
/// 顺便把两处的脏判定（快照比对，不是 onChanged 标记）收成一份。
class _NumberDialog extends StatefulWidget {
  const _NumberDialog({
    required this.title,
    required this.labelText,
    required this.hintText,
    this.note,
  });

  final String title;
  final String labelText;
  final String hintText;
  final String? note;

  @override
  State<_NumberDialog> createState() => _NumberDialogState();
}

class _NumberDialogState extends State<_NumberDialog> {
  final TextEditingController _controller = TextEditingController();

  /// 进来就是个空框。改回空 = 没改。
  static const String _initial = '';

  bool get _dirty => _controller.text != _initial;

  Future<void> _requestClose() async {
    if (!_dirty) {
      Navigator.of(context).pop();
      return;
    }
    final bool discard = await confirmDiscard(context);
    if (discard && mounted) Navigator.of(context).pop();
  }

  void _submit() {
    final double? v = double.tryParse(_controller.text.trim());
    if (v == null || v <= 0) return;
    Navigator.of(context).pop(v);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) return;
        _requestClose();
      },
      child: AlertDialog(
        title: Text(widget.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            TextField(
              controller: _controller,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: widget.labelText,
                hintText: widget.hintText,
              ),
            ),
            if (widget.note != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                widget.note!,
                style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
              ),
            ],
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: _requestClose,
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: _submit,
            child: const Text('确认'),
          ),
        ],
      ),
    );
  }
}
