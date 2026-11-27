import 'package:equatable/equatable.dart';

import '../entities/automation_entities.dart';
import 'automation_privacy_redactor.dart';

class AutomationRuleValidationIssue extends Equatable {
  final String code;
  final String messageVi;

  const AutomationRuleValidationIssue({
    required this.code,
    required this.messageVi,
  });

  @override
  List<Object?> get props => [code, messageVi];
}

class AutomationRuleValidationResult extends Equatable {
  final bool isValid;
  final List<AutomationRuleValidationIssue> issues;

  const AutomationRuleValidationResult({
    required this.isValid,
    this.issues = const <AutomationRuleValidationIssue>[],
  });

  String? get primaryMessageVi =>
      issues.isEmpty ? null : issues.first.messageVi;

  @override
  List<Object?> get props => [isValid, issues];
}

class AutomationRuleMigrationOutcome extends Equatable {
  final bool isValid;
  final bool wasMigrated;
  final bool wasDisabled;
  final AutomationRuleEntity rule;
  final String? reasonVi;

  const AutomationRuleMigrationOutcome({
    required this.isValid,
    required this.wasMigrated,
    required this.wasDisabled,
    required this.rule,
    this.reasonVi,
  });

  @override
  List<Object?> get props => [
    isValid,
    wasMigrated,
    wasDisabled,
    rule,
    reasonVi,
  ];
}

/// Fail-closed schema validator, condition DSL evaluator, cycle detector,
/// script/URL blocker, and legacy rule migrator for M13.01.
abstract final class AutomationRuleValidator {
  static const int currentSchemaVersion =
      AutomationRuleEntity.currentSchemaVersion;

  static const Set<String> allowedConditionFields = <String>{
    'amountMinor',
    'budgetUsedPct',
    'daysUntilExpiry',
    'minutesUntilStart',
    'categoryName',
    'merchant',
    'title',
    'walletId',
    'sourceKind',
  };

  static const Set<String> allowedNumericOperators = <String>{
    'eq',
    'neq',
    'gt',
    'gte',
    'lt',
    'lte',
  };

  static const Set<String> allowedStringOperators = <String>{
    'eq',
    'neq',
    'contains',
    'inList',
  };

  static const Set<String> allowedInternalRoutes = <String>{
    '/wealth-tools?tab=fire',
    '/assets',
    '/subscriptions-warranty',
    '/family',
    '/finance',
    '/family-documents',
    '/planning',
    '/budgets',
    '/home-living',
  };

  static const Set<String> allowedActionParamKeys = <String>{
    'categoryName',
    'targetCategoryId',
    'jarMode',
    'reminderMinutes',
    'notePrefix',
    'merchantPattern',
    'requireCategory',
  };

  static const Set<String> forbiddenPayloadOrParamKeys = <String>{
    '__proto__',
    'constructor',
    'prototype',
    'script',
    'code',
    'eval',
    'url',
    'webhook',
    'webhookUrl',
    'callbackUrl',
    'externalUrl',
    'endpoint',
    'httpUrl',
    'ownerId',
    'activeUid',
    'uid',
    'bypassAuth',
    'skipConfirmation',
    'forceApprove',
    'balanceMinor',
    'walletBalance',
    'bank_verified',
    'verified_by_bank',
    'verification',
    'verificationStatus',
    'sourceKind',
    'observedBalanceMinor',
  };

  static final List<RegExp> _dangerousTextPatterns = <RegExp>[
    RegExp(r'https?://', caseSensitive: false),
    RegExp(r'wss?://', caseSensitive: false),
    RegExp(r'(?:ftp|file|javascript|data|vbscript):', caseSensitive: false),
    RegExp(r'<\s*/?\s*script\b', caseSensitive: false),
    RegExp(r'\b(?:eval|Function|exec|spawn)\s*\(', caseSensitive: false),
    RegExp(
      r'\b(?:dart:io|Process\.run|powershell|cmd\.exe|curl\s+|wget\s+)\b',
      caseSensitive: false,
    ),
    RegExp(r'\b(?:webhook|callbackUrl|externalUrl)\b', caseSensitive: false),
    RegExp(r'\$(?:where|ne|gt|gte|lt|lte|in|regex|function)\b'),
    RegExp(r'\$\{[^}]*\}|\{\{[^}]*\}\}'),
    RegExp(r'\.\./|\.\.\\'),
  ];

