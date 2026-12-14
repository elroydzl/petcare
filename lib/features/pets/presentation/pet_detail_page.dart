import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/db/app_database.dart';
import '../../../providers.dart';
import '../../../theme/app_theme.dart';
import '../../../theme/pet_icon_assets.dart';
import '../../../widgets/pet_avatar.dart';
import '../../../widgets/skeleton.dart';
import '../../dosing/presentation/medication_page.dart';
import '../../feeding/presentation/feeding_page.dart';
import '../../weights/presentation/weight_page.dart';
import '../../health/presentation/health_care_page.dart';
import '../../timeline/presentation/timeline_page.dart';
import '../../pdf_export/presentation/pdf_export_page.dart';
import '../data/pet_repository.dart';
import '../domain/senior_status.dart';
import 'pet_form_page.dart';
import 'senior_zone_page.dart';

/// 详情页只观察「单只宠物的卡片数据」，字段全在 [PetCardData] 里。
final petDetailProvider = StreamProvider.family<PetCardData?, String>((
  Ref ref,
  String petId,
) {
  return ref.watch(petRepositoryProvider).watchCard(petId);
});

/// 宠物档案详情。
///
/// 这里是「一只宠物的一切」的入口：基础信息、健康要点、四条记录链
/// （时间轴 / 疫苗驱虫 / 用药 / 喂食）。之前列表点一下直接跳时间轴，
/// 用户找不到「改生日」「看疫苗」的入口，所以中间加了这一层。
class PetDetailPage extends ConsumerWidget {
  const PetDetailPage({required this.petId, this.petName = '', super.key});

  /// 归档而不是删除：数据留着（时间轴、疫苗、用药都还在），只是列表不再显示。
  /// 误删一只宠物的代价太高，而"换手机/送人"这种场景又真的需要它消失。
  Future<void> _archive(
    BuildContext context,
    WidgetRef ref,
    String petId,
    String petName,
  ) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('归档这只宠物？'),
        content: Text(
          '$petName 会从档案列表里消失，但记录都留着。'
          '之后可以在「设置 → 导出全部数据」里找到它。',
          style: const TextStyle(fontSize: T.bodyS, height: 1.6),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('归档'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(petRepositoryProvider).archivePet(petId);
    if (!context.mounted) return;
    Navigator.of(context).pop();
  }

  /// 删除这只宠物的档案。
  ///
  /// 和归档是两条不同的路：归档可以随时找回（设置 → 已归档的宠物），
  /// 删除没有回头路 —— 所以文案必须把「哪些跟着消失、哪些还在」一次说清，
  /// 不能只说一句「删除后不可恢复」就让人点。
  ///
  /// 危险动作放在二次确认里，确认按钮用主题的 danger 色，样式与用药页的
  /// 「删除这条处方」完全一致（同 AlertDialog、同 TextButton、同红字）。
  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    String petId,
    String petName,
  ) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('删除这只宠物？'),
        content: Text(
          '$petName 的档案会从档案列表、首页里消失，删了就找不回来。'
          '\n\n'
          '跟着一起没的：体重、健康时间轴与日历、疫苗与驱虫、用药和给药记录、'
          '提醒计划、喂食计划、用品与补货记录、老年体检。'
          '\n\n'
          '还在的：别的宠物的任何数据；已经导出的备份包。'
          '\n\n'
          '只是暂时不养了、以后还想要回来，用上面的「归档这只宠物」。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除', style: TextStyle(color: T.danger)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(petRepositoryProvider).deletePet(petId);
    if (!context.mounted) return;
    Navigator.of(context).pop();
  }

  final String petId;
  final String petName;

  /// 进过提示的宠物（本进程内去重，避免 build 重跑时反复弹）。
  static final Set<String> _seniorTipShown = <String>{};

