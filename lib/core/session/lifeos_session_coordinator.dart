import 'dart:async';
import 'dart:collection';

import 'package:equatable/equatable.dart';

/// Lifecycle states for the global LifeOS account session state machine
/// (`M02.03`, `X04.04`).
enum SessionLifecycleState {
  /// No authenticated user session is active.
  unauthenticated,

  /// Session bind, account switch, or sign-out cleanup is actively running.
  ///
  /// All generation-fenced callbacks and UI mutations must pause or abort while
  /// in this state.
  transitioning,

  /// Active user identity is verified and session stores are bound.
  authenticated,

  /// Fail-closed state entered when a teardown/cleanup participant fails or an
  /// explicit recovery hold is triggered. Blocks new authentication until
  /// durable cleanup retry succeeds.
  recoveryRequired,
}

/// Kind of session lifecycle transition.
enum SessionTransitionKind {
  bind,
  switchAccount,
  signOut,
  recovery,
  retryCleanup,
}

/// Immutable transition metadata passed to registered cleanup and activation
/// participants.
class SessionTransitionContext extends Equatable {
  final int generation;
  final int previousGeneration;
  final String? previousUserId;
  final String? nextUserId;
  final SessionTransitionKind kind;
  final bool isOffline;
  final String correlationId;
  final DateTime occurredAtUtc;

  const SessionTransitionContext({
    required this.generation,
    required this.previousGeneration,
    required this.previousUserId,
    required this.nextUserId,
    required this.kind,
    required this.isOffline,
    required this.correlationId,
    required this.occurredAtUtc,
  });

  bool get isSignOut => kind == SessionTransitionKind.signOut;

  bool get isAccountSwitch => kind == SessionTransitionKind.switchAccount;

  /// Normal sign-out and account switching preserve persistent user-scoped
  /// local data (vault, alarms, offline outbox) — only explicit account
  /// deletion purges user data (`M02.03`).
  bool get preservesPersistentUserData => true;

  @override
  List<Object?> get props => [
    generation,
    previousGeneration,
    previousUserId,
    nextUserId,
    kind,
    isOffline,
    correlationId,
    occurredAtUtc,
  ];
}

/// Recorded failure from a cleanup or activation participant (`X04.04`).
///
/// Never swallowed silently; retained in [LifeOsSessionCoordinator.lastCleanupFailures]
/// so durable retry can resolve failed teardown steps before resuming normal auth.
class SessionCleanupFailure extends Equatable {
  final String participantId;
  final int generation;
  final SessionTransitionKind transitionKind;
  final String errorType;
  final String safeMessage;
  final Object error;
  final String correlationId;
  final DateTime occurredAtUtc;

  const SessionCleanupFailure({
    required this.participantId,
    required this.generation,
    required this.transitionKind,
    required this.errorType,
    required this.safeMessage,
    required this.error,
    required this.correlationId,
    required this.occurredAtUtc,
  });

  @override
  List<Object?> get props => [
    participantId,
    generation,
    transitionKind,
    errorType,
    safeMessage,
    correlationId,
    occurredAtUtc,
  ];
}

/// PII-free diagnostic record of a completed or failed session transition.
class SessionTransitionRecord extends Equatable {
  final int generation;
  final SessionTransitionKind kind;
  final bool isOffline;
  final bool succeeded;
  final bool superseded;
  final bool idempotentNoOp;
  final SessionLifecycleState resultingState;
  final List<String> executedParticipantIds;
  final List<String> failedParticipantIds;
  final String correlationId;
  final DateTime occurredAtUtc;

  const SessionTransitionRecord({
    required this.generation,
    required this.kind,
    required this.isOffline,
    required this.succeeded,
    required this.superseded,
    required this.idempotentNoOp,
    required this.resultingState,
    required this.executedParticipantIds,
    required this.failedParticipantIds,
    required this.correlationId,
    required this.occurredAtUtc,
  });

  @override
  List<Object?> get props => [
    generation,
    kind,
    isOffline,
    succeeded,
    superseded,
    idempotentNoOp,
    resultingState,
    executedParticipantIds,
    failedParticipantIds,
    correlationId,
    occurredAtUtc,
  ];
}

/// Outcome returned by [LifeOsSessionCoordinator] transition operations.
class SessionTransitionResult extends Equatable {
  final bool succeeded;
  final bool applied;
  final bool superseded;
  final bool idempotentNoOp;
  final SessionLifecycleState state;
  final int generation;
  final String? activeUserId;
  final String correlationId;
  final List<SessionCleanupFailure> cleanupFailures;

