import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:equatable/equatable.dart';

import '../../../../core/error/app_exception.dart';
import '../../domain/entities/automation_entities.dart';
import '../../domain/repositories/automation_repository.dart';
import '../../domain/services/automation_authorization_guard.dart';
import '../../domain/services/automation_execution_scheduler.dart';
import '../../domain/services/automation_privacy_redactor.dart';
import '../../domain/services/automation_rule_validator.dart';
import '../../domain/services/automation_template_service.dart';
import '../../domain/services/smart_automation_engine.dart';

sealed class AutomationEvent extends Equatable {
  const AutomationEvent();

  @override
  List<Object?> get props => const [];
}

final class AutomationStarted extends AutomationEvent {
  final String userId;
  final AutomationLocalBehaviorSignals? behaviorSignals;

  const AutomationStarted(this.userId, {this.behaviorSignals});

  @override
  List<Object?> get props => [userId, behaviorSignals];
}

final class AutomationRuleToggled extends AutomationEvent {
  final String ruleId;
  final bool enabled;

  const AutomationRuleToggled({required this.ruleId, required this.enabled});

  @override
  List<Object?> get props => [ruleId, enabled];
}

final class AutomationRuleSaved extends AutomationEvent {
  final AutomationRuleEntity rule;

  const AutomationRuleSaved(this.rule);

  @override
  List<Object?> get props => [rule];
}

final class AutomationDomainEventDispatched extends AutomationEvent {
  final AutomationDomainEvent domainEvent;
  final Set<String> allowedFamilyIds;
  final AutomationExecutionContext? executionContext;

  const AutomationDomainEventDispatched({
    required this.domainEvent,
    this.allowedFamilyIds = const <String>{},
    this.executionContext,
  });

  @override
  List<Object?> get props => [domainEvent, allowedFamilyIds, executionContext];
}

final class AutomationQueueTickRequested extends AutomationEvent {
  final DateTime? now;
  final AutomationExecutionContext? executionContext;

  const AutomationQueueTickRequested({this.now, this.executionContext});

  @override
  List<Object?> get props => [now, executionContext];
}

final class AutomationDryRunRequested extends AutomationEvent {
  final List<AutomationDomainEvent> fixtureEvents;
  final AutomationExecutionContext? executionContext;
  final AutomationRuleEntity? previewRule;

  const AutomationDryRunRequested({
    required this.fixtureEvents,
    this.executionContext,
    this.previewRule,
  });

  @override
  List<Object?> get props => [fixtureEvents, executionContext, previewRule];
}

final class AutomationSuggestionConfirmed extends AutomationEvent {
  final AutomationActionSuggestion suggestion;
  final AutomationExecutionContext? executionContext;

  const AutomationSuggestionConfirmed(this.suggestion, {this.executionContext});

  @override
  List<Object?> get props => [suggestion, executionContext];
}

final class AutomationSuggestionDismissed extends AutomationEvent {
  final String suggestionId;
  const AutomationSuggestionDismissed(this.suggestionId);

  @override
  List<Object?> get props => [suggestionId];
}

final class AutomationAuditUndoRequested extends AutomationEvent {
  final String auditId;
  const AutomationAuditUndoRequested(this.auditId);

  @override
  List<Object?> get props => [auditId];
}

final class AutomationPersonalizationOptInToggled extends AutomationEvent {
  final bool optIn;
  const AutomationPersonalizationOptInToggled(this.optIn);

  @override
  List<Object?> get props => [optIn];
}

final class AutomationTemplateActivated extends AutomationEvent {
  final AutomationTemplateRecommendation template;
  const AutomationTemplateActivated(this.template);

  @override
  List<Object?> get props => [template];
}