  static bool containsForbiddenScriptOrUrl(String? rawText) {
    if (rawText == null || rawText.trim().isEmpty) return false;
    final clean = rawText.trim();
    for (final pattern in _dangerousTextPatterns) {
      if (pattern.hasMatch(clean)) return true;
    }
    return false;
  }

  static bool containsForbiddenInputValue(Object? value, {int depth = 0}) {
    if (depth > 4) return true;
    if (value == null || value is num || value is bool) return false;
    if (value is String) {
      return containsForbiddenScriptOrUrl(value);
    }
    if (value is Iterable) {
      for (final item in value) {
        if (containsForbiddenInputValue(item, depth: depth + 1)) return true;
      }
      return false;
    }
    if (value is Map) {
      for (final entry in value.entries) {
        final keyStr = entry.key.toString();
        if (forbiddenPayloadOrParamKeys.contains(keyStr) ||
            containsForbiddenScriptOrUrl(keyStr) ||
            containsForbiddenInputValue(entry.value, depth: depth + 1)) {
          return true;
        }
      }
      return false;
    }
    return true;
  }

  static AutomationRuleValidationResult validateRule(
    AutomationRuleEntity rule, {
    List<AutomationRuleEntity> existingRules = const <AutomationRuleEntity>[],
    bool checkDuplicateId = false,
  }) {
    final issues = <AutomationRuleValidationIssue>[];

    if (rule.id.trim().isEmpty || containsForbiddenScriptOrUrl(rule.id)) {
      issues.add(
        const AutomationRuleValidationIssue(
          code: 'INVALID_RULE_ID',
          messageVi: 'Mã quy tắc không hợp lệ hoặc trống.',
        ),
      );
    }
    if (rule.ownerId.trim().isEmpty ||
        containsForbiddenScriptOrUrl(rule.ownerId)) {
      issues.add(
        const AutomationRuleValidationIssue(
          code: 'MISSING_OWNER',
          messageVi: 'Quy tắc phải gắn với chủ sở hữu hợp lệ.',
        ),
      );
    }
    if (rule.nameVi.trim().isEmpty ||
        rule.nameVi.trim().length > 120 ||
        containsForbiddenScriptOrUrl(rule.nameVi) ||
        containsForbiddenScriptOrUrl(rule.descriptionVi)) {
      issues.add(
        const AutomationRuleValidationIssue(
          code: 'INVALID_METADATA_OR_SCRIPT',
          messageVi:
              'Tên hoặc mô tả quy tắc chứa nội dung không an toàn hoặc URL/script bị cấm.',
        ),
      );
    }
    if (rule.version < 1 || rule.schemaVersion < 1) {
      issues.add(
        const AutomationRuleValidationIssue(
          code: 'INVALID_VERSION',
          messageVi: 'Phiên bản quy tắc phải >= 1.',
        ),
      );
    }
    if (rule.priority < 1 || rule.priority > 1000) {
      issues.add(
        const AutomationRuleValidationIssue(
          code: 'INVALID_PRIORITY',
          messageVi: 'Độ ưu tiên phải nằm trong khoảng 1–1000.',
        ),
      );
    }
    if (rule.minAmountMinor < 0) {
      issues.add(
        const AutomationRuleValidationIssue(
          code: 'INVALID_MIN_AMOUNT',
          messageVi: 'Ngưỡng số tiền tối thiểu không được âm.',
        ),
      );
    }
    if (rule.thresholdPct < 1 || rule.thresholdPct > 100) {
      issues.add(
        const AutomationRuleValidationIssue(
          code: 'INVALID_THRESHOLD_PCT',
          messageVi: 'Ngưỡng phần trăm ngân sách phải từ 1% đến 100%.',
        ),
      );
    }
    if (rule.leadDays < 0 || rule.leadDays > 365) {
      issues.add(
        const AutomationRuleValidationIssue(
          code: 'INVALID_LEAD_DAYS',
          messageVi: 'Số ngày nhắc trước phải từ 0 đến 365.',
        ),
      );
    }
    if (rule.quietHoursStartHour < 0 ||
        rule.quietHoursStartHour > 23 ||
        rule.quietHoursEndHour < 0 ||
        rule.quietHoursEndHour > 23) {
      issues.add(
        const AutomationRuleValidationIssue(
          code: 'INVALID_QUIET_HOURS',
          messageVi: 'Khung giờ yên tĩnh phải hợp lệ (0–23 giờ).',
        ),
      );
    }

    // Scope & family boundary consistency
    final famId = rule.requiredFamilyId?.trim() ?? '';
    if (rule.scope == AutomationRuleScope.family && famId.isEmpty) {
      issues.add(
        const AutomationRuleValidationIssue(
          code: 'MISSING_FAMILY_SCOPE_ID',
          messageVi: 'Quy tắc phạm vi nhóm bắt buộc phải chỉ định mã nhóm.',
        ),
      );
    }
    if (rule.scope == AutomationRuleScope.personal && famId.isNotEmpty) {
      issues.add(
        const AutomationRuleValidationIssue(
          code: 'PERSONAL_SCOPE_WITH_FAMILY_ID',
          messageVi: 'Quy tắc cá nhân không được gắn trực tiếp mã nhóm.',
        ),
      );
    }

    // Category requirement when explicit category binding is declared
    if (rule.requiredCategoryName != null &&
        (rule.requiredCategoryName!.trim().isEmpty ||
            containsForbiddenScriptOrUrl(rule.requiredCategoryName))) {
      issues.add(
        const AutomationRuleValidationIssue(
          code: 'MISSING_OR_INVALID_CATEGORY',
          messageVi: 'Danh mục áp dụng của quy tắc bị thiếu hoặc không hợp lệ.',
        ),
      );
    }
    if (rule.actionParams['requireCategory'] == true &&
        (rule.requiredCategoryName == null ||
            rule.requiredCategoryName!.trim().isEmpty)) {
      issues.add(
        const AutomationRuleValidationIssue(
          code: 'MISSING_CATEGORY_FOR_BUDGET_RULE',
          messageVi: 'Quy tắc ngân sách yêu cầu phải chọn danh mục hợp lệ.',
        ),
      );
    }

    // Financial confirmation invariant
    if (rule.actionKind.isFinancialAction && !rule.requiresUserConfirmation) {
      issues.add(
        const AutomationRuleValidationIssue(
          code: 'FINANCIAL_REQUIRES_CONFIRMATION',
          messageVi:
              'Quy tắc tác động tài chính bắt buộc phải bật xác nhận từ người dùng.',
        ),
      );
    }

    // Target route allowlist
    if (rule.targetRouteOverride != null) {
      final route = rule.targetRouteOverride!.trim();
      if (!route.startsWith('/') ||
          containsForbiddenScriptOrUrl(route) ||
          !allowedInternalRoutes.contains(route)) {
        issues.add(
          const AutomationRuleValidationIssue(
            code: 'DISALLOWED_ROUTE_OR_URL',
            messageVi:
                'Đường dẫn đích phải thuộc danh sách màn hình nội bộ LifeOS.',
          ),
        );
      }
    }

    // Action parameters allowlist & script/URL guard
    for (final entry in rule.actionParams.entries) {
      if (!allowedActionParamKeys.contains(entry.key) ||
          forbiddenPayloadOrParamKeys.contains(entry.key)) {
        issues.add(
          AutomationRuleValidationIssue(
            code: 'DISALLOWED_ACTION_PARAM',
            messageVi:
                'Tham số hành động "${AutomationPrivacyRedactor.redact(entry.key)}" không nằm trong danh sách cho phép.',
          ),
        );
      }
      if (containsForbiddenInputValue(entry.value)) {
        issues.add(
          const AutomationRuleValidationIssue(
            code: 'FORBIDDEN_PARAM_VALUE',
            messageVi:
                'Giá trị tham số chứa script hoặc đường dẫn mạng bị chặn.',
          ),
        );
      }
    }

    // Condition DSL validation (fail closed on unknown fields/operators)
    for (final cond in rule.conditions) {
      final field = cond.resolvedField;
      final op = cond.resolvedOperator;
      if (field == null || !allowedConditionFields.contains(cond.field)) {
        issues.add(
          AutomationRuleValidationIssue(
            code: 'INVALID_CONDITION_FIELD',
            messageVi:
                'Trường điều kiện "${AutomationPrivacyRedactor.redact(cond.field)}" không hợp lệ.',
          ),
        );
        continue;
      }
      if (op == null) {
        issues.add(
          AutomationRuleValidationIssue(
            code: 'INVALID_CONDITION_OPERATOR',
            messageVi:
                'Toán tử "${AutomationPrivacyRedactor.redact(cond.op)}" không được hỗ trợ.',
          ),
        );
        continue;
      }
      if (field.isNumeric) {
        if (!allowedNumericOperators.contains(op.code) || cond.value is! num) {
          issues.add(
            AutomationRuleValidationIssue(
              code: 'INVALID_NUMERIC_CONDITION',
              messageVi:
                  'Điều kiện số cho "${field.labelVi}" có toán tử hoặc giá trị không hợp lệ.',
            ),
          );
        }
      } else {
        if (!allowedStringOperators.contains(op.code)) {
          issues.add(
            AutomationRuleValidationIssue(
              code: 'INVALID_STRING_CONDITION_OP',
              messageVi:
                  'Toán tử "${op.code}" không áp dụng cho "${field.labelVi}".',
            ),
          );
        }
        if (op == AutomationConditionOperator.inList) {
          final val = cond.value;
          if (val is! List ||
              val.isEmpty ||
              val.any(
                (e) =>
                    e is! String ||
                    e.trim().isEmpty ||
                    containsForbiddenScriptOrUrl(e),
              )) {
            issues.add(
              const AutomationRuleValidationIssue(
                code: 'INVALID_IN_LIST_VALUE',
                messageVi: 'Danh sách giá trị điều kiện không hợp lệ.',
              ),
            );
          }
        } else {
          final val = cond.value;
          if (val is! String ||
              val.trim().isEmpty ||
              containsForbiddenScriptOrUrl(val)) {
            issues.add(
              AutomationRuleValidationIssue(
                code: 'INVALID_STRING_CONDITION_VALUE',
                messageVi:
                    'Giá trị điều kiện "${field.labelVi}" trống hoặc không an toàn.',
              ),
            );
          }
        }
      }
    }

    // Self/Circular dependency validation
    if (rule.dependsOnRuleIds.contains(rule.id)) {
      issues.add(
        const AutomationRuleValidationIssue(
          code: 'CIRCULAR_DEPENDENCY',
          messageVi: 'Phát hiện quy tắc tự phụ thuộc vòng lặp vào chính nó.',
        ),
      );
    }
    if (rule.emitsTriggerKind != null &&
        rule.emitsTriggerKind == rule.triggerKind) {
      issues.add(
        const AutomationRuleValidationIssue(
          code: 'SELF_TRIGGER_CYCLE',
          messageVi:
              'Quy tắc không được phát lại chính loại sự kiện kích hoạt nó.',
        ),
      );
    }
    if (existingRules.isNotEmpty) {
      final combined = <AutomationRuleEntity>[
        for (final r in existingRules)
          if (r.id != rule.id) r,
        rule,
      ];
      if (hasCircularDependency(combined)) {
        issues.add(
          const AutomationRuleValidationIssue(
            code: 'CIRCULAR_DEPENDENCY',
            messageVi:
                'Phát hiện phụ thuộc vòng tròn giữa các quy tắc (ví dụ A -> B -> A).',
          ),
        );
      }

      // Duplicate rule detection
      final ruleSig = signatureOf(rule);
      for (final other in existingRules) {
        if (other.id == rule.id) {
          if (checkDuplicateId) {
            issues.add(
              const AutomationRuleValidationIssue(
                code: 'DUPLICATE_RULE_ID',
                messageVi: 'Mã quy tắc đã tồn tại.',
              ),
            );
            break;
          }
          continue;
        }
        if (signatureOf(other) == ruleSig) {
          issues.add(
            const AutomationRuleValidationIssue(
              code: 'DUPLICATE_RULE',
              messageVi:
                  'Đã tồn tại quy tắc có cùng sự kiện, hành động và điều kiện.',
            ),
          );
          break;
        }
      }
    }

    return AutomationRuleValidationResult(
      isValid: issues.isEmpty,
      issues: List<AutomationRuleValidationIssue>.unmodifiable(issues),
    );
  }

