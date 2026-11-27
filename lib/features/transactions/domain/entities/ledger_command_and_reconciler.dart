import 'package:equatable/equatable.dart';

import '../../../../core/error/app_exception.dart';
import '../../../../core/error/failure.dart';
import '../../../../core/utils/vnd_amount.dart';
import 'ledger_integrity_engine.dart';
import 'transaction_entities.dart';

/// Canonical command source constants for [LedgerCommand] (`X03.01`).
abstract final class LedgerCommandSources {
  static const String manual = 'manual';
  static const String manualAdjustment = 'manual_adjustment';
  static const String manualReversal = 'manual_reversal';
  static const String manualBankAdjustment = 'manual_bank_adjustment';
  static const String manualPartialRefund = 'manual_partial_refund';
  static const String provisionalApproval = 'provisional_approval';
  static const String provisionalRejection = 'provisional_rejection';
  static const String csv = 'csv';
  static const String androidNotification = 'androidNotification';
  static const String sharedBillSettlement = 'shared_bill_settlement';
  static const String bankWebhook = 'bankWebhook';
  static const String bankApi = 'bankApi';
  static const String sepayWebhook = 'sepay_webhook';
  static const String sepayApi = 'sepay_api';
  static const String openingBalance = 'opening_balance';

  static const Set<String> trustedServerBankSources = <String>{
    'bankwebhook',
    'bank_webhook',
    'bankapi',
    'bank_api',
    'sepay_webhook',
    'sepay_api',
    'sepaywebhook',
    'sepayapi',
  };

  static const Set<String> adjustmentSources = <String>{
    'manual_adjustment',
    'manual_reversal',
    'manual_bank_adjustment',
    'manual_partial_refund',
    'adjustment',
    'reversal',
  };

  static bool isTrustedServerBankSource(String source) =>
      trustedServerBankSources.contains(source.trim().toLowerCase());

  static bool isManualAdjustmentSource(String source) =>
      adjustmentSources.contains(source.trim().toLowerCase());
}

/// Trust classification distinguishing server-verified bank provenance from
/// manual/client-originated ledger commands (`X03.01`).
enum LedgerCommandTrustClass {
  trustedServerBank,
  manualAdjustment,
  userConfirmedManual,
}

/// Canonical append-only ledger leg produced by validating and decomposing
/// a [LedgerCommand] (`X03.01`).
final class CanonicalLedgerLeg extends Equatable {
  final String entryId;
  final String operationId;
  final String transactionId;
  final String walletId;
  final int deltaMinor;
  final String direction; // 'debit' | 'credit'
  final TransactionKind kind;
  final String currencyCode;
  final String source;
  final LedgerCommandTrustClass trustClassification;
  final int projectionVersion;
  final String auditId;
  final DateTime occurredAt;

  const CanonicalLedgerLeg({
    required this.entryId,
    required this.operationId,
    required this.transactionId,
    required this.walletId,
    required this.deltaMinor,
    required this.direction,
    required this.kind,
    required this.currencyCode,
    required this.source,
    required this.trustClassification,
    required this.projectionVersion,
    required this.auditId,
    required this.occurredAt,
  });

  @override
  List<Object?> get props => [
    entryId,
    operationId,
    transactionId,
    walletId,
    deltaMinor,
    direction,
    kind,
    currencyCode,
    source,
    trustClassification,
    projectionVersion,
    auditId,
    occurredAt,
  ];
}

/// Canonical pure-Dart Ledger Command (`X03.01`) unifying M03/M04/M06/M10/M13
/// mutations through an explicit, idempotent, optimistic-versioned contract.
final class LedgerCommand extends Equatable {
  final String operationId;
  final String actorId;
  final TransactionKind kind;
  final String direction; // 'debit' | 'credit'
  final String walletId;
  final String? targetWalletId;
  final int amountMinor;
  final String currencyCode;
  final int? expectedVersion;
  final String source;
  final DateTime occurredAt;
  final String? reversalOfId;
  final String? sourceEventKey;
  final String? externalTransactionId;
  final String? sourceProvider;
  final bool isProvisional;
  final bool isServerTrustedContext;
  final List<TransactionSplitLine> splitLines;

  const LedgerCommand({
    required this.operationId,
    required this.actorId,
    required this.kind,
    required this.direction,
    required this.walletId,
    this.targetWalletId,
    required this.amountMinor,
    this.currencyCode = 'VND',
    this.expectedVersion,
    this.source = LedgerCommandSources.manual,
    required this.occurredAt,
    this.reversalOfId,
    this.sourceEventKey,
    this.externalTransactionId,
    this.sourceProvider,
    this.isProvisional = false,
    this.isServerTrustedContext = false,
    this.splitLines = const [],
  });

  bool get _isTwoWalletKind =>
      kind == TransactionKind.transfer ||
      kind == TransactionKind.creditCardPayment ||
      (kind == TransactionKind.reversal &&
          targetWalletId != null &&
          targetWalletId!.trim().isNotEmpty);

  LedgerCommandTrustClass get trustClassification {
    if (LedgerCommandSources.isTrustedServerBankSource(source) &&
        isServerTrustedContext) {
      return LedgerCommandTrustClass.trustedServerBank;
    }
    if (kind == TransactionKind.reversal ||
        LedgerCommandSources.isManualAdjustmentSource(source)) {
      return LedgerCommandTrustClass.manualAdjustment;
    }
    return LedgerCommandTrustClass.userConfirmedManual;
  }

