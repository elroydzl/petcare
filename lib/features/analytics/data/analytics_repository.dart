import 'package:drift/drift.dart';

import '../../../core/id.dart';
import '../../../data/db/app_database.dart';
// 口径函数与仓储方法同名（都叫 northStarCount），加前缀区分。
import '../domain/north_star.dart' as north_star;

/// 14 个埋点事件（PRD §7，Sophia 2026-11-26 定稿）。
///
/// 名字里的 `wireName` 是落库的字符串值 —— 它是**契约**，改了就等于历史数据
/// 对不上，所以单独列出来、不在别处拼字符串。
///
/// 全部只记「动作」：不记体重数字、不记药名、不记病史、不记任何用户填写的
/// 自由文本。需要区分「哪一项 / 哪一类」的四个事件（`quickRecordUsed`、
/// `recordSaved`，以及 `weightLogged` 之外的同类）用 [dimension] 承载，
/// 取值来自代码里的固定枚举（[RecordCategory] / quick log 的 metric key），
/// 不是用户输入。
enum AnalyticsEvent {
  /// 冷启动一次。
  appOpen('app_open'),

  /// 首页（今日 Tab）被看到。
  homeView('home_view'),

  /// 快速记弹窗里点了某一项。dimension = metric key（water/stool/…）。
  quickRecordUsed('quick_record_used'),

  /// 落了一条记录。dimension = [RecordCategory]。
  recordSaved('record_saved'),

  /// 打开「全部记录」页。
  allRecordsViewed('all_records_viewed'),

  /// 记了一次体重（含快速记里的称重）。
  weightLogged('weight_logged'),

  /// 打开体重趋势页。
  weightChartViewed('weight_chart_viewed'),

  /// PDF 导出付费墙弹出。
  paywallShown('paywall_shown'),

  /// 手动解锁开关拨到「开」。
  unlockSwitchOn('unlock_switch_on'),

  /// 手动解锁开关拨到「关」。
  unlockSwitchOff('unlock_switch_off'),

  /// PDF 真的写进文件（取消 / 失败不算）。
  pdfExportCompleted('pdf_export_completed'),

  /// 打开日历页。
  calendarViewed('calendar_viewed'),

  /// 打开老年照护专区。
  seniorZoneViewed('senior_zone_viewed'),

  /// 老年问卷（体检 / 关节 / 认知）交了一期。
  questionnaireCompleted('questionnaire_completed');

  const AnalyticsEvent(this.wireName);

  /// 落库用的稳定字符串。
  final String wireName;

  /// 中文名，只给统计页显示用。
  String get label => switch (this) {
    AnalyticsEvent.appOpen => '打开应用',
    AnalyticsEvent.homeView => '首页浏览',
    AnalyticsEvent.quickRecordUsed => '快速记使用',
    AnalyticsEvent.recordSaved => '记录保存',
    AnalyticsEvent.allRecordsViewed => '全部记录浏览',
    AnalyticsEvent.weightLogged => '体重记录',
    AnalyticsEvent.weightChartViewed => '体重趋势浏览',
    AnalyticsEvent.paywallShown => '付费墙弹出',
    AnalyticsEvent.unlockSwitchOn => '手动解锁开',
    AnalyticsEvent.unlockSwitchOff => '手动解锁关',
    AnalyticsEvent.pdfExportCompleted => 'PDF 导出完成',
    AnalyticsEvent.calendarViewed => '日历浏览',
    AnalyticsEvent.seniorZoneViewed => '老年专区浏览',
    AnalyticsEvent.questionnaireCompleted => '问卷完成',
  };

  static AnalyticsEvent? fromWireName(String name) {
    for (final AnalyticsEvent e in AnalyticsEvent.values) {
      if (e.wireName == name) return e;
    }
    return null;
  }
}

/// `record_saved` 的维度：记的是哪一类。
///
/// 与「全部记录」页的 `RecordKind.group` 对齐 —— 那边能写的入口，这边都有
/// 一个类别，不多不少。刻意**不**包含「用药剂量」「计划完成」：那两类由
/// 排期器自动生成，不是用户的一次记录动作，记进来会把北极星灌水。
enum RecordCategory {
  /// 日常记录（`daily_logs`，14 个指标 + 护理类）。
  dailyLog('daily_log'),

  /// 体重（`weights`）。
  weight('weight'),

  /// 健康事件（`health_events`，就诊/体检/手术/疾病/过敏/其它）。
  healthEvent('health_event'),

  /// 疫苗（`vaccines`）。
  vaccine('vaccine'),

  /// 驱虫（`dewormings`）。
  deworming('deworming');

  const RecordCategory(this.wireName);

  final String wireName;
}

