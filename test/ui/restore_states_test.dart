// PRD §10 C6：恢复的三种结果态（成功 / 部分成功 / 失败）在界面上必须有各自落点。
//
// 这里守的是「三态可被用户区分」这条底线：
// - 成功 → 一句 toast，只说恢复了多少；
// - 部分成功 → 对话框，分栏说「记录成了、N 个文件没成」；
// - 失败 → 对话框，给「为什么」+「怎么办」，并明确数据没被替换。
//
// 文案全部走纯函数，就是为了让这三种态能被断言 —— 塞在对话框里的字符串测不到。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:petcare/features/settings/data/backup_service.dart';
import 'package:petcare/features/settings/presentation/settings_page.dart';

RestoreResult _result({
  int rowCount = 320,
  int tableCount = 21,
  int restoredFiles = 0,
  int failedFiles = 0,
}) => RestoreResult(
  rowCount: rowCount,
  tableCount: tableCount,
  safetyBackup: File('safety.petcare'),
  createdAt: DateTime(2026, 11, 22),
  restoredFiles: restoredFiles,
  failedFiles: failedFiles,
);

void main() {
  group('C6 成功态', () {
    test('没有文件失败 → 成功态', () {
      expect(restoreOutcomeOf(_result()), RestoreOutcome.succeeded);
      expect(
        restoreOutcomeOf(_result(restoredFiles: 3, failedFiles: 0)),
        RestoreOutcome.succeeded,
      );
    });
  });

  group('C6 部分成功态', () {
    test('有文件没写成功 → 部分成功（不能算成功）', () {
      expect(
        restoreOutcomeOf(_result(restoredFiles: 3, failedFiles: 2)),
        RestoreOutcome.partial,
      );
    });

    test('正文列明「成了什么」与「没成什么」，且说明记录不受影响', () {
      final List<String> lines = partialRestoreSummary(
        _result(rowCount: 320, tableCount: 21, restoredFiles: 1, failedFiles: 2),
      );
      expect(lines.length, 3);
      expect(lines[0], contains('320 行'));
      expect(lines[0], contains('21 张表'));
      expect(lines[1], contains('1 个'));
      expect(lines[2], contains('2 个文件没写成功'));
      expect(lines[2], contains('记录不受影响'));
    });

    test('一个文件都没恢复成功时，不写「文件恢复：0 个」这种误导句', () {
      final List<String> lines = partialRestoreSummary(
        _result(restoredFiles: 0, failedFiles: 4),
      );
      expect(lines.length, 2);
      expect(lines.join(), isNot(contains('文件恢复：0')));
    });
  });

  group('C6 失败态', () {
    test('包损坏 → 说「读不出来」并明确数据没被替换', () {
      final RestoreFailureText t = restoreFailureText(
        const FormatException('bad manifest'),
      );
      expect(t.reason, contains('读不出来'));
      expect(t.guidance, contains('数据没有被替换'));
    });

    test('文件不存在 → 指向「重新选文件」，而不是笼统的失败', () {
      final RestoreFailureText t = restoreFailureText(
        const FileSystemException('cannot open', 'x.petcare'),
      );
      expect(t.reason, contains('读不到'));
      expect(t.guidance, contains('重新选一次文件'));
    });

    test('未知异常 → 保留原始错误文本，便于用户反馈', () {
      final RestoreFailureText t = restoreFailureText(
        StateError('database is locked'),
      );
      expect(t.reason, contains('database is locked'));
      expect(t.guidance, contains('自动存了一份备份'));
    });

    test('三种失败的原因文案互不相同（否则用户区分不出）', () {
      final Set<String> reasons = <String>{
        restoreFailureText(const FormatException('manifest')).reason,
        restoreFailureText(const FileSystemException('x')).reason,
        restoreFailureText(StateError('boom')).reason,
      };
      expect(reasons.length, 3);
    });
  });
}