class AutomationState extends Equatable {
  final String? userId;
  final bool isLoading;
  final List<AutomationRuleEntity> rules;
  final List<AutomationActionSuggestion> suggestions;
  final List<AutomationAuditEntry> audits;
  final List<AutomationQueuedExecution> queuedExecutions;
  final AutomationDryRunReport? lastDryRunReport;
  final bool personalizationOptIn;
  final AutomationLocalBehaviorSignals behaviorSignals;
  final List<AutomationTemplateRecommendation> templateRecommendations;
  final String? feedbackMessage;
  final String? errorBanner;

  const AutomationState({
    this.userId,
    this.isLoading = false,
    this.rules = const <AutomationRuleEntity>[],
    this.suggestions = const <AutomationActionSuggestion>[],
    this.audits = const <AutomationAuditEntry>[],
    this.queuedExecutions = const <AutomationQueuedExecution>[],
    this.lastDryRunReport,
    this.personalizationOptIn = true,
    this.behaviorSignals = const AutomationLocalBehaviorSignals(),
    this.templateRecommendations = const <AutomationTemplateRecommendation>[],
    this.feedbackMessage,
    this.errorBanner,
  });

  AutomationState copyWith({
    String? userId,
    bool? isLoading,
    List<AutomationRuleEntity>? rules,
    List<AutomationActionSuggestion>? suggestions,
    List<AutomationAuditEntry>? audits,
    List<AutomationQueuedExecution>? queuedExecutions,
    AutomationDryRunReport? lastDryRunReport,
    bool clearDryRun = false,
    bool? personalizationOptIn,
    AutomationLocalBehaviorSignals? behaviorSignals,
    List<AutomationTemplateRecommendation>? templateRecommendations,
    String? feedbackMessage,
    bool clearMessage = false,
    String? errorBanner,
    bool clearErrorBanner = false,
  }) {
    return AutomationState(
      userId: userId ?? this.userId,
      isLoading: isLoading ?? this.isLoading,
      rules: rules ?? this.rules,
      suggestions: suggestions ?? this.suggestions,
      audits: audits ?? this.audits,
      queuedExecutions: queuedExecutions ?? this.queuedExecutions,
      lastDryRunReport: clearDryRun
          ? null
          : (lastDryRunReport ?? this.lastDryRunReport),
      personalizationOptIn: personalizationOptIn ?? this.personalizationOptIn,
      behaviorSignals: behaviorSignals ?? this.behaviorSignals,
      templateRecommendations:
          templateRecommendations ?? this.templateRecommendations,
      feedbackMessage: clearMessage
          ? null
          : (feedbackMessage ?? this.feedbackMessage),
      errorBanner: clearErrorBanner ? null : (errorBanner ?? this.errorBanner),
    );
  }

  @override
  List<Object?> get props => [
    userId,
    isLoading,
    rules,
    suggestions,
    audits,
    queuedExecutions,
    lastDryRunReport,
    personalizationOptIn,
    behaviorSignals,
    templateRecommendations,
    feedbackMessage,
    errorBanner,
  ];
}

class AutomationBloc extends Bloc<AutomationEvent, AutomationState> {
  final AutomationRepository _repository;
  final AutomationSchedulerPolicy _schedulerPolicy;
  AutomationExecutionScheduler _scheduler;

  AutomationBloc({
    required AutomationRepository repository,
    AutomationSchedulerPolicy schedulerPolicy =
        const AutomationSchedulerPolicy(),
  }) : _repository = repository,
       _schedulerPolicy = schedulerPolicy,
       _scheduler = AutomationExecutionScheduler(policy: schedulerPolicy),
       super(const AutomationState()) {
    on<AutomationStarted>(_onStarted, transformer: restartable());
    on<AutomationRuleToggled>(_onRuleToggled, transformer: sequential());
    on<AutomationRuleSaved>(_onRuleSaved, transformer: sequential());
    on<AutomationDomainEventDispatched>(
      _onDomainEventDispatched,
      transformer: sequential(),
    );
    on<AutomationQueueTickRequested>(
      _onQueueTickRequested,
      transformer: sequential(),
    );
    on<AutomationDryRunRequested>(
      _onDryRunRequested,
      transformer: sequential(),
    );
    on<AutomationSuggestionConfirmed>(
      _onSuggestionConfirmed,
      transformer: sequential(),
    );
    on<AutomationSuggestionDismissed>(_onSuggestionDismissed);
    on<AutomationAuditUndoRequested>(
      _onUndoRequested,
      transformer: sequential(),
    );
    on<AutomationPersonalizationOptInToggled>(
      _onPersonalizationOptInToggled,
      transformer: sequential(),
    );
    on<AutomationTemplateActivated>(
      _onTemplateActivated,
      transformer: sequential(),
    );
  }

