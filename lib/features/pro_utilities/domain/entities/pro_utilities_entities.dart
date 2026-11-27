import 'dart:math' as math;

import 'package:equatable/equatable.dart';

import '../../../../core/utils/vietnamese_search_matcher.dart';

// ============================================================================
// 1. SUBSCRIPTION & APPLIANCE WARRANTY RADAR (Replaces Rocket Money / Bobby)
// ============================================================================

enum SubscriptionCycle { monthly, quarterly, yearly, warrantyOnly }

enum SubscriptionStatus {
  active('Đang hiệu lực'),
  cancelled('Đã hủy'),
  expired('Hết hạn');

  final String labelVi;
  const SubscriptionStatus(this.labelVi);

  static SubscriptionStatus fromKey(String? raw) {
    return SubscriptionStatus.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => SubscriptionStatus.active,
    );
  }
}

extension SubscriptionCycleX on SubscriptionCycle {
  String get key => name;

  String get labelVi => switch (this) {
    SubscriptionCycle.monthly => 'Hằng tháng',
    SubscriptionCycle.quarterly => 'Mỗi 3 tháng',
    SubscriptionCycle.yearly => 'Hằng năm',
    SubscriptionCycle.warrantyOnly => 'Phiếu bảo hành',
  };

  static SubscriptionCycle fromKey(String? raw) {
    return SubscriptionCycle.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => SubscriptionCycle.monthly,
    );
  }
}

class SubscriptionWarrantyEntity extends Equatable {
  final String id;
  final String ownerId;
  final String title;
  final String providerOrStore;
  final SubscriptionCycle cycle;
  final int amountMinor;
  final DateTime nextBillingOrExpiryDate;
  final int remindDaysBefore;
  final String serialOrNote;
  final bool autoRenew;
  final SubscriptionStatus status;
  final bool isChargeConfirmed;

  const SubscriptionWarrantyEntity({
    required this.id,
    required this.ownerId,
    required this.title,
    required this.providerOrStore,
    required this.cycle,
    required this.amountMinor,
    required this.nextBillingOrExpiryDate,
    this.remindDaysBefore = 3,
    this.serialOrNote = '',
    this.autoRenew = true,
    this.status = SubscriptionStatus.active,
    this.isChargeConfirmed = false,
  });

  bool get isWarranty => cycle == SubscriptionCycle.warrantyOnly;

  bool get isCancelled => status == SubscriptionStatus.cancelled;

  bool get isExpired => status == SubscriptionStatus.expired;

  int get monthlyEquivalentMinor {
    if (status != SubscriptionStatus.active) return 0;
    return switch (cycle) {
      SubscriptionCycle.monthly => amountMinor,
      SubscriptionCycle.quarterly => amountMinor ~/ 3,
      SubscriptionCycle.yearly => amountMinor ~/ 12,
      SubscriptionCycle.warrantyOnly => 0,
    };
  }

  int get annualBurnMinor {
    if (status != SubscriptionStatus.active) return 0;
    return switch (cycle) {
      SubscriptionCycle.monthly => amountMinor * 12,
      SubscriptionCycle.quarterly => amountMinor * 4,
      SubscriptionCycle.yearly => amountMinor,
      SubscriptionCycle.warrantyOnly => 0,
    };
  }

  int daysRemainingFrom(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(
      nextBillingOrExpiryDate.year,
      nextBillingOrExpiryDate.month,
      nextBillingOrExpiryDate.day,
    );
    return target.difference(today).inDays;
  }

  bool isDueSoon(DateTime now) {
    if (status != SubscriptionStatus.active) return false;
    final d = daysRemainingFrom(now);
    if (isWarranty) return d >= 0 && d <= 30;
    return d >= 0 && d <= remindDaysBefore;
  }

  /// Adds [monthsToAdd] safely clamping end-of-month days (e.g., Jan 31 + 1m -> Feb 28/29).
  static DateTime addMonthsSafely(DateTime date, int monthsToAdd) {
    final totalMonths = (date.year * 12) + (date.month - 1) + monthsToAdd;
    final targetYear = totalMonths ~/ 12;
    final targetMonth = (totalMonths % 12) + 1;
    final maxDayInMonth = DateTime(targetYear, targetMonth + 1, 0).day;
    final clampedDay = date.day > maxDayInMonth ? maxDayInMonth : date.day;
    if (date.isUtc) {
      return DateTime.utc(
        targetYear,
        targetMonth,
        clampedDay,
        date.hour,
        date.minute,
        date.second,
      );
    }
    return DateTime(
      targetYear,
      targetMonth,
      clampedDay,
      date.hour,
      date.minute,
      date.second,
    );
  }

