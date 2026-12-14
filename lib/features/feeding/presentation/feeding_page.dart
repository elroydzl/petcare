import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/db/app_database.dart';
import '../../../core/weight_format.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/weight_bar.dart';
import '../../dosing/domain/compute_feeding.dart';
import '../../dosing/domain/compute_freshness.dart';
import '../../dosing/domain/dose_types.dart';
import '../../dosing/domain/feeding_display.dart';
import '../data/feeding_repository.dart';
import '../../reminders/domain/plan_kinds.dart';
import '../../reminders/data/reminder_repository.dart';
import '../../../providers.dart';
import '../../../widgets/app_dropdown.dart';
import '../../../widgets/unsaved_changes_guard.dart';

/// 喂食计划页。
///
/// 三条不可让渡的规则：
/// 1. 永远给区间，不给一个数 —— 同一只猫的活动量每天都在变。
/// 2. 单位由用户选（克 / 千卡），但缺热量密度时不能切到克：切了就是编数字。
/// 3. 异宠不套猫狗能量公式，只给只读参考区间并指向参考卡。
class FeedingPage extends ConsumerWidget {
  const FeedingPage({super.key, required this.petId});

  final String petId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<FeedingView> async = ref.watch(feedingProvider(petId));

    return Scaffold(
      backgroundColor: T.canvas,
      appBar: AppBar(
        title: const Text('喂食计划'),
        actions: <Widget>[
          IconButton(
            tooltip: '加一款粮',
            onPressed: () => _addFood(context, ref),
            icon: const Icon(Icons.restaurant_menu, size: 20),
          ),
        ],
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object e, StackTrace s) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              '喂食计划读取失败\n$e',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: T.bodyS, color: T.danger),
            ),
          ),
        ),
        data: (FeedingView v) => ListView(
          padding: const EdgeInsets.fromLTRB(
            T.pagePadding,
            4,
            T.pagePadding,
            40,
          ),
          children: <Widget>[
            WeightBar(
              weightText: v.grams == null
                  ? ''
                  : formatWeightText(
                      grams: v.grams!,
                      useGram: v.weightIsGram,
                    ),
              measuredAt: null,
              freshness: v.freshness ?? _missingFreshness(),
              onUpdate: () => _editWeight(context, ref, v),
            ),
            const SizedBox(height: T.s3),
            if (!v.hasFormula) _ExoticNotice(pet: v.pet),
            _MainCard(
              view: v,
              onToggle: (FeedUnit u) async {
                await ref.read(feedingRepositoryProvider).setUnit(u);
              },
              onFixCalories: () => _addFood(context, ref),
            ),
            const SizedBox(height: T.s3),
            _EstimateNote(),
            const SizedBox(height: T.s3),
            _FoodList(view: v, onAdd: ({FoodItem? existing}) => _addFood(context, ref, existing: existing)),
            // 卡 f6392016：喂食提醒现在是 `plans` 里 kind='feed' 的一行，
            // 和疫苗 / 驱虫那些计划同一套表，所以入口也该在本页 ——
            // 用户算完今天喂多少，下一句想问的就是「几点提醒我」。
            // 只加这一块，上面的喂食量计算一个字都没动。
            const SizedBox(height: T.s3),
            _FeedReminderSection(petId: petId),
          ],
        ),
      ),
    );
  }


  Future<void> _addFood(
    BuildContext context,
    WidgetRef ref, {
    FoodItem? existing,
  }) async {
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
      builder: (BuildContext ctx) =>
          _FoodFormSheet(existing: existing),
    );
  }

  Future<void> _editWeight(
    BuildContext context,
    WidgetRef ref,
    FeedingView v,
  ) async {
    final bool useGram = v.weightIsGram;
    final double? grams = await showDialog<double>(
      context: context,
      // 遮罩不关掉：点外面走 maybePop → PopScope 拦下 → 走同一套确认框，
      // 不会静默丢输入。这里刻意不写 barrierDismissible: false —— 那样点遮罩
      // 会变成「毫无反应」，用户会以为界面死了。
      builder: (BuildContext ctx) => _FeedingWeightDialog(useGram: useGram),
    );
    if (grams == null) return;
    await ref
        .read(feedingRepositoryProvider)
        .addWeight(petId: petId, grams: grams);
  }
}

/// 喂食页「记录体重」对话框。
///
/// controller 必须由 State 持有：`await showDialog` 返回时对话框还在播退场动画，
/// 在外面 `dispose()` 会抛 "TextEditingController was used after being disposed"。
class _FeedingWeightDialog extends StatefulWidget {
  const _FeedingWeightDialog({required this.useGram});

  final bool useGram;

  @override
  State<_FeedingWeightDialog> createState() => _FeedingWeightDialogState();
}

class _FeedingWeightDialogState extends State<_FeedingWeightDialog> {
  final TextEditingController _controller = TextEditingController();

