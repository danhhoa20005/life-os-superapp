import * as admin from "firebase-admin";
import { Timestamp } from "firebase-admin/firestore";
import { CanonicalTransactionRecord, WalletRecord } from "./bankingEngine";
import { SerializedMemoryBankingStore } from "./memoryStore";
import { InboxEventRecord, NotificationOutboxRecord } from "./schema";
import { containsOtpOrSecret, sha256Hex } from "./security";

export const DEFAULT_PERIODIC_AUDIT_MAX_BATCH_SIZE = 20_000;
export const MAX_PERIODIC_AUDIT_BATCH_SIZE = 100_000;
export const DEFAULT_INBOX_SLA_MS = 5 * 60 * 1000;
export const DEFAULT_OUTBOX_SLA_MS = 5 * 60 * 1000;
export const DEFAULT_OUTBOX_RETRY_GRACE_MS = 0;
export const DEFAULT_OBSERVED_BALANCE_TOLERANCE_MINOR = 0;

export type PeriodicAuditDiscrepancyType =
  | "missingCanonicalTx"
  | "duplicateSourceEvent"
  | "walletBalanceDrift"
  | "stuckInboxOverSla"
  | "orphanedOutbox";

export type PeriodicAuditSeverity = "critical" | "high" | "warning";

export type AuditCollectionName =
  | "inboxEvents"
  | "serverSourceEvents"
  | "canonicalTransactions"
  | "notificationOutbox"
  | "wallets";

export interface ServerSourceEventAuditRecord {
  readonly ownerId: string;
  readonly eventKey: string;
  readonly linkedTransactionId: string;
  readonly connectionId?: string;
  readonly source: string;
  readonly status: string;
  readonly receivedAtMs: number;
}

export interface ObservedBankBalanceSnapshot {
  readonly observedBankBalanceMinor: number;
  readonly observedAtMs?: number;
  readonly sourceEventKey?: string;
}

export interface PeriodicAuditInput {
  readonly ownerId: string;
  readonly windowStartMs: number;
  readonly windowEndMs: number;
  readonly asOfMs?: number;
  readonly maxBatchSize?: number;
  readonly slaMs?: number;
  readonly outboxSlaMs?: number;
  readonly outboxRetryGraceMs?: number;
  readonly observedBalanceToleranceMinor?: number;
  readonly correlationId?: string;
  readonly openingBalancesMinor?: Readonly<Record<string, number>>;
  readonly observedBalancesByWalletId?: Readonly<Record<string, ObservedBankBalanceSnapshot>>;
  readonly truncatedCollections?: readonly AuditCollectionName[];
  readonly inboxEvents: readonly InboxEventRecord[];
  readonly serverSourceEvents: readonly ServerSourceEventAuditRecord[];
  readonly canonicalTransactions: readonly CanonicalTransactionRecord[];
  readonly notificationOutbox: readonly NotificationOutboxRecord[];
  readonly wallets: readonly WalletRecord[];
}

export interface PeriodicAuditDiscrepancy {
  readonly discrepancyId: string;
  readonly type: PeriodicAuditDiscrepancyType;
  readonly severity: PeriodicAuditSeverity;
  readonly action: "REVIEW_ONLY";
  readonly reasonCode: string;
  readonly targetRefHash: string;
  readonly secondaryRefHashes?: readonly string[];
  readonly sources?: readonly string[];
  readonly ageMs?: number;
  readonly driftMinor?: number;
  readonly observedDriftMinor?: number;
  readonly duplicateCount?: number;
}

export interface PeriodicAuditCounts {
  readonly walletsChecked: number;
  readonly inboxScanned: number;
  readonly inboxProcessed: number;
  readonly inboxPending: number;
  readonly inboxFailedRetryable: number;
  readonly inboxFailedPermanentOrDeadLetter: number;
  readonly inboxSkipped: number;
  readonly serverSourceEventsScanned: number;
  readonly canonicalTransactionsScanned: number;
  readonly notificationOutboxScanned: number;
  readonly outboxDelivered: number;
  readonly outboxPending: number;
  readonly outboxDispatching: number;
  readonly outboxFailedRetryable: number;
  readonly outboxFailedPermanent: number;
  readonly discrepancyTotal: number;
  readonly discrepancyByType: Readonly<Record<PeriodicAuditDiscrepancyType, number>>;
}

export interface AuditResumeCursor {
  readonly lastTimestampMs: number;
  readonly lastIdHash: string;
}

export interface PeriodicAuditReport {
  readonly schemaVersion: 1;
  readonly readOnly: true;
  readonly correlationId: string;
  readonly ownerIdHash: string;
  readonly windowStartMs: number;
  readonly windowEndMs: number;
  readonly asOfMs: number;
  readonly maxBatchSize: number;
  readonly partial: boolean;
  readonly ledgerBalanceCheckSkippedPartial: boolean;
  readonly truncatedCollections: readonly AuditCollectionName[];
  readonly counts: PeriodicAuditCounts;
  readonly oldestPendingInboxAgeMs: number;
  readonly oldestPendingOutboxAgeMs: number;
  readonly hasDiscrepancies: boolean;
  readonly alertRecommended: boolean;
  readonly discrepancies: readonly PeriodicAuditDiscrepancy[];
  readonly resumeCursors: Readonly<Partial<Record<AuditCollectionName, AuditResumeCursor>>>;
}

/**
 * Deterministic 16-hex SHA-256 hash used to redact all user/account/event/tx identifiers
 * in periodic reconciliation audit outputs so zero PII is exposed.
 */
export function redactAuditIdentifier(rawId: string): string {
  const normalized = rawId.trim();
  if (!normalized) return "0000000000000000";
  return sha256Hex(normalized).slice(0, 16);
}

function getTxWindowTimestampMs(tx: CanonicalTransactionRecord): number {
  if (typeof tx.receivedAtMs === "number" && Number.isFinite(tx.receivedAtMs) && tx.receivedAtMs > 0) {
    return tx.receivedAtMs;
  }
  if (typeof tx.createdAtMs === "number" && Number.isFinite(tx.createdAtMs) && tx.createdAtMs > 0) {
    return tx.createdAtMs;
  }
  return tx.occurredAtMs;
}

function getTxSignedDeltaMinor(tx: CanonicalTransactionRecord): number {
  const isCredit = tx.direction === "credit" || (tx.direction !== "debit" && tx.kind === "income");
  const abs = Math.trunc(tx.amountMinor);
  return isCredit ? abs : -abs;
}

function isRejectedTransaction(tx: CanonicalTransactionRecord): boolean {
  return tx.verification === "rejected" || tx.verificationStatus === "REJECTED";
}