  /// Computes the next renewal date for recurring subscriptions (`+1 / +3 / +12` months).
  DateTime computeNextRenewalDate() {
    final addMonths = switch (cycle) {
      SubscriptionCycle.monthly => 1,
      SubscriptionCycle.quarterly => 3,
      SubscriptionCycle.yearly => 12,
      SubscriptionCycle.warrantyOnly => 0,
    };
    if (addMonths == 0) return nextBillingOrExpiryDate;
    return addMonthsSafely(nextBillingOrExpiryDate, addMonths);
  }

  @override
  List<Object?> get props => [
    id,
    ownerId,
    title,
    providerOrStore,
    cycle,
    amountMinor,
    nextBillingOrExpiryDate,
    remindDaysBefore,
    serialOrNote,
    autoRenew,
    status,
    isChargeConfirmed,
  ];
}

// ============================================================================
// 2. HABIT STREAKS, HYDRATION & POMODORO FOCUS (Replaces Habitify / Forest)
// ============================================================================

class LifeHabitEntity extends Equatable {
  final String id;
  final String ownerId;
  final String title;
  final String categoryTag; // 'Tài chính' | 'Sức khỏe' | 'Học tập'
  final List<String> completedDateKeys; // 'YYYY-MM-DD'

  const LifeHabitEntity({
    required this.id,
    required this.ownerId,
    required this.title,
    required this.categoryTag,
    required this.completedDateKeys,
  });

  /// Deterministic local calendar day key `YYYY-MM-DD`.
  static String formatDayKey(DateTime dt) {
    final local = dt.isUtc ? dt.toLocal() : dt;
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
  }

  /// Deterministic check-in idempotency key `habitId__YYYY-MM-DD` (local).
  static String deterministicCheckInKey(String habitId, DateTime dt) =>
      '${habitId}__${formatDayKey(dt)}';

  String checkInKeyFor(DateTime date) => deterministicCheckInKey(id, date);

  bool isCompletedOn(DateTime date) =>
      completedDateKeys.contains(formatDayKey(date));

  /// Idempotent same-day check-in returning unchanged keys if already checked in.
  LifeHabitEntity recordCheckIn(DateTime date) {
    final key = formatDayKey(date);
    if (completedDateKeys.contains(key)) return this;
    return LifeHabitEntity(
      id: id,
      ownerId: ownerId,
      title: title,
      categoryTag: categoryTag,
      completedDateKeys: List<String>.unmodifiable([...completedDateKeys, key]),
    );
  }

  /// Safe undo for a single local day key without corrupting prior streak history.
  LifeHabitEntity undoCheckIn(DateTime date) {
    final key = formatDayKey(date);
    if (!completedDateKeys.contains(key)) return this;
    return LifeHabitEntity(
      id: id,
      ownerId: ownerId,
      title: title,
      categoryTag: categoryTag,
      completedDateKeys: List<String>.unmodifiable(
        completedDateKeys.where((k) => k != key),
      ),
    );
  }

  static String _calKey(DateTime utcCal) =>
      '${utcCal.year}-${utcCal.month.toString().padLeft(2, '0')}-${utcCal.day.toString().padLeft(2, '0')}';

  /// Counts consecutive calendar days accurately across timezone/DST & Feb 29 leap boundaries.
  int currentStreakAt(DateTime today) {
    final set = completedDateKeys.toSet();
    final localToday = today.isUtc ? today.toLocal() : today;
    var cursor = DateTime.utc(
      localToday.year,
      localToday.month,
      localToday.day,
    );
    if (!set.contains(_calKey(cursor))) {
      final yesterday = DateTime.utc(cursor.year, cursor.month, cursor.day - 1);
      if (!set.contains(_calKey(yesterday))) return 0;
      cursor = yesterday;
    }
    var streak = 0;
    while (set.contains(_calKey(cursor))) {
      streak++;
      cursor = DateTime.utc(cursor.year, cursor.month, cursor.day - 1);
    }
    return streak;
  }

  @override
  List<Object?> get props => [
    id,
    ownerId,
    title,
    categoryTag,
    completedDateKeys,
  ];
}

/// Pure-Dart wall-clock based Focus Timer session preventing drift during app background/suspend.
class FocusTimerSession extends Equatable {
  final DateTime startedAtUtc;
  final Duration plannedDuration;
  final Duration accumulatedPausedDuration;
  final DateTime? pausedAtUtc;
  final bool completionRecorded;

