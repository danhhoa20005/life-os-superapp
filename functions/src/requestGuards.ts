import * as crypto from "node:crypto";
import * as net from "node:net";
import * as admin from "firebase-admin";
import { HttpsError } from "firebase-functions/v2/https";
import { sha256Hex } from "./security";

export const DEFAULT_MAX_URL_LENGTH = 2048;
export const DEFAULT_MAX_PAYLOAD_BYTES = 64 * 1024; // 64 KB
export const DEFAULT_MIN_SECRET_LENGTH = 16;

const SECRET_PLACEHOLDER_PREFIXES = [
  "change_me",
  "replace_with",
  "your_",
  "your-",
  "placeholder",
  "changeme",
  "todo"
] as const;

const FORBIDDEN_HOSTNAMES = new Set([
  "localhost",
  "localhost.localdomain",
  "ip6-localhost",
  "ip6-loopback",
  "metadata.google.internal",
  "metadata"
]);

const FORBIDDEN_TELEMETRY_KEYS = new Set([
  "amount",
  "amountminor",
  "transferamount",
  "balance",
  "balanceminor",
  "balanceafterminor",
  "observedbalanceminor",
  "otp",
  "pin",
  "cvv",
  "cvc",
  "token",
  "apitoken",
  "accesstoken",
  "refreshtoken",
  "idtoken",
  "fcmtoken",
  "sepayapitoken",
  "secret",
  "webhooksecret",
  "secretkey",
  "privatekey",
  "apikey",
  "email",
  "phone",
  "phonenumber",
  "rawbody",
  "bankaccount",
  "accountnumber",
  "subaccount",
  "password",
  "passphrase",
  "authorization",
  "authheader",
  "credential",
  "uid",
  "userid",
  "ownerid"
]);

const FORBIDDEN_TELEMETRY_KEY_SUBSTRINGS = [
  "secret",
  "password",
  "passphrase",
  "token",
  "otp",
  "authorization",
  "bankaccount",
  "accountnumber",
  "rawbody",
  "amount",
  "email",
  "phone",
  "credential",
  "privatekey"
] as const;

/**
 * Controls Firebase App Check enforcement on Gen 2 Callable functions via env flag.
 */
export function enforceAppCheckFlag(): boolean {
  return process.env.LIFEOS_ENFORCE_APP_CHECK === "true";
}

/**
 * Validates that callable payload is a plain object containing only allowlisted keys.
 */
export function assertAllowedKeys(
  rawData: unknown,
  allowedKeys: readonly string[]
): Record<string, unknown> {
  if (rawData === undefined || rawData === null) {
    return {};
  }
  if (typeof rawData !== "object" || Array.isArray(rawData)) {
    throw new HttpsError(
      "invalid-argument",
      "Dữ liệu đầu vào phải là một đối tượng JSON hợp lệ."
    );
  }
  const rec = rawData as Record<string, unknown>;
  const allowedSet = new Set(allowedKeys);
  for (const key of Object.keys(rec)) {
    if (!allowedSet.has(key)) {
      throw new HttpsError(
        "invalid-argument",
        `Tham số đầu vào không được phép: ${key}.`
      );
    }
  }
  return rec;
}

export interface BoundedStringOptions {
  readonly required?: boolean;
  readonly minLength?: number;
  readonly maxLength?: number;
  readonly pattern?: RegExp;
}

/**
 * Enforces string type, length bounds, optional requirement and regex pattern.
 */
export function assertBoundedString(
  value: unknown,
  fieldName: string,
  options: BoundedStringOptions = {}
): string {
  const { required = false, minLength = 0, maxLength = 256, pattern } = options;

  if (value === undefined || value === null) {
    if (required) {
      throw new HttpsError("invalid-argument", `Thiếu trường bắt buộc: ${fieldName}.`);
    }
    return "";
  }

  if (typeof value !== "string") {
    throw new HttpsError("invalid-argument", `Trường ${fieldName} phải là chuỗi ký tự.`);
  }

  if (value.length > maxLength) {
    throw new HttpsError(
      "invalid-argument",
      `Trường ${fieldName} vượt quá độ dài tối đa (${maxLength} ký tự).`
    );
  }

  const trimmed = value.trim();
  if (required && trimmed.length === 0) {
    throw new HttpsError("invalid-argument", `Thiếu trường bắt buộc: ${fieldName}.`);
  }

  if (trimmed.length > 0 && trimmed.length < minLength) {
    throw new HttpsError(
      "invalid-argument",
      `Trường ${fieldName} phải có ít nhất ${minLength} ký tự.`
    );
  }

  if (pattern && trimmed.length > 0 && !pattern.test(trimmed)) {
    throw new HttpsError("invalid-argument", `Trường ${fieldName} không đúng định dạng.`);
  }

  return trimmed;
}

