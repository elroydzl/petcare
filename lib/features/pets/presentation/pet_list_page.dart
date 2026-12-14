import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../dosing/domain/dose_types.dart';
import '../../settings/presentation/settings_page.dart';
import 'pet_detail_page.dart';
import 'pet_form_page.dart';
import '../data/pet_repository.dart';
import '../domain/senior_status.dart';
import '../../../providers.dart';
import '../../../theme/app_theme.dart';
import '../../../theme/pet_icon_assets.dart';
import '../../../widgets/pet_avatar.dart';

/// 档案列表（底部 Tab「档案」）。
///
/// 这一页只做三件事：看到有哪几只、看到体重是否可信、进入详情/新增。
/// 不做资料完整度打分、不做健康建议 —— 那些在别的页面，避免首页变仪表盘。
class PetListPage extends ConsumerWidget {
  const PetListPage({super.key});

  /// 点卡片进详情：基础信息、健康要点、四条记录链都在那里。
  /// 之前是直达时间轴，导致「改生日」「看疫苗」找不到入口。
  static void _openDetail(BuildContext context, PetCardData data) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            PetDetailPage(petId: data.pet.id, petName: data.pet.name),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<PetCardData>> cards = ref.watch(petCardsProvider);

    // 空态时不给 FAB：空态里已经有一个主按钮，两个"添加宠物"会让人犹豫点哪个。
    final bool showFab = cards.maybeWhen(
      data: (List<PetCardData> list) => list.isNotEmpty,
      orElse: () => false,
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('档案'),
        actions: <Widget>[
          IconButton(
            tooltip: '设置',
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(builder: (_) => const SettingsPage()),
            ),
            icon: const PetIcon(PetIconAssets.uiSettings, size: 26),
          ),
        ],
      ),
      floatingActionButton: showFab
          ? Padding(
              padding: T.fabBottomPadding(context),
              child: FloatingActionButton.extended(
                heroTag: 'fab-pets',
                onPressed: () => _openAddPet(context),
                backgroundColor: T.brandSoft,
                foregroundColor: T.onSemantic,
                elevation: 1,
                extendedPadding: const EdgeInsets.symmetric(horizontal: 20),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(T.rPill),
                ),
                icon: const PetIcon(PetIconAssets.uiAdd, size: 22),
                label: const Text(
                  '添加宠物',
                  style: TextStyle(
                    fontSize: T.bodyS,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            )
          : null,
      body: cards.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object e, StackTrace _) => _ErrorState(message: '$e'),
        data: (List<PetCardData> list) {
          if (list.isEmpty) {
            return _EmptyState(onAdd: () => _openAddPet(context));
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(
              T.pagePadding,
              T.s2,
              T.pagePadding,
              T.tabPageBottom,
            ),
            itemCount: list.length,
            separatorBuilder: (_, _) => const SizedBox(height: T.s3),
            itemBuilder: (BuildContext context, int i) => _PetCard(
              data: list[i],
              onTap: () => _openDetail(context, list[i]),
            ),
          );
        },
      ),
    );
  }

  /// 建档入口：完整表单（名字、物种、生日、绝育、过敏史…都能填）。
  /// 早期版本只问名字和物种，导致详情页一半字段是空的。
  Future<void> _openAddPet(BuildContext context) async {
    await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute<bool>(builder: (_) => const PetFormPage()));
  }
}

class _PetCard extends StatelessWidget {
  const _PetCard({required this.data, this.onTap});

