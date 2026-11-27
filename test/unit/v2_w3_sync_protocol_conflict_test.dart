import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:life_os/core/offline/offline_outbox_service.dart';
import 'package:life_os/core/offline/offline_sync_protocol.dart';
import 'package:life_os/core/services/native_secure_vault_bridge.dart';
import 'package:life_os/core/session/lifeos_session_coordinator.dart';

import '../support/lifeos_fault_injector.dart';
import '../support/lifeos_synthetic_fixture_factory.dart';

void main() {
  final ids = LifeOsSyntheticFixtureFactory.buildIdentityPack(prefix: 'w3sync');

  group('X04.02 Pure-Dart Sync Protocol & Conflict Resolution', () {
    test(
      'offline_sync_protocol.dart has 0 Flutter widget/services and 0 Firebase SDK imports',
      () {
        final protocolSource = File(
          'lib/core/offline/offline_sync_protocol.dart',
        ).readAsStringSync();
        final sessionSource = File(
          'lib/core/session/lifeos_session_coordinator.dart',
        ).readAsStringSync();

        for (final forbidden in const <String>[
          'package:flutter/',
          'cloud_firestore',
          'firebase_',
          'MethodChannel',
        ]) {
          expect(protocolSource, isNot(contains(forbidden)));
          expect(sessionSource, isNot(contains(forbidden)));
        }

        // Backward-compatibility check: OutboxConflictPolicy re-exported identically.
        expect(
          OutboxConflictPolicy.defaultForEntityType('transaction'),
          OutboxConflictPolicy.idempotentLedger,
        );
        expect(
          OutboxConflictPolicy.defaultForEntityType('calendar_event'),
          OutboxConflictPolicy.calendarEtag,
        );
        expect(
          OutboxConflictPolicy.defaultForEntityType('family_member'),
          OutboxConflictPolicy.serverAuthoritativeFamily,
        );
        expect(
          OutboxConflictPolicy.defaultForEntityType('daily_preferences'),
          OutboxConflictPolicy.lastWriteWins,
        );
      },
    );

    test(
      'idempotentLedger: 2 offline devices concurrently edit same financial transaction -> NO LWW, wallet balance invariant preserved, explicit conflict',
      () async {
        const openingBalanceMinor = 1000000;
        const baseTxAmountMinor = 100000;
        var serverWalletBalanceMinor =
            openingBalanceMinor - baseTxAmountMinor; // 900,000 VND
        final confirmedOpIds = <String>{};

        var serverTx = <String, dynamic>{
          'id': 'tx_lunch_01',
          'walletId': 'w_cash',
          'kind': 'expense',
          'amountMinor': baseTxAmountMinor,
          'note': 'Ăn trưa',
          'version': 1,
        };
        final baseSnapshot = Map<String, dynamic>.from(serverTx);

        final barrier = DeterministicRaceBarrier(2);
        var serverProcessingChain = Future<void>.value();

        Future<SyncResolutionResult> submitSerializedToServer(
          SyncCommandEnvelope env,
        ) {
          final completer = Completer<SyncResolutionResult>();
          serverProcessingChain = serverProcessingChain.then((_) async {
            final res = SyncConflictResolver.resolve(
              envelope: env,
              serverPayload: serverTx,
              serverConfirmedOperationIds: confirmedOpIds,
            );
            if (res.outcome == SyncResolutionOutcome.applied) {
              final oldAmount = (serverTx['amountMinor'] as num).toInt();
              final newAmount = (env.localPayload['amountMinor'] as num)
                  .toInt();
              serverWalletBalanceMinor += oldAmount - newAmount;
              serverTx = <String, dynamic>{
                ...serverTx,
                ...env.localPayload,
                'version': (serverTx['version'] as int) + 1,
                'lastOperationId': env.operationId,
              };
              confirmedOpIds.add(env.operationId);
            }
            completer.complete(res);
          });
          return completer.future;
        }

        final dev1Envelope = SyncCommandEnvelope.forEntity(
          operationId: 'op_dev1_tx',
          uid: ids.uidA,
          sessionGeneration: 1,
          entityType: 'transaction',
          entityId: 'tx_lunch_01',
          expectedVersion: 1,
          basePayload: baseSnapshot,
          localPayload: const <String, dynamic>{
            'id': 'tx_lunch_01',
            'walletId': 'w_cash',
            'kind': 'expense',
            'amountMinor': 150000,
            'note': 'Device 1 sửa tiền',
          },
          createdAtMs: 1000,
        );

        // Device 2 has a LATER timestamp (9999 > 1000) — LWW MUST NOT apply!
        final dev2Envelope = SyncCommandEnvelope.forEntity(
          operationId: 'op_dev2_tx',
          uid: ids.uidA,
          sessionGeneration: 1,
          entityType: 'transaction',
          entityId: 'tx_lunch_01',
          expectedVersion: 1,
          basePayload: baseSnapshot,
          localPayload: const <String, dynamic>{
            'id': 'tx_lunch_01',
            'walletId': 'w_cash',
            'kind': 'expense',
            'amountMinor': 250000,
            'note': 'Device 2 sửa tiền muộn hơn',
          },
          createdAtMs: 9999,
        );

        final results = await Future.wait<SyncResolutionResult>([
          () async {
            await barrier.arrive();
            return submitSerializedToServer(dev1Envelope);
          }(),
          () async {
            await barrier.arrive();
            return submitSerializedToServer(dev2Envelope);
          }(),
        ]);

        final applied = results
            .where((r) => r.outcome == SyncResolutionOutcome.applied)
            .toList();
        final conflicted = results
            .where(
              (r) => r.outcome == SyncResolutionOutcome.conflictRequiresUser,
            )
            .toList();

        expect(applied.length, 1);
        expect(conflicted.length, 1);
        expect(
          conflicted.single.conflictingFields,
          containsAll(<String>['version', 'amountMinor']),
        );

        // Financial invariant: balance == opening - single winning tx amount.
        final winningAmount = (serverTx['amountMinor'] as num).toInt();
        expect(
          serverWalletBalanceMinor,
          equals(openingBalanceMinor - winningAmount),
        );
        expect(serverTx['version'], 2);
        expect(confirmedOpIds.length, 1);

        // Even non-overlapping note-only edit on diverged ledger record MUST NOT
        // auto-merge or overwrite silently -> explicit conflictRequiresUser.
        final noteOnlyAfterDiverge = SyncConflictResolver.resolve(
          envelope: SyncCommandEnvelope.forEntity(
            operationId: 'op_dev3_note',
            uid: ids.uidA,
            sessionGeneration: 1,
            entityType: 'transaction',
            entityId: 'tx_lunch_01',
            expectedVersion: 1,
            basePayload: baseSnapshot,
            localPayload: const <String, dynamic>{
              'id': 'tx_lunch_01',
              'walletId': 'w_cash',
              'kind': 'expense',
              'amountMinor': baseTxAmountMinor,
              'note': 'Chỉ sửa ghi chú',
            },
            createdAtMs: 12000,
          ),
          serverPayload: serverTx,
          serverConfirmedOperationIds: confirmedOpIds,
        );
        expect(
          noteOnlyAfterDiverge.outcome,
          SyncResolutionOutcome.conflictRequiresUser,
        );
      },
    );

    test(
      'idempotentLedger: verified bank / bankApi / bankWebhook provenance is immutable -> rejectedServerAuthoritative',
      () {
        for (final serverCase in <Map<String, dynamic>>[
          const <String, dynamic>{
            'id': 'tx_bank_1',
            'amountMinor': 500000,
            'walletId': 'w_bank',
            'verification': 'verified',
            'version': 1,
          },
          const <String, dynamic>{
            'id': 'tx_bank_2',
            'amountMinor': 500000,
            'walletId': 'w_bank',
            'sourceKind': 'bankApi',
            'version': 1,
          },
          const <String, dynamic>{
            'id': 'tx_bank_3',
            'amountMinor': 500000,
            'walletId': 'w_bank',
            'sourceKind': 'bankWebhook',
            'verificationStatus': 'VERIFIED',
            'version': 1,
          },
        ]) {
          final res = SyncConflictResolver.resolve(
            envelope: SyncCommandEnvelope.forEntity(
              operationId: 'op_tamper_${serverCase['id']}',
              uid: ids.uidA,
              sessionGeneration: 1,
              entityType: 'transaction',
              entityId: serverCase['id'] as String,
              expectedVersion: 1,
              basePayload: serverCase,
              localPayload: <String, dynamic>{
                ...serverCase,
                'amountMinor': 1000,
              },
              createdAtMs: 5000,
            ),
            serverPayload: serverCase,
          );
          expect(
            res.outcome,
            SyncResolutionOutcome.rejectedServerAuthoritative,
            reason:
                'Verified bank record ${serverCase['id']} must be immutable',
          );
          expect(res.authoritativePayload?['amountMinor'], 500000);
        }
      },
    );

    test(
      'calendarEtag: non-overlapping field edits (title vs location) -> mergedNonOverlapping; same-field & delete-vs-edit -> conflictRequiresUser',
      () {
        const baseEvent = <String, dynamic>{
          'id': 'ev_team_sync',
          'title': 'Họp tuần',
          'location': 'Phòng A1',
          'notes': 'Mang laptop',
          'etag': 'etag_v1',
          'version': 1,
        };

        // Server received Device 1's edit to `title` -> etag_v2
        const serverAfterDev1 = <String, dynamic>{
          'id': 'ev_team_sync',
          'title': 'Họp tổng kết Q4',
          'location': 'Phòng A1',
          'notes': 'Mang laptop',
          'etag': 'etag_v2',
          'version': 2,
          'updatedAtMs': 2000,
        };

        // Device 2 offline edited ONLY `location` based on etag_v1
        final nonOverlappingRes = SyncConflictResolver.resolve(
          envelope: SyncCommandEnvelope.forEntity(
            operationId: 'op_cal_dev2_loc',
            uid: ids.uidA,
            sessionGeneration: 1,
            entityType: 'calendar_event',
            entityId: 'ev_team_sync',
            expectedVersion: 1,
            expectedEtag: 'etag_v1',
            basePayload: baseEvent,
            localPayload: const <String, dynamic>{
              'id': 'ev_team_sync',
              'title': 'Họp tuần',
              'location': 'Phòng B202',
              'notes': 'Mang laptop',
            },
            createdAtMs: 2500,
          ),
          serverPayload: serverAfterDev1,
        );

        expect(
          nonOverlappingRes.outcome,
          SyncResolutionOutcome.mergedNonOverlapping,
        );
        expect(nonOverlappingRes.mergedPayload, isNotNull);
        expect(nonOverlappingRes.mergedPayload!['title'], 'Họp tổng kết Q4');
        expect(nonOverlappingRes.mergedPayload!['location'], 'Phòng B202');
        expect(nonOverlappingRes.mergedPayload!['notes'], 'Mang laptop');

        // Overlapping edit: Device 2 also changed `title` -> conflictRequiresUser
        final overlappingRes = SyncConflictResolver.resolve(
          envelope: SyncCommandEnvelope.forEntity(
            operationId: 'op_cal_dev2_title',
            uid: ids.uidA,
            sessionGeneration: 1,
            entityType: 'calendar_event',
            entityId: 'ev_team_sync',
            expectedVersion: 1,
            expectedEtag: 'etag_v1',
            basePayload: baseEvent,
            localPayload: const <String, dynamic>{
              'id': 'ev_team_sync',
              'title': 'Họp khẩn cấp',
              'location': 'Phòng B202',
              'notes': 'Mang laptop',
            },
            createdAtMs: 2600,
          ),
          serverPayload: serverAfterDev1,
        );

        expect(
          overlappingRes.outcome,
          SyncResolutionOutcome.conflictRequiresUser,
        );
        expect(overlappingRes.conflictingFields, equals(<String>['title']));

        // Delete-vs-Edit (Server deleted, Local edited) -> conflictRequiresUser
        final serverDeletedVsLocalEdit = SyncConflictResolver.resolve(
          envelope: SyncCommandEnvelope.forEntity(
            operationId: 'op_cal_edit_after_del',
            uid: ids.uidA,
            sessionGeneration: 1,
            entityType: 'calendar_event',
            entityId: 'ev_team_sync',
            expectedVersion: 1,
            expectedEtag: 'etag_v1',
            basePayload: baseEvent,
            localPayload: const <String, dynamic>{
              'id': 'ev_team_sync',
              'location': 'Phòng C3',
            },
            createdAtMs: 2700,
          ),
          serverPayload: const <String, dynamic>{
            'id': 'ev_team_sync',
            'deleted': true,
            'etag': 'etag_v3',
            'version': 3,
          },
          serverIsDeleted: true,
        );
        expect(
          serverDeletedVsLocalEdit.outcome,
          SyncResolutionOutcome.conflictRequiresUser,
        );
        expect(serverDeletedVsLocalEdit.conflictingFields, contains('deleted'));

        // Delete-vs-Edit (Local deleted, Server edited) -> conflictRequiresUser
        final localDeleteVsServerEdit = SyncConflictResolver.resolve(
          envelope: SyncCommandEnvelope.forEntity(
            operationId: 'op_cal_del_after_edit',
            uid: ids.uidA,
            sessionGeneration: 1,
            entityType: 'calendar_event',
            entityId: 'ev_team_sync',
            expectedVersion: 1,
            expectedEtag: 'etag_v1',
            basePayload: baseEvent,
            localPayload: const <String, dynamic>{'id': 'ev_team_sync'},
            isDelete: true,
            createdAtMs: 2800,
          ),
          serverPayload: serverAfterDev1,
        );
        expect(
          localDeleteVsServerEdit.outcome,
          SyncResolutionOutcome.conflictRequiresUser,
        );
        expect(localDeleteVsServerEdit.conflictingFields, contains('deleted'));
      },
    );

    test(
      'timeoutAfterCommit & afterAckBeforeLocalUpdate (LifeOsFaultInjector): retries use EXACT same operationId + queryIdempotencyStatus -> duplicateAlreadyConfirmed (1 ledger effect)',
      () async {
        final coordinator = LifeOsSessionCoordinator.isolated();
        final faultInjector = LifeOsFaultInjector();
        final tempDir = Directory.systemTemp.createTempSync(
          'lifeos_w3_timeout_',
        );
        addTearDown(() async {
          faultInjector.reset();
          await coordinator.dispose();
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        await coordinator.bindSession(ids.uidA);
        final genA = coordinator.sessionGeneration;

        var serverBalanceMinor = 1000000;
        var serverCommitCount = 0;
        final confirmedOps = <String, Map<String, dynamic>>{};
        final sentOpIds = <String>[];
        final queriedOpIds = <String>[];

        const opId = 'op_ledger_timeout_once_01';
        final envelope = SyncCommandEnvelope.forEntity(
          operationId: opId,
          uid: ids.uidA,
          sessionGeneration: genA,
          entityType: 'transaction',
          entityId: 'tx_bill_01',
          expectedVersion: 0,
          localPayload: const <String, dynamic>{
            'id': 'tx_bill_01',
            'walletId': 'w_main',
            'amountMinor': 200000,
            'kind': 'expense',
          },
          createdAtMs: 5000,
        );

        final executor = OfflineSyncExecutor(
          sessionCoordinator: coordinator,
          sendCommand: (env) async {
            sentOpIds.add(env.operationId);
            if (!confirmedOps.containsKey(env.operationId)) {
              // Server commits the ledger debit FIRST.
              serverCommitCount += 1;
              serverBalanceMinor -= (env.localPayload['amountMinor'] as num)
                  .toInt();
              confirmedOps[env.operationId] = <String, dynamic>{
                ...env.localPayload,
                'version': 1,
                'lastOperationId': env.operationId,
              };
            }
            // Then response times out before reaching client!
            await faultInjector.checkpoint(LifeOsFaultPoint.timeoutAfterCommit);
            return SyncConflictResolver.resolve(
              envelope: env,
              serverPayload: confirmedOps[env.operationId],
              serverConfirmedOperationIds: confirmedOps.keys.toSet(),
            );
          },
          queryIdempotencyStatus: (queriedOpId) async {
            queriedOpIds.add(queriedOpId);
            final committed = confirmedOps[queriedOpId];
            return SyncIdempotencyStatus(
              operationId: queriedOpId,
              isConfirmed: committed != null,
              serverVersion: committed?['version'] as int?,
              authoritativePayload: committed,
            );
          },
        );

        // Part A: timeoutAfterCommit -> executor automatically queries idempotency
        // with EXACT same operationId -> returns duplicateAlreadyConfirmed!
        faultInjector.armOnce(LifeOsFaultPoint.timeoutAfterCommit);
        var localCommitted = false;
        final timeoutRecovered = await executor.execute(
          envelope,
          onApplyLocalState: (env, res) {
            localCommitted = true;
          },
        );

        expect(
          timeoutRecovered.outcome,
          SyncResolutionOutcome.duplicateAlreadyConfirmed,
        );
        expect(localCommitted, isTrue);
        expect(sentOpIds, equals(<String>[opId]));
        expect(queriedOpIds, equals(<String>[opId]));
        expect(serverCommitCount, 1);
        expect(serverBalanceMinor, 800000);

        // Part B: afterAckBeforeLocalUpdate with OfflineOutboxService -> process crashes
        // after server commit, BEFORE local outbox removal; retry via flushDueWithProtocol
        // queries idempotency with same operationId -> 0 duplicate debit, outbox drained!
        final outbox = OfflineOutboxService(
          vault: NativeSecureVaultBridge.testable(),
          durableStorageDir: tempDir,
        );
        await outbox.setActiveUserId(ids.uidA);
        const crashOpId = 'op_ledger_crash_after_ack_02';
        await outbox.enqueue(
          const OutboxRecord(
            operationId: crashOpId,
            ownerId: 'w3sync_uid_alpha',
            entityType: 'transaction',
            entityId: 'tx_crash_02',
            payload: <String, dynamic>{
              'id': 'tx_crash_02',
              'walletId': 'w_main',
              'amountMinor': 150000,
              'kind': 'expense',
              'expectedVersion': 0,
            },
            baseUpdatedAtEpochMs: 6000,
          ),
        );

        faultInjector.armOnce(LifeOsFaultPoint.afterAckBeforeLocalUpdate);
        var localAppliedCrashCount = 0;
        final firstFlush = await outbox.flushDueWithProtocol(
          userId: ids.uidA,
          syncExecutor: executor,
          sessionCoordinator: coordinator,
          nowOverride: DateTime.utc(2026, 11, 27, 10, 0),
          onApplyLocalState: (env, res) async {
            await faultInjector.checkpoint(
              LifeOsFaultPoint.afterAckBeforeLocalUpdate,
            );
            localAppliedCrashCount += 1;
          },
        );

        // Server debited ONCE (800k -> 650k), but local outbox was NOT removed yet
        // because local update aborted (`transientFailure` awaiting retry).
        expect(serverBalanceMinor, 650000);
        expect(serverCommitCount, 2);
        expect(localAppliedCrashCount, 0);
        expect(firstFlush.pendingCount, 1);

        // Retry after backoff using the EXACT SAME operationId -> attemptCount > 0
        // triggers pre-send idempotency check -> duplicateAlreadyConfirmed!
        final secondFlush = await outbox.flushDueWithProtocol(
          userId: ids.uidA,
          syncExecutor: executor,
          sessionCoordinator: coordinator,
          nowOverride: DateTime.utc(2026, 11, 27, 10, 5),
          onApplyLocalState: (env, res) async {
            expect(env.operationId, crashOpId);
            expect(
              res.outcome,
              SyncResolutionOutcome.duplicateAlreadyConfirmed,
            );
            localAppliedCrashCount += 1;
          },
        );

        expect(secondFlush.pendingCount, 0);
        expect(await outbox.loadEntries(ids.uidA), isEmpty);
        expect(localAppliedCrashCount, 1);
        expect(serverCommitCount, 2);
        expect(serverBalanceMinor, 650000);
        expect(queriedOpIds.where((id) => id == crashOpId).length, 1);

        await outbox.dispose();
      },
    );

    test(
      'Reordered responses & session logout / account switch (LifeOsSessionCoordinator) -> abortedStaleSession, 0 cross-UID writes, no stale version regression',
      () async {
        final coordinator = LifeOsSessionCoordinator.isolated();
        final faultInjector = LifeOsFaultInjector();
        final tempDir = Directory.systemTemp.createTempSync(
          'lifeos_w3_session_',
        );
        addTearDown(() async {
          faultInjector.reset();
          await coordinator.dispose();
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        await coordinator.bindSession(ids.uidA);
        final genA1 = coordinator.sessionGeneration;

        // 1. Mid-flight command for A interrupted by A -> B -> A rapid switch:
        //    Even though final active user is A again, genA1 is stale -> abortedStaleSession!
        final sendGate = DeterministicStepGate();
        final localWritesByUid = <String, List<String>>{};

        final executor = OfflineSyncExecutor(
          sessionCoordinator: coordinator,
          sendCommand: (env) async {
            if (env.operationId == 'op_stale_gate') {
              await sendGate.wait();
              return SyncResolutionResult(
                outcome: SyncResolutionOutcome.applied,
                operationId: env.operationId,
                resourcePath: env.resourcePath,
                policy: env.conflictPolicy,
                resolvedVersion: 2,
              );
            }
            if (env.operationId == 'op_timeout_then_logout') {
              await faultInjector.checkpoint(
                LifeOsFaultPoint.timeoutAfterCommit,
              );
            }
            return SyncResolutionResult(
              outcome: SyncResolutionOutcome.applied,
              operationId: env.operationId,
              resourcePath: env.resourcePath,
              policy: env.conflictPolicy,
            );
          },
          queryIdempotencyStatus: (opId) async {
            return SyncIdempotencyStatus(operationId: opId, isConfirmed: true);
          },
        );

        final envStaleA = SyncCommandEnvelope.forEntity(
          operationId: 'op_stale_gate',
          uid: ids.uidA,
          sessionGeneration: genA1,
          entityType: 'transaction',
          entityId: 'tx_a_1',
          expectedVersion: 1,
          localPayload: const <String, dynamic>{'amountMinor': 50000},
          createdAtMs: 1000,
        );

        final inFlightFuture = executor.execute(
          envStaleA,
          onApplyLocalState: (env, res) {
            localWritesByUid
                .putIfAbsent(coordinator.activeUserId ?? 'none', () => [])
                .add(env.operationId);
          },
        );

        // Yield microtask so sendCommand hits sendGate.wait().
        await Future<void>.value();
        await coordinator.switchAccount(ids.uidB);
        await coordinator.switchAccount(ids.uidA);
        expect(coordinator.activeUserId, ids.uidA);
        expect(coordinator.sessionGeneration, greaterThan(genA1));

        // Release old genA1 response AFTER A -> B -> A.
        sendGate.open();
        final staleRes = await inFlightFuture;
        expect(staleRes.outcome, SyncResolutionOutcome.abortedStaleSession);
        expect(localWritesByUid, isEmpty);

        // 2. Retry after logout MUST immediately abort BEFORE touching sendCommand!
        await coordinator.signOut(offline: true);
        var sendCalledWhileLoggedOut = false;
        final logoutGuardedExecutor = OfflineSyncExecutor(
          sessionCoordinator: coordinator,
          sendCommand: (env) async {
            sendCalledWhileLoggedOut = true;
            return SyncResolutionResult(
              outcome: SyncResolutionOutcome.applied,
              operationId: env.operationId,
              resourcePath: env.resourcePath,
              policy: env.conflictPolicy,
            );
          },
          queryIdempotencyStatus: (opId) async =>
              SyncIdempotencyStatus(operationId: opId, isConfirmed: false),
        );
        final postLogoutRes = await logoutGuardedExecutor.execute(envStaleA);
        expect(
          postLogoutRes.outcome,
          SyncResolutionOutcome.abortedStaleSession,
        );
        expect(sendCalledWhileLoggedOut, isFalse);

        // 3. Reordered network responses for same UID & resource:
        //    op_1 (commits v2) and op_2 (commits v3) arrive back out-of-order:
        //    op_2 (v3) arrives FIRST, op_1 (v2) arrives SECOND.
        //    Local snapshot MUST stay at v3 (never regress to v2!).
        await coordinator.bindSession(ids.uidA);
        final genA2 = coordinator.sessionGeneration;
        final op1Gate = DeterministicStepGate();
        final barrier = DeterministicRaceBarrier(2);
        final localSnapshotVersions = <int>[];

        final reorderExecutor = OfflineSyncExecutor(
          sessionCoordinator: coordinator,
          sendCommand: (env) async {
            await barrier.arrive();
            if (env.operationId == 'op_reordered_1') {
              await op1Gate.wait();
              return SyncResolutionResult(
                outcome: SyncResolutionOutcome.applied,
                operationId: env.operationId,
                resourcePath: env.resourcePath,
                policy: env.conflictPolicy,
                resolvedVersion: 2,
                authoritativePayload: const <String, dynamic>{
                  'version': 2,
                  'title': 'v2',
                },
              );
            }
            return SyncResolutionResult(
              outcome: SyncResolutionOutcome.applied,
              operationId: env.operationId,
              resourcePath: env.resourcePath,
              policy: env.conflictPolicy,
              resolvedVersion: 3,
              authoritativePayload: const <String, dynamic>{
                'version': 3,
                'title': 'v3',
              },
            );
          },
          queryIdempotencyStatus: (opId) async =>
              SyncIdempotencyStatus(operationId: opId, isConfirmed: true),
        );

        final env1 = SyncCommandEnvelope.forEntity(
          operationId: 'op_reordered_1',
          uid: ids.uidA,
          sessionGeneration: genA2,
          entityType: 'note',
          entityId: 'note_shared',
          expectedVersion: 1,
          localPayload: const <String, dynamic>{'title': 'v2'},
          createdAtMs: 1000,
        );
        final env2 = SyncCommandEnvelope.forEntity(
          operationId: 'op_reordered_2',
          uid: ids.uidA,
          sessionGeneration: genA2,
          entityType: 'note',
          entityId: 'note_shared',
          expectedVersion: 2,
          localPayload: const <String, dynamic>{'title': 'v3'},
          createdAtMs: 2000,
        );

        final f1 = reorderExecutor.execute(
          env1,
          onApplyLocalState: (_, res) {
            if (res.resolvedVersion != null) {
              localSnapshotVersions.add(res.resolvedVersion!);
            }
          },
        );
        final f2 = reorderExecutor.execute(
          env2,
          onApplyLocalState: (_, res) {
            if (res.resolvedVersion != null) {
              localSnapshotVersions.add(res.resolvedVersion!);
            }
          },
        );

        final res2 = await f2;
        expect(res2.outcome, SyncResolutionOutcome.applied);
        expect(localSnapshotVersions, equals(<int>[3]));

        // Release delayed op_1 (v2) response -> monotonic guard prevents v2 overwrite!
        op1Gate.open();
        final res1 = await f1;
        expect(res1.outcome, SyncResolutionOutcome.applied);
        expect(localSnapshotVersions, equals(<int>[3]));

        // 4. Outbox flushDueWithProtocol interrupted by account switch to B:
        //    User A's outbox item must NOT be marked synced or leaked to B.
        final outbox = OfflineOutboxService(
          vault: NativeSecureVaultBridge.testable(),
          durableStorageDir: tempDir,
        );
        await outbox.setActiveUserId(ids.uidA);
        await outbox.enqueue(
          OutboxRecord(
            operationId: 'op_outbox_switch_a',
            ownerId: ids.uidA,
            entityType: 'transaction',
            entityId: 'tx_sw_1',
            payload: const <String, dynamic>{'amountMinor': 45000},
            baseUpdatedAtEpochMs: 7000,
          ),
        );

        final outboxGate = DeterministicStepGate();
        final crossSwitchExecutor = OfflineSyncExecutor(
          sessionCoordinator: coordinator,
          sendCommand: (env) async {
            await outboxGate.wait();
            return SyncResolutionResult(
              outcome: SyncResolutionOutcome.applied,
              operationId: env.operationId,
              resourcePath: env.resourcePath,
              policy: env.conflictPolicy,
            );
          },
          queryIdempotencyStatus: (opId) async =>
              SyncIdempotencyStatus(operationId: opId, isConfirmed: false),
        );

        final flushFuture = outbox.flushDueWithProtocol(
          userId: ids.uidA,
          syncExecutor: crossSwitchExecutor,
          sessionCoordinator: coordinator,
          onApplyLocalState: (env, res) {
            localWritesByUid
                .putIfAbsent(coordinator.activeUserId ?? 'none', () => [])
                .add(env.operationId);
          },
        );

        // Allow lease phase to enter sendCommand, then switch session to B.
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        await coordinator.switchAccount(ids.uidB);
        await outbox.setActiveUserId(ids.uidB);
        outboxGate.open();
        await flushFuture;

        expect(localWritesByUid.containsKey(ids.uidB), isFalse);
        expect(await outbox.loadEntries(ids.uidB), isEmpty);

        // Switch back to A -> A's pending outbox entry is preserved!
        await outbox.setActiveUserId(ids.uidA);
        final aEntries = await outbox.loadEntries(ids.uidA);
        expect(aEntries.map((e) => e.operationId), <String>[
          'op_outbox_switch_a',
        ]);

        await outbox.dispose();
      },
    );

    test(
      'serverAuthoritativeFamily & permissionRevoked: removed member or downgraded role cannot overwrite server roles from stale outbox',
      () async {
        final coordinator = LifeOsSessionCoordinator.isolated();
        final faultInjector = LifeOsFaultInjector();
        addTearDown(() async {
          faultInjector.reset();
          await coordinator.dispose();
        });

        await coordinator.bindSession(ids.uidB);
        final genB = coordinator.sessionGeneration;

        const baseMembership = <String, dynamic>{
          'familyId': 'w3sync_fam_primary',
          'uid': 'w3sync_uid_beta',
          'role': 'admin',
          'status': 'active',
          'version': 2,
        };

        // Case A: Server removed member's role / marked removed (version 3).
        const serverAfterRemoval = <String, dynamic>{
          'familyId': 'w3sync_fam_primary',
          'uid': 'w3sync_uid_beta',
          'role': null,
          'status': 'removed',
          'removed': true,
          'version': 3,
        };

        final staleAdminEnvelope = SyncCommandEnvelope.forEntity(
          operationId: 'op_fam_stale_admin',
          uid: ids.uidB,
          sessionGeneration: genB,
          entityType: 'family_member',
          entityId: ids.uidB,
          expectedVersion: 2,
          basePayload: baseMembership,
          localPayload: const <String, dynamic>{
            'familyId': 'w3sync_fam_primary',
            'uid': 'w3sync_uid_beta',
            'role': 'admin',
            'status': 'active',
          },
          createdAtMs: 90000,
        );

        final removedRes = SyncConflictResolver.resolve(
          envelope: staleAdminEnvelope,
          serverPayload: serverAfterRemoval,
        );
        expect(
          removedRes.outcome,
          SyncResolutionOutcome.rejectedServerAuthoritative,
        );
        expect(removedRes.authoritativePayload?['status'], 'removed');
        expect(removedRes.authoritativePayload?['role'], isNull);

        // Case B: Server downgraded role (`admin` -> `member`), client tries to
        // overwrite role from stale outbox (`expectedVersion: 2` vs `3`).
        final downgradedRes = SyncConflictResolver.resolve(
          envelope: staleAdminEnvelope,
          serverPayload: const <String, dynamic>{
            'familyId': 'w3sync_fam_primary',
            'uid': 'w3sync_uid_beta',
            'role': 'member',
            'status': 'active',
            'version': 3,
          },
        );
        expect(
          downgradedRes.outcome,
          SyncResolutionOutcome.rejectedServerAuthoritative,
        );
        expect(downgradedRes.authoritativePayload?['role'], 'member');

        // Case C: Backend rejects with LifeOsFaultPoint.permissionRevoked ->
        // OfflineSyncExecutor converts to rejectedServerAuthoritative and never applies locally.
        faultInjector.armOnce(LifeOsFaultPoint.permissionRevoked);
        var appliedLocally = false;
        var reconciledRejection = false;

        final executor = OfflineSyncExecutor(
          sessionCoordinator: coordinator,
          sendCommand: (env) async {
            await faultInjector.checkpoint(LifeOsFaultPoint.permissionRevoked);
            return SyncResolutionResult(
              outcome: SyncResolutionOutcome.applied,
              operationId: env.operationId,
              resourcePath: env.resourcePath,
              policy: env.conflictPolicy,
            );
          },
          queryIdempotencyStatus: (opId) async =>
              SyncIdempotencyStatus(operationId: opId, isConfirmed: false),
        );

        final faultRes = await executor.execute(
          staleAdminEnvelope,
          onApplyLocalState: (_, _) => appliedLocally = true,
          onReconcileResult: (_, res) {
            reconciledRejection =
                res.outcome ==
                SyncResolutionOutcome.rejectedServerAuthoritative;
          },
        );

        expect(
          faultRes.outcome,
          SyncResolutionOutcome.rejectedServerAuthoritative,
        );
        expect(appliedLocally, isFalse);
        expect(reconciledRejection, isTrue);
      },
    );

    test(
      'lastWriteWins: deterministic timestamp & tie-breaker, and NEVER overwrites deleted tombstone',
      () {
        // Newer local wins
        final newerWins = SyncConflictResolver.resolve(
          envelope: SyncCommandEnvelope.forEntity(
            operationId: 'op_pref_newer',
            uid: ids.uidA,
            sessionGeneration: 1,
            entityType: 'daily_preferences',
            entityId: 'theme_mode',
            localPayload: const <String, dynamic>{'theme': 'dark'},
            createdAtMs: 3000,
          ),
          serverPayload: const <String, dynamic>{
            'theme': 'light',
            'updatedAtMs': 2000,
            'lastOperationId': 'op_pref_old',
          },
        );
        expect(newerWins.outcome, SyncResolutionOutcome.applied);

        // Older local loses
        final olderLoses = SyncConflictResolver.resolve(
          envelope: SyncCommandEnvelope.forEntity(
            operationId: 'op_pref_older',
            uid: ids.uidA,
            sessionGeneration: 1,
            entityType: 'daily_preferences',
            entityId: 'theme_mode',
            localPayload: const <String, dynamic>{'theme': 'dark'},
            createdAtMs: 1000,
          ),
          serverPayload: const <String, dynamic>{
            'theme': 'light',
            'updatedAtMs': 2000,
            'lastOperationId': 'op_pref_newer',
          },
        );
        expect(
          olderLoses.outcome,
          SyncResolutionOutcome.rejectedServerAuthoritative,
        );

        // Equal timestamp deterministic tie-breaker (`op_b` > `op_a`)
        final tieBOverA = SyncConflictResolver.resolve(
          envelope: SyncCommandEnvelope.forEntity(
            operationId: 'op_b',
            uid: ids.uidA,
            sessionGeneration: 1,
            entityType: 'note',
            entityId: 'n1',
            localPayload: const <String, dynamic>{'text': 'from B'},
            createdAtMs: 5000,
          ),
          serverPayload: const <String, dynamic>{
            'text': 'from A',
            'updatedAtMs': 5000,
            'lastOperationId': 'op_a',
          },
        );
        expect(tieBOverA.outcome, SyncResolutionOutcome.applied);

        final tieAUnderB = SyncConflictResolver.resolve(
          envelope: SyncCommandEnvelope.forEntity(
            operationId: 'op_a',
            uid: ids.uidA,
            sessionGeneration: 1,
            entityType: 'note',
            entityId: 'n1',
            localPayload: const <String, dynamic>{'text': 'from A'},
            createdAtMs: 5000,
          ),
          serverPayload: const <String, dynamic>{
            'text': 'from B',
            'updatedAtMs': 5000,
            'lastOperationId': 'op_b',
          },
        );
        expect(
          tieAUnderB.outcome,
          SyncResolutionOutcome.rejectedServerAuthoritative,
        );

        // Tombstone protection: even with higher timestamp (99999 > 1000),
        // LWW MUST NEVER overwrite/resurrect a deleted tombstone!
        final tombstoneProtected = SyncConflictResolver.resolve(
          envelope: SyncCommandEnvelope.forEntity(
            operationId: 'op_lww_resurrect',
            uid: ids.uidA,
            sessionGeneration: 1,
            entityType: 'note',
            entityId: 'n_deleted',
            localPayload: const <String, dynamic>{'text': 'Zombie note'},
            createdAtMs: 99999,
          ),
          serverPayload: const <String, dynamic>{
            'deleted': true,
            'tombstone': true,
            'updatedAtMs': 1000,
          },
          serverIsDeleted: true,
        );
        expect(
          tombstoneProtected.outcome,
          SyncResolutionOutcome.rejectedServerAuthoritative,
        );
        expect(tombstoneProtected.reasonCode, 'TOMBSTONE_PROTECTION');
      },
    );

    test(
      'Edge cases: logout during queryIdempotencyStatus after timeout, walletId drift without version, partial calendarEtag patch, and SyncCommandEnvelope JSON roundtrip',
      () async {
        final coordinator = LifeOsSessionCoordinator.isolated();
        final faultInjector = LifeOsFaultInjector();
        addTearDown(() async {
          faultInjector.reset();
          await coordinator.dispose();
        });

        await coordinator.bindSession(ids.uidA);
        final genA = coordinator.sessionGeneration;

        // 1. Timeout occurs, then user logs out WHILE queryIdempotencyStatus is awaiting ->
        //    must return abortedStaleSession and never invoke onApplyLocalState!
        final idempGate = DeterministicStepGate();
        var localUpdateCalled = false;
        faultInjector.armOnce(LifeOsFaultPoint.timeoutAfterCommit);

        final executor = OfflineSyncExecutor(
          sessionCoordinator: coordinator,
          sendCommand: (env) async {
            await faultInjector.checkpoint(LifeOsFaultPoint.timeoutAfterCommit);
            return SyncResolutionResult(
              outcome: SyncResolutionOutcome.applied,
              operationId: env.operationId,
              resourcePath: env.resourcePath,
              policy: env.conflictPolicy,
            );
          },
          queryIdempotencyStatus: (opId) async {
            await idempGate.wait();
            return SyncIdempotencyStatus(operationId: opId, isConfirmed: true);
          },
        );

        final env = SyncCommandEnvelope.forEntity(
          operationId: 'op_timeout_logout_race',
          uid: ids.uidA,
          sessionGeneration: genA,
          entityType: 'transaction',
          entityId: 'tx_race_1',
          expectedVersion: 1,
          localPayload: const <String, dynamic>{
            'walletId': 'w1',
            'amountMinor': 50000,
          },
          basePayload: const <String, dynamic>{
            'walletId': 'w1',
            'amountMinor': 40000,
          },
          createdAtMs: 8000,
        );

        final future = executor.execute(
          env,
          onApplyLocalState: (_, _) => localUpdateCalled = true,
        );

        // Allow sendCommand -> TimeoutException -> queryIdempotencyStatus to pause.
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        await coordinator.signOut(offline: true);
        idempGate.open();

        final res = await future;
        expect(res.outcome, SyncResolutionOutcome.abortedStaleSession);
        expect(localUpdateCalled, isFalse);

        // 2. WalletId drift on server without version bump -> conflictRequiresUser
        final walletDriftRes = SyncConflictResolver.resolve(
          envelope: env,
          serverPayload: const <String, dynamic>{
            'walletId': 'w2_changed',
            'amountMinor': 40000,
          },
        );
        expect(
          walletDriftRes.outcome,
          SyncResolutionOutcome.conflictRequiresUser,
        );
        expect(walletDriftRes.conflictingFields, contains('walletId'));

        // 3. Partial calendarEtag patch (`localPayload` only carries changed key)
        final partialMerge = SyncConflictResolver.resolve(
          envelope: SyncCommandEnvelope.forEntity(
            operationId: 'op_cal_partial',
            uid: ids.uidA,
            sessionGeneration: genA,
            entityType: 'calendar_event',
            entityId: 'ev_partial',
            expectedEtag: 'e1',
            basePayload: const <String, dynamic>{
              'title': 'Gốc',
              'location': 'P1',
              'etag': 'e1',
            },
            localPayload: const <String, dynamic>{'location': 'P2'},
            createdAtMs: 9000,
          ),
          serverPayload: const <String, dynamic>{
            'title': 'Server Đổi',
            'location': 'P1',
            'etag': 'e2',
          },
        );
        expect(
          partialMerge.outcome,
          SyncResolutionOutcome.mergedNonOverlapping,
        );
        expect(partialMerge.mergedPayload?['title'], 'Server Đổi');
        expect(partialMerge.mergedPayload?['location'], 'P2');

        // 4. Envelope JSON roundtrip + OutboxRecord conversion
        final decoded = SyncCommandEnvelope.fromJson(env.toJson());
        expect(decoded, equals(env));
        final outboxEnv = const OutboxRecord(
          operationId: 'op_out_1',
          ownerId: 'w3sync_uid_alpha',
          entityType: 'transaction',
          entityId: 'tx_1',
          payload: <String, dynamic>{
            'amountMinor': 123000,
            'expectedVersion': 4,
          },
          baseUpdatedAtEpochMs: 9500,
        ).toSyncCommandEnvelope(sessionGeneration: 7);
        expect(outboxEnv.conflictPolicy, OutboxConflictPolicy.idempotentLedger);
        expect(outboxEnv.expectedVersion, 4);
        expect(outboxEnv.sessionGeneration, 7);
        expect(outboxEnv.resourcePath, 'transaction/tx_1');
      },
    );
  });
}