  /// 进入老年宠物档案时提示一次，引导去老年专区。
  ///
  /// 2026-11-25 业主口径：档案页**不设**常驻的老年入口；判定到老年宠物时
  /// 弹一次温和的提示即可。提示记在 UiPrefs（`senior.tip.<petId>`），
  /// 一只宠物只说一次，卸载重装也还在。
  void _maybeTipSenior(BuildContext context, WidgetRef ref, PetCardData? d) {
    if (d == null || !d.isSenior) return;
    if (!_seniorTipShown.add(d.pet.id)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!context.mounted) return;
      final AppDatabase db = ref.read(dbProvider);
      final String key = 'senior.tip.${d.pet.id}';
      final UiPref? seen = await (db.select(db.uiPrefs)
            ..where(($UiPrefsTable t) => t.key.equals(key)))
          .getSingleOrNull();
      if (seen != null || !context.mounted) return;
      await db.into(db.uiPrefs).insertOnConflictUpdate(
            UiPrefsCompanion.insert(key: key, value: '1'),
          );
      if (!context.mounted) return;
      final bool? go = await showDialog<bool>(
        context: context,
        builder: (BuildContext c) => AlertDialog(
          title: Text('${d.pet.name} 已经是老年${d.pet.species == 'cat' ? '猫' : '犬'}了'),
          content: Text(
            seniorCareHint(d.pet.name),
            style: const TextStyle(fontSize: T.bodyS, height: 1.6),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(c).pop(false),
              child: const Text('知道了'),
            ),
            FilledButton(
              key: const ValueKey('senior-tip-open'),
              onPressed: () => Navigator.of(c).pop(true),
              child: const Text('去老年专区'),
            ),
          ],
        ),
      );
      if (go != true || !context.mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => SeniorZonePage(
            db: db,
            petId: d.pet.id,
            petName: d.pet.name,
          ),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<PetCardData?> async = ref.watch(petDetailProvider(petId));
    _maybeTipSenior(context, ref, async.asData?.value);

    return Scaffold(
      appBar: AppBar(
        title: Text(petName.isEmpty ? '宠物档案' : petName),
        actions: <Widget>[
          async.maybeWhen(
            data: (PetCardData? d) => d == null
                ? const SizedBox.shrink()
                : IconButton(
                    tooltip: '编辑档案',
                    icon: const PetIcon(PetIconAssets.uiEdit, size: 26),
                    onPressed: () => Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => PetFormPage(existing: d.pet),
                      ),
                    ),
                  ),
            orElse: () => const SizedBox.shrink(),
          ),
          async.maybeWhen(
            data: (PetCardData? d) => d == null
                ? const SizedBox.shrink()
                : PopupMenuButton<String>(
                    tooltip: '更多',
                    icon: const Icon(Icons.more_horiz, size: 22),
                    onSelected: (String v) {
                      if (v == 'export_pdf') {
                        Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(
                            builder: (_) => PdfExportPage(
                              petId: d.pet.id,
                              petName: d.pet.name,
                            ),
                          ),
                        );
                      }
                      if (v == 'archive') {
                        _archive(context, ref, d.pet.id, d.pet.name);
                      }
                      if (v == 'delete') {
                        _delete(context, ref, d.pet.id, d.pet.name);
                      }
                    },
                    itemBuilder: (BuildContext _) =>
                        const <PopupMenuEntry<String>>[
                          PopupMenuItem<String>(
                            value: 'export_pdf',
                            child: Text('导出病历 PDF'),
                          ),
                          PopupMenuItem<String>(
                            value: 'archive',
                            child: Text('归档这只宠物'),
                          ),
                          // 与上面两项同一行样式，只把文字染成 danger ——
                          // 危险项不另造一种控件，用户按位置就能找到它。
                          PopupMenuItem<String>(
                            value: 'delete',
                            child: Text(
                              '删除宠物档案',
                              style: TextStyle(color: T.danger),
                            ),
                          ),
                        ],
                  ),
            orElse: () => const SizedBox.shrink(),
          ),
        ],
      ),
      body: async.when(
        loading: () => const _DetailSkeleton(),
        error: (Object e, StackTrace _) => _ErrorBox(message: '$e'),
        data: (PetCardData? d) {
          if (d == null) {
            return const _ErrorBox(message: '这只宠物的档案不见了，可能已被删除。');
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(
              T.pagePadding,
              8,
              T.pagePadding,
              40,
            ),
            children: <Widget>[
              _HeroCard(card: d),
              const SizedBox(height: T.s3),
              const _SectionLabel('基础信息'),
              _InfoCard(card: d),
              const SizedBox(height: T.s3),
              const _SectionLabel('健康要点'),
              _HealthCard(card: d),
              const SizedBox(height: T.s5),
              const SizedBox(height: T.s3),
              const _SectionLabel('近 7 天'),
              _WeeklyCard(petId: petId),
              const _SectionLabel('记录'),
              _Entries(petId: petId, petName: d.pet.name),
            ],
          );
        },
      ),
    );
  }
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({required this.card});

  final PetCardData card;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.hairline),
        boxShadow: T.elev1,
      ),
      child: Row(
        children: <Widget>[
          PetAvatar(
            species: card.pet.species,
            avatarPath: card.pet.avatarPath,
            size: 64,
            radius: 20,
          ),
          const SizedBox(width: T.s4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  card.pet.name,
                  style: const TextStyle(
                    fontSize: T.h2,
                    fontWeight: FontWeight.w600,
                    color: T.ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  card.subtitle,
                  style: const TextStyle(
                    fontSize: T.bodyS,
                    color: T.ink2,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    _Chip(
                      text: card.hasWeight ? card.weightText : '未记录体重',
                      tone: card.isWeightExpired ? T.warn : T.ink2,
                    ),
                    if (card.pet.neutered) ...<Widget>[
                      const SizedBox(width: 6),
                      _Chip(text: '已绝育', tone: T.success),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.card});

  final PetCardData card;

  @override
  Widget build(BuildContext context) {
    final pet = card.pet;
    final List<List<String>> rows = <List<String>>[
      <String>['物种', card.speciesName],
      if ((pet.breed ?? '').isNotEmpty) <String>['品种', pet.breed!],
      <String>['性别', _sexLabel(pet.sex)],
      <String>['出生日期', _dateText(pet.birthDate)],
      <String>['年龄', card.ageLabel.isEmpty ? '—' : card.ageLabel],
      <String>['领养日期', _dateText(pet.adoptedDate)],
      <String>['绝育', pet.neutered ? _neuteredText(pet.neuteredAt) : '未绝育'],
      if ((pet.colorNote ?? '').isNotEmpty) <String>['毛色', pet.colorNote!],
      if ((pet.chipId ?? '').isNotEmpty) <String>['芯片号', pet.chipId!],
    ];

    return _Card(
      child: Column(
        children: <Widget>[
          for (int i = 0; i < rows.length; i++)
            _KvRow(
              label: rows[i][0],
              value: rows[i][1],
              showDivider: i != rows.length - 1,
            ),
        ],
      ),
    );
  }
}

class _HealthCard extends StatelessWidget {
  const _HealthCard({required this.card});

  final PetCardData card;

  @override
  Widget build(BuildContext context) {
    final pet = card.pet;
    final bool empty =
        (pet.allergies ?? '').isEmpty &&
        (pet.medicalHistory ?? '').isEmpty &&
        (pet.specialNotes ?? '').isEmpty;

    if (empty) {
      return _Card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                '还没填过敏史和既往病史',
                style: TextStyle(fontSize: T.body, color: T.ink2),
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              '就诊时医生会问这些。填一次，以后每次都能直接给医生看。',
              style: TextStyle(fontSize: T.caption, color: T.ink3Text, height: 1.6),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        PetFormPage(existing: pet, focusHealth: true),
                  ),
                ),
                child: const Text('补上健康信息'),
              ),
            ),
            const SizedBox(height: 4),
          ],
        ),
      );
    }

    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if ((pet.allergies ?? '').isNotEmpty)
            _LongRow(label: '过敏史', value: pet.allergies!),
          if ((pet.medicalHistory ?? '').isNotEmpty)
            _LongRow(label: '既往病史', value: pet.medicalHistory!),
          if ((pet.specialNotes ?? '').isNotEmpty)
            _LongRow(label: '注意事项', value: pet.specialNotes!),
        ],
      ),
    );
  }
}

