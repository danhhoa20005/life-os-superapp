import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:life_os/app/app.dart';
import 'package:life_os/core/di/dependency_injection.dart';
import 'package:life_os/core/error/app_exception.dart';
import 'package:life_os/core/offline/offline_outbox_service.dart';
import 'package:life_os/core/services/android_notification_bridge.dart';
import 'package:life_os/core/services/fcm_banking_messaging_service.dart';
import 'package:life_os/core/services/file_storage_service.dart';
import 'package:life_os/core/services/native_alarm_scheduler_bridge.dart';
import 'package:life_os/core/services/native_device_calendar_bridge.dart';
import 'package:life_os/core/services/native_secure_vault_bridge.dart';
import 'package:life_os/core/services/personal_alarm_service.dart';
import 'package:life_os/core/utils/user_behavior_prefs.dart';
import 'package:life_os/features/financial_ai/data/inference/fasttext_classifier.dart';
import 'package:life_os/features/notifications/data/repositories/notifications_repository_impl.dart';
import 'package:life_os/features/notifications/domain/entities/notification_entities.dart';
import 'package:life_os/features/notifications/presentation/bloc/notification_ingestion_bloc.dart';
import 'package:life_os/features/notifications/presentation/pages/notifications_privacy_page.dart';
import 'package:life_os/features/transactions/data/datasources/transaction_remote_datasource.dart';
import 'package:life_os/features/transactions/domain/entities/financial_aggregation_engine.dart';
import 'package:life_os/features/transactions/domain/entities/transaction_entities.dart';
import 'package:life_os/features/transactions/presentation/pages/finance_page.dart';

class _NoOpCalendarDriver implements DeviceCalendarDriver {
  const _NoOpCalendarDriver();

  @override
  bool get isSupportedPlatform => false;

  @override
  Future<bool> hasPermission() async => false;

  @override
  Future<bool> requestPermission() async => false;

  @override
  Future<List<DeviceCalendarInfo>> listCalendars() async => const [];

  @override
  Future<List<DeviceCalendarEventItem>> listEvents({
    required DateTime windowStart,
    required DateTime windowEnd,
  }) async => const [];

  @override
  Future<int?> upsertEvent({
    int? deviceEventId,
    int? deviceCalendarId,
    required String title,
    String? description,
    String? location,
    required DateTime startsAt,
    required DateTime endsAt,
    bool isAllDay = false,
    String timeZone = 'Asia/Ho_Chi_Minh',
    String? rrule,
    int reminderMinutesBefore = 15,
  }) async => null;

  @override
  Future<bool> deleteEvent(int deviceEventId) async => false;
}

class _TestFcmDriver implements FcmPlatformDriver {
  String currentToken = 'fcm_tok_v3274_a';
  bool permissionGranted = true;
  bool unregisteredCalled = false;
  IncomingBankingPushPayload? coldStartMessage;

  final StreamController<String> registeredCtrl =
      StreamController<String>.broadcast();
  final StreamController<IncomingBankingPushPayload> foregroundCtrl =
      StreamController<IncomingBankingPushPayload>.broadcast();
  final StreamController<IncomingBankingPushPayload> openedAppCtrl =
      StreamController<IncomingBankingPushPayload>.broadcast();

  @override
  Future<bool> requestPushPermission() async => permissionGranted;

  @override
  Future<void> registerDevice() async {
    registeredCtrl.add(currentToken);
  }

  @override
  Future<void> unregisterDevice() async {
    unregisteredCalled = true;
  }

  @override
  Stream<String> get onRegistered => registeredCtrl.stream;

  @override
  Stream<IncomingBankingPushPayload> get onForegroundMessage =>
      foregroundCtrl.stream;

  @override
  Stream<IncomingBankingPushPayload> get onMessageOpenedApp =>
      openedAppCtrl.stream;

  @override
  Future<IncomingBankingPushPayload?> getInitialTerminatedMessage() async {
    final msg = coldStartMessage;
    coldStartMessage = null;
    return msg;
  }

  Future<void> dispose() async {
    await registeredCtrl.close();
    await foregroundCtrl.close();
    await openedAppCtrl.close();
  }
}

class _TrackedTx {
  final String id;
  final String walletId;
  final String? targetWalletId;
  final TransactionKind kind;
  final String direction;
  final int amountMinor;
  bool reversed = false;
  int refundedMinor = 0;

  _TrackedTx({
    required this.id,
    required this.walletId,
    this.targetWalletId,
    required this.kind,
    required this.direction,
    required this.amountMinor,
  });
}