  /// Validates all structural, monetary, currency, concurrency, and provenance
  /// invariants for this command before execution or projection (`X03.01`).
  Result<void> validate() {
    if (operationId.trim().isEmpty) {
      return const Err(
        ValidationFailure(message: 'operationId không được để trống.'),
      );
    }
    if (actorId.trim().isEmpty) {
      return const Err(
        ValidationFailure(message: 'actorId không được để trống.'),
      );
    }
    if (walletId.trim().isEmpty) {
      return const Err(
        ValidationFailure(message: 'walletId nguồn không được để trống.'),
      );
    }
    if (currencyCode.trim().toUpperCase() != 'VND') {
      return Err(
        ValidationFailure(
          message:
              'Đơn vị tiền tệ không được hỗ trợ cho sổ cái VND: $currencyCode.',
        ),
      );
    }
    if (!VndAmount.isValidPositiveMinor(amountMinor)) {
      return const Err(
        ValidationFailure(
          message:
              'Số tiền lệnh sổ cái phải là số nguyên dương trong phạm vi VND an toàn.',
        ),
      );
    }
    if (expectedVersion == null || expectedVersion! < 0) {
      return const Err(
        ValidationFailure(
          message: 'expectedVersion phải là số nguyên không âm (>= 0).',
        ),
      );
    }
    if (source.trim().isEmpty) {
      return const Err(
        ValidationFailure(message: 'source/provenance không được để trống.'),
      );
    }

    final normDirection = direction.trim().toLowerCase();
    if (normDirection != 'debit' && normDirection != 'credit') {
      return Err(
        ValidationFailure(
          message: 'direction phải là "debit" hoặc "credit": $direction.',
        ),
      );
    }

    switch (kind) {
      case TransactionKind.income:
        if (normDirection != 'credit') {
          return const Err(
            ValidationFailure(
              message: 'Lệnh thu nhập (income) bắt buộc có direction="credit".',
            ),
          );
        }
        if (targetWalletId != null && targetWalletId!.trim().isNotEmpty) {
          return const Err(
            ValidationFailure(
              message: 'Lệnh thu nhập không được gắn targetWalletId.',
            ),
          );
        }
      case TransactionKind.expense:
        if (normDirection != 'debit') {
          return const Err(
            ValidationFailure(
              message: 'Lệnh chi tiêu (expense) bắt buộc có direction="debit".',
            ),
          );
        }
        if (targetWalletId != null && targetWalletId!.trim().isNotEmpty) {
          return const Err(
            ValidationFailure(
              message: 'Lệnh chi tiêu không được gắn targetWalletId.',
            ),
          );
        }
      case TransactionKind.transfer:
      case TransactionKind.creditCardPayment:
        if (normDirection != 'debit') {
          return const Err(
            ValidationFailure(
              message:
                  'Lệnh chuyển khoản/trả thẻ bắt buộc có direction="debit" cho ví nguồn.',
            ),
          );
        }
        if (targetWalletId == null || targetWalletId!.trim().isEmpty) {
          return const Err(
            ValidationFailure(
              message: 'Lệnh chuyển khoản/trả thẻ bắt buộc có targetWalletId.',
            ),
          );
        }
        if (targetWalletId!.trim() == walletId.trim()) {
          return const Err(
            ValidationFailure(
              message: 'Ví nguồn và ví đích không được trùng nhau.',
            ),
          );
        }
      case TransactionKind.reversal:
        if (reversalOfId != null && reversalOfId!.trim().isEmpty) {
          return const Err(
            ValidationFailure(
              message: 'reversalOfId nếu truyền vào không được là chuỗi rỗng.',
            ),
          );
        }
        if (targetWalletId != null &&
            targetWalletId!.trim().isNotEmpty &&
            targetWalletId!.trim() == walletId.trim()) {
          return const Err(
            ValidationFailure(
              message:
                  'Ví nguồn và ví đích của đảo chuyển khoản phải khác nhau.',
            ),
          );
        }
    }

    if (splitLines.isNotEmpty) {
      if (kind != TransactionKind.expense) {
        return const Err(
          ValidationFailure(
            message: 'Tách khoản đa danh mục chỉ áp dụng cho chi tiêu.',
          ),
        );
      }
      var splitSum = 0;
      for (final line in splitLines) {
        if (line.categoryName.trim().isEmpty || line.amountMinor <= 0) {
          return const Err(
            ValidationFailure(
              message:
                  'Mỗi dòng split phải có tên danh mục và số tiền nguyên dương.',
            ),
          );
        }
        splitSum += line.amountMinor;
      }
      if (splitSum != amountMinor) {
        return Err(
          ValidationFailure(
            message:
                'Tổng các dòng split ($splitSum) không khớp amountMinor ($amountMinor).',
          ),
        );
      }
    }

    if (LedgerCommandSources.isTrustedServerBankSource(source)) {
      if (!isServerTrustedContext) {
        return const Err(
          PermissionDeniedFailure(
            message:
                'Client không được phép tự phát hành lệnh trusted server bank.',
          ),
        );
      }
      final hasProvId =
          (sourceEventKey != null && sourceEventKey!.trim().isNotEmpty) ||
          (externalTransactionId != null &&
              externalTransactionId!.trim().isNotEmpty);
      if (!hasProvId) {
        return const Err(
          ValidationFailure(
            message:
                'Lệnh trusted server bank phải có sourceEventKey hoặc externalTransactionId.',
          ),
        );
      }
    }

    return const Success(null);
  }

