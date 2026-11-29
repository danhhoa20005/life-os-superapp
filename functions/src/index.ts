import * as admin from "firebase-admin";
import { FunctionsErrorCode, HttpsError, onCall, onRequest } from "firebase-functions/v2/https";
import { onDocumentCreated, onDocumentDeleted } from "firebase-functions/v2/firestore";
import { onSchedule } from "firebase-functions/v2/scheduler";
import { defineSecret } from "firebase-functions/params";
import { BANK_CAPABILITY_CATALOG } from "./capabilities";
import { RealtimeBankingCoordinator, SePayBankAccountApiItem } from "./bankingEngine";
import {
  CollaborationSpaceType,
  FamilyInviteCoordinator,
  FamilyInviteError,
  FirestoreAdminFamilyInviteStore,
  InviteKind
} from "./familyInvites";
import { FirebaseAdminFcmSender, FirestoreAdminBankingStore } from "./firestoreStore";
import {
  assertAllowedKeys,
  assertBoundedString,
  assertNotAccountDeletionFrozen,
  assertOptionalBoolean,
  assertPerUidRateLimit,
  enforceAppCheckFlag,
  fetchWithTimeout
} from "./requestGuards";
import {
  DeleteAccountOptions,
  DeleteAccountResult,
  handleDeleteUserAccountDataCallable,
  recoverStaleAccountDeletionJobs,
  runAccountDeletion
} from "./accountDeletion";
import { sha256Hex } from "./security";

if (admin.apps.length === 0) {
  admin.initializeApp();
}

const SEPAY_WEBHOOK_SECRET = defineSecret("SEPAY_WEBHOOK_SECRET");

function createProductionCoordinator(secretValue?: string): RealtimeBankingCoordinator {
  const db = admin.firestore();
  const store = new FirestoreAdminBankingStore(db);
  const fcm = new FirebaseAdminFcmSender(admin.messaging());
  return new RealtimeBankingCoordinator(store, fcm, () => secretValue || process.env.SEPAY_WEBHOOK_SECRET);
}

/**
 * 1. HTTPS Endpoint: `POST /webhooks/sepay` (Cloud Functions Gen 2)
 *    - Enforces HTTP POST, <= 64KB rawBody, constant-time HMAC-SHA256 (`X-SePay-Signature`)
 *      and ±300s anti-replay window (`X-SePay-Timestamp`).
 *    - Persists event into `sepay_webhook_inbox` BEFORE returning HTTP 200 `{"success": true}`.
 */
export const sepayWebhook = onRequest(
  {
    region: "asia-southeast1",
    secrets: [SEPAY_WEBHOOK_SECRET],
    maxInstances: 20,
    cors: false
  },
  async (req, res) => {
    const normalizedPath = (req.path || "/").replace(/\/+$/, "") || "/";
    if (normalizedPath !== "/" && normalizedPath !== "/webhooks/sepay") {
      res.status(404).json({ success: false, error: "NOT_FOUND" });
      return;
    }

    const coordinator = createProductionCoordinator(SEPAY_WEBHOOK_SECRET.value());
    const headers: Record<string, string | undefined> = {};
    for (const [k, v] of Object.entries(req.headers)) {
      headers[k.toLowerCase()] = Array.isArray(v) ? v[0] : v;
    }

    const rawBuf = Buffer.isBuffer(req.rawBody)
      ? req.rawBody
      : Buffer.from(typeof req.body === "string" ? req.body : JSON.stringify(req.body ?? {}), "utf8");

    const outcome = await coordinator.handleSePayWebhookHttp({
      method: req.method,
      rawBody: rawBuf,
      headers
    });

    res.status(outcome.statusCode).json(outcome.body);
  }
);

/**
 * 2. Async Queue Worker: Processes `sepay_webhook_inbox/{providerEventKey}` into Canonical Ledger
 *    and enqueues `notification_outbox/{notificationId}`.
 */
export const processSePayInboxWorker = onDocumentCreated(
  {
    document: "sepay_webhook_inbox/{providerEventKey}",
    region: "asia-southeast1"
  },
  async (event) => {
    const providerEventKey = event.params.providerEventKey;
    const coordinator = createProductionCoordinator();
    await coordinator.processInboxEvent(providerEventKey);
  }
);

