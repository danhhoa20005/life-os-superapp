import 'dart:async';

import 'package:equatable/equatable.dart';

import '../session/lifeos_session_coordinator.dart';

/// Domain-specific conflict resolution policy for queued offline mutations (`X04.02`).
enum OutboxConflictPolicy {
  lastWriteWins('last_write_wins'),
  idempotentLedger('idempotent_ledger'),
  calendarEtag('calendar_etag'),
  serverAuthoritativeFamily('server_authoritative_family');

  final String wireValue;
  const OutboxConflictPolicy(this.wireValue);

  static OutboxConflictPolicy defaultForEntityType(String entityType) {
    switch (entityType.trim().toLowerCase()) {
      case 'transaction':
      case 'wallet':
      case 'ledger':
      case 'transfer':
        return OutboxConflictPolicy.idempotentLedger;
      case 'calendar_event':
      case 'calendar':
      case 'event':
        return OutboxConflictPolicy.calendarEtag;
      case 'family':
      case 'family_invite':
      case 'family_member':
      case 'family_split':
      case 'shared_fund':
        return OutboxConflictPolicy.serverAuthoritativeFamily;
      default:
        return OutboxConflictPolicy.lastWriteWins;
    }
  }

  static OutboxConflictPolicy fromWire(String? raw, {String entityType = ''}) {
    for (final p in values) {
      if (p.wireValue == raw || p.name == raw) return p;
    }
    return defaultForEntityType(entityType);
  }
}

/// Authoritative outcome of resolving or executing an offline sync command (`X04.02`).
enum SyncResolutionOutcome {
  applied,
  duplicateAlreadyConfirmed,
  mergedNonOverlapping,
  conflictRequiresUser,
  rejectedServerAuthoritative,
  abortedStaleSession,
}

/// Pure-Dart exception indicating the backend revoked or denied authorization.
class SyncPermissionRevokedException implements Exception {
  final String code;
  final String message;

  const SyncPermissionRevokedException({
    this.code = 'permission-denied',
    this.message = 'Máy chủ đã thu hồi hoặc từ chối quyền thao tác.',
  });

  @override
  String toString() => 'SyncPermissionRevokedException($code): $message';
}

/// Immutable offline sync command envelope carrying idempotency, session fencing,
/// optimistic version/ETag preconditions, and 3-way merge base snapshot (`X04.02`).
class SyncCommandEnvelope extends Equatable {
  final String operationId;
  final String uid;
  final int sessionGeneration;
  final String resourcePath;
  final OutboxConflictPolicy conflictPolicy;
  final int? expectedVersion;
  final String? expectedEtag;
  final Map<String, dynamic> localPayload;
  final Map<String, dynamic>? basePayload;
  final int createdAtMs;
  final bool isDelete;
  final String? correlationId;

  const SyncCommandEnvelope({
    required this.operationId,
    required this.uid,
    required this.sessionGeneration,
    required this.resourcePath,
    required this.conflictPolicy,
    this.expectedVersion,
    this.expectedEtag,
    required this.localPayload,
    this.basePayload,
    required this.createdAtMs,
    this.isDelete = false,
    this.correlationId,
  });

  factory SyncCommandEnvelope.forEntity({
    required String operationId,
    required String uid,
    required int sessionGeneration,
    required String entityType,
    required String entityId,
    required Map<String, dynamic> localPayload,
    required int createdAtMs,
    OutboxConflictPolicy? conflictPolicy,
    int? expectedVersion,
    String? expectedEtag,
    Map<String, dynamic>? basePayload,
    bool isDelete = false,
    String? correlationId,
  }) {
    final cleanType = entityType.trim();
    final cleanId = entityId.trim();
    return SyncCommandEnvelope(
      operationId: operationId,
      uid: uid,
      sessionGeneration: sessionGeneration,
      resourcePath: '$cleanType/$cleanId',
      conflictPolicy:
          conflictPolicy ??
          OutboxConflictPolicy.defaultForEntityType(cleanType),
      expectedVersion: expectedVersion,
      expectedEtag: expectedEtag,
      localPayload: localPayload,
      basePayload: basePayload,
      createdAtMs: createdAtMs,
      isDelete: isDelete,
      correlationId: correlationId,
    );
  }

  SyncCommandEnvelope copyWith({
    String? operationId,
    String? uid,
    int? sessionGeneration,
    String? resourcePath,
    OutboxConflictPolicy? conflictPolicy,
    int? expectedVersion,
    bool clearExpectedVersion = false,
    String? expectedEtag,
    bool clearExpectedEtag = false,
    Map<String, dynamic>? localPayload,
    Map<String, dynamic>? basePayload,
    bool clearBasePayload = false,
    int? createdAtMs,
    bool? isDelete,
    String? correlationId,
  }) {
    return SyncCommandEnvelope(
      operationId: operationId ?? this.operationId,
      uid: uid ?? this.uid,
      sessionGeneration: sessionGeneration ?? this.sessionGeneration,
      resourcePath: resourcePath ?? this.resourcePath,
      conflictPolicy: conflictPolicy ?? this.conflictPolicy,
      expectedVersion: clearExpectedVersion
          ? null
          : (expectedVersion ?? this.expectedVersion),
      expectedEtag: clearExpectedEtag
          ? null
          : (expectedEtag ?? this.expectedEtag),
      localPayload: localPayload ?? this.localPayload,
      basePayload: clearBasePayload ? null : (basePayload ?? this.basePayload),
      createdAtMs: createdAtMs ?? this.createdAtMs,
      isDelete: isDelete ?? this.isDelete,
      correlationId: correlationId ?? this.correlationId,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'operationId': operationId,
    'uid': uid,
    'sessionGeneration': sessionGeneration,
    'resourcePath': resourcePath,
    'conflictPolicy': conflictPolicy.wireValue,
    if (expectedVersion != null) 'expectedVersion': expectedVersion,
    if (expectedEtag != null) 'expectedEtag': expectedEtag,
    'localPayload': localPayload,
    if (basePayload != null) 'basePayload': basePayload,
    'createdAtMs': createdAtMs,
    'isDelete': isDelete,
    if (correlationId != null) 'correlationId': correlationId,
  };

  factory SyncCommandEnvelope.fromJson(Map<String, dynamic> map) {
    final resourcePath = (map['resourcePath'] ?? '').toString();
    final entityType = resourcePath.contains('/')
        ? resourcePath.split('/').first
        : '';
    return SyncCommandEnvelope(
      operationId: (map['operationId'] ?? '').toString(),
      uid: (map['uid'] ?? '').toString(),
      sessionGeneration: (map['sessionGeneration'] as num?)?.toInt() ?? 0,
      resourcePath: resourcePath,
      conflictPolicy: OutboxConflictPolicy.fromWire(
        map['conflictPolicy']?.toString(),
        entityType: entityType,
      ),
      expectedVersion: (map['expectedVersion'] as num?)?.toInt(),
      expectedEtag: map['expectedEtag']?.toString(),
      localPayload: map['localPayload'] is Map<Object?, Object?>
          ? Map<String, dynamic>.from(
              map['localPayload'] as Map<Object?, Object?>,
            )
          : const <String, dynamic>{},
      basePayload: map['basePayload'] is Map<Object?, Object?>
          ? Map<String, dynamic>.from(
              map['basePayload'] as Map<Object?, Object?>,
            )
          : null,
      createdAtMs: (map['createdAtMs'] as num?)?.toInt() ?? 0,
      isDelete: map['isDelete'] == true,
      correlationId: map['correlationId']?.toString(),
    );
  }

  @override
  List<Object?> get props => [
    operationId,
    uid,
    sessionGeneration,
    resourcePath,
    conflictPolicy,
    expectedVersion,
    expectedEtag,
    localPayload,
    basePayload,
    createdAtMs,
    isDelete,
    correlationId,
  ];
}

/// Deterministic resolution output emitted by [SyncConflictResolver] and [OfflineSyncExecutor].
class SyncResolutionResult extends Equatable {
  final SyncResolutionOutcome outcome;
  final String operationId;
  final String resourcePath;
  final OutboxConflictPolicy policy;
  final Map<String, dynamic>? mergedPayload;
  final Map<String, dynamic>? authoritativePayload;
  final List<String> conflictingFields;
  final int? resolvedVersion;
  final String? resolvedEtag;
  final String? reasonCode;
  final String? reasonMessage;

