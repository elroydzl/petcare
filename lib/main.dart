import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/crash_log.dart';
import 'data/db/app_database.dart';
import 'data/seed_loader.dart';
import 'features/analytics/data/analytics_repository.dart';
import 'features/dosing/data/medication_repository.dart';
import 'features/dosing/presentation/medication_page.dart';
import 'features/feeding/presentation/feeding_page.dart';
import 'features/health/presentation/health_care_page.dart';
import 'features/notifications/data/notification_service.dart';
import 'features/notifications/data/notification_state_store.dart';
import 'features/notifications/data/reminder_reschedule.dart';
import 'features/notifications/data/reminder_sync.dart';
import 'features/notifications/domain/notification_plan.dart';
import 'features/pets/data/pet_repository.dart';
import 'features/settings/data/settings_repository.dart';
import 'providers.dart';
import 'theme/app_theme.dart';

/// 全局导航钥匙：通知点击发生在任何 Widget 之外，
/// 只有全局 NavigatorState 才能把用户送到对应页面。
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

/// 启动顺序：装异常钩子 → 开库 → 导入种子（仅空库时）→ 起 UI。
///
/// 种子导入放在 runApp 之前是刻意的：物种档案与红线规则必须比第一个界面更早就位，
/// 否则首页会先闪一下"没有物种数据"的空态。
///
/// 整段包在 runZonedGuarded 里：zone 内任何未捕获的异步异常都会进 CrashLog。
/// 注意 runApp 必须在同一个 zone 里调用，否则拿不到 WidgetsBinding。
Future<void> main() async {
  runZonedGuarded<Future<void>>(
    () async {
      WidgetsFlutterBinding.ensureInitialized();

      // 异常落盘要装在所有事情之前：开库失败是最常见的一种崩溃，装晚了就漏掉。
      await CrashLog.install(appVersion: '0.2.0+10');

      // 给自己留一条底线：任何一处 build 抛异常，用户都不该看见红屏（debug）或
      // 灰块（release）——两种都像"应用坏了"。换成一句人话 + 说明数据没丢。
      ErrorWidget.builder = (FlutterErrorDetails details) {
        return Container(
          color: const Color(0xFFFAF6EC),
          padding: const EdgeInsets.all(24),
          alignment: Alignment.center,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Text('🐾', style: TextStyle(fontSize: 32)),
              const SizedBox(height: 12),
              const Text(
                '这块内容没能显示出来',
                style: TextStyle(
                  fontSize: T.body,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF3D3229),
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                '你的数据没有丢。退出去重进一次，或者换个页面再回来。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: T.bodyS,
                  height: 1.5,
                  color: Color(0xFF8A7E72),
                ),
              ),
            ],
          ),
        );
      };

      late final AppDatabase db;
      try {
        db = await AppDatabase.open();
        await SeedLoader(db).ensureSeeded();
      } catch (error, stack) {
        CrashLog.recordError(error, stack, context: 'main.open_database');
        runApp(_StartupErrorApp(detail: error.toString()));
        return;
      }

      runApp(
        ProviderScope(
          overrides: [
            dbProvider.overrideWithValue(db),
            notificationServiceProvider.overrideWithValue(
              LocalNotificationService.shared,
            ),
          ],
          child: const PetCareApp(),
        ),
      );

      // 本地埋点：一次冷启动记一条 app_open（PRD §7）。
      // 放在 runApp 之后 —— 埋点是旁路，绝不能挡住第一帧。
      unawaited(_logAppOpen(db));

      // 全量重排放在 runApp 之后：通知是增强能力，宁可晚 200ms 排完，
      // 也不要它挡住第一帧。失败只落日志，绝不影响 App 可用性。
      unawaited(_bootstrapNotifications(db));

      // 每周自动快照（BUG-017 / ADR-009）：同样不挡第一帧，
      // 距上次 auto 备份超过 7 天且开关开启时补一份。
      unawaited(_maybeWeeklyBackup(db));

      // v7 迁移后给老档案补体型档（品种表优先，表外按最近体重）。
      // 回填写的是 pets 表，而列表/详情都在监听它，界面会自己刷新，
      // 所以同样不挡第一帧；失败只落日志（档位缺失只是功能降级）。
      unawaited(_backfillSizeTiers(db));
    },
    (Object error, StackTrace stack) => CrashLog.recordZoneError(error, stack),
  );
}

/// 冷启动埋点。
///
/// 单独一个函数是为了和别的启动任务保持同一副骨架：try/catch + CrashLog，
/// 埋点失败只落日志，绝不冒泡到 zone（那会变成一次「崩溃」）。
Future<void> _logAppOpen(AppDatabase db) async {
  try {
    await AnalyticsRepository(db).log(AnalyticsEvent.appOpen);
  } catch (error, stack) {
    CrashLog.recordError(error, stack, context: 'main.analytics_app_open');
  }
}

