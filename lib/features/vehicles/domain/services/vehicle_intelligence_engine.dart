import 'dart:math' as math;

import 'package:equatable/equatable.dart';
import '../../../../core/utils/vietnamese_search_matcher.dart';

class FuelOrChargeLog extends Equatable {
  final String id;
  final String vehicleId;
  final int odometerKm;
  final double litersOrKwh; // Liters for ICE, kWh for EV
  final int costMinor;
  final bool isFullTank;
  final DateTime loggedAt;

  const FuelOrChargeLog({
    required this.id,
    required this.vehicleId,
    required this.odometerKm,
    required this.litersOrKwh,
    required this.costMinor,
    this.isFullTank = true,
    required this.loggedAt,
  });

  @override
  List<Object?> get props => [
    id,
    vehicleId,
    odometerKm,
    litersOrKwh,
    costMinor,
    isFullTank,
    loggedAt,
  ];
}

class VerifiedVehicleModelSpec extends Equatable {
  final String specId;
  final String brand;
  final String modelName;
  final String variant;
  final String yearRange;
  final bool isElectric;
  final bool requiresPeriodicInspection;
  final int? verifiedOilIntervalKm;
  final int? verifiedPeriodicServiceKm;
  final String sourceReference;

  const VerifiedVehicleModelSpec({
    required this.specId,
    required this.brand,
    required this.modelName,
    required this.variant,
    required this.yearRange,
    this.isElectric = false,
    this.requiresPeriodicInspection = false,
    this.verifiedOilIntervalKm,
    this.verifiedPeriodicServiceKm,
    required this.sourceReference,
  });

  @override
  List<Object?> get props => [
    specId,
    brand,
    modelName,
    variant,
    yearRange,
    isElectric,
    requiresPeriodicInspection,
    verifiedOilIntervalKm,
    verifiedPeriodicServiceKm,
    sourceReference,
  ];
}

class VehicleOwnershipAnalytics extends Equatable {
  final String vehicleId;
  final int totalFuelCostMinor;
  final int totalMaintenanceAndRepairMinor;
  final int totalInsuranceAndInspectionMinor;
  final int totalCostOfOwnershipMinor;
  final int trackedDistanceKm;
  final int? costPerKmMinor;
  final double? consumptionPer100Km; // L/100km or kWh/100km
  final String consumptionUnit;
  final bool hasOdometerAnomaly;
  final double? averageDailyKm;
  final DateTime? predictedNextOilDueDate;

  const VehicleOwnershipAnalytics({
    required this.vehicleId,
    required this.totalFuelCostMinor,
    required this.totalMaintenanceAndRepairMinor,
    required this.totalInsuranceAndInspectionMinor,
    required this.totalCostOfOwnershipMinor,
    required this.trackedDistanceKm,
    this.costPerKmMinor,
    this.consumptionPer100Km,
    this.consumptionUnit = 'L/100km',
    this.hasOdometerAnomaly = false,
    this.averageDailyKm,
    this.predictedNextOilDueDate,
  });

  @override
  List<Object?> get props => [
    vehicleId,
    totalFuelCostMinor,
    totalMaintenanceAndRepairMinor,
    totalInsuranceAndInspectionMinor,
    totalCostOfOwnershipMinor,
    trackedDistanceKm,
    costPerKmMinor,
    consumptionPer100Km,
    consumptionUnit,
    hasOdometerAnomaly,
    averageDailyKm,
    predictedNextOilDueDate,
  ];
}

