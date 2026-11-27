import 'package:equatable/equatable.dart';

enum AutomationTriggerKind {
  incomeSalaryReceived('income_salary', 'Nhận lương / Thu nhập lớn'),
  fuelExpenseLogged('fuel_logged', 'Đổ xăng / Sạc điện xe'),
  oilChangeLogged('oil_change', 'Thay dầu / Bảo dưỡng xe'),
  utilityBillPaid('utility_paid', 'Thanh toán điện / nước / internet'),
  appliancePurchased('appliance_bought', 'Mua đồ điện tử / gia dụng'),
  groupExpenseDetected('group_expense', 'Phát sinh chi phí nhóm / ăn chung'),
  budgetNearLimit('budget_near_limit', 'Gần vượt hạn mức ngân sách'),
  documentExpiringSoon('document_expiring', 'Giấy tờ sắp đến hạn'),
  calendarEventStartingSoon('event_starting', 'Sự kiện lịch sắp bắt đầu');

  final String code;
  final String labelVi;
  const AutomationTriggerKind(this.code, this.labelVi);

  static AutomationTriggerKind? fromCode(String? rawCode) {
    final clean = rawCode?.trim();
    if (clean == null || clean.isEmpty) return null;
    for (final value in values) {
      if (value.code == clean || value.name == clean) return value;
    }
    return null;
  }
}

enum AutomationActionKind {
  suggestSalaryBudgetAllocation(
    'allocate_budget',
    'Đề xuất phân bổ ngân sách tháng',
  ),
  logVehicleFuelCost('log_vehicle_fuel', 'Gắn chi phí nhiên liệu vào hồ sơ xe'),
  updateVehicleMaintenanceCycle(
    'update_vehicle_maint',
    'Cập nhật mốc ODO bảo dưỡng xe',
  ),
  markRecurringBillPaid('update_recurring_bill', 'Cập nhật kỳ hóa đơn định kỳ'),
  promptSaveWarranty('save_warranty', 'Đề xuất lưu phiếu bảo hành thiết bị'),
  promptSplitGroupBill('split_group_bill', 'Đề xuất chia tiền nhóm'),
  emitSpendingAlert('spending_alert', 'Phát cảnh báo kiểm soát chi tiêu'),
  createExpiryReminder('create_doc_reminder', 'Tạo lời nhắc gia hạn giấy tờ'),
  showUpcomingEventAlert(
    'event_alert',
    'Hiển thị nhắc nhở sự kiện sắp diễn ra',
  );

  final String code;
  final String labelVi;
  const AutomationActionKind(this.code, this.labelVi);

  static AutomationActionKind? fromCode(String? rawCode) {
    final clean = rawCode?.trim();
    if (clean == null || clean.isEmpty) return null;
    for (final value in values) {
      if (value.code == clean || value.name == clean) return value;
    }
    return null;
  }

  /// Financial actions can NEVER mutate wallet balances directly from automation;
  /// they must emit confirmation-required drafts or invoke an authorized ledger service.
  bool get isFinancialAction => switch (this) {
    AutomationActionKind.suggestSalaryBudgetAllocation ||
    AutomationActionKind.logVehicleFuelCost ||
    AutomationActionKind.markRecurringBillPaid ||
    AutomationActionKind.promptSplitGroupBill => true,
    _ => false,
  };

  /// Non-critical alerts/reminders that should respect quiet hours by default.
  bool get isQuietHoursDeferrable => switch (this) {
    AutomationActionKind.emitSpendingAlert ||
    AutomationActionKind.createExpiryReminder ||
    AutomationActionKind.showUpcomingEventAlert ||
    AutomationActionKind.promptSaveWarranty => true,
    _ => false,
  };

  String get defaultTargetRoute => switch (this) {
    AutomationActionKind.suggestSalaryBudgetAllocation =>
      '/wealth-tools?tab=fire',
    AutomationActionKind.logVehicleFuelCost => '/assets',
    AutomationActionKind.updateVehicleMaintenanceCycle => '/assets',
    AutomationActionKind.markRecurringBillPaid => '/assets',
    AutomationActionKind.promptSaveWarranty => '/subscriptions-warranty',
    AutomationActionKind.promptSplitGroupBill => '/family',
    AutomationActionKind.emitSpendingAlert => '/finance',
    AutomationActionKind.createExpiryReminder => '/family-documents',
    AutomationActionKind.showUpcomingEventAlert => '/planning',
  };
}

