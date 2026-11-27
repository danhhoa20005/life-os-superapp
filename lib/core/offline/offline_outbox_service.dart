import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../services/native_secure_vault_bridge.dart';
import '../session/lifeos_session_coordinator.dart';
import 'offline_sync_protocol.dart';

export 'offline_sync_protocol.dart' show OutboxConflictPolicy;

/// Explicit 6-state Offline-First Sync Status Contract (Section 36).
enum OfflineSyncStage {
  local('local', 'Lưu cục bộ'),
  pendingSync('pending_sync', 'Chờ đồng bộ'),
  syncing('syncing', 'Đang đồng bộ'),
  synced('synced', 'Đã đồng bộ'),
  conflict('conflict', 'Xung đột dữ liệu'),
  failed('failed', 'Đồng bộ lỗi');

  final String wireValue;
  final String labelVi;
  const OfflineSyncStage(this.wireValue, this.labelVi);

  static OfflineSyncStage fromWire(String? raw) {
    for (final s in values) {
      if (s.wireValue == raw) return s;
    }
    return OfflineSyncStage.local;
  }
}

enum OutboxMutationKind {
  upsert('upsert'),
  tombstoneDelete('tombstone_delete');

  final String wireValue;
  const OutboxMutationKind(this.wireValue);

  static OutboxMutationKind fromWire(String? raw) =>
      raw == 'tombstone_delete' ? tombstoneDelete : upsert;
}

typedef OfflineOutboxEntry = OutboxRecord;

class OutboxRecord extends Equatable {
  final String operationId;
  final String ownerId;
  final String entityType; // 'transaction' | 'task' | 'note' | 'calendar_event'
  final String entityId;
  final OutboxMutationKind mutationKind;
  final OutboxConflictPolicy? _conflictPolicy;
  final Map<String, dynamic> payload;
  final OfflineSyncStage stage;
  final int attemptCount;
  final int baseUpdatedAtEpochMs;
  final int nextRetryAtEpochMs;
  final int? inFlightAtMs;
  final bool isDeadLetter;
  final String? lastError;

  const OutboxRecord({
    required this.operationId,
    required this.ownerId,
    required this.entityType,
    required this.entityId,
    this.mutationKind = OutboxMutationKind.upsert,
    OutboxConflictPolicy? conflictPolicy,
    required this.payload,
    this.stage = OfflineSyncStage.pendingSync,
    this.attemptCount = 0,
    required this.baseUpdatedAtEpochMs,
    this.nextRetryAtEpochMs = 0,
    this.inFlightAtMs,
    this.isDeadLetter = false,
    this.lastError,
  }) : _conflictPolicy = conflictPolicy;

  OutboxConflictPolicy get conflictPolicy =>
      _conflictPolicy ?? OutboxConflictPolicy.defaultForEntityType(entityType);

  OutboxRecord copyWith({
    String? operationId,
    OutboxConflictPolicy? conflictPolicy,
    OfflineSyncStage? stage,
    int? attemptCount,
    int? nextRetryAtEpochMs,
    int? inFlightAtMs,
    bool clearInFlightAtMs = false,
    bool? isDeadLetter,
    String? lastError,
    bool clearError = false,
  }) {
    return OutboxRecord(
      operationId: operationId ?? this.operationId,
      ownerId: ownerId,
      entityType: entityType,
      entityId: entityId,
      mutationKind: mutationKind,
      conflictPolicy: conflictPolicy ?? _conflictPolicy,
      payload: payload,
      stage: stage ?? this.stage,
      attemptCount: attemptCount ?? this.attemptCount,
      baseUpdatedAtEpochMs: baseUpdatedAtEpochMs,
      nextRetryAtEpochMs: nextRetryAtEpochMs ?? this.nextRetryAtEpochMs,
      inFlightAtMs: clearInFlightAtMs
          ? null
          : (inFlightAtMs ?? this.inFlightAtMs),
      isDeadLetter: isDeadLetter ?? this.isDeadLetter,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'operationId': operationId,
    'ownerId': ownerId,
    'entityType': entityType,
    'entityId': entityId,
    'mutationKind': mutationKind.wireValue,
    'conflictPolicy': conflictPolicy.wireValue,
    'payload': payload,
    'stage': stage.wireValue,
    'attemptCount': attemptCount,
    'baseUpdatedAtEpochMs': baseUpdatedAtEpochMs,
    'nextRetryAtEpochMs': nextRetryAtEpochMs,
    if (inFlightAtMs != null) 'inFlightAtMs': inFlightAtMs,
    'isDeadLetter': isDeadLetter,
    if (lastError != null) 'lastError': lastError,
  };

  factory OutboxRecord.fromJson(Map<String, dynamic> map) {
    final entityType = (map['entityType'] ?? '').toString();
    return OutboxRecord(
      operationId: (map['operationId'] ?? '').toString(),
      ownerId: (map['ownerId'] ?? '').toString(),
      entityType: entityType,
      entityId: (map['entityId'] ?? '').toString(),
      mutationKind: OutboxMutationKind.fromWire(
        map['mutationKind']?.toString(),
      ),
      conflictPolicy: OutboxConflictPolicy.fromWire(
        map['conflictPolicy']?.toString(),
        entityType: entityType,
      ),
      payload: map['payload'] is Map
          ? Map<String, dynamic>.from(map['payload'] as Map)
          : const <String, dynamic>{},
      stage: OfflineSyncStage.fromWire(map['stage']?.toString()),
      attemptCount: (map['attemptCount'] as num?)?.toInt() ?? 0,
      baseUpdatedAtEpochMs: (map['baseUpdatedAtEpochMs'] as num?)?.toInt() ?? 0,
      nextRetryAtEpochMs: (map['nextRetryAtEpochMs'] as num?)?.toInt() ?? 0,
      inFlightAtMs: (map['inFlightAtMs'] as num?)?.toInt(),
      isDeadLetter: map['isDeadLetter'] == true,
      lastError: map['lastError']?.toString(),
    );
  }

  /// Converts this durable outbox record into a protocol [SyncCommandEnvelope] (`X04.02`).
  SyncCommandEnvelope toSyncCommandEnvelope({
    required int sessionGeneration,
    String? resourcePath,
    int? expectedVersion,
    String? expectedEtag,
    Map<String, dynamic>? basePayload,
    int? createdAtMs,
    String? correlationId,
  }) {
    return SyncCommandEnvelope(
      operationId: operationId,
      uid: ownerId,
      sessionGeneration: sessionGeneration,
      resourcePath: resourcePath ?? '$entityType/$entityId',
      conflictPolicy: conflictPolicy,
      expectedVersion:
          expectedVersion ??
          (payload['expectedVersion'] as num?)?.toInt() ??
          (basePayload?['version'] as num?)?.toInt(),
      expectedEtag:
          expectedEtag ??
          payload['expectedEtag']?.toString() ??
          basePayload?['etag']?.toString(),
      localPayload: payload,
      basePayload: basePayload,
      createdAtMs: createdAtMs ?? baseUpdatedAtEpochMs,
      isDelete: mutationKind == OutboxMutationKind.tombstoneDelete,
      correlationId: correlationId,
    );
  }

  @override
  List<Object?> get props => [
    operationId,
    ownerId,
    entityType,
    entityId,
    mutationKind,
    conflictPolicy,
    payload,
    stage,
    attemptCount,
    baseUpdatedAtEpochMs,
    nextRetryAtEpochMs,
    inFlightAtMs,
    isDeadLetter,
    lastError,
  ];
}

class OfflineSyncTelemetry extends Equatable {
  final OfflineSyncStage overallStage;
  final int pendingCount;
  final int conflictCount;
  final int failedCount;
  final int deadLetterCount;
  final DateTime? lastSuccessfulSyncAt;