function boundItemsByWindow<T>(
  items: readonly T[],
  maxBatchSize: number,
  getTimestampMs: (item: T) => number,
  getTieBreakKey: (item: T) => string,
  windowStartMs: number,
  windowEndMs: number
): {
  readonly bounded: T[];
  readonly truncated: boolean;
  readonly cursor?: AuditResumeCursor;
} {
  const inWindow: T[] = [];
  for (const item of items) {
    const ts = getTimestampMs(item);
    if (ts >= windowStartMs && ts <= windowEndMs) {
      inWindow.push(item);
    }
  }
  if (inWindow.length <= maxBatchSize) {
    return { bounded: inWindow, truncated: false };
  }
  inWindow.sort(
    (a, b) => getTimestampMs(a) - getTimestampMs(b) || getTieBreakKey(a).localeCompare(getTieBreakKey(b))
  );
  const bounded = inWindow.slice(0, maxBatchSize);
  const last = bounded[bounded.length - 1];
  return {
    bounded,
    truncated: true,
    cursor: last
      ? {
          lastTimestampMs: getTimestampMs(last),
          lastIdHash: redactAuditIdentifier(getTieBreakKey(last))
        }
      : undefined
  };
}

/**
 * Pure, read-only, bounded per-UID periodic ledger reconciliation audit (`X03.04`).
 * - Compares inboxEvents, serverSourceEvents, canonicalTransactions, notificationOutbox & wallets
 *   within `[windowStartMs, windowEndMs]` and `maxBatchSize`.
 * - Never mutates balances, transactions, inbox, or outbox records.
 * - Produces 100% redacted (0 PII), deterministic & idempotent review outputs.
 */