enum AutomationAuditStatus {
  suggested,
  executed,
  skippedDuplicate,
  blockedLoopGuard,
  blockedPermission,
  undone,
  failed,
  skippedCondition,
  deferredQuietHours,
  cancelledRuleDisabled,
  deadLettered,
  blockedInvalidRule,
  blockedUnverifiedSource,
}

enum AutomationRuleScope {
  personal('personal', 'Cá nhân'),
  family('family', 'Gia đình / Nhóm');

  final String code;
  final String labelVi;
  const AutomationRuleScope(this.code, this.labelVi);

  static AutomationRuleScope? fromCode(String? rawCode) {
    final clean = rawCode?.trim().toLowerCase();
    if (clean == null || clean.isEmpty) return null;
    for (final value in values) {
      if (value.code == clean || value.name == clean) return value;
    }
    return null;
  }
}

enum AutomationRuleStatus {
  active('Đang bật'),
  disabled('Đã tắt'),
  stoppedError('Đã dừng do lỗi');

  final String labelVi;
  const AutomationRuleStatus(this.labelVi);
}

enum AutomationConditionField {
  amountMinor('amountMinor', 'Số tiền (VND)', true),
  budgetUsedPct('budgetUsedPct', 'Tỉ lệ dùng ngân sách (%)', true),
  daysUntilExpiry('daysUntilExpiry', 'Số ngày còn lại', true),
  minutesUntilStart('minutesUntilStart', 'Số phút tới giờ', true),
  categoryName('categoryName', 'Danh mục', false),
  merchant('merchant', 'Đơn vị / Điểm chi', false),
  title('title', 'Tiêu đề sự kiện', false),
  walletId('walletId', 'Ví nguồn', false),
  sourceKind('sourceKind', 'Nguồn sự kiện', false);

  final String code;
  final String labelVi;
  final bool isNumeric;
  const AutomationConditionField(this.code, this.labelVi, this.isNumeric);

  static AutomationConditionField? fromCode(String? rawCode) {
    final clean = rawCode?.trim();
    if (clean == null || clean.isEmpty) return null;
    for (final value in values) {
      if (value.code == clean || value.name == clean) return value;
    }
    return null;
  }
}

enum AutomationConditionOperator {
  eq('eq', 'Bằng'),
  neq('neq', 'Khác'),
  gt('gt', 'Lớn hơn'),
  gte('gte', 'Lớn hơn hoặc bằng'),
  lt('lt', 'Nhỏ hơn'),
  lte('lte', 'Nhỏ hơn hoặc bằng'),
  contains('contains', 'Chứa từ khóa'),
  inList('inList', 'Thuộc danh sách');

  final String code;
  final String labelVi;
  const AutomationConditionOperator(this.code, this.labelVi);

  static AutomationConditionOperator? fromCode(String? rawCode) {
    final clean = rawCode?.trim();
    if (clean == null || clean.isEmpty) return null;
    for (final value in values) {
      if (value.code == clean || value.name == clean) return value;
    }
    return null;
  }
}

class AutomationCondition extends Equatable {
  final String field;
  final String op;
  final Object? value;

  const AutomationCondition({
    required this.field,
    required this.op,
    required this.value,
  });

  factory AutomationCondition.typed({
    required AutomationConditionField field,
    required AutomationConditionOperator op,
    required Object? value,
  }) {
    return AutomationCondition(field: field.code, op: op.code, value: value);
  }

  AutomationConditionField? get resolvedField =>
      AutomationConditionField.fromCode(field);

  AutomationConditionOperator? get resolvedOperator =>
      AutomationConditionOperator.fromCode(op);

  Map<String, Object?> toMap() => <String, Object?>{
    'field': field,
    'op': op,
    'value': value,
  };

  @override
  List<Object?> get props => [field, op, value];
}

enum AccountDeletionState { active, pendingDeletion, deleting, deleted }

enum AutomationMemberRole { owner, admin, member, guest, removed }

enum AutomationEventSource {
  userAction,
  ledgerVerified,
  notification,
  scheduledJob,
  aiSuggestion,
  automationChained,
}