/**
 * Validates an optional boolean field.
 */
export function assertOptionalBoolean(
  value: unknown,
  fieldName: string,
  defaultValue = false
): boolean {
  if (value === undefined || value === null) {
    return defaultValue;
  }
  if (typeof value !== "boolean") {
    throw new HttpsError("invalid-argument", `Trường ${fieldName} phải là boolean.`);
  }
  return value;
}

function sanitizeRateLimitKeyPart(raw: string): string {
  return raw.replace(/[^A-Za-z0-9_.-]/g, "_").slice(0, 120);
}

/**
 * Transactional per-UID fixed-window rate limiter backed by `api_rate_limits/{endpoint}_{uid}`.
 */
export async function assertPerUidRateLimit(
  db: admin.firestore.Firestore,
  uid: string,
  endpoint: string,
  maxRequests: number,
  windowMs: number,
  nowMs: number = Date.now()
): Promise<void> {
  const cleanUid = uid.trim();
  const cleanEndpoint = endpoint.trim();
  if (!cleanUid || !cleanEndpoint || maxRequests <= 0 || windowMs <= 0) {
    throw new HttpsError("invalid-argument", "Tham số giới hạn tần suất không hợp lệ.");
  }

  const docId = `${sanitizeRateLimitKeyPart(cleanEndpoint)}_${sanitizeRateLimitKeyPart(cleanUid)}`;
  const ref = db.collection("api_rate_limits").doc(docId);

  await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) {
      tx.set(ref, {
        uid: cleanUid,
        endpoint: cleanEndpoint,
        windowStartMs: nowMs,
        count: 1,
        updatedAtMs: nowMs,
        expiresAtMs: nowMs + windowMs
      });
      return;
    }

    const data = snap.data() ?? {};
    const windowStartMs = typeof data.windowStartMs === "number" ? data.windowStartMs : 0;
    const count = typeof data.count === "number" ? data.count : 0;

    if (nowMs - windowStartMs >= windowMs) {
      tx.set(
        ref,
        {
          uid: cleanUid,
          endpoint: cleanEndpoint,
          windowStartMs: nowMs,
          count: 1,
          updatedAtMs: nowMs,
          expiresAtMs: nowMs + windowMs
        },
        { merge: true }
      );
      return;
    }

    if (count >= maxRequests) {
      throw new HttpsError(
        "resource-exhausted",
        "Bạn gửi quá nhiều yêu cầu liên tiếp. Vui lòng thử lại sau ít phút."
      );
    }

    tx.set(
      ref,
      {
        uid: cleanUid,
        endpoint: cleanEndpoint,
        windowStartMs,
        count: count + 1,
        updatedAtMs: nowMs,
        expiresAtMs: windowStartMs + windowMs
      },
      { merge: true }
    );
  });
}

/**
 * Executes upstream HTTP calls with a strict timeout via `AbortSignal.timeout`.
 * Never logs Authorization headers, API tokens, or raw financial payloads.
 */
export async function fetchWithTimeout(
  url: string,
  init: RequestInit = {},
  timeoutMs = 10_000
): Promise<Response> {
  const timeoutSignal = AbortSignal.timeout(timeoutMs);
  const signal = init.signal ? AbortSignal.any([init.signal, timeoutSignal]) : timeoutSignal;
  return fetch(url, { ...init, signal });
}

/**
 * Blocks server-side callable mutations when an account deletion tombstone exists for `uid`.
 */