  const SessionTransitionResult({
    required this.succeeded,
    required this.applied,
    required this.superseded,
    required this.idempotentNoOp,
    required this.state,
    required this.generation,
    required this.activeUserId,
    required this.correlationId,
    this.cleanupFailures = const <SessionCleanupFailure>[],
  });

  @override
  List<Object?> get props => [
    succeeded,
    applied,
    superseded,
    idempotentNoOp,
    state,
    generation,
    activeUserId,
    correlationId,
    cleanupFailures,
  ];
}

typedef SessionParticipantCallback =
    Future<void> Function(SessionTransitionContext ctx);

class _RegisteredParticipant {
  final String id;
  SessionParticipantCallback callback;

  _RegisteredParticipant(this.id, this.callback);
}

/// Pure-Dart authoritative session switch & teardown coordinator (`M02.03`, `X04.04`).
///
/// Guarantees:
/// - Single FIFO serialized transition queue (`_opChain`) without cross-zone
///   idle `Future` retention.
/// - Monotonic [sessionGeneration] counter incremented synchronously when any
///   transition or recovery hold begins, immediately invalidating in-flight
///   callbacks from prior sessions (including rapid `A -> B -> A`).
/// - Sequential cleanup participants with fail-closed error tracking
///   ([lastCleanupFailures]) and [SessionLifecycleState.recoveryRequired].
class LifeOsSessionCoordinator {
  static final LifeOsSessionCoordinator instance = LifeOsSessionCoordinator._();

  static const int _maxTransitionHistory = 50;
  static final RegExp _emailRegex = RegExp(
    r'[a-zA-Z0-9._%+\-]+@[a-zA-Z0-9.\-]+\.[a-zA-Z]{2,}',
  );
  static final RegExp _phoneRegex = RegExp(r'\b(?:\+?84|0)\d{8,10}\b');

  LifeOsSessionCoordinator._();

  /// Creates an isolated coordinator instance for deterministic unit tests.
  LifeOsSessionCoordinator.isolated();

  final List<_RegisteredParticipant> _cleanupParticipants =
      <_RegisteredParticipant>[];
  final List<_RegisteredParticipant> _activationParticipants =
      <_RegisteredParticipant>[];
  final List<SessionCleanupFailure> _lastCleanupFailures =
      <SessionCleanupFailure>[];
  final List<SessionTransitionRecord> _recentTransitions =
      <SessionTransitionRecord>[];
  final StreamController<SessionLifecycleState> _stateController =
      StreamController<SessionLifecycleState>.broadcast();

  final ListQueue<Completer<void>> _opWaiters = ListQueue<Completer<void>>();
  bool _opRunning = false;
  int _queueEpoch = 0;

  SessionLifecycleState _state = SessionLifecycleState.unauthenticated;
  int _sessionGeneration = 0;
  int _correlationSeq = 0;
  String? _activeUserId;
  String? _committedUserId;
  String? _pendingTargetUserId;
  int _pendingOpsCount = 0;
  String? _recoveryReason;
  bool _manualRecoveryHold = false;
  SessionTransitionContext? _lastFailedContext;
  bool _disposed = false;

  SessionLifecycleState get state => _state;

  int get sessionGeneration => _sessionGeneration;

  String? get activeUserId => _activeUserId;

  bool get isAuthenticated =>
      _state == SessionLifecycleState.authenticated &&
      _activeUserId != null &&
      _activeUserId!.isNotEmpty;

  bool get isTransitioning => _state == SessionLifecycleState.transitioning;

  bool get isRecoveryRequired =>
      _state == SessionLifecycleState.recoveryRequired;

  String? get recoveryReason => _recoveryReason;

  List<SessionCleanupFailure> get lastCleanupFailures =>
      List<SessionCleanupFailure>.unmodifiable(_lastCleanupFailures);

  List<SessionTransitionRecord> get recentTransitions =>
      List<SessionTransitionRecord>.unmodifiable(_recentTransitions);

  List<String> get registeredCleanupParticipantIds =>
      List<String>.unmodifiable(_cleanupParticipants.map((e) => e.id));

  Stream<SessionLifecycleState> get stateStream => _stateController.stream;

  String _nextCorrelationId(int generation) {
    _correlationSeq += 1;
    return 'sess_g${generation}_$_correlationSeq';
  }

  static String _sanitizeErrorMessage(Object error) {
    final raw = error.toString().replaceAll('\n', ' ').trim();
    final redacted = raw
        .replaceAll(_emailRegex, '[REDACTED_EMAIL]')
        .replaceAll(_phoneRegex, '[REDACTED_PHONE]');
    if (redacted.length <= 160) return redacted;
    return '${redacted.substring(0, 157)}...';
  }

