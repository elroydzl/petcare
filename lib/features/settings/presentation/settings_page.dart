import 'dart:typed_data';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/crash_log.dart';
import '../../../providers.dart';
import '../../../theme/app_theme.dart';
import '../../analytics/data/analytics_repository.dart';
import '../../analytics/presentation/analytics_stats_page.dart';
import '../../notifications/presentation/notification_settings_page.dart';
import '../../pdf_export/data/pro_gate.dart';
import '../../pets/presentation/archived_pets_page.dart';
import '../../timeline/data/attachment_store.dart';
import '../../timeline/data/timeline_repository.dart';
import '../data/backup_crypto.dart';
import '../data/backup_service.dart';
import '../data/saf_file_bridge.dart';
import '../data/settings_repository.dart';

/// 设置页。目前只做一件事：让「数据在你自己手里」这句话是真的——
/// 能备份、能恢复、能导出、能清空。
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  /// 界面上显示的版本号。必须与 pubspec.yaml 的 `version:` 手工保持一致 ——
  /// 之前它停在 0.1.5 而安装包已经是 0.2.0，报告 S-01 里用户看到的版本
  /// 比实际装的新版本旧（S3#8）。这里提成常量，改版本时只改一处。
  static const String versionLabel = '0.2.0';

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  LocalStats? _stats;
  bool _busy = false;

  /// 用户设的备份口令（null = 没设过）。S13 换机恢复靠它，也靠写死的 123。
  String? _passphrase;

  /// PDF 导出的本地解锁开关（`pro.enabled`）。默认关闭 = 导出先付付费墙。
  bool _proUnlocked = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // 开关状态只依赖一个偏好键，跟存储统计无关，先单独读出来，
    // 免得统计算得慢时开关先显示了一个错的（默认关）状态。
    final bool pro = await ProGate.isPro(ref.read(dbProvider));
    if (!mounted) return;
    setState(() => _proUnlocked = pro);

    final SettingsRepository repo = ref.read(settingsRepositoryProvider);
    final LocalStats s = await repo.loadStats();
    final String? pass = await repo.backup.storedPassphrase();
    if (!mounted) return;
    setState(() {
      _stats = s;
      _passphrase = pass;
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      _toast('出错了：$e', danger: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toast(String text, {bool danger = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        backgroundColor: danger ? T.danger : null,
        duration: Duration(seconds: danger ? 5 : 3),
      ),
    );
  }

  /// 手动解锁 PDF 导出：只写本机偏好（`pro.enabled`），不接支付、不区分账号。
  ///
  /// 导出页每次点「导出到…」都现读这个键，所以拨完开关不用重启页面，
  /// 下一次导出就按新状态走。
  Future<void> _setProUnlocked(bool value) async {
    await ProGate.setPro(ref.read(dbProvider), value);
    // unlock_switch_on / unlock_switch_off（PRD §7）：开关拨动本身。
    // 只记方向，不记拨动前的状态 —— 那是可以从事件序列推出来的冗余信息。
    await AnalyticsRepository(ref.read(dbProvider)).log(
      value ? AnalyticsEvent.unlockSwitchOn : AnalyticsEvent.unlockSwitchOff,
    );
    if (!mounted) return;
    setState(() => _proUnlocked = value);
    _toast(value ? '已解锁：导出 PDF 不再弹付费墙' : '已锁定：导出 PDF 前会先弹付费墙');
  }

  /// 通知相关的一切都收在独立页面里，设置页只做入口。
  void _openNotificationSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const NotificationSettingsPage(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final LocalStats? s = _stats;

    return Scaffold(
      backgroundColor: T.canvas,
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
        children: <Widget>[
          _StorageCard(stats: s),
          const SizedBox(height: 20),
          const _SectionLabel('数据'),
          _Group(
            children: <Widget>[
              _Row(
                icon: Icons.save_outlined,
                title: '立即备份',
                subtitle: s == null
                    ? '统计中…'
                    : '上次备份：${s.lastBackupText} · 自动备份保留 3 份',
                onTap: _busy ? null : () => _run(_backupNow),
              ),
              _Row(
                icon: Icons.restore_outlined,
                title: '从备份恢复',
                subtitle: '.petcare 包 · 恢复前会自动备份当前数据',
                onTap: _busy ? null : () => _run(_pickBackup),
              ),
              _Row(
                icon: Icons.password_outlined,
                title: '备份口令',
                subtitle: _passphrase == null
                    ? '未设置自定义口令（使用默认保护），建议设置个人口令'
                    : '已设置 · 换机或重装恢复备份时输入',
                onTap: _busy ? null : () => _run(_editPassphrase),
              ),
              _Row(
                icon: Icons.file_upload_outlined,
                title: '导出备份到手机',
                subtitle: '选个位置存 .petcare 包，用口令加密，换机、重装都能恢复',
                onTap: _busy ? null : () => _run(_exportViaSaf),
              ),
              _Row(
                icon: Icons.file_download_outlined,
                title: '从手机导入备份',
                subtitle: '文件管理器里选 .petcare 包，可选合并或整体替换',
                onTap: _busy ? null : () => _run(_importViaSaf),
              ),
              _Row(
                icon: Icons.ios_share_outlined,
                title: '导出全部数据',
                subtitle: '加密的 JSON 快照，用备份口令就能解开',
                onTap: _busy ? null : () => _run(_export),
              ),
              _SwitchRow(
                icon: Icons.schedule,
                title: '自动备份',
                subtitle: '每次启动检查一次，每周最多做一份',
                value: s?.autoBackupEnabled ?? true,
                onChanged: _busy
                    ? null
                    : (bool v) async {
                        await ref
                            .read(settingsRepositoryProvider)
                            .setAutoBackupEnabled(v);
                        await _load();
                      },
              ),
            ],
          ),
          const SizedBox(height: 20),
          const _SectionLabel('档案导出'),
          _Group(
            children: <Widget>[
              _SwitchRow(
                key: const ValueKey<String>('pro-unlock-switch'),
                icon: Icons.workspace_premium_outlined,
                title: '手动解锁 PDF 导出',
                subtitle: _proUnlocked
                    ? '已解锁：点「导出到…」直接存 PDF，不再弹付费墙。状态存本机，重启后保持'
                    : '未解锁：点「导出到…」会先弹付费墙。打开即在本机放行，重启后保持',
                value: _proUnlocked,
                onChanged: _busy ? null : _setProUnlocked,
              ),
            ],
          ),
          const SizedBox(height: 20),
          const _SectionLabel('本地统计'),
          _Group(
            children: <Widget>[
              _Row(
                key: const ValueKey<String>('analytics-stats-entry'),
                icon: Icons.insights_outlined,
                title: '使用统计',
                subtitle: '本周北极星指标与 14 个事件的累计次数 · 只在本机，不上传',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const AnalyticsStatsPage(),
                  ),
                ),
              ),
              _Row(
                key: const ValueKey<String>('sweep-orphan-attachments'),
                icon: Icons.cleaning_services_outlined,
                title: '清理无主附件',
                subtitle: '扫出盘上没有记录指向的照片和 PDF · 先看体积再决定删',
                onTap: _sweepOrphans,
              ),
            ],
          ),
          const SizedBox(height: 20),
          const _SectionLabel('提醒'),
          _Group(
            children: <Widget>[
              _Row(
                icon: Icons.notifications_active_outlined,
                title: '提醒通知',
                subtitle: '系统通知权限、精确闹钟与后台白名单',
                onTap: _openNotificationSettings,
              ),
            ],
          ),
          const SizedBox(height: 20),
          const _SectionLabel('关于'),
          _Group(
            children: <Widget>[
              _Row(
                icon: Icons.inventory_2_outlined,
                title: '已归档的宠物',
                subtitle: '归档不等于删除，随时能找回',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<bool>(
                    builder: (_) => const ArchivedPetsPage(),
                  ),
                ),
              ),
              _Row(
                icon: Icons.info_outline,
                title: '版本',
                subtitle:
                    '${SettingsPage.versionLabel} · 本地 MVP（无账号、无云同步）',
                onTap: null,
              ),
              _Row(
                icon: Icons.medical_information_outlined,
                title: '用药剂量规则来源',
                subtitle: '红线规则库 v2026.11 · 每条都标了出处',
                onTap: null,
              ),
              const _BodyNote(
                text:
                    'PetCare 记录你填的东西，不替兽医下诊断。'
                    '剂量页只做换算与执行记录；命中红线药物时整页不显示任何数字。',
              ),
            ],
          ),
          const SizedBox(height: 20),
          const _SectionLabel('危险操作'),
          _Group(
            children: <Widget>[
              _Row(
                icon: Icons.delete_forever_outlined,
                title: '清空所有数据',
                subtitle: '会先自动备份一份，但清空本身不可撤销',
                danger: true,
                onTap: _busy ? null : () => _run(_clearAll),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _backupNow() async {
    final File f = await ref
        .read(settingsRepositoryProvider)
        .backup
        .createBackup();
    final int bytes = await f.length();
    await _load();
    if (!mounted) return;
    _toast('已备份：${p.basename(f.path)}（${_size(bytes)}）');
  }

  /// 「导出全部数据」：把加密 JSON 快照写到用户拿得到的地方。
  ///
  /// 以前这里直接写进应用私有目录，然后弹窗告诉用户「这个目录是私有空间，
  /// 得连电脑才能拷出来，接系统文件选择器还没做」—— 用户点了导出，文件
  /// 却不在他能打开的任何一个地方，等于没导出（REPORT S2#2 / S-04）。
  ///
  /// 现在优先走 SAF（ACTION_CREATE_DOCUMENT）：用户自己挑位置，落盘就是
  /// 他拿得到的地方。只有平台不支持（iOS / 测试环境）或系统没有文件选择
  /// 器时，才退回私有目录，并且明确说清文件在哪、怎么拿到。
  Future<void> _export() async {
    final SettingsRepository repo = ref.read(settingsRepositoryProvider);
    final SafFileBridge bridge = ref.read(safFileBridgeProvider);

    // 加密写在业务层：UI 拿到的已经是密文字节，明文连这里都不到手，
    // 也就不存在「顺手写个明文文件」的可能。
    final String? name = await repo.backup.exportSealedViaSaf(bridge);

    if (name != null) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (BuildContext c) => AlertDialog(
          title: const Text('已导出'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '文件：$name',
                style: const TextStyle(fontSize: T.bodyS),
              ),
              const SizedBox(height: 10),
              const Text(
                '文件是加密的（AES-256-GCM，密钥在这台手机的 Keystore 里，'
                'App 卸载后连自己也解不开），拷到电脑上打开只会是乱码。'
                '要在本机还原，用「从手机导入备份」选这个文件即可。',
                style: TextStyle(fontSize: T.bodyS, height: 1.6),
              ),
            ],
          ),
          actions: <Widget>[
            FilledButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
      return;
    }

    // 兜底：没有 SAF。这里**不静默成功** —— 私有目录用户拿不到，
    // 必须把路径和「怎么拿出来」写清楚，否则就是这次要修的那个 bug。
    final Uint8List sealed = await repo.backup.exportSealedJson();
    final Directory dir = await repo.backup.backupDir();
    final Directory parent = dir.parent;
    final File f = File(
      p.join(parent.path, BackupService.sealedExportName(DateTime.now())),
    );
    await f.writeAsBytes(sealed, flush: true);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('已导出'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '文件：${p.basename(f.path)}',
              style: const TextStyle(fontSize: T.bodyS),
            ),
            const SizedBox(height: 6),
            Text(
              f.path,
              style: TextStyle(
                fontSize: T.caption,
                color: T.ink3Text,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              '文件是加密的（AES-256-GCM，密钥在这台手机的 Keystore 里，'
              'App 卸载后连自己也解不开），拷到电脑上打开只会是乱码。'
              '要在本机还原，用「从手机导入备份」选这个文件即可。',
              style: TextStyle(fontSize: T.bodyS, height: 1.6),
            ),
            const SizedBox(height: 6),
            const Text(
              '这台设备没有可用的系统文件选择器，文件只能先放在应用私有目录：'
              '用文件管理器或连电脑，按上面的路径拷出来。',
              style: TextStyle(fontSize: T.bodyS, height: 1.6),
            ),
          ],
        ),
        actions: <Widget>[
          FilledButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  /// 问一次备份口令。
  ///
  /// 返回 null = 用户点了取消（调用方按「放弃这次操作」处理）；
  /// 返回空串 = 没口令（调用方会退回「本机已存 → 内置口令」）。
  Future<String?> _askPassphrase({
    required String title,
    required String body,
  }) async {
    final TextEditingController controller = TextEditingController();
    try {
      return await showDialog<String>(
        context: context,
        builder: (BuildContext c) => AlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(body, style: const TextStyle(fontSize: T.bodyS, height: 1.6)),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                autofocus: true,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: '备份口令',
                  hintText: '忘了就留空',
                ),
                onSubmitted: (String value) => Navigator.pop(c, value),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, controller.text),
              child: const Text('确定'),
            ),
          ],
        ),
      );
    } finally {
      controller.dispose();
    }
  }

  /// 设/改备份口令。改完之后产的包用新口令 + 内置口令两个槽；
  /// 已经存在的旧包不受影响（旧口令与内置口令都还能开）。
  Future<void> _editPassphrase() async {
    final BackupService svc = ref.read(settingsRepositoryProvider).backup;
    final String current = await svc.storedPassphrase() ?? '';
    if (!mounted) return;

    final TextEditingController controller = TextEditingController(text: current);
    String? error;
    final bool? save = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => StatefulBuilder(
        builder: (BuildContext c, void Function(void Function()) setLocal) =>
            AlertDialog(
              title: const Text('备份口令'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    '备份用这个口令加密。换机或卸载重装后，输入它就能把备份恢复回来；'
                    '忘了也能用内置口令 '
                    '${BackupCrypto.fallbackPassphrase} 恢复。',
                    style: TextStyle(fontSize: T.bodyS, height: 1.6),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '要知道的事：内置口令写在 App 里，谁拿到你的备份文件都能用它解开。'
                    '自己设的口令只挡「拿到备份但不知道内置口令」的人。',
                    style: TextStyle(fontSize: T.caption, height: 1.6),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: controller,
                    autofocus: true,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: '口令（4 位以上）',
                      errorText: error,
                    ),
                  ),
                ],
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.pop(c, false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () {
                    final String? invalid =
                        BackupService.validatePassphrase(controller.text);
                    if (invalid != null) {
                      setLocal(() => error = invalid);
                      return;
                    }
                    Navigator.pop(c, true);
                  },
                  child: const Text('保存'),
                ),
              ],
            ),
      ),
    );
    if (save != true) {
      controller.dispose();
      return;
    }
    final String value = controller.text;
    controller.dispose();
    await svc.setPassphrase(value);
    await _load();
    if (!mounted) return;
    _toast('口令已保存：之后的备份用新口令加密，旧备份仍可用旧口令或内置口令解开');
  }

  Future<void> _pickBackup() async {
    final BackupService svc = ref.read(settingsRepositoryProvider).backup;
    final List<File> files = await svc.listBackups();
    if (!mounted) return;
    if (files.isEmpty) {
      _toast('还没有备份文件，先点「立即备份」');
      return;
    }

    final File? chosen = await showModalBottomSheet<File>(
      context: context,
      useSafeArea: true,
      backgroundColor: T.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (BuildContext c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
              child: Text(
                '选一个备份',
                style: TextStyle(
                  fontSize: T.h2,
                  fontWeight: FontWeight.w600,
                  color: T.ink,
                ),
              ),
            ),
            for (final File f in files)
              ListTile(
                leading: Icon(
                  p.basename(f.path).contains('-auto-')
                      ? Icons.autorenew
                      : Icons.save_outlined,
                  color: T.ink2,
                  size: 20,
                ),
                title: Text(
                  p.basename(f.path),
                  style: const TextStyle(fontSize: T.bodyS),
                ),
                subtitle: Text(
                  '${_size(f.lengthSync())} · '
                  '${p.basename(f.path).contains('-auto-') ? '自动备份' : '手动备份'}',
                  style: TextStyle(fontSize: T.caption, color: T.ink3Text),
                ),
                onTap: () => Navigator.pop(c, f),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;

    final Map<String, Object?> manifest = await svc.readManifest(chosen);
    if (!mounted) return;

    // S13：新包（带 kdf 段）是口令双槽，恢复时要给用户一个输口令的地方；
    // 老包没有这一段，是绑在 Keystore 上的 v1，不需要问。
    String? passphrase;
    if (manifest['kdf'] != null) {
      final String? typed = await _askPassphrase(
        title: '输入备份口令',
        body:
            '这份备份用口令加密。输入你设过的备份口令；'
            '忘了就留空，会试内置口令 ${BackupCrypto.fallbackPassphrase}。',
      );
      if (typed == null || !mounted) return; // 取消 = 放弃这次恢复
      passphrase = typed;
    }

    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('恢复这份备份？'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '备份时间：${manifest['createdAt'] ?? '未知'}',
              style: const TextStyle(fontSize: T.bodyS),
            ),
            Text(
              '记录数：${manifest['rowCount'] ?? '未知'}',
              style: const TextStyle(fontSize: T.bodyS),
            ),
            const SizedBox(height: 10),
            const Text(
              '当前设备里的数据会被这份备份替换。替换前会自动存一份自动备份，'
              '恢复错了还能再恢复回来。',
              style: TextStyle(fontSize: T.bodyS, height: 1.6),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('恢复'),
          ),
        ],
      ),
    );
    if (ok != true) return;

    final RestoreResult r;
    try {
      r = await svc.restoreFrom(chosen, passphrase: passphrase);
    } catch (error, stack) {
      // PRD §10 C6：恢复失败必须给用户一个明确的失败页，而不是只把异常
      // 冒给 runZonedGuarded（那样只有 CrashLog 知道，界面零反馈）。
      // 事务外的异常意味着数据没被替换，所以这里要同时把「数据还在」说清楚。
      CrashLog.recordError(error, stack, context: 'settings.restoreFrom');
      if (!mounted) return;
      await _showRestoreFailed(error);
      return;
    }
    await _load();
    if (!mounted) return;
    _toastRestored(r);
  }

  /// PC-009：附件恢复数量必须让用户看见——「恢复完了但照片没回来」
  /// 是这次 P0 的原始症状，界面不报就等于没修。老包无附件时不加尾巴。
  /// 「从文件恢复」和「从手机导入」两条路径共用这段文案。
  ///
  /// PRD §10 C6 三态：有文件没写成功属于**部分成功**，不能混在成功 toast 里 ——
  /// 那种「已恢复 320 行（2 个文件没写成功）」的一句话，用户只会记住前半句。
  void _toastRestored(RestoreResult r) {
    if (restoreOutcomeOf(r) == RestoreOutcome.partial) {
      _showPartialRestore(r);
      return;
    }
    _toast('已恢复 ${r.rowCount} 行 / ${r.tableCount} 张表');
  }

  /// 部分成功页：把「成了什么」和「没成什么」分成两栏说清楚。
  Future<void> _showPartialRestore(RestoreResult r) async {
    await showDialog<void>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('恢复完成，但有文件没回来'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            for (final String line in partialRestoreSummary(r))
              Text(
                line,
                style: const TextStyle(fontSize: T.bodyS, height: 1.6),
              ),
          ],
        ),
        actions: <Widget>[
          FilledButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  /// 失败页（PRD §10 C6）。失败原因必须露出来：只写「恢复失败」等于什么都没说，
  /// 用户既不知道数据有没有坏，也不知道还能不能重试。
  Future<void> _showRestoreFailed(Object error) async {
    final RestoreFailureText text = restoreFailureText(error);
    await showDialog<void>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('恢复失败'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              text.reason,
              style: const TextStyle(fontSize: T.bodyS, height: 1.6),
            ),
            const SizedBox(height: 8),
            Text(
              text.guidance,
              style: const TextStyle(fontSize: T.bodyS, height: 1.6),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  /// SAF 导出：系统文件选择器里选位置，包写到用户选的地方。
  Future<void> _exportViaSaf() async {
    final String? name = await ref
        .read(settingsRepositoryProvider)
        .backup
        .exportViaSaf(ref.read(safFileBridgeProvider));
    if (!mounted) return;
    if (name == null) {
      _toast('已取消导出');
      return;
    }
    _toast('已导出：$name');
  }

  /// SAF 导入：选 .petcare 包，选「合并」（按 rev 高者胜）或「整体替换」。
  Future<void> _importViaSaf() async {
    final BackupService svc = ref.read(settingsRepositoryProvider).backup;
    // 先弹模式选择，再开文件选择器——取消模式就不碰文件系统。
    final bool? merge = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      backgroundColor: T.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (BuildContext c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
              child: Text(
                '怎么导入这份备份？',
                style: TextStyle(fontSize: T.h3, height: 1.4),
              ),
            ),
            ListTile(
              title: const Text('合并（按新旧保留，缺的补上）'),
              subtitle: const Text('两边都有的记录按版本号新的赢，适合换机后合并数据'),
              onTap: () => Navigator.pop(c, true),
            ),
            ListTile(
              title: const Text('整体替换'),
              subtitle: const Text('当前数据全部被备份替换，替换前自动存一份保险备份'),
              onTap: () => Navigator.pop(c, false),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (merge == null || !mounted) return;

    // 覆盖模式再确认一次——这是不可逆操作，宁可多一步。
    if (!merge) {
      final bool? ok = await showDialog<bool>(
        context: context,
        builder: (BuildContext c) => AlertDialog(
          title: const Text('确认整体替换？'),
          content: const Text(
            '当前设备里的所有数据会被选中的备份替换。\n'
            '替换前会自动存一份保险备份（保留最近 3 份），恢复错了还能找回来。',
            style: TextStyle(fontSize: T.bodyS, height: 1.6),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('替换'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }

    final ImportOutcome? outcome = await svc.restoreViaSaf(
      ref.read(safFileBridgeProvider),
      merge: merge,
      // 文件是用户自己挑的，进去之前不知道有没有口令；候选口令全失败时
      // 才弹一次输入框（取消就按失败处理，不会静默丢数据）。
      askPassphrase: () => _askPassphrase(
        title: '输入备份口令',
        body:
            '这份备份用口令加密。输入你设过的备份口令；'
            '忘了就留空，会试内置口令 ${BackupCrypto.fallbackPassphrase}。',
      ),
    );
    await _load();
    if (!mounted) return;
    if (outcome == null) return; // 用户在选择器里取消了，不弹提示。
    final RestoreResult? replaced = outcome.replaced;
    if (replaced != null) {
      _toastRestored(replaced);
      return;
    }
    final MergeResult? merged = outcome.merged;
    if (merged != null) _toastMerged(merged);
  }

  /// PC-009 补漏：合并导入也必须报附件/头像的真实计数。
  ///
  /// 过去的文案只有「已合并导入」，用户看到数据库里有记录、时间轴却全是灰底破图，
  /// 拿不到任何「图没回来」的信号。这里把恢复数、保留数、失败数分别说清。
  void _toastMerged(MergeResult r) {
    final MergeToast toast = mergeToastText(r);
    _toast(toast.text, danger: toast.danger);
  }

  /// 第 6 步：扫出盘上没有记录指向的附件，先报体积再让用户决定。
  ///
  /// 为什么不自动删：软删的记录、备份恢复留下的旧副本都可能是「暂时没主」，
  /// 静默清掉等于替用户做决定。这里只做一次扫描 + 一次明确确认。
  Future<void> _sweepOrphans() async {
    final AttachmentStore store = AttachmentStore();
    final Set<String> keep = await ref
        .read(timelineRepositoryProvider)
        .liveAttachmentFiles();
    final OrphanSweep sweep = await store.sweepOrphans(keep: keep);
    if (!mounted) return;
    if (sweep.isEmpty) {
      _toast('没有找到无主附件，存储是干净的');
      return;
    }
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('清理无主附件？'),
        content: Text(
          '盘上有 ${sweep.count} 个文件没有任何记录指向，共 ${_size(sweep.byteSize)}。\n\n'
          '它们可能是删过的记录留下的、或者恢复备份时多出来的副本。'
          '删掉不影响时间轴里现有的附件。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('先留着'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: T.danger),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('清理'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final int removed = await store.deleteFiles(sweep.fileNames);
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    _toast(
      removed == sweep.count
          ? '已清理 $removed 个文件，腾出 ${_size(sweep.byteSize)}'
          : '清理了 $removed / ${sweep.count} 个文件，其余被占用或已不存在',
    );
  }

  Future<void> _clearAll() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('清空所有数据？'),
        content: const Text(
          '宠物档案、健康记录、处方、体重、提醒全部清掉。\n'
          '清空前会自动做一次自动备份，可以在「从备份恢复」里找回。\n'
          '物种档案和红线药物库属于内置数据，不受影响。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: T.danger),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final File safety = await ref
        .read(settingsRepositoryProvider)
        .clearAllData();
    await _load();
    if (!mounted) return;
    _toast('已清空。清空前的数据在 ${p.basename(safety.path)}');
  }

  static String _size(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}

class _StorageCard extends StatelessWidget {
  const _StorageCard({required this.stats});

  final LocalStats? stats;

  @override
  Widget build(BuildContext context) {
    final LocalStats? s = stats;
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
              Expanded(
                child: Text(
                  '本机存储 · 未登录',
                  style: TextStyle(
                    fontSize: T.h3,
                    fontWeight: FontWeight.w600,
                    color: T.ink,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFEDF3EE),
                  borderRadius: BorderRadius.circular(T.rPill),
                ),
                child: const Text(
                  '本地优先',
                  style: TextStyle(fontSize: T.caption, color: Color(0xFF4E7A5F)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            s == null
                ? '统计中…'
                : '${s.petCount} 只宠物 · ${s.recordCount} 条记录'
                      '${s.attachmentCount > 0 ? ' · ${s.attachmentCount} 个附件' : ''}',
            style: TextStyle(fontSize: T.bodyS, color: T.ink2),
          ),
          const SizedBox(height: 8),
          Text(
            '所有数据存在这台手机里，不上传、不需要注册。换机时用「备份」带走。',
            style: TextStyle(fontSize: T.bodyS, color: T.ink3Text, height: 1.6),
          ),
        ],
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
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        text,
        style: TextStyle(fontSize: T.bodyS, color: T.ink3Text, letterSpacing: 0.4),
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final List<Widget> rows = <Widget>[];
    for (int i = 0; i < children.length; i++) {
      if (i > 0) {
        rows.add(
          Padding(
            padding: const EdgeInsets.only(left: 52),
            child: Divider(height: 1, thickness: 1, color: T.hairline),
          ),
        );
      }
      rows.add(children[i]);
    }
    return Container(
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.hairline),
        boxShadow: T.elev1,
      ),
      child: Column(children: rows),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.onTap,
    this.danger = false,
    super.key,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final Color fg = danger ? T.danger : T.ink;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
        child: Row(
          children: <Widget>[
            Icon(icon, size: 20, color: danger ? T.danger : T.ink2),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: T.body,
                      fontWeight: FontWeight.w500,
                      color: fg,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: T.caption,
                      color: T.ink3Text,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
            if (onTap != null)
              Icon(Icons.chevron_right, size: 18, color: T.ink3Text),
          ],
        ),
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 20, color: T.ink2),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: TextStyle(
                    fontSize: T.body,
                    fontWeight: FontWeight.w500,
                    color: T.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: T.caption, color: T.ink3Text, height: 1.4),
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

class _BodyNote extends StatelessWidget {
  const _BodyNote({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      child: Text(
        text,
        style: TextStyle(fontSize: T.caption, color: T.ink3Text, height: 1.7),
      ),
    );
  }
}

/// 合并导入提示条的文案与语气（抽出来是为了能直接断言，不用起 widget 树）。
/// 恢复结果的两态（PRD §10 C6 的「成功 / 部分成功」）。
///
/// 「失败」不在这里：失败是异常路径，根本走不到 RestoreResult，
/// 由 [restoreFailureText] 单独表达。三态在界面上各有独立落点，不共用一句 toast。
enum RestoreOutcome { succeeded, partial }

RestoreOutcome restoreOutcomeOf(RestoreResult r) =>
    r.failedFiles > 0 ? RestoreOutcome.partial : RestoreOutcome.succeeded;

/// 部分成功页的正文（逐行）。纯函数：对话框本身没法直接断言文案，
/// 但「成了什么 / 没成什么」这两句必须能被测试盯住。
List<String> partialRestoreSummary(RestoreResult r) => <String>[
  '记录已经恢复：${r.rowCount} 行 / ${r.tableCount} 张表。',
  if (r.restoredFiles > 0) '文件恢复：${r.restoredFiles} 个。',
  '有 ${r.failedFiles} 个文件没写成功（通常是照片或头像）。'
      '记录不受影响，这些文件可以再把同一份备份恢复一次。',
];

/// 失败页文案：一句「为什么」+ 一句「怎么办」。
///
/// 抽成纯函数是为了能测：失败态原本没有任何测试夹具（reviewer 的 C6 四条缺口之一），
/// 而 UI 里塞满 showDialog 的部分没法直接断言文案。
class RestoreFailureText {
  const RestoreFailureText(this.reason, this.guidance);

  final String reason;
  final String guidance;
}

RestoreFailureText restoreFailureText(Object error) {
  // 口令问题必须单独说清楚：它既不是「包坏了」也不是「文件没了」，
  // 用户手里的东西是完好的，只差一个口令 —— 而内置口令永远兜得住。
  if (error is BackupPassphraseException) {
    return const RestoreFailureText(
      '这份备份用口令加密，现在这个口令解不开。',
      '你的数据没有被替换。再试一次并输入备份时设的口令；'
      '忘了自己设的口令，就在口令框里输入 '
      '${BackupCrypto.fallbackPassphrase}（内置口令），一样能恢复。',
    );
  }
  if (error is BackupLegacyKeyException) {
    return const RestoreFailureText(
      '这份备份是旧版加密的，钥匙存在导出它的那台手机上。',
      '你的数据没有被替换（替换前已经自动存了一份备份）。'
      '旧包换机后解不开，请在旧手机上重新做一份带口令的备份再带走。',
    );
  }
  final String raw = error.toString();
  final bool looksLikeBadArchive =
      error is FormatException ||
      raw.contains('不是有效的备份') ||
      raw.contains('manifest') ||
      raw.contains('archive');
  if (looksLikeBadArchive) {
    return const RestoreFailureText(
      '这份备份读不出来：包结构不完整，或者在传输过程中被改过。',
      '你的数据没有被替换。换一份备份再试；也可以先用「立即备份」把当前数据存一份。',
    );
  }
  if (error is FileSystemException) {
    return const RestoreFailureText(
      '读不到这个备份文件，可能已经被移动或删除了。',
      '你的数据没有被替换。重新选一次文件；如果备份放在云盘里，先下载到本机再恢复。',
    );
  }
  return RestoreFailureText(
    '恢复过程中出错：$raw',
    '你的数据没有被替换（替换前已经自动存了一份备份）。可以再试一次；'
    '如果反复失败，请保留这份备份文件和这条错误信息。',
  );
}

class MergeToast {
  const MergeToast(this.text, {this.danger = false});

  final String text;
  final bool danger;
}

/// 把合并结果翻成人话：行数 / 附件 / 头像 / 本地较新保留 / 失败。
///
/// PC-009 的原始症状是「数据库行都在、提示只说已合并导入、图一张没回来」，
/// 所以这里有三个必须：附件数与头像数分开说、保留数与失败数都要露出来、
/// 失败时切 danger 语气，不许静默。
MergeToast mergeToastText(MergeResult r) {
  final MergeFileReport f = r.files;
  final StringBuffer msg = StringBuffer('已合并导入 ${r.mergedRows} 行');
  if (f.restoredTotal > 0) {
    msg.write('，恢复附件 ${f.restoredAttachments} 个');
    if (f.restoredAvatars > 0) msg.write('、头像 ${f.restoredAvatars} 个');
  } else if (f.unchanged > 0) {
    msg.write('，${f.unchanged} 个文件与包内一致');
  }
  if (f.keptNewer > 0) {
    msg.write('，${f.keptNewer} 个文件本地较新已保留');
  }
  if (f.failedFiles > 0) {
    return MergeToast(
      '$msg（${f.failedFiles} 个文件没写成功）',
      danger: true,
    );
  }
  return MergeToast(msg.toString());
}
