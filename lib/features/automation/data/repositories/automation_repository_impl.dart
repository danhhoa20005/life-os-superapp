import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../../../../core/error/app_exception.dart';
import '../../../../core/services/native_secure_vault_bridge.dart';
import '../../domain/entities/automation_entities.dart';
import '../../domain/repositories/automation_repository.dart';
import '../../domain/services/automation_privacy_redactor.dart';
import '../../domain/services/automation_rule_validator.dart';
import '../../domain/services/smart_automation_engine.dart';

class AutomationRepositoryImpl implements AutomationRepository {
  final FirebaseFirestore _firestore;
  final NativeSecureVaultBridge _vault;

  static const String _queueKeyPrefix = 'auto_queue_v2__u_';
  static const String _dedupKeyPrefix = 'auto_dedup_v2__u_';
  static const String _optInKeyPrefix = 'auto_optin_v2__u_';
  static const int _maxPersistedDedupKeys = 2000;

  AutomationRepositoryImpl(this._firestore, {NativeSecureVaultBridge? vault})
    : _vault = vault ?? NativeSecureVaultBridge.instance;

  CollectionReference<Map<String, dynamic>> _rulesCol(String userId) =>
      _firestore.collection('users').doc(userId).collection('automation_rules');

  CollectionReference<Map<String, dynamic>> _auditsCol(String userId) =>
      _firestore
          .collection('users')
          .doc(userId)
          .collection('automation_audits');

  @override
  Future<List<AutomationRuleEntity>> loadRules(String userId) async {
    final defaults = SmartAutomationEngine.defaultRulesForUser(userId);
    final defaultIds = defaults.map((d) => d.id).toSet();
    try {
      final snap = await _rulesCol(userId).get();
      if (snap.docs.isEmpty) {
        return defaults;
      }
      final docsById = <String, Map<String, dynamic>>{
        for (final doc in snap.docs) doc.id: doc.data(),
      };

      final resolved = <AutomationRuleEntity>[];
      for (final def in defaults) {
        final raw = docsById[def.id];
        if (raw == null) {
          resolved.add(def);
          continue;
        }
        // Backfill legacy partial override maps with default metadata only when omitted
        final merged = <String, Object?>{
          'id': def.id,
          'ownerId': def.ownerId,
          'nameVi': def.nameVi,
          'descriptionVi': def.descriptionVi,
          'triggerCode': def.triggerKind.code,
          'actionCode': def.actionKind.code,
          'scope': def.scope.code,
          'priority': def.priority,
          'schemaVersion': raw['schemaVersion'] ?? 1,
          ...raw,
        };
        final outcome = AutomationRuleValidator.migrateOrDisableFromMap(
          merged,
          fallbackOwnerId: userId,
          existingRules: resolved,
        );
        resolved.add(outcome.rule);
      }

      // Parse & validate any custom / template-derived rules stored in Firestore
      for (final doc in snap.docs) {
        if (defaultIds.contains(doc.id)) continue;
        final raw = <String, Object?>{'id': doc.id, ...doc.data()};
        final outcome = AutomationRuleValidator.migrateOrDisableFromMap(
          raw,
          fallbackOwnerId: userId,
          existingRules: resolved,
        );
        resolved.add(outcome.rule);
      }

      resolved.sort((a, b) => a.priority.compareTo(b.priority));
      return resolved;
    } catch (_) {
      return defaults;
    }
  }