export function runPeriodicLedgerReconciliationAudit(input: PeriodicAuditInput): PeriodicAuditReport {
  const ownerId = input.ownerId.trim();
  if (!ownerId) {
    throw new Error("PeriodicAuditInput.ownerId is required.");
  }
  if (
    !Number.isFinite(input.windowStartMs) ||
    !Number.isFinite(input.windowEndMs) ||
    input.windowEndMs < input.windowStartMs
  ) {
    throw new Error("PeriodicAuditInput requires finite windowStartMs <= windowEndMs.");
  }

  const windowStartMs = Math.trunc(input.windowStartMs);
  const windowEndMs = Math.trunc(input.windowEndMs);
  const asOfMs = Math.trunc(
    input.asOfMs !== undefined && Number.isFinite(input.asOfMs) ? input.asOfMs : windowEndMs
  );
  const maxBatchSize = Math.max(
    1,
    Math.min(
      Math.trunc(input.maxBatchSize ?? DEFAULT_PERIODIC_AUDIT_MAX_BATCH_SIZE),
      MAX_PERIODIC_AUDIT_BATCH_SIZE
    )
  );
  const inboxSlaMs = Math.max(1, Math.trunc(input.slaMs ?? DEFAULT_INBOX_SLA_MS));
  const outboxSlaMs = Math.max(1, Math.trunc(input.outboxSlaMs ?? input.slaMs ?? DEFAULT_OUTBOX_SLA_MS));
  const outboxRetryGraceMs = Math.max(
    0,
    Math.trunc(input.outboxRetryGraceMs ?? DEFAULT_OUTBOX_RETRY_GRACE_MS)
  );
  const observedBalanceToleranceMinor = Math.max(
    0,
    Math.trunc(input.observedBalanceToleranceMinor ?? DEFAULT_OBSERVED_BALANCE_TOLERANCE_MINOR)
  );

  const ownerIdHash = redactAuditIdentifier(ownerId);
  const truncatedSet = new Set<AuditCollectionName>(input.truncatedCollections ?? []);
  const resumeCursors: Partial<Record<AuditCollectionName, AuditResumeCursor>> = {};

  const ownerTxsAll: CanonicalTransactionRecord[] = [];
  const knownTxById = new Map<string, CanonicalTransactionRecord>();
  const allNonRejectedBySourceKey = new Map<string, CanonicalTransactionRecord[]>();
  const allNonRejectedByExternalId = new Map<string, CanonicalTransactionRecord[]>();

  for (const tx of input.canonicalTransactions) {
    if (tx.ownerId !== ownerId) continue;
    ownerTxsAll.push(tx);
    knownTxById.set(tx.id, tx);

    const txTs = getTxWindowTimestampMs(tx);
    if (txTs <= windowEndMs && !isRejectedTransaction(tx)) {
      const sourceKey = (tx.sourceEventKey ?? "").trim();
      if (sourceKey.length > 0) {
        let bucket = allNonRejectedBySourceKey.get(sourceKey);
        if (!bucket) {
          bucket = [];
          allNonRejectedBySourceKey.set(sourceKey, bucket);
        }
        bucket.push(tx);
      }

      const extId = (tx.externalTransactionId ?? "").trim();
      if (extId.length > 0) {
        let extBucket = allNonRejectedByExternalId.get(extId);
        if (!extBucket) {
          extBucket = [];
          allNonRejectedByExternalId.set(extId, extBucket);
        }
        extBucket.push(tx);
      }
    }
  }

  const txBatch = boundItemsByWindow(
    ownerTxsAll,
    maxBatchSize,
    getTxWindowTimestampMs,
    (t) => t.id,
    windowStartMs,
    windowEndMs
  );
  if (txBatch.truncated) {
    truncatedSet.add("canonicalTransactions");
    if (txBatch.cursor) resumeCursors.canonicalTransactions = txBatch.cursor;
  }

  const ownerInboxAll = input.inboxEvents.filter((ev) => ev.ownerId === ownerId);
  const inboxBatch = boundItemsByWindow(
    ownerInboxAll,
    maxBatchSize,
    (ev) => ev.receivedAtMs,
    (ev) => ev.providerEventKey,
    windowStartMs,
    windowEndMs
  );
  if (inboxBatch.truncated) {
    truncatedSet.add("inboxEvents");
    if (inboxBatch.cursor) resumeCursors.inboxEvents = inboxBatch.cursor;
  }

  const ownerSourceEvAll = input.serverSourceEvents.filter((ev) => ev.ownerId === ownerId);
  const sourceEvBatch = boundItemsByWindow(
    ownerSourceEvAll,
    maxBatchSize,
    (ev) => ev.receivedAtMs,
    (ev) => ev.eventKey,
    windowStartMs,
    windowEndMs
  );
  if (sourceEvBatch.truncated) {
    truncatedSet.add("serverSourceEvents");
    if (sourceEvBatch.cursor) resumeCursors.serverSourceEvents = sourceEvBatch.cursor;
  }

  const ownerOutboxAll = input.notificationOutbox.filter((o) => o.ownerId === ownerId);
  const outboxBatch = boundItemsByWindow(
    ownerOutboxAll,
    maxBatchSize,
    (o) => o.createdAtMs,
    (o) => o.id,
    windowStartMs,
    windowEndMs
  );
  if (outboxBatch.truncated) {
    truncatedSet.add("notificationOutbox");
    if (outboxBatch.cursor) resumeCursors.notificationOutbox = outboxBatch.cursor;
  }

  const ownerWalletsAll = input.wallets
    .filter((w) => w.ownerId === ownerId)
    .sort((a, b) => a.id.localeCompare(b.id));
  const boundedWallets =
    ownerWalletsAll.length > maxBatchSize ? ownerWalletsAll.slice(0, maxBatchSize) : ownerWalletsAll;
  if (ownerWalletsAll.length > maxBatchSize) {
    truncatedSet.add("wallets");
    const lastW = boundedWallets[boundedWallets.length - 1];
    if (lastW) {
      resumeCursors.wallets = {
        lastTimestampMs: lastW.updatedAtMs,
        lastIdHash: redactAuditIdentifier(lastW.id)
      };
    }
  }

  const discrepancies: PeriodicAuditDiscrepancy[] = [];

  // 1. Detect duplicateSourceEvent among canonicalTransactions in window (and cross-window collisions)
  const txInWindowIds = new Set<string>(txBatch.bounded.map((t) => t.id));
  const duplicateClusters = new Map<
    string,
    {
      readonly keyKind: "providerEventKey" | "externalTransactionId" | "both";
      readonly keyHash: string;
      readonly txIds: readonly string[];
    }
  >();

  for (const [sourceKey, txs] of allNonRejectedBySourceKey.entries()) {
    if (txs.length <= 1) continue;
    if (!txs.some((t) => txInWindowIds.has(t.id))) continue;
    const sortedIds = txs.map((t) => t.id).sort();
    const sig = sortedIds.join("|");
    duplicateClusters.set(sig, {
      keyKind: "providerEventKey",
      keyHash: redactAuditIdentifier(sourceKey),
      txIds: sortedIds
    });
  }

  for (const [extId, txs] of allNonRejectedByExternalId.entries()) {
    if (txs.length <= 1) continue;
    if (!txs.some((t) => txInWindowIds.has(t.id))) continue;
    const sortedIds = txs.map((t) => t.id).sort();
    const sig = sortedIds.join("|");
    const existing = duplicateClusters.get(sig);
    if (existing) {
      duplicateClusters.set(sig, {
        keyKind: "both",
        keyHash: existing.keyHash,
        txIds: sortedIds
      });
    } else {
      duplicateClusters.set(sig, {
        keyKind: "externalTransactionId",
        keyHash: redactAuditIdentifier(`ext:${extId}`),
        txIds: sortedIds
      });
    }
  }

  for (const cluster of duplicateClusters.values()) {
    const reasonCode =
      cluster.keyKind === "both"
        ? "DUPLICATE_PROVIDER_EVENT_AND_EXTERNAL_TX"
        : cluster.keyKind === "providerEventKey"
          ? "DUPLICATE_PROVIDER_EVENT_KEY"
          : "DUPLICATE_EXTERNAL_TX_ID";
    discrepancies.push({
      discrepancyId: `disc_dup_${cluster.keyHash}`,
      type: "duplicateSourceEvent",
      severity: "critical",
      action: "REVIEW_ONLY",
      reasonCode,
      targetRefHash: cluster.keyHash,
      secondaryRefHashes: cluster.txIds.map(redactAuditIdentifier),
      duplicateCount: cluster.txIds.length
    });
  }

  // 2. Analyze inboxEvents (missingCanonicalTx + stuckInboxOverSla + counts)
  let inboxProcessed = 0;
  let inboxPending = 0;
  let inboxFailedRetryable = 0;
  let inboxFailedPermanentOrDeadLetter = 0;
  let inboxSkipped = 0;
  let oldestPendingInboxAgeMs = 0;

  const missingRefAccumulator = new Map<
    string,
    {
      readonly eventKey: string;
      readonly linkedTransactionId: string;
      readonly sources: Set<string>;
      readonly missingIdField: boolean;
    }
  >();

  const recordMissingCanonicalRef = (params: {
    eventKey: string;
    linkedTransactionId: string;
    source: "inbox" | "serverSourceEvent";
    missingIdField: boolean;
  }): void => {
    const mapKey = `${params.eventKey}::${params.linkedTransactionId}`;
    const cur = missingRefAccumulator.get(mapKey);
    if (cur) {
      cur.sources.add(params.source);
    } else {
      missingRefAccumulator.set(mapKey, {
        eventKey: params.eventKey,
        linkedTransactionId: params.linkedTransactionId,
        sources: new Set([params.source]),
        missingIdField: params.missingIdField
      });
    }
  };

  for (const ev of inboxBatch.bounded) {
    if (ev.state === "PROCESSED") {
      inboxProcessed += 1;
      const linkedTxId = (ev.linkedTransactionId ?? "").trim();
      if (!linkedTxId || !knownTxById.has(linkedTxId)) {
        recordMissingCanonicalRef({
          eventKey: ev.providerEventKey,
          linkedTransactionId: linkedTxId,
          source: "inbox",
          missingIdField: linkedTxId.length === 0
        });
      }
      continue;
    }

    if (
      ev.state === "PENDING_PROCESSING" ||
      ev.state === "RECEIVED" ||
      ev.state === "VALIDATED" ||
      ev.state === "FAILED_RETRYABLE"
    ) {
      if (ev.state === "FAILED_RETRYABLE") {
        inboxFailedRetryable += 1;
      } else {
        inboxPending += 1;
      }
      const ageMs = Math.max(0, asOfMs - ev.receivedAtMs);
      if (ageMs > oldestPendingInboxAgeMs) {
        oldestPendingInboxAgeMs = ageMs;
      }
      if (ageMs > inboxSlaMs) {
        const keyHash = redactAuditIdentifier(ev.providerEventKey);
        discrepancies.push({
          discrepancyId: `disc_stuck_inbox_${keyHash}`,
          type: "stuckInboxOverSla",
          severity: ev.state === "FAILED_RETRYABLE" ? "high" : "warning",
          action: "REVIEW_ONLY",
          reasonCode:
            ev.state === "FAILED_RETRYABLE"
              ? "INBOX_RETRYABLE_OVER_SLA"
              : "INBOX_PENDING_OVER_SLA",
          targetRefHash: keyHash,
          sources: ["inbox"],
          ageMs
        });
      }
      continue;
    }

    if (ev.state === "FAILED_PERMANENT" || ev.state === "DEAD_LETTER") {
      inboxFailedPermanentOrDeadLetter += 1;
      continue;
    }

    if (ev.state === "NEEDS_REVIEW" || ev.state === "DUPLICATE") {
      if (ev.state === "DUPLICATE") {
        inboxSkipped += 1;
      } else {
        inboxProcessed += 1;
      }
      const linkedTxId = (ev.linkedTransactionId ?? "").trim();
      if (linkedTxId.length > 0 && !knownTxById.has(linkedTxId)) {
        recordMissingCanonicalRef({
          eventKey: ev.providerEventKey,
          linkedTransactionId: linkedTxId,
          source: "inbox",
          missingIdField: false
        });
      }
      continue;
    }

    inboxSkipped += 1;
  }

  // 3. Analyze serverSourceEvents (missingCanonicalTx)
  for (const sev of sourceEvBatch.bounded) {
    const linkedTxId = (sev.linkedTransactionId ?? "").trim();
    if (!linkedTxId || !knownTxById.has(linkedTxId)) {
      recordMissingCanonicalRef({
        eventKey: sev.eventKey,
        linkedTransactionId: linkedTxId,
        source: "serverSourceEvent",
        missingIdField: linkedTxId.length === 0
      });
    }
  }

  for (const entry of missingRefAccumulator.values()) {
    const sortedSources = Array.from(entry.sources).sort();
    const targetRefHash = redactAuditIdentifier(
      entry.linkedTransactionId || `event:${entry.eventKey}`
    );
    const eventKeyHash = redactAuditIdentifier(entry.eventKey);
    const reasonCode = entry.missingIdField
      ? "PROCESSED_EVENT_MISSING_LINKED_TX_ID"
      : sortedSources.length > 1
        ? "INBOX_AND_SOURCE_EVENT_MISSING_TX"
        : sortedSources[0] === "inbox"
          ? "INBOX_PROCESSED_MISSING_TX"
          : "SERVER_SOURCE_EVENT_MISSING_TX";
    discrepancies.push({
      discrepancyId: `disc_missing_tx_${eventKeyHash}_${targetRefHash}`,
      type: "missingCanonicalTx",
      severity: "critical",
      action: "REVIEW_ONLY",
      reasonCode,
      targetRefHash,
      secondaryRefHashes: [eventKeyHash],
      sources: sortedSources
    });
  }

  // 4. Analyze notificationOutbox (orphanedOutbox + counts + oldestPendingOutboxAgeMs)
  let outboxDelivered = 0;
  let outboxPending = 0;
  let outboxDispatching = 0;
  let outboxFailedRetryable = 0;
  let outboxFailedPermanent = 0;
  let oldestPendingOutboxAgeMs = 0;

  for (const outbox of outboxBatch.bounded) {
    switch (outbox.state) {
      case "DELIVERED":
      case "SUPPRESSED_BY_PREFS":
      case "NO_ACTIVE_DEVICES":
      case "skipped_revoked_or_reassigned":
        outboxDelivered += 1;
        break;
      case "PENDING":
      case "PENDING_DELIVERY":
        outboxPending += 1;
        break;
      case "DISPATCHING":
        outboxDispatching += 1;
        break;
      case "FAILED_RETRYABLE":
        outboxFailedRetryable += 1;
        break;
      case "FAILED_PERMANENT":
        outboxFailedPermanent += 1;
        break;
    }

    const isNonTerminalOutbox =
      outbox.state === "PENDING" ||
      outbox.state === "PENDING_DELIVERY" ||
      outbox.state === "DISPATCHING" ||
      outbox.state === "FAILED_RETRYABLE";

    const outboxAgeMs = Math.max(0, asOfMs - outbox.createdAtMs);
    if (isNonTerminalOutbox && outboxAgeMs > oldestPendingOutboxAgeMs) {
      oldestPendingOutboxAgeMs = outboxAgeMs;
    }

    const txId = (outbox.transactionId ?? "").trim();
    const missingCanonicalTx = txId.length === 0 || !knownTxById.has(txId);

    const dispatchingOverdue =
      outbox.state === "DISPATCHING" &&
      ((outbox.leaseExpiresAtMs != null && outbox.leaseExpiresAtMs < asOfMs) ||
        (outbox.leaseExpiresAtMs == null && asOfMs - outbox.updatedAtMs > outboxSlaMs) ||
        outboxAgeMs > outboxSlaMs);

    const retryableOverdue =
      outbox.state === "FAILED_RETRYABLE" &&
      ((outbox.nextRetryAtMs != null && outbox.nextRetryAtMs + outboxRetryGraceMs < asOfMs) ||
        outboxAgeMs > outboxSlaMs);

    if (missingCanonicalTx || dispatchingOverdue || retryableOverdue) {
      const outboxHash = redactAuditIdentifier(outbox.id);
      const txHash = txId.length > 0 ? redactAuditIdentifier(txId) : undefined;
      const reasonCode =
        missingCanonicalTx && (dispatchingOverdue || retryableOverdue)
          ? "OUTBOX_MISSING_TX_AND_OVERDUE"
          : missingCanonicalTx
            ? "OUTBOX_MISSING_CANONICAL_TX"
            : dispatchingOverdue
              ? "OUTBOX_DISPATCHING_LEASE_EXPIRED"
              : "OUTBOX_RETRYABLE_OVERDUE";
      discrepancies.push({
        discrepancyId: `disc_outbox_${outboxHash}`,
        type: "orphanedOutbox",
        severity: missingCanonicalTx ? "critical" : "high",
        action: "REVIEW_ONLY",
        reasonCode,
        targetRefHash: outboxHash,
        ...(txHash ? { secondaryRefHashes: [txHash] } : {}),
        sources: ["notificationOutbox"],
        ...(dispatchingOverdue || retryableOverdue ? { ageMs: outboxAgeMs } : {})
      });
    }
  }

  // 5. Analyze walletBalanceDrift (`opening + sum(posted deltas)` vs `wallet.balanceMinor` AND latest `observedBankBalanceMinor`)
  const canEvaluateLedgerSum = !truncatedSet.has("canonicalTransactions");
  const postedDeltaByWallet = new Map<string, number>();
  const latestObservedTxByWallet = new Map<
    string,
    { readonly observedBankBalanceMinor: number; readonly observedAtMs: number; readonly txId: string }
  >();

  for (const tx of txBatch.bounded) {
    if (isRejectedTransaction(tx)) continue;

    if (canEvaluateLedgerSum && tx.ledgerApplied === true && tx.balanceObservationSkippedStale !== true) {
      const prev = postedDeltaByWallet.get(tx.walletId) ?? 0;
      postedDeltaByWallet.set(tx.walletId, prev + getTxSignedDeltaMinor(tx));
    }

    if (
      tx.balanceType === "observedBankBalance" &&
      tx.balanceObservationSkippedStale !== true &&
      typeof tx.balanceAfterMinor === "number" &&
      Number.isSafeInteger(tx.balanceAfterMinor) &&
      tx.balanceAfterMinor > 0
    ) {
      const existingObs = latestObservedTxByWallet.get(tx.walletId);
      const isNewer =
        !existingObs ||
        tx.occurredAtMs > existingObs.observedAtMs ||
        (tx.occurredAtMs === existingObs.observedAtMs && tx.id.localeCompare(existingObs.txId) > 0);
      if (isNewer) {
        latestObservedTxByWallet.set(tx.walletId, {
          observedBankBalanceMinor: tx.balanceAfterMinor,
          observedAtMs: tx.occurredAtMs,
          txId: tx.id
        });
      }
    }
  }

  for (const wallet of boundedWallets) {
    const walletHash = redactAuditIdentifier(wallet.id);
    if (!Number.isSafeInteger(wallet.balanceMinor)) {
      discrepancies.push({
        discrepancyId: `disc_wallet_${walletHash}`,
        type: "walletBalanceDrift",
        severity: "critical",
        action: "REVIEW_ONLY",
        reasonCode: "INVALID_WALLET_BALANCE",
        targetRefHash: walletHash,
        sources: ["wallets"]
      });
      continue;
    }

    let ledgerDriftMinor = 0;
    let hasLedgerDrift = false;
    if (canEvaluateLedgerSum) {
      const openingMinor = Math.trunc(input.openingBalancesMinor?.[wallet.id] ?? 0);
      const postedDelta = postedDeltaByWallet.get(wallet.id) ?? 0;
      const expectedBalance = openingMinor + postedDelta;
      ledgerDriftMinor = wallet.balanceMinor - expectedBalance;
      hasLedgerDrift = ledgerDriftMinor !== 0;
    }

    const explicitObs = input.observedBalancesByWalletId?.[wallet.id];
    const txObs = canEvaluateLedgerSum ? latestObservedTxByWallet.get(wallet.id) : undefined;
    let chosenObservedMinor: number | null = null;
    if (explicitObs && Number.isSafeInteger(explicitObs.observedBankBalanceMinor)) {
      const explicitAt = explicitObs.observedAtMs ?? windowEndMs;
      if (explicitAt <= windowEndMs) {
        if (!txObs || explicitAt >= txObs.observedAtMs) {
          chosenObservedMinor = explicitObs.observedBankBalanceMinor;
        } else {
          chosenObservedMinor = txObs.observedBankBalanceMinor;
        }
      }
    } else if (txObs) {
      chosenObservedMinor = txObs.observedBankBalanceMinor;
    }

    let observedDriftMinor = 0;
    let hasObservedDrift = false;
    if (chosenObservedMinor !== null) {
      observedDriftMinor = wallet.balanceMinor - chosenObservedMinor;
      hasObservedDrift = Math.abs(observedDriftMinor) > observedBalanceToleranceMinor;
    }

    if (hasLedgerDrift || hasObservedDrift) {
      const reasonCode =
        hasLedgerDrift && hasObservedDrift
          ? "LEDGER_AND_OBSERVED_BALANCE_DRIFT"
          : hasLedgerDrift
            ? "LEDGER_EQUATION_BALANCE_DRIFT"
            : "OBSERVED_BANK_BALANCE_DRIFT";
      discrepancies.push({
        discrepancyId: `disc_wallet_${walletHash}`,
        type: "walletBalanceDrift",
        severity: "critical",
        action: "REVIEW_ONLY",
        reasonCode,
        targetRefHash: walletHash,
        sources: ["wallets", "canonicalTransactions"],
        ...(hasLedgerDrift ? { driftMinor: ledgerDriftMinor } : {}),
        ...(hasObservedDrift ? { observedDriftMinor } : {})
      });
    }
  }

  discrepancies.sort(
    (a, b) =>
      a.type.localeCompare(b.type) ||
      a.reasonCode.localeCompare(b.reasonCode) ||
      a.targetRefHash.localeCompare(b.targetRefHash) ||
      a.discrepancyId.localeCompare(b.discrepancyId)
  );

  const discrepancyByType: Record<PeriodicAuditDiscrepancyType, number> = {
    missingCanonicalTx: 0,
    duplicateSourceEvent: 0,
    walletBalanceDrift: 0,
    stuckInboxOverSla: 0,
    orphanedOutbox: 0
  };
  for (const d of discrepancies) {
    discrepancyByType[d.type] += 1;
  }

  const truncatedCollections = Array.from(truncatedSet).sort();
  const partial = truncatedCollections.length > 0;
  const hasDiscrepancies = discrepancies.length > 0;
  const alertRecommended =
    discrepancyByType.missingCanonicalTx > 0 ||
    discrepancyByType.duplicateSourceEvent > 0 ||
    discrepancyByType.walletBalanceDrift > 0 ||
    discrepancyByType.stuckInboxOverSla > 0 ||
    discrepancyByType.orphanedOutbox > 0;

  const counts: PeriodicAuditCounts = {
    walletsChecked: boundedWallets.length,
    inboxScanned: inboxBatch.bounded.length,
    inboxProcessed,
    inboxPending,
    inboxFailedRetryable,
    inboxFailedPermanentOrDeadLetter,
    inboxSkipped,
    serverSourceEventsScanned: sourceEvBatch.bounded.length,
    canonicalTransactionsScanned: txBatch.bounded.length,
    notificationOutboxScanned: outboxBatch.bounded.length,
    outboxDelivered,
    outboxPending,
    outboxDispatching,
    outboxFailedRetryable,
    outboxFailedPermanent,
    discrepancyTotal: discrepancies.length,
    discrepancyByType
  };

  const providedCorrelation = input.correlationId?.trim();
  const correlationId = providedCorrelation
    ? `audit_${redactAuditIdentifier(providedCorrelation)}`
    : `audit_${ownerIdHash}_${windowStartMs}_${windowEndMs}_${sha256Hex(
        JSON.stringify({
          ownerIdHash,
          windowStartMs,
          windowEndMs,
          asOfMs,
          maxBatchSize,
          counts,
          discrepancyIds: discrepancies.map((d) => d.discrepancyId)
        })
      ).slice(0, 10)}`;

  return {
    schemaVersion: 1,
    readOnly: true,
    correlationId,
    ownerIdHash,
    windowStartMs,
    windowEndMs,
    asOfMs,
    maxBatchSize,
    partial,
    ledgerBalanceCheckSkippedPartial: !canEvaluateLedgerSum,
    truncatedCollections,
    counts,
    oldestPendingInboxAgeMs,
    oldestPendingOutboxAgeMs,
    hasDiscrepancies,
    alertRecommended,
    discrepancies,
    resumeCursors
  };
}