  /// Decomposes a validated, non-provisional command into deterministic
  /// append-only [CanonicalLedgerLeg] entries (`X03.01`).
  ///
  /// Refuses provisional commands so provisional items can never leak into
  /// posted ledger balances.
  Result<List<CanonicalLedgerLeg>> toCanonicalLegs({
    required int nextProjectionVersion,
  }) {
    if (isProvisional) {
      return const Err(
        ValidationFailure(
          message:
              'Không được ghi trực tiếp lệnh provisional vào bút toán posted.',
        ),
      );
    }
    if (nextProjectionVersion < 1) {
      return const Err(
        ValidationFailure(
          message: 'nextProjectionVersion phải lớn hơn hoặc bằng 1.',
        ),
      );
    }
    final validation = validate();
    if (validation is Err<void>) {
      return Err(validation.failure);
    }

    final cleanOpId = operationId.trim();
    final cleanWalletId = walletId.trim();
    final normCurrency = currencyCode.trim().toUpperCase();
    final normDirection = direction.trim().toLowerCase();
    final trust = trustClassification;
    final cleanSource = source.trim();

    if (_isTwoWalletKind) {
      final cleanTargetId = targetWalletId!.trim();
      final srcDelta = normDirection == 'credit' ? amountMinor : -amountMinor;
      final dstDelta = -srcDelta;
      final srcDirection = srcDelta >= 0 ? 'credit' : 'debit';
      final dstDirection = dstDelta >= 0 ? 'credit' : 'debit';

      return Success(
        List<CanonicalLedgerLeg>.unmodifiable([
          CanonicalLedgerLeg(
            entryId: 'leg_${cleanOpId}_src',
            operationId: cleanOpId,
            transactionId: cleanOpId,
            walletId: cleanWalletId,
            deltaMinor: srcDelta,
            direction: srcDirection,
            kind: kind,
            currencyCode: normCurrency,
            source: cleanSource,
            trustClassification: trust,
            projectionVersion: nextProjectionVersion,
            auditId: 'aud_${cleanOpId}_src',
            occurredAt: occurredAt,
          ),
          CanonicalLedgerLeg(
            entryId: 'leg_${cleanOpId}_dst',
            operationId: cleanOpId,
            transactionId: cleanOpId,
            walletId: cleanTargetId,
            deltaMinor: dstDelta,
            direction: dstDirection,
            kind: kind,
            currencyCode: normCurrency,
            source: cleanSource,
            trustClassification: trust,
            projectionVersion: nextProjectionVersion,
            auditId: 'aud_${cleanOpId}_dst',
            occurredAt: occurredAt,
          ),
        ]),
      );
    }

    final delta = normDirection == 'credit' ? amountMinor : -amountMinor;
    return Success(
      List<CanonicalLedgerLeg>.unmodifiable([
        CanonicalLedgerLeg(
          entryId: 'leg_${cleanOpId}_0',
          operationId: cleanOpId,
          transactionId: cleanOpId,
          walletId: cleanWalletId,
          deltaMinor: delta,
          direction: normDirection,
          kind: kind,
          currencyCode: normCurrency,
          source: cleanSource,
          trustClassification: trust,
          projectionVersion: nextProjectionVersion,
          auditId: 'aud_$cleanOpId',
          occurredAt: occurredAt,
        ),
      ]),
    );
  }

  @override
  List<Object?> get props => [
    operationId,
    actorId,
    kind,
    direction,
    walletId,
    targetWalletId,
    amountMinor,
    currencyCode,
    expectedVersion,
    source,
    occurredAt,
    reversalOfId,
    sourceEventKey,
    externalTransactionId,
    sourceProvider,
    isProvisional,
    isServerTrustedContext,
    splitLines,
  ];
}

/// Wallet balance discrepancy found during independent reconciliation (`X03.03`).
final class WalletBalanceDrift extends Equatable {
  final String walletId;
  final String walletName;
  final int openingBalanceMinor;
  final int computedDeltaMinor;
  final int expectedBalanceMinor;
  final int actualBalanceMinor;
  final int driftMinor;
  final String reason;

  const WalletBalanceDrift({
    required this.walletId,
    required this.walletName,
    required this.openingBalanceMinor,
    required this.computedDeltaMinor,
    required this.expectedBalanceMinor,
    required this.actualBalanceMinor,
    required this.driftMinor,
    required this.reason,
  });

  @override
  List<Object?> get props => [
    walletId,
    walletName,
    openingBalanceMinor,
    computedDeltaMinor,
    expectedBalanceMinor,
    actualBalanceMinor,
    driftMinor,
    reason,
  ];
}

/// Per-wallet summary produced by [LedgerReconciler.reconcile].
final class WalletReconciliationSummary extends Equatable {
  final String walletId;
  final String walletName;
  final int openingBalanceMinor;
  final int postedDeltaMinor;
  final int expectedBalanceMinor;
  final int actualBalanceMinor;
  final int driftMinor;
  final int postedTransactionCount;

  const WalletReconciliationSummary({
    required this.walletId,
    required this.walletName,
    required this.openingBalanceMinor,
    required this.postedDeltaMinor,
    required this.expectedBalanceMinor,
    required this.actualBalanceMinor,
    required this.driftMinor,
    required this.postedTransactionCount,
  });

  bool get isBalanced => driftMinor == 0;

  @override
  List<Object?> get props => [
    walletId,
    walletName,
    openingBalanceMinor,
    postedDeltaMinor,
    expectedBalanceMinor,
    actualBalanceMinor,
    driftMinor,
    postedTransactionCount,
  ];
}

enum LedgerReconciliationIssueType {
  balanceDrift,
  orphanWalletRef,
  missingAudit,
  auditBalanceEquationMismatch,
  auditDeltaMismatch,
  duplicateAudit,
  transferImbalance,
  suspiciousLegacyVerified,
  unpostedWithLedgerApplied,
  orphanReversalRef,
}