  @override
  Future<void> saveRule(AutomationRuleEntity rule) async {
    if (!rule.isDisabledDueToInvalidSchema) {
      final validation = AutomationRuleValidator.validateRule(rule);
      if (!validation.isValid) {
        throw AppException(
          code: 'VALIDATION_FAILURE',
          message:
              validation.primaryMessageVi ??
              'Quy tắc tự động hóa không hợp lệ và đã bị chặn.',
        );
      }
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    await _rulesCol(rule.ownerId).doc(rule.id).set(<String, dynamic>{
      'id': rule.id,
      'ownerId': rule.ownerId,
      'scope': rule.scope.code,
      'nameVi': AutomationPrivacyRedactor.redact(rule.nameVi),
      'descriptionVi': AutomationPrivacyRedactor.redact(rule.descriptionVi),
      'triggerCode': rule.triggerKind.code,
      'actionCode': rule.actionKind.code,
      'enabled': rule.enabled,
      'requiresUserConfirmation': rule.actionKind.isFinancialAction
          ? true
          : rule.requiresUserConfirmation,
      'minAmountMinor': rule.minAmountMinor,
      'thresholdPct': rule.thresholdPct,
      'leadDays': rule.leadDays,
      if (rule.requiredFamilyId != null)
        'requiredFamilyId': rule.requiredFamilyId,
      'conditions': rule.conditions.map((c) => c.toMap()).toList(),
      if (rule.requiredCategoryName != null)
        'requiredCategoryName': rule.requiredCategoryName,
      if (rule.targetWalletId != null) 'targetWalletId': rule.targetWalletId,
      'priority': rule.priority,
      'version': rule.version,
      'schemaVersion': rule.schemaVersion,
      'createdAtEpochMs': rule.effectiveCreatedAt.millisecondsSinceEpoch,
      'updatedAtEpochMs': rule.updatedAt?.millisecondsSinceEpoch ?? nowMs,
      'dependsOnRuleIds': rule.dependsOnRuleIds,
      if (rule.emitsTriggerKind != null)
        'emitsTriggerCode': rule.emitsTriggerKind!.code,
      if (rule.targetRouteOverride != null)
        'targetRouteOverride': rule.targetRouteOverride,
      'isTemplateDerived': rule.isTemplateDerived,
      'isDisabledDueToInvalidSchema': rule.isDisabledDueToInvalidSchema,
      if (rule.validationErrorVi != null)
        'validationErrorVi': AutomationPrivacyRedactor.redactErrorSummary(
          rule.validationErrorVi!,
        ),
      'actionParams': rule.actionParams,
      'respectQuietHours': rule.respectQuietHours,
      'quietHoursStartHour': rule.quietHoursStartHour,
      'quietHoursEndHour': rule.quietHoursEndHour,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  @override
  Future<List<AutomationAuditEntry>> loadAuditLog(String userId) async {
    try {
      final snap = await _auditsCol(
        userId,
      ).orderBy('timestampEpochMs', descending: true).limit(100).get();
      return snap.docs.map((d) => _auditFromMap(d.data())).toList();
    } catch (_) {
      return const <AutomationAuditEntry>[];
    }
  }

  @override
  Future<void> appendAuditEntries(
    String userId,
    List<AutomationAuditEntry> entries,
  ) async {
    if (entries.isEmpty) return;
    final batch = _firestore.batch();
    final newDedupKeys = <String>{};
    for (final entry in entries) {
      final safeSummary = AutomationPrivacyRedactor.redact(entry.summaryVi);
      final safeError = entry.redactedErrorVi == null
          ? null
          : AutomationPrivacyRedactor.redactErrorSummary(
              entry.redactedErrorVi!,
            );
      batch.set(_auditsCol(userId).doc(entry.auditId), <String, dynamic>{
        'auditId': entry.auditId,
        'idempotencyKey': entry.idempotencyKey,
        'ruleId': entry.ruleId,
        'ruleVersion': entry.ruleVersion,
        'sourceEventId': entry.sourceEventId,
        'actorUserId': entry.actorUserId,
        'actionCode': entry.actionKind.code,
        'status': entry.status.name,
        'summaryVi': safeSummary,
        'timestampEpochMs': entry.timestamp.millisecondsSinceEpoch,
        if (entry.undoReferenceId != null)
          'undoReferenceId': entry.undoReferenceId,
        if (entry.actionId != null) 'actionId': entry.actionId,
        if (entry.operationId != null) 'operationId': entry.operationId,
        if (entry.executionKey != null) 'executionKey': entry.executionKey,
        if (entry.compensatesAuditId != null)
          'compensatesAuditId': entry.compensatesAuditId,
        if (entry.deniedReasonCode != null)
          'deniedReasonCode': entry.deniedReasonCode,
        if (safeError != null) 'redactedErrorVi': safeError,
        if (entry.executedActions.isNotEmpty)
          'executedActions': entry.executedActions,
        if (entry.skippedActions.isNotEmpty)
          'skippedActions': entry.skippedActions,
      });
      if (entry.status == AutomationAuditStatus.suggested ||
          entry.status == AutomationAuditStatus.executed ||
          entry.status == AutomationAuditStatus.deadLettered ||
          entry.status == AutomationAuditStatus.cancelledRuleDisabled) {
        newDedupKeys.add(entry.executionKey ?? entry.idempotencyKey);
      }
    }
    await batch.commit();
    if (newDedupKeys.isNotEmpty) {
      await addProcessedExecutionKeys(userId, newDedupKeys);
    }
  }

  /// Appends an immutable compensating undo audit document without mutating
  /// or deleting the original audit record (aligned with Firestore Rules).
  @override
  Future<AutomationAuditEntry?> undoAuditEntry(
    String userId,
    String auditId,
    DateTime undoneAt,
  ) async {
    final origDoc = await _auditsCol(userId).doc(auditId).get();
    final origData = origDoc.data();
    if (origData == null) return null;

    final undoAuditId = 'aud_undo_$auditId';
    final existingUndo = await _auditsCol(userId).doc(undoAuditId).get();
    if (existingUndo.exists && existingUndo.data() != null) {
      return _auditFromMap(existingUndo.data()!);
    }

    final original = _auditFromMap(origData);
    final compensating = original.createCompensatingUndo(
      undoAuditId: undoAuditId,
      undoOperationId: 'op_undo_$auditId',
      undoneAt: undoneAt,
    );
    await appendAuditEntries(userId, <AutomationAuditEntry>[compensating]);
    return compensating;
  }

  @override
  Future<List<AutomationQueuedExecution>> loadExecutionQueue(
    String userId,
  ) async {
    final cleanUid = userId.trim();
    if (cleanUid.isEmpty) return const <AutomationQueuedExecution>[];
    try {
      final raw = await _vault.readSecret('$_queueKeyPrefix$cleanUid');
      if (raw == null || raw.trim().isEmpty) {
        return const <AutomationQueuedExecution>[];
      }
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <AutomationQueuedExecution>[];
      final out = <AutomationQueuedExecution>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final parsed = _queuedExecutionFromMap(Map<String, dynamic>.from(item));
        if (parsed != null) out.add(parsed);
      }
      return out;
    } catch (_) {
      return const <AutomationQueuedExecution>[];
    }
  }

  @override
  Future<void> saveExecutionQueue(
    String userId,
    List<AutomationQueuedExecution> queue,
  ) async {
    final cleanUid = userId.trim();
    if (cleanUid.isEmpty) return;
    final encoded = jsonEncode(queue.map(_queuedExecutionToMap).toList());
    await _vault.writeSecret(key: '$_queueKeyPrefix$cleanUid', value: encoded);
  }

  @override
  Future<Set<String>> loadProcessedExecutionKeys(String userId) async {
    final cleanUid = userId.trim();
    final keys = <String>{};
    if (cleanUid.isEmpty) return keys;
    try {
      final raw = await _vault.readSecret('$_dedupKeyPrefix$cleanUid');
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            final s = item.toString().trim();
            if (s.isNotEmpty) keys.add(s);
          }
        }
      }
    } catch (_) {
      // Fail safe and still merge Firestore audit log keys below
    }
    final audits = await loadAuditLog(cleanUid);
    for (final a in audits) {
      if (a.status == AutomationAuditStatus.suggested ||
          a.status == AutomationAuditStatus.executed ||
          a.status == AutomationAuditStatus.deadLettered ||
          a.status == AutomationAuditStatus.cancelledRuleDisabled) {
        final k = (a.executionKey ?? a.idempotencyKey).trim();
        if (k.isNotEmpty) keys.add(k);
      }
    }
    return keys;
  }