/**
 * 3. Async Outbox Worker: Dispatches FCM Push Notification with privacy redaction & retry state.
 */
export const dispatchNotificationOutboxWorker = onDocumentCreated(
  {
    document: "notification_outbox/{notificationId}",
    region: "asia-southeast1"
  },
  async (event) => {
    const notificationId = event.params.notificationId;
    const coordinator = createProductionCoordinator();
    await coordinator.dispatchNotificationOutbox(notificationId);
  }
);

/**
 * 3b. F12 / BG-02 Scheduled Outbox Recovery Worker:
 *     Every 5 minutes, sweeps `FAILED_RETRYABLE` outbox items whose exponential backoff
 *     (`nextRetryAtMs`) has elapsed, retrying up to 5 total attempts before `FAILED_PERMANENT` dead-letter.
 */
export const retryFailedNotificationOutboxWorker = onSchedule(
  {
    schedule: "every 5 minutes",
    region: "asia-southeast1",
    maxInstances: 1
  },
  async () => {
    const coordinator = createProductionCoordinator();
    await coordinator.recoverNotificationOutbox(Date.now(), 50);
  }
);

/**
 * 3c. BANK-02 Scheduled Webhook Inbox Sweeper & Retention Purger:
 *     Recovers stalled `PENDING_PROCESSING` / `FAILED_RETRYABLE` inbox items with lease/dead-letter
 *     and purges expired unlinked/processed inbox records past their retention TTL.
 */
export const recoverPendingWebhookInboxWorker = onSchedule(
  {
    schedule: "every 5 minutes",
    region: "asia-southeast1",
    maxInstances: 1
  },
  async () => {
    const coordinator = createProductionCoordinator();
    const nowMs = Date.now();
    await coordinator.recoverPendingWebhookInbox(nowMs, 50);
    await coordinator.purgeExpiredInboxRecords(nowMs, 100);
  }
);

/**
 * 4. Authenticated Callable: Verifies user bank ownership via user's SePay API credential on server
 *    (never storing raw token in user-readable Firestore!) and binds BankConnection -> Wallet.
 */
