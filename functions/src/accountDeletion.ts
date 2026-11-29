import * as crypto from "node:crypto";
import * as admin from "firebase-admin";
import { HttpsError } from "firebase-functions/v2/https";
import {
  assertAllowedKeys,
  assertBoundedString,
  assertPerUidRateLimit,
  buildRedactedTelemetryEvent,
  hashTelemetryActor,
  RedactedTelemetryEvent
} from "./requestGuards";

export const RECENT_LOGIN_MAX_AGE_SECONDS = 300; // 5 minutes
export const DEFAULT_DELETION_LEASE_MS = 5 * 60 * 1000; // 5 minutes
export const DEFAULT_RETENTION_TTL_MS = 30 * 24 * 60 * 60 * 1000; // 30 days
export const MAX_DELETION_RECOVERY_ATTEMPTS = 10;
export const MAX_RETENTION_CLEANUP_BATCH_SIZE = 400; // Bounded <= 400 (< Firestore 500 batch limit)

/**
 * X05.04: Enforces non-empty single-document UID scope so deletion/cleanup never traverses outside `uid`.
 */
export function validateScopedUid(uid: string): string {
  const clean = typeof uid === "string" ? uid.trim() : "";
  if (
    !clean ||
    clean.length > 128 ||
    clean.includes("/") ||
    clean.includes("\\") ||
    clean.includes("..")
  ) {
    throw new HttpsError("invalid-argument", "Mã định danh tài khoản (uid) không hợp lệ cho phạm vi xóa.");
  }
  return clean;
}

export const OWNER_SCOPED_SERVER_COLLECTIONS = [
  "server_bank_connections",
  "server_bank_account_claims",
  "server_source_events",
  "sepay_webhook_inbox",
  "notification_outbox",
  "bank_reconciliation_jobs",
  "family_invite_rate_limits"
] as const;

export type AccountDeletionStatus = "in_progress" | "completed" | "failed";

export type AccountDeletionPhase =
  | "REQUESTED"
  | "AUTHORIZED"
  | "FROZEN"
  | "DISCOVERED"
  | "PURGING_SHARED_REFERENCES"
  | "PURGING_PRIVATE_DATA"
  | "VERIFYING"
  | "AUTH_DELETED"
  | "COMPLETED"
  | "RETRYABLE"
  | "BLOCKED_PRECONDITION"
  | "NEEDS_OPERATOR";

export interface DiscoveredFamilyTarget {
  readonly familyId: string;
  readonly action: "delete_solo" | "remove_member";
}

export interface AccountDeletionSteps {
  families: string;
  serverCollections: string;
  userSubtree: string;
  verification: string;
  authDeletion: string;
}

export interface AccountDeletionAuthClient {
  revokeRefreshTokens(uid: string): Promise<void>;
  deleteUser(uid: string): Promise<void>;
}

export type DeletionHookStep =
  | "before_discovery"
  | "before_families"
  | "after_family_mutation"
  | "before_server_collections"
  | "before_user_subtree"
  | "before_verification"
  | "before_auth_delete";

export interface DeleteAccountOptions {
  readonly skipFamilyOwnerPrecondition?: boolean;
  readonly skipUserRecursiveDelete?: boolean;
  readonly isTrigger?: boolean;
  readonly requireAuthDeletion?: boolean;
  readonly authClient?: AccountDeletionAuthClient;
  readonly nowMs?: number;
  readonly nowProvider?: () => number;
  readonly leaseOwner?: string;
  readonly leaseDurationMs?: number;
  readonly retentionTtlMs?: number;
  readonly initialPhase?: AccountDeletionPhase;
  readonly beforeStepHook?: (
    step: DeletionHookStep,
    context?: {
      readonly familyId?: string;
      readonly action?: "deleted_solo" | "removed_member";
      readonly phase?: AccountDeletionPhase;
      readonly leaseEpoch?: number;
    }
  ) => Promise<void>;
}

export interface DeleteAccountResult {
  readonly ok: true;
  readonly status: "completed";
  readonly phase: "COMPLETED";
  readonly deletedCount: number;
  readonly verifiedClean: true;
  readonly authDeleted: boolean;
  readonly jobId: string;
  readonly leaseEpoch: number;
}

export interface RetentionCleanupCheckpoint {
  readonly lastRunAtMs: number;
  readonly correlationId: string;
  readonly lastJobExpiresAtMs?: number | null;
  readonly lastTombstoneExpiresAtMs?: number | null;
  readonly totalPurgedJobs: number;
  readonly totalPurgedTombstones: number;
  readonly deadLetterJobs: number;
  readonly hasMore: boolean;
}

export interface RecoverStaleDeletionsResult {
  readonly checkedJobs: number;
  readonly resumedJobs: number;
  readonly failedResumes: number;
  readonly deadLetterJobs: number;
  readonly deadLetterRefHashes: readonly string[];
  readonly purgedExpiredJobs: number;
  readonly purgedExpiredTombstones: number;
  readonly batchLimitApplied: number;
  readonly hasMore: boolean;
  readonly checkpoint: RetentionCleanupCheckpoint;
  readonly telemetry: RedactedTelemetryEvent;
}

function isAuthUserNotFoundError(err: unknown): boolean {
  if (!err || typeof err !== "object") return false;
  const rec = err as { code?: unknown; errorInfo?: { code?: unknown } };
  return rec.code === "auth/user-not-found" || rec.errorInfo?.code === "auth/user-not-found";
}

function isStaleLeaseError(err: unknown): boolean {
  return err instanceof HttpsError && err.message.startsWith("STALE_DELETION_LEASE");
}

function extractSafeErrorCode(err: unknown): string {
  if (err instanceof HttpsError) {
    if (err.message.startsWith("FAMILY_OWNER_TRANSFER_REQUIRED")) {
      return "FAMILY_OWNER_TRANSFER_REQUIRED";
    }
    if (err.message.startsWith("REQUIRES_RECENT_LOGIN")) {
      return "REQUIRES_RECENT_LOGIN";
    }
    if (err.message.startsWith("STALE_DELETION_LEASE")) {
      return "STALE_DELETION_LEASE";
    }
    if (err.message.startsWith("DELETION_IN_PROGRESS")) {
      return "DELETION_IN_PROGRESS";
    }
    return `https_${err.code}`;
  }
  if (err && typeof err === "object") {
    const rec = err as { code?: unknown; errorInfo?: { code?: unknown } };
    const code = rec.code ?? rec.errorInfo?.code;
    if (typeof code === "string" && code.trim().length > 0) {
      return code.trim().slice(0, 80);
    }
  }
  return "internal_error";
}

function normalizeDiscoveredFamilies(raw: unknown): DiscoveredFamilyTarget[] {
  if (!Array.isArray(raw)) return [];
  const byId = new Map<string, DiscoveredFamilyTarget>();
  for (const item of raw) {
    if (!item || typeof item !== "object") continue;
    const rec = item as Record<string, unknown>;
    const familyId = typeof rec.familyId === "string" ? rec.familyId.trim() : "";
    const action =
      rec.action === "delete_solo" || rec.action === "remove_member" ? rec.action : null;
    if (familyId && action) {
      byId.set(familyId, { familyId, action });
    }
  }
  return Array.from(byId.values());
}

/**
 * Enforces recent Firebase Auth sign-in (`auth_time` within last 5 minutes).
 */
export function assertRecentAuthTime(
  authTimeSec: unknown,
  nowEpochSec: number = Math.floor(Date.now() / 1000)
): void {
  if (
    typeof authTimeSec !== "number" ||
    !Number.isFinite(authTimeSec) ||
    authTimeSec <= 0 ||
    nowEpochSec - authTimeSec > RECENT_LOGIN_MAX_AGE_SECONDS
  ) {
    throw new HttpsError(
      "failed-precondition",
      "REQUIRES_RECENT_LOGIN: Phiên đăng nhập quá 5 phút, vui lòng xác thực lại trước khi xóa tài khoản."
    );
  }
}

