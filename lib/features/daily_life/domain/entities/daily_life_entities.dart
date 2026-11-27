import 'dart:math' as math;

import 'package:equatable/equatable.dart';
import '../../../../core/utils/vietnamese_search_matcher.dart';

// =============================================================================
// 1. HYDRATION & DAILY WATER REMINDER ENTITIES
// =============================================================================

enum HydrationActivityLevel {
  sedentary('Văn phòng', 'Ít vận động · Ngồi làm việc', 0),
  moderate('Vận động vừa', 'Đi lại nhiều · Tập nhẹ 30p', 300),
  activeHot('Tập nặng · Nóng', 'Thể thao ra mồ hôi · Trời nóng', 550);

  final String shortLabel;
  final String detailLabel;
  final int bonusWaterMl;

  const HydrationActivityLevel(
    this.shortLabel,
    this.detailLabel,
    this.bonusWaterMl,
  );

  static HydrationActivityLevel fromName(String? raw) {
    return HydrationActivityLevel.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => HydrationActivityLevel.sedentary,
    );
  }
}

class WaterIntakeLogEntry extends Equatable {
  final String id;
  final int ml;
  final String beverageLabel;
  final DateTime loggedAt;

  const WaterIntakeLogEntry({
    required this.id,
    required this.ml,
    this.beverageLabel = 'Nước lọc',
    required this.loggedAt,
  });

  String get formattedTime =>
      '${loggedAt.hour.toString().padLeft(2, '0')}:${loggedAt.minute.toString().padLeft(2, '0')}';

  Map<String, dynamic> toMap() => <String, dynamic>{
    'id': id,
    'ml': ml,
    'beverageLabel': beverageLabel,
    'loggedAt': loggedAt.toIso8601String(),
  };

  static WaterIntakeLogEntry? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final ml = (raw['ml'] as num?)?.toInt() ?? 0;
    if (ml <= 0) return null;
    final dt =
        DateTime.tryParse((raw['loggedAt'] ?? '').toString()) ?? DateTime.now();
    return WaterIntakeLogEntry(
      id: (raw['id'] ?? 'cup_${dt.millisecondsSinceEpoch}').toString(),
      ml: ml,
      beverageLabel: ((raw['beverageLabel'] ?? 'Nước lọc').toString()).trim(),
      loggedAt: dt,
    );
  }

  @override
  List<Object?> get props => [id, ml, beverageLabel, loggedAt];
}

/// Tracks daily water intake (synced with `wellness_daily/{dayKey}`) + reminder schedule.
class HydrationReminderStatusEntity extends Equatable {
  final String dayKey;
  final int waterMl;
  final int targetWaterMl;
  final int lastCupMl;
  final bool reminderEnabled;
  final int intervalMinutes;
  final int startHour;
  final int startMinute;
  final int endHour;
  final int endMinute;
  final HydrationActivityLevel activityLevel;
  final int preferredCupMl;
  final DateTime? snoozedUntil;
  final List<WaterIntakeLogEntry> todayEntries;

  const HydrationReminderStatusEntity({
    required this.dayKey,
    this.waterMl = 0,
    this.targetWaterMl = 2000,
    this.lastCupMl = 250,
    this.reminderEnabled = false,
    this.intervalMinutes = 90,
    this.startHour = 7,
    this.startMinute = 0,
    this.endHour = 21,
    this.endMinute = 0,
    this.activityLevel = HydrationActivityLevel.sedentary,
    this.preferredCupMl = 250,
    this.snoozedUntil,
    this.todayEntries = const <WaterIntakeLogEntry>[],
  });

  static const empty = HydrationReminderStatusEntity(dayKey: '');

  int get progressPct => targetWaterMl > 0
      ? ((waterMl * 100) / targetWaterMl).clamp(0, 100).round()
      : 0;

  int get remainingMl => (targetWaterMl - waterMl).clamp(0, targetWaterMl);

  bool get isGoalReached => targetWaterMl > 0 && waterMl >= targetWaterMl;

  int get recommendedCupCount =>
      preferredCupMl > 0 ? (targetWaterMl / preferredCupMl).ceil() : 8;

  String get formattedActiveWindow =>
      '${startHour.toString().padLeft(2, '0')}:${startMinute.toString().padLeft(2, '0')} – ${endHour.toString().padLeft(2, '0')}:${endMinute.toString().padLeft(2, '0')}';

  /// Generates upcoming hydration reminder timestamps within waking hours `[startHour:startMinute, endHour:endMinute]`.
  List<DateTime> upcomingScheduleAt(DateTime now, {int maxSlots = 24}) {
    if (!reminderEnabled) return const <DateTime>[];
    final safeInterval = intervalMinutes.clamp(30, 360);
    final safeStart = startHour.clamp(4, 14);
    final safeStartMin = startMinute.clamp(0, 59);
    final safeEnd = endHour.clamp((safeStart + 2).clamp(6, 23), 23);
    final safeEndMin = endMinute.clamp(0, 59);

    if (isGoalReached) {
      return <DateTime>[
        DateTime(now.year, now.month, now.day + 1, safeStart, safeStartMin),
      ];
    }

    final slots = <DateTime>[];
    final activeSnooze = (snoozedUntil != null && snoozedUntil!.isAfter(now))
        ? snoozedUntil
        : null;
    if (activeSnooze != null) {
      slots.add(activeSnooze);
    }

    var cursor = DateTime(
      now.year,
      now.month,
      now.day,
      safeStart,
      safeStartMin,
    );
    final endToday = DateTime(
      now.year,
      now.month,
      now.day,
      safeEnd,
      safeEndMin > 0 ? safeEndMin : 30,
    );

    while (!cursor.isAfter(endToday) && slots.length < maxSlots) {
      final afterCutoff = activeSnooze ?? now;
      if (cursor.isAfter(afterCutoff)) {
        slots.add(cursor);
      }
      cursor = cursor.add(Duration(minutes: safeInterval));
    }

    if (slots.isEmpty) {
      slots.add(
        DateTime(now.year, now.month, now.day + 1, safeStart, safeStartMin),
      );
    }
    return slots;
  }

  DateTime? nextReminderAt(DateTime now) {
    final list = upcomingScheduleAt(now, maxSlots: 1);
    return list.isEmpty ? null : list.first;
  }

  /// Calculates smart ml per remaining reminder today so the user finishes comfortably before bedtime.
  int suggestedMlPerSlot(DateTime now) {
    if (isGoalReached) return preferredCupMl;
    final todayRemainingSlots = upcomingScheduleAt(now, maxSlots: 24)
        .where(
          (dt) =>
              dt.year == now.year && dt.month == now.month && dt.day == now.day,
        )
        .length;
    if (todayRemainingSlots <= 0) return preferredCupMl;
    final raw = remainingMl / todayRemainingSlots;
    final rounded50 = ((raw / 50).ceil() * 50).clamp(150, 450);
    return rounded50;
  }