void main() {
  setUp(() async {
    await UserBehaviorPrefs.resetForTest();
    NativeDeviceCalendarBridge.setDriverOverride(const _NoOpCalendarDriver());
    PersonalAlarmStore.instance.resetScopingForTest();
    NativeAlarmSchedulerBridge.instance.resetDebugCounters();
    await NativeAlarmSchedulerBridge.instance.clearAllAlarms();
    await NativeSecureVaultBridge.instance.clearAllSecrets();
  });

  tearDown(() async {
    NativeDeviceCalendarBridge.setDriverOverride(null);
    PersonalAlarmStore.instance.resetScopingForTest();
    await NativeAlarmSchedulerBridge.instance.clearAllAlarms();
    await sl.reset();
  });

  group('SEC-06 Property-Based Ledger Invariant (10,000 Ops)', () {
    test(
      '10,000 seeded random operations across 5 wallets preserve exact VND integer conservation with zero phantom money',
      () async {
        final db = FakeFirebaseFirestore();
        final ds = TransactionRemoteDataSource(db);
        const uid = 'u_sec06_prop';
        final rng = Random(20261127);

        final walletIds = <String>['w_0', 'w_1', 'w_2', 'w_3', 'w_4'];
        final expectedBalances = <String, int>{
          'w_0': 5000000,
          'w_1': 12000000,
          'w_2': 3000000,
          'w_3': 8500000,
          'w_4': 1500000,
        };
        var expectedNetExternalFlow = expectedBalances.values.fold<int>(
          0,
          (a, b) => a + b,
        );

        for (final wid in walletIds) {
          await db
              .collection('users')
              .doc(uid)
              .collection('wallets')
              .doc(wid)
              .set({
                'id': wid,
                'ownerId': uid,
                'name': 'Ví $wid',
                'type': wid == 'w_0' ? 'cash' : 'bank',
                'balanceMinor': expectedBalances[wid],
                'isEstimatedBalance': true,
              });
        }

        final eligibleTxs = <_TrackedTx>[];
        final baseTime = DateTime(2026, 11, 1, 8, 0);
        var transferCount = 0;
        var reversalCount = 0;
        var partialRefundCount = 0;
        var rejectedCount = 0;

        for (var step = 0; step < 10000; step++) {
          final opRoll = rng.nextInt(100);
          final opId = 'prop_op_$step';
          final occurredAt = baseTime.add(Duration(minutes: step));

          if (opRoll < 28) {
            // Income
            final w = walletIds[rng.nextInt(walletIds.length)];
            final amt = (rng.nextInt(200) + 1) * 1000;
            await ds.createTransaction(
              operationId: opId,
              userId: uid,
              walletId: w,
              categoryName: 'Thu nhập',
              kind: TransactionKind.income,
              amountMinor: amt,
              merchant: 'Thu $step',
              occurredAt: occurredAt,
            );
            expectedBalances[w] = expectedBalances[w]! + amt;
            expectedNetExternalFlow += amt;
            eligibleTxs.add(
              _TrackedTx(
                id: opId,
                walletId: w,
                kind: TransactionKind.income,
                direction: 'credit',
                amountMinor: amt,
              ),
            );
          } else if (opRoll < 56) {
            // Expense
            final w = walletIds[rng.nextInt(walletIds.length)];
            final amt = (rng.nextInt(150) + 1) * 1000;
            await ds.createTransaction(
              operationId: opId,
              userId: uid,
              walletId: w,
              categoryName: 'Ăn uống',
              kind: TransactionKind.expense,
              amountMinor: amt,
              merchant: 'Chi $step',
              occurredAt: occurredAt,
            );
            expectedBalances[w] = expectedBalances[w]! - amt;
            expectedNetExternalFlow -= amt;
            eligibleTxs.add(
              _TrackedTx(
                id: opId,
                walletId: w,
                kind: TransactionKind.expense,
                direction: 'debit',
                amountMinor: amt,
              ),
            );
          } else if (opRoll < 74) {
            // Internal transfer A -> B (must conserve exact sum, delta sum == 0)
            final srcIdx = rng.nextInt(walletIds.length);
            var dstIdx = rng.nextInt(walletIds.length);
            if (dstIdx == srcIdx) {
              dstIdx = (srcIdx + 1) % walletIds.length;
            }
            final src = walletIds[srcIdx];
            final dst = walletIds[dstIdx];
            final amt = (rng.nextInt(100) + 1) * 1000;

            final srcBefore = expectedBalances[src]!;
            final dstBefore = expectedBalances[dst]!;
            await ds.createTransaction(
              operationId: opId,
              userId: uid,
              walletId: src,
              targetWalletId: dst,
              categoryName: 'Chuyển nội bộ',
              kind: TransactionKind.transfer,
              amountMinor: amt,
              merchant: 'Chuyển $src -> $dst',
              occurredAt: occurredAt,
            );
            expectedBalances[src] = srcBefore - amt;
            expectedBalances[dst] = dstBefore + amt;
            final deltaSum =
                (expectedBalances[src]! - srcBefore) +
                (expectedBalances[dst]! - dstBefore);
            expect(deltaSum, 0);
            transferCount++;
            eligibleTxs.add(
              _TrackedTx(
                id: opId,
                walletId: src,
                targetWalletId: dst,
                kind: TransactionKind.transfer,
                direction: 'debit',
                amountMinor: amt,
              ),
            );
          } else if (opRoll < 80) {
            // Self-transfer rejection
            final w = walletIds[rng.nextInt(walletIds.length)];
            final amt = (rng.nextInt(50) + 1) * 1000;
            await expectLater(
              ds.createTransaction(
                operationId: opId,
                userId: uid,
                walletId: w,
                targetWalletId: w,
                categoryName: 'Chuyển nội bộ',
                kind: TransactionKind.transfer,
                amountMinor: amt,
                merchant: 'Tự chuyển',
                occurredAt: occurredAt,
              ),
              throwsA(
                isA<AppException>().having(
                  (e) => e.code,
                  'code',
                  'VALIDATION_FAILURE',
                ),
              ),
            );
            rejectedCount++;
          } else if (opRoll < 86) {
            // Negative / zero rejection
            final w = walletIds[rng.nextInt(walletIds.length)];
            final badAmt = rng.nextBool() ? 0 : -(rng.nextInt(50000) + 1);
            await expectLater(
              ds.createTransaction(
                operationId: opId,
                userId: uid,
                walletId: w,
                categoryName: 'Thu nhập',
                kind: rng.nextBool()
                    ? TransactionKind.income
                    : TransactionKind.expense,
                amountMinor: badAmt,
                merchant: 'Số âm/0',
                occurredAt: occurredAt,
              ),
              throwsA(
                isA<AppException>().having(
                  (e) => e.code,
                  'code',
                  'VALIDATION_FAILURE',
                ),
              ),
            );
            rejectedCount++;
          } else if (opRoll < 93 && eligibleTxs.isNotEmpty) {
            // Full reversal of an eligible unreversed tx without partial refunds
            final idx = rng.nextInt(eligibleTxs.length);
            final target = eligibleTxs[idx];
            if (!target.reversed && target.refundedMinor == 0) {
              await ds.reverseTransaction(
                userId: uid,
                transactionId: target.id,
                reason: 'Property reversal $step',
              );
              target.reversed = true;
              if (target.kind == TransactionKind.transfer) {
                expectedBalances[target.walletId] =
                    expectedBalances[target.walletId]! + target.amountMinor;
                expectedBalances[target.targetWalletId!] =
                    expectedBalances[target.targetWalletId!]! -
                    target.amountMinor;
              } else {
                final revDelta = target.direction == 'credit'
                    ? -target.amountMinor
                    : target.amountMinor;
                expectedBalances[target.walletId] =
                    expectedBalances[target.walletId]! + revDelta;
                expectedNetExternalFlow += revDelta;
              }
              reversalCount++;
            } else if (!target.reversed && target.refundedMinor > 0) {
              // Expect conflict when reversing a partially-refunded tx
              await expectLater(
                ds.reverseTransaction(
                  userId: uid,
                  transactionId: target.id,
                  reason: 'Invalid full reversal after refund $step',
                ),
                throwsA(isA<AppException>()),
              );
              rejectedCount++;
            } else {
              // FIX-007: Reversing an already-reversed tx is idempotent and leaves balances unchanged
              final idemRev = await ds.reverseTransaction(
                userId: uid,
                transactionId: target.id,
                reason: 'Idempotent duplicate reversal $step',
              );
              expect(
                idemRev.entity.id,
                anyOf('rev_${target.id}', 'adj_rev_${target.id}'),
              );
              rejectedCount++;
            }
          } else if (eligibleTxs.isNotEmpty) {
            // Partial refund (both valid within cap and deliberately exceeding cap)
            final idx = rng.nextInt(eligibleTxs.length);
            final target = eligibleTxs[idx];
            if (!target.reversed &&
                target.kind != TransactionKind.transfer &&
                target.kind != TransactionKind.creditCardPayment) {
              final remaining = target.amountMinor - target.refundedMinor;
              if (remaining > 0 && rng.nextInt(4) != 0) {
                final refundAmt = remaining == 1
                    ? 1
                    : (1 + rng.nextInt(remaining));
                await ds.createPartialRefundAdjustment(
                  userId: uid,
                  originalTransactionId: target.id,
                  refundAmountMinor: refundAmt,
                  reason: 'Partial refund $step',
                  operationId: opId,
                );
                target.refundedMinor += refundAmt;
                final refundDelta = target.direction == 'debit'
                    ? refundAmt
                    : -refundAmt;
                expectedBalances[target.walletId] =
                    expectedBalances[target.walletId]! + refundDelta;
                expectedNetExternalFlow += refundDelta;
                partialRefundCount++;
              } else {
                // Over-cap refund MUST fail without altering wallet balance!
                final overCapAmt = remaining + 1 + rng.nextInt(5000);
                await expectLater(
                  ds.createPartialRefundAdjustment(
                    userId: uid,
                    originalTransactionId: target.id,
                    refundAmountMinor: overCapAmt,
                    reason: 'Over-cap refund $step',
                    operationId: opId,
                  ),
                  throwsA(
                    isA<AppException>().having(
                      (e) => e.code,
                      'code',
                      'VALIDATION_FAILURE',
                    ),
                  ),
                );
                rejectedCount++;
              }
            }
          }

          // Periodic checkpoint invariant check every 2,000 steps
          if ((step + 1) % 2000 == 0) {
            var walletSum = 0;
            for (final wid in walletIds) {
              final wSnap = await db
                  .collection('users')
                  .doc(uid)
                  .collection('wallets')
                  .doc(wid)
                  .get();
              final bal = (wSnap.data()!['balanceMinor'] as num).toInt();
              expect(bal, expectedBalances[wid], reason: 'step=$step wid=$wid');
              walletSum += bal;
            }
            expect(
              walletSum,
              expectedNetExternalFlow,
              reason: 'Conservation violated at step $step',
            );
          }
        }

        // Final exact verification after all 10,000 operations
        var finalSum = 0;
        for (final wid in walletIds) {
          final wSnap = await db
              .collection('users')
              .doc(uid)
              .collection('wallets')
              .doc(wid)
              .get();
          final bal = (wSnap.data()!['balanceMinor'] as num).toInt();
          expect(bal, expectedBalances[wid]);
          finalSum += bal;
        }
        expect(finalSum, expectedNetExternalFlow);
        expect(transferCount, greaterThan(500));
        expect(reversalCount, greaterThan(100));
        expect(partialRefundCount, greaterThan(100));
        expect(rejectedCount, greaterThan(500));
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  });

  group('FIN-01: Immutable Verified Bank Reversal & Partial Refunds', () {
    test(
      'Reversing server-verified bankWebhook tx creates idempotent adj_rev_<id> without mutating original doc, and partial refunds enforce cap & idempotency',
      () async {
        final db = FakeFirebaseFirestore();
        final ds = TransactionRemoteDataSource(db);
        const uid = 'u_fin01';
        const origId = 'tx_sepay_webhook_1';

        await db
            .collection('users')
            .doc(uid)
            .collection('wallets')
            .doc('w_vcb')
            .set({
              'id': 'w_vcb',
              'ownerId': uid,
              'name': 'Vietcombank',
              'type': 'bank',
              'balanceMinor': 9500000,
              'isEstimatedBalance': false,
            });

        final origPayload = <String, dynamic>{
          'id': origId,
          'ownerId': uid,
          'walletId': 'w_vcb',
          'walletName': 'Vietcombank',
          'categoryName': 'Mua sắm',
          'kind': 'expense',
          'direction': 'debit',
          'amountMinor': 500000,
          'currencyCode': 'VND',
          'merchant': 'ShopeePay SePay',
          'occurredAt': Timestamp.fromDate(DateTime(2026, 11, 27, 9, 30)),
          'monthKey': '2026-11',
          'sourceKind': 'bankWebhook',
          'sourceProvider': 'sepay',
          'verification': 'verified',
          'verificationStatus': 'VERIFIED',
          'externalTransactionId': '998877',
          'referenceCode': 'FT2611270099',
          'observedBalanceMinor': 9500000,
          'ledgerApplied': true,
          'crossSourceFingerprint': 'fp_fin01_1',
        };
        final origRef = db
            .collection('users')
            .doc(uid)
            .collection('transactions')
            .doc(origId);
        await origRef.set(origPayload);

        // Reverse twice -> idempotent adj_rev_<id>
        final rev1 = await ds.reverseTransaction(
          userId: uid,
          transactionId: origId,
          reason: 'Hoàn tiền đơn hàng',
        );
        final rev2 = await ds.reverseTransaction(
          userId: uid,
          transactionId: origId,
          reason: 'Hoàn tiền đơn hàng (retry)',
        );

        expect(rev1.entity.id, 'adj_rev_$origId');
        expect(rev2.entity.id, 'adj_rev_$origId');
        expect(rev1.entity.kind, TransactionKind.reversal);
        expect(rev1.entity.sourceKind, TransactionSourceKind.manual);
        expect(rev1.entity.verification, TransactionVerification.userConfirmed);
        expect(rev1.entity.reversalOfId, origId);
        expect(rev1.entity.direction, 'credit');
        expect(rev1.entity.amountMinor, 500000);

        // Original verified bank doc MUST remain 100% untouched!
        final origAfter = (await origRef.get()).data()!;
        expect(origAfter, equals(origPayload));

        // Compensating adjustment doc MUST NOT write client-blocked fields
        final adjDoc =
            (await db
                    .collection('users')
                    .doc(uid)
                    .collection('transactions')
                    .doc('adj_rev_$origId')
                    .get())
                .data()!;
        expect(adjDoc.containsKey('ledgerApplied'), isFalse);
        expect(adjDoc.containsKey('observedBalanceMinor'), isFalse);
        expect(adjDoc.containsKey('externalTransactionId'), isFalse);

        // Wallet updated exactly once + ledger_audits verified
        final walletAfter =
            (await db
                    .collection('users')
                    .doc(uid)
                    .collection('wallets')
                    .doc('w_vcb')
                    .get())
                .data()!;
        expect(walletAfter['balanceMinor'], 10000000);
        expect(walletAfter['lastAuditId'], 'aud_adj_rev_$origId');
        final auditDoc =
            (await db
                    .collection('users')
                    .doc(uid)
                    .collection('ledger_audits')
                    .doc('aud_adj_rev_$origId')
                    .get())
                .data()!;
        expect(auditDoc['txId'], 'adj_rev_$origId');
        expect(auditDoc['walletId'], 'w_vcb');
        expect(auditDoc['previousBalanceMinor'], 9500000);
        expect(auditDoc['deltaMinor'], 500000);
        expect(auditDoc['newBalanceMinor'], 10000000);

        // FinancialAggregationEngine pairs orig + adj_rev_ cleanly
        final allTxs = (await ds.fetchAllTransactionsPaginated(
          userId: uid,
        )).map((m) => m.entity).toList();
        final agg = FinancialAggregationEngine.aggregate(allTxs);
        expect(agg.grossExpenseMinor, 0);
        expect(agg.reversedCount, 1);

        // Partial refunds on another verified bankApi transaction (1,000,000 VND)
        const origExpId = 'tx_sepay_api_exp';
        final origExpPayload = <String, dynamic>{
          'id': origExpId,
          'ownerId': uid,
          'walletId': 'w_vcb',
          'walletName': 'Vietcombank',
          'categoryName': 'Mua sắm',
          'kind': 'expense',
          'direction': 'debit',
          'amountMinor': 1000000,
          'currencyCode': 'VND',
          'merchant': 'Lazada SePay',
          'occurredAt': Timestamp.fromDate(DateTime(2026, 11, 27, 10, 0)),
          'monthKey': '2026-11',
          'sourceKind': 'bankApi',
          'verification': 'verified',
          'verificationStatus': 'VERIFIED',
          'ledgerApplied': true,
          'crossSourceFingerprint': 'fp_fin01_2',
        };
        final origExpRef = db
            .collection('users')
            .doc(uid)
            .collection('transactions')
            .doc(origExpId);
        await origExpRef.set(origExpPayload);

        // Reject <= 0 refund
        await expectLater(
          ds.createPartialRefundAdjustment(
            userId: uid,
            originalTransactionId: origExpId,
            refundAmountMinor: 0,
            reason: 'Zero invalid',
            operationId: 'op_zero',
          ),
          throwsA(
            isA<AppException>().having(
              (e) => e.code,
              'code',
              'VALIDATION_FAILURE',
            ),
          ),
        );

        // Refund 1: 400k called twice -> idempotent
        final ref1a = await ds.createPartialRefundAdjustment(
          userId: uid,
          originalTransactionId: origExpId,
          refundAmountMinor: 400000,
          reason: 'Hoàn áo bị lỗi',
          operationId: 'op1',
        );
        final ref1b = await ds.createPartialRefundAdjustment(
          userId: uid,
          originalTransactionId: origExpId,
          refundAmountMinor: 400000,
          reason: 'Hoàn áo bị lỗi (retry)',
          operationId: 'op1',
        );
        expect(ref1a.entity.id, 'refund_${origExpId}_op1');
        expect(ref1b.entity.id, 'refund_${origExpId}_op1');
        expect(ref1a.entity.isRefund, isTrue);

        // Refund 2: 600k (total 1,000,000 == orig.amountMinor) succeeds
        final ref2 = await ds.createPartialRefundAdjustment(
          userId: uid,
          originalTransactionId: origExpId,
          refundAmountMinor: 600000,
          reason: 'Hoàn phần còn lại',
          operationId: 'op2',
        );
        expect(ref2.entity.id, 'refund_${origExpId}_op2');

        // Refund 3: 1 VND exceeds orig.amountMinor -> rejected!
        await expectLater(
          ds.createPartialRefundAdjustment(
            userId: uid,
            originalTransactionId: origExpId,
            refundAmountMinor: 1,
            reason: 'Vượt hạn mức',
            operationId: 'op3',
          ),
          throwsA(
            isA<AppException>().having(
              (e) => e.code,
              'code',
              'VALIDATION_FAILURE',
            ),
          ),
        );

        expect(
          (await db
                  .collection('users')
                  .doc(uid)
                  .collection('wallets')
                  .doc('w_vcb')
                  .get())
              .data()!['balanceMinor'],
          11000000,
        );
        expect((await origExpRef.get()).data(), equals(origExpPayload));
      },
    );

    testWidgets(
      'FinancePage shows bank-verified adjustment wording & confirmation dialog without mutating original doc',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final db = FakeFirebaseFirestore();
        const uid = 'u_fin01_ui';
        final now = DateTime.now();
        final monthKey =
            '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}';

        await db.collection('users').doc(uid).set({
          'id': uid,
          'email': 'fin01@lifeos.vn',
          'fullName': 'Minh Đức',
          'onboardingCompleted': true,
        });
        await db
            .collection('users')
            .doc(uid)
            .collection('wallets')
            .doc('wallet_vcb')
            .set({
              'id': 'wallet_vcb',
              'ownerId': uid,
              'name': 'Vietcombank',
              'type': 'bank',
              'balanceMinor': 5000000,
              'isEstimatedBalance': false,
            });
        await db
            .collection('users')
            .doc(uid)
            .collection('transactions')
            .doc('tx_bank_ver_ui')
            .set({
              'id': 'tx_bank_ver_ui',
              'ownerId': uid,
              'walletId': 'wallet_vcb',
              'categoryName': 'Mua sắm',
              'kind': 'expense',
              'direction': 'debit',
              'amountMinor': 250000,
              'currencyCode': 'VND',
              'merchant': 'Thanh toán SePay Webhook',
              'occurredAt': Timestamp.fromDate(now),
              'monthKey': monthKey,
              'sourceKind': 'bankWebhook',
              'verification': 'verified',
              'verificationStatus': 'VERIFIED',
              'crossSourceFingerprint': 'fp_fin01_ui',
            });

        final auth = MockFirebaseAuth(
          signedIn: true,
          mockUser: MockUser(
            uid: uid,
            email: 'fin01@lifeos.vn',
            displayName: 'Minh Đức',
          ),
        );
        await configureDependencies(
          authOverride: auth,
          firestoreOverride: db,
          httpClientOverride: MockClient((_) async => http.Response('{}', 404)),
          googleCalendarTokenOverride: ({required interactive}) async => null,
          financialClassifierOverride: FastTextClassifier(
            useWorkerIsolate: false,
          ),
        );

        await tester.pumpWidget(
          const MediaQuery(
            data: MediaQueryData(
              size: Size(360, 800),
              textScaler: TextScaler.linear(1.15),
            ),
            child: LifeOsApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Tài chính').last);
        await tester.pumpAndSettle();
        expect(find.byType(FinancePage), findsOneWidget);

        final txListScrollable = find
            .descendant(
              of: find.byKey(const Key('transactions_list_view')),
              matching: find.byType(Scrollable),
            )
            .first;
        final itemFinder = find.text('Thanh toán SePay Webhook');
        await tester.scrollUntilVisible(
          itemFinder,
          300,
          scrollable: txListScrollable,
        );
        await tester.pumpAndSettle();
        await tester.tap(itemFinder);
        await tester.pumpAndSettle();

        expect(find.text('Tạo điều chỉnh'), findsOneWidget);
        await tester.tap(find.text('Tạo điều chỉnh'));
        await tester.pumpAndSettle();

        expect(
          find.text(
            'Giao dịch ngân hàng đã xác thực không bị sửa đổi bản gốc; hệ thống sẽ tạo bút toán điều chỉnh đối ứng trong sổ cá nhân.',
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('Tạo điều chỉnh'));
        await tester.pumpAndSettle();

        final origAfter =
            (await db
                    .collection('users')
                    .doc(uid)
                    .collection('transactions')
                    .doc('tx_bank_ver_ui')
                    .get())
                .data()!;
        expect(origAfter['verificationStatus'], 'VERIFIED');
        expect(origAfter['reversedById'], isNull);

        final adjDoc = await db
            .collection('users')
            .doc(uid)
            .collection('transactions')
            .doc('adj_rev_tx_bank_ver_ui')
            .get();
        expect(adjDoc.exists, isTrue);
        expect(adjDoc.data()?['reversalOfId'], 'tx_bank_ver_ui');
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  });

  group('BANK-07 Client: Typed BankReconciliationResult & Truthful Feedback', () {
    test(
      'reconcileBankConnection preserves incomplete, hasMore, invalidCount, skippedCount & watermarkAdvanced; BLoC warns instead of claiming complete',
      () async {
        final db = FakeFirebaseFirestore();
        final remote = NotificationsRemoteDataSource(
          firestore: db,
          firebaseAuth: MockFirebaseAuth(),
          bridge: AndroidNotificationBridge(),
          functionsInvokerOverride: (fnName, payload) async {
            expect(fnName, 'reconcileBankConnectionViaApi');
            return <String, dynamic>{
              'ok': true,
              'status': 'partial',
              'jobId': 'rec_conn_1_100',
              'pagesFetched': 10,
              'fetchedCount': 1000,
              'processedCount': 42,
              'duplicateCount': 953,
              'invalidCount': 3,
              'skippedCount': 2,
              'incomplete': true,
              'hasMore': true,
              'reachedPreviousWatermark': false,
              'watermarkAdvanced': false,
              'reason': 'MAX_PAGES_REACHED',
            };
          },
        );

        final result = await remote.reconcileBankConnection(
          userId: 'u_bank07',
          connectionId: 'conn_1',
          sepayApiToken: 'token_secret_0123456789',
        );
        expect(result.ok, isTrue);
        expect(result.status, 'partial');
        expect(result.jobId, 'rec_conn_1_100');
        expect(result.pagesFetched, 10);
        expect(result.fetchedCount, 1000);
        expect(result.processedCount, 42);
        expect(result.duplicateCount, 953);
        expect(result.invalidCount, 3);
        expect(result.skippedCount, 2);
        expect(result.incomplete, isTrue);
        expect(result.hasMore, isTrue);
        expect(result.reachedPreviousWatermark, isFalse);
        expect(result.watermarkAdvanced, isFalse);
        expect(result.reason, 'MAX_PAGES_REACHED');
        expect(result.needsContinuation, isTrue);

        final bloc = NotificationIngestionBloc(
          repository: NotificationsRepositoryImpl(remote),
        );
        addTearDown(bloc.close);

        bloc.add(
          const BankConnectionReconcileRequested(
            userId: 'u_bank07',
            connectionId: 'conn_1',
            sepayApiToken: 'token_secret_0123456789',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(bloc.state.isLoading, isFalse);
        expect(bloc.state.infoMessage, isNull);
        expect(bloc.state.warningMessage, isNotNull);
        expect(bloc.state.warningMessage, contains('Đã đồng bộ một phần'));
        expect(bloc.state.warningMessage, contains('42'));
        expect(bloc.state.warningMessage, contains('3 bản ghi lỗi'));
        expect(bloc.state.warningMessage, contains('Tiếp tục đối soát'));
        expect(bloc.state.lastReconciliationResult, result);
      },
    );
  });

  group('BANK-08 Client: Neutral FCM Payload & Soundbox Lock/Session Guard', () {
    test(
      'Neutral FCM payload refreshes active user u_a without speaking raw amount, drops u_b mismatch, and enforces all Soundbox lock/session guards',
      () async {
        final mappedNeutral =
            FirebaseFcmPlatformDriver.mapDataMap(const <String, dynamic>{
              'type': 'bank_transaction',
              'privacyMode': 'neutral',
              'targetUid': 'u_a',
              'notificationId': 'notif_neutral_1',
              'walletId': 'w_vcb',
              'connectionId': 'conn_1',
            }, openedFromSystemTray: false);
        expect(mappedNeutral, isNotNull);
        expect(mappedNeutral!.isNeutralPrivacy, isTrue);
        expect(mappedNeutral.requiresLedgerRefresh, isTrue);
        expect(mappedNeutral.amountMinor, isNull);
        expect(mappedNeutral.body, isNot(contains('0 ₫')));

        final db = FakeFirebaseFirestore();
        final driver = _TestFcmDriver();
        addTearDown(driver.dispose);

        final spoken = <String>[];
        final refreshedUsers = <String>[];
        final fcm = FcmBankingMessagingService(
          firestore: db,
          driver: driver,
          speakSoundbox: (msg) async => spoken.add(msg),
          onLedgerRefreshRequested: (uid, _) => refreshedUsers.add(uid),
        );

        // 1. Null activeUserId -> Soundbox MUST NOT speak
        expect(
          await fcm.maybeSpeakBankingPushAnnouncement(
            payload: const IncomingBankingPushPayload(
              notificationId: 'n_no_user',
              transactionId: 'tx_1',
              walletId: 'w_1',
              connectionId: 'c_1',
              direction: 'credit',
              verificationStatus: 'VERIFIED',
              title: 'Tiền về',
              body: '+500.000đ',
              openedFromSystemTray: false,
              targetUid: 'u_a',
              amountMinor: 500000,
            ),
            expectedSessionGeneration: fcm.sessionGeneration,
            voiceSoundboxEnabled: true,
            hasVerifiedForegroundConsent: true,
          ),
          isFalse,
        );
        expect(spoken, isEmpty);

        // Bind active user u_a
        await fcm.bindAuthenticatedUser('u_a');
        final genA = fcm.sessionGeneration;
        fcm.updateSoundboxPolicy(
          voiceSoundboxEnabled: true,
          hasVerifiedForegroundConsent: false,
          isDeviceLocked: false,
        );

        final streamRefreshes = <String>[];
        final refreshSub = fcm.ledgerRefreshRequests.listen(
          streamRefreshes.add,
        );
        addTearDown(refreshSub.cancel);

        // 2. Neutral payload for active user u_a -> refreshes ledger, NEVER speaks amount!
        driver.foregroundCtrl.add(mappedNeutral);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(refreshedUsers, equals(['u_a']));
        expect(streamRefreshes, equals(['u_a']));
        expect(spoken, isEmpty);

        // 3. Neutral payload targeting u_b while u_a is active -> DROPPED completely!
        driver.foregroundCtrl.add(
          const IncomingBankingPushPayload(
            notificationId: 'notif_neutral_ub',
            transactionId: '',
            walletId: 'w_b',
            connectionId: 'conn_b',
            direction: 'credit',
            verificationStatus: 'VERIFIED',
            title: 'Biến động mới',
            body: '',
            openedFromSystemTray: false,
            targetUid: 'u_b',
            privacyMode: 'neutral',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(refreshedUsers, equals(['u_a']));
        expect(spoken, isEmpty);

        // 4. Soundbox guard checks:
        // a) Session generation mismatch -> blocked
        expect(
          await fcm.maybeSpeakBankingPushAnnouncement(
            payload: const IncomingBankingPushPayload(
              notificationId: 'n_gen_old',
              transactionId: 'tx_2',
              walletId: 'w_1',
              connectionId: 'c_1',
              direction: 'credit',
              verificationStatus: 'VERIFIED',
              title: 'Tiền về',
              body: '+200k',
              openedFromSystemTray: false,
              targetUid: 'u_a',
              amountMinor: 200000,
            ),
            expectedSessionGeneration: genA - 1,
            voiceSoundboxEnabled: true,
            hasVerifiedForegroundConsent: true,
          ),
          isFalse,
        );
        // b) targetUid mismatch -> blocked
        expect(
          await fcm.maybeSpeakBankingPushAnnouncement(
            payload: const IncomingBankingPushPayload(
              notificationId: 'n_uid_mismatch',
              transactionId: 'tx_3',
              walletId: 'w_1',
              connectionId: 'c_1',
              direction: 'credit',
              verificationStatus: 'VERIFIED',
              title: 'Tiền về',
              body: '+200k',
              openedFromSystemTray: false,
              targetUid: 'u_b',
              amountMinor: 200000,
            ),
            expectedSessionGeneration: genA,
            voiceSoundboxEnabled: true,
            hasVerifiedForegroundConsent: true,
          ),
          isFalse,
        );
        // c) Device locked -> blocked
        expect(
          await fcm.maybeSpeakBankingPushAnnouncement(
            payload: const IncomingBankingPushPayload(
              notificationId: 'n_locked',
              transactionId: 'tx_4',
              walletId: 'w_1',
              connectionId: 'c_1',
              direction: 'credit',
              verificationStatus: 'VERIFIED',
              title: 'Tiền về',
              body: '+200k',
              openedFromSystemTray: false,
              targetUid: 'u_a',
              amountMinor: 200000,
            ),
            expectedSessionGeneration: genA,
            voiceSoundboxEnabled: true,
            hasVerifiedForegroundConsent: true,
            isDeviceLocked: true,
          ),
          isFalse,
        );
        // d) Neutral payload WITHOUT verified foreground consent -> blocked
        expect(
          await fcm.maybeSpeakBankingPushAnnouncement(
            payload: mappedNeutral,
            expectedSessionGeneration: genA,
            voiceSoundboxEnabled: true,
            hasVerifiedForegroundConsent: false,
            verifiedLedgerAmountMinor: 500000,
          ),
          isFalse,
        );
        expect(spoken, isEmpty);

        // e) Neutral payload WITH verified foreground consent + unlocked + verified positive amount -> allowed!
        expect(
          await fcm.maybeSpeakBankingPushAnnouncement(
            payload: mappedNeutral,
            expectedSessionGeneration: genA,
            voiceSoundboxEnabled: true,
            hasVerifiedForegroundConsent: true,
            isDeviceLocked: false,
            verifiedLedgerAmountMinor: 500000,
          ),
          isTrue,
        );
        expect(spoken.length, 1);
        expect(spoken.single, contains('500.000'));
      },
    );
  });

  group('BANK-09 Client: PaymentOrderVerificationSource Provenance', () {
    test(
      'Android VietQR match sets matchedByDevice (NEVER verifiedByProvider); manual confirm sets userConfirmed',
      () async {
        expect(
          PaymentOrderVerificationSource.none.displayLabelVi,
          'Chưa đối chiếu',
        );
        expect(
          PaymentOrderVerificationSource.matchedByDevice.displayLabelVi,
          'Khớp từ thông báo máy',
        );
        expect(
          PaymentOrderVerificationSource.userConfirmed.displayLabelVi,
          'Người dùng tự xác nhận',
        );
        expect(
          PaymentOrderVerificationSource.verifiedByProvider.displayLabelVi,
          'Ngân hàng xác thực',
        );

        final db = FakeFirebaseFirestore();
        final remote = NotificationsRemoteDataSource(
          firestore: db,
          firebaseAuth: MockFirebaseAuth(),
          bridge: AndroidNotificationBridge(),
        );
        const uid = 'u_bank09';
        await db.collection('users').doc(uid).set({'id': uid});
        await db
            .collection('users')
            .doc(uid)
            .collection('wallets')
            .doc('wallet_vcb')
            .set({
              'id': 'wallet_vcb',
              'ownerId': uid,
              'name': 'Vietcombank',
              'type': 'bank',
              'bankCode': 'VCB',
              'maskedAccount': '•••• 6868',
              'balanceMinor': 1000000,
            });
        await remote.saveLinkedBankAccount(
          userId: uid,
          walletId: 'wallet_vcb',
          bankBin: '970436',
          bankCode: 'VCB',
          bankName: 'Vietcombank',
          accountNumber: '0071000886868',
          accountHolderName: 'MINH TRAN',
        );
        await remote.updateConsent(
          userId: uid,
          enabled: true,
          allowedPackages: const ['com.VCB'],
          autoConfirmSignals: true,
          syncObservedBalance: false,
        );

        final ordDevice = await remote.createPaymentOrder(
          userId: uid,
          walletId: 'wallet_vcb',
          bankBin: '970436',
          bankCode: 'VCB',
          bankName: 'Vietcombank',
          accountNumber: '0071000886868',
          accountHolderName: 'MINH TRAN',
          amountMinor: 250000,
          description: 'Đơn máy đối chiếu',
        );
        expect(
          ordDevice.verificationSource,
          PaymentOrderVerificationSource.none,
        );

        await remote.ingestAndroidNotification(
          userId: uid,
          defaultWalletId: 'wallet_vcb',
          packageName: 'com.VCB',
          title: 'VCB Digibank',
          body: 'TK 0071***6868 +250.000VND. ND: ${ordDevice.paymentCode}',
          notificationId: 'notif_bank09_dev',
        );

        final ordManual = await remote.createPaymentOrder(
          userId: uid,
          walletId: 'wallet_vcb',
          bankBin: '970436',
          bankCode: 'VCB',
          bankName: 'Vietcombank',
          accountNumber: '0071000886868',
          accountHolderName: 'MINH TRAN',
          amountMinor: 150000,
          description: 'Đơn tự xác nhận',
        );
        await remote.markPaymentOrderStatus(
          userId: uid,
          orderId: ordManual.id,
          status: PaymentOrderStatus.paid,
        );

        final orders = await remote.watchPaymentOrders(uid).first;
        final mappedDevice = orders.firstWhere((o) => o.id == ordDevice.id);
        final mappedManual = orders.firstWhere((o) => o.id == ordManual.id);
        expect(
          mappedDevice.verificationSource,
          PaymentOrderVerificationSource.matchedByDevice,
        );
        expect(
          mappedDevice.verificationSource,
          isNot(PaymentOrderVerificationSource.verifiedByProvider),
        );
        expect(
          mappedManual.verificationSource,
          PaymentOrderVerificationSource.userConfirmed,
        );
      },
    );

    testWidgets(
      'NotificationsPrivacyPage renders PaymentOrderVerificationSource badges & BANK-07 incomplete warning cleanly at 360x800 @ 1.25x',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final db = FakeFirebaseFirestore();
        const uid = 'u_bank09_ui';
        await db.collection('users').doc(uid).set({
          'id': uid,
          'email': 'bank09@lifeos.vn',
          'fullName': 'Lan Anh',
          'onboardingCompleted': true,
        });
        await db
            .collection('users')
            .doc(uid)
            .collection('bank_connections')
            .doc('conn_vcb_active')
            .set({
              'id': 'conn_vcb_active',
              'ownerId': uid,
              'provider': 'sepay',
              'bankCode': 'VCB',
              'bankName': 'Vietcombank',
              'accountMasked': '•••• 6868',
              'linkedWalletId': 'wallet_vcb',
              'status': 'connected',
              'consentStatus': 'granted',
            });
        await db
            .collection('users')
            .doc(uid)
            .collection('payment_orders')
            .doc('ord_dev_match')
            .set({
              'id': 'ord_dev_match',
              'ownerId': uid,
              'walletId': 'wallet_vcb',
              'bankBin': '970436',
              'bankCode': 'VCB',
              'bankName': 'Vietcombank',
              'accountNumber': '0071000886868',
              'accountHolderName': 'LAN ANH',
              'amountMinor': 220000,
              'receivedAmountMinor': 220000,
              'currency': 'VND',
              'paymentCode': 'LODEV01',
              'description': 'Cà phê sáng',
              'emvQrPayload': '000201',
              'status': 'paid',
              'verificationSource': 'matchedByDevice',
              'createdAt': Timestamp.fromDate(DateTime(2026, 11, 27, 10, 0)),
            });

        final auth = MockFirebaseAuth(
          signedIn: true,
          mockUser: MockUser(
            uid: uid,
            email: 'bank09@lifeos.vn',
            displayName: 'Lan Anh',
          ),
        );
        await configureDependencies(
          authOverride: auth,
          firestoreOverride: db,
          httpClientOverride: MockClient((_) async => http.Response('{}', 404)),
          googleCalendarTokenOverride: ({required interactive}) async => null,
          financialClassifierOverride: FastTextClassifier(
            useWorkerIsolate: false,
          ),
          functionsInvokerOverride: (fnName, payload) async {
            if (fnName == 'reconcileBankConnectionViaApi') {
              return <String, dynamic>{
                'ok': true,
                'status': 'partial',
                'processedCount': 12,
                'invalidCount': 2,
                'incomplete': true,
                'hasMore': true,
                'watermarkAdvanced': false,
              };
            }
            return <String, dynamic>{'ok': true};
          },
        );

        await tester.pumpWidget(
          const MediaQuery(
            data: MediaQueryData(
              size: Size(360, 800),
              textScaler: TextScaler.linear(1.25),
            ),
            child: LifeOsApp(),
          ),
        );
        await tester.pumpAndSettle();

        final navCtx = tester.element(find.byType(Scaffold).first);
        GoRouter.of(navCtx).push('/notifications-privacy');
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 120)),
        );
        await tester.pumpAndSettle();

        final pageScrollable = find.descendant(
          of: find.byType(NotificationsPrivacyPage),
          matching: find.byType(Scrollable),
        );
        await tester.scrollUntilVisible(
          find.text('Khớp từ thông báo máy'),
          200,
          scrollable: pageScrollable.first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Khớp từ thông báo máy'), findsOneWidget);

        // Trigger partial reconciliation via UI button
        final reconcileBtn = find.byKey(
          const Key('reconcile_bank_conn_conn_vcb_active'),
        );
        await tester.scrollUntilVisible(
          reconcileBtn,
          250,
          scrollable: pageScrollable.first,
        );
        await tester.pumpAndSettle();
        await tester.tap(reconcileBtn);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('reconcile_token_input_conn_vcb_active')),
          'sepay_test_token_1234567890',
        );
        await tester.tap(
          find.byKey(const Key('submit_reconcile_btn_conn_vcb_active')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('bank_reconciliation_status_banner')),
          findsOneWidget,
        );
        expect(find.text('Tiếp tục đối soát'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  });

  group('DEL-05 Client: Durable Local Cleanup Marker & Startup Recovery', () {
    test(
      'Interrupted deletion after backend deletes Auth leaves durable marker; resumePendingLocalDeletionCleanupIfAny(u_a) wipes u_a vault/alarms/outbox while leaving u_b 100% intact',
      () async {
        final db = FakeFirebaseFirestore();
        final tempVaultDir = await Directory.systemTemp.createTemp(
          'lifeos_del05_vault_',
        );
        addTearDown(() async {
          if (tempVaultDir.existsSync()) {
            await tempVaultDir.delete(recursive: true);
          }
        });

        const uidA = 'u_a';
        const uidB = 'u_b';

        // Seed u_a & u_b secrets
        await NativeSecureVaultBridge.instance.writeSecret(
          key: 'sepay_tok__u_$uidA',
          value: 'secret_a_12345',
        );
        await NativeSecureVaultBridge.instance.writeSecret(
          key: 'sepay_tok__u_$uidB',
          value: 'secret_b_67890',
        );

        // Seed u_a & u_b file vaults
        final fileStorage = SparkSafeFileStorageService(
          customVaultRootPath: tempVaultDir.path,
        );
        final docA = await fileStorage.uploadUserAttachment(
          userId: uidA,
          folder: 'docs',
          fileName: 'a.txt',
          mimeType: 'text/plain',
          bytes: Uint8List.fromList([1, 2, 3]),
        );
        final docB = await fileStorage.uploadUserAttachment(
          userId: uidB,
          folder: 'docs',
          fileName: 'b.txt',
          mimeType: 'text/plain',
          bytes: Uint8List.fromList([4, 5, 6]),
        );
        expect(docA.isSuccess, isTrue);
        expect(docB.isSuccess, isTrue);

        // Seed u_a & u_b alarms + OS schedule (preserve u_b OS entry directly so user-switch doesn't cancel it)
        PersonalAlarmStore.instance.setActiveUserId(uidB);
        await PersonalAlarmStore.instance.upsertAlarm(
          hour: 7,
          minute: 30,
          label: 'Báo thức B',
          userId: uidB,
        );
        PersonalAlarmStore.instance.setActiveUserId(uidA);
        await PersonalAlarmStore.instance.upsertAlarm(
          hour: 6,
          minute: 0,
          label: 'Báo thức A',
          userId: uidA,
        );
        await PersonalAlarmStore.instance.flushPendingOperations();
        await NativeAlarmSchedulerBridge.instance.scheduleEventAlarm(
          eventId: PersonalAlarmStore.osAlarmIdFor(uidB, 'b_os_kept'),
          title: 'Báo thức B (OS)',
          subtitle: '07:30 · Hằng ngày',
          eventStartsAt: DateTime.now().add(const Duration(hours: 2)),
          minutesBefore: 0,
          fullScreen: true,
        );

        // Seed u_a & u_b offline outboxes
        final outbox = OfflineOutboxService();
        await outbox.setActiveUserId(uidB);
        await outbox.enqueue(
          const OutboxRecord(
            operationId: 'op_b_1',
            ownerId: uidB,
            entityType: 'note',
            entityId: 'nb_1',
            payload: {'title': 'Note B'},
            baseUpdatedAtEpochMs: 1000,
          ),
        );
        await outbox.setActiveUserId(uidA);
        await outbox.enqueue(
          const OutboxRecord(
            operationId: 'op_a_1',
            ownerId: uidA,
            entityType: 'note',
            entityId: 'na_1',
            payload: {'title': 'Note A'},
            baseUpdatedAtEpochMs: 1000,
          ),
        );
        await outbox.dispose();

        await db.collection('users').doc(uidA).set({'id': uidA});

        // Simulate crash/network drop right after backend deletes Firestore & Auth!
        final remoteCrashing = NotificationsRemoteDataSource(
          firestore: db,
          firebaseAuth: MockFirebaseAuth(
            signedIn: true,
            mockUser: MockUser(uid: uidA, email: 'a@lifeos.vn'),
          ),
          bridge: AndroidNotificationBridge(),
          functionsInvokerOverride: (fnName, payload) async {
            await db.collection('users').doc(uidA).delete();
            throw Exception('network-drop-after-auth-delete');
          },
        );

        await expectLater(
          remoteCrashing.deleteAccountAndPersonalData(uidA),
          throwsException,
        );

        final markerKey =
            NotificationsRemoteDataSource.pendingLocalDeletionMarkerKey(uidA);
        expect(
          await NativeSecureVaultBridge.instance.readSecret(markerKey),
          isNotNull,
        );

        // Simulate app restart with NO Firebase Auth user signed in!
        final remoteRestarted = NotificationsRemoteDataSource(
          firestore: db,
          firebaseAuth: MockFirebaseAuth(signedIn: false),
          bridge: AndroidNotificationBridge(),
        );
        final resumed = await remoteRestarted
            .resumePendingLocalDeletionCleanupIfAny(uidA);
        expect(resumed, isTrue);

        // Marker & u_a secrets/outbox/alarms are ALL wiped:
        expect(
          await NativeSecureVaultBridge.instance.readSecret(markerKey),
          isNull,
        );
        expect(
          await NativeSecureVaultBridge.instance.readSecret(
            'sepay_tok__u_$uidA',
          ),
          isNull,
        );
        expect(
          await NativeSecureVaultBridge.instance.readSecret(
            OfflineOutboxService.storageKeyForUser(uidA),
          ),
          isNull,
        );
        expect(
          await PersonalAlarmStore.instance.loadAlarms(userId: uidA),
          isEmpty,
        );
        final remainingScheduled = await NativeAlarmSchedulerBridge.instance
            .listScheduledAlarms();
        expect(
          remainingScheduled.any(
            (a) => a.eventId.startsWith(
              PersonalAlarmStore.osAlarmPrefixForUser(uidA),
            ),
          ),
          isFalse,
        );

        // u_b secrets, alarms, outbox & vault file MUST remain 100% intact!
        expect(
          await NativeSecureVaultBridge.instance.readSecret(
            'sepay_tok__u_$uidB',
          ),
          'secret_b_67890',
        );
        expect(
          await NativeSecureVaultBridge.instance.readSecret(
            OfflineOutboxService.storageKeyForUser(uidB),
          ),
          isNotNull,
        );
        final alarmsB = await PersonalAlarmStore.instance.loadAlarms(
          userId: uidB,
        );
        expect(alarmsB.length, 1);
        expect(alarmsB.single.label, 'Báo thức B');
        expect(
          remainingScheduled.any(
            (a) => a.eventId.startsWith(
              PersonalAlarmStore.osAlarmPrefixForUser(uidB),
            ),
          ),
          isTrue,
        );
        final readB = await fileStorage.readLocalAttachmentBytes(
          userId: uidB,
          attachmentId:
              (docB as Success<StoredFileReference>).value.attachmentId,
        );
        expect(readB.isSuccess, isTrue);

        // Second resume call returns false (marker cleared)
        expect(
          await remoteRestarted.resumePendingLocalDeletionCleanupIfAny(uidA),
          isFalse,
        );
      },
    );
  });
}