async function deleteQueryInBatches(
  db: admin.firestore.Firestore,
  queryFactory: () => admin.firestore.Query,
  batchSize: number = MAX_RETENTION_CLEANUP_BATCH_SIZE
): Promise<number> {
  const boundedLimit = Math.max(1, Math.min(Math.floor(batchSize), MAX_RETENTION_CLEANUP_BATCH_SIZE));
  let deleted = 0;
  while (true) {
    const snap = await queryFactory().limit(boundedLimit).get();
    if (snap.empty) break;
    const batch = db.batch();
    for (const doc of snap.docs) {
      batch.delete(doc.ref);
    }
    await batch.commit();
    deleted += snap.size;
    if (snap.size < boundedLimit) break;
  }
  return deleted;
}

function isInviteOwnedByOrTargetingUid(data: Record<string, unknown>, uid: string): boolean {
  const createdBy = typeof data.createdBy === "string" ? data.createdBy.trim() : "";
  const invitedByUserId = typeof data.invitedByUserId === "string" ? data.invitedByUserId.trim() : "";
  const inviteeUid = typeof data.inviteeUid === "string" ? data.inviteeUid.trim() : "";
  return createdBy === uid || invitedByUserId === uid || inviteeUid === uid;
}

function findUserPendingInviteCodes(data: Record<string, unknown>, uid: string): string[] {
  const rawPending = data.pendingInvites;
  if (!rawPending || typeof rawPending !== "object" || Array.isArray(rawPending)) {
    return [];
  }
  const codes: string[] = [];
  for (const [code, rawEntry] of Object.entries(rawPending as Record<string, unknown>)) {
    if (!rawEntry || typeof rawEntry !== "object" || Array.isArray(rawEntry)) continue;
    if (isInviteOwnedByOrTargetingUid(rawEntry as Record<string, unknown>, uid)) {
      codes.push(code);
    }
  }
  return codes;
}

async function deleteFamilyInvitesForMemberInFamily(
  db: admin.firestore.Firestore,
  familyId: string,
  cleanUid: string
): Promise<number> {
  let deletedCount = 0;
  const seenRefs = new Map<string, admin.firestore.DocumentReference>();

  const famSnap = await db.collection("family_invites").where("familyId", "==", familyId).get();
  for (const doc of famSnap.docs) {
    if (isInviteOwnedByOrTargetingUid(doc.data() ?? {}, cleanUid)) {
      seenRefs.set(doc.ref.path, doc.ref);
    }
  }
  for (const field of ["createdBy", "invitedByUserId", "inviteeUid"] as const) {
    const snap = await db.collection("family_invites").where(field, "==", cleanUid).get();
    for (const doc of snap.docs) {
      const d = doc.data() ?? {};
      if (String(d.familyId ?? "") === familyId) {
        seenRefs.set(doc.ref.path, doc.ref);
      }
    }
  }

  const refs = Array.from(seenRefs.values());
  for (let i = 0; i < refs.length; i += MAX_RETENTION_CLEANUP_BATCH_SIZE) {
    const chunk = refs.slice(i, i + MAX_RETENTION_CLEANUP_BATCH_SIZE);
    const batch = db.batch();
    for (const ref of chunk) {
      batch.delete(ref);
    }
    await batch.commit();
    deletedCount += chunk.length;
  }
  return deletedCount;
}

export async function purgeServerCollectionsForOwner(
  db: admin.firestore.Firestore,
  rawUid: string
): Promise<number> {
  const cleanUid = validateScopedUid(rawUid);
  let deletedCount = 0;
  for (const colName of OWNER_SCOPED_SERVER_COLLECTIONS) {
    deletedCount += await deleteQueryInBatches(db, () =>
      db.collection(colName).where("ownerId", "==", cleanUid)
    );
  }
  deletedCount += await deleteQueryInBatches(db, () =>
    db.collection("api_rate_limits").where("uid", "==", cleanUid)
  );
  for (const inviteField of ["createdBy", "invitedByUserId", "inviteeUid"] as const) {
    deletedCount += await deleteQueryInBatches(db, () =>
      db.collection("family_invites").where(inviteField, "==", cleanUid)
    );
  }
  const directRateLimitRef = db.collection("family_invite_rate_limits").doc(cleanUid);
  const directRateLimitSnap = await directRateLimitRef.get();
  if (directRateLimitSnap.exists) {
    await directRateLimitRef.delete();
    deletedCount += 1;
  }
  return deletedCount;
}

export async function verifySharedReferencesClean(
  db: admin.firestore.Firestore,
  cleanUid: string,
  discoveredFamilies: readonly DiscoveredFamilyTarget[]
): Promise<boolean> {
  const liveFamSnap = await db
    .collection("families")
    .where("memberIds", "array-contains", cleanUid)
    .limit(1)
    .get();
  if (!liveFamSnap.empty) {
    return false;
  }

  for (const inviteField of ["createdBy", "invitedByUserId", "inviteeUid"] as const) {
    const leftoverUserInviteSnap = await db
      .collection("family_invites")
      .where(inviteField, "==", cleanUid)
      .limit(1)
      .get();
    if (!leftoverUserInviteSnap.empty) {
      return false;
    }
  }

  for (const target of discoveredFamilies) {
    const famRef = db.collection("families").doc(target.familyId);
    if (target.action === "delete_solo") {
      const [famSnap, subCols, invitesSnap] = await Promise.all([
        famRef.get(),
        famRef.listCollections(),
        db.collection("family_invites").where("familyId", "==", target.familyId).limit(1).get()
      ]);
      if (famSnap.exists || subCols.length > 0 || !invitesSnap.empty) {
        return false;
      }
    } else {
      const [famSnap, famInvitesSnap] = await Promise.all([
        famRef.get(),
        db.collection("family_invites").where("familyId", "==", target.familyId).get()
      ]);
      if (famSnap.exists) {
        const d = famSnap.data() ?? {};
        const memberIds = Array.isArray(d.memberIds) ? d.memberIds.map(String) : [];
        const roles = (d.memberRoles ?? {}) as Record<string, unknown>;
        const names = (d.memberNames ?? {}) as Record<string, unknown>;
        if (
          memberIds.includes(cleanUid) ||
          roles[cleanUid] !== undefined ||
          names[cleanUid] !== undefined ||
          findUserPendingInviteCodes(d, cleanUid).length > 0
        ) {
          return false;
        }
      }
      if (famInvitesSnap.docs.some((doc) => isInviteOwnedByOrTargetingUid(doc.data() ?? {}, cleanUid))) {
        return false;
      }
      const availSnap = await famRef
        .collection("availability")
        .where("ownerId", "==", cleanUid)
        .limit(1)
        .get();
      if (!availSnap.empty) {
        return false;
      }
    }
  }
  return true;
}

export async function verifyOwnerAccountClean(
  db: admin.firestore.Firestore,
  rawUid: string,
  checkUserSubtree: boolean,
  discoveredFamilies: readonly DiscoveredFamilyTarget[] = []
): Promise<boolean> {
  const cleanUid = validateScopedUid(rawUid);
  if (checkUserSubtree) {
    const userDocRef = db.collection("users").doc(cleanUid);
    const [userSnap, subCols] = await Promise.all([
      userDocRef.get(),
      userDocRef.listCollections()
    ]);
    if (userSnap.exists || subCols.length > 0) {
      return false;
    }
  }
  for (const colName of OWNER_SCOPED_SERVER_COLLECTIONS) {
    const snap = await db.collection(colName).where("ownerId", "==", cleanUid).limit(1).get();
    if (!snap.empty) {
      return false;
    }
  }
  const rateLimitSnap = await db.collection("api_rate_limits").where("uid", "==", cleanUid).limit(1).get();
  if (!rateLimitSnap.empty) {
    return false;
  }
  const directRateLimitSnap = await db.collection("family_invite_rate_limits").doc(cleanUid).get();
  if (directRateLimitSnap.exists) {
    return false;
  }
  return verifySharedReferencesClean(db, cleanUid, discoveredFamilies);
}