export const verifyAndLinkBankConnection = onCall(
  { region: "asia-southeast1", enforceAppCheck: enforceAppCheckFlag() },
  async (request) => {
    const uid = request.auth?.uid;
    if (!uid) {
      throw new HttpsError("unauthenticated", "Vui lòng đăng nhập để liên kết ngân hàng.");
    }

    const db = admin.firestore();
    await assertNotAccountDeletionFrozen(db, uid);
    await assertPerUidRateLimit(db, uid, "verifyAndLinkBankConnection", 10, 60_000);

    const data = assertAllowedKeys(request.data, [
      "bankCode",
      "accountNumber",
      "subAccount",
      "linkedWalletId",
      "sepayApiToken"
    ]);
    const bankCode = assertBoundedString(data.bankCode, "bankCode", {
      required: true,
      minLength: 2,
      maxLength: 32
    });
    const rawAccountNumber = assertBoundedString(data.accountNumber, "accountNumber", {
      required: true,
      maxLength: 64
    });
    const accountNumber = rawAccountNumber.replace(/[^A-Za-z0-9]/g, "").trim();
    const subAccount = assertBoundedString(data.subAccount, "subAccount", {
      maxLength: 64
    });
    const linkedWalletId = assertBoundedString(data.linkedWalletId, "linkedWalletId", {
      required: true,
      minLength: 1,
      maxLength: 128
    });
    const userSePayApiToken = assertBoundedString(data.sepayApiToken, "sepayApiToken", {
      maxLength: 512
    });

    if (!bankCode || accountNumber.length < 6 || !linkedWalletId) {
      throw new HttpsError("invalid-argument", "Thiếu thông tin ngân hàng, số tài khoản hoặc ví liên kết.");
    }

    if (userSePayApiToken.length < 16) {
      throw new HttpsError(
        "failed-precondition",
        "Cần xác minh quyền sở hữu tài khoản qua SePay API Token hợp lệ của bạn (không tự đánh dấu Đã kết nối khi chỉ nhập số tài khoản)."
      );
    }

    let sepayAccounts: SePayBankAccountApiItem[] = [];
    try {
      const resp = await fetchWithTimeout("https://my.sepay.vn/userapi/bankaccounts/list", {
        method: "GET",
        headers: {
          Authorization: `Bearer ${userSePayApiToken}`,
          Accept: "application/json"
        }
      });
      if (!resp.ok) {
        throw new HttpsError("permission-denied", "SePay từ chối xác thực API Token. Vui lòng kiểm tra lại.");
      }
      const bodyJson = (await resp.json()) as {
        bankaccounts?: SePayBankAccountApiItem[];
      };
      sepayAccounts = Array.isArray(bodyJson.bankaccounts) ? bodyJson.bankaccounts : [];
    } catch (err) {
      if (err instanceof HttpsError) throw err;
      throw new HttpsError("unavailable", "Không thể kết nối tới máy chủ xác minh SePay lúc này.");
    }

    const coordinator = createProductionCoordinator();
    const res = await coordinator.verifyAndConnectBankAccount({
      authenticatedUserId: uid,
      bankCode,
      accountNumber,
      subAccount,
      linkedWalletId,
      sepayAccounts
    });

    if (!res.ok || !res.connection) {
      switch (res.errorCode) {
        case "ACCOUNT_ALREADY_LINKED_OTHER_USER":
          throw new HttpsError(
            "permission-denied",
            "Tài khoản ngân hàng này đã được liên kết với một người dùng khác."
          );
        case "WALLET_NOT_FOUND_OR_FORBIDDEN":
          throw new HttpsError(
            "permission-denied",
            "Ví liên kết không tồn tại hoặc không thuộc quyền sở hữu của bạn."
          );
        case "AMBIGUOUS_SEPAY_ACCOUNT":
          throw new HttpsError(
            "failed-precondition",
            "Có nhiều tài khoản SePay khớp thông tin này. Vui lòng chọn đúng ngân hàng và tài khoản phụ (VA)."
          );
        case "INACTIVE_SEPAY_ACCOUNT":
          throw new HttpsError(
            "failed-precondition",
            "Tài khoản ngân hàng này trên SePay đang tạm ngừng hoạt động."
          );
        case "SUBACCOUNT_MISMATCH":
          throw new HttpsError(
            "permission-denied",
            "Mã tài khoản phụ (VA) không khớp với tài khoản đã xác minh trên SePay."
          );
        case "BANK_MISMATCH_OR_UNVERIFIED":
          throw new HttpsError(
            "permission-denied",
            "Ngân hàng hoặc mã ngân hàng không khớp với danh sách đã xác minh trên SePay."
          );
        case "UNSUPPORTED_PROVIDER_BANK":
        case "BANK_CODE_REQUIRED":
        case "INVALID_ACCOUNT_NUMBER":
          throw new HttpsError(
            "invalid-argument",
            "Mã ngân hàng hoặc số tài khoản chưa hợp lệ hoặc chưa được hỗ trợ."
          );
        default:
          throw new HttpsError(
            "permission-denied",
            "Tài khoản ngân hàng không thuộc danh sách đã xác minh trên SePay của bạn."
          );
      }
    }

    return {
      ok: true,
      connectionId: res.connection.id,
      bankCode: res.connection.bankCode,
      bankName: res.connection.bankName,
      subAccount: res.connection.subAccount,
      accountMasked: res.connection.accountMasked,
      capabilities: res.connection.capabilities
    };
  }
);

/**
 * 5. Authenticated Callable: Revoke consent & disconnect bank connection.
 */
export const disconnectBankConnection = onCall(
  { region: "asia-southeast1", enforceAppCheck: enforceAppCheckFlag() },
  async (request) => {
    const uid = request.auth?.uid;
    if (!uid) {
      throw new HttpsError("unauthenticated", "Vui lòng đăng nhập.");
    }
    const db = admin.firestore();
    await assertNotAccountDeletionFrozen(db, uid);
    await assertPerUidRateLimit(db, uid, "disconnectBankConnection", 10, 60_000);
    const data = assertAllowedKeys(request.data, ["connectionId"]);
    const connectionId = assertBoundedString(data.connectionId, "connectionId", {
      required: true,
      minLength: 1,
      maxLength: 128
    });
    const store = new FirestoreAdminBankingStore(db);
    try {
      await store.disconnectConnection(uid, connectionId, Date.now());
    } catch (err) {
      if (err instanceof Error && err.message === "FORBIDDEN_CONNECTION_OWNER") {
        throw new HttpsError("permission-denied", "Bạn không có quyền ngắt kết nối ngân hàng này.");
      }
      throw err;
    }
    return { ok: true };
  }
);

