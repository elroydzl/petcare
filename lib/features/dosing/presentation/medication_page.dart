import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/db/app_database.dart';
import '../../../core/weight_format.dart';
import '../../../providers.dart';
import '../../../theme/app_theme.dart';
import '../../../theme/pet_icon_assets.dart';
import '../../../widgets/weight_bar.dart';
import '../../../widgets/unsaved_changes_guard.dart';
import '../data/medication_repository.dart';
import '../domain/dose_types.dart';
import 'prescription_form_page.dart';

/// 用药与给药。
///
/// 两条硬规则（2026-11-24 业主裁决后重写；原文里的换算与红线已随模块移除了）：
/// 1. **只记用户填的量**：页面显示的就是处方上「每次多少」，App 不换算、不切分、
///    不给任何剂量提示 —— 换算模块与红线拦截已整块删除。
/// 2. 同一次给药重复点击不产生第二条记录（幂等，靠唯一索引 + given_at 补写）。
class MedicationPage extends ConsumerWidget {
  const MedicationPage({super.key, required this.petId});

  final String petId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<MedicationView> async = ref.watch(
      medicationProvider(petId),
    );

    return Scaffold(
      backgroundColor: T.canvas,
      appBar: AppBar(
        title: const Text('用药'),
        actions: <Widget>[
          // 管理在右上角：改的是已有处方，不是新增。
          if (async.value?.prescription != null)
            IconButton(
              tooltip: '改处方',
              icon: const Icon(Icons.tune_rounded, size: 20),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => PrescriptionFormPage(
                    petId: petId,
                    existing: async.value!.prescription,
                  ),
                ),
              ),
            ),
        ],
      ),
      // 交互约定：已有处方时右下角提供「新建处方」FAB；空态居中已有主按钮，避免同屏重复。
      floatingActionButton: async.value?.havePrescription == true
          ? FloatingActionButton.extended(
              heroTag: 'fab-medication',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => PrescriptionFormPage(petId: petId),
                ),
              ),
              backgroundColor: T.brand,
              // 白字压在品牌橙上只有 2.09:1，改用深字后 7.75:1。
              foregroundColor: T.onSemantic,
              elevation: 2,
              icon: const Icon(Icons.add, size: 20),
              label: const Text('新建处方'),
            )
          : null,
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object e, StackTrace s) => _ErrorBox(message: '$e'),
        data: (MedicationView v) {
          if (!v.hasPet) {
            return const _EmptyBox(text: '还没有宠物档案。先去「档案」建一只。');
          }
          if (!v.havePrescription) {
            return _NoPrescription(view: v, petId: petId);
          }
          return _PrescriptionBody(view: v, petId: petId);
        },
      ),
    );
  }
}

// ── 有处方：主页面 ──────────────────────────────────────────

class _PrescriptionBody extends ConsumerWidget {
  const _PrescriptionBody({required this.view, required this.petId});