  @override
  List<Object?> get props => [
    dayKey,
    waterMl,
    targetWaterMl,
    lastCupMl,
    reminderEnabled,
    intervalMinutes,
    startHour,
    startMinute,
    endHour,
    endMinute,
    activityLevel,
    preferredCupMl,
    snoozedUntil,
    todayEntries,
  ];
}

// =============================================================================
// 2. FAMILY KITCHEN, SMART GROCERY BASKET & FRIDGE ANTI-WASTE ENTITIES
// =============================================================================

enum GroceryAisle {
  produce('Rau củ & Trái cây'),
  meatSeafood('Thịt cá & Trứng sữa'),
  pantry('Gạo, Gia vị & Đồ khô'),
  household('Đồ gia dụng & Vệ sinh');

  final String label;
  const GroceryAisle(this.label);

  static GroceryAisle fromName(String? raw) {
    return GroceryAisle.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => GroceryAisle.produce,
    );
  }
}

class SmartGroceryItemEntity extends Equatable {
  final String id;
  final String ownerId;
  final String name;
  final String quantityLabel;
  final double quantity;
  final GroceryAisle aisle;
  final int estimatedMinor;
  final bool isBought;
  final bool isShared;
  final String? familyId;
  final bool inFridgeStorage;
  final DateTime? expiryDate;

  const SmartGroceryItemEntity({
    required this.id,
    required this.ownerId,
    required this.name,
    required this.quantityLabel,
    this.quantity = 1.0,
    required this.aisle,
    required this.estimatedMinor,
    this.isBought = false,
    this.isShared = false,
    this.familyId,
    this.inFridgeStorage = false,
    this.expiryDate,
  });

  /// Validates and parses positive grocery quantity (`> 0`). Returns `null` if <= 0 or NaN/Infinity.
  static double? parsePositiveQuantity(
    String quantityLabel, {
    double? explicitQuantity,
  }) {
    if (explicitQuantity != null) {
      if (!explicitQuantity.isFinite || explicitQuantity <= 0) return null;
      return explicitQuantity;
    }
    final trimmed = quantityLabel.trim();
    if (trimmed.isEmpty) return null;
    final match = RegExp(r'^(-?\d+(?:[.,]\d+)?)').firstMatch(trimmed);
    if (match != null) {
      final parsed = double.tryParse(match.group(1)!.replaceAll(',', '.'));
      if (parsed == null || !parsed.isFinite || parsed <= 0) return null;
      return parsed;
    }
    return 1.0;
  }

  int? daysFreshRemaining(DateTime now) {
    if (expiryDate == null) return null;
    final today = DateTime(now.year, now.month, now.day);
    final exp = DateTime(expiryDate!.year, expiryDate!.month, expiryDate!.day);
    return exp.difference(today).inDays;
  }

  @override
  List<Object?> get props => [
    id,
    ownerId,
    name,
    quantityLabel,
    quantity,
    aisle,
    estimatedMinor,
    isBought,
    isShared,
    familyId,
    inFridgeStorage,
    expiryDate,
  ];
}

class DailyMealPlanEntity extends Equatable {
  final String dayKey;
  final String ownerId;
  final String breakfast;
  final String lunch;
  final String dinner;
  final int estimatedDailyCostMinor;
  final int estimatedKcal;

  const DailyMealPlanEntity({
    required this.dayKey,
    required this.ownerId,
    required this.breakfast,
    required this.lunch,
    required this.dinner,
    required this.estimatedDailyCostMinor,
    required this.estimatedKcal,
  });

  @override
  List<Object?> get props => [
    dayKey,
    ownerId,
    breakfast,
    lunch,
    dinner,
    estimatedDailyCostMinor,
    estimatedKcal,
  ];
}

class MealComboPreset {
  final String title;
  final String regionStyle;
  final String breakfast;
  final String lunch;
  final String dinner;
  final int estimatedCostMinor;
  final int estimatedKcal;
  final List<({String name, String qty, GroceryAisle aisle, int priceMinor})>
  ingredients;

  const MealComboPreset({
    required this.title,
    required this.regionStyle,
    required this.breakfast,
    required this.lunch,
    required this.dinner,
    required this.estimatedCostMinor,
    required this.estimatedKcal,
    required this.ingredients,
  });
}

