import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/providers.dart';
import 'package:petcare/theme/app_theme.dart';

import '../data/pet_repository.dart';

/// 已归档的宠物。
///
/// 为什么需要这一页：归档只是"从列表里拿掉"，记录一条没删。
/// 没有找回入口的话，误点一下就等于永久消失——这在本地优先的产品里
/// 是不可接受的失败方式。
class ArchivedPetsPage extends ConsumerStatefulWidget {
  const ArchivedPetsPage({super.key});

  @override
  ConsumerState<ArchivedPetsPage> createState() => _ArchivedPetsPageState();
}

class _ArchivedPetsPageState extends ConsumerState<ArchivedPetsPage> {
  List<Pet>? _pets;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final List<Pet> rows = await ref
        .read(petRepositoryProvider)
        .archivedPets();
    if (mounted) setState(() => _pets = rows);
  }

  Future<void> _restore(Pet p) async {
    setState(() => _busy = true);
    await ref.read(petRepositoryProvider).restorePet(p.id);
    await _load();
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${p.name} 已回到档案列表')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<Pet>? pets = _pets;
    return Scaffold(
      appBar: AppBar(title: const Text('已归档的宠物')),
      body: pets == null
          ? const Center(child: CircularProgressIndicator())
          : pets.isEmpty
          ? const _EmptyArchived()
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(
                T.pagePadding,
                12,
                T.pagePadding,
                32,
              ),
              itemCount: pets.length + 1,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (BuildContext c, int i) {
                if (i == 0) {
                  return const Padding(
                    padding: EdgeInsets.only(bottom: 6),
                    child: Text(
                      '归档不等于删除：这里的记录都还在，恢复后会重新出现在档案列表里。',
                      style: TextStyle(
                        fontSize: T.caption,
                        height: 1.55,
                        color: T.ink3Text,
                      ),
                    ),
                  );
                }
                return _ArchivedRow(
                  pet: pets[i - 1],
                  busy: _busy,
                  onRestore: () => _restore(pets[i - 1]),
                );
              },
            ),
    );
  }
}

class _ArchivedRow extends StatelessWidget {
  const _ArchivedRow({
    required this.pet,
    required this.busy,
    required this.onRestore,
  });

  final Pet pet;
  final bool busy;
  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.hairline),
        boxShadow: T.elev1,
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: T.surfaceAlt,
              borderRadius: BorderRadius.circular(14),
            ),
            alignment: Alignment.center,
            child: Text(
              _emoji(pet.species),
              style: const TextStyle(fontSize: 22),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  pet.name,
                  style: const TextStyle(
                    fontSize: T.body,
                    fontWeight: FontWeight.w600,
                    color: T.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _archivedAt(pet.deletedAt),
                  style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
                ),
              ],
            ),
          ),
          // 36 → 48：OutlinedButton 的 minimumSize 只抬命中区与边框盒，
          // 里面那行「恢复」还是 13sp，看着没变粗（A11Y-03）。
          // 外层原来的 SizedBox(height: 36) 会把它硬压回去，所以一起去掉。
          OutlinedButton(
            onPressed: busy ? null : onRestore,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(64, 48),
              foregroundColor: T.brandInk,
              side: BorderSide(color: T.brand.withValues(alpha: 0.5)),
              padding: const EdgeInsets.symmetric(horizontal: 14),
            ),
            child: const Text('恢复', style: TextStyle(fontSize: T.bodyS)),
          ),
        ],
      ),
    );
  }

  String _archivedAt(int? at) {
    if (at == null) return '已归档';
    final DateTime t = DateTime.fromMillisecondsSinceEpoch(at);
    return '归档于 ${t.year}-${_two(t.month)}-${_two(t.day)}';
  }

  String _two(int v) => v.toString().padLeft(2, '0');

  String _emoji(String species) {
    switch (species) {
      case 'dog':
        return '🐶';
      case 'bird':
        return '🐦';
      case 'rabbit':
        return '🐰';
      case 'rodent':
        return '🐹';
      case 'reptile':
        return '🦎';
      case 'fish':
        return '🐟';
      case 'cat':
        return '🐱';
      default:
        return '🐾';
    }
  }
}

class _EmptyArchived extends StatelessWidget {
  const _EmptyArchived();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text('🗂', style: TextStyle(fontSize: 44)),
            SizedBox(height: 14),
            Text(
              '没有归档的宠物',
              style: TextStyle(
                fontSize: T.body,
                fontWeight: FontWeight.w600,
                color: T.ink,
              ),
            ),
            SizedBox(height: 6),
            Text(
              '在宠物详情页右上角「更多」里可以归档；归档的宠物会出现在这里，随时能找回。',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: T.bodyS, height: 1.6, color: T.ink2),
            ),
          ],
        ),
      ),
    );
  }
}
