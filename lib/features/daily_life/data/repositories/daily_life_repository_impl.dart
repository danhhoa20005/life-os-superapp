import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/error/app_exception.dart';
import '../../../../core/error/failure.dart';
import '../../../../core/services/health_reminder_scheduler_service.dart';
import '../../../../core/services/native_alarm_scheduler_bridge.dart';
import '../../domain/entities/daily_life_entities.dart';
import '../../domain/repositories/daily_life_repository.dart';

class DailyLifeRepositoryImpl implements DailyLifeRepository {
  final FirebaseFirestore _firestore;
  final HealthReminderSchedulerService _reminderScheduler;
  static const Uuid _uuid = Uuid();
  static final DateFormat _dayKeyFmt = DateFormat('yyyy-MM-dd');

  DailyLifeRepositoryImpl(
    this._firestore, {
    HealthReminderSchedulerService? reminderScheduler,
  }) : _reminderScheduler =
           reminderScheduler ?? HealthReminderSchedulerService();

  DocumentReference<Map<String, dynamic>> _userRef(String userId) =>
      _firestore.collection('users').doc(userId);

  @override
  Stream<DailyLifeSnapshot> watchAll({required String userId}) {
    final todayKey = _dayKeyFmt.format(DateTime.now());
    return Stream<DailyLifeSnapshot>.multi((controller) {
      var waterMl = 0;
      int? dailyTargetWaterMl;
      int? profileTargetWaterMl;
      var lastCupMl = 250;
      var waterReminderEnabled = false;
      var waterIntervalMinutes = 90;
      var waterStartHour = 7;
      var waterStartMinute = 0;
      var waterEndHour = 21;
      var waterEndMinute = 0;
      var activityLevel = HydrationActivityLevel.sedentary;
      var preferredCupMl = 250;
      DateTime? snoozedUntil;
      var hydrationProfileLoaded = false;
      var todayEntries = <WaterIntakeLogEntry>[];
      var groceries = <SmartGroceryItemEntity>[];
      var mealPlans = <DailyMealPlanEntity>[];
      var readings = <UtilityMeterReadingEntity>[];
      var contracts = <HomeContractMaintenanceEntity>[];
      var notes = <SmartLifeNoteEntity>[];

      void emitNow() {
        if (controller.isClosed) return;
        final resolvedTarget =
            profileTargetWaterMl ?? dailyTargetWaterMl ?? 2000;

        if (hydrationProfileLoaded) {
          unawaited(
            NativeAlarmSchedulerBridge.instance.syncHydrationDaemon(
              enabled: waterReminderEnabled,
              intervalMinutes: waterIntervalMinutes,
              startHour: waterStartHour,
              startMinute: waterStartMinute,
              endHour: waterEndHour,
              endMinute: waterEndMinute,
              targetWaterMl: resolvedTarget,
              waterMl: waterMl,
              preferredCupMl: preferredCupMl,
              dayKey: todayKey,
            ),
          );
        }

        controller.add(
          DailyLifeSnapshot(
            hydration: HydrationReminderStatusEntity(
              dayKey: todayKey,
              waterMl: waterMl,
              targetWaterMl: resolvedTarget,
              lastCupMl: lastCupMl,
              reminderEnabled: waterReminderEnabled,
              intervalMinutes: waterIntervalMinutes,
              startHour: waterStartHour,
              startMinute: waterStartMinute,
              endHour: waterEndHour,
              endMinute: waterEndMinute,
              activityLevel: activityLevel,
              preferredCupMl: preferredCupMl,
              snoozedUntil: snoozedUntil,
              todayEntries: todayEntries,
            ),
            groceryItems: groceries,
            mealPlans: mealPlans,
            utilityReadings: readings,
            homeContracts: contracts,
            notes: notes,
          ),
        );
      }

      final s4 = _userRef(userId)
          .collection('grocery_items')
          .limit(100)
          .snapshots()
          .listen((snap) {
            groceries = snap.docs
                .where((doc) {
                  final owner = doc.data()['ownerId'] as String?;
                  return owner == null || owner.isEmpty || owner == userId;
                })
                .map((doc) {
                  final d = doc.data();
                  return SmartGroceryItemEntity(
                    id: doc.id,
                    ownerId: (d['ownerId'] as String?) ?? userId,
                    name: (d['name'] ?? 'Thực phẩm') as String,
                    quantityLabel: (d['quantityLabel'] ?? '1 phần') as String,
                    quantity: (d['quantity'] as num?)?.toDouble() ?? 1.0,
                    aisle: GroceryAisle.fromName(d['aisle'] as String?),
                    estimatedMinor: (d['estimatedMinor'] as num?)?.toInt() ?? 0,
                    isBought: d['isBought'] == true,
                    isShared: d['isShared'] == true,
                    familyId: d['familyId'] as String?,
                    inFridgeStorage: d['inFridgeStorage'] == true,
                    expiryDate: d['expiryDate'] != null
                        ? DateTime.tryParse(d['expiryDate'].toString())
                        : null,
                  );
                })
                .toList();
            emitNow();
          });

      final s5 = _userRef(userId)
          .collection('meal_plans')
          .limit(31)
          .snapshots()
          .listen((snap) {
            mealPlans = snap.docs.map((doc) {
              final d = doc.data();
              return DailyMealPlanEntity(
                dayKey: doc.id,
                ownerId: userId,
                breakfast: (d['breakfast'] ?? '') as String,
                lunch: (d['lunch'] ?? '') as String,
                dinner: (d['dinner'] ?? '') as String,
                estimatedDailyCostMinor:
                    (d['estimatedDailyCostMinor'] as num?)?.toInt() ?? 0,
                estimatedKcal: (d['estimatedKcal'] as num?)?.toInt() ?? 0,
              );
            }).toList()..sort((a, b) => b.dayKey.compareTo(a.dayKey));
            emitNow();
          });

      final s6 = _userRef(userId)
          .collection('utility_readings')
          .limit(36)
          .snapshots()
          .listen((snap) {
            readings = snap.docs.map((doc) {
              final d = doc.data();
              return UtilityMeterReadingEntity(
                id: doc.id,
                ownerId: userId,
                monthKey: (d['monthKey'] ?? '') as String,
                prevElectricKwh: (d['prevElectricKwh'] as num?)?.toInt() ?? 0,
                currElectricKwh: (d['currElectricKwh'] as num?)?.toInt() ?? 0,
                prevWaterM3: (d['prevWaterM3'] as num?)?.toInt() ?? 0,
                currWaterM3: (d['currWaterM3'] as num?)?.toInt() ?? 0,
                useEvnTieredTariff: d['useEvnTieredTariff'] != false,
                fixedServicesMinor:
                    (d['fixedServicesMinor'] as num?)?.toInt() ?? 0,
                totalAmountMinor: (d['totalAmountMinor'] as num?)?.toInt() ?? 0,
                isPaid: d['isPaid'] == true,
                electricMeterRolledOver: d['electricMeterRolledOver'] == true,
                waterMeterRolledOver: d['waterMeterRolledOver'] == true,
                actualKwhUsed: (d['actualKwhUsed'] as num?)?.toInt(),
                actualWaterM3Used: (d['actualWaterM3Used'] as num?)?.toInt(),
                recordedAt:
                    DateTime.tryParse((d['recordedAt'] ?? '') as String) ??
                    DateTime.now(),
              );
            }).toList()..sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
            emitNow();
          });

      final s7 = _userRef(userId)
          .collection('home_contracts')
          .snapshots()
          .listen((snap) {
            contracts = snap.docs.map((doc) {
              final d = doc.data();
              return HomeContractMaintenanceEntity(
                id: doc.id,
                ownerId: userId,
                homeName: (d['homeName'] ?? 'Tổ ấm của tôi') as String,
                monthlyRentMinor: (d['monthlyRentMinor'] as num?)?.toInt() ?? 0,
                depositMinor: (d['depositMinor'] as num?)?.toInt() ?? 0,
                paymentDayOfMonth:
                    (d['paymentDayOfMonth'] as num?)?.toInt() ?? 5,
                currencyCode: (d['currencyCode'] ?? 'VND') as String,
                isCurrentPeriodPaid: d['isCurrentPeriodPaid'] == true,
                leaseEndDate:
                    DateTime.tryParse((d['leaseEndDate'] ?? '') as String) ??
                    DateTime.now().add(const Duration(days: 365)),
                wifiCredentials: (d['wifiCredentials'] ?? '') as String,
                nextApplianceMaintenanceNote:
                    (d['nextApplianceMaintenanceNote'] ?? '') as String,
              );
            }).toList();
            emitNow();
          });

      final s8 = _userRef(userId)
          .collection('life_notes')
          .limit(80)
          .snapshots()
          .listen((snap) {
            notes =
                snap.docs
                    .where((doc) {
                      final owner = doc.data()['ownerId'] as String?;
                      return owner == null || owner.isEmpty || owner == userId;
                    })
                    .map((doc) {
                      final d = doc.data();
                      return SmartLifeNoteEntity(
                        id: doc.id,
                        ownerId: (d['ownerId'] as String?) ?? userId,
                        title: (d['title'] ?? 'Ghi chú') as String,
                        content: (d['content'] ?? '') as String,
                        categoryTag:
                            (d['categoryTag'] ?? 'Ghi chú nhanh') as String,
                        mood: d['mood'] != null
                            ? LifeMoodLevel.fromName(d['mood'] as String?)
                            : null,
                        isPinned: d['isPinned'] == true,
                        updatedAt:
                            DateTime.tryParse(
                              (d['updatedAt'] ?? '') as String,
                            ) ??
                            DateTime.now(),
                      );
                    })
                    .toList()
                  ..sort((a, b) {
                    if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
                    return b.updatedAt.compareTo(a.updatedAt);
                  });
            emitNow();
          });

      final s9 = _userRef(userId)
          .collection('wellness_daily')
          .doc(todayKey)
          .snapshots()
          .listen((doc) {
            final d = doc.data();
            if (d != null) {
              waterMl = (d['waterMl'] as num?)?.toInt() ?? 0;
              dailyTargetWaterMl = (d['targetWaterMl'] as num?)?.toInt();
              if (d['lastCupMl'] != null) {
                lastCupMl = (d['lastCupMl'] as num).toInt();
              }
              final rawEntries = d['entries'];
              if (rawEntries is List) {
                todayEntries =
                    rawEntries
                        .map(WaterIntakeLogEntry.fromMap)
                        .whereType<WaterIntakeLogEntry>()
                        .toList()
                      ..sort((a, b) => b.loggedAt.compareTo(a.loggedAt));
              } else {
                todayEntries = <WaterIntakeLogEntry>[];
              }
            } else {
              waterMl = 0;
              dailyTargetWaterMl = null;
              todayEntries = <WaterIntakeLogEntry>[];
            }
            emitNow();
          });

      final s10 = _userRef(userId)
          .collection('daily_preferences')
          .doc('hydration_reminder')
          .snapshots()
          .listen((doc) {
            final d = doc.data();
            hydrationProfileLoaded = d != null;
            if (d != null) {
              waterReminderEnabled = d['reminderEnabled'] == true;
              waterIntervalMinutes =
                  (d['intervalMinutes'] as num?)?.toInt() ?? 90;
              waterStartHour = (d['startHour'] as num?)?.toInt() ?? 7;
              waterStartMinute = (d['startMinute'] as num?)?.toInt() ?? 0;
              waterEndHour = (d['endHour'] as num?)?.toInt() ?? 21;
              waterEndMinute = (d['endMinute'] as num?)?.toInt() ?? 0;
              profileTargetWaterMl = (d['targetWaterMl'] as num?)?.toInt();
              activityLevel = HydrationActivityLevel.fromName(
                d['activityLevel'] as String?,
              );
              preferredCupMl = ((d['preferredCupMl'] as num?)?.toInt() ?? 250)
                  .clamp(100, 600);
              snoozedUntil = d['snoozedUntil'] != null
                  ? DateTime.tryParse(d['snoozedUntil'].toString())
                  : null;
            }
            emitNow();
          });

      controller.onCancel = () async {
        await Future.wait([
          s4.cancel(),
          s5.cancel(),
          s6.cancel(),
          s7.cancel(),
          s8.cancel(),
          s9.cancel(),
          s10.cancel(),
        ]);
      };
    });
  }