  Future<void> _onStarted(
    AutomationStarted event,
    Emitter<AutomationState> emit,
  ) async {
    emit(
      state.copyWith(
        userId: event.userId,
        isLoading: true,
        clearMessage: true,
        clearErrorBanner: true,
      ),
    );
    final rules = await _repository.loadRules(event.userId);
    final audits = await _repository.loadAuditLog(event.userId);
    final queue = await _repository.loadExecutionQueue(event.userId);
    final processedKeys = await _repository.loadProcessedExecutionKeys(
      event.userId,
    );
    final optIn = await _repository.loadPersonalizationOptIn(event.userId);

    _scheduler = AutomationExecutionScheduler(
      policy: _schedulerPolicy,
      initialQueue: queue,
      initialProcessedKeys: processedKeys,
    );

    final rawSignals =
        event.behaviorSignals ?? const AutomationLocalBehaviorSignals();
    final effectiveSignals = AutomationLocalBehaviorSignals(
      personalizationOptIn: optIn,
      salaryDepositsObserved: rawSignals.salaryDepositsObserved,
      averageSalaryMinor: rawSignals.averageSalaryMinor,
      topRecurringMerchants: rawSignals.topRecurringMerchants,
      nearLimitBudgetCount: rawSignals.nearLimitBudgetCount,
      expiringDocumentCount: rawSignals.expiringDocumentCount,
      fuelTransactionCount: rawSignals.fuelTransactionCount,
    );

    final templates = AutomationTemplateService.buildRecommendations(
      userId: event.userId,
      signals: effectiveSignals,
      existingRules: rules,
    );

    final invalidRulesCount = rules
        .where((r) => r.runtimeStatus == AutomationRuleStatus.stoppedError)
        .length;

    emit(
      state.copyWith(
        isLoading: false,
        rules: rules,
        audits: audits,
        queuedExecutions: _scheduler.queueSnapshot,
        personalizationOptIn: optIn,
        behaviorSignals: effectiveSignals,
        templateRecommendations: templates,
        errorBanner: invalidRulesCount > 0
            ? 'Có $invalidRulesCount quy tắc đã bị tạm dừng tự động do không đạt kiểm tra schema an toàn.'
            : null,
      ),
    );
  }

