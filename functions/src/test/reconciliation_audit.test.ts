import * as assert from "node:assert/strict";
import { performance } from "node:perf_hooks";
import { describe, it } from "node:test";
import {
  CanonicalTransactionRecord,
  FcmMulticastResult,
  FcmPushSender,
  RealtimeBankingCoordinator,
  WalletRecord
} from "../bankingEngine";
import { resolveBankCapability } from "../capabilities";
import { SerializedMemoryBankingStore } from "../memoryStore";
import {
  MemoryPeriodicAuditDataSource,
  PeriodicAuditInput,
  ServerSourceEventAuditRecord,
  assertAuditReportZeroPii,
  executeBoundedPerUidReconciliationAudit,
  redactAuditIdentifier,
  runPeriodicLedgerReconciliationAudit
} from "../reconciliationAudit";
import { InboxEventRecord, NotificationOutboxRecord, ValidatedSePayWebhookPayload } from "../schema";
import { computeHmacSha256Hex } from "../security";

const TEST_SECRET = "lifeos_test_audit_webhook_secret_2026_secure";

class TestNoopFcmSender implements FcmPushSender {
  async sendToUserDevices(params: {
    tokens: readonly string[];
    notificationId: string;
    title: string;
    body: string;
    lockscreenPrivate: boolean;
    soundEnabled: boolean;
    data: Record<string, string>;
  }): Promise<FcmMulticastResult> {
    return {
      successCount: params.tokens.length,
      failureCount: 0,
      invalidTokens: [],
      succeededTokens: [...params.tokens],
      failedTokens: {}
    };
  }
}

function makePayload(overrides: Partial<ValidatedSePayWebhookPayload> = {}): ValidatedSePayWebhookPayload {
  return {
    id: overrides.id ?? 1001,
    gateway: overrides.gateway ?? "Vietcombank",
    transactionDate: overrides.transactionDate ?? "2026-11-27 10:00:00",
    occurredAtMs: overrides.occurredAtMs ?? Date.parse("2026-11-27T10:00:00+07:00"),
    accountNumber: overrides.accountNumber ?? "•••• 8888",
    subAccount: overrides.subAccount ?? "",
    code: overrides.code ?? null,
    content: overrides.content ?? "Chuyen khoan noi bo",
    transferType: overrides.transferType ?? "in",
    direction: overrides.direction ?? "credit",
    description: overrides.description ?? "Giao dich ngan hang",
    transferAmount: overrides.transferAmount ?? 100_000,
    accumulatedMinor: overrides.accumulatedMinor !== undefined ? overrides.accumulatedMinor : 1_100_000,
    balanceType: overrides.balanceType ?? "observedBankBalance",
    referenceCode: overrides.referenceCode ?? "FT26331001"
  };
}