  /// 空对话框，初始就是空串。改回空 = 没改。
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
    final double? raw = double.tryParse(_controller.text.trim());
    if (raw == null || raw <= 0) return;
    Navigator.of(context).pop(widget.useGram ? raw : raw * 1000);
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
        backgroundColor: T.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(T.rCard),
        ),
        title: Text(
          '记录体重（${widget.useGram ? 'g' : 'kg'}）',
          style: const TextStyle(fontSize: T.h3),
        ),
        content: TextField(
          controller: _controller,
          keyboardType: TextInputType.number,
          autofocus: true,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: widget.useGram ? '如 82' : '如 5.1',
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: _requestClose,
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('feeding-weight-save'),
            onPressed: _submit,
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }
}

class _MainCard extends StatelessWidget {
  const _MainCard({
    required this.view,
    required this.onToggle,
    required this.onFixCalories,
  });

  final FeedingView view;
  final ValueChanged<FeedUnit> onToggle;

  /// 「填上粮食热量」：没有热量密度时唯一能解除限制的动作。
  final VoidCallback onFixCalories;

  @override
  Widget build(BuildContext context) {
    final FeedingDisplay d = view.display;

    if (view.result.isBlocked) {
      return _BlockedCard(result: view.result);
    }

    return Container(
      padding: const EdgeInsets.all(T.s5),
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
            view.food == null ? '每日建议（还没填粮食热量）' : '每日建议（${view.food!.name}）',
            style: const TextStyle(fontSize: T.bodyS, color: T.ink2),
          ),
          const SizedBox(height: 6),
          // 数值大、单位小：单位是量纲不是重点，但少了它数字没有意义。
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: <Widget>[
              Text(
                d.primaryRangeText,
                style: const TextStyle(
                  fontSize: T.metricL,
                  height: 1.1,
                  fontWeight: FontWeight.w700,
                  color: T.ink,
                  fontFeatures: T.tabular,
                ),
              ),
              const SizedBox(width: 4),
              Text(
                d.primaryLabel,
                style: const TextStyle(
                  fontSize: T.bodyS,
                  color: T.ink2,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            d.secondaryRangeText == null
                ? '${_factorLabel(view)} 计算'
                : '约 ${d.secondaryRangeText} · ${_factorLabel(view)} 计算',
            style: const TextStyle(
              fontSize: T.bodyS,
              height: 1.5,
              color: T.ink2,
            ),
          ),
          const SizedBox(height: 12),
          _UnitSwitch(unit: d.unit, enabled: d.toggleEnabled, onTap: onToggle),
          if (d.hint != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              d.hint!,
              style: const TextStyle(
                fontSize: T.caption,
                color: T.ink2,
                height: 1.4,
              ),
            ),
          ],
          // 没有热量密度时，「按克喂」这条路是堵住的。光提示一句
          // 「先填热量」等于把找路的事丢回给用户 —— 这里直接给入口。
          if (!d.toggleEnabled &&
              view.result.blockReason ==
                  FeedingBlockReason.noCalorieDensity) ...<Widget>[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                onPressed: onFixCalories,
                icon: const Icon(Icons.local_dining_outlined, size: 18),
                label: const Text('填上粮食热量'),
                style: FilledButton.styleFrom(
                  backgroundColor: T.brandSoft,
                  // 原为 T.brandPressed：压在 brandSoft 上只有 2.25:1，
                  // 连 WCAG 1.4.11 的 3:1 都不到。这是「没填热量时唯一的
                  // 出路」按钮，弱化字色等于把入口藏起来。
                  // 换 T.onSemantic 后 13.95:1，底色与语义不变。
                  foregroundColor: T.onSemantic,
                  minimumSize: const Size(64, 44),
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          const Divider(height: 1, color: T.hairline),
          const SizedBox(height: 12),
          _kv('分 2 餐，每餐', _perMealText(d)),
          const SizedBox(height: 8),
          _kv(
            '零食上限（总热量 10%）',
            view.result.treatMaxKcal == null
                ? '—'
                : '≤ ${view.result.treatMaxKcal!.toStringAsFixed(0)} kcal',
          ),
          const SizedBox(height: 12),
          _FormulaBox(view: view),
        ],
      ),
    );
  }

  String _factorLabel(FeedingView v) {
    final String s = switch (v.stage) {
      LifeStage.kittenPuppyUnder4M => '幼年',
      LifeStage.juniorUnder12M => '成长中',
      LifeStage.senior => '老年',
      LifeStage.adult => '成年',
    };
    final String a = switch (v.activity) {
      ActivityLevel.neutered => '已绝育',
      ActivityLevel.intact => '未绝育',
      ActivityLevel.proneToGain => '易胖',
      ActivityLevel.weightLoss => '减重',
      ActivityLevel.working => '高活动',
    };
    return '$s·$a';
  }

  Widget _kv(String k, String v) {
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            k,
            style: const TextStyle(fontSize: T.bodyS, color: T.ink2),
          ),
        ),
        Text(
          v,
          style: const TextStyle(
            fontSize: T.body,
            fontWeight: FontWeight.w600,
            color: T.ink,
            fontFeatures: T.tabular,
          ),
        ),
      ],
    );
  }
}

