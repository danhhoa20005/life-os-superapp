import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/error/app_exception.dart';
import '../../../../core/error/error_mapper.dart';
import '../../../../core/security/bank_notification_parser.dart';
import '../../../../core/services/native_alarm_scheduler_bridge.dart';
import '../../../../core/services/native_secure_vault_bridge.dart';
import '../../../../core/utils/stream_combiner.dart';
import '../../../transactions/domain/entities/ledger_integrity_engine.dart';
import '../../domain/entities/vehicle_entities.dart';
import '../../domain/repositories/vehicle_repository.dart';

class VehicleRemoteDataSource {
  final FirebaseFirestore _firestore;
  static const Uuid _uuid = Uuid();

  const VehicleRemoteDataSource(this._firestore);

  VehicleEntity _mapVehicle(
    DocumentSnapshot<Map<String, dynamic>> doc,
    bool isShared,
    String? familyId,
  ) {
    final d = doc.data() ?? const <String, dynamic>{};
    final lastDateRaw = d['lastServiceDate'];
    final insRaw = d['insuranceExpiryDate'];
    final inspRaw = d['inspectionExpiryDate'];
    final name = (d['name'] as String?) ?? 'Xe máy';
    final rawCat = d['category'] as String?;
    final rawProfileKey = d['modelProfileKey'] as String?;
    final resolvedProfile = MotorcycleSpecCatalog.resolveForVehicle(
      modelProfileKey: rawProfileKey,
      category: rawCat != null
          ? VehicleCategory.values.where((c) => c.name == rawCat).firstOrNull
          : null,
      vehicleName: name,
    );
    final category = rawCat != null
        ? (VehicleCategory.values.where((c) => c.name == rawCat).firstOrNull ??
              resolvedProfile.category)
        : resolvedProfile.category;

    final rawCompMap = d['componentLastKm'];
    final compMap = <String, int>{};
    if (rawCompMap is Map) {
      for (final entry in rawCompMap.entries) {
        final k = entry.key.toString();
        final v = entry.value;
        if (v is num) {
          compMap[k] = v.toInt();
        }
      }
    }

    return VehicleEntity(
      id: (d['id'] as String?) ?? doc.id,
      ownerId: (d['ownerId'] as String?) ?? '',
      familyId: familyId,
      isFamilyShared: isShared,
      name: name,
      plateNumber: (d['plateNumber'] as String?) ?? '',
      vin: d['vin'] as String?,
      year: (d['year'] as num?)?.toInt(),
      category: category,
      modelProfileKey: rawProfileKey ?? resolvedProfile.profileKey,
      maskPlateWhenShared: (d['maskPlateWhenShared'] as bool?) ?? true,
      currentOdometerKm: (d['currentOdometerKm'] as num?)?.toInt() ?? 0,
      lastServiceOdometerKm: (d['lastServiceOdometerKm'] as num?)?.toInt() ?? 0,
      lastServiceDate: lastDateRaw is Timestamp
          ? lastDateRaw.toDate()
          : DateTime.now(),
      serviceIntervalKm:
          (d['serviceIntervalKm'] as num?)?.toInt() ??
          resolvedProfile.recommendedOilIntervalKm,
      serviceIntervalDays:
          (d['serviceIntervalDays'] as num?)?.toInt() ??
          resolvedProfile.recommendedIntervalDays,
      componentLastKm: Map<String, int>.unmodifiable(compMap),
      insuranceExpiryDate: insRaw is Timestamp ? insRaw.toDate() : null,
      inspectionExpiryDate: inspRaw is Timestamp ? inspRaw.toDate() : null,
    );
  }

  MaintenanceRecordEntity _mapMaintenanceRecord(
    DocumentSnapshot<Map<String, dynamic>> doc,
    String vehicleId,
  ) {
    final d = doc.data() ?? const <String, dynamic>{};
    final dateRaw = d['serviceDate'];
    return MaintenanceRecordEntity(
      id: (d['id'] as String?) ?? doc.id,
      vehicleId: vehicleId,
      serviceTitle: (d['serviceTitle'] as String?) ?? 'Bảo dưỡng định kỳ',
      componentKey: d['componentKey'] as String?,
      odometerKm: (d['odometerKm'] as num?)?.toInt() ?? 0,
      costMinor: (d['costMinor'] as num?)?.toInt() ?? 0,
      serviceDate: dateRaw is Timestamp ? dateRaw.toDate() : DateTime.now(),
    );
  }