enum AutomationCapability {
  readPersonal,
  draftFinancial,
  executeLedgerViaService,
  manageBudget,
  manageVehicle,
  readFamilyShared,
  writeFamilyShared,
  manageTasks,
  manageCalendar,
  manageDocuments,
}

class AutomationWalletRef extends Equatable {
  final String id;
  final String ownerId;
  final bool isFrozen;

  const AutomationWalletRef({
    required this.id,
    required this.ownerId,
    this.isFrozen = false,
  });

  @override
  List<Object?> get props => [id, ownerId, isFrozen];
}

class AutomationFamilyMembership extends Equatable {
  final String familyId;
  final String userId;
  final AutomationMemberRole role;
  final bool isActive;
  final Set<AutomationCapability> capabilities;

  const AutomationFamilyMembership({
    required this.familyId,
    required this.userId,
    this.role = AutomationMemberRole.member,
    this.isActive = true,
    this.capabilities = const <AutomationCapability>{
      AutomationCapability.readFamilyShared,
      AutomationCapability.writeFamilyShared,
    },
  });

  bool get canReadShared =>
      isActive &&
      role != AutomationMemberRole.removed &&
      role != AutomationMemberRole.guest &&
      capabilities.contains(AutomationCapability.readFamilyShared);

  bool get canWriteShared =>
      isActive &&
      role != AutomationMemberRole.removed &&
      role != AutomationMemberRole.guest &&
      capabilities.contains(AutomationCapability.writeFamilyShared);

  @override
  List<Object?> get props => [familyId, userId, role, isActive, capabilities];
}

class AutomationExecutionContext extends Equatable {
  final String activeUid;
  final AccountDeletionState accountDeletionState;
  final Set<AutomationCapability> capabilities;
  final Map<String, AutomationFamilyMembership> familyMemberships;
  final List<AutomationWalletRef> ownedWallets;
  final bool hasAuthorizedLedgerService;
  final bool allowUnverifiedNotifications;
  final bool isAccountOwnerVerified;
  final int quietHoursStartHour;
  final int quietHoursEndHour;

  const AutomationExecutionContext({
    required this.activeUid,
    this.accountDeletionState = AccountDeletionState.active,
    this.capabilities = const <AutomationCapability>{
      AutomationCapability.readPersonal,
      AutomationCapability.draftFinancial,
      AutomationCapability.manageBudget,
      AutomationCapability.manageVehicle,
      AutomationCapability.readFamilyShared,
      AutomationCapability.writeFamilyShared,
      AutomationCapability.manageTasks,
      AutomationCapability.manageCalendar,
      AutomationCapability.manageDocuments,
    },
    this.familyMemberships = const <String, AutomationFamilyMembership>{},
    this.ownedWallets = const <AutomationWalletRef>[],
    this.hasAuthorizedLedgerService = false,
    this.allowUnverifiedNotifications = false,
    this.isAccountOwnerVerified = true,
    this.quietHoursStartHour = 22,
    this.quietHoursEndHour = 7,
  });

  Set<String> get allowedFamilyIds => <String>{
    for (final entry in familyMemberships.entries)
      if (entry.value.isActive &&
          entry.value.role != AutomationMemberRole.removed &&
          entry.value.userId == activeUid)
        entry.key,
  };

  @override
  List<Object?> get props => [
    activeUid,
    accountDeletionState,
    capabilities,
    familyMemberships,
    ownedWallets,
    hasAuthorizedLedgerService,
    allowUnverifiedNotifications,
    isAccountOwnerVerified,
    quietHoursStartHour,
    quietHoursEndHour,
  ];
}

class AutomationDomainEvent extends Equatable {
  final String eventId;
  final AutomationTriggerKind triggerKind;
  final String actorUserId;
  final DateTime occurredAt;
  final int amountMinor;
  final String title;
  final String? categoryName;
  final String? vehicleId;
  final String? familyId;
  final int budgetUsedPct;
  final int daysUntilExpiry;
  final int minutesUntilStart;
  final bool originatedFromAutomation;
  final String? walletId;
  final String? targetWalletId;
  final String? merchant;
  final AutomationEventSource sourceKind;
  final bool isSourceVerified;
  final String? provenanceTag;
  final bool requestsDirectBalanceMutation;
  final bool requestsBankProvenanceEdit;
  final bool requestsPrivateFamilyRead;
  final int automationDepth;
  final List<String> causationRuleIds;
  final Map<String, Object?> structuredInput;