function isFamilyOwnerOfDoc(data: Record<string, unknown>, uid: string): boolean {
  const memberRoles = (data.memberRoles ?? {}) as Record<string, unknown>;
  return (
    memberRoles[uid] === "owner" ||
    (memberRoles[uid] === undefined && String(data.createdBy ?? "") === uid)
  );
}

async function assertFamilyOwnerPrecondition(
  db: admin.firestore.Firestore,
  cleanUid: string
): Promise<void> {
  const famSnap = await db.collection("families").where("memberIds", "array-contains", cleanUid).get();
  for (const famDoc of famSnap.docs) {
    const d = famDoc.data() ?? {};
    const memberIds = Array.isArray(d.memberIds) ? d.memberIds.map(String) : [];
    if (isFamilyOwnerOfDoc(d, cleanUid) && memberIds.length > 1) {
      throw new HttpsError(
        "failed-precondition",
        "FAMILY_OWNER_TRANSFER_REQUIRED: Bạn đang là trưởng nhóm của một không gian chung có thành viên khác. Vui lòng chuyển quyền hoặc giải tán nhóm trước khi xóa tài khoản."
      );
    }
  }
}

/**
 * Heartbeat lease renewal fenced by `(leaseOwner, leaseEpoch)`.
 * Aborts immediately with `STALE_DELETION_LEASE` if a newer worker superseded `leaseEpoch`.
 */
export async function renewDeletionLease(
  db: admin.firestore.Firestore,
  uid: string,
  leaseOwner: string,
  leaseEpoch: number,
  nowMs: number = Date.now(),
  leaseDurationMs: number = DEFAULT_DELETION_LEASE_MS,
  nextPhase?: AccountDeletionPhase
): Promise<{ readonly leaseEpoch: number; readonly leaseExpiresAtMs: number }> {
  const cleanUid = uid.trim();
  if (!cleanUid || !leaseOwner.trim()) {
    throw new HttpsError("aborted", "STALE_DELETION_LEASE: Thiếu thông tin lease hợp lệ.");
  }
  const jobRef = db.collection("account_deletion_jobs").doc(cleanUid);
  return db.runTransaction(async (tx) => {
    const snap = await tx.get(jobRef);
    if (!snap.exists) {
      throw new HttpsError(
        "aborted",
        "STALE_DELETION_LEASE: Tài liệu tiến trình xóa tài khoản không còn tồn tại."
      );
    }
    const d = snap.data() ?? {};
    const currentEpoch = typeof d.leaseEpoch === "number" ? d.leaseEpoch : 0;
    if (d.status !== "in_progress" || d.leaseOwner !== leaseOwner || currentEpoch !== leaseEpoch) {
      throw new HttpsError(
        "aborted",
        "STALE_DELETION_LEASE: Quyền xử lý xóa tài khoản đã bị tiến trình mới hơn tiếp quản."
      );
    }
    const leaseExpiresAtMs = nowMs + leaseDurationMs;
    tx.set(
      jobRef,
      {
        leaseExpiresAtMs,
        lastHeartbeatAtMs: nowMs,
        ...(nextPhase ? { phase: nextPhase } : {}),
        updatedAt: admin.firestore.Timestamp.fromMillis(nowMs),
        updatedAtMs: nowMs
      },
      { merge: true }
    );
    return { leaseEpoch: currentEpoch, leaseExpiresAtMs };
  });
}

async function writeJobFenced(
  db: admin.firestore.Firestore,
  uid: string,
  leaseOwner: string,
  leaseEpoch: number,
  patch: Record<string, unknown>,
  nowMs: number,
  alsoUpdateTombstone?: {
    readonly tombstoneRef: admin.firestore.DocumentReference;
    readonly data: Record<string, unknown>;
  }
): Promise<void> {
  const jobRef = db.collection("account_deletion_jobs").doc(uid);
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(jobRef);
    if (!snap.exists) {
      throw new HttpsError(
        "aborted",
        "STALE_DELETION_LEASE: Tài liệu tiến trình xóa tài khoản không còn tồn tại."
      );
    }
    const d = snap.data() ?? {};
    const currentEpoch = typeof d.leaseEpoch === "number" ? d.leaseEpoch : 0;
    if (d.leaseOwner !== leaseOwner || currentEpoch !== leaseEpoch) {
      throw new HttpsError(
        "aborted",
        "STALE_DELETION_LEASE: Quyền xử lý xóa tài khoản đã bị tiến trình mới hơn tiếp quản."
      );
    }
    tx.set(
      jobRef,
      {
        ...patch,
        updatedAt: admin.firestore.Timestamp.fromMillis(nowMs),
        updatedAtMs: nowMs
      },
      { merge: true }
    );
    if (alsoUpdateTombstone) {
      tx.set(alsoUpdateTombstone.tombstoneRef, alsoUpdateTombstone.data, { merge: true });
    }
  });
}

async function purgeSharedReferencesForTargets(params: {
  readonly db: admin.firestore.Firestore;
  readonly cleanUid: string;
  readonly targets: readonly DiscoveredFamilyTarget[];
  readonly options: DeleteAccountOptions;
  readonly getNowMs: () => number;
  readonly leaseEpoch: number;
}): Promise<number> {
  const { db, cleanUid, targets, options, getNowMs, leaseEpoch } = params;
  let deletedCount = 0;

  for (const target of targets) {
    const famRef = db.collection("families").doc(target.familyId);
    const txResult = await db.runTransaction(async (tx) => {
      const fresh = await tx.get(famRef);
      if (!fresh.exists) {
        return {
          action:
            target.action === "delete_solo"
              ? ("already_deleted_solo" as const)
              : ("already_absent" as const),
          deletedInvites: 0
        };
      }
      const d = fresh.data() ?? {};
      const memberIds = Array.isArray(d.memberIds) ? d.memberIds.map(String) : [];
      const pendingCodesToDelete = findUserPendingInviteCodes(d, cleanUid);
      const roles = (d.memberRoles ?? {}) as Record<string, unknown>;
      const names = (d.memberNames ?? {}) as Record<string, unknown>;
      const hasLeftoverMapKeys = roles[cleanUid] !== undefined || names[cleanUid] !== undefined;

      if (!memberIds.includes(cleanUid)) {
        if (
          target.action !== "delete_solo" &&
          (pendingCodesToDelete.length > 0 || hasLeftoverMapKeys)
        ) {
          const cleanupPayload: Record<string, unknown> = {
            [`memberRoles.${cleanUid}`]: admin.firestore.FieldValue.delete(),
            [`memberNames.${cleanUid}`]: admin.firestore.FieldValue.delete(),
            updatedAt: admin.firestore.Timestamp.fromMillis(getNowMs())
          };
          for (const code of pendingCodesToDelete) {
            cleanupPayload[`pendingInvites.${code}`] = admin.firestore.FieldValue.delete();
          }
          tx.update(famRef, cleanupPayload);
        }
        return {
          action:
            target.action === "delete_solo" && memberIds.length === 0
              ? ("already_deleted_solo" as const)
              : ("already_removed_member" as const),
          deletedInvites: 0
        };
      }

      if (!options.skipFamilyOwnerPrecondition && isFamilyOwnerOfDoc(d, cleanUid) && memberIds.length > 1) {
        throw new HttpsError(
          "failed-precondition",
          "FAMILY_OWNER_TRANSFER_REQUIRED: Bạn đang là trưởng nhóm của một không gian chung có thành viên khác. Vui lòng chuyển quyền hoặc giải tán nhóm trước khi xóa tài khoản."
        );
      }

      const remaining = memberIds.filter((id) => id !== cleanUid);
      if (remaining.length === 0) {
        // Atomically read & delete pending family_invites and the family document itself inside ONE transaction
        // so no concurrent member can join while deleting a solo family!
        const invitesQuery = db.collection("family_invites").where("familyId", "==", target.familyId).limit(400);
        const invitesSnap = await tx.get(invitesQuery);
        for (const invDoc of invitesSnap.docs) {
          tx.delete(invDoc.ref);
        }
        tx.delete(famRef);
        return { action: "deleted_solo" as const, deletedInvites: invitesSnap.size };
      }

      const removeMemberPayload: Record<string, unknown> = {
        memberIds: admin.firestore.FieldValue.arrayRemove(cleanUid),
        [`memberRoles.${cleanUid}`]: admin.firestore.FieldValue.delete(),
        [`memberNames.${cleanUid}`]: admin.firestore.FieldValue.delete(),
        updatedAt: admin.firestore.Timestamp.fromMillis(getNowMs())
      };
      for (const code of pendingCodesToDelete) {
        removeMemberPayload[`pendingInvites.${code}`] = admin.firestore.FieldValue.delete();
      }
      tx.update(famRef, removeMemberPayload);
      return { action: "removed_member" as const, deletedInvites: 0 };
    });

    if (txResult.action === "deleted_solo" || txResult.action === "removed_member") {
      await options.beforeStepHook?.("after_family_mutation", {
        familyId: target.familyId,
        action: txResult.action,
        phase: "PURGING_SHARED_REFERENCES",
        leaseEpoch
      });
    }

    if (txResult.action === "deleted_solo" || txResult.action === "already_deleted_solo") {
      deletedCount += txResult.deletedInvites;
      deletedCount += await deleteQueryInBatches(db, () =>
        db.collection("family_invites").where("familyId", "==", target.familyId)
      );
      await db.recursiveDelete(famRef);
      deletedCount += 1;
    } else if (
      txResult.action === "removed_member" ||
      txResult.action === "already_removed_member" ||
      txResult.action === "already_absent"
    ) {
      deletedCount += await deleteQueryInBatches(db, () =>
        famRef.collection("availability").where("ownerId", "==", cleanUid)
      );
      deletedCount += await deleteFamilyInvitesForMemberInFamily(db, target.familyId, cleanUid);
      if (txResult.action === "removed_member") {
        deletedCount += 1;
      }
    }
  }

  return deletedCount;
}

