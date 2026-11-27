import 'dart:async';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:life_os/core/error/app_exception.dart';
import 'package:life_os/core/error/error_mapper.dart';
import 'package:life_os/core/error/failure.dart';
import 'package:life_os/features/transactions/domain/entities/transaction_entities.dart';
import 'package:life_os/features/transactions/domain/repositories/transaction_repository.dart';
import 'package:life_os/features/transactions/domain/usecases/transaction_usecases.dart';
import 'package:life_os/features/transactions/presentation/bloc/transaction_bloc.dart';
import 'package:life_os/features/transactions/presentation/bloc/transaction_event.dart';
import 'package:life_os/features/transactions/presentation/bloc/transaction_state.dart';
import 'package:mocktail/mocktail.dart';

import '../support/lifeos_fault_injector.dart';

class _MockTransactionRepository extends Mock
    implements TransactionRepository {}

/// Minimal in-memory idempotent ledger double used exclusively to validate
/// [LifeOsFaultInjector] and [DeterministicRaceBarrier] E2 contracts.
class _FaultInjectedLedgerHarness {
  final LifeOsFaultInjector injector;
  final Map<String, int> walletsMinor;
  final Map<String, int> committedOps = <String, int>{};
  final Map<String, int> localCacheMinor;
  final List<String> syncQueue = <String>[];
  int remoteApplyCount = 0;

  _FaultInjectedLedgerHarness({
    required this.injector,
    required Map<String, int> initialWalletsMinor,
  }) : walletsMinor = Map<String, int>.from(initialWalletsMinor),
       localCacheMinor = Map<String, int>.from(initialWalletsMinor);

  Future<Result<int>> debit({
    required String operationId,
    required String walletId,
    required int amountMinor,
    String? correlationId,
  }) async {
    try {
      await injector.checkpoint(LifeOsFaultPoint.permissionRevoked);
      await injector.checkpoint(LifeOsFaultPoint.storageFull);
      await injector.checkpoint(LifeOsFaultPoint.beforeLocalWrite);

      if (!syncQueue.contains(operationId)) {
        syncQueue.add(operationId);
      }
      await injector.checkpoint(LifeOsFaultPoint.afterQueueBeforeSend);

      final committedBalance = await injector.guard<int>(
        LifeOsFaultPoint.timeoutAfterCommit,
        () async {
          final existing = committedOps[operationId];
          if (existing != null) {
            return existing;
          }
          final current = walletsMinor[walletId] ?? 0;
          if (current < amountMinor) {
            throw const AppException(
              code: 'VALIDATION_FAILURE',
              message: 'Số dư ví không đủ để thực hiện giao dịch.',
            );
          }
          final next = current - amountMinor;
          walletsMinor[walletId] = next;
          committedOps[operationId] = next;
          remoteApplyCount += 1;
          return next;
        },
        failAfterAction: true,
      );

      await injector.checkpoint(LifeOsFaultPoint.afterAckBeforeLocalUpdate);
      localCacheMinor[walletId] = committedBalance;
      syncQueue.remove(operationId);
      return Success<int>(committedBalance);
    } catch (error) {
      return Err<int>(ErrorMapper.map(error, correlationId: correlationId));
    }
  }

  void rehydrateFromRemote(String walletId) {
    final authoritative = walletsMinor[walletId];
    if (authoritative != null) {
      localCacheMinor[walletId] = authoritative;
    }
  }
}

