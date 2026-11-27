import 'package:equatable/equatable.dart';

import '../entities/automation_entities.dart';

abstract interface class AutomationRepository {
  Future<List<AutomationRuleEntity>> loadRules(String userId);
  Future<void> saveRule(AutomationRuleEntity rule);
  Future<List<AutomationAuditEntry>> loadAuditLog(String userId);
  Future<void> appendAuditEntries(
    String userId,
    List<AutomationAuditEntry> entries,
  );
  Future<AutomationAuditEntry?> undoAuditEntry(
    String userId,
    String auditId,
    DateTime undoneAt,
  );

  Future<List<AutomationQueuedExecution>> loadExecutionQueue(String userId);
  Future<void> saveExecutionQueue(
    String userId,
    List<AutomationQueuedExecution> queue,
  );
  Future<Set<String>> loadProcessedExecutionKeys(String userId);
  Future<void> addProcessedExecutionKeys(String userId, Set<String> keys);
  Future<bool> loadPersonalizationOptIn(String userId);
  Future<void> savePersonalizationOptIn(String userId, bool optIn);
}

class AutomationSnapshot extends Equatable {
  final List<AutomationRuleEntity> rules;
  final List<AutomationAuditEntry> audits;
  final List<AutomationActionSuggestion> pendingSuggestions;
  final List<AutomationQueuedExecution> queuedExecutions;
  final bool personalizationOptIn;

  const AutomationSnapshot({
    required this.rules,
    required this.audits,
    this.pendingSuggestions = const <AutomationActionSuggestion>[],
    this.queuedExecutions = const <AutomationQueuedExecution>[],
    this.personalizationOptIn = true,
  });

  @override
  List<Object?> get props => [
    rules,
    audits,
    pendingSuggestions,
    queuedExecutions,
    personalizationOptIn,
  ];
}
