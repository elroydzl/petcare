import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/db/app_database.dart';
import '../../../providers.dart';
import '../domain/supply_math.dart';

/// 列表里一行用品需要的东西：数据库原始字段 + 算好的预测。
class SupplyItem {
  const SupplyItem({
    required this.id,
    required this.petId,
    required this.petName,
    required this.name,
    required this.category,
    required this.unitName,
    required this.totalUnits,
    required this.remainingUnits,
    required this.usagePerDay,
    required this.expireAt,
    required this.forecast,
  });

  final String id;
  final String petId;
  final String petName;
  final String name;
  final String category;
  final String unitName;
  final double? totalUnits;
  final double? remainingUnits;
  final double? usagePerDay;
  final DateTime? expireAt;
  final SupplyForecast forecast;

  String get categoryLabel => supplyCategoryLabel(category);
  String get stateLabel => supplyStateLabel(forecast.state);
  bool get isAlert => forecast.isAlert;

  /// 「剩 35 g / 500 g」这种表述；两个数都没有就说没记录。
  String get amountText {
    final String u = unitName;
    if (remainingUnits == null) return '剩余量未填';
    if (totalUnits == null || totalUnits! <= 0) {
      return '剩 ${_num(remainingUnits!)} $u';
    }
    return '剩 ${_num(remainingUnits!)} / ${_num(totalUnits!)} $u';
  }

  /// 每天用多少，没填就明说。
  String get usageText {
    if (usagePerDay == null || usagePerDay! <= 0) return '没填每天用量';
    return '每天约 ${_num(usagePerDay!)} $unitName';
  }

  String get expireText {
    if (expireAt == null) return '';
    final String d =
        '${expireAt!.year}-'
        '${expireAt!.month.toString().padLeft(2, '0')}-'
        '${expireAt!.day.toString().padLeft(2, '0')}';
    return '保质期至 $d';
  }

  static String _num(double v) {
    if (v == v.roundToDouble()) return v.toStringAsFixed(0);
    return v.toStringAsFixed(1);
  }
}

/// 用品页的数据视图。
class SuppliesView {
  const SuppliesView({
    required this.items,
    required this.petCount,
    required this.now,
  });

  final List<SupplyItem> items;
  final int petCount;
  final DateTime now;

  bool get isEmpty => items.isEmpty;

  /// 需要提醒的（快没了 / 已过期），按紧急度排在前面。
  List<SupplyItem> get alerts =>
      items.where((SupplyItem e) => e.isAlert).toList(growable: false);

  /// 正常的，按预计可用天数升序（快用完的靠前），没有天数的排最后。
  List<SupplyItem> get ok {
    final List<SupplyItem> list = items
        .where((SupplyItem e) => !e.isAlert)
        .toList();
    list.sort((SupplyItem a, SupplyItem b) {
      final int? da = a.forecast.daysLeft;
      final int? db2 = b.forecast.daysLeft;
      if (da == null && db2 == null) return a.name.compareTo(b.name);
      if (da == null) return 1;
      if (db2 == null) return -1;
      return da.compareTo(db2);
    });
    return list;
  }

  int get alertCount => alerts.length;
}

class SuppliesRepository {
  SuppliesRepository(this.db);

  final AppDatabase db;

  /// 显式列出依赖表：用品本身、补货记录（会改总量）、宠物（要显示名字）。
  /// 少列一张，界面就会像 BUG-001 那样停在首帧——这条规则写在 bug-list.md 里。
  Stream<SuppliesView> watch() async* {
    yield await load();
    await for (final Set<TableUpdate> _ in db.tableUpdates(
      TableUpdateQuery.onAllTables(<TableInfo<Table, dynamic>>[
        db.supplies,
        db.supplyPurchases,
        db.pets,
      ]),
    )) {
      yield await load();
    }
  }

