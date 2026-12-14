import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers.dart';
import '../../../theme/app_theme.dart';
import '../data/pet_repository.dart';
import '../domain/breeds.dart';
import '../data/avatar_store.dart';
import '../../../widgets/pet_avatar.dart';

import '../../../data/db/app_database.dart';
import '../../../widgets/app_dropdown.dart';
import '../../../widgets/unsaved_changes_guard.dart';

/// 宠物档案表单：新增与编辑共用一份。
///
/// 字段范围按 `docs/product-requirements.md` 的 P0-1 来：名字、物种、品种、
/// 性别、生日、领养日、绝育、毛色、芯片号、过敏史、既往病史、注意事项。
/// [focusHealth] 为真时（从详情页「补上健康信息」进来）自动滚到健康段。
class PetFormPage extends ConsumerStatefulWidget {
  const PetFormPage({this.existing, this.focusHealth = false, super.key});

  final Pet? existing;
  final bool focusHealth;

  @override
  ConsumerState<PetFormPage> createState() => _PetFormPageState();
}

class _PetFormPageState extends ConsumerState<PetFormPage> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _breed = TextEditingController();
  final TextEditingController _color = TextEditingController();
  final TextEditingController _chip = TextEditingController();
  final TextEditingController _allergies = TextEditingController();
  final TextEditingController _history = TextEditingController();
  final TextEditingController _notes = TextEditingController();

  final ScrollController _scroll = ScrollController();
  final GlobalKey _healthKey = GlobalKey();

  String _species = 'cat';
  /// 品种下拉框的当前选择：清单里的某一项、「其他」、或 null（没填）。
  /// 选「其他」时才把自由输入交给 [_breed] 这个 controller。
  String? _breedPick;
  /// 头像的相对文件名（AvatarStore 生成），null 表示用物种 emoji 占位。
  String? _avatarPath;
  String _sex = '';
  DateTime? _birth;
  DateTime? _adopted;
  bool _neutered = false;
  DateTime? _neuteredAt;

  /// 最终要落库的品种：选的是清单项就用它，选「其他」用手填的，没选就空着。
  String? get _breedValue {
    if (_breedPick == null) {
      return null;
    }
    if (_breedPick == _kOtherBreed) {
      return blankToNull(_breed.text);
    }
    return _breedPick;
  }
  bool _saving = false;
  String? _error;

  /// 「这页改过没有」，交给 [UnsavedChangesGuard] 拦返回用。
  ///
  /// 进出各拍一张表单快照再比对，而不是每敲一下就置脏：敲错一个字又删掉、
  /// 下拉改回原值、开关拨回来两次，这些不算改过，按返回不该拦他。
  final ValueNotifier<bool> _dirty = ValueNotifier<bool>(false);

  /// initState 里回填完才算出来的基线快照。
  String _baseline = '';

  String _snapshot() => <String>[
    _name.text,
    _breed.text,
    _color.text,
    _chip.text,
    _allergies.text,
    _history.text,
    _notes.text,
    _species,
    _breedPick ?? '',
    _avatarPath ?? '',
    _sex,
    _birth?.millisecondsSinceEpoch.toString() ?? '',
    _adopted?.millisecondsSinceEpoch.toString() ?? '',
    '$_neutered',
    _neuteredAt?.millisecondsSinceEpoch.toString() ?? '',
  ].join('\u0000');

  void _refreshDirty() {
    final bool next = _snapshot() != _baseline;
    if (next != _dirty.value) {
      _dirty.value = next;
    }
  }

  /// 改表单状态并顺手重算脏标记。build 里所有 `setState` 都走这里，
  /// 少一处就等于那个字段改了却不拦返回。
  void _edit(VoidCallback fn) {
    setState(fn);
    _refreshDirty();
  }

  @override
  void initState() {
    super.initState();
    final Pet? p = widget.existing;
    if (p != null) {
      _species = p.species;
      _name.text = p.name;
      _avatarPath = p.avatarPath;
      final String? matched = matchBreed(p.species, p.breed);
      // 在清单里就选中它；不在（比如手填的「美短加白」）就落到「其他」并保留原值，
      // 不悄悄把用户填过的东西改掉或清空。
      _breedPick = matched ?? (p.breed == null || p.breed!.trim().isEmpty ? null : _kOtherBreed);
      _breed.text = p.breed ?? '';
      _sex = p.sex ?? '';
      _color.text = p.colorNote ?? '';
      _chip.text = p.chipId ?? '';
      _allergies.text = p.allergies ?? '';
      _history.text = p.medicalHistory ?? '';
      _notes.text = p.specialNotes ?? '';
      _neutered = p.neutered;
      _birth = p.birthDate == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(p.birthDate!);
      _adopted = p.adoptedDate == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(p.adoptedDate!);
      _neuteredAt = p.neuteredAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(p.neuteredAt!);
    }
    if (widget.focusHealth) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final BuildContext? target = _healthKey.currentContext;
        if (target != null) {
          Scrollable.ensureVisible(
            target,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOut,
          );
        }
      });
    }
    // 回填完之后拍的这张才是「原样」：编辑档案时一进来就有值，
    // 若在回填前拍，页面会被判成「已改过」，按返回就白弹一个框。
    _baseline = _snapshot();
  }

  @override
  void dispose() {
    _name.dispose();
    _breed.dispose();
    _color.dispose();
    _chip.dispose();
    _allergies.dispose();
    _history.dispose();
    _notes.dispose();
    _scroll.dispose();
    _dirty.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final String name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '名字不能空着 —— 至少它得有个你叫得出口的名字');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });

    final PetRepository repo = ref.read(petRepositoryProvider);
    try {
      String id;
      if (widget.existing == null) {
        // 先落一条最小记录拿到 id，再全量写回一次。多一次写库换来
        // 「新增和编辑走完全相同的字段集」，比维护两套 companion 更不容易漏字段。
        id = await repo.addPet(
          name: name,
          species: _species,
          breed: _breedValue,
          sex: blankToNull(_sex),
          birthDate: _birth,
          neutered: _neutered,
        );
      } else {
        id = widget.existing!.id;
      }
      await repo.updatePet(
        petId: id,
        name: name,
        species: _species,
        breed: _breedValue,
        sex: blankToNull(_sex),
        birthDate: _birth,
        adoptedDate: _adopted,
        neutered: _neutered,
        neuteredAt: _neuteredAt,
        colorNote: blankToNull(_color.text),
        chipId: blankToNull(_chip.text),
        allergies: blankToNull(_allergies.text),
        medicalHistory: blankToNull(_history.text),
        specialNotes: blankToNull(_notes.text),
        avatarPath: _avatarPath,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = '保存失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool isEdit = widget.existing != null;
    // 表单内容改了才拦返回；没改就直接让它退。
    return UnsavedChangesGuard(
      hasUnsavedChanges: _dirty,
      child: Scaffold(
        appBar: AppBar(title: Text(isEdit ? '编辑档案' : '添加宠物')),
        body: ListView(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(T.pagePadding, 8, T.pagePadding, 28),
        children: <Widget>[
          _AvatarPicker(
            petId: widget.existing?.id,
            avatarPath: _avatarPath,
            species: _species,
            onChanged: (String name) => _edit(() => _avatarPath = name),
          ),
          const _Label('名字', required: true),
          _Input(
            controller: _name,
            hint: '比如 乔治',
            textInputAction: TextInputAction.next,
            onChanged: (_) => _refreshDirty(),
          ),
          const _Label('物种'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final MapEntry<String, String> e in _speciesOptions.entries)
                _Choice(
                  text: e.value,
                  selected: _species == e.key,
                  onTap: () => _edit(() {
                    _species = e.key;
                    // 清单是按物种给的，换了物种就重挑品种；用户填过的清单外值保留。
                    _breedPick = resetBreedOnSpeciesChange(e.key, _breedPick);
                    // 异宠不给「绝育」这种猫狗语义的默认值，避免存进无意义的 false。
                    if (e.key != 'cat' && e.key != 'dog' && e.key != 'rabbit') {
                      _neutered = false;
                      _neuteredAt = null;
                    }
                  }),
                ),
            ],
          ),
          _BreedField(
            species: _species,
            value: _breedPick,
            freeText: _breed,
            onPick: (String? pick) => _edit(() => _breedPick = pick),
            onTextChanged: (_) => _refreshDirty(),
          ),
          const _Label('性别'),
          Wrap(
            spacing: 8,
            children: <Widget>[
              for (final MapEntry<String, String> e in _sexOptions.entries)
                _Choice(
                  text: e.value,
                  selected: _sex == e.key,
                  onTap: () =>
                      _edit(() => _sex = _sex == e.key ? '' : e.key),
                ),
            ],
          ),
          const _Label('出生日期'),
          _DateField(
            value: _birth,
            emptyText: '选出生日期（不确定可以先空着）',
            onPick: (DateTime d) => _edit(() => _birth = d),
            onClear: () => _edit(() => _birth = null),
          ),
          const _Label('领养日期'),
          _DateField(
            value: _adopted,
            emptyText: '选领养日期',
            onPick: (DateTime d) => _edit(() => _adopted = d),
            onClear: () => _edit(() => _adopted = null),
          ),
          const _Label('绝育'),
          _SwitchLine(
            value: _neutered,
            title: _neutered ? '已绝育' : '未绝育',
            note: '绝育会影响每日热量系数（喂食量会跟着变）',
            onChanged: (bool v) => _edit(() {
              _neutered = v;
              if (!v) _neuteredAt = null;
            }),
          ),
          if (_neutered)
            _DateField(
              value: _neuteredAt,
              emptyText: '绝育日期（可选）',
              onPick: (DateTime d) => _edit(() => _neuteredAt = d),
              onClear: () => _edit(() => _neuteredAt = null),
            ),
          const _Label('毛色'),
          _Input(
            controller: _color,
            hint: '比如 蓝白双色',
            onChanged: (_) => _refreshDirty(),
          ),
          const _Label('芯片号'),
          _Input(
            controller: _chip,
            hint: '15 位数字，没有就空着',
            keyboardType: TextInputType.number,
            onChanged: (_) => _refreshDirty(),
          ),
          const SizedBox(height: 6),
          Container(
            key: _healthKey,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              color: T.brandSoft.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(T.rInput),
            ),
            child: const Row(
              children: <Widget>[
                Icon(Icons.favorite_border, size: 15, color: T.brandInk),
                SizedBox(width: 7),
                Expanded(
                  child: Text(
                    '健康要点在就诊时最有用。填过之后，换医院直接给医生看。',
                    style: TextStyle(
                      fontSize: T.caption,
                      color: T.brandInk,
                      height: 1.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const _Label('过敏史'),
          _Input(
            controller: _allergies,
            hint: '比如 青霉素（用药后皮疹）',
            maxLines: 3,
            onChanged: (_) => _refreshDirty(),
          ),
          const _Label('既往病史'),
          _Input(
            controller: _history,
            hint: '比如 2025-03 猫下泌尿道综合征 1 次',
            maxLines: 3,
            onChanged: (_) => _refreshDirty(),
          ),
          const _Label('注意事项'),
          _Input(
            controller: _notes,
            hint: '比如 有尿闭史，需保证每日饮水',
            maxLines: 3,
            onChanged: (_) => _refreshDirty(),
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: const TextStyle(fontSize: T.bodyS, color: T.danger),
            ),
          ],
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            height: 50,
            child: FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? '保存中…' : (isEdit ? '保存修改' : '建立档案')),
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            '这些信息只存在这台手机里，不会上传。',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: T.caption, color: T.ink3Text),
          ),
          ],
        ),
      ),
    );
  }
}