void main() {
  setUpAll(() {
    registerFallbackValue(WalletType.cash);
    registerFallbackValue(TransactionKind.expense);
  });

  group('X01.03: Failure Taxonomy, Backward Compatibility & Result Contract', () {
    test(
      'covers all 10 FailureCategory values, retryable defaults, correlationId, and legacy const constructors',
      () {
        const failures = <Failure>[
          ValidationFailure(message: 'Sai định dạng'),
          PermissionDeniedFailure(),
          AuthenticationFailure(message: 'Hết phiên'),
          ConflictFailure(message: 'Xung đột phiên bản'),
          NetworkFailure(),
          TimeoutFailure(),
          QuotaExceededFailure(),
          CorruptionFailure(),
          UnsupportedFailure(),
          UnexpectedFailure(),
        ];

        final coveredCategories = failures.map((f) => f.category).toSet();
        expect(coveredCategories, equals(FailureCategory.values.toSet()));

        const notFound = NotFoundFailure();
        expect(notFound.category, FailureCategory.unknown);
        expect(notFound.retryable, isFalse);

        // Retryable defaults
        expect(const NetworkFailure().retryable, isTrue);
        expect(const TimeoutFailure().retryable, isTrue);
        expect(const QuotaExceededFailure().retryable, isTrue);
        expect(const ValidationFailure(message: 'x').retryable, isFalse);
        expect(const PermissionDeniedFailure().retryable, isFalse);
        expect(const AuthenticationFailure(message: 'x').retryable, isFalse);
        expect(const ConflictFailure(message: 'x').retryable, isFalse);
        expect(const CorruptionFailure().retryable, isFalse);
        expect(const UnsupportedFailure().retryable, isFalse);
        expect(const UnexpectedFailure().retryable, isFalse);

        // Overrides and Equatable correlationId sensitivity
        const t1 = TimeoutFailure(correlationId: 'corr-1', retryable: true);
        const t2 = TimeoutFailure(correlationId: 'corr-2', retryable: true);
        const t3 = TimeoutFailure(correlationId: 'corr-1', retryable: false);
        expect(t1, isNot(equals(t2)));
        expect(t1, isNot(equals(t3)));
        expect(t1.localizedAction, 'Thử lại');
        expect(const UnsupportedFailure().localizedAction, 'Cập nhật ứng dụng');

        // withCorrelationId attaches once and preserves existing
        final attached = const NetworkFailure().withCorrelationId('corr-net');
        expect(attached.correlationId, 'corr-net');
        expect(attached.retryable, isTrue);
        expect(attached.category, FailureCategory.offline);
      },
    );

    test('AppException and Result<T> preserve backward compatibility', () {
      const legacyEx = AppException(code: 'NOT_FOUND', message: 'Không thấy');
      expect(legacyEx.toString(), 'AppException(NOT_FOUND): Không thấy');

      const exWithMeta = AppException(
        code: 'TIMEOUT_FAILURE',
        message: 'Quá hạn',
        correlationId: 'cid-99',
        retryable: true,
      );
      expect(exWithMeta.correlationId, 'cid-99');
      expect(exWithMeta.retryable, isTrue);

      const Result<int> ok = Success<int>(42);
      const Result<int> err = Err<int>(NetworkFailure(correlationId: 'cid-1'));

      expect(ok.isSuccess, isTrue);
      expect(ok.isFailure, isFalse);
      expect(ok.valueOrNull, 42);
      expect(ok.failureOrNull, isNull);
      expect(ok.map((v) => v * 2), const Success<int>(84));
      expect(err.isFailure, isTrue);
      expect(err.valueOrNull, isNull);
      expect(err.failureOrNull?.correlationId, 'cid-1');
      expect(
        err.fold((f) => f.category.name, (v) => 'ok:$v'),
        equals('offline'),
      );
    });
  });

  group('X01.03: ErrorMapper Mapping & Sensitive Data Redaction', () {
    test(
      'maps TimeoutException, FormatException, Socket/Http, FileSystem, Unsupported, Platform & Firebase exceptions with correlationId',
      () {
        final timeout = ErrorMapper.map(
          TimeoutException('Future not completed'),
          correlationId: 'cid-timeout',
        );
        expect(timeout, isA<TimeoutFailure>());
        expect(timeout.category, FailureCategory.timeout);
        expect(timeout.retryable, isTrue);
        expect(timeout.correlationId, 'cid-timeout');

        final format = ErrorMapper.map(
          const FormatException(
            'Unexpected character in {"email":"secret@lifeos.vn","token":"Bearer abc"}',
          ),
          correlationId: 'cid-format',
        );
        expect(format, isA<CorruptionFailure>());
        expect(format.category, FailureCategory.corruption);
        expect(format.retryable, isFalse);
        expect(format.correlationId, 'cid-format');
        expect(format.message, isNot(contains('secret@lifeos.vn')));
        expect(format.message, isNot(contains('Bearer')));

        final unsupported = ErrorMapper.map(
          UnsupportedError('not supported on web'),
          correlationId: 'cid-unsup',
        );
        expect(unsupported, isA<UnsupportedFailure>());
        expect(unsupported.category, FailureCategory.unsupported);
        expect(unsupported.retryable, isFalse);

        final storageFull = ErrorMapper.map(
          const FileSystemException(
            'Write failed at /data/user/0/vn.lifeos.app/files/secret.json',
            '/data/user/0/vn.lifeos.app/files/secret.json',
            OSError('No space left on device', 28),
          ),
          correlationId: 'cid-disk',
        );
        expect(storageFull, isA<QuotaExceededFailure>());
        expect(storageFull.code, 'STORAGE_FULL');
        expect(storageFull.retryable, isFalse);
        expect(storageFull.message, isNot(contains('/data/user/0')));

        final resourceExhausted = ErrorMapper.map(
          FirebaseException(
            plugin: 'cloud_firestore',
            code: 'resource-exhausted',
            message: 'Quota exceeded for project life-os-prod',
          ),
          correlationId: 'cid-quota',
        );
        expect(resourceExhausted, isA<QuotaExceededFailure>());
        expect(resourceExhausted.category, FailureCategory.quota);
        expect(resourceExhausted.retryable, isTrue);
        expect(resourceExhausted.correlationId, 'cid-quota');

        final dataLoss = ErrorMapper.map(
          FirebaseException(
            plugin: 'cloud_firestore',
            code: 'data-loss',
            message: 'Checksum mismatch on internal block',
          ),
        );
        expect(dataLoss, isA<CorruptionFailure>());
        expect(dataLoss.retryable, isFalse);

        final unimplemented = ErrorMapper.map(
          FirebaseException(
            plugin: 'cloud_functions',
            code: 'unimplemented',
            message: 'Method not deployed',
          ),
        );
        expect(unimplemented, isA<UnsupportedFailure>());
        expect(unimplemented.retryable, isFalse);

        final deadline = ErrorMapper.map(
          FirebaseException(
            plugin: 'cloud_firestore',
            code: 'deadline-exceeded',
            message: 'Deadline exceeded waiting for backend',
          ),
        );
        expect(deadline, isA<TimeoutFailure>());
        expect(deadline.retryable, isTrue);

        final unavailable = ErrorMapper.map(
          FirebaseException(
            plugin: 'cloud_firestore',
            code: 'unavailable',
            message: 'Backend unavailable',
          ),
        );
        expect(unavailable, isA<NetworkFailure>());
        expect(unavailable.retryable, isTrue);

        final platformErr = ErrorMapper.map(
          PlatformException(
            code: 'INTERNAL_SECRET_FAIL',
            message: 'Bearer eyJhbGciOiJIUzI1NiJ9.eyJ1IjoxfQ.abc user@test.com',
          ),
        );
        expect(platformErr, isA<UnexpectedFailure>());
        expect(platformErr.message, isNot(contains('Bearer')));
        expect(platformErr.message, isNot(contains('user@test.com')));
      },
    );

    test(
      'redacts stack traces, Bearer/JWT tokens, private keys, email/phone PII, >220 chars & raw SDK errors',
      () {
        const fallback = 'Đã có sự cố kỹ thuật. Vui lòng thử lại sau.';

        // 1. Null / blank
        expect(ErrorMapper.redactMessage(null, fallback: fallback), fallback);
        expect(ErrorMapper.redactMessage('   ', fallback: fallback), fallback);

        // 2. Stack traces & file paths
        expect(
          ErrorMapper.redactMessage(
            '#0 AuthRemote.signIn (package:life_os/features/auth/auth.dart:42:5)',
            fallback: fallback,
          ),
          fallback,
        );
        expect(
          ErrorMapper.redactMessage(
            'Error in dart:async/zone.dart:112',
            fallback: fallback,
          ),
          fallback,
        );

        // 3. Bearer / JWT / API Keys / Private keys
        expect(
          ErrorMapper.redactMessage(
            'Header invalid: Bearer super_secret_oauth_token_12345',
            fallback: fallback,
          ),
          fallback,
        );
        expect(
          ErrorMapper.redactMessage(
            'Rejected eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiJ1MSJ9.sig123',
            fallback: fallback,
          ),
          fallback,
        );
        final syntheticPem =
            '${'-----BEGIN '}'
            'RSA PRIVATE KEY-----\nTEST_SYNTHETIC_PEM_BODY';
        expect(
          ErrorMapper.redactMessage(syntheticPem, fallback: fallback),
          fallback,
        );
        expect(
          ErrorMapper.redactMessage(
            'Invalid key AIzaSyDummyTestKey1234567890',
            fallback: fallback,
          ),
          fallback,
        );

        // 4. Email & phone PII
        expect(
          ErrorMapper.redactMessage(
            'Không tìm thấy người dùng hoa.nguyen@lifeos.vn',
            fallback: fallback,
          ),
          fallback,
        );
        expect(
          ErrorMapper.redactMessage(
            'Số điện thoại +84912345678 chưa đăng ký',
            fallback: fallback,
          ),
          fallback,
        );
        expect(
          ErrorMapper.redactMessage(
            'Không thể gửi OTP tới 0912345678',
            fallback: fallback,
          ),
          fallback,
        );

        // 5. Length boundary (220 allowed, 221 redacted)
        final exact220 = 'A' * 220;
        final over220 = 'A' * 221;
        expect(
          ErrorMapper.redactMessage(exact220, fallback: fallback),
          exact220,
        );
        expect(
          ErrorMapper.redactMessage(over220, fallback: fallback),
          fallback,
        );

        // 6. Clean Vietnamese domain errors & numeric amounts are NOT false-flagged
        const cleanVndMsg =
            'Tổng hoàn tiền (150000) vượt quá số tiền gốc (100000).';
        expect(
          ErrorMapper.redactMessage(cleanVndMsg, fallback: fallback),
          cleanVndMsg,
        );
        const cleanOAuthGuide =
            'Cần hoàn tất OAuth SHA-1 trên Firebase Cloud hoặc nhập OAuth Access Token để đồng bộ Google Calendar (canceled).';
        expect(
          ErrorMapper.redactMessage(cleanOAuthGuide, fallback: fallback),
          cleanOAuthGuide,
        );

        // 7. Raw SDK messages from FirebaseAuthException / FirebaseException / GoogleSignInException never leak
        final fbAuthLeak = ErrorMapper.map(
          FirebaseAuthException(
            code: 'unknown-sdk-code',
            message:
                '[firebase_auth/unknown] Internal failure for dev@lifeos.vn Bearer eyJabc.def.ghi',
          ),
          correlationId: 'cid-auth-raw',
        );
        expect(fbAuthLeak, isA<AuthenticationFailure>());
        expect(fbAuthLeak.correlationId, 'cid-auth-raw');
        expect(fbAuthLeak.message, isNot(contains('firebase_auth')));
        expect(fbAuthLeak.message, isNot(contains('dev@lifeos.vn')));
        expect(fbAuthLeak.message, isNot(contains('Bearer')));

        final fbInvalidArg = ErrorMapper.map(
          FirebaseException(
            plugin: 'cloud_firestore',
            code: 'invalid-argument',
            message:
                'Document path projects/life-os-prod/databases/(default)/users/u1 is malformed',
          ),
        );
        expect(fbInvalidArg, isA<ValidationFailure>());
        expect(fbInvalidArg.message, isNot(contains('projects/life-os-prod')));

        final googleLeak = ErrorMapper.map(
          const GoogleSignInException(
            code: GoogleSignInExceptionCode.unknownError,
            description:
                'ApiException: 10 Developer error for alice@example.com #0 main (package:life_os/a.dart:1)',
          ),
        );
        expect(googleLeak, isA<AuthenticationFailure>());
        expect(googleLeak.message, isNot(contains('ApiException')));
        expect(googleLeak.message, isNot(contains('alice@example.com')));
        expect(googleLeak.message, isNot(contains('package:')));
      },
    );
  });

  group('X11.03: LifeOsFaultInjector & DeterministicRaceBarrier', () {
    test(
      'supports all 7 Spec E2 fault points, maps errors deterministically, and tracks history',
      () async {
        final injector = LifeOsFaultInjector();

        for (final point in LifeOsFaultPoint.values) {
          injector.armOnce(point, correlationId: 'corr-${point.name}');
          expect(injector.isArmed(point), isTrue);

          Object? caught;
          try {
            await injector.checkpoint(point);
          } catch (e) {
            caught = e;
          }

          expect(caught, isNotNull, reason: 'Fault point $point did not throw');
          expect(injector.isArmed(point), isFalse);
          expect(injector.triggerCount(point), 1);

          final failure = ErrorMapper.map(
            caught!,
            correlationId: 'corr-${point.name}',
          );
          switch (point) {
            case LifeOsFaultPoint.timeoutAfterCommit:
              expect(failure, isA<TimeoutFailure>());
              expect(failure.retryable, isTrue);
            case LifeOsFaultPoint.permissionRevoked:
              expect(failure, isA<PermissionDeniedFailure>());
              expect(failure.retryable, isFalse);
            case LifeOsFaultPoint.corruptedPayload:
              expect(failure, isA<CorruptionFailure>());
              expect(failure.retryable, isFalse);
            case LifeOsFaultPoint.storageFull:
              expect(failure, isA<QuotaExceededFailure>());
              expect(failure.code, 'STORAGE_FULL');
              expect(failure.retryable, isFalse);
            case LifeOsFaultPoint.beforeLocalWrite:
            case LifeOsFaultPoint.afterQueueBeforeSend:
            case LifeOsFaultPoint.afterAckBeforeLocalUpdate:
              expect(caught, isA<InjectedFaultException>());
              expect((caught as InjectedFaultException).point, point);
          }
        }

        expect(injector.history.length, LifeOsFaultPoint.values.length);
        injector.reset();
        expect(injector.history, isEmpty);
      },
    );

    test(
      'simulates E2 timeoutAfterCommit + afterAckBeforeLocalUpdate idempotently without duplicate effect',
      () async {
        final injector = LifeOsFaultInjector();
        final ledger = _FaultInjectedLedgerHarness(
          injector: injector,
          initialWalletsMinor: {'w1': 500000},
        );

        // 1. Timeout after commit: server commits once, client gets TimeoutFailure, retry has 1 effect.
        injector.armOnce(LifeOsFaultPoint.timeoutAfterCommit);
        final first = await ledger.debit(
          operationId: 'op_e2_1',
          walletId: 'w1',
          amountMinor: 120000,
          correlationId: 'cid-e2-1',
        );
        expect(first.failureOrNull, isA<TimeoutFailure>());
        expect(first.failureOrNull?.retryable, isTrue);
        expect(ledger.walletsMinor['w1'], 380000);
        expect(ledger.remoteApplyCount, 1);
        expect(ledger.syncQueue, contains('op_e2_1'));

        final retry = await ledger.debit(
          operationId: 'op_e2_1',
          walletId: 'w1',
          amountMinor: 120000,
          correlationId: 'cid-e2-1',
        );
        expect(retry.valueOrNull, 380000);
        expect(ledger.remoteApplyCount, 1);
        expect(ledger.localCacheMinor['w1'], 380000);
        expect(ledger.syncQueue, isEmpty);

        // 2. Crash after ack before local update: restart rehydrates authoritative state.
        injector.armOnce(LifeOsFaultPoint.afterAckBeforeLocalUpdate);
        final crash = await ledger.debit(
          operationId: 'op_e2_2',
          walletId: 'w1',
          amountMinor: 80000,
        );
        expect(crash.isFailure, isTrue);
        expect(ledger.walletsMinor['w1'], 300000);
        expect(ledger.localCacheMinor['w1'], 380000);

        ledger.rehydrateFromRemote('w1');
        expect(ledger.localCacheMinor['w1'], 300000);
      },
    );

    test(
      'DeterministicRaceBarrier synchronizes concurrent workers in lockstep across cyclic rounds without Future.delayed',
      () async {
        final barrier = DeterministicRaceBarrier(3);
        final trace = <String>[];

        Future<int> runWorker(String id) async {
          trace.add('$id:pre_0');
          final r0 = await barrier.arrive();
          trace.add('$id:post_0');
          final r1 = await barrier.arrive();
          trace.add('$id:post_1');
          return r0 + r1;
        }

        final fA = runWorker('A');
        final fB = runWorker('B');

        // Let microtasks run: A and B must pause at round 0 barrier until C arrives.
        await Future<void>.microtask(() {});
        expect(barrier.isWaiting, isTrue);
        expect(barrier.arrivedCount, 2);
        expect(barrier.completedRounds, 0);
        expect(trace, ['A:pre_0', 'B:pre_0']);

        final fC = runWorker('C');
        final rounds = await Future.wait(<Future<int>>[fA, fB, fC]);

        expect(rounds, [1, 1, 1]);
        expect(barrier.completedRounds, 2);
        expect(barrier.isWaiting, isFalse);
        expect(
          trace.sublist(0, 3),
          containsAllInOrder(['A:pre_0', 'B:pre_0', 'C:pre_0']),
        );
        expect(
          trace.indexOf('A:post_0'),
          greaterThan(trace.indexOf('C:pre_0')),
        );
        expect(
          trace.indexOf('A:post_1'),
          greaterThan(trace.indexOf('C:post_0')),
        );

        expect(() => DeterministicRaceBarrier(0), throwsArgumentError);

        final abortBarrier = DeterministicRaceBarrier(2);
        final waiting = abortBarrier.arrive();
        abortBarrier.abort(StateError('cancelled'));
        await expectLater(waiting, throwsStateError);
      },
    );
  });

  group('X01.02: 19 Feature BLoCs Static Audit & Deterministic Lifecycle', () {
    test(
      'static audit: all 19 feature *_bloc.dart files use 0 Cubits, 100% Bloc, and close() cancels every StreamSubscription/Timer',
      () {
        final featuresDir = Directory('lib/features');
        expect(featuresDir.existsSync(), isTrue);

        final blocFiles =
            featuresDir.listSync(recursive: true).whereType<File>().where((f) {
              final p = f.path.replaceAll('\\', '/');
              return p.contains('/presentation/bloc/') &&
                  p.endsWith('_bloc.dart');
            }).toList()..sort((a, b) => a.path.compareTo(b.path));

        expect(blocFiles.length, 19);

        final cubitViolations = <String>[];
        final missingBlocViolations = <String>[];
        final missingCloseViolations = <String>[];
        final resourceHoldingBlocs = <String>[];

        for (final file in blocFiles) {
          final norm = file.path.replaceAll('\\', '/');
          final source = file.readAsStringSync();

          if (RegExp(r'\bextends\s+Cubit\b').hasMatch(source)) {
            cubitViolations.add(norm);
          }
          if (!RegExp(r'\bextends\s+Bloc<').hasMatch(source)) {
            missingBlocViolations.add(norm);
          }

          final holdsSubscription = source.contains('StreamSubscription');
          final holdsTimer = RegExp(r'\bTimer\b').hasMatch(source);
          final holdsController = source.contains('StreamController');
          final callsListen = source.contains('.listen(');

          if (holdsSubscription ||
              holdsTimer ||
              holdsController ||
              callsListen) {
            resourceHoldingBlocs.add(norm);
            final overridesClose = RegExp(
              r'@override\s+Future<void>\s+close\s*\(',
            ).hasMatch(source);
            final cancelsOrCloses =
                source.contains('.cancel(') ||
                source.contains('_cancelAllUserSubscriptions') ||
                source.contains('.close(');
            if (!overridesClose || !cancelsOrCloses) {
              missingCloseViolations.add(norm);
            }
          }
        }

        expect(cubitViolations, isEmpty);
        expect(missingBlocViolations, isEmpty);
        expect(missingCloseViolations, isEmpty);
        expect(resourceHoldingBlocs, hasLength(2));
      },
    );

    test(
      'TransactionActionBloc processes sequential writes deterministically via DeterministicStepGate and surfaces typed faults without fake success',
      () async {
        final mockRepo = _MockTransactionRepository();
        final injector = LifeOsFaultInjector();
        final firstWriteGate = DeterministicStepGate();
        final firstStarted = Completer<void>();
        final callOrder = <String>[];

        when(
          () => mockRepo.createTransaction(
            operationId: any(named: 'operationId'),
            userId: any(named: 'userId'),
            walletId: any(named: 'walletId'),
            targetWalletId: any(named: 'targetWalletId'),
            categoryId: any(named: 'categoryId'),
            categoryName: any(named: 'categoryName'),
            kind: any(named: 'kind'),
            amountMinor: any(named: 'amountMinor'),
            merchant: any(named: 'merchant'),
            note: any(named: 'note'),
            occurredAt: any(named: 'occurredAt'),
            splitLines: any(named: 'splitLines'),
          ),
        ).thenAnswer((inv) async {
          final opId = inv.namedArguments[#operationId] as String;
          callOrder.add(opId);
          if (opId == 'op_seq_1') {
            firstStarted.complete();
            await firstWriteGate.wait();
          }
          try {
            await injector.checkpoint(LifeOsFaultPoint.timeoutAfterCommit);
            final amt = inv.namedArguments[#amountMinor] as int;
            return Success(
              TransactionEntity(
                id: opId,
                ownerId: 'syn_uid_1',
                walletId: 'syn_w_1',
                categoryName: 'Ăn uống',
                kind: TransactionKind.expense,
                direction: 'debit',
                amountMinor: amt,
                merchant: 'Quán phở',
                occurredAt: DateTime.utc(2026, 11, 27),
                monthKey: '2026-11',
                sourceKind: TransactionSourceKind.manual,
                verification: TransactionVerification.userConfirmed,
                crossSourceFingerprint: 'fp_$opId',
              ),
            );
          } catch (e) {
            return Err(ErrorMapper.map(e, correlationId: 'corr_$opId'));
          }
        });

        final bloc = TransactionActionBloc(
          createWallet: CreateWalletUseCase(mockRepo),
          createTransaction: CreateTransactionUseCase(mockRepo),
          reverseTransaction: ReverseTransactionUseCase(mockRepo),
          decideProvisional: DecideProvisionalTransactionUseCase(mockRepo),
        );
        addTearDown(bloc.close);

        final emitted = <TransactionActionState>[];
        final sub = bloc.stream.listen(emitted.add);
        addTearDown(sub.cancel);

        // Arm fault for op_seq_1 only; op_seq_2 will run sequentially after op_seq_1 completes.
        injector.armOnce(LifeOsFaultPoint.timeoutAfterCommit);

        final now = DateTime.utc(2026, 11, 27);
        final firstFuture = bloc.submitAndAwaitCreate(
          TransactionCreateSubmitted(
            operationId: 'op_seq_1',
            userId: 'syn_uid_1',
            walletId: 'syn_w_1',
            categoryName: 'Ăn uống',
            kind: TransactionKind.expense,
            amountMinor: 55000,
            merchant: 'Quán phở',
            occurredAt: now,
          ),
        );
        final secondFuture = bloc.submitAndAwaitCreate(
          TransactionCreateSubmitted(
            operationId: 'op_seq_2',
            userId: 'syn_uid_1',
            walletId: 'syn_w_1',
            categoryName: 'Ăn uống',
            kind: TransactionKind.expense,
            amountMinor: 35000,
            merchant: 'Cà phê',
            occurredAt: now,
          ),
        );

        await firstStarted.future;
        // Because transformer is sequential(), op_seq_2 must NOT invoke repository yet!
        expect(callOrder, ['op_seq_1']);

        firstWriteGate.open();
        final firstResult = await firstFuture;
        final secondResult = await secondFuture;

        expect(callOrder, ['op_seq_1', 'op_seq_2']);
        expect(firstResult.status, ActionStatus.failure);
        expect(firstResult.failure, isA<TimeoutFailure>());
        expect(firstResult.failure?.retryable, isTrue);
        expect(firstResult.failure?.correlationId, 'corr_op_seq_1');
        expect(firstResult.lastCreatedTransaction, isNull);

        expect(secondResult.status, ActionStatus.success);
        expect(secondResult.lastCreatedTransaction?.amountMinor, 35000);
        expect(
          emitted
              .where((s) => s.lastOperationId == 'op_seq_1')
              .map((s) => s.status),
          [ActionStatus.submitting, ActionStatus.failure],
        );
      },
    );
  });
}