class _UnitSwitch extends StatelessWidget {
  const _UnitSwitch({
    required this.unit,
    required this.enabled,
    required this.onTap,
  });

  final FeedUnit unit;
  final bool enabled;
  final ValueChanged<FeedUnit> onTap;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        const Text(
          '显示',
          style: TextStyle(fontSize: T.bodyS, color: T.ink2),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: T.surfaceAlt,
            borderRadius: BorderRadius.circular(T.rPill),
            border: Border.all(color: T.hairline),
          ),
          child: Row(
            children: <Widget>[
              _seg('克 g', FeedUnit.gram),
              _seg('千卡', FeedUnit.kcal),
            ],
          ),
        ),
        const SizedBox(width: 8),
        if (!enabled)
          const Expanded(
            child: Text(
              '缺热量密度，暂时只能按千卡',
              style: TextStyle(fontSize: T.caption, color: T.warn),
            ),
          ),
      ],
    );
  }

  Widget _seg(String label, FeedUnit value) {
    final bool on = unit == value;
    // 禁用时真的不接点击：之前是一个点了没反应的按钮，
    // 用户只会觉得「坏了」，不会去看旁边那行小字。
    return GestureDetector(
      onTap: enabled ? () => onTap(value) : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: on ? T.brandSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(T.rPill),
          border: Border.all(color: on ? T.brand : Colors.transparent),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: T.bodyS,
            color: !enabled
                ? T.ink3Text
                : (on ? T.brandInk : T.ink2),
            fontWeight: on ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}

class _FormulaBox extends StatelessWidget {
  const _FormulaBox({required this.view});
  final FeedingView view;

  @override
  Widget build(BuildContext context) {
    final FeedingResult r = view.result;
    if (!r.hasKcal) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: T.surfaceAlt,
        borderRadius: BorderRadius.circular(T.rInput),
        border: Border.all(color: T.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'RER = 70 × ${formatKilogramNumber(view.grams!)}^0.75 = ${(r.restingEnergyKcal ?? 0).toStringAsFixed(0)} kcal',
            style: const TextStyle(
              fontSize: T.caption + 1,
              height: 1.7,
              color: T.ink2,
              fontFeatures: T.tabular,
            ),
          ),
          Text(
            'DER = ${(r.restingEnergyKcal ?? 0).toStringAsFixed(0)} × ${(r.factor ?? 1).toStringAsFixed(1)} = ${(r.dailyEnergyKcal ?? 0).toStringAsFixed(0)} kcal',
            style: const TextStyle(
              fontSize: T.caption + 1,
              height: 1.7,
              color: T.ink2,
              fontFeatures: T.tabular,
            ),
          ),
          if (r.hasGrams)
            Text(
              '按 ${(view.food?.kcalPer100g ?? 0).toStringAsFixed(0)} kcal/100g → '
              '${r.gramsLow!.toStringAsFixed(1)} g，取 ±10% 区间',
              style: const TextStyle(
                fontSize: T.caption + 1,
                height: 1.7,
                color: T.ink2,
                fontFeatures: T.tabular,
              ),
            ),
        ],
      ),
    );
  }
}

class _BlockedCard extends StatelessWidget {
  const _BlockedCard({required this.result});
  final FeedingResult result;

  @override
  Widget build(BuildContext context) {
    // weightNotUsable 与 invalidInput 在喂食场景里都是"体重还不够用"：
    // 领域层对 weightG<=0 判 invalidInput，这里不该因此说成"异宠不走公式"。
    final bool noWeight =
        result.blockReason == FeedingBlockReason.weightNotUsable ||
        result.blockReason == FeedingBlockReason.invalidInput;
    return Container(
      padding: const EdgeInsets.all(T.s5),
      decoration: BoxDecoration(
        color: const Color(0xFFFBF0DF),
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: const Color(0xFFEBCF9E)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            noWeight ? '先称一次体重，才能算喂食量' : '这款宠物不走猫狗能量公式',
            style: const TextStyle(
              fontSize: T.h3,
              fontWeight: FontWeight.w600,
              color: T.ink,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            noWeight
                ? '能量需求随体重变化，没有体重就没有起点。称一次就能出区间，误差 ±10%。'
                : result.note ?? '异宠物种的代谢与猫狗差异很大，套公式会算错。请按参考卡或兽医建议。',
            style: const TextStyle(
              fontSize: T.bodyS,
              height: 1.6,
              color: T.ink2,
            ),
          ),
        ],
      ),
    );
  }
}

class _ExoticNotice extends StatelessWidget {
  const _ExoticNotice({required this.pet});
  final Pet pet;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: T.s3),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: T.brandSoft,
        borderRadius: BorderRadius.circular(T.rCard),
      ),
      child: const Text(
        '异宠不吃「每日 X 克」这套算法。下面给的是公开参考区间，'
        '具体份量按物种参考卡与兽医建议来。',
        style: TextStyle(fontSize: T.bodyS, height: 1.6, color: T.brandInk),
      ),
    );
  }
}