  final PetCardData data;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: _card(),
    );
  }

  Widget _card() {
    return Container(
      padding: const EdgeInsets.all(T.s4),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCardLg),
        boxShadow: T.softShadow,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          PetAvatar(
            species: data.pet.species,
            breed: data.pet.breed,
            avatarPath: data.pet.avatarPath,
            size: 56,
            radius: 18,
          ),
          const SizedBox(width: T.s3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  data.pet.name,
                  style: const TextStyle(
                    fontSize: T.h3,
                    fontWeight: FontWeight.w600,
                    color: T.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  data.subtitle,
                  style: const TextStyle(fontSize: T.bodyS, color: T.ink2),
                ),
                // FUT-001 要点①：老年期标识。只露一个词，不占副标题的位置 ——
                // 老年是长期状态，不该和「3 岁 2 月」抢同一行。
                if (data.isSenior) ...<Widget>[
                  const SizedBox(height: 4),
                  _seniorBadge(),
                ],
                if (data.hasWeight) ...<Widget>[
                  const SizedBox(height: T.s2),
                  _freshnessChip(data),
                ],
              ],
            ),
          ),
          const SizedBox(width: T.s2),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              // 有体重才用数值说话；没有体重就别拿"未记录体重"四个字
              // 抢走名字的位置 —— 它不是这行的主角。
              if (data.hasWeight)
                Text(
                  data.weightText,
                  style: TextStyle(
                    fontFamily: 'Roboto',
                    fontFeatures: T.tabular,
                    fontSize: T.h3,
                    fontWeight: FontWeight.w700,
                    color: data.isWeightExpired ? T.ink2 : T.ink,
                  ),
                )
              else
                const Text(
                  '未记录',
                  style: TextStyle(fontSize: T.bodyS, color: T.ink3Text),
                ),
              const SizedBox(height: 2),
              Text(
                data.hasWeight ? _agoLabel(data.freshness?.ageDays) : '还没称过',
                style: const TextStyle(fontSize: T.caption, color: T.ink3Text),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 老年标识。用中性色而不是警示色：老年不是病，也不是异常状态。
  Widget _seniorBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: T.surfaceAlt,
        borderRadius: BorderRadius.circular(T.rPill),
        border: Border.all(color: T.hairline),
      ),
      child: const Text(
        seniorBadgeLabel,
        style: TextStyle(fontSize: T.caption, color: T.ink2),
      ),
    );
  }

  Widget _freshnessChip(PetCardData data) {
    final WeightFreshness state =
        data.freshness?.state ?? WeightFreshness.missing;
    final (Color bg, Color fg, String label) = switch (state) {
      WeightFreshness.fresh => (
        const Color(0xFFEDF3EE),
        const Color(0xFF4E7A5F),
        '体重有效',
      ),
      WeightFreshness.stale => (
        const Color(0xFFFBF0DF),
        const Color(0xFFA9712F),
        '体重偏旧',
      ),
      WeightFreshness.expired => (
        const Color(0xFFFBE9E6),
        const Color(0xFFC05348),
        '体重过期 ${data.freshness?.ageDays ?? 0} 天',
      ),
      WeightFreshness.missing => (T.surfaceAlt, T.ink3Text, '未记录体重'),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(T.rPill),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: T.caption, color: fg),
      ),
    );
  }

  String _agoLabel(int? days) {
    if (days == null) return '';
    if (days <= 0) return '今天';
    return '$days 天前';
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(T.s6),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Container(
              width: 112,
              height: 112,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: T.oatSoft,
                borderRadius: BorderRadius.circular(32),
              ),
              child: Image.asset(
                PetIconAssets.charDog,
                width: 88,
                height: 88,
                fit: BoxFit.contain,
              ),
            ),
            const SizedBox(height: T.s3 + 4),
            const Text(
              '先建一只宠物的档案',
              style: TextStyle(
                fontSize: T.h3,
                fontWeight: FontWeight.w600,
                color: T.ink,
              ),
            ),
            const SizedBox(height: T.s2),
            const Text(
              '名字和物种就够了，其他可以慢慢补。\n数据只存在这台手机上。',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: T.bodyS, color: T.ink2, height: 1.6),
            ),
            const SizedBox(height: T.s5),
            // 主题里按钮最小尺寸是 Size(64,50)，需要全宽的地方自己撑开
            SizedBox(
              width: double.infinity,
              child: FilledButton(onPressed: onAdd, child: const Text('添加宠物')),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(T.s6),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            const Icon(Icons.error_outline, color: T.danger, size: 32),
            const SizedBox(height: T.s3),
            const Text(
              '数据读取失败',
              style: TextStyle(fontSize: T.h3, color: T.ink),
            ),
            const SizedBox(height: T.s2),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: T.caption, color: T.ink2),
            ),
          ],
        ),
      ),
    );
  }
}
