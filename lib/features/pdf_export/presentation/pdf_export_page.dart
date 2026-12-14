/// PDF 导出流程页：选模板 → 选时间范围 → 预览 → SAF 导出 / 分享。
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:printing/printing.dart';

import '../../../providers.dart';
import '../../../theme/app_theme.dart';
import '../../analytics/data/analytics_repository.dart';
import '../../settings/data/saf_file_bridge.dart' show safPdfMimeType;
import '../data/export_template_registry.dart';
import '../data/report_data_loader.dart';
import '../domain/pet_report_data.dart';
import '../data/pro_gate.dart';
import 'pro_paywall_sheet.dart';

/// 时间范围选项。null = 全部。
class _RangeOption {
  const _RangeOption(this.label, this.months);

  final String label;
  final int? months;
}

const List<_RangeOption> _rangeOptions = <_RangeOption>[
  _RangeOption('全部', null),
  _RangeOption('最近 3 月', 3),
  _RangeOption('最近 6 月', 6),
  _RangeOption('最近 12 月', 12),
];

/// 导出结果提示。
enum _ExportOutcome { saved, cancelled, failed }

/// PDF 导出流程页。
///
/// 主路径：选模板 → 选范围 → 点「生成预览」→ PdfPreview 里预览，
/// 右下角走 printing 自带的分享/打印；顶部「导出到…」走 SAF 写文件。
class PdfExportPage extends ConsumerStatefulWidget {
  const PdfExportPage({required this.petId, required this.petName, super.key});

  final String petId;
  final String petName;

  @override
  ConsumerState<PdfExportPage> createState() => _PdfExportPageState();
}

class _PdfExportPageState extends ConsumerState<PdfExportPage> {
  RegisteredTemplate _selected = availableTemplates().first;
  int _rangeIndex = 0;

  /// 已生成的字节缓存：换模板或范围后失效。
  Uint8List? _bytes;
  String _bytesKey = '';

  bool _generating = false;
  String? _error;

  String get _currentKey => '${_selected.id}|$_rangeIndex';

  DateTime? get _rangeStart {
    final int? months = _rangeOptions[_rangeIndex].months;
    if (months == null) return null;
    final DateTime now = DateTime.now();
    return DateTime(now.year, now.month - months, now.day);
  }

  Future<PetReportData> _loadData() {
    final ReportDataLoader loader = ReportDataLoader(ref.read(dbProvider));
    return loader.load(
      widget.petId,
      _selected.template.sections,
      rangeStart: _rangeStart,
      rangeEnd: DateTime.now(),
    );
  }

  Future<Uint8List?> _generate() async {
    final PetReportData data = await _loadData();
    return _selected.renderer.render(data, _selected.template);
  }

  /// 页面持有的是「渲染函数」，PdfPreview 每次 build 都会重新取。
  Future<Uint8List> _buildBytes() async {
    final String key = _currentKey;
    if (_bytes != null && _bytesKey == key) return _bytes!;
    final Uint8List bytes = await _generate() ?? Uint8List(0);
    _bytes = bytes;
    _bytesKey = key;
    return bytes;
  }