  RecurringBillEntity _mapBill(
    DocumentSnapshot<Map<String, dynamic>> doc,
    String? familyId,
  ) {
    final d = doc.data() ?? const <String, dynamic>{};
    final dueRaw = d['nextDueDate'];
    return RecurringBillEntity(
      id: (d['id'] as String?) ?? doc.id,
      ownerId: (d['ownerId'] as String?) ?? '',
      familyId: familyId,
      title: (d['title'] as String?) ?? 'Hóa đơn',
      providerName: (d['providerName'] as String?) ?? '',
      estimatedAmountMinor: (d['estimatedAmountMinor'] as num?)?.toInt() ?? 0,
      nextDueDate: dueRaw is Timestamp ? dueRaw.toDate() : DateTime.now(),
      lastPaidAmountMinor: (d['lastPaidAmountMinor'] as num?)?.toInt(),
      averagePaidMinor: (d['averagePaidMinor'] as num?)?.toInt(),
      paymentCount: (d['paymentCount'] as num?)?.toInt() ?? 0,
    );
  }

  Stream<List<VehicleEntity>> watchVehicles({
    required String userId,
    String? familyId,
  }) {
    final privStream = _firestore
        .collection('users')
        .doc(userId)
        .collection('vehicles')
        .snapshots()
        .map((s) => s.docs.map((d) => _mapVehicle(d, false, null)).toList());

    if (familyId == null || familyId.isEmpty) return privStream;

    final famStream = _firestore
        .collection('families')
        .doc(familyId)
        .collection('vehicles')
        .snapshots()
        .map((s) => s.docs.map((d) => _mapVehicle(d, true, familyId)).toList());

    return StreamCombiner.combine2(
      privStream,
      famStream,
      (p, f) => <VehicleEntity>[...p, ...f],
    );
  }

  Stream<List<RecurringBillEntity>> watchBills({
    required String userId,
    String? familyId,
  }) {
    final privStream = _firestore
        .collection('users')
        .doc(userId)
        .collection('bills')
        .orderBy('nextDueDate')
        .snapshots()
        .map((s) => s.docs.map((d) => _mapBill(d, null)).toList());

    if (familyId == null || familyId.isEmpty) return privStream;

    final famStream = _firestore
        .collection('families')
        .doc(familyId)
        .collection('bills')
        .orderBy('nextDueDate')
        .snapshots()
        .map((s) => s.docs.map((d) => _mapBill(d, familyId)).toList());

    return StreamCombiner.combine2(
      privStream,
      famStream,
      (p, f) => <RecurringBillEntity>[...p, ...f],
    );
  }

  DocumentReference<Map<String, dynamic>> _vehicleRef(VehicleEntity v) {
    if (v.isFamilyShared && v.familyId != null && v.familyId!.isNotEmpty) {
      return _firestore
          .collection('families')
          .doc(v.familyId)
          .collection('vehicles')
          .doc(v.id);
    }
    return _firestore
        .collection('users')
        .doc(v.ownerId)
        .collection('vehicles')
        .doc(v.id);
  }