/// 近 7 天概览。
///
/// 为什么放在详情页而不是首页：首页要回答"今天怎么办"，
/// 这里是"这一周怎么样"，属于回看，跟着档案走更合理。
class _WeeklyCard extends ConsumerStatefulWidget {
  const _WeeklyCard({required this.petId});

  final String petId;

  @override
  ConsumerState<_WeeklyCard> createState() => _WeeklyCardState();
}

class _WeeklyCardState extends ConsumerState<_WeeklyCard> {
  SevenDaySummary? _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final SevenDaySummary s = await ref
        .read(petRepositoryProvider)
        .weeklySummary(widget.petId);
    if (mounted) setState(() => _data = s);
  }

  @override
  Widget build(BuildContext context) {
    final SevenDaySummary? s = _data;
    if (s == null) {
      return const SkeletonBlock(height: 96);
    }
    if (!s.hasAny) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: T.surface,
          borderRadius: BorderRadius.circular(T.rCard),
          border: Border.all(color: T.hairline),
        ),
        child: const Text(
          '这一周还没有记录。每天记两笔（喝了多少、吃了多少），'
          '一周后这里会告诉你它这一周的真实节奏。',
          style: TextStyle(fontSize: T.bodyS, height: 1.6, color: T.ink2),
        ),
      );
    }

    final List<(String, String)> items = <(String, String)>[
      if (s.weightText != null) ('体重', s.weightText!),
      ('补水', s.waterText),
      ('进食', s.foodText),
      if (s.stoolText != null) ('排便', s.stoolText!),
    ];

    return Container(
      width: double.infinity,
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
              Text(
                s.loggedDaysText,
                style: const TextStyle(
                  fontSize: T.bodyS,
                  fontWeight: FontWeight.w600,
                  color: T.ink,
                ),
              ),
              const Spacer(),
              Text(
                s.todayText,
                style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: <Widget>[
              for (final (String label, String value) in items)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: T.surfaceAlt,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        label,
                        style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        value,
                        style: const TextStyle(
                          fontSize: T.bodyS,
                          fontWeight: FontWeight.w600,
                          color: T.ink,
                          fontFeatures: T.tabular,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Entries extends StatelessWidget {
  const _Entries({required this.petId, required this.petName});

  final String petId;
  final String petName;

  @override
  Widget build(BuildContext context) {
    return _Card(
      child: Column(
        children: <Widget>[
          _EntryRow(
            asset: PetIconAssets.stats,
            label: '健康时间轴',
            note: '就诊、检查、体重都在这里',
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => TimelinePage(petId: petId, petName: petName),
              ),
            ),
          ),
          const Divider(height: 1, indent: 60, color: T.hairline),
          _EntryRow(
            asset: PetIconAssets.vaccine,
            label: '疫苗与驱虫',
            note: '下次什么时候该做',
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => HealthCarePage(petId: petId, petName: petName),
              ),
            ),
          ),
          const Divider(height: 1, indent: 60, color: T.hairline),
          _EntryRow(
            asset: PetIconAssets.medication,
            label: '用药',
            note: '按兽医处方换算、记录每次给药',
            onTap: () => openMedicationPage(context, petId),
          ),
          const Divider(height: 1, indent: 60, color: T.hairline),
          _EntryRow(
            asset: PetIconAssets.weight,
            label: '体重趋势',
            note: '曲线比单次数字更能说明问题',
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(builder: (_) => WeightPage(petId: petId)),
            ),
          ),
          const Divider(height: 1, indent: 60, color: T.hairline),
          _EntryRow(
            asset: PetIconAssets.feeding,
            label: '喂食计划',
            note: '按体重算每天吃多少',
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => FeedingPage(petId: petId),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({
    required this.asset,
    required this.label,
    required this.note,
    required this.onTap,
  });

  /// 语义图标资源（取自 [PetIconAssets]）。
  final String asset;
  final String label;
  final String note;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(T.rInput),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: <Widget>[
            // 位图本身就带彩色描边与淡填充，再套一圈 brandSoft 底会把
            // 图标压成一块暖色团；这里改成无底衬 + 24dp，和其他页一致。
            // 盒子从 32 抬到 48：图标还是 28，长的只是行首留白，
            // 让这一行的可点高度对齐 Material 的 48 下限（A11Y-03）。
            SizedBox(
              width: 48,
              height: 48,
              child: Center(child: PetIcon(asset, size: 28)),
            ),
            const SizedBox(width: T.s3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: T.body,
                      fontWeight: FontWeight.w500,
                      color: T.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    note,
                    style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, size: 18, color: T.ink3Text),
          ],
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.hairline),
        boxShadow: T.elev1,
      ),
      child: child,
    );
  }
}