  const SyncResolutionResult({
    required this.outcome,
    required this.operationId,
    required this.resourcePath,
    required this.policy,
    this.mergedPayload,
    this.authoritativePayload,
    this.conflictingFields = const <String>[],
    this.resolvedVersion,
    this.resolvedEtag,
    this.reasonCode,
    this.reasonMessage,
  });

  bool get isConverged =>
      outcome == SyncResolutionOutcome.applied ||
      outcome == SyncResolutionOutcome.duplicateAlreadyConfirmed ||
      outcome == SyncResolutionOutcome.mergedNonOverlapping;

  bool get requiresUserResolution =>
      outcome == SyncResolutionOutcome.conflictRequiresUser;

  bool get wasRejectedServerAuthoritative =>
      outcome == SyncResolutionOutcome.rejectedServerAuthoritative;

  bool get wasAbortedStaleSession =>
      outcome == SyncResolutionOutcome.abortedStaleSession;

  @override
  List<Object?> get props => [
    outcome,
    operationId,
    resourcePath,
    policy,
    mergedPayload,
    authoritativePayload,
    conflictingFields,
    resolvedVersion,
    resolvedEtag,
    reasonCode,
    reasonMessage,
  ];
}

/// Result returned by `queryIdempotencyStatus(operationId)` after timeout or retry.
class SyncIdempotencyStatus extends Equatable {
  final String operationId;
  final bool isConfirmed;
  final int? serverVersion;
  final String? serverEtag;
  final Map<String, dynamic>? authoritativePayload;
  final bool serverIsDeleted;
  final bool hasServerPermission;
  final String? reasonCode;

  const SyncIdempotencyStatus({
    required this.operationId,
    required this.isConfirmed,
    this.serverVersion,
    this.serverEtag,
    this.authoritativePayload,
    this.serverIsDeleted = false,
    this.hasServerPermission = true,
    this.reasonCode,
  });

  @override
  List<Object?> get props => [
    operationId,
    isConfirmed,
    serverVersion,
    serverEtag,
    authoritativePayload,
    serverIsDeleted,
    hasServerPermission,
    reasonCode,
  ];
}

typedef SyncSendCommand =
    Future<SyncResolutionResult> Function(SyncCommandEnvelope envelope);

typedef SyncIdempotencyQuery =
    Future<SyncIdempotencyStatus> Function(String operationId);

typedef SyncLocalApplyCallback =
    FutureOr<void> Function(
      SyncCommandEnvelope envelope,
      SyncResolutionResult result,
    );

/// Pure-Dart domain-aware conflict resolver enforcing LifeOS invariants (`X04.02`).
abstract final class SyncConflictResolver {
  static const Set<String> _ledgerCriticalKeys = <String>{
    'amountMinor',
    'amount',
    'walletId',
    'targetWalletId',
    'sourceWalletId',
    'destinationWalletId',
    'balanceMinor',
    'deltaMinor',
    'direction',
    'kind',
    'currencyCode',
  };

  static const Set<String> _concurrencyMetadataKeys = <String>{
    'etag',
    'expectedEtag',
    'version',
    'expectedVersion',
    'projectionVersion',
    'updatedAtMs',
    'updatedAtEpochMs',
    'syncedAtMs',
    'operationId',
    'lastOperationId',
    'confirmedOperationIds',
    'syncStatus',
  };

  static const Set<String> _trustedBankTokens = <String>{
    'verified',
    'bankapi',
    'bankwebhook',
    'sepayapi',
    'sepaywebhook',
    'trustedserverbank',
    'serverbank',
  };

  static const Set<String> _revokedMemberStatuses = <String>{
    'removed',
    'revoked',
    'suspended',
    'left',
    'kicked',
    'expired',
    'disabled',
  };

  static const Set<String> _familyAuthorityKeys = <String>{
    'role',
    'actorRole',
    'roles',
    'permissions',
    'ownerId',
    'members',
    'memberIds',
    'status',
    'active',
    'isActive',
    'removed',
    'isRemoved',
    'revoked',
  };

  /// Deterministically resolves an offline [envelope] against current server state.
  static SyncResolutionResult resolve({
    required SyncCommandEnvelope envelope,
    Map<String, dynamic>? serverPayload,
    int? serverVersion,
    String? serverEtag,
    int? serverUpdatedAtMs,
    Set<String> serverConfirmedOperationIds = const <String>{},
    bool serverIsDeleted = false,
    bool hasServerPermission = true,
  }) {
    final cleanOpId = envelope.operationId.trim();
    final cleanUid = envelope.uid.trim();
    final cleanPath = envelope.resourcePath.trim();
    if (cleanOpId.isEmpty) {
      throw ArgumentError.value(
        envelope.operationId,
        'envelope.operationId',
        'operationId must not be empty.',
      );
    }
    if (cleanUid.isEmpty) {
      throw ArgumentError.value(
        envelope.uid,
        'envelope.uid',
        'uid must not be empty.',
      );
    }
    if (cleanPath.isEmpty) {
      throw ArgumentError.value(
        envelope.resourcePath,
        'envelope.resourcePath',
        'resourcePath must not be empty.',
      );
    }

    final effectiveServerVersion =
        serverVersion ??
        _readInt(serverPayload?['version']) ??
        _readInt(serverPayload?['projectionVersion']);
    final effectiveServerEtag = _nonEmptyString(
      serverEtag ?? serverPayload?['etag']?.toString(),
    );

    // 1. Idempotent operation deduplication applies across ALL domains.
    if (serverConfirmedOperationIds.contains(cleanOpId) ||
        _serverPayloadContainsOperationId(serverPayload, cleanOpId)) {
      return SyncResolutionResult(
        outcome: SyncResolutionOutcome.duplicateAlreadyConfirmed,
        operationId: cleanOpId,
        resourcePath: cleanPath,
        policy: envelope.conflictPolicy,
        authoritativePayload: _copyMapOrNull(serverPayload),
        resolvedVersion: effectiveServerVersion,
        resolvedEtag: effectiveServerEtag,
        reasonCode: 'IDEMPOTENT_DUPLICATE_OPERATION',
        reasonMessage:
            'Thao tác đã được máy chủ xác nhận trước đó (bỏ qua ghi trùng).',
      );
    }

    // 2. Permission revocation fails closed for every domain.
    if (!hasServerPermission) {
      return SyncResolutionResult(
        outcome: SyncResolutionOutcome.rejectedServerAuthoritative,
        operationId: cleanOpId,
        resourcePath: cleanPath,
        policy: envelope.conflictPolicy,
        authoritativePayload: _copyMapOrNull(serverPayload),
        resolvedVersion: effectiveServerVersion,
        resolvedEtag: effectiveServerEtag,
        reasonCode: 'PERMISSION_REVOKED',
        reasonMessage: 'Quyền truy cập đã bị thu hồi trên máy chủ.',
      );
    }

    switch (envelope.conflictPolicy) {
      case OutboxConflictPolicy.idempotentLedger:
        return _resolveIdempotentLedger(
          envelope: envelope,
          serverPayload: serverPayload,
          effectiveServerVersion: effectiveServerVersion,
          effectiveServerEtag: effectiveServerEtag,
          serverIsDeleted: serverIsDeleted,
        );
      case OutboxConflictPolicy.calendarEtag:
        return _resolveCalendarEtag(
          envelope: envelope,
          serverPayload: serverPayload,
          effectiveServerVersion: effectiveServerVersion,
          effectiveServerEtag: effectiveServerEtag,
          serverIsDeleted: serverIsDeleted,
        );
      case OutboxConflictPolicy.serverAuthoritativeFamily:
        return _resolveServerAuthoritativeFamily(
          envelope: envelope,
          serverPayload: serverPayload,
          effectiveServerVersion: effectiveServerVersion,
          effectiveServerEtag: effectiveServerEtag,
          serverIsDeleted: serverIsDeleted,
        );
      case OutboxConflictPolicy.lastWriteWins:
        return _resolveLastWriteWins(
          envelope: envelope,
          serverPayload: serverPayload,
          effectiveServerVersion: effectiveServerVersion,
          effectiveServerEtag: effectiveServerEtag,
          serverUpdatedAtMs: serverUpdatedAtMs,
          serverIsDeleted: serverIsDeleted,
        );
    }
  }