  @override
  Future<void> addProcessedExecutionKeys(
    String userId,
    Set<String> keys,
  ) async {
    final cleanUid = userId.trim();
    if (cleanUid.isEmpty || keys.isEmpty) return;
    final existing = <String>{};
    try {
      final raw = await _vault.readSecret('$_dedupKeyPrefix$cleanUid');
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          existing.addAll(decoded.map((e) => e.toString()));
        }
      }
    } catch (_) {}
    existing.addAll(keys.where((k) => k.trim().isNotEmpty));
    final list = existing.toList(growable: false);
    final trimmed = list.length > _maxPersistedDedupKeys
        ? list.sublist(list.length - _maxPersistedDedupKeys)
        : list;
    await _vault.writeSecret(
      key: '$_dedupKeyPrefix$cleanUid',
      value: jsonEncode(trimmed),
    );
  }

  @override
  Future<bool> loadPersonalizationOptIn(String userId) async {
    final cleanUid = userId.trim();
    if (cleanUid.isEmpty) return false;
    try {
      final raw = await _vault.readSecret('$_optInKeyPrefix$cleanUid');
      if (raw == null || raw.trim().isEmpty) return true;
      return raw.trim() != '0';
    } catch (_) {
      return true;
    }
  }

  @override
  Future<void> savePersonalizationOptIn(String userId, bool optIn) async {
    final cleanUid = userId.trim();
    if (cleanUid.isEmpty) return;
    await _vault.writeSecret(
      key: '$_optInKeyPrefix$cleanUid',
      value: optIn ? '1' : '0',
    );
  }

  AutomationAuditEntry _auditFromMap(Map<String, dynamic> map) {
    final actionCode = (map['actionCode'] ?? '').toString();
    final action =
        AutomationActionKind.fromCode(actionCode) ??
        AutomationActionKind.emitSpendingAlert;
    final statusName = (map['status'] ?? '').toString();
    final status = AutomationAuditStatus.values.firstWhere(
      (s) => s.name == statusName,
      orElse: () => AutomationAuditStatus.suggested,
    );
    final ms = (map['timestampEpochMs'] as num?)?.toInt() ?? 0;
    return AutomationAuditEntry(
      auditId: (map['auditId'] ?? '').toString(),
      idempotencyKey: (map['idempotencyKey'] ?? '').toString(),
      ruleId: (map['ruleId'] ?? '').toString(),
      ruleVersion: (map['ruleVersion'] as num?)?.toInt() ?? 1,
      sourceEventId: (map['sourceEventId'] ?? '').toString(),
      actorUserId: (map['actorUserId'] ?? '').toString(),
      actionKind: action,
      status: status,
      summaryVi: AutomationPrivacyRedactor.redact(
        (map['summaryVi'] ?? '').toString(),
      ),
      timestamp: DateTime.fromMillisecondsSinceEpoch(ms),
      undoReferenceId: map['undoReferenceId']?.toString(),
      actionId: map['actionId']?.toString(),
      operationId: map['operationId']?.toString(),
      executionKey: map['executionKey']?.toString(),
      compensatesAuditId: map['compensatesAuditId']?.toString(),
      deniedReasonCode: map['deniedReasonCode']?.toString(),
      redactedErrorVi: map['redactedErrorVi']?.toString(),
      executedActions: (map['executedActions'] is List)
          ? (map['executedActions'] as List)
                .map((e) => e.toString())
                .toList(growable: false)
          : const <String>[],
      skippedActions: (map['skippedActions'] is List)
          ? (map['skippedActions'] as List)
                .map((e) => e.toString())
                .toList(growable: false)
          : const <String>[],
    );
  }

  Map<String, dynamic> _queuedExecutionToMap(
    AutomationQueuedExecution q,
  ) => <String, dynamic>{
    'executionKey': q.executionKey,
    'ruleId': q.ruleId,
    'ruleVersion': q.ruleVersion,
    'triggerId': q.triggerId,
    'occurrence': q.occurrence,
    'userId': q.userId,
    'actionCode': q.actionKind.code,
    if (q.familyId != null) 'familyId': q.familyId,
    if (q.walletId != null) 'walletId': q.walletId,
    'status': q.status.name,
    'attemptCount': q.attemptCount,
    'maxAttempts': q.maxAttempts,
    'enqueuedAtMs': q.enqueuedAt.millisecondsSinceEpoch,
    'nextAttemptAtMs': q.nextAttemptAt.millisecondsSinceEpoch,
    if (q.lastErrorRedacted != null) 'lastErrorRedacted': q.lastErrorRedacted,
    if (q.cancelReasonVi != null) 'cancelReasonVi': q.cancelReasonVi,
    'event': <String, dynamic>{
      'eventId': q.event.eventId,
      'triggerCode': q.event.triggerKind.code,
      'actorUserId': q.event.actorUserId,
      'occurredAtMs': q.event.occurredAt.millisecondsSinceEpoch,
      'amountMinor': q.event.amountMinor,
      'title': q.event.title,
      if (q.event.categoryName != null) 'categoryName': q.event.categoryName,
      if (q.event.vehicleId != null) 'vehicleId': q.event.vehicleId,
      if (q.event.familyId != null) 'familyId': q.event.familyId,
      'budgetUsedPct': q.event.budgetUsedPct,
      'daysUntilExpiry': q.event.daysUntilExpiry,
      'minutesUntilStart': q.event.minutesUntilStart,
      'originatedFromAutomation': q.event.originatedFromAutomation,
      if (q.event.walletId != null) 'walletId': q.event.walletId,
      if (q.event.targetWalletId != null)
        'targetWalletId': q.event.targetWalletId,
      if (q.event.merchant != null) 'merchant': q.event.merchant,
      'sourceKind': q.event.sourceKind.name,
      'isSourceVerified': q.event.isSourceVerified,
    },
  };

  AutomationQueuedExecution? _queuedExecutionFromMap(Map<String, dynamic> map) {
    final evMap = map['event'];
    if (evMap is! Map) return null;
    final trigger = AutomationTriggerKind.fromCode(
      evMap['triggerCode']?.toString(),
    );
    final action = AutomationActionKind.fromCode(map['actionCode']?.toString());
    if (trigger == null || action == null) return null;

    final statusName = (map['status'] ?? '').toString();
    final status = AutomationQueueItemStatus.values.firstWhere(
      (s) => s.name == statusName,
      orElse: () => AutomationQueueItemStatus.pending,
    );
    final sourceName = (evMap['sourceKind'] ?? '').toString();
    final sourceKind = AutomationEventSource.values.firstWhere(
      (s) => s.name == sourceName,
      orElse: () => AutomationEventSource.userAction,
    );

    final event = AutomationDomainEvent(
      eventId: (evMap['eventId'] ?? '').toString(),
      triggerKind: trigger,
      actorUserId: (evMap['actorUserId'] ?? '').toString(),
      occurredAt: DateTime.fromMillisecondsSinceEpoch(
        (evMap['occurredAtMs'] as num?)?.toInt() ?? 0,
      ),
      amountMinor: (evMap['amountMinor'] as num?)?.toInt() ?? 0,
      title: (evMap['title'] ?? '').toString(),
      categoryName: evMap['categoryName']?.toString(),
      vehicleId: evMap['vehicleId']?.toString(),
      familyId: evMap['familyId']?.toString(),
      budgetUsedPct: (evMap['budgetUsedPct'] as num?)?.toInt() ?? 0,
      daysUntilExpiry: (evMap['daysUntilExpiry'] as num?)?.toInt() ?? 999,
      minutesUntilStart: (evMap['minutesUntilStart'] as num?)?.toInt() ?? 999,
      originatedFromAutomation:
          evMap['originatedFromAutomation'] as bool? ?? false,
      walletId: evMap['walletId']?.toString(),
      targetWalletId: evMap['targetWalletId']?.toString(),
      merchant: evMap['merchant']?.toString(),
      sourceKind: sourceKind,
      isSourceVerified: evMap['isSourceVerified'] as bool? ?? true,
    );

    return AutomationQueuedExecution(
      executionKey: (map['executionKey'] ?? '').toString(),
      ruleId: (map['ruleId'] ?? '').toString(),
      ruleVersion: (map['ruleVersion'] as num?)?.toInt() ?? 1,
      triggerId: (map['triggerId'] ?? '').toString(),
      occurrence: (map['occurrence'] as num?)?.toInt() ?? 1,
      userId: (map['userId'] ?? '').toString(),
      actionKind: action,
      familyId: map['familyId']?.toString(),
      walletId: map['walletId']?.toString(),
      event: event,
      status: status,
      attemptCount: (map['attemptCount'] as num?)?.toInt() ?? 0,
      maxAttempts: (map['maxAttempts'] as num?)?.toInt() ?? 3,
      enqueuedAt: DateTime.fromMillisecondsSinceEpoch(
        (map['enqueuedAtMs'] as num?)?.toInt() ?? 0,
      ),
      nextAttemptAt: DateTime.fromMillisecondsSinceEpoch(
        (map['nextAttemptAtMs'] as num?)?.toInt() ?? 0,
      ),
      lastErrorRedacted: map['lastErrorRedacted']?.toString(),
      cancelReasonVi: map['cancelReasonVi']?.toString(),
    );
  }
}