  const OfflineSyncTelemetry({
    required this.overallStage,
    required this.pendingCount,
    required this.conflictCount,
    required this.failedCount,
    this.deadLetterCount = 0,
    this.lastSuccessfulSyncAt,
  });

  static const OfflineSyncTelemetry idleSynced = OfflineSyncTelemetry(
    overallStage: OfflineSyncStage.synced,
    pendingCount: 0,
    conflictCount: 0,
    failedCount: 0,
    deadLetterCount: 0,
  );

  @override
  List<Object?> get props => [
    overallStage,
    pendingCount,
    conflictCount,
    failedCount,
    deadLetterCount,
    lastSuccessfulSyncAt,
  ];
}

enum OutboxRemoteOutcome {
  synced,
  conflict,
  transientFailure,
  permanentFailure,
}

/// Persistent, Idempotent Offline Outbox & Sync Recovery Coordinator (Section 36).
///
/// Guarantees:
/// - FIFO async operation serialization (`_opChain`) across ALL read/write/enqueue/
///   flush/remove/clear mutations so concurrent calls never clobber each other.
/// - Durable atomic file-backed persistence (`<file>.tmp.<nonce>` -> `flush: true`
///   -> `.bak` -> `renameSync`) when [durableStorageDir] is provided or resolved
///   via [NativeSecureVaultBridge.getVaultDirectoryPath], with `.bak` recovery first
///   and explicit corruption quarantine (`__corrupted_<ts>`).
/// - Monotonic [_sessionGeneration] cancelling in-flight `flushDue` ACKs/callbacks/
///   writes on sign-out or account switch.
/// - Lease-based in-flight isolation (`inFlightAtMs` + monotonic lease token) so
///   concurrent flushes never double-execute an item, while stale crashed leases
///   expire automatically.
/// - Dead-letter isolation (`isDeadLetter`) after `maxAttempts` or permanent failures.
class OfflineOutboxService {
  static const String _keyPrefix = 'offline_outbox_queue_v1__u_';
  static const String _keyLastSyncPrefix = 'offline_outbox_last_sync__u_';
  static const int maxAttempts = 6;
  static const int baseBackoffMs = 1500;
  static const int maxBackoffMs = 300000;
  static const int defaultLeaseDurationMs = 60000;
  static const Uuid _uuid = Uuid();

  final NativeSecureVaultBridge _vault;
  final Directory? _explicitDurableDir;
  final int leaseDurationMs;
  final StreamController<OfflineSyncTelemetry> _telemetryCtrl =
      StreamController<OfflineSyncTelemetry>.broadcast();
  final Map<String, List<OutboxRecord>> _cacheByUser =
      <String, List<OutboxRecord>>{};
  final Map<String, DateTime?> _lastSyncByUser = <String, DateTime?>{};
  final Map<String, int> _activeLeaseTokenByOpId = <String, int>{};

  Future<void> _opChain = Future<void>.value();
  String? _activeUserId;
  int _sessionGeneration = 0;
  int _leaseSeq = 0;
  int _writeNonce = 0;
  bool _isDisposed = false;
  bool _checkedVaultDir = false;
  Directory? _cachedVaultOutboxDir;
  int _quarantinedCorruptionCount = 0;
  String? _lastCorruptionError;
  final List<String> _quarantinedKeys = <String>[];

  OfflineOutboxService({
    NativeSecureVaultBridge? vault,
    Directory? durableStorageDir,
    this.leaseDurationMs = defaultLeaseDurationMs,
  }) : _vault = vault ?? NativeSecureVaultBridge.instance,
       _explicitDurableDir = durableStorageDir;

  Stream<OfflineSyncTelemetry> watchTelemetry() => _telemetryCtrl.stream;

  String? get activeUserId => _activeUserId;
  int get sessionGeneration => _sessionGeneration;
  int get quarantinedCorruptionCount => _quarantinedCorruptionCount;
  String? get lastCorruptionError => _lastCorruptionError;
  List<String> get quarantinedKeys =>
      List<String>.unmodifiable(_quarantinedKeys);