/// Vehicle Intelligence, Fuel Efficiency, Cost-per-Km (`₫/km` TCO) & Verified OEM Spec Catalog (Section 25).
///
/// Strict Safety Rule:
/// - Never fabricates maintenance schedules for vehicle models missing verified OEM documentation
///   (`lookupVerifiedSpec` returns `null` when unverified so the UI prompts manual interval entry).
abstract final class VehicleIntelligenceEngine {
  static const List<VerifiedVehicleModelSpec> verifiedCatalog = [
    VerifiedVehicleModelSpec(
      specId: 'honda_vision_110_2021_2026',
      brand: 'Honda',
      modelName: 'Vision 110',
      variant: 'Tiêu chuẩn / Cao cấp / Thể thao (eSP)',
      yearRange: '2021–2026',
      verifiedOilIntervalKm: 2000,
      verifiedPeriodicServiceKm: 4000,
      sourceReference: 'Sổ bảo hành Honda Việt Nam (eSP 110cc)',
    ),
    VerifiedVehicleModelSpec(
      specId: 'honda_airblade_125_160_2020_2026',
      brand: 'Honda',
      modelName: 'Air Blade',
      variant: '125 / 160 (eSP+ 4 van)',
      yearRange: '2020–2026',
      verifiedOilIntervalKm: 2000,
      verifiedPeriodicServiceKm: 4000,
      sourceReference: 'Hướng dẫn sử dụng Honda Việt Nam (eSP+)',
    ),
    VerifiedVehicleModelSpec(
      specId: 'honda_sh_125i_160i_2020_2026',
      brand: 'Honda',
      modelName: 'SH',
      variant: '125i / 160i ABS/CBS',
      yearRange: '2020–2026',
      verifiedOilIntervalKm: 2000,
      verifiedPeriodicServiceKm: 4000,
      sourceReference: 'Hướng dẫn sử dụng Honda SH Việt Nam',
    ),
    VerifiedVehicleModelSpec(
      specId: 'yamaha_grande_hybrid_2019_2026',
      brand: 'Yamaha',
      modelName: 'Grande',
      variant: 'Blue Core Hybrid 125',
      yearRange: '2019–2026',
      verifiedOilIntervalKm: 2000,
      verifiedPeriodicServiceKm: 4000,
      sourceReference: 'Sổ bảo dưỡng Yamaha Motor Việt Nam',
    ),
    VerifiedVehicleModelSpec(
      specId: 'yamaha_exciter_155_vva_2021_2026',
      brand: 'Yamaha',
      modelName: 'Exciter 155',
      variant: 'VVA Tiêu chuẩn / GP',
      yearRange: '2021–2026',
      verifiedOilIntervalKm: 2000,
      verifiedPeriodicServiceKm: 3000,
      sourceReference: 'Tài liệu kỹ thuật Yamaha Exciter 155 VVA',
    ),
    VerifiedVehicleModelSpec(
      specId: 'vinfast_evo200_lfp_2022_2026',
      brand: 'VinFast',
      modelName: 'Evo200',
      variant: 'Tiêu chuẩn / Lite (Pin LFP)',
      yearRange: '2022–2026',
      isElectric: true,
      verifiedOilIntervalKm: null,
      verifiedPeriodicServiceKm: 5000,
      sourceReference: 'Lịch bảo dưỡng xe máy điện VinFast LFP',
    ),
    VerifiedVehicleModelSpec(
      specId: 'toyota_vios_1_5_2019_2026',
      brand: 'Toyota',
      modelName: 'Vios',
      variant: '1.5E / 1.5G CVT',
      yearRange: '2019–2026',
      requiresPeriodicInspection: true,
      verifiedOilIntervalKm: 5000,
      verifiedPeriodicServiceKm: 10000,
      sourceReference: 'Lịch bảo dưỡng định kỳ Toyota Việt Nam',
    ),
    VerifiedVehicleModelSpec(
      specId: 'vinfast_vf5_plus_2023_2026',
      brand: 'VinFast',
      modelName: 'VF 5 Plus',
      variant: 'Thuê pin / Kèm pin LFP',
      yearRange: '2023–2026',
      isElectric: true,
      requiresPeriodicInspection: true,
      verifiedOilIntervalKm: null,
      verifiedPeriodicServiceKm: 12000,
      sourceReference: 'Sổ tay chủ xe ô tô điện VinFast VF 5',
    ),
  ];