  final MedicationView view;
  final String petId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Prescription rx = view.prescription!;
    final DoseSlot? pending = view.pendingSlot;

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        T.pagePadding,
        T.s4,
        T.pagePadding,
        // 右下角有「新建处方」FAB，滚到最后一行不能被它压住（PLAT-02）。
        T.fabPageBottom,
      ),
      children: <Widget>[
        WeightBar(
          weightText: view.weightText,
          measuredAt: view.weightMeasuredAt,
          freshness: view.freshness,
          onUpdate: () => _openWeightDialog(context, ref, view),
        ),
        const SizedBox(height: T.s4),
        Text(
          pending == null
              ? '今天计划已完成 · ${view.petName} · ${rx.drugName}'
              : '今日待给 · ${view.petName} · ${rx.drugName}',
          style: const TextStyle(fontSize: T.bodyS, color: T.ink2),
        ),
        const SizedBox(height: T.s3),
        if (pending != null)
          _DoseCard(
            view: view,
            slot: pending,
            onGive: () => _give(context, ref, view, pending),
            onLater: () => Navigator.of(context).maybePop(),
            extra: false,
          )
        else
          _DoneCard(
            view: view,
            onExtra: () => _giveExtra(context, ref, view),
          ),
        const SizedBox(height: T.s3),
        if (view.slots.any((DoseSlot s) => s.given))
          _GivenList(view: view, ref: ref),
        const SizedBox(height: T.s3),
        _RxSourceCard(prescription: rx),
        const SizedBox(height: T.s3),
        _StopCard(
          onStop: () async {
            await ref
                .read(medicationRepositoryProvider)
                .stopPrescription(rx.id);
          },
        ),
        const SizedBox(height: T.s3),
        // 「结束」和「删除」是两件事，分两块放：
        // 结束只停排期、历史还给周报和时间轴用；删除是这条处方连同它的
        // 全部给药记录一起从记录里消失（卡 03ffb2fc 验收第 6 条）。
        _DeleteRxCard(
          onDelete: () async {
            final int n = await ref
                .read(medicationRepositoryProvider)
                .deletePrescription(rx.id);
            if (!context.mounted) return;
            _toast(context, n > 0 ? '已删除这条处方，连同 $n 条给药记录' : '已删除这条处方');
          },
        ),
        _MedHistory(petId: petId),
        const SizedBox(height: T.s5),
        const Text(
          '本页只做换算与执行记录，不提供用药建议。剂量以兽医处方为准。',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: T.caption, height: 1.6, color: T.ink3Text),
        ),
      ],
    );
  }

  Future<void> _give(
    BuildContext context,
    WidgetRef ref,
    MedicationView view,
    DoseSlot slot,
  ) async {
    // 业主 2026-11-24 裁决：剂量只记用户填的那个数，App 不换算、不判可行。
    final Prescription rx = view.prescription!;
    final bool created = await ref
        .read(medicationRepositoryProvider)
        .giveDose(
          petId: rx.petId,
          medicationId: view.medicationId!,
          scheduledAt: slot.scheduledAt,
          plannedMg: rx.singleDoseValue,
          actualMg: rx.singleDoseValue,
        );
    if (!context.mounted) return;
    _toast(context, created ? '已记录 ${slot.timeLabel} 给药' : '这一次已经记过了');
  }

  Future<void> _giveExtra(
    BuildContext context,
    WidgetRef ref,
    MedicationView view,
  ) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      // 这个框虽然不含输入，但被返回键顺手关掉时用户会以为「已经记了」，
      // 实际什么都没写。所以只允许点两个按钮决定，不能被误关。
      barrierDismissible: false,
      // 光有 barrierDismissible 不够：它只映射遮罩点击，系统返回键的判定在
      // `ModalRoute.popDisposition`，那里只认 `PopScope.canPop`。少了这层，
      // 返回键照样能把这个框静默关掉，用户以为记上了，实际零写入。
      builder: (BuildContext ctx) => PopScope<Object?>(
        canPop: false,
        onPopInvokedWithResult: (bool didPop, Object? result) {
          // 故意什么都不做：这个框没有输入，没有草稿可放弃，只该由两个
          // 按钮决定。在这里弹「放弃修改？」会把一个不含输入的确认框说成
          // 有修改，反而多出一条语义不明的第三条出口。
        },
        child: AlertDialog(
          title: const Text('再记一次给药？'),
          content: Text(
            '今天的 ${view.timesPerDay} 次已经记完。如果确实又喂了一次，'
            '会标为「额外给药」——请确认这是兽医知情的情况下做的。',
            style: const TextStyle(height: 1.6, fontSize: T.bodyS),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('确实又喂了'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !context.mounted) return;

    final Prescription rx = view.prescription!;
    final DateTime now = DateTime.now();
    await ref
        .read(medicationRepositoryProvider)
        .giveDose(
          petId: view.prescription!.petId,
          medicationId: view.medicationId!,
          scheduledAt: DateTime(
            now.year,
            now.month,
            now.day,
            now.hour,
            now.minute,
          ),
          plannedMg: rx.singleDoseValue,
          actualMg: rx.singleDoseValue,
          isExtra: true,
        );
    if (!context.mounted) return;
    _toast(context, '已记录额外给药（标为额外）');
  }

  Future<void> _openWeightDialog(
    BuildContext context,
    WidgetRef ref,
    MedicationView v,
  ) async {
    final TextEditingController ctrl = TextEditingController(
      text: v.weightGrams == null
          ? ''
          : (v.weightIsGram
                ? formatGramNumber(v.weightGrams!)
                : formatKilogramNumber(v.weightGrams!)),
    );
    // 弹窗里的这个数字是用户手敲的。点遮罩或按返回键直接关掉就等于白填，
    // 所以：遮罩不再能关，返回键在有改动时先问一句「放弃输入？」。
    final String initialText = ctrl.text;
    final bool? ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, StateSetter setSt) => PopScope<Object?>(
          canPop: ctrl.text == initialText,
          onPopInvokedWithResult: (bool didPop, Object? result) async {
            if (didPop) return;
            final bool leave = await confirmDiscard(ctx);
            if (!leave) return;
            if (!ctx.mounted) return;
            Navigator.of(ctx).pop(false);
          },
          child: AlertDialog(
            title: Text('记录体重（${v.weightIsGram ? 'g' : 'kg'}）'),
            content: TextField(
              controller: ctrl,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              onChanged: (_) => setSt(() {}),
              decoration: InputDecoration(
                suffixText: v.weightIsGram ? 'g' : 'kg',
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                key: const ValueKey('medication-extra-save'),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('保存'),
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true) return;
    final double? raw = double.tryParse(ctrl.text.trim());
    if (raw == null || raw <= 0) return;
    final double grams = v.weightIsGram ? raw : raw * 1000;
    await ref
        .read(todayRepositoryProvider)
        .addWeight(petId: petId, grams: grams);
  }
}

// ── 剂量卡 ────────────────────────────────────────────────

class _DoseCard extends StatefulWidget {
  const _DoseCard({
    required this.view,
    required this.slot,
    required this.onGive,
    required this.onLater,
    required this.extra,
  });

  final MedicationView view;
  final DoseSlot slot;
  final VoidCallback onGive;
  final VoidCallback onLater;
  final bool extra;

  @override
  State<_DoseCard> createState() => _DoseCardState();
}

class _DoseCardState extends State<_DoseCard> {

  @override
  Widget build(BuildContext context) {
    final Prescription rx = widget.view.prescription!;
    final String amount = describeSingleDose(
      value: rx.singleDoseValue,
      doseUnitCode: rx.doseUnit,
    );

    return Container(
      padding: const EdgeInsets.all(T.s4),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.hairline),
        boxShadow: T.elev1,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // 药名长度由用户输入决定（「匹莫苯丹」「对乙酰氨基酚」都不短），
          // 右侧「HH:mm 待给」是固定宽度。药名不给约束时 Row 会按自身
          // 最小宽度排布，320dp / 2.0x 下整行溢出。Expanded + ellipsis 让
          // 药名吃掉剩余空间，右侧时间标签永远完整。
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  rx.drugName,
                  // 药名是这张处方卡的标题，1.3 下允许换两行（ADAPT-02）。
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: T.h3,
                    fontWeight: FontWeight.w600,
                    color: T.ink,
                  ),
                ),
              ),
              const SizedBox(width: T.s2),
              Text(
                '${widget.slot.timeLabel} 待给',
                style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
              ),
            ],
          ),
          const Divider(height: 20, color: T.hairline),
          // 只显示用户自己填的那个数 —— 没有换算、没有「几片」、没有误差。
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              const Text(
                '每次 ',
                style: TextStyle(fontSize: T.bodyS, color: T.ink2),
              ),
              Text(
                amount,
                style: const TextStyle(
                  fontSize: T.metric,
                  fontWeight: FontWeight.w700,
                  color: T.ink,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            '按处方上写的量记录，App 不做换算',
            style: TextStyle(fontSize: T.caption, color: T.ink3Text),
          ),
          const SizedBox(height: 10),
          // 三个 chip 的总宽度随「已给 N 次」的位数和字号增长，2.0x 下
          // 单行放不下。Wrap 换成按行排布，chip 本身不被压缩。
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              _chip(
                '✓ 已给 ${widget.view.givenToday} 次',
                T.success,
                T.surfaceAlt,
              ),
              _chip('共 ${widget.view.timesPerDay} 次', T.ink2, T.brandSoft),
              if (widget.view.overGiven)
                _chip('超出计划', T.warn, const Color(0xFFFBF0DF)),
            ],
          ),
          const SizedBox(height: T.s3),
          Row(
            children: <Widget>[
              Expanded(
                child: FilledButton(
                  onPressed: widget.onGive,
                  child: Text(widget.extra ? '再记一次' : '已给'),
                ),
              ),
              const SizedBox(width: T.s3),
              Expanded(
                child: OutlinedButton(
                  onPressed: widget.onLater,
                  child: const Text('稍后'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DoneCard extends StatelessWidget {
  const _DoneCard({required this.view, required this.onExtra});

  final MedicationView view;
  final VoidCallback onExtra;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(T.s4),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.hairline),
        boxShadow: T.elev1,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(
                Icons.check_circle_rounded,
                size: 18,
                color: T.success,
              ),
              const SizedBox(width: 8),
              Text(
                '今天 ${view.plannedCount} 次都记完了',
                style: const TextStyle(
                  fontSize: T.body,
                  fontWeight: FontWeight.w500,
                  color: T.ink,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '下一次是明天 ${view.slots.isEmpty ? '' : view.slots.first.timeLabel}。'
            '如果刚才确实又喂了一次，再记一次会标成「额外给药」。',
            style: const TextStyle(
              fontSize: T.bodyS,
              height: 1.6,
              color: T.ink2,
            ),
          ),
          const SizedBox(height: T.s3),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: onExtra,
              child: const Text('再记一次（额外）'),
            ),
          ),
        ],
      ),
    );
  }
}

