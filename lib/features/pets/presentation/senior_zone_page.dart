import 'package:flutter/material.dart';

import '../../../data/db/app_database.dart';
import '../../analytics/data/analytics_repository.dart';
import '../../reminders/domain/repeat_rule.dart';
import '../../../theme/app_theme.dart';
import '../data/senior_repository.dart';
import '../domain/senior_care_rules.dart';
import '../domain/senior_home_care.dart';
import '../domain/senior_questionnaire.dart';

/// 老年专区（FUT-001 口径③④⑤的落地界面）。
///
/// 只在老年宠物身上出现：入口挂在今日页的老年提示条与档案页的老年标识旁，
/// 非老年宠物看不到这个页面，也就不会收到老年提醒（计划由
/// `SeniorRepository.ensurePlans` 只对老年宠物种）。
///
/// 这一页的立场：**不诊断**。问卷只记趋势，体重只报相对变化，体检只报到期日。
class SeniorZonePage extends StatefulWidget {
  const SeniorZonePage({
    super.key,
    required this.db,
    required this.petId,
    required this.petName,
  });

  final AppDatabase db;
  final String petId;
  final String petName;

  @override
  State<SeniorZonePage> createState() => _SeniorZonePageState();
}

class _SeniorZonePageState extends State<SeniorZonePage> {
  SeniorRepository get _repo => SeniorRepository(widget.db);