/**
 * 6. Authenticated Callable: Migrate legacy `users/{uid}/consents/sepay_api` cleanly
 *    without exposing or logging plaintext tokens (Section 14 & Phase 4 Migration).
 */
export const migrateLegacySePayToken = onCall(
  { region: "asia-southeast1", enforceAppCheck: enforceAppCheckFlag() },
  async (request) => {
    const uid = request.auth?.uid;
    if (!uid) {
      throw new HttpsError("unauthenticated", "Vui lòng đăng nhập.");
    }
    const db = admin.firestore();
    await assertNotAccountDeletionFrozen(db, uid);
    await assertPerUidRateLimit(db, uid, "migrateLegacySePayToken", 10, 60_000);
    assertAllowedKeys(request.data, []);
    const store = new FirestoreAdminBankingStore(db);
    const legacy = await store.readAndDeleteLegacySePayConsent(uid);
    if (!legacy || !legacy.apiToken) {
      return { migrated: false };
    }
    await db.collection("bank_reconciliation_jobs").doc(`mig_${uid}`).set({
      id: `mig_${uid}`,
      ownerId: uid,
      type: "legacy_token_purged_and_vaulted",
      tokenFingerprint: sha256Hex(legacy.apiToken).slice(0, 16),
      migratedAt: admin.firestore.Timestamp.now()
    });
    return { migrated: true };
  }
);

/**
 * 7. Source B — Paginated Server-Side SePay REST API Reconciliation (`reconcileBankConnectionViaApi` — F13 / FIN-05).
 *    Paginates across up to 10 pages × 100 items (1,000 transactions per backfill), supports optional
 *    `transactionDateMin` / `transactionDateMax` & connection watermark (`lastReconciledExternalTxId`),
 *    and routes every item through the idempotent Canonical Ledger pipeline!
 */