function makeSyntheticDataset(params: {
  ownerId: string;
  count: number;
  windowStartMs: number;
  openingBalanceMinor?: number;
}): {
  inboxEvents: InboxEventRecord[];
  serverSourceEvents: ServerSourceEventAuditRecord[];
  canonicalTransactions: CanonicalTransactionRecord[];
  notificationOutbox: NotificationOutboxRecord[];
  wallets: WalletRecord[];
  openingBalancesMinor: Record<string, number>;
} {
  const { ownerId, count, windowStartMs } = params;
  const openingVcb = params.openingBalanceMinor ?? 50_000_000;
  const openingTpb = 20_000_000;
  let runningVcb = openingVcb;
  let runningTpb = openingTpb;

  const inboxEvents: InboxEventRecord[] = [];
  const serverSourceEvents: ServerSourceEventAuditRecord[] = [];
  const canonicalTransactions: CanonicalTransactionRecord[] = [];
  const notificationOutbox: NotificationOutboxRecord[] = [];

  for (let i = 0; i < count; i++) {
    const isVcb = i % 2 === 0;
    const walletId = isVcb ? "wallet_vcb" : "wallet_tpb";
    const connectionId = isVcb ? "conn_vcb_1" : "conn_tpb_1";
    const bankCode = isVcb ? "VCB" : "TPB";
    const bankName = isVcb ? "Vietcombank" : "TPBank";
    const direction: "credit" | "debit" = isVcb ? "credit" : i % 4 === 1 ? "credit" : "debit";
    const amountMinor = 10_000 + ((i % 25) * 1_000);
    const delta = direction === "credit" ? amountMinor : -amountMinor;

    if (isVcb) {
      runningVcb += delta;
    } else {
      runningTpb += delta;
    }
    const balanceAfter = isVcb ? runningVcb : runningTpb;
    const occurredAtMs = windowStartMs + i * 100;
    const receivedAtMs = occurredAtMs + 10;
    const extId = String(1_000_000 + i);
    const providerEventKey = `sepay_${connectionId}_${extId}`;
    const txId = `ver_tx_${i}`;
    const outboxId = `notif_${i}`;

    inboxEvents.push({
      providerEventKey,
      provider: "sepay",
      externalTransactionId: extId,
      connectionId,
      ownerId,
      walletId,
      grantVersion: 1,
      state: "PROCESSED",
      status: "processed",
      linkedTransactionId: txId,
      payload: makePayload({
        id: Number(extId),
        gateway: bankName,
        occurredAtMs,
        transferType: direction === "credit" ? "in" : "out",
        direction,
        transferAmount: amountMinor,
        accumulatedMinor: balanceAfter,
        referenceCode: `REF_${i}`
      }),
      receivedAtMs,
      updatedAtMs: receivedAtMs
    });

    serverSourceEvents.push({
      ownerId,
      eventKey: providerEventKey,
      linkedTransactionId: txId,
      connectionId,
      source: "sepay_webhook",
      status: "verified_processed",
      receivedAtMs
    });

    canonicalTransactions.push({
      id: txId,
      ownerId,
      walletId,
      walletName: bankName,
      connectionId,
      sourceProvider: "sepay",
      sourceKind: "bankWebhook",
      externalTransactionId: extId,
      referenceCode: `REF_${i}`,
      kind: direction === "credit" ? "income" : "expense",
      direction,
      amountMinor,
      currencyCode: "VND",
      bankCode,
      accountMasked: "•••• 8888",
      merchant: "Merchant Synthetic",
      description: `Synthetic tx ${i}`,
      categoryName: direction === "credit" ? "Thu nhập khác" : "Chi tiêu khác",
      occurredAtMs,
      receivedAtMs,
      monthKey: "2026-11",
      verification: "verified",
      verificationStatus: "VERIFIED",
      reconciliationStatus: "canonical_verified",
      sourceEventKey: providerEventKey,
      crossSourceFingerprint: `cfp_${i}`,
      softWindowFingerprint: `sfp_${i}`,
      balanceAfterMinor: balanceAfter,
      balanceType: "observedBankBalance",
      ledgerApplied: true,
      isVehicleMaintenanceHint: false,
      isRecurringCandidate: false,
      createdAtMs: receivedAtMs,
      updatedAtMs: receivedAtMs
    });

    const outboxState =
      i % 10 === 0 ? "SUPPRESSED_BY_PREFS" : i % 7 === 0 ? "NO_ACTIVE_DEVICES" : "DELIVERED";
    notificationOutbox.push({
      id: outboxId,
      ownerId,
      transactionId: txId,
      walletId,
      connectionId,
      direction,
      amountMinor,
      bankCode,
      bankName,
      accountMasked: "•••• 8888",
      content: `Synthetic notif ${i}`,
      occurredAtMs,
      verificationStatus: "VERIFIED",
      state: outboxState,
      attemptCount: 1,
      version: 2,
      createdAtMs: receivedAtMs,
      updatedAtMs: receivedAtMs
    });
  }

  const lastTimestamp = windowStartMs + count * 100;
  const wallets: WalletRecord[] = [
    {
      id: "wallet_vcb",
      ownerId,
      name: "Vietcombank",
      balanceMinor: runningVcb,
      isEstimatedBalance: false,
      lastObservedBalanceAtEpochMs: lastTimestamp,
      updatedAtMs: lastTimestamp
    },
    {
      id: "wallet_tpb",
      ownerId,
      name: "TPBank",
      balanceMinor: runningTpb,
      isEstimatedBalance: false,
      lastObservedBalanceAtEpochMs: lastTimestamp,
      updatedAtMs: lastTimestamp
    }
  ];

  return {
    inboxEvents,
    serverSourceEvents,
    canonicalTransactions,
    notificationOutbox,
    wallets,
    openingBalancesMinor: {
      wallet_vcb: openingVcb,
      wallet_tpb: openingTpb
    }
  };
}