class _GivenList extends ConsumerWidget {
  const _GivenList({required this.view, required this.ref});

  final MedicationView view;
  final WidgetRef ref;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<DoseSlot> given = view.slots
        .where((DoseSlot s) => s.given)
        .toList(growable: false);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: T.s4, vertical: 6),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.hairline),
        boxShadow: T.elev1,
      ),
      child: Column(
        children: <Widget>[
          for (final DoseSlot s in given)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: <Widget>[
                  const Icon(
                    Icons.check_circle_rounded,
                    size: 16,
                    color: T.success,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${s.timeLabel} 已给',
                    style: const TextStyle(fontSize: T.bodyS, color: T.ink),
                  ),
                  if (s.isExtra) ...<Widget>[
                    const SizedBox(width: 6),
                    const Text(
                      '额外',
                      style: TextStyle(fontSize: T.caption, color: T.warn),
                    ),
                  ],
                  const Spacer(),
                  Text(
                    describeSingleDose(
                      value: view.prescription?.singleDoseValue,
                      doseUnitCode: view.prescription?.doseUnit,
                    ),
                    style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _RxSourceCard extends StatelessWidget {
  const _RxSourceCard({required this.prescription});

  final Prescription prescription;

  @override
  Widget build(BuildContext context) {
    final DateTime start = DateTime.fromMillisecondsSinceEpoch(
      prescription.startAt,
    );
    final String startText =
        '${start.year}-${_two(start.month)}-${_two(start.day)}';
    final String endText = prescription.endAt == null
        ? '长期（由你决定何时结束）'
        : '至 ${_dateText(prescription.endAt!)}';
    return Container(
      padding: const EdgeInsets.all(T.s4),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.hairline),
        boxShadow: T.elev1,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(Icons.description_outlined, size: 16, color: T.info),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '处方来源：${prescription.hospital ?? '未填写'}'
                  '${prescription.doctor == null ? '' : ' · ${prescription.doctor}'}',
                  style: const TextStyle(fontSize: T.bodyS, color: T.ink),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '开方 $startText · $endText · 每日 ${prescription.timesPerDay} 次',
            style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
          ),
        ],
      ),
    );
  }
}