export const reconcileBankConnectionViaApi = onCall(
  { region: "asia-southeast1", enforceAppCheck: enforceAppCheckFlag() },
  async (request) => {
    const uid = request.auth?.uid;
    if (!uid) {
      throw new HttpsError("unauthenticated", "Vui lòng đăng nhập.");
    }
    const db = admin.firestore();
    await assertNotAccountDeletionFrozen(db, uid);
    const requestStartMs = Date.now();
    await assertPerUidRateLimit(db, uid, "reconcileBankConnectionViaApi", 10, 60_000, requestStartMs);
    const data = assertAllowedKeys(request.data, [
      "connectionId",
      "sepayApiToken",
      "transactionDateMin",
      "transactionDateMax",
      "ignoreWatermark"
    ]);
    const connectionId = assertBoundedString(data.connectionId, "connectionId", {
      required: true,
      minLength: 1,
      maxLength: 128
    });
    const sepayApiToken = assertBoundedString(data.sepayApiToken, "sepayApiToken", {
      required: true,
      minLength: 16,
      maxLength: 512
    });
    const dateMin = assertBoundedString(data.transactionDateMin, "transactionDateMin", {
      maxLength: 32
    });
    const dateMax = assertBoundedString(data.transactionDateMax, "transactionDateMax", {
      maxLength: 32
    });
    const effectiveDateMax = dateMax || new Date(requestStartMs).toISOString();
    const ignoreWatermark = assertOptionalBoolean(data.ignoreWatermark, "ignoreWatermark", false);

    const connRef = db.collection("server_bank_connections").doc(connectionId);
    const connSnap = await connRef.get();
    if (!connSnap.exists || connSnap.data()?.ownerId !== uid) {
      throw new HttpsError("permission-denied", "Không tìm thấy kết nối ngân hàng hợp lệ.");
    }
    const conn = connSnap.data()!;
    if (
      (conn.status !== "connected" && conn.status !== "active") ||
      conn.consentStatus !== "granted" ||
      conn.consentEnabled === false
    ) {
      throw new HttpsError(
        "failed-precondition",
        "Kết nối ngân hàng đã ngắt hoặc chưa được cấp quyền đồng bộ."
      );
    }
    const accountNumber = String(conn.accountNumber ?? "");
    const watermarkTxId = ignoreWatermark
      ? undefined
      : ((conn.lastSyncedExternalTxId ?? conn.lastReconciledExternalTxId) as string | undefined);

    const coordinator = createProductionCoordinator();
    const summary = await coordinator.reconcilePaginatedSePayPages({
      ownerId: uid,
      connectionId,
      accountNumber,
      subAccount: String(conn.subAccount ?? ""),
      bankName: String(conn.bankName ?? conn.bankCode ?? "Bank"),
      pageSize: 100,
      maxPages: 10,
      overlapItems: 5,
      upperBoundIso: effectiveDateMax,
      stopAtExternalTxId: watermarkTxId,
      nowMs: requestStartMs,
      fetchPage: async (pageIndex, pageLimit, context) => {
        const offset = context?.offset ?? pageIndex * pageLimit;
        const pageUpperBoundIso = context?.upperBoundIso ?? effectiveDateMax;
        const params = new URLSearchParams({
          account_number: accountNumber,
          limit: String(pageLimit),
          offset: String(offset),
          transaction_date_max: pageUpperBoundIso
        });
        if (dateMin) params.set("transaction_date_min", dateMin);

        const resp = await fetchWithTimeout(`https://my.sepay.vn/userapi/transactions/list?${params.toString()}`, {
          method: "GET",
          headers: {
            Authorization: `Bearer ${sepayApiToken}`,
            Accept: "application/json"
          }
        });
        if (!resp.ok) {
          throw new HttpsError("unavailable", `Không thể tải trang ${pageIndex + 1} danh sách đối soát từ SePay API.`);
        }
        const json = (await resp.json()) as { transactions?: unknown } | null;
        return json;
      }
    });

    // BANK-03 & BANK-07: Watermark advance is already CAS-committed inside `reconcilePaginatedSePayPages`
    // ONLY when `summary.incomplete === false` and `(grantVersion, jobId, jobVersion)` are unchanged.
    const reason = summary.reason ?? summary.watermarkAbortedReason ?? null;

    await db.collection("bank_reconciliation_jobs").doc(summary.jobId).set({
      id: summary.jobId,
      ownerId: uid,
      connectionId,
      status: summary.status,
      transactionDateMax: summary.upperBoundIso,
      pagesFetched: summary.pagesFetched,
      fetchedCount: summary.fetchedCount,
      processedCount: summary.processedCount,
      duplicateCount: summary.duplicateCount,
      invalidCount: summary.invalidCount,
      skippedCount: summary.skippedCount,
      incomplete: summary.incomplete,
      hasMore: summary.hasMore,
      watermarkAdvanced: summary.watermarkAdvanced,
      reachedPreviousWatermark: summary.reachedPreviousWatermark,
      ...(reason ? { reason } : {}),
      completedAt: admin.firestore.Timestamp.now()
    });

    return {
      ok: summary.ok,
      jobId: summary.jobId,
      status: summary.status,
      upperBoundIso: summary.upperBoundIso,
      pagesFetched: summary.pagesFetched,
      fetchedCount: summary.fetchedCount,
      processedCount: summary.processedCount,
      duplicateCount: summary.duplicateCount,
      invalidCount: summary.invalidCount,
      skippedCount: summary.skippedCount,
      incomplete: summary.incomplete,
      hasMore: summary.hasMore,
      watermarkAdvanced: summary.watermarkAdvanced,
      reachedPreviousWatermark: summary.reachedPreviousWatermark,
      ...(reason ? { reason } : {})
    };
  }
);

function mapFamilyInviteErrorToHttps(err: unknown): HttpsError {
  if (err instanceof HttpsError) return err;
  if (err instanceof FamilyInviteError) {
    const codeMap: Record<FamilyInviteError["code"], FunctionsErrorCode> = {
      UNAUTHENTICATED: "unauthenticated",
      INVALID_ARGUMENT: "invalid-argument",
      PERMISSION_DENIED: "permission-denied",
      NOT_FOUND: "not-found",
      FAILED_PRECONDITION: "failed-precondition",
      RESOURCE_EXHAUSTED: "resource-exhausted"
    };
    return new HttpsError(codeMap[err.code] ?? "internal", err.message);
  }
  return new HttpsError("internal", "Không thể xử lý yêu cầu lời mời nhóm lúc này.");
}