/**
 * Verifies a serialized audit report contains zero PII patterns (emails, VN phones,
 * OTP/PIN markers, or any caller-supplied forbidden sensitive strings).
 */
export function assertAuditReportZeroPii(
  report: PeriodicAuditReport,
  forbiddenSensitiveValues: readonly string[] = []
): { readonly clean: boolean; readonly violations: readonly string[] } {
  const serialized = JSON.stringify(report);
  const violations: string[] = [];

  if (/\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b/i.test(serialized)) {
    violations.push("EMAIL_PATTERN_DETECTED");
  }
  if (/(?<![0-9a-fA-F])(?:\+84|0)(?:3|5|7|8|9)\d{8}(?![0-9a-fA-F])/.test(serialized)) {
    violations.push("VN_PHONE_PATTERN_DETECTED");
  }
  if (containsOtpOrSecret(serialized)) {
    violations.push("OTP_OR_SECRET_MARKER_DETECTED");
  }

  for (const sensitive of forbiddenSensitiveValues) {
    const cleanVal = sensitive.trim();
    if (cleanVal.length >= 3 && serialized.includes(cleanVal)) {
      violations.push(`FORBIDDEN_VALUE_LEAK_${redactAuditIdentifier(cleanVal)}`);
    }
  }

  return {
    clean: violations.length === 0,
    violations
  };
}