  @override
  Future<Result<void>> logWaterIntake({
    required String userId,
    required int deltaMl,
    int? targetWaterMl,
    String beverageLabel = 'Nước lọc',
    String? deleteEntryId,
  }) async {
    try {
      final todayKey = _dayKeyFmt.format(DateTime.now());
      final docRef = _userRef(
        userId,
      ).collection('wellness_daily').doc(todayKey);
      final snap = await docRef.get();
      final existing = snap.data() ?? const <String, dynamic>{};
      final remRef = _userRef(
        userId,
      ).collection('daily_preferences').doc('hydration_reminder');
      final remDoc = await remRef.get();
      final remData = remDoc.data();

      final currentMl = (existing['waterMl'] as num?)?.toInt() ?? 0;
      final resolvedTarget =
          targetWaterMl ??
          (remData?['targetWaterMl'] as num?)?.toInt() ??
          (existing['targetWaterMl'] as num?)?.toInt() ??
          2000;

      final entries = <WaterIntakeLogEntry>[
        if (existing['entries'] is List)
          ...(existing['entries'] as List)
              .map(WaterIntakeLogEntry.fromMap)
              .whereType<WaterIntakeLogEntry>(),
      ]..sort((a, b) => a.loggedAt.compareTo(b.loggedAt));

      int nextMl;
      if (deleteEntryId != null) {
        final idx = entries.indexWhere((e) => e.id == deleteEntryId);
        final removedMl = idx >= 0 ? entries[idx].ml : deltaMl.abs();
        if (idx >= 0) entries.removeAt(idx);
        nextMl = (currentMl - removedMl).clamp(0, 10000);
      } else if (deltaMl > 0) {
        nextMl = (currentMl + deltaMl).clamp(0, 10000);
        entries.add(
          WaterIntakeLogEntry(
            id: 'cup_${_uuid.v4().substring(0, 8)}',
            ml: deltaMl,
            beverageLabel: beverageLabel.trim().isEmpty
                ? 'Nước lọc'
                : beverageLabel.trim(),
            loggedAt: DateTime.now(),
          ),
        );
      } else {
        nextMl = (currentMl + deltaMl).clamp(0, 10000);
        if (entries.isNotEmpty) {
          entries.removeLast();
        }
      }

      final nextLastCup = deltaMl > 0
          ? deltaMl
          : (entries.isNotEmpty
                ? entries.last.ml
                : ((existing['lastCupMl'] as num?)?.toInt() ?? 250));

      await docRef.set(<String, dynamic>{
        ...existing,
        'dateKey': todayKey,
        'waterMl': nextMl,
        'targetWaterMl': resolvedTarget,
        'lastCupMl': nextLastCup,
        'entries': entries.map((e) => e.toMap()).toList(),
      }, SetOptions(merge: true));

      if (remData != null) {
        if (deltaMl > 0 && remData['snoozedUntil'] != null) {
          await remRef.set(<String, dynamic>{
            'snoozedUntil': null,
          }, SetOptions(merge: true));
        }
        if (remData['reminderEnabled'] == true) {
          await _reminderScheduler.syncHydrationReminders(
            HydrationReminderStatusEntity(
              dayKey: todayKey,
              waterMl: nextMl,
              targetWaterMl: resolvedTarget,
              lastCupMl: nextLastCup,
              reminderEnabled: true,
              intervalMinutes:
                  (remData['intervalMinutes'] as num?)?.toInt() ?? 90,
              startHour: (remData['startHour'] as num?)?.toInt() ?? 7,
              startMinute: (remData['startMinute'] as num?)?.toInt() ?? 0,
              endHour: (remData['endHour'] as num?)?.toInt() ?? 21,
              endMinute: (remData['endMinute'] as num?)?.toInt() ?? 0,
              preferredCupMl:
                  ((remData['preferredCupMl'] as num?)?.toInt() ?? 250).clamp(
                    100,
                    600,
                  ),
              todayEntries: entries,
            ),
          );
        }
      }

      return const Success(null);
    } catch (_) {
      return const Err(
        UnexpectedFailure(
          message:
              'Không thể lưu lượng nước uống lúc này. Vui lòng kiểm tra kết nối và thử lại.',
        ),
      );
    }
  }