describe("X03.04 — Periodic Ledger Reconciliation Audit", () => {
  const windowStartMs = Date.parse("2026-11-27T08:00:00+07:00");

  it("1. Benchmarks 10,000 synthetic events with 0 discrepancies, read-only guarantee & 0 PII", (t) => {
    const count = 10_000;
    const ownerId = "uid_synthetic_benchmark_10k";
    const dataset = makeSyntheticDataset({ ownerId, count, windowStartMs });
    const windowEndMs = windowStartMs + count * 100 + 5_000;

    const initialBalances = new Map(dataset.wallets.map((w) => [w.id, w.balanceMinor]));

    const t0 = performance.now();
    const report = runPeriodicLedgerReconciliationAudit({
      ownerId,
      windowStartMs,
      windowEndMs,
      maxBatchSize: 20_000,
      ...dataset
    });
    const elapsedMs = performance.now() - t0;
    t.diagnostic(`10,000-event periodic reconciliation audit completed in ${elapsedMs.toFixed(2)}ms`);

    assert.equal(report.readOnly, true);
    assert.equal(report.partial, false);
    assert.equal(report.hasDiscrepancies, false);
    assert.equal(report.alertRecommended, false);
    assert.deepEqual(report.discrepancies, []);
    assert.equal(report.counts.walletsChecked, 2);
    assert.equal(report.counts.inboxScanned, count);
    assert.equal(report.counts.inboxProcessed, count);
    assert.equal(report.counts.serverSourceEventsScanned, count);
    assert.equal(report.counts.canonicalTransactionsScanned, count);
    assert.equal(report.counts.notificationOutboxScanned, count);
    assert.equal(report.counts.discrepancyTotal, 0);
    assert.equal(report.oldestPendingInboxAgeMs, 0);
    assert.equal(report.oldestPendingOutboxAgeMs, 0);

    // Read-only invariant: input wallet balances were never mutated
    for (const w of dataset.wallets) {
      assert.equal(w.balanceMinor, initialBalances.get(w.id));
    }

    const piiCheck = assertAuditReportZeroPii(report, [
      ownerId,
      "wallet_vcb",
      "wallet_tpb",
      "Vietcombank",
      "TPBank",
      "Merchant Synthetic"
    ]);
    assert.equal(piiCheck.clean, true, `Unexpected PII leaks: ${piiCheck.violations.join(",")}`);
  });

  it("2. Accurately detects all 5 discrepancy types without modifying balances or ledger records", () => {
    const ownerId = "uid_fault_injection";
    const windowEndMs = windowStartMs + 1_200_000; // +20 min
    const slaMs = 300_000; // 5 min

    const dataset = makeSyntheticDataset({ ownerId, count: 4, windowStartMs, openingBalanceMinor: 1_000_000 });
    const vcbWallet = dataset.wallets.find((w) => w.id === "wallet_vcb")!;
    const tpbWallet = dataset.wallets.find((w) => w.id === "wallet_tpb")!;

    // Discrepancy 1a: missingCanonicalTx via PROCESSED inbox whose tx was deleted (and its serverSourceEvent)
    const missingFromBothTxId = dataset.canonicalTransactions[0].id;
    dataset.canonicalTransactions.splice(0, 1);
    // Keep outbox[0] pointing to missingFromBothTxId -> also triggers orphanedOutbox (OUTBOX_MISSING_CANONICAL_TX)

    // Discrepancy 1b: missingCanonicalTx via standalone serverSourceEvent
    dataset.serverSourceEvents.push({
      ownerId,
      eventKey: "sepay_conn_vcb_1_999001",
      linkedTransactionId: "ver_missing_only_source_ev",
      connectionId: "conn_vcb_1",
      source: "sepay_webhook",
      status: "verified_processed",
      receivedAtMs: windowStartMs + 20_000
    });

    // Discrepancy 1c: missingCanonicalTx via PROCESSED inbox lacking linkedTransactionId
    dataset.inboxEvents.push({
      providerEventKey: "sepay_conn_vcb_1_999002",
      provider: "sepay",
      externalTransactionId: "999002",
      connectionId: "conn_vcb_1",
      ownerId,
      walletId: "wallet_vcb",
      state: "PROCESSED",
      payload: makePayload({ id: 999002, occurredAtMs: windowStartMs + 25_000 }),
      receivedAtMs: windowStartMs + 25_000,
      updatedAtMs: windowStartMs + 25_000
    });

    // Discrepancy 2a: duplicateSourceEvent via same sourceEventKey
    const baseTx = dataset.canonicalTransactions[0];
    dataset.canonicalTransactions.push({
      ...baseTx,
      id: "ver_tx_dup_key",
      ledgerApplied: false,
      receivedAtMs: windowStartMs + 30_000
    });

    // Discrepancy 2b: duplicateSourceEvent via same externalTransactionId but different sourceEventKey
    const baseTx2 = dataset.canonicalTransactions[1];
    dataset.canonicalTransactions.push({
      ...baseTx2,
      id: "ver_tx_dup_ext_only",
      sourceEventKey: "android_unmerged_key_xyz",
      sourceProvider: "android_device",
      sourceKind: "androidNotification",
      ledgerApplied: false,
      receivedAtMs: windowStartMs + 35_000
    });

    // Also add a REJECTED duplicate & manual empty-key tx -> MUST NOT trigger duplicateSourceEvent
    dataset.canonicalTransactions.push(
      {
        ...baseTx2,
        id: "ver_tx_rejected_ignore",
        verification: "rejected",
        verificationStatus: "REJECTED",
        ledgerApplied: false,
        receivedAtMs: windowStartMs + 36_000
      },
      {
        ...baseTx2,
        id: "manual_1",
        sourceProvider: "manual",
        sourceKind: "manual",
        sourceEventKey: "",
        externalTransactionId: undefined,
        ledgerApplied: false,
        receivedAtMs: windowStartMs + 37_000
      },
      {
        ...baseTx2,
        id: "manual_2",
        sourceProvider: "manual",
        sourceKind: "manual",
        sourceEventKey: "",
        externalTransactionId: undefined,
        ledgerApplied: false,
        receivedAtMs: windowStartMs + 38_000
      }
    );

    // Discrepancy 3a: walletBalanceDrift via ledger equation mismatch (vcbWallet missing tx[0] delta & wrong balance)
    const driftedVcbWallet: WalletRecord = {
      ...vcbWallet,
      balanceMinor: vcbWallet.balanceMinor + 250_000
    };
    // Discrepancy 3b: walletBalanceDrift on tpbWallet via observedBankBalanceMinor mismatch
    const observedDivergentSnapshot = {
      observedBankBalanceMinor: tpbWallet.balanceMinor + 500_000,
      observedAtMs: windowEndMs
    };

    // Discrepancy 4: stuckInboxOverSla (PENDING_PROCESSING + FAILED_RETRYABLE over 5m SLA) + 1 fresh PENDING within SLA
    dataset.inboxEvents.push(
      {
        providerEventKey: "sepay_conn_vcb_1_stuck_pending",
        provider: "sepay",
        externalTransactionId: "880001",
        connectionId: "conn_vcb_1",
        ownerId,
        walletId: "wallet_vcb",
        state: "PENDING_PROCESSING",
        payload: makePayload({ id: 880001 }),
        receivedAtMs: windowEndMs - 600_000, // 10 min ago > 5 min SLA
        updatedAtMs: windowEndMs - 600_000
      },
      {
        providerEventKey: "sepay_conn_vcb_1_stuck_retry",
        provider: "sepay",
        externalTransactionId: "880002",
        connectionId: "conn_vcb_1",
        ownerId,
        walletId: "wallet_vcb",
        state: "FAILED_RETRYABLE",
        payload: makePayload({ id: 880002 }),
        receivedAtMs: windowEndMs - 400_000, // 6m40s > 5 min SLA
        updatedAtMs: windowEndMs - 350_000
      },
      {
        providerEventKey: "sepay_conn_vcb_1_fresh_pending",
        provider: "sepay",
        externalTransactionId: "880003",
        connectionId: "conn_vcb_1",
        ownerId,
        walletId: "wallet_vcb",
        state: "PENDING_PROCESSING",
        payload: makePayload({ id: 880003 }),
        receivedAtMs: windowEndMs - 10_000, // 10s <= 5 min SLA -> NOT stuck
        updatedAtMs: windowEndMs - 10_000
      }
    );

    // Discrepancy 5: orphanedOutbox (expired DISPATCHING lease + overdue FAILED_RETRYABLE; plus valid active DISPATCHING)
    const validTxId = dataset.canonicalTransactions[0].id;
    dataset.notificationOutbox.push(
      {
        id: "notif_stuck_dispatching",
        ownerId,
        transactionId: validTxId,
        walletId: "wallet_tpb",
        connectionId: "conn_tpb_1",
        direction: "credit",
        amountMinor: 50_000,
        bankCode: "TPB",
        bankName: "TPBank",
        accountMasked: "•••• 8888",
        content: "Test",
        occurredAtMs: windowStartMs + 50_000,
        verificationStatus: "VERIFIED",
        state: "DISPATCHING",
        attemptCount: 1,
        version: 2,
        leaseOwner: "crashed_worker",
        leaseExpiresAtMs: windowEndMs - 60_000, // lease expired!
        createdAtMs: windowEndMs - 120_000,
        updatedAtMs: windowEndMs - 120_000
      },
      {
        id: "notif_overdue_retryable",
        ownerId,
        transactionId: validTxId,
        walletId: "wallet_tpb",
        connectionId: "conn_tpb_1",
        direction: "credit",
        amountMinor: 50_000,
        bankCode: "TPB",
        bankName: "TPBank",
        accountMasked: "•••• 8888",
        content: "Test",
        occurredAtMs: windowStartMs + 55_000,
        verificationStatus: "VERIFIED",
        state: "FAILED_RETRYABLE",
        attemptCount: 2,
        version: 3,
        nextRetryAtMs: windowEndMs - 90_000, // retry deadline passed!
        createdAtMs: windowEndMs - 400_000,
        updatedAtMs: windowEndMs - 300_000
      },
      {
        id: "notif_active_dispatching_ok",
        ownerId,
        transactionId: validTxId,
        walletId: "wallet_tpb",
        connectionId: "conn_tpb_1",
        direction: "credit",
        amountMinor: 50_000,
        bankCode: "TPB",
        bankName: "TPBank",
        accountMasked: "•••• 8888",
        content: "Test",
        occurredAtMs: windowEndMs - 5_000,
        verificationStatus: "VERIFIED",
        state: "DISPATCHING",
        attemptCount: 1,
        version: 2,
        leaseOwner: "live_worker",
        leaseExpiresAtMs: windowEndMs + 55_000, // active lease!
        createdAtMs: windowEndMs - 5_000,
        updatedAtMs: windowEndMs - 5_000
      }
    );

    const report = runPeriodicLedgerReconciliationAudit({
      ownerId,
      windowStartMs,
      windowEndMs,
      slaMs,
      openingBalancesMinor: dataset.openingBalancesMinor,
      observedBalancesByWalletId: {
        wallet_tpb: observedDivergentSnapshot
      },
      inboxEvents: dataset.inboxEvents,
      serverSourceEvents: dataset.serverSourceEvents,
      canonicalTransactions: dataset.canonicalTransactions,
      notificationOutbox: dataset.notificationOutbox,
      wallets: [driftedVcbWallet, tpbWallet]
    });

    assert.equal(report.hasDiscrepancies, true);
    assert.equal(report.alertRecommended, true);
    assert.deepEqual(report.counts.discrepancyByType, {
      missingCanonicalTx: 3,
      duplicateSourceEvent: 2,
      walletBalanceDrift: 2,
      stuckInboxOverSla: 2,
      orphanedOutbox: 3 // notif_0 (missing tx) + notif_stuck_dispatching + notif_overdue_retryable
    });
    assert.equal(report.oldestPendingInboxAgeMs, 600_000);
    assert.equal(report.oldestPendingOutboxAgeMs, 400_000);

    // Every discrepancy is REVIEW_ONLY and uses redacted hashes
    const missingTargetHashes = report.discrepancies
      .filter((d) => d.type === "missingCanonicalTx")
      .map((d) => d.targetRefHash);
    assert.ok(missingTargetHashes.includes(redactAuditIdentifier(missingFromBothTxId)));
    assert.ok(missingTargetHashes.includes(redactAuditIdentifier("ver_missing_only_source_ev")));
    assert.ok(missingTargetHashes.includes(redactAuditIdentifier("event:sepay_conn_vcb_1_999002")));

    for (const d of report.discrepancies) {
      assert.equal(d.action, "REVIEW_ONLY");
    }
  });

  it("3. Handles window boundaries, race new events, cross-boundary skew & M9 stale backfill cleanly", () => {
    const ownerId = "uid_boundary_race";
    const windowEndMs = windowStartMs + 600_000;
    const dataset = makeSyntheticDataset({ ownerId, count: 4, windowStartMs, openingBalanceMinor: 1_000_000 });

    // M9 historical stale tx inside window: ledgerApplied=true + balanceObservationSkippedStale=true
    // MUST NOT cause walletBalanceDrift!
    dataset.canonicalTransactions.push({
      ...dataset.canonicalTransactions[0],
      id: "ver_tx_m9_stale",
      externalTransactionId: "999123",
      sourceEventKey: "sepay_conn_vcb_1_999123",
      amountMinor: 750_000,
      balanceAfterMinor: 49_000_000,
      balanceObservationSkippedStale: true,
      ledgerApplied: true,
      occurredAtMs: windowStartMs - 86_400_000, // yesterday
      receivedAtMs: windowStartMs + 50
    });

    // Cross-boundary skew: inbox arrived right at windowEndMs - 5ms, processed right after at windowEndMs + 5ms
    dataset.inboxEvents.push({
      providerEventKey: "sepay_conn_vcb_1_cross_skew",
      provider: "sepay",
      externalTransactionId: "777001",
      connectionId: "conn_vcb_1",
      ownerId,
      walletId: "wallet_vcb",
      state: "PROCESSED",
      linkedTransactionId: "ver_tx_cross_skew",
      payload: makePayload({ id: 777001 }),
      receivedAtMs: windowEndMs - 5,
      updatedAtMs: windowEndMs + 5
    });
    dataset.canonicalTransactions.push({
      ...dataset.canonicalTransactions[0],
      id: "ver_tx_cross_skew",
      externalTransactionId: "777001",
      sourceEventKey: "sepay_conn_vcb_1_777001",
      amountMinor: 300_000,
      receivedAtMs: windowEndMs + 5, // outside windowEndMs, does NOT affect window wallet balance snapshot
      occurredAtMs: windowEndMs + 5
    });

    // Race new event arriving strictly AFTER windowEndMs (e.g. webhook + unlinked/incomplete state at windowEndMs + 100ms)
    dataset.inboxEvents.push(
      {
        providerEventKey: "sepay_conn_vcb_1_race_after_window",
        provider: "sepay",
        externalTransactionId: "777002",
        connectionId: "conn_vcb_1",
        ownerId,
        walletId: "wallet_vcb",
        state: "PROCESSED",
        linkedTransactionId: "ver_tx_never_committed_yet", // after window -> MUST be ignored!
        payload: makePayload({ id: 777002 }),
        receivedAtMs: windowEndMs + 100,
        updatedAtMs: windowEndMs + 100
      },
      // Pre-window old stuck inbox (< windowStartMs) -> outside bounded window
      {
        providerEventKey: "sepay_conn_vcb_1_pre_window",
        provider: "sepay",
        externalTransactionId: "777000",
        connectionId: "conn_vcb_1",
        ownerId,
        walletId: "wallet_vcb",
        state: "PENDING_PROCESSING",
        payload: makePayload({ id: 777000 }),
        receivedAtMs: windowStartMs - 1,
        updatedAtMs: windowStartMs - 1
      },
      // In-flight fresh event right before windowEndMs (age = 10ms < SLA)
      {
        providerEventKey: "sepay_conn_vcb_1_inflight_ok",
        provider: "sepay",
        externalTransactionId: "777003",
        connectionId: "conn_vcb_1",
        ownerId,
        walletId: "wallet_vcb",
        state: "PENDING_PROCESSING",
        payload: makePayload({ id: 777003 }),
        receivedAtMs: windowEndMs - 10,
        updatedAtMs: windowEndMs - 10
      }
    );

    dataset.notificationOutbox.push({
      ...dataset.notificationOutbox[0],
      id: "notif_race_after",
      transactionId: "ver_tx_never_committed_yet",
      state: "DISPATCHING",
      createdAtMs: windowEndMs + 200,
      updatedAtMs: windowEndMs + 200
    });

    const report = runPeriodicLedgerReconciliationAudit({
      ownerId,
      windowStartMs,
      windowEndMs,
      slaMs: 300_000,
      ...dataset
    });

    assert.equal(report.hasDiscrepancies, false, JSON.stringify(report.discrepancies));
    assert.equal(report.counts.inboxScanned, 6); // 4 base + cross_skew + inflight_ok
    assert.equal(report.counts.notificationOutboxScanned, 4);
    assert.equal(report.oldestPendingInboxAgeMs, 10);
  });

  it("4. Guarantees idempotent deterministic rerun across repeated calls and shuffled input order", () => {
    const ownerId = "uid_idempotent_check";
    const windowEndMs = windowStartMs + 900_000;
    const dataset = makeSyntheticDataset({ ownerId, count: 50, windowStartMs });
    dataset.canonicalTransactions.splice(10, 1); // inject missing tx + orphaned outbox
    dataset.wallets[0] = { ...dataset.wallets[0], balanceMinor: dataset.wallets[0].balanceMinor + 123_456 };

    const input: PeriodicAuditInput = {
      ownerId,
      windowStartMs,
      windowEndMs,
      ...dataset
    };

    const run1 = runPeriodicLedgerReconciliationAudit(input);
    const run2 = runPeriodicLedgerReconciliationAudit(input);
    const runShuffled = runPeriodicLedgerReconciliationAudit({
      ...input,
      inboxEvents: [...dataset.inboxEvents].reverse(),
      serverSourceEvents: [...dataset.serverSourceEvents].reverse(),
      canonicalTransactions: [...dataset.canonicalTransactions].reverse(),
      notificationOutbox: [...dataset.notificationOutbox].reverse(),
      wallets: [...dataset.wallets].reverse()
    });

    assert.deepEqual(run1, run2);
    assert.deepEqual(run1, runShuffled);
  });

  it("5. Bounds partial jobs via maxBatchSize without false walletBalanceDrift", () => {
    const ownerId = "uid_partial_batch";
    const dataset = makeSyntheticDataset({ ownerId, count: 250, windowStartMs });
    const windowEndMs = windowStartMs + 300_000;

    const report = runPeriodicLedgerReconciliationAudit({
      ownerId,
      windowStartMs,
      windowEndMs,
      maxBatchSize: 100,
      ...dataset
    });

    assert.equal(report.partial, true);
    assert.equal(report.ledgerBalanceCheckSkippedPartial, true);
    assert.deepEqual(report.truncatedCollections, [
      "canonicalTransactions",
      "inboxEvents",
      "notificationOutbox",
      "serverSourceEvents"
    ]);
    assert.equal(report.counts.inboxScanned, 100);
    assert.equal(report.counts.serverSourceEventsScanned, 100);
    assert.equal(report.counts.canonicalTransactionsScanned, 100);
    assert.equal(report.counts.notificationOutboxScanned, 100);
    // Point lookup still knows all provided txs, and truncated ledger skips partial balance sum
    assert.equal(report.hasDiscrepancies, false, JSON.stringify(report.discrepancies));
    assert.ok(report.resumeCursors.inboxEvents);
    assert.ok(report.resumeCursors.canonicalTransactions);

    // Even on a partial batch, explicit observedBalancesByWalletId drift MUST still be detected
    const partialWithObservedDrift = runPeriodicLedgerReconciliationAudit({
      ownerId,
      windowStartMs,
      windowEndMs,
      maxBatchSize: 100,
      observedBalancesByWalletId: {
        wallet_vcb: {
          observedBankBalanceMinor: dataset.wallets[0].balanceMinor + 100_000,
          observedAtMs: windowEndMs
        }
      },
      ...dataset
    });
    assert.equal(partialWithObservedDrift.partial, true);
    assert.equal(partialWithObservedDrift.counts.discrepancyByType.walletBalanceDrift, 1);
  });

  it("6. Guarantees 0 PII in serialized JSON output even with sensitive PII embedded across all inputs", () => {
    const piiOwnerId = "nguyen.van.minh@gmail.com_0912345678";
    const piiWalletId = "wallet_1017588888999_minh";
    const piiAccount = "1017588888999";
    const piiName = "NGUYEN VAN MINH";
    const piiEmail = "minh.nguyen@gmail.com";
    const piiPhone = "0912345678";
    const piiMemo = "NGUYEN VAN MINH chuyen tien mua nha 0912345678 minh.nguyen@gmail.com";
    const windowEndMs = windowStartMs + 900_000;

    const piiTx: CanonicalTransactionRecord = {
      id: "tx_1017588888999_NGUYEN_VAN_MINH",
      ownerId: piiOwnerId,
      walletId: piiWalletId,
      walletName: `VCB ${piiName} ${piiAccount}`,
      connectionId: `conn_${piiAccount}`,
      sourceProvider: "sepay",
      sourceKind: "bankWebhook",
      externalTransactionId: "555111",
      referenceCode: `FT_${piiAccount}`,
      kind: "income",
      direction: "credit",
      amountMinor: 500_000,
      currencyCode: "VND",
      bankCode: "VCB",
      accountMasked: "•••• 8999",
      accountTail: "8999",
      counterpartyDisplay: piiName,
      merchant: piiName,
      description: piiMemo,
      categoryName: "Thu nhập khác",
      occurredAtMs: windowStartMs + 10_000,
      receivedAtMs: windowStartMs + 10_000,
      monthKey: "2026-11",
      verification: "verified",
      verificationStatus: "VERIFIED",
      reconciliationStatus: "canonical_verified",
      sourceEventKey: `sepay_${piiAccount}_555111`,
      crossSourceFingerprint: "cfp_pii",
      softWindowFingerprint: "sfp_pii",
      balanceAfterMinor: 500_000,
      balanceType: "observedBankBalance",
      ledgerApplied: true,
      isVehicleMaintenanceHint: false,
      isRecurringCandidate: false,
      createdAtMs: windowStartMs + 10_000,
      updatedAtMs: windowStartMs + 10_000
    };

    const report = runPeriodicLedgerReconciliationAudit({
      ownerId: piiOwnerId,
      windowStartMs,
      windowEndMs,
      slaMs: 60_000,
      inboxEvents: [
        {
          providerEventKey: `sepay_${piiAccount}_missing_tx`,
          provider: "sepay",
          externalTransactionId: "555112",
          connectionId: `conn_${piiAccount}`,
          ownerId: piiOwnerId,
          walletId: piiWalletId,
          state: "PROCESSED",
          linkedTransactionId: `tx_missing_${piiEmail}_${piiPhone}`,
          payload: makePayload({
            id: 555112,
            accountNumber: piiAccount,
            content: piiMemo,
            description: piiMemo
          }),
          receivedAtMs: windowStartMs + 20_000,
          updatedAtMs: windowStartMs + 20_000
        },
        {
          providerEventKey: `sepay_${piiAccount}_stuck`,
          provider: "sepay",
          externalTransactionId: "555113",
          connectionId: `conn_${piiAccount}`,
          ownerId: piiOwnerId,
          walletId: piiWalletId,
          state: "PENDING_PROCESSING",
          payload: makePayload({
            id: 555113,
            accountNumber: piiAccount,
            content: piiMemo
          }),
          receivedAtMs: windowStartMs + 1_000, // age 899s > 60s
          updatedAtMs: windowStartMs + 1_000
        }
      ],
      serverSourceEvents: [
        {
          ownerId: piiOwnerId,
          eventKey: `sepay_${piiAccount}_sev_missing`,
          linkedTransactionId: `tx_missing_${piiAccount}`,
          connectionId: `conn_${piiAccount}`,
          source: "sepay_webhook",
          status: "verified_processed",
          receivedAtMs: windowStartMs + 25_000
        }
      ],
      canonicalTransactions: [
        piiTx,
        { ...piiTx, id: `dup_${piiTx.id}`, ledgerApplied: false }
      ],
      notificationOutbox: [
        {
          id: `notif_${piiAccount}_${piiPhone}`,
          ownerId: piiOwnerId,
          transactionId: `tx_missing_${piiPhone}`,
          walletId: piiWalletId,
          connectionId: `conn_${piiAccount}`,
          direction: "credit",
          amountMinor: 500_000,
          bankCode: "VCB",
          bankName: "Vietcombank",
          accountMasked: "•••• 8999",
          content: piiMemo,
          occurredAtMs: windowStartMs + 30_000,
          verificationStatus: "VERIFIED",
          state: "DISPATCHING",
          attemptCount: 1,
          version: 1,
          leaseExpiresAtMs: windowStartMs + 60_000,
          createdAtMs: windowStartMs + 30_000,
          updatedAtMs: windowStartMs + 30_000
        }
      ],
      wallets: [
        {
          id: piiWalletId,
          ownerId: piiOwnerId,
          name: `Ví ${piiName}`,
          balanceMinor: 999_000, // drift!
          isEstimatedBalance: false,
          maskedAccount: "•••• 8999",
          updatedAtMs: windowEndMs
        }
      ]
    });

    assert.equal(report.counts.discrepancyByType.missingCanonicalTx, 2);
    assert.equal(report.counts.discrepancyByType.duplicateSourceEvent, 1);
    assert.equal(report.counts.discrepancyByType.walletBalanceDrift, 1);
    assert.equal(report.counts.discrepancyByType.stuckInboxOverSla, 1);
    assert.equal(report.counts.discrepancyByType.orphanedOutbox, 1);

    const piiAudit = assertAuditReportZeroPii(report, [
      piiOwnerId,
      piiWalletId,
      piiAccount,
      piiName,
      piiEmail,
      piiPhone,
      piiMemo,
      "8999",
      "555111",
      "555112",
      "555113",
      piiTx.id
    ]);
    assert.equal(piiAudit.clean, true, `PII detected in audit report: ${piiAudit.violations.join(",")}`);
  });

  it("7. Integrates end-to-end with RealtimeBankingCoordinator, SerializedMemoryBankingStore & multi-UID isolation", async () => {
    const store = new SerializedMemoryBankingStore();
    const coordinator = new RealtimeBankingCoordinator(store, new TestNoopFcmSender(), () => TEST_SECRET);
    const t0 = Date.parse("2026-11-27T09:00:00+07:00");

    store.wallets.set("user_a::wallet_vcb_a", {
      id: "wallet_vcb_a",
      ownerId: "user_a",
      name: "VCB User A",
      balanceMinor: 1_000_000,
      isEstimatedBalance: true,
      updatedAtMs: t0
    });
    await store.saveVerifiedConnection({
      id: "conn_vcb_a",
      ownerId: "user_a",
      provider: "sepay",
      providerConnectionId: "sepay_ba_1",
      bankCode: "VCB",
      bankName: "Vietcombank",
      accountNumber: "1017500001",
      accountMasked: "•••• 0001",
      subAccount: "",
      linkedWalletId: "wallet_vcb_a",
      consentStatus: "granted",
      consentEnabled: true,
      status: "connected",
      grantVersion: 1,
      capabilities: resolveBankCapability("VCB")!,
      lastSyncedAtMs: t0,
      createdAtMs: t0,
      updatedAtMs: t0
    });

    // Inject broken record for another user (`user_b`) to verify strict per-UID isolation
    store.inbox.set("sepay_conn_b_1", {
      providerEventKey: "sepay_conn_b_1",
      provider: "sepay",
      externalTransactionId: "99",
      connectionId: "conn_b",
      ownerId: "user_b",
      walletId: "wallet_b",
      state: "PROCESSED",
      linkedTransactionId: "missing_tx_user_b",
      payload: makePayload({ id: 99 }),
      receivedAtMs: t0 + 1_000,
      updatedAtMs: t0 + 1_000
    });

    // Send 3 live signed webhooks for user_a
    const amounts = [250_000, 150_000, 400_000];
    let acc = 1_000_000;
    for (let i = 0; i < amounts.length; i++) {
      acc += amounts[i];
      const eventTimeMs = t0 + (i + 1) * 10_000;
      const bodyObj = {
        id: 8001 + i,
        gateway: "Vietcombank",
        transactionDate: `2026-11-27 09:00:${(i + 1) * 10}`,
        accountNumber: "1017500001",
        content: `NGUYEN VAN A thanh toan dot ${i + 1}`,
        transferType: "in",
        transferAmount: amounts[i],
        accumulated: acc,
        referenceCode: `FT_LIVE_${i}`
      };
      const rawBody = Buffer.from(JSON.stringify(bodyObj), "utf8");
      const tsSec = Math.floor(eventTimeMs / 1000);
      const sigHex = computeHmacSha256Hex(TEST_SECRET, `${tsSec}.${rawBody.toString("utf8")}`);
      const httpRes = await coordinator.handleSePayWebhookHttp({
        method: "POST",
        rawBody,
        nowMs: eventTimeMs,
        headers: {
          "x-sepay-signature": `sha256=${sigHex}`,
          "x-sepay-timestamp": String(tsSec)
        }
      });
      assert.equal(httpRes.statusCode, 200);
      const procRes = await coordinator.processInboxEvent(httpRes.providerEventKey!, eventTimeMs + 50);
      assert.equal(procRes.state, "PROCESSED");
      await coordinator.dispatchNotificationOutbox(procRes.notificationId!, eventTimeMs + 100);
    }

    const dataSource = new MemoryPeriodicAuditDataSource(store);
    const execResult = await executeBoundedPerUidReconciliationAudit(dataSource, {
      ownerId: "user_a",
      windowStartMs: t0,
      windowEndMs: t0 + 60_000,
      maxBatchSize: 500,
      openingBalancesMinor: { wallet_vcb_a: 1_000_000 },
      persistRedactedReport: true
    });

    assert.equal(execResult.report.hasDiscrepancies, false, JSON.stringify(execResult.report.discrepancies));
    assert.equal(execResult.report.counts.inboxScanned, 3);
    assert.equal(execResult.report.counts.canonicalTransactionsScanned, 3);
    assert.equal(execResult.report.counts.serverSourceEventsScanned, 3);
    assert.equal(execResult.report.counts.notificationOutboxScanned, 3);
    assert.equal(execResult.costMetrics.writeOpsCount, 1);
    assert.ok(execResult.costMetrics.readOpsCount > 0 && execResult.costMetrics.readOpsCount <= 20);
    assert.equal(dataSource.savedReports.size, 1);
    assert.equal(
      assertAuditReportZeroPii(execResult.report, ["user_a", "1017500001", "NGUYEN VAN A"]).clean,
      true
    );
  });
});