  Future<SuppliesView> load({DateTime? now}) async {
    final DateTime at = now ?? DateTime.now();
    final List<Pet> pets =
        await (db.select(db.pets)..where(
              ($PetsTable t) => t.deletedAt.isNull() & t.archived.equals(false),
            ))
            .get();
    final Map<String, String> petNames = <String, String>{
      for (final Pet p in pets) p.id: p.name,
    };

    final List<Supply> rows = await (db.select(
      db.supplies,
    )..where(($SuppliesTable t) => t.deletedAt.isNull())).get();

    final List<SupplyItem> items = rows.map((Supply s) {
      final SupplyForecast f = forecastSupply(
        totalUnits: s.totalUnits,
        remainingUnits: s.remainingUnits,
        usagePerDay: s.usagePerDay,
        expireAt: s.expireAt == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(s.expireAt!),
        now: at,
      );
      return SupplyItem(
        id: s.id,
        petId: s.petId,
        petName: petNames[s.petId] ?? '未知宠物',
        name: s.name,
        category: s.category,
        unitName: s.unitName ?? '份',
        totalUnits: s.totalUnits,
        remainingUnits: s.remainingUnits,
        usagePerDay: s.usagePerDay,
        expireAt: s.expireAt == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(s.expireAt!),
        forecast: f,
      );
    }).toList();

    return SuppliesView(items: items, petCount: pets.length, now: at);
  }

  Future<String> addSupply({
    required String petId,
    required String name,
    String category = 'other',
    String? unitName,
    double? totalUnits,
    double? remainingUnits,
    double? usagePerDay,
    DateTime? expireAt,
    String? id,
  }) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    final String newId = id ?? 'sup-$now-${name.hashCode}';
    await db
        .into(db.supplies)
        .insert(
          SuppliesCompanion.insert(
            id: newId,
            petId: petId,
            name: name,
            category: Value<String>(category),
            unitName: Value<String?>(unitName),
            totalUnits: Value<double?>(totalUnits),
            remainingUnits: Value<double?>(remainingUnits),
            usagePerDay: Value<double?>(usagePerDay),
            expireAt: Value<int?>(expireAt?.millisecondsSinceEpoch),
            createdAt: now,
            updatedAt: now,
          ),
        );
    return newId;
  }

  /// 补货：加总量与剩余量，并记一条 supply_purchases（导出的数据里能看到进货历史）。
  Future<void> restock({
    required SupplyItem item,
    required double addedUnits,
    double? costCents,
    String? note,
  }) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    final RestockResult r = restockResultFor(
      item: item,
      addedUnits: addedUnits,
    );
    await (db.update(
      db.supplies,
    )..where(($SuppliesTable t) => t.id.equals(item.id))).write(
      SuppliesCompanion(
        totalUnits: Value<double>(r.totalUnits),
        remainingUnits: Value<double>(r.remainingUnits),
        updatedAt: Value<int>(now),
      ),
    );
    await db
        .into(db.supplyPurchases)
        .insert(
          SupplyPurchasesCompanion.insert(
            id: 'pur-$now-${item.id}',
            supplyId: item.id,
            purchasedAt: now,
            quantity: Value<double>(addedUnits),
            priceCents: Value<int?>(costCents?.round()),
            expireAt: Value<int?>(item.expireAt?.millisecondsSinceEpoch),
            createdAt: now,
            updatedAt: now,
          ),
        );
  }

  /// 用掉一部分（比如今天喂完顺手减一下）。允许减到 0，不允许减成负数。
  ///
  /// PC-023：以前用调用方传进来的 [item] 快照算 `current - amount`，
  /// 连点两次「用掉 10」时两次读到的是同一个快照（UI 还没重建完），
  /// 结果 100 → 90 而不是 80。改成在 SQL 里原子自减：读和写是同一条语句，
  /// 无论点多快都不会丢更新。减到负数用 max() 夹到 0。
  Future<void> consume(SupplyItem item, double amount) async {
    if (amount <= 0) return;
    await db.customUpdate(
      'UPDATE "supplies" '
      'SET "remaining_units" = MAX(COALESCE("remaining_units", 0) - ?, 0), '
      '"updated_at" = ? '
      'WHERE "id" = ?',
      variables: <Variable<Object>>[
        Variable<double>(amount),
        Variable<int>(DateTime.now().millisecondsSinceEpoch),
        Variable<String>(item.id),
      ],
      updates: <ResultSetImplementation<dynamic, dynamic>>{db.supplies},
    );
  }

  Future<void> updateSupply({
    required String id,
    String? name,
    String? category,
    String? unitName,
    double? totalUnits,
    double? remainingUnits,
    double? usagePerDay,
    DateTime? expireAt,
    bool clearExpire = false,
  }) async {
    await (db.update(
      db.supplies,
    )..where(($SuppliesTable t) => t.id.equals(id))).write(
      SuppliesCompanion(
        name: name == null ? const Value.absent() : Value<String>(name),
        category: category == null
            ? const Value.absent()
            : Value<String>(category),
        unitName: unitName == null
            ? const Value.absent()
            : Value<String>(unitName),
        totalUnits: Value<double?>(totalUnits),
        remainingUnits: Value<double?>(remainingUnits),
        usagePerDay: Value<double?>(usagePerDay),
        expireAt: clearExpire
            ? const Value<int?>(null)
            : (expireAt == null
                  ? const Value.absent()
                  : Value<int?>(expireAt.millisecondsSinceEpoch)),
        updatedAt: Value<int>(DateTime.now().millisecondsSinceEpoch),
      ),
    );
  }

  /// 软删：物理删会让将来的同步另一端把它当新数据再传回来。
  Future<void> deleteSupply(String id) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await (db.update(
      db.supplies,
    )..where(($SuppliesTable t) => t.id.equals(id))).write(
      SuppliesCompanion(deletedAt: Value<int>(now), updatedAt: Value<int>(now)),
    );
  }

  Future<List<Pet>> pets() async =>
      (db.select(db.pets)..where(
            ($PetsTable t) => t.deletedAt.isNull() & t.archived.equals(false),
          ))
          .get();
  /// 补货 / 购买记录，最近的在前。用品页右上角日历入口用它。
  Future<List<SupplyHistoryRow>> historyAll({int limit = 60}) async {
    final List<SupplyPurchase> rows = await (db.select(db.supplyPurchases)
          ..where(($SupplyPurchasesTable t) => t.deletedAt.isNull())
          ..orderBy(<OrderingTerm Function($SupplyPurchasesTable)>[
            (t) => OrderingTerm.desc(t.purchasedAt),
          ])
          ..limit(limit))
        .get();
    final List<Supply> supplies = await db.select(db.supplies).get();
    final Map<String, Supply> byId = <String, Supply>{
      for (final Supply s in supplies) s.id: s,
    };
    return <SupplyHistoryRow>[
      for (final SupplyPurchase p in rows)
        SupplyHistoryRow(
          at: DateTime.fromMillisecondsSinceEpoch(p.purchasedAt),
          name: byId[p.supplyId]?.name ?? '已删除的用品',
          unit: byId[p.supplyId]?.unitName ?? '',
          quantity: p.quantity,
        ),
    ];
  }

}

