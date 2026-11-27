import * as assert from "node:assert/strict";
import { describe, it } from "node:test";
import * as admin from "firebase-admin";
import { HttpsError } from "firebase-functions/v2/https";
import {
  AccountDeletionAuthClient,
  MAX_RETENTION_CLEANUP_BATCH_SIZE,
  purgeServerCollectionsForOwner,
  recoverStaleAccountDeletionJobs,
  runAccountDeletion,
  validateScopedUid
} from "../accountDeletion";
import {
  assertAllowedMimeType,
  assertBoundedPayloadSize,
  assertSafeContentInput,
  buildRedactedTelemetryEvent,
  hashTelemetryActor,
  isPrivateOrReservedIp,
  requireServerSecret,
  validateHttpsAllowlistedUrl
} from "../requestGuards";

function cloneRecord<T>(val: T): T {
  if (val === null || val === undefined) return val;
  if (Array.isArray(val)) return val.map((item) => cloneRecord(item)) as unknown as T;
  if (typeof val === "object") {
    const out: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(val as Record<string, unknown>)) {
      out[k] = cloneRecord(v);
    }
    return out as T;
  }
  return val;
}

interface Filter {
  readonly field: string;
  readonly op: string;
  readonly value: unknown;
}

class RetentionMockFirestore {
  public readonly docs = new Map<string, Record<string, unknown>>();

  collection(colPath: string): RetentionMockCollection {
    return new RetentionMockCollection(this, colPath);
  }

  doc(docPath: string): RetentionMockDocRef {
    return new RetentionMockDocRef(this, docPath);
  }

  batch(): RetentionMockBatch {
    return new RetentionMockBatch(this);
  }

  async recursiveDelete(docRef: { path: string }): Promise<void> {
    const prefix = `${docRef.path}/`;
    this.docs.delete(docRef.path);
    for (const key of Array.from(this.docs.keys())) {
      if (key.startsWith(prefix)) {
        this.docs.delete(key);
      }
    }
  }

  async runTransaction<T>(fn: (tx: RetentionMockTx) => Promise<T>): Promise<T> {
    const tx = new RetentionMockTx(this);
    const res = await fn(tx);
    tx.commit();
    return res;
  }

  queryDocs(
    colPath: string,
    filters: readonly Filter[],
    limitCount?: number
  ): Array<{ id: string; path: string; data: Record<string, unknown> }> {
    const prefix = `${colPath}/`;
    const matched: Array<{ id: string; path: string; data: Record<string, unknown> }> = [];
    for (const [path, data] of this.docs.entries()) {
      if (!path.startsWith(prefix)) continue;
      const rest = path.slice(prefix.length);
      if (rest.includes("/")) continue;
      const ok = filters.every((f) => {
        const val = data[f.field];
        if (f.op === "==") return val === f.value;
        if (f.op === "<=") return typeof val === "number" && typeof f.value === "number" && val <= f.value;
        if (f.op === "array-contains") return Array.isArray(val) && val.includes(f.value);
        return false;
      });
      if (ok) {
        matched.push({ id: rest, path, data: cloneRecord(data) });
      }
    }
    return limitCount !== undefined ? matched.slice(0, limitCount) : matched;
  }

  asFirestore(): admin.firestore.Firestore {
    return this as unknown as admin.firestore.Firestore;
  }
}

class RetentionMockSnapshot {
  constructor(
    public readonly id: string,
    public readonly ref: RetentionMockDocRef,
    private readonly raw: Record<string, unknown> | undefined
  ) {}

  get exists(): boolean {
    return this.raw !== undefined;
  }

  data(): Record<string, unknown> | undefined {
    return this.raw ? cloneRecord(this.raw) : undefined;
  }
}

class RetentionMockDocRef {
  constructor(
    private readonly db: RetentionMockFirestore,
    public readonly path: string
  ) {}

  get id(): string {
    const parts = this.path.split("/");
    return parts[parts.length - 1];
  }

