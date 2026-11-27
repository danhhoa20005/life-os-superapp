import 'package:equatable/equatable.dart';
import '../../../transactions/domain/entities/transaction_entities.dart';
import 'budget_entities.dart';

enum BudgetRolloverPolicy { reset, carryRemaining, capHalf }

/// Exact calendar bounds for a monthly budget period, including leap day (`29/02`).
class BudgetPeriodBounds extends Equatable {
  final String monthKey;
  final DateTime startInclusive;
  final DateTime endExclusive;
  final int daysInPeriod;

  const BudgetPeriodBounds({
    required this.monthKey,
    required this.startInclusive,
    required this.endExclusive,
    required this.daysInPeriod,
  });

  static BudgetPeriodBounds? parseMonthKey(
    String monthKey, {
    bool useUtc = false,
  }) {
    final m = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(monthKey.trim());
    if (m == null) return null;
    final year = int.tryParse(m.group(1)!);
    final month = int.tryParse(m.group(2)!);
    if (year == null || month == null || month < 1 || month > 12) return null;
    final start = useUtc
        ? DateTime.utc(year, month, 1)
        : DateTime(year, month, 1);
    final end = useUtc
        ? DateTime.utc(year, month + 1, 1)
        : DateTime(year, month + 1, 1);
    final days = end.difference(start).inDays;
    return BudgetPeriodBounds(
      monthKey:
          '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}',
      startInclusive: start,
      endExclusive: end,
      daysInPeriod: days,
    );
  }

  String nextMonthKey() {
    final nextMonth = startInclusive.month == 12 ? 1 : startInclusive.month + 1;
    final nextYear = startInclusive.month == 12
        ? startInclusive.year + 1
        : startInclusive.year;
    return '${nextYear.toString().padLeft(4, '0')}-${nextMonth.toString().padLeft(2, '0')}';
  }

  bool contains(DateTime timestamp) {
    final local = startInclusive.isUtc
        ? timestamp.toUtc()
        : timestamp.toLocal();
    return !local.isBefore(startInclusive) && local.isBefore(endExclusive);
  }

  @override
  List<Object?> get props => [
    monthKey,
    startInclusive,
    endExclusive,
    daysInPeriod,
  ];
}

class BudgetUsageSnapshot extends Equatable {
  final int confirmedSpentMinor;
  final int provisionalSpentMinor;
  final int excludedTransferMinor;
  final int excludedRejectedCount;
  final int deduplicatedTxCount;

  const BudgetUsageSnapshot({
    required this.confirmedSpentMinor,
    required this.provisionalSpentMinor,
    required this.excludedTransferMinor,
    required this.excludedRejectedCount,
    required this.deduplicatedTxCount,
  });

  @override
  List<Object?> get props => [
    confirmedSpentMinor,
    provisionalSpentMinor,
    excludedTransferMinor,
    excludedRejectedCount,
    deduplicatedTxCount,
  ];
}

class BudgetAlertDecision extends Equatable {
  final String dedupKey;
  final String budgetId;
  final String monthKey;
  final int thresholdPct;
  final int version;
  final int percentUsed;
  final bool shouldNotify;

  const BudgetAlertDecision({
    required this.dedupKey,
    required this.budgetId,
    required this.monthKey,
    required this.thresholdPct,
    required this.version,
    required this.percentUsed,
    required this.shouldNotify,
  });

  @override
  List<Object?> get props => [
    dedupKey,
    budgetId,
    monthKey,
    thresholdPct,
    version,
    percentUsed,
    shouldNotify,
  ];
}

/// Pure-Dart Budget Validation, Overspend Tracking, Alert Dedup, Rollover & Savings Guard (`M05.01–M05.05`).
abstract final class BudgetLifecycleEngine {
  static const String overallCategoryId = '__overall__';

  /// Validates budget inputs (`M05.01`): rejects non-positive limits, invalid monthKeys,
  /// and invalid alert thresholds.
  static String? validateBudgetInput({
    required String monthKey,
    required int limitMinor,
    int alertThresholdPct = 80,
    String categoryName = '',
  }) {
    if (limitMinor <= 0) {
      return 'Hạn mức ngân sách phải lớn hơn 0 ₫.';
    }
    if (BudgetPeriodBounds.parseMonthKey(monthKey) == null) {
      return 'Kỳ ngân sách phải đúng định dạng YYYY-MM.';
    }
    if (alertThresholdPct <= 0 || alertThresholdPct > 100) {
      return 'Ngưỡng cảnh báo ngân sách phải nằm trong khoảng 1%–100%.';
    }
    if (categoryName.trim().isEmpty) {
      return 'Tên danh mục ngân sách không được để trống.';
    }
    return null;
  }