class _StopCard extends StatelessWidget {
  const _StopCard({required this.onStop});

  final Future<void> Function() onStop;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: T.s4, vertical: 4),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.hairline),
      ),
      child: TextButton(
        onPressed: () async {
          await onStop();
          if (context.mounted) _toast(context, '已结束这个疗程');
        },
        child: const Text('结束这个疗程', style: TextStyle(color: T.ink2)),
      ),
    );
  }
}

/// 删除这条处方（卡 03ffb2fc 验收第 6 条）。
///
/// 和上面「结束这个疗程」并排但分开两块，因为两者后果差得远：
/// - 结束：只停排期，**一条记录都不删** —— 已经给过的药还在用药历史、
///   时间轴、周报里，只是不再往下排提醒。
/// - 删除：这条处方名下**全部**给药记录（含已给、已跳过、额外给药）
///   一起从各处消失。所以必须先过一道确认框。
///
/// 确认框照 `supplies_page.dart:309` 的既有样式（`TextButton` + 红字删除），
/// 不新造一套。文案必须把「会连记录一起删」说在前面：用户点「结束」点惯了，
/// 这个按钮就在它下面一格，容易点错。
class _DeleteRxCard extends StatelessWidget {
  const _DeleteRxCard({required this.onDelete});

  final Future<void> Function() onDelete;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: T.s4, vertical: 4),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.hairline),
      ),
      child: TextButton(
        onPressed: () async {
          final bool? ok = await showDialog<bool>(
            context: context,
            builder: (BuildContext d) => AlertDialog(
              title: const Text('删除这条处方？'),
              content: const Text(
                '这条处方和它名下所有给药记录都会从用药历史、时间轴、周报里消失。\n'
                '只想停掉以后的提醒，用上面的「结束这个疗程」——那个不删记录。',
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
          if (ok != true) return;
          await onDelete();
        },
        child: Text('删除这条处方', style: TextStyle(color: T.danger)),
      ),
    );
  }
}