class VietnameseMealSuggestionCatalog {
  static const List<MealComboPreset> presets = [
    MealComboPreset(
      title: 'Cơm nhà Miền Nam thanh mát',
      regionStyle: 'Đậm đà · Dễ nấu 30 phút',
      breakfast: 'Bánh mì ốp la + Cà phê sữa tươi',
      lunch: 'Cá hú kho tộ + Canh chua cá lóc + Rau muống xào tỏi',
      dinner: 'Thịt luộc cà pháo + Canh bí đỏ thịt bằm',
      estimatedCostMinor: 165000,
      estimatedKcal: 1850,
      ingredients: [
        (
          name: 'Cá lóc & cá hú tươi',
          qty: '600g',
          aisle: GroceryAisle.meatSeafood,
          priceMinor: 75000,
        ),
        (
          name: 'Bạc hà, đậu bắp, giá, thơm',
          qty: '1 set canh chua',
          aisle: GroceryAisle.produce,
          priceMinor: 25000,
        ),
        (
          name: 'Thịt ba rọi & thịt bằm',
          qty: '400g',
          aisle: GroceryAisle.meatSeafood,
          priceMinor: 50000,
        ),
        (
          name: 'Rau muống & bí đỏ hồ lô',
          qty: '1 bó + 1 trái',
          aisle: GroceryAisle.produce,
          priceMinor: 15000,
        ),
      ],
    ),
    MealComboPreset(
      title: 'Cơm nhà Miền Bắc ấm cúng',
      regionStyle: 'Chuẩn vị gia đình · Đủ chất',
      breakfast: 'Phở gà ta nấu nhanh tại nhà',
      lunch: 'Thịt rang cháy cạnh + Canh cua mồng tơi mướp + Cà muối',
      dinner: 'Đậu phụ nhồi thịt sốt cà chua + Bắp cải luộc dầm trứng',
      estimatedCostMinor: 155000,
      estimatedKcal: 1790,
      ingredients: [
        (
          name: 'Thịt nạc vai & sườn non',
          qty: '500g',
          aisle: GroceryAisle.meatSeafood,
          priceMinor: 70000,
        ),
        (
          name: 'Cua đồng xay sẵn',
          qty: '250g',
          aisle: GroceryAisle.meatSeafood,
          priceMinor: 40000,
        ),
        (
          name: 'Rau mồng tơi, mướp hương, cà chua',
          qty: '1 rổ',
          aisle: GroceryAisle.produce,
          priceMinor: 25000,
        ),
        (
          name: 'Đậu phụ mơ & trứng gà ta',
          qty: '4 bìa + 4 quả',
          aisle: GroceryAisle.meatSeafood,
          priceMinor: 20000,
        ),
      ],
    ),
    MealComboPreset(
      title: 'Thực đơn Eat Clean Giữ dáng',
      regionStyle: 'Ít dầu mỡ · Giàu Protein',
      breakfast: 'Yến mạch sữa chua Hy Lạp + Chuối & Hạt điều',
      lunch: 'Ức gà áp chảo sốt chanh dây + Khoai lang mật + Bông cải hấp',
      dinner: 'Cá hồi áp chảo + Salad bơ trứng luộc',
      estimatedCostMinor: 195000,
      estimatedKcal: 1520,
      ingredients: [
        (
          name: 'Phi lê cá hồi & ức gà tươi',
          qty: '450g',
          aisle: GroceryAisle.meatSeafood,
          priceMinor: 115000,
        ),
        (
          name: 'Bông cải xanh, xà lách Romaine, bơ sáp',
          qty: '1 túi',
          aisle: GroceryAisle.produce,
          priceMinor: 45000,
        ),
        (
          name: 'Khoai lang mật Đà Lạt',
          qty: '1kg',
          aisle: GroceryAisle.produce,
          priceMinor: 35000,
        ),
      ],
    ),
    MealComboPreset(
      title: 'Cuối tuần Sum họp Gia đình / Hội nhóm',
      regionStyle: 'Tiệc nhỏ tại gia · Tiết kiệm 50% so với hàng quán',
      breakfast: 'Bún mọc sườn non dọc mùng',
      lunch: 'Gỏi cuốn tôm thịt sốt tương đậu',
      dinner: 'Lẩu nấm bò Mỹ nhúng rau tổng hợp',
      estimatedCostMinor: 320000,
      estimatedKcal: 2150,
      ingredients: [
        (
          name: 'Ba chỉ bò Mỹ & tôm sú tươi',
          qty: '800g',
          aisle: GroceryAisle.meatSeafood,
          priceMinor: 195000,
        ),
        (
          name: 'Set nấm kim châm, đùi gà, bào ngư & rau lẩu',
          qty: '1 khay lớn',
          aisle: GroceryAisle.produce,
          priceMinor: 75000,
        ),
        (
          name: 'Bánh tráng, bún tươi & cốt lẩu',
          qty: '1 phần',
          aisle: GroceryAisle.pantry,
          priceMinor: 50000,
        ),
      ],
    ),
  ];
}

// =============================================================================
// 3. HOME LIVING, VIETNAM EVN 6-TIER ELECTRICITY & RENT/MAINTENANCE ENTITIES
// =============================================================================

class EvnTierSlice extends Equatable {
  final int tierIndex;
  final String rangeLabel;
  final int kwhUsed;
  final int unitPriceVnd;
  final int subtotalMinor;

  const EvnTierSlice({
    required this.tierIndex,
    required this.rangeLabel,
    required this.kwhUsed,
    required this.unitPriceVnd,
    required this.subtotalMinor,
  });

  @override
  List<Object?> get props => [
    tierIndex,
    rangeLabel,
    kwhUsed,
    unitPriceVnd,
    subtotalMinor,
  ];
}

class UtilityBillCalculation extends Equatable {
  final int kwhConsumed;
  final int waterM3Consumed;
  final int electricityPreVatMinor;
  final int electricityVatMinor;
  final int electricityTotalMinor;
  final int waterTotalMinor;
  final int fixedServicesMinor;
  final int grandTotalMinor;
  final int perPersonShareMinor;
  final List<EvnTierSlice> evnTiers;

  const UtilityBillCalculation({
    required this.kwhConsumed,
    required this.waterM3Consumed,
    required this.electricityPreVatMinor,
    required this.electricityVatMinor,
    required this.electricityTotalMinor,
    required this.waterTotalMinor,
    required this.fixedServicesMinor,
    required this.grandTotalMinor,
    required this.perPersonShareMinor,
    required this.evnTiers,
  });

  @override
  List<Object?> get props => [
    kwhConsumed,
    waterM3Consumed,
    electricityPreVatMinor,
    electricityVatMinor,
    electricityTotalMinor,
    waterTotalMinor,
    fixedServicesMinor,
    grandTotalMinor,
    perPersonShareMinor,
    evnTiers,
  ];
}

/// Versioned EVN Retail Residential Electricity Tariff Policy.
enum EvnTariffPolicy {
  /// Quyết định 2892/QĐ-BCT của Bộ Công Thương (hiệu lực từ 01/11/2026) — 5 bậc thang.
  qd2892Nov2026(
    code: 'QD_2892_BCT_2026_11_01',
    title: 'Biểu giá điện 5 bậc (mới nhất)',
    effectiveFromIso: '2026-11-01',
  ),

  /// Biểu giá 6 bậc trước ngày 01/11/2026 (dùng đối chiếu hóa đơn kỳ cũ).
  legacy6TierPreNov2026(
    code: 'EVN_LEGACY_6_TIER_PRE_2026_11',
    title: 'Biểu giá 6 bậc (cũ)',
    effectiveFromIso: '2024-10-11',
  );

  final String code;
  final String title;
  final String effectiveFromIso;

  const EvnTariffPolicy({
    required this.code,
    required this.title,
    required this.effectiveFromIso,
  });
}

class VietnamEvnUtilityEngine {
  /// Official 5-tier residential retail electricity tariff from 01/11/2026 (`Quyết định 2892/QĐ-BCT`).
  static const List<({int tier, String label, int capKwh, int priceVnd})>
  evn5TiersQd2892Nov2026 = [
    (tier: 1, label: 'Bậc 1 (0 – 100 kWh)', capKwh: 100, priceVnd: 1901),
    (tier: 2, label: 'Bậc 2 (101 – 200 kWh)', capKwh: 100, priceVnd: 2289),
    (tier: 3, label: 'Bậc 3 (201 – 400 kWh)', capKwh: 200, priceVnd: 2894),
    (tier: 4, label: 'Bậc 4 (401 – 700 kWh)', capKwh: 300, priceVnd: 3456),
    (tier: 5, label: 'Bậc 5 (Trên 700 kWh)', capKwh: 999999, priceVnd: 3844),
  ];