  @override
  Future<Result<void>> saveHydrationReminderSettings({
    required String userId,
    required bool reminderEnabled,
    required int intervalMinutes,
    required int startHour,
    int startMinute = 0,
    required int endHour,
    int endMinute = 0,
    required int targetWaterMl,
    HydrationActivityLevel? activityLevel,
    int? preferredCupMl,
    DateTime? snoozedUntil,
    bool clearSnooze = false,
  }) async {
    try {
      final todayKey = _dayKeyFmt.format(DateTime.now());
      final remRef = _userRef(
        userId,
      ).collection('daily_preferences').doc('hydration_reminder');
      final prevSnap = await remRef.get();
      final prev = prevSnap.data() ?? const <String, dynamic>{};

      final resolvedActivity =
          activityLevel ??
          HydrationActivityLevel.fromName(prev['activityLevel'] as String?);
      final resolvedCup =
          (preferredCupMl ?? (prev['preferredCupMl'] as num?)?.toInt() ?? 250)
              .clamp(100, 600);
      final resolvedSnooze = clearSnooze
          ? null
          : (snoozedUntil ??
                (prev['snoozedUntil'] != null
                    ? DateTime.tryParse(prev['snoozedUntil'].toString())
                    : null));

      await remRef.set(<String, dynamic>{
        'reminderEnabled': reminderEnabled,
        'intervalMinutes': intervalMinutes,
        'startHour': startHour,
        'startMinute': startMinute,
        'endHour': endHour,
        'endMinute': endMinute,
        'targetWaterMl': targetWaterMl,
        'activityLevel': resolvedActivity.name,
        'preferredCupMl': resolvedCup,
        'snoozedUntil': resolvedSnooze?.toIso8601String(),
        'updatedAt': DateTime.now().toIso8601String(),
      }, SetOptions(merge: true));

      final dailyRef = _userRef(
        userId,
      ).collection('wellness_daily').doc(todayKey);
      final dailySnap = await dailyRef.get();
      final currentWater = (dailySnap.data()?['waterMl'] as num?)?.toInt() ?? 0;
      await dailyRef.set(<String, dynamic>{
        'dateKey': todayKey,
        'targetWaterMl': targetWaterMl,
      }, SetOptions(merge: true));

      await _reminderScheduler.syncHydrationReminders(
        HydrationReminderStatusEntity(
          dayKey: todayKey,
          waterMl: currentWater,
          targetWaterMl: targetWaterMl,
          reminderEnabled: reminderEnabled,
          intervalMinutes: intervalMinutes,
          startHour: startHour,
          startMinute: startMinute,
          endHour: endHour,
          endMinute: endMinute,
          activityLevel: resolvedActivity,
          preferredCupMl: resolvedCup,
          snoozedUntil: resolvedSnooze,
        ),
      );
      return const Success(null);
    } catch (_) {
      return const Err(
        UnexpectedFailure(
          message:
              'Không thể lưu lịch nhắc uống nước lúc này. Vui lòng kiểm tra kết nối và thử lại.',
        ),
      );
    }
  }