  static SyncResolutionResult _resolveIdempotentLedger({
    required SyncCommandEnvelope envelope,
    required Map<String, dynamic>? serverPayload,
    required int? effectiveServerVersion,
    required String? effectiveServerEtag,
    required bool serverIsDeleted,
  }) {
    // Bank-verified / webhook / bankApi provenance is immutable by offline clients.
    if (_hasVerifiedBankProvenance(serverPayload) ||
        _hasVerifiedBankProvenance(envelope.basePayload)) {
      return SyncResolutionResult(
        outcome: SyncResolutionOutcome.rejectedServerAuthoritative,
        operationId: envelope.operationId,
        resourcePath: envelope.resourcePath,
        policy: envelope.conflictPolicy,
        authoritativePayload: _copyMapOrNull(serverPayload),
        resolvedVersion: effectiveServerVersion,
        resolvedEtag: effectiveServerEtag,
        reasonCode: 'IMMUTABLE_BANK_PROVENANCE',
        reasonMessage:
            'Giao dịch có nguồn ngân hàng xác thực từ máy chủ không thể bị ghi đè từ hàng đợi ngoại tuyến.',
      );
    }

    final localDeleted = _isLocalDeleted(envelope);
    final remoteDeleted = _isServerDeleted(serverIsDeleted, serverPayload);

    if (remoteDeleted) {
      if (!localDeleted) {
        return SyncResolutionResult(
          outcome: SyncResolutionOutcome.conflictRequiresUser,
          operationId: envelope.operationId,
          resourcePath: envelope.resourcePath,
          policy: envelope.conflictPolicy,
          authoritativePayload: _copyMapOrNull(serverPayload),
          conflictingFields: const <String>['deleted'],
          resolvedVersion: effectiveServerVersion,
          resolvedEtag: effectiveServerEtag,
          reasonCode: 'DELETE_VS_EDIT_CONFLICT',
          reasonMessage:
              'Giao dịch đã bị xóa trên máy chủ trong khi thiết bị chỉnh sửa ngoại tuyến.',
        );
      }
      if (effectiveServerVersion != null &&
          envelope.expectedVersion != null &&
          envelope.expectedVersion != effectiveServerVersion) {
        return SyncResolutionResult(
          outcome: SyncResolutionOutcome.conflictRequiresUser,
          operationId: envelope.operationId,
          resourcePath: envelope.resourcePath,
          policy: envelope.conflictPolicy,
          authoritativePayload: _copyMapOrNull(serverPayload),
          conflictingFields: const <String>['version', 'deleted'],
          resolvedVersion: effectiveServerVersion,
          resolvedEtag: effectiveServerEtag,
          reasonCode: 'VERSION_MISMATCH',
          reasonMessage:
              'Phiên bản giao dịch trên máy chủ đã thay đổi, cần xác nhận trước khi xóa.',
        );
      }
      return SyncResolutionResult(
        outcome: SyncResolutionOutcome.applied,
        operationId: envelope.operationId,
        resourcePath: envelope.resourcePath,
        policy: envelope.conflictPolicy,
        authoritativePayload: _copyMapOrNull(serverPayload),
        resolvedVersion: effectiveServerVersion,
        resolvedEtag: effectiveServerEtag,
      );
    }

    if (serverPayload == null) {
      if (!localDeleted &&
          envelope.expectedVersion != null &&
          envelope.expectedVersion! > 0) {
        return SyncResolutionResult(
          outcome: SyncResolutionOutcome.conflictRequiresUser,
          operationId: envelope.operationId,
          resourcePath: envelope.resourcePath,
          policy: envelope.conflictPolicy,
          conflictingFields: const <String>['deleted'],
          reasonCode: 'MISSING_EXPECTED_LEDGER_RECORD',
          reasonMessage:
              'Không tìm thấy giao dịch gốc trên máy chủ (có thể đã bị xóa từ thiết bị khác).',
        );
      }
      return SyncResolutionResult(
        outcome: SyncResolutionOutcome.applied,
        operationId: envelope.operationId,
        resourcePath: envelope.resourcePath,
        policy: envelope.conflictPolicy,
        resolvedVersion: effectiveServerVersion,
        resolvedEtag: effectiveServerEtag,
      );
    }

    // Never allow LWW on ledger: check expectedVersion AND financial fields.
    final conflicting = <String>{};

    if (effectiveServerVersion != null &&
        envelope.expectedVersion != effectiveServerVersion) {
      conflicting.add('version');
    }

    final base = envelope.basePayload;
    if (base != null) {
      for (final key in _ledgerCriticalKeys) {
        if (base.containsKey(key) && serverPayload.containsKey(key)) {
          if (!_deepEquals(base[key], serverPayload[key])) {
            conflicting.add(key);
          }
        } else if (base.containsKey(key) &&
            !serverPayload.containsKey(key) &&
            base[key] != null) {
          conflicting.add(key);
        } else if (!base.containsKey(key) &&
            serverPayload.containsKey(key) &&
            envelope.localPayload.containsKey(key) &&
            !_deepEquals(envelope.localPayload[key], serverPayload[key])) {
          conflicting.add(key);
        }
      }
      if (effectiveServerVersion == null) {
        for (final key in base.keys) {
          if (_concurrencyMetadataKeys.contains(key)) continue;
          if (serverPayload.containsKey(key) &&
              !_deepEquals(base[key], serverPayload[key])) {
            conflicting.add(key);
          }
        }
      }
    } else {
      // No base snapshot yet, but server already has a record for this path.
      if (effectiveServerVersion == null) {
        for (final key in _ledgerCriticalKeys) {
          if (serverPayload.containsKey(key) &&
              envelope.localPayload.containsKey(key) &&
              !_deepEquals(envelope.localPayload[key], serverPayload[key])) {
            conflicting.add(key);
          }
        }
        if (conflicting.isEmpty &&
            !_mapsEqualIgnoringMetadata(envelope.localPayload, serverPayload)) {
          conflicting.add('payload');
        }
      }
    }

    if (localDeleted && conflicting.isEmpty) {
      // If local attempts to delete while server has no version check, ensure
      // expectedEtag if provided also matches.
      final expectedEtag = _resolveExpectedEtag(envelope);
      if (expectedEtag != null &&
          effectiveServerEtag != null &&
          expectedEtag != effectiveServerEtag) {
        conflicting.add('etag');
      }
    }

    if (conflicting.isNotEmpty) {
      final sorted = conflicting.toList()..sort();
      return SyncResolutionResult(
        outcome: SyncResolutionOutcome.conflictRequiresUser,
        operationId: envelope.operationId,
        resourcePath: envelope.resourcePath,
        policy: envelope.conflictPolicy,
        authoritativePayload: _copyMapOrNull(serverPayload),
        conflictingFields: List<String>.unmodifiable(sorted),
        resolvedVersion: effectiveServerVersion,
        resolvedEtag: effectiveServerEtag,
        reasonCode: 'LEDGER_CONFLICT_NO_LWW',
        reasonMessage:
            'Phát hiện xung đột giao dịch tài chính (${sorted.join(', ')}), cần người dùng xác nhận thay vì tự ghi đè.',
      );
    }

    return SyncResolutionResult(
      outcome: SyncResolutionOutcome.applied,
      operationId: envelope.operationId,
      resourcePath: envelope.resourcePath,
      policy: envelope.conflictPolicy,
      authoritativePayload: _copyMapOrNull(serverPayload),
      resolvedVersion: effectiveServerVersion,
      resolvedEtag: effectiveServerEtag,
    );
  }