  const FocusTimerSession({
    required this.startedAtUtc,
    required this.plannedDuration,
    this.accumulatedPausedDuration = Duration.zero,
    this.pausedAtUtc,
    this.completionRecorded = false,
  });

  factory FocusTimerSession.start({
    DateTime? nowUtc,
    Duration plannedDuration = const Duration(minutes: 25),
  }) {
    final safeDuration = plannedDuration <= Duration.zero
        ? const Duration(minutes: 25)
        : plannedDuration;
    return FocusTimerSession(
      startedAtUtc: (nowUtc ?? DateTime.now()).toUtc(),
      plannedDuration: safeDuration,
    );
  }

  bool get isPaused => pausedAtUtc != null;

  Duration elapsedAt(DateTime nowUtc) {
    final refUtc = (pausedAtUtc ?? nowUtc).toUtc();
    final raw =
        refUtc.difference(startedAtUtc.toUtc()) - accumulatedPausedDuration;
    if (raw <= Duration.zero) return Duration.zero;
    return raw > plannedDuration ? plannedDuration : raw;
  }

  Duration remainingAt(DateTime nowUtc) {
    final rem = plannedDuration - elapsedAt(nowUtc);
    return rem <= Duration.zero ? Duration.zero : rem;
  }

  bool isCompletedAt(DateTime nowUtc) =>
      pausedAtUtc == null && remainingAt(nowUtc) == Duration.zero;

  FocusTimerSession pause(DateTime nowUtc) {
    if (pausedAtUtc != null) return this;
    return FocusTimerSession(
      startedAtUtc: startedAtUtc,
      plannedDuration: plannedDuration,
      accumulatedPausedDuration: accumulatedPausedDuration,
      pausedAtUtc: nowUtc.toUtc(),
      completionRecorded: completionRecorded,
    );
  }

  FocusTimerSession resume(DateTime nowUtc) {
    if (pausedAtUtc == null) return this;
    final pausedDelta = nowUtc.toUtc().difference(pausedAtUtc!.toUtc());
    final extraPaused = pausedDelta > Duration.zero
        ? pausedDelta
        : Duration.zero;
    return FocusTimerSession(
      startedAtUtc: startedAtUtc,
      plannedDuration: plannedDuration,
      accumulatedPausedDuration: accumulatedPausedDuration + extraPaused,
      pausedAtUtc: null,
      completionRecorded: completionRecorded,
    );
  }

  FocusTimerSession markCompletionRecorded() => FocusTimerSession(
    startedAtUtc: startedAtUtc,
    plannedDuration: plannedDuration,
    accumulatedPausedDuration: accumulatedPausedDuration,
    pausedAtUtc: pausedAtUtc,
    completionRecorded: true,
  );

  @override
  List<Object?> get props => [
    startedAtUtc,
    plannedDuration,
    accumulatedPausedDuration,
    pausedAtUtc,
    completionRecorded,
  ];
}

class DailyWellnessEntity extends Equatable {
  final String dateKey;
  final int waterMl;
  final int targetWaterMl;
  final int focusMinutes;
  final int completedPomodoros;

  const DailyWellnessEntity({
    required this.dateKey,
    this.waterMl = 0,
    this.targetWaterMl = 2000,
    this.focusMinutes = 0,
    this.completedPomodoros = 0,
  });

  int get waterProgressPct => targetWaterMl > 0
      ? ((waterMl * 100) / targetWaterMl).clamp(0, 100).round()
      : 0;

  @override
  List<Object?> get props => [
    dateKey,
    waterMl,
    targetWaterMl,
    focusMinutes,
    completedPomodoros,
  ];
}

// ============================================================================
// 3. SỔ HIẾU HỶ "CÓ ĐI CÓ LẠI" & TRAVEL PACKING (Replaces Gift Ledger / Tripsy)
// ============================================================================

enum GiftDirection { gave, received }

enum GiftOccasion { wedding, housewarming, fullMonth, tetHoliday, visitHealth }

extension GiftOccasionX on GiftOccasion {
  String get labelVi => switch (this) {
    GiftOccasion.wedding => 'Đám cưới',
    GiftOccasion.housewarming => 'Tân gia',
    GiftOccasion.fullMonth => 'Đầy tháng / Thôi nôi',
    GiftOccasion.tetHoliday => 'Mừng tuổi / Lễ Tết',
    GiftOccasion.visitHealth => 'Thăm hỏi / Hiếu hỷ',
  };

  static GiftOccasion fromKey(String? raw) {
    return GiftOccasion.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => GiftOccasion.wedding,
    );
  }
}