  SeniorSnapshot? _snap;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    // senior_zone_viewed（PRD §7）：只记「打开了老年专区」。
    AnalyticsRepository(widget.db).log(AnalyticsEvent.seniorZoneViewed);
    _load();
  }

  Future<void> _load() async {
    final SeniorSnapshot snap = await _repo.load(widget.petId);
    // 进老年专区就把该有的计划补齐（幂等，已有的不重复种）。
    await _repo.ensurePlans(widget.petId);
    final SeniorSnapshot after = await _repo.load(widget.petId);
    if (!mounted) return;
    setState(() {
      _snap = after.isSenior ? after : snap;
      _loading = false;
    });
  }

  Future<void> _openCheckIn(CheckInKind kind) async {
    final SeniorSnapshot? snap = _snap;
    if (snap == null) return;
    final Map<String, int>? levels = await showModalBottomSheet<Map<String, int>>(
      context: context,
      // 弹层要顶到状态栏下面，不能压住手势条（PLAT-02）。
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: T.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (BuildContext c) => _CheckInSheet(
        species: snap.species,
        kind: kind,
        initial: kind == CheckInKind.joint ? snap.lastJoint : snap.lastCognitive,
      ),
    );
    if (levels == null) return;
    await _repo.saveSession(
      petId: widget.petId,
      kind: kind,
      levels: levels,
    );
    // questionnaire_completed（PRD §7）：交了一期问卷。只记「交了」，
    // 不记任何一项的分数 —— 那是内容值。
    await AnalyticsRepository(widget.db).log(
      AnalyticsEvent.questionnaireCompleted,
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final SeniorSnapshot? snap = _snap;
    return Scaffold(
      backgroundColor: T.canvas,
      appBar: AppBar(
        backgroundColor: T.canvas,
        surfaceTintColor: Colors.transparent,
        title: Text('${widget.petName} · 老年照护'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : snap == null
              ? const Center(child: Text('读不到这份档案'))
              : ListView(
                  padding: EdgeInsets.fromLTRB(T.pagePadding, 4, T.pagePadding, 32),
                  children: <Widget>[
                    _headerCard(snap),
                    const SizedBox(height: T.s3),
                    _weightCard(snap),
                    const SizedBox(height: T.s3),
                    _reminderCard(snap),
                    const SizedBox(height: T.s3),
                    _trendCard(snap),
                    const SizedBox(height: T.s3),
                    _homeCareCard(snap),
                  ],
                ),
    );
  }

  Widget _headerCard(SeniorSnapshot snap) {
    final String? age = snap.ageText;
    final int? months = snap.checkupIntervalMonths;
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                '老年照护',
                style: TextStyle(
                  fontSize: T.h3,
                  fontWeight: FontWeight.w600,
                  color: T.ink,
                ),
              ),
              if (age != null) ...<Widget>[
                const SizedBox(width: 8),
                Text(age, style: TextStyle(fontSize: T.bodyS, color: T.ink2)),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Text(
            months == null
                ? '这些提醒按老年期口径给出，只作提示，具体方案请与兽医商定。'
                : '体检约每 $months 个月一次'
                    '${snap.species == 'cat' && (snap.ageMonths ?? 0) >= kCatVeryOldMonths ? '（猫满 15 岁后加密）' : ''}；'
                    '称重每 $kSeniorWeighIntervalDays 天；关节问卷每月；认知问卷每半年。',
            style: TextStyle(fontSize: T.bodyS, color: T.ink2, height: 1.6),
          ),
        ],
      ),
    );
  }

  Widget _weightCard(SeniorSnapshot snap) {
    final WeightChange change = snap.weightChange;
    final String? changeText = change.text;
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _sectionTitle('体重'),
          const SizedBox(height: 6),
          Text(
            change.latestGrams == null
                ? '还没有称重记录'
                : '最新 ${(change.latestGrams! / 1000).toStringAsFixed(2)} kg'
                    '${change.referenceGrams == null ? '' : ' · 参考上次 ${(change.referenceGrams! / 1000).toStringAsFixed(2)} kg'}',
            style: TextStyle(fontSize: T.body, color: T.ink, height: 1.5),
          ),
          if (changeText != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              changeText,
              style: TextStyle(
                fontSize: T.bodyS,
                height: 1.5,
                color: change.level == WeightChangeLevel.strong
                    ? T.danger
                    : T.ink2,
                fontWeight: change.level == WeightChangeLevel.strong
                    ? FontWeight.w600
                    : FontWeight.w400,
              ),
            ),
          ],
          if (snap.weighHint == WeighCadenceHint.weeklySuggested) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              '可以考虑每周称一次（周期仍是两周，这里只是提示）。',
              style: TextStyle(fontSize: T.bodyS, color: T.ink2, height: 1.5),
            ),
          ],
        ],
      ),
    );
  }

  Widget _reminderCard(SeniorSnapshot snap) {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _sectionTitle('该做的事'),
          const SizedBox(height: 8),
          _planRow(
            title: '全面体检',
            subtitle: snap.checkupPlan == null
                ? '还没有这条提醒'
                : _dueText(snap.checkupPlan!),
          ),
          _planRow(
            title: '称重',
            subtitle:
                snap.weighPlan == null ? '还没有这条提醒' : _dueText(snap.weighPlan!),
          ),
          _checkInRow(
            snap: snap,
            kind: CheckInKind.joint,
            title: '关节与活动问卷',
            subtitle: snap.jointDue
                ? '本月还没填'
                : _lastText(snap.lastJoint, '上一期'),
            onTap: () => _openCheckIn(CheckInKind.joint),
          ),
          _checkInRow(
            snap: snap,
            kind: CheckInKind.cognitive,
            title: '认知与行为问卷',
            subtitle: snap.cognitiveDue
                ? '这半年还没填'
                : _lastText(snap.lastCognitive, '上一期'),
            onTap: () => _openCheckIn(CheckInKind.cognitive),
          ),
        ],
      ),
    );
  }

  Widget _trendCard(SeniorSnapshot snap) {
    final CheckInTrend joint = computeCheckInTrend(<CheckInSession>[
      if (snap.lastJoint != null) snap.lastJoint!,
    ]);
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _sectionTitle('趋势'),
          const SizedBox(height: 6),
          Text(
            snap.lastJoint == null
                ? '填过两次问卷后，这里会显示比上一期的变化。'
                : '最近一期关节问卷：${snap.lastJoint!.abnormalCount} / '
                    '${snap.lastJoint!.itemCount} 项有困难。'
                    '${joint.advice ?? ''}',
            style: TextStyle(fontSize: T.bodyS, color: T.ink2, height: 1.6),
          ),
        ],
      ),
    );
  }

  Widget _homeCareCard(SeniorSnapshot snap) {
    final List<HomeCareTip> tips = homeCareTipsFor(snap.species);
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _sectionTitle('居家照护 ${tips.length} 条'),
          const SizedBox(height: 8),
          for (int i = 0; i < tips.length; i++) ...<Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SizedBox(
                  width: 22,
                  child: Text(
                    '${i + 1}.',
                    style: TextStyle(fontSize: T.bodyS, color: T.ink3Text),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        tips[i].title,
                        style: TextStyle(
                          fontSize: T.bodyS,
                          color: T.ink,
                          fontWeight: FontWeight.w600,
                          height: 1.5,
                        ),
                      ),
                      Text(
                        tips[i].detail,
                        style: TextStyle(
                          fontSize: T.caption,
                          color: T.ink2,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (i != tips.length - 1) const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }

  Widget _planRow({required String title, required String subtitle}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Text(
              title,
              style: TextStyle(fontSize: T.bodyS, color: T.ink, height: 1.5),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            subtitle,
            style: TextStyle(fontSize: T.caption, color: T.ink3Text),
          ),
        ],
      ),
    );
  }

  Widget _checkInRow({
    required SeniorSnapshot snap,
    required CheckInKind kind,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final List<CheckInItem> items =
        checkInItems(kind: kind, species: snap.species);
    if (items.isEmpty) return const SizedBox.shrink();
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(T.rCard),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    style:
                        TextStyle(fontSize: T.bodyS, color: T.ink, height: 1.5),
                  ),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: T.caption, color: T.ink3Text),
                  ),
                ],
              ),
            ),
            Text(
              '填写',
              style: TextStyle(
                fontSize: T.caption,
                color: T.brandInk,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _dueText(Plan plan) {
    final DateTime due = DateTime.fromMillisecondsSinceEpoch(plan.nextDueAt);
    final int days = DateTime(due.year, due.month, due.day)
        .difference(DateTime(
          _snap?.now.year ?? due.year,
          _snap?.now.month ?? due.month,
          _snap?.now.day ?? due.day,
        ))
        .inDays;
    final String repeat = describeRepeatRule(plan.repeatRule);
    if (days < 0) return '已过 ${-days} 天 · $repeat';
    if (days == 0) return '就是今天 · $repeat';
    return '还有 $days 天 · $repeat';
  }

  String _lastText(CheckInSession? s, String prefix) {
    if (s == null) return '还没填过';
    final DateTime at = DateTime.fromMillisecondsSinceEpoch(s.takenAtMs);
    return '$prefix：${at.year}-${at.month.toString().padLeft(2, '0')}-'
        '${at.day.toString().padLeft(2, '0')}';
  }

  Widget _sectionTitle(String text) => Text(
        text,
        style: TextStyle(
          fontSize: T.h3,
          fontWeight: FontWeight.w600,
          color: T.ink,
        ),
      );

  Widget _card({required Widget child}) => Container(
        padding: EdgeInsets.all(T.s4),
        decoration: BoxDecoration(
          color: T.surface,
          borderRadius: BorderRadius.circular(T.rCard),
          border: Border.all(color: T.hairline),
        ),
        child: child,
      );
}

/// 一期问卷的填写面板。点「保存」后返回 true。
class _CheckInSheet extends StatefulWidget {
  const _CheckInSheet({
    required this.species,
    required this.kind,
    this.initial,
  });

  final String species;
  final CheckInKind kind;
  final CheckInSession? initial;

  @override
  State<_CheckInSheet> createState() => _CheckInSheetState();
}

class _CheckInSheetState extends State<_CheckInSheet> {
  final Map<String, int> _levels = <String, int>{};

  @override
  void initState() {
    super.initState();
    // 默认全部「正常」：填问卷时通常只需改有变化的那几项。
    for (final CheckInItem item
        in checkInItems(kind: widget.kind, species: widget.species)) {
      _levels[item.key] = CheckInLevel.normal.score;
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<CheckInItem> items =
        checkInItems(kind: widget.kind, species: widget.species);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(T.pagePadding, 16, T.pagePadding,
            16 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '${widget.kind.label}问卷',
              style: TextStyle(
                fontSize: T.h2,
                fontWeight: FontWeight.w600,
                color: T.ink,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '按最近一个月的情况选。只记趋势，不诊断。',
              style: TextStyle(fontSize: T.caption, color: T.ink2),
            ),
            const SizedBox(height: 12),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    for (final CheckInItem item in items) _itemRow(item),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const Key('senior-checkin-save'),
                // 把这一期的答案交回去，由页面写库 —— 面板本身不碰 db。
                onPressed: () => Navigator.pop(context, _levels),
                child: const Text('保存这一期'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _itemRow(CheckInItem item) {
    final int level = _levels[item.key] ?? 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            item.label,
            style: TextStyle(
              fontSize: T.bodyS,
              color: T.ink,
              fontWeight: FontWeight.w600,
              height: 1.4,
            ),
          ),
          if (item.hint != null)
            Text(
              item.hint!,
              style: TextStyle(fontSize: T.caption, color: T.ink3Text),
            ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (final CheckInLevel l in CheckInLevel.values)
                GestureDetector(
                  key: Key('senior-level-${item.key}-${l.score}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _levels[item.key] = l.score),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 40),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: level == l.score ? T.brandSoft : T.surfaceAlt,
                      borderRadius: BorderRadius.circular(T.rPill),
                      border: Border.all(
                        color: level == l.score ? T.brandInk : T.hairline,
                      ),
                    ),
                    child: Text(
                      l.label,
                      style: TextStyle(
                        fontSize: T.caption,
                        color: level == l.score ? T.brandInk : T.ink2,
                        fontWeight: level == l.score
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