export interface PeriodicAuditBatchSnapshot {
  readonly inboxEvents: readonly InboxEventRecord[];
  readonly serverSourceEvents: readonly ServerSourceEventAuditRecord[];
  readonly canonicalTransactions: readonly CanonicalTransactionRecord[];
  readonly notificationOutbox: readonly NotificationOutboxRecord[];
  readonly wallets: readonly WalletRecord[];
  readonly truncatedCollections: readonly AuditCollectionName[];
  readonly readOpsCount: number;
}

export interface PeriodicAuditDataSource {
  fetchUserAuditBatch(params: {
    readonly ownerId: string;
    readonly windowStartMs: number;
    readonly windowEndMs: number;
    readonly maxBatchSize: number;
  }): Promise<PeriodicAuditBatchSnapshot>;
  saveRedactedAuditReport?(report: PeriodicAuditReport): Promise<{ readonly writeOpsCount: number }>;
}

export interface BoundedPerUidAuditExecutionResult {
  readonly report: PeriodicAuditReport;
  readonly costMetrics: {
    readonly readOpsCount: number;
    readonly writeOpsCount: number;
  };
}

/**
 * Executes a bounded per-UID audit via a read-only `PeriodicAuditDataSource`,
 * optionally persisting ONLY the redacted review report (never mutating money).
 */
