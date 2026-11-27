import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:life_os/core/error/app_exception.dart';

/// Canonical fault injection checkpoints matching Master Spec v2 Section E2
/// (`X11.03`).
enum LifeOsFaultPoint {
  /// Failure occurring before persisting to local store/outbox.
  beforeLocalWrite,

  /// Process death/abort after writing to local queue/outbox, before send.
  afterQueueBeforeSend,

  /// Remote commit succeeds, then client times out waiting for response.
  timeoutAfterCommit,

  /// Remote ack received, process aborts before applying local update.
  afterAckBeforeLocalUpdate,

  /// Authentication/role/permission revoked mid-operation.
  permissionRevoked,

  /// Corrupted or truncated JSON/file/model payload encountered.
  corruptedPayload,

  /// Local or cloud storage full / disk space exhausted.
  storageFull,
}

/// Exception thrown by [LifeOsFaultInjector] for simulated lifecycle aborts.
class InjectedFaultException extends AppException {
  final LifeOsFaultPoint point;

  const InjectedFaultException({
    required this.point,
    required super.code,
    required super.message,
    super.correlationId,
    super.retryable,
  });
}

/// Recorded execution trace entry emitted whenever an armed fault triggers.
class FaultInjectionEvent {
  final LifeOsFaultPoint point;
  final int callNumber;
  final Object error;
  final String? correlationId;

  const FaultInjectionEvent({
    required this.point,
    required this.callNumber,
    required this.error,
    this.correlationId,
  });
}

class _FaultSchedule {
  final int? maxTriggers;
  final int startAfterCalls;
  final Object? customError;
  final String? correlationId;
  int triggersUsed = 0;

  _FaultSchedule({
    required this.maxTriggers,
    required this.startAfterCalls,
    this.customError,
    this.correlationId,
  });

  bool get exhausted => maxTriggers != null && triggersUsed >= maxTriggers!;
}

/// Deterministic fault injection harness (`X11.03`) for Waves W1–W7.
///
/// Uses synchronous hooks and [Completer]-based checkpoints without arbitrary
/// [Future.delayed] sleeps so failure-recovery and crash-restart tests remain
/// 100% deterministic.
class LifeOsFaultInjector {
  final Map<LifeOsFaultPoint, _FaultSchedule> _schedules =
      <LifeOsFaultPoint, _FaultSchedule>{};
  final Map<LifeOsFaultPoint, int> _callCounts = <LifeOsFaultPoint, int>{};
  final Map<LifeOsFaultPoint, int> _triggerCounts = <LifeOsFaultPoint, int>{};
  final Map<LifeOsFaultPoint, Completer<void>> _pauseGates =
      <LifeOsFaultPoint, Completer<void>>{};
  final List<FaultInjectionEvent> _history = <FaultInjectionEvent>[];

  /// Arms [point] to fail deterministically.
  ///
  /// - [maxTriggers] defaults to `1` (one-shot failure so subsequent retries
  ///   succeed). Pass `null` for persistent failure until [disarm]/[reset].
  /// - [startAfterCalls] skips that many calls to [point] before triggering.
  void arm(
    LifeOsFaultPoint point, {
    int? maxTriggers = 1,
    int startAfterCalls = 0,
    Object? customError,
    String? correlationId,
  }) {
    if (maxTriggers != null && maxTriggers < 1) {
      throw ArgumentError.value(
        maxTriggers,
        'maxTriggers',
        'Must be >= 1 or null for persistent mode.',
      );
    }
    if (startAfterCalls < 0) {
      throw ArgumentError.value(
        startAfterCalls,
        'startAfterCalls',
        'Must be >= 0.',
      );
    }
    _schedules[point] = _FaultSchedule(
      maxTriggers: maxTriggers,
      startAfterCalls: startAfterCalls,
      customError: customError,
      correlationId: correlationId,
    );
  }

  /// Arms a single-shot fault at [point].
  void armOnce(
    LifeOsFaultPoint point, {
    Object? customError,
    String? correlationId,
  }) {
    arm(
      point,
      maxTriggers: 1,
      customError: customError,
      correlationId: correlationId,
    );
  }