  @override
  Future<Result<void>> snoozeHydrationReminder({
    required String userId,
    required HydrationReminderStatusEntity status,
    int minutes = 15,
  }) async {
    try {
      final safeMins = minutes.clamp(5, 120);
      final until = DateTime.now().add(Duration(minutes: safeMins));
      await _userRef(userId)
          .collection('daily_preferences')
          .doc('hydration_reminder')
          .set(<String, dynamic>{
            'reminderEnabled': true,
            'snoozedUntil': until.toIso8601String(),
            'updatedAt': DateTime.now().toIso8601String(),
          }, SetOptions(merge: true));
      final updatedStatus = HydrationReminderStatusEntity(
        dayKey: status.dayKey,
        waterMl: status.waterMl,
        targetWaterMl: status.targetWaterMl,
        lastCupMl: status.lastCupMl,
        reminderEnabled: true,
        intervalMinutes: status.intervalMinutes,
        startHour: status.startHour,
        startMinute: status.startMinute,
        endHour: status.endHour,
        endMinute: status.endMinute,
        activityLevel: status.activityLevel,
        preferredCupMl: status.preferredCupMl,
        snoozedUntil: until,
        todayEntries: status.todayEntries,
      );
      await _reminderScheduler.syncHydrationReminders(updatedStatus);
      await _reminderScheduler.snoozeWaterReminder(
        updatedStatus,
        minutes: safeMins,
      );
      return const Success(null);
    } catch (_) {
      return const Err(
        UnexpectedFailure(
          message:
              'Không thể dời chuông nhắc uống nước lúc này. Vui lòng thử lại sau.',
        ),
      );
    }
  }