// ── 无处方 ────────────────────────────────────────────────

class _NoPrescription extends StatelessWidget {
  const _NoPrescription({required this.view, required this.petId});

  final MedicationView view;
  final String petId;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        T.pagePadding,
        T.s4,
        T.pagePadding,
        // 右下角有「新建处方」FAB，滚到最后一行不能被它压住（PLAT-02）。
        T.fabPageBottom,
      ),
      children: <Widget>[
        WeightBar(
          weightText: view.weightText,
          measuredAt: view.weightMeasuredAt,
          freshness: view.freshness,
          onUpdate: () {},
        ),
        const SizedBox(height: T.s6),
        Container(
          padding: const EdgeInsets.all(T.s5),
          decoration: BoxDecoration(
            color: T.surface,
            borderRadius: BorderRadius.circular(T.rCard),
            border: Border.all(color: T.hairline),
            boxShadow: T.elev1,
          ),
          child: Column(
            children: <Widget>[
              const Center(
                child: PetIcon(
                  PetIconAssets.medication,
                  size: 44,
                  semanticLabel: '处方',
                ),
              ),
              const SizedBox(height: T.s3),
              Text(
                '${view.petName} 还没有在用的处方',
                style: const TextStyle(
                  fontSize: T.h3,
                  fontWeight: FontWeight.w600,
                  color: T.ink,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                '按兽医处方单原样填一次，之后每次喂药点一下就好。\n'
                'App 只把你填的量记下来，不做换算。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: T.bodyS, height: 1.7, color: T.ink2),
              ),
              const SizedBox(height: T.s4),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => PrescriptionFormPage(petId: petId),
                    ),
                  ),
                  child: const Text('新建处方'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: T.s3),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: T.brandSoft.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(14),
          ),
          child: const Text(
            '如兽医处方按体重开具，请直接填写最终每次给药量（如半片 / 2 毫升），'
            '打卡时将按你填的剂量原样提醒。',
            style: TextStyle(fontSize: T.caption, height: 1.6, color: T.ink2),
          ),
        ),
        _MedHistory(petId: petId),
      ],
    );
  }
}