  static String storageKeyForUser(String userId) =>
      '$_keyPrefix${userId.trim()}';

  static int computeBackoffDelayMs(int attemptCount) {
    final shift = attemptCount.clamp(0, 10);
    return math.min(maxBackoffMs, baseBackoffMs * (1 << shift));
  }

  static String _safeUserFileSegment(String userId) {
    final trimmed = userId.trim();
    final safePrefix = trimmed.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    final digest = sha256
        .convert(utf8.encode(trimmed))
        .toString()
        .substring(0, 12);
    final clipped = safePrefix.length > 32
        ? safePrefix.substring(0, 32)
        : safePrefix;
    return '${clipped}_$digest';
  }

  Future<Directory?> _resolveDurableDir() async {
    if (_explicitDurableDir != null) {
      if (!_explicitDurableDir.existsSync()) {
        _explicitDurableDir.createSync(recursive: true);
      }
      return _explicitDurableDir;
    }
    if (kIsWeb) return null;
    if (!_checkedVaultDir) {
      _checkedVaultDir = true;
      final vaultPath = await _vault.getVaultDirectoryPath();
      if (vaultPath != null && vaultPath.trim().isNotEmpty) {
        final dir = Directory(
          '${vaultPath.trim()}${Platform.pathSeparator}offline_outbox',
        );
        if (!dir.existsSync()) {
          dir.createSync(recursive: true);
        }
        _cachedVaultOutboxDir = dir;
      }
    }
    return _cachedVaultOutboxDir;
  }

  File _queueFileForUser(Directory dir, String userId) => File(
    '${dir.path}${Platform.pathSeparator}outbox__u_${_safeUserFileSegment(userId)}.json',
  );

  File _lastSyncFileForUser(Directory dir, String userId) => File(
    '${dir.path}${Platform.pathSeparator}outbox__u_${_safeUserFileSegment(userId)}.last_sync',
  );

  void _atomicWriteFile(File target, String content) {
    final dir = target.parent;
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    final nonce = ++_writeNonce;
    final tmpFile = File('${target.path}.tmp.$nonce');
    final bakFile = File('${target.path}.bak');
    tmpFile.writeAsStringSync(content, flush: true);
    if (target.existsSync()) {
      target.renameSync(bakFile.path);
    }
    tmpFile.renameSync(target.path);
    if (!bakFile.existsSync()) {
      final bakTmp = File('${bakFile.path}.tmp.$nonce');
      bakTmp.writeAsStringSync(content, flush: true);
      bakTmp.renameSync(bakFile.path);
    }
  }

  void _deleteDurableFiles(File target) {
    final bakFile = File('${target.path}.bak');
    if (bakFile.existsSync()) {
      bakFile.deleteSync();
    }
    if (target.existsSync()) {
      target.deleteSync();
    }
  }

  void _cleanupStaleTempFiles(Directory dir, File target) {
    if (!dir.existsSync()) return;
    final baseName = target.uri.pathSegments.last;
    try {
      for (final entity in dir.listSync(followLinks: false)) {
        if (entity is File) {
          final name = entity.uri.pathSegments.last;
          if (name.startsWith('$baseName.tmp.') ||
              name.startsWith('$baseName.bak.tmp.')) {
            try {
              entity.deleteSync();
            } catch (_) {}
          }
        }
      }
    } catch (_) {}
  }

  Future<T> _runSerialized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _opChain = _opChain.then((_) async {
      try {
        final result = await action();
        if (!completer.isCompleted) {
          completer.complete(result);
        }
      } catch (e, st) {
        if (!completer.isCompleted) {
          completer.completeError(e, st);
        }
      }
    });
    return completer.future;
  }

  /// Binds the active signed-in UID and clears previous in-memory session state
  /// so account switches never leak or mix pending outbox commands across users.
  Future<void> setActiveUserId(String? userId) {
    return _runSerialized(() async {
      final clean = userId?.trim();
      final nextUid = (clean == null || clean.isEmpty) ? null : clean;
      if (_activeUserId != nextUid) {
        _sessionGeneration += 1;
        _cacheByUser.clear();
        _lastSyncByUser.clear();
        _activeLeaseTokenByOpId.clear();
      }
      _activeUserId = nextUid;
      if (nextUid != null) {
        final queue = await _loadQueueLocked(nextUid);
        _emit(_buildTelemetry(nextUid, queue));
      } else {
        _emit(OfflineSyncTelemetry.idleSynced);
      }
    });
  }

  /// Clears in-memory outbox session caches on sign-out without deleting
  /// persisted user-scoped records (so re-login preserves offline mutations),
  /// and bumps [_sessionGeneration] to cancel any mid-flight `flushDue`.
  Future<void> clearSessionOnSignOut() {
    return _runSerialized(() async {
      _sessionGeneration += 1;
      _activeUserId = null;
      _cacheByUser.clear();
      _lastSyncByUser.clear();
      _activeLeaseTokenByOpId.clear();
      _emit(OfflineSyncTelemetry.idleSynced);
    });
  }

  /// Returns the number of unsynced non-dead-letter operations queued for the
  /// currently active user so sign-out UI can warn before disconnecting.
  Future<int> pendingCountForActiveUser() {
    return _runSerialized(() async {
      final uid = _activeUserId;
      if (uid == null || uid.isEmpty) return 0;
      final queue = await _loadQueueLocked(uid);
      return queue
          .where(
            (r) =>
                !r.isDeadLetter &&
                (r.stage == OfflineSyncStage.local ||
                    r.stage == OfflineSyncStage.pendingSync ||
                    r.stage == OfflineSyncStage.syncing),
          )
          .length;
    });
  }

