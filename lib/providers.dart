import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'data/db/app_database.dart';
import 'features/dosing/data/medication_repository.dart';
import 'features/notifications/data/notification_service.dart';
import 'features/notifications/data/notification_state_store.dart';
import 'features/notifications/data/reminder_sync.dart';
import 'features/pets/data/pet_repository.dart';
import 'features/reminders/data/reminder_repository.dart';
import 'features/settings/data/backup_service.dart';
import 'features/settings/data/saf_file_bridge.dart';
import 'features/settings/data/settings_repository.dart';
import 'features/reports/data/report_repository.dart';
import 'features/today/data/today_repository.dart';
import 'features/today/domain/home_cards_config.dart';
import 'features/health/data/care_repository.dart';
import 'features/weights/data/weight_repository.dart';

/// 数据库句柄。在 `main()` 里用真实实例 override —— 不让 widget 自己去开库，
/// 也不允许任何页面直接 new AppDatabase()。
final Provider<AppDatabase> dbProvider = Provider<AppDatabase>(
  (Ref ref) => throw UnimplementedError('dbProvider 必须在 main() 里 override'),
);

final Provider<PetRepository> petRepositoryProvider = Provider<PetRepository>(
  (Ref ref) => PetRepository(ref.watch(dbProvider)),
);

final StreamProvider<List<PetCardData>> petCardsProvider =
    StreamProvider<List<PetCardData>>(
      (Ref ref) => ref.watch(petRepositoryProvider).watchCards(),
    );

final Provider<TodayRepository> todayRepositoryProvider =
    Provider<TodayRepository>(
      (Ref ref) => TodayRepository(ref.watch(dbProvider)),
    );

/// 主页卡片的顺序与显隐偏好（存 UiPrefs，不建表、不进迁移）。
final Provider<HomeCardPrefStore> homeCardPrefStoreProvider =
    Provider<HomeCardPrefStore>(
      (Ref ref) => HomeCardPrefStore(ref.read(dbProvider)),
    );

/// 读一次偏好。改完要 `ref.invalidate(homeCardPrefsProvider)` 才生效。
final FutureProvider<HomeCardPrefs> homeCardPrefsProvider =
    FutureProvider<HomeCardPrefs>(
      (Ref ref) => ref.read(homeCardPrefStoreProvider).load(),
    );

final StreamProvider<TodayView> todayProvider = StreamProvider<TodayView>(
  (Ref ref) => ref.watch(todayRepositoryProvider).watch(),
);

final Provider<MedicationRepository> medicationRepositoryProvider =
    Provider<MedicationRepository>(
      (Ref ref) => MedicationRepository(ref.watch(dbProvider)),
    );

/// 用药页按宠物订阅。写入处方/给药后会自己刷新 —— 依赖表在仓储层显式列出。
final medicationProvider = StreamProvider.family<MedicationView, String>(
  (Ref ref, String petId) =>
      ref.watch(medicationRepositoryProvider).watch(petId),
);

final Provider<ReminderRepository> reminderRepositoryProvider =
    Provider<ReminderRepository>(
      (Ref ref) => ReminderRepository(ref.watch(dbProvider)),
    );

/// 计划页订阅全部提醒（不按宠物过滤：逾期项需要跨宠物一起看）。
/// 依赖表在仓储层显式列出（plans / plan_logs / pets）。
final StreamProvider<ReminderView> reminderProvider =
    StreamProvider<ReminderView>(
      (Ref ref) => ref.watch(reminderRepositoryProvider).watch(),
    );

final Provider<CareRepository> careRepositoryProvider =
    Provider<CareRepository>(
      (Ref ref) => CareRepository(ref.watch(dbProvider)),
    );

/// 疫苗与驱虫页按宠物订阅。依赖表在仓储层显式列出
/// （pets / vaccines / dewormings），写入任一张都会推送新快照。
final careProvider = StreamProvider.family<CareView, String>(
  (Ref ref, String petId) => ref.watch(careRepositoryProvider).watch(petId),
);

final Provider<SettingsRepository> settingsRepositoryProvider =
    Provider<SettingsRepository>(
      (Ref ref) => SettingsRepository(ref.watch(dbProvider)),
    );

/// 备份服务单独暴露，测试里可以塞一个临时目录进去。
final Provider<BackupService> backupServiceProvider = Provider<BackupService>(
  (Ref ref) => ref.watch(settingsRepositoryProvider).backup,
);

/// SAF 桥接（Android 存储访问框架）。测试里可以塞假桥。
final Provider<SafFileBridge> safFileBridgeProvider = Provider<SafFileBridge>(
  (Ref ref) => SafFileBridge(),
);

final Provider<WeightRepository> weightRepositoryProvider =
    Provider<WeightRepository>(
      (Ref ref) => WeightRepository(ref.watch(dbProvider)),
    );

/// 通知通道：整个 App 共用一个插件实例（重复 initialize 会互相覆盖）。
final Provider<NotificationService> notificationServiceProvider =
    Provider<NotificationService>((Ref ref) => LocalNotificationService.shared);

/// 通知状态（当日计数 / 忽略连击 / 降级标记），落在既有 UiPrefs 里，无迁移。
final Provider<NotificationStateStore> notificationStateStoreProvider =
    Provider<NotificationStateStore>(
      (Ref ref) => NotificationStateStore(ref.watch(dbProvider)),
    );

/// 提醒聚合与重排：启动时跑一次，数据变化时也可手动触发。
final Provider<ReminderSync> reminderSyncProvider = Provider<ReminderSync>(
  (Ref ref) => ReminderSync(
    db: ref.watch(dbProvider),
    service: ref.watch(notificationServiceProvider),
    stateStore: ref.watch(notificationStateStoreProvider),
  ),
);

final Provider<ReportRepository> reportRepositoryProvider =
    Provider<ReportRepository>(
      (Ref ref) => ReportRepository(ref.watch(dbProvider)),
    );

/// 周报/月报按「宠物 + 粒度 + 周期偏移」订阅。翻页生成新 key，
/// 旧周期订阅自动释放，不会在后台继续算。
final reportProvider = StreamProvider.family<ReportView, ReportQuery>(
  (Ref ref, ReportQuery q) => ref.watch(reportRepositoryProvider).watch(q),
);