function createFamilyInviteCoordinator(): FamilyInviteCoordinator {
  const store = new FirestoreAdminFamilyInviteStore(admin.firestore());
  return new FamilyInviteCoordinator(store);
}

/**
 * 8. Family Invite Callables (FIX-002 & FIX-003):
 *    - `createFamilyInvite`: Server-authoritative 3-mode invite creation (`oneTime`, `targeted`, `reusableGroup`)
 *      with SHA-256 `intendedRecipientHash` and ZERO plaintext contact PII on `family_invites/{code}`.
 *    - `previewFamilyInvite`: Safe minimal metadata preview without exposing `families/{id}`, rate-limited by UID.
 *    - `joinFamilyByInvite`: Atomic `runTransaction` consuming 1 slot and assigning `'member'` role safely.
 *    - `revokeFamilyInvite`: Manager-only atomic revocation across `family_invites` and `families.pendingInvites`.
 */
export const createFamilyInvite = onCall(
  { region: "asia-southeast1", enforceAppCheck: enforceAppCheckFlag() },
  async (request) => {
    const uid = request.auth?.uid;
    if (!uid) {
      throw new HttpsError("unauthenticated", "Vui lòng đăng nhập để tạo mã mời.");
    }
    await assertNotAccountDeletionFrozen(admin.firestore(), uid);
    const data = (request.data ?? {}) as Record<string, unknown>;
    const rawKind = typeof data.inviteKind === "string" ? data.inviteKind : undefined;
    const inviteKind: InviteKind | undefined =
      rawKind === "oneTime" || rawKind === "targeted" || rawKind === "reusableGroup"
        ? rawKind
        : undefined;
    try {
      return await createFamilyInviteCoordinator().createFamilyInvite({
        actorUserId: uid,
        familyId: String(data.familyId ?? ""),
        invitedByName: typeof data.invitedByName === "string" ? data.invitedByName : undefined,
        inviteKind,
        maxUses: typeof data.maxUses === "number" ? data.maxUses : undefined,
        ttlDays: typeof data.ttlDays === "number" ? data.ttlDays : undefined,
        inviteeName: typeof data.inviteeName === "string" ? data.inviteeName : undefined,
        inviteeContact: typeof data.inviteeContact === "string" ? data.inviteeContact : undefined,
        inviteeUid: typeof data.inviteeUid === "string" ? data.inviteeUid : undefined
      });
    } catch (err) {
      throw mapFamilyInviteErrorToHttps(err);
    }
  }
);

export const previewFamilyInvite = onCall(
  { region: "asia-southeast1", enforceAppCheck: enforceAppCheckFlag() },
  async (request) => {
    const uid = request.auth?.uid;
    if (!uid) {
      throw new HttpsError("unauthenticated", "Vui lòng đăng nhập để kiểm tra mã mời.");
    }
    await assertNotAccountDeletionFrozen(admin.firestore(), uid);
    const data = (request.data ?? {}) as Record<string, unknown>;
    const token = (request.auth?.token ?? {}) as Record<string, unknown>;
    const authEmailVerified = token.email_verified === true;
    const authEmail = typeof token.email === "string" ? token.email : undefined;
    const authPhone = typeof token.phone_number === "string" ? token.phone_number : undefined;
    try {
      const res = await createFamilyInviteCoordinator().previewFamilyInvite({
        actorUserId: uid,
        inviteCode: String(data.inviteCode ?? ""),
        authEmail,
        authEmailVerified,
        authPhone
      });
      return res as {
        ok: true;
        inviteCode: string;
        familyId: string;
        familyName: string;
        spaceType: CollaborationSpaceType;
        inviteKind: InviteKind;
        isTargeted: boolean;
        invitedByName: string;
        inviteeName?: string;
        maxUses: number;
        usedCount: number;
        expiresAtMs: number;
        status: string;
      };
    } catch (err) {
      throw mapFamilyInviteErrorToHttps(err);
    }
  }
);