  collection(subCol: string): RetentionMockCollection {
    return new RetentionMockCollection(this.db, `${this.path}/${subCol}`);
  }

  async listCollections(): Promise<RetentionMockCollection[]> {
    const prefix = `${this.path}/`;
    const subCols = new Set<string>();
    for (const key of this.db.docs.keys()) {
      if (!key.startsWith(prefix)) continue;
      const rest = key.slice(prefix.length);
      const slash = rest.indexOf("/");
      if (slash > 0) subCols.add(rest.slice(0, slash));
    }
    return Array.from(subCols).map((name) => this.collection(name));
  }

  async get(): Promise<RetentionMockSnapshot> {
    return new RetentionMockSnapshot(this.id, this, this.db.docs.get(this.path));
  }

  async set(data: Record<string, unknown>, opts?: { merge?: boolean }): Promise<void> {
    const prev = this.db.docs.get(this.path);
    if (opts?.merge && prev) {
      this.db.docs.set(this.path, { ...cloneRecord(prev), ...cloneRecord(data) });
    } else {
      this.db.docs.set(this.path, cloneRecord(data));
    }
  }

  async delete(): Promise<void> {
    this.db.docs.delete(this.path);
  }
}

class RetentionMockQuery {
  constructor(
    protected readonly db: RetentionMockFirestore,
    protected readonly colPath: string,
    protected readonly filters: readonly Filter[] = [],
    protected readonly limitCount?: number
  ) {}

  where(field: string, op: string, value: unknown): RetentionMockQuery {
    return new RetentionMockQuery(this.db, this.colPath, [...this.filters, { field, op, value }], this.limitCount);
  }

  limit(n: number): RetentionMockQuery {
    return new RetentionMockQuery(this.db, this.colPath, this.filters, n);
  }

  async get(): Promise<{ empty: boolean; size: number; docs: RetentionMockSnapshot[] }> {
    const rows = this.db.queryDocs(this.colPath, this.filters, this.limitCount);
    const docs = rows.map((r) => new RetentionMockSnapshot(r.id, new RetentionMockDocRef(this.db, r.path), r.data));
    return {
      empty: docs.length === 0,
      size: docs.length,
      docs
    };
  }
}

class RetentionMockCollection extends RetentionMockQuery {
  constructor(db: RetentionMockFirestore, colPath: string) {
    super(db, colPath);
  }

  doc(id: string): RetentionMockDocRef {
    return new RetentionMockDocRef(this.db, `${this.colPath}/${id}`);
  }
}

class RetentionMockBatch {
  private readonly ops: Array<() => void> = [];
  constructor(private readonly db: RetentionMockFirestore) {}

  delete(ref: RetentionMockDocRef): void {
    this.ops.push(() => {
      this.db.docs.delete(ref.path);
    });
  }

  async commit(): Promise<void> {
    for (const op of this.ops) op();
  }
}

class RetentionMockTx {
  private readonly writes: Array<() => void> = [];
  constructor(private readonly db: RetentionMockFirestore) {}

  async get(target: RetentionMockDocRef | RetentionMockQuery): Promise<unknown> {
    return target.get();
  }

  set(ref: RetentionMockDocRef, data: Record<string, unknown>, opts?: { merge?: boolean }): void {
    this.writes.push(() => {
      const prev = this.db.docs.get(ref.path);
      if (opts?.merge && prev) {
        this.db.docs.set(ref.path, { ...cloneRecord(prev), ...cloneRecord(data) });
      } else {
        this.db.docs.set(ref.path, cloneRecord(data));
      }
    });
  }

  delete(ref: RetentionMockDocRef): void {
    this.writes.push(() => {
      this.db.docs.delete(ref.path);
    });
  }

  commit(): void {
    for (const w of this.writes) w();
  }
}

class NoopAuthClient implements AccountDeletionAuthClient {
  public readonly deletedUids: string[] = [];
  async revokeRefreshTokens(_uid: string): Promise<void> {}
  async deleteUser(uid: string): Promise<void> {
    this.deletedUids.push(uid);
  }
}