const Map<String, String> _speciesOptions = <String, String>{
  'cat': '猫',
  'dog': '狗',
  'bird': '鸟',
  'rabbit': '兔',
  'rodent': '仓鼠/豚鼠',
  'reptile': '爬行',
  'fish': '鱼',
  'other': '其他',
};

const Map<String, String> _sexOptions = <String, String>{
  'male': '公',
  'female': '母',
  'unknown': '不确定',
};

class _Label extends StatelessWidget {
  const _Label(this.text, {this.required = false});

  final String text;
  final bool required;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 8, left: 2),
      child: Row(
        children: <Widget>[
          Text(
            text,
            style: const TextStyle(
              fontSize: T.bodyS,
              fontWeight: FontWeight.w600,
              color: T.ink2,
            ),
          ),
          if (required)
            const Text(' *', style: TextStyle(fontSize: T.bodyS, color: T.danger)),
        ],
      ),
    );
  }
}

class _Input extends StatelessWidget {
  const _Input({
    required this.controller,
    required this.hint,
    this.maxLines = 1,
    this.keyboardType,
    this.textInputAction,
    this.onChanged,
  });

  final TextEditingController controller;
  final String hint;
  final int maxLines;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;

  /// 只在需要感知输入的场合传（比如重算「这页改过没有」）。
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      maxLines: maxLines,
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      onChanged: onChanged,
      style: const TextStyle(fontSize: T.body, color: T.ink),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(fontSize: T.bodyS, color: T.ink3Text),
        filled: true,
        fillColor: T.surface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 13,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(T.rInput),
          borderSide: const BorderSide(color: T.hairline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(T.rInput),
          borderSide: const BorderSide(color: T.hairline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(T.rInput),
          borderSide: const BorderSide(color: T.brand),
        ),
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.text,
    required this.selected,
    required this.onTap,
  });

  final String text;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // 命中区包在视觉外面：视觉尺寸不变（真机语义树原本 43.8×40.8dp 不达 48）。
    // 外边留 3/6dp：真机实测 vertical 4 只到 47.0dp，差 1dp 不达标，加到 6 才稳过 48。
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? T.brandSoft : T.surface,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: selected ? T.brand : T.hairline),
          ),
          child: Text(
            text,
            style: TextStyle(
              fontSize: T.bodyS,
              color: selected ? T.brandInk : T.ink2,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }
}