  /// Arms a persistent fault at [point] until [disarm] or [reset] is called.
  void armPersistent(
    LifeOsFaultPoint point, {
    Object? customError,
    String? correlationId,
  }) {
    arm(
      point,
      maxTriggers: null,
      customError: customError,
      correlationId: correlationId,
    );
  }

  /// Installs a deterministic [Completer] gate that pauses execution at
  /// [checkpoint] for [point] until [resume] is called.
  void pauseAt(LifeOsFaultPoint point) {
    final existing = _pauseGates[point];
    if (existing != null && !existing.isCompleted) {
      return;
    }
    _pauseGates[point] = Completer<void>();
  }

  /// Releases a previously installed pause gate at [point].
  void resume(LifeOsFaultPoint point) {
    final gate = _pauseGates.remove(point);
    if (gate != null && !gate.isCompleted) {
      gate.complete();
    }
  }

  void disarm(LifeOsFaultPoint point) {
    _schedules.remove(point);
    resume(point);
  }

  void reset() {
    _schedules.clear();
    _callCounts.clear();
    _triggerCounts.clear();
    _history.clear();
    final pendingGates = _pauseGates.values.toList(growable: false);
    _pauseGates.clear();
    for (final gate in pendingGates) {
      if (!gate.isCompleted) {
        gate.complete();
      }
    }
  }

  bool isArmed(LifeOsFaultPoint point) {
    final schedule = _schedules[point];
    return schedule != null && !schedule.exhausted;
  }

  int callCount(LifeOsFaultPoint point) => _callCounts[point] ?? 0;

  int triggerCount(LifeOsFaultPoint point) => _triggerCounts[point] ?? 0;

  List<FaultInjectionEvent> get history =>
      List<FaultInjectionEvent>.unmodifiable(_history);

  /// Evaluates [point] synchronously and throws the configured or default fault
  /// if scheduled for this invocation.
  void maybeThrow(LifeOsFaultPoint point) {
    final nextCall = (_callCounts[point] ?? 0) + 1;
    _callCounts[point] = nextCall;

    final schedule = _schedules[point];
    if (schedule == null || schedule.exhausted) {
      return;
    }
    if (nextCall <= schedule.startAfterCalls) {
      return;
    }

    schedule.triggersUsed += 1;
    _triggerCounts[point] = (_triggerCounts[point] ?? 0) + 1;
    final error =
        schedule.customError ??
        _defaultErrorFor(point, correlationId: schedule.correlationId);
    _history.add(
      FaultInjectionEvent(
        point: point,
        callNumber: nextCall,
        error: error,
        correlationId: schedule.correlationId,
      ),
    );
    if (schedule.exhausted) {
      _schedules.remove(point);
    }
    throw error;
  }

  /// Async checkpoint that honors any [pauseAt] gate before evaluating
  /// [maybeThrow].
  Future<void> checkpoint(LifeOsFaultPoint point) async {
    final gate = _pauseGates[point];
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
    maybeThrow(point);
  }

  /// Wraps [action] with a deterministic fault checkpoint.
  ///
  /// When [failAfterAction] is `true` (e.g., `timeoutAfterCommit`,
  /// `afterQueueBeforeSend`, `afterAckBeforeLocalUpdate`), [action] completes
  /// first before the checkpoint runs and throws.
  Future<T> guard<T>(
    LifeOsFaultPoint point,
    Future<T> Function() action, {
    bool failAfterAction = false,
  }) async {
    if (!failAfterAction) {
      await checkpoint(point);
      return action();
    }
    final result = await action();
    await checkpoint(point);
    return result;
  }