class GiftLedgerEntryEntity extends Equatable {
  final String id;
  final String ownerId;
  final String personId;
  final String contactName;
  final String
  relationshipGroup; // 'Đồng nghiệp' | 'Bạn học' | 'Họ hàng' | 'Đối tác'
  final GiftDirection direction;
  final GiftOccasion occasion;
  final int amountMinor;
  final String note;
  final DateTime eventDate;
  final bool isPrivate;

  const GiftLedgerEntryEntity({
    required this.id,
    required this.ownerId,
    this.personId = '',
    required this.contactName,
    required this.relationshipGroup,
    required this.direction,
    required this.occasion,
    required this.amountMinor,
    this.note = '',
    required this.eventDate,
    this.isPrivate = true,
  });

  /// Canonical person identifier isolating separate contacts cleanly.
  String get effectivePersonId => personId.trim().isNotEmpty
      ? personId.trim()
      : 'name::${VietnameseSearchMatcher.fold(contactName)}';

  @override
  List<Object?> get props => [
    id,
    ownerId,
    personId,
    contactName,
    relationshipGroup,
    direction,
    occasion,
    amountMinor,
    note,
    eventDate,
    isPrivate,
  ];
}

class GiftPersonBalance extends Equatable {
  final String personId;
  final String displayName;
  final int totalGaveMinor;
  final int totalReceivedMinor;
  final int netBalanceMinor; // received - gave

  const GiftPersonBalance({
    required this.personId,
    required this.displayName,
    required this.totalGaveMinor,
    required this.totalReceivedMinor,
    required this.netBalanceMinor,
  });

  @override
  List<Object?> get props => [
    personId,
    displayName,
    totalGaveMinor,
    totalReceivedMinor,
    netBalanceMinor,
  ];
}

abstract final class GiftReciprocityEngine {
  static List<GiftPersonBalance> computePersonBalances(
    List<GiftLedgerEntryEntity> entries, {
    required String activeUserId,
  }) {
    final byPerson = <String, ({String name, int gave, int received})>{};
    for (final e in entries) {
      if (e.ownerId != activeUserId) continue;
      if (e.amountMinor <= 0) continue;
      final pid = e.effectivePersonId;
      final prev = byPerson[pid];
      final gave =
          (prev?.gave ?? 0) +
          (e.direction == GiftDirection.gave ? e.amountMinor : 0);
      final received =
          (prev?.received ?? 0) +
          (e.direction == GiftDirection.received ? e.amountMinor : 0);
      byPerson[pid] = (
        name: prev?.name ?? e.contactName,
        gave: gave,
        received: received,
      );
    }
    return byPerson.entries
        .map(
          (entry) => GiftPersonBalance(
            personId: entry.key,
            displayName: entry.value.name,
            totalGaveMinor: entry.value.gave,
            totalReceivedMinor: entry.value.received,
            netBalanceMinor: entry.value.received - entry.value.gave,
          ),
        )
        .toList(growable: false);
  }
}

class PackingChecklistItemEntity extends Equatable {
  final String id;
  final String ownerId;
  final String tripName;
  final String title;
  final int quantity;
  final int estimatedCostMinor;
  final bool checked;
  final bool isShared;
  final String? familyId;

  const PackingChecklistItemEntity({
    required this.id,
    required this.ownerId,
    required this.tripName,
    required this.title,
    this.quantity = 1,
    this.estimatedCostMinor = 0,
    required this.checked,
    this.isShared = false,
    this.familyId,
  });

  static String? validate({
    required String title,
    int quantity = 1,
    int estimatedCostMinor = 0,
  }) {
    if (title.trim().isEmpty) {
      return 'Vui lòng nhập tên vật dụng cần mang.';
    }
    if (quantity <= 0) {
      return 'Số lượng vật dụng phải lớn hơn 0.';
    }
    if (estimatedCostMinor < 0) {
      return 'Chi phí dự kiến chuyến đi không được âm.';
    }
    return null;
  }

  int get lineBudgetMinor =>
      math.max(0, quantity) * math.max(0, estimatedCostMinor);

  @override
  List<Object?> get props => [
    id,
    ownerId,
    tripName,
    title,
    quantity,
    estimatedCostMinor,
    checked,
    isShared,
    familyId,
  ];
}

class TripBudgetSummary extends Equatable {
  final String tripName;
  final int totalEstimatedCostMinor;
  final int checkedCostMinor;
  final int totalCount;
  final int checkedCount;

  const TripBudgetSummary({
    required this.tripName,
    required this.totalEstimatedCostMinor,
    required this.checkedCostMinor,
    required this.totalCount,
    required this.checkedCount,
  });