/**
 * Authoritative, leased, resumable account deletion coordinator with durable phase state machine,
 * pre-purge family discovery persistence (DEL-06), and monotonic fencing leaseEpoch + heartbeat renewal (DEL-05).
 */
export async function runAccountDeletion(
  db: admin.firestore.Firestore,
  uid: string,
  options: DeleteAccountOptions = {}
): Promise<DeleteAccountResult> {
  const cleanUid = validateScopedUid(uid);

  const getNowMs = () => (options.nowProvider ? options.nowProvider() : options.nowMs ?? Date.now());
  const nowMs = getNowMs();
  const leaseDurationMs = options.leaseDurationMs ?? DEFAULT_DELETION_LEASE_MS;
  const retentionTtlMs = options.retentionTtlMs ?? DEFAULT_RETENTION_TTL_MS;
  const leaseOwner = options.leaseOwner ?? crypto.randomUUID();
  const requestedRequireAuthDeletion = options.requireAuthDeletion === true;

  // Check family ownership precondition BEFORE writing tombstone or starting destructive steps
  if (!options.skipFamilyOwnerPrecondition) {
    await assertFamilyOwnerPrecondition(db, cleanUid);
  }

  const jobRef = db.collection("account_deletion_jobs").doc(cleanUid);
  const tombstoneRef = db.collection("account_deletion_tombstones").doc(cleanUid);
  const nowTs = admin.firestore.Timestamp.fromMillis(nowMs);

  let leaseOutcome = await db.runTransaction(async (tx) => {
    const [jobSnap, tombstoneSnap] = await Promise.all([
      tx.get(jobRef),
      tx.get(tombstoneRef)
    ]);
    const jobData = jobSnap.exists ? (jobSnap.data() ?? {}) : {};
    const existingTombstoneData = tombstoneSnap.exists ? (tombstoneSnap.data() ?? {}) : {};
    const effectiveRequireAuthDeletion =
      requestedRequireAuthDeletion || jobData.requireAuthDeletion === true;
    const existingDiscovered = normalizeDiscoveredFamilies(jobData.discoveredFamilies);
    const prevEpoch =
      typeof jobData.leaseEpoch === "number" && Number.isFinite(jobData.leaseEpoch)
        ? jobData.leaseEpoch
        : 0;

    if (jobSnap.exists && jobData.status === "completed" && jobData.verifiedClean === true) {
      if (!effectiveRequireAuthDeletion || jobData.authDeleted === true) {
        return {
          alreadyCompleted: true as const,
          jobId: String(jobData.jobId ?? `del_${cleanUid}`),
          authDeleted: Boolean(jobData.authDeleted),
          effectiveRequireAuthDeletion,
          steps: (jobData.steps ?? {}) as AccountDeletionSteps,
          discoveredFamilies: existingDiscovered,
          leaseEpoch: prevEpoch,
          tombstoneAlreadyDeleted: tombstoneSnap.exists && existingTombstoneData.status === "deleted"
        };
      }
    }

    if (jobSnap.exists && jobData.status === "in_progress") {
      const existingLeaseExpiresAtMs =
        typeof jobData.leaseExpiresAtMs === "number" ? jobData.leaseExpiresAtMs : 0;
      if (existingLeaseExpiresAtMs > nowMs && jobData.leaseOwner !== leaseOwner) {
        throw new HttpsError(
          "aborted",
          "DELETION_IN_PROGRESS: Yêu cầu xóa tài khoản đang được xử lý. Vui lòng đợi hoàn tất."
        );
      }
    }

    const existingSteps = (jobData.steps ?? {}) as Record<string, unknown>;
    const steps: AccountDeletionSteps = {
      families: existingSteps.families === "completed" ? "completed" : "pending",
      serverCollections: existingSteps.serverCollections === "completed" ? "completed" : "pending",
      userSubtree: options.skipUserRecursiveDelete
        ? existingSteps.userSubtree === "completed"
          ? "completed"
          : "skipped_trigger"
        : existingSteps.userSubtree === "completed"
          ? "completed"
          : "pending",
      verification: existingSteps.verification === "completed" ? "completed" : "pending",
      authDeletion: effectiveRequireAuthDeletion
        ? existingSteps.authDeletion === "completed"
          ? "completed"
          : "pending"
        : existingSteps.authDeletion === "completed"
          ? "completed"
          : "skipped_server_only"
    };

    const jobId =
      typeof jobData.jobId === "string" && jobData.jobId.trim().length > 0
        ? jobData.jobId.trim()
        : `del_${cleanUid}_${nowMs}`;
    const startedAtMs =
      typeof jobData.startedAtMs === "number" ? jobData.startedAtMs : nowMs;
    const nextEpoch = prevEpoch + 1;
    const rawPrevPhase = typeof jobData.phase === "string" ? jobData.phase : "";
    const resumedPhase: AccountDeletionPhase =
      rawPrevPhase === "DISCOVERED" ||
      rawPrevPhase === "PURGING_SHARED_REFERENCES" ||
      rawPrevPhase === "PURGING_PRIVATE_DATA" ||
      rawPrevPhase === "VERIFYING" ||
      rawPrevPhase === "AUTH_DELETED"
        ? (rawPrevPhase as AccountDeletionPhase)
        : "FROZEN";

    tx.set(
      jobRef,
      {
        uid: cleanUid,
        jobId,
        status: "in_progress",
        phase: resumedPhase,
        leaseOwner,
        leaseEpoch: nextEpoch,
        leaseExpiresAtMs: nowMs + leaseDurationMs,
        lastHeartbeatAtMs: nowMs,
        requireAuthDeletion: effectiveRequireAuthDeletion,
        steps,
        ...(existingDiscovered.length > 0 ? { discoveredFamilies: existingDiscovered } : {}),
        ...(jobSnap.exists ? {} : { startedAt: nowTs, startedAtMs }),
        ...(options.initialPhase ? { lastAuthorizedPhase: options.initialPhase } : {}),
        updatedAt: nowTs,
        updatedAtMs: nowMs,
        expiresAtMs: nowMs + retentionTtlMs
      },
      { merge: true }
    );

    tx.set(
      tombstoneRef,
      {
        uid: cleanUid,
        status: existingTombstoneData.status === "deleted" ? "deleted" : "deleting",
        jobId,
        startedAtMs:
          typeof existingTombstoneData.startedAtMs === "number"
            ? existingTombstoneData.startedAtMs
            : startedAtMs,
        updatedAtMs: nowMs,
        expiresAtMs: nowMs + retentionTtlMs
      },
      { merge: true }
    );

    return {
      alreadyCompleted: false as const,
      jobId,
      authDeleted: Boolean(jobData.authDeleted),
      effectiveRequireAuthDeletion,
      steps,
      discoveredFamilies: existingDiscovered,
      leaseEpoch: nextEpoch,
      tombstoneAlreadyDeleted: existingTombstoneData.status === "deleted"
    };
  });

  if (leaseOutcome.alreadyCompleted) {
    const alreadyClean = await verifyOwnerAccountClean(
      db,
      cleanUid,
      !options.skipUserRecursiveDelete,
      leaseOutcome.discoveredFamilies
    );
    if (alreadyClean) {
      if (!leaseOutcome.tombstoneAlreadyDeleted) {
        const doneMs = getNowMs();
        await tombstoneRef.set(
          {
            uid: cleanUid,
            status: "deleted",
            jobId: leaseOutcome.jobId,
            completedAtMs: doneMs,
            updatedAtMs: doneMs,
            expiresAtMs: doneMs + retentionTtlMs
          },
          { merge: true }
        );
      }
      return {
        ok: true,
        status: "completed",
        phase: "COMPLETED",
        deletedCount: 0,
        verifiedClean: true,
        authDeleted: leaseOutcome.authDeleted,
        jobId: leaseOutcome.jobId,
        leaseEpoch: leaseOutcome.leaseEpoch
      };
    }

    // Re-acquire lease with monotonic epoch if stragglers were discovered on an already-completed job.
    const reacquireMs = getNowMs();
    const reacquiredEpoch = await db.runTransaction(async (tx) => {
      const snap = await tx.get(jobRef);
      const d = snap.data() ?? {};
      const currEpoch = typeof d.leaseEpoch === "number" ? d.leaseEpoch : leaseOutcome.leaseEpoch;
      const nextEpoch = currEpoch + 1;
      tx.set(
        jobRef,
        {
          status: "in_progress",
          phase: "FROZEN",
          leaseOwner,
          leaseEpoch: nextEpoch,
          leaseExpiresAtMs: reacquireMs + leaseDurationMs,
          lastHeartbeatAtMs: reacquireMs,
          updatedAt: admin.firestore.Timestamp.fromMillis(reacquireMs),
          updatedAtMs: reacquireMs
        },
        { merge: true }
      );
      return nextEpoch;
    });
    leaseOutcome = {
      ...leaseOutcome,
      alreadyCompleted: false,
      leaseEpoch: reacquiredEpoch
    };
  }

  const { jobId, steps, leaseEpoch, effectiveRequireAuthDeletion } = leaseOutcome;
  let discoveredFamilies: DiscoveredFamilyTarget[] = [...leaseOutcome.discoveredFamilies];
  let authDeleted = leaseOutcome.authDeleted;
  let deletedCount = 0;
  let currentPhase: AccountDeletionPhase = "FROZEN";

  try {
    // Phase 1 (DEL-06): DISCOVERED — Discover all families containing `uid` and persist
    // `discoveredFamilies` BEFORE mutating ANY family doc or removing `uid` from `memberIds`!
    if (steps.families !== "completed") {
      currentPhase = "DISCOVERED";
      await renewDeletionLease(
        db,
        cleanUid,
        leaseOwner,
        leaseEpoch,
        getNowMs(),
        leaseDurationMs,
        "DISCOVERED"
      );
      await options.beforeStepHook?.("before_discovery", { phase: "DISCOVERED", leaseEpoch });

      const liveFamSnap = await db.collection("families").where("memberIds", "array-contains", cleanUid).get();
      const mergedMap = new Map<string, DiscoveredFamilyTarget>();
      for (const existing of discoveredFamilies) {
        mergedMap.set(existing.familyId, existing);
      }
      for (const famDoc of liveFamSnap.docs) {
        const d = famDoc.data() ?? {};
        const memberIds = Array.isArray(d.memberIds) ? d.memberIds.map(String) : [];
        if (!options.skipFamilyOwnerPrecondition && isFamilyOwnerOfDoc(d, cleanUid) && memberIds.length > 1) {
          throw new HttpsError(
            "failed-precondition",
            "FAMILY_OWNER_TRANSFER_REQUIRED: Bạn đang là trưởng nhóm của một không gian chung có thành viên khác. Vui lòng chuyển quyền hoặc giải tán nhóm trước khi xóa tài khoản."
          );
        }
        const remaining = memberIds.filter((id) => id !== cleanUid);
        mergedMap.set(famDoc.id, {
          familyId: famDoc.id,
          action: remaining.length === 0 ? "delete_solo" : "remove_member"
        });
      }
      discoveredFamilies = Array.from(mergedMap.values());

      await writeJobFenced(
        db,
        cleanUid,
        leaseOwner,
        leaseEpoch,
        {
          phase: "DISCOVERED",
          discoveredFamilies
        },
        getNowMs()
      );

      // Phase 2 (DEL-06): PURGING_SHARED_REFERENCES — Iterate union of persisted `discoveredFamilies` + live query
      currentPhase = "PURGING_SHARED_REFERENCES";
      await renewDeletionLease(
        db,
        cleanUid,
        leaseOwner,
        leaseEpoch,
        getNowMs(),
        leaseDurationMs,
        "PURGING_SHARED_REFERENCES"
      );
      await options.beforeStepHook?.("before_families", {
        phase: "PURGING_SHARED_REFERENCES",
        leaseEpoch
      });

      const postHookSnap = await db.collection("families").where("memberIds", "array-contains", cleanUid).get();
      const unionMap = new Map<string, DiscoveredFamilyTarget>();
      for (const target of discoveredFamilies) {
        unionMap.set(target.familyId, target);
      }
      for (const famDoc of postHookSnap.docs) {
        const d = famDoc.data() ?? {};
        const memberIds = Array.isArray(d.memberIds) ? d.memberIds.map(String) : [];
        const remaining = memberIds.filter((id) => id !== cleanUid);
        unionMap.set(famDoc.id, {
          familyId: famDoc.id,
          action: remaining.length === 0 ? "delete_solo" : "remove_member"
        });
      }
      const targetsToPurge = Array.from(unionMap.values());
      if (targetsToPurge.length !== discoveredFamilies.length) {
        discoveredFamilies = targetsToPurge;
        await writeJobFenced(
          db,
          cleanUid,
          leaseOwner,
          leaseEpoch,
          { discoveredFamilies },
          getNowMs()
        );
      }

      deletedCount += await purgeSharedReferencesForTargets({
        db,
        cleanUid,
        targets: targetsToPurge,
        options,
        getNowMs,
        leaseEpoch
      });

      steps.families = "completed";
      await writeJobFenced(
        db,
        cleanUid,
        leaseOwner,
        leaseEpoch,
        {
          steps: { families: "completed" }
        },
        getNowMs()
      );
    }

    // Phase 3: PURGING_PRIVATE_DATA — Purge server-only collections & user subtree
    if (steps.serverCollections !== "completed") {
      currentPhase = "PURGING_PRIVATE_DATA";
      await renewDeletionLease(
        db,
        cleanUid,
        leaseOwner,
        leaseEpoch,
        getNowMs(),
        leaseDurationMs,
        "PURGING_PRIVATE_DATA"
      );
      await options.beforeStepHook?.("before_server_collections", {
        phase: "PURGING_PRIVATE_DATA",
        leaseEpoch
      });
      deletedCount += await purgeServerCollectionsForOwner(db, cleanUid);
      steps.serverCollections = "completed";
      await writeJobFenced(
        db,
        cleanUid,
        leaseOwner,
        leaseEpoch,
        {
          steps: { serverCollections: "completed" }
        },
        getNowMs()
      );
    }

    if (!options.skipUserRecursiveDelete && steps.userSubtree !== "completed") {
      currentPhase = "PURGING_PRIVATE_DATA";
      await renewDeletionLease(
        db,
        cleanUid,
        leaseOwner,
        leaseEpoch,
        getNowMs(),
        leaseDurationMs,
        "PURGING_PRIVATE_DATA"
      );
      await options.beforeStepHook?.("before_user_subtree", {
        phase: "PURGING_PRIVATE_DATA",
        leaseEpoch
      });
      const userDocRef = db.collection("users").doc(cleanUid);
      const [userSnap, subCols] = await Promise.all([
        userDocRef.get(),
        userDocRef.listCollections()
      ]);
      if (userSnap.exists || subCols.length > 0) {
        await db.recursiveDelete(userDocRef);
        deletedCount += userSnap.exists ? 1 : subCols.length;
      }
      steps.userSubtree = "completed";
      await writeJobFenced(
        db,
        cleanUid,
        leaseOwner,
        leaseEpoch,
        {
          steps: { userSubtree: "completed" }
        },
        getNowMs()
      );
    }

    // Phase 4: VERIFYING — Verify clean Firestore & shared-reference state (sweeping stragglers if needed)
    currentPhase = "VERIFYING";
    await renewDeletionLease(
      db,
      cleanUid,
      leaseOwner,
      leaseEpoch,
      getNowMs(),
      leaseDurationMs,
      "VERIFYING"
    );
    await options.beforeStepHook?.("before_verification", { phase: "VERIFYING", leaseEpoch });

    let clean = await verifyOwnerAccountClean(
      db,
      cleanUid,
      !options.skipUserRecursiveDelete,
      discoveredFamilies
    );
    if (!clean) {
      if (discoveredFamilies.length > 0) {
        deletedCount += await purgeSharedReferencesForTargets({
          db,
          cleanUid,
          targets: discoveredFamilies,
          options,
          getNowMs,
          leaseEpoch
        });
      }
      deletedCount += await purgeServerCollectionsForOwner(db, cleanUid);
      if (!options.skipUserRecursiveDelete) {
        const userDocRef = db.collection("users").doc(cleanUid);
        const [userSnap, subCols] = await Promise.all([
          userDocRef.get(),
          userDocRef.listCollections()
        ]);
        if (userSnap.exists || subCols.length > 0) {
          await db.recursiveDelete(userDocRef);
          deletedCount += 1;
        }
      }
      clean = await verifyOwnerAccountClean(
        db,
        cleanUid,
        !options.skipUserRecursiveDelete,
        discoveredFamilies
      );
    }

    if (!clean) {
      throw new HttpsError("internal", "Không thể xác minh xóa sạch hoàn toàn dữ liệu tài khoản.");
    }
    steps.verification = "completed";
    await writeJobFenced(
      db,
      cleanUid,
      leaseOwner,
      leaseEpoch,
      {
        steps: { verification: "completed" }
      },
      getNowMs()
    );

    // Phase 5: AUTH_DELETED — Firebase Auth token revocation + account deletion (required for callable flow)
    if (effectiveRequireAuthDeletion) {
      currentPhase = "AUTH_DELETED";
      await renewDeletionLease(
        db,
        cleanUid,
        leaseOwner,
        leaseEpoch,
        getNowMs(),
        leaseDurationMs,
        "AUTH_DELETED"
      );
      if (steps.authDeletion !== "completed" || !authDeleted) {
        await options.beforeStepHook?.("before_auth_delete", {
          phase: "AUTH_DELETED",
          leaseEpoch
        });
        const authClient = options.authClient ?? admin.auth();
        try {
          await authClient.revokeRefreshTokens(cleanUid);
        } catch (authErr) {
          if (!isAuthUserNotFoundError(authErr)) {
            throw authErr;
          }
        }
        try {
          await authClient.deleteUser(cleanUid);
        } catch (authErr) {
          if (!isAuthUserNotFoundError(authErr)) {
            throw authErr;
          }
        }
        authDeleted = true;
        steps.authDeletion = "completed";
        await writeJobFenced(
          db,
          cleanUid,
          leaseOwner,
          leaseEpoch,
          {
            phase: "AUTH_DELETED",
            authDeleted: true,
            steps: { authDeletion: "completed" }
          },
          getNowMs()
        );
      }
    }

    // Phase 6: COMPLETED — Mark job completed (fenced) and freeze tombstone permanently until TTL expiry
    currentPhase = "COMPLETED";
    const completedMs = getNowMs();
    const completedTs = admin.firestore.Timestamp.fromMillis(completedMs);
    await writeJobFenced(
      db,
      cleanUid,
      leaseOwner,
      leaseEpoch,
      {
        uid: cleanUid,
        jobId,
        status: "completed",
        phase: "COMPLETED",
        leaseOwner: null,
        leaseExpiresAtMs: 0,
        steps,
        discoveredFamilies,
        verifiedClean: true,
        authDeleted,
        deletedCount,
        completedAt: completedTs,
        completedAtMs: completedMs,
        expiresAtMs: completedMs + retentionTtlMs
      },
      completedMs,
      {
        tombstoneRef,
        data: {
          uid: cleanUid,
          status: "deleted",
          jobId,
          completedAtMs: completedMs,
          updatedAtMs: completedMs,
          expiresAtMs: completedMs + retentionTtlMs
        }
      }
    );

    return {
      ok: true,
      status: "completed",
      phase: "COMPLETED",
      deletedCount,
      verifiedClean: true,
      authDeleted,
      jobId,
      leaseEpoch
    };
  } catch (err) {
    // CRITICAL FENCING INVARIANT: A stale worker whose leaseEpoch was superseded MUST abort
    // immediately WITHOUT modifying `account_deletion_jobs/{uid}` or `account_deletion_tombstones/{uid}`!
    if (isStaleLeaseError(err)) {
      throw err;
    }

    const safeErrorCode = extractSafeErrorCode(err);
    const errMs = getNowMs();
    const nothingDeletedYet =
      steps.families !== "completed" &&
      steps.serverCollections !== "completed" &&
      steps.userSubtree !== "completed";

    if (
      safeErrorCode === "FAMILY_OWNER_TRANSFER_REQUIRED" &&
      nothingDeletedYet &&
      !leaseOutcome.tombstoneAlreadyDeleted
    ) {
      // Unfreeze account cleanly when deletion aborted BEFORE any data was deleted!
      await Promise.allSettled([
        tombstoneRef.delete(),
        writeJobFenced(
          db,
          cleanUid,
          leaseOwner,
          leaseEpoch,
          {
            uid: cleanUid,
            jobId,
            status: "failed",
            phase: "BLOCKED_PRECONDITION",
            lastFailedPhase: currentPhase,
            leaseOwner: null,
            leaseExpiresAtMs: 0,
            steps,
            verifiedClean: false,
            authDeleted,
            lastError: safeErrorCode,
            expiresAtMs: errMs + retentionTtlMs
          },
          errMs
        )
      ]);
    } else {
      await db
        .runTransaction(async (tx) => {
          const snap = await tx.get(jobRef);
          if (!snap.exists) return;
          const d = snap.data() ?? {};
          const currentEpoch = typeof d.leaseEpoch === "number" ? d.leaseEpoch : 0;
          if (d.leaseOwner !== leaseOwner || currentEpoch !== leaseEpoch) {
            return;
          }
          const prevAttempts = typeof d.attemptCount === "number" ? d.attemptCount : 0;
          const nextAttempts = prevAttempts + 1;
          const errorPhase: AccountDeletionPhase =
            nextAttempts >= MAX_DELETION_RECOVERY_ATTEMPTS ? "NEEDS_OPERATOR" : "RETRYABLE";
          tx.set(
            jobRef,
            {
              uid: cleanUid,
              jobId,
              status: "failed",
              phase: errorPhase,
              lastFailedPhase: currentPhase,
              attemptCount: nextAttempts,
              leaseOwner: null,
              leaseExpiresAtMs: 0,
              steps,
              ...(discoveredFamilies.length > 0 ? { discoveredFamilies } : {}),
              verifiedClean: false,
              authDeleted,
              lastError: safeErrorCode,
              updatedAt: admin.firestore.Timestamp.fromMillis(errMs),
              updatedAtMs: errMs,
              expiresAtMs: errMs + retentionTtlMs
            },
            { merge: true }
          );
        })
        .catch(() => undefined);
    }

    if (err instanceof HttpsError) {
      throw err;
    }
    throw new HttpsError(
      "internal",
      "Không thể hoàn tất quy trình xóa tài khoản trên máy chủ. Vui lòng thử lại."
    );
  }
}