class _EstimateNote extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFEDF4F2),
        borderRadius: BorderRadius.circular(T.rCard),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('⚖️', style: TextStyle(fontSize: T.h3)),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              '这是起始估算，不是处方。喂 2 周后按体重变化调整：'
              '体重上升就减 10%，下降就加 10%。体况评分比克数更重要。',
              style: TextStyle(fontSize: T.bodyS, height: 1.6, color: T.ink2),
            ),
          ),
        ],
      ),
    );
  }
}

/// 粮食列表：所有粮都列出来（不只是当前在喂的那款）。
/// 每款能勾选「在喂」、看历史、编辑、删除。
class _FoodList extends ConsumerWidget {
  const _FoodList({required this.view, required this.onAdd});

  final FeedingView view;
  final Future<void> Function({FoodItem? existing}) onAdd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final FeedingRepository repo = ref.read(feedingRepositoryProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const SizedBox(height: 16),
        Row(
          children: <Widget>[
            const Text(
              '粮食',
              style: TextStyle(
                fontSize: T.h3,
                fontWeight: FontWeight.w600,
                color: T.ink,
              ),
            ),
            const Spacer(),
            if (view.foods.isNotEmpty)
              Text(
                '勾上的才参与换算',
                style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (view.foods.isEmpty)
          Container(
            padding: const EdgeInsets.all(T.s4),
            decoration: BoxDecoration(
              color: T.surface,
              borderRadius: BorderRadius.circular(T.rCard),
              border: Border.all(color: T.hairline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Text(
                  '还没添过粮',
                  style: TextStyle(
                    fontSize: T.body,
                    fontWeight: FontWeight.w500,
                    color: T.ink,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  '填一次包装上的热量，之后按克还是按千卡都能直接看，不用自己算。',
                  style: TextStyle(fontSize: T.bodyS, color: T.ink2, height: 1.5),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => onAdd(),
                    child: const Text('添加第一款粮'),
                  ),
                ),
              ],
            ),
          )
        else
          for (final FoodItem f in view.foods) ...<Widget>[
            _FoodTile(
              food: f,
              selected: view.food?.id == f.id,
              onToggle: (bool v) => repo.setFoodActive(f.id, v),
              onHistory: () => _openFoodHistory(context, ref, f),
              onEdit: () => onAdd(existing: f),
              onDelete: () => _confirmDeleteFood(context, ref, f),
            ),
            const SizedBox(height: 10),
          ],
        if (view.foods.isNotEmpty)
          _DashedAdd(label: '再加一款粮', onTap: () => onAdd()),
      ],
    );
  }

  Future<void> _confirmDeleteFood(
    BuildContext context,
    WidgetRef ref,
    FoodItem food,
  ) async {
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('删除这款粮？'),
        content: Text(
          '「${food.name}」会从列表里消失。已经用它记过的喂食记录不会删掉，'
          '在历史喂食里还查得到。以后再建一份同样名字和热量的粮，也是新的一条。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('不删'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: T.danger),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (yes == true) {
      await ref.read(feedingRepositoryProvider).deleteFood(food.id);
    }
  }
}

class _FoodTile extends StatelessWidget {
  const _FoodTile({
    required this.food,
    required this.selected,
    required this.onToggle,
    required this.onHistory,
    required this.onEdit,
    required this.onDelete,
  });

