import 'package:equatable/equatable.dart';

import '../entities/automation_entities.dart';
import 'automation_authorization_guard.dart';
import 'automation_execution_scheduler.dart';
import 'automation_privacy_redactor.dart';
import 'automation_rule_validator.dart';

class AutomationEvaluationBatch extends Equatable {
  final List<AutomationActionSuggestion> suggestions;
  final List<AutomationAuditEntry> audits;
  final List<String> executedActions;
  final List<String> skippedActions;
  final List<String> deniedReasons;

  const AutomationEvaluationBatch({
    required this.suggestions,
    required this.audits,
    this.executedActions = const <String>[],
    this.skippedActions = const <String>[],
    this.deniedReasons = const <String>[],
  });

  @override
  List<Object?> get props => [
    suggestions,
    audits,
    executedActions,
    skippedActions,
    deniedReasons,
  ];
}

/// Event-driven cross-module Smart Automation Engine (Section 20 + M13.01–M13.04).
///
/// Pipeline:
/// `DomainEvent -> LoopGuard -> SchemaValidator -> AuthorizationGuard -> ConditionDSL -> ActionDraft -> ImmutableAudit`
abstract final class SmartAutomationEngine {
  static final DateTime _defaultSeedTimestamp = DateTime.utc(2026, 1, 1);