  static String signatureOf(AutomationRuleEntity rule) {
    final condSigs =
        rule.conditions
            .map(
              (c) =>
                  '${c.field}:${c.op}:${(c.value ?? '').toString().trim().toLowerCase()}',
            )
            .toList()
          ..sort();
    return [
      rule.ownerId.trim(),
      rule.scope.code,
      rule.requiredFamilyId?.trim() ?? '',
      rule.triggerKind.code,
      rule.actionKind.code,
      rule.minAmountMinor,
      rule.thresholdPct,
      rule.leadDays,
      rule.requiredCategoryName?.trim().toLowerCase() ?? '',
      rule.targetWalletId?.trim() ?? '',
      condSigs.join('|'),
    ].join('::');
  }

  static bool hasCircularDependency(List<AutomationRuleEntity> rules) {
    final byId = <String, AutomationRuleEntity>{for (final r in rules) r.id: r};
    final adj = <String, Set<String>>{for (final r in rules) r.id: <String>{}};
    for (final r in rules) {
      for (final dep in r.dependsOnRuleIds) {
        if (dep == r.id) return true;
        if (byId.containsKey(dep)) {
          adj[r.id]!.add(dep);
        }
      }
      if (r.emitsTriggerKind != null) {
        if (r.emitsTriggerKind == r.triggerKind) return true;
        for (final other in rules) {
          if (other.triggerKind == r.emitsTriggerKind) {
            adj[r.id]!.add(other.id);
          }
        }
      }
    }

    // Standard 3-color DFS cycle check (0=unvisited, 1=visiting, 2=done)
    final state = <String, int>{};
    bool dfs(String node) {
      final cur = state[node] ?? 0;
      if (cur == 1) return true;
      if (cur == 2) return false;
      state[node] = 1;
      for (final next in adj[node] ?? const <String>{}) {
        if (dfs(next)) return true;
      }
      state[node] = 2;
      return false;
    }

    for (final id in adj.keys) {
      if ((state[id] ?? 0) == 0 && dfs(id)) {
        return true;
      }
    }
    return false;
  }