  Future<void> createVehicle({
    required String userId,
    String? familyId,
    required bool isFamilyShared,
    required String name,
    required String plateNumber,
    String? vin,
    int? year,
    required int currentOdometerKm,
    required int serviceIntervalKm,
    required int serviceIntervalDays,
    VehicleCategory category = VehicleCategory.scooter,
    String? modelProfileKey,
    DateTime? insuranceExpiryDate,
    DateTime? inspectionExpiryDate,
  }) async {
    final err = VehicleInputValidator.validateVehicleFields(
      name: name,
      category: category,
      year: year,
      currentOdometerKm: currentOdometerKm,
      serviceIntervalKm: serviceIntervalKm,
      serviceIntervalDays: serviceIntervalDays,
    );
    if (err != null) {
      throw AppException(code: 'INVALID_ARGUMENT', message: err);
    }
    final id = _uuid.v4();
    final now = DateTime.now();
    final resolvedProfile = MotorcycleSpecCatalog.resolveForVehicle(
      modelProfileKey: modelProfileKey,
      category: category,
      vehicleName: name,
      customIntervalKm: serviceIntervalKm,
      customIntervalDays: serviceIntervalDays,
    );
    final ref = isFamilyShared && familyId != null && familyId.isNotEmpty
        ? _firestore
              .collection('families')
              .doc(familyId)
              .collection('vehicles')
              .doc(id)
        : _firestore
              .collection('users')
              .doc(userId)
              .collection('vehicles')
              .doc(id);

    final isElectric =
        resolvedProfile.category == VehicleCategory.electricMoto ||
        resolvedProfile.profileKey == 'vinfast_ev_car' ||
        resolvedProfile.profileKey == 'custom_manual_ev';
    final primaryKey = isElectric ? 'ev_battery' : 'engine_oil';
    final cleanVin = vin?.trim().toUpperCase();

    await ref.set({
      'id': id,
      'ownerId': userId,
      'name': name.trim(),
      'plateNumber': plateNumber.trim(),
      if (cleanVin != null && cleanVin.isNotEmpty) 'vin': cleanVin,
      if (year != null) 'year': year,
      'category': resolvedProfile.category.name,
      'modelProfileKey': resolvedProfile.profileKey,
      'maskPlateWhenShared': true,
      'currentOdometerKm': currentOdometerKm,
      'lastServiceOdometerKm': currentOdometerKm,
      'lastServiceDate': Timestamp.fromDate(now),
      'serviceIntervalKm': serviceIntervalKm,
      'serviceIntervalDays': serviceIntervalDays,
      'componentLastKm': <String, int>{primaryKey: currentOdometerKm},
      if (insuranceExpiryDate != null)
        'insuranceExpiryDate': Timestamp.fromDate(insuranceExpiryDate),
      if (inspectionExpiryDate != null)
        'inspectionExpiryDate': Timestamp.fromDate(inspectionExpiryDate),
      'createdAt': Timestamp.fromDate(now),
    });
  }

  Future<void> updateVehicleSpecProfile({
    required VehicleEntity vehicle,
    required VehicleCategory category,
    required String modelProfileKey,
    String? updatedName,
    String? updatedPlateNumber,
    String? updatedVin,
    int? updatedYear,
    int? serviceIntervalKm,
    int? serviceIntervalDays,
    DateTime? insuranceExpiryDate,
    DateTime? inspectionExpiryDate,
  }) async {
    final resolvedName = (updatedName != null && updatedName.trim().length >= 2)
        ? updatedName.trim()
        : vehicle.name;
    final resolvedPlate =
        (updatedPlateNumber != null && updatedPlateNumber.trim().length >= 4)
        ? updatedPlateNumber.trim()
        : vehicle.plateNumber;
    final effectiveKm = serviceIntervalKm != null && serviceIntervalKm > 0
        ? serviceIntervalKm
        : null;
    final effectiveDays = serviceIntervalDays != null && serviceIntervalDays > 0
        ? serviceIntervalDays
        : null;
    if (updatedYear != null) {
      final yearErr = VehicleInputValidator.validateVehicleFields(
        name: resolvedName,
        category: category,
        year: updatedYear,
        currentOdometerKm: vehicle.currentOdometerKm,
        serviceIntervalKm: effectiveKm ?? vehicle.safeServiceIntervalKm,
        serviceIntervalDays: effectiveDays ?? vehicle.safeServiceIntervalDays,
      );
      if (yearErr != null) {
        throw AppException(code: 'INVALID_ARGUMENT', message: yearErr);
      }
    }
    final profile = MotorcycleSpecCatalog.resolveForVehicle(
      modelProfileKey: modelProfileKey,
      category: category,
      vehicleName: resolvedName,
      customIntervalKm: effectiveKm ?? vehicle.safeServiceIntervalKm,
      customIntervalDays: effectiveDays ?? vehicle.safeServiceIntervalDays,
    );
    final cleanVin = updatedVin?.trim().toUpperCase();
    final payload = <String, dynamic>{
      'name': resolvedName,
      'plateNumber': resolvedPlate,
      if (cleanVin != null && cleanVin.isNotEmpty) 'vin': cleanVin,
      if (updatedYear != null) 'year': updatedYear,
      'category': profile.category.name,
      'modelProfileKey': profile.profileKey,
      'serviceIntervalKm': effectiveKm ?? profile.recommendedOilIntervalKm,
      'serviceIntervalDays': effectiveDays ?? profile.recommendedIntervalDays,
      'updatedAt': Timestamp.fromDate(DateTime.now()),
    };
    if (insuranceExpiryDate != null) {
      payload['insuranceExpiryDate'] = Timestamp.fromDate(insuranceExpiryDate);
    }
    if (inspectionExpiryDate != null) {
      payload['inspectionExpiryDate'] = Timestamp.fromDate(
        inspectionExpiryDate,
      );
    }
    await _vehicleRef(vehicle).update(payload);
  }