  static List<AutomationRuleEntity> defaultRulesForUser(String userId) {
    return <AutomationRuleEntity>[
      AutomationRuleEntity(
        id: 'auto_salary_budget',
        ownerId: userId,
        scope: AutomationRuleScope.personal,
        nameVi: 'Nhận lương -> Đề xuất phân bổ ngân sách',
        descriptionVi:
            'Khi ghi nhận khoản lương từ 5.000.000 ₫, gợi ý chia vào ngân sách tháng hoặc 6 chiếc lọ.',
        triggerKind: AutomationTriggerKind.incomeSalaryReceived,
        actionKind: AutomationActionKind.suggestSalaryBudgetAllocation,
        minAmountMinor: 5000000,
        priority: 10,
        createdAt: _defaultSeedTimestamp,
        updatedAt: _defaultSeedTimestamp,
      ),
      AutomationRuleEntity(
        id: 'auto_fuel_vehicle',
        ownerId: userId,
        scope: AutomationRuleScope.personal,
        nameVi: 'Đổ xăng -> Ghi nhật ký nhiên liệu xe',
        descriptionVi:
            'Khi chi tiền xăng/trạm sạc, gợi ý gắn vào chiếc xe đang sử dụng để tính chi phí ₫/km.',
        triggerKind: AutomationTriggerKind.fuelExpenseLogged,
        actionKind: AutomationActionKind.logVehicleFuelCost,
        minAmountMinor: 20000,
        priority: 20,
        createdAt: _defaultSeedTimestamp,
        updatedAt: _defaultSeedTimestamp,
      ),
      AutomationRuleEntity(
        id: 'auto_oil_maintenance',
        ownerId: userId,
        scope: AutomationRuleScope.personal,
        nameVi: 'Thay dầu -> Cập nhật chu kỳ bảo dưỡng xe',
        descriptionVi:
            'Khi thanh toán thay nhớt/bảo dưỡng, gợi ý cập nhật mốc ODO phụ tùng tương ứng.',
        triggerKind: AutomationTriggerKind.oilChangeLogged,
        actionKind: AutomationActionKind.updateVehicleMaintenanceCycle,
        minAmountMinor: 50000,
        priority: 30,
        createdAt: _defaultSeedTimestamp,
        updatedAt: _defaultSeedTimestamp,
      ),
      AutomationRuleEntity(
        id: 'auto_utility_bill',
        ownerId: userId,
        scope: AutomationRuleScope.personal,
        nameVi: 'Thanh toán điện/nước -> Gạch hóa đơn định kỳ',
        descriptionVi:
            'Tự động gợi ý đánh dấu đã đóng hóa đơn điện, nước, internet của kỳ hiện tại.',
        triggerKind: AutomationTriggerKind.utilityBillPaid,
        actionKind: AutomationActionKind.markRecurringBillPaid,
        minAmountMinor: 30000,
        priority: 40,
        createdAt: _defaultSeedTimestamp,
        updatedAt: _defaultSeedTimestamp,
      ),
      AutomationRuleEntity(
        id: 'auto_appliance_warranty',
        ownerId: userId,
        scope: AutomationRuleScope.personal,
        nameVi: 'Mua đồ điện tử/gia dụng -> Lưu bảo hành',
        descriptionVi:
            'Khi mua thiết bị từ 500.000 ₫, gợi ý lưu hạn bảo hành 12-24 tháng để nhắc trước khi hết hạn.',
        triggerKind: AutomationTriggerKind.appliancePurchased,
        actionKind: AutomationActionKind.promptSaveWarranty,
        minAmountMinor: 500000,
        priority: 50,
        createdAt: _defaultSeedTimestamp,
        updatedAt: _defaultSeedTimestamp,
      ),
      AutomationRuleEntity(
        id: 'auto_group_split',
        ownerId: userId,
        scope: AutomationRuleScope.personal,
        nameVi: 'Chi phí nhóm -> Đề xuất chia hóa đơn',
        descriptionVi:
            'Khi phát sinh bữa ăn/chuyến đi chung, gợi ý mở bảng chia tiền nhanh cho thành viên.',
        triggerKind: AutomationTriggerKind.groupExpenseDetected,
        actionKind: AutomationActionKind.promptSplitGroupBill,
        minAmountMinor: 80000,
        priority: 60,
        createdAt: _defaultSeedTimestamp,
        updatedAt: _defaultSeedTimestamp,
      ),
      AutomationRuleEntity(
        id: 'auto_budget_threshold',
        ownerId: userId,
        scope: AutomationRuleScope.personal,
        nameVi: 'Gần vượt ngân sách -> Cảnh báo chi tiêu',
        descriptionVi:
            'Cảnh báo ngay khi danh mục chạm ngưỡng 80% hạn mức tháng.',
        triggerKind: AutomationTriggerKind.budgetNearLimit,
        actionKind: AutomationActionKind.emitSpendingAlert,
        thresholdPct: 80,
        priority: 70,
        createdAt: _defaultSeedTimestamp,
        updatedAt: _defaultSeedTimestamp,
      ),
      AutomationRuleEntity(
        id: 'auto_doc_expiry',
        ownerId: userId,
        scope: AutomationRuleScope.personal,
        nameVi: 'Giấy tờ sắp hết hạn -> Tạo lời nhắc gia hạn',
        descriptionVi:
            'Nhắc trước 30 ngày đối với CCCD, bằng lái, hộ chiếu, bảo hiểm xe và đăng kiểm.',
        triggerKind: AutomationTriggerKind.documentExpiringSoon,
        actionKind: AutomationActionKind.createExpiryReminder,
        leadDays: 30,
        priority: 80,
        createdAt: _defaultSeedTimestamp,
        updatedAt: _defaultSeedTimestamp,
      ),
      AutomationRuleEntity(
        id: 'auto_event_upcoming',
        ownerId: userId,
        scope: AutomationRuleScope.personal,
        nameVi: 'Sự kiện sắp bắt đầu -> Hiển thị thông báo',
        descriptionVi:
            'Nhắc lịch họp và công việc quan trọng trước 15-30 phút.',
        triggerKind: AutomationTriggerKind.calendarEventStartingSoon,
        actionKind: AutomationActionKind.showUpcomingEventAlert,
        priority: 90,
        createdAt: _defaultSeedTimestamp,
        updatedAt: _defaultSeedTimestamp,
      ),
    ];
  }

  static String buildIdempotencyKey(
    String ruleId,
    String sourceEventId, {
    int ruleVersion = 1,
    int? occurrence,
  }) => AutomationExecutionScheduler.buildExecutionKey(
    ruleId: ruleId,
    ruleVersion: ruleVersion,
    triggerId: sourceEventId,
    occurrence: occurrence,
  );