export const joinFamilyByInvite = onCall(
  { region: "asia-southeast1", enforceAppCheck: enforceAppCheckFlag() },
  async (request) => {
    const uid = request.auth?.uid;
    if (!uid) {
      throw new HttpsError("unauthenticated", "Vui lòng đăng nhập để tham gia nhóm.");
    }
    await assertNotAccountDeletionFrozen(admin.firestore(), uid);
    const data = (request.data ?? {}) as Record<string, unknown>;
    const token = (request.auth?.token ?? {}) as Record<string, unknown>;
    const authEmailVerified = token.email_verified === true;
    const authEmail = typeof token.email === "string" ? token.email : undefined;
    const authPhoneNumber = typeof token.phone_number === "string" ? token.phone_number : undefined;
    try {
      return await createFamilyInviteCoordinator().joinFamilyByInvite({
        actorUserId: uid,
        userName: String(data.userName ?? "Thành viên"),
        inviteCode: String(data.inviteCode ?? ""),
        authEmail,
        authEmailVerified,
        authPhoneNumber
      });
    } catch (err) {
      throw mapFamilyInviteErrorToHttps(err);
    }
  }
);

export const revokeFamilyInvite = onCall(
  { region: "asia-southeast1", enforceAppCheck: enforceAppCheckFlag() },
  async (request) => {
    const uid = request.auth?.uid;
    if (!uid) {
      throw new HttpsError("unauthenticated", "Vui lòng đăng nhập để thu hồi mã mời.");
    }
    await assertNotAccountDeletionFrozen(admin.firestore(), uid);
    const data = (request.data ?? {}) as Record<string, unknown>;
    try {
      return await createFamilyInviteCoordinator().revokeFamilyInvite({
        actorUserId: uid,
        familyId: String(data.familyId ?? ""),
        inviteCode: String(data.inviteCode ?? "")
      });
    } catch (err) {
      throw mapFamilyInviteErrorToHttps(err);
    }
  }
);

export async function deleteServerOnlyUserAccountData(
  db: admin.firestore.Firestore,
  uid: string,
  options: DeleteAccountOptions = {}
): Promise<DeleteAccountResult> {
  return runAccountDeletion(db, uid, options);
}

export const deleteUserAccountData = onCall(
  { region: "asia-southeast1", enforceAppCheck: enforceAppCheckFlag() },
  async (request) => {
    return handleDeleteUserAccountDataCallable({
      db: admin.firestore(),
      authClient: admin.auth(),
      auth: request.auth,
      data: request.data
    });
  }
);

export const onUserAccountDocumentDeleted = onDocumentDeleted(
  {
    document: "users/{uid}",
    region: "asia-southeast1"
  },
  async (event) => {
    const uid = event.params.uid;
    if (!uid) return;
    const db = admin.firestore();
    const jobSnap = await db.collection("account_deletion_jobs").doc(uid).get();
    let requireAuthDeletion = false;
    if (jobSnap.exists) {
      const job = jobSnap.data() ?? {};
      if (job.status === "completed" || job.phase === "COMPLETED") {
        return;
      }
      const leaseExpiresAtMs = typeof job.leaseExpiresAtMs === "number" ? job.leaseExpiresAtMs : 0;
      if (job.status === "in_progress" && leaseExpiresAtMs > Date.now()) {
        return;
      }
      requireAuthDeletion = job.requireAuthDeletion === true;
    }
    await runAccountDeletion(db, uid, {
      isTrigger: true,
      requireAuthDeletion
    });
  }
);

export const recoverStaleAccountDeletions = onSchedule(
  {
    schedule: "every 15 minutes",
    region: "asia-southeast1",
    maxInstances: 1
  },
  async () => {
    await recoverStaleAccountDeletionJobs({
      db: admin.firestore(),
      authClient: admin.auth(),
      nowMs: Date.now()
    });
  }
);

export { BANK_CAPABILITY_CATALOG };
export * from "./accountDeletion";
export * from "./bankingEngine";
export * from "./capabilities";
export * from "./familyInvites";
export * from "./requestGuards";
export * from "./schema";
export * from "./security";
export * from "./memoryStore";
export * from "./firestoreStore";