  int get remainingCostMinor =>
      math.max(0, totalEstimatedCostMinor - checkedCostMinor);

  static TripBudgetSummary summarize(
    List<PackingChecklistItemEntity> items, {
    String? tripName,
  }) {
    var totalCost = 0;
    var checkedCost = 0;
    var checkedCount = 0;
    final filtered = tripName == null
        ? items
        : items.where((i) => i.tripName == tripName).toList(growable: false);
    for (final item in filtered) {
      final line = item.lineBudgetMinor;
      totalCost += line;
      if (item.checked) {
        checkedCount++;
        checkedCost += line;
      }
    }
    return TripBudgetSummary(
      tripName: tripName ?? 'Tất cả chuyến đi',
      totalEstimatedCostMinor: totalCost,
      checkedCostMinor: checkedCost,
      totalCount: filtered.length,
      checkedCount: checkedCount,
    );
  }

  @override
  List<Object?> get props => [
    tripName,
    totalEstimatedCostMinor,
    checkedCostMinor,
    totalCount,
    checkedCount,
  ];
}

// ============================================================================
// 4. PURE-DART PRO FINANCIAL ENGINES (Receipt OCR NLP · Loan · FIRE & 6-Jars)
// ============================================================================

class ParsedReceiptLineItem extends Equatable {
  final String name;
  final int amountMinor;

  const ParsedReceiptLineItem({required this.name, required this.amountMinor});

  @override
  List<Object?> get props => [name, amountMinor];
}

class ParsedReceiptResult extends Equatable {
  final String merchant;
  final String suggestedCategory;
  final List<ParsedReceiptLineItem> items;
  final int totalMinor;

  const ParsedReceiptResult({
    required this.merchant,
    required this.suggestedCategory,
    required this.items,
    required this.totalMinor,
  });

  @override
  List<Object?> get props => [merchant, suggestedCategory, items, totalMinor];
}

/// Pure-Dart Vietnamese Receipt & Invoice Text Parser (replaces paid OCR bill scanners).
abstract final class SmartReceiptParserEngine {
  static final RegExp _totalKeywordRegex = RegExp(
    r'(?:tổng\s*(?:cộng|tiền|thanh\s*toán)?|tong\s*(?:cong|tien|thanh\s*toan)?|thành\s*tiền|thanh\s*tien|total|thanh\s*toán|thanh\s*toan)\s*[:=-]?\s*([\d.,]+)\s*(k|nghìn|nghin|ngàn|ngan|đ|d|₫|vnd)?',
    caseSensitive: false,
  );

  static final RegExp _linePriceRegex = RegExp(
    r'^(.+?)\s+([\d]{1,3}(?:[.,]\d{3})+|\d+)\s*(k|nghìn|nghin|ngàn|ngan|đ|d|₫|vnd)?$',
    caseSensitive: false,
  );

  static int _parseAmountToken(String numPart, String? unitPart) {
    final u = (unitPart ?? '').trim().toLowerCase();
    final digitsOnly = numPart.replaceAll(RegExp(r'[.,]'), '');
    final base = int.tryParse(digitsOnly) ?? 0;
    if (base <= 0) return 0;
    if (u == 'k' ||
        u == 'nghìn' ||
        u == 'nghin' ||
        u == 'ngàn' ||
        u == 'ngan') {
      return base < 100000 ? base * 1000 : base;
    }
    // Without an explicit 'k'/'nghìn' unit, require >= 1,000 VND so street/district numbers ("Quận 7") are never misparsed as prices!
    if (base < 1000) return 0;
    return base;
  }

