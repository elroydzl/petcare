import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/features/settings/data/backup_service.dart';
import 'package:petcare/features/settings/presentation/settings_page.dart';

/// PC-009 补漏：合并导入的成功提示必须带附件/头像真实计数。
///
/// 原始症状就是「合并成功了、数据库行都在、提示只说已合并导入、图一张没回来」，
/// 所以这里锁死文案里的四类数字与语气，防止以后又退回一句干巴巴的「已合并导入」。
void main() {
  MergeResult build({
    int avatars = 0,
    int attachments = 0,
    int failed = 0,
    int keptNewer = 0,
    int unchanged = 0,
    int rows = 0,
  }) =>
      MergeResult(
        mergedRows: rows,
        files: MergeFileReport(
          restoredAvatars: avatars,
          restoredAttachments: attachments,
          failedFiles: failed,
          keptNewer: keptNewer,
          unchanged: unchanged,
        ),
      );

  test('MT1 附件+头像都写回：文案分列两个计数，正常语气', () {
    final MergeToast t =
        mergeToastText(build(rows: 12, avatars: 1, attachments: 2));
    expect(t.text, contains('已合并导入 12 行'));
    expect(t.text, contains('恢复附件 2 个'));
    expect(t.text, contains('头像 1 个'));
    expect(t.danger, isFalse);
  });

  test('MT2 只有附件没有头像：不写「头像 0 个」这种废话', () {
    final MergeToast t = mergeToastText(build(rows: 3, attachments: 2));
    expect(t.text, contains('恢复附件 2 个'));
    expect(t.text, isNot(contains('头像')));
  });

  test('MT3 有文件没写成功：必须显式报失败数，且切 danger 语气', () {
    final MergeToast t =
        mergeToastText(build(rows: 5, attachments: 1, failed: 2));
    expect(t.text, contains('2 个文件没写成功'));
    expect(t.danger, isTrue, reason: '静默失败就是 PC-009 的原始症状');
  });

  test('MT4 本地较新的文件被保留：文案要说清楚，不能算成失败', () {
    final MergeToast t = mergeToastText(build(rows: 1, keptNewer: 2));
    expect(t.text, contains('2 个文件本地较新已保留'));
    expect(t.danger, isFalse);
  });

  test('MT5 包内 v1 老包无附件：仍是合法结果，只说行数', () {
    final MergeToast t = mergeToastText(build(rows: 7));
    expect(t.text, '已合并导入 7 行');
    expect(t.danger, isFalse);
  });

  test('MT6 文件与包内一致：报一致数，不谎称「恢复」', () {
    final MergeToast t = mergeToastText(build(rows: 2, unchanged: 3));
    expect(t.text, contains('3 个文件与包内一致'));
    expect(t.text, isNot(contains('恢复附件')));
  });
}