  /// Historical 6-tier residential tariff prior to 01/11/2026 for auditing older bills.
  static const List<({int tier, String label, int capKwh, int priceVnd})>
  evnLegacy6Tiers = [
    (tier: 1, label: 'Bậc 1 (0 – 50 kWh)', capKwh: 50, priceVnd: 1893),
    (tier: 2, label: 'Bậc 2 (51 – 100 kWh)', capKwh: 50, priceVnd: 1956),
    (tier: 3, label: 'Bậc 3 (101 – 200 kWh)', capKwh: 100, priceVnd: 2271),
    (tier: 4, label: 'Bậc 4 (201 – 300 kWh)', capKwh: 100, priceVnd: 2860),
    (tier: 5, label: 'Bậc 5 (301 – 400 kWh)', capKwh: 100, priceVnd: 3197),
    (tier: 6, label: 'Bậc 6 (401+ kWh)', capKwh: 999999, priceVnd: 3302),
  ];

  static int calculateTieredWaterVnd(int m3) {
    if (m3 <= 0) return 0;
    const tiers = <({int capM3, int priceVnd})>[
      (capM3: 10, priceVnd: 6800),
      (capM3: 10, priceVnd: 8000),
      (capM3: 10, priceVnd: 10200),
      (capM3: 999999, priceVnd: 16500),
    ];
    var remaining = m3;
    var total = 0;
    for (final t in tiers) {
      if (remaining <= 0) break;
      final used = remaining > t.capM3 ? t.capM3 : remaining;
      total += used * t.priceVnd;
      remaining -= used;
    }
    return total;
  }

  static ({int? usage, String? error}) _resolveMeterDelta({
    required int prevReading,
    required int currReading,
    required bool resetConfirmed,
    int? meterCapacity,
    required int maxAllowedUsage,
    required String label,
  }) {
    if (prevReading < 0 || currReading < 0) {
      return (usage: null, error: 'Chỉ số $label không được là số âm.');
    }
    if (currReading >= prevReading) {
      final delta = currReading - prevReading;
      if (delta > maxAllowedUsage) {
        return (
          usage: null,
          error: 'Sản lượng $label vượt ngưỡng hợp lệ ($maxAllowedUsage).',
        );
      }
      return (usage: delta, error: null);
    }
    if (!resetConfirmed) {
      return (
        usage: null,
        error:
            'Chỉ số $label mới ($currReading) nhỏ hơn chỉ số cũ ($prevReading). Vui lòng xác nhận quay vòng công tơ hoặc thay đồng hồ.',
      );
    }
    if (meterCapacity != null) {
      if (meterCapacity <= prevReading) {
        return (
          usage: null,
          error: 'Giới hạn đồng hồ $label phải lớn hơn chỉ số cũ.',
        );
      }
      final rolled = (meterCapacity - prevReading) + currReading;
      return (usage: rolled.clamp(0, maxAllowedUsage), error: null);
    }
    return (usage: currReading.clamp(0, maxAllowedUsage), error: null);
  }

  /// Strict validated calculation rejecting unconfirmed reverse meter readings and supporting rollover.
  static ({UtilityBillCalculation? result, String? error}) calculateValidated({
    required int prevElectricKwh,
    required int currElectricKwh,
    required int prevWaterM3,
    required int currWaterM3,
    bool electricMeterResetConfirmed = false,
    int? electricMeterCapacity,
    bool waterMeterResetConfirmed = false,
    int? waterMeterCapacity,
    bool useEvnTieredTariff = true,
    bool useWaterTieredTariff = false,
    EvnTariffPolicy policy = EvnTariffPolicy.qd2892Nov2026,
    int vatRatePercent = 8,
    int customFlatElectricVndPerKwh = 3800,
    int waterVndPerM3 = 15000,
    int internetAndManagementMinor = 220000,
    int splitMemberCount = 1,
  }) {
    if (internetAndManagementMinor < 0 ||
        waterVndPerM3 < 0 ||
        customFlatElectricVndPerKwh < 0) {
      return (
        result: null,
        error: 'Đơn giá và phí dịch vụ không được là số âm.',
      );
    }
    final elecRes = _resolveMeterDelta(
      prevReading: prevElectricKwh,
      currReading: currElectricKwh,
      resetConfirmed: electricMeterResetConfirmed,
      meterCapacity: electricMeterCapacity,
      maxAllowedUsage: 100000,
      label: 'điện (kWh)',
    );
    if (elecRes.error != null) {
      return (result: null, error: elecRes.error);
    }
    final waterRes = _resolveMeterDelta(
      prevReading: prevWaterM3,
      currReading: currWaterM3,
      resetConfirmed: waterMeterResetConfirmed,
      meterCapacity: waterMeterCapacity,
      maxAllowedUsage: 10000,
      label: 'nước (m3)',
    );
    if (waterRes.error != null) {
      return (result: null, error: waterRes.error);
    }
    return (
      result: _calculateFromUsage(
        kwh: elecRes.usage!,
        m3: waterRes.usage!,
        useEvnTieredTariff: useEvnTieredTariff,
        useWaterTieredTariff: useWaterTieredTariff,
        policy: policy,
        vatRatePercent: vatRatePercent,
        customFlatElectricVndPerKwh: customFlatElectricVndPerKwh,
        waterVndPerM3: waterVndPerM3,
        internetAndManagementMinor: internetAndManagementMinor,
        splitMemberCount: splitMemberCount,
      ),
      error: null,
    );
  }

  static UtilityBillCalculation calculate({
    required int prevElectricKwh,
    required int currElectricKwh,
    required int prevWaterM3,
    required int currWaterM3,
    bool electricMeterResetConfirmed = false,
    int? electricMeterCapacity,
    bool waterMeterResetConfirmed = false,
    int? waterMeterCapacity,
    bool useEvnTieredTariff = true,
    bool useWaterTieredTariff = false,
    EvnTariffPolicy policy = EvnTariffPolicy.qd2892Nov2026,
    int vatRatePercent = 8,
    int customFlatElectricVndPerKwh = 3800,
    int waterVndPerM3 = 15000,
    int internetAndManagementMinor = 220000,
    int splitMemberCount = 1,
  }) {
    final kwh = currElectricKwh >= prevElectricKwh
        ? (currElectricKwh - prevElectricKwh).clamp(0, 100000)
        : (electricMeterResetConfirmed
              ? (electricMeterCapacity != null &&
                        electricMeterCapacity > prevElectricKwh
                    ? ((electricMeterCapacity - prevElectricKwh) +
                              currElectricKwh)
                          .clamp(0, 100000)
                    : currElectricKwh.clamp(0, 100000))
              : 0);
    final m3 = currWaterM3 >= prevWaterM3
        ? (currWaterM3 - prevWaterM3).clamp(0, 10000)
        : (waterMeterResetConfirmed
              ? (waterMeterCapacity != null && waterMeterCapacity > prevWaterM3
                    ? ((waterMeterCapacity - prevWaterM3) + currWaterM3).clamp(
                        0,
                        10000,
                      )
                    : currWaterM3.clamp(0, 10000))
              : 0);
    return _calculateFromUsage(
      kwh: kwh,
      m3: m3,
      useEvnTieredTariff: useEvnTieredTariff,
      useWaterTieredTariff: useWaterTieredTariff,
      policy: policy,
      vatRatePercent: vatRatePercent,
      customFlatElectricVndPerKwh: customFlatElectricVndPerKwh,
      waterVndPerM3: waterVndPerM3,
      internetAndManagementMinor: internetAndManagementMinor,
      splitMemberCount: splitMemberCount,
    );
  }