export async function assertNotAccountDeletionFrozen(
  db: admin.firestore.Firestore,
  uid: string
): Promise<void> {
  const cleanUid = uid.trim();
  if (!cleanUid) return;
  const tombstoneSnap = await db.collection("account_deletion_tombstones").doc(cleanUid).get();
  if (tombstoneSnap.exists) {
    throw new HttpsError(
      "failed-precondition",
      "ACCOUNT_DELETION_IN_PROGRESS: Tài khoản đang trong quá trình xóa vĩnh viễn và đã bị khóa thao tác."
    );
  }
}

export interface RequireSecretOptions {
  readonly minLength?: number;
}

/**
 * X02.05: Fail-closed server secret resolver.
 * Throws `failed-precondition` when secret is missing, blank, placeholder, or shorter than `minLength`.
 * Never echoes the secret value in error messages or logs.
 */
export function requireServerSecret(
  name: string,
  envValue: string | undefined | null,
  options: RequireSecretOptions = {}
): string {
  const cleanName = typeof name === "string" && name.trim().length > 0 ? name.trim() : "SERVER_SECRET";
  const minLength =
    typeof options.minLength === "number" && Number.isFinite(options.minLength) && options.minLength > 0
      ? Math.floor(options.minLength)
      : DEFAULT_MIN_SECRET_LENGTH;

  if (typeof envValue !== "string") {
    throw new HttpsError(
      "failed-precondition",
      `MISSING_SERVER_SECRET: Thiếu cấu hình bí mật máy chủ (${cleanName}).`
    );
  }

  const trimmed = envValue.trim();
  const lower = trimmed.toLowerCase();
  const isPlaceholder =
    lower.length === 0 ||
    SECRET_PLACEHOLDER_PREFIXES.some((prefix) => lower.startsWith(prefix)) ||
    lower === "secret" ||
    lower === "test_secret" ||
    /^<[^>]+>$/.test(trimmed);

  if (isPlaceholder || trimmed.length < minLength) {
    throw new HttpsError(
      "failed-precondition",
      `INVALID_SERVER_SECRET: Bí mật máy chủ (${cleanName}) chưa được cấu hình hợp lệ.`
    );
  }

  return trimmed;
}

function isPrivateOrReservedIpv4Octets(a: number, b: number, c: number, d: number): boolean {
  if ([a, b, c, d].some((n) => !Number.isInteger(n) || n < 0 || n > 255)) {
    return true;
  }
  if (a === 0) return true; // 0.0.0.0/8 (current network)
  if (a === 10) return true; // 10.0.0.0/8 (RFC1918)
  if (a === 100 && b >= 64 && b <= 127) return true; // 100.64.0.0/10 (CGNAT)
  if (a === 127) return true; // 127.0.0.0/8 (loopback)
  if (a === 169 && b === 254) return true; // 169.254.0.0/16 (link-local & cloud metadata)
  if (a === 172 && b >= 16 && b <= 31) return true; // 172.16.0.0/12 (RFC1918)
  if (a === 192 && b === 0 && c === 0) return true; // 192.0.0.0/24
  if (a === 192 && b === 0 && c === 2) return true; // 192.0.2.0/24 (TEST-NET-1)
  if (a === 192 && b === 168) return true; // 192.168.0.0/16 (RFC1918)
  if (a === 198 && (b === 18 || b === 19)) return true; // 198.18.0.0/15 (benchmarking)
  if (a === 198 && b === 51 && c === 100) return true; // 198.51.100.0/24 (TEST-NET-2)
  if (a === 203 && b === 0 && c === 113) return true; // 203.0.113.0/24 (TEST-NET-3)
  if (a >= 224) return true; // 224.0.0.0/4 multicast + 240.0.0.0/4 reserved/broadcast
  return false;
}

/**
 * X02.06: Detects loopback, link-local, RFC1918, ULA, CGNAT, multicast, and cloud metadata IPs.
 */