  static AutomationEvaluationBatch evaluate({
    required AutomationDomainEvent event,
    required List<AutomationRuleEntity> rules,
    required String activeUserId,
    Set<String> allowedFamilyIds = const <String>{},
    Set<String> processedIdempotencyKeys = const <String>{},
    AutomationExecutionContext? executionContext,
    bool enforceQuietHours = false,
  }) {
    final context =
        executionContext ??
        AutomationExecutionContext(
          activeUid: activeUserId,
          familyMemberships: <String, AutomationFamilyMembership>{
            for (final famId in allowedFamilyIds)
              famId: AutomationFamilyMembership(
                familyId: famId,
                userId: activeUserId,
              ),
          },
        );

    final suggestions = <AutomationActionSuggestion>[];
    final audits = <AutomationAuditEntry>[];
    final executedActions = <String>[];
    final skippedActions = <String>[];
    final deniedReasons = <String>[];

    // 1. Loop Guard: Never allow automation-generated actions or chained depth >= 1 to re-trigger!
    if (event.originatedFromAutomation || event.automationDepth >= 1) {
      final redactedTitle = AutomationPrivacyRedactor.redact(event.title);
      audits.add(
        AutomationAuditEntry(
          auditId: 'aud_loop_${event.eventId}',
          idempotencyKey: 'loop_${event.eventId}',
          ruleId: 'loop_guard',
          sourceEventId: event.eventId,
          actorUserId: context.activeUid,
          actionKind: AutomationActionKind.emitSpendingAlert,
          status: AutomationAuditStatus.blockedLoopGuard,
          summaryVi: 'Chặn vòng lặp tự động hóa cho sự kiện "$redactedTitle".',
          timestamp: event.occurredAt,
          deniedReasonCode: 'LOOP_GUARD_AUTOMATION_ORIGIN',
          skippedActions: <String>['loop:${event.eventId}'],
        ),
      );
      skippedActions.add('loop:${event.eventId}');
      deniedReasons.add('Chặn vòng lặp tự động hóa.');
      return AutomationEvaluationBatch(
        suggestions: suggestions,
        audits: audits,
        executedActions: executedActions,
        skippedActions: skippedActions,
        deniedReasons: deniedReasons,
      );
    }

    // Check rule-level circular graph before evaluating
    final hasCycle = AutomationRuleValidator.hasCircularDependency(rules);
    final orderedRules = List<AutomationRuleEntity>.from(rules)
      ..sort((a, b) => a.priority.compareTo(b.priority));

    for (final rule in orderedRules) {
      if (!rule.enabled) continue;
      if (rule.triggerKind != event.triggerKind) continue;

      final execKey = buildIdempotencyKey(
        rule.id,
        event.eventId,
        ruleVersion: rule.version,
      );

      // Self-trigger / cycle guard
      if (hasCycle || event.causationRuleIds.contains(rule.id)) {
        audits.add(
          AutomationAuditEntry(
            auditId: 'aud_loop_$execKey',
            idempotencyKey: execKey,
            ruleId: rule.id,
            ruleVersion: rule.version,
            sourceEventId: event.eventId,
            actorUserId: context.activeUid,
            actionKind: rule.actionKind,
            status: AutomationAuditStatus.blockedLoopGuard,
            summaryVi:
                'Chặn quy tắc "${rule.nameVi}" do phát hiện chu kỳ phụ thuộc lặp.',
            timestamp: event.occurredAt,
            executionKey: execKey,
            deniedReasonCode: 'CIRCULAR_DEPENDENCY_BLOCKED',
            skippedActions: <String>[execKey],
          ),
        );
        skippedActions.add(execKey);
        deniedReasons.add('Phát hiện chu kỳ phụ thuộc lặp.');
        continue;
      }

      // 2. Idempotency Guard
      if (processedIdempotencyKeys.contains(execKey)) {
        audits.add(
          AutomationAuditEntry(
            auditId: 'aud_dup_$execKey',
            idempotencyKey: execKey,
            ruleId: rule.id,
            ruleVersion: rule.version,
            sourceEventId: event.eventId,
            actorUserId: context.activeUid,
            actionKind: rule.actionKind,
            status: AutomationAuditStatus.skippedDuplicate,
            summaryVi: 'Bỏ qua thực thi trùng quy tắc "${rule.nameVi}".',
            timestamp: event.occurredAt,
            executionKey: execKey,
            skippedActions: <String>[execKey],
          ),
        );
        skippedActions.add(execKey);
        continue;
      }

      // 3. Schema Fail-Closed Check
      final schemaValidation = AutomationRuleValidator.validateRule(rule);
      if (rule.isDisabledDueToInvalidSchema || !schemaValidation.isValid) {
        final msg =
            schemaValidation.primaryMessageVi ??
            rule.validationErrorVi ??
            'Quy tắc không hợp lệ theo schema an toàn.';
        audits.add(
          AutomationAuditEntry(
            auditId: 'aud_inv_$execKey',
            idempotencyKey: execKey,
            ruleId: rule.id,
            ruleVersion: rule.version,
            sourceEventId: event.eventId,
            actorUserId: context.activeUid,
            actionKind: rule.actionKind,
            status: AutomationAuditStatus.blockedInvalidRule,
            summaryVi: 'Dừng quy tắc "${rule.nameVi}": $msg',
            timestamp: event.occurredAt,
            executionKey: execKey,
            deniedReasonCode: 'INVALID_RULE_SCHEMA',
            redactedErrorVi: AutomationPrivacyRedactor.redactErrorSummary(msg),
            skippedActions: <String>[execKey],
          ),
        );
        skippedActions.add(execKey);
        deniedReasons.add(msg);
        continue;
      }

      // 4. P0 Authorization Guard (Scope, UID, Role, Capability, AccountDeletion, Wallet, Source)
      final auth = AutomationAuthorizationGuard.authorizeEvaluation(
        rule: rule,
        event: event,
        context: context,
      );
      if (!auth.allowed) {
        final denyReason =
            auth.reasonVi ??
            'Từ chối quy tắc "${rule.nameVi}" do vượt phạm vi quyền truy cập.';
        final status = switch (auth.deniedReasonCode) {
          'DENIED_UNVERIFIED_NOTIFICATION' =>
            AutomationAuditStatus.blockedUnverifiedSource,
          'DENIED_INVALID_RULE' => AutomationAuditStatus.blockedInvalidRule,
          _ => AutomationAuditStatus.blockedPermission,
        };
        audits.add(
          AutomationAuditEntry(
            auditId: 'aud_perm_$execKey',
            idempotencyKey: execKey,
            ruleId: rule.id,
            ruleVersion: rule.version,
            sourceEventId: event.eventId,
            actorUserId: context.activeUid,
            actionKind: rule.actionKind,
            status: status,
            summaryVi: denyReason,
            timestamp: event.occurredAt,
            executionKey: execKey,
            deniedReasonCode: auth.deniedReasonCode,
            redactedErrorVi: AutomationPrivacyRedactor.redactErrorSummary(
              denyReason,
            ),
            skippedActions: <String>[execKey],
          ),
        );
        skippedActions.add(execKey);
        deniedReasons.add(denyReason);
        continue;
      }

      // 5. Bounded Condition DSL Validator
      if (!AutomationRuleValidator.evaluateConditions(rule, event)) {
        continue;
      }

      // 6. Quiet Hours Deferral (when enforced)
      if (enforceQuietHours &&
          rule.respectQuietHours &&
          rule.actionKind.isQuietHoursDeferrable &&
          AutomationExecutionScheduler.isWithinQuietHours(
            timestamp: event.occurredAt,
            startHour: rule.quietHoursStartHour,
            endHour: rule.quietHoursEndHour,
          )) {
        audits.add(
          AutomationAuditEntry(
            auditId: 'aud_quiet_$execKey',
            idempotencyKey: execKey,
            ruleId: rule.id,
            ruleVersion: rule.version,
            sourceEventId: event.eventId,
            actorUserId: context.activeUid,
            actionKind: rule.actionKind,
            status: AutomationAuditStatus.deferredQuietHours,
            summaryVi: 'Hoãn "${rule.nameVi}" sang sau khung giờ yên tĩnh.',
            timestamp: event.occurredAt,
            executionKey: execKey,
            skippedActions: <String>[execKey],
          ),
        );
        skippedActions.add(execKey);
        continue;
      }

      // 7. Build Confirmation-First Action Suggestion + Traceable Immutable Audit
      final suggestion = _buildSuggestion(
        rule,
        event,
        execKey,
        requiresUserConfirmation: auth.requiresUserConfirmation,
      );
      final opId = 'op_$execKey';
      suggestions.add(suggestion);
      executedActions.add(suggestion.suggestionId);
      audits.add(
        AutomationAuditEntry(
          auditId: 'aud_sug_$execKey',
          idempotencyKey: execKey,
          ruleId: rule.id,
          ruleVersion: rule.version,
          sourceEventId: event.eventId,
          actorUserId: context.activeUid,
          actionKind: rule.actionKind,
          status: AutomationAuditStatus.suggested,
          summaryVi: suggestion.headlineVi,
          timestamp: event.occurredAt,
          actionId: suggestion.suggestionId,
          operationId: opId,
          executionKey: execKey,
          executedActions: <String>[suggestion.suggestionId],
        ),
      );
    }

    return AutomationEvaluationBatch(
      suggestions: suggestions,
      audits: audits,
      executedActions: executedActions,
      skippedActions: skippedActions,
      deniedReasons: deniedReasons,
    );
  }