  void _setState(SessionLifecycleState next) {
    _state = next;
    if (!_disposed && !_stateController.isClosed) {
      _stateController.add(next);
    }
  }

  void _recordTransition(SessionTransitionRecord record) {
    _recentTransitions.add(record);
    if (_recentTransitions.length > _maxTransitionHistory) {
      _recentTransitions.removeRange(
        0,
        _recentTransitions.length - _maxTransitionHistory,
      );
    }
  }

  Future<T> _enqueueOp<T>(Future<T> Function() action) async {
    final epoch = _queueEpoch;
    if (_opRunning) {
      final gate = Completer<void>();
      _opWaiters.addLast(gate);
      await gate.future;
      if (epoch != _queueEpoch) {
        return _enqueueOp(action);
      }
    } else {
      _opRunning = true;
    }

    try {
      return await action();
    } finally {
      if (epoch == _queueEpoch) {
        if (_opWaiters.isNotEmpty) {
          _opWaiters.removeFirst().complete();
        } else {
          _opRunning = false;
        }
      }
    }
  }

  /// Registers or updates a named teardown participant executed sequentially in
  /// FIFO registration order whenever a session is torn down, switched, or
  /// signed out.
  void registerCleanupParticipant(
    String id,
    Future<void> Function(SessionTransitionContext ctx) onTeardown,
  ) {
    final cleanId = id.trim();
    if (cleanId.isEmpty) {
      throw ArgumentError.value(id, 'id', 'Participant id must be non-empty.');
    }
    for (final entry in _cleanupParticipants) {
      if (entry.id == cleanId) {
        entry.callback = onTeardown;
        return;
      }
    }
    _cleanupParticipants.add(_RegisteredParticipant(cleanId, onTeardown));
  }

  /// Unregisters a previously registered cleanup participant by [id].
  bool unregisterCleanupParticipant(String id) {
    final cleanId = id.trim();
    final before = _cleanupParticipants.length;
    _cleanupParticipants.removeWhere((e) => e.id == cleanId);
    return _cleanupParticipants.length != before;
  }

  /// Registers or updates a named activation hook invoked only after all
  /// teardown cleanups succeed and the target generation is still current.
  void registerActivationParticipant(
    String id,
    Future<void> Function(SessionTransitionContext ctx) onActivate,
  ) {
    final cleanId = id.trim();
    if (cleanId.isEmpty) {
      throw ArgumentError.value(id, 'id', 'Participant id must be non-empty.');
    }
    for (final entry in _activationParticipants) {
      if (entry.id == cleanId) {
        entry.callback = onActivate;
        return;
      }
    }
    _activationParticipants.add(_RegisteredParticipant(cleanId, onActivate));
  }

  /// Unregisters an activation participant by [id].
  bool unregisterActivationParticipant(String id) {
    final cleanId = id.trim();
    final before = _activationParticipants.length;
    _activationParticipants.removeWhere((e) => e.id == cleanId);
    return _activationParticipants.length != before;
  }

  /// Returns `true` ONLY when this coordinator is in
  /// [SessionLifecycleState.authenticated], [capturedGeneration] matches the
  /// current monotonic [sessionGeneration], and (when provided)
  /// [expectedUserId] matches [activeUserId].
  ///
  /// Protects late async callbacks, streams, and native events across rapid
  /// `A -> B -> A` switches and sign-outs.
  bool isGenerationCurrent(int capturedGeneration, {String? expectedUserId}) {
    if (_state != SessionLifecycleState.authenticated) {
      return false;
    }
    if (capturedGeneration != _sessionGeneration) {
      return false;
    }
    final currentUid = _activeUserId;
    if (currentUid == null || currentUid.isEmpty) {
      return false;
    }
    if (expectedUserId != null) {
      final cleanExpected = expectedUserId.trim();
      if (cleanExpected.isEmpty || currentUid != cleanExpected) {
        return false;
      }
    }
    return true;
  }

  /// Binds an authenticated session for [userId].
  ///
  /// Idempotent when already cleanly authenticated as [userId] with no pending
  /// transitions or recovery failures. If another user was previously active,
  /// runs full sequential teardown before activating [userId].
  Future<SessionTransitionResult> bindSession(String userId) {
    final cleanUid = userId.trim();
    if (cleanUid.isEmpty) {
      throw ArgumentError.value(
        userId,
        'userId',
        'Non-empty userId is required.',
      );
    }

    if (_pendingOpsCount == 0 &&
        _state == SessionLifecycleState.authenticated &&
        _activeUserId == cleanUid &&
        _lastCleanupFailures.isEmpty &&
        !_manualRecoveryHold) {
      final correlationId = _nextCorrelationId(_sessionGeneration);
      return Future<SessionTransitionResult>.value(
        SessionTransitionResult(
          succeeded: true,
          applied: true,
          superseded: false,
          idempotentNoOp: true,
          state: _state,
          generation: _sessionGeneration,
          activeUserId: _activeUserId,
          correlationId: correlationId,
        ),
      );
    }

    final isSwitch =
        _pendingTargetUserId != null && _pendingTargetUserId != cleanUid;
    return _startUserBindingTransition(
      nextUserId: cleanUid,
      kind: isSwitch
          ? SessionTransitionKind.switchAccount
          : SessionTransitionKind.bind,
      forceTeardown: isSwitch,
    );
  }

