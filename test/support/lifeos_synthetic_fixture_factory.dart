import 'dart:math';

/// Deterministic synthetic test fixture factory (`X11.02` — Master Spec v2 E1.1).
///
/// Guarantees:
/// - Zero real user PII, credentials, bank account numbers, or production secrets.
/// - Reproducible across CI/local runs via explicit integer [seed].
/// - Provides independent integer-VND and timezone oracles (never calls the code
///   under test to fabricate its own expected answers).
abstract final class LifeOsSyntheticFixtureFactory {
  /// F01 Identity — Synthetic users, roles, and session actors.
  static SyntheticIdentityPack buildIdentityPack({String prefix = 'syn'}) {
    return SyntheticIdentityPack(
      uidA: '${prefix}_uid_alpha',
      uidB: '${prefix}_uid_beta',
      uidC: '${prefix}_uid_gamma',
      frozenUid: '${prefix}_uid_frozen',
      outsiderUid: '${prefix}_uid_outsider',
      familyId: '${prefix}_fam_primary',
      emailA: '$prefix.alpha@example.test',
      emailB: '$prefix.beta@example.test',
      phoneA: '0900000001',
      phoneB: '0900000002',
    );
  }

  /// F02 Finance — Deterministic seeded ledger sequence with an independent
  /// integer-VND oracle (opening + credits - debits; transfers net to 0).
  static SyntheticLedgerSequence buildLedgerSequence({
    int seed = 20261127,
    int operationCount = 200,
    int walletCount = 4,
  }) {
    assert(walletCount >= 2);
    assert(operationCount >= 1);
    final rng = Random(seed);
    final opening = <String, int>{};
    final expected = <String, int>{};
    for (var i = 0; i < walletCount; i++) {
      final wid = 'syn_wallet_$i';
      final initBal = (i + 1) * 1000000;
      opening[wid] = initBal;
      expected[wid] = initBal;
    }

    final ops = <SyntheticLedgerOp>[];
    final walletIds = opening.keys.toList(growable: false);
    var totalIncome = 0;
    var totalExpense = 0;

    for (var step = 0; step < operationCount; step++) {
      final roll = rng.nextInt(100);
      final amount = (rng.nextInt(250) + 1) * 1000; // 1,000..250,000 VND
      final src = walletIds[rng.nextInt(walletIds.length)];

      if (roll < 35) {
        // Income
        expected[src] = expected[src]! + amount;
        totalIncome += amount;
        ops.add(
          SyntheticLedgerOp(
            operationId: 'syn_op_${seed}_$step',
            kind: 'income',
            direction: 'credit',
            walletId: src,
            amountMinor: amount,
          ),
        );
      } else if (roll < 75) {
        // Expense
        expected[src] = expected[src]! - amount;
        totalExpense += amount;
        ops.add(
          SyntheticLedgerOp(
            operationId: 'syn_op_${seed}_$step',
            kind: 'expense',
            direction: 'debit',
            walletId: src,
            amountMinor: amount,
          ),
        );
      } else {
        // Internal transfer (net system sum = 0, excluded from income/expense)
        final dstCandidates = walletIds.where((w) => w != src).toList();
        final dst = dstCandidates[rng.nextInt(dstCandidates.length)];
        expected[src] = expected[src]! - amount;
        expected[dst] = expected[dst]! + amount;
        ops.add(
          SyntheticLedgerOp(
            operationId: 'syn_op_${seed}_$step',
            kind: 'transfer',
            direction: 'debit',
            walletId: src,
            targetWalletId: dst,
            amountMinor: amount,
          ),
        );
      }
    }

    final openingSum = opening.values.fold<int>(0, (a, b) => a + b);
    final closingSum = expected.values.fold<int>(0, (a, b) => a + b);
    assert(closingSum == openingSum + totalIncome - totalExpense);

    return SyntheticLedgerSequence(
      seed: seed,
      openingBalancesMinor: Map<String, int>.unmodifiable(opening),
      expectedBalancesMinor: Map<String, int>.unmodifiable(expected),
      expectedTotalIncomeMinor: totalIncome,
      expectedTotalExpenseMinor: totalExpense,
      operations: List<SyntheticLedgerOp>.unmodifiable(ops),
    );
  }

