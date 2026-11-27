import 'package:equatable/equatable.dart';

import '../entities/automation_entities.dart';
import 'automation_authorization_guard.dart';
import 'automation_privacy_redactor.dart';
import 'automation_rule_validator.dart';

class AutomationSchedulerPolicy extends Equatable {
  final int maxAttempts;
  final Duration baseBackoff;
  final int maxBatchSize;
  final int maxEventsPerBurstWindow;
  final Duration burstWindow;
  final int maxAutomationDepth;
  final int quietHoursStartHour;
  final int quietHoursEndHour;

  const AutomationSchedulerPolicy({
    this.maxAttempts = 3,
    this.baseBackoff = const Duration(seconds: 5),
    this.maxBatchSize = 50,
    this.maxEventsPerBurstWindow = 100,
    this.burstWindow = const Duration(minutes: 1),
    this.maxAutomationDepth = 1,
    this.quietHoursStartHour = 22,
    this.quietHoursEndHour = 7,
  });

  @override
  List<Object?> get props => [
    maxAttempts,
    baseBackoff,
    maxBatchSize,
    maxEventsPerBurstWindow,
    burstWindow,
    maxAutomationDepth,
    quietHoursStartHour,
    quietHoursEndHour,
  ];
}

class AutomationEnqueueReport extends Equatable {
  final List<AutomationQueuedExecution> enqueued;
  final List<AutomationAuditEntry> audits;
  final int deduplicatedCount;
  final int loopBlockedCount;
  final int rateLimitedCount;
  final int quietHoursDeferredCount;

  const AutomationEnqueueReport({
    required this.enqueued,
    required this.audits,
    this.deduplicatedCount = 0,
    this.loopBlockedCount = 0,
    this.rateLimitedCount = 0,
    this.quietHoursDeferredCount = 0,
  });

  @override
  List<Object?> get props => [
    enqueued,
    audits,
    deduplicatedCount,
    loopBlockedCount,
    rateLimitedCount,
    quietHoursDeferredCount,
  ];
}

class AutomationTickResult extends Equatable {
  final List<AutomationActionSuggestion> suggestions;
  final List<AutomationAuditEntry> audits;
  final List<String> executedActions;
  final List<String> skippedActions;
  final List<String> deniedReasons;
  final int deadLetteredCount;
  final int cancelledCount;

  const AutomationTickResult({
    required this.suggestions,
    required this.audits,
    required this.executedActions,
    required this.skippedActions,
    required this.deniedReasons,
    this.deadLetteredCount = 0,
    this.cancelledCount = 0,
  });

  @override
  List<Object?> get props => [
    suggestions,
    audits,
    executedActions,
    skippedActions,
    deniedReasons,
    deadLetteredCount,
    cancelledCount,
  ];
}

/// Deterministic queue, deduplication, loop guard, retry/backoff/dead-letter,
/// batch-rate limiter, quiet hours scheduler, and disable/revoke cancellation (M13.03).
class AutomationExecutionScheduler {
  final AutomationSchedulerPolicy policy;
  final List<AutomationQueuedExecution> _queue = <AutomationQueuedExecution>[];
  final Set<String> _processedExecutionKeys = <String>{};
  final List<DateTime> _recentAcceptedTimestamps = <DateTime>[];

  AutomationExecutionScheduler({
    this.policy = const AutomationSchedulerPolicy(),
    Iterable<AutomationQueuedExecution> initialQueue =
        const <AutomationQueuedExecution>[],
    Iterable<String> initialProcessedKeys = const <String>{},
  }) {
    for (final item in initialQueue) {
      if (!_queue.any((q) => q.executionKey == item.executionKey)) {
        _queue.add(item);
      }
    }
    _processedExecutionKeys.addAll(initialProcessedKeys);
  }

  List<AutomationQueuedExecution> get queueSnapshot =>
      List<AutomationQueuedExecution>.unmodifiable(_queue);

  Set<String> get processedExecutionKeys =>
      Set<String>.unmodifiable(_processedExecutionKeys);