  /// Returns a verified OEM spec ONLY when brand & model match an authoritative entry;
  /// returns `null` for unknown models (never guesses intervals!).
  static VerifiedVehicleModelSpec? lookupVerifiedSpec({
    required String brand,
    required String modelName,
  }) {
    final b = brand.trim().toLowerCase();
    final m = modelName.trim().toLowerCase();
    if (b.isEmpty || m.isEmpty) return null;
    for (final spec in verifiedCatalog) {
      if (spec.brand.toLowerCase() == b &&
          (spec.modelName.toLowerCase() == m ||
              m.contains(spec.modelName.toLowerCase()))) {
        return spec;
      }
    }
    return null;
  }

  static List<VerifiedVehicleModelSpec> searchCatalog(
    String rawQuery, {
    bool? isElectric,
  }) {
    final trimmed = rawQuery.trim();
    return verifiedCatalog
        .where((spec) {
          if (isElectric != null && spec.isElectric != isElectric) {
            return false;
          }
          if (trimmed.isEmpty) return true;
          return VietnameseSearchMatcher.matchesAny(trimmed, [
            spec.brand,
            spec.modelName,
            spec.variant,
            spec.yearRange,
            spec.isElectric ? 'xe dien ev pin' : 'xe xang',
          ]);
        })
        .toList(growable: false);
  }