export interface DeleteAccountCallableInput {
  readonly db: admin.firestore.Firestore;
  readonly authClient: AccountDeletionAuthClient;
  readonly auth: {
    readonly uid?: string;
    readonly token?: {
      readonly auth_time?: unknown;
      readonly [key: string]: unknown;
    };
  } | null | undefined;
  readonly data: unknown;
  readonly nowMs?: number;
}

/**
 * Full callable handler logic for `deleteUserAccountData` (testable with injected clocks & Auth client).
 */
export async function handleDeleteUserAccountDataCallable(
  params: DeleteAccountCallableInput
): Promise<DeleteAccountResult> {
  const uid = params.auth?.uid;
  if (!uid) {
    throw new HttpsError("unauthenticated", "Vui lòng đăng nhập để xóa dữ liệu tài khoản.");
  }

  const nowMs = params.nowMs ?? Date.now();
  await assertPerUidRateLimit(params.db, uid, "deleteUserAccountData", 5, 60_000, nowMs);

  const payload = assertAllowedKeys(params.data, ["userId"]);
  const requestedUid = assertBoundedString(payload.userId, "userId", { maxLength: 128 });
  if (requestedUid && requestedUid !== uid) {
    throw new HttpsError("permission-denied", "Không thể xóa dữ liệu của tài khoản khác.");
  }

  assertRecentAuthTime(params.auth?.token?.auth_time, Math.floor(nowMs / 1000));

  return runAccountDeletion(params.db, uid, {
    requireAuthDeletion: true,
    authClient: params.authClient,
    initialPhase: "AUTHORIZED",
    nowMs
  });
}

