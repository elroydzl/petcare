import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 崩溃与未捕获异常的本地落盘。
///
/// 为什么要有它：release 包里用户只会看到一句「这块内容没能显示出来」，
/// 我这边没有任何线索。没有落盘就等于每次用户报「打不开」都只能猜。
///
/// 三条硬约束（按重要性排）：
///   1. **不写业务数据**。日志里只有异常类型、消息、堆栈、页面名、时间。
///      宠物名、病历、用药剂量、体重这些一个字节都不进日志——堆栈里万一带了
///      SQL 参数（drift 的异常会带 variables），在 [sanitize] 里统一打掉。
///   2. **绝不影响主流程**。所有 IO 都在 try 里，失败就静默放弃；
///      写日志本身抛异常不允许把 App 拖挂，也不允许盖住原始异常。
///   3. **有上限**。单文件 64KB 截断，目录最多 20 个文件，超了删最旧的。
///      不设上限的日志目录，三个月后就是几百 MB，用户会把它当成 App 的问题。
///
/// 去重：同一个 fingerprint（异常类型 + 首个业务栈帧）在 10 秒内只写一次。
/// 一个在 build 里抛的异常每帧都会触发，不去重会在一秒内写满整个目录。
class CrashLog {
  CrashLog._();

  static const int _maxFiles = 20;
  static const int _maxBytesPerFile = 64 * 1024;
  static const Duration _dedupeWindow = Duration(seconds: 10);
  static const String _dirName = 'crash';

  static Directory? _dir;
  static final Map<String, DateTime> _recent = <String, DateTime>{};
  static bool _installed = false;

  /// 安装全局钩子。可重复调用，只有第一次生效。
  ///
  /// [appVersion] 写进日志头，方便对齐「用户说的是哪个包」。
  static Future<void> install({String appVersion = ''}) async {
    if (_installed) return;
    _installed = true;
    _appVersion = appVersion;

    // 1) Flutter 框架内的异常（build/layout/paint/手势回调里抛的都在这里）
    final FlutterExceptionHandler? previous = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      // 先把异常交给外层：崩溃日志是附加动作，不是拦截动作。
      // 顺序很重要——先 previous 再落盘，否则原来的红屏/上报会被我们吞掉。
      previous?.call(details);
      recordError(
        details.exception,
        details.stack,
        context: _contextOf(details),
        fatal: false,
      );
    };

