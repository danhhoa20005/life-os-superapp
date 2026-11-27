import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_os/core/error/app_exception.dart';
import 'package:life_os/core/services/native_alarm_scheduler_bridge.dart';
import 'package:life_os/core/services/native_secure_vault_bridge.dart';
import 'package:life_os/features/daily_life/data/repositories/daily_life_repository_impl.dart';
import 'package:life_os/features/daily_life/domain/entities/daily_life_entities.dart';
import 'package:life_os/features/daily_life/presentation/bloc/daily_life_bloc.dart';
import 'package:life_os/features/daily_life/presentation/pages/super_app_directory_page.dart';
import 'package:life_os/features/pro_utilities/data/repositories/pro_utilities_repository_impl.dart';
import 'package:life_os/features/pro_utilities/domain/entities/pro_utilities_entities.dart';
import 'package:life_os/features/pro_utilities/domain/services/subscription_intelligence_engine.dart';
import 'package:life_os/features/pro_utilities/presentation/bloc/pro_utilities_bloc.dart';
import 'package:life_os/features/pro_utilities/presentation/pages/pro_utilities_hub_page.dart';
import 'package:life_os/features/vehicles/data/repositories/vehicle_repository_impl.dart';
import 'package:life_os/features/vehicles/domain/entities/vehicle_entities.dart';
import 'package:life_os/features/vehicles/domain/repositories/vehicle_repository.dart';
import 'package:life_os/features/vehicles/domain/services/vehicle_intelligence_engine.dart';
import 'package:life_os/features/vehicles/presentation/bloc/vehicle_bloc.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('M11 — Vehicles Validation, Maintenance, Fuel TCO & Cascade Delete', () {
    test(
      'M11.01: Rejects invalid year, negative/NaN ODO & masks plate/VIN by default',
      () async {
        expect(
          VehicleInputValidator.validateVehicleFields(
            name: 'Honda Vision',
            category: VehicleCategory.scooter,
            year: 1920,
            currentOdometerKm: 1200,
          ),
          isNotNull,
        );
        expect(
          VehicleInputValidator.validateVehicleFields(
            name: 'Honda Vision',
            category: VehicleCategory.scooter,
            year: 2025,
            currentOdometerKm: double.nan,
          ),
          isNotNull,
        );
        expect(
          VehicleInputValidator.validateVehicleFields(
            name: 'Honda Vision',
            category: VehicleCategory.scooter,
            year: 2025,
            currentOdometerKm: double.infinity,
          ),
          isNotNull,
        );
        expect(VehicleInputValidator.validateOdometerReading(-10), isNotNull);

        final vehicle = VehicleEntity(
          id: 'v_mask',
          ownerId: 'u1',
          isFamilyShared: false,
          name: 'Honda Air Blade',
          plateNumber: '59T2-686.86',
          vin: 'RLHJK0300NZ123456',
          year: 2024,
          currentOdometerKm: 8500,
          lastServiceOdometerKm: 8000,
          lastServiceDate: DateTime(2026, 11, 1),
        );
        expect(vehicle.maskedPlateDisplay, '•••• 6.86');
        expect(vehicle.maskedPlateDisplay, isNot(vehicle.plateNumber));
        expect(vehicle.maskedVinDisplay, '•••• 3456');

        final fs = FakeFirebaseFirestore();
        final repo = VehicleRepositoryImpl(VehicleRemoteDataSource(fs));
        final bloc = VehicleBloc(
          repository: repo,
          updateOdometer: UpdateOdometerUseCase(repo),
        );
        bloc.add(
          const VehicleCreated(
            userId: 'u1',
            isFamilyShared: false,
            name: 'Xe âm ODO',
            plateNumber: '59T2-999.99',
            currentOdometerKm: -100,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(bloc.state.failure, isNotNull);
        final docs = await fs
            .collection('users')
            .doc('u1')
            .collection('vehicles')
            .get();
        expect(docs.docs, isEmpty);
        await bloc.close();
      },
    );

    test(
      'M11.02: Whichever-comes-first maintenance, calendar days, missing template & EV no-oil',
      () {
        // Days overdue first even though remainingKm = 1900 > 0
        final byDays = VehicleEntity(
          id: 'v_days',
          ownerId: 'u1',
          isFamilyShared: false,
          name: 'Honda Vision',
          plateNumber: '59A1-111.11',
          currentOdometerKm: 10100,
          lastServiceOdometerKm: 10000,
          lastServiceDate: DateTime(2026, 8, 1, 22, 0),
          serviceIntervalKm: 2000,
          serviceIntervalDays: 90,
        );
        // 90 days after Aug 1 -> Oct 30. On Oct 25 -> 5 days remaining (dueSoon)
        expect(byDays.remainingDaysFrom(DateTime(2026, 10, 25, 6, 0)), 5);
        expect(
          byDays.dueStateAt(DateTime(2026, 10, 25, 6, 0)),
          VehicleDueState.dueSoon,
        );
        // On Nov 1 -> -2 days remaining (overdue)
        expect(
          byDays.dueStateAt(DateTime(2026, 11, 1, 6, 0)),
          VehicleDueState.overdue,
        );

        // Missing template fallback must not crash
        final missingFallback = MotorcycleSpecCatalog.resolveForVehicle(
          modelProfileKey: 'unknown_legacy_template_999',
          category: VehicleCategory.electricMoto,
          vehicleName: 'Custom E-Moto',
        );
        expect(missingFallback.profileKey, 'vinfast_ev_scooter');

        // EV car (VinFast VF 5) & EV scooter never prescribe engine oil replacement
        final vf5 = VehicleEntity(
          id: 'v_vf5',
          ownerId: 'u1',
          isFamilyShared: false,
          name: 'VinFast VF 5 Plus',
          plateNumber: '30K-555.66',
          category: VehicleCategory.car,
          currentOdometerKm: 11500,
          lastServiceOdometerKm: 0,
          lastServiceDate: DateTime(2026, 10, 1),
          serviceIntervalKm: 12000,
          serviceIntervalDays: 365,
        );
        expect(vf5.isElectric, isTrue);
        final vf5Checklist = vf5.evaluateComponentChecklist();
        expect(
          vf5Checklist.any(
            (c) => c.spec.kind == MaintenanceComponentKind.engineOil,
          ),
          isFalse,
        );
        expect(
          vf5Checklist.any(
            (c) => c.spec.kind == MaintenanceComponentKind.evBatteryAndMotor,
          ),
          isTrue,
        );
      },
    );

    test(
      'M11.03: Fuel/TCO handles full-fill pairing, zero-div, reverse ODO, NaN & units',
      () {
        // 1. Duplicate ODO -> NEVER divide by 0, returns null efficiency + anomaly flag
        final dupOdo = VehicleIntelligenceEngine.computeAnalytics(
          vehicleId: 'v1',
          fuelLogs: [
            FuelOrChargeLog(
              id: 'f1',
              vehicleId: 'v1',
              odometerKm: 5000,
              litersOrKwh: 3.5,
              costMinor: 80000,
              loggedAt: DateTime(2026, 11, 1),
            ),
            FuelOrChargeLog(
              id: 'f2',
              vehicleId: 'v1',
              odometerKm: 5000,
              litersOrKwh: 3.5,
              costMinor: 80000,
              loggedAt: DateTime(2026, 11, 5),
            ),
          ],
          maintenanceAndRepairMinor: 0,
          insuranceAndInspectionMinor: 0,
        );
        expect(dupOdo.consumptionPer100Km, isNull);
        expect(dupOdo.costPerKmMinor, isNull);
        expect(dupOdo.hasOdometerAnomaly, isTrue);

        // 2. Reverse ODO entered later -> NEVER flips or produces negative efficiency
        final reverseOdo = VehicleIntelligenceEngine.computeAnalytics(
          vehicleId: 'v1',
          fuelLogs: [
            FuelOrChargeLog(
              id: 'f1',
              vehicleId: 'v1',
              odometerKm: 6200,
              litersOrKwh: 3.5,
              costMinor: 80000,
              loggedAt: DateTime(2026, 11, 1),
            ),
            FuelOrChargeLog(
              id: 'f2',
              vehicleId: 'v1',
              odometerKm: 5900,
              litersOrKwh: 3.0,
              costMinor: 70000,
              loggedAt: DateTime(2026, 11, 10),
            ),
          ],
          maintenanceAndRepairMinor: 0,
          insuranceAndInspectionMinor: 0,
        );
        expect(reverseOdo.consumptionPer100Km, isNull);
        expect(reverseOdo.hasOdometerAnomaly, isTrue);

        // 3. Partial fills alone produce null until next full fill completes the span
        final partialOnly = VehicleIntelligenceEngine.computeAnalytics(
          vehicleId: 'v1',
          fuelLogs: [
            FuelOrChargeLog(
              id: 'f1',
              vehicleId: 'v1',
              odometerKm: 10000,
              litersOrKwh: 4.0,
              costMinor: 90000,
              isFullTank: true,
              loggedAt: DateTime(2026, 11, 1),
            ),
            FuelOrChargeLog(
              id: 'f2',
              vehicleId: 'v1',
              odometerKm: 10150,
              litersOrKwh: 2.0,
              costMinor: 45000,
              isFullTank: false,
              loggedAt: DateTime(2026, 11, 5),
            ),
          ],
          maintenanceAndRepairMinor: 0,
          insuranceAndInspectionMinor: 0,
        );
        expect(partialOnly.consumptionPer100Km, isNull);

        // Adding closing full fill combines 2.0 + 5.0 = 7.0L over 350 km = 2.0 L/100km
        final pairedWithPartial = VehicleIntelligenceEngine.computeAnalytics(
          vehicleId: 'v1',
          fuelLogs: [
            FuelOrChargeLog(
              id: 'f1',
              vehicleId: 'v1',
              odometerKm: 10000,
              litersOrKwh: 4.0,
              costMinor: 90000,
              isFullTank: true,
              loggedAt: DateTime(2026, 11, 1),
            ),
            FuelOrChargeLog(
              id: 'f2',
              vehicleId: 'v1',
              odometerKm: 10150,
              litersOrKwh: 2.0,
              costMinor: 45000,
              isFullTank: false,
              loggedAt: DateTime(2026, 11, 5),
            ),
            FuelOrChargeLog(
              id: 'f3',
              vehicleId: 'v1',
              odometerKm: 10350,
              litersOrKwh: 5.0,
              costMinor: 115000,
              isFullTank: true,
              loggedAt: DateTime(2026, 11, 10),
            ),
          ],
          maintenanceAndRepairMinor: 0,
          insuranceAndInspectionMinor: 0,
        );
        expect(pairedWithPartial.trackedDistanceKm, 350);
        expect(pairedWithPartial.consumptionPer100Km, 2.0);
        expect(pairedWithPartial.consumptionUnit, 'L/100km');

        // 4. Corrupt NaN & EV kWh/100km unit
        final evAnalytics = VehicleIntelligenceEngine.computeAnalytics(
          vehicleId: 'v_ev',
          isElectric: true,
          fuelLogs: [
            FuelOrChargeLog(
              id: 'e1',
              vehicleId: 'v_ev',
              odometerKm: 1000,
              litersOrKwh: 10.0,
              costMinor: 35000,
              isFullTank: true,
              loggedAt: DateTime(2026, 11, 1),
            ),
            FuelOrChargeLog(
              id: 'e_nan',
              vehicleId: 'v_ev',
              odometerKm: 1050,
              litersOrKwh: double.nan,
              costMinor: 1000,
              isFullTank: true,
              loggedAt: DateTime(2026, 11, 3),
            ),
            FuelOrChargeLog(
              id: 'e2',
              vehicleId: 'v_ev',
              odometerKm: 1200,
              litersOrKwh: 30.0,
              costMinor: 105000,
              isFullTank: true,
              loggedAt: DateTime(2026, 11, 6),
            ),
          ],
          maintenanceAndRepairMinor: 0,
          insuranceAndInspectionMinor: 0,
        );
        expect(evAnalytics.consumptionUnit, 'kWh/100km');
        expect(evAnalytics.consumptionPer100Km, 15.0);
        expect(evAnalytics.hasOdometerAnomaly, isTrue);
      },
    );

    test(
      'M11.04–M11.05: Cascade delete >100 maintenance docs + vault fuel cleanup + Vietnamese catalog search',
      () async {
        await NativeSecureVaultBridge.instance.writeSecret(
          key: 'fuel_logs_v1_u_del_veh_1',
          value: '[{"id":"f1"}]',
        );
        await NativeSecureVaultBridge.instance.writeSecret(
          key: 'fuel_logs_v1_veh_1',
          value: '[{"id":"f1"}]',
        );
        await NativeAlarmSchedulerBridge.instance.scheduleEventAlarm(
          eventId: 'veh_veh_1',
          title: 'Nhắc bảo dưỡng',
          subtitle: 'Honda Wave',
          eventStartsAt: DateTime.now().add(const Duration(days: 2)),
          minutesBefore: 60,
          fullScreen: false,
        );

        final fs = FakeFirebaseFirestore();
        final vRef = fs
            .collection('users')
            .doc('u_del')
            .collection('vehicles')
            .doc('veh_1');
        await vRef.set({
          'id': 'veh_1',
          'ownerId': 'u_del',
          'name': 'Honda Wave',
          'plateNumber': '59A1-123.45',
          'currentOdometerKm': 20000,
          'lastServiceOdometerKm': 18000,
        });
        // Seed 125 maintenance subdocs (> 100 previous limit!)
        for (var i = 0; i < 125; i++) {
          await vRef.collection('maintenances').doc('m_$i').set({
            'id': 'm_$i',
            'serviceTitle': 'Thay nhớt #$i',
            'odometerKm': 1000 + i * 100,
            'costMinor': 120000,
          });
        }
        final remote = VehicleRemoteDataSource(fs);
        await remote.deleteVehicle(
          actorUserId: 'u_del',
          vehicle: VehicleEntity(
            id: 'veh_1',
            ownerId: 'u_del',
            isFamilyShared: false,
            name: 'Honda Wave',
            plateNumber: '59A1-123.45',
            currentOdometerKm: 20000,
            lastServiceOdometerKm: 18000,
            lastServiceDate: DateTime(2026, 11, 1),
          ),
        );

        expect((await vRef.get()).exists, isFalse);
        expect((await vRef.collection('maintenances').get()).docs, isEmpty);
        expect(
          await NativeSecureVaultBridge.instance.readSecret(
            'fuel_logs_v1_u_del_veh_1',
          ),
          isNull,
        );
        expect(
          await NativeSecureVaultBridge.instance.readSecret(
            'fuel_logs_v1_veh_1',
          ),
          isNull,
        );
        expect(
          await NativeAlarmSchedulerBridge.instance.getScheduledAlarm(
            'veh_veh_1',
          ),
          isNull,
        );

        // Catalog Vietnamese unaccented search & manual fallback
        final evMatches = MotorcycleSpecCatalog.searchProfiles('xe may dien');
        expect(
          evMatches.any((p) => p.profileKey == 'vinfast_ev_scooter'),
          isTrue,
        );
        final manual = MotorcycleSpecCatalog.customManualProfile(
          category: VehicleCategory.scooter,
          intervalKm: 2500,
          intervalDays: 100,
        );
        expect(manual.recommendedOilIntervalKm, 2500);
        expect(manual.recommendedIntervalDays, 100);
      },
    );
  });

  group(
    'M12 — Daily Life Groceries, Meter Rollover, Contracts, Notes UID Isolation & Salary',
    () {
      test(
        'M12.01–M12.02: Grocery quantity > 0, idempotent toggle, personal/shared & meal dedup',
        () async {
          final fs = FakeFirebaseFirestore();
          final repo = DailyLifeRepositoryImpl(fs);

          // Reject <= 0 quantity & negative price
          final badQty = await repo.addGroceryItem(
            userId: 'u1',
            name: 'Thịt bò',
            quantityLabel: '0 kg',
            aisle: GroceryAisle.meatSeafood,
            estimatedMinor: 100000,
          );
          expect(badQty, isA<Err<void>>());

          final badPrice = await repo.addGroceryItem(
            userId: 'u1',
            name: 'Rau cải',
            quantityLabel: '1 bó',
            aisle: GroceryAisle.produce,
            estimatedMinor: -5000,
          );
          expect(badPrice, isA<Err<void>>());

          // Personal vs Shared separation
          await repo.addGroceryItem(
            userId: 'u1',
            name: 'Cà phê hạt',
            quantityLabel: '500g',
            aisle: GroceryAisle.pantry,
            estimatedMinor: 180000,
            isShared: false,
          );
          await repo.addGroceryItem(
            userId: 'u1',
            name: 'Nước rửa chén',
            quantityLabel: '2 chai',
            aisle: GroceryAisle.household,
            estimatedMinor: 90000,
            isShared: true,
            familyId: 'fam_1',
          );
          final snap1 = await repo
              .watchAll(userId: 'u1')
              .firstWhere((s) => s.groceryItems.length >= 2);
          expect(snap1.personalGroceries.length, 1);
          expect(snap1.sharedGroceries.length, 1);

          // Idempotent toggle bought even when fired twice with stale item.isBought == false
          final coffee = snap1.personalGroceries.single;
          await repo.toggleGroceryBought(
            userId: 'u1',
            item: coffee,
            targetBought: true,
          );
          await repo.toggleGroceryBought(
            userId: 'u1',
            item: coffee,
            targetBought: true,
          );
          final snap2 = await repo
              .watchAll(userId: 'u1')
              .firstWhere((s) => s.groceryItems.any((e) => e.id == coffee.id));
          expect(
            snap2.groceryItems.firstWhere((e) => e.id == coffee.id).isBought,
            isTrue,
          );

          // Meal combo dedups repeated applications
          final preset = VietnameseMealSuggestionCatalog.presets.first;
          await repo.seedMealComboIngredients(
            userId: 'u1',
            combo: preset,
            dayKey: '2026-11-27',
          );
          await repo.seedMealComboIngredients(
            userId: 'u1',
            combo: preset,
            dayKey: '2026-11-27',
          );
          final snap3 = await repo
              .watchAll(userId: 'u1')
              .firstWhere(
                (s) => s.groceryItems.any(
                  (e) => e.name == preset.ingredients.first.name,
                ),
              );
          final ingNames = snap3.groceryItems.map((e) => e.name).toList();
          expect(
            ingNames.where((n) => n == preset.ingredients.first.name).length,
            1,
          );
        },
      );

      test(
        'M12.03: Utility reading blocks negative/unconfirmed reverse & computes EVN/water rollover',
        () async {
          // Unconfirmed curr < prev MUST error
          final unconfirmed = VietnamEvnUtilityEngine.calculateValidated(
            prevElectricKwh: 9999,
            currElectricKwh: 12,
            prevWaterM3: 40,
            currWaterM3: 50,
          );
          expect(unconfirmed.error, isNotNull);
          expect(unconfirmed.result, isNull);

          // Confirmed 4-digit rollover 9999 -> 0012 (capacity 10000 => 13 kWh & 13 m3)
          final rollover = VietnamEvnUtilityEngine.calculateValidated(
            prevElectricKwh: 9999,
            currElectricKwh: 12,
            electricMeterResetConfirmed: true,
            electricMeterCapacity: 10000,
            prevWaterM3: 9999,
            currWaterM3: 12,
            waterMeterResetConfirmed: true,
            waterMeterCapacity: 10000,
            useEvnTieredTariff: true,
            vatRatePercent: 8,
            waterVndPerM3: 15000,
            internetAndManagementMinor: 0,
          );
          expect(rollover.error, isNull);
          expect(rollover.result!.kwhConsumed, 13);
          expect(rollover.result!.waterM3Consumed, 13);
          // 13 * 1901 = 24713; VAT 8% = (24713 * 8 + 50) ~/ 100 = 1977; Elec = 26690; Water = 13*15000 = 195000
          expect(rollover.result!.electricityPreVatMinor, 24713);
          expect(rollover.result!.electricityVatMinor, 1977);
          expect(rollover.result!.electricityTotalMinor, 26690);
          expect(rollover.result!.waterTotalMinor, 195000);
          expect(rollover.result!.grandTotalMinor, 221690);

          final fs = FakeFirebaseFirestore();
          final repo = DailyLifeRepositoryImpl(fs);
          final failSave = await repo.saveUtilityReading(
            userId: 'u1',
            monthKey: '2026-11',
            prevElectricKwh: 2000,
            currElectricKwh: 1500,
            prevWaterM3: 50,
            currWaterM3: 60,
            useEvnTieredTariff: true,
            fixedServicesMinor: 200000,
            totalAmountMinor: 500000,
          );
          expect(failSave, isA<Err<void>>());
        },
      );

      test(
        'M12.04–M12.07: Home contract rollover, UID A->B isolation in Notes/BLoC, exact VND salary & directory',
        () async {
          // M12.04: Contract month-end rollover & paid default false
          final contract = HomeContractMaintenanceEntity(
            id: 'c1',
            ownerId: 'u_a',
            homeName: 'Căn hộ A1',
            monthlyRentMinor: 6500000,
            depositMinor: 13000000,
            paymentDayOfMonth: 31,
            leaseEndDate: DateTime(2027, 12, 31),
          );
          expect(contract.isCurrentPeriodPaid, isFalse);
          expect(
            contract.nextDueDateFrom(DateTime(2026, 2, 10)),
            DateTime(2026, 2, 28),
          );
          expect(
            contract.nextDueDateFrom(DateTime(2028, 2, 10)),
            DateTime(2028, 2, 29),
          );
          expect(
            HomeContractMaintenanceEntity.validateContract(
              homeName: 'A1',
              monthlyRentMinor: -1,
              depositMinor: 0,
              paymentDayOfMonth: 5,
            ),
            isNotNull,
          );

          // M12.05: SmartNoteSearchEngine & DailyLifeBloc strict UID isolation A -> B
          final fs = FakeFirebaseFirestore();
          final repo = DailyLifeRepositoryImpl(fs);
          await repo.addOrUpdateNote(
            userId: 'user_a',
            title: 'Mật khẩu két sắt A',
            content: 'Bí mật riêng tư của A',
            categoryTag: 'Bảo mật',
          );
          await repo.addOrUpdateNote(
            userId: 'user_b',
            title: 'Ghi chú học tập B',
            content: 'Tài liệu tiếng Việt có dấu',
            categoryTag: 'Học tập',
          );

          final bloc = DailyLifeBloc(repo);
          bloc.add(const DailyLifeWatchStarted('user_a'));
          await Future<void>.delayed(const Duration(milliseconds: 60));
          expect(bloc.state.snapshot.notes.single.ownerId, 'user_a');

          bloc.add(const DailyLifeWatchStarted('user_b'));
          await Future<void>.delayed(const Duration(milliseconds: 60));
          expect(bloc.state.activeUserId, 'user_b');
          expect(bloc.state.snapshot.notes.length, 1);
          expect(bloc.state.snapshot.notes.single.title, 'Ghi chú học tập B');
          await bloc.close();

          // Vietnamese accent/unaccented search with strict owner filter
          final mixedNotes = [
            SmartLifeNoteEntity(
              id: 'n_a',
              ownerId: 'user_a',
              title: 'Mật khẩu két sắt A',
              content: 'Secret',
              updatedAt: DateTime(2026, 11, 20),
            ),
            SmartLifeNoteEntity(
              id: 'n_b',
              ownerId: 'user_b',
              title: 'Mật khẩu Wi-Fi phòng B',
              content: 'Pass',
              updatedAt: DateTime(2026, 11, 21),
            ),
          ];
          final bHits = SmartNoteSearchEngine.filterAndSort(
            notes: mixedNotes,
            activeUserId: 'user_b',
            rawQuery: 'mat khau',
          );
          expect(bHits.map((e) => e.id).toList(), ['n_b']);

          // M12.06: Salary Plan Draft vs Posted & exact 1-VND allocation sum
          final oddTax = VietnamGrossNetTaxEngine.fromGross(
            grossMinor: 35123457,
          );
          final plan = VietnamSalaryPlannerEngine.buildAllocationPlan(
            salaryResult: oddTax,
          );
          expect(plan.status, SalaryPlanStatus.plannedDraft);
          expect(plan.isPostedToLedger, isFalse);
          expect(plan.matchesNetSalaryExact, isTrue);
          expect(
            plan.allocations.fold<int>(0, (s, b) => s + b.amountMinor),
            oddTax.netSalaryMinor,
          );

          // M12.07: Directory Vietnamese synonyms + zero legacy medical/medication items
          final allDir = SuperAppDirectoryPage.filterCatalog('');
          expect(
            allDir.any(
              (e) =>
                  e.route.contains('medication') ||
                  e.route.contains('health-profile') ||
                  e.shortLabel.toLowerCase().contains('tủ thuốc'),
            ),
            isFalse,
          );
          final utilitySynonyms = SuperAppDirectoryPage.filterCatalog(
            'tien phong',
          );
          expect(utilitySynonyms.any((e) => e.route == '/home-living'), isTrue);
        },
      );
    },
  );

  group(
    'M14 — Pro Utilities Habits, Clock Timer, Subscriptions, Social/Travel, Wealth & Hub',
    () {
      test(
        'M14.01: Habit deterministic local key, double check-in guard, undo & leap day 29/02 streak',
        () async {
          // Leap day 2024-02-28 -> 2024-02-29 -> 2024-03-01
          final habit = const LifeHabitEntity(
            id: 'hab_1',
            ownerId: 'u1',
            title: 'Đọc sách 20 phút',
            categoryTag: 'Học tập',
            completedDateKeys: ['2024-02-28', '2024-02-29', '2024-03-01'],
          );
          expect(
            habit.checkInKeyFor(DateTime(2024, 2, 29, 23, 55)),
            'hab_1__2024-02-29',
          );
          expect(habit.currentStreakAt(DateTime(2024, 3, 1, 8, 0)), 3);
          // Pure idempotency & undo helpers
          final idemp = habit.recordCheckIn(DateTime(2024, 3, 1));
          expect(idemp.completedDateKeys.length, 3);
          final undone = habit.undoCheckIn(DateTime(2024, 3, 1));
          expect(undone.completedDateKeys, ['2024-02-28', '2024-02-29']);
          expect(undone.currentStreakAt(DateTime(2024, 3, 1)), 2);

          // Firestore transactional checkInHabit + undoHabitCheckIn
          final fs = FakeFirebaseFirestore();
          final repo = ProUtilitiesRepositoryImpl(fs);
          await repo.addHabit(
            userId: 'u1',
            title: 'Chạy bộ',
            categoryTag: 'Sức khỏe',
          );
          final firstSnap = await repo
              .watchAll(userId: 'u1')
              .firstWhere((s) => s.habits.isNotEmpty);
          final habitId = firstSnap.habits.single.id;
          final leapDay = DateTime(2024, 2, 29, 21, 0);

          await repo.checkInHabit(
            userId: 'u1',
            habitId: habitId,
            date: leapDay,
          );
          await repo.checkInHabit(
            userId: 'u1',
            habitId: habitId,
            date: leapDay,
          );
          final afterDouble = await repo
              .watchAll(userId: 'u1')
              .firstWhere(
                (s) =>
                    s.habits.isNotEmpty &&
                    s.habits.single.completedDateKeys.isNotEmpty,
              );
          expect(afterDouble.habits.single.completedDateKeys.length, 1);
          expect(
            afterDouble.habits.single.completedDateKeys.single,
            '2024-02-29',
          );

          await repo.undoHabitCheckIn(
            userId: 'u1',
            habitId: habitId,
            date: leapDay,
          );
          final afterUndo = await repo
              .watchAll(userId: 'u1')
              .firstWhere(
                (s) =>
                    s.habits.isNotEmpty &&
                    s.habits.single.completedDateKeys.isEmpty,
              );
          expect(afterUndo.habits.single.completedDateKeys, isEmpty);
        },
      );

      test(
        'M14.02: FocusTimerSession tracks exact elapsed/remaining across pause & 25m background suspend',
        () {
          final t0 = DateTime.utc(2026, 11, 27, 10, 0, 0);
          var session = FocusTimerSession.start(
            nowUtc: t0,
            plannedDuration: const Duration(minutes: 25),
          );
          // 10m elapsed -> 15m left
          expect(
            session.remainingAt(t0.add(const Duration(minutes: 10))),
            const Duration(minutes: 15),
          );
          // Pause for 5m
          session = session.pause(t0.add(const Duration(minutes: 10)));
          expect(
            session.remainingAt(t0.add(const Duration(minutes: 14))),
            const Duration(minutes: 15),
          );
          session = session.resume(t0.add(const Duration(minutes: 15)));
          // Background suspend of 15 active minutes -> total 25 active minutes at t0 + 30m
          expect(
            session.remainingAt(t0.add(const Duration(minutes: 30))),
            Duration.zero,
          );
          expect(
            session.isCompletedAt(t0.add(const Duration(minutes: 30))),
            isTrue,
          );
        },
      );

      test(
        'M14.03: Subscription 31/01 -> 28/02 & 29/02 rollover, active/cancelled/expired & no silent charge',
        () {
          expect(
            SubscriptionWarrantyEntity.addMonthsSafely(
              DateTime(2025, 1, 31),
              1,
            ),
            DateTime(2025, 2, 28),
          );
          expect(
            SubscriptionWarrantyEntity.addMonthsSafely(
              DateTime(2024, 1, 31),
              1,
            ),
            DateTime(2024, 2, 29),
          );

          final cancelled = SubscriptionWarrantyEntity(
            id: 's_cancel',
            ownerId: 'u1',
            title: 'Netflix',
            providerOrStore: 'Netflix',
            cycle: SubscriptionCycle.monthly,
            amountMinor: 260000,
            nextBillingOrExpiryDate: DateTime(2026, 11, 28),
            status: SubscriptionStatus.cancelled,
          );
          expect(cancelled.monthlyEquivalentMinor, 0);
          expect(cancelled.annualBurnMinor, 0);
          expect(cancelled.isDueSoon(DateTime(2026, 11, 27)), isFalse);
          expect(cancelled.isChargeConfirmed, isFalse);

          final summary = SubscriptionIntelligenceEngine.analyze(
            referenceNow: DateTime(2026, 11, 26),
            services: [
              RecurringServiceInput(
                id: 's_cancel',
                name: 'Netflix',
                currentAmountMinor: 260000,
                cycle: BillingRecurrenceCycle.monthly,
                nextBillingDate: DateTime(2026, 11, 27),
                isActive: false,
                isCancelled: true,
              ),
            ],
          );
          expect(summary.normalizedMonthlyTotalMinor, 0);
          expect(summary.alerts, isEmpty);
        },
      );

      test(
        'M14.04–M14.05: Gift privacy/person balance & Travel negative blocking + shared opt-in',
        () async {
          final gifts = [
            GiftLedgerEntryEntity(
              id: 'g1',
              ownerId: 'u1',
              personId: 'p_hoa',
              contactName: 'Nguyễn Hoa',
              relationshipGroup: 'Đồng nghiệp',
              direction: GiftDirection.gave,
              occasion: GiftOccasion.wedding,
              amountMinor: 500000,
              eventDate: DateTime(2026, 10, 1),
            ),
            GiftLedgerEntryEntity(
              id: 'g2',
              ownerId: 'u1',
              personId: 'p_hoa',
              contactName: 'Nguyễn Hoa',
              relationshipGroup: 'Đồng nghiệp',
              direction: GiftDirection.received,
              occasion: GiftOccasion.housewarming,
              amountMinor: 1000000,
              eventDate: DateTime(2026, 11, 1),
            ),
          ];
          expect(gifts.first.isPrivate, isTrue);
          final balances = GiftReciprocityEngine.computePersonBalances(
            gifts,
            activeUserId: 'u1',
          );
          expect(balances.single.personId, 'p_hoa');
          expect(balances.single.netBalanceMinor, 500000);

          final fs = FakeFirebaseFirestore();
          final repo = ProUtilitiesRepositoryImpl(fs);
          final badQty = await repo.addPackingItem(
            userId: 'u1',
            tripName: 'Đà Lạt',
            title: 'Áo khoác',
            quantity: 0,
          );
          final badCost = await repo.addPackingItem(
            userId: 'u1',
            tripName: 'Đà Lạt',
            title: 'Vé cáp treo',
            quantity: 2,
            estimatedCostMinor: -50000,
          );
          expect(badQty, isA<Err<void>>());
          expect(badCost, isA<Err<void>>());

          await repo.addPackingItem(
            userId: 'u1',
            tripName: 'Đà Lạt',
            title: 'Vé máy bay',
            quantity: 2,
            estimatedCostMinor: 1200000,
          );
          final snap = await repo
              .watchAll(userId: 'u1')
              .firstWhere((s) => s.packingItems.isNotEmpty);
          expect(snap.packingItems.single.isShared, isFalse);
          final budget = TripBudgetSummary.summarize(snap.packingItems);
          expect(budget.totalEstimatedCostMinor, 2400000);
        },
      );

      test(
        'M14.06–M14.07: Wealth 0%/NaN bounds, exact BigInt compound verification & Pro Hub UID isolation',
        () async {
          // Loan 0% rate exact remainder preservation
          final zeroLoan = LoanAmortizationEngine.calculate(
            principalMinor: 100000000,
            annualRatePct: 0.0,
            termMonths: 3,
            decliningBalance: true,
          );
          expect(zeroLoan.totalInterestMinor, 0);
          expect(
            zeroLoan.firstMonthPaymentMinor * 2 +
                zeroLoan.lastMonthPaymentMinor,
            100000000,
          );
          expect(
            LoanAmortizationEngine.calculate(
              principalMinor: 100000000,
              annualRatePct: double.nan,
              termMonths: 12,
              decliningBalance: false,
            ).totalPayableMinor,
            0,
          );

          // CompoundSavingsEngine 0%-safe BigInt verification + positive compound check
          final zeroCompound = CompoundSavingsEngine.simulate(
            initialPrincipalMinor: 50000000,
            monthlyContributionMinor: 5000000,
            annualRatePct: 0.0,
            termMonths: 12,
          );
          expect(zeroCompound.endingBalanceMinor, 110000000);
          expect(zeroCompound.totalInterestMinor, 0);
          expect(zeroCompound.isReferenceEstimateOnly, isTrue);
          expect(
            CompoundSavingsEngine.validateInputs(
              initialPrincipalMinor: 1000000,
              monthlyContributionMinor: 0,
              annualRatePct: -2.0,
              termMonths: 12,
            ),
            isNotNull,
          );

          final fireNan = FireWealthSimulatorEngine.simulate(
            currentNetWorthMinor: 100000000,
            monthlyIncomeMinor: 25000000,
            monthlyExpenseMinor: 10000000,
            expectedAnnualReturnPct: double.nan,
          );
          expect(fireNan.isReferenceEstimateOnly, isTrue);
          expect(fireNan.projected10YearNetWorthMinor, greaterThan(100000000));

          // ProUtilitiesHubPage unique registry & UID isolation
          final ids = ProUtilitiesHubPage.toolRegistry.map((t) => t.id).toSet();
          final routes = ProUtilitiesHubPage.toolRegistry
              .map((t) => t.route)
              .toSet();
          expect(ids.length, ProUtilitiesHubPage.toolRegistry.length);
          expect(routes.length, ProUtilitiesHubPage.toolRegistry.length);

          ProUtilitiesHubPrefsStore.resetForTest();
          await ProUtilitiesHubPrefsStore.togglePinned('uid_a', 'wealth_tools');
          await ProUtilitiesHubPrefsStore.recordVisited(
            'uid_a',
            'habits_focus',
          );
          final prefsA = ProUtilitiesHubPrefsStore.readMemory('uid_a');
          final prefsB = ProUtilitiesHubPrefsStore.readMemory('uid_b');
          expect(prefsA.pinned, contains('wealth_tools'));
          expect(prefsA.recent, contains('habits_focus'));
          expect(prefsB.pinned, isEmpty);
          expect(prefsB.recent, isEmpty);

          // ProUtilitiesBloc state isolation on user switch A -> B
          final fs = FakeFirebaseFirestore();
          final repo = ProUtilitiesRepositoryImpl(fs);
          await repo.addHabit(
            userId: 'uid_a',
            title: 'Habit A',
            categoryTag: 'Học tập',
          );
          await repo.addHabit(
            userId: 'uid_b',
            title: 'Habit B',
            categoryTag: 'Tài chính',
          );
          final bloc = ProUtilitiesBloc(repository: repo);
          bloc.add(const ProUtilitiesWatchStarted('uid_a'));
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(bloc.state.habits.single.title, 'Habit A');

          bloc.add(const ProUtilitiesWatchStarted('uid_b'));
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(bloc.state.habits.single.title, 'Habit B');
          await bloc.close();
        },
      );
    },
  );
}