  static UtilityBillCalculation _calculateFromUsage({
    required int kwh,
    required int m3,
    required bool useEvnTieredTariff,
    required bool useWaterTieredTariff,
    required EvnTariffPolicy policy,
    required int vatRatePercent,
    required int customFlatElectricVndPerKwh,
    required int waterVndPerM3,
    required int internetAndManagementMinor,
    required int splitMemberCount,
  }) {
    final safeMembers = splitMemberCount.clamp(1, 30);
    final safeVatPct = vatRatePercent.clamp(0, 20);

    final slices = <EvnTierSlice>[];
    var elecPreVat = 0;
    var elecVat = 0;

    if (useEvnTieredTariff) {
      final activeTiers = policy == EvnTariffPolicy.qd2892Nov2026
          ? evn5TiersQd2892Nov2026
          : evnLegacy6Tiers;
      var remaining = kwh;
      for (final t in activeTiers) {
        if (remaining <= 0) break;
        final usedInTier = remaining > t.capKwh ? t.capKwh : remaining;
        final sub = usedInTier * t.priceVnd;
        slices.add(
          EvnTierSlice(
            tierIndex: t.tier,
            rangeLabel: t.label,
            kwhUsed: usedInTier,
            unitPriceVnd: t.priceVnd,
            subtotalMinor: sub,
          ),
        );
        elecPreVat += sub;
        remaining -= usedInTier;
      }
      // Exact half-up integer rounding in VND without binary float rounding drift
      elecVat = (elecPreVat * safeVatPct + 50) ~/ 100;
    } else {
      elecPreVat = kwh * customFlatElectricVndPerKwh.clamp(0, 50000);
      slices.add(
        EvnTierSlice(
          tierIndex: 1,
          rangeLabel: 'Giá điện phòng trọ cố định',
          kwhUsed: kwh,
          unitPriceVnd: customFlatElectricVndPerKwh,
          subtotalMinor: elecPreVat,
        ),
      );
      elecVat = 0;
    }

    final elecTotal = elecPreVat + elecVat;
    final waterTotal = useWaterTieredTariff
        ? calculateTieredWaterVnd(m3)
        : m3 * waterVndPerM3.clamp(0, 200000);
    final fixed = internetAndManagementMinor.clamp(0, 50000000);
    final grand = elecTotal + waterTotal + fixed;
    final share = (grand + safeMembers - 1) ~/ safeMembers;

    return UtilityBillCalculation(
      kwhConsumed: kwh,
      waterM3Consumed: m3,
      electricityPreVatMinor: elecPreVat,
      electricityVatMinor: elecVat,
      electricityTotalMinor: elecTotal,
      waterTotalMinor: waterTotal,
      fixedServicesMinor: fixed,
      grandTotalMinor: grand,
      perPersonShareMinor: share,
      evnTiers: slices,
    );
  }
}

class UtilityMeterReadingEntity extends Equatable {
  final String id;
  final String ownerId;
  final String monthKey;
  final int prevElectricKwh;
  final int currElectricKwh;
  final int prevWaterM3;
  final int currWaterM3;
  final bool useEvnTieredTariff;
  final int fixedServicesMinor;
  final int totalAmountMinor;
  final bool isPaid;
  final bool electricMeterRolledOver;
  final bool waterMeterRolledOver;
  final int? actualKwhUsed;
  final int? actualWaterM3Used;
  final DateTime recordedAt;

  const UtilityMeterReadingEntity({
    required this.id,
    required this.ownerId,
    required this.monthKey,
    required this.prevElectricKwh,
    required this.currElectricKwh,
    required this.prevWaterM3,
    required this.currWaterM3,
    required this.useEvnTieredTariff,
    required this.fixedServicesMinor,
    required this.totalAmountMinor,
    this.isPaid = false,
    this.electricMeterRolledOver = false,
    this.waterMeterRolledOver = false,
    this.actualKwhUsed,
    this.actualWaterM3Used,
    required this.recordedAt,
  });

  int get kwhUsed =>
      actualKwhUsed ??
      (currElectricKwh >= prevElectricKwh
          ? (currElectricKwh - prevElectricKwh).clamp(0, 100000)
          : (electricMeterRolledOver ? currElectricKwh.clamp(0, 100000) : 0));

  int get waterM3Used =>
      actualWaterM3Used ??
      (currWaterM3 >= prevWaterM3
          ? (currWaterM3 - prevWaterM3).clamp(0, 10000)
          : (waterMeterRolledOver ? currWaterM3.clamp(0, 10000) : 0));

  @override
  List<Object?> get props => [
    id,
    ownerId,
    monthKey,
    prevElectricKwh,
    currElectricKwh,
    prevWaterM3,
    currWaterM3,
    useEvnTieredTariff,
    fixedServicesMinor,
    totalAmountMinor,
    isPaid,
    electricMeterRolledOver,
    waterMeterRolledOver,
    actualKwhUsed,
    actualWaterM3Used,
    recordedAt,
  ];
}

class HomeContractMaintenanceEntity extends Equatable {
  final String id;
  final String ownerId;
  final String homeName;
  final int monthlyRentMinor;
  final int depositMinor;
  final int paymentDayOfMonth;
  final String currencyCode;
  final bool isCurrentPeriodPaid;
  final DateTime leaseEndDate;
  final String wifiCredentials;
  final String nextApplianceMaintenanceNote;

  const HomeContractMaintenanceEntity({
    required this.id,
    required this.ownerId,
    required this.homeName,
    required this.monthlyRentMinor,
    required this.depositMinor,
    required this.paymentDayOfMonth,
    this.currencyCode = 'VND',
    this.isCurrentPeriodPaid = false,
    required this.leaseEndDate,
    this.wifiCredentials = '',
    this.nextApplianceMaintenanceNote =
        'Vệ sinh điều hòa & thay lõi lọc nước RO sau 90 ngày',
  });

  static String? validateContract({
    required String homeName,
    required int monthlyRentMinor,
    required int depositMinor,
    required int paymentDayOfMonth,
    String currencyCode = 'VND',
  }) {
    if (homeName.trim().isEmpty) {
      return 'Vui lòng nhập tên nhà / căn hộ.';
    }
    if (monthlyRentMinor < 0 || depositMinor < 0) {
      return 'Tiền thuê và tiền cọc không được là số âm.';
    }
    if (paymentDayOfMonth < 1 || paymentDayOfMonth > 31) {
      return 'Ngày đến hạn thanh toán phải từ 1 đến 31.';
    }
    if (currencyCode.trim().toUpperCase() != 'VND') {
      return 'Hiện tại hợp đồng nhà hỗ trợ đơn vị tiền tệ VND.';
    }
    return null;
  }

