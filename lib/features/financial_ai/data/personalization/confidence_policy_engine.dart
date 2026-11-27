import '../../domain/entities/financial_ai_entities.dart';

/// Phase 11 & Phase 17 — Multi-Dimensional Confidence & Decision Policy Engine.
/// Evaluates critical financial dimensions independently (NEVER a naive average!)
/// and enforces strict safety gates before allowing auto-selection or auto-posting.
abstract final class ConfidencePolicyEngine {
  static double sourceReliability(FinancialInputSource source) {
    return switch (source) {
      FinancialInputSource.bankFeed => 0.98,
      FinancialInputSource.androidBankNotification => 0.88,
      FinancialInputSource.manualText => 0.92,
      FinancialInputSource.clipboard => 0.85,
      FinancialInputSource.voiceTranscript => 0.78,
    };
  }

  static double _safeUnit(double value, {double fallback = 0.0}) {
    if (!value.isFinite) return fallback;
    return value.clamp(0.0, 1.0).toDouble();
  }

  static ClassificationConfidence evaluate({
    required ExtractedFinancialEntity extracted,
    required CategoryPrediction topPrediction,
    required FinancialInputSource source,
    required FinancialModelMetadata modelMeta,
    required bool hasValidSourceWallet,
    required bool hasValidDestinationWalletIfTransfer,
    required bool hasResolvedUserCategory,
    required bool isDuplicateCandidate,
    required List<AmbiguityFlag> allFlags,
    double? mediumConfidenceThresholdOverride,
    double? oodProbability,
  }) {
    final amountConf = _safeUnit(extracted.amountConfidence);
    final typeConf = _safeUnit(extracted.typeConfidence);
    final catConf = _safeUnit(topPrediction.probability);
    final merchConf = _safeUnit(extracted.merchantConfidence);
    final srcConf = sourceReliability(source);
    final safeOodProb = oodProbability == null
        ? null
        : (oodProbability.isFinite ? oodProbability : 1.0);

    final isTransferType =
        extracted.transactionType ==
            FinancialTransactionType.internalTransfer ||
        extracted.transactionType ==
            FinancialTransactionType.investmentTransfer;
    final isPersonalized =
        topPrediction.origin == ClassifierInferenceOrigin.personalizationRule;
    final isDegradedFallback =
        modelMeta.usingRuleFallback ||
        topPrediction.origin ==
            ClassifierInferenceOrigin.deterministicRuleFallback;
    final isRejectedOod =
        !isTransferType &&
        !isPersonalized &&
        (topPrediction.isOutOfDomain ||
            (safeOodProb != null &&
                safeOodProb >= modelMeta.oodRejectThreshold) ||
            catConf < modelMeta.lowConfidenceThreshold);

    // Critical bottleneck: if amount/type missing or OOD rejected, tier drops to unknown!
    if (extracted.amountMinor == null ||
        extracted.amountMinor! <= 0 ||
        extracted.transactionType == FinancialTransactionType.unknown ||
        extracted.transactionType == FinancialTransactionType.nonTransaction ||
        isRejectedOod) {
      return ClassificationConfidence(
        amountConfidence: amountConf,
        typeConfidence: typeConf,
        categoryConfidence: topPrediction.isOutOfDomain ? 0.0 : catConf,
        merchantConfidence: merchConf,
        sourceConfidence: srcConf,
        tier: ConfidenceTier.unknown,
        canAutoPostUnderPolicy: false,
      );
    }

    // Transfers don't rely on expense/income semantic category probability
    final effectiveCatConf =
        extracted.transactionType ==
                FinancialTransactionType.internalTransfer ||
            extracted.transactionType ==
                FinancialTransactionType.investmentTransfer
        ? 0.92
        : catConf;

    final criticalMin = [
      amountConf,
      typeConf,
      effectiveCatConf,
    ].reduce((a, b) => a < b ? a : b);

    final hasBlockingAmbiguity =
        allFlags.contains(AmbiguityFlag.ambiguousDecimalOrThousands) ||
        allFlags.contains(AmbiguityFlag.multipleMatchingUserCategories) ||
        allFlags.contains(AmbiguityFlag.unmappedUserCategory) ||
        allFlags.contains(AmbiguityFlag.missingDestinationWalletForTransfer);

    final medOverride = mediumConfidenceThresholdOverride;
    final rawMed = (medOverride != null && medOverride.isFinite)
        ? medOverride
        : modelMeta.mediumConfidenceThreshold;
    final mediumThreshold = _safeUnit(rawMed, fallback: 0.52).clamp(0.35, 0.85);
    final rawHigh = modelMeta.highConfidenceThreshold.isFinite
        ? modelMeta.highConfidenceThreshold
        : 0.87;
    final highThreshold = mediumThreshold > rawHigh
        ? (mediumThreshold + 0.08).clamp(0.60, 0.95)
        : rawHigh.clamp(mediumThreshold, 0.99);

    ConfidenceTier tier;
    if (criticalMin < modelMeta.lowConfidenceThreshold) {
      tier = ConfidenceTier.unknown;
    } else if (criticalMin < mediumThreshold || hasBlockingAmbiguity) {
      tier = ConfidenceTier.lowConfidence;
    } else if (criticalMin < highThreshold) {
      tier = ConfidenceTier.mediumConfidence;
    } else {
      tier = ConfidenceTier.highConfidence;
    }

    // Fail-closed calibration guard: khi mô hình ML thiếu/hỏng và rơi về fallback,
    // tuyệt đối không tự tin cao hay tự ghi sổ nếu không có quy tắc cá nhân hóa rõ ràng.
    if (isDegradedFallback && !isPersonalized && !isTransferType) {
      if (!modelMeta.integrityVerified &&
          modelMeta.degradedReasonVi.isNotEmpty &&
          tier == ConfidenceTier.highConfidence) {
        tier = ConfidenceTier.mediumConfidence;
      }
      if (tier == ConfidenceTier.highConfidence) {
        tier = ConfidenceTier.mediumConfidence;
      }
    }

    // Strict Auto-Post Gate (Phase 11 & Phase 17):
    // NEVER auto-post on category confidence alone! Requires highConfidence + zero ambiguity
    // + verified wallet + verified category + non-duplicate + verified model (unless personalization rule).
    final canAutoPost =
        tier == ConfidenceTier.highConfidence &&
        (!isDegradedFallback || isPersonalized || isTransferType) &&
        allFlags.isEmpty &&
        !isDuplicateCandidate &&
        hasValidSourceWallet &&
        hasValidDestinationWalletIfTransfer &&
        (hasResolvedUserCategory ||
            !extracted.transactionType.createsStandardPnlImpact);

    return ClassificationConfidence(
      amountConfidence: amountConf,
      typeConfidence: typeConf,
      categoryConfidence: effectiveCatConf,
      merchantConfidence: merchConf,
      sourceConfidence: srcConf,
      tier: tier,
      canAutoPostUnderPolicy: canAutoPost,
    );
  }
}