  const AutomationDomainEvent({
    required this.eventId,
    required this.triggerKind,
    required this.actorUserId,
    required this.occurredAt,
    this.amountMinor = 0,
    required this.title,
    this.categoryName,
    this.vehicleId,
    this.familyId,
    this.budgetUsedPct = 0,
    this.daysUntilExpiry = 999,
    this.minutesUntilStart = 999,
    this.originatedFromAutomation = false,
    this.walletId,
    this.targetWalletId,
    this.merchant,
    this.sourceKind = AutomationEventSource.userAction,
    this.isSourceVerified = true,
    this.provenanceTag,
    this.requestsDirectBalanceMutation = false,
    this.requestsBankProvenanceEdit = false,
    this.requestsPrivateFamilyRead = false,
    this.automationDepth = 0,
    this.causationRuleIds = const <String>[],
    this.structuredInput = const <String, Object?>{},
  });

  @override
  List<Object?> get props => [
    eventId,
    triggerKind,
    actorUserId,
    occurredAt,
    amountMinor,
    title,
    categoryName,
    vehicleId,
    familyId,
    budgetUsedPct,
    daysUntilExpiry,
    minutesUntilStart,
    originatedFromAutomation,
    walletId,
    targetWalletId,
    merchant,
    sourceKind,
    isSourceVerified,
    provenanceTag,
    requestsDirectBalanceMutation,
    requestsBankProvenanceEdit,
    requestsPrivateFamilyRead,
    automationDepth,
    causationRuleIds,
    structuredInput,
  ];
}

class AutomationRuleEntity extends Equatable {
  static const int currentSchemaVersion = 2;
  static final DateTime _epochFallback = DateTime.fromMillisecondsSinceEpoch(
    0,
    isUtc: true,
  );

  final String id;
  final String ownerId;
  final AutomationRuleScope scope;
  final String nameVi;
  final String descriptionVi;
  final AutomationTriggerKind triggerKind;
  final AutomationActionKind actionKind;
  final bool enabled;
  final bool requiresUserConfirmation;
  final int minAmountMinor;
  final int thresholdPct;
  final int leadDays;
  final String? requiredFamilyId;
  final List<AutomationCondition> conditions;
  final String? requiredCategoryName;
  final String? targetWalletId;
  final int priority;
  final int version;
  final int schemaVersion;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final List<String> dependsOnRuleIds;
  final AutomationTriggerKind? emitsTriggerKind;
  final String? targetRouteOverride;
  final bool isTemplateDerived;
  final bool isDisabledDueToInvalidSchema;
  final String? validationErrorVi;
  final Map<String, Object?> actionParams;
  final bool respectQuietHours;
  final int quietHoursStartHour;
  final int quietHoursEndHour;

  const AutomationRuleEntity({
    required this.id,
    required this.ownerId,
    AutomationRuleScope? scope,
    required this.nameVi,
    required this.descriptionVi,
    required this.triggerKind,
    required this.actionKind,
    this.enabled = true,
    this.requiresUserConfirmation = true,
    this.minAmountMinor = 0,
    this.thresholdPct = 80,
    this.leadDays = 30,
    this.requiredFamilyId,
    this.conditions = const <AutomationCondition>[],
    this.requiredCategoryName,
    this.targetWalletId,
    this.priority = 100,
    this.version = 1,
    this.schemaVersion = currentSchemaVersion,
    this.createdAt,
    this.updatedAt,
    this.dependsOnRuleIds = const <String>[],
    this.emitsTriggerKind,
    this.targetRouteOverride,
    this.isTemplateDerived = false,
    this.isDisabledDueToInvalidSchema = false,
    this.validationErrorVi,
    this.actionParams = const <String, Object?>{},
    this.respectQuietHours = true,
    this.quietHoursStartHour = 22,
    this.quietHoursEndHour = 7,
  }) : scope =
           scope ??
           ((requiredFamilyId != null && requiredFamilyId != '')
               ? AutomationRuleScope.family
               : AutomationRuleScope.personal);

  DateTime get effectiveCreatedAt => createdAt ?? _epochFallback;
  DateTime get effectiveUpdatedAt => updatedAt ?? effectiveCreatedAt;

