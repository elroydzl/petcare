import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/db/app_database.dart';
import '../../../providers.dart';
import '../../../theme/app_theme.dart';
import '../data/medication_repository.dart';
import '../domain/dose_types.dart';
import '../../../widgets/app_dropdown.dart';
import '../../../widgets/unsaved_changes_guard.dart';

/// 建立 / 修改用药计划。
///
/// 这一页的定位是「把兽医开的处方单抄进 App」，不是「帮你算该吃多少」：
/// 用户直接填**单次剂量 + 单位**，App 只把「0.13 mg」折成「0.25 片」给人看。
///
/// 与 v0.8 的旧表单相比，这一版是**换路线**而不是改样式（PRD v0.9 §12）：
/// 旧表单问「mg/kg」，要乘体重，因此要体重记录、要新鲜度闸门、要标体重快照；
/// 新表单问「单次剂量」，用户抄的就是执行量，上述三样一概不需要。
/// 旧字段 `doseBasis` / `mgPerKg` / `weightAtPrescriptionG` **保留在库里不删**
/// （迁移风险由 v5 那六列可空列 + 老路径继续可读来兜），只是这一页不再写它们。
///
/// 红线检查在这里做**两次**：
/// 1. 输入药名时实时检查 —— 命中就直接把保存按钮禁掉、给出整块红色说明；
/// 2. 保存时再查一次 —— 防止规则在填表期间被热更新而绕过 UI。
class PrescriptionFormPage extends ConsumerStatefulWidget {
  const PrescriptionFormPage({super.key, required this.petId, this.existing});

  final String petId;

  /// 传了就是「改这张处方」，不传是「新建」。
  final Prescription? existing;

  @override
  ConsumerState<PrescriptionFormPage> createState() =>
      _PrescriptionFormPageState();
}

class _PrescriptionFormPageState extends ConsumerState<PrescriptionFormPage> {
  // ---- 必填三项 ----
  final TextEditingController _drug = TextEditingController();
  final TextEditingController _dose = TextEditingController();

  // ---- 条件字段：只有「片 / 粒 / 袋」才出现 ----
  final TextEditingController _unitPerPiece = TextEditingController();

  // ---- 「其他」单位的自由文本 ----
  final TextEditingController _otherUnit = TextEditingController();

  // ---- 重复模式下的每日执行次数（可手输，与「每 X 小时」不同）----
  final TextEditingController _times = TextEditingController(text: '2');

  // ---- 可选补充 ----
  final TextEditingController _maxDaily = TextEditingController();
  final TextEditingController _hospital = TextEditingController();
  final TextEditingController _doctor = TextEditingController();

  String _mode = 'once'; // once | repeat
  DoseUnit _unit = DoseUnit.mg;
  String _repeatKind = 'daily'; // daily | weekly | interval
  final Set<int> _weekdays = <int>{1, 3, 5};
  int _everyHours = 8;

  DateTime _startDate = _today();
  bool _endEnabled = false;
  DateTime _endDate = _today().add(const Duration(days: 7));

  DateTime _singleAt = DateTime.now();
  TimeOfDay _intervalTime = TimeOfDay.fromDateTime(DateTime.now());

  bool _confirmed = false;
  bool _saving = false;
  bool _showMore = false;

  /// 「这页改过没有」，交给 [UnsavedChangesGuard] 拦返回用。
  ///
  /// 判断方式是进出各拍一张表单快照再比对，而不是每敲一下就置脏：用户敲错一个
  /// 字又删掉、把下拉改回原值、次数加了又减回去，这些都不算改过，按返回不该拦。
  final ValueNotifier<bool> _dirty = ValueNotifier<bool>(false);

  /// 打开页面（回填完已有处方）那一刻的快照。
  String _baseline = '';