/// 本地埋点的唯一写入口。
///
/// 只落本机 SQLite（`analytics_events`）：不上传、不接后端、不接第三方统计
/// SDK、不依赖云同步。所有方法都不抛 —— 埋点失败绝不能影响用户正在做的事
/// （记一条记录失败可以重来，因为埋点失败把记录弄丢是另一回事）。
class AnalyticsRepository {
  AnalyticsRepository(this.db);

  final AppDatabase db;

  /// 记一个事件。
  ///
  /// [dimension] 只接受代码里的固定枚举值（见 [AnalyticsEvent] 的注释），
  /// 传用户输入进来就等于把内容值写进了埋点表，这是明确不允许的。
  Future<void> log(
    AnalyticsEvent event, {
    String? dimension,
    DateTime? at,
  }) async {
    try {
      await db
          .into(db.analyticsEvents)
          .insert(
            AnalyticsEventsCompanion.insert(
              id: generateId(),
              name: event.wireName,
              dimension: Value<String?>(dimension),
              occurredAt: (at ?? DateTime.now()).millisecondsSinceEpoch,
            ),
          );
    } catch (_) {
      // 埋点是旁路：写不进去就算了，不打断调用方。
    }
  }

  /// 每个事件的累计次数（全量，不按周切）。
  ///
  /// 14 个事件全部出现在结果里，没发生过的记 0 —— 统计页要按固定顺序
  /// 全量展示，缺键会让界面少一行。
  Future<Map<AnalyticsEvent, int>> counts() async {
    final Map<AnalyticsEvent, int> out = <AnalyticsEvent, int>{
      for (final AnalyticsEvent e in AnalyticsEvent.values) e: 0,
    };
    try {
      final List<QueryRow> rows = await db
          .customSelect(
            'SELECT name, COUNT(*) AS c FROM analytics_events GROUP BY name',
          )
          .get();
      for (final QueryRow row in rows) {
        final AnalyticsEvent? event = AnalyticsEvent.fromWireName(
          row.data['name'] as String,
        );
        if (event == null) continue; // 老版本遗留的未知事件名，忽略即可
        out[event] = (row.data['c'] as num).toInt();
      }
    } catch (_) {
      // 读不到就全 0，统计页照样能开。
    }
    return out;
  }

  /// 北极星 A 的分子：本周（自然周）至少记了 3 天的宠物档案数。
  Future<int> northStarCount({DateTime? now}) async {
    final DateTime at = now ?? DateTime.now();
    final Map<String, List<DateTime>> records = await _recordsThisWeek(at);
    return north_star.northStarCount(records, now: at);
  }

  /// 本周「宠物 → 记录时刻」的原始数据。
  ///
  /// 三张表都是用户真实记下来的东西：日常记录、体重、健康事件。
  /// 软删的行不算（删掉的记录不该再给北极星贡献天数）。
  Future<Map<String, List<DateTime>>> _recordsThisWeek(DateTime now) async {
    final DateTime start = north_star.weekStartOf(now);
    final int from = start.millisecondsSinceEpoch;
    final int to = north_star.weekEndOf(start).millisecondsSinceEpoch;

    final Map<String, List<DateTime>> out = <String, List<DateTime>>{};
    void put(String petId, int ms) {
      out
          .putIfAbsent(petId, () => <DateTime>[])
          .add(DateTime.fromMillisecondsSinceEpoch(ms));
    }

    try {
      final List<DailyLog> logs =
          await (db.select(db.dailyLogs)..where(
                ($DailyLogsTable t) =>
                    t.deletedAt.isNull() &
                    t.occurredAt.isBiggerOrEqualValue(from) &
                    t.occurredAt.isSmallerThanValue(to),
              ))
              .get();
      for (final DailyLog r in logs) {
        put(r.petId, r.occurredAt);
      }

      final List<Weight> weights =
          await (db.select(db.weights)..where(
                ($WeightsTable t) =>
                    t.deletedAt.isNull() &
                    t.measuredAt.isBiggerOrEqualValue(from) &
                    t.measuredAt.isSmallerThanValue(to),
              ))
              .get();
      for (final Weight r in weights) {
        put(r.petId, r.measuredAt);
      }

      final List<HealthEvent> events =
          await (db.select(db.healthEvents)..where(
                ($HealthEventsTable t) =>
                    t.deletedAt.isNull() &
                    t.occurredAt.isBiggerOrEqualValue(from) &
                    t.occurredAt.isSmallerThanValue(to),
              ))
              .get();
      for (final HealthEvent r in events) {
        put(r.petId, r.occurredAt);
      }
    } catch (_) {
      // 读不到就当本周没有记录，统计页显示 0，不影响任何写路径。
    }
    return out;
  }
}