  AutomationRuleStatus get runtimeStatus {
    if (isDisabledDueToInvalidSchema ||
        (validationErrorVi != null && validationErrorVi!.isNotEmpty)) {
      return AutomationRuleStatus.stoppedError;
    }
    return enabled
        ? AutomationRuleStatus.active
        : AutomationRuleStatus.disabled;
  }

  AutomationRuleEntity copyWith({
    String? nameVi,
    String? descriptionVi,
    AutomationRuleScope? scope,
    bool? enabled,
    bool? requiresUserConfirmation,
    int? minAmountMinor,
    int? thresholdPct,
    int? leadDays,
    String? requiredFamilyId,
    bool clearRequiredFamilyId = false,
    List<AutomationCondition>? conditions,
    String? requiredCategoryName,
    bool clearRequiredCategoryName = false,
    String? targetWalletId,
    bool clearTargetWalletId = false,
    int? priority,
    int? version,
    int? schemaVersion,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<String>? dependsOnRuleIds,
    AutomationTriggerKind? emitsTriggerKind,
    bool clearEmitsTriggerKind = false,
    String? targetRouteOverride,
    bool clearTargetRouteOverride = false,
    bool? isTemplateDerived,
    bool? isDisabledDueToInvalidSchema,
    String? validationErrorVi,
    bool clearValidationError = false,
    Map<String, Object?>? actionParams,
    bool? respectQuietHours,
    int? quietHoursStartHour,
    int? quietHoursEndHour,
  }) {
    final nextFamilyId = clearRequiredFamilyId
        ? null
        : (requiredFamilyId ?? this.requiredFamilyId);
    return AutomationRuleEntity(
      id: id,
      ownerId: ownerId,
      scope: scope ?? this.scope,
      nameVi: nameVi ?? this.nameVi,
      descriptionVi: descriptionVi ?? this.descriptionVi,
      triggerKind: triggerKind,
      actionKind: actionKind,
      enabled: enabled ?? this.enabled,
      requiresUserConfirmation:
          requiresUserConfirmation ?? this.requiresUserConfirmation,
      minAmountMinor: minAmountMinor ?? this.minAmountMinor,
      thresholdPct: thresholdPct ?? this.thresholdPct,
      leadDays: leadDays ?? this.leadDays,
      requiredFamilyId: nextFamilyId,
      conditions: conditions ?? this.conditions,
      requiredCategoryName: clearRequiredCategoryName
          ? null
          : (requiredCategoryName ?? this.requiredCategoryName),
      targetWalletId: clearTargetWalletId
          ? null
          : (targetWalletId ?? this.targetWalletId),
      priority: priority ?? this.priority,
      version: version ?? this.version,
      schemaVersion: schemaVersion ?? this.schemaVersion,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      dependsOnRuleIds: dependsOnRuleIds ?? this.dependsOnRuleIds,
      emitsTriggerKind: clearEmitsTriggerKind
          ? null
          : (emitsTriggerKind ?? this.emitsTriggerKind),
      targetRouteOverride: clearTargetRouteOverride
          ? null
          : (targetRouteOverride ?? this.targetRouteOverride),
      isTemplateDerived: isTemplateDerived ?? this.isTemplateDerived,
      isDisabledDueToInvalidSchema:
          isDisabledDueToInvalidSchema ?? this.isDisabledDueToInvalidSchema,
      validationErrorVi: clearValidationError
          ? null
          : (validationErrorVi ?? this.validationErrorVi),
      actionParams: actionParams ?? this.actionParams,
      respectQuietHours: respectQuietHours ?? this.respectQuietHours,
      quietHoursStartHour: quietHoursStartHour ?? this.quietHoursStartHour,
      quietHoursEndHour: quietHoursEndHour ?? this.quietHoursEndHour,
    );
  }

  @override
  List<Object?> get props => [
    id,
    ownerId,
    scope,
    nameVi,
    descriptionVi,
    triggerKind,
    actionKind,
    enabled,
    requiresUserConfirmation,
    minAmountMinor,
    thresholdPct,
    leadDays,
    requiredFamilyId,
    conditions,
    requiredCategoryName,
    targetWalletId,
    priority,
    version,
    schemaVersion,
    createdAt,
    updatedAt,
    dependsOnRuleIds,
    emitsTriggerKind,
    targetRouteOverride,
    isTemplateDerived,
    isDisabledDueToInvalidSchema,
    validationErrorVi,
    actionParams,
    respectQuietHours,
    quietHoursStartHour,
    quietHoursEndHour,
  ];
}