/// 启动时的通知自检：初始化通道 → 全量重排未来 7 天。
///
/// 为什么不在 BOOT_COMPLETED 里重排：Flutter 侧没有常驻的 Dart 入口，
/// 系统广播唤醒后无法直接跑 Dart 逻辑。所以策略是——
/// 插件自带的 ScheduledNotificationBootReceiver 只负责「把已经排好的闹钟
/// 重新注册进 AlarmManager」（它在 Java 侧读插件自己的偏好文件，不依赖 Dart）；
/// 新增/变更的提醒一律靠下次 App 启动时这一次全量重排补齐。
/// 这也是每次重排都先 cancelAll() 的原因：宁可重建，不留僵尸。
Future<void> _bootstrapNotifications(AppDatabase db) async {
  try {
    final NotificationService service = LocalNotificationService.shared;
    service.setTapHandler((NotificationPlan plan) => _handleNotificationTap(db, plan));
    final bool ready = await service.initialize();
    if (!ready) return;
    final ReminderSync sync = ReminderSync(
      db: db,
      service: service,
      stateStore: NotificationStateStore(db),
    );
    // PC-010：绑定之后，任何一次「改了提醒相关数据」的写入都会自动重排，
    // 不再只有冷启动那一刻才同步。放在 sync() 之前绑，是为了让启动期间
    // 如果有写入先排上队也不会被漏掉。
    ReminderReschedule.bind(sync);
    // 启动补窗：把 14/7 天窗口内的 pending 剂量行补齐后，再全量重排通知。
    // 必须在 sync.sync() 之前，否则本次重排看不到刚补出来的行（PM D5）。
    // 单独兜底：补窗失败只落日志，不挡住通知重排这个增强能力。
    try {
      final MedicationRepository medicationRepository = MedicationRepository(db);
      await medicationRepository.doseScheduler.refreshAll();
    } catch (error, stack) {
      CrashLog.recordError(error, stack, context: 'main.bootstrap_dose_refresh');
    }
    // requestPermission: false —— 启动时不弹任何权限框，权限只在设置页里要。
    await sync.sync(requestPermission: false);
  } catch (error, stack) {
    CrashLog.recordError(error, stack, context: 'main.bootstrap_notifications');
  }
}

/// 启动时的每周自动快照（BUG-017 / ADR-009）。
///
/// 距上次 auto 备份超过 7 天且「自动备份」开关开启时补一份。
/// 失败只落日志——备份是保险，不是启动的前提。
Future<void> _maybeWeeklyBackup(AppDatabase db) async {
  try {
    final SettingsRepository repo = SettingsRepository(db);
    await repo.maybeWeeklyBackup();
  } catch (error, stack) {
    CrashLog.recordError(error, stack, context: 'main.weekly_backup');
  }
}

/// v7 之后的体型档回填：老档案没有 size_tier，按品种表或最近一次体重补上。
///
/// 为什么放在启动时而不是迁移里：迁移里读业务表（weights）会踩「迁移期间
/// 查询未完成」的坑，而回填只是补齐一个可空列，失败也不影响可用性。
Future<void> _backfillSizeTiers(AppDatabase db) async {
  try {
    await PetRepository(db).backfillSizeTiers();
  } catch (error, stack) {
    CrashLog.recordError(error, stack, context: 'main.backfill_size_tiers');
  }
}

/// 点击通知后的跳转：用药→用药页，喂食→喂食页，照护→健康页。
///
/// 跳转可能发生在首帧之前（冷启动补偿），Navigator 还没挂好——
/// 这种情况静默放弃（记日志），用户本来就在 App 里，下次自己点进去。
Future<void> _handleNotificationTap(AppDatabase db, NotificationPlan plan) async {
  try {
    final BuildContext? context = navigatorKey.currentContext;
    if (context == null) {
      CrashLog.recordError(
        StateError('navigator 尚未就绪，点击跳转被放弃'),
        StackTrace.current,
        context: 'notifications.tap.no_navigator',
      );
      return;
    }
    final String? petId = plan.petId;
    switch (plan.payloadType) {
      case NotificationPayloadType.medicationDose:
        // 剂量必属某宠物；petId 缺失时没有可用落点，静默放弃。
        if (petId == null) return;
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => MedicationPage(petId: petId),
          ),
        );
      case NotificationPayloadType.plan:
        if (petId == null) return;
        unawaited(_pushHealthCare(db, petId));
      case NotificationPayloadType.feeding:
        if (petId == null) return;
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => FeedingPage(petId: petId),
          ),
        );
    }
  } catch (error, stack) {
    // 跳转失败（页面参数对不上、导航栈异常）只记日志，绝不让点击链路崩 App。
    CrashLog.recordError(error, stack, context: 'notifications.tap');
  }
}

/// 照护页需要 petName（要查库），查库是异步的——单独包一跳，
/// 查完用 navigatorKey.currentState 直接 push（不依赖 context，无 async-gap 问题）。
Future<void> _pushHealthCare(AppDatabase db, String petId) async {
  final String petName = await _petName(db, petId);
  await navigatorKey.currentState?.push<void>(
    MaterialPageRoute<void>(
      builder: (_) => HealthCarePage(petId: petId, petName: petName),
    ),
  );
}

Future<String> _petName(AppDatabase db, String petId) async {
  final Pet? pet = await (db.select(db.pets)
        ..where((t) => t.id.equals(petId)))
      .getSingleOrNull();
  return pet?.name ?? '宠物';
}

/// 开库或完整性检查失败时的兜底界面，避免 runApp 未执行导致永久黑/白屏卡死。
class _StartupErrorApp extends StatelessWidget {
  const _StartupErrorApp({required this.detail});

  final String detail;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: T.canvas,
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Text('🐾', style: TextStyle(fontSize: 40)),
                  const SizedBox(height: 16),
                  const Text(
                    '本地数据库暂时无法打开',
                    style: TextStyle(
                      fontSize: T.h2,
                      fontWeight: FontWeight.w700,
                      color: T.ink,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '应用启动自检发现本地数据异常，已记录日志。请尝试完全关闭后重新打开，或使用之前导出的 .petcare 备份包恢复数据。',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: T.bodyS,
                      color: T.ink2,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    detail,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: T.caption,
                      color: T.ink3Text,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