const RESUMABLE_IN_PROGRESS_PHASES = new Set<string>([
  "REQUESTED",
  "AUTHORIZED",
  "FROZEN",
  "DISCOVERED",
  "PURGING_SHARED_REFERENCES",
  "PURGING_PRIVATE_DATA",
  "VERIFYING",
  "AUTH_DELETED",
  "RETRYABLE"
]);

/**
 * Scheduled recovery & PII minimization sweeper (X05.04):
 * 1. Resumes stalled `account_deletion_jobs` stuck in `in_progress` (any interrupted phase:
 *    `DISCOVERED`, `PURGING_SHARED_REFERENCES`, `PURGING_PRIVATE_DATA`, `VERIFYING`, `AUTH_DELETED`)
 *    past `leaseExpiresAtMs`, plus `RETRYABLE` / `failed` jobs.
 * 2. Purges ONLY terminal expired `completed` / `BLOCKED_PRECONDITION` jobs and `deleted` tombstones
 *    past `expiresAtMs`, strictly bounded to `<= MAX_RETENTION_CLEANUP_BATCH_SIZE` (`400`) per batch.
 * 3. Tracks dead-lettered `NEEDS_OPERATOR` jobs without deleting them, supports resumable checkpointing,
 *    and emits a redacted zero-PII structured telemetry event (`X15.01`).
 */
