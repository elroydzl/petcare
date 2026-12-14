import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/core/crash_log.dart';

/// 崩溃日志的测试边界说明：
///
/// 写文件依赖 path_provider（平台通道），在 flutter_test 的纯 Dart 环境里拿不到，
/// 所以这里**只测纯函数部分**：脱敏与截断。落盘行为由 integration_test 在模拟器上验证
/// （test/integration 里的 crash_log_on_device_test.dart），不在这里假装测过。
void main() {
  group('CrashLog.sanitize 脱敏', () {
    test('C1 drift 的绑定变量被替换掉', () {
      const String raw =
          'SqliteException(19): while executing INSERT ... variables: [乔治, 5100, 猫三联]';
      final String out = CrashLog.sanitize(raw);
      expect(out.contains('乔治'), isFalse, reason: '宠物名不许出现在日志里');
      expect(out.contains('5100'), isFalse, reason: '体重数值属于业务数据');
      expect(out.contains('猫三联'), isFalse, reason: '疫苗名属于业务数据');
      expect(out.contains('variables: [已隐藏]'), isTrue);
    });

    test('C2 ARGUMENTS INSTANCE 也被处理', () {
      const String raw = 'Bad state: ARGUMENTS INSTANCE(乔治, 5.1)';
      final String out = CrashLog.sanitize(raw);
      expect(out.contains('乔治'), isFalse);
      expect(out.contains('已隐藏'), isTrue);
    });

    test('C3 不带业务数据的普通异常原样保留', () {
      const String raw = "type 'Null' is not a subtype of type 'String' in type cast";
      expect(CrashLog.sanitize(raw), raw);
    });

    test('C4 超长文本被截断，且保留开头（抛出点）', () {
      final String raw = 'HEAD${'x' * 9000}';
      final String out = CrashLog.sanitize(raw);
      expect(out.length < raw.length, isTrue);
      expect(out.startsWith('HEAD'), isTrue, reason: '开头是真正的抛出位置，不能丢');
      expect(out.contains('...[truncated]'), isTrue);
    });

    test('C5 空串不炸', () {
      expect(CrashLog.sanitize(''), '');
    });
  });

  group('CrashLog 去重与状态', () {
    setUp(CrashLog.resetForTest);
    tearDown(CrashLog.resetForTest);

    test('C6 recordError 对同一异常在窗口内只写一次（不抛异常即可，落盘另行验证）', () {
      // 这里只验证「调用不抛」——真正的去重效果取决于文件系统，
      // 在纯 Dart 环境里写盘会失败并被内部 catch 吞掉，所以不断言文件数量。
      for (int i = 0; i < 5; i++) {
        CrashLog.recordError(StateError('boom'), StackTrace.current, context: 'test');
      }
    });

    test('C7 resetForTest 可以反复调用（测试之间不串状态）', () {
      CrashLog.resetForTest();
      CrashLog.resetForTest();
    });
  });
}