  /// Resolves the upcoming payment due date clamping month-end days (e.g., day 31 in Feb -> 28/29).
  DateTime nextDueDateFrom(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final safeDay = paymentDayOfMonth.clamp(1, 31);
    final daysInThisMonth = DateTime(today.year, today.month + 1, 0).day;
    final candidate = DateTime(
      today.year,
      today.month,
      math.min(safeDay, daysInThisMonth),
    );
    if (!candidate.isBefore(today)) {
      return candidate;
    }
    final nextMonthFirst = DateTime(today.year, today.month + 1, 1);
    final daysInNextMonth = DateTime(
      nextMonthFirst.year,
      nextMonthFirst.month + 1,
      0,
    ).day;
    return DateTime(
      nextMonthFirst.year,
      nextMonthFirst.month,
      math.min(safeDay, daysInNextMonth),
    );
  }

  int daysUntilLeaseExpiry(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final end = DateTime(
      leaseEndDate.year,
      leaseEndDate.month,
      leaseEndDate.day,
    );
    return end.difference(today).inDays;
  }

  @override
  List<Object?> get props => [
    id,
    ownerId,
    homeName,
    monthlyRentMinor,
    depositMinor,
    paymentDayOfMonth,
    currencyCode,
    isCurrentPeriodPaid,
    leaseEndDate,
    wifiCredentials,
    nextApplianceMaintenanceNote,
  ];
}

// =============================================================================
// 4. SMART PINNED NOTES, DAILY MOOD JOURNAL & VIETNAM GROSS-NET SALARY ENGINE
// =============================================================================

enum LifeMoodLevel {
  great('Tuyệt vời', '🌟'),
  calm('Bình yên', '🌿'),
  focused('Tập trung', '🎯'),
  tired('Hơi mệt', '🌙'),
  stressed('Áp lực', '⚡');

  final String label;
  final String emoji;
  const LifeMoodLevel(this.label, this.emoji);

  static LifeMoodLevel fromName(String? raw) {
    return LifeMoodLevel.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => LifeMoodLevel.calm,
    );
  }
}

class SmartLifeNoteEntity extends Equatable {
  final String id;
  final String ownerId;
  final String title;
  final String content;
  final String categoryTag;
  final LifeMoodLevel? mood;
  final bool isPinned;
  final DateTime updatedAt;

  const SmartLifeNoteEntity({
    required this.id,
    required this.ownerId,
    required this.title,
    required this.content,
    this.categoryTag = 'Ghi chú nhanh',
    this.mood,
    this.isPinned = false,
    required this.updatedAt,
  });

  @override
  List<Object?> get props => [
    id,
    ownerId,
    title,
    content,
    categoryTag,
    mood,
    isPinned,
    updatedAt,
  ];
}

class PitBracketBreakdown extends Equatable {
  final int level;
  final String label;
  final int ratePercent;
  final int taxableSliceMinor;
  final int taxMinor;

  const PitBracketBreakdown({
    required this.level,
    required this.label,
    required this.ratePercent,
    required this.taxableSliceMinor,
    required this.taxMinor,
  });

  @override
  List<Object?> get props => [
    level,
    label,
    ratePercent,
    taxableSliceMinor,
    taxMinor,
  ];
}

class VietnamSalaryTaxResult extends Equatable {
  final int grossSalaryMinor;
  final int bhxhMinor;
  final int bhytMinor;
  final int bhtnMinor;
  final int totalEmployeeInsuranceMinor;
  final int personalDeductionMinor;
  final int dependentDeductionMinor;
  final int taxableIncomeMinor;
  final int personalIncomeTaxMinor;
  final int netSalaryMinor;
  final int totalEmployerCostMinor;
  final List<PitBracketBreakdown> brackets;

  const VietnamSalaryTaxResult({
    required this.grossSalaryMinor,
    required this.bhxhMinor,
    required this.bhytMinor,
    required this.bhtnMinor,
    required this.totalEmployeeInsuranceMinor,
    required this.personalDeductionMinor,
    required this.dependentDeductionMinor,
    required this.taxableIncomeMinor,
    required this.personalIncomeTaxMinor,
    required this.netSalaryMinor,
    required this.totalEmployerCostMinor,
    required this.brackets,
  });

  @override
  List<Object?> get props => [
    grossSalaryMinor,
    bhxhMinor,
    bhytMinor,
    bhtnMinor,
    totalEmployeeInsuranceMinor,
    personalDeductionMinor,
    dependentDeductionMinor,
    taxableIncomeMinor,
    personalIncomeTaxMinor,
    netSalaryMinor,
    totalEmployerCostMinor,
    brackets,
  ];
}

/// Regional Minimum Wage Zones (`Nghị định 293/2025/NĐ-CP`, hiệu lực từ 01/01/2026).
enum VietnamWageRegion {
  region1(
    label: 'Vùng I (TP.HCM, Hà Nội...)',
    minWage2026Vnd: 5310000,
    minWage2025Vnd: 4960000,
  ),
  region2(
    label: 'Vùng II (Đà Nẵng, Cần Thơ...)',
    minWage2026Vnd: 4730000,
    minWage2025Vnd: 4410000,
  ),
  region3(
    label: 'Vùng III (Thành phố tỉnh)',
    minWage2026Vnd: 4140000,
    minWage2025Vnd: 3860000,
  ),
  region4(
    label: 'Vùng IV (Khu vực khác)',
    minWage2026Vnd: 3700000,
    minWage2025Vnd: 3450000,
  );

  final String label;
  final int minWage2026Vnd;
  final int minWage2025Vnd;

  const VietnamWageRegion({
    required this.label,
    required this.minWage2026Vnd,
    required this.minWage2025Vnd,
  });

  int bhtnSalaryCapForPolicy(VietnamTaxPolicy policy) {
    final base = policy == VietnamTaxPolicy.law109Year2026
        ? minWage2026Vnd
        : minWage2025Vnd;
    return base * 20;
  }
}

/// Versioned Personal Income Tax Policy (`Luật Thuế TNCN 109/2025/QH15` vs Legacy 2025).
enum VietnamTaxPolicy {
  /// Kỳ tính thuế từ 2026: Giảm trừ bản thân 15,5 triệu/tháng, NPT 6,2 triệu/tháng, Biểu thuế 5 bậc.
  law109Year2026(
    code: 'LAW_109_2025_QH15_YEAR_2026',
    title: 'Mức thuế mới 2026 (5 bậc · Giảm trừ 15,5tr)',
    personalDeductionVnd: 15500000,
    dependentDeductionVnd: 6200000,
  ),