export async function executeBoundedPerUidReconciliationAudit(
  dataSource: PeriodicAuditDataSource,
  params: {
    readonly ownerId: string;
    readonly windowStartMs: number;
    readonly windowEndMs: number;
    readonly asOfMs?: number;
    readonly maxBatchSize?: number;
    readonly slaMs?: number;
    readonly outboxSlaMs?: number;
    readonly outboxRetryGraceMs?: number;
    readonly observedBalanceToleranceMinor?: number;
    readonly openingBalancesMinor?: Readonly<Record<string, number>>;
    readonly observedBalancesByWalletId?: Readonly<Record<string, ObservedBankBalanceSnapshot>>;
    readonly persistRedactedReport?: boolean;
  }
): Promise<BoundedPerUidAuditExecutionResult> {
  const maxBatchSize = Math.max(
    1,
    Math.min(
      Math.trunc(params.maxBatchSize ?? DEFAULT_PERIODIC_AUDIT_MAX_BATCH_SIZE),
      MAX_PERIODIC_AUDIT_BATCH_SIZE
    )
  );
  const snapshot = await dataSource.fetchUserAuditBatch({
    ownerId: params.ownerId,
    windowStartMs: params.windowStartMs,
    windowEndMs: params.windowEndMs,
    maxBatchSize
  });

  const report = runPeriodicLedgerReconciliationAudit({
    ownerId: params.ownerId,
    windowStartMs: params.windowStartMs,
    windowEndMs: params.windowEndMs,
    asOfMs: params.asOfMs,
    maxBatchSize,
    slaMs: params.slaMs,
    outboxSlaMs: params.outboxSlaMs,
    outboxRetryGraceMs: params.outboxRetryGraceMs,
    observedBalanceToleranceMinor: params.observedBalanceToleranceMinor,
    openingBalancesMinor: params.openingBalancesMinor,
    observedBalancesByWalletId: params.observedBalancesByWalletId,
    truncatedCollections: snapshot.truncatedCollections,
    inboxEvents: snapshot.inboxEvents,
    serverSourceEvents: snapshot.serverSourceEvents,
    canonicalTransactions: snapshot.canonicalTransactions,
    notificationOutbox: snapshot.notificationOutbox,
    wallets: snapshot.wallets
  });

  let writeOpsCount = 0;
  if (params.persistRedactedReport && dataSource.saveRedactedAuditReport) {
    const saveRes = await dataSource.saveRedactedAuditReport(report);
    writeOpsCount = saveRes.writeOpsCount;
  }

  return {
    report,
    costMetrics: {
      readOpsCount: snapshot.readOpsCount,
      writeOpsCount
    }
  };
}

/**
 * In-memory bounded audit adapter over `SerializedMemoryBankingStore` for integration tests.
 */
export class MemoryPeriodicAuditDataSource implements PeriodicAuditDataSource {
  public readonly savedReports = new Map<string, PeriodicAuditReport>();

  constructor(private readonly store: SerializedMemoryBankingStore) {}

