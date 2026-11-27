import '../../../../core/utils/smart_money_split_ai_engine.dart';
import '../../../family/domain/entities/family_entities.dart';
import '../../domain/entities/money_split_ai_entities.dart';
import '../normalization/financial_text_normalizer.dart';

/// Lớp phân tích chia tiền nhóm thuộc module `financial_ai` (M16.04):
/// - Ánh xạ thành viên theo `participantId` chuẩn, phát hiện trùng tên/mơ hồ (`needsAmbiguityResolution: true`).
/// - Đảm bảo tổng các phần chia bằng chính xác tuyệt đối tổng hóa đơn bằng làm tròn xác định (`apportionExactVnd`).
/// - Chặn số tiền âm, phần chia âm, lệch tổng và luôn xuất bản xem trước (Preview Draft) chờ người dùng xác nhận.
class MoneySplitAiParser {
  const MoneySplitAiParser();

  List<int> apportionDeterministicExact({
    required int totalMinor,
    required List<double> weights,
  }) {
    return SmartMoneySplitAiEngine.apportionExactVnd(totalMinor, weights);
  }

  MoneySplitAiPreviewDraft parseSplitCommand({
    required String rawText,
    required String currentUserId,
    required String currentUserName,
    SharedExpenseTopic topic = SharedExpenseTopic.dining,
    List<FamilyMemberInfo> knownMembers = const <FamilyMemberInfo>[],
    Map<String, List<String>> nicknamesByUserId =
        const <String, List<String>>{},
    Map<String, String> explicitParticipantOverrides = const <String, String>{},
  }) {
    final normalizedNfc = FinancialTextNormalizer.normalizeUnicodeNfc(
      rawText.trim(),
    );
    if (normalizedNfc.isEmpty) {
      return const MoneySplitAiPreviewDraft(
        title: 'Chia tiền nhóm',
        totalAmountMinor: 0,
        shares: [],
        needsAmbiguityResolution: true,
        isValidForPreviewConfirmation: false,
        requiresUserConfirmation: true,
        validationMessageVi: 'Vui lòng nhập nội dung và số tiền cần chia.',
        explainWhyVi:
            'Chưa có nội dung chia tiền hợp lệ — không tạo bản nháp tự động.',
      );
    }

    final lower = normalizedNfc.toLowerCase();
    // Chặn tuyệt đối số âm rõ ràng trước/sau từng phần chia
    if (RegExp(r'(?:^|\s)(?:-\s*\d|âm\s+\d)').hasMatch(lower)) {
      return const MoneySplitAiPreviewDraft(
        title: 'Chia tiền nhóm',
        totalAmountMinor: 0,
        shares: [],
        needsAmbiguityResolution: true,
        isValidForPreviewConfirmation: false,
        requiresUserConfirmation: true,
        validationMessageVi:
            'Phát hiện số tiền âm — hệ thống từ chối phân bổ chia tiền không hợp lệ.',
        explainWhyVi:
            'Đã chặn khoản chia âm để bảo vệ công nợ nhóm khỏi sai lệch.',
      );
    }

    final res = SmartMoneySplitAiEngine.tryParseAdvancedGroupSplit(
      normalizedNfc,
      currentUserId: currentUserId,
      currentUserName: currentUserName,
      topic: topic,
      knownMembers: knownMembers,
      nicknamesByUserId: nicknamesByUserId,
      explicitParticipantOverrides: explicitParticipantOverrides,
    );

    if (res == null) {
      return const MoneySplitAiPreviewDraft(
        title: 'Chia tiền nhóm',
        totalAmountMinor: 0,
        shares: [],
        needsAmbiguityResolution: true,
        isValidForPreviewConfirmation: false,
        requiresUserConfirmation: true,
        validationMessageVi:
            'Chưa nhận diện đủ người tham gia và tổng tiền chia hợp lệ.',
        explainWhyVi:
            'Không thể tách đủ thành viên và mức chia rõ ràng — vui lòng kiểm tra và chỉnh thủ công.',
      );
    }

    final ambigOutcomes = res.ambiguousParticipants;
    final ambigBySpokenLower = <String, ParticipantResolutionOutcome>{
      for (final o in ambigOutcomes) o.spokenName.trim().toLowerCase(): o,
    };

    final draftShares = <MoneySplitParticipantShareDraft>[];
    final ambigNames = <String>{for (final o in ambigOutcomes) o.spokenName};
    var hasNegative = false;
    var hasAmbiguousParticipant =
        res.validationStatus == SplitValidationStatus.ambiguousParticipant ||
        ambigOutcomes.isNotEmpty;

    for (final s in res.shares) {
      if (s.amountMinor < 0) {
        hasNegative = true;
      }
      final pid = s.participantId.trim();
      final isExplicitAmbig =
          pid.isEmpty ||
          pid.startsWith('ambiguous:') ||
          ambigBySpokenLower.containsKey(s.displayName.trim().toLowerCase());
      final isGuestUnresolved =
          pid.startsWith('guest:') && knownMembers.isNotEmpty;
      final matchedOutcome =
          ambigBySpokenLower[s.displayName.trim().toLowerCase()];
      final candidates = matchedOutcome == null
          ? const <MoneySplitAmbiguousOption>[]
          : matchedOutcome.ambiguousCandidates
                .map(
                  (c) => MoneySplitAmbiguousOption(
                    participantId: c.participantId,
                    displayName: c.displayName,
                    score: c.score,
                  ),
                )
                .toList(growable: false);

      final isAmbig =
          isExplicitAmbig || isGuestUnresolved || candidates.isNotEmpty;
      if (isAmbig) {
        hasAmbiguousParticipant = true;
        ambigNames.add(s.displayName);
      }

      draftShares.add(
        MoneySplitParticipantShareDraft(
          participantId: pid,
          displayName: s.displayName,
          amountMinor: s.amountMinor,
          percentage: s.percentage,
          sharesWeight: s.sharesWeight,
          isResolvedIdentity:
              !isAmbig && pid.isNotEmpty && !pid.startsWith('guest:'),
          isAmbiguous: isAmbig,
          ambiguousCandidates: candidates,
        ),
      );
    }

    final sumShares = draftShares.fold<int>(0, (sum, e) => sum + e.amountMinor);
    final exactTotalMatch =
        res.totalAmountMinor > 0 && sumShares == res.totalAmountMinor;
    final isStatusConfirmable =
        res.validationStatus == SplitValidationStatus.valid;
    final validPreview =
        !hasNegative &&
        !hasAmbiguousParticipant &&
        exactTotalMatch &&
        isStatusConfirmable &&
        draftShares.length >= 2;

    final explainVi = validPreview
        ? 'Đã phân bổ ${res.totalAmountMinor} ₫ cho ${draftShares.length} thành viên theo ${res.splitMethod.displayLabel} (tổng khớp chính xác từng đồng). Luôn cần bạn xác nhận trước khi lưu.'
        : (res.validationMessageVi ??
              (hasAmbiguousParticipant
                  ? 'Có thành viên trùng tên hoặc chưa xác định rõ (${ambigNames.join(', ')}) — hệ thống không đoán bừa, vui lòng chọn đúng người trong danh sách xem trước.'
                  : 'Cần bạn kiểm tra và điều chỉnh lại các phần chia trước khi xác nhận.'));

    return MoneySplitAiPreviewDraft(
      title: res.title,
      totalAmountMinor: res.totalAmountMinor,
      paidByParticipantId: res.paidByParticipantId,
      paidByDisplayName: res.paidByDisplayName,
      shares: List.unmodifiable(draftShares),
      needsAmbiguityResolution: hasAmbiguousParticipant,
      isValidForPreviewConfirmation: validPreview,
      requiresUserConfirmation: true,
      ambiguousParticipantNames: List.unmodifiable(ambigNames),
      validationMessageVi: res.validationMessageVi,
      explainWhyVi: explainVi,
    );
  }
}