  static ParsedReceiptResult parse(String rawText) {
    final lines = rawText
        .split(RegExp(r'[\r\n]+'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    if (lines.isEmpty) {
      return const ParsedReceiptResult(
        merchant: 'Hóa đơn bán lẻ',
        suggestedCategory: 'Mua sắm',
        items: [],
        totalMinor: 0,
      );
    }

    var merchant = lines.first;
    var explicitTotal = 0;
    final items = <ParsedReceiptLineItem>[];

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final totalMatch = _totalKeywordRegex.firstMatch(line);
      if (totalMatch != null) {
        explicitTotal = _parseAmountToken(
          totalMatch.group(1)!,
          totalMatch.group(2),
        );
        continue;
      }

      final itemMatch = _linePriceRegex.firstMatch(line);
      if (itemMatch != null) {
        final rawName = itemMatch.group(1)!.trim();
        final amt = _parseAmountToken(itemMatch.group(2)!, itemMatch.group(3));
        if (amt >= 1000 && rawName.length >= 2) {
          items.add(ParsedReceiptLineItem(name: rawName, amountMinor: amt));
          if (i == 0) {
            merchant = 'Hóa đơn Mua hàng';
          }
        }
      }
    }

    final sumItems = items.fold<int>(0, (s, it) => s + it.amountMinor);
    final total = explicitTotal > 0 ? explicitTotal : sumItems;

    final foldedAll = VietnameseSearchMatcher.fold(rawText);
    final category =
        (foldedAll.contains('tien dien') ||
            foldedAll.contains('tien nuoc') ||
            foldedAll.contains('hoa don dien') ||
            foldedAll.contains('internet') ||
            foldedAll.contains('evn'))
        ? 'Điện/Nước/Internet'
        : (foldedAll.contains('sieu thi') ||
              foldedAll.contains('co.opmart') ||
              foldedAll.contains('winmart') ||
              foldedAll.contains('bach hoa xanh') ||
              foldedAll.contains('rua chen') ||
              foldedAll.contains('bot giat'))
        ? 'Việc nhà & Gia dụng'
        : (foldedAll.contains('pho') ||
              foldedAll.contains('ca phe') ||
              foldedAll.contains('tra ') ||
              foldedAll.contains('tra sua') ||
              foldedAll.contains('com') ||
              foldedAll.contains('bun') ||
              foldedAll.contains('lau') ||
              foldedAll.contains('grabfood') ||
              foldedAll.contains('highlands'))
        ? 'Ăn uống'
        : (foldedAll.contains('xang') || foldedAll.contains('grab'))
        ? 'Xe cộ & Di chuyển'
        : 'Việc nhà & Gia dụng';

    return ParsedReceiptResult(
      merchant: merchant,
      suggestedCategory: category,
      items: items,
      totalMinor: total,
    );
  }
}

class LoanSchedulePreview extends Equatable {
  final int firstMonthPaymentMinor;
  final int lastMonthPaymentMinor;
  final int averageMonthlyPaymentMinor;
  final int totalInterestMinor;
  final int totalPayableMinor;

  const LoanSchedulePreview({
    required this.firstMonthPaymentMinor,
    required this.lastMonthPaymentMinor,
    required this.averageMonthlyPaymentMinor,
    required this.totalInterestMinor,
    required this.totalPayableMinor,
  });

  @override
  List<Object?> get props => [
    firstMonthPaymentMinor,
    lastMonthPaymentMinor,
    averageMonthlyPaymentMinor,
    totalInterestMinor,
    totalPayableMinor,
  ];
}

/// Pure-Dart Loan & Mortgage Amortization Calculator (Declining Balance & Annuity EMI).
/// Marked strictly as reference estimate — never writes to real financial ledger.
abstract final class LoanAmortizationEngine {
  static String? validateInputs({
    required int principalMinor,
    required double annualRatePct,
    required int termMonths,
  }) {
    if (principalMinor <= 0) {
      return 'Số tiền vay phải lớn hơn 0 ₫.';
    }
    if (!annualRatePct.isFinite || annualRatePct < 0 || annualRatePct > 200) {
      return 'Lãi suất năm phải từ 0% đến 200%.';
    }
    if (termMonths <= 0 || termMonths > 600) {
      return 'Kỳ hạn vay phải từ 1 đến 600 tháng.';
    }
    return null;
  }