  static SyncResolutionResult _resolveCalendarEtag({
    required SyncCommandEnvelope envelope,
    required Map<String, dynamic>? serverPayload,
    required int? effectiveServerVersion,
    required String? effectiveServerEtag,
    required bool serverIsDeleted,
  }) {
    final expectedEtag = _resolveExpectedEtag(envelope);
    final localDeleted = _isLocalDeleted(envelope);
    final remoteDeleted = _isServerDeleted(serverIsDeleted, serverPayload);

    if (remoteDeleted) {
      if (!localDeleted) {
        return SyncResolutionResult(
          outcome: SyncResolutionOutcome.conflictRequiresUser,
          operationId: envelope.operationId,
          resourcePath: envelope.resourcePath,
          policy: envelope.conflictPolicy,
          authoritativePayload: _copyMapOrNull(serverPayload),
          conflictingFields: const <String>['deleted'],
          resolvedVersion: effectiveServerVersion,
          resolvedEtag: effectiveServerEtag,
          reasonCode: 'DELETE_VS_EDIT_CONFLICT',
          reasonMessage:
              'Sự kiện lịch đã bị xóa trên máy chủ trong khi thiết bị khác chỉnh sửa.',
        );
      }
      return SyncResolutionResult(
        outcome: SyncResolutionOutcome.applied,
        operationId: envelope.operationId,
        resourcePath: envelope.resourcePath,
        policy: envelope.conflictPolicy,
        authoritativePayload: _copyMapOrNull(serverPayload),
        resolvedVersion: effectiveServerVersion,
        resolvedEtag: effectiveServerEtag,
      );
    }

    if (serverPayload == null) {
      if (!localDeleted &&
          ((expectedEtag != null && expectedEtag.isNotEmpty) ||
              (envelope.expectedVersion != null &&
                  envelope.expectedVersion! > 0))) {
        return SyncResolutionResult(
          outcome: SyncResolutionOutcome.conflictRequiresUser,
          operationId: envelope.operationId,
          resourcePath: envelope.resourcePath,
          policy: envelope.conflictPolicy,
          conflictingFields: const <String>['deleted'],
          reasonCode: 'DELETE_VS_EDIT_CONFLICT',
          reasonMessage:
              'Sự kiện lịch không còn tồn tại trên máy chủ (xung đột xóa vs sửa).',
        );
      }
      return SyncResolutionResult(
        outcome: SyncResolutionOutcome.applied,
        operationId: envelope.operationId,
        resourcePath: envelope.resourcePath,
        policy: envelope.conflictPolicy,
        resolvedVersion: effectiveServerVersion,
        resolvedEtag: effectiveServerEtag,
      );
    }

    final base = envelope.basePayload;
    final etagMismatch =
        expectedEtag != null &&
        effectiveServerEtag != null &&
        expectedEtag != effectiveServerEtag;
    final missingExpectedEtagAgainstExisting =
        expectedEtag == null &&
        effectiveServerEtag != null &&
        base == null &&
        envelope.expectedVersion == null;
    final versionMismatch =
        envelope.expectedVersion != null &&
        effectiveServerVersion != null &&
        envelope.expectedVersion != effectiveServerVersion;
    final serverDriftedFromBase =
        base != null && _hasBusinessFieldDrift(base, serverPayload);

    if (localDeleted) {
      if (etagMismatch ||
          missingExpectedEtagAgainstExisting ||
          versionMismatch ||
          serverDriftedFromBase) {
        return SyncResolutionResult(
          outcome: SyncResolutionOutcome.conflictRequiresUser,
          operationId: envelope.operationId,
          resourcePath: envelope.resourcePath,
          policy: envelope.conflictPolicy,
          authoritativePayload: _copyMapOrNull(serverPayload),
          conflictingFields: const <String>['deleted'],
          resolvedVersion: effectiveServerVersion,
          resolvedEtag: effectiveServerEtag,
          reasonCode: 'DELETE_VS_EDIT_CONFLICT',
          reasonMessage:
              'Sự kiện lịch đã được cập nhật trên máy chủ trước khi yêu cầu xóa được đồng bộ.',
        );
      }
      return SyncResolutionResult(
        outcome: SyncResolutionOutcome.applied,
        operationId: envelope.operationId,
        resourcePath: envelope.resourcePath,
        policy: envelope.conflictPolicy,
        authoritativePayload: _copyMapOrNull(serverPayload),
        resolvedVersion: effectiveServerVersion,
        resolvedEtag: effectiveServerEtag,
      );
    }

    final hasConcurrentChange =
        etagMismatch ||
        missingExpectedEtagAgainstExisting ||
        versionMismatch ||
        serverDriftedFromBase;

    if (!hasConcurrentChange) {
      return SyncResolutionResult(
        outcome: SyncResolutionOutcome.applied,
        operationId: envelope.operationId,
        resourcePath: envelope.resourcePath,
        policy: envelope.conflictPolicy,
        authoritativePayload: _copyMapOrNull(serverPayload),
        resolvedVersion: effectiveServerVersion,
        resolvedEtag: effectiveServerEtag,
      );
    }

    if (base == null) {
      return SyncResolutionResult(
        outcome: SyncResolutionOutcome.conflictRequiresUser,
        operationId: envelope.operationId,
        resourcePath: envelope.resourcePath,
        policy: envelope.conflictPolicy,
        authoritativePayload: _copyMapOrNull(serverPayload),
        conflictingFields: const <String>['etag'],
        resolvedVersion: effectiveServerVersion,
        resolvedEtag: effectiveServerEtag,
        reasonCode: 'ETAG_CONFLICT_NO_BASE',
        reasonMessage:
            'Sai lệch ETag sự kiện lịch và không có bản gốc để gộp trường không giao nhau.',
      );
    }

    // 3-way field-level merge against [base].
    final local = envelope.localPayload;
    final allKeys = <String>{...base.keys, ...local.keys, ...serverPayload.keys}
      ..removeAll(_concurrencyMetadataKeys);

    final conflictingFields = <String>[];
    final localChangedKeys = <String>{};

    for (final key in allKeys) {
      final localChanged = _didLocalChangeField(
        key: key,
        base: base,
        local: local,
      );
      final serverChanged = _didServerChangeField(
        key: key,
        base: base,
        server: serverPayload,
      );

      if (localChanged) {
        localChangedKeys.add(key);
      }

      if (localChanged && serverChanged) {
        final sameFinalValue =
            local.containsKey(key) &&
            serverPayload.containsKey(key) &&
            _deepEquals(local[key], serverPayload[key]);
        if (!sameFinalValue) {
          conflictingFields.add(key);
        }
      }
    }

    if (conflictingFields.isNotEmpty) {
      conflictingFields.sort();
      return SyncResolutionResult(
        outcome: SyncResolutionOutcome.conflictRequiresUser,
        operationId: envelope.operationId,
        resourcePath: envelope.resourcePath,
        policy: envelope.conflictPolicy,
        authoritativePayload: _copyMapOrNull(serverPayload),
        conflictingFields: List<String>.unmodifiable(conflictingFields),
        resolvedVersion: effectiveServerVersion,
        resolvedEtag: effectiveServerEtag,
        reasonCode: 'CALENDAR_OVERLAPPING_FIELD_CONFLICT',
        reasonMessage:
            'Hai thiết bị cùng chỉnh sửa trường ${conflictingFields.join(', ')}, cần người dùng lựa chọn.',
      );
    }

    final merged = Map<String, dynamic>.from(serverPayload);
    for (final key in localChangedKeys) {
      if (local.containsKey(key)) {
        merged[key] = _deepClone(local[key]);
      }
    }

    return SyncResolutionResult(
      outcome: SyncResolutionOutcome.mergedNonOverlapping,
      operationId: envelope.operationId,
      resourcePath: envelope.resourcePath,
      policy: envelope.conflictPolicy,
      mergedPayload: merged,
      authoritativePayload: _copyMapOrNull(serverPayload),
      resolvedVersion: effectiveServerVersion,
      resolvedEtag: effectiveServerEtag,
      reasonCode: 'CALENDAR_NON_OVERLAPPING_MERGED',
      reasonMessage:
          'Đã tự động gộp các trường không giao nhau của sự kiện lịch theo ETag.',
    );
  }