export async function recoverStaleAccountDeletionJobs(params: {
  readonly db: admin.firestore.Firestore;
  readonly authClient: AccountDeletionAuthClient;
  readonly nowMs?: number;
  readonly batchLimit?: number;
  readonly correlationId?: string;
  readonly checkpoint?: Partial<RetentionCleanupCheckpoint>;
  readonly persistCheckpoint?: boolean;
}): Promise<RecoverStaleDeletionsResult> {
  const sweepWallStartMs = Date.now();
  const { db, authClient, nowMs = Date.now(), batchLimit = 25 } = params;
  const effectiveBatchLimit =
    typeof batchLimit === "number" && Number.isFinite(batchLimit)
      ? Math.max(1, Math.min(Math.floor(batchLimit), MAX_RETENTION_CLEANUP_BATCH_SIZE))
      : 25;
  const correlationId =
    typeof params.correlationId === "string" && params.correlationId.trim().length > 0
      ? params.correlationId.trim().slice(0, 128)
      : `ret_${crypto.randomUUID()}`;

  let checkedJobs = 0;
  let resumedJobs = 0;
  let failedResumes = 0;
  let purgedExpiredJobs = 0;
  let purgedExpiredTombstones = 0;
  let maxPurgedJobExpiresAtMs: number | null = params.checkpoint?.lastJobExpiresAtMs ?? null;
  let maxPurgedTombstoneExpiresAtMs: number | null =
    params.checkpoint?.lastTombstoneExpiresAtMs ?? null;
  const handledJobIds = new Set<string>();
  const deadLetterRefHashes = new Set<string>();

  const inProgressSnap = await db
    .collection("account_deletion_jobs")
    .where("status", "==", "in_progress")
    .limit(effectiveBatchLimit)
    .get();

  for (const jobDoc of inProgressSnap.docs) {
    if (handledJobIds.has(jobDoc.id)) continue;
    handledJobIds.add(jobDoc.id);
    checkedJobs += 1;
    const d = jobDoc.data() ?? {};
    const phase = typeof d.phase === "string" ? d.phase : "";
    if (phase === "NEEDS_OPERATOR") {
      deadLetterRefHashes.add(hashTelemetryActor(jobDoc.id));
      continue;
    }
    const leaseExpiresAtMs = typeof d.leaseExpiresAtMs === "number" ? d.leaseExpiresAtMs : 0;
    if (leaseExpiresAtMs > nowMs) {
      continue;
    }
    if (phase === "BLOCKED_PRECONDITION") {
      continue;
    }
    try {
      await runAccountDeletion(db, jobDoc.id, {
        requireAuthDeletion: d.requireAuthDeletion === true,
        authClient,
        nowMs
      });
      resumedJobs += 1;
    } catch {
      failedResumes += 1;
    }
  }

  // Resume transient failures across ANY interrupted phase (`RETRYABLE`, `DISCOVERED`, `PURGING_*`, `VERIFYING`, `AUTH_DELETED`)
  const failedSnap = await db
    .collection("account_deletion_jobs")
    .where("status", "==", "failed")
    .limit(effectiveBatchLimit)
    .get();

  const retryableSnap = await db
    .collection("account_deletion_jobs")
    .where("phase", "==", "RETRYABLE")
    .limit(effectiveBatchLimit)
    .get();

  for (const jobDoc of [...failedSnap.docs, ...retryableSnap.docs]) {
    if (handledJobIds.has(jobDoc.id)) continue;
    const d = jobDoc.data() ?? {};
    const lastError = typeof d.lastError === "string" ? d.lastError : "";
    const phase = typeof d.phase === "string" ? d.phase : "";
    const attemptCount = typeof d.attemptCount === "number" ? d.attemptCount : 0;
    if (phase === "NEEDS_OPERATOR" || attemptCount >= MAX_DELETION_RECOVERY_ATTEMPTS) {
      deadLetterRefHashes.add(hashTelemetryActor(jobDoc.id));
      continue;
    }
    if (
      phase === "BLOCKED_PRECONDITION" ||
      phase === "COMPLETED" ||
      lastError === "FAMILY_OWNER_TRANSFER_REQUIRED"
    ) {
      continue;
    }
    if (phase && !RESUMABLE_IN_PROGRESS_PHASES.has(phase)) {
      continue;
    }
    const leaseExpiresAtMs = typeof d.leaseExpiresAtMs === "number" ? d.leaseExpiresAtMs : 0;
    if (d.status === "in_progress" && leaseExpiresAtMs > nowMs) {
      continue;
    }
    handledJobIds.add(jobDoc.id);
    checkedJobs += 1;
    try {
      await runAccountDeletion(db, jobDoc.id, {
        requireAuthDeletion: d.requireAuthDeletion === true,
        authClient,
        nowMs
      });
      resumedJobs += 1;
    } catch {
      failedResumes += 1;
    }
  }

  // Surface any dead-lettered `NEEDS_OPERATOR` jobs in redacted audit telemetry (never auto-purged)
  const deadLetterSnap = await db
    .collection("account_deletion_jobs")
    .where("phase", "==", "NEEDS_OPERATOR")
    .limit(effectiveBatchLimit)
    .get();
  for (const doc of deadLetterSnap.docs) {
    deadLetterRefHashes.add(hashTelemetryActor(doc.id));
  }

  // Purge ONLY terminal expired `completed` / `BLOCKED_PRECONDITION` jobs (NEVER active/retryable/dead-letter jobs!)
  const expiredJobsSnap = await db
    .collection("account_deletion_jobs")
    .where("expiresAtMs", "<=", nowMs)
    .limit(effectiveBatchLimit)
    .get();

  if (!expiredJobsSnap.empty) {
    const batch = db.batch();
    let count = 0;
    for (const doc of expiredJobsSnap.docs) {
      if (count >= effectiveBatchLimit) break;
      const d = doc.data() ?? {};
      const expiresAtMs =
        typeof d.expiresAtMs === "number" && Number.isFinite(d.expiresAtMs) ? d.expiresAtMs : null;
      if (expiresAtMs === null || expiresAtMs > nowMs) {
        continue;
      }
      // Scope guard: only purge records cleanly bound to this single UID doc id
      if (!doc.id.trim() || (typeof d.uid === "string" && d.uid.trim() !== doc.id)) {
        continue;
      }
      if (d.phase === "NEEDS_OPERATOR") {
        deadLetterRefHashes.add(hashTelemetryActor(doc.id));
        continue;
      }
      const isCompletedClean = d.status === "completed" && d.verifiedClean === true;
      const isBlockedPrecondition =
        d.status === "failed" &&
        (d.phase === "BLOCKED_PRECONDITION" || d.lastError === "FAMILY_OWNER_TRANSFER_REQUIRED");
      if (isCompletedClean || isBlockedPrecondition) {
        batch.delete(doc.ref);
        count += 1;
        if (maxPurgedJobExpiresAtMs === null || expiresAtMs > maxPurgedJobExpiresAtMs) {
          maxPurgedJobExpiresAtMs = expiresAtMs;
        }
      }
    }
    if (count > 0) {
      await batch.commit();
      purgedExpiredJobs += count;
    }
  }

  const expiredTombstonesSnap = await db
    .collection("account_deletion_tombstones")
    .where("expiresAtMs", "<=", nowMs)
    .limit(effectiveBatchLimit)
    .get();

  if (!expiredTombstonesSnap.empty) {
    const batch = db.batch();
    let count = 0;
    for (const doc of expiredTombstonesSnap.docs) {
      if (count >= effectiveBatchLimit) break;
      const d = doc.data() ?? {};
      const expiresAtMs =
        typeof d.expiresAtMs === "number" && Number.isFinite(d.expiresAtMs) ? d.expiresAtMs : null;
      if (expiresAtMs === null || expiresAtMs > nowMs) {
        continue;
      }
      if (!doc.id.trim() || (typeof d.uid === "string" && d.uid.trim() !== doc.id)) {
        continue;
      }
      if (d.status === "deleted") {
        batch.delete(doc.ref);
        count += 1;
        if (
          maxPurgedTombstoneExpiresAtMs === null ||
          expiresAtMs > maxPurgedTombstoneExpiresAtMs
        ) {
          maxPurgedTombstoneExpiresAtMs = expiresAtMs;
        }
      }
    }
    if (count > 0) {
      await batch.commit();
      purgedExpiredTombstones += count;
    }
  }

  const sortedDeadLetters = Array.from(deadLetterRefHashes).sort();
  const deadLetterJobs = sortedDeadLetters.length;
  const hasMore =
    (purgedExpiredJobs > 0 && expiredJobsSnap.size >= effectiveBatchLimit) ||
    (purgedExpiredTombstones > 0 && expiredTombstonesSnap.size >= effectiveBatchLimit) ||
    (resumedJobs > 0 && inProgressSnap.size >= effectiveBatchLimit);

  const nextCheckpoint: RetentionCleanupCheckpoint = {
    lastRunAtMs: nowMs,
    correlationId,
    lastJobExpiresAtMs: maxPurgedJobExpiresAtMs,
    lastTombstoneExpiresAtMs: maxPurgedTombstoneExpiresAtMs,
    totalPurgedJobs: (params.checkpoint?.totalPurgedJobs ?? 0) + purgedExpiredJobs,
    totalPurgedTombstones: (params.checkpoint?.totalPurgedTombstones ?? 0) + purgedExpiredTombstones,
    deadLetterJobs,
    hasMore
  };

  if (params.persistCheckpoint) {
    await db
      .collection("system_retention_checkpoints")
      .doc("account_deletion")
      .set(nextCheckpoint, { merge: true });
  }

  const telemetryStatus =
    failedResumes > 0
      ? "partial_failure"
      : deadLetterJobs > 0
        ? "completed_with_dead_letters"
        : "completed";
  const telemetry = buildRedactedTelemetryEvent({
    correlationId,
    eventCode: "ACCOUNT_DELETION_RETENTION_SWEEP",
    status: telemetryStatus,
    stage: "cleanup",
    latencyMs: Math.max(0, Date.now() - sweepWallStartMs),
    retryCount: failedResumes,
    timestampMs: nowMs,
    metadata: {
      checkedJobs,
      resumedJobs,
      failedResumes,
      deadLetterJobs,
      deadLetterRefHashes: sortedDeadLetters.slice(0, 25),
      purgedExpiredJobs,
      purgedExpiredTombstones,
      batchLimitApplied: effectiveBatchLimit,
      hasMore
    }
  });

  return {
    checkedJobs,
    resumedJobs,
    failedResumes,
    deadLetterJobs,
    deadLetterRefHashes: sortedDeadLetters,
    purgedExpiredJobs,
    purgedExpiredTombstones,
    batchLimitApplied: effectiveBatchLimit,
    hasMore,
    checkpoint: nextCheckpoint,
    telemetry
  };
}