  Future<void> updateOdometer({
    required VehicleEntity vehicle,
    required int newOdometerKm,
  }) async {
    final err = VehicleInputValidator.validateOdometerReading(newOdometerKm);
    if (err != null) {
      throw AppException(code: 'INVALID_ARGUMENT', message: err);
    }
    await _vehicleRef(vehicle).update({
      'currentOdometerKm': newOdometerKm,
      'updatedAt': Timestamp.fromDate(DateTime.now()),
    });
  }

  Future<void> deleteVehicle({
    required String actorUserId,
    required VehicleEntity vehicle,
  }) async {
    if (vehicle.isFamilyShared &&
        vehicle.ownerId.isNotEmpty &&
        vehicle.ownerId != actorUserId) {
      throw const AppException(
        code: 'PERMISSION_DENIED',
        message: 'Chỉ thành viên đã thêm phương tiện này mới có quyền xóa.',
      );
    }
    final vRef = _vehicleRef(vehicle);

    // Cascade delete ALL maintenance subdocuments in bounded chunks (handles >100 records safely)
    while (true) {
      final maintSnap = await vRef.collection('maintenances').limit(400).get();
      if (maintSnap.docs.isEmpty) break;
      final batch = _firestore.batch();
      for (final doc in maintSnap.docs) {
        batch.delete(doc.reference);
      }
      await batch.commit();
      if (maintSnap.docs.length < 400) break;
    }

    // Also delete any linked reminder subdocuments if present
    while (true) {
      final remSnap = await vRef.collection('reminders').limit(400).get();
      if (remSnap.docs.isEmpty) break;
      final batch = _firestore.batch();
      for (final doc in remSnap.docs) {
        batch.delete(doc.reference);
      }
      await batch.commit();
      if (remSnap.docs.length < 400) break;
    }

    await vRef.delete();

    // Cascade clean local secure vault fuel logs (both legacy and UID-scoped keys)
    for (final vaultKey in <String>[
      'fuel_logs_v1_${vehicle.id}',
      if (vehicle.ownerId.isNotEmpty)
        'fuel_logs_v1_${vehicle.ownerId}_${vehicle.id}',
      'fuel_logs_v1_${actorUserId}_${vehicle.id}',
    ]) {
      try {
        await NativeSecureVaultBridge.instance.deleteSecret(vaultKey);
      } catch (_) {
        // Native bridge may be unavailable in pure unit tests.
      }
    }

    // Cancel any native maintenance/insurance/inspection alarms bound to this vehicle
    for (final alarmId in <String>[
      'veh_${vehicle.id}',
      'veh_maint_${vehicle.id}',
      'veh_ins_${vehicle.id}',
      'veh_insp_${vehicle.id}',
    ]) {
      try {
        await NativeAlarmSchedulerBridge.instance.cancelEventAlarm(alarmId);
      } catch (_) {
        // Ignore on non-Android platforms or unmocked test channels.
      }
    }
  }

  Stream<List<MaintenanceRecordEntity>> watchMaintenanceHistory({
    required VehicleEntity vehicle,
  }) {
    return _vehicleRef(vehicle)
        .collection('maintenances')
        .orderBy('serviceDate', descending: true)
        .limit(20)
        .snapshots()
        .map(
          (snap) => snap.docs
              .map((d) => _mapMaintenanceRecord(d, vehicle.id))
              .toList(growable: false),
        );
  }