  /// Explicitly transitions from the current session (if any) to [nextUserId],
  /// executing sequential teardown before binding [nextUserId].
  Future<SessionTransitionResult> switchAccount(String nextUserId) {
    final cleanUid = nextUserId.trim();
    if (cleanUid.isEmpty) {
      throw ArgumentError.value(
        nextUserId,
        'nextUserId',
        'Non-empty nextUserId is required.',
      );
    }
    return _startUserBindingTransition(
      nextUserId: cleanUid,
      kind: SessionTransitionKind.switchAccount,
      forceTeardown: true,
    );
  }

  Future<SessionTransitionResult> _startUserBindingTransition({
    required String nextUserId,
    required SessionTransitionKind kind,
    required bool forceTeardown,
  }) {
    final prevGen = _sessionGeneration;
    final targetGen = ++_sessionGeneration;
    final prevRequestedUid = _pendingTargetUserId;
    final correlationId = _nextCorrelationId(targetGen);
    _pendingTargetUserId = nextUserId;
    _pendingOpsCount += 1;
    _activeUserId = null;
    if (_state != SessionLifecycleState.recoveryRequired) {
      _setState(SessionLifecycleState.transitioning);
    }

    return _enqueueOp(() async {
      try {
        // Fail-closed gate: explicit manual recovery hold cannot be bypassed
        // by normal bind/switch until resolved via retryFailedCleanups/signOut.
        if (_manualRecoveryHold) {
          _setState(SessionLifecycleState.recoveryRequired);
          _recordTransition(
            SessionTransitionRecord(
              generation: targetGen,
              kind: kind,
              isOffline: false,
              succeeded: false,
              superseded: false,
              idempotentNoOp: false,
              resultingState: _state,
              executedParticipantIds: const <String>[],
              failedParticipantIds: _lastCleanupFailures
                  .map((e) => e.participantId)
                  .toList(growable: false),
              correlationId: correlationId,
              occurredAtUtc: DateTime.now().toUtc(),
            ),
          );
          return SessionTransitionResult(
            succeeded: false,
            applied: false,
            superseded: false,
            idempotentNoOp: false,
            state: _state,
            generation: targetGen,
            activeUserId: null,
            correlationId: correlationId,
            cleanupFailures: lastCleanupFailures,
          );
        }

        // Retry previously failed cleanup participants before allowing new auth.
        if (_lastCleanupFailures.isNotEmpty) {
          final recovered = await _retryStoredFailuresLocked(
            resolveManualRecovery: false,
          );
          if (!recovered) {
            _setState(SessionLifecycleState.recoveryRequired);
            _recordTransition(
              SessionTransitionRecord(
                generation: targetGen,
                kind: kind,
                isOffline: false,
                succeeded: false,
                superseded: false,
                idempotentNoOp: false,
                resultingState: _state,
                executedParticipantIds: const <String>[],
                failedParticipantIds: _lastCleanupFailures
                    .map((e) => e.participantId)
                    .toList(growable: false),
                correlationId: correlationId,
                occurredAtUtc: DateTime.now().toUtc(),
              ),
            );
            return SessionTransitionResult(
              succeeded: false,
              applied: false,
              superseded: false,
              idempotentNoOp: false,
              state: _state,
              generation: targetGen,
              activeUserId: null,
              correlationId: correlationId,
              cleanupFailures: lastCleanupFailures,
            );
          }
        }

        final previousUid = _committedUserId ?? prevRequestedUid;
        final ctx = SessionTransitionContext(
          generation: targetGen,
          previousGeneration: prevGen,
          previousUserId: previousUid,
          nextUserId: nextUserId,
          kind: kind,
          isOffline: false,
          correlationId: correlationId,
          occurredAtUtc: DateTime.now().toUtc(),
        );

        final executedIds = <String>[];
        final shouldTeardown = forceTeardown || _committedUserId != null;
        if (shouldTeardown) {
          final failures = await _runParticipantsSequential(
            _cleanupParticipants,
            ctx,
            executedIds,
          );
          _committedUserId = null;
          if (failures.isNotEmpty) {
            _lastCleanupFailures
              ..clear()
              ..addAll(failures);
            _lastFailedContext = ctx;
            _recoveryReason =
                'cleanup_failed:${failures.map((e) => e.participantId).join(',')}';
            _activeUserId = null;
            _setState(SessionLifecycleState.recoveryRequired);
            _recordTransition(
              SessionTransitionRecord(
                generation: targetGen,
                kind: kind,
                isOffline: false,
                succeeded: false,
                superseded: false,
                idempotentNoOp: false,
                resultingState: _state,
                executedParticipantIds: List<String>.unmodifiable(executedIds),
                failedParticipantIds: failures
                    .map((e) => e.participantId)
                    .toList(growable: false),
                correlationId: correlationId,
                occurredAtUtc: DateTime.now().toUtc(),
              ),
            );
            return SessionTransitionResult(
              succeeded: false,
              applied: false,
              superseded: false,
              idempotentNoOp: false,
              state: _state,
              generation: targetGen,
              activeUserId: null,
              correlationId: correlationId,
              cleanupFailures: lastCleanupFailures,
            );
          }
        }

        // Fencing check BEFORE opening new UID stores / activating UI:
        // If a newer switch/signOut already incremented `_sessionGeneration`,
        // abort activation cleanly so stale intermediate sessions (e.g., B in
        // rapid A -> B -> A) never activate.
        if (_sessionGeneration != targetGen) {
          _recordTransition(
            SessionTransitionRecord(
              generation: targetGen,
              kind: kind,
              isOffline: false,
              succeeded: true,
              superseded: true,
              idempotentNoOp: false,
              resultingState: _state,
              executedParticipantIds: List<String>.unmodifiable(executedIds),
              failedParticipantIds: const <String>[],
              correlationId: correlationId,
              occurredAtUtc: DateTime.now().toUtc(),
            ),
          );
          return SessionTransitionResult(
            succeeded: true,
            applied: false,
            superseded: true,
            idempotentNoOp: false,
            state: _state,
            generation: targetGen,
            activeUserId: _activeUserId,
            correlationId: correlationId,
          );
        }

        // Activate target UID stores sequentially and re-verify generation fence.
        final activationFailures = await _runParticipantsSequential(
          _activationParticipants,
          ctx,
          executedIds,
        );
        if (activationFailures.isNotEmpty) {
          _lastCleanupFailures
            ..clear()
            ..addAll(activationFailures);
          _lastFailedContext = ctx;
          _recoveryReason =
              'activation_failed:${activationFailures.map((e) => e.participantId).join(',')}';
          _activeUserId = null;
          _committedUserId = null;
          _setState(SessionLifecycleState.recoveryRequired);
          _recordTransition(
            SessionTransitionRecord(
              generation: targetGen,
              kind: kind,
              isOffline: false,
              succeeded: false,
              superseded: false,
              idempotentNoOp: false,
              resultingState: _state,
              executedParticipantIds: List<String>.unmodifiable(executedIds),
              failedParticipantIds: activationFailures
                  .map((e) => e.participantId)
                  .toList(growable: false),
              correlationId: correlationId,
              occurredAtUtc: DateTime.now().toUtc(),
            ),
          );
          return SessionTransitionResult(
            succeeded: false,
            applied: false,
            superseded: false,
            idempotentNoOp: false,
            state: _state,
            generation: targetGen,
            activeUserId: null,
            correlationId: correlationId,
            cleanupFailures: lastCleanupFailures,
          );
        }

        if (_sessionGeneration != targetGen) {
          _recordTransition(
            SessionTransitionRecord(
              generation: targetGen,
              kind: kind,
              isOffline: false,
              succeeded: true,
              superseded: true,
              idempotentNoOp: false,
              resultingState: _state,
              executedParticipantIds: List<String>.unmodifiable(executedIds),
              failedParticipantIds: const <String>[],
              correlationId: correlationId,
              occurredAtUtc: DateTime.now().toUtc(),
            ),
          );
          return SessionTransitionResult(
            succeeded: true,
            applied: false,
            superseded: true,
            idempotentNoOp: false,
            state: _state,
            generation: targetGen,
            activeUserId: _activeUserId,
            correlationId: correlationId,
          );
        }

        _lastCleanupFailures.clear();
        _lastFailedContext = null;
        _recoveryReason = null;
        _activeUserId = nextUserId;
        _committedUserId = nextUserId;
        _setState(SessionLifecycleState.authenticated);

        _recordTransition(
          SessionTransitionRecord(
            generation: targetGen,
            kind: kind,
            isOffline: false,
            succeeded: true,
            superseded: false,
            idempotentNoOp: false,
            resultingState: _state,
            executedParticipantIds: List<String>.unmodifiable(executedIds),
            failedParticipantIds: const <String>[],
            correlationId: correlationId,
            occurredAtUtc: DateTime.now().toUtc(),
          ),
        );
        return SessionTransitionResult(
          succeeded: true,
          applied: true,
          superseded: false,
          idempotentNoOp: false,
          state: _state,
          generation: targetGen,
          activeUserId: _activeUserId,
          correlationId: correlationId,
        );
      } finally {
        _pendingOpsCount -= 1;
      }
    });
  }