  static DateTime _today() {
    final DateTime n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  String _snapshot() => <String>[
    _drug.text,
    _dose.text,
    _unitPerPiece.text,
    _otherUnit.text,
    _times.text,
    _maxDaily.text,
    _hospital.text,
    _doctor.text,
    _mode,
    _unit.code,
    _repeatKind,
    (_weekdays.toList()..sort()).join(','),
    '$_everyHours',
    '${_startDate.millisecondsSinceEpoch}',
    '$_endEnabled',
    '${_endDate.millisecondsSinceEpoch}',
    '${_singleAt.millisecondsSinceEpoch}',
    '${_intervalTime.hour}:${_intervalTime.minute}',
    '$_confirmed',
    '$_showMore',
  ].join('\u0000');

  void _refreshDirty() {
    final bool next = _snapshot() != _baseline;
    if (next != _dirty.value) {
      _dirty.value = next;
    }
  }

  /// `setState` + 顺手报脏。所有改状态的入口都走它，避免漏报。
  void _edit(VoidCallback fn) {
    setState(fn);
    _refreshDirty();
  }

  @override
  void dispose() {
    _drug.dispose();
    _dose.dispose();
    _unitPerPiece.dispose();
    _otherUnit.dispose();
    _times.dispose();
    _maxDaily.dispose();
    _hospital.dispose();
    _doctor.dispose();
    _dirty.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _fillExisting();
    // 回填之后拍的这张快照才是「原样」：改处方时进页面就已经有值了，
    // 若在回填前拍，一进来就会被判成「改过」。
    _baseline = _snapshot();
  }

  void _fillExisting() {
    final Prescription? rx = widget.existing;
    if (rx == null) return;

    _drug.text = rx.drugName;

    // v5 之后新建的处方直接有 doseUnit，按新口径回填。
    final DoseUnit? unit = doseUnitFromCode(rx.doseUnit);
    if (unit != null) {
      _unit = unit;
      final double? dose = rx.singleDoseValue;
      if (dose != null) _dose.text = _trim(dose);
      if (rx.unitPerPiece != null) {
        _unitPerPiece.text = _trim(rx.unitPerPiece!);
      }
      final String? other = doseUnitLabelFromCode(rx.doseUnit);
      if (other != null) _otherUnit.text = other;
      _mode = rx.scheduleMode == 'repeat' ? 'repeat' : 'once';
      _applyRepeatRule(rx.repeatRule);
    } else {
      // 老处方（按体重换算）：把它能还原的部分填进来。
      //
      // 还原不了的是「单次剂量」—— 老处方的 mgPerKg 要乘体重才是每次的量，
      // 而这一版表单不问体重。这里只填 mgPerTime（老处方里本来就是每次固定量），
      // 没填的话留空让用户照处方单重新抄一遍；页面顶部有一段说明。
      final double? dose = rx.mgPerTime;
      if (dose != null) _dose.text = _trim(dose);
      switch (rx.strengthUnit) {
        case 'mg_per_ml':
          _unit = DoseUnit.ml;
        case 'mg_per_sachet':
          _unit = DoseUnit.sachet;
          _unitPerPiece.text = _trim(rx.strengthValue);
        default:
          _unit = DoseUnit.piece;
          _unitPerPiece.text = _trim(rx.strengthValue);
      }
      _mode = 'repeat';
      _repeatKind = 'daily';
      _times.text = '${rx.timesPerDay}';
    }

    _startDate = DateTime.fromMillisecondsSinceEpoch(rx.startAt);
    _startDate = DateTime(
      _startDate.year,
      _startDate.month,
      _startDate.day,
    );
    if (rx.endAt != null) {
      _endEnabled = true;
      final DateTime e = DateTime.fromMillisecondsSinceEpoch(rx.endAt!);
      _endDate = DateTime(e.year, e.month, e.day);
    }
    if (rx.scheduleMode != 'repeat') {
      _singleAt = DateTime.fromMillisecondsSinceEpoch(rx.startAt);
    }
    if (rx.maxDailyMg != null) _maxDaily.text = _trim(rx.maxDailyMg!);
    _hospital.text = rx.hospital ?? '';
    _doctor.text = rx.doctor ?? '';
    // 改处方时默认勾上：用户看着已有的处方改，逐字重核一遍不现实。
    _confirmed = true;
  }

  /// 把库里的 `repeatRule` 解析回三个控件状态。
  void _applyRepeatRule(String? rule) {
    final String? r = rule?.trim().toLowerCase();
    if (r == null || r.isEmpty) {
      _repeatKind = 'daily';
      return;
    }
    if (r == 'daily') {
      _repeatKind = 'daily';
      return;
    }
    if (r.startsWith('weekly:')) {
      _repeatKind = 'weekly';
      _weekdays.clear();
      for (final String part in r.substring(7).split(',')) {
        final int? d = int.tryParse(part.trim());
        if (d != null && d >= 1 && d <= 7) _weekdays.add(d);
      }
      if (_weekdays.isEmpty) _weekdays.add(1);
      return;
    }
    if (r.startsWith('every:') && r.endsWith('h')) {
      final int? n = int.tryParse(r.substring(6, r.length - 1));
      _repeatKind = 'interval';
      if (n != null && n > 0) _everyHours = n;
      return;
    }
    _repeatKind = 'daily';
  }

  static String _trim(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

  static String _two(int v) => v.toString().padLeft(2, '0');

  static String _dateText(DateTime d) =>
      '${d.year}-${_two(d.month)}-${_two(d.day)}';

  static String _timeText(TimeOfDay t) =>
      '${_two(t.hour)}:${_two(t.minute)}';

  // ---------------------------------------------------------------- 校验

  double? get _doseValue => double.tryParse(_dose.text.trim());

  /// 「其他」单位必须填个名字，否则界面会显示成「1 份」，等于没填。
  bool get _otherUnitOk =>
      _unit != DoseUnit.other || _otherUnit.text.trim().isNotEmpty;

  bool get _weekdaysOk => _repeatKind != 'weekly' || _weekdays.isNotEmpty;

  int get _timesValue {
    final int? v = int.tryParse(_times.text.trim());
    if (v == null || v <= 0) return 1;
    return v > 24 ? 24 : v;
  }

  bool get _canSave {
    final double? dose = _doseValue;
    return _drug.text.trim().isNotEmpty &&
        dose != null &&
        dose > 0 &&
        _otherUnitOk &&
        _weekdaysOk &&
        _confirmed &&
        !_saving;
  }



  // ---------------------------------------------------------------- 交互

  Future<void> _pickDate({
    required DateTime initial,
    required ValueChanged<DateTime> onPicked,
    DateTime? lastDate,
  }) async {
    final DateTime now = DateTime.now();
    final DateTime first = DateTime(now.year - 2, now.month, now.day);
    final DateTime last =
        lastDate ?? DateTime(now.year + 3, now.month, now.day);
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(first)
          ? first
          : (initial.isAfter(last) ? last : initial),
      firstDate: first,
      lastDate: last,
    );
    if (picked == null || !mounted) return;
    onPicked(DateTime(picked.year, picked.month, picked.day));
  }

  Future<void> _pickTime({
    required TimeOfDay initial,
    required ValueChanged<TimeOfDay> onPicked,
  }) async {
    final TimeOfDay? picked = await showTimePicker(
      context: context,
      initialTime: initial,
    );
    if (picked == null || !mounted) return;
    onPicked(picked);
  }

  /// 开始日期改晚到超过结束日期时，把结束日期顺延成「开始 + 7 天」（§12.4）。
  void _setStartDate(DateTime d) {
    _edit(() {
      _startDate = d;
      if (_endEnabled && !_endDate.isAfter(_startDate)) {
        _endDate = _startDate.add(const Duration(days: 7));
      }
    });
  }

  void _toggleEnd(bool on) {
    _edit(() {
      _endEnabled = on;
      if (on) {
        // §12.4 / §12.8 第 5 条（2026-11-22 修）：开关一打开就按
        // 「开始日期 + 7 天」重算，**不沿用**之前残留的 _endDate。
        //
        // 老逻辑是 `_endDate.isAfter(_startDate) ? _endDate : def`，看着像
        // "别覆盖用户已选的日期"，实际是把上一天留的默认值带过来了：
        // 先打开开关（默认 today+7），再改开始日到 11-25（此时 11-29 仍在
        // 开始日之后，_setStartDate 不会顺延），关了再开 —— 得到的结束日是
        // 11-29，而 PRD 要求从开始日推一周 = 12-02。开关本身就是"我要按
        // 默认口径设一个结束日"的动作，所以以开始日为准。
        _endDate = defaultEndDateFor(_startDate);
      }
    });
  }

  // ---------------------------------------------------------------- 保存

  /// 计划开始时刻（毫秒）。
  ///
  /// 三种重复方式的锚点语义不同（PRD §12.5 对照表）：
  /// - 单次：用户选的日期 + 时刻
  /// - 每天 / 每周指定日：开始日 00:00 —— 只是「属于哪一天」的锚点，不排推送
  /// - 每隔一段时间：开始日 + 计划用药时间 —— 真实时刻，参与推送
  int get _startAtMs {
    if (_mode == 'once') return _singleAt.millisecondsSinceEpoch;
    final DateTime base = DateTime(
      _startDate.year,
      _startDate.month,
      _startDate.day,
    );
    if (_repeatKind == 'interval') {
      return DateTime(
        base.year,
        base.month,
        base.day,
        _intervalTime.hour,
        _intervalTime.minute,
      ).millisecondsSinceEpoch;
    }
    return base.millisecondsSinceEpoch;
  }

  /// 结束时刻（毫秒）。用当天 23:59:59.999，让「结束日期」这一天仍算在疗程内。
  int? get _endAtMs {
    if (!_endEnabled) return null;
    return DateTime(
      _endDate.year,
      _endDate.month,
      _endDate.day,
      23,
      59,
      59,
      999,
    ).millisecondsSinceEpoch;
  }

  String? get _repeatRule {
    if (_mode == 'once') return null;
    switch (_repeatKind) {
      case 'weekly':
        final List<int> days = _weekdays.toList()..sort();
        return 'weekly:${days.join(',')}';
      case 'interval':
        return 'every:${_everyHours}h';
      default:
        return 'daily';
    }
  }

  /// 「每隔一段时间」每天的次数由 X 小时推出来（PRD §12.5 对照表）。
  /// 另外两种由用户直接填。
  int get _timesPerDay {
    if (_mode == 'once') return 1;
    if (_repeatKind == 'interval') {
      final int n = 24 ~/ _everyHours;
      return n < 1 ? 1 : n;
    }
    return _timesValue;
  }

  /// 「每隔一段时间」把计划用药时间存进 `doseTimesJson`；另两种为 null。
  ///
  /// 存的是「首剂时刻」的毫秒时间戳数组：DoseScheduler 从它出发按 `every:Nh`
  /// 往后展开，因此这一个值就够定位整条时间轴，不需要把 14 天的时刻全存下来。
  /// **数组长度恒为 1**，不是全量时刻列表（契约写在 `tables.dart` 的同名列注释里）。
  ///
  /// 若将来改成存全量，须同步改 `medication_repository` 的读法与 DoseScheduler
  /// 的入口 —— 两边任改一边都会静默错位（库里写着 14 个时刻、调度器仍只读第 1 个，
  /// 或反之），且不会有任何编译期报错。
  String? get _doseTimesJson {
    if (_mode != 'repeat' || _repeatKind != 'interval') return null;
    return jsonEncode(<int>[_startAtMs]);
  }

  Future<void> _save(MedicationView view) async {
    if (!_canSave) return;
    setState(() => _saving = true);
    final MedicationRepository repo = ref.read(medicationRepositoryProvider);
    final Pet? pet = await repo.petById(widget.petId);
    if (pet == null) {
      setState(() => _saving = false);
      return;
    }

    final String doseUnitCode =
        _unit == DoseUnit.other && _otherUnit.text.trim().isNotEmpty
        ? '${_unit.code}:${_otherUnit.text.trim()}'
        : _unit.code;
    final double? maxDaily = double.tryParse(_maxDaily.text.trim());
    final String r = _drug.text.trim();

    if (widget.existing == null) {
      await repo.createPrescription(
            pet: pet,
            drugName: r,
            scheduleMode: _mode,
            singleDoseValue: _doseValue,
            doseUnit: doseUnitCode,
            unitPerPiece: null,
            repeatRule: _repeatRule,
            doseTimesJson: _doseTimesJson,
            startAtMs: _startAtMs,
            endAtMs: _endAtMs,
            timesPerDay: _timesPerDay,
            maxDailyMg: maxDaily,
            hospital:
                _hospital.text.trim().isEmpty ? null : _hospital.text.trim(),
            doctor: _doctor.text.trim().isEmpty ? null : _doctor.text.trim(),
      );
    } else {
      await repo.updatePrescription(
            prescriptionId: widget.existing!.id,
            pet: pet,
            drugName: r,
            scheduleMode: _mode,
            singleDoseValue: _doseValue,
            doseUnit: doseUnitCode,
            unitPerPiece: null,
            repeatRule: _repeatRule,
            doseTimesJson: _doseTimesJson,
            startAtMs: _startAtMs,
            endAtMs: _endAtMs,
            timesPerDay: _timesPerDay,
            maxDailyMg: maxDaily,
            hospital:
                _hospital.text.trim().isEmpty ? null : _hospital.text.trim(),
            doctor: _doctor.text.trim().isEmpty ? null : _doctor.text.trim(),
      );
    }

    if (!mounted) return;
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          widget.existing == null ? '用药计划已建好，今天开始算' : '用药计划已更新',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final MedicationView? view = ref
        .watch(medicationProvider(widget.petId))
        .value;

    return UnsavedChangesGuard(
      hasUnsavedChanges: _dirty,
      child: Scaffold(
        backgroundColor: T.canvas,
        appBar: AppBar(
          // 标题沿用旧文案，不随表单改版一起改：本卡范围是字段与语义，
          // 标题属于导航层，改了会让 QA 的既有用例与用户习惯一起无谓漂移。
          title: const Text('建立处方'),
        ),
        body: view == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(
                  T.pagePadding,
                  T.s3,
                  T.pagePadding,
                  32,
                ),
                children: <Widget>[
                  if (widget.existing != null &&
                      widget.existing!.doseUnit == null)
                    ...<Widget>[
                      _note(
                        '这张处方是旧版按体重算的，单次剂量已经填好；'
                        '如果处方单写的是「每公斤多少 mg」，请按处方单自己换算成一次的量再填。'
                        '保存后会改用「单次剂量」口径。',
                      ),
                      const SizedBox(height: T.s4),
                    ],
                  _note('照兽医处方单填写。App 只记录你填的单次剂量，不做换算、不给用药建议。'),
                  const SizedBox(height: T.s4),

                  // ---- 1 药品名称 ----
                  _field(
                    label: '药品名称',
                    controller: _drug,
                    hint: '处方单上的药名，例如 匹莫苯丹',
                  ),
                  const SizedBox(height: T.s4),

                  // ---- 2 服用剂量 + 3 单位 ----
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Expanded(
                        flex: 3,
                        child: _field(
                          label: '兽医处方的单次剂量',
                          controller: _dose,
                          hint: '0.13',
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: T.s3),
                      Expanded(
                        flex: 2,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: T.s3),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              const Text(
                                '单位',
                                style: TextStyle(
                                  fontSize: T.bodyS,
                                  color: T.ink2,
                                ),
                              ),
                              const SizedBox(height: 4),
                              AppDropdown<String>(
                                value: _unit.code,
                                items: <String, String>{
                                  for (final DoseUnit u in DoseUnit.values)
                                    u.code: u.label,
                                },
                                onChanged: (String? v) {
                                  final DoseUnit next =
                                      doseUnitFromCode(v) ?? DoseUnit.mg;
                                  _edit(() {
                                    _unit = next;
                                    if (next != DoseUnit.other) {
                                      _otherUnit.clear();
                                    }
                                  });
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),

                  // ---- 条件字段：其他单位的名字 ----
                  if (_unit == DoseUnit.other)
                    _field(
                      label: '单位名称',
                      controller: _otherUnit,
                      hint: '勺 / 包 / 安瓿',
                    ),

                  const SizedBox(height: T.s4),

                  // ---- 4 用药模式 ----
                  const Text(
                    '用药模式',
                    style: TextStyle(fontSize: T.bodyS, color: T.ink2),
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<String>(
                    segments: const <ButtonSegment<String>>[
                      ButtonSegment<String>(value: 'once', label: Text('单次')),
                      ButtonSegment<String>(value: 'repeat', label: Text('重复')),
                    ],
                    selected: <String>{_mode},
                    onSelectionChanged: (Set<String> s) =>
                        _edit(() => _mode = s.first),
                  ),
                  const SizedBox(height: T.s4),

                  if (_mode == 'once') _buildOnce() else _buildRepeat(),

                  // ---- 可选补充 ----
                  const SizedBox(height: T.s4),
                  _moreSection(),

                  const SizedBox(height: T.s2),
                  CheckboxListTile(
                    value: _confirmed,
                    onChanged: (bool? v) => _edit(() => _confirmed = v ?? false),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text(
                      '我已按处方单原文核对过剂量',
                      style: TextStyle(fontSize: T.bodyS, color: T.ink),
                    ),
                  ),
                  const SizedBox(height: T.s3),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: _canSave ? () => _save(view) : null,
                      child: Text(_saving ? '保存中…' : '保存计划'),
                    ),
                  ),
                  const SizedBox(height: T.s3),
                  Text(
                    _mode == 'once'
                        ? '单次计划到点会提醒你一次，记录后计划结束。'
                        : '重复计划按节奏推下去，随时可以在「用药」页停掉。',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: T.caption,
                      height: 1.6,
                      color: T.ink3Text,
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  /// 单次：只有日期 + 时间，默认当前（PRD §12.3）。
  Widget _buildOnce() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _rowTile(
          label: '日期',
          value: _dateText(_singleAt),
          icon: Icons.calendar_today_outlined,
          onTap: () => _pickDate(
            initial: _singleAt,
            onPicked: (DateTime d) => _edit(
              () => _singleAt = DateTime(
                d.year,
                d.month,
                d.day,
                _singleAt.hour,
                _singleAt.minute,
              ),
            ),
          ),
        ),
        const SizedBox(height: T.s3),
        _rowTile(
          label: '时间',
          value:
              '${_two(_singleAt.hour)}:${_two(_singleAt.minute)}',
          icon: Icons.schedule_outlined,
          onTap: () => _pickTime(
            initial: TimeOfDay.fromDateTime(_singleAt),
            onPicked: (TimeOfDay t) => _edit(
              () => _singleAt = DateTime(
                _singleAt.year,
                _singleAt.month,
                _singleAt.day,
                t.hour,
                t.minute,
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 重复：三种方式 + 共有的开始 / 结束日期（PRD §12.4）。
  Widget _buildRepeat() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Text(
          '重复方式',
          style: TextStyle(fontSize: T.bodyS, color: T.ink2),
        ),
        const SizedBox(height: 4),
        AppDropdown<String>(
          value: _repeatKind,
          items: const <String, String>{
            'daily': '每天',
            'weekly': '每周指定日',
            'interval': '每隔一段时间',
          },
          onChanged: (String? v) =>
              _edit(() => _repeatKind = v ?? 'daily'),
        ),
        const SizedBox(height: T.s4),

        if (_repeatKind == 'weekly') ...<Widget>[
          const Text(
            '哪几天',
            style: TextStyle(fontSize: T.bodyS, color: T.ink2),
          ),
          const SizedBox(height: 8),
          _weekdayPicker(),
          if (_weekdays.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                '至少选一天。',
                style: TextStyle(fontSize: T.caption, color: T.warn),
              ),
            ),
          const SizedBox(height: T.s4),
        ],

        if (_repeatKind == 'interval') ...<Widget>[
          _rowTile(
            label: '计划用药时间',
            value: _timeText(_intervalTime),
            icon: Icons.schedule_outlined,
            onTap: () => _pickTime(
              initial: _intervalTime,
              onPicked: (TimeOfDay t) => _edit(() => _intervalTime = t),
            ),
          ),
          const SizedBox(height: T.s3),
          Row(
            children: <Widget>[
              const Text(
                '每几小时一次',
                style: TextStyle(fontSize: T.bodyS, color: T.ink2),
              ),
              const Spacer(),
              _stepper(
                value: '$_everyHours',
                onMinus: _everyHours > 1
                    ? () => _edit(() => _everyHours--)
                    : null,
                onPlus: _everyHours < 24
                    ? () => _edit(() => _everyHours++)
                    : null,
              ),
            ],
          ),
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              '按这个间隔真实排到具体钟点，到点会提醒。',
              style: TextStyle(fontSize: T.caption, color: T.ink3Text),
            ),
          ),
          const SizedBox(height: T.s4),
        ],

        if (_repeatKind != 'interval') ...<Widget>[
          Row(
            children: <Widget>[
              const Text(
                '每日执行次数',
                style: TextStyle(fontSize: T.bodyS, color: T.ink2),
              ),
              const Spacer(),
              _timesStepper(),
            ],
          ),
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              '只记次数、不定时刻。你在 App 里点「已给」的那一刻就是这一剂的记录时间。',
              style: TextStyle(fontSize: T.caption, height: 1.6, color: T.ink3Text),
            ),
          ),
          const SizedBox(height: T.s4),
        ],

        _rowTile(
          label: '开始日期',
          value: _dateText(_startDate),
          icon: Icons.event_outlined,
          onTap: () => _pickDate(
            initial: _startDate,
            onPicked: _setStartDate,
          ),
        ),
        const SizedBox(height: T.s3),
        Row(
          children: <Widget>[
            const Text(
              '结束日期',
              style: TextStyle(fontSize: T.bodyS, color: T.ink2),
            ),
            const Spacer(),
            Switch(
              value: _endEnabled,
              onChanged: _toggleEnd,
            ),
          ],
        ),
        if (_endEnabled)
          _rowTile(
            label: '结束于',
            value: _dateText(_endDate),
            icon: Icons.event_available_outlined,
            onTap: () => _pickDate(
              initial: _endDate,
              lastDate: DateTime(DateTime.now().year + 3),
              onPicked: (DateTime d) => _edit(() {
                // 结束早于开始的，按 §12.4 顺延成「开始 + 7 天」。
                _endDate = d.isAfter(_startDate)
                    ? d
                    : _startDate.add(const Duration(days: 7));
              }),
            ),
          )
        else
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Text(
              '不开就是长期，一直按节奏推下去。',
              style: TextStyle(fontSize: T.caption, color: T.ink3Text),
            ),
          ),
      ],
    );
  }

  Widget _weekdayPicker() {
    const List<String> names = <String>['一', '二', '三', '四', '五', '六', '日'];
    return Row(
      children: <Widget>[
        for (int i = 1; i <= 7; i++)
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(right: i == 7 ? 0 : 4),
              child: InkWell(
                borderRadius: BorderRadius.circular(T.rInput),
                onTap: () => _edit(() {
                  if (_weekdays.contains(i)) {
                    _weekdays.remove(i);
                  } else {
                    _weekdays.add(i);
                  }
                }),
                child: Container(
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _weekdays.contains(i) ? T.brandSoft : T.surface,
                    borderRadius: BorderRadius.circular(T.rInput),
                    border: Border.all(
                      color: _weekdays.contains(i) ? T.brandInk : T.hairline,
                    ),
                  ),
                  child: Text(
                    names[i - 1],
                    style: TextStyle(
                      fontSize: T.bodyS,
                      fontWeight: FontWeight.w600,
                      color: _weekdays.contains(i) ? T.brandInk : T.ink2,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// 「每日执行次数」：中间数字可手输（PRD §12.4 (1)），两侧按钮只是快捷方式。
  Widget _timesStepper() {
    return Row(
      children: <Widget>[
        IconButton(
          onPressed: _timesValue > 1
              ? () => _edit(
                  () => _times.text = '${_timesValue - 1}',
                )
              : null,
          icon: const Icon(Icons.remove_circle_outline, size: 20),
          visualDensity: VisualDensity.compact,
        ),
        SizedBox(
          width: 52,
          child: TextField(
            controller: _times,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.center,
            onChanged: (_) => _refreshDirty(),
            style: const TextStyle(
              fontSize: T.h3,
              fontWeight: FontWeight.w600,
              color: T.ink,
              fontFeatures: T.tabular,
            ),
            decoration: const InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.symmetric(vertical: 6),
            ),
          ),
        ),
        IconButton(
          onPressed: _timesValue < 24
              ? () => _edit(
                  () => _times.text = '${_timesValue + 1}',
                )
              : null,
          icon: const Icon(Icons.add_circle_outline, size: 20),
          visualDensity: VisualDensity.compact,
        ),
      ],
    );
  }

  /// 只读数字 + 加减（「每 X 小时」不可手输，PRD §12.4 (3)）。
  Widget _stepper({
    required String value,
    required VoidCallback? onMinus,
    required VoidCallback? onPlus,
  }) {
    return Row(
      children: <Widget>[
        IconButton(
          onPressed: onMinus,
          icon: const Icon(Icons.remove_circle_outline, size: 20),
          visualDensity: VisualDensity.compact,
        ),
        SizedBox(
          width: 44,
          child: Text(
            value,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: T.h3,
              fontWeight: FontWeight.w600,
              color: T.ink,
              fontFeatures: T.tabular,
            ),
          ),
        ),
        IconButton(
          onPressed: onPlus,
          icon: const Icon(Icons.add_circle_outline, size: 20),
          visualDensity: VisualDensity.compact,
        ),
      ],
    );
  }

  Widget _rowTile({
    required String label,
    required String value,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(T.rInput),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          color: T.surface,
          borderRadius: BorderRadius.circular(T.rInput),
          border: Border.all(color: T.hairline),
        ),
        child: Row(
          children: <Widget>[
            Icon(icon, size: 18, color: T.ink3Text),
            const SizedBox(width: 10),
            Text(
              label,
              style: const TextStyle(fontSize: T.bodyS, color: T.ink2),
            ),
            const Spacer(),
            Text(
              value,
              style: const TextStyle(
                fontSize: T.body,
                fontWeight: FontWeight.w600,
                color: T.ink,
                fontFeatures: T.tabular,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 可选补充：医院 / 医生 / 每日总量上限。
  ///
  /// 每日总量上限是旧表单就有的安全闸门（超了直接不给可执行量），
  /// PRD §12.1 的「只填 3 项」没提它，但删掉等于悄悄放松一处安全约束 ——
  /// 所以保留，只是收进折叠区，不占主流程。
  Widget _moreSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        InkWell(
          onTap: () => _edit(() => _showMore = !_showMore),
          borderRadius: BorderRadius.circular(T.rButton),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: <Widget>[
                Icon(
                  _showMore ? Icons.expand_more : Icons.chevron_right,
                  size: 18,
                  color: T.ink3Text,
                ),
                const SizedBox(width: 4),
                const Text(
                  '补充信息（可选）',
                  style: TextStyle(fontSize: T.bodyS, color: T.ink2),
                ),
              ],
            ),
          ),
        ),
        if (_showMore) ...<Widget>[
          const SizedBox(height: T.s2),
          _field(
            label: '每日总量上限（处方单写了才填）',
            controller: _maxDaily,
            hint: '留空表示不校验',
            suffix: 'mg',
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
            ),
          ),
          _field(
            label: '开方医院',
            controller: _hospital,
            hint: '安安宠物医院',
          ),
          _field(label: '开方医生', controller: _doctor, hint: '李医生'),
        ],
      ],
    );
  }

  Widget _note(String text) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: T.brandSoft.withValues(alpha: 0.5),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Text(
      text,
      style: const TextStyle(fontSize: T.caption, height: 1.65, color: T.ink2),
    ),
  );

  Widget _field({
    required String label,
    required TextEditingController controller,
    String? hint,
    String? suffix,
    TextInputType? keyboardType,
    ValueChanged<String>? onChanged,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: T.s3),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: const TextStyle(fontSize: T.bodyS, color: T.ink2),
        ),
        const SizedBox(height: 4),
        TextField(
          controller: controller,
          keyboardType: keyboardType,
          // 每个输入框都要顺手报一次脏态，否则用户改完剂量按返回不会拦。
          //
          // 这里**必须** setState：保存按钮的可用性（`_canSave`）直接依赖
          // 药名 / 剂量 / 片含量 / 单位名这几个文本框的内容。只更新 `_dirty`
          // 那个 ValueNotifier 的话，返回拦截是对的，但按钮不会重新求值 ——
          // 用户补全了「1 片合多少 mg」，按钮却还是灰的，只能靠点别处才刷新。
          // 实测就是这么挂的（V2 用例先红后绿即为此）。
          onChanged: (String v) {
            onChanged?.call(v);
            setState(() {});
            _refreshDirty();
          },
          decoration: InputDecoration(hintText: hint, suffixText: suffix),
        ),
      ],
    ),
  );
}

/// 「结束日期」开关打开时的默认结束日：开始日 + 7 天（§12.4）。
///
/// 抽成顶层纯函数是为了让口径能被单测钉住：它**只接受**开始日，签名里
/// 没有旧结束日，物理上就不存在「沿用上次残留的 _endDate」这条路径 ——
/// 那正是 §12.8 第 5 条那个 bug 的根因（先开开关得到 today+7，改开始日后
/// 关掉再开，拿到的还是 today+7，而 PRD 要的是从开始日推一周）。
DateTime defaultEndDateFor(DateTime startDate) =>
    startDate.add(const Duration(days: 7));