  /// Zero-mutation dry-run simulation against fixture events & rules (M13.04).
  static AutomationDryRunReport simulateDryRun({
    required List<AutomationDomainEvent> fixtureEvents,
    required List<AutomationRuleEntity> rules,
    required String activeUserId,
    Set<String> allowedFamilyIds = const <String>{},
    AutomationExecutionContext? executionContext,
    DateTime? simulatedAt,
  }) {
    final matchedRecords = <AutomationDryRunMatchedRecord>[];
    final plannedActions = <AutomationActionSuggestion>[];
    final skippedRecords = <AutomationDryRunSkippedRecord>[];
    final simProcessed = <String>{};
    final rulesById = <String, AutomationRuleEntity>{
      for (final r in rules) r.id: r,
    };

    for (final event in fixtureEvents) {
      final batch = evaluate(
        event: event,
        rules: rules,
        activeUserId: activeUserId,
        allowedFamilyIds: allowedFamilyIds,
        processedIdempotencyKeys: simProcessed,
        executionContext: executionContext,
      );
      for (final sug in batch.suggestions) {
        simProcessed.add(sug.idempotencyKey);
        plannedActions.add(sug);
        final rule = rulesById[sug.ruleId];
        matchedRecords.add(
          AutomationDryRunMatchedRecord(
            eventId: event.eventId,
            ruleId: sug.ruleId,
            ruleVersion: sug.ruleVersion,
            ruleNameVi: rule?.nameVi ?? sug.ruleId,
            matchedConditionsSummaryVi: _describeMatchedConditions(rule, event),
            plannedActionKind: sug.actionKind,
            plannedHeadlineVi: sug.headlineVi,
            requiresUserConfirmation: sug.requiresUserConfirmation,
          ),
        );
      }
      for (final audit in batch.audits) {
        if (audit.status != AutomationAuditStatus.suggested) {
          skippedRecords.add(
            AutomationDryRunSkippedRecord(
              eventId: audit.sourceEventId,
              ruleId: audit.ruleId,
              reasonCode: audit.deniedReasonCode ?? audit.status.name,
              reasonVi: audit.summaryVi,
            ),
          );
        }
      }
    }

    return AutomationDryRunReport(
      simulatedAt: simulatedAt ?? DateTime.now(),
      totalEventsEvaluated: fixtureEvents.length,
      totalRulesEvaluated: rules.length,
      matchedRecords: List<AutomationDryRunMatchedRecord>.unmodifiable(
        matchedRecords,
      ),
      plannedActions: List<AutomationActionSuggestion>.unmodifiable(
        plannedActions,
      ),
      skippedOrDeniedRecords: List<AutomationDryRunSkippedRecord>.unmodifiable(
        skippedRecords,
      ),
      mutatedRepository: false,
    );
  }