final class LedgerReconciliationIssue extends Equatable {
  final LedgerReconciliationIssueType type;
  final String severity; // 'critical' | 'warning'
  final String? walletId;
  final String? transactionId;
  final String? auditId;
  final String message;
  final bool requiresOwnerReview;

  const LedgerReconciliationIssue({
    required this.type,
    required this.severity,
    this.walletId,
    this.transactionId,
    this.auditId,
    required this.message,
    this.requiresOwnerReview = true,
  });

  @override
  List<Object?> get props => [
    type,
    severity,
    walletId,
    transactionId,
    auditId,
    message,
    requiresOwnerReview,
  ];
}

/// Immutable read-only audit report produced by [LedgerReconciler.reconcile] (`X03.03`).
/// Never mutates wallet balances or downgrades verified bank records automatically.
final class LedgerReconciliationReport extends Equatable {
  final Map<String, int> expectedBalancesByWalletId;
  final Map<String, int> actualBalancesByWalletId;
  final List<WalletReconciliationSummary> walletSummaries;
  final List<WalletBalanceDrift> balanceDrifts;
  final List<String> orphanWalletRefs;
  final List<String> missingAuditTxIds;
  final List<String> suspiciousLegacyVerifiedTxIds;
  final List<String> brokenAuditIds;
  final List<String> duplicateAuditIds;
  final List<String> transferImbalanceTxIds;
  final List<String> unpostedWithLedgerAppliedTxIds;
  final List<String> orphanReversalRefTxIds;
  final int totalTransferNetDeltaMinor;
  final bool transferConservationValid;
  final List<LedgerReconciliationIssue> issues;

  const LedgerReconciliationReport({
    required this.expectedBalancesByWalletId,
    required this.actualBalancesByWalletId,
    required this.walletSummaries,
    required this.balanceDrifts,
    required this.orphanWalletRefs,
    required this.missingAuditTxIds,
    required this.suspiciousLegacyVerifiedTxIds,
    required this.brokenAuditIds,
    required this.duplicateAuditIds,
    required this.transferImbalanceTxIds,
    required this.unpostedWithLedgerAppliedTxIds,
    required this.orphanReversalRefTxIds,
    required this.totalTransferNetDeltaMinor,
    required this.transferConservationValid,
    required this.issues,
  });

  bool get isClean =>
      balanceDrifts.isEmpty &&
      orphanWalletRefs.isEmpty &&
      missingAuditTxIds.isEmpty &&
      suspiciousLegacyVerifiedTxIds.isEmpty &&
      brokenAuditIds.isEmpty &&
      duplicateAuditIds.isEmpty &&
      transferConservationValid &&
      unpostedWithLedgerAppliedTxIds.isEmpty &&
      orphanReversalRefTxIds.isEmpty;

  bool get hasCriticalFindings =>
      balanceDrifts.isNotEmpty ||
      orphanWalletRefs.isNotEmpty ||
      !transferConservationValid ||
      brokenAuditIds.isNotEmpty ||
      duplicateAuditIds.isNotEmpty;

  @override
  List<Object?> get props => [
    expectedBalancesByWalletId,
    actualBalancesByWalletId,
    walletSummaries,
    balanceDrifts,
    orphanWalletRefs,
    missingAuditTxIds,
    suspiciousLegacyVerifiedTxIds,
    brokenAuditIds,
    duplicateAuditIds,
    transferImbalanceTxIds,
    unpostedWithLedgerAppliedTxIds,
    orphanReversalRefTxIds,
    totalTransferNetDeltaMinor,
    transferConservationValid,
    issues,
  ];
}

/// Independent pure-Dart Ledger Reconciler (`X03.03`):
/// - Recomputes `opening + sum(posted deltas)` independently per wallet.
/// - Verifies transfer zero-sum conservation (`sum(transfer legs) == 0`).
/// - Detects orphan wallet refs, missing audits, audit equation/delta mismatches,
///   duplicate audits, unposted ledger leaks, and forged/legacy `verified` records
///   missing server provenance WITHOUT silently modifying data.
abstract final class LedgerReconciler {
  static const Set<String> _verifiedStatusAliases = <String>{
    'VERIFIED',
    'VERIFIEDBYBANK',
    'VERIFIED_BY_BANK',
  };

  static const Set<String> _clientOnlyProviders = <String>{
    'manual',
    'csv',
    'android_device',
    'aidraft',
    'ai_draft',
  };

  static bool isVerifiedStatusString(String? rawStatus) {
    if (rawStatus == null) return false;
    return _verifiedStatusAliases.contains(rawStatus.trim().toUpperCase());
  }

  /// Checks whether a transaction claiming `verified` status has valid server
  /// banking provenance (`sourceKind` is bankApi/bankWebhook + server provider +
  /// at least one provider identifier).
  static bool hasValidServerBankProvenance(TransactionEntity tx) {
    final isBankSourceKind =
        tx.sourceKind == TransactionSourceKind.bankWebhook ||
        tx.sourceKind == TransactionSourceKind.bankApi;
    if (!isBankSourceKind) return false;

    final provider = tx.sourceProvider?.trim().toLowerCase() ?? '';
    if (provider.isEmpty || _clientOnlyProviders.contains(provider)) {
      return false;
    }

    final hasExternalId =
        tx.externalTransactionId != null &&
        tx.externalTransactionId!.trim().isNotEmpty;
    final hasSourceEventKey =
        tx.sourceEventKey != null && tx.sourceEventKey!.trim().isNotEmpty;
    final hasConnectionId =
        tx.connectionId != null && tx.connectionId!.trim().isNotEmpty;
    final hasReferenceCode =
        tx.referenceCode != null && tx.referenceCode!.trim().isNotEmpty;

    return hasExternalId ||
        hasSourceEventKey ||
        hasConnectionId ||
        hasReferenceCode;
  }