    // 2) 引擎/平台侧的未捕获异常（isolate 外的错误走这里）
    final bool Function(Object, StackTrace)? oldPlatform = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      recordError(error, stack, context: 'platform', fatal: true);
      // 返回 true 表示已处理：不返回 true 在 release 下会直接终止进程，
      // 血本无归——用户的输入没保存就没了。宁可界面卡一下也不要进程没了。
      final bool handledByOld = oldPlatform?.call(error, stack) ?? false;
      return handledByOld || true;
    };

    // 3) 清一次老日志，避免历史遗留把新问题的位置挤掉
    unawaited(_trim());
  }

  /// 在 runZonedGuarded 里用。把 zone 内未捕获的异步异常也记下来。
  ///
  /// 注意：Flutter 的 runApp 必须在同一个 zone 里调用，否则 zone 内拿不到
  /// 绑定。用法见 main.dart。
  static void recordZoneError(Object error, StackTrace stack) {
    recordError(error, stack, context: 'zone', fatal: true);
  }

  static String _appVersion = '';

  /// 落一条日志。永远不抛异常。
  static void recordError(
    Object error,
    StackTrace? stack, {
    String context = '',
    bool fatal = false,
  }) {
    try {
      final String type = error.runtimeType.toString();
      final String message = sanitize(error.toString());
      final String trace = sanitize(stack?.toString() ?? '');
      final String fp = _fingerprint(type, trace);

      if (_isDuplicate(fp)) return;
      _recent[fp] = DateTime.now();
      if (_recent.length > 200) {
        // 防止长期运行后 map 无限增长
        _recent.removeWhere((String _, DateTime at) =>
            DateTime.now().difference(at) > _dedupeWindow);
      }

      final StringBuffer sb = StringBuffer();
      sb.writeln('=== ${DateTime.now().toIso8601String()} ===');
      sb.writeln('app: PetCare $_appVersion');
      sb.writeln('fatal: $fatal');
      if (context.isNotEmpty) sb.writeln('context: $context');
      sb.writeln('type: $type');
      sb.writeln('message: $message');
      sb.writeln('---- stack ----');
      sb.writeln(trace);
      sb.writeln();

      unawaited(_append(sb.toString(), fp));
    } catch (_) {
      // 落盘失败不改变任何行为
    }
  }

  static Future<void> _append(String text, String fp) async {
    try {
      final Directory dir = await _ensureDir();
      final File f = File(p.join(dir.path, 'crash-${_stamp()}.log'));
      // 单文件上限：超长堆栈只留头部（头部才是抛出点，尾部多是框架循环）
      final String payload =
          text.length > _maxBytesPerFile ? '${text.substring(0, _maxBytesPerFile)}\n...[truncated]' : text;
      await f.writeAsString(payload, mode: FileMode.append, flush: true);
      await _trim();
    } catch (_) {
      // 磁盘满、无权限、目录被删——都不该影响 App
    }
  }

  static Future<Directory> _ensureDir() async {
    final Directory? cached = _dir;
    if (cached != null && await cached.exists()) return cached;
    final Directory support = await getApplicationDocumentsDirectory();
    final Directory d = Directory(p.join(support.path, _dirName));
    if (!await d.exists()) await d.create(recursive: true);
    _dir = d;
    return d;
  }

  /// 保留最新 [_maxFiles] 个，其余按修改时间删掉。永不抛。
  static Future<void> _trim() async {
    try {
      final Directory? d = _dir;
      if (d == null) return;
      if (!await d.exists()) return;
      final List<File> files = await d
          .list()
          .where((FileSystemEntity e) => e is File && e.path.endsWith('.log'))
          .cast<File>()
          .toList();
      if (files.length <= _maxFiles) return;
      files.sort((File a, File b) => a.statSync().modified.compareTo(b.statSync().modified));
      for (final File f in files.take(files.length - _maxFiles)) {
        try {
          await f.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// 列出已有日志（设置页「导出诊断信息」以后会用到）。
  static Future<List<File>> listLogs() async {
    try {
      final Directory d = await _ensureDir();
      final List<File> files = await d
          .list()
          .where((FileSystemEntity e) => e is File && e.path.endsWith('.log'))
          .cast<File>()
          .toList();
      files.sort((File a, File b) => b.path.compareTo(a.path));
      return files;
    } catch (_) {
      return <File>[];
    }
  }

  /// 把可能含业务数据的片段打掉。
  ///
  /// drift 的异常会形如 `SqliteException(... variables: [George, 5.1, ...])`，
  /// 里面就是用户真实数据。这里做的是「宁可丢细节也不泄数据」。
  @visibleForTesting
  static String sanitize(String raw) {
    if (raw.isEmpty) return raw;
    String s = raw;
    // drift / sqlite 的绑定变量
    s = s.replaceAll(RegExp(r'variables:\s*\[[^\]]*\]'), 'variables: [已隐藏]');
    s = s.replaceAll(RegExp(r'ARGUMENTS INSTANCE[^\n]*'), 'ARGUMENTS INSTANCE [已隐藏]');
    // 看起来像 SQL 原文的整行（含 INSERT/UPDATE/SELECT 的 VALUES 段）
    s = s.replaceAll(RegExp(r'(?<=VALUES\s)\([^)]{0,400}\)'), '(已隐藏)');
    // 超长单行（比如把整个对象 toString 进去的）截断
    if (s.length > 4000) {
      s = '${s.substring(0, 4000)}\n...[truncated]';
    }
    return s;
  }

  static String _contextOf(FlutterErrorDetails details) {
    final String lib = details.library ?? '';
    final String ctx = details.context?.toDescription() ?? '';
    final String parts = <String>[lib, ctx].where((String e) => e.isNotEmpty).join(' | ');
    return parts.isEmpty ? 'flutter' : parts;
  }

  /// 指纹只取「异常类型 + 第一行业务栈帧」，忽略行号漂移与瞬时消息。
  static String _fingerprint(String type, String trace) {
    final List<String> lines = trace
        .split('\n')
        .map((String l) => l.trim())
        .where((String l) => l.startsWith('#'))
        .take(3)
        .map((String l) => l.replaceAll(RegExp(r'#\d+\s+'), ''))
        .toList();
    return '$type|${lines.join(';')}';
  }

  static bool _isDuplicate(String fp) {
    final DateTime? last = _recent[fp];
    if (last == null) return false;
    return DateTime.now().difference(last) < _dedupeWindow;
  }

  static String _stamp() {
    final DateTime n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${n.year}${two(n.month)}${two(n.day)}-${two(n.hour)}${two(n.minute)}${two(n.second)}';
  }

  @visibleForTesting
  static void resetForTest() {
    _installed = false;
    _recent.clear();
    _dir = null;
    _appVersion = '';
  }
}