  static String _describeMatchedConditions(
    AutomationRuleEntity? rule,
    AutomationDomainEvent event,
  ) {
    if (rule == null) return 'Khớp sự kiện ${event.triggerKind.labelVi}';
    final parts = <String>[rule.triggerKind.labelVi];
    if (rule.minAmountMinor > 0) {
      parts.add('số tiền >= ${rule.minAmountMinor} ₫');
    }
    if (rule.triggerKind == AutomationTriggerKind.budgetNearLimit) {
      parts.add('đạt >= ${rule.thresholdPct}% hạn mức');
    }
    if (rule.conditions.isNotEmpty) {
      parts.add('${rule.conditions.length} điều kiện bổ sung');
    }
    return parts.join(' · ');
  }

  static AutomationActionSuggestion _buildSuggestion(
    AutomationRuleEntity rule,
    AutomationDomainEvent event,
    String execKey, {
    required bool requiresUserConfirmation,
  }) {
    final safeTitle = AutomationPrivacyRedactor.redact(event.title);
    final (
      headline,
      detail,
      defaultRoute,
      supportsUndo,
    ) = switch (rule.actionKind) {
      AutomationActionKind.suggestSalaryBudgetAllocation => (
        'Phân bổ khoản thu "$safeTitle" vào Ngân sách',
        'Áp dụng quy tắc 50/30/20 hoặc 6 Chiếc Lọ cho khoản thu vừa nhận.',
        '/wealth-tools?tab=fire',
        true,
      ),
      AutomationActionKind.logVehicleFuelCost => (
        'Gắn "$safeTitle" vào Nhật ký Nhiên liệu Xe',
        'Cập nhật mức tiêu hao nhiên liệu và chi phí ₫/km của phương tiện.',
        '/assets',
        true,
      ),
      AutomationActionKind.updateVehicleMaintenanceCycle => (
        'Cập nhật mốc ODO bảo dưỡng cho "$safeTitle"',
        'Đặt lại bộ đếm km thay dầu/phụ tùng để nhận nhắc nhở chính xác.',
        '/assets',
        true,
      ),
      AutomationActionKind.markRecurringBillPaid => (
        'Gạch nợ kỳ hóa đơn "$safeTitle"',
        'Đánh dấu đã thanh toán và đẩy ngày đến hạn sang kỳ tiếp theo.',
        '/assets',
        true,
      ),
      AutomationActionKind.promptSaveWarranty => (
        'Lưu phiếu bảo hành cho "$safeTitle"',
        'Theo dõi ngày hết hạn bảo hành trong mục Thuê bao & Bảo hành.',
        '/subscriptions-warranty',
        true,
      ),
      AutomationActionKind.promptSplitGroupBill => (
        'Chia hóa đơn "$safeTitle" cho nhóm',
        'Mở nhanh bảng chia đều hoặc chia theo phần cho thành viên.',
        '/family',
        true,
      ),
      AutomationActionKind.emitSpendingAlert => (
        'Cảnh báo: "$safeTitle" đạt ${event.budgetUsedPct}% ngân sách',
        'Kiểm tra hạn mức còn lại để giữ nhịp chi tiêu an toàn cuối tháng.',
        '/finance',
        false,
      ),
      AutomationActionKind.createExpiryReminder => (
        'Nhắc gia hạn "$safeTitle" (còn ${event.daysUntilExpiry} ngày)',
        'Tạo lịch nhắc chuẩn bị hồ sơ gia hạn đúng hạn.',
        '/family-documents',
        true,
      ),
      AutomationActionKind.showUpcomingEventAlert => (
        'Sắp diễn ra sau ${event.minutesUntilStart} phút: "$safeTitle"',
        'Mở chi tiết sự kiện và danh sách việc liên quan.',
        '/planning',
        false,
      ),
    };

    final resolvedRoute =
        rule.targetRouteOverride != null &&
            AutomationRuleValidator.allowedInternalRoutes.contains(
              rule.targetRouteOverride,
            )
        ? rule.targetRouteOverride!
        : defaultRoute;

    final resolvedWalletId = (event.walletId?.trim().isNotEmpty ?? false)
        ? event.walletId!.trim()
        : rule.targetWalletId;

    return AutomationActionSuggestion(
      suggestionId: 'sug_$execKey',
      idempotencyKey: execKey,
      ruleId: rule.id,
      ruleVersion: rule.version,
      sourceEventId: event.eventId,
      actionKind: rule.actionKind,
      headlineVi: headline,
      detailVi: detail,
      targetRoute: resolvedRoute,
      payload: <String, Object?>{
        'amountMinor': event.amountMinor,
        'title': safeTitle,
        if (event.categoryName != null) 'categoryName': event.categoryName,
        if (event.vehicleId != null) 'vehicleId': event.vehicleId,
        if (event.familyId != null) 'familyId': event.familyId,
        if (resolvedWalletId != null) 'walletId': resolvedWalletId,
        'requiresUserConfirmation': requiresUserConfirmation,
      },
      requiresUserConfirmation: requiresUserConfirmation,
      supportsUndo: supportsUndo,
      createdAt: event.occurredAt,
    );
  }
}