  /// Parses raw/legacy `ledger_audits` map payloads (pure Dart, supporting both
  /// legacy keys `txId`/`deltaMinor`/`ownerId`/`createdAtMs` and current keys).
  static LedgerAuditRecord? tryParseAuditMap(
    Map<String, dynamic> raw, {
    required String fallbackAuditId,
  }) {
    final auditId = ((raw['auditId'] ?? raw['id'])?.toString() ?? '').trim();
    final effectiveAuditId = auditId.isEmpty ? fallbackAuditId.trim() : auditId;
    final txId = ((raw['transactionId'] ?? raw['txId'])?.toString() ?? '')
        .trim();
    final opId = ((raw['operationId'] ?? txId)?.toString() ?? '').trim();
    final walletId = (raw['walletId']?.toString() ?? '').trim();
    final actorId = ((raw['actorId'] ?? raw['ownerId'])?.toString() ?? '')
        .trim();
    if (effectiveAuditId.isEmpty || txId.isEmpty || walletId.isEmpty) {
      return null;
    }

    final prev = _readInt(raw['previousBalanceMinor']);
    final delta = _readInt(raw['deltaAmountMinor'] ?? raw['deltaMinor']);
    final next = _readInt(raw['newBalanceMinor']);
    if (prev == null || delta == null || next == null) {
      return null;
    }

    final source = ((raw['source']?.toString() ?? '').trim().isEmpty)
        ? 'legacy'
        : raw['source'].toString().trim();
    final rawStatus = (raw['verificationStatus']?.toString() ?? '').trim();
    final normalizedStatus = rawStatus.isEmpty
        ? LedgerVerificationStatuses.userConfirmed
        : (isVerifiedStatusString(rawStatus)
              ? LedgerVerificationStatuses.verified
              : rawStatus.toUpperCase());

    final createdAt = _readDateTime(raw['createdAt'] ?? raw['createdAtMs']);
    return LedgerAuditRecord(
      auditId: effectiveAuditId,
      operationId: opId.isEmpty ? txId : opId,
      transactionId: txId,
      walletId: walletId,
      previousBalanceMinor: prev,
      deltaAmountMinor: delta,
      newBalanceMinor: next,
      createdAt: createdAt,
      actorId: actorId.isEmpty ? 'legacy' : actorId,
      source: source,
      verificationStatus: normalizedStatus,
      walletName: raw['walletName']?.toString(),
      kind: raw['kind']?.toString(),
    );
  }

  static int? _readInt(Object? raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }

  static DateTime _readDateTime(Object? raw) {
    if (raw is DateTime) return raw.toUtc();
    if (raw is int) {
      return DateTime.fromMillisecondsSinceEpoch(raw, isUtc: true);
    }
    if (raw is String) {
      final parsed = DateTime.tryParse(raw.trim());
      if (parsed != null) return parsed.toUtc();
    }
    return DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  }

  static String _resolveAlias(String rawId, Map<String, String> aliases) {
    var current = rawId.trim();
    final visited = <String>{};
    while (aliases.containsKey(current) && visited.add(current)) {
      final mapped = aliases[current]!.trim();
      if (mapped.isEmpty) break;
      current = mapped;
    }
    return current;
  }

