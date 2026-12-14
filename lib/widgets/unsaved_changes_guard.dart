import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// 表单页的「未保存改动」守卫。
///
/// 为什么要有它：建立处方 / 宠物档案 / 新建提醒这三个表单都是独立路由页，用户
/// 填了一半按返回键或侧滑退出去，页面直接销毁，输入全丢，而且一句提示都没有。
/// 这是数据丢失级缺陷，不是体验瑕疵。
///
/// 为什么不用 `WillPopScope`：它在新版本已经废弃，而且与 Android 的预测性返回
/// 手势不兼容 —— 系统不知道这页要拦返回，会先播完退出动画再被拦下，观感是
/// 「按了没反应」。`PopScope` 通过 `canPopNotifier` 主动告诉框架「这页自己处理
/// 返回」，系统返回键、AppBar 返回键、预测性返回手势走同一套判定，行为一致。
///
/// 为什么传 [ValueListenable] 而不是 `bool`：文本每敲一个字都要重算「改过没有」，
/// 如果让父页 `setState`，宠物档案页那种 800 行的 build 会跟着整页重建。这里只
/// 重建包住 `PopScope` 的那几行，真正的页面由 `child` 传入，不参与重建。
class UnsavedChangesGuard extends StatefulWidget {
  const UnsavedChangesGuard({
    required this.hasUnsavedChanges,
    required this.child,
    super.key,
  });

  /// 实时脏标记：true 表示表单内容已经和打开时不一样。
  final ValueListenable<bool> hasUnsavedChanges;

  final Widget child;

  @override
  State<UnsavedChangesGuard> createState() => _UnsavedChangesGuardState();
}

class _UnsavedChangesGuardState extends State<UnsavedChangesGuard> {
  /// 防止连按两次返回叠出两个确认框。
  bool _asking = false;

  Future<void> _onPopBlocked() async {
    if (_asking) return;
    _asking = true;
    final bool leave = await confirmDiscard(context);
    _asking = false;
    if (!leave) return;
    if (!mounted) return;
    // 这里用 pop 而不是 maybePop：用户已经明确放弃了改动，再做一次
    // popDisposition 判定只会把同一个确认框弹第二遍。
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: widget.hasUnsavedChanges,
      child: widget.child,
      builder: (BuildContext context, bool dirty, Widget? child) {
        return PopScope<Object?>(
          canPop: !dirty,
          onPopInvokedWithResult: (bool didPop, Object? result) {
            // didPop 为 true 说明这次返回已经被放行（没改动，或者保存成功后
            // 页面自己调的 Navigator.pop）。此时不要再弹框，否则会对一个正在
            // 销毁的页面重复拦截。
            if (didPop) return;
            _onPopBlocked();
          },
          child: child!,
        );
      },
    );
  }
}

/// 弹「放弃修改？」确认框。true = 用户确认放弃。
///
/// 单独导出是给不经过 [UnsavedChangesGuard] 的入口用：比如新建提醒页左上角的
/// 关闭按钮，它走的是自己的 onPressed，需要先问再退。
Future<bool> confirmDiscard(BuildContext context) async {
  final bool? ok = await showDialog<bool>(
    context: context,
    builder: (BuildContext ctx) => AlertDialog(
      title: const Text('放弃修改？'),
      content: const Text(
        '这页填的内容还没保存，退出后要重新填一遍。',
        style: TextStyle(fontSize: T.bodyS, height: 1.6),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('继续编辑'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('放弃修改'),
        ),
      ],
    ),
  );
  return ok ?? false;
}