  static bool evaluateConditions(
    AutomationRuleEntity rule,
    AutomationDomainEvent event,
  ) {
    if (rule.minAmountMinor > 0 && event.amountMinor < rule.minAmountMinor) {
      return false;
    }
    if (rule.requiredCategoryName != null &&
        rule.requiredCategoryName!.trim().isNotEmpty) {
      final expected = rule.requiredCategoryName!.trim().toLowerCase();
      final actual = (event.categoryName ?? '').trim().toLowerCase();
      if (actual != expected) {
        return false;
      }
    }

    switch (rule.triggerKind) {
      case AutomationTriggerKind.budgetNearLimit:
        if (event.budgetUsedPct < rule.thresholdPct) return false;
      case AutomationTriggerKind.documentExpiringSoon:
        if (event.daysUntilExpiry < 0 ||
            event.daysUntilExpiry > rule.leadDays) {
          return false;
        }
      case AutomationTriggerKind.calendarEventStartingSoon:
        if (event.minutesUntilStart < 0 || event.minutesUntilStart > 60) {
          return false;
        }
      default:
        break;
    }

    for (final cond in rule.conditions) {
      if (!_evaluateSingleCondition(cond, event)) {
        return false;
      }
    }
    return true;
  }

  static bool _evaluateSingleCondition(
    AutomationCondition cond,
    AutomationDomainEvent event,
  ) {
    final field = cond.resolvedField;
    final op = cond.resolvedOperator;
    if (field == null || op == null) return false;

    if (field.isNumeric) {
      if (cond.value is! num) return false;
      final expected = (cond.value as num).toDouble();
      final actual = switch (field) {
        AutomationConditionField.amountMinor => event.amountMinor.toDouble(),
        AutomationConditionField.budgetUsedPct =>
          event.budgetUsedPct.toDouble(),
        AutomationConditionField.daysUntilExpiry =>
          event.daysUntilExpiry.toDouble(),
        AutomationConditionField.minutesUntilStart =>
          event.minutesUntilStart.toDouble(),
        _ => 0.0,
      };
      return switch (op) {
        AutomationConditionOperator.eq => actual == expected,
        AutomationConditionOperator.neq => actual != expected,
        AutomationConditionOperator.gt => actual > expected,
        AutomationConditionOperator.gte => actual >= expected,
        AutomationConditionOperator.lt => actual < expected,
        AutomationConditionOperator.lte => actual <= expected,
        _ => false,
      };
    }

    final actualRaw = switch (field) {
      AutomationConditionField.categoryName => event.categoryName ?? '',
      AutomationConditionField.merchant => event.merchant ?? event.title,
      AutomationConditionField.title => event.title,
      AutomationConditionField.walletId => event.walletId ?? '',
      AutomationConditionField.sourceKind => event.sourceKind.name,
      _ => '',
    };
    final actual = actualRaw.trim().toLowerCase();

    if (op == AutomationConditionOperator.inList) {
      final list = cond.value;
      if (list is! List || list.isEmpty) return false;
      final normalized = list
          .whereType<String>()
          .map((e) => e.trim().toLowerCase())
          .where((e) => e.isNotEmpty)
          .toSet();
      return normalized.contains(actual);
    }

    if (cond.value is! String) return false;
    final expected = (cond.value as String).trim().toLowerCase();
    if (expected.isEmpty) return false;
    return switch (op) {
      AutomationConditionOperator.eq => actual == expected,
      AutomationConditionOperator.neq => actual != expected,
      AutomationConditionOperator.contains => actual.contains(expected),
      _ => false,
    };
  }