  final FoodItem food;
  final bool selected;
  final ValueChanged<bool> onToggle;
  final VoidCallback onHistory;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final double kcal = food.kcalPer100g ?? 0;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(
          color: selected ? T.brand.withValues(alpha: 0.5) : T.hairline,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              // 48×48 是 Material 3 的可点下限；里面那个 18dp 的勾还是
              // 原来那么大，长出来的只是命中区（A11Y-03）。
              // 原来这里是 SizedBox(32×32) + shrinkWrap，把命中区压到 32。
              SizedBox(
                width: 48,
                height: 48,
                child: Checkbox(
                  value: food.isActive,
                  onChanged: (bool? v) => onToggle(v ?? false),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      food.name,
                      // 粮名是卡片标题，1.3 下允许换两行（ADAPT-02）。
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: T.body,
                        fontWeight: FontWeight.w500,
                        color: T.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${_catLabel(food.category)} · ${kcal.toStringAsFixed(0)} kcal/100g',
                      style: const TextStyle(fontSize: T.bodyS, color: T.ink2),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Row(
            children: <Widget>[
              _MiniAction(label: '历史喂食', onTap: onHistory),
              _MiniAction(label: '编辑', onTap: onEdit),
              _MiniAction(label: '删除', onTap: onDelete, danger: true),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniAction extends StatelessWidget {
  const _MiniAction({
    required this.label,
    required this.onTap,
    this.danger = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: danger ? T.danger : T.brandInk,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        // 34 → 48：padded 只把命中区撑到 48，画出来的仍是文字本身，
        // 所以「历史喂食 / 编辑 / 删除」看着没变，手指好点了（A11Y-03）。
        minimumSize: const Size(0, 48),
        textStyle: const TextStyle(fontSize: T.bodyS),
      ),
      child: Text(label),
    );
  }
}

class _DashedAdd extends StatelessWidget {
  const _DashedAdd({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(T.rCard),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(T.rCard),
          border: Border.all(color: T.brand.withValues(alpha: 0.45)),
          color: T.brandSoft.withValues(alpha: 0.35),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            const Icon(Icons.add, size: 16, color: T.brandInk),
            const SizedBox(width: 6),
            Text(
              label,
              style: const TextStyle(
                fontSize: T.bodyS,
                fontWeight: FontWeight.w500,
                color: T.brandInk,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 「喂食提醒」区。
///
/// 卡 f6392016（方案 C2(b)）：喂食提醒不再走独立的 `feeding_plans` 表，
/// 而是 `plans` 里 `kind = 'feed'` 的一行 —— 和疫苗 / 驱虫 / 护理同一套表、
/// 同一个到点机制、同一份通知重排链路。本区只是它的读写入口：
/// 读走 `reminderProvider`（仓储层已按 deleted_at / enabled 过滤），
/// 写走 `ReminderRepository.createPlan` / `deletePlan`，不自己碰 DB。
///
/// 只列本宠物的喂食提醒：`reminderProvider` 是全 App 共享的，
/// 其它宠物的疫苗、驱虫混进来就变成第二个提醒页了。
class _FeedReminderSection extends ConsumerWidget {
  const _FeedReminderSection({required this.petId});

  final String petId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<ReminderView> async = ref.watch(reminderProvider);
    final ReminderView? view = async.asData?.value;
    final List<ReminderItem> items = view == null
        ? const <ReminderItem>[]
        : view.items
              .where(
                (ReminderItem i) =>
                    i.petId == petId && i.kind == PlanKind.feed,
              )
              .toList(growable: false);
    final DateTime now = view?.now ?? DateTime.now();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const SizedBox(height: 16),
        Row(
          children: <Widget>[
            const Text(
              '喂食提醒',
              style: TextStyle(
                fontSize: T.h3,
                fontWeight: FontWeight.w600,
                color: T.ink,
              ),
            ),
            const Spacer(),
            if (items.isNotEmpty)
              const Text(
                '到点会在通知栏提醒',
                style: TextStyle(fontSize: T.caption, color: T.ink3Text),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (items.isEmpty)
          Container(
            padding: const EdgeInsets.all(T.s4),
            decoration: BoxDecoration(
              color: T.surface,
              borderRadius: BorderRadius.circular(T.rCard),
              border: Border.all(color: T.hairline),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '还没排喂食时间',
                  style: TextStyle(
                    fontSize: T.body,
                    fontWeight: FontWeight.w500,
                    color: T.ink,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  '上面算的是「一天喂多少」，这里排的是「几点提醒你」。'
                  '两件事分开：算错了不影响提醒，改提醒也不动配方。',
                  style: TextStyle(fontSize: T.bodyS, color: T.ink2, height: 1.5),
                ),
              ],
            ),
          )
        else
          for (final ReminderItem i in items) ...<Widget>[
            _FeedReminderTile(
              item: i,
              now: now,
              onDelete: () => _confirmDelete(context, ref, i),
            ),
            const SizedBox(height: 10),
          ],
        const SizedBox(height: 2),
        _DashedAdd(
          label: '加一条喂食提醒',
          onTap: () => _openEditor(context, ref),
        ),
      ],
    );
  }

  Future<void> _openEditor(BuildContext context, WidgetRef ref) async {
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      // 同「加一款粮」：这是填表面板，点遮罩 / 下滑会静默丢输入。
      isDismissible: true,
      enableDrag: false,
      backgroundColor: T.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (BuildContext ctx) => _FeedReminderSheet(petId: petId),
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    ReminderItem item,
  ) async {
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('删掉这条喂食提醒？'),
        content: const Text(
          '只是不再提醒，上面算出来的喂食量不受影响。'
          '以后想提醒重新加一条就行。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('不删'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: T.danger),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (yes != true) return;
    await ref.read(reminderRepositoryProvider).deletePlan(item.planId);
  }
}

/// 一条喂食提醒。只显示「几点 · 多久一次」，不做任何计算。
class _FeedReminderTile extends StatelessWidget {
  const _FeedReminderTile({
    required this.item,
    required this.now,
    required this.onDelete,
  });

  final ReminderItem item;
  final DateTime now;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final String time =
        '${item.dueAt.hour.toString().padLeft(2, '0')}:'
        '${item.dueAt.minute.toString().padLeft(2, '0')}';
    final String when = item.labelFor(now);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 6, 4),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(
          color: item.isOverdueFor(now) ? T.warn : T.hairline,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(
                Icons.notifications_active_outlined,
                size: 18,
                color: T.brandInk,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '$time · ${item.repeatLabel}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: T.body,
                    fontWeight: FontWeight.w500,
                    color: T.ink,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Padding(
            padding: const EdgeInsets.only(left: 26),
            child: Text(
              when,
              style: TextStyle(
                fontSize: T.bodyS,
                color: item.isOverdueFor(now) ? T.warn : T.ink2,
              ),
            ),
          ),
          Row(
            children: <Widget>[
              _MiniAction(label: '删除', onTap: onDelete, danger: true),
            ],
          ),
        ],
      ),
    );
  }
}

/// 新建一条喂食提醒。
///
/// 只问两件事：几点、多久一次。`feed` 计划的 `next_due_at` 就是「下一餐时间」，
/// 重复规则决定之后怎么推（和疫苗 / 驱虫完全同一套 expandRule）。
/// 标题固定「喂食」—— 通知栏里显示的是「宠物名 · 该吃饭了」，
/// 这里的标题只用于计划列表，不需要用户再起一个名字。
class _FeedReminderSheet extends ConsumerStatefulWidget {
  const _FeedReminderSheet({required this.petId});

  final String petId;

  @override
  ConsumerState<_FeedReminderSheet> createState() => _FeedReminderSheetState();
}

class _FeedReminderSheetState extends ConsumerState<_FeedReminderSheet> {
  DateTime _due = _defaultDue();
  String _repeat = 'daily';
  bool _saving = false;

  /// 默认「下一个整点」：早上打开多半是想排今天剩下的那顿，
  /// 直接给过去的时间会立刻算成逾期（连击 +1 是给「真的没喂」准备的）。
  static DateTime _defaultDue() {
    final DateTime now = DateTime.now();
    final DateTime next = DateTime(
      now.year,
      now.month,
      now.day,
      now.hour,
    ).add(const Duration(hours: 1));
    return next.isBefore(now) ? next.add(const Duration(days: 1)) : next;
  }

  /// 喂食提醒的重复规则：不吃「每 30 天」那种，只留一天几次到一周几次。
  static const Map<String, String> _repeats = <String, String>{
    'once': '只这一次',
    'daily': '每天',
    'weekly:1,2,3,4,5,6,7': '每天（工作日+周末）',
    'every:12h': '每 12 小时',
    'every:8h': '每 8 小时',
    'every:6h': '每 6 小时',
  };

  final ValueNotifier<bool> _dirty = ValueNotifier<bool>(false);
  late String _baseline;

  String _snapshot() => <String>[
    '${_due.millisecondsSinceEpoch}',
    _repeat,
  ].join('\u0000');

  void _edit(VoidCallback fn) {
    setState(fn);
    final bool next = _snapshot() != _baseline;
    if (next != _dirty.value) _dirty.value = next;
  }

  @override
  void initState() {
    super.initState();
    _baseline = _snapshot();
  }

  @override
  void dispose() {
    _dirty.dispose();
    super.dispose();
  }

  Future<void> _requestClose() async {
    if (!_dirty.value) {
      Navigator.of(context).pop();
      return;
    }
    final bool leave = await confirmDiscard(context);
    if (!leave || !mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _pickTime() async {
    final TimeOfDay? t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _due.hour, minute: _due.minute),
    );
    if (t == null || !mounted) return;
    _edit(() {
      _due = DateTime(_due.year, _due.month, _due.day, t.hour, t.minute);
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final ReminderRepository repo = ref.read(reminderRepositoryProvider);
    try {
      await repo.createPlan(
        petId: widget.petId,
        kind: PlanKind.feed,
        title: PlanKind.feedTitle,
        dueAt: _due,
        repeatRule: _repeat,
      );
      if (!mounted) return;
      _dirty.value = false;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已排喂食提醒：${_due.hour.toString().padLeft(2, '0')}:'
            '${_due.minute.toString().padLeft(2, '0')}',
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

  @override
  Widget build(BuildContext context) {
    final String time =
        '${_due.hour.toString().padLeft(2, '0')}:'
        '${_due.minute.toString().padLeft(2, '0')}';
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) return;
        _requestClose();
      },
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const Expanded(
                      child: Text(
                        '加一条喂食提醒',
                        style: TextStyle(
                          fontSize: T.h3,
                          fontWeight: FontWeight.w600,
                          color: T.ink,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _requestClose,
                      child: const Text('取消'),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                const Text(
                  '提醒只管「几点叫你」。喂多少、配比多少还在上面那份计算里，'
                  '改了配方不会动这里的提醒。',
                  style: TextStyle(
                    fontSize: T.bodyS,
                    color: T.ink2,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  '几点',
                  style: TextStyle(fontSize: T.bodyS, color: T.ink2),
                ),
                const SizedBox(height: 6),
                InkWell(
                  borderRadius: BorderRadius.circular(T.rInput),
                  onTap: _pickTime,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 15,
                    ),
                    decoration: BoxDecoration(
                      color: T.surface,
                      borderRadius: BorderRadius.circular(T.rInput),
                      border: Border.all(color: T.hairline),
                    ),
                    child: Row(
                      children: <Widget>[
                        Text(
                          time,
                          style: const TextStyle(
                            fontSize: T.body,
                            color: T.ink,
                          ),
                        ),
                        const Spacer(),
                        const Text(
                          '点一下改时间',
                          style: TextStyle(fontSize: T.caption, color: T.ink3Text),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  '多久一次',
                  style: TextStyle(fontSize: T.bodyS, color: T.ink2),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (final MapEntry<String, String> e in _repeats.entries)
                      ChoiceChip(
                        label: Text(e.value),
                        selected: _repeat == e.key,
                        onSelected: (_) => _edit(() => _repeat = e.key),
                        backgroundColor: T.surface,
                        side: BorderSide(
                          color: _repeat == e.key ? T.brandInk : T.hairline,
                        ),
                        labelStyle: TextStyle(
                          fontSize: T.bodyS,
                          color: _repeat == e.key ? T.brandInk : T.ink2,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    key: const ValueKey('feeding-reminder-save'),
                    onPressed: _saving ? null : _save,
                    child: Text(_saving ? '保存中…' : '保存提醒'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 历史喂食：这款粮从第一次喂到现在的记录。
Future<void> _openFoodHistory(
  BuildContext context,
  WidgetRef ref,
  FoodItem food,
) async {
  await showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    backgroundColor: T.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (BuildContext ctx) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '${food.name} · 历史喂食',
                style: const TextStyle(
                  fontSize: T.h3,
                  fontWeight: FontWeight.w600,
                  color: T.ink,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                '只记你在这里记过的量，不猜。',
                style: TextStyle(fontSize: T.bodyS, color: T.ink3Text),
              ),
              const SizedBox(height: 14),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 380),
                child: FutureBuilder<List<FoodLogEntry>>(
                  future: ref
                      .read(feedingRepositoryProvider)
                      .foodHistory(food.id),
                  builder:
                      (
                        BuildContext c,
                        AsyncSnapshot<List<FoodLogEntry>> snap,
                      ) {
                        if (!snap.hasData) {
                          return const Padding(
                            padding: EdgeInsets.symmetric(vertical: 24),
                            child: Center(child: Text('读记录中…')),
                          );
                        }
                        final List<FoodLogEntry> rows = snap.data!;
                        if (rows.isEmpty) {
                          return const Padding(
                            padding: EdgeInsets.symmetric(vertical: 24),
                            child: Center(
                              child: Text(
                                '还没用这款粮喂过',
                                style: TextStyle(color: T.ink3Text),
                              ),
                            ),
                          );
                        }
                        return ListView.separated(
                          shrinkWrap: true,
                          itemCount: rows.length,
                          separatorBuilder: (_, _) =>
                              const Divider(height: 1, color: T.hairline),
                          itemBuilder: (BuildContext c, int i) {
                            final FoodLogEntry e = rows[i];
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 11),
                              child: Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Text(
                                      e.dateText,
                                      style: const TextStyle(
                                        fontSize: T.bodyS,
                                        color: T.ink2,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    e.gramsText,
                                    style: const TextStyle(
                                      fontSize: T.body,
                                      fontWeight: FontWeight.w500,
                                      color: T.ink,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        );
                      },
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
String _catLabel(String? category) {
  switch (category) {
    case 'dry':
      return '干粮';
    case 'wet':
      return '湿粮/罐头';
    case 'treat':
      return '零食';
    case 'milk':
      return '奶';
    default:
      return '其他';
  }
}

/// 没有体重记录时的占位新鲜度：UI 层用它渲染"还没称过"。
/// 领域层不需要为此多一个枚举值。
FreshnessResult _missingFreshness() => const FreshnessResult(
  state: WeightFreshness.missing,
  ageDays: null,
  thresholds: FreshnessThresholds.catDog,
  hint: '还没有体重记录',
);

/// 「26–32 g」/「124–148 kcal」—— 每餐文案跟主单位走。
String _perMealText(FeedingDisplay d) {
  if (d.perMealLow == null || d.perMealHigh == null) return '—';
  final String unit =
      d.perMealUnitLabel ?? (d.unit == FeedUnit.gram ? 'g' : 'kcal');
  String f(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
  return '${f(d.perMealLow!)}–${f(d.perMealHigh!)} $unit';
}

/// 新增 / 编辑一款粮。
///
/// 热量写成两个框：左边数字，右边「每多少克」。包装上印的是
/// 「ME 4120 kcal/kg」就填 4120 / 1000，印「412 kcal/100g」就填 412 / 100。
/// 统一换算成 kcal/100g 存库，界面上直接回显换算结果，用户能自己对一眼。
class _FoodFormSheet extends ConsumerStatefulWidget {
  const _FoodFormSheet({this.existing});

  final FoodItem? existing;

  @override
  ConsumerState<_FoodFormSheet> createState() => _FoodFormSheetState();
}

class _FoodFormSheetState extends ConsumerState<_FoodFormSheet> {
  late final TextEditingController _name;
  late final TextEditingController _kcal;
  late final TextEditingController _perGrams;
  late String _category;
  String? _error;
  bool _saving = false;

  /// 进面板那一刻的字段快照。判脏只拿当前值和它比 ——
  /// 不用 onChanged 打过的标记，否则「打了又删回去」会被当成改过。
  late final String _snapName;
  late final String _snapKcal;
  late final String _snapPerGrams;
  late final String _snapCategory;

  bool get _dirty =>
      _name.text != _snapName ||
      _kcal.text != _snapKcal ||
      _perGrams.text != _snapPerGrams ||
      _category != _snapCategory;

  /// 关闭请求的统一入口：没改直接退，改了先问。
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
    final FoodItem? e = widget.existing;
    _name = TextEditingController(text: e?.name ?? '');
    _category = e?.category ?? 'dry';
    final double? k = e?.kcalPer100g;
    // 回填时右侧分母固定是 100 g，所以左边就要填「每 100 g 多少 kcal」本身。
    // 曾经写成 (k * 100)，编辑一款 412 kcal/100g 的粮会显示成 41200，
    // 用户不改直接点保存就会把热量放大 100 倍 —— 集成测试 F3 抓到过。
    _kcal = TextEditingController(
      text: k == null
          ? ''
          : (k == k.roundToDouble()
              ? k.toStringAsFixed(0)
              : k.toStringAsFixed(1)),
    );
    _perGrams = TextEditingController(text: '100');

    _snapName = _name.text;
    _snapKcal = _kcal.text;
    _snapPerGrams = _perGrams.text;
    _snapCategory = _category;
  }

  @override
  void dispose() {
    _name.dispose();
    _kcal.dispose();
    _perGrams.dispose();
    super.dispose();
  }

  double? get _kcalPer100g {
    final double? k = double.tryParse(_kcal.text.trim());
    final double? g = double.tryParse(_perGrams.text.trim());
    if (k == null || g == null || k <= 0 || g <= 0) return null;
    return k / g * 100;
  }

  Future<void> _save() async {
    final String name = _name.text.trim();
    final double? kcal = _kcalPer100g;
    if (name.isEmpty) {
      setState(() => _error = '给它起个名字，以后喂食记录才对得上');
      return;
    }
    if (kcal == null) {
      setState(() => _error = '热量要填两个数：多少 kcal、对应多少克');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final FeedingRepository repo = ref.read(feedingRepositoryProvider);
    final FoodItem? e = widget.existing;
    if (e == null) {
      await repo.addFood(name: name, category: _category, kcalPer100g: kcal);
      // 用户是冲着「按克喂」才来填热量的（界面上那个按钮就叫这个），
      // 填完顺手切回克，别再让他自己去找切换按钮。
      await repo.setUnit(FeedUnit.gram);
    } else {
      await repo.updateFood(
        id: e.id,
        name: name,
        category: _category,
        kcalPer100g: kcal,
      );
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final double? kcal = _kcalPer100g;
    return PopScope<Object?>(
      // 系统返回键 / 边缘滑动在路由层先拦下，改成「问一句再走」。
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) return;
        _requestClose();
      },
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        widget.existing == null ? '加一款粮' : '改这款粮',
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
                  '热量照着包装背面抄。你只喂这一款的话，克数就靠它换算。',
                  style: TextStyle(fontSize: T.bodyS, color: T.ink2, height: 1.5),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _name,
                  decoration: const InputDecoration(
                    labelText: '名字',
                    hintText: '如「皇家成猫粮 K36」',
                  ),
                ),
                const SizedBox(height: 12),
                AppDropdown<String>(
                  label: '类型',
                  value: _category,
                  items: _catOptions,
                  onChanged: (String? v) {
                    if (v != null) setState(() => _category = v);
                  },
                ),
                const SizedBox(height: 14),
                const Text(
                  '热量',
                  style: TextStyle(fontSize: T.bodyS, color: T.ink2),
                ),
                const SizedBox(height: 6),
                Row(
                  children: <Widget>[
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: _kcal,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(hintText: '412'),
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        'kcal /',
                        style: TextStyle(fontSize: T.bodyS, color: T.ink2),
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _perGrams,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(hintText: '100'),
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.only(left: 8),
                      child: Text(
                        'g',
                        style: TextStyle(fontSize: T.bodyS, color: T.ink2),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  kcal == null
                      ? '包装上印「4120 kcal/kg」就填 4120 / 1000，「412 kcal/100g」就填 412 / 100。'
                      : '换算下来 ≈ ${kcal.toStringAsFixed(0)} kcal/100g',
                  style: TextStyle(
                    fontSize: T.caption,
                    height: 1.5,
                    color: kcal == null ? T.ink3Text : T.success,
                  ),
                ),
                if (_error != null) ...<Widget>[
                  const SizedBox(height: 10),
                  Text(
                    _error!,
                    style: const TextStyle(fontSize: T.bodyS, color: T.danger),
                  ),
                ],
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    // 稳定 key：全 App 有 8 个「保存」，靠文案找会点错。
                    key: const ValueKey('feeding-food-save'),
                    onPressed: _saving ? null : _save,
                    child: Text(_saving ? '保存中…' : '保存'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

const Map<String, String> _catOptions = <String, String>{
  'dry': '干粮',
  'wet': '湿粮 / 罐头',
  'treat': '零食',
  'milk': '奶',
  'other': '其他',
};