describe("X02.05 / X02.06 / X05.04 / X15.01 — Backend Env Security, Boundary Guards, Telemetry & Retention", () => {
  it("X02.05: requireServerSecret fails closed on missing, short, or placeholder secrets without echoing secret values", () => {
    assert.throws(
      () => requireServerSecret("SEPAY_WEBHOOK_SECRET", undefined),
      (err: unknown) =>
        err instanceof HttpsError &&
        err.code === "failed-precondition" &&
        err.message.includes("SEPAY_WEBHOOK_SECRET")
    );
    assert.throws(
      () => requireServerSecret("SEPAY_WEBHOOK_SECRET", "   "),
      (err: unknown) => err instanceof HttpsError && err.code === "failed-precondition"
    );

    const shortRaw = "tiny_secret_99";
    assert.throws(
      () => requireServerSecret("SEPAY_WEBHOOK_SECRET", shortRaw),
      (err: unknown) =>
        err instanceof HttpsError &&
        err.code === "failed-precondition" &&
        !err.message.includes(shortRaw)
    );

    const placeholderRaw = "CHANGE_ME_PRODUCTION_WEBHOOK_KEY";
    assert.throws(
      () => requireServerSecret("SEPAY_WEBHOOK_SECRET", placeholderRaw),
      (err: unknown) =>
        err instanceof HttpsError &&
        err.code === "failed-precondition" &&
        !err.message.includes(placeholderRaw)
    );

    const validSecret = "sk_live_lifeos_webhook_2026_verified_secret";
    assert.equal(requireServerSecret("SEPAY_WEBHOOK_SECRET", `  ${validSecret}  `), validSecret);
  });

  it("X02.06: validateHttpsAllowlistedUrl blocks HTTP, SSRF private/metadata IPs, userinfo, non-443 ports & untrusted hosts", () => {
    const allowed = ["my.sepay.vn", "*.googleapis.com"];

    // Legitimate allowlisted HTTPS endpoints pass
    assert.equal(
      validateHttpsAllowlistedUrl("https://my.sepay.vn/userapi/transactions/list?limit=100", allowed),
      "https://my.sepay.vn/userapi/transactions/list?limit=100"
    );
    assert.equal(
      validateHttpsAllowlistedUrl("https://generativelanguage.googleapis.com/v1beta/models", allowed),
      "https://generativelanguage.googleapis.com/v1beta/models"
    );

    // Reject HTTP, javascript, file schemes
    for (const badScheme of [
      "http://my.sepay.vn/userapi/transactions/list",
      "ftp://my.sepay.vn/file",
      "javascript:alert(1)",
      "file:///etc/passwd"
    ]) {
      assert.throws(
        () => validateHttpsAllowlistedUrl(badScheme, allowed),
        (err: unknown) => err instanceof HttpsError
      );
    }

    // Reject SSRF targets (loopback, AWS/GCP metadata, RFC1918 10.x / 172.16.x / 192.168.x, CGNAT, IPv6 & obfuscated IPs)
    const ssrfTargets = [
      "https://127.0.0.1/admin",
      "https://169.254.169.254/latest/meta-data/",
      "https://10.0.0.1/internal",
      "https://192.168.1.1/router",
      "https://172.16.5.4/metrics",
      "https://100.64.0.1/cgnat",
      "https://0.0.0.0/",
      "https://[::1]/",
      "https://[fe80::1]/",
      "https://[fc00::1]/",
      "https://[::ffff:127.0.0.1]/",
      "https://[::ffff:169.254.169.254]/",
      "https://2130706433/",
      "https://0x7f000001/",
      "https://localhost/health",
      "https://metadata.google.internal/computeMetadata/v1/"
    ];
    for (const target of ssrfTargets) {
      assert.throws(
        () => validateHttpsAllowlistedUrl(target, [...allowed, "127.0.0.1", "169.254.169.254", "localhost"]),
        (err: unknown) => err instanceof HttpsError,
        `Expected SSRF rejection for ${target}`
      );
    }
    assert.equal(isPrivateOrReservedIp("169.254.169.254"), true);
    assert.equal(isPrivateOrReservedIp("10.20.30.40"), true);
    assert.equal(isPrivateOrReservedIp("192.168.0.10"), true);
    assert.equal(isPrivateOrReservedIp("8.8.8.8"), false);

    // Reject userinfo, non-443 port, suffix spoofing, bare wildcard root, control chars & oversized URLs
    for (const malformed of [
      "https://user:pass@my.sepay.vn/api",
      "https://my.sepay.vn:8443/api",
      "https://my.sepay.vn.attacker.com/api",
      "https://evilgoogleapis.com/v1",
      "https://googleapis.com/v1",
      "https://my.sepay.vn/\r\nx-injected: 1",
      `https://my.sepay.vn/${"a".repeat(2100)}`
    ]) {
      assert.throws(
        () => validateHttpsAllowlistedUrl(malformed, allowed),
        (err: unknown) => err instanceof HttpsError,
        `Expected rejection for ${malformed.slice(0, 80)}`
      );
    }
  });

  it("X02.06: Payload size & MIME/content guards reject oversized payloads and unsafe MIME types", () => {
    const valid = assertSafeContentInput({
      contentType: "application/json; charset=utf-8",
      payload: JSON.stringify({ event: "ping", count: 2 }),
      allowedMimeTypes: ["application/json"],
      maxBytes: 64 * 1024
    });
    assert.equal(valid.mimeType, "application/json");
    assert.ok(valid.byteLength > 0);

    // Oversized payload (> 64KB) rejected
    const oversized = "x".repeat(64 * 1024 + 1);
    assert.throws(
      () => assertBoundedPayloadSize(oversized, 64 * 1024),
      (err: unknown) => err instanceof HttpsError && err.message.includes("PAYLOAD_TOO_LARGE")
    );

    // Unsafe MIME types & CRLF header injection rejected
    for (const badMime of ["text/html", "image/svg+xml", "application/javascript", "application/json\r\nX-Evil: 1"]) {
      assert.throws(
        () => assertAllowedMimeType(badMime, ["application/json"]),
        (err: unknown) => err instanceof HttpsError
      );
    }
  });

  it("X15.01: buildRedactedTelemetryEvent preserves correlationId & stage while scrubbing all PII/secret/financial fields", () => {
    const rawActorId = "uid_nguyen_van_minh_0912345678";
    const event = buildRedactedTelemetryEvent({
      correlationId: "corr_webhook_20261127_001",
      eventCode: "SEPAY_INBOX_COMMITTED",
      status: "committed",
      stage: "committed",
      latencyMs: 42.7,
      retryCount: 1,
      environment: "staging",
      serviceVersion: "3.27.4",
      actorId: rawActorId,
      timestampMs: 1_764_240_000_000,
      metadata: {
        connectionHash: "conn_abc123",
        amount: 2_500_000,
        amountMinor: 2_500_000,
        otp: "123456",
        token: "tok_secret_value_xyz",
        secret: "sec_webhook_top_secret",
        email: "minh.nguyen@example.com",
        phone: "0912345678",
        rawBody: "{\"transferAmount\":2500000}",
        bankAccount: "1017588888999",
        password: "SuperSecretPassword!",
        authorization: "Bearer sk_live_abc123456789",
        nested: {
          amountMinor: 999_000,
          sepayApiToken: "sepay_raw_token_999",
          noteWithPii: "Email minh.nguyen@example.com phone 0912345678 Bearer secretTokenValue99\r\nFAKE_LOG",
          safeCount: 5
        }
      }
    });

    assert.equal(event.correlationId, "corr_webhook_20261127_001");
    assert.equal(event.eventCode, "SEPAY_INBOX_COMMITTED");
    assert.equal(event.status, "committed");
    assert.equal(event.stage, "committed");
    assert.equal(event.latencyMs, 43);
    assert.equal(event.retryCount, 1);
    assert.equal(event.environment, "staging");
    assert.equal(event.serviceVersion, "3.27.4");
    assert.equal(event.actorHash, hashTelemetryActor(rawActorId));
    assert.match(event.actorHash, /^[0-9a-f]{16}$/);

    const serialized = JSON.stringify(event);
    const forbiddenLiterals = [
      rawActorId,
      "2500000",
      "999000",
      "123456",
      "tok_secret_value_xyz",
      "sec_webhook_top_secret",
      "minh.nguyen@example.com",
      "0912345678",
      "1017588888999",
      "SuperSecretPassword!",
      "sk_live_abc123456789",
      "sepay_raw_token_999",
      "secretTokenValue99"
    ];
    for (const secretLiteral of forbiddenLiterals) {
      assert.equal(serialized.includes(secretLiteral), false, `Telemetry leaked forbidden literal: ${secretLiteral}`);
    }

    const forbiddenKeys = [
      "amount",
      "amountMinor",
      "otp",
      "token",
      "secret",
      "email",
      "phone",
      "rawBody",
      "bankAccount",
      "password",
      "authorization"
    ];
    for (const key of forbiddenKeys) {
      assert.equal(key in event.metadata, false, `Forbidden key persisted in metadata: ${key}`);
    }
    const nestedMeta = event.metadata.nested as Record<string, unknown>;
    assert.equal("amountMinor" in nestedMeta, false);
    assert.equal("sepayApiToken" in nestedMeta, false);
    assert.equal(nestedMeta.safeCount, 5);
    assert.equal((nestedMeta.noteWithPii as string).includes("\n"), false);

    // Generated correlationId when omitted
    const autoCorr = buildRedactedTelemetryEvent({
      eventCode: "QUEUE_ENQUEUED",
      status: "queued",
      stage: "queue"
    });
    assert.ok(autoCorr.correlationId.startsWith("corr_"));
    assert.equal(autoCorr.actorHash, "anonymous");
  });

  it("X05.04: Enforces UID scope boundaries, <=400 bounded batches, checkpoint resumption, TTL & dead-letter telemetry", async () => {
    // Reject unsafe/empty/traversal UIDs before touching Firestore
    for (const badUid of ["", "   ", "u1/wallets", "u1\\bad", "../other_user"]) {
      assert.throws(() => validateScopedUid(badUid), (err: unknown) => err instanceof HttpsError);
      await assert.rejects(
        () => purgeServerCollectionsForOwner(new RetentionMockFirestore().asFirestore(), badUid),
        (err: unknown) => err instanceof HttpsError
      );
    }

    const db = new RetentionMockFirestore();
    const fs = db.asFirestore();
    const t0 = Date.parse("2026-11-27T12:00:00Z");

    // Seed 450 expired deleted tombstones (> 400 max batch cap)
    for (let i = 0; i < 450; i++) {
      const uid = `u_expired_${i}`;
      await fs.collection("account_deletion_tombstones").doc(uid).set({
        uid,
        status: "deleted",
        expiresAtMs: t0 - 10_000 + i
      });
    }

    // Seed protected records that MUST NEVER be deleted by retention sweeper:
    // 1. Non-expired completed job & tombstone
    await fs.collection("account_deletion_jobs").doc("u_recent_done").set({
      uid: "u_recent_done",
      status: "completed",
      phase: "COMPLETED",
      verifiedClean: true,
      expiresAtMs: t0 + 86_400_000
    });
    await fs.collection("account_deletion_tombstones").doc("u_recent_done").set({
      uid: "u_recent_done",
      status: "deleted",
      expiresAtMs: t0 + 86_400_000
    });
    // 2. Active deleting tombstone even if clock passed
    await fs.collection("account_deletion_tombstones").doc("u_active_deleting").set({
      uid: "u_active_deleting",
      status: "deleting",
      expiresAtMs: t0 - 1000
    });
    // 3. Dead-letter NEEDS_OPERATOR job past TTL (must remain for operator & appear redacted in telemetry)
    const deadLetterUid = "u_dead_letter_minh@example.com";
    await fs.collection("account_deletion_jobs").doc(deadLetterUid).set({
      uid: deadLetterUid,
      status: "failed",
      phase: "NEEDS_OPERATOR",
      attemptCount: 10,
      lastError: "internal_error",
      expiresAtMs: t0 - 5000
    });
    // 4. Unrelated active user data that must remain untouched when deleting another user
    await fs.collection("users").doc("u_other_safe").set({ id: "u_other_safe", email: "safe@example.com" });
    await fs.collection("server_bank_connections").doc("conn_other_safe").set({
      id: "conn_other_safe",
      ownerId: "u_other_safe"
    });
    await fs.collection("users").doc("u_target_del").set({ id: "u_target_del" });
    await fs.collection("server_bank_connections").doc("conn_target_del").set({
      id: "conn_target_del",
      ownerId: "u_target_del"
    });

    await runAccountDeletion(fs, "u_target_del", {
      nowMs: t0,
      requireAuthDeletion: false
    });
    assert.equal((await fs.collection("users").doc("u_target_del").get()).exists, false);
    assert.equal((await fs.collection("server_bank_connections").doc("conn_target_del").get()).exists, false);
    assert.equal((await fs.collection("users").doc("u_other_safe").get()).exists, true);
    assert.equal((await fs.collection("server_bank_connections").doc("conn_other_safe").get()).exists, true);

    const auth = new NoopAuthClient();
    // Pass 1: request batchLimit=1000 -> clamped to 400 (`MAX_RETENTION_CLEANUP_BATCH_SIZE`)
    const sweep1 = await recoverStaleAccountDeletionJobs({
      db: fs,
      authClient: auth,
      nowMs: t0,
      batchLimit: 1000,
      correlationId: "corr_retention_pass_1",
      persistCheckpoint: true
    });
    assert.equal(sweep1.batchLimitApplied, MAX_RETENTION_CLEANUP_BATCH_SIZE);
    assert.equal(sweep1.purgedExpiredTombstones, 400);
    assert.equal(sweep1.hasMore, true);
    assert.equal(sweep1.deadLetterJobs, 1);
    assert.deepEqual(sweep1.deadLetterRefHashes, [hashTelemetryActor(deadLetterUid)]);
    assert.equal(sweep1.checkpoint.totalPurgedTombstones, 400);
    assert.equal(sweep1.telemetry.correlationId, "corr_retention_pass_1");
    assert.equal(sweep1.telemetry.stage, "cleanup");
    assert.equal(JSON.stringify(sweep1.telemetry).includes(deadLetterUid), false);

    // Pass 2: resume from checkpoint -> purges remaining 50 expired tombstones
    const sweep2 = await recoverStaleAccountDeletionJobs({
      db: fs,
      authClient: auth,
      nowMs: t0 + 1000,
      batchLimit: 1000,
      correlationId: "corr_retention_pass_2",
      checkpoint: sweep1.checkpoint,
      persistCheckpoint: true
    });
    assert.equal(sweep2.purgedExpiredTombstones, 50);
    assert.equal(sweep2.hasMore, false);
    assert.equal(sweep2.checkpoint.totalPurgedTombstones, 450);

    const checkpointDoc = await fs.collection("system_retention_checkpoints").doc("account_deletion").get();
    assert.equal(checkpointDoc.exists, true);
    assert.equal(checkpointDoc.data()?.totalPurgedTombstones, 450);
    assert.equal(checkpointDoc.data()?.hasMore, false);

    // Protected records still intact
    assert.equal((await fs.collection("account_deletion_jobs").doc("u_recent_done").get()).exists, true);
    assert.equal((await fs.collection("account_deletion_tombstones").doc("u_recent_done").get()).exists, true);
    assert.equal((await fs.collection("account_deletion_tombstones").doc("u_active_deleting").get()).exists, true);
    assert.equal((await fs.collection("account_deletion_jobs").doc(deadLetterUid).get()).exists, true);
  });
});