  static SyncResolutionResult _resolveServerAuthoritativeFamily({
    required SyncCommandEnvelope envelope,
    required Map<String, dynamic>? serverPayload,
    required int? effectiveServerVersion,
    required String? effectiveServerEtag,
    required bool serverIsDeleted,
  }) {
    if (_isServerDeleted(serverIsDeleted, serverPayload)) {
      return SyncResolutionResult(
        outcome: SyncResolutionOutcome.rejectedServerAuthoritative,
        operationId: envelope.operationId,
        resourcePath: envelope.resourcePath,
        policy: envelope.conflictPolicy,
        authoritativePayload: _copyMapOrNull(serverPayload),
        resolvedVersion: effectiveServerVersion,
        resolvedEtag: effectiveServerEtag,
        reasonCode: 'FAMILY_RECORD_REMOVED_ON_SERVER',
        reasonMessage:
            'Thành viên hoặc tài nguyên gia đình đã bị xóa/thu hồi trên máy chủ.',
      );
    }

    if (serverPayload != null &&
        _isFamilyAuthorityRevokedOrChanged(envelope, serverPayload)) {
      return SyncResolutionResult(
        outcome: SyncResolutionOutcome.rejectedServerAuthoritative,
        operationId: envelope.operationId,
        resourcePath: envelope.resourcePath,
        policy: envelope.conflictPolicy,
        authoritativePayload: _copyMapOrNull(serverPayload),
        resolvedVersion: effectiveServerVersion,
        resolvedEtag: effectiveServerEtag,
        reasonCode: 'FAMILY_AUTHORITY_REVOKED_OR_CHANGED',
        reasonMessage:
            'Quyền/vai trò/thành viên gia đình trên máy chủ là nguồn chân lý, từ chối ghi đè từ hàng đợi cũ.',
      );
    }

    final expectedEtag = _resolveExpectedEtag(envelope);
    final versionMismatch =
        effectiveServerVersion != null &&
        envelope.expectedVersion != effectiveServerVersion;
    final etagMismatch =
        expectedEtag != null &&
        effectiveServerEtag != null &&
        expectedEtag != effectiveServerEtag;
    final missingOnServer =
        serverPayload == null &&
        ((envelope.expectedVersion != null && envelope.expectedVersion! > 0) ||
            (expectedEtag != null && expectedEtag.isNotEmpty));
    final driftedWithoutVersion =
        serverPayload != null &&
        effectiveServerVersion == null &&
        expectedEtag == null &&
        envelope.basePayload != null &&
        _hasBusinessFieldDrift(envelope.basePayload!, serverPayload);

    if (versionMismatch ||
        etagMismatch ||
        missingOnServer ||
        driftedWithoutVersion) {
      return SyncResolutionResult(
        outcome: SyncResolutionOutcome.rejectedServerAuthoritative,
        operationId: envelope.operationId,
        resourcePath: envelope.resourcePath,
        policy: envelope.conflictPolicy,
        authoritativePayload: _copyMapOrNull(serverPayload),
        resolvedVersion: effectiveServerVersion,
        resolvedEtag: effectiveServerEtag,
        reasonCode: 'SERVER_AUTHORITATIVE_FAMILY_REJECTED',
        reasonMessage:
            'Phiên bản quyền gia đình trên máy chủ đã thay đổi, từ chối cập nhật từ bản ngoại tuyến cũ.',
      );
    }

    return SyncResolutionResult(
      outcome: SyncResolutionOutcome.applied,
      operationId: envelope.operationId,
      resourcePath: envelope.resourcePath,
      policy: envelope.conflictPolicy,
      authoritativePayload: _copyMapOrNull(serverPayload),
      resolvedVersion: effectiveServerVersion,
      resolvedEtag: effectiveServerEtag,
    );
  }