  async fetchUserAuditBatch(params: {
    readonly ownerId: string;
    readonly windowStartMs: number;
    readonly windowEndMs: number;
    readonly maxBatchSize: number;
  }): Promise<PeriodicAuditBatchSnapshot> {
    const { ownerId, windowStartMs, windowEndMs, maxBatchSize } = params;
    const truncatedCollections: AuditCollectionName[] = [];

    const allOwnerInbox = Array.from(this.store.inbox.values())
      .filter((e) => e.ownerId === ownerId && e.receivedAtMs >= windowStartMs && e.receivedAtMs <= windowEndMs)
      .sort((a, b) => a.receivedAtMs - b.receivedAtMs || a.providerEventKey.localeCompare(b.providerEventKey));
    if (allOwnerInbox.length > maxBatchSize) truncatedCollections.push("inboxEvents");
    const inboxEvents = allOwnerInbox.slice(0, maxBatchSize);

    const allOwnerSourceEv = Array.from(this.store.serverSourceEvents.values())
      .filter((e) => e.ownerId === ownerId && e.receivedAtMs >= windowStartMs && e.receivedAtMs <= windowEndMs)
      .sort((a, b) => a.receivedAtMs - b.receivedAtMs || a.eventKey.localeCompare(b.eventKey));
    if (allOwnerSourceEv.length > maxBatchSize) truncatedCollections.push("serverSourceEvents");
    const serverSourceEvents = allOwnerSourceEv.slice(0, maxBatchSize);

    const allOwnerTxs = Array.from(this.store.transactions.values())
      .filter(
        (t) =>
          t.ownerId === ownerId &&
          getTxWindowTimestampMs(t) >= windowStartMs &&
          getTxWindowTimestampMs(t) <= windowEndMs
      )
      .sort((a, b) => getTxWindowTimestampMs(a) - getTxWindowTimestampMs(b) || a.id.localeCompare(b.id));
    if (allOwnerTxs.length > maxBatchSize) truncatedCollections.push("canonicalTransactions");
    const boundedTxs = allOwnerTxs.slice(0, maxBatchSize);

    // Point-resolve referenced transactions outside the slice if any inbox/outbox/sourceEvent points to them
    const txById = new Map<string, CanonicalTransactionRecord>(boundedTxs.map((t) => [t.id, t]));
    let extraPointReads = 0;
    const neededIds = new Set<string>();
    for (const ev of inboxEvents) {
      if (ev.linkedTransactionId && !txById.has(ev.linkedTransactionId)) neededIds.add(ev.linkedTransactionId);
    }
    for (const sev of serverSourceEvents) {
      if (sev.linkedTransactionId && !txById.has(sev.linkedTransactionId)) neededIds.add(sev.linkedTransactionId);
    }

    const allOwnerOutbox = Array.from(this.store.outbox.values())
      .filter((o) => o.ownerId === ownerId && o.createdAtMs >= windowStartMs && o.createdAtMs <= windowEndMs)
      .sort((a, b) => a.createdAtMs - b.createdAtMs || a.id.localeCompare(b.id));
    if (allOwnerOutbox.length > maxBatchSize) truncatedCollections.push("notificationOutbox");
    const notificationOutbox = allOwnerOutbox.slice(0, maxBatchSize);

    for (const o of notificationOutbox) {
      if (o.transactionId && !txById.has(o.transactionId)) neededIds.add(o.transactionId);
    }
    for (const txId of neededIds) {
      extraPointReads += 1;
      const found = this.store.transactions.get(`${ownerId}::${txId}`);
      if (found) txById.set(found.id, found);
    }

    const wallets = Array.from(this.store.wallets.values())
      .filter((w) => w.ownerId === ownerId)
      .sort((a, b) => a.id.localeCompare(b.id))
      .slice(0, maxBatchSize);

    const readOpsCount =
      inboxEvents.length +
      serverSourceEvents.length +
      boundedTxs.length +
      notificationOutbox.length +
      wallets.length +
      extraPointReads;

    return {
      inboxEvents,
      serverSourceEvents,
      canonicalTransactions: Array.from(txById.values()),
      notificationOutbox,
      wallets,
      truncatedCollections,
      readOpsCount
    };
  }

  async saveRedactedAuditReport(report: PeriodicAuditReport): Promise<{ readonly writeOpsCount: number }> {
    this.savedReports.set(report.correlationId, report);
    return { writeOpsCount: 1 };
  }
}

function toEpochMs(val: unknown, fallback: number = 0): number {
  if (typeof val === "number" && Number.isFinite(val)) return val;
  if (val instanceof Timestamp) return val.toMillis();
  return fallback;
}

/**
 * Cost-bounded per-UID Firestore read-only audit adapter (`.limit(maxBatchSize + 1)` per collection
 * + point `getAll` for missing linked tx references). Never writes to wallets or transactions.
 */
export class FirestorePeriodicAuditDataSource implements PeriodicAuditDataSource {
  constructor(private readonly db: admin.firestore.Firestore) {}

