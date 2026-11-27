import 'package:equatable/equatable.dart';

import '../entities/automation_entities.dart';
import 'automation_rule_validator.dart';

class AutomationAuthorizationDecision extends Equatable {
  final bool allowed;
  final bool requiresUserConfirmation;
  final bool requiresLedgerService;
  final String? deniedReasonCode;
  final String? reasonVi;

  const AutomationAuthorizationDecision.allow({
    required this.requiresUserConfirmation,
    this.requiresLedgerService = false,
  }) : allowed = true,
       deniedReasonCode = null,
       reasonVi = null;

  const AutomationAuthorizationDecision.deny({
    required String this.deniedReasonCode,
    required String this.reasonVi,
  }) : allowed = false,
       requiresUserConfirmation = true,
       requiresLedgerService = false;

  @override
  List<Object?> get props => [
    allowed,
    requiresUserConfirmation,
    requiresLedgerService,
    deniedReasonCode,
    reasonVi,
  ];
}

/// Pure-Dart P0 Execution Authorization Guard (M13.02).
///
/// Validates scope, activeUid, role, capability, accountDeletionState,
/// walletOwnership, notification verification, provenance immutability,
/// and malicious structured input at every evaluation and action step.
abstract final class AutomationAuthorizationGuard {
  static const Set<String> _extraMaliciousKeys = <String>{
    'role',
    'isAdmin',
    'admin',
    'permissions',
    'capabilities',
    'familyRole',
    'deleted',
    'accountDeletionState',
  };

  static const Set<String> _immutableBankProvenanceTags = <String>{
    'bank_verified',
    'verified_by_bank',
    'verifiedbybank',
    'bankapi',
    'bankwebhook',
    'sepayapi',
    'sepaywebhook',
  };

  static AutomationCapability requiredCapabilityForAction(
    AutomationActionKind actionKind,
  ) {
    return switch (actionKind) {
      AutomationActionKind.suggestSalaryBudgetAllocation =>
        AutomationCapability.draftFinancial,
      AutomationActionKind.logVehicleFuelCost =>
        AutomationCapability.draftFinancial,
      AutomationActionKind.updateVehicleMaintenanceCycle =>
        AutomationCapability.manageVehicle,
      AutomationActionKind.markRecurringBillPaid =>
        AutomationCapability.draftFinancial,
      AutomationActionKind.promptSaveWarranty =>
        AutomationCapability.manageDocuments,
      AutomationActionKind.promptSplitGroupBill =>
        AutomationCapability.writeFamilyShared,
      AutomationActionKind.emitSpendingAlert =>
        AutomationCapability.manageBudget,
      AutomationActionKind.createExpiryReminder =>
        AutomationCapability.manageDocuments,
      AutomationActionKind.showUpcomingEventAlert =>
        AutomationCapability.manageCalendar,
    };
  }

  static bool hasMaliciousStructuredInput(AutomationDomainEvent event) {
    if (AutomationRuleValidator.containsForbiddenScriptOrUrl(event.title) ||
        AutomationRuleValidator.containsForbiddenScriptOrUrl(
          event.categoryName,
        ) ||
        AutomationRuleValidator.containsForbiddenScriptOrUrl(event.merchant) ||
        AutomationRuleValidator.containsForbiddenScriptOrUrl(event.walletId) ||
        AutomationRuleValidator.containsForbiddenScriptOrUrl(
          event.targetWalletId,
        )) {
      return true;
    }
    if (event.structuredInput.isEmpty) return false;
    if (event.structuredInput.length > 32) return true;
    for (final entry in event.structuredInput.entries) {
      if (_extraMaliciousKeys.contains(entry.key) ||
          AutomationRuleValidator.forbiddenPayloadOrParamKeys.contains(
            entry.key,
          ) ||
          AutomationRuleValidator.containsForbiddenScriptOrUrl(entry.key) ||
          AutomationRuleValidator.containsForbiddenInputValue(entry.value)) {
        return true;
      }
    }
    return false;
  }

  static bool isProvenanceTampering(AutomationDomainEvent event) {
    if (event.requestsBankProvenanceEdit) return true;
    final tag = event.provenanceTag?.trim().toLowerCase() ?? '';
    if (tag.isNotEmpty &&
        _immutableBankProvenanceTags.contains(tag) &&
        event.sourceKind != AutomationEventSource.ledgerVerified) {
      return true;
    }
    return false;
  }