  Future<void> _onRuleToggled(
    AutomationRuleToggled event,
    Emitter<AutomationState> emit,
  ) async {
    final idx = state.rules.indexWhere((r) => r.id == event.ruleId);
    if (idx < 0) return;
    final current = state.rules[idx];

    // Fail-closed: never allow re-enabling a stopped/invalid schema rule
    if (event.enabled &&
        (current.isDisabledDueToInvalidSchema ||
            !AutomationRuleValidator.validateRule(current).isValid)) {
      emit(
        state.copyWith(
          feedbackMessage:
              current.validationErrorVi ??
              'Không thể bật quy tắc không hợp lệ theo chuẩn an toàn.',
        ),
      );
      return;
    }

    final updated = current.copyWith(
      enabled: event.enabled,
      version: current.version + 1,
      updatedAt: DateTime.now(),
    );
    final nextRules = List<AutomationRuleEntity>.from(state.rules)
      ..[idx] = updated;

    var nextSuggestions = state.suggestions;
    if (!event.enabled) {
      _scheduler.cancelPendingForRule(
        updated.id,
        reasonVi: 'Quy tắc "${updated.nameVi}" đã bị người dùng tạm tắt.',
      );
      nextSuggestions = state.suggestions
          .where((s) => s.ruleId != updated.id)
          .toList(growable: false);
      if (state.userId != null) {
        await _repository.saveExecutionQueue(
          state.userId!,
          _scheduler.queueSnapshot,
        );
        await _repository.addProcessedExecutionKeys(
          state.userId!,
          _scheduler.processedExecutionKeys,
        );
      }
    }

    await _repository.saveRule(updated);
    emit(
      state.copyWith(
        rules: nextRules,
        suggestions: nextSuggestions,
        queuedExecutions: _scheduler.queueSnapshot,
        feedbackMessage: event.enabled
            ? 'Đã bật quy tắc "${updated.nameVi}".'
            : 'Đã tạm tắt quy tắc "${updated.nameVi}" và hủy tác vụ chờ.',
      ),
    );
  }

  Future<void> _onRuleSaved(
    AutomationRuleSaved event,
    Emitter<AutomationState> emit,
  ) async {
    final uid = state.userId ?? event.rule.ownerId;
    final isExisting = state.rules.any((r) => r.id == event.rule.id);
    final existing = state.rules
        .where((r) => r.id == event.rule.id)
        .cast<AutomationRuleEntity?>()
        .firstWhere((_) => true, orElse: () => null);
    final candidate = event.rule.copyWith(
      version: isExisting ? (existing!.version + 1) : event.rule.version,
      schemaVersion: AutomationRuleEntity.currentSchemaVersion,
      updatedAt: DateTime.now(),
      requiresUserConfirmation: event.rule.actionKind.isFinancialAction
          ? true
          : event.rule.requiresUserConfirmation,
    );

    final validation = AutomationRuleValidator.validateRule(
      candidate,
      existingRules: state.rules,
      checkDuplicateId: !isExisting,
    );
    if (!validation.isValid) {
      emit(
        state.copyWith(
          feedbackMessage:
              validation.primaryMessageVi ??
              'Quy tắc không hợp lệ và đã bị chặn lưu.',
        ),
      );
      return;
    }

    try {
      await _repository.saveRule(candidate);
    } on AppException catch (err) {
      emit(
        state.copyWith(
          feedbackMessage: AutomationPrivacyRedactor.redactErrorSummary(
            err.message,
          ),
        ),
      );
      return;
    } catch (_) {
      emit(
        state.copyWith(
          feedbackMessage:
              'Không thể lưu quy tắc lúc này — vui lòng kiểm tra lại.',
        ),
      );
      return;
    }

    // Cancel any queued items from previous versions of this rule
    _scheduler.cancelPendingForRule(
      candidate.id,
      onlyBelowVersion: candidate.version,
      reasonVi: 'Quy tắc đã cập nhật phiên bản mới.',
    );
    await _repository.saveExecutionQueue(uid, _scheduler.queueSnapshot);
    await _repository.addProcessedExecutionKeys(
      uid,
      _scheduler.processedExecutionKeys,
    );

    final nextRules = isExisting
        ? state.rules
              .map((r) => r.id == candidate.id ? candidate : r)
              .toList(growable: false)
        : <AutomationRuleEntity>[...state.rules, candidate];

    emit(
      state.copyWith(
        rules: nextRules,
        queuedExecutions: _scheduler.queueSnapshot,
        templateRecommendations: AutomationTemplateService.buildRecommendations(
          userId: uid,
          signals: state.behaviorSignals,
          existingRules: nextRules,
        ),
        feedbackMessage: 'Đã lưu quy tắc "${candidate.nameVi}".',
      ),
    );
  }