  /// Kỳ tính thuế trước 2026: Giảm trừ bản thân 11 triệu/tháng, NPT 4,4 triệu/tháng, Biểu thuế 7 bậc.
  legacy7Bracket2025(
    code: 'PIT_LEGACY_7_BRACKET_PRE_2026',
    title: 'Mức cũ 2025 (7 bậc · Giảm trừ 11tr)',
    personalDeductionVnd: 11000000,
    dependentDeductionVnd: 4400000,
  );

  final String code;
  final String title;
  final int personalDeductionVnd;
  final int dependentDeductionVnd;

  const VietnamTaxPolicy({
    required this.code,
    required this.title,
    required this.personalDeductionVnd,
    required this.dependentDeductionVnd,
  });
}

class VietnamGrossNetTaxEngine {
  // 20x statutory base salary (2.340.000 * 20 = 46.800.000 VND) cap for BHXH/BHYT
  static const int bhxhBhytSalaryCapVnd = 46800000;

  /// Official 5-bracket progressive PIT schedule from tax year 2026 (`Luật Thuế TNCN 109/2025/QH15`).
  static const List<({int level, String label, int capVnd, int ratePct})>
  pit5Brackets2026 = [
    (level: 1, label: 'Bậc 1 (Đến 10 triệu)', capVnd: 10000000, ratePct: 5),
    (
      level: 2,
      label: 'Bậc 2 (Trên 10 – 30 triệu)',
      capVnd: 20000000,
      ratePct: 10,
    ),
    (
      level: 3,
      label: 'Bậc 3 (Trên 30 – 60 triệu)',
      capVnd: 30000000,
      ratePct: 20,
    ),
    (
      level: 4,
      label: 'Bậc 4 (Trên 60 – 100 triệu)',
      capVnd: 40000000,
      ratePct: 30,
    ),
    (
      level: 5,
      label: 'Bậc 5 (Trên 100 triệu)',
      capVnd: 999999999999,
      ratePct: 35,
    ),
  ];

  /// Legacy 7-bracket progressive PIT schedule (for historical 2025 comparison).
  static const List<({int level, String label, int capVnd, int ratePct})>
  pitLegacy7Brackets2025 = [
    (level: 1, label: 'Bậc 1 (Đến 5 triệu)', capVnd: 5000000, ratePct: 5),
    (
      level: 2,
      label: 'Bậc 2 (Trên 5 – 10 triệu)',
      capVnd: 5000000,
      ratePct: 10,
    ),
    (
      level: 3,
      label: 'Bậc 3 (Trên 10 – 18 triệu)',
      capVnd: 8000000,
      ratePct: 15,
    ),
    (
      level: 4,
      label: 'Bậc 4 (Trên 18 – 32 triệu)',
      capVnd: 14000000,
      ratePct: 20,
    ),
    (
      level: 5,
      label: 'Bậc 5 (Trên 32 – 52 triệu)',
      capVnd: 20000000,
      ratePct: 25,
    ),
    (
      level: 6,
      label: 'Bậc 6 (Trên 52 – 80 triệu)',
      capVnd: 28000000,
      ratePct: 30,
    ),
    (
      level: 7,
      label: 'Bậc 7 (Trên 80 triệu)',
      capVnd: 999999999999,
      ratePct: 35,
    ),
  ];

  static VietnamSalaryTaxResult fromGross({
    required int grossMinor,
    int dependentsCount = 0,
    VietnamTaxPolicy policy = VietnamTaxPolicy.law109Year2026,
    VietnamWageRegion region = VietnamWageRegion.region1,
  }) {
    final gross = grossMinor.clamp(0, 5000000000);
    final deps = dependentsCount.clamp(0, 20);
    final bhtnCap = region.bhtnSalaryCapForPolicy(policy);

    final bhxhBase = gross > bhxhBhytSalaryCapVnd
        ? bhxhBhytSalaryCapVnd
        : gross;
    final bhtnBase = gross > bhtnCap ? bhtnCap : gross;

    final bhxh = (bhxhBase * 0.08).round();
    final bhyt = (bhxhBase * 0.015).round();
    final bhtn = (bhtnBase * 0.01).round();
    final totalEmpIns = bhxh + bhyt + bhtn;

    final incomeBeforeTax = gross - totalEmpIns;
    final personalDeduct = policy.personalDeductionVnd;
    final depDeduct = deps * policy.dependentDeductionVnd;
    final taxable = (incomeBeforeTax - personalDeduct - depDeduct).clamp(
      0,
      5000000000,
    );

    final activeBrackets = policy == VietnamTaxPolicy.law109Year2026
        ? pit5Brackets2026
        : pitLegacy7Brackets2025;

    final breakdown = <PitBracketBreakdown>[];
    var remainingTaxable = taxable;
    var totalPit = 0;

    for (final b in activeBrackets) {
      if (remainingTaxable <= 0) break;
      final slice = remainingTaxable > b.capVnd ? b.capVnd : remainingTaxable;
      final tax = ((slice * b.ratePct) / 100).round();
      breakdown.add(
        PitBracketBreakdown(
          level: b.level,
          label: b.label,
          ratePercent: b.ratePct,
          taxableSliceMinor: slice,
          taxMinor: tax,
        ),
      );
      totalPit += tax;
      remainingTaxable -= slice;
    }

    final net = (gross - totalEmpIns - totalPit).clamp(0, 5000000000);
    final employerIns =
        (bhxhBase * 0.175).round() +
        (bhxhBase * 0.03).round() +
        (bhtnBase * 0.01).round();

    return VietnamSalaryTaxResult(
      grossSalaryMinor: gross,
      bhxhMinor: bhxh,
      bhytMinor: bhyt,
      bhtnMinor: bhtn,
      totalEmployeeInsuranceMinor: totalEmpIns,
      personalDeductionMinor: personalDeduct,
      dependentDeductionMinor: depDeduct,
      taxableIncomeMinor: taxable,
      personalIncomeTaxMinor: totalPit,
      netSalaryMinor: net,
      totalEmployerCostMinor: gross + employerIns,
      brackets: breakdown,
    );
  }