  /// Signs out the current session (online or offline).
  ///
  /// Idempotent when already cleanly unauthenticated with zero unresolved
  /// cleanup failures. Preserves persistent user-scoped data while tearing
  /// down active subscriptions, OS schedules, and RAM caches.
  Future<SessionTransitionResult> signOut({bool offline = false}) {
    if (_pendingOpsCount == 0 &&
        _state == SessionLifecycleState.unauthenticated &&
        _activeUserId == null &&
        _committedUserId == null &&
        _lastCleanupFailures.isEmpty &&
        !_manualRecoveryHold) {
      final correlationId = _nextCorrelationId(_sessionGeneration);
      return Future<SessionTransitionResult>.value(
        SessionTransitionResult(
          succeeded: true,
          applied: true,
          superseded: false,
          idempotentNoOp: true,
          state: SessionLifecycleState.unauthenticated,
          generation: _sessionGeneration,
          activeUserId: null,
          correlationId: correlationId,
        ),
      );
    }

    final prevGen = _sessionGeneration;
    final targetGen = ++_sessionGeneration;
    final prevRequestedUid = _pendingTargetUserId;
    final correlationId = _nextCorrelationId(targetGen);
    _pendingTargetUserId = null;
    _pendingOpsCount += 1;
    _activeUserId = null;
    if (_state != SessionLifecycleState.recoveryRequired) {
      _setState(SessionLifecycleState.transitioning);
    }

    return _enqueueOp(() async {
      try {
        final previousUid =
            _committedUserId ??
            prevRequestedUid ??
            _lastFailedContext?.previousUserId;
        final ctx = SessionTransitionContext(
          generation: targetGen,
          previousGeneration: prevGen,
          previousUserId: previousUid,
          nextUserId: null,
          kind: SessionTransitionKind.signOut,
          isOffline: offline,
          correlationId: correlationId,
          occurredAtUtc: DateTime.now().toUtc(),
        );

        final executedIds = <String>[];
        final failures = await _runParticipantsSequential(
          _cleanupParticipants,
          ctx,
          executedIds,
        );
        _committedUserId = null;

        if (failures.isNotEmpty) {
          _lastCleanupFailures
            ..clear()
            ..addAll(failures);
          _lastFailedContext = ctx;
          _recoveryReason =
              'signout_cleanup_failed:${failures.map((e) => e.participantId).join(',')}';
          _activeUserId = null;
          _setState(SessionLifecycleState.recoveryRequired);
          _recordTransition(
            SessionTransitionRecord(
              generation: targetGen,
              kind: SessionTransitionKind.signOut,
              isOffline: offline,
              succeeded: false,
              superseded: false,
              idempotentNoOp: false,
              resultingState: _state,
              executedParticipantIds: List<String>.unmodifiable(executedIds),
              failedParticipantIds: failures
                  .map((e) => e.participantId)
                  .toList(growable: false),
              correlationId: correlationId,
              occurredAtUtc: DateTime.now().toUtc(),
            ),
          );
          return SessionTransitionResult(
            succeeded: false,
            applied: false,
            superseded: false,
            idempotentNoOp: false,
            state: _state,
            generation: targetGen,
            activeUserId: null,
            correlationId: correlationId,
            cleanupFailures: lastCleanupFailures,
          );
        }

        _lastCleanupFailures.clear();
        _lastFailedContext = null;
        _manualRecoveryHold = false;
        _recoveryReason = null;

        final superseded = _sessionGeneration != targetGen;
        if (!superseded) {
          _activeUserId = null;
          _setState(SessionLifecycleState.unauthenticated);
        }

        _recordTransition(
          SessionTransitionRecord(
            generation: targetGen,
            kind: SessionTransitionKind.signOut,
            isOffline: offline,
            succeeded: true,
            superseded: superseded,
            idempotentNoOp: false,
            resultingState: _state,
            executedParticipantIds: List<String>.unmodifiable(executedIds),
            failedParticipantIds: const <String>[],
            correlationId: correlationId,
            occurredAtUtc: DateTime.now().toUtc(),
          ),
        );
        return SessionTransitionResult(
          succeeded: true,
          applied: !superseded,
          superseded: superseded,
          idempotentNoOp: false,
          state: _state,
          generation: targetGen,
          activeUserId: _activeUserId,
          correlationId: correlationId,
        );
      } finally {
        _pendingOpsCount -= 1;
      }
    });
  }