  static String buildExecutionKey({
    required String ruleId,
    required int ruleVersion,
    required String triggerId,
    int? occurrence,
  }) {
    final base = '$ruleId:$ruleVersion:$triggerId';
    return occurrence == null ? base : '$base:$occurrence';
  }

  static bool isWithinQuietHours({
    required DateTime timestamp,
    required int startHour,
    required int endHour,
  }) {
    final h = timestamp.hour;
    if (startHour == endHour) return false;
    if (startHour > endHour) {
      return h >= startHour || h < endHour;
    }
    return h >= startHour && h < endHour;
  }

  static DateTime nextQuietHoursEnd({
    required DateTime from,
    required int startHour,
    required int endHour,
  }) {
    if (!isWithinQuietHours(
      timestamp: from,
      startHour: startHour,
      endHour: endHour,
    )) {
      return from;
    }
    var targetDay = DateTime(from.year, from.month, from.day, endHour, 0);
    if (!targetDay.isAfter(from)) {
      targetDay = targetDay.add(const Duration(days: 1));
    }
    return targetDay;
  }

  AutomationEnqueueReport enqueueEvents({
    required List<AutomationDomainEvent> events,
    required List<AutomationRuleEntity> rules,
    required AutomationExecutionContext context,
    DateTime? now,
    int? occurrence,
  }) {
    final refNow = now ?? DateTime.now();
    final enqueued = <AutomationQueuedExecution>[];
    final audits = <AutomationAuditEntry>[];
    var deduplicatedCount = 0;
    var loopBlockedCount = 0;
    var rateLimitedCount = 0;
    var quietHoursDeferredCount = 0;

    final sortedRules = List<AutomationRuleEntity>.from(rules)
      ..sort((a, b) => a.priority.compareTo(b.priority));

    // Prune timestamps outside burst window
    final windowStart = refNow.subtract(policy.burstWindow);
    _recentAcceptedTimestamps.removeWhere((ts) => ts.isBefore(windowStart));

    for (final event in events) {
      if (event.originatedFromAutomation ||
          event.automationDepth >= policy.maxAutomationDepth) {
        loopBlockedCount++;
        audits.add(
          AutomationAuditEntry(
            auditId: 'aud_loop_${event.eventId}',
            idempotencyKey: 'loop_${event.eventId}',
            ruleId: 'loop_guard',
            sourceEventId: event.eventId,
            actorUserId: context.activeUid,
            actionKind: AutomationActionKind.emitSpendingAlert,
            status: AutomationAuditStatus.blockedLoopGuard,
            summaryVi:
                'Chặn vòng lặp tự động hóa cho sự kiện "${AutomationPrivacyRedactor.redact(event.title)}".',
            timestamp: event.occurredAt,
            deniedReasonCode: 'LOOP_GUARD_AUTOMATION_ORIGIN',
            skippedActions: <String>['loop:${event.eventId}'],
          ),
        );
        continue;
      }

      for (final rule in sortedRules) {
        if (!rule.enabled || rule.isDisabledDueToInvalidSchema) continue;
        if (rule.triggerKind != event.triggerKind) continue;

        // Self-trigger / visited rule chain check
        if (event.causationRuleIds.contains(rule.id)) {
          loopBlockedCount++;
          final execKey = buildExecutionKey(
            ruleId: rule.id,
            ruleVersion: rule.version,
            triggerId: event.eventId,
            occurrence: occurrence,
          );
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
                  'Chặn chu kỳ lặp quy tắc "${rule.nameVi}" trong chuỗi thực thi.',
              timestamp: event.occurredAt,
              executionKey: execKey,
              deniedReasonCode: 'LOOP_GUARD_CAUSATION_CYCLE',
              skippedActions: <String>[execKey],
            ),
          );
          continue;
        }

        final execKey = buildExecutionKey(
          ruleId: rule.id,
          ruleVersion: rule.version,
          triggerId: event.eventId,
          occurrence: occurrence,
        );

        // Dedup across processed & already-queued items (handles duplicate + reorder)
        if (_processedExecutionKeys.contains(execKey) ||
            _queue.any((q) => q.executionKey == execKey)) {
          deduplicatedCount++;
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
          continue;
        }

        // Burst rate-limit guard for trigger storms (e.g. 1,000 events)
        if (_recentAcceptedTimestamps.length >=
            policy.maxEventsPerBurstWindow) {
          rateLimitedCount++;
          _processedExecutionKeys.add(execKey);
          audits.add(
            AutomationAuditEntry(
              auditId: 'aud_rate_$execKey',
              idempotencyKey: execKey,
              ruleId: rule.id,
              ruleVersion: rule.version,
              sourceEventId: event.eventId,
              actorUserId: context.activeUid,
              actionKind: rule.actionKind,
              status: AutomationAuditStatus.skippedDuplicate,
              summaryVi:
                  'Giới hạn lô bảo vệ quá tải cho quy tắc "${rule.nameVi}".',
              timestamp: event.occurredAt,
              executionKey: execKey,
              deniedReasonCode: 'RATE_LIMITED_BURST',
              skippedActions: <String>[execKey],
            ),
          );
          continue;
        }

        // Authorization pre-check before queuing
        final auth = AutomationAuthorizationGuard.authorizeEvaluation(
          rule: rule,
          event: event,
          context: context,
        );
        if (!auth.allowed) {
          _processedExecutionKeys.add(execKey);
          audits.add(
            AutomationAuditEntry(
              auditId: 'aud_perm_$execKey',
              idempotencyKey: execKey,
              ruleId: rule.id,
              ruleVersion: rule.version,
              sourceEventId: event.eventId,
              actorUserId: context.activeUid,
              actionKind: rule.actionKind,
              status: _statusForDeniedCode(auth.deniedReasonCode),
              summaryVi:
                  auth.reasonVi ??
                  'Từ chối quy tắc "${rule.nameVi}" do vượt phạm vi quyền.',
              timestamp: event.occurredAt,
              executionKey: execKey,
              deniedReasonCode: auth.deniedReasonCode,
              redactedErrorVi: AutomationPrivacyRedactor.redactErrorSummary(
                auth.reasonVi ?? '',
              ),
              skippedActions: <String>[execKey],
            ),
          );
          continue;
        }

        // Conditions check
        if (!AutomationRuleValidator.evaluateConditions(rule, event)) {
          continue;
        }

        // Quiet hours scheduling
        final quietStart = rule.quietHoursStartHour;
        final quietEnd = rule.quietHoursEndHour;
        final isQuiet =
            rule.respectQuietHours &&
            rule.actionKind.isQuietHoursDeferrable &&
            isWithinQuietHours(
              timestamp: refNow,
              startHour: quietStart,
              endHour: quietEnd,
            );
        final nextAttempt = isQuiet
            ? nextQuietHoursEnd(
                from: refNow,
                startHour: quietStart,
                endHour: quietEnd,
              )
            : refNow;
        final initialStatus = isQuiet
            ? AutomationQueueItemStatus.deferredQuietHours
            : AutomationQueueItemStatus.pending;
        if (isQuiet) {
          quietHoursDeferredCount++;
        }

        final queued = AutomationQueuedExecution(
          executionKey: execKey,
          ruleId: rule.id,
          ruleVersion: rule.version,
          triggerId: event.eventId,
          occurrence: occurrence ?? 1,
          userId: context.activeUid,
          actionKind: rule.actionKind,
          familyId: event.familyId ?? rule.requiredFamilyId,
          walletId: event.walletId ?? rule.targetWalletId,
          event: event,
          status: initialStatus,
          attemptCount: 0,
          maxAttempts: policy.maxAttempts,
          enqueuedAt: refNow,
          nextAttemptAt: nextAttempt,
        );
        _queue.add(queued);
        _recentAcceptedTimestamps.add(refNow);
        enqueued.add(queued);
      }
    }

    return AutomationEnqueueReport(
      enqueued: List<AutomationQueuedExecution>.unmodifiable(enqueued),
      audits: List<AutomationAuditEntry>.unmodifiable(audits),
      deduplicatedCount: deduplicatedCount,
      loopBlockedCount: loopBlockedCount,
      rateLimitedCount: rateLimitedCount,
      quietHoursDeferredCount: quietHoursDeferredCount,
    );
  }

  /// Immediately cancels all pending/retrying/deferred queued items for [ruleId].
  /// Ensures disabling, editing, or revoking a rule prevents any queued action
  /// from running later.
  int cancelPendingForRule(
    String ruleId, {
    int? onlyBelowVersion,
    String reasonVi = 'Quy tắc đã bị tắt hoặc cập nhật phiên bản mới.',
  }) {
    var cancelled = 0;
    for (var i = 0; i < _queue.length; i++) {
      final item = _queue[i];
      if (item.ruleId != ruleId || !item.isActivePending) continue;
      if (onlyBelowVersion != null && item.ruleVersion >= onlyBelowVersion) {
        continue;
      }
      _queue[i] = item.copyWith(
        status: AutomationQueueItemStatus.cancelled,
        cancelReasonVi: reasonVi,
      );
      _processedExecutionKeys.add(item.executionKey);
      cancelled++;
    }
    return cancelled;
  }

  int cancelPendingForFamily(
    String familyId, {
    String reasonVi = 'Quyền thành viên nhóm đã bị thu hồi.',
  }) {
    var cancelled = 0;
    for (var i = 0; i < _queue.length; i++) {
      final item = _queue[i];
      if (item.familyId == familyId && item.isActivePending) {
        _queue[i] = item.copyWith(
          status: AutomationQueueItemStatus.cancelled,
          cancelReasonVi: reasonVi,
        );
        _processedExecutionKeys.add(item.executionKey);
        cancelled++;
      }
    }
    return cancelled;
  }

  int cancelPendingForUser(
    String userId, {
    String reasonVi = 'Tài khoản đang xóa hoặc không còn hoạt động.',
  }) {
    var cancelled = 0;
    for (var i = 0; i < _queue.length; i++) {
      final item = _queue[i];
      if (item.userId == userId && item.isActivePending) {
        _queue[i] = item.copyWith(
          status: AutomationQueueItemStatus.cancelled,
          cancelReasonVi: reasonVi,
        );
        _processedExecutionKeys.add(item.executionKey);
        cancelled++;
      }
    }
    return cancelled;
  }

  /// Processes up to [policy.maxBatchSize] due queued items deterministically.
  AutomationTickResult processDueQueue({
    required List<AutomationRuleEntity> rules,
    required AutomationExecutionContext context,
    DateTime? now,
    bool Function(AutomationQueuedExecution item, AutomationRuleEntity rule)?
    shouldSimulateTransientFailure,
  }) {
    final refNow = now ?? DateTime.now();
    final rulesById = <String, AutomationRuleEntity>{
      for (final r in rules) r.id: r,
    };

    final suggestions = <AutomationActionSuggestion>[];
    final audits = <AutomationAuditEntry>[];
    final executedActions = <String>[];
    final skippedActions = <String>[];
    final deniedReasons = <String>[];
    var deadLetteredCount = 0;
    var cancelledCount = 0;
    var processedInBatch = 0;

    for (var i = 0; i < _queue.length; i++) {
      if (processedInBatch >= policy.maxBatchSize) break;
      final item = _queue[i];
      if (!item.isActivePending) continue;
      if (item.nextAttemptAt.isAfter(refNow)) continue;

      processedInBatch++;

      final currentRule = rulesById[item.ruleId];
      // Re-verify rule exists, is enabled, valid, and matches version (prevents edit/disable race)
      if (currentRule == null ||
          !currentRule.enabled ||
          currentRule.isDisabledDueToInvalidSchema ||
          currentRule.version != item.ruleVersion) {
        final reason = currentRule == null
            ? 'Quy tắc không còn tồn tại.'
            : (currentRule.version != item.ruleVersion
                  ? 'Quy tắc đã nâng lên phiên bản mới trước khi chạy.'
                  : 'Quy tắc đã bị tắt trước khi thực thi.');
        _queue[i] = item.copyWith(
          status: AutomationQueueItemStatus.cancelled,
          cancelReasonVi: reason,
        );
        _processedExecutionKeys.add(item.executionKey);
        cancelledCount++;
        skippedActions.add(item.executionKey);
        deniedReasons.add(reason);
        audits.add(
          AutomationAuditEntry(
            auditId: 'aud_cancel_${item.executionKey}',
            idempotencyKey: item.executionKey,
            ruleId: item.ruleId,
            ruleVersion: item.ruleVersion,
            sourceEventId: item.triggerId,
            actorUserId: context.activeUid,
            actionKind: item.actionKind,
            status: AutomationAuditStatus.cancelledRuleDisabled,
            summaryVi: reason,
            timestamp: refNow,
            executionKey: item.executionKey,
            deniedReasonCode: 'CANCELLED_RULE_DISABLED_OR_SUPERSEDED',
            skippedActions: <String>[item.executionKey],
          ),
        );
        continue;
      }

      // Re-verify P0 Authorization Guard right before execution
      final auth = AutomationAuthorizationGuard.authorizeEvaluation(
        rule: currentRule,
        event: item.event,
        context: context,
      );
      if (!auth.allowed) {
        _queue[i] = item.copyWith(
          status: AutomationQueueItemStatus.cancelled,
          cancelReasonVi: auth.reasonVi,
        );
        _processedExecutionKeys.add(item.executionKey);
        cancelledCount++;
        skippedActions.add(item.executionKey);
        if (auth.reasonVi != null) deniedReasons.add(auth.reasonVi!);
        audits.add(
          AutomationAuditEntry(
            auditId: 'aud_auth_${item.executionKey}',
            idempotencyKey: item.executionKey,
            ruleId: currentRule.id,
            ruleVersion: currentRule.version,
            sourceEventId: item.triggerId,
            actorUserId: context.activeUid,
            actionKind: currentRule.actionKind,
            status: _statusForDeniedCode(auth.deniedReasonCode),
            summaryVi: auth.reasonVi ?? 'Từ chối thực thi do quyền truy cập.',
            timestamp: refNow,
            executionKey: item.executionKey,
            deniedReasonCode: auth.deniedReasonCode,
            redactedErrorVi: AutomationPrivacyRedactor.redactErrorSummary(
              auth.reasonVi ?? '',
            ),
            skippedActions: <String>[item.executionKey],
          ),
        );
        continue;
      }

      // Simulate or handle transient execution failure with exponential backoff & dead-letter
      final failedTransient =
          shouldSimulateTransientFailure != null &&
          shouldSimulateTransientFailure(item, currentRule);
      if (failedTransient) {
        final nextAttempts = item.attemptCount + 1;
        if (nextAttempts >= item.maxAttempts) {
          _queue[i] = item.copyWith(
            status: AutomationQueueItemStatus.deadLetter,
            attemptCount: nextAttempts,
            lastErrorRedacted:
                'Vượt quá số lần thử lại tối đa (${item.maxAttempts}).',
          );
          _processedExecutionKeys.add(item.executionKey);
          deadLetteredCount++;
          skippedActions.add(item.executionKey);
          audits.add(
            AutomationAuditEntry(
              auditId: 'aud_dlq_${item.executionKey}',
              idempotencyKey: item.executionKey,
              ruleId: currentRule.id,
              ruleVersion: currentRule.version,
              sourceEventId: item.triggerId,
              actorUserId: context.activeUid,
              actionKind: currentRule.actionKind,
              status: AutomationAuditStatus.deadLettered,
              summaryVi:
                  'Đưa vào hàng đợi lỗi (dead-letter) sau $nextAttempts lần thử: "${currentRule.nameVi}".',
              timestamp: refNow,
              executionKey: item.executionKey,
              deniedReasonCode: 'MAX_ATTEMPTS_EXCEEDED',
              redactedErrorVi:
                  'Tạm dừng do lỗi lặp lại khi chuẩn bị hành động.',
              skippedActions: <String>[item.executionKey],
            ),
          );
        } else {
          final multiplier = 1 << (nextAttempts - 1);
          final delay = Duration(
            milliseconds: policy.baseBackoff.inMilliseconds * multiplier,
          );
          _queue[i] = item.copyWith(
            status: AutomationQueueItemStatus.retrying,
            attemptCount: nextAttempts,
            nextAttemptAt: refNow.add(delay),
            lastErrorRedacted: 'Đang chờ thử lại lần ${nextAttempts + 1}.',
          );
        }
        continue;
      }

      // Build confirmation-required suggestion / draft
      final suggestionId = 'sug_${item.executionKey}';
      final opId = 'op_${item.executionKey}';
      final safeTitle = AutomationPrivacyRedactor.redact(item.event.title);
      final route =
          currentRule.targetRouteOverride ??
          currentRule.actionKind.defaultTargetRoute;
      final suggestion = AutomationActionSuggestion(
        suggestionId: suggestionId,
        idempotencyKey: item.executionKey,
        ruleId: currentRule.id,
        ruleVersion: currentRule.version,
        sourceEventId: item.triggerId,
        actionKind: currentRule.actionKind,
        headlineVi: '${currentRule.actionKind.labelVi}: $safeTitle',
        detailVi: AutomationPrivacyRedactor.redact(currentRule.descriptionVi),
        targetRoute: route,
        payload: <String, Object?>{
          'amountMinor': item.event.amountMinor,
          'title': safeTitle,
          if (item.event.categoryName != null)
            'categoryName': item.event.categoryName,
          if (item.event.vehicleId != null) 'vehicleId': item.event.vehicleId,
          if (item.familyId != null) 'familyId': item.familyId,
          if (item.walletId != null) 'walletId': item.walletId,
        },
        requiresUserConfirmation: auth.requiresUserConfirmation,
        supportsUndo: true,
        createdAt: refNow,
      );
      _queue[i] = item.copyWith(
        status: AutomationQueueItemStatus.completed,
        attemptCount: item.attemptCount + 1,
        clearError: true,
      );
      _processedExecutionKeys.add(item.executionKey);
      suggestions.add(suggestion);
      executedActions.add(suggestionId);
      audits.add(
        AutomationAuditEntry(
          auditId: 'aud_sug_${item.executionKey}',
          idempotencyKey: item.executionKey,
          ruleId: currentRule.id,
          ruleVersion: currentRule.version,
          sourceEventId: item.triggerId,
          actorUserId: context.activeUid,
          actionKind: currentRule.actionKind,
          status: AutomationAuditStatus.suggested,
          summaryVi: suggestion.headlineVi,
          timestamp: refNow,
          actionId: suggestionId,
          operationId: opId,
          executionKey: item.executionKey,
          executedActions: <String>[suggestionId],
        ),
      );
    }

    return AutomationTickResult(
      suggestions: List<AutomationActionSuggestion>.unmodifiable(suggestions),
      audits: List<AutomationAuditEntry>.unmodifiable(audits),
      executedActions: List<String>.unmodifiable(executedActions),
      skippedActions: List<String>.unmodifiable(skippedActions),
      deniedReasons: List<String>.unmodifiable(deniedReasons),
      deadLetteredCount: deadLetteredCount,
      cancelledCount: cancelledCount,
    );
  }

  static AutomationAuditStatus _statusForDeniedCode(String? code) {
    return switch (code) {
      'DENIED_UNVERIFIED_NOTIFICATION' =>
        AutomationAuditStatus.blockedUnverifiedSource,
      'DENIED_INVALID_RULE' => AutomationAuditStatus.blockedInvalidRule,
      _ => AutomationAuditStatus.blockedPermission,
    };
  }
}