  Future<void> recordMaintenance({
    required VehicleEntity vehicle,
    required String serviceTitle,
    required int odometerKm,
    required int costMinor,
    String? componentKey,
    String? walletIdForExpense,
  }) async {
    final err = VehicleInputValidator.validateMaintenanceInput(
      serviceTitle: serviceTitle,
      odometerKm: odometerKm,
      costMinor: costMinor,
    );
    if (err != null) {
      throw AppException(code: 'INVALID_ARGUMENT', message: err);
    }
    final now = DateTime.now();
    final vRef = _vehicleRef(vehicle);
    final mId = _uuid.v4();
    final normalizedKey = componentKey != null && componentKey.trim().isNotEmpty
        ? componentKey.trim()
        : null;
    final resetsPrimaryOilCycle =
        normalizedKey == null ||
        normalizedKey == 'engine_oil' ||
        normalizedKey == 'ev_battery';

    await _firestore.runTransaction((tx) async {
      DocumentSnapshot<Map<String, dynamic>>? walletSnap;
      DocumentReference<Map<String, dynamic>>? walletRef;
      DocumentReference<Map<String, dynamic>>? auditRef;
      DocumentSnapshot<Map<String, dynamic>>? auditSnap;
      final txId = 'maint_$mId';
      final auditId = 'aud_$txId';
      if (costMinor > 0 &&
          walletIdForExpense != null &&
          walletIdForExpense.isNotEmpty) {
        walletRef = _firestore
            .collection('users')
            .doc(vehicle.ownerId)
            .collection('wallets')
            .doc(walletIdForExpense);
        auditRef = _firestore
            .collection('users')
            .doc(vehicle.ownerId)
            .collection('ledger_audits')
            .doc(auditId);
        walletSnap = await tx.get(walletRef);
        auditSnap = await tx.get(auditRef);
      }

      final updatedKm = odometerKm > vehicle.currentOdometerKm
          ? odometerKm
          : vehicle.currentOdometerKm;

      tx.set(vRef.collection('maintenances').doc(mId), {
        'id': mId,
        'serviceTitle': serviceTitle.trim(),
        if (normalizedKey != null) 'componentKey': normalizedKey,
        'odometerKm': odometerKm,
        'costMinor': costMinor,
        'serviceDate': Timestamp.fromDate(now),
      });

      final targetKey =
          normalizedKey ?? (vehicle.isElectric ? 'ev_battery' : 'engine_oil');

      final vehicleUpdate = <String, dynamic>{
        'currentOdometerKm': updatedKm,
        'componentLastKm.$targetKey': odometerKm,
        'updatedAt': Timestamp.fromDate(now),
      };
      if (resetsPrimaryOilCycle) {
        vehicleUpdate['lastServiceOdometerKm'] = odometerKm;
        vehicleUpdate['lastServiceDate'] = Timestamp.fromDate(now);
      }
      tx.update(vRef, vehicleUpdate);

      if (walletRef != null &&
          walletSnap != null &&
          walletSnap.exists &&
          auditRef != null &&
          (auditSnap == null || !auditSnap.exists) &&
          costMinor > 0) {
        final bal = (walletSnap.data()?['balanceMinor'] as num?)?.toInt() ?? 0;
        final nextBal = bal - costMinor;
        final auditRecord =
            LedgerIntegrityEngine.buildAndValidateAudit(
              auditId: auditId,
              operationId: mId,
              transactionId: txId,
              walletId: walletIdForExpense!,
              previousBalanceMinor: bal,
              deltaAmountMinor: -costMinor,
              newBalanceMinor: nextBal,
              createdAt: now,
              actorId: vehicle.ownerId,
              source: 'vehicle_maintenance',
              verificationStatus: LedgerVerificationStatuses.userConfirmed,
              walletName: walletSnap.data()?['name']?.toString(),
              kind: 'expense',
            ).fold(
              (f) => throw AppException(
                code: 'VALIDATION_FAILURE',
                message: f.message,
              ),
              (r) => r,
            );
        final txRef = _firestore
            .collection('users')
            .doc(vehicle.ownerId)
            .collection('transactions')
            .doc(txId);
        final monthKey =
            '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}';

        tx.update(walletRef, {
          'balanceMinor': nextBal,
          'lastAuditId': auditId,
          'updatedAt': Timestamp.fromDate(now),
        });
        tx.set(
          auditRef,
          auditRecord.toPayloadMap(createdAtValue: Timestamp.fromDate(now)),
        );
        tx.set(txRef, {
          'id': txId,
          'operationId': mId,
          'ownerId': vehicle.ownerId,
          'walletId': walletIdForExpense,
          'categoryName': 'Xe cộ & Di chuyển',
          'kind': 'expense',
          'direction': 'debit',
          'amountMinor': costMinor,
          'balanceAfterMinor': nextBal,
          'currencyCode': 'VND',
          'merchant': '${vehicle.name} — $serviceTitle',
          'occurredAt': Timestamp.fromDate(now),
          'monthKey': monthKey,
          'sourceKind': 'manual',
          'verification': 'userConfirmed',
          'verificationStatus': LedgerVerificationStatuses.userConfirmed,
          'ledgerApplied': true,
          'crossSourceFingerprint':
              BankNotificationParser.computeCrossSourceFingerprint(
                ownerId: vehicle.ownerId,
                direction: 'debit',
                amountMinor: costMinor,
                occurredAt: now,
              ),
          'isVehicleMaintenanceHint': false,
          'schemaVersion': 1,
          'createdAt': Timestamp.fromDate(now),
          'updatedAt': Timestamp.fromDate(now),
        });
      }
    });
  }

