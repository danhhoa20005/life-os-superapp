import * as assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  FcmMulticastResult,
  FcmPushSender,
  NEUTRAL_OS_PUSH_BODY,
  NEUTRAL_OS_PUSH_TITLE,
  RealtimeBankingCoordinator
} from "../bankingEngine";
import { resolveBankCapability } from "../capabilities";
import { FirebaseAdminFcmSender } from "../firestoreStore";
import { SerializedMemoryBankingStore } from "../memoryStore";
import { computeSoftWindowFingerprint } from "../schema";
import { computeHmacSha256Hex } from "../security";

const TEST_SECRET = "lifeos_test_webhook_hmac_secret_2026_secure";

class RecordingFcmSender implements FcmPushSender {
  public calls: Array<{
    tokens: readonly string[];
    notificationId: string;
    title: string;
    body: string;
    lockscreenPrivate: boolean;
    data: Record<string, string>;
  }> = [];
  public shouldFail = false;
  public invalidTokensToReport: string[] = [];
  public transientFailuresByToken = new Map<string, string>();
  public onBeforeSend?: () => Promise<void> | void;

  async sendToUserDevices(params: {
    tokens: readonly string[];
    notificationId: string;
    title: string;
    body: string;
    lockscreenPrivate: boolean;
    soundEnabled: boolean;
    data: Record<string, string>;
  }): Promise<FcmMulticastResult> {
    if (this.onBeforeSend) {
      await this.onBeforeSend();
    }
    this.calls.push({
      tokens: params.tokens,
      notificationId: params.notificationId,
      title: params.title,
      body: params.body,
      lockscreenPrivate: params.lockscreenPrivate,
      data: params.data
    });
    if (this.shouldFail) {
      return {
        successCount: 0,
        failureCount: params.tokens.length,
        invalidTokens: this.invalidTokensToReport,
        retryableError: "messaging/internal-error"
      };
    }

    const invalidTokens: string[] = [];
    const succeededTokens: string[] = [];
    const failedTokens: Record<string, string> = {};
    let retryableError: string | undefined;

    for (const tok of params.tokens) {
      if (this.invalidTokensToReport.includes(tok)) {
        invalidTokens.push(tok);
      } else if (this.transientFailuresByToken.has(tok)) {
        const errCode = this.transientFailuresByToken.get(tok)!;
        failedTokens[tok] = errCode;
        retryableError = errCode;
      } else {
        succeededTokens.push(tok);
      }
    }

    return {
      successCount: succeededTokens.length,
      failureCount: invalidTokens.length + Object.keys(failedTokens).length,
      invalidTokens,
      succeededTokens,
      failedTokens,
      retryableError
    };
  }
}

function buildSignedWebhookRequest(
  payloadObj: Record<string, unknown>,
  nowMs: number,
  secret: string = TEST_SECRET,
  overrideTimestampSec?: number
) {
  const rawBody = Buffer.from(JSON.stringify(payloadObj), "utf8");
  const tsSec = overrideTimestampSec ?? Math.floor(nowMs / 1000);
  const sigHex = computeHmacSha256Hex(secret, `${tsSec}.${rawBody.toString("utf8")}`);
  return {
    method: "POST",
    rawBody,
    nowMs,
    headers: {
      "x-sepay-signature": `sha256=${sigHex}`,
      "x-sepay-timestamp": String(tsSec)
    }
  };
}