  @override
  Future<Result<int>> syncQueuedBackgroundHealthActions({
    required String userId,
  }) async {
    try {
      final actions = await NativeAlarmSchedulerBridge.instance
          .drainBackgroundHealthActions();
      if (actions.isEmpty) return const Success(0);

      final todayKey = _dayKeyFmt.format(DateTime.now());
      var processed = 0;

      for (final act in actions) {
        final actDayKey = _dayKeyFmt.format(act.loggedAt);
        if (act.type == 'water_logged' && act.ml > 0) {
          if (actDayKey == todayKey) {
            final res = await logWaterIntake(
              userId: userId,
              deltaMl: act.ml,
              beverageLabel: 'Từ thông báo',
            );
            res.fold((_) {}, (_) => processed++);
          } else {
            final docRef = _userRef(
              userId,
            ).collection('wellness_daily').doc(actDayKey);
            final snap = await docRef.get();
            final existing = snap.data() ?? const <String, dynamic>{};
            final currentMl = (existing['waterMl'] as num?)?.toInt() ?? 0;
            final entries = <WaterIntakeLogEntry>[
              if (existing['entries'] is List)
                ...(existing['entries'] as List)
                    .map(WaterIntakeLogEntry.fromMap)
                    .whereType<WaterIntakeLogEntry>(),
              WaterIntakeLogEntry(
                id: 'cup_${_uuid.v4().substring(0, 8)}',
                ml: act.ml,
                beverageLabel: 'Từ thông báo',
                loggedAt: act.loggedAt,
              ),
            ];
            await docRef.set(<String, dynamic>{
              ...existing,
              'dateKey': actDayKey,
              'waterMl': (currentMl + act.ml).clamp(0, 10000),
              'lastCupMl': act.ml,
              'entries': entries.map((e) => e.toMap()).toList(),
            }, SetOptions(merge: true));
            processed++;
          }
        }
      }
      return Success(processed);
    } catch (_) {
      return const Err(
        UnexpectedFailure(
          message:
              'Không thể đồng bộ thao tác thông báo nền lúc này. Vui lòng thử lại sau.',
        ),
      );
    }
  }

  @override
  Future<Result<bool>> sendTestHydrationNotification({
    required HydrationReminderStatusEntity status,
    int delaySeconds = 0,
  }) async {
    try {
      final ok = await _reminderScheduler.sendTestWaterNotification(
        status,
        delaySeconds: delaySeconds,
      );
      return Success(ok);
    } catch (_) {
      return const Err(
        UnexpectedFailure(
          message:
              'Không thể gửi thông báo thử nghiệm lúc này. Vui lòng kiểm tra quyền thông báo và thử lại.',
        ),
      );
    }
  }