  Future<void> _regenerate() async {
    setState(() {
      _generating = true;
      _error = null;
      _bytes = null;
    });
    try {
      await _buildBytes();
      if (mounted) {
        setState(() => _generating = false);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _generating = false;
          _error = '生成失败：$e';
        });
      }
    }
  }

  /// SAF 导出：复用设置页备份的 MethodChannel 桥（createFile + writeBytes）。
  ///
  /// 付费埏门：2026-11-25 起「导出病历 PDF」是专业版功能。免费用户点导出先看
  /// 付费墙；预览与生成不受影响 —— 预览不落文件，先撞墙再预览反而是坏体验。
  Future<void> _exportViaSaf() async {
    if (!await ProGate.canExport(ref.read(dbProvider))) {
      if (!mounted) return;
      // paywall_shown（PRD §7）：付费墙真的弹出来了才算。
      // 不 await：埋点是旁路，等它落库再弹面板会给这一下点击加一次
      // 异步间隙（analyzer 也会因此报 use_build_context_synchronously）。
      unawaited(
        AnalyticsRepository(
          ref.read(dbProvider),
        ).log(AnalyticsEvent.paywallShown),
      );
      await showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        builder: (_) => const ProPaywallSheet(),
      );
      return;
    }
    final Uint8List bytes;
    try {
      bytes = await _buildBytes();
    } catch (e) {
      setState(() => _error = '生成失败：$e');
      return;
    }
    final String suggested =
        'petcare-report-${widget.petName}-${_stamp(DateTime.now())}.pdf';
    final String? uri = await ref
        .read(safFileBridgeProvider)
        .createFile(suggestedName: suggested, mimeType: safPdfMimeType);
    if (uri == null) {
      if (mounted) setState(() => _showOutcome(_ExportOutcome.cancelled));
      return;
    }
    try {
      await ref.read(safFileBridgeProvider).writeBytes(uri, bytes);
      // pdf_export_completed（PRD §7）：只有真的写进文件才算完成，
      // 取消 / 生成失败都不记 —— 否则这个数字会虚高。
      await AnalyticsRepository(
        ref.read(dbProvider),
      ).log(AnalyticsEvent.pdfExportCompleted);
      if (mounted) setState(() => _showOutcome(_ExportOutcome.saved));
    } catch (e) {
      if (mounted) setState(() => _error = '导出失败：$e');
    }
  }

  void _showOutcome(_ExportOutcome outcome) {
    final String msg = switch (outcome) {
      _ExportOutcome.saved => '已保存 PDF 文件',
      _ExportOutcome.cancelled => '已取消导出',
      _ExportOutcome.failed => '导出失败',
    };
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
  }

  static String _stamp(DateTime d) =>
      '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final List<RegisteredTemplate> templates = availableTemplates();

    return Scaffold(
      backgroundColor: T.canvas,
      appBar: AppBar(
        title: const Text('导出病历 PDF'),
        actions: <Widget>[
          TextButton(
            onPressed: _generating ? null : _exportViaSaf,
            child: const Text('导出到…'),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          _OptionsPanel(
            templates: templates,
            selectedId: _selected.id,
            rangeIndex: _rangeIndex,
            onTemplateChanged: (String id) {
              final RegisteredTemplate? t = templateById(id);
              if (t != null) {
                setState(() {
                  _selected = t;
                  _bytes = null;
                });
              }
            },
            onRangeChanged: (int i) =>
                setState(() => _rangeIndex = i),
            onGenerate: _generating ? null : _regenerate,
            generating: _generating,
          ),
          Expanded(
            child: _generating
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                ? _ErrorPanel(message: _error!, onRetry: _regenerate)
                : PdfPreview(
                    key: ValueKey<String>(_currentKey),
                    build: (PdfPageFormat format) => _buildBytes(),
                    pdfFileName:
                        'petcare-report-${widget.petName}-${_stamp(DateTime.now())}.pdf',
                    canChangePageFormat: false,
                    useActions: true,
                  ),
          ),
        ],
      ),
    );
  }
}

/// 模板 + 范围选择面板。
class _OptionsPanel extends StatelessWidget {
  const _OptionsPanel({
    required this.templates,
    required this.selectedId,
    required this.rangeIndex,
    required this.onTemplateChanged,
    required this.onRangeChanged,
    required this.onGenerate,
    required this.generating,
  });

  final List<RegisteredTemplate> templates;
  final String selectedId;
  final int rangeIndex;
  final ValueChanged<String> onTemplateChanged;
  final ValueChanged<int> onRangeChanged;
  final VoidCallback? onGenerate;
  final bool generating;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: T.surface,
      padding: const EdgeInsets.fromLTRB(T.pagePadding, T.s2, T.pagePadding, T.s2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text('模板', style: TextStyle(fontSize: T.bodyS, color: T.ink2)),
          const SizedBox(height: T.s1),
          Wrap(
            spacing: T.s2,
            runSpacing: T.s1,
            children: <Widget>[
              for (final RegisteredTemplate t in templates)
                ChoiceChip(
                  label: Text(t.template.name),
                  selected: t.id == selectedId,
                  onSelected: (bool v) {
                    if (v) onTemplateChanged(t.id);
                  },
                ),
            ],
          ),
          const SizedBox(height: T.s2),
          const Text('时间范围', style: TextStyle(fontSize: T.bodyS, color: T.ink2)),
          const SizedBox(height: T.s1),
          Wrap(
            spacing: T.s2,
            runSpacing: T.s1,
            children: <Widget>[
              for (int i = 0; i < _rangeOptions.length; i++)
                ChoiceChip(
                  label: Text(_rangeOptions[i].label),
                  selected: i == rangeIndex,
                  onSelected: (bool v) {
                    if (v) onRangeChanged(i);
                  },
                ),
            ],
          ),
          const SizedBox(height: T.s2),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: onGenerate,
              child: Text(generating ? '生成中…' : '生成预览'),
            ),
          ),
        ],
      ),
    );
  }
}

/// 错误面板。
class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(T.pagePadding),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(message, style: const TextStyle(fontSize: T.body, height: 1.5)),
            const SizedBox(height: T.s3),
            OutlinedButton(onPressed: onRetry, child: const Text('重试')),
          ],
        ),
      ),
    );
  }
}