  /// Computes confirmed spending for [budget] inside its period (`M05.02`).
  ///
  /// Strictly excludes `transfer`, `creditCardPayment`, `rejected`, reversed pairs,
  /// and duplicate `id`/`operationId` entries. Never clamps `percentUsed` at 100%.
  static BudgetUsageSnapshot computeUsageForBudget({
    required BudgetEntity budget,
    required List<TransactionEntity> transactions,
  }) {
    final bounds = BudgetPeriodBounds.parseMonthKey(budget.monthKey);
    final reversedTargets = <String>{
      for (final tx in transactions)
        if (tx.kind == TransactionKind.reversal &&
            tx.verification != TransactionVerification.rejected &&
            tx.reversalOfId != null &&
            tx.reversalOfId!.isNotEmpty)
          tx.reversalOfId!,
    };

    final seenKeys = <String>{};
    var confirmed = 0;
    var provisional = 0;
    var transfers = 0;
    var rejected = 0;
    var deduped = 0;

    final catIdTarget = budget.categoryId.trim();
    final catNameTarget = budget.categoryName.trim().toLowerCase();
    final isOverall = catIdTarget == overallCategoryId;

    for (final tx in transactions) {
      final opKey =
          (tx.operationId != null && tx.operationId!.trim().isNotEmpty)
          ? 'op:${tx.operationId!.trim()}'
          : 'id:${tx.id}';
      if (!seenKeys.add(opKey)) {
        deduped += 1;
        continue;
      }

      if (bounds != null &&
          !bounds.contains(tx.occurredAt) &&
          tx.monthKey != budget.monthKey) {
        continue;
      }

      if (tx.verification == TransactionVerification.rejected) {
        rejected += 1;
        continue;
      }
      if (tx.isReversed ||
          reversedTargets.contains(tx.id) ||
          tx.kind == TransactionKind.reversal) {
        continue;
      }
      if (tx.kind == TransactionKind.transfer ||
          tx.kind == TransactionKind.creditCardPayment) {
        transfers += tx.amountMinor;
        continue;
      }
      if (tx.kind != TransactionKind.expense) {
        continue;
      }

      int matchedAmount;
      if (isOverall) {
        matchedAmount = tx.amountMinor;
      } else if (tx.splitLines.isNotEmpty) {
        matchedAmount = 0;
        for (final line in tx.splitLines) {
          if (line.categoryName.trim().toLowerCase() == catNameTarget) {
            matchedAmount += line.amountMinor;
          }
        }
        if (matchedAmount == 0 &&
            catIdTarget.isNotEmpty &&
            tx.categoryId == catIdTarget) {
          matchedAmount = tx.amountMinor;
        }
      } else {
        final byId = catIdTarget.isNotEmpty && tx.categoryId == catIdTarget;
        final byName =
            catNameTarget.isNotEmpty &&
            tx.categoryName.trim().toLowerCase() == catNameTarget;
        matchedAmount = (byId || byName) ? tx.amountMinor : 0;
      }

      if (matchedAmount <= 0) continue;

      if (tx.verification == TransactionVerification.provisional ||
          tx.verification == TransactionVerification.needsReview) {
        provisional += matchedAmount;
      } else if (tx.isConfirmedInLedger) {
        confirmed += matchedAmount;
      }
    }

    return BudgetUsageSnapshot(
      confirmedSpentMinor: confirmed,
      provisionalSpentMinor: provisional,
      excludedTransferMinor: transfers,
      excludedRejectedCount: rejected,
      deduplicatedTxCount: deduped,
    );
  }

  /// Evaluates warning/overspend alerts with deterministic deduplication key
  /// `budgetId|monthKey|threshold|version` (`M05.03`).
  static BudgetAlertDecision evaluateAlert({
    required BudgetEntity budget,
    required Set<String> deliveredAlertKeys,
  }) {
    final pct = budget.percentUsed;
    final effectiveThreshold = budget.isExceeded
        ? 100
        : budget.alertThresholdPct;
    final dedupKey =
        '${budget.id}|${budget.monthKey}|$effectiveThreshold|${budget.version}';
    final crossed = budget.limitMinor > 0 && pct >= effectiveThreshold;
    final shouldNotify = crossed && !deliveredAlertKeys.contains(dedupKey);
    return BudgetAlertDecision(
      dedupKey: dedupKey,
      budgetId: budget.id,
      monthKey: budget.monthKey,
      thresholdPct: effectiveThreshold,
      version: budget.version,
      percentUsed: pct,
      shouldNotify: shouldNotify,
    );
  }

