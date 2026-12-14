import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers.dart';
import '../../../core/weight_format.dart';
import '../../../theme/app_theme.dart';
import '../../../theme/pet_icon_assets.dart';
import '../../../widgets/unsaved_changes_guard.dart';
import '../data/care_repository.dart';
import '../domain/care_schedule.dart';

/// 疫苗与驱虫。两者都是「做完一次、隔一段时间再来一次」，
/// 所以塞进同一个页面用两个 Tab，而不是两条独立的导航路径。
class HealthCarePage extends ConsumerWidget {
  const HealthCarePage({
    super.key,
    required this.petId,
    required this.petName,
    this.initialTab = 0,
  });

  final String petId;
  final String petName;
  final int initialTab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<CareView> async = ref.watch(careProvider(petId));
    final CareView? view = async.value;

    return DefaultTabController(
      length: 2,
      initialIndex: initialTab,
      child: Scaffold(
        backgroundColor: T.canvas,
        appBar: AppBar(
          title: Text('$petName · 疫苗与驱虫'),
          bottom: TabBar(
            // 选中态用 brandInk 不用 brand：brand 压白卡只有 2.09:1，
            // 而 Tab 标签是要读的字（REPORT S2#3）。
            labelColor: T.brandInk,
            unselectedLabelColor: T.ink2,
            indicatorColor: T.brand,
            tabs: <Widget>[
              Tab(text: '疫苗${_count(view?.vaccines.length)}'),
              Tab(text: '驱虫${_count(view?.deworms.length)}'),
            ],
          ),
        ),
        body: async.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (Object e, StackTrace s) => _ErrorText(message: '$e'),
          data: (CareView v) => TabBarView(
            children: <Widget>[
              _VaccineTab(view: v),
              _DewormTab(view: v),
            ],
          ),
        ),
      ),
    );
  }

  static String _count(int? n) => n == null || n == 0 ? '' : ' $n';
}

class _VaccineTab extends ConsumerWidget {
  const _VaccineTab({required this.view});