  static AutomationAuthorizationDecision authorizeEvaluation({
    required AutomationRuleEntity rule,
    required AutomationDomainEvent event,
    required AutomationExecutionContext context,
  }) {
    // 1. Account deletion & active UID gate
    if (context.accountDeletionState != AccountDeletionState.active) {
      return const AutomationAuthorizationDecision.deny(
        deniedReasonCode: 'DENIED_ACCOUNT_DELETION',
        reasonVi:
            'Tài khoản đang trong trạng thái xóa hoặc bị khóa — đã chặn tự động hóa.',
      );
    }
    if (!context.isAccountOwnerVerified || context.activeUid.trim().isEmpty) {
      return const AutomationAuthorizationDecision.deny(
        deniedReasonCode: 'DENIED_UNAUTHENTICATED_UID',
        reasonVi: 'Thiếu danh tính tài khoản hợp lệ để thực thi quy tắc.',
      );
    }
    if (rule.ownerId.trim() != context.activeUid.trim() ||
        event.actorUserId.trim() != context.activeUid.trim()) {
      return const AutomationAuthorizationDecision.deny(
        deniedReasonCode: 'DENIED_UID_MISMATCH',
        reasonVi: 'Quy tắc hoặc sự kiện không thuộc người dùng hiện tại.',
      );
    }

    // 2. Fail-closed schema status check
    if (rule.isDisabledDueToInvalidSchema ||
        !AutomationRuleValidator.validateRule(rule).isValid) {
      return const AutomationAuthorizationDecision.deny(
        deniedReasonCode: 'DENIED_INVALID_RULE',
        reasonVi: 'Quy tắc không hợp lệ theo chuẩn an toàn và đã bị chặn.',
      );
    }

    // 3. Direct balance mutation / provenance immutability / malicious input
    if (event.requestsDirectBalanceMutation) {
      return const AutomationAuthorizationDecision.deny(
        deniedReasonCode: 'DENIED_DIRECT_BALANCE_MUTATION',
        reasonVi:
            'Tự động hóa không được phép thay đổi trực tiếp số dư ví; phải qua xác nhận hoặc sổ cái được ủy quyền.',
      );
    }
    if (isProvenanceTampering(event)) {
      return const AutomationAuthorizationDecision.deny(
        deniedReasonCode: 'DENIED_PROVENANCE_IMMUTABLE',
        reasonVi:
            'Từ chối thao tác vì cố gắng sửa hoặc giả mạo nguồn xác thực ngân hàng.',
      );
    }
    if (hasMaliciousStructuredInput(event)) {
      return const AutomationAuthorizationDecision.deny(
        deniedReasonCode: 'DENIED_MALICIOUS_INPUT',
        reasonVi:
            'Dữ liệu đầu vào chứa khóa cấu hình nhạy cảm hoặc mã không an toàn.',
      );
    }

    // 4. Unverified notification guard
    if (event.sourceKind == AutomationEventSource.notification &&
        !event.isSourceVerified) {
      return const AutomationAuthorizationDecision.deny(
        deniedReasonCode: 'DENIED_UNVERIFIED_NOTIFICATION',
        reasonVi:
            'Thông báo chưa xác thực không được phép kích hoạt hành động tự động hóa.',
      );
    }

    // 5. Scope & family membership / role / private data boundary
    final eventFam = event.familyId?.trim() ?? '';
    final ruleFam = rule.requiredFamilyId?.trim() ?? '';
    if (rule.scope == AutomationRuleScope.personal && eventFam.isNotEmpty) {
      return const AutomationAuthorizationDecision.deny(
        deniedReasonCode: 'DENIED_SCOPE_MISMATCH',
        reasonVi:
            'Quy tắc phạm vi cá nhân không được áp dụng cho dữ liệu nhóm.',
      );
    }
    if (rule.scope == AutomationRuleScope.family &&
        ruleFam.isNotEmpty &&
        eventFam.isNotEmpty &&
        ruleFam != eventFam) {
      return const AutomationAuthorizationDecision.deny(
        deniedReasonCode: 'DENIED_FAMILY_SCOPE_MISMATCH',
        reasonVi: 'Sự kiện thuộc không gian nhóm khác với quy tắc đã gắn.',
      );
    }

    final targetFamilyId = eventFam.isNotEmpty ? eventFam : ruleFam;
    if (rule.scope == AutomationRuleScope.family || targetFamilyId.isNotEmpty) {
      if (targetFamilyId.isEmpty) {
        return const AutomationAuthorizationDecision.deny(
          deniedReasonCode: 'DENIED_MISSING_FAMILY_ID',
          reasonVi: 'Thiếu mã nhóm hợp lệ cho hành động phạm vi gia đình.',
        );
      }
      final membership = context.familyMemberships[targetFamilyId];
      if (membership == null ||
          !membership.isActive ||
          membership.role == AutomationMemberRole.removed ||
          membership.userId.trim() != context.activeUid.trim()) {
        return const AutomationAuthorizationDecision.deny(
          deniedReasonCode: 'DENIED_FAMILY_MEMBERSHIP_REVOKED',
          reasonVi:
              'Bạn không còn là thành viên hoạt động của nhóm này nên quyền tự động hóa đã bị thu hồi.',
        );
      }
      if (event.requestsPrivateFamilyRead) {
        return const AutomationAuthorizationDecision.deny(
          deniedReasonCode: 'DENIED_PRIVATE_FAMILY_DATA',
          reasonVi:
              'Quy tắc tự động hóa không được phép đọc dữ liệu riêng tư của nhóm/thành viên.',
        );
      }
      if (!membership.canReadShared ||
          (rule.actionKind == AutomationActionKind.promptSplitGroupBill &&
              !membership.canWriteShared)) {
        return const AutomationAuthorizationDecision.deny(
          deniedReasonCode: 'DENIED_FAMILY_ROLE_CAPABILITY',
          reasonVi:
              'Vai trò hiện tại trong nhóm không đủ quyền thực hiện hành động này.',
        );
      }
    } else if (event.requestsPrivateFamilyRead) {
      return const AutomationAuthorizationDecision.deny(
        deniedReasonCode: 'DENIED_PRIVATE_FAMILY_DATA',
        reasonVi:
            'Quy tắc tự động hóa không được phép truy cập dữ liệu riêng tư nhóm.',
      );
    }

    // 6. Action capability boundary
    final requiredCap = requiredCapabilityForAction(rule.actionKind);
    if (!context.capabilities.contains(requiredCap)) {
      return AutomationAuthorizationDecision.deny(
        deniedReasonCode: 'DENIED_MISSING_CAPABILITY',
        reasonVi:
            'Tài khoản thiếu quyền thực thi hành động "${rule.actionKind.labelVi}".',
      );
    }

    // 7. Wallet ownership validation
    final sourceWalletId = (event.walletId?.trim().isNotEmpty ?? false)
        ? event.walletId!.trim()
        : (rule.targetWalletId?.trim() ?? '');
    if (sourceWalletId.isNotEmpty &&
        !_isOwnedActiveWallet(sourceWalletId, context)) {
      return const AutomationAuthorizationDecision.deny(
        deniedReasonCode: 'DENIED_INVALID_WALLET_OWNERSHIP',
        reasonVi:
            'Ví nguồn không tồn tại, đang bị đóng băng hoặc không thuộc chủ sở hữu.',
      );
    }
    final destWalletId = event.targetWalletId?.trim() ?? '';
    if (destWalletId.isNotEmpty &&
        !_isOwnedActiveWallet(destWalletId, context)) {
      return const AutomationAuthorizationDecision.deny(
        deniedReasonCode: 'DENIED_INVALID_TARGET_WALLET_OWNERSHIP',
        reasonVi: 'Ví đích không hợp lệ hoặc không thuộc quyền sở hữu của bạn.',
      );
    }

    final mustConfirm = rule.actionKind.isFinancialAction
        ? true
        : rule.requiresUserConfirmation;

    return AutomationAuthorizationDecision.allow(
      requiresUserConfirmation: mustConfirm,
      requiresLedgerService: rule.actionKind.isFinancialAction,
    );
  }

