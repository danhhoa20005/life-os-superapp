import '../entities/automation_entities.dart';

/// Pure-Dart Local Behavior Template Recommender (M13.05).
///
/// Generates transparent, opt-out-friendly automation templates solely from
/// on-device signals (zero forced cloud AI). Every template starts disabled
/// (`enabled: false`), includes `explainWhyVi`, supports dry-run preview,
/// and surfaces unsupported actions explicitly.
abstract final class AutomationTemplateService {
  static List<AutomationTemplateRecommendation> buildRecommendations({
    required String userId,
    required AutomationLocalBehaviorSignals signals,
    List<AutomationRuleEntity> existingRules = const <AutomationRuleEntity>[],
    bool includeUnsupportedPreview = false,
    DateTime? now,
  }) {
    if (!signals.personalizationOptIn) {
      return const <AutomationTemplateRecommendation>[];
    }

    final refNow = now ?? DateTime.now();
    final existingIds = existingRules.map((r) => r.id).toSet();
    final recommendations = <AutomationTemplateRecommendation>[];

    // 1. Budget Allocation / Threshold Template
    if (signals.salaryDepositsObserved > 0 ||
        signals.nearLimitBudgetCount > 0) {
      final minSalary = signals.averageSalaryMinor >= 3000000
          ? signals.averageSalaryMinor
          : 5000000;
      recommendations.add(
        AutomationTemplateRecommendation(
          templateId: 'tpl_budget_smart_alloc',
          category: AutomationTemplateCategory.budget,
          titleVi: 'Mẫu Ngân sách: Chia lương tự động (Chờ xác nhận)',
          descriptionVi:
              'Đề xuất phân bổ vào các hũ chi tiêu ngay khi có khoản thu >= ${_formatVndCompact(minSalary)}.',
          explainWhyVi: signals.salaryDepositsObserved > 0
              ? 'Gợi ý cục bộ vì bạn có ${signals.salaryDepositsObserved} lần nhận thu nhập định kỳ trên máy.'
              : 'Gợi ý cục bộ vì có ${signals.nearLimitBudgetCount} danh mục từng chạm ngưỡng 80% ngân sách.',
          isSupported: true,
          proposedRule: AutomationRuleEntity(
            id: 'tpl_rule_budget_alloc',
            ownerId: userId,
            scope: AutomationRuleScope.personal,
            nameVi: 'Nhận lương -> Gợi ý chia ngân sách',
            descriptionVi:
                'Tạo nháp đề xuất phân bổ ngân sách an toàn cần bạn xác nhận.',
            triggerKind: AutomationTriggerKind.incomeSalaryReceived,
            actionKind: AutomationActionKind.suggestSalaryBudgetAllocation,
            enabled: false,
            requiresUserConfirmation: true,
            minAmountMinor: minSalary,
            isTemplateDerived: true,
            createdAt: refNow,
            updatedAt: refNow,
          ),
        ),
      );
    }

    // 2. Document / Bill Reminder Template
    if (signals.expiringDocumentCount > 0 || !signals.hasSufficientData) {
      recommendations.add(
        AutomationTemplateRecommendation(
          templateId: 'tpl_reminder_expiry',
          category: AutomationTemplateCategory.reminder,
          titleVi: 'Mẫu Nhắc hạn: Giấy tờ & Hóa đơn quan trọng',
          descriptionVi:
              'Nhắc trước 30 ngày cho CCCD, bảo hiểm xe và đăng kiểm.',
          explainWhyVi: signals.expiringDocumentCount > 0
              ? 'Gợi ý cục bộ vì bạn đang theo dõi ${signals.expiringDocumentCount} giấy tờ sắp tới hạn.'
              : 'Chưa có đủ dữ liệu thói quen trên máy — đây là mẫu nhắc hạn an toàn không tác động tiền tệ để bạn tự bật khi cần.',
          isSupported: true,
          proposedRule: AutomationRuleEntity(
            id: 'tpl_rule_doc_reminder',
            ownerId: userId,
            scope: AutomationRuleScope.personal,
            nameVi: 'Nhắc hạn giấy tờ trước 30 ngày',
            descriptionVi:
                'Chỉ tạo nhắc nhở cục bộ, tôn trọng khung giờ yên tĩnh 22h–07h.',
            triggerKind: AutomationTriggerKind.documentExpiringSoon,
            actionKind: AutomationActionKind.createExpiryReminder,
            enabled: false,
            requiresUserConfirmation: true,
            leadDays: 30,
            isTemplateDerived: true,
            createdAt: refNow,
            updatedAt: refNow,
          ),
        ),
      );
    }

    // 3. Merchant Mapping Template (e.g., fuel / EVN recurring bill)
    if (signals.topRecurringMerchants.isNotEmpty ||
        signals.fuelTransactionCount > 0) {
      final merchantSample = signals.topRecurringMerchants.isNotEmpty
          ? signals.topRecurringMerchants.first
          : 'Petrolimex';
      recommendations.add(
        AutomationTemplateRecommendation(
          templateId: 'tpl_merchant_mapping',
          category: AutomationTemplateCategory.merchantMapping,
          titleVi:
              'Mẫu Phân loại: Gắn nhật ký xe theo điểm chi "$merchantSample"',
          descriptionVi:
              'Khi phát sinh chi phí từ "$merchantSample", gợi ý gắn vào chi phí nhiên liệu xe.',
          explainWhyVi:
              'Gợi ý cục bộ từ lịch sử giao dịch trên thiết bị với điểm chi "$merchantSample".',
          isSupported: true,
          proposedRule: AutomationRuleEntity(
            id: 'tpl_rule_merchant_fuel',
            ownerId: userId,
            scope: AutomationRuleScope.personal,
            nameVi: 'Điểm chi $merchantSample -> Nhật ký xe',
            descriptionVi:
                'Đối chiếu điểm chi quen thuộc để đề xuất gắn nhật ký phương tiện.',
            triggerKind: AutomationTriggerKind.fuelExpenseLogged,
            actionKind: AutomationActionKind.logVehicleFuelCost,
            enabled: false,
            requiresUserConfirmation: true,
            minAmountMinor: 20000,
            conditions: <AutomationCondition>[
              AutomationCondition.typed(
                field: AutomationConditionField.merchant,
                op: AutomationConditionOperator.contains,
                value: merchantSample,
              ),
            ],
            isTemplateDerived: true,
            createdAt: refNow,
            updatedAt: refNow,
          ),
        ),
      );
    } else if (!signals.hasSufficientData) {
      // Cold-start / no-data safe non-financial template
      recommendations.add(
        AutomationTemplateRecommendation(
          templateId: 'tpl_starter_budget_alert',
          category: AutomationTemplateCategory.budget,
          titleVi: 'Mẫu Khởi đầu: Cảnh báo khi chi chạm 80% hạn mức',
          descriptionVi:
              'Chỉ gửi cảnh báo đọc-chỉ khi danh mục gần vượt ngân sách tháng.',
          explainWhyVi:
              'Chưa có đủ lịch sử chi tiêu — mẫu này không tạo giao dịch và bạn có thể tắt bất cứ lúc nào.',
          isSupported: true,
          proposedRule: AutomationRuleEntity(
            id: 'tpl_rule_starter_alert',
            ownerId: userId,
            scope: AutomationRuleScope.personal,
            nameVi: 'Cảnh báo ngưỡng 80% ngân sách',
            descriptionVi:
                'Chỉ thông báo kiểm soát chi tiêu, không thay đổi số dư.',
            triggerKind: AutomationTriggerKind.budgetNearLimit,
            actionKind: AutomationActionKind.emitSpendingAlert,
            enabled: false,
            requiresUserConfirmation: true,
            thresholdPct: 80,
            isTemplateDerived: true,
            createdAt: refNow,
            updatedAt: refNow,
          ),
        ),
      );
    }

    if (includeUnsupportedPreview) {
      recommendations.add(
        AutomationTemplateRecommendation(
          templateId: 'tpl_unsupported_auto_transfer',
          category: AutomationTemplateCategory.budget,
          titleVi: 'Chuyển khoản ngân hàng tự động không cần xác nhận',
          descriptionVi:
              'Tự động chuyển tiền ra bên ngoài mà không qua bước duyệt của người dùng.',
          explainWhyVi:
              'Hành động này không được hỗ trợ để bảo vệ an toàn số dư tài khoản.',
          isSupported: false,
          unsupportedReasonVi:
              'Không hỗ trợ hành động tự chuyển tiền hoặc gọi URL ngoài.',
          proposedRule: AutomationRuleEntity(
            id: 'tpl_rule_unsupported',
            ownerId: userId,
            scope: AutomationRuleScope.personal,
            nameVi: 'Chuyển khoản tự động (Không hỗ trợ)',
            descriptionVi: 'Bị khóa vì chính sách an toàn tài chính.',
            triggerKind: AutomationTriggerKind.incomeSalaryReceived,
            actionKind: AutomationActionKind.suggestSalaryBudgetAllocation,
            enabled: false,
            requiresUserConfirmation: true,
            isDisabledDueToInvalidSchema: true,
            validationErrorVi:
                'Hành động tự chuyển khoản ngoài không được hỗ trợ.',
            isTemplateDerived: true,
            createdAt: refNow,
            updatedAt: refNow,
          ),
        ),
      );
    }

    return recommendations
        .where((r) => !existingIds.contains(r.proposedRule.id))
        .toList(growable: false);
  }

  static String _formatVndCompact(int amountMinor) {
    if (amountMinor >= 1000000) {
      final millions = amountMinor / 1000000.0;
      final label = millions == millions.roundToDouble()
          ? '${millions.toInt()}'
          : millions.toStringAsFixed(1);
      return '$label tr ₫';
    }
    return '$amountMinor ₫';
  }
}