  static SyncResolutionResult _resolveLastWriteWins({
    required SyncCommandEnvelope envelope,
    required Map<String, dynamic>? serverPayload,
    required int? effectiveServerVersion,
    required String? effectiveServerEtag,
    required int? serverUpdatedAtMs,
    required bool serverIsDeleted,
  }) {
    final localDeleted = _isLocalDeleted(envelope);
    final remoteDeleted = _isServerDeleted(serverIsDeleted, serverPayload);

    // Tombstone protection: LWW MUST NEVER resurrect or overwrite a deleted record.
    if (remoteDeleted) {
      if (!localDeleted) {
        return SyncResolutionResult(
          outcome: SyncResolutionOutcome.rejectedServerAuthoritative,
          operationId: envelope.operationId,
          resourcePath: envelope.resourcePath,
          policy: envelope.conflictPolicy,
          authoritativePayload: _copyMapOrNull(serverPayload),
          resolvedVersion: effectiveServerVersion,
          resolvedEtag: effectiveServerEtag,
          reasonCode: 'TOMBSTONE_PROTECTION',
          reasonMessage:
              'Bản ghi đã bị xóa (tombstone) trên máy chủ; LWW không được ghi đè lại.',
        );
      }
      return SyncResolutionResult(
        outcome: SyncResolutionOutcome.applied,
        operationId: envelope.operationId,
        resourcePath: envelope.resourcePath,
        policy: envelope.conflictPolicy,
        authoritativePayload: _copyMapOrNull(serverPayload),
        resolvedVersion: effectiveServerVersion,
        resolvedEtag: effectiveServerEtag,
      );
    }

    if (serverPayload == null) {
      return SyncResolutionResult(
        outcome: SyncResolutionOutcome.applied,
        operationId: envelope.operationId,
        resourcePath: envelope.resourcePath,
        policy: envelope.conflictPolicy,
        resolvedVersion: effectiveServerVersion,
        resolvedEtag: effectiveServerEtag,
      );
    }

    final effectiveServerTs =
        serverUpdatedAtMs ??
        _readInt(serverPayload['updatedAtMs']) ??
        _readInt(serverPayload['updatedAtEpochMs']) ??
        _readInt(serverPayload['createdAtMs']);

    if (effectiveServerTs == null) {
      if (effectiveServerVersion != null &&
          envelope.expectedVersion != null &&
          envelope.expectedVersion! < effectiveServerVersion) {
        return SyncResolutionResult(
          outcome: SyncResolutionOutcome.rejectedServerAuthoritative,
          operationId: envelope.operationId,
          resourcePath: envelope.resourcePath,
          policy: envelope.conflictPolicy,
          authoritativePayload: _copyMapOrNull(serverPayload),
          resolvedVersion: effectiveServerVersion,
          resolvedEtag: effectiveServerEtag,
          reasonCode: 'LWW_STALE_VERSION',
          reasonMessage: 'Phiên bản máy chủ mới hơn bản ghi LWW cục bộ.',
        );
      }
      return SyncResolutionResult(
        outcome: SyncResolutionOutcome.applied,
        operationId: envelope.operationId,
        resourcePath: envelope.resourcePath,
        policy: envelope.conflictPolicy,
        authoritativePayload: _copyMapOrNull(serverPayload),
        resolvedVersion: effectiveServerVersion,
        resolvedEtag: effectiveServerEtag,
      );
    }

    if (envelope.createdAtMs > effectiveServerTs) {
      return SyncResolutionResult(
        outcome: SyncResolutionOutcome.applied,
        operationId: envelope.operationId,
        resourcePath: envelope.resourcePath,
        policy: envelope.conflictPolicy,
        authoritativePayload: _copyMapOrNull(serverPayload),
        resolvedVersion: effectiveServerVersion,
        resolvedEtag: effectiveServerEtag,
      );
    }

    if (envelope.createdAtMs == effectiveServerTs) {
      final serverOpId = _nonEmptyString(
        (serverPayload['lastOperationId'] ?? serverPayload['operationId'])
            ?.toString(),
      );
      if (serverOpId != null &&
          envelope.operationId.compareTo(serverOpId) > 0) {
        return SyncResolutionResult(
          outcome: SyncResolutionOutcome.applied,
          operationId: envelope.operationId,
          resourcePath: envelope.resourcePath,
          policy: envelope.conflictPolicy,
          authoritativePayload: _copyMapOrNull(serverPayload),
          resolvedVersion: effectiveServerVersion,
          resolvedEtag: effectiveServerEtag,
        );
      }
    }

    return SyncResolutionResult(
      outcome: SyncResolutionOutcome.rejectedServerAuthoritative,
      operationId: envelope.operationId,
      resourcePath: envelope.resourcePath,
      policy: envelope.conflictPolicy,
      authoritativePayload: _copyMapOrNull(serverPayload),
      resolvedVersion: effectiveServerVersion,
      resolvedEtag: effectiveServerEtag,
      reasonCode: 'LWW_SERVER_TIMESTAMP_WINS',
      reasonMessage:
          'Bản ghi máy chủ có dấu thời gian mới hơn hoặc thắng tie-breaker xác định.',
    );
  }

  static bool _serverPayloadContainsOperationId(
    Map<String, dynamic>? serverPayload,
    String opId,
  ) {
    if (serverPayload == null) return false;
    final lastOp = _nonEmptyString(
      serverPayload['lastOperationId']?.toString(),
    );
    if (lastOp == opId) return true;
    final confirmed = serverPayload['confirmedOperationIds'];
    if (confirmed is Iterable<Object?>) {
      for (final item in confirmed) {
        if (item?.toString().trim() == opId) return true;
      }
    }
    return false;
  }

  static bool _hasVerifiedBankProvenance(Map<String, dynamic>? payload) {
    if (payload == null) return false;
    if (payload['isBankVerified'] == true ||
        payload['immutableServerProvenance'] == true) {
      return true;
    }
    for (final key in const <String>[
      'verification',
      'verificationStatus',
      'sourceKind',
      'source',
      'provenance',
    ]) {
      final raw = payload[key]?.toString().trim().toLowerCase() ?? '';
      if (raw.isEmpty) continue;
      final compact = raw.replaceAll('_', '').replaceAll('-', '');
      if (_trustedBankTokens.contains(compact)) {
        return true;
      }
    }
    return false;
  }

  static bool _isFamilyAuthorityRevokedOrChanged(
    SyncCommandEnvelope envelope,
    Map<String, dynamic> serverPayload,
  ) {
    if (serverPayload['removed'] == true ||
        serverPayload['isRemoved'] == true ||
        serverPayload['revoked'] == true ||
        serverPayload['active'] == false ||
        serverPayload['isActive'] == false) {
      return true;
    }

    final status =
        serverPayload['status']?.toString().trim().toLowerCase() ?? '';
    if (status.isNotEmpty && _revokedMemberStatuses.contains(status)) {
      return true;
    }

    final memberIds = serverPayload['memberIds'];
    if (memberIds is Iterable<Object?>) {
      final containsUid = memberIds.any(
        (id) => id?.toString().trim() == envelope.uid.trim(),
      );
      if (!containsUid) return true;
    }

    final members = serverPayload['members'];
    if (members is Map<Object?, Object?>) {
      final memberEntry = members[envelope.uid];
      if (!members.containsKey(envelope.uid) || memberEntry == null) {
        return true;
      }
      if (memberEntry is Map<Object?, Object?>) {
        if (memberEntry['removed'] == true ||
            memberEntry['active'] == false ||
            _revokedMemberStatuses.contains(
              memberEntry['status']?.toString().trim().toLowerCase() ?? '',
            )) {
          return true;
        }
      }
    }

    final roles = serverPayload['roles'];
    if (roles is Map<Object?, Object?>) {
      if (!roles.containsKey(envelope.uid) || roles[envelope.uid] == null) {
        return true;
      }
      final baseRoles = envelope.basePayload?['roles'];
      if (baseRoles is Map<Object?, Object?> &&
          !_deepEquals(baseRoles[envelope.uid], roles[envelope.uid])) {
        return true;
      }
    }

    if (serverPayload.containsKey('role') && serverPayload['role'] == null) {
      return true;
    }

    final base = envelope.basePayload;
    if (base != null) {
      for (final authKey in const <String>[
        'role',
        'actorRole',
        'permissions',
        'ownerId',
        'status',
      ]) {
        if (base.containsKey(authKey) &&
            serverPayload.containsKey(authKey) &&
            !_deepEquals(base[authKey], serverPayload[authKey])) {
          return true;
        }
      }
    }

    // Prevent offline client from overwriting server-authoritative role/ownership keys.
    for (final key in _familyAuthorityKeys) {
      if (envelope.localPayload.containsKey(key) &&
          serverPayload.containsKey(key) &&
          !_deepEquals(envelope.localPayload[key], serverPayload[key])) {
        return true;
      }
    }

    return false;
  }