class _SwitchLine extends StatelessWidget {
  const _SwitchLine({
    required this.value,
    required this.title,
    required this.note,
    required this.onChanged,
  });

  final bool value;
  final String title;
  final String note;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rInput),
        border: Border.all(color: T.hairline),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: const TextStyle(fontSize: T.bodyS, color: T.ink),
                ),
                const SizedBox(height: 2),
                Text(
                  note,
                  style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
                ),
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _DateField extends StatelessWidget {
  const _DateField({
    required this.value,
    required this.emptyText,
    required this.onPick,
    required this.onClear,
  });

  final DateTime? value;
  final String emptyText;
  final ValueChanged<DateTime> onPick;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rInput),
        border: Border.all(color: T.hairline),
      ),
      padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
      child: Row(
        children: <Widget>[
          Expanded(
            child: InkWell(
              onTap: () async {
                final DateTime now = DateTime.now();
                final DateTime? picked = await showDatePicker(
                  context: context,
                  initialDate: value ?? now,
                  firstDate: DateTime(now.year - 30),
                  lastDate: now,
                );
                if (picked != null) onPick(picked);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 11),
                child: Text(
                  value == null ? emptyText : _dateText(value!),
                  style: TextStyle(
                    fontSize: T.bodyS,
                    color: value == null ? T.ink3Text : T.ink,
                  ),
                ),
              ),
            ),
          ),
          if (value != null)
            IconButton(
              tooltip: '清空',
              icon: const Icon(Icons.close, size: 16, color: T.ink3Text),
              onPressed: onClear,
            ),
        ],
      ),
    );
  }
}