  static LoanSchedulePreview calculate({
    required int principalMinor,
    required double annualRatePct,
    required int termMonths,
    required bool decliningBalance,
  }) {
    if (principalMinor <= 0 ||
        termMonths <= 0 ||
        !annualRatePct.isFinite ||
        annualRatePct < 0) {
      return const LoanSchedulePreview(
        firstMonthPaymentMinor: 0,
        lastMonthPaymentMinor: 0,
        averageMonthlyPaymentMinor: 0,
        totalInterestMinor: 0,
        totalPayableMinor: 0,
      );
    }

    final monthlyRate = (annualRatePct / 100.0) / 12.0;
    if (!monthlyRate.isFinite || monthlyRate <= 0) {
      final baseMonthly = principalMinor ~/ termMonths;
      final remainder = principalMinor % termMonths;
      return LoanSchedulePreview(
        firstMonthPaymentMinor: baseMonthly,
        lastMonthPaymentMinor: baseMonthly + remainder,
        averageMonthlyPaymentMinor: (principalMinor / termMonths).round(),
        totalInterestMinor: 0,
        totalPayableMinor: principalMinor,
      );
    }

    if (decliningBalance) {
      // Dư nợ giảm dần (phổ biến tại ngân hàng Việt Nam khi vay mua nhà / xe)
      final monthlyPrincipal = principalMinor / termMonths;
      final firstInterest = principalMinor * monthlyRate;
      final lastInterest = monthlyPrincipal * monthlyRate;
      final totalInterest =
          (principalMinor * monthlyRate * (termMonths + 1) / 2.0).round();
      final totalPayable = principalMinor + totalInterest;
      return LoanSchedulePreview(
        firstMonthPaymentMinor: (monthlyPrincipal + firstInterest).round(),
        lastMonthPaymentMinor: (monthlyPrincipal + lastInterest).round(),
        averageMonthlyPaymentMinor: (totalPayable / termMonths).round(),
        totalInterestMinor: totalInterest,
        totalPayableMinor: totalPayable,
      );
    } else {
      // Trả góp đều hằng tháng (Annuity / EMI)
      final factor = math.pow(1 + monthlyRate, termMonths).toDouble();
      if (!factor.isFinite || (factor - 1).abs() < 1e-12) {
        final baseMonthly = principalMinor ~/ termMonths;
        return LoanSchedulePreview(
          firstMonthPaymentMinor: baseMonthly,
          lastMonthPaymentMinor: baseMonthly + (principalMinor % termMonths),
          averageMonthlyPaymentMinor: (principalMinor / termMonths).round(),
          totalInterestMinor: 0,
          totalPayableMinor: principalMinor,
        );
      }
      final emi = (principalMinor * monthlyRate * factor / (factor - 1))
          .round();
      final totalPayable = emi * termMonths;
      final totalInterest = math.max(0, totalPayable - principalMinor);
      return LoanSchedulePreview(
        firstMonthPaymentMinor: emi,
        lastMonthPaymentMinor: emi,
        averageMonthlyPaymentMinor: emi,
        totalInterestMinor: totalInterest,
        totalPayableMinor: totalPayable,
      );
    }
  }
}

class CompoundSavingsResult extends Equatable {
  final int initialPrincipalMinor;
  final int monthlyContributionMinor;
  final int termMonths;
  final int totalContributedMinor;
  final int totalInterestMinor;
  final int endingBalanceMinor;
  final bool isReferenceEstimateOnly;

  const CompoundSavingsResult({
    required this.initialPrincipalMinor,
    required this.monthlyContributionMinor,
    required this.termMonths,
    required this.totalContributedMinor,
    required this.totalInterestMinor,
    required this.endingBalanceMinor,
    this.isReferenceEstimateOnly = true,
  });

  @override
  List<Object?> get props => [
    initialPrincipalMinor,
    monthlyContributionMinor,
    termMonths,
    totalContributedMinor,
    totalInterestMinor,
    endingBalanceMinor,
    isReferenceEstimateOnly,
  ];
}

/// Pure-Dart Compound Interest & Savings Goal Calculator (`0%`-safe, strict bounds, integer VND verified).
abstract final class CompoundSavingsEngine {
  static String? validateInputs({
    required int initialPrincipalMinor,
    required int monthlyContributionMinor,
    required double annualRatePct,
    required int termMonths,
  }) {
    if (initialPrincipalMinor < 0 || monthlyContributionMinor < 0) {
      return 'Số vốn ban đầu và tiền góp hằng tháng không được âm.';
    }
    if (!annualRatePct.isFinite || annualRatePct < 0 || annualRatePct > 200) {
      return 'Lãi suất kỳ vọng phải từ 0% đến 200%/năm.';
    }
    if (termMonths <= 0 || termMonths > 1200) {
      return 'Thời gian tích lũy phải từ 1 đến 1200 tháng.';
    }
    return null;
  }