// ── 红线阻断 ──────────────────────────────────────────────

// ── 小工具 ────────────────────────────────────────────────

class _ErrorBox extends StatelessWidget {
  const _ErrorBox({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text('读取失败：$message', style: const TextStyle(color: T.danger)),
    ),
  );
}

class _EmptyBox extends StatelessWidget {
  const _EmptyBox({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Text(
      text,
      style: const TextStyle(color: T.ink2, fontSize: T.bodyS),
    ),
  );
}

Widget _chip(String text, Color fg, Color bg) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
  decoration: BoxDecoration(
    color: bg,
    borderRadius: BorderRadius.circular(T.rPill),
  ),
  child: Text(text, style: TextStyle(fontSize: T.caption, color: fg)),
);

void _toast(BuildContext context, String text) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
  );
}

String _two(int v) => v.toString().padLeft(2, '0');

String _dateText(int ms) {
  final DateTime d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${d.year}-${_two(d.month)}-${_two(d.day)}';
}

/// 供外部（今日页）跳转用。
Future<void> openMedicationPage(BuildContext context, String petId) {
  return Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => MedicationPage(petId: petId)));
}

/// 历史用药：这只宠物打过的每一次给药，跨天。
class _MedHistory extends ConsumerWidget {
  const _MedHistory({required this.petId});

  final String petId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return FutureBuilder<List<MedHistoryRow>>(
      future: ref.read(medicationRepositoryProvider).history(petId),
      builder: (BuildContext context, AsyncSnapshot<List<MedHistoryRow>> snap) {
        final List<MedHistoryRow> rows = snap.data ?? const <MedHistoryRow>[];
        return Container(
          margin: const EdgeInsets.only(top: 12),
          padding: const EdgeInsets.fromLTRB(T.pagePadding, 16, T.pagePadding, 8),
          decoration: BoxDecoration(
            color: T.surface,
            borderRadius: BorderRadius.circular(T.rCard),
            border: Border.all(color: T.hairline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Text(
                '历史用药',
                style: TextStyle(
                  fontSize: T.bodyS,
                  fontWeight: FontWeight.w600,
                  color: T.ink,
                ),
              ),
              const SizedBox(height: 4),
              if (snap.connectionState == ConnectionState.waiting)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    '正在读记录',
                    style: TextStyle(fontSize: T.caption, color: T.ink3Text),
                  ),
                )
              else if (rows.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    '还没有给药记录。上面点「已给」就会记下来。',
                    style: TextStyle(fontSize: T.caption, color: T.ink3Text),
                  ),
                )
              else
                for (int i = 0; i < rows.length; i++)
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      border: i == rows.length - 1
                          ? null
                          : const Border(
                              bottom: BorderSide(color: T.hairline),
                            ),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                rows[i].drugName,
                                style: const TextStyle(
                                  fontSize: T.bodyS,
                                  fontWeight: FontWeight.w500,
                                  color: T.ink,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                rows[i].dateText,
                                style: const TextStyle(
                                  fontSize: T.caption,
                                  color: T.ink3Text,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              rows[i].mgText,
                              style: const TextStyle(
                                fontSize: T.bodyS,
                                fontWeight: FontWeight.w600,
                                color: T.ink,
                                fontFeatures: T.tabular,
                              ),
                            ),
                            if (rows[i].isExtra)
                              const Text(
                                '超出计划次数',
                                style: TextStyle(
                                  fontSize: T.caption,
                                  color: T.warn,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
            ],
          ),
        );
      },
    );
  }
}