  void _assertAllowedUserScope(String userId) {
    final cleanUid = userId.trim();
    if (cleanUid.isEmpty) {
      throw ArgumentError.value(userId, 'userId', 'userId must not be empty');
    }
    if (_activeUserId != null && _activeUserId != cleanUid) {
      throw StateError(
        'Từ chối thao tác hàng đợi ngoại tuyến cho "$cleanUid" khi đang đăng nhập "$_activeUserId".',
      );
    }
  }

  Future<List<OutboxRecord>> loadEntries(String userId) => loadQueue(userId);

  Future<List<OutboxRecord>> loadQueue(String userId) {
    return _runSerialized(() async {
      final cleanUid = userId.trim();
      if (cleanUid.isEmpty) return const <OutboxRecord>[];
      _assertAllowedUserScope(cleanUid);
      return _loadQueueLocked(cleanUid);
    });
  }

  List<OutboxRecord> _parseAndValidateQueueJson(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      throw const FormatException('Outbox payload root is not a JSON List.');
    }
    final list = <OutboxRecord>[];
    for (final entry in decoded) {
      if (entry is! Map) {
        throw const FormatException('Outbox item is not a JSON object.');
      }
      final rec = OutboxRecord.fromJson(Map<String, dynamic>.from(entry));
      if (rec.operationId.trim().isEmpty ||
          rec.ownerId.trim().isEmpty ||
          rec.entityType.trim().isEmpty ||
          rec.entityId.trim().isEmpty) {
        throw const FormatException('Outbox item is missing required fields.');
      }
      list.add(rec);
    }
    return list;
  }

  Future<List<OutboxRecord>> _loadQueueLocked(String userId) async {
    if (_cacheByUser.containsKey(userId)) {
      return List<OutboxRecord>.unmodifiable(_cacheByUser[userId]!);
    }

    final durableDir = await _resolveDurableDir();
    if (durableDir != null) {
      final syncFile = _lastSyncFileForUser(durableDir, userId);
      if (syncFile.existsSync()) {
        try {
          final ms = int.tryParse(syncFile.readAsStringSync().trim());
          if (ms != null && ms > 0) {
            _lastSyncByUser[userId] = DateTime.fromMillisecondsSinceEpoch(ms);
          }
        } catch (_) {}
      }
      final loadedFromFile = await _loadQueueFromDurableFileLocked(
        userId: userId,
        dir: durableDir,
      );
      if (loadedFromFile != null) {
        _cacheByUser[userId] = loadedFromFile;
        return List<OutboxRecord>.unmodifiable(loadedFromFile);
      }
    }

    final storageKey = storageKeyForUser(userId);
    final raw = await _vault.readSecret(storageKey);
    final syncRaw = await _vault.readSecret('$_keyLastSyncPrefix$userId');
    if (syncRaw != null) {
      final ms = int.tryParse(syncRaw);
      if (ms != null && ms > 0) {
        _lastSyncByUser[userId] = DateTime.fromMillisecondsSinceEpoch(ms);
      }
    }
    if (raw == null || raw.trim().isEmpty) {
      _cacheByUser[userId] = <OutboxRecord>[];
      return const <OutboxRecord>[];
    }
    try {
      final list = _parseAndValidateQueueJson(raw);
      if (durableDir != null && list.isNotEmpty) {
        _atomicWriteFile(_queueFileForUser(durableDir, userId), raw);
      }
      _cacheByUser[userId] = list;
      return List<OutboxRecord>.unmodifiable(list);
    } catch (e) {
      await _quarantineCorruptedPayload(
        userId: userId,
        storageKey: storageKey,
        rawPayload: raw,
        error: e,
      );
      _cacheByUser[userId] = <OutboxRecord>[];
      return const <OutboxRecord>[];
    }
  }

  Future<List<OutboxRecord>?> _loadQueueFromDurableFileLocked({
    required String userId,
    required Directory dir,
  }) async {
    final mainFile = _queueFileForUser(dir, userId);
    final bakFile = File('${mainFile.path}.bak');
    _cleanupStaleTempFiles(dir, mainFile);

    if (mainFile.existsSync()) {
      String? mainRaw;
      try {
        mainRaw = mainFile.readAsStringSync();
        if (mainRaw.trim().isEmpty) {
          throw const FormatException(
            'Durable outbox file is empty/truncated.',
          );
        }
        return _parseAndValidateQueueJson(mainRaw);
      } catch (e) {
        final rawToQuarantine = mainRaw ?? _readLossyRawString(mainFile);
        final qPath = _quarantineCorruptedFile(
          userId: userId,
          corruptedFile: mainFile,
          rawPayload: rawToQuarantine,
          error: e,
        );
        // Attempt `.bak` recovery first before giving up on local intents!
        if (bakFile.existsSync()) {
          String? bakRaw;
          try {
            bakRaw = bakFile.readAsStringSync();
            final recovered = _parseAndValidateQueueJson(bakRaw);
            _atomicWriteFile(mainFile, bakRaw);
            _lastCorruptionError =
                'Tệp hàng đợi chính bị hỏng và đã được cách ly tại $qPath; đã khôi phục ${recovered.length} thao tác từ bản sao lưu .bak.';
            return recovered;
          } catch (bakErr) {
            final bakCorruptRaw = bakRaw ?? _readLossyRawString(bakFile);
            _quarantineCorruptedFile(
              userId: userId,
              corruptedFile: bakFile,
              rawPayload: bakCorruptRaw,
              error: bakErr,
            );
          }
        }
        return <OutboxRecord>[];
      }
    }

    if (bakFile.existsSync()) {
      String? bakRaw;
      try {
        bakRaw = bakFile.readAsStringSync();
        final recovered = _parseAndValidateQueueJson(bakRaw);
        _atomicWriteFile(mainFile, bakRaw);
        return recovered;
      } catch (bakErr) {
        final bakCorruptRaw = bakRaw ?? _readLossyRawString(bakFile);
        _quarantineCorruptedFile(
          userId: userId,
          corruptedFile: bakFile,
          rawPayload: bakCorruptRaw,
          error: bakErr,
        );
        return <OutboxRecord>[];
      }
    }

    return null;
  }

  String _readLossyRawString(File file) {
    try {
      final bytes = file.readAsBytesSync();
      return utf8.decode(bytes, allowMalformed: true);
    } catch (_) {
      return '';
    }
  }

  String _quarantineCorruptedFile({
    required String userId,
    required File corruptedFile,
    required String rawPayload,
    required Object error,
  }) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    var quarantineFile = File('${corruptedFile.path}__corrupted_$nowMs');
    if (quarantineFile.existsSync()) {
      quarantineFile = File(
        '${corruptedFile.path}__corrupted_${nowMs}_${_quarantinedCorruptionCount + 1}',
      );
    }
    quarantineFile.writeAsStringSync(rawPayload, flush: true);
    if (corruptedFile.existsSync()) {
      corruptedFile.deleteSync();
    }
    _quarantinedCorruptionCount += 1;
    _quarantinedKeys.add(quarantineFile.path);
    _lastCorruptionError =
        'Dữ liệu tệp hàng đợi ngoại tuyến bị hỏng ($userId) đã được cách ly tại ${quarantineFile.path}: $error';
    return quarantineFile.path;
  }

  Future<void> _quarantineCorruptedPayload({
    required String userId,
    required String storageKey,
    required String rawPayload,
    required Object error,
  }) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    var quarantineKey = '${storageKey}__corrupted_$nowMs';
    if (await _vault.readSecret(quarantineKey) != null) {
      quarantineKey =
          '${storageKey}__corrupted_${nowMs}_${_quarantinedCorruptionCount + 1}';
    }
    await _vault.writeSecret(key: quarantineKey, value: rawPayload);
    await _vault.deleteSecret(storageKey);
    _quarantinedCorruptionCount += 1;
    _quarantinedKeys.add(quarantineKey);
    _lastCorruptionError =
        'Dữ liệu hàng đợi ngoại tuyến bị hỏng ($userId) đã được cách ly tại $quarantineKey: $error';
  }

  /// Idempotently enqueues a mutation or tombstone when offline or when a remote write times out.
  Future<OutboxRecord> enqueue(OutboxRecord record) {
    return _runSerialized(() async {
      final ownerId = record.ownerId.trim();
      _assertAllowedUserScope(ownerId);

      final stableOpId = record.operationId.trim().isNotEmpty
          ? record.operationId.trim()
          : _uuid.v4();
      final normalized = OutboxRecord(
        operationId: stableOpId,
        ownerId: ownerId,
        entityType: record.entityType,
        entityId: record.entityId,
        mutationKind: record.mutationKind,
        conflictPolicy: record.conflictPolicy,
        payload: record.payload,
        stage: record.stage,
        attemptCount: record.attemptCount,
        baseUpdatedAtEpochMs: record.baseUpdatedAtEpochMs,
        nextRetryAtEpochMs: record.nextRetryAtEpochMs,
        inFlightAtMs: record.inFlightAtMs,
        isDeadLetter: record.isDeadLetter,
        lastError: record.lastError,
      );

      final queue = List<OutboxRecord>.from(await _loadQueueLocked(ownerId));
      final existingIdx = queue.indexWhere(
        (r) => r.operationId == normalized.operationId,
      );
      if (existingIdx >= 0) {
        return queue[existingIdx];
      }

      // Coalesce superseded uncommitted non-leased upserts on the same entity when deleting
      if (normalized.mutationKind == OutboxMutationKind.tombstoneDelete) {
        queue.removeWhere(
          (r) =>
              r.entityType == normalized.entityType &&
              r.entityId == normalized.entityId &&
              r.stage == OfflineSyncStage.pendingSync &&
              r.inFlightAtMs == null,
        );
      }

      queue.add(normalized);
      await _persistQueueLocked(ownerId, queue);
      return normalized;
    });
  }

  Future<
    ({List<OutboxRecord> items, int generation, Map<String, int> leaseTokens})
  >
  _acquireDueLeases({required String cleanUid, required int nowMs}) {
    return _runSerialized<
      ({List<OutboxRecord> items, int generation, Map<String, int> leaseTokens})
    >(() async {
      _assertAllowedUserScope(cleanUid);
      final capturedGen = _sessionGeneration;
      final queue = List<OutboxRecord>.from(await _loadQueueLocked(cleanUid));
      if (queue.isEmpty) {
        final snap = _buildTelemetry(cleanUid, queue);
        _emit(snap);
        return (
          items: const <OutboxRecord>[],
          generation: capturedGen,
          leaseTokens: const <String, int>{},
        );
      }

      final toLease = <OutboxRecord>[];
      final leaseTokens = <String, int>{};
      var mutated = false;
      for (var i = 0; i < queue.length; i++) {
        final item = queue[i];
        if (item.isDeadLetter ||
            item.stage == OfflineSyncStage.conflict ||
            item.stage == OfflineSyncStage.failed) {
          continue;
        }
        if (item.nextRetryAtEpochMs > nowMs) {
          continue;
        }
        final activeLease =
            item.inFlightAtMs != null &&
            (nowMs - item.inFlightAtMs!) < leaseDurationMs;
        if (activeLease) {
          continue;
        }
        final token = ++_leaseSeq;
        _activeLeaseTokenByOpId[item.operationId] = token;
        leaseTokens[item.operationId] = token;
        final leased = item.copyWith(
          stage: OfflineSyncStage.syncing,
          inFlightAtMs: nowMs,
        );
        queue[i] = leased;
        toLease.add(leased);
        mutated = true;
      }

      if (mutated) {
        await _persistQueueLocked(cleanUid, queue);
        _emit(
          OfflineSyncTelemetry(
            overallStage: OfflineSyncStage.syncing,
            pendingCount: queue
                .where(
                  (r) =>
                      !r.isDeadLetter &&
                      (r.stage == OfflineSyncStage.pendingSync ||
                          r.stage == OfflineSyncStage.syncing),
                )
                .length,
            conflictCount: queue
                .where((r) => r.stage == OfflineSyncStage.conflict)
                .length,
            failedCount: queue
                .where(
                  (r) => r.isDeadLetter || r.stage == OfflineSyncStage.failed,
                )
                .length,
            deadLetterCount: queue.where((r) => r.isDeadLetter).length,
            lastSuccessfulSyncAt: _lastSyncByUser[cleanUid],
          ),
        );
      } else {
        _emit(_buildTelemetry(cleanUid, queue));
      }
      return (
        items: toLease,
        generation: capturedGen,
        leaseTokens: leaseTokens,
      );
    });
  }

  Future<OfflineSyncTelemetry> _reconcileLeasedOutcomes({
    required String cleanUid,
    required DateTime now,
    required int nowMs,
    required Map<String, int> leaseTokens,
    required Map<String, ({OutboxRemoteOutcome outcome, String? errText})>
    results,
    required bool Function() isSessionStillValid,
  }) {
    return _runSerialized(() async {
      if (!isSessionStillValid()) {
        return _activeUserId == null
            ? OfflineSyncTelemetry.idleSynced
            : currentTelemetry(_activeUserId!);
      }

      final latestQueue = List<OutboxRecord>.from(
        await _loadQueueLocked(cleanUid),
      );
      var anySynced = false;
      var queueMutated = false;

      for (final entry in results.entries) {
        final opId = entry.key;
        final idx = latestQueue.indexWhere((r) => r.operationId == opId);
        if (idx < 0) continue;

        final item = latestQueue[idx];
        // Ensure we still own the active lease token for this item.
        if (item.inFlightAtMs != nowMs ||
            _activeLeaseTokenByOpId[opId] != leaseTokens[opId]) {
          continue;
        }
        _activeLeaseTokenByOpId.remove(opId);
        queueMutated = true;

        switch (entry.value.outcome) {
          case OutboxRemoteOutcome.synced:
            latestQueue.removeAt(idx);
            anySynced = true;
          case OutboxRemoteOutcome.conflict:
            latestQueue[idx] = item.copyWith(
              stage: OfflineSyncStage.conflict,
              clearInFlightAtMs: true,
              lastError:
                  entry.value.errText ??
                  'Phát hiện phiên bản mới hơn từ thiết bị khác.',
            );
          case OutboxRemoteOutcome.permanentFailure:
            latestQueue[idx] = item.copyWith(
              stage: OfflineSyncStage.failed,
              isDeadLetter: true,
              clearInFlightAtMs: true,
              lastError:
                  entry.value.errText ?? 'Dữ liệu không hợp lệ với máy chủ.',
            );
          case OutboxRemoteOutcome.transientFailure:
            final nextAttempt = item.attemptCount + 1;
            if (nextAttempt >= maxAttempts) {
              latestQueue[idx] = item.copyWith(
                stage: OfflineSyncStage.failed,
                isDeadLetter: true,
                attemptCount: nextAttempt,
                clearInFlightAtMs: true,
                lastError:
                    entry.value.errText ??
                    'Vượt quá số lần thử đồng bộ tự động (chuyển vào Dead-Letter).',
              );
            } else {
              final delay = computeBackoffDelayMs(item.attemptCount);
              latestQueue[idx] = item.copyWith(
                stage: OfflineSyncStage.pendingSync,
                isDeadLetter: false,
                attemptCount: nextAttempt,
                nextRetryAtEpochMs: nowMs + delay,
                clearInFlightAtMs: true,
                lastError: entry.value.errText,
              );
            }
        }
      }

      if (anySynced) {
        _lastSyncByUser[cleanUid] = now;
        final durableDir = await _resolveDurableDir();
        if (durableDir != null) {
          _atomicWriteFile(
            _lastSyncFileForUser(durableDir, cleanUid),
            nowMs.toString(),
          );
        }
        await _vault.writeSecret(
          key: '$_keyLastSyncPrefix$cleanUid',
          value: nowMs.toString(),
        );
      }

      if (queueMutated) {
        await _persistQueueLocked(cleanUid, latestQueue);
      }
      return _buildTelemetry(cleanUid, latestQueue);
    });
  }

  /// Flushes due outbox items using [executor], applying atomic in-flight leases,
  /// exponential backoff, conflict isolation, dead-letter quarantine, and
  /// monotonic session-generation cancellation if account switched/signed out mid-flight.
  Future<OfflineSyncTelemetry> flushDue({
    required String userId,
    required Future<OutboxRemoteOutcome> Function(OutboxRecord record) executor,
    DateTime? nowOverride,
  }) async {
    final cleanUid = userId.trim();
    final now = nowOverride ?? DateTime.now();
    final nowMs = now.millisecondsSinceEpoch;

    // Phase 1: Under _opChain, acquire atomic in-flight leases on due records.
    final leasePhase = await _acquireDueLeases(
      cleanUid: cleanUid,
      nowMs: nowMs,
    );

    final leasedItems = leasePhase.items;
    final capturedGen = leasePhase.generation;
    final leaseTokens = leasePhase.leaseTokens;

    bool isSessionStillValid() =>
        !_isDisposed &&
        _sessionGeneration == capturedGen &&
        (_activeUserId == null || _activeUserId == cleanUid);

    if (leasedItems.isEmpty) {
      return _runSerialized(() async {
        if (!isSessionStillValid()) {
          return _activeUserId == null
              ? OfflineSyncTelemetry.idleSynced
              : currentTelemetry(_activeUserId!);
        }
        final q = await _loadQueueLocked(cleanUid);
        return _buildTelemetry(cleanUid, q);
      });
    }

    // Phase 2: Execute remote mutations outside _opChain so concurrent enqueues
    // are never blocked or dropped while network calls are in flight.
    final results =
        <String, ({OutboxRemoteOutcome outcome, String? errText})>{};
    for (final item in leasedItems) {
      if (!isSessionStillValid()) break;
      OutboxRemoteOutcome outcome;
      String? errText;
      try {
        outcome = await executor(item);
      } catch (e) {
        outcome = OutboxRemoteOutcome.transientFailure;
        errText = e.toString();
      }
      if (!isSessionStillValid()) break;
      results[item.operationId] = (outcome: outcome, errText: errText);
    }

    // Phase 3: Under _opChain, reconcile outcomes ONLY if session generation
    // and active user scope are STILL identical!
    return _reconcileLeasedOutcomes(
      cleanUid: cleanUid,
      now: now,
      nowMs: nowMs,
      leaseTokens: leaseTokens,
      results: results,
      isSessionStillValid: isSessionStillValid,
    );
  }

  /// Flushes due outbox items through [OfflineSyncExecutor] while enforcing both
  /// outbox generation fencing and [LifeOsSessionCoordinator] generation fencing
  /// (`X04.02`, `X04.04`).
  Future<OfflineSyncTelemetry> flushDueWithProtocol({
    required String userId,
    required OfflineSyncExecutor syncExecutor,
    required LifeOsSessionCoordinator sessionCoordinator,
    Map<String, Map<String, dynamic>> basePayloadsByOpId =
        const <String, Map<String, dynamic>>{},
    String Function(OutboxRecord record)? resourcePathBuilder,
    SyncLocalApplyCallback? onApplyLocalState,
    SyncLocalApplyCallback? onReconcileResult,
    DateTime? nowOverride,
  }) async {
    final cleanUid = userId.trim();
    final coordGen = sessionCoordinator.sessionGeneration;
    if (!sessionCoordinator.isGenerationCurrent(
      coordGen,
      expectedUserId: cleanUid,
    )) {
      return _activeUserId == null
          ? OfflineSyncTelemetry.idleSynced
          : currentTelemetry(_activeUserId!);
    }

    final now = nowOverride ?? DateTime.now();
    final nowMs = now.millisecondsSinceEpoch;
    final leasePhase = await _acquireDueLeases(
      cleanUid: cleanUid,
      nowMs: nowMs,
    );

    final leasedItems = leasePhase.items;
    final capturedOutboxGen = leasePhase.generation;
    final leaseTokens = leasePhase.leaseTokens;
    var abortedBySessionChange = false;

    bool isSessionStillValid() =>
        !abortedBySessionChange &&
        !_isDisposed &&
        _sessionGeneration == capturedOutboxGen &&
        (_activeUserId == null || _activeUserId == cleanUid) &&
        sessionCoordinator.isGenerationCurrent(
          coordGen,
          expectedUserId: cleanUid,
        );

    if (leasedItems.isEmpty) {
      return _runSerialized(() async {
        if (!isSessionStillValid()) {
          return _activeUserId == null
              ? OfflineSyncTelemetry.idleSynced
              : currentTelemetry(_activeUserId!);
        }
        final q = await _loadQueueLocked(cleanUid);
        return _buildTelemetry(cleanUid, q);
      });
    }

    final results =
        <String, ({OutboxRemoteOutcome outcome, String? errText})>{};
    for (final item in leasedItems) {
      if (!isSessionStillValid()) break;
      final envelope = item.toSyncCommandEnvelope(
        sessionGeneration: coordGen,
        resourcePath: resourcePathBuilder?.call(item),
        basePayload: basePayloadsByOpId[item.operationId],
      );
      try {
        final resolution = await syncExecutor.execute(
          envelope,
          onApplyLocalState: onApplyLocalState,
          onReconcileResult: onReconcileResult,
          checkIdempotencyBeforeSend: item.attemptCount > 0,
        );
        if (resolution.outcome == SyncResolutionOutcome.abortedStaleSession ||
            !isSessionStillValid()) {
          abortedBySessionChange = true;
          break;
        }
        final mappedOutcome = switch (resolution.outcome) {
          SyncResolutionOutcome.applied ||
          SyncResolutionOutcome.duplicateAlreadyConfirmed ||
          SyncResolutionOutcome.mergedNonOverlapping =>
            OutboxRemoteOutcome.synced,
          SyncResolutionOutcome.conflictRequiresUser =>
            OutboxRemoteOutcome.conflict,
          SyncResolutionOutcome.rejectedServerAuthoritative =>
            OutboxRemoteOutcome.permanentFailure,
          SyncResolutionOutcome.abortedStaleSession =>
            OutboxRemoteOutcome.transientFailure,
        };
        results[item.operationId] = (
          outcome: mappedOutcome,
          errText: resolution.reasonMessage,
        );
      } catch (e) {
        if (!isSessionStillValid()) {
          abortedBySessionChange = true;
          break;
        }
        results[item.operationId] = (
          outcome: OutboxRemoteOutcome.transientFailure,
          errText: e.toString(),
        );
      }
    }

    return _reconcileLeasedOutcomes(
      cleanUid: cleanUid,
      now: now,
      nowMs: nowMs,
      leaseTokens: leaseTokens,
      results: results,
      isSessionStillValid: isSessionStillValid,
    );
  }

  /// Resolves a conflicted record either by keeping local (`keepLocalAndRetry = true`) or discarding local.
  Future<OfflineSyncTelemetry> resolveConflict({
    required String userId,
    required String operationId,
    required bool keepLocalAndRetry,
  }) {
    return _runSerialized(() async {
      final cleanUid = userId.trim();
      _assertAllowedUserScope(cleanUid);
      final queue = List<OutboxRecord>.from(await _loadQueueLocked(cleanUid));
      final idx = queue.indexWhere((r) => r.operationId == operationId);
      if (idx >= 0) {
        _activeLeaseTokenByOpId.remove(operationId);
        if (keepLocalAndRetry) {
          queue[idx] = queue[idx].copyWith(
            stage: OfflineSyncStage.pendingSync,
            attemptCount: 0,
            nextRetryAtEpochMs: 0,
            clearInFlightAtMs: true,
            isDeadLetter: false,
            clearError: true,
          );
        } else {
          queue.removeAt(idx);
        }
        await _persistQueueLocked(cleanUid, queue);
      }
      return _buildTelemetry(cleanUid, queue);
    });
  }

  /// Removes a single entry by [operationId] under serialized queue lock.
  Future<bool> remove({required String userId, required String operationId}) {
    return _runSerialized(() async {
      final cleanUid = userId.trim();
      _assertAllowedUserScope(cleanUid);
      final queue = List<OutboxRecord>.from(await _loadQueueLocked(cleanUid));
      final before = queue.length;
      queue.removeWhere((r) => r.operationId == operationId);
      if (queue.length != before) {
        _activeLeaseTokenByOpId.remove(operationId);
        await _persistQueueLocked(cleanUid, queue);
        return true;
      }
      return false;
    });
  }

  /// Clears all active outbox items for [userId] under serialized lock.
  Future<void> clear(String userId) {
    return _runSerialized(() async {
      final cleanUid = userId.trim();
      _assertAllowedUserScope(cleanUid);
      _cacheByUser[cleanUid] = <OutboxRecord>[];
      _lastSyncByUser.remove(cleanUid);
      _activeLeaseTokenByOpId.clear();
      final durableDir = await _resolveDurableDir();
      if (durableDir != null) {
        _deleteDurableFiles(_queueFileForUser(durableDir, cleanUid));
        _deleteDurableFiles(_lastSyncFileForUser(durableDir, cleanUid));
      }
      await _vault.deleteSecret(storageKeyForUser(cleanUid));
      await _vault.deleteSecret('$_keyLastSyncPrefix$cleanUid');
      _emit(_buildTelemetry(cleanUid, const <OutboxRecord>[]));
    });
  }

  Future<List<OutboxRecord>> getDeadLetters(String userId) {
    return _runSerialized(() async {
      final cleanUid = userId.trim();
      _assertAllowedUserScope(cleanUid);
      final queue = await _loadQueueLocked(cleanUid);
      return List<OutboxRecord>.unmodifiable(
        queue.where(
          (r) => r.isDeadLetter || r.stage == OfflineSyncStage.failed,
        ),
      );
    });
  }

  Future<OfflineSyncTelemetry> retryDeadLetter({
    required String userId,
    required String operationId,
  }) {
    return _runSerialized(() async {
      final cleanUid = userId.trim();
      _assertAllowedUserScope(cleanUid);
      final queue = List<OutboxRecord>.from(await _loadQueueLocked(cleanUid));
      final idx = queue.indexWhere((r) => r.operationId == operationId);
      if (idx >= 0) {
        _activeLeaseTokenByOpId.remove(operationId);
        queue[idx] = queue[idx].copyWith(
          stage: OfflineSyncStage.pendingSync,
          isDeadLetter: false,
          attemptCount: 0,
          nextRetryAtEpochMs: 0,
          clearInFlightAtMs: true,
          clearError: true,
        );
        await _persistQueueLocked(cleanUid, queue);
      }
      return _buildTelemetry(cleanUid, queue);
    });
  }

  OfflineSyncTelemetry currentTelemetry(String userId) {
    final queue = _cacheByUser[userId] ?? const <OutboxRecord>[];
    return _buildTelemetry(userId, queue);
  }

  Future<void> _persistQueueLocked(
    String userId,
    List<OutboxRecord> queue,
  ) async {
    _cacheByUser[userId] = queue;
    final storageKey = storageKeyForUser(userId);
    final durableDir = await _resolveDurableDir();
    if (queue.isEmpty) {
      if (durableDir != null) {
        _atomicWriteFile(_queueFileForUser(durableDir, userId), '[]');
      }
      await _vault.deleteSecret(storageKey);
    } else {
      final encoded = jsonEncode(queue.map((e) => e.toJson()).toList());
      if (durableDir != null) {
        _atomicWriteFile(_queueFileForUser(durableDir, userId), encoded);
      }
      await _vault.writeSecret(key: storageKey, value: encoded);
    }
    _emit(_buildTelemetry(userId, queue));
  }

  OfflineSyncTelemetry _buildTelemetry(
    String userId,
    List<OutboxRecord> queue,
  ) {
    final conflicts = queue
        .where((r) => r.stage == OfflineSyncStage.conflict)
        .length;
    final failed = queue
        .where((r) => r.isDeadLetter || r.stage == OfflineSyncStage.failed)
        .length;
    final deadLetters = queue.where((r) => r.isDeadLetter).length;
    final pending = queue
        .where(
          (r) =>
              !r.isDeadLetter &&
              (r.stage == OfflineSyncStage.pendingSync ||
                  r.stage == OfflineSyncStage.syncing),
        )
        .length;

    final overall = conflicts > 0
        ? OfflineSyncStage.conflict
        : failed > 0
        ? OfflineSyncStage.failed
        : pending > 0
        ? OfflineSyncStage.pendingSync
        : OfflineSyncStage.synced;

    return OfflineSyncTelemetry(
      overallStage: overall,
      pendingCount: pending,
      conflictCount: conflicts,
      failedCount: failed,
      deadLetterCount: deadLetters,
      lastSuccessfulSyncAt: _lastSyncByUser[userId],
    );
  }

  void _emit(OfflineSyncTelemetry snap) {
    if (!_telemetryCtrl.isClosed) {
      _telemetryCtrl.add(snap);
    }
  }

  Future<void> dispose() async {
    _isDisposed = true;
    _sessionGeneration += 1;
    try {
      await _opChain;
    } catch (_) {}
    await _telemetryCtrl.close();
  }
}
