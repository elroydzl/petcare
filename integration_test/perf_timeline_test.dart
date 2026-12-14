import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:petcare/data/db/app_database.dart';

import '_helpers.dart';

/// A8 性能实测（只测不改）：时间轴 1000 条记录滚动帧耗时。
///
/// 输出一行 `PERF_TIMELINE_JSON={...}` 到 stdout（真机上进 logcat，tag=flutter），
/// 由外部脚本抓取后写进 PERF-MEASURED.md。不截图（截图的 surface 转换会干扰帧测量）。
///
/// 用法：
///   bash tool/f.sh drive --driver=test_driver/perf_driver.dart \
///     --target=integration_test/perf_timeline_test.dart -d R5CR92FRSFZ
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('PERF 时间轴 1000 条：滚动帧耗时', (WidgetTester tester) async {
    final AppDatabase db = await pumpFreshApp(tester);
    await seedCat(db);

    // 1000 条健康事件，跨 1000 小时（约 41 天），保证列表够长、且不是同一时刻。
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.batch((dynamic b) {
      b.insertAll(db.healthEvents, <HealthEventsCompanion>[
        for (int i = 0; i < 1000; i++)
          HealthEventsCompanion.insert(
            id: 'perf-ev-$i',
            petId: 'pet-1',
            type: 'visit',
            title: '体检记录 ${i.toString().padLeft(4, '0')}',
            detail: Value('第 $i 条，用来把时间轴撑到 1000 条'),
            occurredAt: now - i * 3600 * 1000,
            createdAt: now,
            updatedAt: now,
          ),
      ]);
    });
    await settle(tester, rounds: 20);

    // 确认真的进去了 1000 条，否则后面的帧数字没意义。
    final int count = (await db.select(db.healthEvents).get()).length;
    expect(count, 1000, reason: '种子数据没写满 1000 条，帧数据不可用');

    final List<int> spansUs = <int>[];
    final List<int> buildUs = <int>[];
    final List<int> rasterUs = <int>[];
    void collect(List<FrameTiming> timings) {
      for (final FrameTiming t in timings) {
        spansUs.add(t.totalSpan.inMicroseconds);
        buildUs.add(t.buildDuration.inMicroseconds);
        rasterUs.add(t.rasterDuration.inMicroseconds);
      }
    }

    SchedulerBinding.instance.addTimingsCallback(collect);

    // 往下滚 20 屏（每屏 ~700 逻辑点），再往上滚 10 屏 —— 覆盖列表构建与回收。
    final Finder list = find.byType(Scrollable).first;
    for (int i = 0; i < 20; i++) {
      await tester.drag(list, const Offset(0, -700), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 30));
    }
    for (int i = 0; i < 10; i++) {
      await tester.drag(list, const Offset(0, 700), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 30));
    }
    await settle(tester, rounds: 20);
    SchedulerBinding.instance.removeTimingsCallback(collect);

    List<int> sorted(List<int> v) => List<int>.of(v)..sort();
    int pct(List<int> v, double p) {
      if (v.isEmpty) return 0;
      final int idx = ((v.length - 1) * p).round();
      return v[idx];
    }

    final List<int> s = sorted(spansUs);
    final int budgetUs = 16667; // 60Hz 一帧
    final int overBudget = s.where((int us) => us > budgetUs).length;
    final Map<String, Object?> out = <String, Object?>{
      'frames': s.length,
      'p50_ms': s.isEmpty ? 0 : (pct(s, 0.50) / 1000).toStringAsFixed(2),
      'p90_ms': s.isEmpty ? 0 : (pct(s, 0.90) / 1000).toStringAsFixed(2),
      'p99_ms': s.isEmpty ? 0 : (pct(s, 0.99) / 1000).toStringAsFixed(2),
      'max_ms': s.isEmpty ? 0 : (s.last / 1000).toStringAsFixed(2),
      'over16_7_pct': s.isEmpty
          ? 0
          : (overBudget * 100 / s.length).toStringAsFixed(1),
      'fps_from_p50': s.isEmpty
          ? 0
          : (1000 / (pct(s, 0.50) / 1000)).toStringAsFixed(1),
      'build_p50_ms': buildUs.isEmpty
          ? 0
          : (pct(sorted(buildUs), 0.50) / 1000).toStringAsFixed(2),
      'raster_p50_ms': rasterUs.isEmpty
          ? 0
          : (pct(sorted(rasterUs), 0.50) / 1000).toStringAsFixed(2),
      'entries': count,
    };
    // ignore: avoid_print
    print('PERF_TIMELINE_JSON=${jsonEncode(out)}');

    expect(s.length, greaterThan(30), reason: '采集到的帧太少，样本不足');
  });
}
