import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:petcare/data/db/app_database.dart';
import 'package:petcare/features/dosing/data/medication_repository.dart';
import 'package:petcare/features/notifications/data/notification_state_store.dart';

/// 卡 03FFB2FC 第 4 步：打卡改 UPDATE + D-03 降级自愈。
///
/// 这一步是全卡唯一会碰「已打卡数据」的地方，所以每条用例都对着一个
/// 「写错了会怎样」：
/// - 查不到就 INSERT、查到也 INSERT → 同一时刻两行，周报分子翻倍（用例 1）；
/// - UPDATE 分支跟着调用方改 `isExtra` → 计划内的一剂被标成额外（用例 6）；
/// - 打卡后不清连击 → 用户打了卡、降级标记还在，提醒继续被静默（用例 4/5）。
void main() {
  late AppDatabase db;
  late MedicationRepository repo;
  late NotificationStateStore store;

  setUp(() async {
    db = AppDatabase.memory();
    store = NotificationStateStore(db);
    repo = MedicationRepository(db, stateStore: store);

    final int at = DateTime(2026, 3, 2, 9).millisecondsSinceEpoch;
    await db.into(db.pets).insert(
          PetsCompanion.insert(
            id: 'pet-1',
            name: '豆豆',
            species: 'cat',
            createdAt: at,
            updatedAt: at,
          ),
        );
    await db.into(db.medications).insert(
          MedicationsCompanion.insert(
            id: 'med-1',
            petId: 'pet-1',
            name: '阿莫西林',
            createdAt: at,
            updatedAt: at,
          ),
        );
  });

  tearDown(() async {
    await db.close();
  });

  /// 一条 DoseScheduler 预生成的 pending 行（givenAt = null）。
  Future<MedicationDose> seedPending(DateTime scheduledAt,
      {String id = 'dose-pending'}) async {
    final int at = DateTime(2026, 3, 2, 9).millisecondsSinceEpoch;
    await db.into(db.medicationDoses).insert(
          MedicationDosesCompanion.insert(
            id: id,
            medicationId: 'med-1',
            petId: 'pet-1',
            scheduledAt: scheduledAt.millisecondsSinceEpoch,
            createdAt: at,
            updatedAt: at,
          ),
        );
    return (db.select(db.medicationDoses)
          ..where(($MedicationDosesTable t) => t.id.equals(id)))
        .getSingle();
  }

  Future<List<MedicationDose>> allDoses() =>
      (db.select(db.medicationDoses)
            ..orderBy(<OrderingTerm Function($MedicationDosesTable)>[
              ($MedicationDosesTable t) => OrderingTerm.asc(t.scheduledAt),
            ]))
          .get();

  group('giveDose：打卡只 UPDATE，不 INSERT', () {
    test('打卡已有 pending 行 → 行数不变，givenAt 被填，返回 false', () async {
      final DateTime at = DateTime(2026, 3, 2, 8);
      await seedPending(at);

      final bool created = await repo.giveDose(
        petId: 'pet-1',
        medicationId: 'med-1',
        scheduledAt: at,
        plannedMg: 250,
        actualMg: 250,
        unitCount: 0.5,
      );

      // 返回 false = 「这一剂之前就有行」，不是新记录。
      expect(created, isFalse);
      final List<MedicationDose> rows = await allDoses();
      // 行数必须还是 1。若是 2，说明查到行之后又插了一条 —— 同一时刻两行，
      // 周报分子（givenKeys 按 medicationId@milliseconds 去重）虽然不翻倍，
      // 但时间轴会出现两次「已给」。
      expect(rows, hasLength(1));
      expect(rows.single.id, 'dose-pending');
      expect(rows.single.givenAt, isNotNull);
      expect(rows.single.actualMg, 250);
      expect(rows.single.unitCount, 0.5);
    });

    test('重复打卡同一行 → 仍是一行，givenAt 不被改写（第二次是 no-op）', () async {
      final DateTime at = DateTime(2026, 3, 2, 8);
      await seedPending(at);

      await repo.giveDose(
        petId: 'pet-1',
        medicationId: 'med-1',
        scheduledAt: at,
        plannedMg: 250,
        actualMg: 250,
      );
      final int firstGivenAt = (await allDoses()).single.givenAt!;

      // 等一会儿再点第二次，确保 now 一定变了（毫秒级也够）。
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final bool second = await repo.giveDose(
        petId: 'pet-1',
        medicationId: 'med-1',
        scheduledAt: at,
        plannedMg: 250,
        actualMg: 250,
      );

      expect(second, isFalse);
      final List<MedicationDose> rows = await allDoses();
      expect(rows, hasLength(1));
      // givenAt 保持第一次的值：用户连点两下不该把「实际给药时刻」往后推。
      expect(rows.single.givenAt, firstGivenAt);
    });

    test('窗口外打卡（没有预生成行）→ 新增一行且 isExtra: true', () async {
      // 处方预生成只覆盖 14 天；第 15 天点「已给」时那一行不存在。
      final DateTime outside = DateTime(2026, 3, 20, 8);

      final bool created = await repo.giveDose(
        petId: 'pet-1',
        medicationId: 'med-1',
        scheduledAt: outside,
        plannedMg: 250,
        actualMg: 250,
        unitCount: 0.5,
        isExtra: true,
      );

      expect(created, isTrue);
      final List<MedicationDose> rows = await allDoses();
      expect(rows, hasLength(1));
      expect(rows.single.scheduledAt, outside.millisecondsSinceEpoch);
      expect(rows.single.isExtra, isTrue);
      expect(rows.single.givenAt, isNotNull);
      // id 必须是 generateId()（UUID v7，36 字符），不是手拼的。
      expect(rows.single.id.length, 36);
    });

    test('窗口外打卡但调用方没标 isExtra → 按计划内记（不擅自加标记）', () async {
      final DateTime outside = DateTime(2026, 3, 20, 8);
      await repo.giveDose(
        petId: 'pet-1',
        medicationId: 'med-1',
        scheduledAt: outside,
        plannedMg: 250,
      );
      expect((await allDoses()).single.isExtra, isFalse);
    });

    test('UPDATE 分支不改 isExtra：计划内的一剂点「已给」仍是计划内', () async {
      final DateTime at = DateTime(2026, 3, 2, 8);
      await seedPending(at);

      // 调用方传 isExtra: true（例如 UI 复用了同一个方法），但这一行是
      // DoseScheduler 预生成的计划内行 —— 它不该被改成「额外给药」。
      await repo.giveDose(
        petId: 'pet-1',
        medicationId: 'med-1',
        scheduledAt: at,
        plannedMg: 250,
        isExtra: true,
      );

      final MedicationDose row = (await allDoses()).single;
      expect(row.givenAt, isNotNull);
      // 若这里变 true，说明 UPDATE 跟着调用方参数写了 isExtra。
      expect(row.isExtra, isFalse);
    });
  });

  group('D-03：打卡后降级自愈', () {
    /// 把某一剂的连击推到阈值，让它降级。
    Future<void> degrade(String businessId) async {
      for (int i = 0; i < 3; i++) {
        await store.bumpIgnoreStreak(businessId);
      }
      expect(await store.isDegraded(businessId), isTrue);
      expect(await store.loadIgnoreStreak(businessId), 3);
    }

    test('已降级的一剂打卡后 → 降级标记清除、连击归零', () async {
      final DateTime at = DateTime(2026, 3, 2, 8);
      await seedPending(at);
      await degrade('dose:dose-pending');

      await repo.giveDose(
        petId: 'pet-1',
        medicationId: 'med-1',
        scheduledAt: at,
        plannedMg: 250,
        actualMg: 250,
      );

      // 若这里仍是 true，用户打了卡提醒也不会回来 —— 降级是持久化的，
      // 不清就一直静默到用户重装 App。
      expect(await store.isDegraded('dose:dose-pending'), isFalse);
      expect(await store.loadIgnoreStreak('dose:dose-pending'), 0);
      expect(await store.degradedIds(), isEmpty);
    });

    test('未降级时打卡 → 连击归零，降级仍是 false', () async {
      final DateTime at = DateTime(2026, 3, 2, 8);
      await seedPending(at);
      // 连击推到 2（未达阈值）。
      await store.bumpIgnoreStreak('dose:dose-pending');
      await store.bumpIgnoreStreak('dose:dose-pending');
      expect(await store.loadIgnoreStreak('dose:dose-pending'), 2);
      expect(await store.isDegraded('dose:dose-pending'), isFalse);

      await repo.giveDose(
        petId: 'pet-1',
        medicationId: 'med-1',
        scheduledAt: at,
        plannedMg: 250,
      );

      expect(await store.loadIgnoreStreak('dose:dose-pending'), 0);
      expect(await store.isDegraded('dose:dose-pending'), isFalse);
    });

    test('打卡清的是这一剂的 key，别的剂的连击不受影响', () async {
      final DateTime at = DateTime(2026, 3, 2, 8);
      await seedPending(at);
      await degrade('dose:dose-pending');
      // 另一剂（未打卡）的连击。
      await store.bumpIgnoreStreak('dose:dose-other');
      await store.bumpIgnoreStreak('dose:dose-other');

      await repo.giveDose(
        petId: 'pet-1',
        medicationId: 'med-1',
        scheduledAt: at,
        plannedMg: 250,
      );

      expect(await store.loadIgnoreStreak('dose:dose-pending'), 0);
      // 反向保护：清连击不能把整个前缀扫掉。
      expect(await store.loadIgnoreStreak('dose:dose-other'), 2);
    });

    test('窗口外打卡（新插入行）也走同一套清理，不抛', () async {
      final DateTime outside = DateTime(2026, 3, 20, 8);
      final bool created = await repo.giveDose(
        petId: 'pet-1',
        medicationId: 'med-1',
        scheduledAt: outside,
        plannedMg: 250,
        isExtra: true,
      );
      expect(created, isTrue);
      // 新行没有历史连击，清理是幂等空操作。
      expect(await store.degradedIds(), isEmpty);
    });
  });
}
