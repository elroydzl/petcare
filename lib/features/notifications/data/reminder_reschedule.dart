import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/crash_log.dart';
import 'reminder_sync.dart';

/// 全局「通知重排」入口（PC-010）。
///
/// ## 为什么要这么一层
///
/// 通知是 [ReminderSync.sync] 算出来再灌进系统调度器的，而 sync 需要三样
/// 生产期才有的东西：数据库、真通知服务、持久化状态。这些都在 presentation
/// 层之外（`providers.dart` 用 ref 拼出来）。可是**触发重排的写入点在 data 层**：
/// `createPlan` / `giveDose` / `addVaccine`…… 如果只在页面保存回调里调 sync，
/// 任何一条从 data 层直接落库的路径（导入、合并、未来的自动化）都会漏掉，
/// 于是又回到「明天 9 点不响，除非冷启动过」。
///
/// 所以这里做的是一个**静态绑定器**：启动时把装配好的 [ReminderSync] 绑进来，
/// data 层只调 [request]，不知道也不关心谁在听。
///
/// ## 三条硬约束（都是踩过的）
///
/// 1. **不抛**。未绑定时静默 return 并 debugPrint 一行。widget test 里大量
///    直接 `ReminderRepository(db)` 的用例永远不会绑，抛异常会打穿整批测试。
/// 2. **不拖**。fire-and-forget，UI 不等它：重排一次要读七张表再灌调度器，
///    让「保存提醒」按钮等它等于把几毫秒的点击变成几百毫秒。
/// 3. **不丢最后一次**。一次保存里可能连调好几次 `request()`（新建计划 +
///    完成打卡），必须合并成一次 sync，但合并的是「同一轮请求」而不是
///    「最后那次请求」——用微任务排队，同一轮同步代码里的多次调用只排一次，
///    队列跑完之前来的新请求会再排一轮，不会漏。
///
/// 用微任务而不是 300ms 定时器：`testWidgets` 里未触发的 Timer 会让用例
/// 以「A Timer is still pending」失败，而且用户点完保存立刻杀进程时
/// 定时器里的重排就丢了。
class ReminderReschedule {
  ReminderReschedule._();

  static ReminderSync? _sync;

  /// 已排队但还没跑完的一次重排。非 null 表示「本轮已经有人去干了」。
  static Future<void>? _scheduled;

  /// 本轮 sync 跑的过程中又来了请求（D3 第 3 处，2026-11-22）。
  ///
  /// 以前这里直接 `return` 合并掉，看起来省事，但被合并的是**写请求**：
  /// 用户在 sync 跑到一半时保存了提醒/打卡，那次改动算进下一轮才生效，
  /// 而这中间若进程被杀，就等于这次写永远没进系统调度器。
  /// 现在只合并"执行"，不合并"需求"：跑完再补一轮。
  static bool _pendingAgain = false;

  /// 绑定生产期的 sync。传 null 解除绑定（测试收尾用）。
  static void bind(ReminderSync? sync) {
    _sync = sync;
  }

  /// 有没有绑上。测试和诊断用。
  static bool get isBound => _sync != null;

  /// 有东西改动了提醒相关数据，请重排一次通知。
  ///
  /// 任何异常都在内部吃掉并写进 [CrashLog]：通知排不上是次要故障，
  /// 不能反过来把「保存计划成功」这个结果弄成失败。
  static void request() {
    final ReminderSync? sync = _sync;
    if (sync == null) {
      debugPrint('ReminderReschedule.request: 未绑定 ReminderSync，跳过本次重排');
      return;
    }
    if (_scheduled != null) {
      // 本轮已经在跑：记下"还有新需求"，跑完再补一轮（见 _pendingAgain）。
      _pendingAgain = true;
      return;
    }
    _scheduled = _flush(sync);
  }

  /// 等当前排队的一次重排跑完。生产代码不需要它，测试用它拿到确定性。
  ///
  /// 注意：若在等待期间又有 request()，`_flush` 会多跑一轮，`settled()`
  /// 等的是整串（`_scheduled` 在整个 do-while 结束后才清空）。
  static Future<void> settled() async {
    final Future<void>? running = _scheduled;
    if (running != null) await running;
  }

  static Future<void> _flush(ReminderSync sync) async {
    try {
      // 先让出一次微任务：同一轮同步代码里的后续 request() 会看到
      // _scheduled 已非空而记进 _pendingAgain，只排队不重入。
      await Future<void>.value();
      do {
        _pendingAgain = false;
        await sync.sync();
      } while (_pendingAgain);
    } catch (error, stack) {
      CrashLog.recordError(error, stack, context: 'notifications.reschedule');
    } finally {
      _pendingAgain = false;
      _scheduled = null;
    }
  }
}