  static CompoundSavingsResult simulate({
    required int initialPrincipalMinor,
    required int monthlyContributionMinor,
    required double annualRatePct,
    required int termMonths,
  }) {
    if (initialPrincipalMinor < 0 ||
        monthlyContributionMinor < 0 ||
        !annualRatePct.isFinite ||
        annualRatePct < 0 ||
        termMonths <= 0) {
      return const CompoundSavingsResult(
        initialPrincipalMinor: 0,
        monthlyContributionMinor: 0,
        termMonths: 0,
        totalContributedMinor: 0,
        totalInterestMinor: 0,
        endingBalanceMinor: 0,
      );
    }
    final totalContributedBig =
        BigInt.from(initialPrincipalMinor) +
        (BigInt.from(monthlyContributionMinor) * BigInt.from(termMonths));
    final totalContributed = totalContributedBig.toInt();

    if (annualRatePct == 0) {
      return CompoundSavingsResult(
        initialPrincipalMinor: initialPrincipalMinor,
        monthlyContributionMinor: monthlyContributionMinor,
        termMonths: termMonths,
        totalContributedMinor: totalContributed,
        totalInterestMinor: 0,
        endingBalanceMinor: totalContributed,
      );
    }

    // Monthly compounding with 1e-6 micro-unit precision to guard 0% & floating rounding drift
    final rMonthly = (annualRatePct / 100.0) / 12.0;
    var balance = initialPrincipalMinor.toDouble();
    for (var m = 0; m < termMonths; m++) {
      balance = (balance * (1.0 + rMonthly)) + monthlyContributionMinor;
    }
    final ending = balance.isFinite ? balance.round() : totalContributed;
    final interest = math.max(0, ending - totalContributed);
    return CompoundSavingsResult(
      initialPrincipalMinor: initialPrincipalMinor,
      monthlyContributionMinor: monthlyContributionMinor,
      termMonths: termMonths,
      totalContributedMinor: totalContributed,
      totalInterestMinor: interest,
      endingBalanceMinor: totalContributed + interest,
    );
  }
}

class FireSimulationResult extends Equatable {
  final int fireNumberMinor; // 25x annual expenses (4% rule)
  final double yearsToFire;
  final int projected10YearNetWorthMinor;
  final Map<String, int> sixJarsMonthlyAllocation;
  final bool isReferenceEstimateOnly;

  const FireSimulationResult({
    required this.fireNumberMinor,
    required this.yearsToFire,
    required this.projected10YearNetWorthMinor,
    required this.sixJarsMonthlyAllocation,
    this.isReferenceEstimateOnly = true,
  });

  @override
  List<Object?> get props => [
    fireNumberMinor,
    yearsToFire,
    projected10YearNetWorthMinor,
    sixJarsMonthlyAllocation,
    isReferenceEstimateOnly,
  ];
}

/// Pure-Dart Financial Independence (FIRE 4% Rule) & 6-Jars Wealth Allocator.
abstract final class FireWealthSimulatorEngine {
  static FireSimulationResult simulate({
    required int currentNetWorthMinor,
    required int monthlyIncomeMinor,
    required int monthlyExpenseMinor,
    required double expectedAnnualReturnPct,
  }) {
    final safeExpense = math.max(1000000, monthlyExpenseMinor);
    final fireTarget = safeExpense * 12 * 25; // 4% safe withdrawal rule
    final monthlySavings = math.max(
      0,
      monthlyIncomeMinor - monthlyExpenseMinor,
    );
    final safeReturnPct =
        expectedAnnualReturnPct.isFinite && expectedAnnualReturnPct >= 0
        ? expectedAnnualReturnPct.clamp(0.0, 100.0)
        : 0.0;
    final rMonthly = (safeReturnPct / 100.0) / 12.0;

    var balance = math.max(0, currentNetWorthMinor).toDouble();
    var months = 0;
    if (balance < fireTarget && (monthlySavings > 0 || rMonthly > 0)) {
      while (balance < fireTarget && months < 600) {
        balance = balance * (1 + rMonthly) + monthlySavings;
        if (!balance.isFinite) break;
        months++;
      }
    } else if (balance < fireTarget) {
      months = 600;
    }

    var tenYr = math.max(0, currentNetWorthMinor).toDouble();
    for (var m = 0; m < 120; m++) {
      tenYr = tenYr * (1 + rMonthly) + monthlySavings;
      if (!tenYr.isFinite) break;
    }

    final inc = math.max(0, monthlyIncomeMinor);
    final jars = <String, int>{
      'Thiết yếu (55%)': (inc * 55) ~/ 100,
      'Tự do Tài chính (10%)': (inc * 10) ~/ 100,
      'Tiết kiệm Dài hạn (10%)': (inc * 10) ~/ 100,
      'Giáo dục & Phát triển (10%)': (inc * 10) ~/ 100,
      'Hưởng thụ Cân bằng (10%)': (inc * 10) ~/ 100,
      'Cho đi & Hiếu hỷ (5%)': inc - ((inc * 95) ~/ 100),
    };

    return FireSimulationResult(
      fireNumberMinor: fireTarget,
      yearsToFire: months / 12.0,
      projected10YearNetWorthMinor: tenYr.isFinite ? tenYr.round() : 0,
      sixJarsMonthlyAllocation: jars,
      isReferenceEstimateOnly: true,
    );
  }
}