export function isPrivateOrReservedIp(rawHost: string): boolean {
  const host = rawHost.trim().replace(/^\[/, "").replace(/\]$/, "").replace(/\.+$/, "").toLowerCase();
  if (!host) return true;

  const ipVer = net.isIP(host);
  if (ipVer === 4) {
    const parts = host.split(".").map((p) => Number.parseInt(p, 10));
    if (parts.length !== 4) return true;
    return isPrivateOrReservedIpv4Octets(parts[0], parts[1], parts[2], parts[3]);
  }

  if (ipVer === 6) {
    const withoutZone = host.split("%")[0];
    if (withoutZone === "::" || withoutZone === "::1") return true;

    // Handle IPv4-mapped IPv6 (`::ffff:127.0.0.1` or WHATWG-normalized `::ffff:7f00:1`)
    const mappedDotted = /^::ffff:(\d+\.\d+\.\d+\.\d+)$/.exec(withoutZone);
    if (mappedDotted) {
      const parts = mappedDotted[1].split(".").map((p) => Number.parseInt(p, 10));
      return parts.length !== 4 || isPrivateOrReservedIpv4Octets(parts[0], parts[1], parts[2], parts[3]);
    }
    const mappedHex = /^::ffff:([0-9a-f]{1,4}):([0-9a-f]{1,4})$/.exec(withoutZone);
    if (mappedHex) {
      const hi = Number.parseInt(mappedHex[1], 16);
      const lo = Number.parseInt(mappedHex[2], 16);
      return isPrivateOrReservedIpv4Octets((hi >> 8) & 0xff, hi & 0xff, (lo >> 8) & 0xff, lo & 0xff);
    }

    const firstSegmentHex = withoutZone.split(":")[0];
    if (firstSegmentHex) {
      const firstWord = Number.parseInt(firstSegmentHex.padStart(4, "0"), 16);
      if ((firstWord & 0xfe00) === 0xfc00) return true; // fc00::/7 ULA
      if ((firstWord & 0xffc0) === 0xfe80) return true; // fe80::/10 link-local
      if ((firstWord & 0xff00) === 0xff00) return true; // ff00::/8 multicast
    }
    if (withoutZone.startsWith("2001:db8:") || withoutZone.startsWith("2001:0db8:")) {
      return true;
    }
  }

  return false;
}

function hasControlOrWhitespace(raw: string): boolean {
  for (let i = 0; i < raw.length; i++) {
    const code = raw.charCodeAt(i);
    if (code <= 0x20 || code === 0x7f) {
      return true;
    }
  }
  return false;
}

function matchesAllowedHost(bareHost: string, allowedHosts: readonly string[]): boolean {
  for (const rawEntry of allowedHosts) {
    if (typeof rawEntry !== "string") continue;
    const entry = rawEntry.trim().replace(/\.+$/, "").toLowerCase();
    if (!entry || entry === "*" || entry === "*.") continue;
    if (FORBIDDEN_HOSTNAMES.has(entry) || net.isIP(entry) !== 0 || isPrivateOrReservedIp(entry)) {
      continue;
    }
    if (entry.startsWith("*.")) {
      const suffix = entry.slice(1); // `.domain.tld`
      if (bareHost.endsWith(suffix) && bareHost.length > suffix.length) {
        return true;
      }
    } else if (bareHost === entry) {
      return true;
    }
  }
  return false;
}

export interface ValidateHttpsUrlOptions {
  readonly maxUrlLength?: number;
}

/**
 * X02.06: Enforces HTTPS-only, non-IP domain allowlist, anti-SSRF private/metadata IP rejection,
 * zero userinfo/control-chars, and default HTTPS port (443).
 */