/// 把 restock 的纯函数和 SupplyItem 接起来的薄包装，测试里也能直接用。
RestockResult restockResultFor({
  required SupplyItem item,
  required double addedUnits,
}) {
  return restock(
    currentTotal: item.totalUnits,
    currentRemaining: item.remainingUnits,
    addedUnits: addedUnits,
  );
}

final Provider<SuppliesRepository> suppliesRepositoryProvider =
    Provider<SuppliesRepository>(
      (Ref ref) => SuppliesRepository(ref.watch(dbProvider)),
    );

final StreamProvider<SuppliesView> suppliesProvider =
    StreamProvider<SuppliesView>(
      (Ref ref) => ref.watch(suppliesRepositoryProvider).watch(),
    );

/// 一条补货记录。
class SupplyHistoryRow {
  const SupplyHistoryRow({
    required this.at,
    required this.name,
    required this.unit,
    this.quantity,
  });

  final DateTime at;
  final String name;
  final String unit;
  final double? quantity;

  String get dateText {
    final String y = at.year.toString();
    final String m = at.month.toString().padLeft(2, '0');
    final String d = at.day.toString().padLeft(2, '0');
    final String hh = at.hour.toString().padLeft(2, '0');
    final String mm = at.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }

  String get quantityText {
    final double? q = quantity;
    if (q == null) return '数量未填';
    final String v = q == q.roundToDouble()
        ? q.toStringAsFixed(0)
        : q.toStringAsFixed(1);
    return '补 $v $unit';
  }
}