  /// Final P0 authorization checkpoint right before executing/confirming an action.
  static AutomationAuthorizationDecision authorizeActionExecution({
    required AutomationRuleEntity rule,
    required AutomationDomainEvent event,
    required AutomationExecutionContext context,
    required bool isUserConfirmed,
    String? explicitWalletId,
  }) {
    final baseDecision = authorizeEvaluation(
      rule: rule,
      event: event,
      context: context,
    );
    if (!baseDecision.allowed) return baseDecision;

    final resolvedWallet = (explicitWalletId?.trim().isNotEmpty ?? false)
        ? explicitWalletId!.trim()
        : ((event.walletId?.trim().isNotEmpty ?? false)
              ? event.walletId!.trim()
              : (rule.targetWalletId?.trim() ?? ''));

    if (rule.actionKind.isFinancialAction) {
      if (resolvedWallet.isNotEmpty &&
          !_isOwnedActiveWallet(resolvedWallet, context)) {
        return const AutomationAuthorizationDecision.deny(
          deniedReasonCode: 'DENIED_INVALID_WALLET_OWNERSHIP',
          reasonVi:
              'Ví tài chính không hợp lệ hoặc không thuộc sở hữu của bạn.',
        );
      }
      if (!isUserConfirmed && !context.hasAuthorizedLedgerService) {
        return const AutomationAuthorizationDecision.deny(
          deniedReasonCode: 'DENIED_CONFIRMATION_REQUIRED',
          reasonVi:
              'Hành động tài chính chỉ được tạo nháp chờ xác nhận hoặc đi qua dịch vụ sổ cái được ủy quyền.',
        );
      }
      if (!isUserConfirmed &&
          context.hasAuthorizedLedgerService &&
          !context.capabilities.contains(
            AutomationCapability.executeLedgerViaService,
          )) {
        return const AutomationAuthorizationDecision.deny(
          deniedReasonCode: 'DENIED_MISSING_LEDGER_CAPABILITY',
          reasonVi: 'Thiếu quyền ghi sổ cái tự động cho hành động tài chính.',
        );
      }
    }

    return AutomationAuthorizationDecision.allow(
      requiresUserConfirmation: !isUserConfirmed,
      requiresLedgerService: rule.actionKind.isFinancialAction,
    );
  }

  static bool _isOwnedActiveWallet(
    String walletId,
    AutomationExecutionContext context,
  ) {
    for (final wallet in context.ownedWallets) {
      if (wallet.id == walletId &&
          wallet.ownerId.trim() == context.activeUid.trim() &&
          !wallet.isFrozen) {
        return true;
      }
    }
    return false;
  }
}