export function validateHttpsAllowlistedUrl(
  rawUrl: unknown,
  allowedHosts: readonly string[],
  options: ValidateHttpsUrlOptions = {}
): string {
  const maxUrlLength = options.maxUrlLength ?? DEFAULT_MAX_URL_LENGTH;
  if (typeof rawUrl !== "string") {
    throw new HttpsError("invalid-argument", "URL đầu vào phải là chuỗi ký tự hợp lệ.");
  }
  const trimmed = rawUrl.trim();
  if (!trimmed || trimmed.length > maxUrlLength || hasControlOrWhitespace(trimmed)) {
    throw new HttpsError("invalid-argument", "URL không hợp lệ hoặc vượt quá giới hạn độ dài an toàn.");
  }
  if (!Array.isArray(allowedHosts) || allowedHosts.length === 0) {
    throw new HttpsError("failed-precondition", "Thiếu danh sách tên miền HTTPS được phép (allowlist).");
  }

  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    throw new HttpsError("invalid-argument", "Định dạng URL không hợp lệ.");
  }

  if (parsed.protocol !== "https:") {
    throw new HttpsError(
      "invalid-argument",
      "UNSUPPORTED_URL_SCHEME: Chỉ cho phép giao thức HTTPS an toàn."
    );
  }

  if (parsed.username !== "" || parsed.password !== "") {
    throw new HttpsError(
      "invalid-argument",
      "URL không được chứa thông tin xác thực nhúng (userinfo)."
    );
  }

  if (parsed.port !== "" && parsed.port !== "443") {
    throw new HttpsError(
      "invalid-argument",
      "Cổng kết nối không được phép cho HTTPS outbound allowlist."
    );
  }

  const bareHost = parsed.hostname.replace(/^\[/, "").replace(/\]$/, "").replace(/\.+$/, "").toLowerCase();
  if (
    !bareHost ||
    FORBIDDEN_HOSTNAMES.has(bareHost) ||
    bareHost.endsWith(".localhost") ||
    bareHost.endsWith(".local") ||
    bareHost.endsWith(".internal") ||
    bareHost.endsWith(".localdomain")
  ) {
    throw new HttpsError("permission-denied", "SSRF_BLOCKED_HOST: Tên miền nội bộ bị từ chối.");
  }

  if (isPrivateOrReservedIp(bareHost) || net.isIP(bareHost) !== 0) {
    throw new HttpsError(
      "permission-denied",
      "SSRF_BLOCKED_IP: Địa chỉ IP trực tiếp hoặc mạng nội bộ bị từ chối."
    );
  }

  if (!matchesAllowedHost(bareHost, allowedHosts)) {
    throw new HttpsError(
      "permission-denied",
      "UNTRUSTED_HOST: Tên miền đích không nằm trong danh sách HTTPS được phép."
    );
  }

  return parsed.toString();
}

/**
 * X02.06: Enforces payload byte size bounds (`<= maxBytes`, UTF-8) before parsing/processing.
 */
export function assertBoundedPayloadSize(
  payload: unknown,
  maxBytes: number = DEFAULT_MAX_PAYLOAD_BYTES,
  minBytes = 0
): number {
  if (!Number.isFinite(maxBytes) || maxBytes <= 0) {
    throw new HttpsError("invalid-argument", "Cấu hình giới hạn kích thước payload không hợp lệ.");
  }

  let byteLength = 0;
  if (payload === undefined || payload === null) {
    byteLength = 0;
  } else if (Buffer.isBuffer(payload) || payload instanceof Uint8Array) {
    byteLength = payload.byteLength;
  } else if (typeof payload === "string") {
    byteLength = Buffer.byteLength(payload, "utf8");
  } else {
    try {
      const encoded = JSON.stringify(payload);
      byteLength = encoded === undefined ? 0 : Buffer.byteLength(encoded, "utf8");
    } catch {
      throw new HttpsError("invalid-argument", "Payload đầu vào không thể tuần tự hóa JSON an toàn.");
    }
  }

  if (byteLength < minBytes) {
    throw new HttpsError("invalid-argument", "Payload đầu vào trống hoặc nhỏ hơn ngưỡng tối thiểu.");
  }
  if (byteLength > maxBytes) {
    throw new HttpsError(
      "invalid-argument",
      `PAYLOAD_TOO_LARGE: Kích thước dữ liệu (${byteLength} bytes) vượt quá giới hạn ${maxBytes} bytes.`
    );
  }

  return byteLength;
}

/**
 * X02.06: Validates Content-Type MIME essence against an explicit allowlist, rejecting CRLF or active types.
 */