  /// F04 Time — Edge-case dates: leap day, month-end clamping, VN UTC+7 midnight
  /// boundaries, and year-end transitions.
  static List<DateTime> buildBoundaryDatesUtc() {
    return <DateTime>[
      DateTime.utc(2024, 2, 29, 16, 59, 59), // Leap day 23:59:59 VN
      DateTime.utc(2024, 2, 29, 17, 0, 0), // 00:00:00 Mar 1 VN
      DateTime.utc(2026, 1, 31, 12, 0, 0), // Month-end Jan 31 -> Feb 28 clamp
      DateTime.utc(2026, 12, 31, 16, 59, 59), // New Year's Eve VN
      DateTime.utc(2026, 12, 31, 17, 0, 0), // 00:00:00 Jan 1, 2027 VN
      DateTime.utc(2026, 3, 8, 9, 30, 0), // US DST spring forward
      DateTime.utc(2026, 11, 1, 8, 30, 0), // US DST fall back
    ];
  }

  /// F07 AI Text — Representative Vietnamese utterances (clear, multi-intent,
  /// negation/correction, ambiguity, and OOD).
  static List<SyntheticAiUtterance> buildVietnameseAiCorpus() {
    return const <SyntheticAiUtterance>[
      SyntheticAiUtterance(
        text: 'Trưa nay ăn cơm 45 nghìn',
        expectedIntent: 'expense',
        expectedAmountMinor: 45000,
        requiresClarification: false,
      ),
      SyntheticAiUtterance(
        text: 'Mẹ gửi hai triệu',
        expectedIntent: 'income',
        expectedAmountMinor: 2000000,
        requiresClarification: false,
      ),
      SyntheticAiUtterance(
        text: 'Chuyển 500k từ tiền mặt sang ngân hàng',
        expectedIntent: 'transfer',
        expectedAmountMinor: 500000,
        requiresClarification: false,
      ),
      SyntheticAiUtterance(
        text: 'Không phải 500k, chỉ 50k',
        expectedIntent: 'correction',
        expectedAmountMinor: 50000,
        requiresClarification: false,
      ),
      SyntheticAiUtterance(
        text: 'Hôm qua đổ xăng, không nhớ hết bao nhiêu',
        expectedIntent: 'expense',
        expectedAmountMinor: null,
        requiresClarification: true,
      ),
      SyntheticAiUtterance(
        text: 'Thời tiết Hà Nội cuối tuần thế nào',
        expectedIntent: 'ood',
        expectedAmountMinor: null,
        requiresClarification: true,
      ),
    ];
  }
}

class SyntheticIdentityPack {
  final String uidA;
  final String uidB;
  final String uidC;
  final String frozenUid;
  final String outsiderUid;
  final String familyId;
  final String emailA;
  final String emailB;
  final String phoneA;
  final String phoneB;

  const SyntheticIdentityPack({
    required this.uidA,
    required this.uidB,
    required this.uidC,
    required this.frozenUid,
    required this.outsiderUid,
    required this.familyId,
    required this.emailA,
    required this.emailB,
    required this.phoneA,
    required this.phoneB,
  });
}

class SyntheticLedgerOp {
  final String operationId;
  final String kind;
  final String direction;
  final String walletId;
  final String? targetWalletId;
  final int amountMinor;

  const SyntheticLedgerOp({
    required this.operationId,
    required this.kind,
    required this.direction,
    required this.walletId,
    this.targetWalletId,
    required this.amountMinor,
  });
}

class SyntheticLedgerSequence {
  final int seed;
  final Map<String, int> openingBalancesMinor;
  final Map<String, int> expectedBalancesMinor;
  final int expectedTotalIncomeMinor;
  final int expectedTotalExpenseMinor;
  final List<SyntheticLedgerOp> operations;

  const SyntheticLedgerSequence({
    required this.seed,
    required this.openingBalancesMinor,
    required this.expectedBalancesMinor,
    required this.expectedTotalIncomeMinor,
    required this.expectedTotalExpenseMinor,
    required this.operations,
  });
}

class SyntheticAiUtterance {
  final String text;
  final String expectedIntent;
  final int? expectedAmountMinor;
  final bool requiresClarification;

  const SyntheticAiUtterance({
    required this.text,
    required this.expectedIntent,
    required this.expectedAmountMinor,
    required this.requiresClarification,
  });
}
