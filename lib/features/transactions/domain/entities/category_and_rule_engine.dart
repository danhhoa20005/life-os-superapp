import 'package:equatable/equatable.dart';
import 'transaction_entities.dart';

/// User-defined merchant classification rule (`M03.05`).
class MerchantRuleEntity extends Equatable {
  final String id;
  final String ownerId;
  final String merchantKeyword;
  final String targetCategoryId;
  final String targetCategoryName;
  final TransactionKind? overrideKind;
  final bool enabled;

  const MerchantRuleEntity({
    required this.id,
    required this.ownerId,
    required this.merchantKeyword,
    required this.targetCategoryId,
    required this.targetCategoryName,
    this.overrideKind,
    this.enabled = true,
  });

  @override
  List<Object?> get props => [
    id,
    ownerId,
    merchantKeyword,
    targetCategoryId,
    targetCategoryName,
    overrideKind,
    enabled,
  ];
}

class CategoryRemapPreview extends Equatable {
  final String sourceCategoryId;
  final String sourceCategoryName;
  final String targetCategoryId;
  final String targetCategoryName;
  final int affectedTransactionCount;
  final int skippedBankVerifiedCount;
  final int affectedTotalMinor;

  const CategoryRemapPreview({
    required this.sourceCategoryId,
    required this.sourceCategoryName,
    required this.targetCategoryId,
    required this.targetCategoryName,
    required this.affectedTransactionCount,
    required this.skippedBankVerifiedCount,
    required this.affectedTotalMinor,
  });

  @override
  List<Object?> get props => [
    sourceCategoryId,
    sourceCategoryName,
    targetCategoryId,
    targetCategoryName,
    affectedTransactionCount,
    skippedBankVerifiedCount,
    affectedTotalMinor,
  ];
}

/// Pure-Dart category lifecycle & merchant rule engine (`M03.05`).
///
/// Security & provenance invariants:
/// - Renaming a category preserves its immutable [CategoryEntity.id].
/// - Default category seeding is idempotent by `(id)` or `(direction, normalizedName)`.
/// - Merchant rules NEVER overwrite `bank_verified` provenance (`TransactionVerification.verified`)
///   or mutate bank balance/amount facts.
abstract final class CategoryAndMerchantRuleEngine {
  static String normalizeName(String raw) =>
      raw.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  static bool isBankVerified(TransactionEntity tx) {
    return tx.verification == TransactionVerification.verified;
  }

  /// Renames [category] while strictly preserving `category.id`.
  static CategoryEntity renameCategory({
    required CategoryEntity category,
    required String nextName,
    List<CategoryEntity> siblings = const [],
  }) {
    final clean = nextName.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (clean.isEmpty) {
      throw ArgumentError.value(
        nextName,
        'nextName',
        'Tên danh mục không được rỗng.',
      );
    }
    final normalizedNext = normalizeName(clean);
    final dup = siblings.any(
      (s) =>
          s.id != category.id &&
          !s.isArchived &&
          s.direction == category.direction &&
          normalizeName(s.name) == normalizedNext,
    );
    if (dup) {
      throw StateError('Tên danh mục "$clean" đã tồn tại.');
    }
    return category.copyWith(name: clean);
  }

  /// Idempotently filters [defaults] to items missing from [existing].
  static List<CategoryEntity> missingDefaultCategories({
    required List<CategoryEntity> existing,
    required List<CategoryEntity> defaults,
  }) {
    final existingIds = existing.map((c) => c.id).toSet();
    final existingKeys = existing
        .map((c) => '${c.direction}|${normalizeName(c.name)}')
        .toSet();
    final toSeed = <CategoryEntity>[];
    for (final candidate in defaults) {
      final key = '${candidate.direction}|${normalizeName(candidate.name)}';
      if (existingIds.contains(candidate.id) || existingKeys.contains(key)) {
        continue;
      }
      existingIds.add(candidate.id);
      existingKeys.add(key);
      toSeed.add(candidate);
    }
    return List<CategoryEntity>.unmodifiable(toSeed);
  }