export function assertAllowedMimeType(
  rawContentType: unknown,
  allowedMimeTypes: readonly string[] = ["application/json"]
): string {
  if (typeof rawContentType !== "string") {
    throw new HttpsError("invalid-argument", "MISSING_CONTENT_TYPE: Thiếu tiêu đề Content-Type hợp lệ.");
  }
  if (rawContentType.length > 256 || /[\u0000-\u001F\u007F]/.test(rawContentType)) {
    throw new HttpsError("invalid-argument", "INVALID_CONTENT_TYPE: Content-Type chứa ký tự không hợp lệ.");
  }

  const essence = rawContentType.split(";")[0]?.trim().toLowerCase() ?? "";
  if (!/^[a-z0-9!#$&^_.+-]+\/[a-z0-9!#$&^_.+-]+$/.test(essence)) {
    throw new HttpsError("invalid-argument", "INVALID_CONTENT_TYPE: Định dạng MIME không hợp lệ.");
  }

  const normalizedAllowed = new Set(
    allowedMimeTypes.map((m) => m.split(";")[0]?.trim().toLowerCase()).filter(Boolean)
  );
  if (!normalizedAllowed.has(essence)) {
    throw new HttpsError(
      "invalid-argument",
      `UNSUPPORTED_MEDIA_TYPE: Loại nội dung ${essence} không nằm trong danh sách được phép.`
    );
  }

  return essence;
}

/**
 * X02.06: Combined boundary validator for MIME type + bounded payload bytes.
 */
export function assertSafeContentInput(params: {
  readonly contentType: unknown;
  readonly payload: unknown;
  readonly allowedMimeTypes?: readonly string[];
  readonly maxBytes?: number;
  readonly minBytes?: number;
}): { readonly mimeType: string; readonly byteLength: number } {
  const mimeType = assertAllowedMimeType(params.contentType, params.allowedMimeTypes);
  const byteLength = assertBoundedPayloadSize(
    params.payload,
    params.maxBytes ?? DEFAULT_MAX_PAYLOAD_BYTES,
    params.minBytes ?? 1
  );
  return { mimeType, byteLength };
}

/**
 * X02.06: HTTPS-allowlisted fetch wrapper disabling automatic redirects (`redirect: 'error'`)
 * to prevent open-redirect SSRF bypasses.
 */
export async function fetchAllowlistedHttpsWithTimeout(
  rawUrl: string,
  allowedHosts: readonly string[],
  init: RequestInit = {},
  timeoutMs = 10_000
): Promise<Response> {
  const safeUrl = validateHttpsAllowlistedUrl(rawUrl, allowedHosts);
  return fetchWithTimeout(safeUrl, { redirect: "error", ...init }, timeoutMs);
}

export type TelemetryStage = "queue" | "committed" | "dead_letter" | "cleanup" | "auth" | "security";

export interface StructuredTelemetryInput {
  readonly correlationId?: string | null;
  readonly eventCode: string;
  readonly status: string;
  readonly stage?: TelemetryStage;
  readonly latencyMs?: number;
  readonly retryCount?: number;
  readonly environment?: string;
  readonly serviceVersion?: string;
  readonly actorId?: string | null;
  readonly timestampMs?: number;
  readonly metadata?: Readonly<Record<string, unknown>>;
}

export interface RedactedTelemetryEvent {
  readonly schemaVersion: 1;
  readonly timestampMs: number;
  readonly correlationId: string;
  readonly eventCode: string;
  readonly status: string;
  readonly stage?: TelemetryStage;
  readonly latencyMs: number;
  readonly retryCount: number;
  readonly environment: string;
  readonly serviceVersion: string;
  readonly actorHash: string;
  readonly metadata: Readonly<Record<string, unknown>>;
}

function sanitizeTelemetryLabel(raw: unknown, fallback: string, maxLen = 96): string {
  if (typeof raw !== "string") return fallback;
  const cleaned = raw.replace(/[\u0000-\u001F\u007F]/g, " ").trim().slice(0, maxLen);
  return cleaned || fallback;
}

function scrubTelemetryStringValue(raw: string): string {
  return raw
    .replace(/[\u0000-\u001F\u007F]/g, " ")
    .replace(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g, "[REDACTED_EMAIL]")
    .replace(/\bBearer\s+[A-Za-z0-9._~+/=-]{6,}/gi, "Bearer [REDACTED]")
    .replace(/(?<![A-Za-z0-9])(?:\+?84|0)\d{8,14}(?![A-Za-z0-9])/g, "[REDACTED_DIGIT_SEQ]")
    .slice(0, 256);
}

function isForbiddenTelemetryKey(rawKey: string): boolean {
  const norm = rawKey.replace(/[^a-zA-Z0-9]/g, "").toLowerCase();
  if (!norm) return true;
  if (FORBIDDEN_TELEMETRY_KEYS.has(norm)) return true;
  return FORBIDDEN_TELEMETRY_KEY_SUBSTRINGS.some((part) => norm.includes(part));
}

function scrubTelemetryMetadataValue(value: unknown, depth = 0): unknown {
  if (depth > 4) return "[MAX_DEPTH]";
  if (value === null || value === undefined) return value;
  if (typeof value === "boolean") return value;
  if (typeof value === "number") return Number.isFinite(value) ? value : 0;
  if (typeof value === "string") return scrubTelemetryStringValue(value);
  if (Array.isArray(value)) {
    return value.slice(0, 50).map((item) => scrubTelemetryMetadataValue(item, depth + 1));
  }
  if (typeof value === "object") {
    const cleanObj: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
      if (isForbiddenTelemetryKey(k)) {
        continue;
      }
      cleanObj[sanitizeTelemetryLabel(k, "field", 64)] = scrubTelemetryMetadataValue(v, depth + 1);
    }
    return cleanObj;
  }
  return String(value).slice(0, 64);
}