class _KvRow extends StatelessWidget {
  const _KvRow({
    required this.label,
    required this.value,
    required this.showDivider,
  });

  final String label;
  final String value;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 11),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SizedBox(
                width: 76,
                child: Text(
                  label,
                  style: const TextStyle(fontSize: T.bodyS, color: T.ink2),
                ),
              ),
              Expanded(
                child: Text(
                  value,
                  style: const TextStyle(
                    fontSize: T.bodyS,
                    color: T.ink,
                    height: 1.5,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (showDivider) const Divider(height: 1, color: T.hairline),
      ],
    );
  }
}

class _LongRow extends StatelessWidget {
  const _LongRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: const TextStyle(
              fontSize: T.bodyS,
              color: T.ink,
              height: 1.6,
            ),
          ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.text, required this.tone});

  final String text;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(text, style: TextStyle(fontSize: T.caption, color: tone)),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 2, bottom: 8),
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

class _ErrorBox extends StatelessWidget {
  const _ErrorBox({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.error_outline, size: 28, color: T.warn),
            const SizedBox(height: 10),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: T.bodyS,
                color: T.ink2,
                height: 1.6,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 首帧骨架：比一个裸 spinner 更能说明「这里马上有内容」。
class _DetailSkeleton extends StatelessWidget {
  const _DetailSkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(T.pagePadding, 8, T.pagePadding, 40),
      children: <Widget>[
        for (final double h in <double>[104, 180, 92, 176])
          Container(
            height: h,
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: T.surface,
              borderRadius: BorderRadius.circular(T.rCard),
              border: Border.all(color: T.hairline),
            ),
          ),
      ],
    );
  }
}


String _sexLabel(String? sex) {
  switch (sex) {
    case 'male':
      return '公';
    case 'female':
      return '母';
    default:
      return '未填';
  }
}

String _dateText(int? ms) {
  if (ms == null) return '未填';
  final DateTime d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${d.year}-${_two(d.month)}-${_two(d.day)}';
}

String _neuteredText(int? ms) {
  if (ms == null) return '已绝育';
  final DateTime d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '已绝育 · ${d.year}-${_two(d.month)}';
}

String _two(int v) => v < 10 ? '0$v' : '$v';
