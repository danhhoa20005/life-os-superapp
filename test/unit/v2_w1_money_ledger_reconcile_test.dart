import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:life_os/core/error/app_exception.dart';
import 'package:life_os/core/error/failure.dart';
import 'package:life_os/core/utils/vnd_amount.dart';
import 'package:life_os/features/transactions/domain/entities/ledger_command_and_reconciler.dart';
import 'package:life_os/features/transactions/domain/entities/ledger_integrity_engine.dart';
import 'package:life_os/features/transactions/domain/entities/transaction_entities.dart';

import '../support/lifeos_synthetic_fixture_factory.dart';

void main() {
  group('M03.01: VndAmount Value Object, Exact Boundary Parsers & Split', () {
    test(
      'Fuzz 1,200+ integer amounts across [1, maxAllowedMinor]: parse(format(x)) == x with zero truncation',
      () {
        final rng = Random(20261127);
        final samples = <int>{
          1,
          2,
          9,
          10,
          99,
          100,
          999,
          1000,
          1001,
          999999,
          1000000,
          1200000,
          1000000000,
          123456789012345,
          VndAmount.maxAllowedMinor - 1,
          VndAmount.maxAllowedMinor,
        };

        while (samples.length < 1250) {
          final band = samples.length % 5;
          final int val;
          if (band == 0) {
            val = rng.nextInt(99999) + 1;
          } else if (band == 1) {
            val = rng.nextInt(100000000) + 100000;
          } else if (band == 2) {
            val = (rng.nextInt(900000) + 1) * 1000000 + rng.nextInt(1000000);
          } else if (band == 3) {
            val =
                (rng.nextInt(900000) + 1) * 1000000000 +
                rng.nextInt(1000000000);
          } else {
            // Near 10^15 boundary
            val =
                VndAmount.maxAllowedMinor -
                rng.nextInt(1000000000) -
                rng.nextInt(1000);
          }
          if (val >= 1 && val <= VndAmount.maxAllowedMinor) {
            samples.add(val);
          }
        }

        expect(samples.length, greaterThanOrEqualTo(1200));

        for (final x in samples) {
          final formatted = VndAmount.format(x);
          expect(
            VndAmount.tryParsePositiveAmount(formatted),
            equals(x),
            reason: 'Failed positive round-trip for $x ($formatted)',
          );
          expect(
            VndAmount.tryParseSignedDelta(formatted),
            equals(x),
            reason: 'Failed signed positive round-trip for $x ($formatted)',
          );
          final negFormatted = VndAmount.format(-x);
          expect(
            VndAmount.tryParseSignedDelta(negFormatted),
            equals(-x),
            reason: 'Failed signed negative round-trip for -$x ($negFormatted)',
          );
          expect(
            VndAmount.tryParsePositiveAmount(negFormatted),
            isNull,
            reason: 'Positive parser must reject negative $negFormatted',
          );
        }

        expect(VndAmount.tryParseSignedDelta(VndAmount.format(0)), equals(0));
        expect(VndAmount.tryParsePositiveAmount(VndAmount.format(0)), isNull);
      },
    );

    test(
      'tryParsePositiveAmount supports Vietnamese & English formats with exact integer/BigInt arithmetic (zero float drift)',
      () {
        expect(VndAmount.tryParsePositiveAmount('1.200.000'), 1200000);
        expect(VndAmount.tryParsePositiveAmount('1,200,000'), 1200000);
        expect(VndAmount.tryParsePositiveAmount('1,2 triệu'), 1200000);
        expect(VndAmount.tryParsePositiveAmount('1.5tr'), 1500000);
        expect(VndAmount.tryParsePositiveAmount('500k'), 500000);
        expect(VndAmount.tryParsePositiveAmount('45 nghìn'), 45000);
        expect(VndAmount.tryParsePositiveAmount('45 ngàn'), 45000);
        expect(VndAmount.tryParsePositiveAmount('2 tỷ'), 2000000000);
        expect(VndAmount.tryParsePositiveAmount('500.000 đ'), 500000);

        // Additional Vietnamese/English variants
        expect(VndAmount.tryParsePositiveAmount('1.200.000,00 ₫'), 1200000);
        expect(VndAmount.tryParsePositiveAmount('1,200,000.00 VND'), 1200000);
        expect(VndAmount.tryParsePositiveAmount('500.000 VNĐ'), 500000);
        expect(VndAmount.tryParsePositiveAmount('500.000 đồng'), 500000);
        expect(VndAmount.tryParsePositiveAmount('1 200 000'), 1200000);
        expect(VndAmount.tryParsePositiveAmount('35.5k'), 35500);
        expect(VndAmount.tryParsePositiveAmount('35k5'), 35500);
        expect(VndAmount.tryParsePositiveAmount('1tr2'), 1200000);
        expect(VndAmount.tryParsePositiveAmount('1 triệu 200 nghìn'), 1200000);
        expect(VndAmount.tryParsePositiveAmount('1 triệu rưỡi'), 1500000);
        expect(VndAmount.tryParsePositiveAmount('1 tỷ 200 triệu'), 1200000000);
        expect(VndAmount.tryParsePositiveAmount('nửa triệu'), 500000);
        expect(VndAmount.tryParsePositiveAmount('nửa tỷ'), 500000000);
        expect(VndAmount.tryParsePositiveAmount('+50.000 đ'), 50000);

        // Exact decimal scaling without IEEE-754 float rounding loss
        expect(VndAmount.tryParsePositiveAmount('0.001k'), 1);
        expect(VndAmount.tryParsePositiveAmount('1.000001 triệu'), 1000001);
        expect(
          VndAmount.tryParsePositiveAmount('999999999.999999 triệu'),
          999999999999999,
        );
        expect(
          VndAmount.tryParsePositiveAmount('1000000000000000'),
          1000000000000000,
        );

        // Legacy tryParseInput backward compatibility preserved
        expect(VndAmount.tryParseInput('-85.000đ'), 85000);
        expect(VndAmount.tryParseInput('+1,500,000.00 VND'), 1500000);
      },
    );

    test(
      'tryParsePositiveAmount & tryParseSignedDelta reject negatives, zero, NaN, garbage, sub-VND truncation & overflows',
      () {
        const alwaysInvalid = <String>[
          '',
          '   ',
          'NaN',
          'nan',
          'Infinity',
          '-Infinity',
          'null',
          'abc',
          'phở 35k',
          '35k abc',
          '500k VND extra',
          '100 usd',
          '1.2.3',
          '1,2,3',
          '1.23.456',
          '1,200.000',
          '--50000',
          '+-50000',
          '++50000',
          '(50000)',
          '1.5',
          '0.500',
          '1.200,50',
          '1,200.50',
          '1.2345k',
          '1.1234567 triệu',
          '1000000000000001',
          '9007199254740991',
          '9007199254740992',
          '99999999999999999999999999',
          '2000000000 tỷ',
        ];

        for (final bad in alwaysInvalid) {
          expect(
            VndAmount.tryParsePositiveAmount(bad),
            isNull,
            reason: 'Expected null from tryParsePositiveAmount("$bad")',
          );
          expect(
            VndAmount.tryParseSignedDelta(bad),
            isNull,
            reason: 'Expected null from tryParseSignedDelta("$bad")',
          );
        }

        // Negatives & zero strictly rejected by tryParsePositiveAmount
        const positiveOnlyRejects = <String>[
          '0',
          '+0',
          '-0',
          '0.00',
          '0 đ',
          '0k',
          '0 triệu',
          '-50000',
          '-1',
          '-50.000 đ',
          '-1,2 triệu',
          '-1.5tr',
          'âm 50k',
          '−50000',
        ];
        for (final negOrZero in positiveOnlyRejects) {
          expect(
            VndAmount.tryParsePositiveAmount(negOrZero),
            isNull,
            reason: 'Positive parser must reject "$negOrZero"',
          );
        }

        // Valid signed deltas (negative, zero, positive)
        expect(VndAmount.tryParseSignedDelta('-50000'), -50000);
        expect(VndAmount.tryParseSignedDelta('-50.000 đ'), -50000);
        expect(VndAmount.tryParseSignedDelta('-1,2 triệu'), -1200000);
        expect(VndAmount.tryParseSignedDelta('âm 45 nghìn'), -45000);
        expect(VndAmount.tryParseSignedDelta('+1.5tr'), 1500000);
        expect(VndAmount.tryParseSignedDelta('0'), 0);
        expect(VndAmount.tryParseSignedDelta('0 đ'), 0);
        expect(
          VndAmount.tryParseSignedDelta('-1000000000000000'),
          -1000000000000000,
        );
        expect(VndAmount.tryParseSignedDelta('-1000000000000001'), isNull);
        expect(VndAmount.tryParseSignedDelta('-9007199254740992'), isNull);
      },
    );

    test(
      'splitDeterministic preserves exact 1-VND totals for 1/3, 100k/3, 20-way splits & random boundaries',
      () {
        expect(VndAmount.splitDeterministic(1, 3), equals([1, 0, 0]));
        expect(
          VndAmount.splitDeterministic(100000, 3),
          equals([33334, 33333, 33333]),
        );
        expect(
          VndAmount.splitDeterministic(100000, 3, remainderStartIndex: 1),
          equals([33333, 33334, 33333]),
        );

        final split20Exact = VndAmount.splitDeterministic(100000, 20);
        expect(split20Exact.length, 20);
        expect(split20Exact.every((v) => v == 5000), isTrue);
        expect(split20Exact.fold<int>(0, (s, v) => s + v), 100000);

        final split20Odd = VndAmount.splitDeterministic(100007, 20);
        expect(split20Odd.length, 20);
        expect(split20Odd.where((v) => v == 5001).length, 7);
        expect(split20Odd.where((v) => v == 5000).length, 13);
        expect(split20Odd.fold<int>(0, (s, v) => s + v), 100007);

        final split1Over20 = VndAmount.splitDeterministic(1, 20);
        expect(split1Over20.first, 1);
        expect(split1Over20.skip(1).every((v) => v == 0), isTrue);

        // Weighted BigInt deterministic split
        final weighted = VndAmount.splitWeightedDeterministic(100000, [
          3,
          2,
          1,
        ]);
        expect(weighted, equals([50000, 33333, 16667]));
        expect(weighted.fold<int>(0, (s, v) => s + v), 100000);

        final rng = Random(9988);
        for (var i = 0; i < 200; i++) {
          final parts = rng.nextInt(20) + 1;
          final total = i == 0
              ? VndAmount.maxAllowedMinor
              : rng.nextInt(5000000) + 1;
          final shares = VndAmount.splitDeterministic(total, parts);
          expect(shares.length, parts);
          expect(shares.fold<int>(0, (s, v) => s + v), total);
          final minShare = shares.reduce(min);
          final maxShare = shares.reduce(max);
          expect(maxShare - minShare, lessThanOrEqualTo(1));
        }

        expect(
          () => VndAmount.splitDeterministic(10000, 0),
          throwsA(isA<ValidationFailure>()),
        );
        expect(
          () => VndAmount.splitDeterministic(-1, 3),
          throwsA(isA<ValidationFailure>()),
        );
        expect(
          () => VndAmount.splitDeterministic(VndAmount.maxAllowedMinor + 1, 3),
          throwsA(isA<ValidationFailure>()),
        );
      },
    );
  });

  group('X03.01: Canonical LedgerCommand Validation & Deterministic Legs', () {
    final now = DateTime.utc(2026, 11, 27, 9, 0);

    test(
      'Validates income, expense, splitLines, transfer (zero-sum legs), and trusted server bank provenance',
      () {
        final incomeCmd = LedgerCommand(
          operationId: 'op_inc_1',
          actorId: 'u1',
          kind: TransactionKind.income,
          direction: 'credit',
          walletId: 'w_a',
          amountMinor: 300000,
          currencyCode: 'VND',
          expectedVersion: 1,
          source: LedgerCommandSources.manual,
          occurredAt: now,
        );
        expect(incomeCmd.validate(), isA<Success<void>>());
        expect(
          incomeCmd.trustClassification,
          LedgerCommandTrustClass.userConfirmedManual,
        );

        final transferCmd = LedgerCommand(
          operationId: 'op_trf_1',
          actorId: 'u1',
          kind: TransactionKind.transfer,
          direction: 'debit',
          walletId: 'w_a',
          targetWalletId: 'w_b',
          amountMinor: 250000,
          currencyCode: 'VND',
          expectedVersion: 2,
          source: LedgerCommandSources.manual,
          occurredAt: now,
        );
        final legsRes = transferCmd.toCanonicalLegs(nextProjectionVersion: 3);
        expect(legsRes, isA<Success<List<CanonicalLedgerLeg>>>());
        final legs = (legsRes as Success<List<CanonicalLedgerLeg>>).value;
        expect(legs.length, 2);
        expect(legs[0].walletId, 'w_a');
        expect(legs[0].deltaMinor, -250000);
        expect(legs[1].walletId, 'w_b');
        expect(legs[1].deltaMinor, 250000);
        expect(legs[0].deltaMinor + legs[1].deltaMinor, 0);

        final bankCmd = LedgerCommand(
          operationId: 'op_bank_1',
          actorId: 'u1',
          kind: TransactionKind.income,
          direction: 'credit',
          walletId: 'w_a',
          amountMinor: 50000,
          currencyCode: 'VND',
          expectedVersion: 3,
          source: LedgerCommandSources.sepayWebhook,
          occurredAt: now,
          sourceProvider: 'sepay',
          sourceEventKey: 'sepay:ext_9001',
          externalTransactionId: 'ext_9001',
          isServerTrustedContext: true,
        );
        expect(bankCmd.validate(), isA<Success<void>>());
        expect(
          bankCmd.trustClassification,
          LedgerCommandTrustClass.trustedServerBank,
        );
      },
    );

    test(
      'Rejects invalid commands: empty fields, non-VND, amount<=0/overflow, self-transfer, provisional posting, client-forged bank source',
      () {
        final badCommands = <LedgerCommand>[
          LedgerCommand(
            operationId: ' ',
            actorId: 'u1',
            kind: TransactionKind.expense,
            direction: 'debit',
            walletId: 'w_a',
            amountMinor: 10000,
            expectedVersion: 0,
            occurredAt: now,
          ),
          LedgerCommand(
            operationId: 'op_1',
            actorId: '',
            kind: TransactionKind.expense,
            direction: 'debit',
            walletId: 'w_a',
            amountMinor: 10000,
            expectedVersion: 0,
            occurredAt: now,
          ),
          LedgerCommand(
            operationId: 'op_2',
            actorId: 'u1',
            kind: TransactionKind.expense,
            direction: 'debit',
            walletId: 'w_a',
            amountMinor: 10000,
            currencyCode: 'USD',
            expectedVersion: 0,
            occurredAt: now,
          ),
          LedgerCommand(
            operationId: 'op_3',
            actorId: 'u1',
            kind: TransactionKind.expense,
            direction: 'debit',
            walletId: 'w_a',
            amountMinor: 0,
            expectedVersion: 0,
            occurredAt: now,
          ),
          LedgerCommand(
            operationId: 'op_4',
            actorId: 'u1',
            kind: TransactionKind.expense,
            direction: 'debit',
            walletId: 'w_a',
            amountMinor: VndAmount.maxAllowedMinor + 1,
            expectedVersion: 0,
            occurredAt: now,
          ),
          LedgerCommand(
            operationId: 'op_5',
            actorId: 'u1',
            kind: TransactionKind.expense,
            direction: 'debit',
            walletId: 'w_a',
            amountMinor: 10000,
            expectedVersion: -1,
            occurredAt: now,
          ),
          LedgerCommand(
            operationId: 'op_6',
            actorId: 'u1',
            kind: TransactionKind.income,
            direction: 'debit', // mismatched direction
            walletId: 'w_a',
            amountMinor: 10000,
            expectedVersion: 0,
            occurredAt: now,
          ),
          LedgerCommand(
            operationId: 'op_7',
            actorId: 'u1',
            kind: TransactionKind.transfer,
            direction: 'debit',
            walletId: 'w_a',
            targetWalletId: 'w_a', // self transfer
            amountMinor: 10000,
            expectedVersion: 0,
            occurredAt: now,
          ),
          LedgerCommand(
            operationId: 'op_8',
            actorId: 'u1',
            kind: TransactionKind.transfer,
            direction: 'debit',
            walletId: 'w_a',
            targetWalletId: null, // missing target
            amountMinor: 10000,
            expectedVersion: 0,
            occurredAt: now,
          ),
          LedgerCommand(
            operationId: 'op_9',
            actorId: 'u1',
            kind: TransactionKind.expense,
            direction: 'debit',
            walletId: 'w_a',
            amountMinor: 50000,
            expectedVersion: 0,
            occurredAt: now,
            splitLines: const [
              TransactionSplitLine(categoryName: 'Ăn', amountMinor: 30000),
              TransactionSplitLine(categoryName: 'Uống', amountMinor: 10000),
            ],
          ),
          LedgerCommand(
            operationId: 'op_10',
            actorId: 'u1',
            kind: TransactionKind.income,
            direction: 'credit',
            walletId: 'w_a',
            amountMinor: 50000,
            expectedVersion: 0,
            source: LedgerCommandSources.bankWebhook,
            isServerTrustedContext: false, // client spoof attempt
            occurredAt: now,
          ),
        ];

        for (final cmd in badCommands) {
          expect(
            cmd.validate(),
            isA<Err<void>>(),
            reason: 'Expected invalid command ${cmd.operationId} to fail',
          );
        }

        // Provisional commands MUST NOT generate posted canonical legs
        final provisionalCmd = LedgerCommand(
          operationId: 'op_prov_1',
          actorId: 'u1',
          kind: TransactionKind.expense,
          direction: 'debit',
          walletId: 'w_a',
          amountMinor: 85000,
          expectedVersion: 0,
          source: LedgerCommandSources.androidNotification,
          isProvisional: true,
          occurredAt: now,
        );
        expect(provisionalCmd.validate(), isA<Success<void>>());
        expect(
          provisionalCmd.toCanonicalLegs(nextProjectionVersion: 1),
          isA<Err<List<CanonicalLedgerLeg>>>(),
        );
      },
    );
  });

  group('X03.03: Independent LedgerReconciler & Spec Synthetic Scenario', () {
    final baseTime = DateTime.utc(2026, 11, 27, 8, 0);

    TransactionEntity makeTx({
      required String id,
      required String walletId,
      String? targetWalletId,
      required TransactionKind kind,
      required String direction,
      required int amountMinor,
      TransactionSourceKind sourceKind = TransactionSourceKind.manual,
      TransactionVerification verification =
          TransactionVerification.userConfirmed,
      String? verificationStatus,
      String? reversalOfId,
      String? reversedById,
      bool? ledgerApplied,
      String? sourceProvider,
      String? externalTransactionId,
      String? sourceEventKey,
      String? connectionId,
      String? referenceCode,
    }) {
      return TransactionEntity(
        id: id,
        operationId: id,
        ownerId: 'syn_u1',
        walletId: walletId,
        targetWalletId: targetWalletId,
        categoryName: 'Tổng hợp',
        kind: kind,
        direction: direction,
        amountMinor: amountMinor,
        merchant: 'Synthetic $id',
        occurredAt: baseTime,
        monthKey: '2026-11',
        sourceKind: sourceKind,
        verification: verification,
        verificationStatus: verificationStatus,
        crossSourceFingerprint: 'fp_$id',
        reversalOfId: reversalOfId,
        reversedById: reversedById,
        ledgerApplied: ledgerApplied,
        sourceProvider: sourceProvider,
        externalTransactionId: externalTransactionId,
        sourceEventKey: sourceEventKey,
        connectionId: connectionId,
        referenceCode: referenceCode,
      );
    }

    LedgerAuditRecord makeAudit({
      required String auditId,
      required String txId,
      required String walletId,
      required int prev,
      required int delta,
      String status = LedgerVerificationStatuses.userConfirmed,
    }) {
      return LedgerAuditRecord(
        auditId: auditId,
        operationId: txId,
        transactionId: txId,
        walletId: walletId,
        previousBalanceMinor: prev,
        deltaAmountMinor: delta,
        newBalanceMinor: prev + delta,
        createdAt: baseTime,
        actorId: 'syn_u1',
        source: 'manual',
        verificationStatus: status,
      );
    }

    test(
      'Spec X03 synthetic acceptance scenario: A=1.000.000, B=200.000 -> +300k, -100k, transfer 250k A->B, reversal transfer -> A=1.200.000, B=200.000',
      () {
        const openingA = 1000000;
        const openingB = 200000;

        final wallets = const [
          WalletEntity(
            id: 'A',
            ownerId: 'syn_u1',
            name: 'Ví A',
            type: WalletType.bank,
            balanceMinor: 1200000,
          ),
          WalletEntity(
            id: 'B',
            ownerId: 'syn_u1',
            name: 'Ví B',
            type: WalletType.cash,
            balanceMinor: 200000,
          ),
        ];

        final txs = [
          makeTx(
            id: 'tx_inc',
            walletId: 'A',
            kind: TransactionKind.income,
            direction: 'credit',
            amountMinor: 300000,
          ),
          makeTx(
            id: 'tx_exp',
            walletId: 'A',
            kind: TransactionKind.expense,
            direction: 'debit',
            amountMinor: 100000,
          ),
          makeTx(
            id: 'tx_trf',
            walletId: 'A',
            targetWalletId: 'B',
            kind: TransactionKind.transfer,
            direction: 'debit',
            amountMinor: 250000,
            reversedById: 'rev_tx_trf',
          ),
          makeTx(
            id: 'rev_tx_trf',
            walletId: 'A',
            targetWalletId: 'B',
            kind: TransactionKind.reversal,
            direction: 'credit',
            amountMinor: 250000,
            reversalOfId: 'tx_trf',
          ),
        ];

        final audits = [
          makeAudit(
            auditId: 'aud_tx_inc',
            txId: 'tx_inc',
            walletId: 'A',
            prev: 1000000,
            delta: 300000,
          ),
          makeAudit(
            auditId: 'aud_tx_exp',
            txId: 'tx_exp',
            walletId: 'A',
            prev: 1300000,
            delta: -100000,
          ),
          makeAudit(
            auditId: 'aud_tx_trf_src',
            txId: 'tx_trf',
            walletId: 'A',
            prev: 1200000,
            delta: -250000,
          ),
          makeAudit(
            auditId: 'aud_tx_trf_dst',
            txId: 'tx_trf',
            walletId: 'B',
            prev: 200000,
            delta: 250000,
          ),
          makeAudit(
            auditId: 'aud_rev_tx_trf_src',
            txId: 'rev_tx_trf',
            walletId: 'A',
            prev: 950000,
            delta: 250000,
            status: LedgerVerificationStatuses.reversed,
          ),
          makeAudit(
            auditId: 'aud_rev_tx_trf_dst',
            txId: 'rev_tx_trf',
            walletId: 'B',
            prev: 450000,
            delta: -250000,
            status: LedgerVerificationStatuses.reversed,
          ),
        ];

        final report = LedgerReconciler.reconcile(
          wallets: wallets,
          transactions: txs,
          audits: audits,
          openingBalancesMinor: const {'A': openingA, 'B': openingB},
        );

        expect(report.expectedBalancesByWalletId['A'], 1200000);
        expect(report.expectedBalancesByWalletId['B'], 200000);
        expect(report.totalTransferNetDeltaMinor, 0);
        expect(report.transferConservationValid, isTrue);
        expect(report.balanceDrifts, isEmpty);
        expect(report.orphanWalletRefs, isEmpty);
        expect(report.missingAuditTxIds, isEmpty);
        expect(report.suspiciousLegacyVerifiedTxIds, isEmpty);
        expect(report.isClean, isTrue);
      },
    );

    test(
      '500-op deterministic synthetic sequence matches independent oracle through LedgerReconciler',
      () {
        final seq = LifeOsSyntheticFixtureFactory.buildLedgerSequence(
          seed: 20261127,
          operationCount: 500,
        );

        final running = Map<String, int>.from(seq.openingBalancesMinor);
        final txs = <TransactionEntity>[];
        final audits = <LedgerAuditRecord>[];

        for (final op in seq.operations) {
          final kind = switch (op.kind) {
            'income' => TransactionKind.income,
            'transfer' => TransactionKind.transfer,
            _ => TransactionKind.expense,
          };
          txs.add(
            makeTx(
              id: op.operationId,
              walletId: op.walletId,
              targetWalletId: op.targetWalletId,
              kind: kind,
              direction: op.direction,
              amountMinor: op.amountMinor,
            ),
          );

          if (kind == TransactionKind.transfer) {
            final srcPrev = running[op.walletId]!;
            running[op.walletId] = srcPrev - op.amountMinor;
            audits.add(
              makeAudit(
                auditId: 'aud_${op.operationId}_src',
                txId: op.operationId,
                walletId: op.walletId,
                prev: srcPrev,
                delta: -op.amountMinor,
              ),
            );
            final dstPrev = running[op.targetWalletId!]!;
            running[op.targetWalletId!] = dstPrev + op.amountMinor;
            audits.add(
              makeAudit(
                auditId: 'aud_${op.operationId}_dst',
                txId: op.operationId,
                walletId: op.targetWalletId!,
                prev: dstPrev,
                delta: op.amountMinor,
              ),
            );
          } else {
            final prev = running[op.walletId]!;
            final delta = op.direction == 'credit'
                ? op.amountMinor
                : -op.amountMinor;
            running[op.walletId] = prev + delta;
            audits.add(
              makeAudit(
                auditId: 'aud_${op.operationId}',
                txId: op.operationId,
                walletId: op.walletId,
                prev: prev,
                delta: delta,
              ),
            );
          }
        }

        final wallets = seq.expectedBalancesMinor.entries
            .map(
              (e) => WalletEntity(
                id: e.key,
                ownerId: 'syn_u1',
                name: e.key,
                type: WalletType.bank,
                balanceMinor: e.value,
              ),
            )
            .toList();

        final report = LedgerReconciler.reconcile(
          wallets: wallets,
          transactions: txs,
          audits: audits,
          openingBalancesMinor: seq.openingBalancesMinor,
        );

        expect(
          report.expectedBalancesByWalletId,
          equals(seq.expectedBalancesMinor),
        );
        expect(report.isClean, isTrue);
      },
    );

    test(
      'Detects balanceDrifts, orphanWalletRefs, missingAuditTxIds, duplicate/broken audits, transfer imbalance & forged legacy verified WITHOUT overwriting bank data',
      () {
        final wallets = const [
          WalletEntity(
            id: 'w_bank',
            ownerId: 'syn_u1',
            name: 'VCB',
            type: WalletType.bank,
            balanceMinor:
                1500000, // tampered! expected = 1,100,000 -> drift +400k
          ),
          WalletEntity(
            id: 'w_cash',
            ownerId: 'syn_u1',
            name: 'Tiền mặt',
            type: WalletType.cash,
            balanceMinor: 200000,
          ),
        ];

        // Genuine bank-verified transaction with full server provenance (50,000 VND)
        final validBankTx = makeTx(
          id: 'tx_bank_valid',
          walletId: 'w_bank',
          kind: TransactionKind.income,
          direction: 'credit',
          amountMinor: 50000,
          sourceKind: TransactionSourceKind.bankWebhook,
          verification: TransactionVerification.verified,
          verificationStatus: 'VERIFIED',
          sourceProvider: 'sepay',
          externalTransactionId: '990011',
          sourceEventKey: 'sepay:990011',
        );

        // Forged/legacy manual tx claiming VERIFIED without server provenance
        final forgedManualVerified = makeTx(
          id: 'tx_forged_manual_verified',
          walletId: 'w_bank',
          kind: TransactionKind.income,
          direction: 'credit',
          amountMinor: 50000,
          sourceKind: TransactionSourceKind.manual,
          verification: TransactionVerification.verified,
          verificationStatus: 'VERIFIED',
        );

        // Legacy bankWebhook claiming VERIFIED without any server provenance identifiers
        final missingProvBankVerified = makeTx(
          id: 'tx_missing_prov_verified',
          walletId: 'w_cash',
          kind: TransactionKind.expense,
          direction: 'debit',
          amountMinor: 50000,
          sourceKind: TransactionSourceKind.bankWebhook,
          verification: TransactionVerification.verified,
          verificationStatus: 'VERIFIED',
        );

        // Orphan wallet reference (not in wallets & not in archivedWalletIds)
        final orphanTx = makeTx(
          id: 'tx_orphan',
          walletId: 'w_ghost_deleted',
          kind: TransactionKind.expense,
          direction: 'debit',
          amountMinor: 30000,
        );

        // Archived wallet alias transaction -> MUST NOT be flagged as orphan
        final archivedTx = makeTx(
          id: 'tx_archived_ok',
          walletId: 'w_archived_1',
          kind: TransactionKind.expense,
          direction: 'debit',
          amountMinor: 10000,
        );

        // Legacy wallet alias mapped to w_cash
        final aliasedTx = makeTx(
          id: 'tx_alias_cash',
          walletId: 'w_cash_old_alias',
          kind: TransactionKind.income,
          direction: 'credit',
          amountMinor: 50000,
        );

        // Provisional tx leaking ledgerApplied = true
        final leakyProvisional = makeTx(
          id: 'tx_prov_leak',
          walletId: 'w_cash',
          kind: TransactionKind.expense,
          direction: 'debit',
          amountMinor: 25000,
          sourceKind: TransactionSourceKind.androidNotification,
          verification: TransactionVerification.provisional,
          ledgerApplied: true,
        );

        // Partial transfer missing destination audit leg
        final partialAuditTransfer = makeTx(
          id: 'tx_trf_partial_audit',
          walletId: 'w_bank',
          targetWalletId: 'w_cash',
          kind: TransactionKind.transfer,
          direction: 'debit',
          amountMinor: 100000,
        );

        final audits = [
          makeAudit(
            auditId: 'aud_bank_valid',
            txId: 'tx_bank_valid',
            walletId: 'w_bank',
            prev: 1000000,
            delta: 50000,
            status: LedgerVerificationStatuses.verified,
          ),
          // Broken balance equation on forged audit + intentionally missing audit for missingProvBankVerified
          LedgerAuditRecord(
            auditId: 'aud_forged_broken',
            operationId: 'tx_forged_manual_verified',
            transactionId: 'tx_forged_manual_verified',
            walletId: 'w_bank',
            previousBalanceMinor: 1050000,
            deltaAmountMinor: 50000,
            newBalanceMinor: 1099999, // broken equation!
            createdAt: baseTime,
            actorId: 'syn_u1',
            source: 'manual',
            verificationStatus: LedgerVerificationStatuses.verified,
          ),
          makeAudit(
            auditId: 'aud_archived',
            txId: 'tx_archived_ok',
            walletId: 'w_archived_1',
            prev: 50000,
            delta: -10000,
          ),
          makeAudit(
            auditId: 'aud_alias_cash',
            txId: 'tx_alias_cash',
            walletId: 'w_cash',
            prev: 200000,
            delta: 50000,
          ),
          // Only source leg audited for tx_trf_partial_audit; target leg missing!
          makeAudit(
            auditId: 'aud_trf_src_only',
            txId: 'tx_trf_partial_audit',
            walletId: 'w_bank',
            prev: 1100000,
            delta: -100000,
          ),
        ];

        final report = LedgerReconciler.reconcile(
          wallets: wallets,
          transactions: [
            validBankTx,
            forgedManualVerified,
            missingProvBankVerified,
            orphanTx,
            archivedTx,
            aliasedTx,
            leakyProvisional,
            partialAuditTransfer,
          ],
          audits: audits,
          openingBalancesMinor: const {'w_bank': 1000000, 'w_cash': 100000},
          archivedWalletIds: const {'w_archived_1'},
          walletIdAliases: const {'w_cash_old_alias': 'w_cash'},
        );

        // Expected w_bank = 1,000,000 + 50,000 + 50,000 - 100,000 = 1,000,000 (actual 1,500,000 => drift +500,000)
        // Expected w_cash = 100,000 - 50,000 + 50,000 + 100,000 = 200,000 (actual 200,000 => drift 0)
        expect(report.expectedBalancesByWalletId['w_bank'], 1000000);
        expect(report.expectedBalancesByWalletId['w_cash'], 200000);
        expect(report.balanceDrifts.length, 1);
        expect(report.balanceDrifts.first.walletId, 'w_bank');
        expect(report.balanceDrifts.first.driftMinor, 500000);

        expect(report.orphanWalletRefs, equals(['w_ghost_deleted']));
        expect(
          report.missingAuditTxIds,
          containsAll([
            'tx_missing_prov_verified',
            'tx_orphan',
            'tx_trf_partial_audit',
          ]),
        );
        expect(report.brokenAuditIds, contains('aud_forged_broken'));
        expect(report.transferImbalanceTxIds, contains('tx_trf_partial_audit'));
        expect(report.transferConservationValid, isFalse);
        expect(report.unpostedWithLedgerAppliedTxIds, contains('tx_prov_leak'));

        // Forged/legacy verified flagged for audit review WITHOUT mutating original records
        expect(
          report.suspiciousLegacyVerifiedTxIds,
          equals(['tx_forged_manual_verified', 'tx_missing_prov_verified']),
        );
        expect(
          report.suspiciousLegacyVerifiedTxIds,
          isNot(contains('tx_bank_valid')),
        );
        expect(
          forgedManualVerified.verification,
          TransactionVerification.verified,
        );
        expect(validBankTx.verification, TransactionVerification.verified);
        expect(report.isClean, isFalse);
        expect(report.hasCriticalFindings, isTrue);
      },
    );

    test(
      'tryParseAuditMap normalizes legacy ledger_audits fields (txId, deltaMinor, ownerId, createdAtMs, verifiedByBank)',
      () {
        final legacyParsed =
            LedgerReconciler.tryParseAuditMap(<String, dynamic>{
              'id': 'aud_legacy_1',
              'ownerId': 'syn_u1',
              'txId': 'tx_legacy_1',
              'walletId': 'w_bank',
              'previousBalanceMinor': 500000,
              'deltaMinor': -50000,
              'newBalanceMinor': 450000,
              'verificationStatus': 'verifiedByBank',
              'createdAtMs': 1764230400000,
            }, fallbackAuditId: 'fallback_1');

        expect(legacyParsed, isNotNull);
        expect(legacyParsed!.auditId, 'aud_legacy_1');
        expect(legacyParsed.transactionId, 'tx_legacy_1');
        expect(legacyParsed.operationId, 'tx_legacy_1');
        expect(legacyParsed.actorId, 'syn_u1');
        expect(legacyParsed.deltaAmountMinor, -50000);
        expect(
          legacyParsed.verificationStatus,
          LedgerVerificationStatuses.verified,
        );
        expect(legacyParsed.satisfiesBalanceInvariant, isTrue);
      },
    );
  });
}