String _dateText(DateTime d) =>
    '${d.year}-${d.month < 10 ? '0${d.month}' : d.month}-${d.day < 10 ? '0${d.day}' : d.day}';

/// 「其他」在清单里的显示名。用常量而不是到处写字面量。
const String _kOtherBreed = '其他（自己填）';

/// 品种选择器：下拉选择 + 「其他」出口。
///
/// 为什么用 [AppDropdown] 而不是系统 DropdownButtonFormField：系统下拉的展开面板
/// 是 Material 默认的直角白底浮层，跟我们暖橘 + 大圆角的视觉语言完全不同。
/// 全 App 的下拉统一走 AppDropdown（底部弹层 + 圆角卡 + 选中打勾）。
class _BreedField extends StatelessWidget {
  const _BreedField({
    required this.species,
    required this.value,
    required this.freeText,
    required this.onPick,
    this.onTextChanged,
  });

  final String species;
  final String? value;
  final TextEditingController freeText;
  final ValueChanged<String?> onPick;

  /// 手填品种时也要报一次，否则「选了其他 + 敲了品种名」这种改动不会被拦。
  final ValueChanged<String>? onTextChanged;

  @override
  Widget build(BuildContext context) {
    final List<String> options = breedOptionsFor(species);
    // 未知物种（比如用户从旧版本带过来的 custom）不给清单，直接自由输入，
    // 否则会给出一个空下拉框，用户点开发现什么都没有。
    if (options.isEmpty) {
      return _Input(
        controller: freeText,
        hint: '填品种，不知道就先空着',
        onChanged: onTextChanged,
      );
    }

    // 已经存了清单外的品种（"其他"）时，把原值也当成一个可选项，否则下拉框
    // 找不到匹配项会显示空白，用户会以为数据丢了。
    final bool needsCustomOption =
        value == _kOtherBreed || (value != null && !options.contains(value));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AppDropdown<String>(
          label: '品种',
          value: value,
          hint: '选品种（不知道可以空着）',
          items: <String, String>{
            for (final String o in options) o: o,
            _kOtherBreed: _kOtherBreed,
          },
          onChanged: onPick,
        ),
        if (needsCustomOption)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _Input(
              controller: freeText,
              hint: '填具体品种',
              onChanged: onTextChanged,
            ),
          ),
      ],
    );
  }
}