/**
 * X15.01: Pseudonymizes actor identifiers with truncated SHA-256 (`16` hex chars).
 */
export function hashTelemetryActor(rawActorId: string | null | undefined): string {
  const normalized = typeof rawActorId === "string" ? rawActorId.trim() : "";
  if (!normalized) return "anonymous";
  return sha256Hex(`lifeos_telemetry_actor:${normalized}`).slice(0, 16);
}

function resolveTelemetryEnvironment(explicit?: string): string {
  if (typeof explicit === "string" && explicit.trim().length > 0) {
    return sanitizeTelemetryLabel(explicit, "unknown", 48);
  }
  if (process.env.LIFEOS_ENV && process.env.LIFEOS_ENV.trim().length > 0) {
    return sanitizeTelemetryLabel(process.env.LIFEOS_ENV, "unknown", 48);
  }
  if (process.env.FIRESTORE_EMULATOR_HOST) {
    return "emulator";
  }
  if (process.env.GCLOUD_PROJECT && process.env.GCLOUD_PROJECT.trim().length > 0) {
    return sanitizeTelemetryLabel(process.env.GCLOUD_PROJECT, "cloud", 48);
  }
  return "local";
}

/**
 * X15.01: Builds a structured, zero-PII telemetry event with correlationId, eventCode, status,
 * latencyMs, retryCount, environment, serviceVersion, and truncated SHA-256 `actorHash`.
 * Strictly strips `amount`, `amountMinor`, `otp`, `token`, `secret`, `email`, `phone`, `rawBody`,
 * `bankAccount`, `password`, `authorization`, and nested PII/secret fields.
 */
export function buildRedactedTelemetryEvent(
  input: StructuredTelemetryInput
): RedactedTelemetryEvent {
  const timestampMs =
    typeof input.timestampMs === "number" && Number.isFinite(input.timestampMs) && input.timestampMs > 0
      ? Math.floor(input.timestampMs)
      : Date.now();
  const correlationId = sanitizeTelemetryLabel(
    input.correlationId,
    `corr_${crypto.randomUUID()}`,
    128
  );
  const eventCode = sanitizeTelemetryLabel(input.eventCode, "UNKNOWN_EVENT", 96);
  const status = sanitizeTelemetryLabel(input.status, "unknown", 48);
  const latencyMs =
    typeof input.latencyMs === "number" && Number.isFinite(input.latencyMs) && input.latencyMs >= 0
      ? Math.round(input.latencyMs)
      : 0;
  const retryCount =
    typeof input.retryCount === "number" && Number.isFinite(input.retryCount) && input.retryCount >= 0
      ? Math.floor(input.retryCount)
      : 0;
  const environment = resolveTelemetryEnvironment(input.environment);
  const serviceVersion = sanitizeTelemetryLabel(
    input.serviceVersion ?? process.env.LIFEOS_SERVICE_VERSION ?? process.env.K_REVISION,
    "1.0.0",
    48
  );
  const actorHash = hashTelemetryActor(input.actorId);

  const scrubbedMeta = input.metadata
    ? (scrubTelemetryMetadataValue(input.metadata, 0) as Record<string, unknown>)
    : {};

  return {
    schemaVersion: 1,
    timestampMs,
    correlationId,
    eventCode,
    status,
    ...(input.stage ? { stage: input.stage } : {}),
    latencyMs,
    retryCount,
    environment,
    serviceVersion,
    actorHash,
    metadata: scrubbedMeta
  };
}