  /// Binary searches exact Gross salary needed to achieve target Net take-home salary.
  static VietnamSalaryTaxResult fromNet({
    required int targetNetMinor,
    int dependentsCount = 0,
    VietnamTaxPolicy policy = VietnamTaxPolicy.law109Year2026,
    VietnamWageRegion region = VietnamWageRegion.region1,
  }) {
    final target = targetNetMinor.clamp(0, 2000000000);
    if (target == 0) {
      return fromGross(
        grossMinor: 0,
        dependentsCount: dependentsCount,
        policy: policy,
        region: region,
      );
    }

    var low = target;
    var high = (target * 2) + 50000000;
    for (var i = 0; i < 42; i++) {
      final mid = (low + high) ~/ 2;
      final attempt = fromGross(
        grossMinor: mid,
        dependentsCount: dependentsCount,
        policy: policy,
        region: region,
      );
      if (attempt.netSalaryMinor < target) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return fromGross(
      grossMinor: low,
      dependentsCount: dependentsCount,
      policy: policy,
      region: region,
    );
  }
}

/// Strict per-UID Smart Notes search & filter engine supporting Vietnamese accent/unaccented matching.
abstract final class SmartNoteSearchEngine {
  static List<SmartLifeNoteEntity> filterAndSort({
    required List<SmartLifeNoteEntity> notes,
    required String activeUserId,
    String rawQuery = '',
  }) {
    final cleanUid = activeUserId.trim();
    if (cleanUid.isEmpty) return const [];
    final q = rawQuery.trim();
    final filtered = notes
        .where((note) {
          if (note.ownerId != cleanUid) return false;
          if (q.isEmpty) return true;
          return VietnameseSearchMatcher.matchesAny(q, [
            note.title,
            note.content,
            note.categoryTag,
            note.mood?.label,
          ]);
        })
        .toList(growable: false);
    filtered.sort((a, b) {
      if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return filtered;
  }
}

enum SalaryPlanStatus {
  plannedDraft('Lương dự kiến (Kế hoạch)'),
  postedActual('Thu nhập thực tế (Đã ghi sổ)');

  final String label;
  const SalaryPlanStatus(this.label);
}

class SalaryBucketAllocation extends Equatable {
  final String key;
  final String label;
  final int percent;
  final int amountMinor;

  const SalaryBucketAllocation({
    required this.key,
    required this.label,
    required this.percent,
    required this.amountMinor,
  });

  @override
  List<Object?> get props => [key, label, percent, amountMinor];
}

class VietnamSalaryPlanResult extends Equatable {
  final SalaryPlanStatus status;
  final bool isPostedToLedger;
  final VietnamSalaryTaxResult taxResult;
  final List<SalaryBucketAllocation> allocations;
  final int totalAllocatedMinor;

  const VietnamSalaryPlanResult({
    required this.status,
    required this.isPostedToLedger,
    required this.taxResult,
    required this.allocations,
    required this.totalAllocatedMinor,
  });

  bool get matchesNetSalaryExact =>
      totalAllocatedMinor == taxResult.netSalaryMinor;

  @override
  List<Object?> get props => [
    status,
    isPostedToLedger,
    taxResult,
    allocations,
    totalAllocatedMinor,
  ];
}

/// Pure-domain Salary Planning engine guaranteeing Draft vs Posted separation
/// and exact 1-VND fund allocation without creating phantom money or implicit ledger writes.
abstract final class VietnamSalaryPlannerEngine {
  static VietnamSalaryPlanResult buildAllocationPlan({
    required VietnamSalaryTaxResult salaryResult,
    SalaryPlanStatus status = SalaryPlanStatus.plannedDraft,
    bool isPostedToLedger = false,
    int needsPercent = 50,
    int savingsPercent = 30,
    int wantsPercent = 20,
  }) {
    if (needsPercent < 0 ||
        savingsPercent < 0 ||
        wantsPercent < 0 ||
        needsPercent + savingsPercent + wantsPercent != 100) {
      throw ArgumentError('Tổng tỷ lệ phân bổ các quỹ phải bằng đúng 100%.');
    }
    final net = math.max(0, salaryResult.netSalaryMinor);
    final rawNeeds = (net * needsPercent) ~/ 100;
    final rawSavings = (net * savingsPercent) ~/ 100;
    final rawWants = (net * wantsPercent) ~/ 100;
    final remainder = net - (rawNeeds + rawSavings + rawWants);
    // Assign rounding remainder (0..2 VND) to Savings bucket first so sum == net exactly
    final adjSavings = rawSavings + remainder;
    final allocations = <SalaryBucketAllocation>[
      SalaryBucketAllocation(
        key: 'needs',
        label: 'Chi tiêu thiết yếu',
        percent: needsPercent,
        amountMinor: rawNeeds,
      ),
      SalaryBucketAllocation(
        key: 'savings',
        label: 'Tiết kiệm & Quỹ dự phòng',
        percent: savingsPercent,
        amountMinor: adjSavings,
      ),
      SalaryBucketAllocation(
        key: 'wants',
        label: 'Linh hoạt & Hưởng thụ',
        percent: wantsPercent,
        amountMinor: rawWants,
      ),
    ];
    final sum = allocations.fold<int>(0, (acc, b) => acc + b.amountMinor);
    return VietnamSalaryPlanResult(
      status: status,
      isPostedToLedger:
          isPostedToLedger && status == SalaryPlanStatus.postedActual,
      taxResult: salaryResult,
      allocations: allocations,
      totalAllocatedMinor: sum,
    );
  }
}

// =============================================================================
// 5. UNIFIED DAILY LIFE SNAPSHOT FOR REACTIVE STREAMING
// =============================================================================

class DailyLifeSnapshot extends Equatable {
  final HydrationReminderStatusEntity hydration;
  final List<SmartGroceryItemEntity> groceryItems;
  final List<DailyMealPlanEntity> mealPlans;
  final List<UtilityMeterReadingEntity> utilityReadings;
  final List<HomeContractMaintenanceEntity> homeContracts;
  final List<SmartLifeNoteEntity> notes;

  const DailyLifeSnapshot({
    this.hydration = HydrationReminderStatusEntity.empty,
    this.groceryItems = const [],
    this.mealPlans = const [],
    this.utilityReadings = const [],
    this.homeContracts = const [],
    this.notes = const [],
  });

  static const empty = DailyLifeSnapshot();

  List<SmartGroceryItemEntity> get personalGroceries =>
      groceryItems.where((g) => !g.isShared).toList(growable: false);

  List<SmartGroceryItemEntity> get sharedGroceries =>
      groceryItems.where((g) => g.isShared).toList(growable: false);

  int get pendingGroceriesCount =>
      groceryItems.where((g) => !g.inFridgeStorage && !g.isBought).length;

  int get pendingGroceriesMinor => groceryItems
      .where((g) => !g.inFridgeStorage && !g.isBought)
      .fold<int>(0, (sum, g) => sum + g.estimatedMinor);

  int get boughtGroceriesMinor => groceryItems
      .where((g) => !g.inFridgeStorage && g.isBought)
      .fold<int>(0, (sum, g) => sum + g.estimatedMinor);

  int get fridgeItemsCount =>
      groceryItems.where((g) => g.inFridgeStorage).length;

  @override
  List<Object?> get props => [
    hydration,
    groceryItems,
    mealPlans,
    utilityReadings,
    homeContracts,
    notes,
  ];
}