  static bool _isLocalDeleted(SyncCommandEnvelope envelope) {
    if (envelope.isDelete) return true;
    return _payloadMarksDeleted(envelope.localPayload) ||
        envelope.localPayload['mutationKind']?.toString() == 'tombstone_delete';
  }

  static bool _isServerDeleted(
    bool serverIsDeleted,
    Map<String, dynamic>? serverPayload,
  ) {
    if (serverIsDeleted) return true;
    if (serverPayload == null) return false;
    return _payloadMarksDeleted(serverPayload) ||
        serverPayload['deletedAtMs'] != null ||
        serverPayload['deletedAt'] != null;
  }

  static bool _payloadMarksDeleted(Map<String, dynamic> payload) {
    return payload['deleted'] == true ||
        payload['isDeleted'] == true ||
        payload['tombstone'] == true;
  }

  static String? _resolveExpectedEtag(SyncCommandEnvelope envelope) {
    return _nonEmptyString(
      envelope.expectedEtag ??
          envelope.basePayload?['etag']?.toString() ??
          envelope.localPayload['expectedEtag']?.toString(),
    );
  }

  static bool _hasBusinessFieldDrift(
    Map<String, dynamic> base,
    Map<String, dynamic> server,
  ) {
    final keys = <String>{...base.keys, ...server.keys}
      ..removeAll(_concurrencyMetadataKeys);
    for (final key in keys) {
      if (_didServerChangeField(key: key, base: base, server: server)) {
        return true;
      }
    }
    return false;
  }

  static bool _mapsEqualIgnoringMetadata(
    Map<String, dynamic> a,
    Map<String, dynamic> b,
  ) {
    final keys = <String>{...a.keys, ...b.keys}
      ..removeAll(_concurrencyMetadataKeys);
    for (final key in keys) {
      if (!_deepEquals(a[key], b[key])) return false;
    }
    return true;
  }

  static bool _didLocalChangeField({
    required String key,
    required Map<String, dynamic> base,
    required Map<String, dynamic> local,
  }) {
    if (!local.containsKey(key)) return false;
    if (!base.containsKey(key)) return local[key] != null;
    return !_deepEquals(local[key], base[key]);
  }

  static bool _didServerChangeField({
    required String key,
    required Map<String, dynamic> base,
    required Map<String, dynamic> server,
  }) {
    if (!base.containsKey(key)) {
      return server.containsKey(key) && server[key] != null;
    }
    if (!server.containsKey(key)) {
      return base[key] != null;
    }
    return !_deepEquals(server[key], base[key]);
  }

  static int? _readInt(Object? raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }

  static String? _nonEmptyString(String? raw) {
    final clean = raw?.trim();
    if (clean == null || clean.isEmpty) return null;
    return clean;
  }

  static Map<String, dynamic>? _copyMapOrNull(Map<String, dynamic>? source) {
    if (source == null) return null;
    return _deepCloneMap(source);
  }

  static Map<String, dynamic> _deepCloneMap(Map<Object?, Object?> source) {
    final out = <String, dynamic>{};
    for (final entry in source.entries) {
      out[entry.key.toString()] = _deepClone(entry.value);
    }
    return out;
  }

  static dynamic _deepClone(Object? value) {
    if (value is Map<Object?, Object?>) {
      return _deepCloneMap(value);
    }
    if (value is List<Object?>) {
      return value.map(_deepClone).toList();
    }
    return value;
  }

  static bool _deepEquals(Object? a, Object? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null) return a == b;
    if (a is Map<Object?, Object?> && b is Map<Object?, Object?>) {
      if (a.length != b.length) return false;
      for (final entry in a.entries) {
        if (!b.containsKey(entry.key)) return false;
        if (!_deepEquals(entry.value, b[entry.key])) return false;
      }
      return true;
    }
    if (a is List<Object?> && b is List<Object?>) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!_deepEquals(a[i], b[i])) return false;
      }
      return true;
    }
    return a == b;
  }
}

/// Session-fenced, idempotent offline sync executor (`X04.02`, `X04.04`).
///
/// Guarantees:
/// - Verifies `sessionCoordinator.isGenerationCurrent(envelope.sessionGeneration,
///   expectedUserId: envelope.uid)` BEFORE and AFTER every `await` so logout or
///   account switch immediately returns [SyncResolutionOutcome.abortedStaleSession]
///   and never updates local state under the wrong UID.
/// - On [TimeoutException] (`timeoutAfterCommit`), calls
///   [queryIdempotencyStatus] with the EXACT SAME `envelope.operationId` rather
///   than generating a new operationId.
class OfflineSyncExecutor {
  final LifeOsSessionCoordinator sessionCoordinator;
  final SyncSendCommand sendCommand;
  final SyncIdempotencyQuery queryIdempotencyStatus;
  final int maxUnconfirmedTimeoutRetries;

  final Map<String, int> _highestAppliedVersionByScope = <String, int>{};

  OfflineSyncExecutor({
    required this.sessionCoordinator,
    required this.sendCommand,
    required this.queryIdempotencyStatus,
    this.maxUnconfirmedTimeoutRetries = 0,
  }) : assert(maxUnconfirmedTimeoutRetries >= 0);

  bool _isSessionCurrent(SyncCommandEnvelope envelope) {
    return sessionCoordinator.isGenerationCurrent(
      envelope.sessionGeneration,
      expectedUserId: envelope.uid,
    );
  }

  static String _scopeKey(SyncCommandEnvelope envelope) =>
      '${envelope.sessionGeneration}::${envelope.uid.trim()}::${envelope.resourcePath.trim()}';

  /// Returns `true` when [result] carries an authoritative version that is not
  /// older than an already-applied response for the same session/UID/resource.
  bool isMonotonicSnapshotCurrent(
    SyncCommandEnvelope envelope,
    SyncResolutionResult result,
  ) {
    final nextVersion = result.resolvedVersion;
    if (nextVersion == null) return true;
    final key = _scopeKey(envelope);
    final currentMax = _highestAppliedVersionByScope[key];
    return currentMax == null || nextVersion >= currentMax;
  }

  void _recordAppliedVersionIfNewer(
    SyncCommandEnvelope envelope,
    SyncResolutionResult result,
  ) {
    final nextVersion = result.resolvedVersion;
    if (nextVersion == null) return;
    final key = _scopeKey(envelope);
    final currentMax = _highestAppliedVersionByScope[key];
    if (currentMax == null || nextVersion > currentMax) {
      _highestAppliedVersionByScope[key] = nextVersion;
    }
  }

  SyncResolutionResult _abortedStaleResult(
    SyncCommandEnvelope envelope,
    String reasonCode,
  ) {
    return SyncResolutionResult(
      outcome: SyncResolutionOutcome.abortedStaleSession,
      operationId: envelope.operationId,
      resourcePath: envelope.resourcePath,
      policy: envelope.conflictPolicy,
      reasonCode: reasonCode,
      reasonMessage:
          'Phiên đăng nhập đã thay đổi hoặc đăng xuất; hủy đồng bộ và chặn ghi cục bộ chéo tài khoản.',
    );
  }