  /// Forces the session coordinator into [SessionLifecycleState.recoveryRequired]
  /// (fail-closed) and immediately fences all active generations.
  Future<SessionTransitionResult> markRecoveryRequired(String reason) {
    final cleanReason = reason.trim().isEmpty
        ? 'unspecified_recovery_required'
        : reason.trim();
    final prevGen = _sessionGeneration;
    final targetGen = ++_sessionGeneration;
    final prevRequestedUid = _pendingTargetUserId;
    final correlationId = _nextCorrelationId(targetGen);
    _pendingTargetUserId = null;
    _pendingOpsCount += 1;
    _activeUserId = null;
    _manualRecoveryHold = true;
    _recoveryReason = cleanReason;
    _setState(SessionLifecycleState.recoveryRequired);

    return _enqueueOp(() async {
      try {
        final previousUid = _committedUserId ?? prevRequestedUid;
        final ctx = SessionTransitionContext(
          generation: targetGen,
          previousGeneration: prevGen,
          previousUserId: previousUid,
          nextUserId: null,
          kind: SessionTransitionKind.recovery,
          isOffline: false,
          correlationId: correlationId,
          occurredAtUtc: DateTime.now().toUtc(),
        );

        final executedIds = <String>[];
        if (previousUid != null || _cleanupParticipants.isNotEmpty) {
          final failures = await _runParticipantsSequential(
            _cleanupParticipants,
            ctx,
            executedIds,
          );
          if (failures.isNotEmpty) {
            _lastCleanupFailures
              ..clear()
              ..addAll(failures);
            _lastFailedContext = ctx;
          }
        }
        _committedUserId = null;
        _activeUserId = null;
        _setState(SessionLifecycleState.recoveryRequired);

        _recordTransition(
          SessionTransitionRecord(
            generation: targetGen,
            kind: SessionTransitionKind.recovery,
            isOffline: false,
            succeeded: _lastCleanupFailures.isEmpty,
            superseded: false,
            idempotentNoOp: false,
            resultingState: _state,
            executedParticipantIds: List<String>.unmodifiable(executedIds),
            failedParticipantIds: _lastCleanupFailures
                .map((e) => e.participantId)
                .toList(growable: false),
            correlationId: correlationId,
            occurredAtUtc: DateTime.now().toUtc(),
          ),
        );
        return SessionTransitionResult(
          succeeded: false,
          applied: true,
          superseded: false,
          idempotentNoOp: false,
          state: _state,
          generation: targetGen,
          activeUserId: null,
          correlationId: correlationId,
          cleanupFailures: lastCleanupFailures,
        );
      } finally {
        _pendingOpsCount -= 1;
      }
    });
  }