  static CategoryRemapPreview previewArchiveOrRemap({
    required CategoryEntity source,
    required CategoryEntity target,
    required List<TransactionEntity> transactions,
  }) {
    var count = 0;
    var bankVerified = 0;
    var totalMinor = 0;
    final srcNorm = normalizeName(source.name);
    for (final tx in transactions) {
      final matchesCategory =
          (tx.categoryId != null && tx.categoryId == source.id) ||
          normalizeName(tx.categoryName) == srcNorm;
      if (!matchesCategory) continue;
      count += 1;
      totalMinor += tx.amountMinor;
      if (isBankVerified(tx)) {
        bankVerified += 1;
      }
    }
    return CategoryRemapPreview(
      sourceCategoryId: source.id,
      sourceCategoryName: source.name,
      targetCategoryId: target.id,
      targetCategoryName: target.name,
      affectedTransactionCount: count,
      skippedBankVerifiedCount: bankVerified,
      affectedTotalMinor: totalMinor,
    );
  }

  /// Applies [rules] to [tx] when allowed.
  ///
  /// Provenance rule (`M03.05`): Bank-verified (`TransactionVerification.verified`)
  /// records NEVER have provenance, verification, or immutable ledger fields
  /// overwritten by merchant auto-rules.
  static TransactionEntity applyMerchantRules(
    TransactionEntity tx,
    List<MerchantRuleEntity> rules,
  ) {
    if (isBankVerified(tx)) {
      return tx;
    }
    final merchantNorm = normalizeName(tx.merchant);
    final noteNorm = normalizeName(tx.note ?? '');
    for (final rule in rules) {
      if (!rule.enabled) continue;
      final kw = normalizeName(rule.merchantKeyword);
      if (kw.isEmpty) continue;
      if (merchantNorm.contains(kw) || noteNorm.contains(kw)) {
        return TransactionEntity(
          id: tx.id,
          ownerId: tx.ownerId,
          walletId: tx.walletId,
          targetWalletId: tx.targetWalletId,
          categoryId: rule.targetCategoryId,
          categoryName: rule.targetCategoryName,
          kind: rule.overrideKind ?? tx.kind,
          direction: tx.direction,
          amountMinor: tx.amountMinor,
          currencyCode: tx.currencyCode,
          merchant: tx.merchant,
          note: tx.note,
          occurredAt: tx.occurredAt,
          monthKey: tx.monthKey,
          sourceKind: tx.sourceKind,
          verification: tx.verification,
          crossSourceFingerprint: tx.crossSourceFingerprint,
          reversalOfId: tx.reversalOfId,
          reversedById: tx.reversedById,
          isVehicleMaintenanceHint: tx.isVehicleMaintenanceHint,
          splitLines: tx.splitLines,
          balanceAfterMinor: tx.balanceAfterMinor,
          balanceType: tx.balanceType,
          ledgerApplied: tx.ledgerApplied,
          walletName: tx.walletName,
          connectionId: tx.connectionId,
          sourceProvider: tx.sourceProvider,
          externalTransactionId: tx.externalTransactionId,
          referenceCode: tx.referenceCode,
          bankCode: tx.bankCode,
          accountMasked: tx.accountMasked,
          counterpartyDisplay: tx.counterpartyDisplay,
          receivedAt: tx.receivedAt,
          reconciliationStatus: tx.reconciliationStatus,
          sourceEventKey: tx.sourceEventKey,
          operationId: tx.operationId,
          verificationStatus: tx.verificationStatus,
          observedBalanceMinor: tx.observedBalanceMinor,
          isRefund: tx.isRefund,
          isRecurringCandidate: tx.isRecurringCandidate,
          hasPendingWrites: tx.hasPendingWrites,
        );
      }
    }
    return tx;
  }
}