  static Object _defaultErrorFor(
    LifeOsFaultPoint point, {
    String? correlationId,
  }) {
    return switch (point) {
      LifeOsFaultPoint.beforeLocalWrite => InjectedFaultException(
        point: LifeOsFaultPoint.beforeLocalWrite,
        code: 'LOCAL_WRITE_FAILED',
        message: 'Không thể lưu dữ liệu cục bộ trước khi thực hiện thao tác.',
        correlationId: correlationId,
        retryable: false,
      ),
      LifeOsFaultPoint.afterQueueBeforeSend => InjectedFaultException(
        point: LifeOsFaultPoint.afterQueueBeforeSend,
        code: 'ABORTED_AFTER_QUEUE',
        message: 'Tiến trình tạm dừng sau khi ghi hàng đợi đồng bộ.',
        correlationId: correlationId,
        retryable: true,
      ),
      LifeOsFaultPoint.timeoutAfterCommit => TimeoutException(
        'Injected fault: timeout after remote commit',
        const Duration(seconds: 15),
      ),
      LifeOsFaultPoint.afterAckBeforeLocalUpdate => InjectedFaultException(
        point: LifeOsFaultPoint.afterAckBeforeLocalUpdate,
        code: 'ABORTED_AFTER_ACK',
        message: 'Tiến trình tạm dừng sau khi máy chủ đã xác nhận.',
        correlationId: correlationId,
        retryable: true,
      ),
      LifeOsFaultPoint.permissionRevoked => FirebaseException(
        plugin: 'cloud_firestore',
        code: 'permission-denied',
        message: 'Injected fault: permission revoked',
      ),
      LifeOsFaultPoint.corruptedPayload => const FormatException(
        'Injected fault: corrupted or truncated payload',
      ),
      LifeOsFaultPoint.storageFull => const FileSystemException(
        'No space left on device',
        '',
        OSError('No space left on device', 28),
      ),
    };
  }
}

/// Deterministic [Completer]-based synchronization barrier (`X11.03`).
///
/// Holds concurrent workers/clients until exact [parties] arrive at the
/// rendezvous point, then releases all waiting futures simultaneously without
/// relying on wall-clock sleeps or [Future.delayed]. Supports cyclic reuse
/// across multiple rounds.
class DeterministicRaceBarrier {
  final int parties;
  int _arrivedCount = 0;
  int _completedRounds = 0;
  Completer<void> _gate = Completer<void>();

  DeterministicRaceBarrier(this.parties) {
    if (parties < 1) {
      throw ArgumentError.value(parties, 'parties', 'Must be >= 1.');
    }
  }

  /// Number of parties currently waiting in the active round.
  int get arrivedCount => _arrivedCount;

  /// Number of completed barrier rounds released so far.
  int get completedRounds => _completedRounds;

  /// Whether at least one party is currently suspended at the barrier.
  bool get isWaiting => _arrivedCount > 0;

  /// Suspends the caller until [parties] total callers have arrived for the
  /// current round, then releases all of them together and returns the
  /// zero-based round index.
  Future<int> arrive() async {
    final round = _completedRounds;
    final currentGate = _gate;
    _arrivedCount += 1;

    if (_arrivedCount >= parties) {
      _arrivedCount = 0;
      _completedRounds += 1;
      _gate = Completer<void>();
      if (!currentGate.isCompleted) {
        currentGate.complete();
      }
      return round;
    }

    await currentGate.future;
    return round;
  }

  /// Aborts any waiters in the current round with [error] (defaults to
  /// [StateError]) and resets the active gate cleanly.
  void abort([Object? error]) {
    final currentGate = _gate;
    _arrivedCount = 0;
    _gate = Completer<void>();
    if (!currentGate.isCompleted) {
      currentGate.completeError(
        error ?? StateError('DeterministicRaceBarrier aborted.'),
      );
    }
  }

  /// Resets barrier state and counters cleanly for test reuse.
  void reset() {
    final currentGate = _gate;
    _arrivedCount = 0;
    _completedRounds = 0;
    _gate = Completer<void>();
    if (!currentGate.isCompleted) {
      currentGate.completeError(
        StateError('DeterministicRaceBarrier reset while waiting.'),
      );
    }
  }
}

/// Deterministic single-use [Completer] gate for testing late completion and
/// mid-await session changes (e.g. A → B → A) without [Future.delayed].
class DeterministicStepGate {
  Completer<void> _completer = Completer<void>();

  bool get isOpened => _completer.isCompleted;

  Future<void> wait() => _completer.future;

  void open() {
    if (!_completer.isCompleted) {
      _completer.complete();
    }
  }

  void fail(Object error, [StackTrace? stackTrace]) {
    if (!_completer.isCompleted) {
      _completer.completeError(error, stackTrace);
    }
  }

  void reset() {
    if (!_completer.isCompleted) {
      _completer.complete();
    }
    _completer = Completer<void>();
  }
}