  /// Plans idempotent rollover budgets from [sourceBudgets] into [targetMonthKey]
  /// WITHOUT overwriting existing budgets or mutating closed history (`M05.03`).
  static List<BudgetEntity> planIdempotentRollover({
    required List<BudgetEntity> sourceBudgets,
    required List<BudgetEntity> existingTargetBudgets,
    required String targetMonthKey,
  }) {
    if (BudgetPeriodBounds.parseMonthKey(targetMonthKey) == null) {
      throw ArgumentError.value(
        targetMonthKey,
        'targetMonthKey',
        'Kỳ đích không hợp lệ.',
      );
    }
    final existingIds = existingTargetBudgets.map((b) => b.id).toSet();
    final existingCatIds = existingTargetBudgets
        .map((b) => b.categoryId)
        .toSet();

    final created = <BudgetEntity>[];
    for (final src in sourceBudgets) {
      if (src.monthKey == targetMonthKey) continue;
      final nextId = '${targetMonthKey}_${src.categoryId}';
      if (existingIds.contains(nextId) ||
          existingCatIds.contains(src.categoryId)) {
        continue;
      }
      final remaining = src.remainingMinor > 0 ? src.remainingMinor : 0;
      final nextLimit = switch (src.rolloverPolicy) {
        BudgetRolloverPolicy.reset => src.limitMinor,
        BudgetRolloverPolicy.carryRemaining => src.limitMinor + remaining,
        BudgetRolloverPolicy.capHalf =>
          src.limitMinor + (remaining ~/ 2).clamp(0, src.limitMinor ~/ 2),
      };
      if (nextLimit <= 0) continue;
      created.add(
        BudgetEntity(
          id: nextId,
          ownerId: src.ownerId,
          categoryId: src.categoryId,
          categoryName: src.categoryName,
          monthKey: targetMonthKey,
          limitMinor: nextLimit,
          spentMinor: 0,
          alertThresholdPct: src.alertThresholdPct,
          version: 1,
          rolloverPolicy: src.rolloverPolicy,
        ),
      );
      existingIds.add(nextId);
      existingCatIds.add(src.categoryId);
    }
    return List<BudgetEntity>.unmodifiable(created);
  }
}

/// Ensures Savings Goals & Funds do not double-count liquid wallet balances (`M05.04–M05.05`).
abstract final class SavingsGoalIntegrityGuard {
  /// Separates wallet-backed vs virtual goal reserves so net available cash
  /// never double-counts balances when users create goals without wallet deductions.
  static ({
    int totalGoalBalanceMinor,
    int walletBackedGoalMinor,
    int virtualReserveMinor,
    int unallocatedLiquidMinor,
  })
  computeGoalAllocationBreakdown({
    required int liquidWalletAssetsMinor,
    required List<FundEntity> personalFunds,
  }) {
    var totalGoal = 0;
    var walletBacked = 0;
    var virtualReserve = 0;

    for (final f in personalFunds) {
      if (f.scope != FundScope.personal || f.balanceMinor <= 0) continue;
      totalGoal += f.balanceMinor;
      final transferredFromWallet = f.recentContributions
          .where(
            (c) => c.sourceWalletId != null && c.sourceWalletId!.isNotEmpty,
          )
          .fold<int>(0, (s, c) => s + c.amountMinor);
      final backedForFund = transferredFromWallet.clamp(0, f.balanceMinor);
      walletBacked += backedForFund;
      virtualReserve += f.balanceMinor - backedForFund;
    }

    final unallocatedLiquid = (liquidWalletAssetsMinor - virtualReserve).clamp(
      0,
      liquidWalletAssetsMinor > 0 ? liquidWalletAssetsMinor : 0,
    );
    return (
      totalGoalBalanceMinor: totalGoal,
      walletBackedGoalMinor: walletBacked,
      virtualReserveMinor: virtualReserve,
      unallocatedLiquidMinor: unallocatedLiquid,
    );
  }
}