describe("Life OS Real-Time Banking Backend — T01..T24 Verification Suite", () => {
  const baseNowMs = Date.parse("2026-11-23T09:30:10+07:00");

  async function createHarness() {
    const store = new SerializedMemoryBankingStore();
    const fcm = new RecordingFcmSender();
    const coordinator = new RealtimeBankingCoordinator(store, fcm, () => TEST_SECRET);

    store.wallets.set("user_minh::wallet_vcb", {
      id: "wallet_vcb",
      ownerId: "user_minh",
      name: "Vietcombank Chính",
      balanceMinor: 10000000,
      isEstimatedBalance: true,
      bankCode: "VCB",
      maskedAccount: "•••• 8888",
      updatedAtMs: baseNowMs
    });

    store.wallets.set("user_minh::wallet_tpb", {
      id: "wallet_tpb",
      ownerId: "user_minh",
      name: "TPBank Chi tiêu",
      balanceMinor: 5000000,
      isEstimatedBalance: true,
      bankCode: "TPB",
      maskedAccount: "•••• 9999",
      updatedAtMs: baseNowMs
    });

    const vcbLink = await coordinator.verifyAndConnectBankAccount({
      authenticatedUserId: "user_minh",
      bankCode: "VCB",
      accountNumber: "1017588888",
      linkedWalletId: "wallet_vcb",
      providerAccountProof: { verifiedByProviderApi: true, providerConnectionId: "sp_vcb_1" },
      nowMs: baseNowMs
    });

    const tpbLink = await coordinator.verifyAndConnectBankAccount({
      authenticatedUserId: "user_minh",
      bankCode: "TPB",
      accountNumber: "0123499999",
      subAccount: "TKP8899",
      linkedWalletId: "wallet_tpb",
      providerAccountProof: { verifiedByProviderApi: true, providerConnectionId: "sp_tpb_1" },
      nowMs: baseNowMs
    });

    store.userDevices.set("user_minh", [
      {
        deviceId: "pixel_9_pro",
        ownerId: "user_minh",
        fcmToken: "fcm_tok_pixel9_valid",
        platform: "android",
        pushEnabled: true,
        updatedAtMs: baseNowMs
      }
    ]);

    return {
      store,
      fcm,
      coordinator,
      vcbConnection: vcbLink.connection!,
      tpbConnection: tpbLink.connection!
    };
  }

  it("T01 & T12/T13 — Money-in webhook (500,000đ) creates 1 verified income transaction & dispatches FCM", async () => {
    const { store, fcm, coordinator } = await createHarness();
    const req = buildSignedWebhookRequest(
      {
        id: 92704,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 09:30:00",
        accountNumber: "1017588888",
        subAccount: "",
        code: null,
        content: "NGUYEN VAN A chuyen tien",
        transferType: "in",
        description: "NGUYEN VAN A chuyen tien",
        transferAmount: 500000,
        accumulated: 10500000,
        referenceCode: "FT24012345678"
      },
      baseNowMs
    );

    const httpRes = await coordinator.handleSePayWebhookHttp(req);
    assert.equal(httpRes.statusCode, 200);
    assert.deepEqual(httpRes.body, { success: true });
    assert.ok(httpRes.providerEventKey);

    const workerRes = await coordinator.processInboxEvent(httpRes.providerEventKey!, baseNowMs);
    assert.equal(workerRes.state, "PROCESSED");
    assert.ok(workerRes.notificationId);

    const outboxRes = await coordinator.dispatchNotificationOutbox(workerRes.notificationId!, baseNowMs);
    assert.equal(outboxRes?.state, "DELIVERED");
    assert.equal(fcm.calls.length, 1);
    // BANK-08: OS-displayed FCM banner MUST be privacy-neutral by default!
    assert.equal(fcm.calls[0].title, NEUTRAL_OS_PUSH_TITLE);
    assert.equal(fcm.calls[0].body, NEUTRAL_OS_PUSH_BODY);
    assert.equal(fcm.calls[0].lockscreenPrivate, true);
    assert.equal(fcm.calls[0].body.includes("500.000"), false);
    assert.equal(fcm.calls[0].body.includes("NGUYEN VAN A"), false);
    assert.equal(fcm.calls[0].data.transactionId, workerRes.transactionId);
    assert.equal(fcm.calls[0].data.txId, workerRes.transactionId);
    assert.equal(fcm.calls[0].data.privacyMode, "neutral");
    assert.equal(fcm.calls[0].data.sessionBindingRequired, "true");

    const txs = Array.from(store.transactions.values());
    assert.equal(txs.length, 1);
    assert.equal(txs[0].direction, "credit");
    assert.equal(txs[0].kind, "income");
    assert.equal(txs[0].amountMinor, 500000);
    assert.equal(txs[0].verificationStatus, "VERIFIED");
    assert.equal(txs[0].balanceType, "observedBankBalance");
    assert.equal(store.wallets.get("user_minh::wallet_vcb")?.balanceMinor, 10500000);
  });

  it("T02 & T10 — Money-out webhook (200,000đ) on TPBank TKP routes to exact TPBank wallet without touching VCB", async () => {
    const { store, coordinator } = await createHarness();
    const req = buildSignedWebhookRequest(
      {
        id: 92705,
        gateway: "TPBank",
        transactionDate: "2026-11-23 09:31:00",
        accountNumber: "0123499999",
        subAccount: "TKP8899",
        code: null,
        content: "SHOPEE thanh toan don hang",
        transferType: "out",
        description: "SHOPEE thanh toan don hang",
        transferAmount: 200000,
        accumulated: 4800000,
        referenceCode: "FT998877"
      },
      baseNowMs
    );

    const httpRes = await coordinator.handleSePayWebhookHttp(req);
    assert.equal(httpRes.statusCode, 200);
    const workerRes = await coordinator.processInboxEvent(httpRes.providerEventKey!, baseNowMs);
    assert.equal(workerRes.state, "PROCESSED");

    const tx = store.transactions.get(`user_minh::${workerRes.transactionId}`);
    assert.ok(tx);
    assert.equal(tx.walletId, "wallet_tpb");
    assert.equal(tx.kind, "expense");
    assert.equal(tx.categoryName, "Mua sắm"); // Auto-categorized SHOPEE -> Mua sắm
    assert.equal(store.wallets.get("user_minh::wallet_tpb")?.balanceMinor, 4800000);
    assert.equal(store.wallets.get("user_minh::wallet_vcb")?.balanceMinor, 10000000);
  });

  it("T03, T04 & T18 — 10x webhook retries and concurrent Promise.all race condition produce EXACTLY 1 transaction, 1 balance update & 1 FCM push", async () => {
    const { store, fcm, coordinator } = await createHarness();
    const req = buildSignedWebhookRequest(
      {
        id: 93001,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 09:30:00",
        accountNumber: "1017588888",
        subAccount: "",
        code: null,
        content: "LUONG THANG 11",
        transferType: "in",
        description: "LUONG THANG 11",
        transferAmount: 15000000,
        accumulated: 0, // Force delta path so any double-add would be caught!
        referenceCode: "SAL202611"
      },
      baseNowMs
    );

    // Fire 10 webhook deliveries concurrently + process concurrently
    const responses = await Promise.all(
      Array.from({ length: 10 }, () => coordinator.handleSePayWebhookHttp(req))
    );
    for (const r of responses) {
      assert.equal(r.statusCode, 200);
    }

    const eventKey = responses[0].providerEventKey!;
    const workerResults = await Promise.all(
      Array.from({ length: 10 }, () => coordinator.processInboxEvent(eventKey, baseNowMs))
    );

    const processedCount = workerResults.filter((w) => w.state === "PROCESSED").length;
    const duplicateCount = workerResults.filter((w) => w.state === "DUPLICATE").length;
    assert.equal(processedCount, 1);
    assert.equal(duplicateCount, 9);

    // Dispatch outbox multiple times -> only 1 FCM multicast sent!
    const notifId = workerResults.find((w) => w.notificationId)?.notificationId!;
    await Promise.all([
      coordinator.dispatchNotificationOutbox(notifId, baseNowMs),
      coordinator.dispatchNotificationOutbox(notifId, baseNowMs)
    ]);
    // Sequential retry after DELIVERED is a no-op
    await coordinator.dispatchNotificationOutbox(notifId, baseNowMs);

    assert.equal(store.transactions.size, 1);
    // Initial 10,000,000 + 15,000,000 = 25,000,000 (strictly applied ONCE!)
    assert.equal(store.wallets.get("user_minh::wallet_vcb")?.balanceMinor, 25000000);
    assert.equal(fcm.calls.length, 1);
  });

  it("T05 & T24 — Cross-source reconciliation (provisional -> verified AND userConfirmed -> verified) NEVER double-counts wallet balance", async () => {
    const { store, coordinator } = await createHarness();
    const occMs = Date.parse("2026-11-23T09:30:00+07:00");
    const softFp = computeSoftWindowFingerprint({
      ownerId: "user_minh",
      direction: "credit",
      amountMinor: 450000,
      occurredAtMs: occMs
    });

    // Case A: Android created PROVISIONAL (`ledgerApplied: false`, wallet still 10,000,000)
    store.transactions.set("user_minh::prov_android_1", {
      id: "prov_android_1",
      ownerId: "user_minh",
      walletId: "wallet_vcb",
      sourceProvider: "android_device",
      sourceKind: "androidNotification",
      kind: "income",
      direction: "credit",
      amountMinor: 450000,
      currencyCode: "VND",
      merchant: "VCB: NGUYEN MINH",
      description: "VCB: NGUYEN MINH",
      categoryName: "Thu nhập khác",
      occurredAtMs: occMs - 20000,
      receivedAtMs: occMs - 19000,
      monthKey: "2026-11",
      verification: "provisional",
      verificationStatus: "PROVISIONAL",
      reconciliationStatus: "unreconciled_provisional",
      sourceEventKey: "android_ev_1",
      crossSourceFingerprint: "fp_1",
      softWindowFingerprint: softFp,
      balanceAfterMinor: null,
      balanceType: "unknownBalance",
      ledgerApplied: false,
      isVehicleMaintenanceHint: false,
      isRecurringCandidate: false,
      createdAtMs: occMs - 19000,
      updatedAtMs: occMs - 19000
    });

    const reqA = buildSignedWebhookRequest(
      {
        id: 94001,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 09:30:00",
        accountNumber: "1017588888",
        subAccount: "",
        code: null,
        content: "NGUYEN MINH chuyen khoan",
        transferType: "in",
        description: "NGUYEN MINH chuyen khoan",
        transferAmount: 450000,
        accumulated: 0,
        referenceCode: "FT450A"
      },
      baseNowMs
    );
    const httpA = await coordinator.handleSePayWebhookHttp(reqA);
    const workA = await coordinator.processInboxEvent(httpA.providerEventKey!, baseNowMs);
    assert.equal(workA.transactionId, "prov_android_1"); // Upgraded existing tx in-place!
    assert.equal(store.transactions.size, 1);
    assert.equal(store.transactions.get("user_minh::prov_android_1")?.verification, "verified");
    assert.equal(store.wallets.get("user_minh::wallet_vcb")?.balanceMinor, 10450000);

    // Case B: User ALREADY confirmed Android signal (`ledgerApplied: true`, wallet already +300k = 10,750,000)
    const occMsB = Date.parse("2026-11-23T09:32:00+07:00");
    const softFpB = computeSoftWindowFingerprint({
      ownerId: "user_minh",
      direction: "credit",
      amountMinor: 300000,
      occurredAtMs: occMsB
    });
    store.wallets.set("user_minh::wallet_vcb", {
      ...store.wallets.get("user_minh::wallet_vcb")!,
      balanceMinor: 10750000
    });
    store.transactions.set("user_minh::prov_android_2", {
      id: "prov_android_2",
      ownerId: "user_minh",
      walletId: "wallet_vcb",
      sourceProvider: "android_device",
      sourceKind: "androidNotification",
      kind: "income",
      direction: "credit",
      amountMinor: 300000,
      currencyCode: "VND",
      merchant: "VCB: LAN CHUYEN TIEN",
      description: "VCB: LAN CHUYEN TIEN",
      categoryName: "Thu nhập khác",
      occurredAtMs: occMsB,
      receivedAtMs: occMsB,
      monthKey: "2026-11",
      verification: "userConfirmed",
      verificationStatus: "USER_CONFIRMED",
      reconciliationStatus: "unreconciled_provisional",
      sourceEventKey: "android_ev_2",
      crossSourceFingerprint: "fp_2",
      softWindowFingerprint: softFpB,
      balanceAfterMinor: 10750000,
      balanceType: "estimatedWalletBalance",
      ledgerApplied: true, // ALREADY APPLIED!
      isVehicleMaintenanceHint: false,
      isRecurringCandidate: false,
      createdAtMs: occMsB,
      updatedAtMs: occMsB
    });

    const reqB = buildSignedWebhookRequest(
      {
        id: 94002,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 09:32:10",
        accountNumber: "1017588888",
        subAccount: "",
        code: null,
        content: "LAN CHUYEN TIEN",
        transferType: "in",
        description: "LAN CHUYEN TIEN",
        transferAmount: 300000,
        accumulated: 0,
        referenceCode: "FT300B"
      },
      baseNowMs + 120000
    );
    const httpB = await coordinator.handleSePayWebhookHttp(reqB);
    const workB = await coordinator.processInboxEvent(httpB.providerEventKey!, baseNowMs + 120000);
    assert.equal(workB.transactionId, "prov_android_2");
    // Balance MUST stay 10,750,000 — NOT 11,050,000!
    assert.equal(store.wallets.get("user_minh::wallet_vcb")?.balanceMinor, 10750000);
  });

  it("T06 — Two separate same-amount transfers within 2 minutes with distinct referenceCode are NOT merged", async () => {
    const { store, coordinator } = await createHarness();
    const req1 = buildSignedWebhookRequest(
      {
        id: 95001,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 09:30:00",
        accountNumber: "1017588888",
        subAccount: "",
        code: null,
        content: "Khach A chuyen 100k",
        transferType: "in",
        description: "Khach A",
        transferAmount: 100000,
        accumulated: 0,
        referenceCode: "FT_DISTINCT_01"
      },
      baseNowMs
    );
    const req2 = buildSignedWebhookRequest(
      {
        id: 95002,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 09:31:30",
        accountNumber: "1017588888",
        subAccount: "",
        code: null,
        content: "Khach B chuyen 100k",
        transferType: "in",
        description: "Khach B",
        transferAmount: 100000,
        accumulated: 0,
        referenceCode: "FT_DISTINCT_02"
      },
      baseNowMs + 90000
    );

    const h1 = await coordinator.handleSePayWebhookHttp(req1);
    const h2 = await coordinator.handleSePayWebhookHttp(req2);
    await coordinator.processInboxEvent(h1.providerEventKey!, baseNowMs);
    await coordinator.processInboxEvent(h2.providerEventKey!, baseNowMs + 90000);

    assert.equal(store.transactions.size, 2);
    assert.equal(store.wallets.get("user_minh::wallet_vcb")?.balanceMinor, 10200000);
  });

  it("T07, T08, T09 & T19 — Rejects invalid HMAC, expired replay timestamp, OTP payload, and ignores unlinked/injected userId", async () => {
    const { store, coordinator } = await createHarness();

    // T07: Tampered HMAC signature
    const badSigReq = buildSignedWebhookRequest(
      {
        id: 96001,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 09:30:00",
        accountNumber: "1017588888",
        transferType: "in",
        transferAmount: 500000
      },
      baseNowMs,
      "wrong_attacker_secret_key_00000000"
    );
    const r7 = await coordinator.handleSePayWebhookHttp(badSigReq);
    assert.equal(r7.statusCode, 401);

    // T08: Replay attack (timestamp 600s old > 300s limit)
    const replayReq = buildSignedWebhookRequest(
      {
        id: 96002,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 09:30:00",
        accountNumber: "1017588888",
        transferType: "in",
        transferAmount: 500000
      },
      baseNowMs,
      TEST_SECRET,
      Math.floor(baseNowMs / 1000) - 600
    );
    const r8 = await coordinator.handleSePayWebhookHttp(replayReq);
    assert.equal(r8.statusCode, 401);
    assert.equal(r8.body.error, "REPLAY_EXPIRED");

    // T19: OTP / security code in content is blocked at validation gate
    const otpReq = buildSignedWebhookRequest(
      {
        id: 96003,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 09:30:00",
        accountNumber: "1017588888",
        content: "Ma xac thuc Smart OTP cua quy khach la 482910",
        transferType: "in",
        transferAmount: 500000
      },
      baseNowMs
    );
    const r19 = await coordinator.handleSePayWebhookHttp(otpReq);
    assert.equal(r19.statusCode, 400);
    assert.equal(r19.body.error, "BLOCKED_OTP_SECRET");

    // T09: Unlinked bank account with attacker-injected `userId: "user_minh"` MUST NOT credit user_minh!
    const unlinkedReq = buildSignedWebhookRequest(
      {
        id: 96004,
        userId: "user_minh", // Untrusted external field!
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 09:30:00",
        accountNumber: "9999999999", // Not linked!
        content: "Spoof attempt",
        transferType: "in",
        transferAmount: 9000000
      },
      baseNowMs
    );
    const r9 = await coordinator.handleSePayWebhookHttp(unlinkedReq);
    assert.equal(r9.statusCode, 200);
    const w9 = await coordinator.processInboxEvent(r9.providerEventKey!, baseNowMs);
    assert.equal(w9.state, "FAILED_PERMANENT");
    assert.equal(store.transactions.size, 0);
    assert.equal(store.wallets.get("user_minh::wallet_vcb")?.balanceMinor, 10000000);
  });

  it("T14, T15, T21, T22, T23 & Durable Failure — FCM error preserves ledger, accumulated=0 safe, capability & ownership enforced", async () => {
    const { store, fcm, coordinator } = await createHarness();

    // Durable failure returns HTTP 503 (NEVER 200) so SePay retries!
    store.simulateInboxWriteFailure = true;
    const reqFail = buildSignedWebhookRequest(
      {
        id: 97001,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 09:30:00",
        accountNumber: "1017588888",
        content: "Chuyen khoan",
        transferType: "in",
        transferAmount: 250000,
        accumulated: 0
      },
      baseNowMs
    );
    const r503 = await coordinator.handleSePayWebhookHttp(reqFail);
    assert.equal(r503.statusCode, 503);
    store.simulateInboxWriteFailure = false;

    // T14 & T15: FCM transport fails AND accumulated = 0 -> transaction saved, wallet becomes 10,250,000 (NOT 0!)
    fcm.shouldFail = true;
    fcm.invalidTokensToReport = ["fcm_tok_pixel9_valid"];
    const rOk = await coordinator.handleSePayWebhookHttp(reqFail);
    assert.equal(rOk.statusCode, 200);
    const wOk = await coordinator.processInboxEvent(rOk.providerEventKey!, baseNowMs);
    assert.equal(wOk.state, "PROCESSED");
    const outFail = await coordinator.dispatchNotificationOutbox(wOk.notificationId!, baseNowMs);
    assert.equal(outFail?.state, "FAILED_RETRYABLE");
    assert.equal(store.transactions.size, 1); // Transaction NOT rolled back!
    assert.equal(store.wallets.get("user_minh::wallet_vcb")?.balanceMinor, 10250000); // NOT 0!
    // Invalid token was automatically deactivated
    assert.equal(store.userDevices.get("user_minh")?.[0].pushEnabled, false);

    // T21: Reverse sync of same SePay ID 97001 is ignored as DUPLICATE
    const rDup = await coordinator.processInboxEvent(rOk.providerEventKey!, baseNowMs + 5000);
    assert.equal(rDup.state, "DUPLICATE");
    assert.equal(store.transactions.size, 1);

    // T22: Vietcombank money-out (`out`) via SePay webhook is rejected because VCB only supports webhook credit
    assert.equal(resolveBankCapability("Vietcombank")?.supportsWebhookDebit, false);
    const vcbOutReq = buildSignedWebhookRequest(
      {
        id: 97002,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 09:31:00",
        accountNumber: "1017588888",
        content: "Chuyen di",
        transferType: "out",
        transferAmount: 100000,
        accumulated: 10150000
      },
      baseNowMs
    );
    const hVcbOut = await coordinator.handleSePayWebhookHttp(vcbOutReq);
    const wVcbOut = await coordinator.processInboxEvent(hVcbOut.providerEventKey!, baseNowMs);
    assert.equal(wVcbOut.state, "FAILED_PERMANENT");

    // T23: Manual input without provider proof fails; cross-user claim of user_minh's VCB account fails!
    store.wallets.set("user_attacker::w_att", {
      id: "w_att",
      ownerId: "user_attacker",
      name: "Ví Kẻ tấn công",
      balanceMinor: 0,
      isEstimatedBalance: true,
      updatedAtMs: baseNowMs
    });
    const unverifiedAttempt = await coordinator.verifyAndConnectBankAccount({
      authenticatedUserId: "user_attacker",
      bankCode: "VCB",
      accountNumber: "8888777766",
      linkedWalletId: "w_att",
      providerAccountProof: { verifiedByProviderApi: false }
    });
    assert.equal(unverifiedAttempt.ok, false);
    assert.equal(unverifiedAttempt.errorCode, "OWNERSHIP_PROOF_REQUIRED");

    const hijackAttempt = await coordinator.verifyAndConnectBankAccount({
      authenticatedUserId: "user_attacker",
      bankCode: "VCB",
      accountNumber: "1017588888", // Already verified by user_minh!
      linkedWalletId: "w_att",
      providerAccountProof: { verifiedByProviderApi: true }
    });
    assert.equal(hijackAttempt.ok, false);
    assert.equal(hijackAttempt.errorCode, "ACCOUNT_ALREADY_LINKED_OTHER_USER");
  });

  it("BG-02 & FIN-05 — Retries FAILED_RETRYABLE outbox with exponential backoff & paginates 250+ SePay transactions idempotently", async () => {
    const { store, fcm, coordinator, vcbConnection } = await createHarness();

    // 1. BG-02: Transient FCM failure twice, then succeeds on scheduled retry sweep without duplicate financial_notifications
    fcm.shouldFail = true;
    const req = buildSignedWebhookRequest(
      {
        id: 98001,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 10:00:00",
        accountNumber: "1017588888",
        content: "BG02 retry test",
        transferType: "in",
        transferAmount: 300000,
        accumulated: 10300000
      },
      baseNowMs
    );
    const h = await coordinator.handleSePayWebhookHttp(req);
    const w = await coordinator.processInboxEvent(h.providerEventKey!, baseNowMs);
    const attempt1 = await coordinator.dispatchNotificationOutbox(w.notificationId!, baseNowMs);
    assert.equal(attempt1?.state, "FAILED_RETRYABLE");
    assert.equal(attempt1?.attemptCount, 1);

    // Before 30s backoff elapses, sweep skips item
    const earlySweep = await coordinator.retryDueNotificationOutboxBatch(baseNowMs + 5_000);
    assert.equal(earlySweep.attempted, 0);

    // After 31s backoff elapses and FCM recovers -> DELIVERED!
    fcm.shouldFail = false;
    const dueSweep = await coordinator.retryDueNotificationOutboxBatch(baseNowMs + 31_000);
    assert.equal(dueSweep.attempted, 1);
    assert.equal(dueSweep.delivered, 1);
    assert.equal(store.financialNotifications.size, 1); // Zero duplicate in-app notification!

    // 2. FIN-05: 250 transactions across 3 pages (100 + 100 + 50), plus mid-run network retry idempotency
    const allItems = Array.from({ length: 250 }, (_, idx) => ({
      id: 99500 - idx,
      bank_brand_name: "Vietcombank",
      transaction_date: "2026-11-23 11:00:00",
      transaction_content: `Backfill item #${idx + 1}`,
      amount_in: 10_000,
      amount_out: 0,
      accumulated: 0,
      reference_number: `REF_BF_${idx + 1}`
    }));

    let failOnPageTwoOnce = true;
    await assert.rejects(() =>
      coordinator.reconcilePaginatedSePayPages({
        ownerId: "user_minh",
        connectionId: vcbConnection.id,
        accountNumber: "1017588888",
        bankName: "Vietcombank",
        pageSize: 100,
        maxPages: 5,
        nowMs: baseNowMs + 60_000,
        fetchPage: async (pageIndex, limit) => {
          if (pageIndex === 1 && failOnPageTwoOnce) {
            failOnPageTwoOnce = false;
            throw new Error("TRANSIENT_NETWORK_DROP");
          }
          return allItems.slice(pageIndex * limit, (pageIndex + 1) * limit);
        }
      })
    );

    // Resume backfill from page 0: first 100 are skipped as DUPLICATE, remaining 150 process cleanly -> 250 total!
    const resumed = await coordinator.reconcilePaginatedSePayPages({
      ownerId: "user_minh",
      connectionId: vcbConnection.id,
      accountNumber: "1017588888",
      bankName: "Vietcombank",
      pageSize: 100,
      maxPages: 5,
      nowMs: baseNowMs + 120_000,
      fetchPage: async (pageIndex, limit) => allItems.slice(pageIndex * limit, (pageIndex + 1) * limit)
    });

    assert.equal(resumed.pagesFetched, 3);
    assert.equal(resumed.fetchedCount, 250);
    assert.equal(resumed.duplicateCount, 100);
    assert.equal(resumed.processedCount, 150);
    assert.equal(resumed.newestExternalTxId, "99500");
    // 1 initial BG-02 tx + 250 paginated backfill txs = 251 exact canonical transactions!
    assert.equal(store.transactions.size, 251);
  });

  it("Finding 3 — Matches SePay bank + account + subAccount + status, verifies caller wallet, and atomically enforces single claim under concurrency", async () => {
    const store = new SerializedMemoryBankingStore();
    const fcm = new RecordingFcmSender();
    const coordinator = new RealtimeBankingCoordinator(store, fcm, () => TEST_SECRET);

    store.wallets.set("u_alice::w_alice_mb", {
      id: "w_alice_mb",
      ownerId: "u_alice",
      name: "MB Alice",
      balanceMinor: 1000000,
      isEstimatedBalance: true,
      updatedAtMs: baseNowMs
    });
    store.wallets.set("u_bob::w_bob_mb", {
      id: "w_bob_mb",
      ownerId: "u_bob",
      name: "MB Bob",
      balanceMinor: 1000000,
      isEstimatedBalance: true,
      updatedAtMs: baseNowMs
    });

    // Mock SePay response where SAME digits `0123456789` exist at TWO different banks (VCB & MB), plus VA / inactive cases
    const dualBankSepayList = [
      {
        id: "7001",
        account_number: "0123456789",
        bank_short_name: "VCB",
        sub_account: "VA_VCB",
        accumulated: 5000000,
        active: "1"
      },
      {
        id: "7002",
        account_number: "0123456789",
        bank_short_name: "MBBank",
        sub_account: "VA_MB",
        accumulated: 2000000,
        active: "1"
      }
    ];

    // 1. Missing bankCode is rejected fail-closed
    const missingBankRes = await coordinator.verifyAndConnectBankAccount({
      authenticatedUserId: "u_alice",
      bankCode: "",
      accountNumber: "0123456789",
      linkedWalletId: "w_alice_mb",
      sepayAccounts: dualBankSepayList,
      nowMs: baseNowMs
    });
    assert.equal(missingBankRes.ok, false);
    assert.equal(missingBankRes.errorCode, "BANK_CODE_REQUIRED");

    // 2. Bank not matching SePay list (e.g. TPB for those digits) is rejected
    const wrongBankRes = await coordinator.verifyAndConnectBankAccount({
      authenticatedUserId: "u_alice",
      bankCode: "TPB",
      accountNumber: "0123456789",
      linkedWalletId: "w_alice_mb",
      sepayAccounts: dualBankSepayList,
      nowMs: baseNowMs
    });
    assert.equal(wrongBankRes.ok, false);
    assert.equal(wrongBankRes.errorCode, "BANK_MISMATCH_OR_UNVERIFIED");

    // 3. Ambiguous SePay response (two active entries with identical bank+account & no differentiating VA requested) is rejected
    const ambiguousList = [
      { id: "7010", account_number: "555666777", bank_short_name: "MB", sub_account: "VA1", active: "1" },
      { id: "7011", account_number: "555666777", bank_short_name: "MB", sub_account: "VA2", active: "1" }
    ];
    const ambigRes = await coordinator.verifyAndConnectBankAccount({
      authenticatedUserId: "u_alice",
      bankCode: "MB",
      accountNumber: "555666777",
      linkedWalletId: "w_alice_mb",
      sepayAccounts: ambiguousList,
      nowMs: baseNowMs
    });
    assert.equal(ambigRes.ok, false);
    assert.equal(ambigRes.errorCode, "AMBIGUOUS_SEPAY_ACCOUNT");

    // 4. Wrong subAccount is rejected
    const wrongSubRes = await coordinator.verifyAndConnectBankAccount({
      authenticatedUserId: "u_alice",
      bankCode: "MB",
      accountNumber: "0123456789",
      subAccount: "WRONG_VA",
      linkedWalletId: "w_alice_mb",
      sepayAccounts: dualBankSepayList,
      nowMs: baseNowMs
    });
    assert.equal(wrongSubRes.ok, false);
    assert.equal(wrongSubRes.errorCode, "SUBACCOUNT_MISMATCH");

    // 5. Inactive SePay account is rejected
    const inactiveRes = await coordinator.verifyAndConnectBankAccount({
      authenticatedUserId: "u_alice",
      bankCode: "VCB",
      accountNumber: "9988776655",
      linkedWalletId: "w_alice_mb",
      sepayAccounts: [
        { id: "7099", account_number: "9988776655", bank_short_name: "VCB", active: false }
      ],
      nowMs: baseNowMs
    });
    assert.equal(inactiveRes.ok, false);
    assert.equal(inactiveRes.errorCode, "INACTIVE_SEPAY_ACCOUNT");

    // 6. Wallet owned by another user (u_alice passing u_bob's walletId) is rejected
    const wrongWalletRes = await coordinator.verifyAndConnectBankAccount({
      authenticatedUserId: "u_alice",
      bankCode: "MB",
      accountNumber: "0123456789",
      subAccount: "VA_MB",
      linkedWalletId: "w_bob_mb",
      sepayAccounts: dualBankSepayList,
      nowMs: baseNowMs
    });
    assert.equal(wrongWalletRes.ok, false);
    assert.equal(wrongWalletRes.errorCode, "WALLET_NOT_FOUND_OR_FORBIDDEN");

    // 7. Concurrent link race on identical SePay MB account -> strictly 1 wins, persists SePay-sourced fields!
    const [raceA, raceB] = await Promise.all([
      coordinator.verifyAndConnectBankAccount({
        authenticatedUserId: "u_alice",
        bankCode: "mbbank", // lowercase alias from client
        accountNumber: "0123456789",
        subAccount: "va_mb", // lowercase from client
        linkedWalletId: "w_alice_mb",
        sepayAccounts: dualBankSepayList,
        nowMs: baseNowMs
      }),
      coordinator.verifyAndConnectBankAccount({
        authenticatedUserId: "u_bob",
        bankCode: "MB",
        accountNumber: "0123456789",
        subAccount: "VA_MB",
        linkedWalletId: "w_bob_mb",
        sepayAccounts: dualBankSepayList,
        nowMs: baseNowMs
      })
    ]);

    const winners = [raceA, raceB].filter((r) => r.ok);
    const losers = [raceA, raceB].filter((r) => !r.ok);
    assert.equal(winners.length, 1);
    assert.equal(losers.length, 1);
    assert.equal(losers[0].errorCode, "ACCOUNT_ALREADY_LINKED_OTHER_USER");
    // Persisted fields MUST come from verified SePay response, not raw lowercase client args
    assert.equal(winners[0].connection?.bankCode, "MB");
    assert.equal(winners[0].connection?.bankName, "MB Bank");
    assert.equal(winners[0].connection?.subAccount, "VA_MB");
    assert.equal(winners[0].connection?.providerConnectionId, "sepay_ba_7002");

    // 8. Disconnecting releases the claim so another verified owner can later claim it
    const winnerOwner = winners[0].connection!.ownerId;
    const loserOwner = winnerOwner === "u_alice" ? "u_bob" : "u_alice";
    const loserWallet = loserOwner === "u_alice" ? "w_alice_mb" : "w_bob_mb";
    await store.disconnectConnection(winnerOwner, winners[0].connection!.id, baseNowMs + 5000);
    const relinkRes = await coordinator.verifyAndConnectBankAccount({
      authenticatedUserId: loserOwner,
      bankCode: "MB",
      accountNumber: "0123456789",
      subAccount: "VA_MB",
      linkedWalletId: loserWallet,
      sepayAccounts: dualBankSepayList,
      nowMs: baseNowMs + 6000
    });
    assert.equal(relinkRes.ok, true);
    assert.equal(relinkRes.connection?.ownerId, loserOwner);
  });

  it("H2 — Atomic revocation updates server connection + user mirror + releases claims + rejects subsequent webhooks", async () => {
    const { store, fcm, coordinator, vcbConnection } = await createHarness();
    assert.equal(vcbConnection.grantVersion, 1);
    assert.equal(vcbConnection.consentEnabled, true);

    // Non-owner cannot revoke another user's connection
    await assert.rejects(
      () => coordinator.revokeConnection("u_intruder", vcbConnection.id, baseNowMs + 1000),
      /FORBIDDEN_CONNECTION_OWNER/
    );

    // Owner revokes atomically
    await coordinator.revokeConnection("user_minh", vcbConnection.id, baseNowMs + 2000);

    const serverConn = store.serverConnections.get(vcbConnection.id);
    assert.ok(serverConn);
    assert.equal(serverConn.status, "revoked");
    assert.equal(serverConn.consentStatus, "revoked");
    assert.equal(serverConn.consentEnabled, false);
    assert.equal(serverConn.grantVersion, 2);
    assert.equal(serverConn.revokedAtMs, baseNowMs + 2000);

    const userMirror = store.userConnections.get("user_minh")?.get(vcbConnection.id);
    assert.ok(userMirror);
    assert.equal(userMirror.status, "disconnected");
    assert.equal(userMirror.consentStatus, "revoked");
    assert.equal(userMirror.consentEnabled, false);
    assert.equal(userMirror.revokedAtMs, baseNowMs + 2000);

    // Claims are released
    const claims = Array.from(store.bankAccountClaims.values()).filter(
      (c) => c.connectionId === vcbConnection.id
    );
    assert.ok(claims.length >= 1);
    for (const c of claims) {
      assert.equal(c.status, "disconnected");
    }

    // Subsequent webhook after revocation MUST be ignored/rejected at ingestion and processing!
    const postRevokeReq = buildSignedWebhookRequest(
      {
        id: 991001,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 09:35:00",
        accountNumber: "1017588888",
        content: "After revoke transfer",
        transferType: "in",
        transferAmount: 750000,
        accumulated: 10750000,
        referenceCode: "FT_AFTER_REVOKE"
      },
      baseNowMs + 3000
    );
    const httpRes = await coordinator.handleSePayWebhookHttp(postRevokeReq);
    assert.equal(httpRes.statusCode, 200);
    const inbox = await store.getInboxEvent(httpRes.providerEventKey!);
    assert.equal(inbox?.state, "FAILED_PERMANENT");
    assert.equal(inbox?.connectionId, null);
    assert.equal(inbox?.ownerId, null);

    const procRes = await coordinator.processInboxEvent(httpRes.providerEventKey!, baseNowMs + 3000);
    assert.equal(procRes.state, "FAILED_PERMANENT");
    assert.equal(store.transactions.size, 0);
    assert.equal(store.wallets.get("user_minh::wallet_vcb")?.balanceMinor, 10000000);
    assert.equal(fcm.calls.length, 0);

    // Reconnecting increments grantVersion monotonically (2 -> 3)
    const reconnectRes = await coordinator.verifyAndConnectBankAccount({
      authenticatedUserId: "user_minh",
      bankCode: "VCB",
      accountNumber: "1017588888",
      linkedWalletId: "wallet_vcb",
      providerAccountProof: { verifiedByProviderApi: true, providerConnectionId: "sp_vcb_1" },
      nowMs: baseNowMs + 4000
    });
    assert.equal(reconnectRes.ok, true);
    assert.equal(reconnectRes.connection?.grantVersion, 3);
    assert.equal(reconnectRes.connection?.status, "connected");
    assert.equal(reconnectRes.connection?.consentEnabled, true);
  });

  it("H3 — Pending inbox event & queued outbox notification from User A / Grant v1 are SKIPPED after disconnect & re-link to User B (or reconnect v3)", async () => {
    const store = new SerializedMemoryBankingStore();
    const fcm = new RecordingFcmSender();
    const coordinator = new RealtimeBankingCoordinator(store, fcm, () => TEST_SECRET);

    store.wallets.set("user_a::w_a", {
      id: "w_a",
      ownerId: "user_a",
      name: "VCB User A",
      balanceMinor: 1000000,
      isEstimatedBalance: true,
      updatedAtMs: baseNowMs
    });
    store.wallets.set("user_b::w_b", {
      id: "w_b",
      ownerId: "user_b",
      name: "VCB User B",
      balanceMinor: 2000000,
      isEstimatedBalance: true,
      updatedAtMs: baseNowMs
    });
    store.userDevices.set("user_a", [
      {
        deviceId: "dev_a",
        ownerId: "user_a",
        fcmToken: "fcm_tok_user_a",
        platform: "android",
        pushEnabled: true,
        updatedAtMs: baseNowMs
      }
    ]);
    store.userDevices.set("user_b", [
      {
        deviceId: "dev_b",
        ownerId: "user_b",
        fcmToken: "fcm_tok_user_b",
        platform: "android",
        pushEnabled: true,
        updatedAtMs: baseNowMs
      }
    ]);

    const linkA = await coordinator.verifyAndConnectBankAccount({
      authenticatedUserId: "user_a",
      bankCode: "VCB",
      accountNumber: "1017599999",
      linkedWalletId: "w_a",
      providerAccountProof: { verifiedByProviderApi: true, providerConnectionId: "sp_shared_1" },
      nowMs: baseNowMs
    });
    assert.equal(linkA.ok, true);
    assert.equal(linkA.connection?.grantVersion, 1);

    // 1. Webhook #1 arrives & is ingested while User A / Grant v1 is active, BEFORE async worker runs
    const pendingReq = buildSignedWebhookRequest(
      {
        id: 880101,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 09:30:00",
        accountNumber: "1017599999",
        content: "User A pending transfer",
        transferType: "in",
        transferAmount: 500000,
        accumulated: 1500000,
        referenceCode: "FT_H3_PENDING"
      },
      baseNowMs + 500
    );
    const httpPending = await coordinator.handleSePayWebhookHttp(pendingReq);
    assert.equal(httpPending.statusCode, 200);
    const inboxPending = await store.getInboxEvent(httpPending.providerEventKey!);
    assert.equal(inboxPending?.ownerId, "user_a");
    assert.equal(inboxPending?.connectionId, linkA.connection!.id);
    assert.equal(inboxPending?.walletId, "w_a");
    assert.equal(inboxPending?.grantVersion, 1);

    // 2. Webhook #2 arrives AND finishes processing into User A's ledger & outbox, BEFORE FCM push runs
    const queuedOutboxReq = buildSignedWebhookRequest(
      {
        id: 880102,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 09:30:10",
        accountNumber: "1017599999",
        content: "User A queued outbox transfer",
        transferType: "in",
        transferAmount: 250000,
        accumulated: 1750000,
        referenceCode: "FT_H3_OUTBOX"
      },
      baseNowMs + 600
    );
    const httpQueued = await coordinator.handleSePayWebhookHttp(queuedOutboxReq);
    const procQueued = await coordinator.processInboxEvent(httpQueued.providerEventKey!, baseNowMs + 700);
    assert.equal(procQueued.state, "PROCESSED");
    const queuedOutbox = await store.getOutboxRecord(procQueued.notificationId!);
    assert.equal(queuedOutbox?.ownerId, "user_a");
    assert.equal(queuedOutbox?.connectionId, linkA.connection!.id);
    assert.equal(queuedOutbox?.grantVersion, 1);

    // 3. NOW User A disconnects and User B links the exact same bank account BEFORE pending inbox & queued outbox execute!
    await coordinator.revokeConnection("user_a", linkA.connection!.id, baseNowMs + 1000);
    const linkB = await coordinator.verifyAndConnectBankAccount({
      authenticatedUserId: "user_b",
      bankCode: "VCB",
      accountNumber: "1017599999",
      linkedWalletId: "w_b",
      providerAccountProof: { verifiedByProviderApi: true, providerConnectionId: "sp_shared_1" },
      nowMs: baseNowMs + 1500
    });
    assert.equal(linkB.ok, true);
    assert.equal(linkB.connection?.ownerId, "user_b");

    // Process User A's pending inbox event -> MUST skip and NEVER write to User B (or User A)!
    const skippedInboxRes = await coordinator.processInboxEvent(httpPending.providerEventKey!, baseNowMs + 2000);
    assert.equal(skippedInboxRes.state, "skipped_revoked_or_reassigned");
    const finalInbox = await store.getInboxEvent(httpPending.providerEventKey!);
    assert.equal(finalInbox?.status, "skipped_revoked_or_reassigned");
    assert.ok(finalInbox?.reason);

    // User B MUST have 0 transactions, 0 notifications, untouched balance 2,000,000!
    assert.equal(store.wallets.get("user_b::w_b")?.balanceMinor, 2000000);
    const userBTxs = Array.from(store.transactions.values()).filter((t) => t.ownerId === "user_b");
    const userBNotifs = Array.from(store.financialNotifications.values()).filter((n) => n.ownerId === "user_b");
    assert.equal(userBTxs.length, 0);
    assert.equal(userBNotifs.length, 0);

    // Dispatch User A's queued outbox notification -> MUST drop cleanly WITHOUT sending FCM!
    const skippedOutboxRes = await coordinator.dispatchNotificationOutbox(procQueued.notificationId!, baseNowMs + 2500);
    assert.equal(skippedOutboxRes?.state, "skipped_revoked_or_reassigned");
    assert.equal(fcm.calls.length, 0);

    // 4. Also verify grantVersion mismatch when SAME user reconnects (`v1 -> v2 (revoke) -> v3 (reconnect)`)
    await coordinator.revokeConnection("user_b", linkB.connection!.id, baseNowMs + 3000);
    const linkA2 = await coordinator.verifyAndConnectBankAccount({
      authenticatedUserId: "user_a",
      bankCode: "VCB",
      accountNumber: "1017599999",
      linkedWalletId: "w_a",
      providerAccountProof: { verifiedByProviderApi: true, providerConnectionId: "sp_shared_1" },
      nowMs: baseNowMs + 3500
    });
    assert.equal(linkA2.ok, true);
    assert.equal(linkA2.connection?.grantVersion, 3);

    const staleGrantReq = buildSignedWebhookRequest(
      {
        id: 880103,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 09:32:00",
        accountNumber: "1017599999",
        content: "Stale grant test",
        transferType: "in",
        transferAmount: 100000,
        accumulated: 1850000
      },
      baseNowMs + 4000
    );
    const httpV3 = await coordinator.handleSePayWebhookHttp(staleGrantReq);
    // Simulate stale grantVersion=1 inbox event created prior to reconnect
    const injectedInbox = await store.getInboxEvent(httpV3.providerEventKey!);
    store.inbox.set(httpV3.providerEventKey!, {
      ...injectedInbox!,
      grantVersion: 1
    });
    const staleProc = await coordinator.processInboxEvent(httpV3.providerEventKey!, baseNowMs + 4500);
    assert.equal(staleProc.state, "skipped_revoked_or_reassigned");
    assert.equal(fcm.calls.length, 0);
  });

  it("M8 — Two wallets of the same user with identical amount/direction within 15m without refCode do NOT cross-merge", async () => {
    const { store, coordinator } = await createHarness();
    const occMs = Date.parse("2026-11-23T09:30:00+07:00");

    // Second VCB wallet for the SAME user & SAME bankCode, different account tail (`•••• 7777`)
    store.wallets.set("user_minh::wallet_vcb_2", {
      id: "wallet_vcb_2",
      ownerId: "user_minh",
      name: "Vietcombank Phụ",
      balanceMinor: 3000000,
      isEstimatedBalance: true,
      bankCode: "VCB",
      maskedAccount: "•••• 7777",
      updatedAtMs: baseNowMs
    });

    const softFp = computeSoftWindowFingerprint({
      ownerId: "user_minh",
      direction: "credit",
      amountMinor: 250000,
      occurredAtMs: occMs
    });

    // Android notification arrived on DIFFERENT wallet (`wallet_tpb`, 250,000đ credit, NO refCode)
    store.transactions.set("user_minh::android_tpb_250k", {
      id: "android_tpb_250k",
      ownerId: "user_minh",
      walletId: "wallet_tpb",
      sourceProvider: "android_device",
      sourceKind: "androidNotification",
      kind: "income",
      direction: "credit",
      amountMinor: 250000,
      currencyCode: "VND",
      bankCode: "TPB",
      accountMasked: "•••• 9999",
      accountTail: "9999",
      merchant: "TPB: Chuyen khoan 250k",
      description: "TPB: Chuyen khoan 250k",
      categoryName: "Thu nhập khác",
      occurredAtMs: occMs - 10_000,
      receivedAtMs: occMs - 9_000,
      monthKey: "2026-11",
      verification: "provisional",
      verificationStatus: "PROVISIONAL",
      reconciliationStatus: "unreconciled_provisional",
      sourceEventKey: "android_tpb_ev_1",
      crossSourceFingerprint: "fp_tpb_250k",
      softWindowFingerprint: softFp,
      balanceAfterMinor: null,
      balanceType: "unknownBalance",
      ledgerApplied: false,
      isVehicleMaintenanceHint: false,
      isRecurringCandidate: false,
      createdAtMs: occMs - 9_000,
      updatedAtMs: occMs - 9_000
    });

    // Also add an Android notification on `wallet_vcb_2` (250,000đ credit, same VCB bank, NO refCode)
    store.transactions.set("user_minh::android_vcb2_250k", {
      id: "android_vcb2_250k",
      ownerId: "user_minh",
      walletId: "wallet_vcb_2",
      sourceProvider: "android_device",
      sourceKind: "androidNotification",
      kind: "income",
      direction: "credit",
      amountMinor: 250000,
      currencyCode: "VND",
      bankCode: "VCB",
      accountMasked: "•••• 7777",
      accountTail: "7777",
      merchant: "VCB 7777: Chuyen khoan 250k",
      description: "VCB 7777: Chuyen khoan 250k",
      categoryName: "Thu nhập khác",
      occurredAtMs: occMs - 5_000,
      receivedAtMs: occMs - 4_000,
      monthKey: "2026-11",
      verification: "provisional",
      verificationStatus: "PROVISIONAL",
      reconciliationStatus: "unreconciled_provisional",
      sourceEventKey: "android_vcb2_ev_1",
      crossSourceFingerprint: "fp_vcb2_250k",
      softWindowFingerprint: softFp,
      balanceAfterMinor: null,
      balanceType: "unknownBalance",
      ledgerApplied: false,
      isVehicleMaintenanceHint: false,
      isRecurringCandidate: false,
      createdAtMs: occMs - 4_000,
      updatedAtMs: occMs - 4_000
    });

    // Also add a same-wallet candidate with a CONFLICTING accountTail ("0000" vs VCB connection tail "8888")
    store.transactions.set("user_minh::android_wrong_tail", {
      id: "android_wrong_tail",
      ownerId: "user_minh",
      walletId: "wallet_vcb",
      sourceProvider: "android_device",
      sourceKind: "androidNotification",
      kind: "income",
      direction: "credit",
      amountMinor: 250000,
      currencyCode: "VND",
      bankCode: "VCB",
      accountMasked: "•••• 0000",
      accountTail: "0000",
      merchant: "VCB 0000: Chuyen khoan 250k",
      description: "VCB 0000: Chuyen khoan 250k",
      categoryName: "Thu nhập khác",
      occurredAtMs: occMs - 3_000,
      receivedAtMs: occMs - 2_000,
      monthKey: "2026-11",
      verification: "provisional",
      verificationStatus: "PROVISIONAL",
      reconciliationStatus: "unreconciled_provisional",
      sourceEventKey: "android_tail_ev_1",
      crossSourceFingerprint: "fp_tail_250k",
      softWindowFingerprint: softFp,
      balanceAfterMinor: null,
      balanceType: "unknownBalance",
      ledgerApplied: false,
      isVehicleMaintenanceHint: false,
      isRecurringCandidate: false,
      createdAtMs: occMs - 2_000,
      updatedAtMs: occMs - 2_000
    });

    // SePay webhook arrives for `wallet_vcb` (`1017588888`, 250,000đ credit, NO refCode)
    const vcbWebhook = buildSignedWebhookRequest(
      {
        id: 770250,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 09:30:00",
        accountNumber: "1017588888",
        content: "Khach chuyen 250k",
        transferType: "in",
        transferAmount: 250000,
        accumulated: 10250000,
        referenceCode: ""
      },
      baseNowMs
    );
    const httpRes = await coordinator.handleSePayWebhookHttp(vcbWebhook);
    const procRes = await coordinator.processInboxEvent(httpRes.providerEventKey!, baseNowMs);
    assert.equal(procRes.state, "PROCESSED");

    // Must create a NEW distinct verified transaction on `wallet_vcb`, leaving all 3 non-matching Android txs untouched!
    assert.notEqual(procRes.transactionId, "android_tpb_250k");
    assert.notEqual(procRes.transactionId, "android_vcb2_250k");
    assert.notEqual(procRes.transactionId, "android_wrong_tail");
    assert.equal(store.transactions.size, 4);
    assert.equal(store.transactions.get("user_minh::android_tpb_250k")?.verification, "provisional");
    assert.equal(store.transactions.get("user_minh::android_tpb_250k")?.walletId, "wallet_tpb");
    assert.equal(store.transactions.get("user_minh::android_vcb2_250k")?.verification, "provisional");
    assert.equal(store.transactions.get("user_minh::android_vcb2_250k")?.walletId, "wallet_vcb_2");
    assert.equal(store.transactions.get("user_minh::android_wrong_tail")?.verification, "provisional");
    assert.equal(store.wallets.get("user_minh::wallet_vcb")?.balanceMinor, 10250000);
    assert.equal(store.wallets.get("user_minh::wallet_vcb_2")?.balanceMinor, 3000000);
    assert.equal(store.wallets.get("user_minh::wallet_tpb")?.balanceMinor, 5000000);
  });

  it("M9 — Monotonic lastObservedBalanceAtEpochMs guard prevents stale webhook & historical sync from regressing wallet balance", async () => {
    const { store, coordinator, vcbConnection } = await createHarness();

    // 1. Newer live webhook arrives FIRST (10:30:00, observed balance = 12,000,000đ)
    const newerReq = buildSignedWebhookRequest(
      {
        id: 660200,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 10:30:00",
        accountNumber: "1017588888",
        content: "Giao dich moi 10h30",
        transferType: "in",
        transferAmount: 2000000,
        accumulated: 12000000,
        referenceCode: "FT_M9_NEW"
      },
      baseNowMs + 3_600_000
    );
    const hNew = await coordinator.handleSePayWebhookHttp(newerReq);
    const pNew = await coordinator.processInboxEvent(hNew.providerEventKey!, baseNowMs + 3_600_000);
    assert.equal(pNew.state, "PROCESSED");
    const walletAfterNew = store.wallets.get("user_minh::wallet_vcb")!;
    assert.equal(walletAfterNew.balanceMinor, 12000000);
    assert.equal(walletAfterNew.isEstimatedBalance, false);
    assert.equal(
      walletAfterNew.lastObservedBalanceAtEpochMs,
      Date.parse("2026-11-23T10:30:00+07:00")
    );
    assert.equal(walletAfterNew.lastObservedBalanceEventId, hNew.providerEventKey);

    // 2. Older out-of-order webhook arrives AFTER (10:15:00, stale observed balance = 10,500,000đ)
    const olderReq = buildSignedWebhookRequest(
      {
        id: 660199,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 10:15:00",
        accountNumber: "1017588888",
        content: "Giao dich cu den tre 10h15",
        transferType: "in",
        transferAmount: 500000,
        accumulated: 10500000,
        referenceCode: "FT_M9_OLD"
      },
      baseNowMs + 3_605_000
    );
    const hOld = await coordinator.handleSePayWebhookHttp(olderReq);
    const pOld = await coordinator.processInboxEvent(hOld.providerEventKey!, baseNowMs + 3_605_000);
    assert.equal(pOld.state, "PROCESSED");

    // Historical tx MUST be recorded idempotently and marked balanceObservationSkippedStale: true
    const staleTx = store.transactions.get(`user_minh::${pOld.transactionId}`);
    assert.ok(staleTx);
    assert.equal(staleTx.balanceObservationSkippedStale, true);
    assert.equal(staleTx.amountMinor, 500000);

    // Wallet balance MUST NOT regress to 10,500,000đ (or add 500k onto 12,000,000đ)!
    const walletAfterOld = store.wallets.get("user_minh::wallet_vcb")!;
    assert.equal(walletAfterOld.balanceMinor, 12000000);
    assert.equal(
      walletAfterOld.lastObservedBalanceAtEpochMs,
      Date.parse("2026-11-23T10:30:00+07:00")
    );
    assert.equal(walletAfterOld.lastObservedBalanceEventId, hNew.providerEventKey);

    // 3. Historical API sync returns mixed-order items:
    //    - 09:00 item with stale accumulated = 9,000,000 (MUST NOT regress!)
    //    - 09:30 item with accumulated = 0 (MUST NOT double-add!)
    //    - 10:45 item with newer accumulated = 13,500,000 (MUST advance monotonically!)
    const syncSummary = await coordinator.reconcilePaginatedSePayPages({
      ownerId: "user_minh",
      connectionId: vcbConnection.id,
      accountNumber: "1017588888",
      bankName: "Vietcombank",
      pageSize: 100,
      maxPages: 2,
      nowMs: baseNowMs + 4_500_000,
      fetchPage: async (pageIndex) => {
        if (pageIndex > 0) return [];
        return [
          {
            id: 660210,
            bank_brand_name: "Vietcombank",
            transaction_date: "2026-11-23 10:45:00",
            transaction_content: "API sync newest 10h45",
            amount_in: 1500000,
            amount_out: 0,
            accumulated: 13500000,
            reference_number: "REF_M9_1045"
          },
          {
            id: 660150,
            bank_brand_name: "Vietcombank",
            transaction_date: "2026-11-23 09:00:00",
            transaction_content: "API sync historical 09h00",
            amount_in: 1000000,
            amount_out: 0,
            accumulated: 9000000,
            reference_number: "REF_M9_0900"
          },
          {
            id: 660160,
            bank_brand_name: "Vietcombank",
            transaction_date: "2026-11-23 09:30:00",
            transaction_content: "API sync historical no-acc 09h30",
            amount_in: 400000,
            amount_out: 0,
            accumulated: 0,
            reference_number: "REF_M9_0930"
          }
        ];
      }
    });
    assert.equal(syncSummary.processedCount, 3);
    assert.equal(store.transactions.size, 5);

    // Because page was sorted chronologically (09:00 -> 09:30 -> 10:45):
    // 09:00 & 09:30 were older than 10:30 so skipped stale; 10:45 advanced balance to 13,500,000!
    const walletAfterSync = store.wallets.get("user_minh::wallet_vcb")!;
    assert.equal(walletAfterSync.balanceMinor, 13500000);
    assert.equal(
      walletAfterSync.lastObservedBalanceAtEpochMs,
      Date.parse("2026-11-23T10:45:00+07:00")
    );
  });

  it("BANK-01 — Outbox CAS lease, crashed DISPATCHING recovery, partial multi-device delivery, starvation-free sweep & targetUid payload", async () => {
    const { store, fcm, coordinator, vcbConnection } = await createHarness();
    store.userDevices.set("user_minh", [
      {
        deviceId: "dev_1",
        ownerId: "user_minh",
        fcmToken: "tok_device_1",
        platform: "android",
        pushEnabled: true,
        updatedAtMs: baseNowMs
      },
      {
        deviceId: "dev_2",
        ownerId: "user_minh",
        fcmToken: "tok_device_2",
        platform: "ios",
        pushEnabled: true,
        updatedAtMs: baseNowMs
      }
    ]);

    const req = buildSignedWebhookRequest(
      {
        id: 110101,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 11:00:00",
        accountNumber: "1017588888",
        content: "Multi device partial delivery",
        transferType: "in",
        transferAmount: 250000,
        accumulated: 10250000,
        referenceCode: "FT_BANK01_1"
      },
      baseNowMs
    );
    const httpRes = await coordinator.handleSePayWebhookHttp(req);
    const procRes = await coordinator.processInboxEvent(httpRes.providerEventKey!, baseNowMs);
    const notifId = procRes.notificationId!;

    // 1. Partial multi-device failure: tok_device_1 succeeds, tok_device_2 gets transient 429/unavailable
    fcm.transientFailuresByToken.set("tok_device_2", "messaging/unavailable");
    const firstAttempt = await coordinator.dispatchNotificationOutbox(notifId, baseNowMs, "worker_a");
    assert.equal(firstAttempt?.state, "FAILED_RETRYABLE");
    assert.equal(firstAttempt?.attemptCount, 1);
    assert.deepEqual(firstAttempt?.deliveredTokens, ["tok_device_1"]);
    assert.deepEqual(firstAttempt?.failedTokens, { tok_device_2: "messaging/unavailable" });
    assert.equal(firstAttempt?.leaseOwner, null);
    assert.equal(fcm.calls.length, 1);
    assert.deepEqual(fcm.calls[0].tokens, ["tok_device_1", "tok_device_2"]);
    // BANK-06 audience binding: targetUid & notificationId in FCM data payload
    assert.equal(fcm.calls[0].data.targetUid, "user_minh");
    assert.equal(fcm.calls[0].data.notificationId, notifId);

    // Next retry sends ONLY to tok_device_2 (NEVER re-sends to already-delivered tok_device_1!)
    fcm.transientFailuresByToken.delete("tok_device_2");
    const retryRes = await coordinator.recoverNotificationOutbox(baseNowMs + 31_000, 50);
    assert.equal(retryRes.delivered, 1);
    assert.equal(fcm.calls.length, 2);
    assert.deepEqual(fcm.calls[1].tokens, ["tok_device_2"]);
    const afterRetry = await store.getOutboxRecord(notifId);
    assert.equal(afterRetry?.state, "DELIVERED");
    assert.deepEqual(afterRetry?.deliveredTokens, ["tok_device_1", "tok_device_2"]);
    assert.deepEqual(afterRetry?.failedTokens, {});

    // 2. CAS conflict prevents duplicate parallel dispatch & crashed worker DISPATCHING lease is rescued after TTL
    const crashOutboxId = "notif_bank01_crash_test";
    await store.outbox.set(crashOutboxId, {
      id: crashOutboxId,
      ownerId: "user_minh",
      transactionId: "tx_crash_1",
      walletId: "wallet_vcb",
      connectionId: vcbConnection.id,
      grantVersion: vcbConnection.grantVersion,
      direction: "credit",
      amountMinor: 100000,
      bankCode: "VCB",
      bankName: "Vietcombank",
      accountMasked: "•••• 8888",
      content: "Crash lease test",
      occurredAtMs: baseNowMs,
      verificationStatus: "VERIFIED",
      state: "PENDING",
      attemptCount: 0,
      version: 1,
      deliveredTokens: [],
      failedTokens: {},
      createdAtMs: baseNowMs,
      updatedAtMs: baseNowMs
    });

    const [claim1, claim2] = await Promise.all([
      coordinator.claimNotificationOutbox(crashOutboxId, baseNowMs, "worker_crash_1", 60_000),
      coordinator.claimNotificationOutbox(crashOutboxId, baseNowMs, "worker_rival_2", 60_000)
    ]);
    assert.equal([claim1.claimed, claim2.claimed].filter(Boolean).length, 1);

    // Before lease TTL (60s), rescuer CANNOT steal active lease
    const prematureClaim = await coordinator.claimNotificationOutbox(
      crashOutboxId,
      baseNowMs + 30_000,
      "worker_early_steal",
      60_000
    );
    assert.equal(prematureClaim.claimed, false);

    // Simulate non-due FAILED_RETRYABLE records flooding the queue so starvation-free query is verified
    for (let i = 0; i < 60; i++) {
      const futureId = `notif_future_${i}`;
      store.outbox.set(futureId, {
        ...afterRetry!,
        id: futureId,
        state: "FAILED_RETRYABLE",
        nextRetryAtMs: baseNowMs + 3_600_000 + i * 1000,
        createdAtMs: baseNowMs - 10_000,
        updatedAtMs: baseNowMs
      });
    }
    // Also seed a stale PENDING item older than 30s
    const stalePendingId = "notif_stale_pending_1";
    store.outbox.set(stalePendingId, {
      ...afterRetry!,
      id: stalePendingId,
      state: "PENDING",
      attemptCount: 0,
      version: 1,
      deliveredTokens: [],
      failedTokens: {},
      createdAtMs: baseNowMs,
      updatedAtMs: baseNowMs
    });

    // After 61s: both expired DISPATCHING (`crashOutboxId`) and stale PENDING (`stalePendingId`) are recovered without starvation!
    const recoverableIds = await store.listRecoverableOutboxIds(baseNowMs + 61_000, 10);
    assert.equal(recoverableIds.includes(crashOutboxId), true);
    assert.equal(recoverableIds.includes(stalePendingId), true);
    assert.equal(recoverableIds.some((id) => id.startsWith("notif_future_")), false);

    const sweepRecover = await coordinator.recoverNotificationOutbox(baseNowMs + 61_000, 10);
    assert.equal(sweepRecover.delivered, 2);
    assert.equal((await store.getOutboxRecord(crashOutboxId))?.state, "DELIVERED");
    assert.equal((await store.getOutboxRecord(stalePendingId))?.state, "DELIVERED");
  });

  it("BANK-02 & DEL-04 — Recovers untriggered inbox, retries to DEAD_LETTER after 6 attempts, minimizes payload, purges expired TTL & enforces deletion tombstone", async () => {
    const { store, coordinator, vcbConnection } = await createHarness();

    // 1. Untriggered PENDING_PROCESSING inbox event rescued after 30s grace window + payload minimized
    const rescueReq = buildSignedWebhookRequest(
      {
        id: 220101,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 11:10:00",
        accountNumber: "1017588888",
        content: "Khach hang minh@example.com 0912345678 chuyen khoan",
        transferType: "in",
        transferAmount: 500000,
        accumulated: 10500000,
        referenceCode: "FT_BANK02_RESCUE"
      },
      baseNowMs
    );
    const httpRescue = await coordinator.handleSePayWebhookHttp(rescueReq);
    assert.equal(httpRescue.statusCode, 200);
    const beforeProcInbox = await store.getInboxEvent(httpRescue.providerEventKey!);
    // Raw accountNumber and email/phone PII were already masked/scrubbed on ingress!
    assert.equal(beforeProcInbox?.payload.accountNumber, "•••• 8888");
    assert.equal(beforeProcInbox?.payload.content.includes("minh@example.com"), false);
    assert.equal(beforeProcInbox?.payload.content.includes("0912345678"), false);

    // Within 5s (< 30s grace window), sweeper leaves fresh PENDING_PROCESSING alone
    const tooEarlySweep = await coordinator.recoverPendingWebhookInbox(baseNowMs + 5_000, 50);
    assert.equal(tooEarlySweep.scanned, 0);

    // After 35s, sweeper rescues & processes it
    const rescueSweep = await coordinator.recoverPendingWebhookInbox(baseNowMs + 35_000, 50);
    assert.equal(rescueSweep.scanned, 1);
    assert.equal(rescueSweep.processed, 1);
    assert.equal(rescueSweep.oldestPendingAgeMs, 35_000);
    assert.equal(store.transactions.size, 1);
    const afterProcInbox = await store.getInboxEvent(httpRescue.providerEventKey!);
    assert.equal(afterProcInbox?.state, "PROCESSED");
    // Raw memo/reference cleared after processing, 7d TTL set!
    assert.equal(afterProcInbox?.payload.content, "");
    assert.equal(afterProcInbox?.payload.description, "");
    assert.equal(afterProcInbox?.payload.referenceCode, "");
    assert.equal(afterProcInbox?.expiresAtMs, baseNowMs + 35_000 + 7 * 24 * 60 * 60 * 1000);

    // 2. Transient processing failures retry with backoff and move to DEAD_LETTER after 6 attempts
    const dlReq = buildSignedWebhookRequest(
      {
        id: 220102,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 11:15:00",
        accountNumber: "1017588888",
        content: "Dead letter transient fail",
        transferType: "in",
        transferAmount: 150000,
        accumulated: 10650000,
        referenceCode: "FT_BANK02_DL"
      },
      baseNowMs
    );
    const httpDl = await coordinator.handleSePayWebhookHttp(dlReq);
    const origRunAtomic = store.runAtomic.bind(store);
    let injectTxError = true;
    store.runAtomic = async (fn) => {
      if (injectTxError) {
        return origRunAtomic(async (ctx) => {
          const wrappedCtx = {
            ...ctx,
            findCandidateTransactions: async () => {
              throw new Error("TRANSIENT_LEDGER_READ_TIMEOUT");
            }
          };
          return fn(wrappedCtx);
        });
      }
      return origRunAtomic(fn);
    };

    let sweepNow = baseNowMs + 40_000;
    for (let attempt = 1; attempt <= 5; attempt++) {
      const m = await coordinator.recoverPendingWebhookInbox(sweepNow, 50);
      assert.equal(m.scanned, 1);
      assert.equal(m.retried, 1);
      assert.equal(m.deadLettered, 0);
      const rec = await store.getInboxEvent(httpDl.providerEventKey!);
      assert.equal(rec?.state, "FAILED_RETRYABLE");
      assert.equal(rec?.attemptCount, attempt);
      sweepNow = (rec?.nextRetryAtMs ?? sweepNow) + 1;
    }

    // Attempt 6 exhausts retry budget -> DEAD_LETTER with 30d TTL!
    const finalSweep = await coordinator.recoverPendingWebhookInbox(sweepNow, 50);
    assert.equal(finalSweep.scanned, 1);
    assert.equal(finalSweep.deadLettered, 1);
    injectTxError = false;

    const dlRecord = await store.getInboxEvent(httpDl.providerEventKey!);
    assert.equal(dlRecord?.state, "DEAD_LETTER");
    assert.equal(dlRecord?.attemptCount, 6);
    assert.equal(dlRecord?.deadLetterReason, "TRANSIENT_LEDGER_READ_TIMEOUT");
    assert.equal(dlRecord?.payload.content, "");
    assert.equal(dlRecord?.expiresAtMs, sweepNow + 30 * 24 * 60 * 60 * 1000);

    // Subsequent sweeps ignore DEAD_LETTER
    const postDlSweep = await coordinator.recoverPendingWebhookInbox(sweepNow + 10_000, 50);
    assert.equal(postDlSweep.scanned, 0);

    // 3. Unlinked inbox records (`ownerId == null`) and expired docs past `expiresAtMs` are purged by `purgeExpiredInboxRecords`
    const unlinkedReq = buildSignedWebhookRequest(
      {
        id: 220103,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 11:20:00",
        accountNumber: "9999888877",
        content: "Unlinked sensitive memo",
        transferType: "in",
        transferAmount: 50000
      },
      baseNowMs
    );
    const httpUnlinked = await coordinator.handleSePayWebhookHttp(unlinkedReq);
    const unlinkedRec = await store.getInboxEvent(httpUnlinked.providerEventKey!);
    assert.equal(unlinkedRec?.ownerId, null);
    assert.equal(unlinkedRec?.payload.content, "");

    // Not yet expired at +1 day -> 0 purged
    const notExpiredPurge = await coordinator.purgeExpiredInboxRecords(baseNowMs + 86_400_000, 100);
    assert.equal(notExpiredPurge.purged, 0);

    // At +8 days -> PROCESSED + unlinked records (7d TTL) are purged; DEAD_LETTER (30d TTL) remains!
    const purgeAt8d = await coordinator.purgeExpiredInboxRecords(baseNowMs + 8 * 86_400_000, 100);
    assert.equal(purgeAt8d.purged, 2);
    assert.equal(await store.getInboxEvent(httpUnlinked.providerEventKey!), null);
    assert.equal(await store.getInboxEvent(httpRescue.providerEventKey!), null);
    assert.ok(await store.getInboxEvent(httpDl.providerEventKey!));

    // 4. DEL-04: account_deletion_tombstones freezes both webhook ingestion AND inbox processing!
    // First, create a pending inbox event BEFORE tombstone appears
    const preFreezeReq = buildSignedWebhookRequest(
      {
        id: 220104,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 11:25:00",
        accountNumber: "1017588888",
        content: "Pending before deletion freeze",
        transferType: "in",
        transferAmount: 200000,
        accumulated: 10700000
      },
      baseNowMs + 1000
    );
    const httpPreFreeze = await coordinator.handleSePayWebhookHttp(preFreezeReq);

    // Now freeze UID with deletion tombstone
    store.accountDeletionTombstones.set("user_minh", { uid: "user_minh", frozenAtMs: baseNowMs + 2000 });

    // New webhook for frozen UID -> marked `skipped_account_deleting`, no tx/notification written
    const postFreezeReq = buildSignedWebhookRequest(
      {
        id: 220105,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 11:26:00",
        accountNumber: "1017588888",
        content: "Arrived after deletion freeze",
        transferType: "in",
        transferAmount: 300000,
        accumulated: 11000000
      },
      baseNowMs + 3000
    );
    const httpPostFreeze = await coordinator.handleSePayWebhookHttp(postFreezeReq);
    assert.equal(httpPostFreeze.statusCode, 200);
    assert.equal(
      (await store.getInboxEvent(httpPostFreeze.providerEventKey!))?.state,
      "skipped_account_deleting"
    );

    // Pre-freeze pending inbox processed after freeze -> marked `skipped_account_deleting` cleanly!
    const preFreezeProc = await coordinator.processInboxEvent(httpPreFreeze.providerEventKey!, baseNowMs + 4000);
    assert.equal(preFreezeProc.state, "skipped_account_deleting");
    assert.equal(
      (await store.getInboxEvent(httpPreFreeze.providerEventKey!))?.state,
      "skipped_account_deleting"
    );
    assert.equal(store.transactions.size, 1); // Only the pre-freeze rescued tx from step 1!
    assert.equal(store.wallets.get("user_minh::wallet_vcb")?.balanceMinor, 10500000);
    // Connection still untouched by frozen events
    assert.equal(store.serverConnections.get(vcbConnection.id)?.id, vcbConnection.id);
  });

  it("BANK-03 — 1,250-item paginated reconciliation preserves watermark on incomplete pass, resumes cursor across passes, ignores invalid row 0 & aborts CAS watermark on concurrent revoke", async () => {
    const { store, coordinator, vcbConnection } = await createHarness();

    // Seed an existing older watermark on connection ("500")
    store.serverConnections.set(vcbConnection.id, {
      ...vcbConnection,
      lastSyncedExternalTxId: "500",
      lastReconciledExternalTxId: "500"
    });

    // 1. Dataset of 1,250 transactions (IDs 3250 down to 2001) > 10 pages * 100 = 1,000
    const dataset1250 = Array.from({ length: 1250 }, (_, idx) => ({
      id: 3250 - idx,
      bank_brand_name: "Vietcombank",
      transaction_date: "2026-11-23 12:00:00",
      transaction_content: `Item #${idx + 1}`,
      amount_in: 1_000,
      amount_out: 0,
      accumulated: 0,
      reference_number: `REF_1250_${idx + 1}`
    }));

    // Pass 1: fetches pages 0..9 (1,000 items), hits maxPages=10 with full page without hitting watermark "500"
    const pass1 = await coordinator.reconcilePaginatedSePayPages({
      ownerId: "user_minh",
      connectionId: vcbConnection.id,
      accountNumber: "1017588888",
      bankName: "Vietcombank",
      pageSize: 100,
      maxPages: 10,
      nowMs: baseNowMs + 10_000,
      fetchPage: async (pageIndex, limit) => dataset1250.slice(pageIndex * limit, (pageIndex + 1) * limit)
    });

    assert.equal(pass1.pagesFetched, 10);
    assert.equal(pass1.fetchedCount, 1000);
    assert.equal(pass1.processedCount, 1000);
    assert.equal(pass1.duplicateCount, 0);
    assert.equal(pass1.incomplete, true);
    assert.equal(pass1.reachedPreviousWatermark, false);
    assert.equal(pass1.watermarkAdvanced, false);
    assert.equal(pass1.newestExternalTxId, undefined);
    assert.ok(pass1.resumableCursor);
    assert.equal(pass1.resumableCursor.nextPage, 10);
    assert.equal(pass1.resumableCursor.grantVersion, vcbConnection.grantVersion);
    assert.equal(pass1.resumableCursor.pendingNewestValidExternalTxId, "3250");

    // CRITICAL: Connection's OLD watermark `"500"` MUST remain untouched while incomplete!
    const connAfterPass1 = await store.getConnectionById(vcbConnection.id);
    assert.equal(connAfterPass1?.lastSyncedExternalTxId, "500");
    assert.equal(connAfterPass1?.backfillCursor?.nextPage, 10);

    // Pass 2: automatically resumes from persisted backfillCursor at page 10 and finishes remaining 250 items!
    const pass2 = await coordinator.reconcilePaginatedSePayPages({
      ownerId: "user_minh",
      connectionId: vcbConnection.id,
      accountNumber: "1017588888",
      bankName: "Vietcombank",
      pageSize: 100,
      maxPages: 10,
      nowMs: baseNowMs + 20_000,
      fetchPage: async (pageIndex, limit) => dataset1250.slice(pageIndex * limit, (pageIndex + 1) * limit)
    });

    assert.equal(pass2.pagesFetched, 3);
    assert.equal(pass2.fetchedCount, 250);
    assert.equal(pass2.processedCount, 250);
    assert.equal(pass2.duplicateCount, 0);
    assert.equal(pass2.skippedCount, 0);
    assert.equal(pass2.incomplete, false);
    assert.equal(pass2.watermarkAdvanced, true);
    assert.equal(pass2.newestValidExternalTxId, "3250");
    assert.equal(pass2.newestExternalTxId, "3250");
    assert.equal(pass2.resumableCursor, null);
    assert.equal(store.transactions.size, 1250);

    const connAfterPass2 = await store.getConnectionById(vcbConnection.id);
    assert.equal(connAfterPass2?.lastSyncedExternalTxId, "3250");
    assert.equal(connAfterPass2?.backfillCursor, null);

    // 2. Invalid first item MUST increment invalidCount and NEVER set watermark from an invalid row
    const invalidFirstPass = await coordinator.reconcilePaginatedSePayPages({
      ownerId: "user_minh",
      connectionId: vcbConnection.id,
      accountNumber: "1017588888",
      bankName: "Vietcombank",
      pageSize: 100,
      maxPages: 2,
      nowMs: baseNowMs + 30_000,
      fetchPage: async (pageIndex) => {
        if (pageIndex > 0) return [];
        return [
          {
            id: 99999,
            bank_brand_name: "Vietcombank",
            transaction_date: "NOT_A_VALID_DATE", // Malformed row at index 0!
            transaction_content: "Broken item 0",
            amount_in: 50_000,
            amount_out: 0
          },
          {
            id: 4001,
            bank_brand_name: "Vietcombank",
            transaction_date: "2026-11-23 12:30:00",
            transaction_content: "Valid item 1",
            amount_in: 50_000,
            amount_out: 0,
            accumulated: 0
          },
          {
            id: 3250, // Previous watermark!
            bank_brand_name: "Vietcombank",
            transaction_date: "2026-11-23 12:00:00",
            transaction_content: "Previous watermark",
            amount_in: 1_000,
            amount_out: 0
          }
        ];
      }
    });
    assert.equal(invalidFirstPass.invalidCount, 1);
    assert.equal(invalidFirstPass.reachedPreviousWatermark, true);
    assert.equal(invalidFirstPass.newestValidExternalTxId, "4001"); // NEVER "99999"!
    assert.equal((await store.getConnectionById(vcbConnection.id))?.lastSyncedExternalTxId, "4001");

    // 3. Concurrent revoke mid-backfill aborts CAS watermark update cleanly!
    const revokeMidRun = await coordinator.reconcilePaginatedSePayPages({
      ownerId: "user_minh",
      connectionId: vcbConnection.id,
      accountNumber: "1017588888",
      bankName: "Vietcombank",
      pageSize: 100,
      maxPages: 2,
      nowMs: baseNowMs + 40_000,
      fetchPage: async (pageIndex) => {
        if (pageIndex > 0) return [];
        // Simulate concurrent revoke while fetching page from SePay!
        await coordinator.revokeConnection("user_minh", vcbConnection.id, baseNowMs + 40_500);
        return [
          {
            id: 5001,
            bank_brand_name: "Vietcombank",
            transaction_date: "2026-11-23 13:00:00",
            transaction_content: "During concurrent revoke",
            amount_in: 100_000,
            amount_out: 0,
            accumulated: 0
          }
        ];
      }
    });
    assert.equal(revokeMidRun.watermarkAdvanced, false);
    assert.equal(revokeMidRun.watermarkAbortedReason, "CONNECTION_REVOKED_OR_GRANT_CHANGED");
    assert.equal(revokeMidRun.newestExternalTxId, undefined);
    assert.equal(revokeMidRun.skippedCount, 1);
    // Watermark remained "4001", never updated to "5001"!
    assert.equal((await store.getConnectionById(vcbConnection.id))?.lastSyncedExternalTxId, "4001");
  });

  it("SEC-02 & SEC-03 — Server-owned dedup prevents double-posting even if client deletes/tampers source_events, and archived wallet is never resurrected", async () => {
    const { store, coordinator, vcbConnection } = await createHarness();

    // 1. SEC-03 (Tampered client source_events BEFORE webhook arrives does NOT suppress real bank webhook)
    const realKey = `sepay_${vcbConnection.id}_330001`;
    store.sourceEvents.set(`user_minh::${realKey}`, {
      linkedTransactionId: "attacker_fake_tx_id"
    });
    const req1 = buildSignedWebhookRequest(
      {
        id: 330001,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 14:00:00",
        accountNumber: "1017588888",
        content: "SEC03 real bank credit",
        transferType: "in",
        transferAmount: 500000,
        accumulated: 0,
        referenceCode: "FT_SEC03_1"
      },
      baseNowMs
    );
    const h1 = await coordinator.handleSePayWebhookHttp(req1);
    const p1 = await coordinator.processInboxEvent(h1.providerEventKey!, baseNowMs);
    assert.equal(p1.state, "PROCESSED");
    assert.equal(store.transactions.size, 1);
    assert.equal(store.wallets.get("user_minh::wallet_vcb")?.balanceMinor, 10500000);
    assert.ok(store.serverSourceEvents.get(`user_minh::${realKey}`));

    // 2. SEC-03 (Client deletes `users/{uid}/source_events` AND inbox is reset -> server_source_events STILL blocks double-posting!)
    store.sourceEvents.delete(`user_minh::${realKey}`);
    const prevInbox = store.inbox.get(realKey)!;
    store.inbox.set(realKey, { ...prevInbox, state: "PENDING_PROCESSING", status: "pending_processing" });
    const pReplay = await coordinator.processInboxEvent(realKey, baseNowMs + 5000);
    assert.equal(pReplay.state, "DUPLICATE");
    assert.equal(pReplay.transactionId, p1.transactionId);
    assert.equal(store.transactions.size, 1);
    assert.equal(store.wallets.get("user_minh::wallet_vcb")?.balanceMinor, 10500000);

    // 3. SEC-02: Linked wallet exists with `archived: true` -> webhook MUST NOT resurrect or mutate wallet!
    store.wallets.set("user_minh::wallet_vcb", {
      ...store.wallets.get("user_minh::wallet_vcb")!,
      archived: true,
      archivedAtMs: baseNowMs + 10_000
    });

    const reqArchived = buildSignedWebhookRequest(
      {
        id: 330002,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 14:10:00",
        accountNumber: "1017588888",
        content: "Transfer while wallet archived",
        transferType: "in",
        transferAmount: 900000,
        accumulated: 11400000,
        referenceCode: "FT_SEC02_ARCHIVED"
      },
      baseNowMs + 11_000
    );
    const hArch = await coordinator.handleSePayWebhookHttp(reqArchived);
    const pArch = await coordinator.processInboxEvent(hArch.providerEventKey!, baseNowMs + 11_000);
    assert.equal(pArch.state, "NEEDS_REVIEW");
    assert.equal(pArch.reason, "LINKED_WALLET_ARCHIVED");

    // Archived wallet stayed `archived: true` and `balanceMinor: 10500000` (untouched!)
    const walletAfter = store.wallets.get("user_minh::wallet_vcb")!;
    assert.equal(walletAfter.archived, true);
    assert.equal(walletAfter.balanceMinor, 10500000);

    // Connection got statusWarning and transaction was marked needsReview (`ledgerApplied: false`)
    assert.equal(
      store.serverConnections.get(vcbConnection.id)?.statusWarning,
      "LINKED_WALLET_ARCHIVED"
    );
    const reviewTx = store.transactions.get(`user_minh::${pArch.transactionId}`);
    assert.equal(reviewTx?.verification, "needsReview");
    assert.equal(reviewTx?.ledgerApplied, false);

    // Linking a new connection to an archived wallet is also rejected
    const linkArchivedRes = await coordinator.verifyAndConnectBankAccount({
      authenticatedUserId: "user_minh",
      bankCode: "MB",
      accountNumber: "0999888777",
      linkedWalletId: "wallet_vcb",
      providerAccountProof: { verifiedByProviderApi: true, providerConnectionId: "sp_arch_test" },
      nowMs: baseNowMs + 12_000
    });
    assert.equal(linkArchivedRes.ok, false);
    assert.equal(linkArchivedRes.errorCode, "WALLET_ARCHIVED_OR_FORBIDDEN");
  });

  it("BANK-07 (Fencing & Validation) — Prevents concurrent backfill race via per-connection lease, rejects malformed provider pages, and rejects mismatched accountNumber / non-VND rows", async () => {
    const { store, coordinator, vcbConnection } = await createHarness();

    // Seed older watermark "500"
    store.serverConnections.set(vcbConnection.id, {
      ...vcbConnection,
      lastSyncedExternalTxId: "500",
      lastReconciledExternalTxId: "500"
    });

    // 1. Concurrent backfill race: Worker 1 pauses inside fetchPage(0) while Worker 2 races in
    let releaseWorker1Page!: () => void;
    const worker1InFlight = new Promise<void>((resolve) => {
      releaseWorker1Page = resolve;
    });
    let markWorker1Entered!: () => void;
    const worker1Entered = new Promise<void>((resolve) => {
      markWorker1Entered = resolve;
    });

    const run1Promise = coordinator.reconcilePaginatedSePayPages({
      ownerId: "user_minh",
      connectionId: vcbConnection.id,
      accountNumber: "1017588888",
      bankName: "Vietcombank",
      jobId: "job_race_winner",
      leaseTtlMs: 60_000,
      nowMs: baseNowMs + 10_000,
      fetchPage: async (pageIndex) => {
        if (pageIndex > 0) return [];
        markWorker1Entered();
        await worker1InFlight;
        return [
          {
            id: 6001,
            account_number: "1017588888",
            currency: "VND",
            bank_brand_name: "Vietcombank",
            transaction_date: "2026-11-23 15:00:00",
            transaction_content: "Race winner tx",
            amount_in: 120_000,
            amount_out: 0,
            accumulated: 10_120_000,
            reference_number: "REF_RACE_6001"
          }
        ];
      }
    });

    await worker1Entered;

    // Lease MUST currently be held on server connection
    const midConn = await store.getConnectionById(vcbConnection.id);
    assert.equal(midConn?.reconciliationJobId, "job_race_winner");
    assert.equal(midConn?.reconciliationJobVersion, 1);

    // Concurrent Worker 2 immediately aborts with aborted_conflict WITHOUT calling fetchPage or touching cursor/watermark!
    let worker2CalledFetch = false;
    const run2Res = await coordinator.reconcilePaginatedSePayPages({
      ownerId: "user_minh",
      connectionId: vcbConnection.id,
      accountNumber: "1017588888",
      bankName: "Vietcombank",
      jobId: "job_race_loser",
      leaseTtlMs: 60_000,
      nowMs: baseNowMs + 11_000,
      fetchPage: async () => {
        worker2CalledFetch = true;
        return [];
      }
    });

    assert.equal(run2Res.ok, false);
    assert.equal(run2Res.status, "aborted_conflict");
    assert.equal(run2Res.reason, "CONCURRENT_BACKFILL_IN_PROGRESS");
    assert.equal(run2Res.watermarkAdvanced, false);
    assert.equal(run2Res.newestExternalTxId, undefined);
    assert.equal(worker2CalledFetch, false);

    // Release Worker 1 -> completes cleanly and releases lease in finally!
    releaseWorker1Page();
    const run1Res = await run1Promise;
    assert.equal(run1Res.ok, true);
    assert.equal(run1Res.status, "completed");
    assert.equal(run1Res.jobId, "job_race_winner");
    assert.equal(run1Res.watermarkAdvanced, true);
    assert.equal(run1Res.newestExternalTxId, "6001");

    const connAfterRace = await store.getConnectionById(vcbConnection.id);
    assert.equal(connAfterRace?.reconciliationJobId, null);
    assert.equal(connAfterRace?.reconciliationLeaseExpiresAtMs, null);
    assert.equal(connAfterRace?.reconciliationJobVersion, 1);
    assert.equal(connAfterRace?.lastSyncedExternalTxId, "6001");

    // 2. Malformed provider responses (null, undefined, non-array object missing `transactions`) abort with INVALID_PROVIDER_RESPONSE
    for (const malformedResp of [null, undefined, { status: 200 }, "not-an-array"] as const) {
      const badRes = await coordinator.reconcilePaginatedSePayPages({
        ownerId: "user_minh",
        connectionId: vcbConnection.id,
        accountNumber: "1017588888",
        bankName: "Vietcombank",
        nowMs: baseNowMs + 20_000,
        fetchPage: async () => malformedResp as unknown as Array<Record<string, unknown>>
      });
      assert.equal(badRes.ok, false);
      assert.equal(badRes.status, "incomplete");
      assert.equal(badRes.incomplete, true);
      assert.equal(badRes.hasMore, true);
      assert.equal(badRes.watermarkAdvanced, false);
      assert.equal(badRes.reason, "INVALID_PROVIDER_RESPONSE");
      assert.equal(badRes.newestExternalTxId, undefined);
      assert.equal((await store.getConnectionById(vcbConnection.id))?.lastSyncedExternalTxId, "6001");
    }

    // 3. Mismatched accountNumber / subAccount / non-VND currency items are rejected into invalidCount & NEVER written to ledger
    const badItemsRes = await coordinator.reconcilePaginatedSePayPages({
      ownerId: "user_minh",
      connectionId: vcbConnection.id,
      accountNumber: "1017588888",
      bankName: "Vietcombank",
      resetCursor: true,
      nowMs: baseNowMs + 30_000,
      fetchPage: async (pageIndex) => {
        if (pageIndex > 0) return [];
        return {
          transactions: [
            {
              id: 7001,
              account_number: "9999000011", // Mismatched account!
              currency: "VND",
              bank_brand_name: "Vietcombank",
              transaction_date: "2026-11-23 15:10:00",
              transaction_content: "Wrong account tx",
              amount_in: 500_000,
              amount_out: 0,
              accumulated: 10_620_000
            },
            {
              id: 7002,
              account_number: "1017588888",
              currency: "USD", // Non-VND currency!
              bank_brand_name: "Vietcombank",
              transaction_date: "2026-11-23 15:11:00",
              transaction_content: "USD tx",
              amount_in: 100,
              amount_out: 0,
              accumulated: 0
            },
            {
              id: 7003,
              account_number: "1017588888",
              sub_account: "FOREIGN_VA", // Unexpected subAccount!
              currency: "VND",
              bank_brand_name: "Vietcombank",
              transaction_date: "2026-11-23 15:12:00",
              transaction_content: "Foreign subaccount tx",
              amount_in: 200_000,
              amount_out: 0,
              accumulated: 0
            },
            {
              id: 7004,
              account_number: "1017-588-888", // Normalized account matches 1017588888
              currency: "vnd",
              bank_brand_name: "Vietcombank",
              transaction_date: "2026-11-23 15:13:00",
              transaction_content: "Valid matching VND tx",
              amount_in: 80_000,
              amount_out: 0,
              accumulated: 10_200_000,
              reference_number: "REF_VALID_7004"
            }
          ]
        };
      }
    });

    assert.equal(badItemsRes.ok, true);
    assert.equal(badItemsRes.status, "completed");
    assert.equal(badItemsRes.invalidCount, 3);
    assert.equal(badItemsRes.fetchedCount, 1);
    assert.equal(badItemsRes.processedCount, 1);
    assert.equal(badItemsRes.watermarkAdvanced, true);
    assert.equal(badItemsRes.newestExternalTxId, "7004");
    // Only tx 6001 + valid tx 7004 exist in ledger!
    assert.equal(store.transactions.size, 2);
    assert.equal(store.wallets.get("user_minh::wallet_vcb")?.balanceMinor, 10_200_000);

    // 4. Expired lease takeover + stale zombie worker CAS rejection (fenced by jobId + jobVersion)
    let releaseZombie!: () => void;
    const zombieWait = new Promise<void>((resolve) => {
      releaseZombie = resolve;
    });
    let markZombieEntered!: () => void;
    const zombieEntered = new Promise<void>((resolve) => {
      markZombieEntered = resolve;
    });

    const zombiePromise = coordinator.reconcilePaginatedSePayPages({
      ownerId: "user_minh",
      connectionId: vcbConnection.id,
      accountNumber: "1017588888",
      bankName: "Vietcombank",
      jobId: "job_zombie",
      leaseTtlMs: 5_000,
      nowMs: baseNowMs + 40_000,
      fetchPage: async (pageIndex) => {
        if (pageIndex > 0) return [];
        markZombieEntered();
        await zombieWait;
        return [
          {
            id: 7010,
            account_number: "1017588888",
            currency: "VND",
            bank_brand_name: "Vietcombank",
            transaction_date: "2026-11-23 15:20:00",
            transaction_content: "Zombie late response",
            amount_in: 10_000,
            amount_out: 0,
            accumulated: 0
          }
        ];
      }
    });

    await zombieEntered;

    // Lease expired (> +5s): Takeover worker acquires lease with bumped reconciliationJobVersion!
    const takeoverRes = await coordinator.reconcilePaginatedSePayPages({
      ownerId: "user_minh",
      connectionId: vcbConnection.id,
      accountNumber: "1017588888",
      bankName: "Vietcombank",
      jobId: "job_takeover",
      leaseTtlMs: 30_000,
      nowMs: baseNowMs + 46_000,
      fetchPage: async (pageIndex) => {
        if (pageIndex > 0) return [];
        return [
          {
            id: 7020,
            account_number: "1017588888",
            currency: "VND",
            bank_brand_name: "Vietcombank",
            transaction_date: "2026-11-23 15:21:00",
            transaction_content: "Takeover winner tx",
            amount_in: 50_000,
            amount_out: 0,
            accumulated: 10_250_000
          }
        ];
      }
    });
    assert.equal(takeoverRes.ok, true);
    assert.equal(takeoverRes.status, "completed");
    assert.equal(takeoverRes.watermarkAdvanced, true);
    assert.equal(takeoverRes.newestExternalTxId, "7020");

    // Now zombie wakes up -> CAS rejects watermark overwrite because jobVersion/jobId moved on!
    releaseZombie();
    const zombieRes = await zombiePromise;
    assert.equal(zombieRes.ok, false);
    assert.equal(zombieRes.status, "aborted_conflict");
    assert.equal(zombieRes.watermarkAdvanced, false);
    assert.equal(zombieRes.newestExternalTxId, undefined);
    // Watermark remained "7020" from takeover winner!
    assert.equal((await store.getConnectionById(vcbConnection.id))?.lastSyncedExternalTxId, "7020");
  });

  it("BANK-07 (Snapshot Window & Overlap Dedup) — 1,250 items + mid-pagination new tx anchored by upperBoundIso + overlapItems processes every eligible item exactly once", async () => {
    const { store, coordinator, vcbConnection } = await createHarness();

    const t0Ms = Date.parse("2026-11-23T12:00:00.000+07:00");
    const fixedUpperBoundIso = new Date(t0Ms).toISOString();

    // Live dataset of 1,250 items anchored at/before t0Ms (newest -> oldest)
    const liveFeed: Array<Record<string, unknown> & { occurredAtMs: number }> = Array.from(
      { length: 1250 },
      (_, idx) => ({
        id: 5250 - idx,
        account_number: "1017588888",
        currency: "VND",
        bank_brand_name: "Vietcombank",
        transaction_date: "2026-11-23 12:00:00",
        occurredAtMs: t0Ms - idx * 1000,
        transaction_content: `Snapshot item #${idx + 1}`,
        amount_in: 1_000,
        amount_out: 0,
        accumulated: 0,
        reference_number: `REF_SNAP_${idx + 1}`
      })
    );

    const observedUpperBounds: string[] = [];
    const fetchWithSnapshotAndOverlap = async (
      _pageIndex: number,
      pageLimit: number,
      context?: { upperBoundIso: string; offset: number }
    ) => {
      const boundMs = Date.parse(context!.upperBoundIso);
      observedUpperBounds.push(context!.upperBoundIso);
      const snapshot = liveFeed.filter((row) => row.occurredAtMs <= boundMs);
      return snapshot.slice(context!.offset, context!.offset + pageLimit);
    };

    // Pass 1: pageSize=100, maxPages=10, overlapItems=5 -> stride=95 -> fetches 10 pages, incomplete=true, hasMore=true
    const pass1 = await coordinator.reconcilePaginatedSePayPages({
      ownerId: "user_minh",
      connectionId: vcbConnection.id,
      accountNumber: "1017588888",
      bankName: "Vietcombank",
      pageSize: 100,
      maxPages: 10,
      overlapItems: 5,
      upperBoundIso: fixedUpperBoundIso,
      nowMs: t0Ms,
      fetchPage: fetchWithSnapshotAndOverlap
    });

    assert.equal(pass1.ok, true);
    assert.equal(pass1.status, "incomplete");
    assert.equal(pass1.incomplete, true);
    assert.equal(pass1.hasMore, true);
    assert.equal(pass1.watermarkAdvanced, false);
    assert.equal(pass1.newestExternalTxId, undefined);
    assert.equal(pass1.upperBoundIso, fixedUpperBoundIso);
    assert.equal(pass1.resumableCursor?.upperBoundIso, fixedUpperBoundIso);
    assert.equal(pass1.resumableCursor?.nextPage, 10);
    assert.ok(pass1.duplicateCount > 0);
    // 955 unique items ingested in Pass 1 (pages 0..9 with stride 95: 9*95 + 100 = 955)
    assert.equal(pass1.processedCount, 955);

    // Mid-pagination: a BRAND-NEW transaction arrives at head of liveFeed AFTER t0Ms!
    liveFeed.unshift({
      id: 5251,
      account_number: "1017588888",
      currency: "VND",
      bank_brand_name: "Vietcombank",
      transaction_date: "2026-11-23 12:05:00",
      occurredAtMs: t0Ms + 300_000,
      transaction_content: "New arrival mid-backfill",
      amount_in: 25_000,
      amount_out: 0,
      accumulated: 0,
      reference_number: "REF_MID_ARRIVAL"
    });

    // Pass 2: resumes automatically using saved upperBoundIso (NOT nowMs + 400_000!), so liveFeed shift does NOT break pagination!
    const pass2 = await coordinator.reconcilePaginatedSePayPages({
      ownerId: "user_minh",
      connectionId: vcbConnection.id,
      accountNumber: "1017588888",
      bankName: "Vietcombank",
      pageSize: 100,
      maxPages: 10,
      overlapItems: 5,
      nowMs: t0Ms + 400_000,
      fetchPage: fetchWithSnapshotAndOverlap
    });

    assert.equal(pass2.ok, true);
    assert.equal(pass2.status, "completed");
    assert.equal(pass2.incomplete, false);
    assert.equal(pass2.hasMore, false);
    assert.equal(pass2.watermarkAdvanced, true);
    assert.equal(pass2.upperBoundIso, fixedUpperBoundIso);
    assert.equal(pass2.newestExternalTxId, "5250");
    assert.equal(pass2.resumableCursor, null);
    assert.ok(pass2.duplicateCount > 0);
    assert.equal(pass1.processedCount + pass2.processedCount, 1250);
    assert.equal(store.transactions.size, 1250);
    assert.ok(observedUpperBounds.every((iso) => iso === fixedUpperBoundIso));

    // Pass 3 (subsequent run after completion): fresh upperBoundIso picks up mid-arrival tx 5251 and stops at watermark "5250"!
    const pass3 = await coordinator.reconcilePaginatedSePayPages({
      ownerId: "user_minh",
      connectionId: vcbConnection.id,
      accountNumber: "1017588888",
      bankName: "Vietcombank",
      pageSize: 100,
      maxPages: 10,
      nowMs: t0Ms + 500_000,
      fetchPage: fetchWithSnapshotAndOverlap
    });

    assert.equal(pass3.ok, true);
    assert.equal(pass3.status, "completed");
    assert.equal(pass3.reachedPreviousWatermark, true);
    assert.equal(pass3.processedCount, 1);
    assert.equal(pass3.watermarkAdvanced, true);
    assert.equal(pass3.newestExternalTxId, "5251");
    assert.equal(store.transactions.size, 1251);
  });

  it("BANK-08 — Sends privacy-neutral OS FCM banner regardless of legacy lockscreen prefs, binds targetUid/session metadata, filters invalid/cross-owner/expired/loggedOut devices & scrubs FirebaseAdminFcmSender", async () => {
    const { store, fcm, coordinator } = await createHarness();

    // Even if legacy prefs had hideAmountOnLockscreen=false, OS FCM banner MUST stay privacy-neutral by default!
    store.userPrefs.set("user_minh", {
      notifyCredit: true,
      notifyDebit: true,
      minAmountMinor: 0,
      hideAmountOnLockscreen: false,
      hideCounterpartyAndContent: false,
      soundEnabled: true,
      mutedConnectionIds: [],
      notifyUnverified: true
    });

    // Seed diverse devices: only `dev_active` and `dev_relogged` should receive push!
    store.userDevices.set("user_minh", [
      {
        deviceId: "dev_active",
        ownerId: "user_minh",
        fcmToken: "tok_valid_active_1",
        platform: "android",
        pushEnabled: true,
        updatedAtMs: baseNowMs
      },
      {
        deviceId: "dev_disabled",
        ownerId: "user_minh",
        fcmToken: "tok_disabled",
        platform: "android",
        pushEnabled: false,
        updatedAtMs: baseNowMs
      },
      {
        deviceId: "dev_wrong_owner",
        ownerId: "user_attacker",
        fcmToken: "tok_wrong_owner",
        platform: "android",
        pushEnabled: true,
        updatedAtMs: baseNowMs
      },
      {
        deviceId: "dev_empty_token",
        ownerId: "user_minh",
        fcmToken: "   ",
        platform: "android",
        pushEnabled: true,
        updatedAtMs: baseNowMs
      },
      {
        deviceId: "dev_expired",
        ownerId: "user_minh",
        fcmToken: "tok_expired",
        platform: "ios",
        pushEnabled: true,
        expiresAtMs: baseNowMs - 1,
        updatedAtMs: baseNowMs - 10_000
      },
      {
        deviceId: "dev_logged_out",
        ownerId: "user_minh",
        fcmToken: "tok_logged_out",
        platform: "android",
        pushEnabled: true,
        loggedOutAtMs: baseNowMs,
        updatedAtMs: baseNowMs - 5_000
      },
      {
        deviceId: "dev_revoked",
        ownerId: "user_minh",
        fcmToken: "tok_revoked",
        platform: "android",
        pushEnabled: true,
        revoked: true,
        updatedAtMs: baseNowMs
      },
      {
        deviceId: "dev_relogged",
        ownerId: "user_minh",
        fcmToken: "tok_relogged_valid",
        platform: "ios",
        pushEnabled: true,
        loggedOutAtMs: baseNowMs - 5_000,
        updatedAtMs: baseNowMs // Logged back in AFTER previous logout!
      }
    ]);

    const req = buildSignedWebhookRequest(
      {
        id: 880500,
        gateway: "Vietcombank",
        transactionDate: "2026-11-23 16:00:00",
        accountNumber: "1017588888",
        content: "HIGHLAND COFFEE 500000 NGUYEN VAN B",
        transferType: "in",
        transferAmount: 500000,
        accumulated: 10500000,
        referenceCode: "FT_BANK08_PRIVACY"
      },
      baseNowMs
    );
    const httpRes = await coordinator.handleSePayWebhookHttp(req);
    const procRes = await coordinator.processInboxEvent(httpRes.providerEventKey!, baseNowMs);
    const outRes = await coordinator.dispatchNotificationOutbox(procRes.notificationId!, baseNowMs);

    assert.equal(outRes?.state, "DELIVERED");
    assert.equal(fcm.calls.length, 1);

    const call = fcm.calls[0];
    assert.deepEqual(call.tokens, ["tok_valid_active_1", "tok_relogged_valid"]);
    assert.equal(call.title, "LifeOS · Biến động tài khoản");
    assert.equal(call.body, "Bạn có cập nhật giao dịch mới. Mở ứng dụng để xem chi tiết.");
    assert.equal(call.lockscreenPrivate, true);

    // ZERO financial PII in OS-displayed title or body
    for (const forbidden of ["500.000", "500000", "HIGHLAND", "NGUYEN VAN B", "1017588888", "8888", "Vietcombank"]) {
      assert.equal(call.title.includes(forbidden), false, `title leaked ${forbidden}`);
      assert.equal(call.body.includes(forbidden), false, `body leaked ${forbidden}`);
    }

    // Minimal non-PII session-binding & routing data payload
    assert.equal(call.data.notificationId, procRes.notificationId);
    assert.equal(call.data.txId, procRes.transactionId);
    assert.equal(call.data.targetUid, "user_minh");
    assert.equal(call.data.ownerId, "user_minh");
    assert.equal(call.data.sessionBindingRequired, "true");
    assert.equal(call.data.privacyMode, "neutral");
    assert.equal(call.data.direction, "credit");
    assert.equal("amount" in call.data, false);
    assert.equal("amountMinor" in call.data, false);
    assert.equal("content" in call.data, false);
    assert.equal("merchant" in call.data, false);
    assert.equal("accountMasked" in call.data, false);

    // Direct FirebaseAdminFcmSender defense-in-depth check: scrubs unsafe title/body/data if called without rich opt-in
    const capturedMessages: Array<Record<string, unknown>> = [];
    const mockMessaging = {
      sendEachForMulticast: async (msg: Record<string, unknown>) => {
        capturedMessages.push(msg);
        return {
          successCount: 1,
          failureCount: 0,
          responses: [{ success: true }]
        };
      }
    };
    const adminSender = new FirebaseAdminFcmSender(
      mockMessaging as unknown as ConstructorParameters<typeof FirebaseAdminFcmSender>[0]
    );
    await adminSender.sendToUserDevices({
      tokens: ["tok_valid_active_1"],
      notificationId: "notif_direct_check",
      title: "LEAK +500.000đ",
      body: "LEAK TK 1017588888 HIGHLAND",
      lockscreenPrivate: false,
      soundEnabled: true,
      data: {
        notificationId: "notif_direct_check",
        txId: "tx_1",
        targetUid: "user_minh",
        ownerId: "user_minh",
        privacyMode: "neutral",
        amountMinor: "500000",
        merchant: "HIGHLAND"
      }
    });
    assert.equal(capturedMessages.length, 1);
    const sentMsg = capturedMessages[0] as {
      notification: { title: string; body: string };
      android: { notification: { visibility: string } };
      data: Record<string, string>;
    };
    assert.equal(sentMsg.notification.title, NEUTRAL_OS_PUSH_TITLE);
    assert.equal(sentMsg.notification.body, NEUTRAL_OS_PUSH_BODY);
    assert.equal(sentMsg.android.notification.visibility, "private");
    assert.equal("amountMinor" in sentMsg.data, false);
    assert.equal("merchant" in sentMsg.data, false);
  });
});