  Future<void> createRecurringBill({
    required String userId,
    String? familyId,
    required String title,
    required String providerName,
    required int estimatedAmountMinor,
    required DateTime nextDueDate,
  }) async {
    final id = _uuid.v4();
    final ref = familyId != null && familyId.isNotEmpty
        ? _firestore
              .collection('families')
              .doc(familyId)
              .collection('bills')
              .doc(id)
        : _firestore
              .collection('users')
              .doc(userId)
              .collection('bills')
              .doc(id);

    await ref.set({
      'id': id,
      'ownerId': userId,
      'title': title,
      'providerName': providerName,
      'estimatedAmountMinor': estimatedAmountMinor,
      'nextDueDate': Timestamp.fromDate(nextDueDate),
      'paymentCount': 0,
      'createdAt': Timestamp.fromDate(DateTime.now()),
    });
  }

  Future<bool> payRecurringBill({
    required String userId,
    required RecurringBillEntity bill,
    required int paidAmountMinor,
    required String walletId,
  }) async {
    final billRef = bill.familyId != null && bill.familyId!.isNotEmpty
        ? _firestore
              .collection('families')
              .doc(bill.familyId)
              .collection('bills')
              .doc(bill.id)
        : _firestore
              .collection('users')
              .doc(userId)
              .collection('bills')
              .doc(bill.id);
    final walletRef = _firestore
        .collection('users')
        .doc(userId)
        .collection('wallets')
        .doc(walletId);
    var spikeDetected = false;

    final now = DateTime.now();
    final txId = 'bill_${bill.id}_${now.millisecondsSinceEpoch}';
    final auditId = 'aud_$txId';
    final auditRef = _firestore
        .collection('users')
        .doc(userId)
        .collection('ledger_audits')
        .doc(auditId);

    await _firestore.runTransaction((tx) async {
      final wSnap = await tx.get(walletRef);
      if (!wSnap.exists) {
        throw const AppException(
          code: 'NOT_FOUND',
          message: 'Không tìm thấy ví thanh toán.',
        );
      }
      final auditSnap = await tx.get(auditRef);
      if (auditSnap.exists) {
        return;
      }
      final prevAvg = bill.averagePaidMinor ?? bill.estimatedAmountMinor;
      if (bill.paymentCount >= 1 &&
          paidAmountMinor >= (prevAvg * 1.25).round()) {
        spikeDetected = true;
      }

      final newCount = bill.paymentCount + 1;
      final newAvg =
          (((bill.averagePaidMinor ?? paidAmountMinor) * bill.paymentCount) +
              paidAmountMinor) ~/
          newCount;
      final nextMonthFirst = DateTime(
        bill.nextDueDate.year,
        bill.nextDueDate.month + 1,
        1,
      );
      final maxDayInNextMonth = DateTime(
        nextMonthFirst.year,
        nextMonthFirst.month + 1,
        0,
      ).day;
      final clampedDay = bill.nextDueDate.day > maxDayInNextMonth
          ? maxDayInNextMonth
          : bill.nextDueDate.day;
      final nextDue = DateTime(
        nextMonthFirst.year,
        nextMonthFirst.month,
        clampedDay,
      );
      final bal = (wSnap.data()?['balanceMinor'] as num?)?.toInt() ?? 0;
      final nextBal = bal - paidAmountMinor;
      final auditRecord =
          LedgerIntegrityEngine.buildAndValidateAudit(
            auditId: auditId,
            operationId: txId,
            transactionId: txId,
            walletId: walletId,
            previousBalanceMinor: bal,
            deltaAmountMinor: -paidAmountMinor,
            newBalanceMinor: nextBal,
            createdAt: now,
            actorId: userId,
            source: 'recurring_bill',
            verificationStatus: LedgerVerificationStatuses.userConfirmed,
            walletName: wSnap.data()?['name']?.toString(),
            kind: 'expense',
          ).fold(
            (f) => throw AppException(
              code: 'VALIDATION_FAILURE',
              message: f.message,
            ),
            (r) => r,
          );

      tx.update(walletRef, {
        'balanceMinor': nextBal,
        'lastAuditId': auditId,
        'updatedAt': Timestamp.fromDate(now),
      });
      tx.set(
        auditRef,
        auditRecord.toPayloadMap(createdAtValue: Timestamp.fromDate(now)),
      );

      tx.update(billRef, {
        'lastPaidAmountMinor': paidAmountMinor,
        'averagePaidMinor': newAvg,
        'paymentCount': newCount,
        'nextDueDate': Timestamp.fromDate(nextDue),
      });

      final txRef = _firestore
          .collection('users')
          .doc(userId)
          .collection('transactions')
          .doc(txId);
      final monthKey =
          '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}';

      tx.set(txRef, {
        'id': txId,
        'operationId': txId,
        'ownerId': userId,
        'walletId': walletId,
        'categoryName': 'Điện/Nước/Internet',
        'kind': 'expense',
        'direction': 'debit',
        'amountMinor': paidAmountMinor,
        'balanceAfterMinor': nextBal,
        'currencyCode': 'VND',
        'merchant': bill.title,
        'occurredAt': Timestamp.fromDate(now),
        'monthKey': monthKey,
        'sourceKind': 'manual',
        'verification': 'userConfirmed',
        'verificationStatus': LedgerVerificationStatuses.userConfirmed,
        'ledgerApplied': true,
        'crossSourceFingerprint':
            BankNotificationParser.computeCrossSourceFingerprint(
              ownerId: userId,
              direction: 'debit',
              amountMinor: paidAmountMinor,
              occurredAt: now,
            ),
        'schemaVersion': 1,
        'createdAt': Timestamp.fromDate(now),
        'updatedAt': Timestamp.fromDate(now),
      });
    });

    return spikeDetected;
  }