  static VehicleOwnershipAnalytics computeAnalytics({
    required String vehicleId,
    required List<FuelOrChargeLog> fuelLogs,
    required int maintenanceAndRepairMinor,
    required int insuranceAndInspectionMinor,
    int? nextOilDueOdoKm,
    DateTime? referenceNow,
    bool isElectric = false,
  }) {
    final unit = isElectric ? 'kWh/100km' : 'L/100km';
    final safeMaintMinor = math.max(0, maintenanceAndRepairMinor);
    final safeInsuranceMinor = math.max(0, insuranceAndInspectionMinor);

    // Filter out corrupt entries (negative ODO, NaN/Infinity/non-positive volume, negative cost)
    var hasAnomaly = false;
    final indexedLogs = <({int index, FuelOrChargeLog log})>[];
    var validFuelCostTotal = 0;

    for (var i = 0; i < fuelLogs.length; i++) {
      final entry = fuelLogs[i];
      if (entry.odometerKm < 0 ||
          !entry.litersOrKwh.isFinite ||
          entry.litersOrKwh <= 0 ||
          entry.costMinor < 0) {
        hasAnomaly = true;
        continue;
      }
      validFuelCostTotal += entry.costMinor;
      indexedLogs.add((index: i, log: entry));
    }

    // Sort strictly chronologically (preserving original order when timestamps match)
    indexedLogs.sort((a, b) {
      final cmp = a.log.loggedAt.compareTo(b.log.loggedAt);
      return cmp != 0 ? cmp : a.index.compareTo(b.index);
    });

    final sorted = indexedLogs.map((e) => e.log).toList(growable: false);
    final tco = validFuelCostTotal + safeMaintMinor + safeInsuranceMinor;

    if (sorted.length < 2) {
      return VehicleOwnershipAnalytics(
        vehicleId: vehicleId,
        totalFuelCostMinor: validFuelCostTotal,
        totalMaintenanceAndRepairMinor: safeMaintMinor,
        totalInsuranceAndInspectionMinor: safeInsuranceMinor,
        totalCostOfOwnershipMinor: tco,
        trackedDistanceKm: 0,
        consumptionUnit: unit,
        hasOdometerAnomaly: hasAnomaly,
      );
    }

    // Only compute consumption across valid consecutive FULL-FILL anchors with strictly deltaKm > 0.
    // Partial fills (`isFullTank == false`) accumulate until the next full fill.
    // Duplicate or reverse ODO entries (`deltaKm <= 0`) invalidate the broken span instead of dividing by 0.
    FuelOrChargeLog? lastFullAnchor;
    int? prevMonotonicOdo;
    double pendingPartialVolume = 0.0;
    int pendingPartialCost = 0;

    int totalValidDistanceKm = 0;
    double totalConsumedVolumeForPairs = 0.0;
    int totalFuelCostForPairs = 0;
    FuelOrChargeLog? firstPairStart;
    FuelOrChargeLog? lastPairEnd;

    for (final entry in sorted) {
      if (prevMonotonicOdo != null && entry.odometerKm <= prevMonotonicOdo) {
        // Duplicate or reversed odometer detected — mark anomaly and re-anchor safely.
        hasAnomaly = true;
        pendingPartialVolume = 0.0;
        pendingPartialCost = 0;
        lastFullAnchor = entry.isFullTank ? entry : null;
        prevMonotonicOdo = entry.odometerKm;
        continue;
      }
      prevMonotonicOdo = entry.odometerKm;

      if (lastFullAnchor == null) {
        if (entry.isFullTank) {
          lastFullAnchor = entry;
          pendingPartialVolume = 0.0;
          pendingPartialCost = 0;
        }
        continue;
      }

      if (!entry.isFullTank) {
        pendingPartialVolume += entry.litersOrKwh;
        pendingPartialCost += entry.costMinor;
        continue;
      }

      final deltaKm = entry.odometerKm - lastFullAnchor.odometerKm;
      if (deltaKm > 0) {
        totalValidDistanceKm += deltaKm;
        totalConsumedVolumeForPairs += pendingPartialVolume + entry.litersOrKwh;
        totalFuelCostForPairs += pendingPartialCost + entry.costMinor;
        firstPairStart ??= lastFullAnchor;
        lastPairEnd = entry;
      } else {
        hasAnomaly = true;
      }
      pendingPartialVolume = 0.0;
      pendingPartialCost = 0;
      lastFullAnchor = entry;
    }

    int? costPerKm;
    double? consumption100Km;
    double? dailyKm;
    DateTime? nextOilDate;

    if (totalValidDistanceKm > 0) {
      final intervalTco =
          totalFuelCostForPairs + safeMaintMinor + safeInsuranceMinor;
      costPerKm = (intervalTco / totalValidDistanceKm).round();
      if (totalConsumedVolumeForPairs > 0 &&
          totalConsumedVolumeForPairs.isFinite) {
        final rawConsumption =
            (totalConsumedVolumeForPairs * 100.0) / totalValidDistanceKm;
        if (rawConsumption.isFinite && rawConsumption > 0) {
          consumption100Km = double.parse(rawConsumption.toStringAsFixed(2));
        }
      }

      if (firstPairStart != null && lastPairEnd != null) {
        final elapsedHours = lastPairEnd.loggedAt
            .difference(firstPairStart.loggedAt)
            .inHours;
        if (elapsedHours >= 24) {
          final rawDailyKm = totalValidDistanceKm / (elapsedHours / 24.0);
          if (rawDailyKm.isFinite && rawDailyKm > 0) {
            dailyKm = rawDailyKm;
            if (nextOilDueOdoKm != null && dailyKm > 0.2) {
              final remKm = nextOilDueOdoKm - lastPairEnd.odometerKm;
              final ref = referenceNow ?? lastPairEnd.loggedAt;
              if (remKm <= 0) {
                nextOilDate = ref;
              } else {
                nextOilDate = ref.add(Duration(days: (remKm / dailyKm).ceil()));
              }
            }
          }
        }
      }
    }

    return VehicleOwnershipAnalytics(
      vehicleId: vehicleId,
      totalFuelCostMinor: validFuelCostTotal,
      totalMaintenanceAndRepairMinor: safeMaintMinor,
      totalInsuranceAndInspectionMinor: safeInsuranceMinor,
      totalCostOfOwnershipMinor: tco,
      trackedDistanceKm: totalValidDistanceKm,
      costPerKmMinor: costPerKm,
      consumptionPer100Km: consumption100Km,
      consumptionUnit: unit,
      hasOdometerAnomaly: hasAnomaly,
      averageDailyKm: dailyKm != null && dailyKm.isFinite
          ? double.parse(dailyKm.toStringAsFixed(1))
          : null,
      predictedNextOilDueDate: nextOilDate,
    );
  }
}