  final CareView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (view.vaccines.isEmpty) {
      return _EmptyHint(
        asset: PetIconAssets.vaccine,
        title: '还没有接种记录',
        body: '打完针顺手记一条，下次到期会自动提醒。\n搬家、换医院时，这一页比纸质本好找。',
        actionLabel: '记一条接种',
        onAction: () => _openVaccineForm(context, ref, view),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 96),
      children: <Widget>[
        const _TopNote(text: '接种周期以疫苗说明书与兽医建议为准。这一页只记事实、只提醒，不替你决定要不要打。'),
        const SizedBox(height: 12),
        for (final VaccineItem v in view.vaccines) ...<Widget>[
          _VaccineCard(item: v, view: view),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}

class _DewormTab extends ConsumerWidget {
  const _DewormTab({required this.view});

  final CareView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (view.deworms.isEmpty) {
      return _EmptyHint(
        asset: PetIconAssets.deworming,
        title: '还没有驱虫记录',
        body: '内驱和外驱分开记，剂量跟着当时的体重走。\n周期由你按兽医建议设定，App 不替你定。',
        actionLabel: '记一次驱虫',
        onAction: () => _openDewormForm(context, ref, view),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 96),
      children: <Widget>[
        const _TopNote(text: '驱虫周期各产品不同（有的一个月，有的三个月），这里不套统一周期。剂量必须按当时体重算。'),
        const SizedBox(height: 12),
        for (final DewormItem d in view.deworms) ...<Widget>[
          _DewormCard(item: d, view: view),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}

class _VaccineCard extends ConsumerWidget {
  const _VaccineCard({required this.item, required this.view});

  final VaccineItem item;
  final CareView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Container(
      padding: const EdgeInsets.all(16),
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
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Text(
                  item.name,
                  style: TextStyle(
                    fontSize: T.h3,
                    fontWeight: FontWeight.w600,
                    color: T.ink,
                  ),
                ),
              ),
              if (item.dueState == DueState.overdue)
                const _Chip(text: '已到期', tone: _Tone.danger)
              else if (item.dueState == DueState.dueSoon)
                const _Chip(text: '即将到期', tone: _Tone.warn),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '接种于 ${item.vaccinatedLabel}',
            style: TextStyle(fontSize: T.bodyS, color: T.ink2),
          ),
          if (item.hospital.isNotEmpty || item.batchNo.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            _KvRow(k: '医院', v: item.hospital.isEmpty ? '未填写' : item.hospital),
            if (item.batchNo.isNotEmpty) _KvRow(k: '批次', v: item.batchNo),
          ],
          if (item.hasReaction) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              '接种后反应：${item.reaction}',
              style: TextStyle(fontSize: T.bodyS, color: T.ink2, height: 1.5),
            ),
          ],
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: item.dueState == DueState.overdue
                  ? const Color(0xFFFBEFEC)
                  : T.brandSoft,
              borderRadius: BorderRadius.circular(T.rInput),
            ),
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.notifications_none,
                  size: 16,
                  color: item.dueState == DueState.overdue
                      ? T.danger
                      : T.brandInk,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    item.nextDueAt == null
                        ? '下次接种：未设定'
                        : '下次接种：${formatDate(item.nextDueAt!)}${_dueSuffix(item.nextDueAt!, item.dueLabel)}',
                    style: TextStyle(
                      fontSize: T.bodyS,
                      color: item.dueState == DueState.overdue
                          ? T.danger
                          : T.ink,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () =>
                      _openVaccineForm(context, ref, view, existing: item),
                  style: TextButton.styleFrom(
                    foregroundColor: T.brandInk,
                    minimumSize: const Size(40, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('编辑', style: TextStyle(fontSize: T.bodyS)),
                ),
                TextButton(
                  onPressed: () => _confirmDelete(
                    context,
                    ref,
                    label: '疫苗记录「${item.name}」',
                    onDelete: () =>
                        ref.read(careRepositoryProvider).deleteVaccine(item.id),
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: T.ink3Text,
                    minimumSize: const Size(48, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('删除', style: TextStyle(fontSize: T.bodyS)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DewormCard extends ConsumerWidget {
  const _DewormCard({required this.item, required this.view});

  final DewormItem item;
  final CareView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Container(
      padding: const EdgeInsets.all(16),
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
              _Chip(
                text: item.kindLabel,
                tone: item.kind == 'external' ? _Tone.sky : _Tone.mint,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  item.drugName,
                  style: TextStyle(
                    fontSize: T.h3,
                    fontWeight: FontWeight.w600,
                    color: T.ink,
                  ),
                ),
              ),
              if (item.dueState == DueState.overdue)
                const _Chip(text: '该做了', tone: _Tone.danger)
              else if (item.dueState == DueState.dueSoon)
                const _Chip(text: '快到期', tone: _Tone.warn),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '使用于 ${item.usedLabel}',
            style: TextStyle(fontSize: T.bodyS, color: T.ink2),
          ),
          if (item.doseText.isNotEmpty || item.weightLabel != null) ...<Widget>[
            const SizedBox(height: 8),
            if (item.doseText.isNotEmpty) _KvRow(k: '用量', v: item.doseText),
            if (item.weightLabel != null)
              _KvRow(k: '当时体重', v: item.weightLabel!),
          ],
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: item.dueState == DueState.overdue
                  ? const Color(0xFFFBEFEC)
                  : T.brandSoft,
              borderRadius: BorderRadius.circular(T.rInput),
            ),
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.schedule,
                  size: 16,
                  color: item.dueState == DueState.overdue
                      ? T.danger
                      : T.brandInk,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    item.nextDueAt == null
                        ? '下次：未设定'
                        : '下次：${formatDate(item.nextDueAt!)}（${item.dueLabel}）',
                    style: TextStyle(
                      fontSize: T.bodyS,
                      color: item.dueState == DueState.overdue
                          ? T.danger
                          : T.ink,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () =>
                      _openDewormForm(context, ref, view, existing: item),
                  style: TextButton.styleFrom(
                    foregroundColor: T.brandInk,
                    minimumSize: const Size(40, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('编辑', style: TextStyle(fontSize: T.bodyS)),
                ),
                TextButton(
                  onPressed: () => _confirmDelete(
                    context,
                    ref,
                    label: '驱虫记录「${item.drugName}」',
                    onDelete: () =>
                        ref.read(careRepositoryProvider).deleteDeworm(item.id),
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: T.ink3Text,
                    minimumSize: const Size(48, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('删除', style: TextStyle(fontSize: T.bodyS)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

enum _Tone { mint, sky, warn, danger }

class _Chip extends StatelessWidget {
  const _Chip({required this.text, required this.tone});

  final String text;
  final _Tone tone;

  @override
  Widget build(BuildContext context) {
    late final Color bg;
    late final Color fg;
    switch (tone) {
      case _Tone.mint:
        bg = const Color(0xFFEBF5EF);
        fg = const Color(0xFF4E7A5F);
      case _Tone.sky:
        bg = const Color(0xFFEAF2F8);
        fg = const Color(0xFF3F6784);
      case _Tone.warn:
        bg = const Color(0xFFFDF2E0);
        fg = const Color(0xFF8A5B14);
      case _Tone.danger:
        bg = const Color(0xFFFBEAE7);
        fg = const Color(0xFFB04A3E);
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(T.rPill),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: T.caption, color: fg, fontWeight: FontWeight.w500),
      ),
    );
  }
}

class _KvRow extends StatelessWidget {
  const _KvRow({required this.k, required this.v});

  final String k;
  final String v;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 64,
            child: Text(k, style: TextStyle(fontSize: T.bodyS, color: T.ink3Text)),
          ),
          Expanded(
            child: Text(
              v,
              style: TextStyle(fontSize: T.bodyS, color: T.ink, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}

class _TopNote extends StatelessWidget {
  const _TopNote({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: const Color(0xFFEDF5F9),
        borderRadius: BorderRadius.circular(T.rInput),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Icon(Icons.info_outline, size: 16, color: Color(0xFF3F6784)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: T.bodyS,
                color: Color(0xFF3F6784),
                height: 1.6,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint({
    required this.asset,
    required this.title,
    required this.body,
    required this.actionLabel,
    required this.onAction,
  });

  final String asset;
  final String title;
  final String body;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Center(
              child: PetIcon(asset, size: 52),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: T.h3,
                fontWeight: FontWeight.w600,
                color: T.ink,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              body,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: T.bodyS, color: T.ink2, height: 1.7),
            ),
            const SizedBox(height: 20),
            FilledButton(onPressed: onAction, child: Text(actionLabel)),
          ],
        ),
      ),
    );
  }
}

class _ErrorText extends StatelessWidget {
  const _ErrorText({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          '读取失败：$message',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: T.bodyS, color: T.danger),
        ),
      ),
    );
  }
}

Future<void> _confirmDelete(
  BuildContext context,
  WidgetRef ref, {
  required String label,
  required Future<void> Function() onDelete,
}) async {
  final bool? ok = await showDialog<bool>(
    context: context,
    builder: (BuildContext c) => AlertDialog(
      title: const Text('删除这条记录？'),
      content: Text('$label 将从列表里消失。记录不会真的丢掉，导出的备份里还能找到。'),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(c, true),
          child: const Text('删除'),
        ),
      ],
    ),
  );
  if (ok != true) return;
  await onDelete();
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
      .showSnackBar(const SnackBar(content: Text('已删除')));
}

Future<void> _openVaccineForm(
  BuildContext context,
  WidgetRef ref,
  CareView view, {
  VaccineItem? existing,
}) async {
  final _VaccineFormResult? r = await showModalBottomSheet<_VaccineFormResult>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    // 未填内容点遮罩可直接退出；已填内容由内部 PopScope 弹放弃确认。
    isDismissible: true,
    enableDrag: false,
    backgroundColor: T.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (BuildContext c) =>
        _VaccineForm(now: view.now, existing: existing),
  );
  if (r == null) return;
  if (existing != null) {
    await ref
        .read(careRepositoryProvider)
        .updateVaccine(
          id: existing.id,
          name: r.name,
          vaccinatedAt: r.vaccinatedAt,
          hospital: r.hospital,
          batchNo: r.batchNo,
          nextDueAt: r.nextDueAt,
          reaction: r.reaction,
        );
    return;
  }
  await ref
      .read(careRepositoryProvider)
      .addVaccine(
        petId: view.petId,
        name: r.name,
        vaccinatedAt: r.vaccinatedAt,
        hospital: r.hospital,
        batchNo: r.batchNo,
        nextDueAt: r.nextDueAt,
        reaction: r.reaction,
      );
}

Future<void> _openDewormForm(
  BuildContext context,
  WidgetRef ref,
  CareView view, {
  DewormItem? existing,
}) async {
  final double? lastWeight = await ref
      .read(careRepositoryProvider)
      .latestWeightGrams(view.petId);
  if (!context.mounted) return;
  final _DewormFormResult? r = await showModalBottomSheet<_DewormFormResult>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    // 未填内容点遮罩可直接退出；已填内容由内部 PopScope 弹放弃确认。
    isDismissible: true,
    enableDrag: false,
    backgroundColor: T.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (BuildContext c) => _DewormForm(
      now: view.now,
      lastWeightGrams: lastWeight,
      existing: existing,
    ),
  );
  if (r == null) return;
  if (existing != null) {
    await ref
        .read(careRepositoryProvider)
        .updateDeworm(
          id: existing.id,
          kind: r.kind,
          drugName: r.drugName,
          usedAt: r.usedAt,
          doseText: r.doseText,
          weightAtGrams: r.weightAtGrams,
          nextDueAt: r.nextDueAt,
        );
    return;
  }
  await ref
      .read(careRepositoryProvider)
      .addDeworm(
        petId: view.petId,
        kind: r.kind,
        drugName: r.drugName,
        usedAt: r.usedAt,
        doseText: r.doseText,
        weightAtGrams: r.weightAtGrams,
        nextDueAt: r.nextDueAt,
      );
}

class _VaccineFormResult {
  const _VaccineFormResult({
    required this.name,
    required this.vaccinatedAt,
    required this.nextDueAt,
    required this.hospital,
    required this.batchNo,
    required this.reaction,
  });

  final String name;
  final DateTime vaccinatedAt;
  final DateTime? nextDueAt;
  final String? hospital;
  final String? batchNo;
  final String? reaction;
}

class _VaccineForm extends StatefulWidget {
  const _VaccineForm({required this.now, this.existing});

  final DateTime now;

  /// 非空 = 改一条已有记录（表单一模一样，只是标题与保存动作不同）。
  final VaccineItem? existing;

  @override
  State<_VaccineForm> createState() => _VaccineFormState();
}

class _VaccineFormState extends State<_VaccineForm> {
  late final TextEditingController _name = TextEditingController(
    text: widget.existing?.name ?? '',
  );
  late final TextEditingController _hospital = TextEditingController(
    text: widget.existing?.hospital ?? '',
  );
  late final TextEditingController _batch = TextEditingController(
    text: widget.existing?.batchNo ?? '',
  );
  late final TextEditingController _reaction = TextEditingController(
    text: widget.existing?.reaction ?? '',
  );
  late DateTime _vaccinatedAt =
      widget.existing?.vaccinatedAt ??
      widget.now;
  late DateTime? _nextDueAt = widget.existing?.nextDueAt;

  /// 进面板那一刻的字段快照。判脏 = 当前值 ≠ 快照，不用 onChanged 标记 ——
  /// 打了字再删回去应当算「没改过」，直接放行。
  ///
  /// 注意必须在 initState 里立刻赋值：写成 `late final _snap = _name.text`
  /// 是懒求值，第一次读发生在关闭时（那时用户已经改完），快照会等于当前值，
  /// 脏判定永远为 false。
  late final String _snapName;
  late final String _snapHospital;
  late final String _snapBatch;
  late final String _snapReaction;
  late final DateTime _snapVaccinatedAt;
  late final DateTime? _snapNextDueAt;

  @override
  void initState() {
    super.initState();
    _snapName = _name.text;
    _snapHospital = _hospital.text;
    _snapBatch = _batch.text;
    _snapReaction = _reaction.text;
    _snapVaccinatedAt = _vaccinatedAt;
    _snapNextDueAt = _nextDueAt;
  }

  bool get _dirty =>
      _name.text != _snapName ||
      _hospital.text != _snapHospital ||
      _batch.text != _snapBatch ||
      _reaction.text != _snapReaction ||
      _vaccinatedAt != _snapVaccinatedAt ||
      _nextDueAt != _snapNextDueAt;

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
    _name.dispose();
    _hospital.dispose();
    _batch.dispose();
    _reaction.dispose();
    super.dispose();
  }

  void _autofillNext() {
    final int? days = suggestedIntervalDays(_name.text);
    if (days == null || _nextDueAt != null) return;
    setState(() {
      _nextDueAt = _vaccinatedAt.add(Duration(days: days));
    });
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
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 18,
          bottom: MediaQuery.of(context).viewInsets.bottom + 20,
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      widget.existing == null ? '记一条接种' : '改接种记录',
                      style: TextStyle(
                        fontSize: T.h2,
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
              const SizedBox(height: 6),
              Text(
                '按疫苗本原样填。下次日期不知道就留空，之后可以再设。',
                style: TextStyle(fontSize: T.bodyS, color: T.ink2),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _name,
                decoration: const InputDecoration(labelText: '疫苗名称'),
                onChanged: (_) {
                  _autofillNext();
                  // 名字被改回原样时，顺带把自动填的下次日期也退回原值 ——
                  // 否则「打进去又删掉」会因为派生字段被改而误判成有改动。
                  if (_name.text == _snapName && _nextDueAt != _snapNextDueAt) {
                    setState(() => _nextDueAt = _snapNextDueAt);
                  }
                },
                onEditingComplete: _autofillNext,
              ),
              const SizedBox(height: 12),
              _DateField(
                label: '接种日期',
                value: _vaccinatedAt,
                onPick: (DateTime d) => setState(() {
                  _vaccinatedAt = d;
                  _nextDueAt = null;
                  _autofillNext();
                }),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _hospital,
                decoration: const InputDecoration(labelText: '医院（可不填）'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _batch,
                decoration: const InputDecoration(labelText: '疫苗批次（可不填）'),
              ),
              const SizedBox(height: 12),
              _DateField(
                label: '下次接种（可留空）',
                value: _nextDueAt,
                optional: true,
                onPick: (DateTime d) => setState(() => _nextDueAt = d),
                onClear: () => setState(() => _nextDueAt = null),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _reaction,
                decoration: const InputDecoration(
                  labelText: '接种后反应（可不填）',
                  hintText: '例如：注射后轻微嗜睡 1 天',
                ),
              ),
              const SizedBox(height: 18),
              FilledButton(key: const ValueKey('health-vaccine-save'), 
                onPressed: () {
                  if (_name.text.trim().isEmpty) return;
                  Navigator.pop(
                    context,
                    _VaccineFormResult(
                      name: _name.text.trim(),
                      vaccinatedAt: _vaccinatedAt,
                      nextDueAt: _nextDueAt,
                      hospital: _hospital.text.trim().isEmpty
                          ? null
                          : _hospital.text.trim(),
                      batchNo: _batch.text.trim().isEmpty
                          ? null
                          : _batch.text.trim(),
                      reaction: _reaction.text.trim().isEmpty
                          ? null
                          : _reaction.text.trim(),
                    ),
                  );
                },
                child: const Text('保存'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DewormFormResult {
  const _DewormFormResult({
    required this.kind,
    required this.drugName,
    required this.usedAt,
    required this.doseText,
    required this.weightAtGrams,
    required this.nextDueAt,
  });

  final String kind;
  final String drugName;
  final DateTime usedAt;
  final String? doseText;
  final double? weightAtGrams;
  final DateTime? nextDueAt;
}

class _DewormForm extends StatefulWidget {
  const _DewormForm({required this.now, this.lastWeightGrams, this.existing});

  final DateTime now;

  /// 非空 = 改一条已有记录。
  final DewormItem? existing;
  final double? lastWeightGrams;

  @override
  State<_DewormForm> createState() => _DewormFormState();
}

class _DewormFormState extends State<_DewormForm> {
  late final TextEditingController _drug = TextEditingController(
    text: widget.existing?.drugName ?? '',
  );
  late final TextEditingController _dose = TextEditingController(
    text: widget.existing?.doseText ?? '',
  );
  late final TextEditingController _weight = TextEditingController(
    // 输入框里只有数字，单位由表单旁的文字说明；所以取「不带单位」的 kg 数。
    text: widget.existing?.weightAtGrams != null
        ? formatKilogramNumber(widget.existing!.weightAtGrams!)
        : (widget.lastWeightGrams == null
              ? ''
              : formatKilogramNumber(widget.lastWeightGrams!)),
  );
  late String _kind = widget.existing?.kind ?? 'external';
  late DateTime _usedAt =
      widget.existing?.usedAt ??
      widget.now;
  late DateTime? _nextDueAt = widget.existing?.nextDueAt;

  /// 进面板那一刻的字段快照（initState 里立刻取值，别用懒求值）。
  late final String _snapDrug;
  late final String _snapDose;
  late final String _snapWeight;
  late final String _snapKind;
  late final DateTime _snapUsedAt;
  late DateTime? _snapNextDueAt;

  bool get _dirty =>
      _drug.text != _snapDrug ||
      _dose.text != _snapDose ||
      _weight.text != _snapWeight ||
      _kind != _snapKind ||
      _usedAt != _snapUsedAt ||
      _nextDueAt != _snapNextDueAt;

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
    // 先存快照再 _autofillNext：initState 里自动填出来的下次日期属于「初始
    // 状态」，不是用户的改动，否则一进面板就被判成脏。
    _snapDrug = _drug.text;
    _snapDose = _dose.text;
    _snapWeight = _weight.text;
    _snapKind = _kind;
    _snapUsedAt = _usedAt;
    _snapNextDueAt = _nextDueAt;
    _autofillNext();
    _snapNextDueAt = _nextDueAt;
  }

  @override
  void dispose() {
    _drug.dispose();
    _dose.dispose();
    _weight.dispose();
    super.dispose();
  }

  void _autofillNext() {
    final int? days = suggestedDewormIntervalDays(_kind);
    if (days == null) return;
    setState(() => _nextDueAt = _usedAt.add(Duration(days: days)));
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
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 18,
          bottom: MediaQuery.of(context).viewInsets.bottom + 20,
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      widget.existing == null ? '记一次驱虫' : '改驱虫记录',
                      style: TextStyle(
                        fontSize: T.h2,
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
              const SizedBox(height: 6),
              Text(
                '用量与体重一起记，换药或换医院时能对得上。',
                style: TextStyle(fontSize: T.bodyS, color: T.ink2),
              ),
              const SizedBox(height: 16),
              SegmentedButton<String>(
                segments: const <ButtonSegment<String>>[
                  ButtonSegment<String>(value: 'external', label: Text('外驱')),
                  ButtonSegment<String>(value: 'internal', label: Text('内驱')),
                ],
                selected: <String>{_kind},
                onSelectionChanged: (Set<String> s) {
                  setState(() {
                    _kind = s.first;
                    _nextDueAt = null;
                  });
                  _autofillNext();
                },
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _drug,
                decoration: const InputDecoration(
                  labelText: '药物名称',
                  hintText: '例如：塞拉菌素 / 吡喹酮',
                ),
              ),
              const SizedBox(height: 12),
              _DateField(
                label: '使用日期',
                value: _usedAt,
                onPick: (DateTime d) {
                  setState(() {
                    _usedAt = d;
                    _nextDueAt = null;
                  });
                  _autofillNext();
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _dose,
                decoration: const InputDecoration(
                  labelText: '用量（可不填）',
                  hintText: '按说明书或兽医指示，例如 0.5 mL',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _weight,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: '当时体重（kg）',
                  helperText: '剂量是按体重算的，留空以后就查不到依据了',
                ),
              ),
              const SizedBox(height: 12),
              _DateField(
                label: '下次（可留空）',
                value: _nextDueAt,
                optional: true,
                onPick: (DateTime d) => setState(() => _nextDueAt = d),
                onClear: () => setState(() => _nextDueAt = null),
              ),
              const SizedBox(height: 18),
              FilledButton(key: const ValueKey('health-deworm-save'), 
                onPressed: () {
                  if (_drug.text.trim().isEmpty) return;
                  final double? kg = double.tryParse(_weight.text.trim());
                  Navigator.pop(
                    context,
                    _DewormFormResult(
                      kind: _kind,
                      drugName: _drug.text.trim(),
                      usedAt: _usedAt,
                      doseText: _dose.text.trim().isEmpty
                          ? null
                          : _dose.text.trim(),
                      weightAtGrams: kg == null ? null : kg * 1000,
                      nextDueAt: _nextDueAt,
                    ),
                  );
                },
                child: const Text('保存'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DateField extends StatelessWidget {
  const _DateField({
    required this.label,
    required this.value,
    required this.onPick,
    this.optional = false,
    this.onClear,
  });

  final String label;
  final DateTime? value;
  final ValueChanged<DateTime> onPick;
  final bool optional;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(T.rInput),
      onTap: () async {
        final DateTime now = DateTime.now();
        final DateTime? picked = await showDatePicker(
          context: context,
          initialDate: value ?? now,
          firstDate: DateTime(now.year - 10),
          lastDate: DateTime(now.year + 10),
        );
        if (picked != null) onPick(picked);
      },
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          suffixIcon: optional && value != null
              ? IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: onClear,
                )
              : const PetIcon(PetIconAssets.uiCalendar, size: 22),
        ),
        child: Text(
          value == null ? '未设定' : formatDate(value!),
          style: TextStyle(fontSize: T.body, color: value == null ? T.ink3Text : T.ink),
        ),
      ),
    );
  }
}

/// 下次日期后面要不要再补一句相对说明。
/// 超过 60 天时 [dueLabel] 返回的就是日期本身，再补一遍就成了
/// 「2027-11-06（2027-11-06）」，真机上看起来像 bug。
String _dueSuffix(DateTime nextDueAt, String dueLabel) {
  final String date = formatDate(nextDueAt);
  return dueLabel == date ? '' : '（$dueLabel）';
}
