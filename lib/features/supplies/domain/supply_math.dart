/// 用品（粮、猫砂、药、零食…）的「还够用多久」。
///
/// 只做一件事：把「剩余量 / 每次消耗 / 每天几次」换算成天数和状态。
/// 不猜用量、不推荐补货周期——用量是用户自己填的，或者从最近一次补货反推。
library;

/// 用品状态。判定顺序：过期 > 用完 > 快用完 > 正常；没有用量信息时只能用剩余比例。
enum SupplyState {
  /// 有保质期且已过
  expired,

  /// 剩余为 0 或按用量撑不到明天
  runningOut,

  /// 剩余不到 20%，或不够 7 天
  low,

  /// 正常
  plenty,

  /// 连剩余量都没填，什么都算不出来
  unknown,
}

/// 「还够用多久」的计算结果。
class SupplyForecast {
  const SupplyForecast({
    required this.state,
    this.daysLeft,
    this.remainingRatio,
    this.note,
  });

  final SupplyState state;

  /// 预计可用天数；没有用量或剩余量时为 null（不是 0——0 会被当成「今天用完」）。
  final int? daysLeft;

  /// 剩余百分比 0..1；没填总量或剩余量时为 null。
  final double? remainingRatio;

  /// 给界面直接用的一句话。
  final String? note;

  bool get isAlert =>
      state == SupplyState.runningOut || state == SupplyState.expired;

  @override
  String toString() =>
      'SupplyForecast(state: $state, daysLeft: $daysLeft, ratio: $remainingRatio)';
}

/// 核心计算。
///
/// [totalUnits] 与 [remainingUnits] 同一个单位（由 [unitName] 说明）。
/// [usagePerDay] 是每天消耗的单位数，null 表示用户没填。
/// [expireAt] 是保质期，null 表示没有或不在乎。
SupplyForecast forecastSupply({
  required double? totalUnits,
  required double? remainingUnits,
  double? usagePerDay,
  DateTime? expireAt,
  DateTime? now,
}) {
  final DateTime at = now ?? DateTime.now();

  if (remainingUnits == null) {
    return const SupplyForecast(state: SupplyState.unknown, note: '还没填剩余量');
  }

  if (remainingUnits <= 0) {
    return SupplyForecast(
      state: SupplyState.runningOut,
      daysLeft: 0,
      remainingRatio: totalUnits != null && totalUnits > 0 ? 0 : null,
      note: '已经用完了',
    );
  }

  // 过期优先于「还够用」：过期的粮剩再多也不能喂。
  if (expireAt != null && _dayStart(expireAt).isBefore(_dayStart(at))) {
    return SupplyForecast(
      state: SupplyState.expired,
      remainingRatio: _ratio(totalUnits, remainingUnits),
      note: '已过保质期',
    );
  }

  final double? ratio = _ratio(totalUnits, remainingUnits);

  if (usagePerDay == null || usagePerDay <= 0) {
    // 没有用量：只能用剩余比例判断，说不出还剩几天。
    final SupplyState st = ratio != null && ratio < 0.2
        ? SupplyState.low
        : SupplyState.plenty;
    return SupplyForecast(
      state: st,
      remainingRatio: ratio,
      note: ratio == null ? '按剩余量记录' : '剩 ${(ratio * 100).round()}%',
    );
  }

  final double days = remainingUnits / usagePerDay;
  // 不足一天按一天算：用户问的是「还能撑几天」。
  final int daysLeft = days < 1 ? 1 : days.floor();

  if (days < 1) {
    return SupplyForecast(
      state: SupplyState.runningOut,
      daysLeft: 0,
      remainingRatio: ratio,
      note: '今天就该补了',
    );
  }
  if (days < 7 || (ratio != null && ratio < 0.2)) {
    return SupplyForecast(
      state: SupplyState.low,
      daysLeft: daysLeft,
      remainingRatio: ratio,
      note: '还够 $daysLeft 天',
    );
  }
  return SupplyForecast(
    state: SupplyState.plenty,
    daysLeft: daysLeft,
    remainingRatio: ratio,
    note: '还够 $daysLeft 天',
  );
}

double? _ratio(double? total, double remaining) {
  if (total == null || total <= 0) return null;
  final double r = remaining / total;
  if (r.isNaN || r.isInfinite) return null;
  return r.clamp(0.0, 1.0);
}

DateTime _dayStart(DateTime t) => DateTime(t.year, t.month, t.day);

/// 从「最近一次补货」反推每天用量：买了 [addedUnits]，到今天用了 [daysSince] 天。
///
/// 这么做是因为让用户填「每天用多少克」比填「这袋吃完了」难得多。
/// 少于 1 天不给反推（除零且样本太小）。
double? usagePerDayFromRestock({
  required double? addedUnits,
  required int daysSince,
}) {
  if (addedUnits == null || addedUnits <= 0 || daysSince < 1) return null;
  return addedUnits / daysSince;
}

/// 补货后新的总量与剩余量。
class RestockResult {
  const RestockResult({required this.totalUnits, required this.remainingUnits});

  final double totalUnits;
  final double remainingUnits;
}

/// 补货：把新买的量加到剩余量上；总量取「历史总量 + 新买」或「新买」，取大的那个。
RestockResult restock({
  required double? currentTotal,
  required double? currentRemaining,
  required double addedUnits,
}) {
  final double remaining = (currentRemaining ?? 0) + addedUnits;
  final double total = (currentTotal ?? 0) + addedUnits;
  return RestockResult(
    totalUnits: total < remaining ? remaining : total,
    remainingUnits: remaining,
  );
}

/// 状态对应的短标签，给 chip 用。
String supplyStateLabel(SupplyState state) {
  switch (state) {
    case SupplyState.expired:
      return '已过期';
    case SupplyState.runningOut:
      return '快没了';
    case SupplyState.low:
      return '该补货了';
    case SupplyState.plenty:
      return '充足';
    case SupplyState.unknown:
      return '没记录';
  }
}

/// 用品分类的中文名。未知分类原样返回，不悄悄改成「其他」。
String supplyCategoryLabel(String category) {
  switch (category) {
    case 'food':
      return '主食';
    case 'litter':
      return '猫砂 / 垫材';
    case 'medicine':
      return '药品';
    case 'treat':
      return '零食';
    case 'care':
      return '护理';
    case 'other':
      return '其他';
    default:
      return category;
  }
}

/// 用品单位跟着分类走：主食按克、猫砂按升、药品按片/支，
/// 让用户在「每天用多少」右边直接看到自己的单位，而不是自己填一个。
List<String> supplyUnitOptions(String category) {
  switch (category) {
    case 'food':
      return <String>['g', 'kg'];
    case 'litter':
      return <String>['L', 'kg'];
    case 'medicine':
      return <String>['mg', '片', '支', 'mL'];
    case 'treat':
      return <String>['袋', '个', '条', '支'];
    case 'care':
      return <String>['片', '次', '瓶'];
    default:
      return <String>['个', '瓶', '盒'];
  }
}

/// 分类默认单位（新建时预填第一个）。
String supplyDefaultUnit(String category) => supplyUnitOptions(category).first;