  /// Runs a non-destructive independent reconciliation across [wallets],
  /// [transactions], and [audits] (`X03.03`).
  static LedgerReconciliationReport reconcile({
    required List<WalletEntity> wallets,
    required List<TransactionEntity> transactions,
    List<LedgerAuditRecord> audits = const [],
    Map<String, int> openingBalancesMinor = const {},
    Set<String> archivedWalletIds = const {},
    Map<String, String> walletIdAliases = const {},
  }) {
    final walletById = <String, WalletEntity>{
      for (final w in wallets) w.id.trim(): w,
    };
    final knownWalletIds = <String>{
      ...walletById.keys,
      ...archivedWalletIds.map((id) => id.trim()).where((id) => id.isNotEmpty),
    };

    final computedDeltaByWallet = <String, int>{
      for (final wid in walletById.keys) wid: 0,
    };
    final postedCountByWallet = <String, int>{
      for (final wid in walletById.keys) wid: 0,
    };

    final orphanWalletRefsSet = <String>{};
    final missingAuditTxIdsSet = <String>{};
    final suspiciousVerifiedSet = <String>{};
    final brokenAuditIdsSet = <String>{};
    final duplicateAuditIdsSet = <String>{};
    final transferImbalanceTxIdsSet = <String>{};
    final unpostedWithLedgerAppliedSet = <String>{};
    final orphanReversalRefTxIdsSet = <String>{};
    final issues = <LedgerReconciliationIssue>[];

    // 1. Validate audit records independently (equation + duplicates + wallet refs).
    final seenAuditIds = <String>{};
    final seenOpWalletPairs = <String>{};
    final auditsByTxId = <String, List<LedgerAuditRecord>>{};
    final auditsByOpId = <String, List<LedgerAuditRecord>>{};

    for (final rec in audits) {
      final resolvedAuditWallet = _resolveAlias(rec.walletId, walletIdAliases);
      if (resolvedAuditWallet.isEmpty ||
          !knownWalletIds.contains(resolvedAuditWallet)) {
        final badId = rec.walletId.trim();
        if (badId.isNotEmpty) {
          orphanWalletRefsSet.add(badId);
          issues.add(
            LedgerReconciliationIssue(
              type: LedgerReconciliationIssueType.orphanWalletRef,
              severity: 'critical',
              walletId: badId,
              transactionId: rec.transactionId,
              auditId: rec.auditId,
              message:
                  'Audit "${rec.auditId}" tham chiếu ví không tồn tại "$badId".',
            ),
          );
        }
      }

      if (!LedgerIntegrityEngine.isBalanceEquationValid(rec)) {
        brokenAuditIdsSet.add(rec.auditId);
        issues.add(
          LedgerReconciliationIssue(
            type: LedgerReconciliationIssueType.auditBalanceEquationMismatch,
            severity: 'critical',
            walletId: resolvedAuditWallet,
            transactionId: rec.transactionId,
            auditId: rec.auditId,
            message:
                'Audit "${rec.auditId}" sai phương trình số dư: '
                '${rec.previousBalanceMinor} + (${rec.deltaAmountMinor}) != ${rec.newBalanceMinor}.',
          ),
        );
      }

      if (!seenAuditIds.add(rec.auditId)) {
        duplicateAuditIdsSet.add(rec.auditId);
        issues.add(
          LedgerReconciliationIssue(
            type: LedgerReconciliationIssueType.duplicateAudit,
            severity: 'critical',
            walletId: resolvedAuditWallet,
            transactionId: rec.transactionId,
            auditId: rec.auditId,
            message: 'Trùng lặp auditId "${rec.auditId}".',
          ),
        );
      }

      final cleanOpId = rec.operationId.trim();
      if (cleanOpId.isNotEmpty) {
        final opWalletKey = '$cleanOpId::$resolvedAuditWallet';
        if (!seenOpWalletPairs.add(opWalletKey)) {
          duplicateAuditIdsSet.add(rec.auditId);
          issues.add(
            LedgerReconciliationIssue(
              type: LedgerReconciliationIssueType.duplicateAudit,
              severity: 'critical',
              walletId: resolvedAuditWallet,
              transactionId: rec.transactionId,
              auditId: rec.auditId,
              message:
                  'Thao tác "$cleanOpId" có nhiều bản ghi audit trùng trên ví "$resolvedAuditWallet".',
            ),
          );
        }
        auditsByOpId.putIfAbsent(cleanOpId, () => []).add(rec);
      }

      auditsByTxId.putIfAbsent(rec.transactionId.trim(), () => []).add(rec);
    }

    final txById = <String, TransactionEntity>{
      for (final tx in transactions) tx.id.trim(): tx,
    };

    var totalTransferNetDeltaMinor = 0;

    // 2. Evaluate transactions independently without mutating records.
    for (final tx in transactions) {
      final rawWalletId = tx.walletId.trim();
      final resolvedWalletId = _resolveAlias(rawWalletId, walletIdAliases);
      final rawTargetId = tx.targetWalletId?.trim();
      final hasTargetWallet = rawTargetId != null && rawTargetId.isNotEmpty;
      final resolvedTargetId = hasTargetWallet
          ? _resolveAlias(rawTargetId, walletIdAliases)
          : null;

      if (resolvedWalletId.isEmpty ||
          !knownWalletIds.contains(resolvedWalletId)) {
        if (rawWalletId.isNotEmpty) {
          orphanWalletRefsSet.add(rawWalletId);
        }
        issues.add(
          LedgerReconciliationIssue(
            type: LedgerReconciliationIssueType.orphanWalletRef,
            severity: 'critical',
            walletId: rawWalletId,
            transactionId: tx.id,
            message:
                'Giao dịch "${tx.id}" tham chiếu ví nguồn mồ côi "$rawWalletId".',
          ),
        );
      }
      if (hasTargetWallet &&
          (resolvedTargetId == null ||
              resolvedTargetId.isEmpty ||
              !knownWalletIds.contains(resolvedTargetId))) {
        orphanWalletRefsSet.add(rawTargetId);
        issues.add(
          LedgerReconciliationIssue(
            type: LedgerReconciliationIssueType.orphanWalletRef,
            severity: 'critical',
            walletId: rawTargetId,
            transactionId: tx.id,
            message:
                'Giao dịch "${tx.id}" tham chiếu ví đích mồ côi "$rawTargetId".',
          ),
        );
      }

      // Detect suspicious/forged legacy `verified` records lacking server provenance
      // WITHOUT silently downgrading or modifying them.
      final claimsVerified =
          tx.verification == TransactionVerification.verified ||
          isVerifiedStatusString(tx.verificationStatus);
      if (claimsVerified && !hasValidServerBankProvenance(tx)) {
        suspiciousVerifiedSet.add(tx.id);
        issues.add(
          LedgerReconciliationIssue(
            type: LedgerReconciliationIssueType.suspiciousLegacyVerified,
            severity: 'warning',
            walletId: resolvedWalletId,
            transactionId: tx.id,
            message:
                'Giao dịch "${tx.id}" gắn trạng thái VERIFIED nhưng thiếu provenance ngân hàng từ server '
                '(sourceKind=${tx.sourceKind.name}); giữ nguyên để kiểm duyệt thủ công.',
            requiresOwnerReview: true,
          ),
        );
      }

      // Check reversal linkage existence.
      if (tx.reversalOfId != null && tx.reversalOfId!.trim().isNotEmpty) {
        final origId = tx.reversalOfId!.trim();
        if (!txById.containsKey(origId)) {
          orphanReversalRefTxIdsSet.add(tx.id);
          issues.add(
            LedgerReconciliationIssue(
              type: LedgerReconciliationIssueType.orphanReversalRef,
              severity: 'warning',
              walletId: resolvedWalletId,
              transactionId: tx.id,
              message:
                  'Bút toán đảo/hoàn "${tx.id}" tham chiếu giao dịch gốc không tồn tại "$origId".',
            ),
          );
        }
      }

      // Guard: provisional / needsReview / rejected must never be posted to ledger.
      if (!tx.isConfirmedInLedger) {
        if (tx.ledgerApplied) {
          unpostedWithLedgerAppliedSet.add(tx.id);
          issues.add(
            LedgerReconciliationIssue(
              type: LedgerReconciliationIssueType.unpostedWithLedgerApplied,
              severity: 'critical',
              walletId: resolvedWalletId,
              transactionId: tx.id,
              message:
                  'Giao dịch chưa xác nhận/bị từ chối "${tx.id}" (${tx.verification.name}) '
                  'đang mang cờ ledgerApplied=true.',
            ),
          );
        }
        continue;
      }

      if (!tx.ledgerApplied) {
        // Confirmed status without ledgerApplied=true: skip delta contribution
        // so wallet drift is surfaced transparently.
        continue;
      }

      final isTransferKind =
          tx.kind == TransactionKind.transfer ||
          tx.kind == TransactionKind.creditCardPayment;
      final isTwoWalletReversal =
          tx.kind == TransactionKind.reversal && hasTargetWallet;
      final isTwoWalletTx = isTransferKind || isTwoWalletReversal;

      if (isTransferKind &&
          (!hasTargetWallet || resolvedTargetId == resolvedWalletId)) {
        transferImbalanceTxIdsSet.add(tx.id);
        issues.add(
          LedgerReconciliationIssue(
            type: LedgerReconciliationIssueType.transferImbalance,
            severity: 'critical',
            walletId: resolvedWalletId,
            transactionId: tx.id,
            message:
                'Giao dịch chuyển khoản "${tx.id}" thiếu ví đích hợp lệ hoặc tự chuyển chính mình.',
          ),
        );
        continue;
      }

      if (isTwoWalletReversal && resolvedTargetId == resolvedWalletId) {
        transferImbalanceTxIdsSet.add(tx.id);
        issues.add(
          LedgerReconciliationIssue(
            type: LedgerReconciliationIssueType.transferImbalance,
            severity: 'critical',
            walletId: resolvedWalletId,
            transactionId: tx.id,
            message: 'Đảo chuyển khoản "${tx.id}" có ví nguồn trùng ví đích.',
          ),
        );
        continue;
      }

      // Compute expected posted deltas per leg.
      final expectedLegs = <({String walletId, int deltaMinor})>[];
      if (isTransferKind) {
        final srcDelta = -tx.amountMinor;
        final dstDelta = tx.amountMinor;
        expectedLegs.add((walletId: resolvedWalletId, deltaMinor: srcDelta));
        expectedLegs.add((walletId: resolvedTargetId!, deltaMinor: dstDelta));
        totalTransferNetDeltaMinor += srcDelta + dstDelta;
      } else if (isTwoWalletReversal) {
        final srcDelta = tx.direction == 'credit'
            ? tx.amountMinor
            : -tx.amountMinor;
        final dstDelta = -srcDelta;
        expectedLegs.add((walletId: resolvedWalletId, deltaMinor: srcDelta));
        expectedLegs.add((walletId: resolvedTargetId!, deltaMinor: dstDelta));
        totalTransferNetDeltaMinor += srcDelta + dstDelta;
      } else {
        final delta = tx.direction == 'credit'
            ? tx.amountMinor
            : -tx.amountMinor;
        expectedLegs.add((walletId: resolvedWalletId, deltaMinor: delta));
      }

      for (final leg in expectedLegs) {
        computedDeltaByWallet[leg.walletId] =
            (computedDeltaByWallet[leg.walletId] ?? 0) + leg.deltaMinor;
        postedCountByWallet[leg.walletId] =
            (postedCountByWallet[leg.walletId] ?? 0) + 1;
      }

      // Match audit entries for this posted transaction.
      final matchedAudits = <LedgerAuditRecord>[];
      final seenMatchedAuditIds = <String>{};
      for (final a
          in auditsByTxId[tx.id.trim()] ?? const <LedgerAuditRecord>[]) {
        if (seenMatchedAuditIds.add(a.auditId)) {
          matchedAudits.add(a);
        }
      }
      final opId = tx.operationId?.trim();
      if (opId != null && opId.isNotEmpty) {
        for (final a in auditsByOpId[opId] ?? const <LedgerAuditRecord>[]) {
          if (seenMatchedAuditIds.add(a.auditId)) {
            matchedAudits.add(a);
          }
        }
      }

      final auditedByWallet = <String, List<LedgerAuditRecord>>{};
      for (final a in matchedAudits) {
        final aw = _resolveAlias(a.walletId, walletIdAliases);
        auditedByWallet.putIfAbsent(aw, () => []).add(a);
      }

      for (final leg in expectedLegs) {
        final walletAudits = auditedByWallet[leg.walletId] ?? const [];
        if (walletAudits.isEmpty) {
          missingAuditTxIdsSet.add(tx.id);
          issues.add(
            LedgerReconciliationIssue(
              type: LedgerReconciliationIssueType.missingAudit,
              severity: 'critical',
              walletId: leg.walletId,
              transactionId: tx.id,
              message:
                  'Giao dịch đã ghi sổ "${tx.id}" thiếu bản ghi ledger_audit cho ví "${leg.walletId}".',
            ),
          );
          continue;
        }

        if (tx.balanceType != TransactionBalanceType.observedBankBalance) {
          final auditedDeltaSum = walletAudits.fold<int>(
            0,
            (s, a) => s + a.deltaAmountMinor,
          );
          if (auditedDeltaSum != leg.deltaMinor) {
            for (final a in walletAudits) {
              brokenAuditIdsSet.add(a.auditId);
            }
            if (isTwoWalletTx) {
              transferImbalanceTxIdsSet.add(tx.id);
            }
            issues.add(
              LedgerReconciliationIssue(
                type: LedgerReconciliationIssueType.auditDeltaMismatch,
                severity: 'critical',
                walletId: leg.walletId,
                transactionId: tx.id,
                auditId: walletAudits.first.auditId,
                message:
                    'Delta kiểm toán ($auditedDeltaSum) không khớp bút toán "${tx.id}" (${leg.deltaMinor}) trên ví "${leg.walletId}".',
              ),
            );
          }
        }
      }

      if (isTwoWalletTx && matchedAudits.isNotEmpty) {
        final auditedTransferNet = matchedAudits.fold<int>(
          0,
          (s, a) => s + a.deltaAmountMinor,
        );
        if (auditedTransferNet != 0) {
          transferImbalanceTxIdsSet.add(tx.id);
          issues.add(
            LedgerReconciliationIssue(
              type: LedgerReconciliationIssueType.transferImbalance,
              severity: 'critical',
              walletId: resolvedWalletId,
              transactionId: tx.id,
              message:
                  'Tổng audit các chân chuyển khoản của "${tx.id}" khác 0 ($auditedTransferNet).',
            ),
          );
        }
      }
    }

    // 3. Compare expected (opening + posted deltas) vs actual wallet balances.
    final expectedBalances = <String, int>{};
    final actualBalances = <String, int>{};
    final summaries = <WalletReconciliationSummary>[];
    final drifts = <WalletBalanceDrift>[];

    final sortedWallets = List<WalletEntity>.from(wallets)
      ..sort((a, b) => a.id.compareTo(b.id));

    for (final wallet in sortedWallets) {
      final wid = wallet.id.trim();
      final opening = openingBalancesMinor[wid] ?? 0;
      final postedDelta = computedDeltaByWallet[wid] ?? 0;
      final expected = opening + postedDelta;
      final actual = wallet.balanceMinor;
      final drift = actual - expected;

      expectedBalances[wid] = expected;
      actualBalances[wid] = actual;
      summaries.add(
        WalletReconciliationSummary(
          walletId: wid,
          walletName: wallet.name,
          openingBalanceMinor: opening,
          postedDeltaMinor: postedDelta,
          expectedBalanceMinor: expected,
          actualBalanceMinor: actual,
          driftMinor: drift,
          postedTransactionCount: postedCountByWallet[wid] ?? 0,
        ),
      );

      if (drift != 0) {
        final reason =
            'Số dư thực tế (${VndAmount.format(actual)}) lệch ${VndAmount.format(drift, showPlus: true)} '
            'so với sổ cái độc lập (${VndAmount.format(expected)} = đầu kỳ ${VndAmount.format(opening)} + phát sinh ${VndAmount.format(postedDelta, showPlus: true)}).';
        drifts.add(
          WalletBalanceDrift(
            walletId: wid,
            walletName: wallet.name,
            openingBalanceMinor: opening,
            computedDeltaMinor: postedDelta,
            expectedBalanceMinor: expected,
            actualBalanceMinor: actual,
            driftMinor: drift,
            reason: reason,
          ),
        );
        issues.add(
          LedgerReconciliationIssue(
            type: LedgerReconciliationIssueType.balanceDrift,
            severity: 'critical',
            walletId: wid,
            message: 'Ví "${wallet.name}" ($wid): $reason',
            requiresOwnerReview: true,
          ),
        );
      }
    }

    final sortedOrphans = orphanWalletRefsSet.toList()..sort();
    final sortedMissingAudits = missingAuditTxIdsSet.toList()..sort();
    final sortedSuspiciousVerified = suspiciousVerifiedSet.toList()..sort();
    final sortedBrokenAudits = brokenAuditIdsSet.toList()..sort();
    final sortedDupAudits = duplicateAuditIdsSet.toList()..sort();
    final sortedTransferImbalance = transferImbalanceTxIdsSet.toList()..sort();
    final sortedUnpostedApplied = unpostedWithLedgerAppliedSet.toList()..sort();
    final sortedOrphanRev = orphanReversalRefTxIdsSet.toList()..sort();

    final transferConservationValid =
        totalTransferNetDeltaMinor == 0 && sortedTransferImbalance.isEmpty;

    return LedgerReconciliationReport(
      expectedBalancesByWalletId: Map<String, int>.unmodifiable(
        expectedBalances,
      ),
      actualBalancesByWalletId: Map<String, int>.unmodifiable(actualBalances),
      walletSummaries: List<WalletReconciliationSummary>.unmodifiable(
        summaries,
      ),
      balanceDrifts: List<WalletBalanceDrift>.unmodifiable(drifts),
      orphanWalletRefs: List<String>.unmodifiable(sortedOrphans),
      missingAuditTxIds: List<String>.unmodifiable(sortedMissingAudits),
      suspiciousLegacyVerifiedTxIds: List<String>.unmodifiable(
        sortedSuspiciousVerified,
      ),
      brokenAuditIds: List<String>.unmodifiable(sortedBrokenAudits),
      duplicateAuditIds: List<String>.unmodifiable(sortedDupAudits),
      transferImbalanceTxIds: List<String>.unmodifiable(
        sortedTransferImbalance,
      ),
      unpostedWithLedgerAppliedTxIds: List<String>.unmodifiable(
        sortedUnpostedApplied,
      ),
      orphanReversalRefTxIds: List<String>.unmodifiable(sortedOrphanRev),
      totalTransferNetDeltaMinor: totalTransferNetDeltaMinor,
      transferConservationValid: transferConservationValid,
      issues: List<LedgerReconciliationIssue>.unmodifiable(issues),
    );
  }
}