  @override
  Future<Result<void>> addGroceryItem({
    required String userId,
    required String name,
    required String quantityLabel,
    double? quantity,
    required GroceryAisle aisle,
    required int estimatedMinor,
    bool isShared = false,
    String? familyId,
    bool inFridgeStorage = false,
    DateTime? expiryDate,
  }) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      return const Err(
        ValidationFailure(
          message: 'Vui lòng nhập tên thực phẩm hoặc vật dụng.',
        ),
      );
    }
    final parsedQty = SmartGroceryItemEntity.parsePositiveQuantity(
      quantityLabel,
      explicitQuantity: quantity,
    );
    if (parsedQty == null || parsedQty <= 0) {
      return const Err(
        ValidationFailure(
          message: 'Số lượng cần mua phải lớn hơn 0 và không được âm.',
        ),
      );
    }
    if (estimatedMinor < 0) {
      return const Err(
        ValidationFailure(message: 'Giá dự kiến không được là số âm.'),
      );
    }
    try {
      final id = 'groc_${_uuid.v4().substring(0, 8)}';
      await _userRef(userId).collection('grocery_items').doc(id).set({
        'id': id,
        'ownerId': userId,
        'name': cleanName,
        'quantityLabel': quantityLabel.trim(),
        'quantity': parsedQty,
        'aisle': aisle.name,
        'estimatedMinor': estimatedMinor,
        'isBought': false,
        'isShared': isShared,
        if (isShared && familyId != null && familyId.isNotEmpty)
          'familyId': familyId,
        'inFridgeStorage': inFridgeStorage,
        'expiryDate': expiryDate?.toIso8601String(),
      });
      return const Success(null);
    } catch (_) {
      return const Err(
        UnexpectedFailure(
          message:
              'Không thể thêm món vào giỏ chợ lúc này. Vui lòng kiểm tra kết nối và thử lại.',
        ),
      );
    }
  }

  @override
  Future<Result<void>> seedMealComboIngredients({
    required String userId,
    required MealComboPreset combo,
    required String dayKey,
  }) async {
    try {
      final grocCol = _userRef(userId).collection('grocery_items');
      // Dedup against existing unbought shopping list items to avoid duplicate rows on repeated taps.
      final existingSnap = await grocCol
          .where('inFridgeStorage', isEqualTo: false)
          .get();
      final existingKeys = existingSnap.docs
          .where((doc) => doc.data()['isBought'] != true)
          .map(
            (doc) => (doc.data()['name'] ?? '').toString().trim().toLowerCase(),
          )
          .toSet();

      final batch = _firestore.batch();
      final mealRef = _userRef(userId).collection('meal_plans').doc(dayKey);
      batch.set(mealRef, {
        'dayKey': dayKey,
        'ownerId': userId,
        'breakfast': combo.breakfast,
        'lunch': combo.lunch,
        'dinner': combo.dinner,
        'estimatedDailyCostMinor': combo.estimatedCostMinor,
        'estimatedKcal': combo.estimatedKcal,
      });

      for (final ing in combo.ingredients) {
        final normName = ing.name.trim().toLowerCase();
        if (existingKeys.contains(normName)) continue;
        existingKeys.add(normName);
        final id = 'groc_${_uuid.v4().substring(0, 8)}';
        batch.set(grocCol.doc(id), {
          'id': id,
          'ownerId': userId,
          'name': ing.name,
          'quantityLabel': ing.qty,
          'quantity':
              SmartGroceryItemEntity.parsePositiveQuantity(ing.qty) ?? 1.0,
          'aisle': ing.aisle.name,
          'estimatedMinor': ing.priceMinor < 0 ? 0 : ing.priceMinor,
          'isBought': false,
          'isShared': false,
          'inFridgeStorage': false,
          'expiryDate': null,
        });
      }
      await batch.commit();
      return const Success(null);
    } catch (_) {
      return const Err(
        UnexpectedFailure(
          message:
              'Không thể áp dụng thực đơn lúc này. Vui lòng kiểm tra kết nối và thử lại.',
        ),
      );
    }
  }

  @override
  Future<Result<void>> toggleGroceryBought({
    required String userId,
    required SmartGroceryItemEntity item,
    bool? targetBought,
  }) async {
    try {
      final docRef = _userRef(userId).collection('grocery_items').doc(item.id);
      await _firestore.runTransaction((tx) async {
        final snap = await tx.get(docRef);
        if (!snap.exists) return;
        final current = snap.data()?['isBought'] == true;
        final desired = targetBought ?? !item.isBought;
        if (current == desired) return;
        tx.update(docRef, {'isBought': desired});
      });
      return const Success(null);
    } catch (_) {
      return const Err(
        UnexpectedFailure(
          message:
              'Không thể cập nhật giỏ chợ lúc này. Vui lòng kiểm tra kết nối và thử lại.',
        ),
      );
    }
  }

  @override
  Future<Result<void>> moveGroceryToFridge({
    required String userId,
    required SmartGroceryItemEntity item,
    DateTime? expiryDate,
  }) async {
    try {
      final defaultDays = switch (item.aisle) {
        GroceryAisle.meatSeafood => 3,
        GroceryAisle.produce => 5,
        GroceryAisle.pantry => 14,
        GroceryAisle.household => 30,
      };
      final resolvedExpiry =
          expiryDate ??
          item.expiryDate ??
          DateTime.now().add(Duration(days: defaultDays));
      await _userRef(userId).collection('grocery_items').doc(item.id).update({
        'inFridgeStorage': true,
        'isBought': false,
        'expiryDate': resolvedExpiry.toIso8601String(),
      });
      return const Success(null);
    } catch (_) {
      return const Err(
        UnexpectedFailure(
          message:
              'Không thể cất thực phẩm vào tủ lạnh lúc này. Vui lòng kiểm tra kết nối và thử lại.',
        ),
      );
    }
  }

  @override
  Future<Result<void>> clearBoughtGroceries({required String userId}) async {
    try {
      final snap = await _userRef(
        userId,
      ).collection('grocery_items').where('isBought', isEqualTo: true).get();
      final batch = _firestore.batch();
      for (final doc in snap.docs) {
        if (doc.data()['inFridgeStorage'] != true) {
          batch.delete(doc.reference);
        }
      }
      await batch.commit();
      return const Success(null);
    } catch (_) {
      return const Err(
        UnexpectedFailure(
          message:
              'Không thể dọn giỏ chợ đã mua lúc này. Vui lòng kiểm tra kết nối và thử lại.',
        ),
      );
    }
  }

  @override
  Future<Result<void>> deleteGroceryItem({
    required String userId,
    required String itemId,
  }) async {
    try {
      await _userRef(userId).collection('grocery_items').doc(itemId).delete();
      return const Success(null);
    } catch (_) {
      return const Err(
        UnexpectedFailure(
          message:
              'Không thể xóa thực phẩm lúc này. Vui lòng kiểm tra kết nối và thử lại.',
        ),
      );
    }
  }

  @override
  Future<Result<void>> saveUtilityReading({
    required String userId,
    required String monthKey,
    required int prevElectricKwh,
    required int currElectricKwh,
    required int prevWaterM3,
    required int currWaterM3,
    required bool useEvnTieredTariff,
    required int fixedServicesMinor,
    required int totalAmountMinor,
    bool isPaid = false,
    bool electricMeterResetConfirmed = false,
    int? electricMeterCapacity,
    bool waterMeterResetConfirmed = false,
    int? waterMeterCapacity,
  }) async {
    if (monthKey.trim().isEmpty ||
        totalAmountMinor < 0 ||
        fixedServicesMinor < 0) {
      return const Err(
        ValidationFailure(
          message: 'Kỳ ghi, phí dịch vụ và tổng tiền điện nước không được âm.',
        ),
      );
    }
    final validated = VietnamEvnUtilityEngine.calculateValidated(
      prevElectricKwh: prevElectricKwh,
      currElectricKwh: currElectricKwh,
      prevWaterM3: prevWaterM3,
      currWaterM3: currWaterM3,
      electricMeterResetConfirmed: electricMeterResetConfirmed,
      electricMeterCapacity: electricMeterCapacity,
      waterMeterResetConfirmed: waterMeterResetConfirmed,
      waterMeterCapacity: waterMeterCapacity,
      useEvnTieredTariff: useEvnTieredTariff,
      internetAndManagementMinor: fixedServicesMinor,
    );
    if (validated.error != null || validated.result == null) {
      return Err(
        ValidationFailure(
          message: validated.error ?? 'Chỉ số công tơ điện nước không hợp lệ.',
        ),
      );
    }
    try {
      final id = 'util_${monthKey}_${_uuid.v4().substring(0, 6)}';
      await _userRef(userId).collection('utility_readings').doc(id).set({
        'id': id,
        'ownerId': userId,
        'monthKey': monthKey,
        'prevElectricKwh': prevElectricKwh,
        'currElectricKwh': currElectricKwh,
        'prevWaterM3': prevWaterM3,
        'currWaterM3': currWaterM3,
        'useEvnTieredTariff': useEvnTieredTariff,
        'fixedServicesMinor': fixedServicesMinor,
        'totalAmountMinor': totalAmountMinor,
        'isPaid': isPaid,
        'electricMeterRolledOver':
            electricMeterResetConfirmed && currElectricKwh < prevElectricKwh,
        'waterMeterRolledOver':
            waterMeterResetConfirmed && currWaterM3 < prevWaterM3,
        'actualKwhUsed': validated.result!.kwhConsumed,
        'actualWaterM3Used': validated.result!.waterM3Consumed,
        'recordedAt': DateTime.now().toIso8601String(),
      });
      return const Success(null);
    } catch (_) {
      return const Err(
        UnexpectedFailure(
          message:
              'Không thể lưu chỉ số điện nước lúc này. Vui lòng kiểm tra kết nối và thử lại.',
        ),
      );
    }
  }

  @override
  Future<Result<void>> markUtilityReadingPaid({
    required String userId,
    required String readingId,
  }) async {
    try {
      await _userRef(
        userId,
      ).collection('utility_readings').doc(readingId).update({'isPaid': true});
      return const Success(null);
    } catch (_) {
      return const Err(
        UnexpectedFailure(
          message:
              'Không thể cập nhật hóa đơn điện nước lúc này. Vui lòng kiểm tra kết nối và thử lại.',
        ),
      );
    }
  }

  @override
  Future<Result<void>> saveHomeContract({
    required String userId,
    required String homeName,
    required int monthlyRentMinor,
    required int depositMinor,
    required int paymentDayOfMonth,
    String currencyCode = 'VND',
    bool isCurrentPeriodPaid = false,
    required DateTime leaseEndDate,
    required String wifiCredentials,
    required String nextApplianceMaintenanceNote,
  }) async {
    final err = HomeContractMaintenanceEntity.validateContract(
      homeName: homeName,
      monthlyRentMinor: monthlyRentMinor,
      depositMinor: depositMinor,
      paymentDayOfMonth: paymentDayOfMonth,
      currencyCode: currencyCode,
    );
    if (err != null) {
      return Err(ValidationFailure(message: err));
    }
    try {
      const id = 'primary_home';
      await _userRef(userId).collection('home_contracts').doc(id).set({
        'id': id,
        'ownerId': userId,
        'homeName': homeName.trim(),
        'monthlyRentMinor': monthlyRentMinor,
        'depositMinor': depositMinor,
        'paymentDayOfMonth': paymentDayOfMonth,
        'currencyCode': currencyCode.trim().toUpperCase(),
        'isCurrentPeriodPaid': isCurrentPeriodPaid,
        'leaseEndDate': leaseEndDate.toIso8601String(),
        'wifiCredentials': wifiCredentials.trim(),
        'nextApplianceMaintenanceNote': nextApplianceMaintenanceNote.trim(),
      });
      return const Success(null);
    } catch (_) {
      return const Err(
        UnexpectedFailure(
          message:
              'Không thể lưu thông tin nhà cửa lúc này. Vui lòng kiểm tra kết nối và thử lại.',
        ),
      );
    }
  }

  @override
  Future<Result<void>> addOrUpdateNote({
    required String userId,
    String? existingId,
    required String title,
    required String content,
    required String categoryTag,
    LifeMoodLevel? mood,
    bool isPinned = false,
  }) async {
    if (title.trim().isEmpty && content.trim().isEmpty) {
      return const Err(
        ValidationFailure(
          message: 'Vui lòng nhập tiêu đề hoặc nội dung ghi chú.',
        ),
      );
    }
    try {
      final id = existingId ?? 'note_${_uuid.v4().substring(0, 8)}';
      await _userRef(userId).collection('life_notes').doc(id).set({
        'id': id,
        'ownerId': userId,
        'title': title.trim(),
        'content': content.trim(),
        'categoryTag': categoryTag.trim(),
        'mood': mood?.name,
        'isPinned': isPinned,
        'updatedAt': DateTime.now().toIso8601String(),
      });
      return const Success(null);
    } catch (_) {
      return const Err(
        UnexpectedFailure(
          message:
              'Không thể lưu ghi chú lúc này. Vui lòng kiểm tra kết nối và thử lại.',
        ),
      );
    }
  }

  @override
  Future<Result<void>> toggleNotePinned({
    required String userId,
    required SmartLifeNoteEntity note,
  }) async {
    try {
      await _userRef(userId).collection('life_notes').doc(note.id).update({
        'isPinned': !note.isPinned,
      });
      return const Success(null);
    } catch (_) {
      return const Err(
        UnexpectedFailure(
          message:
              'Không thể ghim ghi chú lúc này. Vui lòng kiểm tra kết nối và thử lại.',
        ),
      );
    }
  }

  @override
  Future<Result<void>> deleteNote({
    required String userId,
    required String noteId,
  }) async {
    try {
      await _userRef(userId).collection('life_notes').doc(noteId).delete();
      return const Success(null);
    } catch (_) {
      return const Err(
        UnexpectedFailure(
          message:
              'Không thể xóa ghi chú lúc này. Vui lòng kiểm tra kết nối và thử lại.',
        ),
      );
    }
  }
}