  Future<void> deleteRecurringBill({
    required String actorUserId,
    required RecurringBillEntity bill,
  }) async {
    if (bill.familyId != null &&
        bill.familyId!.isNotEmpty &&
        bill.ownerId.isNotEmpty &&
        bill.ownerId != actorUserId) {
      throw const AppException(
        code: 'PERMISSION_DENIED',
        message: 'Chỉ người tạo hóa đơn chung này mới có quyền xóa.',
      );
    }
    final billRef = bill.familyId != null && bill.familyId!.isNotEmpty
        ? _firestore
              .collection('families')
              .doc(bill.familyId)
              .collection('bills')
              .doc(bill.id)
        : _firestore
              .collection('users')
              .doc(actorUserId)
              .collection('bills')
              .doc(bill.id);
    await billRef.delete();
  }
}

class VehicleRepositoryImpl implements VehicleRepository {
  final VehicleRemoteDataSource _remoteDataSource;
  const VehicleRepositoryImpl(this._remoteDataSource);

  @override
  Stream<Result<List<VehicleEntity>>> watchVehicles({
    required String userId,
    String? familyId,
  }) {
    return _remoteDataSource
        .watchVehicles(userId: userId, familyId: familyId)
        .map<Result<List<VehicleEntity>>>((v) => Success(v))
        .transform(
          StreamTransformer.fromHandlers(
            handleError:
                (
                  Object e,
                  StackTrace _,
                  EventSink<Result<List<VehicleEntity>>> sink,
                ) {
                  sink.add(Err(ErrorMapper.map(e)));
                },
          ),
        );
  }

  @override
  Stream<Result<List<RecurringBillEntity>>> watchRecurringBills({
    required String userId,
    String? familyId,
  }) {
    return _remoteDataSource
        .watchBills(userId: userId, familyId: familyId)
        .map<Result<List<RecurringBillEntity>>>((b) => Success(b))
        .transform(
          StreamTransformer.fromHandlers(
            handleError:
                (
                  Object e,
                  StackTrace _,
                  EventSink<Result<List<RecurringBillEntity>>> sink,
                ) {
                  sink.add(Err(ErrorMapper.map(e)));
                },
          ),
        );
  }