  Future<void> _onDomainEventDispatched(
    AutomationDomainEventDispatched event,
    Emitter<AutomationState> emit,
  ) async {
    final uid = state.userId ?? event.domainEvent.actorUserId;
    final rules = state.rules.isNotEmpty
        ? state.rules
        : await _repository.loadRules(uid);

    final context =
        event.executionContext ??
        AutomationExecutionContext(
          activeUid: uid,
          familyMemberships: <String, AutomationFamilyMembership>{
            for (final famId in event.allowedFamilyIds)
              famId: AutomationFamilyMembership(familyId: famId, userId: uid),
          },
        );

    final enqueueReport = _scheduler.enqueueEvents(
      events: <AutomationDomainEvent>[event.domainEvent],
      rules: rules,
      context: context,
      now: event.domainEvent.occurredAt,
    );

    final tickResult = _scheduler.processDueQueue(
      rules: rules,
      context: context,
      now: event.domainEvent.occurredAt,
    );

    final allAudits = <AutomationAuditEntry>[
      ...tickResult.audits,
      ...enqueueReport.audits,
    ];

    await _repository.saveExecutionQueue(uid, _scheduler.queueSnapshot);
    await _repository.addProcessedExecutionKeys(
      uid,
      _scheduler.processedExecutionKeys,
    );
    await _repository.appendAuditEntries(uid, allAudits);

    emit(
      state.copyWith(
        userId: uid,
        rules: rules,
        suggestions: [...tickResult.suggestions, ...state.suggestions],
        audits: [...allAudits, ...state.audits],
        queuedExecutions: _scheduler.queueSnapshot,
        clearMessage: true,
      ),
    );
  }

  Future<void> _onQueueTickRequested(
    AutomationQueueTickRequested event,
    Emitter<AutomationState> emit,
  ) async {
    final uid = state.userId;
    if (uid == null) return;
    final context =
        event.executionContext ?? AutomationExecutionContext(activeUid: uid);
    final tickResult = _scheduler.processDueQueue(
      rules: state.rules,
      context: context,
      now: event.now,
    );
    await _repository.saveExecutionQueue(uid, _scheduler.queueSnapshot);
    await _repository.addProcessedExecutionKeys(
      uid,
      _scheduler.processedExecutionKeys,
    );
    await _repository.appendAuditEntries(uid, tickResult.audits);

    emit(
      state.copyWith(
        suggestions: [...tickResult.suggestions, ...state.suggestions],
        audits: [...tickResult.audits, ...state.audits],
        queuedExecutions: _scheduler.queueSnapshot,
        clearMessage: true,
      ),
    );
  }

  void _onDryRunRequested(
    AutomationDryRunRequested event,
    Emitter<AutomationState> emit,
  ) {
    final uid = state.userId ?? 'preview_user';
    final rulesForDryRun = event.previewRule == null
        ? state.rules
        : <AutomationRuleEntity>[
            for (final r in state.rules)
              if (r.id != event.previewRule!.id) r,
            event.previewRule!,
          ];
    final report = SmartAutomationEngine.simulateDryRun(
      fixtureEvents: event.fixtureEvents,
      rules: rulesForDryRun,
      activeUserId: uid,
      executionContext: event.executionContext,
    );
    emit(
      state.copyWith(
        lastDryRunReport: report,
        feedbackMessage:
            'Chạy thử hoàn tất: khớp ${report.matchedRecords.length} hành động (0 thay đổi dữ liệu thật).',
      ),
    );
  }