class AutomationActionSuggestion extends Equatable {
  final String suggestionId;
  final String idempotencyKey;
  final String ruleId;
  final int ruleVersion;
  final String sourceEventId;
  final AutomationActionKind actionKind;
  final String headlineVi;
  final String detailVi;
  final String targetRoute;
  final Map<String, Object?> payload;
  final bool requiresUserConfirmation;
  final bool supportsUndo;
  final DateTime createdAt;

  const AutomationActionSuggestion({
    required this.suggestionId,
    required this.idempotencyKey,
    required this.ruleId,
    this.ruleVersion = 1,
    required this.sourceEventId,
    required this.actionKind,
    required this.headlineVi,
    required this.detailVi,
    required this.targetRoute,
    this.payload = const <String, Object?>{},
    this.requiresUserConfirmation = true,
    this.supportsUndo = true,
    required this.createdAt,
  });

  @override
  List<Object?> get props => [
    suggestionId,
    idempotencyKey,
    ruleId,
    ruleVersion,
    sourceEventId,
    actionKind,
    headlineVi,
    detailVi,
    targetRoute,
    payload,
    requiresUserConfirmation,
    supportsUndo,
    createdAt,
  ];
}

class AutomationAuditEntry extends Equatable {
  final String auditId;
  final String idempotencyKey;
  final String ruleId;
  final int ruleVersion;
  final String sourceEventId;
  final String actorUserId;
  final AutomationActionKind actionKind;
  final AutomationAuditStatus status;
  final String summaryVi;
  final DateTime timestamp;
  final String? undoReferenceId;
  final String? actionId;
  final String? operationId;
  final String? executionKey;
  final String? compensatesAuditId;
  final String? deniedReasonCode;
  final String? redactedErrorVi;
  final List<String> executedActions;
  final List<String> skippedActions;

  const AutomationAuditEntry({
    required this.auditId,
    required this.idempotencyKey,
    required this.ruleId,
    this.ruleVersion = 1,
    required this.sourceEventId,
    required this.actorUserId,
    required this.actionKind,
    required this.status,
    required this.summaryVi,
    required this.timestamp,
    this.undoReferenceId,
    this.actionId,
    this.operationId,
    this.executionKey,
    this.compensatesAuditId,
    this.deniedReasonCode,
    this.redactedErrorVi,
    this.executedActions = const <String>[],
    this.skippedActions = const <String>[],
  });

  bool get isCompensatingUndo =>
      compensatesAuditId != null && compensatesAuditId!.isNotEmpty;

  bool isUndoneIn(Iterable<AutomationAuditEntry> entries) {
    if (status == AutomationAuditStatus.undone) return true;
    return entries.any((e) => e.compensatesAuditId == auditId);
  }

  /// Creates an immutable compensating undo audit entry without mutating or
  /// deleting the original audit record.
  AutomationAuditEntry createCompensatingUndo({
    required String undoAuditId,
    required String undoOperationId,
    required DateTime undoneAt,
    String? reasonVi,
  }) {
    return AutomationAuditEntry(
      auditId: undoAuditId,
      idempotencyKey: 'undo_$idempotencyKey',
      ruleId: ruleId,
      ruleVersion: ruleVersion,
      sourceEventId: sourceEventId,
      actorUserId: actorUserId,
      actionKind: actionKind,
      status: AutomationAuditStatus.undone,
      summaryVi: reasonVi ?? 'Hoàn tác bù trừ: $summaryVi',
      timestamp: undoneAt,
      undoReferenceId: undoReferenceId ?? actionId ?? auditId,
      actionId: actionId,
      operationId: undoOperationId,
      executionKey: executionKey,
      compensatesAuditId: auditId,
      executedActions: <String>['compensating_undo:${actionKind.code}'],
      skippedActions: const <String>[],
    );
  }