  static bool _isPermissionRevokedError(Object error) {
    if (error is SyncPermissionRevokedException) return true;
    final raw = error.toString().toLowerCase();
    return raw.contains('permission-denied') ||
        raw.contains('permission_denied') ||
        raw.contains('permission revoked');
  }

  Future<SyncResolutionResult> _finalizeWithCallbacks({
    required SyncCommandEnvelope envelope,
    required SyncResolutionResult result,
    SyncLocalApplyCallback? onApplyLocalState,
    SyncLocalApplyCallback? onReconcileResult,
  }) async {
    if (!_isSessionCurrent(envelope)) {
      return _abortedStaleResult(envelope, 'STALE_SESSION_BEFORE_LOCAL_UPDATE');
    }

    if (result.isConverged) {
      final isNewestSnapshot = isMonotonicSnapshotCurrent(envelope, result);
      if (onApplyLocalState != null && isNewestSnapshot) {
        final maybeFuture = onApplyLocalState(envelope, result);
        if (maybeFuture is Future<void>) {
          await maybeFuture;
        }
        if (!_isSessionCurrent(envelope)) {
          return _abortedStaleResult(
            envelope,
            'STALE_SESSION_AFTER_LOCAL_UPDATE',
          );
        }
      }
      _recordAppliedVersionIfNewer(envelope, result);
    } else if (onReconcileResult != null) {
      final maybeFuture = onReconcileResult(envelope, result);
      if (maybeFuture is Future<void>) {
        await maybeFuture;
      }
      if (!_isSessionCurrent(envelope)) {
        return _abortedStaleResult(
          envelope,
          'STALE_SESSION_AFTER_LOCAL_RECONCILE',
        );
      }
    }

    return result;
  }

  /// Executes [envelope] with strict pre/post-await session fencing and
  /// timeout-after-commit idempotency recovery using the same `operationId`.
  Future<SyncResolutionResult> execute(
    SyncCommandEnvelope envelope, {
    SyncLocalApplyCallback? onApplyLocalState,
    SyncLocalApplyCallback? onReconcileResult,
    bool checkIdempotencyBeforeSend = false,
  }) async {
    if (!_isSessionCurrent(envelope)) {
      return _abortedStaleResult(envelope, 'STALE_SESSION_BEFORE_SEND');
    }

    if (checkIdempotencyBeforeSend) {
      final preStatus = await queryIdempotencyStatus(envelope.operationId);
      if (!_isSessionCurrent(envelope)) {
        return _abortedStaleResult(
          envelope,
          'STALE_SESSION_AFTER_PRE_IDEMPOTENCY_QUERY',
        );
      }
      if (preStatus.isConfirmed) {
        final dupResult = SyncResolutionResult(
          outcome: SyncResolutionOutcome.duplicateAlreadyConfirmed,
          operationId: envelope.operationId,
          resourcePath: envelope.resourcePath,
          policy: envelope.conflictPolicy,
          authoritativePayload: SyncConflictResolver._copyMapOrNull(
            preStatus.authoritativePayload,
          ),
          resolvedVersion: preStatus.serverVersion,
          resolvedEtag: preStatus.serverEtag,
          reasonCode: preStatus.reasonCode ?? 'CONFIRMED_VIA_IDEMPOTENCY_QUERY',
          reasonMessage:
              'Thao tác đã được xác nhận trên máy chủ khi kiểm tra idempotency.',
        );
        return _finalizeWithCallbacks(
          envelope: envelope,
          result: dupResult,
          onApplyLocalState: onApplyLocalState,
          onReconcileResult: onReconcileResult,
        );
      }
    }

    for (var attempt = 0; attempt <= maxUnconfirmedTimeoutRetries; attempt++) {
      if (!_isSessionCurrent(envelope)) {
        return _abortedStaleResult(envelope, 'STALE_SESSION_BEFORE_SEND');
      }

      SyncResolutionResult? resolvedForAttempt;
      try {
        final rawResult = await sendCommand(envelope);
        if (!_isSessionCurrent(envelope)) {
          return _abortedStaleResult(envelope, 'STALE_SESSION_AFTER_SEND');
        }
        resolvedForAttempt = rawResult;
      } on TimeoutException {
        if (!_isSessionCurrent(envelope)) {
          return _abortedStaleResult(envelope, 'STALE_SESSION_AFTER_TIMEOUT');
        }

        // CRITICAL: Always query idempotency with the EXACT SAME operationId.
        final status = await queryIdempotencyStatus(envelope.operationId);
        if (!_isSessionCurrent(envelope)) {
          return _abortedStaleResult(
            envelope,
            'STALE_SESSION_AFTER_IDEMPOTENCY_QUERY',
          );
        }

        if (status.isConfirmed) {
          resolvedForAttempt = SyncResolutionResult(
            outcome: SyncResolutionOutcome.duplicateAlreadyConfirmed,
            operationId: envelope.operationId,
            resourcePath: envelope.resourcePath,
            policy: envelope.conflictPolicy,
            authoritativePayload: SyncConflictResolver._copyMapOrNull(
              status.authoritativePayload,
            ),
            resolvedVersion: status.serverVersion,
            resolvedEtag: status.serverEtag,
            reasonCode: status.reasonCode ?? 'CONFIRMED_AFTER_TIMEOUT',
            reasonMessage:
                'Máy chủ đã commit trước khi mất phản hồi; trả về duplicateAlreadyConfirmed theo cùng operationId.',
          );
        } else if (!status.hasServerPermission) {
          resolvedForAttempt = SyncResolutionResult(
            outcome: SyncResolutionOutcome.rejectedServerAuthoritative,
            operationId: envelope.operationId,
            resourcePath: envelope.resourcePath,
            policy: envelope.conflictPolicy,
            authoritativePayload: SyncConflictResolver._copyMapOrNull(
              status.authoritativePayload,
            ),
            resolvedVersion: status.serverVersion,
            resolvedEtag: status.serverEtag,
            reasonCode: 'PERMISSION_REVOKED',
            reasonMessage:
                'Quyền thực hiện thao tác đã bị thu hồi trên máy chủ.',
          );
        } else if (attempt == maxUnconfirmedTimeoutRetries) {
          rethrow;
        }
      } catch (error) {
        if (!_isSessionCurrent(envelope)) {
          return _abortedStaleResult(envelope, 'STALE_SESSION_AFTER_ERROR');
        }
        if (_isPermissionRevokedError(error)) {
          resolvedForAttempt = SyncResolutionResult(
            outcome: SyncResolutionOutcome.rejectedServerAuthoritative,
            operationId: envelope.operationId,
            resourcePath: envelope.resourcePath,
            policy: envelope.conflictPolicy,
            reasonCode: 'PERMISSION_REVOKED',
            reasonMessage:
                'Máy chủ từ chối thao tác do thay đổi phân quyền hoặc thành viên.',
          );
        } else {
          rethrow;
        }
      }

      if (resolvedForAttempt != null) {
        return _finalizeWithCallbacks(
          envelope: envelope,
          result: resolvedForAttempt,
          onApplyLocalState: onApplyLocalState,
          onReconcileResult: onReconcileResult,
        );
      }
    }

    // Unreachable; loop always returns or rethrows on final attempt.
    return _abortedStaleResult(envelope, 'STALE_SESSION_UNEXPECTED');
  }
}