  /// Parses and migrates a stored/legacy rule map. Fail-closed: any invalid or
  /// unmigratable rule is returned as disabled (`enabled: false`) with a clear
  /// `validationErrorVi` so it never runs silently.
  static AutomationRuleMigrationOutcome migrateOrDisableFromMap(
    Map<String, Object?> raw, {
    required String fallbackOwnerId,
    DateTime? now,
    List<AutomationRuleEntity> existingRules = const <AutomationRuleEntity>[],
  }) {
    final refNow = now ?? DateTime.now();
    final rawId = (raw['id'] ?? '').toString().trim();
    final ownerId = (raw['ownerId'] ?? fallbackOwnerId).toString().trim();
    final rawTrigger = AutomationTriggerKind.fromCode(
      raw['triggerCode']?.toString() ?? raw['triggerKind']?.toString(),
    );
    final rawAction = AutomationActionKind.fromCode(
      raw['actionCode']?.toString() ?? raw['actionKind']?.toString(),
    );

    AutomationRuleEntity buildDisabledStub(String reasonVi) {
      return AutomationRuleEntity(
        id: rawId.isNotEmpty ? rawId : 'invalid_rule',
        ownerId: ownerId.isNotEmpty ? ownerId : fallbackOwnerId,
        scope: AutomationRuleScope.personal,
        nameVi: _safeRuleTitle(raw['nameVi']?.toString(), rawId),
        descriptionVi: AutomationPrivacyRedactor.redactErrorSummary(reasonVi),
        triggerKind: rawTrigger ?? AutomationTriggerKind.budgetNearLimit,
        actionKind: rawAction ?? AutomationActionKind.emitSpendingAlert,
        enabled: false,
        requiresUserConfirmation: true,
        schemaVersion: currentSchemaVersion,
        createdAt: refNow,
        updatedAt: refNow,
        isDisabledDueToInvalidSchema: true,
        validationErrorVi: AutomationPrivacyRedactor.redactErrorSummary(
          reasonVi,
        ),
      );
    }

    // Reject prototype pollution / unexpected dangerous keys immediately
    for (final key in raw.keys) {
      if (key == '__proto__' ||
          key == 'constructor' ||
          key == 'prototype' ||
          key == 'script' ||
          key == 'eval' ||
          key == 'webhookUrl' ||
          key == 'httpUrl') {
        final stub = buildDisabledStub(
          'Quy tắc cũ chứa khóa cấu hình bị cấm và đã bị tự động tắt.',
        );
        return AutomationRuleMigrationOutcome(
          isValid: false,
          wasMigrated: false,
          wasDisabled: true,
          rule: stub,
          reasonVi: stub.validationErrorVi,
        );
      }
    }

    if (rawTrigger == null || rawAction == null) {
      final stub = buildDisabledStub(
        'Quy tắc sử dụng loại sự kiện hoặc hành động không còn được hỗ trợ nên đã bị tắt.',
      );
      return AutomationRuleMigrationOutcome(
        isValid: false,
        wasMigrated: false,
        wasDisabled: true,
        rule: stub,
        reasonVi: stub.validationErrorVi,
      );
    }

    final rawScopeStr = raw['scope']?.toString();
    final requiredFamilyId = raw['requiredFamilyId']?.toString().trim();
    final scope =
        AutomationRuleScope.fromCode(rawScopeStr) ??
        ((requiredFamilyId != null && requiredFamilyId.isNotEmpty)
            ? AutomationRuleScope.family
            : AutomationRuleScope.personal);
    if (rawScopeStr != null &&
        rawScopeStr.trim().isNotEmpty &&
        AutomationRuleScope.fromCode(rawScopeStr) == null) {
      final stub = buildDisabledStub(
        'Phạm vi quy tắc không hợp lệ nên đã bị tắt an toàn.',
      );
      return AutomationRuleMigrationOutcome(
        isValid: false,
        wasMigrated: false,
        wasDisabled: true,
        rule: stub,
        reasonVi: stub.validationErrorVi,
      );
    }

    final parsedConditions = <AutomationCondition>[];
    final rawConditions = raw['conditions'];
    if (rawConditions != null) {
      if (rawConditions is! List) {
        final stub = buildDisabledStub(
          'Cấu trúc điều kiện quy tắc không hợp lệ nên đã bị tắt.',
        );
        return AutomationRuleMigrationOutcome(
          isValid: false,
          wasMigrated: false,
          wasDisabled: true,
          rule: stub,
          reasonVi: stub.validationErrorVi,
        );
      }
      for (final item in rawConditions) {
        if (item is! Map) {
          final stub = buildDisabledStub(
            'Mục điều kiện không hợp lệ nên quy tắc đã bị tắt.',
          );
          return AutomationRuleMigrationOutcome(
            isValid: false,
            wasMigrated: false,
            wasDisabled: true,
            rule: stub,
            reasonVi: stub.validationErrorVi,
          );
        }
        parsedConditions.add(
          AutomationCondition(
            field: (item['field'] ?? '').toString(),
            op: (item['op'] ?? '').toString(),
            value: item['value'],
          ),
        );
      }
    }

    final rawParams = <String, Object?>{};
    if (raw['actionParams'] is Map) {
      final rawMap = raw['actionParams'] as Map;
      for (final entry in rawMap.entries) {
        rawParams[entry.key.toString()] = entry.value;
      }
    }

    final rawSchemaVersion = (raw['schemaVersion'] as num?)?.toInt() ?? 1;
    final wasLegacy = rawSchemaVersion < currentSchemaVersion;
    final rawRequiresConfirm = raw['requiresUserConfirmation'] as bool?;
    final enforcedRequiresConfirm = rawAction.isFinancialAction
        ? true
        : (rawRequiresConfirm ?? true);

    final createdAt =
        _parseDateTime(raw['createdAtEpochMs'] ?? raw['createdAt']) ?? refNow;
    final updatedAt =
        _parseDateTime(raw['updatedAtEpochMs'] ?? raw['updatedAt']) ?? refNow;

    final candidate = AutomationRuleEntity(
      id: rawId,
      ownerId: ownerId,
      scope: scope,
      nameVi: (raw['nameVi'] ?? '').toString().trim(),
      descriptionVi: (raw['descriptionVi'] ?? '').toString().trim(),
      triggerKind: rawTrigger,
      actionKind: rawAction,
      enabled: raw['enabled'] as bool? ?? true,
      requiresUserConfirmation: enforcedRequiresConfirm,
      minAmountMinor: (raw['minAmountMinor'] as num?)?.toInt() ?? 0,
      thresholdPct: (raw['thresholdPct'] as num?)?.toInt() ?? 80,
      leadDays: (raw['leadDays'] as num?)?.toInt() ?? 30,
      requiredFamilyId: (requiredFamilyId == null || requiredFamilyId.isEmpty)
          ? null
          : requiredFamilyId,
      conditions: parsedConditions,
      requiredCategoryName: raw['requiredCategoryName']?.toString(),
      targetWalletId: raw['targetWalletId']?.toString(),
      priority: (raw['priority'] as num?)?.toInt() ?? 100,
      version: (raw['version'] as num?)?.toInt() ?? 1,
      schemaVersion: currentSchemaVersion,
      createdAt: createdAt,
      updatedAt: updatedAt,
      dependsOnRuleIds: (raw['dependsOnRuleIds'] is List)
          ? (raw['dependsOnRuleIds'] as List)
                .map((e) => e.toString())
                .toList(growable: false)
          : const <String>[],
      emitsTriggerKind: AutomationTriggerKind.fromCode(
        raw['emitsTriggerCode']?.toString(),
      ),
      targetRouteOverride: raw['targetRouteOverride']?.toString(),
      isTemplateDerived: raw['isTemplateDerived'] as bool? ?? false,
      actionParams: rawParams,
      respectQuietHours: raw['respectQuietHours'] as bool? ?? true,
      quietHoursStartHour: (raw['quietHoursStartHour'] as num?)?.toInt() ?? 22,
      quietHoursEndHour: (raw['quietHoursEndHour'] as num?)?.toInt() ?? 7,
    );

    final validation = validateRule(candidate, existingRules: existingRules);
    if (!validation.isValid) {
      final msg =
          validation.primaryMessageVi ??
          'Quy tắc không đạt kiểm tra schema an toàn và đã bị tắt.';
      final disabled = candidate.copyWith(
        enabled: false,
        isDisabledDueToInvalidSchema: true,
        validationErrorVi: msg,
        updatedAt: refNow,
      );
      return AutomationRuleMigrationOutcome(
        isValid: false,
        wasMigrated: false,
        wasDisabled: true,
        rule: disabled,
        reasonVi: msg,
      );
    }

    return AutomationRuleMigrationOutcome(
      isValid: true,
      wasMigrated: wasLegacy,
      wasDisabled: false,
      rule: candidate,
    );
  }

  static String _safeRuleTitle(String? rawName, String rawId) {
    final clean = AutomationPrivacyRedactor.redact((rawName ?? '').trim());
    if (clean.isEmpty || containsForbiddenScriptOrUrl(clean)) {
      return rawId.isNotEmpty
          ? 'Quy tắc $rawId (Đã dừng)'
          : 'Quy tắc không hợp lệ';
    }
    return clean.length > 80 ? clean.substring(0, 80) : clean;
  }

  static DateTime? _parseDateTime(Object? raw) {
    if (raw == null) return null;
    if (raw is int) return DateTime.fromMillisecondsSinceEpoch(raw);
    if (raw is num) return DateTime.fromMillisecondsSinceEpoch(raw.toInt());
    if (raw is String) return DateTime.tryParse(raw);
    return null;
  }
}