  /// Durably retries any failed cleanup participants stored in
  /// [lastCleanupFailures] sequentially in FIFO order.
  ///
  /// Returns `true` when all pending failures (and optional manual recovery hold)
  /// are resolved and the coordinator returns to
  /// [SessionLifecycleState.unauthenticated].
  Future<bool> retryFailedCleanups({bool resolveManualRecovery = true}) {
    _pendingOpsCount += 1;
    return _enqueueOp(() async {
      try {
        final recovered = await _retryStoredFailuresLocked(
          resolveManualRecovery: resolveManualRecovery,
        );
        if (recovered &&
            !_manualRecoveryHold &&
            _activeUserId == null &&
            _state == SessionLifecycleState.recoveryRequired) {
          _setState(SessionLifecycleState.unauthenticated);
        }
        return recovered;
      } finally {
        _pendingOpsCount -= 1;
      }
    });
  }

  Future<bool> _retryStoredFailuresLocked({
    required bool resolveManualRecovery,
  }) async {
    if (_lastCleanupFailures.isEmpty) {
      if (resolveManualRecovery) {
        _manualRecoveryHold = false;
        _recoveryReason = null;
      }
      return !_manualRecoveryHold;
    }

    final failedIds = _lastCleanupFailures.map((f) => f.participantId).toSet();
    final retryParticipants = _cleanupParticipants
        .where((entry) => failedIds.contains(entry.id))
        .toList(growable: false);

    final retryGen = _sessionGeneration;
    final correlationId = _nextCorrelationId(retryGen);
    final baseCtx = _lastFailedContext;
    final ctx = SessionTransitionContext(
      generation: retryGen,
      previousGeneration: baseCtx?.previousGeneration ?? retryGen,
      previousUserId: baseCtx?.previousUserId,
      nextUserId: null,
      kind: SessionTransitionKind.retryCleanup,
      isOffline: baseCtx?.isOffline ?? false,
      correlationId: correlationId,
      occurredAtUtc: DateTime.now().toUtc(),
    );

    final executedIds = <String>[];
    final remainingFailures = await _runParticipantsSequential(
      retryParticipants,
      ctx,
      executedIds,
    );

    _lastCleanupFailures
      ..clear()
      ..addAll(remainingFailures);

    if (remainingFailures.isNotEmpty) {
      _lastFailedContext = ctx;
      _recoveryReason =
          'cleanup_retry_failed:${remainingFailures.map((e) => e.participantId).join(',')}';
      _setState(SessionLifecycleState.recoveryRequired);
      _recordTransition(
        SessionTransitionRecord(
          generation: retryGen,
          kind: SessionTransitionKind.retryCleanup,
          isOffline: ctx.isOffline,
          succeeded: false,
          superseded: false,
          idempotentNoOp: false,
          resultingState: _state,
          executedParticipantIds: List<String>.unmodifiable(executedIds),
          failedParticipantIds: remainingFailures
              .map((e) => e.participantId)
              .toList(growable: false),
          correlationId: correlationId,
          occurredAtUtc: DateTime.now().toUtc(),
        ),
      );
      return false;
    }

    _lastFailedContext = null;
    if (resolveManualRecovery) {
      _manualRecoveryHold = false;
    }
    if (!_manualRecoveryHold) {
      _recoveryReason = null;
    }

    _recordTransition(
      SessionTransitionRecord(
        generation: retryGen,
        kind: SessionTransitionKind.retryCleanup,
        isOffline: ctx.isOffline,
        succeeded: true,
        superseded: false,
        idempotentNoOp: false,
        resultingState: _manualRecoveryHold
            ? SessionLifecycleState.recoveryRequired
            : SessionLifecycleState.unauthenticated,
        executedParticipantIds: List<String>.unmodifiable(executedIds),
        failedParticipantIds: const <String>[],
        correlationId: correlationId,
        occurredAtUtc: DateTime.now().toUtc(),
      ),
    );
    return !_manualRecoveryHold;
  }

