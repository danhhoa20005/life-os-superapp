import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_os/app/config/firebase_config.dart';
import 'package:life_os/core/services/native_alarm_scheduler_bridge.dart';
import 'package:life_os/core/services/native_secure_vault_bridge.dart';
import 'package:life_os/core/services/personal_alarm_service.dart';
import 'package:life_os/core/session/lifeos_session_coordinator.dart';

import '../support/lifeos_fault_injector.dart';
import '../support/lifeos_synthetic_fixture_factory.dart';

void main() {
  final ids = LifeOsSyntheticFixtureFactory.buildIdentityPack(prefix: 'w2');

  group('W2 Session Coordinator (M02.03, X04.04)', () {
    late LifeOsSessionCoordinator coordinator;
    late LifeOsFaultInjector faultInjector;

    setUp(() {
      coordinator = LifeOsSessionCoordinator.isolated();
      faultInjector = LifeOsFaultInjector();
    });

    tearDown(() async {
      faultInjector.reset();
      await coordinator.dispose();
    });

    test(
      'Rapid A -> B -> A transition blocks late old-generation callbacks 100%, '
      'runs cleanup participants strictly sequentially in FIFO order, and only activates final A',
      () async {
        final cleanupTrace = <String>[];
        final activationTrace = <String>[];
        var concurrentCleanupCount = 0;
        var maxConcurrentCleanups = 0;

        final teardownPauseGate = DeterministicStepGate();
        final lateCallbackGate = DeterministicStepGate();
        var pauseNextSwitch = false;

        coordinator.registerCleanupParticipant('p1_pause_streams', (ctx) async {
          concurrentCleanupCount += 1;
          if (concurrentCleanupCount > maxConcurrentCleanups) {
            maxConcurrentCleanups = concurrentCleanupCount;
          }
          cleanupTrace.add(
            'p1:g${ctx.generation}:${ctx.previousUserId}->${ctx.nextUserId}',
          );
          if (pauseNextSwitch && ctx.nextUserId == ids.uidB) {
            pauseNextSwitch = false;
            await teardownPauseGate.wait();
          }
          concurrentCleanupCount -= 1;
        });

        coordinator.registerCleanupParticipant('p2_clear_alarms', (ctx) async {
          concurrentCleanupCount += 1;
          if (concurrentCleanupCount > maxConcurrentCleanups) {
            maxConcurrentCleanups = concurrentCleanupCount;
          }
          cleanupTrace.add(
            'p2:g${ctx.generation}:${ctx.previousUserId}->${ctx.nextUserId}',
          );
          concurrentCleanupCount -= 1;
        });

        coordinator.registerCleanupParticipant('p3_wipe_ram_cache', (
          ctx,
        ) async {
          concurrentCleanupCount += 1;
          if (concurrentCleanupCount > maxConcurrentCleanups) {
            maxConcurrentCleanups = concurrentCleanupCount;
          }
          cleanupTrace.add(
            'p3:g${ctx.generation}:${ctx.previousUserId}->${ctx.nextUserId}',
          );
          concurrentCleanupCount -= 1;
        });

        coordinator.registerActivationParticipant('p_activate', (ctx) async {
          activationTrace.add('act:g${ctx.generation}:${ctx.nextUserId}');
        });

        // 1. Bind initial session A
        final bindA = await coordinator.bindSession(ids.uidA);
        expect(bindA.succeeded, isTrue);
        expect(coordinator.state, SessionLifecycleState.authenticated);
        expect(coordinator.activeUserId, ids.uidA);
        final genA1 = coordinator.sessionGeneration;
        expect(
          coordinator.isGenerationCurrent(genA1, expectedUserId: ids.uidA),
          isTrue,
        );

        // Idempotent re-bind for same active UID does not bump or tear down.
        final rebindSameA = await coordinator.bindSession(ids.uidA);
        expect(rebindSameA.idempotentNoOp, isTrue);
        expect(coordinator.sessionGeneration, genA1);

        // Simulate an in-flight async stream callback from genA1 waiting on I/O.
        var lateCallbackApplied = false;
        final lateCallbackFuture = () async {
          await lateCallbackGate.wait();
          if (!coordinator.isGenerationCurrent(
            genA1,
            expectedUserId: ids.uidA,
          )) {
            return;
          }
          lateCallbackApplied = true;
        }();

        // 2. Rapid A -> B -> A while A->B pauses deterministically mid-cleanup
        pauseNextSwitch = true;
        final switchToBFuture = coordinator.switchAccount(ids.uidB);
        // Let microtask advance so p1 enters teardownPauseGate.wait().
        await Future<void>.value();
        expect(coordinator.state, SessionLifecycleState.transitioning);
        expect(coordinator.activeUserId, isNull);
        expect(
          coordinator.isGenerationCurrent(genA1, expectedUserId: ids.uidA),
          isFalse,
        );

        final switchBackToAFuture = coordinator.switchAccount(ids.uidA);

        // Even while transitioning and after switching back to A, genA1 is fenced.
        teardownPauseGate.open();
        final results = await Future.wait<SessionTransitionResult>([
          switchToBFuture,
          switchBackToAFuture,
        ]);

        final resB = results[0];
        final resA = results[1];
        expect(resB.superseded, isTrue);
        expect(resB.applied, isFalse);
        expect(resA.succeeded, isTrue);
        expect(resA.applied, isTrue);

        // Final session is A at a newer generation; B NEVER activated!
        expect(coordinator.state, SessionLifecycleState.authenticated);
        expect(coordinator.activeUserId, ids.uidA);
        expect(coordinator.sessionGeneration, greaterThan(genA1));
        expect(activationTrace, <String>[
          'act:g$genA1:${ids.uidA}',
          'act:g${coordinator.sessionGeneration}:${ids.uidA}',
        ]);

        // Release late callback from genA1 AFTER switching back to A:
        // MUST be blocked 100% because generation changed (A -> B -> A).
        lateCallbackGate.open();
        await lateCallbackFuture;
        expect(lateCallbackApplied, isFalse);
        expect(
          coordinator.isGenerationCurrent(genA1, expectedUserId: ids.uidA),
          isFalse,
        );
        expect(
          coordinator.isGenerationCurrent(
            coordinator.sessionGeneration,
            expectedUserId: ids.uidA,
          ),
          isTrue,
        );

        // Strict sequential cleanup execution (max concurrency == 1) and FIFO order.
        expect(maxConcurrentCleanups, 1);
        expect(cleanupTrace, <String>[
          'p1:g${genA1 + 1}:${ids.uidA}->${ids.uidB}',
          'p2:g${genA1 + 1}:${ids.uidA}->${ids.uidB}',
          'p3:g${genA1 + 1}:${ids.uidA}->${ids.uidB}',
          'p1:g${genA1 + 2}:${ids.uidB}->${ids.uidA}',
          'p2:g${genA1 + 2}:${ids.uidB}->${ids.uidA}',
          'p3:g${genA1 + 2}:${ids.uidB}->${ids.uidA}',
        ]);
      },
    );

    test(
      'A -> logout offline -> B fences stale A callbacks, preserves offline sign-out semantics, and enforces logout idempotency',
      () async {
        final seenContexts = <SessionTransitionContext>[];
        coordinator.registerCleanupParticipant('offline_signout_hook', (
          ctx,
        ) async {
          seenContexts.add(ctx);
        });

        await coordinator.bindSession(ids.uidA);
        final genA = coordinator.sessionGeneration;

        final logoutRes = await coordinator.signOut(offline: true);
        expect(logoutRes.succeeded, isTrue);
        expect(logoutRes.state, SessionLifecycleState.unauthenticated);
        expect(coordinator.state, SessionLifecycleState.unauthenticated);
        expect(coordinator.activeUserId, isNull);
        expect(
          coordinator.isGenerationCurrent(genA, expectedUserId: ids.uidA),
          isFalse,
        );
        expect(seenContexts.length, 1);
        expect(seenContexts.single.isSignOut, isTrue);
        expect(seenContexts.single.isOffline, isTrue);
        expect(seenContexts.single.preservesPersistentUserData, isTrue);
        expect(seenContexts.single.previousUserId, ids.uidA);
        expect(seenContexts.single.nextUserId, isNull);

        // Idempotent second signOut does not re-run teardown hooks.
        final secondLogout = await coordinator.signOut(offline: true);
        expect(secondLogout.idempotentNoOp, isTrue);
        expect(seenContexts.length, 1);

        // Sign in as B afterwards.
        final bindB = await coordinator.bindSession(ids.uidB);
        expect(bindB.succeeded, isTrue);
        expect(coordinator.activeUserId, ids.uidB);
        expect(
          coordinator.isGenerationCurrent(genA, expectedUserId: ids.uidA),
          isFalse,
        );
        expect(
          coordinator.isGenerationCurrent(
            coordinator.sessionGeneration,
            expectedUserId: ids.uidB,
          ),
          isTrue,
        );
      },
    );

    test(
      'Cleanup failure via LifeOsFaultInjector fails closed to recoveryRequired, '
      'populates lastCleanupFailures without PII, blocks new bind until durable retry succeeds',
      () async {
        final executionOrder = <String>[];
        var activatedB = false;

        coordinator.registerCleanupParticipant('p1_streams', (ctx) async {
          executionOrder.add('p1');
        });
        coordinator.registerCleanupParticipant('p2_outbox_flush', (ctx) async {
          executionOrder.add('p2');
          await faultInjector.checkpoint(LifeOsFaultPoint.storageFull);
        });
        coordinator.registerCleanupParticipant('p3_alarms', (ctx) async {
          executionOrder.add('p3');
        });
        coordinator.registerActivationParticipant('activate_check', (
          ctx,
        ) async {
          if (ctx.nextUserId == ids.uidB) {
            activatedB = true;
          }
        });

        await coordinator.bindSession(ids.uidA);

        // Persistent fault carrying PII in error message -> must be redacted in safeMessage.
        faultInjector.armPersistent(
          LifeOsFaultPoint.storageFull,
          customError: StateError(
            'Disk full for ${ids.emailA} phone ${ids.phoneA}',
          ),
        );

        final failedSwitch = await coordinator.switchAccount(ids.uidB);
        expect(failedSwitch.succeeded, isFalse);
        expect(failedSwitch.applied, isFalse);
        expect(activatedB, isFalse);
        expect(coordinator.state, SessionLifecycleState.recoveryRequired);
        expect(coordinator.activeUserId, isNull);

        // All remaining cleanup participants still ran sequentially even though p2 threw!
        expect(executionOrder, <String>['p1', 'p2', 'p3']);

        // Failure is captured in lastCleanupFailures with zero PII in safeMessage/correlationId.
        expect(coordinator.lastCleanupFailures.length, 1);
        final failure = coordinator.lastCleanupFailures.single;
        expect(failure.participantId, 'p2_outbox_flush');
        expect(failure.correlationId, isNot(contains(ids.emailA)));
        expect(failure.safeMessage, contains('[REDACTED_EMAIL]'));
        expect(failure.safeMessage, contains('[REDACTED_PHONE]'));
        expect(failure.safeMessage, isNot(contains(ids.emailA)));
        expect(failure.safeMessage, isNot(contains(ids.phoneA)));

        // Fail-closed: attempting to bind B while fault remains active MUST NOT succeed.
        final blockedBindB = await coordinator.bindSession(ids.uidB);
        expect(blockedBindB.succeeded, isFalse);
        expect(coordinator.state, SessionLifecycleState.recoveryRequired);
        expect(coordinator.activeUserId, isNull);
        expect(activatedB, isFalse);

        // Disarm fault and run durable retry -> clears lastCleanupFailures and exits recoveryRequired.
        faultInjector.disarm(LifeOsFaultPoint.storageFull);
        final recovered = await coordinator.retryFailedCleanups();
        expect(recovered, isTrue);
        expect(coordinator.lastCleanupFailures, isEmpty);
        expect(coordinator.state, SessionLifecycleState.unauthenticated);

        // Now binding B succeeds cleanly.
        final okBindB = await coordinator.bindSession(ids.uidB);
        expect(okBindB.succeeded, isTrue);
        expect(coordinator.state, SessionLifecycleState.authenticated);
        expect(coordinator.activeUserId, ids.uidB);
        expect(activatedB, isTrue);
      },
    );

    test(
      'markRecoveryRequired fences active generation and blocks authentication until resolved',
      () async {
        await coordinator.bindSession(ids.uidA);
        final genA = coordinator.sessionGeneration;

        final recRes = await coordinator.markRecoveryRequired(
          'keystore_invalidated',
        );
        expect(recRes.state, SessionLifecycleState.recoveryRequired);
        expect(coordinator.state, SessionLifecycleState.recoveryRequired);
        expect(coordinator.recoveryReason, 'keystore_invalidated');
        expect(coordinator.activeUserId, isNull);
        expect(coordinator.isGenerationCurrent(genA), isFalse);

        // Normal bindSession cannot bypass explicit recoveryRequired hold.
        final blocked = await coordinator.bindSession(ids.uidB);
        expect(blocked.succeeded, isFalse);
        expect(coordinator.state, SessionLifecycleState.recoveryRequired);
        expect(coordinator.activeUserId, isNull);

        // Explicit recovery resolution permits binding B.
        final cleared = await coordinator.retryFailedCleanups();
        expect(cleared, isTrue);
        expect(coordinator.state, SessionLifecycleState.unauthenticated);
        final ok = await coordinator.bindSession(ids.uidB);
        expect(ok.succeeded, isTrue);
        expect(coordinator.activeUserId, ids.uidB);
      },
    );

    test(
      'DeterministicRaceBarrier concurrent switch/signOut storm preserves FIFO state integrity',
      () async {
        await coordinator.bindSession(ids.uidA);
        final genA = coordinator.sessionGeneration;
        final barrier = DeterministicRaceBarrier(3);
        final order = <String>[];

        final f1 = () async {
          await barrier.arrive();
          order.add('b');
          return coordinator.switchAccount(ids.uidB);
        }();
        final f2 = () async {
          await barrier.arrive();
          order.add('logout');
          return coordinator.signOut(offline: true);
        }();
        final f3 = () async {
          await barrier.arrive();
          order.add('c');
          return coordinator.switchAccount(ids.uidC);
        }();

        final results = await Future.wait<SessionTransitionResult>([
          f1,
          f2,
          f3,
        ]);
        expect(barrier.completedRounds, 1);
        expect(results.where((r) => r.applied && !r.superseded).length, 1);
        expect(
          coordinator.isGenerationCurrent(genA, expectedUserId: ids.uidA),
          isFalse,
        );
        // Final active state corresponds to the last enqueued operation.
        final lastOp = order.last;
        if (lastOp == 'logout') {
          expect(coordinator.state, SessionLifecycleState.unauthenticated);
          expect(coordinator.activeUserId, isNull);
        } else if (lastOp == 'b') {
          expect(coordinator.state, SessionLifecycleState.authenticated);
          expect(coordinator.activeUserId, ids.uidB);
        } else {
          expect(coordinator.state, SessionLifecycleState.authenticated);
          expect(coordinator.activeUserId, ids.uidC);
        }
      },
    );
  });

  group('W2 PersonalAlarmStore Session Privacy & Quarantine (M07.06)', () {
    late PersonalAlarmStore store;
    late LifeOsSessionCoordinator coordinator;

    setUp(() async {
      store = PersonalAlarmStore.instance;
      store.resetScopingForTest();
      NativeAlarmSchedulerBridge.instance.resetDebugCounters();
      await NativeAlarmSchedulerBridge.instance.clearAllAlarms();
      await NativeSecureVaultBridge.instance.clearAllSecrets();
      coordinator = LifeOsSessionCoordinator.isolated();
      store.attachSessionCoordinator(coordinator);
    });

    tearDown(() async {
      store.resetScopingForTest();
      await NativeAlarmSchedulerBridge.instance.clearAllAlarms();
      await NativeSecureVaultBridge.instance.clearAllSecrets();
      await coordinator.dispose();
    });

    test(
      'Rapid A -> B -> A through LifeOsSessionCoordinator keeps only A OS alarms, '
      'blocks mid-resync stale writes, and preserves un-migrated legacy quarantine',
      () async {
        final vault = NativeSecureVaultBridge.instance;

        // Pre-seed legacy unscoped alarms with unknown owner.
        await vault.writeSecret(
          key: 'lifeos_personal_alarms_v1',
          value: jsonEncode([
            const PersonalAlarmItem(
              id: 'palarm_legacy_unowned',
              hour: 5,
              minute: 15,
              label: 'Báo thức cũ chưa rõ chủ sở hữu',
            ).toJson(),
          ]),
        );

        // Seed alarms for A and B cleanly.
        await coordinator.bindSession(ids.uidA);
        final alarmA = await store.upsertAlarm(
          hour: 6,
          minute: 30,
          label: 'Uống thuốc điều trị A',
          nowOverride: DateTime(2026, 11, 27, 5, 0),
        );

        await coordinator.switchAccount(ids.uidB);
        final alarmB = await store.upsertAlarm(
          hour: 8,
          minute: 45,
          label: 'Họp riêng B',
          nowOverride: DateTime(2026, 11, 27, 5, 0),
        );

        // Legacy alarms must be in quarantine and NEVER auto-imported into A or B.
        expect(await vault.readSecret('lifeos_personal_alarms_v1'), isNull);
        expect(
          (await store.loadAlarms(userId: ids.uidA)).map((e) => e.id),
          <String>[alarmA.id],
        );
        expect(
          (await store.loadAlarms(userId: ids.uidB)).map((e) => e.id),
          <String>[alarmB.id],
        );
        expect(
          (await store.loadQuarantinedLegacyAlarms()).map((e) => e.id),
          <String>['palarm_legacy_unowned'],
        );

        // Rapid A -> B -> A with deterministic pause before coordinator resync.
        await coordinator.switchAccount(ids.uidA);
        final midResyncGate = DeterministicStepGate();
        var armedPause = true;
        store.debugStageHook = (stage) async {
          if (armedPause && stage == 'before_resync_loop') {
            armedPause = false;
            await midResyncGate.wait();
          }
        };

        final fToB = coordinator.switchAccount(ids.uidB);
        final fToA = coordinator.switchAccount(ids.uidA);
        midResyncGate.open();
        await Future.wait<SessionTransitionResult>([fToB, fToA]);
        await store.flushPendingOperations();

        expect(coordinator.activeUserId, ids.uidA);
        expect(store.activeUserId, ids.uidA);

        final osAlarms = await NativeAlarmSchedulerBridge.instance
            .listScheduledAlarms();
        final osIdA = PersonalAlarmStore.osAlarmIdFor(ids.uidA, alarmA.id);
        final osIdB = PersonalAlarmStore.osAlarmIdFor(ids.uidB, alarmB.id);
        expect(osAlarms.map((e) => e.eventId), contains(osIdA));
        expect(osAlarms.map((e) => e.eventId), isNot(contains(osIdB)));

        // Quarantine remains intact until user explicitly imports into A.
        expect(
          (await store.loadQuarantinedLegacyAlarms()).map((e) => e.id),
          <String>['palarm_legacy_unowned'],
        );
        final imported = await store.importQuarantinedLegacyAlarmsForActiveUser(
          nowOverride: DateTime(2026, 11, 27, 5, 0),
        );
        expect(
          imported.map((e) => e.id),
          containsAll(<String>['palarm_legacy_unowned', alarmA.id]),
        );
        expect(await store.loadQuarantinedLegacyAlarms(), isEmpty);
      },
    );

    test(
      'maskOnLockscreen defaults to true (privacy-safe OS payload) and isolates preference per UID',
      () async {
        const sensitiveLabelA = 'Khám bệnh mật & trả nợ 50 triệu';
        const sensitiveLabelB = 'Gặp luật sư ly hôn 09:00';

        await coordinator.bindSession(ids.uidA);
        expect(store.maskOnLockscreen, isTrue);

        final alarmA = await store.upsertAlarm(
          hour: 7,
          minute: 15,
          label: sensitiveLabelA,
          nowOverride: DateTime(2026, 11, 27, 6, 0),
        );

        final osIdA = PersonalAlarmStore.osAlarmIdFor(ids.uidA, alarmA.id);
        final osAlarmAMasked = await NativeAlarmSchedulerBridge.instance
            .getScheduledAlarm(osIdA);
        expect(osAlarmAMasked, isNotNull);
        expect(osAlarmAMasked!.title, PersonalAlarmStore.lockscreenMaskedTitle);
        expect(osAlarmAMasked.title, isNot(contains('Khám bệnh')));
        expect(osAlarmAMasked.subtitle, isNot(contains('Khám bệnh')));
        expect(osAlarmAMasked.subtitle, contains('07:15'));

        // User A explicitly opts out of lockscreen masking.
        await store.setMaskOnLockscreen(
          false,
          userId: ids.uidA,
          nowOverride: DateTime(2026, 11, 27, 6, 0),
        );
        expect(store.maskOnLockscreen, isFalse);
        final osAlarmAUnmasked = await NativeAlarmSchedulerBridge.instance
            .getScheduledAlarm(osIdA);
        expect(osAlarmAUnmasked!.title, sensitiveLabelA);

        // Switching to User B MUST default back to maskOnLockscreen == true (never leak A's opt-out).
        await coordinator.switchAccount(ids.uidB);
        expect(store.maskOnLockscreen, isTrue);
        final alarmB = await store.upsertAlarm(
          hour: 9,
          minute: 0,
          label: sensitiveLabelB,
          nowOverride: DateTime(2026, 11, 27, 6, 0),
        );
        final osIdB = PersonalAlarmStore.osAlarmIdFor(ids.uidB, alarmB.id);
        final osAlarmBMasked = await NativeAlarmSchedulerBridge.instance
            .getScheduledAlarm(osIdB);
        expect(osAlarmBMasked, isNotNull);
        expect(osAlarmBMasked!.title, PersonalAlarmStore.lockscreenMaskedTitle);
        expect(osAlarmBMasked.title, isNot(contains('luật sư')));

        // Offline sign-out cancels OS alarms while preserving encrypted alarms in vault.
        await coordinator.signOut(offline: true);
        expect(
          await NativeAlarmSchedulerBridge.instance.listScheduledAlarms(),
          isEmpty,
        );
        expect(
          await NativeSecureVaultBridge.instance.readSecret(
            'lifeos_personal_alarms_v2__u_${ids.uidB}',
          ),
          isNotNull,
        );

        // Re-binding B restores OS alarms with B's masked lockscreen privacy preserved.
        await coordinator.bindSession(ids.uidB);
        final restoredB = await NativeAlarmSchedulerBridge.instance
            .getScheduledAlarm(osIdB);
        expect(restoredB, isNotNull);
        expect(restoredB!.title, PersonalAlarmStore.lockscreenMaskedTitle);
      },
    );
  });

  group('W2 Local Cache Bounds & Eviction Guards (X04.03)', () {
    test(
      'FirebaseConfig bounds localCacheMaxBytes and Firestore cache to <= 100 MB (never unlimited)',
      () {
        expect(FirebaseConfig.localCacheMaxBytes, 100 * 1024 * 1024);
        expect(
          FirebaseConfig.maxFirestoreCacheSizeBytes,
          FirebaseConfig.localCacheMaxBytes,
        );
        expect(
          FirebaseConfig.localCacheMaxBytes,
          isNot(Settings.CACHE_SIZE_UNLIMITED),
        );
        expect(FirebaseConfig.firestoreSettings.persistenceEnabled, isTrue);
        expect(
          FirebaseConfig.firestoreSettings.cacheSizeBytes,
          lessThanOrEqualTo(100 * 1024 * 1024),
        );
        expect(FirebaseConfig.firestoreSettings.cacheSizeBytes, greaterThan(0));

        const policy = FirebaseConfig.localCacheBoundaryPolicy;
        expect(policy.isBounded, isTrue);
        expect(policy.isWithinMaxBound(100 * 1024 * 1024), isTrue);
        expect(policy.isWithinMaxBound(100 * 1024 * 1024 + 1), isFalse);

        expect(
          () => FirebaseConfig.describeLocalCacheBoundary(
            overrideMaxBytes: Settings.CACHE_SIZE_UNLIMITED,
          ),
          throwsArgumentError,
        );
        expect(
          () => FirebaseConfig.describeLocalCacheBoundary(
            overrideMaxBytes: 100 * 1024 * 1024 + 1,
          ),
          throwsArgumentError,
        );
        final halfCap = FirebaseConfig.describeLocalCacheBoundary(
          overrideMaxBytes: 50 * 1024 * 1024,
        );
        expect(halfCap.isBounded, isTrue);
        expect(halfCap.localCacheMaxBytes, 50 * 1024 * 1024);
      },
    );

    test(
      'Cache eviction policy evicts ONLY regenerable cache and never touches drafts, outbox, keys, or quarantine',
      () {
        expect(
          FirebaseConfig.isEvictableLocalStore(
            LocalCacheStorageClass.regenerableCache,
          ),
          isTrue,
        );
        expect(
          FirebaseConfig.isEvictableLocalStore(
            LocalCacheStorageClass.userDraft,
          ),
          isFalse,
        );
        expect(
          FirebaseConfig.isEvictableLocalStore(
            LocalCacheStorageClass.offlineOutbox,
          ),
          isFalse,
        );
        expect(
          FirebaseConfig.isEvictableLocalStore(
            LocalCacheStorageClass.securityKeys,
          ),
          isFalse,
        );
        expect(
          FirebaseConfig.isEvictableLocalStore(
            LocalCacheStorageClass.quarantine,
          ),
          isFalse,
        );

        expect(
          FirebaseConfig.shouldPreserveAcrossCacheEviction(
            'firestore_persistence_cache',
          ),
          isFalse,
        );
        expect(
          FirebaseConfig.shouldPreserveAcrossCacheEviction(
            'regenerable_thumbnails',
          ),
          isFalse,
        );

        for (final protectedKey in const <String>[
          'offline_outbox_queue_v1__u_alpha',
          'local_drafts',
          'draft_tx_pending',
          'vault_encryption_keys',
          'sepay_token__u_alpha',
          '__losv_dart_aead_master_v1__',
          'lifeos_pending_local_deletion_v1__u_alpha',
          'lifeos_personal_alarms_legacy_quarantine_v1',
          'unknown_unclassified_store',
        ]) {
          expect(
            FirebaseConfig.shouldPreserveAcrossCacheEviction(protectedKey),
            isTrue,
            reason: '$protectedKey must NEVER be evicted during cache cleanup.',
          );
        }
      },
    );
  });

  group('W2 Migration Dry-Run & Legal Deletion Compatibility (M02.06, X05.02)', () {
    test(
      'MIGRATION_DRY_RUN_REPORT.md documents full 9-stage pipeline, legacy health policy, schemaVersion & legal deletion',
      () {
        final reportFile = File('docs/upgrade_v2/MIGRATION_DRY_RUN_REPORT.md');
        expect(reportFile.existsSync(), isTrue);
        final report = reportFile.readAsStringSync();

        for (final requiredToken in const <String>[
          'discover',
          'dry-run',
          'snapshot',
          'expand',
          'compatible reads/writes',
          'chunked backfill',
          'validate',
          'switch',
          'contract',
          'medications',
          'health_logs',
          'medical_profiles',
          'schemaVersion',
          'Rollback',
          'Forward-Fix',
          'web/delete-account.html',
          'support@lifeos.vn',
          '7 ngày làm việc',
        ]) {
          expect(report, contains(requiredToken));
        }

        // Verify Firestore rules match read/delete-only legacy health policy & anti-bypass user deletion rules.
        final rules = File('firestore.rules').readAsStringSync();
        expect(rules, contains('match /medications/{medId}'));
        expect(rules, contains('match /health_logs/{logId}'));
        expect(rules, contains('match /medical_profiles/{profileId}'));
        expect(rules, contains('allow create, update: if false;'));
        expect(rules, contains("'deletionInProgress'"));
        expect(rules, contains('allow delete: if false;'));

        // Verify public web deletion page aligns with instant in-app + 7-day web SLA.
        final deleteHtml = File('web/delete-account.html').readAsStringSync();
        expect(deleteHtml, contains('Hồ sơ &amp; Bảo mật Tài khoản'));
        expect(deleteHtml, contains('support@lifeos.vn'));
        expect(deleteHtml, contains('7 ngày làm việc'));
      },
    );
  });
}
