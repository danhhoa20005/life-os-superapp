import 'package:equatable/equatable.dart';

/// Ứng viên thành viên khi tên người tham gia chia tiền bị trùng hoặc mơ hồ.
class MoneySplitAmbiguousOption extends Equatable {
  final String participantId;
  final String displayName;
  final double score;

  const MoneySplitAmbiguousOption({
    required this.participantId,
    required this.displayName,
    required this.score,
  });

  @override
  List<Object?> get props => [participantId, displayName, score];
}

/// Bản nháp phần chia của một người tham gia — luôn ánh xạ qua `participantId`.
class MoneySplitParticipantShareDraft extends Equatable {
  final String participantId;
  final String displayName;
  final int amountMinor;
  final int? percentage;
  final int? sharesWeight;
  final bool isResolvedIdentity;
  final bool isAmbiguous;
  final List<MoneySplitAmbiguousOption> ambiguousCandidates;

  const MoneySplitParticipantShareDraft({
    required this.participantId,
    required this.displayName,
    required this.amountMinor,
    this.percentage,
    this.sharesWeight,
    required this.isResolvedIdentity,
    this.isAmbiguous = false,
    this.ambiguousCandidates = const <MoneySplitAmbiguousOption>[],
  });

  MoneySplitParticipantShareDraft copyWith({
    String? participantId,
    String? displayName,
    int? amountMinor,
    bool? isResolvedIdentity,
    bool? isAmbiguous,
    List<MoneySplitAmbiguousOption>? ambiguousCandidates,
  }) {
    return MoneySplitParticipantShareDraft(
      participantId: participantId ?? this.participantId,
      displayName: displayName ?? this.displayName,
      amountMinor: amountMinor ?? this.amountMinor,
      percentage: percentage,
      sharesWeight: sharesWeight,
      isResolvedIdentity: isResolvedIdentity ?? this.isResolvedIdentity,
      isAmbiguous: isAmbiguous ?? this.isAmbiguous,
      ambiguousCandidates: ambiguousCandidates ?? this.ambiguousCandidates,
    );
  }

  @override
  List<Object?> get props => [
    participantId,
    displayName,
    amountMinor,
    percentage,
    sharesWeight,
    isResolvedIdentity,
    isAmbiguous,
    ambiguousCandidates,
  ];
}

/// Bản xem trước (Preview Draft) của Money Split AI.
/// Luôn yêu cầu người dùng rà soát / chọn lại thành viên mơ hồ và xác nhận (`requiresUserConfirmation == true`),
/// tuyệt đối không tự động ghi sổ cái tài chính.
class MoneySplitAiPreviewDraft extends Equatable {
  final String title;
  final int totalAmountMinor;
  final String? paidByParticipantId;
  final String? paidByDisplayName;
  final List<MoneySplitParticipantShareDraft> shares;
  final bool needsAmbiguityResolution;
  final bool isValidForPreviewConfirmation;
  final bool requiresUserConfirmation;
  final List<String> ambiguousParticipantNames;
  final String? validationMessageVi;
  final String explainWhyVi;

  const MoneySplitAiPreviewDraft({
    required this.title,
    required this.totalAmountMinor,
    this.paidByParticipantId,
    this.paidByDisplayName,
    required this.shares,
    required this.needsAmbiguityResolution,
    required this.isValidForPreviewConfirmation,
    this.requiresUserConfirmation = true,
    this.ambiguousParticipantNames = const <String>[],
    this.validationMessageVi,
    required this.explainWhyVi,
  });

  int get sumSharesMinor =>
      shares.fold<int>(0, (sum, item) => sum + item.amountMinor);

  bool get hasNegativeShare => shares.any((s) => s.amountMinor < 0);

  bool get exactSumMatchesTotal =>
      totalAmountMinor > 0 && sumSharesMinor == totalAmountMinor;

  MoneySplitAiPreviewDraft copyWith({
    String? title,
    int? totalAmountMinor,
    String? paidByParticipantId,
    String? paidByDisplayName,
    List<MoneySplitParticipantShareDraft>? shares,
    bool? needsAmbiguityResolution,
    bool? isValidForPreviewConfirmation,
    List<String>? ambiguousParticipantNames,
    String? validationMessageVi,
    String? explainWhyVi,
  }) {
    final nextShares = shares ?? this.shares;
    final nextTotal = totalAmountMinor ?? this.totalAmountMinor;
    final nextAmbig = needsAmbiguityResolution ?? this.needsAmbiguityResolution;
    final nextValid =
        isValidForPreviewConfirmation ??
        (!nextAmbig &&
            nextTotal > 0 &&
            nextShares.length >= 2 &&
            !nextShares.any((s) => s.amountMinor < 0) &&
            nextShares.fold<int>(0, (a, b) => a + b.amountMinor) == nextTotal);

    return MoneySplitAiPreviewDraft(
      title: title ?? this.title,
      totalAmountMinor: nextTotal,
      paidByParticipantId: paidByParticipantId ?? this.paidByParticipantId,
      paidByDisplayName: paidByDisplayName ?? this.paidByDisplayName,
      shares: List.unmodifiable(nextShares),
      needsAmbiguityResolution: nextAmbig,
      isValidForPreviewConfirmation: nextValid,
      requiresUserConfirmation: true,
      ambiguousParticipantNames: List.unmodifiable(
        ambiguousParticipantNames ?? this.ambiguousParticipantNames,
      ),
      validationMessageVi: validationMessageVi ?? this.validationMessageVi,
      explainWhyVi: explainWhyVi ?? this.explainWhyVi,
    );
  }

  @override
  List<Object?> get props => [
    title,
    totalAmountMinor,
    paidByParticipantId,
    paidByDisplayName,
    shares,
    needsAmbiguityResolution,
    isValidForPreviewConfirmation,
    requiresUserConfirmation,
    ambiguousParticipantNames,
    validationMessageVi,
    explainWhyVi,
  ];
}