  @override
  Future<Result<void>> createVehicle({
    required String userId,
    String? familyId,
    required bool isFamilyShared,
    required String name,
    required String plateNumber,
    String? vin,
    int? year,
    required int currentOdometerKm,
    required int serviceIntervalKm,
    required int serviceIntervalDays,
    VehicleCategory category = VehicleCategory.scooter,
    String? modelProfileKey,
    DateTime? insuranceExpiryDate,
    DateTime? inspectionExpiryDate,
  }) async {
    try {
      await _remoteDataSource.createVehicle(
        userId: userId,
        familyId: familyId,
        isFamilyShared: isFamilyShared,
        name: name,
        plateNumber: plateNumber,
        vin: vin,
        year: year,
        currentOdometerKm: currentOdometerKm,
        serviceIntervalKm: serviceIntervalKm,
        serviceIntervalDays: serviceIntervalDays,
        category: category,
        modelProfileKey: modelProfileKey,
        insuranceExpiryDate: insuranceExpiryDate,
        inspectionExpiryDate: inspectionExpiryDate,
      );
      return const Success(null);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<void>> updateVehicleSpecProfile({
    required VehicleEntity vehicle,
    required VehicleCategory category,
    required String modelProfileKey,
    String? updatedName,
    String? updatedPlateNumber,
    String? updatedVin,
    int? updatedYear,
    int? serviceIntervalKm,
    int? serviceIntervalDays,
    DateTime? insuranceExpiryDate,
    DateTime? inspectionExpiryDate,
  }) async {
    try {
      await _remoteDataSource.updateVehicleSpecProfile(
        vehicle: vehicle,
        category: category,
        modelProfileKey: modelProfileKey,
        updatedName: updatedName,
        updatedPlateNumber: updatedPlateNumber,
        updatedVin: updatedVin,
        updatedYear: updatedYear,
        serviceIntervalKm: serviceIntervalKm,
        serviceIntervalDays: serviceIntervalDays,
        insuranceExpiryDate: insuranceExpiryDate,
        inspectionExpiryDate: inspectionExpiryDate,
      );
      return const Success(null);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<void>> updateOdometer({
    required VehicleEntity vehicle,
    required int newOdometerKm,
  }) async {
    try {
      await _remoteDataSource.updateOdometer(
        vehicle: vehicle,
        newOdometerKm: newOdometerKm,
      );
      return const Success(null);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<void>> deleteVehicle({
    required String actorUserId,
    required VehicleEntity vehicle,
  }) async {
    try {
      await _remoteDataSource.deleteVehicle(
        actorUserId: actorUserId,
        vehicle: vehicle,
      );
      return const Success(null);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Stream<Result<List<MaintenanceRecordEntity>>> watchMaintenanceHistory({
    required VehicleEntity vehicle,
  }) {
    return _remoteDataSource
        .watchMaintenanceHistory(vehicle: vehicle)
        .map<Result<List<MaintenanceRecordEntity>>>((r) => Success(r))
        .transform(
          StreamTransformer.fromHandlers(
            handleError:
                (
                  Object e,
                  StackTrace _,
                  EventSink<Result<List<MaintenanceRecordEntity>>> sink,
                ) {
                  sink.add(Err(ErrorMapper.map(e)));
                },
          ),
        );
  }

  @override
  Future<Result<void>> recordMaintenance({
    required VehicleEntity vehicle,
    required String serviceTitle,
    required int odometerKm,
    required int costMinor,
    String? componentKey,
    String? walletIdForExpense,
  }) async {
    try {
      await _remoteDataSource.recordMaintenance(
        vehicle: vehicle,
        serviceTitle: serviceTitle,
        odometerKm: odometerKm,
        costMinor: costMinor,
        componentKey: componentKey,
        walletIdForExpense: walletIdForExpense,
      );
      return const Success(null);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<void>> createRecurringBill({
    required String userId,
    String? familyId,
    required String title,
    required String providerName,
    required int estimatedAmountMinor,
    required DateTime nextDueDate,
  }) async {
    try {
      await _remoteDataSource.createRecurringBill(
        userId: userId,
        familyId: familyId,
        title: title,
        providerName: providerName,
        estimatedAmountMinor: estimatedAmountMinor,
        nextDueDate: nextDueDate,
      );
      return const Success(null);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<bool>> payRecurringBill({
    required String userId,
    required RecurringBillEntity bill,
    required int paidAmountMinor,
    required String walletId,
  }) async {
    try {
      final spike = await _remoteDataSource.payRecurringBill(
        userId: userId,
        bill: bill,
        paidAmountMinor: paidAmountMinor,
        walletId: walletId,
      );
      return Success(spike);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<void>> deleteRecurringBill({
    required String actorUserId,
    required RecurringBillEntity bill,
  }) async {
    try {
      await _remoteDataSource.deleteRecurringBill(
        actorUserId: actorUserId,
        bill: bill,
      );
      return const Success(null);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }
}