  Future<void> _onSuggestionConfirmed(
    AutomationSuggestionConfirmed event,
    Emitter<AutomationState> emit,
  ) async {
    final uid = state.userId;
    if (uid == null) return;

    final rule = state.rules
        .where((r) => r.id == event.suggestion.ruleId)
        .cast<AutomationRuleEntity?>()
        .firstWhere((_) => true, orElse: () => null);
    if (rule != null && event.executionContext != null) {
      final dummyEvent = AutomationDomainEvent(
        eventId: event.suggestion.sourceEventId,
        triggerKind: rule.triggerKind,
        actorUserId: uid,
        occurredAt: event.suggestion.createdAt,
        amountMinor:
            (event.suggestion.payload['amountMinor'] as num?)?.toInt() ?? 0,
        title:
            (event.suggestion.payload['title'] ?? event.suggestion.headlineVi)
                .toString(),
        familyId: event.suggestion.payload['familyId']?.toString(),
        walletId: event.suggestion.payload['walletId']?.toString(),
      );
      final auth = AutomationAuthorizationGuard.authorizeActionExecution(
        rule: rule,
        event: dummyEvent,
        context: event.executionContext!,
        isUserConfirmed: true,
      );
      if (!auth.allowed) {
        final denyAudit = AutomationAuditEntry(
          auditId: 'aud_deny_${event.suggestion.idempotencyKey}',
          idempotencyKey: event.suggestion.idempotencyKey,
          ruleId: event.suggestion.ruleId,
          ruleVersion: event.suggestion.ruleVersion,
          sourceEventId: event.suggestion.sourceEventId,
          actorUserId: uid,
          actionKind: event.suggestion.actionKind,
          status: AutomationAuditStatus.blockedPermission,
          summaryVi: auth.reasonVi ?? 'Từ chối xác nhận do quyền không hợp lệ.',
          timestamp: DateTime.now(),
          actionId: event.suggestion.suggestionId,
          executionKey: event.suggestion.idempotencyKey,
          deniedReasonCode: auth.deniedReasonCode,
          redactedErrorVi: AutomationPrivacyRedactor.redactErrorSummary(
            auth.reasonVi ?? '',
          ),
          skippedActions: <String>[event.suggestion.suggestionId],
        );
        await _repository.appendAuditEntries(uid, [denyAudit]);
        emit(
          state.copyWith(
            audits: [denyAudit, ...state.audits],
            feedbackMessage: auth.reasonVi,
          ),
        );
        return;
      }
    }

    final opId = 'op_confirm_${event.suggestion.idempotencyKey}';
    final safeHeadline = AutomationPrivacyRedactor.redact(
      event.suggestion.headlineVi,
    );
    final execAudit = AutomationAuditEntry(
      auditId: 'aud_exec_${event.suggestion.idempotencyKey}',
      idempotencyKey: event.suggestion.idempotencyKey,
      ruleId: event.suggestion.ruleId,
      ruleVersion: event.suggestion.ruleVersion,
      sourceEventId: event.suggestion.sourceEventId,
      actorUserId: uid,
      actionKind: event.suggestion.actionKind,
      status: AutomationAuditStatus.executed,
      summaryVi: 'Đã xác nhận: $safeHeadline',
      timestamp: DateTime.now(),
      undoReferenceId: event.suggestion.suggestionId,
      actionId: event.suggestion.suggestionId,
      operationId: opId,
      executionKey: event.suggestion.idempotencyKey,
      executedActions: <String>[event.suggestion.suggestionId],
    );
    await _repository.appendAuditEntries(uid, [execAudit]);
    emit(
      state.copyWith(
        suggestions: state.suggestions
            .where((s) => s.suggestionId != event.suggestion.suggestionId)
            .toList(growable: false),
        audits: [execAudit, ...state.audits],
        feedbackMessage: 'Đã thực hiện "${event.suggestion.headlineVi}".',
      ),
    );
  }

  void _onSuggestionDismissed(
    AutomationSuggestionDismissed event,
    Emitter<AutomationState> emit,
  ) {
    emit(
      state.copyWith(
        suggestions: state.suggestions
            .where((s) => s.suggestionId != event.suggestionId)
            .toList(growable: false),
        clearMessage: true,
      ),
    );
  }