  Future<List<SessionCleanupFailure>> _runParticipantsSequential(
    List<_RegisteredParticipant> participants,
    SessionTransitionContext ctx,
    List<String> executedIds,
  ) async {
    final failures = <SessionCleanupFailure>[];
    final snapshot = List<_RegisteredParticipant>.of(participants);
    for (final entry in snapshot) {
      executedIds.add(entry.id);
      try {
        await entry.callback(ctx);
      } catch (error) {
        failures.add(
          SessionCleanupFailure(
            participantId: entry.id,
            generation: ctx.generation,
            transitionKind: ctx.kind,
            errorType: error.runtimeType.toString(),
            safeMessage: _sanitizeErrorMessage(error),
            error: error,
            correlationId: ctx.correlationId,
            occurredAtUtc: DateTime.now().toUtc(),
          ),
        );
      }
    }
    return failures;
  }

  /// Waits until all currently queued operations have drained.
  Future<void> flushPendingOperations() {
    if (!_opRunning && _opWaiters.isEmpty) {
      return Future<void>.value();
    }
    return _enqueueOp(() async {});
  }

  /// Resets mutable state and registered participants for deterministic unit tests.
  void resetForTest() {
    _sessionGeneration += 1;
    _queueEpoch += 1;
    _correlationSeq = 0;
    _state = SessionLifecycleState.unauthenticated;
    _activeUserId = null;
    _committedUserId = null;
    _pendingTargetUserId = null;
    _pendingOpsCount = 0;
    _recoveryReason = null;
    _manualRecoveryHold = false;
    _lastFailedContext = null;
    _cleanupParticipants.clear();
    _activationParticipants.clear();
    _lastCleanupFailures.clear();
    _recentTransitions.clear();
    _opRunning = false;
    while (_opWaiters.isNotEmpty) {
      final gate = _opWaiters.removeFirst();
      if (!gate.isCompleted) {
        gate.complete();
      }
    }
  }

  /// Closes resources for isolated test instances. Never call on [instance].
  Future<void> dispose() async {
    if (identical(this, instance)) {
      throw StateError(
        'Cannot dispose singleton LifeOsSessionCoordinator.instance.',
      );
    }
    _disposed = true;
    resetForTest();
    await _stateController.close();
  }
}