/// 物种切换时要重置品种选择：清单是按物种给的，猫的「布偶」在狗的清单里不存在。
/// 但用户已经明确选过的东西不能无条件清掉，所以只在「新物种的清单里没有当前选择」时清。
String? resetBreedOnSpeciesChange(String newSpecies, String? current) {
  if (current == null || current == _kOtherBreed) {
    return current;
  }
  return breedOptionsFor(newSpecies).contains(current) ? current : null;
}

/// 头像选择：显示当前头像 + 点一下换一张（相册 / 拍照）。
///
/// 只支持「换」，不支持「删」：头像是档案的一部分，允许清空会让详情页、
/// 列表、首页三处的占位图标忽然冒出来，用户看着像宠物丢了照片。
/// 所以回调类型是 `ValueChanged<String>`，从类型上就没有「传 null 清空」这条路。
///
/// 新增宠物时还没有 id，文件先落在 `draft-` 前缀下 —— 文件名只用于「同一只宠物
/// 只留最新一张」的清理，功能上不依赖前缀与 id 一致，所以不必等拿到 id 再存。
class _AvatarPicker extends StatelessWidget {
  const _AvatarPicker({
    required this.petId,
    required this.avatarPath,
    required this.species,
    required this.onChanged,
  });

  final String? petId;
  final String? avatarPath;
  final String species;

  /// 只回传「新文件名」，没有 null —— 取消选择时由调用方保持原值。
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final String key = petId ?? 'draft';

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        children: <Widget>[
          GestureDetector(
            onTap: () => _open(context, key),
            child: Stack(
              children: <Widget>[
                PetAvatar(
                  species: species,
                  avatarPath: avatarPath,
                  size: 76,
                  radius: 22,
                ),
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: const BoxDecoration(
                      color: T.brandInk,
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: const Icon(
                      Icons.photo_camera_outlined,
                      size: 14,
                      // 这个圆底是 T.brand，不是深色遮罩 —— 白图标压橙底只有
                      // 2.09:1，连 WCAG 1.4.11 对图形要求的 3:1 都不到。
                      // 与主按钮同口径改深棕，7.75:1。
                      color: T.onSemantic,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  avatarPath == null ? '加一张头像' : '头像已设置',
                  style: const TextStyle(
                    fontSize: T.body,
                    fontWeight: FontWeight.w600,
                    color: T.ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  avatarPath == null
                      ? '不传也能用，会显示物种图标'
                      : '点左边的圆形图标可以换一张',
                  style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
                ),
                if (avatarPath != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: TextButton(
                      // 和点圆形头像走同一条路：相册 / 拍照二选一，
                      // 用户在选择器里取消就什么都不变（原头像留着）。
                      onPressed: () => _open(context, key),
                      style: TextButton.styleFrom(
                        // 48×48 是触控目标的最低标准（Material / WCAG 2.5.5）。
                        // 这里原来是一个 40×28 + shrinkWrap 的小号文字按钮，
                        // 手指稍微偏一点就点不上。
                        minimumSize: const Size(96, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        tapTargetSize: MaterialTapTargetSize.padded,
                      ),
                      child: const Text(
                        '更换头像',
                        style: TextStyle(fontSize: T.body, color: T.ink),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _open(BuildContext context, String key) async {
    final AvatarStore store = AvatarStore();
    // 选图与拍照都走系统的选择器，失败（权限被拒、用户取消）时不能崩，
    // 所以统一 try —— 换头像失败不该拦住整个表单的保存。
    try {
      final String? picked = await showModalBottomSheet<String>(
        context: context,
        useSafeArea: true,
        backgroundColor: T.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(T.rCard)),
        ),
        builder: (BuildContext ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 18, 20, 6),
                child: _Label('换头像'),
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined, size: 20),
                title: const Text('从相册选', style: TextStyle(fontSize: T.body)),
                onTap: () async {
                  final String? name = await store.pickFromGallery(key);
                  if (ctx.mounted) Navigator.of(ctx).pop(name);
                },
              ),
              ListTile(
                leading: const Icon(Icons.photo_camera_outlined, size: 20),
                title: const Text('拍一张', style: TextStyle(fontSize: T.body)),
                onTap: () async {
                  final String? name = await store.pickFromCamera(key);
                  if (ctx.mounted) Navigator.of(ctx).pop(name);
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      );
      // picked 为 null = 用户在选择器里取消了（或系统面板被划掉）。
      // 这时什么都不做：原头像必须原样留着，不能因为一次误触就变成空。
      if (picked != null) {
        onChanged(picked);
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('选图失败：$e')));
      }
    }
  }
}