  Future<void> _onUndoRequested(
    AutomationAuditUndoRequested event,
    Emitter<AutomationState> emit,
  ) async {
    final uid = state.userId;
    if (uid == null) return;

    final target = state.audits
        .where((a) => a.auditId == event.auditId)
        .cast<AutomationAuditEntry?>()
        .firstWhere((_) => true, orElse: () => null);
    if (target == null || target.isUndoneIn(state.audits)) {
      return;
    }

    final compensating = await _repository.undoAuditEntry(
      uid,
      event.auditId,
      DateTime.now(),
    );
    if (compensating == null) return;
    final alreadyInList = state.audits.any(
      (a) => a.auditId == compensating.auditId,
    );
    final nextAudits = alreadyInList
        ? state.audits
        : <AutomationAuditEntry>[compensating, ...state.audits];
    emit(
      state.copyWith(
        audits: nextAudits,
        feedbackMessage:
            'Đã tạo bản ghi hoàn tác bù trừ (lịch sử gốc vẫn được giữ nguyên).',
      ),
    );
  }

  Future<void> _onPersonalizationOptInToggled(
    AutomationPersonalizationOptInToggled event,
    Emitter<AutomationState> emit,
  ) async {
    final uid = state.userId;
    if (uid == null) return;
    await _repository.savePersonalizationOptIn(uid, event.optIn);
    final nextSignals = AutomationLocalBehaviorSignals(
      personalizationOptIn: event.optIn,
      salaryDepositsObserved: state.behaviorSignals.salaryDepositsObserved,
      averageSalaryMinor: state.behaviorSignals.averageSalaryMinor,
      topRecurringMerchants: state.behaviorSignals.topRecurringMerchants,
      nearLimitBudgetCount: state.behaviorSignals.nearLimitBudgetCount,
      expiringDocumentCount: state.behaviorSignals.expiringDocumentCount,
      fuelTransactionCount: state.behaviorSignals.fuelTransactionCount,
    );
    final nextTemplates = AutomationTemplateService.buildRecommendations(
      userId: uid,
      signals: nextSignals,
      existingRules: state.rules,
    );
    emit(
      state.copyWith(
        personalizationOptIn: event.optIn,
        behaviorSignals: nextSignals,
        templateRecommendations: nextTemplates,
        feedbackMessage: event.optIn
            ? 'Đã bật gợi ý mẫu tự động hóa cục bộ trên thiết bị.'
            : 'Đã tắt gợi ý tự động hóa cá nhân hóa.',
      ),
    );
  }

  Future<void> _onTemplateActivated(
    AutomationTemplateActivated event,
    Emitter<AutomationState> emit,
  ) async {
    final uid = state.userId;
    if (uid == null) return;
    if (!event.template.isSupported) {
      emit(
        state.copyWith(
          feedbackMessage:
              event.template.unsupportedReasonVi ??
              'Mẫu này chưa được hỗ trợ để đảm bảo an toàn.',
        ),
      );
      return;
    }
    final enabledRule = event.template.proposedRule.copyWith(
      enabled: true,
      requiresUserConfirmation: true,
      updatedAt: DateTime.now(),
    );
    final validation = AutomationRuleValidator.validateRule(
      enabledRule,
      existingRules: state.rules,
    );
    if (!validation.isValid) {
      emit(
        state.copyWith(
          feedbackMessage:
              validation.primaryMessageVi ?? 'Không thể kích hoạt mẫu này.',
        ),
      );
      return;
    }
    await _repository.saveRule(enabledRule);
    final nextRules = <AutomationRuleEntity>[...state.rules, enabledRule];
    emit(
      state.copyWith(
        rules: nextRules,
        templateRecommendations: AutomationTemplateService.buildRecommendations(
          userId: uid,
          signals: state.behaviorSignals,
          existingRules: nextRules,
        ),
        feedbackMessage: 'Đã kích hoạt mẫu "${enabledRule.nameVi}".',
      ),
    );
  }
}