  async fetchUserAuditBatch(params: {
    readonly ownerId: string;
    readonly windowStartMs: number;
    readonly windowEndMs: number;
    readonly maxBatchSize: number;
  }): Promise<PeriodicAuditBatchSnapshot> {
    const { ownerId, windowStartMs, windowEndMs, maxBatchSize } = params;
    const probeLimit = maxBatchSize + 1;

    const [inboxSnap, sourceEvSnap, txSnap, outboxSnap, walletSnap] = await Promise.all([
      this.db
        .collection("sepay_webhook_inbox")
        .where("ownerId", "==", ownerId)
        .where("receivedAtMs", ">=", windowStartMs)
        .where("receivedAtMs", "<=", windowEndMs)
        .orderBy("receivedAtMs", "asc")
        .limit(probeLimit)
        .get(),
      this.db
        .collection("server_source_events")
        .where("ownerId", "==", ownerId)
        .where("receivedAtMs", ">=", windowStartMs)
        .where("receivedAtMs", "<=", windowEndMs)
        .orderBy("receivedAtMs", "asc")
        .limit(probeLimit)
        .get(),
      this.db
        .collection("users")
        .doc(ownerId)
        .collection("transactions")
        .where("receivedAtMs", ">=", windowStartMs)
        .where("receivedAtMs", "<=", windowEndMs)
        .orderBy("receivedAtMs", "asc")
        .limit(probeLimit)
        .get(),
      this.db
        .collection("notification_outbox")
        .where("ownerId", "==", ownerId)
        .where("createdAtMs", ">=", windowStartMs)
        .where("createdAtMs", "<=", windowEndMs)
        .orderBy("createdAtMs", "asc")
        .limit(probeLimit)
        .get(),
      this.db
        .collection("users")
        .doc(ownerId)
        .collection("wallets")
        .limit(probeLimit)
        .get()
    ]);

    const truncatedCollections: AuditCollectionName[] = [];
    if (inboxSnap.size > maxBatchSize) truncatedCollections.push("inboxEvents");
    if (sourceEvSnap.size > maxBatchSize) truncatedCollections.push("serverSourceEvents");
    if (txSnap.size > maxBatchSize) truncatedCollections.push("canonicalTransactions");
    if (outboxSnap.size > maxBatchSize) truncatedCollections.push("notificationOutbox");
    if (walletSnap.size > maxBatchSize) truncatedCollections.push("wallets");

    const inboxEvents: InboxEventRecord[] = inboxSnap.docs.slice(0, maxBatchSize).map((doc) => {
      const d = doc.data() ?? {};
      return {
        ...(d as unknown as InboxEventRecord),
        providerEventKey: String(d.providerEventKey ?? doc.id),
        ownerId: typeof d.ownerId === "string" ? d.ownerId : null,
        receivedAtMs: toEpochMs(d.receivedAtMs ?? d.receivedAt, 0),
        updatedAtMs: toEpochMs(d.updatedAtMs ?? d.updatedAt, 0)
      };
    });

    const serverSourceEvents: ServerSourceEventAuditRecord[] = sourceEvSnap.docs
      .slice(0, maxBatchSize)
      .map((doc) => {
        const d = doc.data() ?? {};
        return {
          ownerId: String(d.ownerId ?? ownerId),
          eventKey: String(d.eventKey ?? doc.id),
          linkedTransactionId: String(d.linkedTransactionId ?? ""),
          connectionId: typeof d.connectionId === "string" ? d.connectionId : undefined,
          source: String(d.source ?? ""),
          status: String(d.status ?? ""),
          receivedAtMs: toEpochMs(d.receivedAtMs ?? d.receivedAt, 0)
        };
      });

    const mapTxDoc = (doc: admin.firestore.DocumentSnapshot): CanonicalTransactionRecord => {
      const d = doc.data() ?? {};
      const occ = toEpochMs(d.occurredAt ?? d.occurredAtMs, 0);
      const cre = toEpochMs(d.createdAt ?? d.createdAtMs, occ);
      const rec = toEpochMs(d.receivedAtMs ?? d.receivedAt, cre);
      return {
        id: doc.id,
        ownerId: String(d.ownerId ?? ownerId),
        walletId: String(d.walletId ?? ""),
        connectionId: typeof d.connectionId === "string" ? d.connectionId : undefined,
        sourceProvider: (d.sourceProvider as CanonicalTransactionRecord["sourceProvider"]) ?? "sepay",
        sourceKind: (d.sourceKind as CanonicalTransactionRecord["sourceKind"]) ?? "bankWebhook",
        externalTransactionId: typeof d.externalTransactionId === "string" ? d.externalTransactionId : undefined,
        referenceCode: typeof d.referenceCode === "string" ? d.referenceCode : undefined,
        kind: d.kind === "income" ? "income" : "expense",
        direction: d.direction === "credit" ? "credit" : "debit",
        amountMinor: Number(d.amountMinor ?? 0),
        currencyCode: "VND",
        merchant: String(d.merchant ?? ""),
        description: String(d.description ?? ""),
        categoryName: String(d.categoryName ?? ""),
        occurredAtMs: occ,
        receivedAtMs: rec,
        monthKey: String(d.monthKey ?? ""),
        verification: (d.verification as CanonicalTransactionRecord["verification"]) ?? "verified",
        verificationStatus: (d.verificationStatus as CanonicalTransactionRecord["verificationStatus"]) ?? "VERIFIED",
        reconciliationStatus:
          (d.reconciliationStatus as CanonicalTransactionRecord["reconciliationStatus"]) ?? "canonical_verified",
        sourceEventKey: String(d.sourceEventKey ?? ""),
        crossSourceFingerprint: String(d.crossSourceFingerprint ?? ""),
        softWindowFingerprint: String(d.softWindowFingerprint ?? ""),
        balanceAfterMinor: typeof d.balanceAfterMinor === "number" ? d.balanceAfterMinor : null,
        balanceType: (d.balanceType as CanonicalTransactionRecord["balanceType"]) ?? "unknownBalance",
        balanceObservationSkippedStale: d.balanceObservationSkippedStale === true,
        ledgerApplied: d.ledgerApplied === true,
        isVehicleMaintenanceHint: Boolean(d.isVehicleMaintenanceHint),
        isRecurringCandidate: Boolean(d.isRecurringCandidate),
        createdAtMs: cre,
        updatedAtMs: toEpochMs(d.updatedAtMs ?? d.updatedAt, rec)
      };
    };

    const canonicalTransactions = txSnap.docs.slice(0, maxBatchSize).map(mapTxDoc);
    const txById = new Map<string, CanonicalTransactionRecord>(canonicalTransactions.map((t) => [t.id, t]));

    const notificationOutbox: NotificationOutboxRecord[] = outboxSnap.docs
      .slice(0, maxBatchSize)
      .map((doc) => {
        const d = doc.data() ?? {};
        return {
          ...(d as unknown as NotificationOutboxRecord),
          id: String(d.id ?? doc.id),
          ownerId: String(d.ownerId ?? ownerId),
          transactionId: String(d.transactionId ?? ""),
          walletId: String(d.walletId ?? ""),
          createdAtMs: toEpochMs(d.createdAtMs ?? d.createdAt, 0),
          updatedAtMs: toEpochMs(d.updatedAtMs ?? d.updatedAt, 0)
        };
      });

    // Point-fetch missing referenced transactions outside the bounded transaction slice (e.g. cross-window links)
    const missingRefIds = new Set<string>();
    for (const ev of inboxEvents) {
      if (ev.linkedTransactionId && !txById.has(ev.linkedTransactionId)) {
        missingRefIds.add(ev.linkedTransactionId);
      }
    }
    for (const sev of serverSourceEvents) {
      if (sev.linkedTransactionId && !txById.has(sev.linkedTransactionId)) {
        missingRefIds.add(sev.linkedTransactionId);
      }
    }
    for (const o of notificationOutbox) {
      if (o.transactionId && !txById.has(o.transactionId)) {
        missingRefIds.add(o.transactionId);
      }
    }

    let extraPointReads = 0;
    const missingRefList = Array.from(missingRefIds);
    const txCol = this.db.collection("users").doc(ownerId).collection("transactions");
    for (let i = 0; i < missingRefList.length; i += 100) {
      const chunk = missingRefList.slice(i, i + 100);
      extraPointReads += chunk.length;
      const snaps = await this.db.getAll(...chunk.map((id) => txCol.doc(id)));
      for (const snap of snaps) {
        if (snap.exists) {
          const tx = mapTxDoc(snap);
          txById.set(tx.id, tx);
        }
      }
    }

    const wallets: WalletRecord[] = walletSnap.docs.slice(0, maxBatchSize).map((doc) => {
      const d = doc.data() ?? {};
      return {
        id: doc.id,
        ownerId: String(d.ownerId ?? ownerId),
        name: String(d.name ?? ""),
        balanceMinor: Number(d.balanceMinor ?? 0),
        isEstimatedBalance: d.isEstimatedBalance !== false,
        lastAuditId: typeof d.lastAuditId === "string" ? d.lastAuditId : undefined,
        lastObservedBalanceAtEpochMs:
          typeof d.lastObservedBalanceAtEpochMs === "number" ? d.lastObservedBalanceAtEpochMs : null,
        lastObservedBalanceEventId:
          typeof d.lastObservedBalanceEventId === "string" ? d.lastObservedBalanceEventId : null,
        archived: d.archived === true || d.isArchived === true,
        isArchived: d.isArchived === true || d.archived === true,
        updatedAtMs: toEpochMs(d.updatedAtMs ?? d.updatedAt, 0)
      };
    });

    const readOpsCount =
      inboxSnap.size +
      sourceEvSnap.size +
      txSnap.size +
      outboxSnap.size +
      walletSnap.size +
      extraPointReads;

    return {
      inboxEvents,
      serverSourceEvents,
      canonicalTransactions: Array.from(txById.values()),
      notificationOutbox,
      wallets,
      truncatedCollections,
      readOpsCount
    };
  }

  async saveRedactedAuditReport(report: PeriodicAuditReport): Promise<{ readonly writeOpsCount: number }> {
    const check = assertAuditReportZeroPii(report);
    if (!check.clean) {
      throw new Error(`Refusing to persist audit report containing potential PII: ${check.violations.join(",")}`);
    }
    await this.db
      .collection("bank_reconciliation_audits")
      .doc(report.correlationId)
      .set({
        ...report,
        savedAt: Timestamp.fromMillis(report.asOfMs)
      });
    return { writeOpsCount: 1 };
  }
}