  AutomationAuditEntry markUndone(DateTime undoneAt) {
    return AutomationAuditEntry(
      auditId: auditId,
      idempotencyKey: idempotencyKey,
      ruleId: ruleId,
      ruleVersion: ruleVersion,
      sourceEventId: sourceEventId,
      actorUserId: actorUserId,
      actionKind: actionKind,
      status: AutomationAuditStatus.undone,
      summaryVi: '$summaryVi (Đã hoàn tác)',
      timestamp: undoneAt,
      undoReferenceId: undoReferenceId,
      actionId: actionId,
      operationId: operationId,
      executionKey: executionKey,
      compensatesAuditId: compensatesAuditId,
      deniedReasonCode: deniedReasonCode,
      redactedErrorVi: redactedErrorVi,
      executedActions: executedActions,
      skippedActions: skippedActions,
    );
  }

  @override
  List<Object?> get props => [
    auditId,
    idempotencyKey,
    ruleId,
    ruleVersion,
    sourceEventId,
    actorUserId,
    actionKind,
    status,
    summaryVi,
    timestamp,
    undoReferenceId,
    actionId,
    operationId,
    executionKey,
    compensatesAuditId,
    deniedReasonCode,
    redactedErrorVi,
    executedActions,
    skippedActions,
  ];
}

enum AutomationQueueItemStatus {
  pending,
  running,
  completed,
  deferredQuietHours,
  retrying,
  deadLetter,
  cancelled,
}

class AutomationQueuedExecution extends Equatable {
  final String executionKey;
  final String ruleId;
  final int ruleVersion;
  final String triggerId;
  final int occurrence;
  final String userId;
  final AutomationActionKind actionKind;
  final String? familyId;
  final String? walletId;
  final AutomationDomainEvent event;
  final AutomationQueueItemStatus status;
  final int attemptCount;
  final int maxAttempts;
  final DateTime enqueuedAt;
  final DateTime nextAttemptAt;
  final String? lastErrorRedacted;
  final String? cancelReasonVi;

  const AutomationQueuedExecution({
    required this.executionKey,
    required this.ruleId,
    required this.ruleVersion,
    required this.triggerId,
    this.occurrence = 1,
    required this.userId,
    required this.actionKind,
    this.familyId,
    this.walletId,
    required this.event,
    this.status = AutomationQueueItemStatus.pending,
    this.attemptCount = 0,
    this.maxAttempts = 3,
    required this.enqueuedAt,
    required this.nextAttemptAt,
    this.lastErrorRedacted,
    this.cancelReasonVi,
  });

  bool get isTerminal =>
      status == AutomationQueueItemStatus.completed ||
      status == AutomationQueueItemStatus.deadLetter ||
      status == AutomationQueueItemStatus.cancelled;

  bool get isActivePending =>
      status == AutomationQueueItemStatus.pending ||
      status == AutomationQueueItemStatus.retrying ||
      status == AutomationQueueItemStatus.deferredQuietHours;

  AutomationQueuedExecution copyWith({
    AutomationQueueItemStatus? status,
    int? attemptCount,
    DateTime? nextAttemptAt,
    String? lastErrorRedacted,
    bool clearError = false,
    String? cancelReasonVi,
  }) {
    return AutomationQueuedExecution(
      executionKey: executionKey,
      ruleId: ruleId,
      ruleVersion: ruleVersion,
      triggerId: triggerId,
      occurrence: occurrence,
      userId: userId,
      actionKind: actionKind,
      familyId: familyId,
      walletId: walletId,
      event: event,
      status: status ?? this.status,
      attemptCount: attemptCount ?? this.attemptCount,
      maxAttempts: maxAttempts,
      enqueuedAt: enqueuedAt,
      nextAttemptAt: nextAttemptAt ?? this.nextAttemptAt,
      lastErrorRedacted: clearError
          ? null
          : (lastErrorRedacted ?? this.lastErrorRedacted),
      cancelReasonVi: cancelReasonVi ?? this.cancelReasonVi,
    );
  }

  @override
  List<Object?> get props => [
    executionKey,
    ruleId,
    ruleVersion,
    triggerId,
    occurrence,
    userId,
    actionKind,
    familyId,
    walletId,
    event,
    status,
    attemptCount,
    maxAttempts,
    enqueuedAt,
    nextAttemptAt,
    lastErrorRedacted,
    cancelReasonVi,
  ];
}

class AutomationDryRunMatchedRecord extends Equatable {
  final String eventId;
  final String ruleId;
  final int ruleVersion;
  final String ruleNameVi;
  final String matchedConditionsSummaryVi;
  final AutomationActionKind plannedActionKind;
  final String plannedHeadlineVi;
  final bool requiresUserConfirmation;

  const AutomationDryRunMatchedRecord({
    required this.eventId,
    required this.ruleId,
    required this.ruleVersion,
    required this.ruleNameVi,
    required this.matchedConditionsSummaryVi,
    required this.plannedActionKind,
    required this.plannedHeadlineVi,
    required this.requiresUserConfirmation,
  });

  @override
  List<Object?> get props => [
    eventId,
    ruleId,
    ruleVersion,
    ruleNameVi,
    matchedConditionsSummaryVi,
    plannedActionKind,
    plannedHeadlineVi,
    requiresUserConfirmation,
  ];
}

class AutomationDryRunSkippedRecord extends Equatable {
  final String eventId;
  final String ruleId;
  final String reasonCode;
  final String reasonVi;

  const AutomationDryRunSkippedRecord({
    required this.eventId,
    required this.ruleId,
    required this.reasonCode,
    required this.reasonVi,
  });

  @override
  List<Object?> get props => [eventId, ruleId, reasonCode, reasonVi];
}

class AutomationDryRunReport extends Equatable {
  final DateTime simulatedAt;
  final int totalEventsEvaluated;
  final int totalRulesEvaluated;
  final List<AutomationDryRunMatchedRecord> matchedRecords;
  final List<AutomationActionSuggestion> plannedActions;
  final List<AutomationDryRunSkippedRecord> skippedOrDeniedRecords;
  final bool mutatedRepository;

  const AutomationDryRunReport({
    required this.simulatedAt,
    required this.totalEventsEvaluated,
    required this.totalRulesEvaluated,
    required this.matchedRecords,
    required this.plannedActions,
    required this.skippedOrDeniedRecords,
    this.mutatedRepository = false,
  });

  @override
  List<Object?> get props => [
    simulatedAt,
    totalEventsEvaluated,
    totalRulesEvaluated,
    matchedRecords,
    plannedActions,
    skippedOrDeniedRecords,
    mutatedRepository,
  ];
}

enum AutomationTemplateCategory {
  budget('Ngân sách'),
  reminder('Nhắc hạn'),
  merchantMapping('Phân loại chi tiêu');

  final String labelVi;
  const AutomationTemplateCategory(this.labelVi);
}

class AutomationLocalBehaviorSignals extends Equatable {
  final bool personalizationOptIn;
  final int salaryDepositsObserved;
  final int averageSalaryMinor;
  final List<String> topRecurringMerchants;
  final int nearLimitBudgetCount;
  final int expiringDocumentCount;
  final int fuelTransactionCount;

  const AutomationLocalBehaviorSignals({
    this.personalizationOptIn = true,
    this.salaryDepositsObserved = 0,
    this.averageSalaryMinor = 0,
    this.topRecurringMerchants = const <String>[],
    this.nearLimitBudgetCount = 0,
    this.expiringDocumentCount = 0,
    this.fuelTransactionCount = 0,
  });

  bool get hasSufficientData =>
      salaryDepositsObserved > 0 ||
      topRecurringMerchants.isNotEmpty ||
      nearLimitBudgetCount > 0 ||
      expiringDocumentCount > 0 ||
      fuelTransactionCount > 0;

  @override
  List<Object?> get props => [
    personalizationOptIn,
    salaryDepositsObserved,
    averageSalaryMinor,
    topRecurringMerchants,
    nearLimitBudgetCount,
    expiringDocumentCount,
    fuelTransactionCount,
  ];
}

class AutomationTemplateRecommendation extends Equatable {
  final String templateId;
  final AutomationTemplateCategory category;
  final String titleVi;
  final String descriptionVi;
  final String explainWhyVi;
  final bool isSupported;
  final String? unsupportedReasonVi;
  final AutomationRuleEntity proposedRule;

  const AutomationTemplateRecommendation({
    required this.templateId,
    required this.category,
    required this.titleVi,
    required this.descriptionVi,
    required this.explainWhyVi,
    this.isSupported = true,
    this.unsupportedReasonVi,
    required this.proposedRule,
  });

  @override
  List<Object?> get props => [
    templateId,
    category,
    titleVi,
    descriptionVi,
    explainWhyVi,
    isSupported,
    unsupportedReasonVi,
    proposedRule,
  ];
}
