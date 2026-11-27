# LIFE OS — API CONTRACTS, AUTH, IDEMPOTENCY & COMPATIBILITY SPEC (`F1` / `X03.04`)

- **Phạm vi:** Wave W3 — Cloud Functions Gen 2 (`functions/src/*.ts`), Hosting Rewrites (`firebase.json`), Client Invokers (`lib/features/*/data/repositories/`), và mô-đun Kiểm toán Đối soát Định kỳ (`functions/src/reconciliationAudit.ts`).
- **Region mặc định:** `asia-southeast1` cho toàn bộ 16 Cloud Functions Gen 2 đang xuất trong `functions/src/index.ts`.
- **Runtime:** Node.js `22`, `firebase-functions` `^6.3.0`, `firebase-admin` `^13.0.2`.

---

## 1. Bảng tổng hợp Endpoints, Triggers & Workers (`functions/src/index.ts`)

| Tên Function | Loại | Trigger / Path | Xác thực & Guard | Idempotency Key / Fencing | Trạng thái & Mã định danh |
|---|---|---|---|---|---|
| `sepayWebhook` | HTTP `onRequest` | `POST /` hoặc `POST /webhooks/sepay` (`firebase.json` rewrite) | `HMAC-SHA256` (`X-SePay-Signature`) + `±300s` (`X-SePay-Timestamp`), body `<= 64 KB`, `cors: false` | `providerEventKey = sepay_<scope>_<id>` (`createDurableInboxIfAbsent`) | Production Active (`T01..T24`) |
| `verifyAndLinkBankConnection` *(alias spec cũ: `connectSePayAccount`)* | Callable `onCall` | HTTPS Callable | `auth.uid`, App Check flag, not-frozen tombstone, Rate Limit `10/60s`, SePay API ownership proof | `conn_<bankCode>_<sha256(uid:acc:sub)[:14]>` + `server_bank_account_claims` | Production Active (`Finding 3`) |
| `disconnectBankConnection` | Callable `onCall` | HTTPS Callable | `auth.uid`, App Check flag, not-frozen tombstone, Rate Limit `10/60s`, owner check | Atomic revocation theo `(uid, connectionId)` + `grantVersion += 1` | Production Active (`H2`) |
| `migrateLegacySePayToken` | Callable `onCall` | HTTPS Callable | `auth.uid`, App Check flag, not-frozen tombstone, Rate Limit `10/60s`, allowlist `[]` | `bank_reconciliation_jobs/mig_<uid>` | Production Active (`Sec 14`) |
| `reconcileBankConnectionViaApi` | Callable `onCall` | HTTPS Callable | `auth.uid`, App Check flag, not-frozen tombstone, Rate Limit `10/60s`, `connected + granted` | Per-connection lease `(jobId, jobVersion, grantVersion)` + `providerEventKey` | Production Active (`BANK-03/07`) |
| `createFamilyInvite` | Callable `onCall` | HTTPS Callable | `auth.uid`, App Check flag, not-frozen tombstone, family `owner`/`admin` | Random `FAM-XXXXXX` với collision check 5 lượt trong transaction | Production Active (`FIX-002/003`) |
| `previewFamilyInvite` | Callable `onCall` | HTTPS Callable | `auth.uid`, App Check flag, failed-attempt Rate Limit `10/60s` (`family_invite_rate_limits/{uid}`) | Read-only theo `inviteCode` | Production Active (`FIX-002/003`) |
| `joinFamilyByInvite` | Callable `onCall` | HTTPS Callable | `auth.uid`, App Check flag, not-frozen tombstone, `email_verified`/UID/hash check, Rate Limit `10/60s` | `runTransaction` 1 slot (`alreadyMember: true` idempotent) | Production Active (`FIX-002/003`) |
| `revokeFamilyInvite` | Callable `onCall` | HTTPS Callable | `auth.uid`, App Check flag, not-frozen tombstone, family `owner`/`admin` | Atomic revoke `family_invites/{code}` + `pendingInvites.{code}` | Production Active (`FIX-002/003`) |
| `deleteUserAccountData` | Callable `onCall` | HTTPS Callable | `auth.uid`, App Check flag, Rate Limit `5/60s`, **`auth_time <= 300s`**, `userId == uid` | Fenced lease `(leaseOwner, leaseEpoch)` + `account_deletion_tombstones/{uid}` | Production Active (`DEL-02..06`) |
| `processSePayInboxWorker` | Firestore Trigger | `onDocumentCreated("sepay_webhook_inbox/{providerEventKey}")` | Server Admin SDK + re-verify `connectionId`/`ownerId`/`grantVersion`/`walletId` | `server_source_events/{uid}__{providerEventKey}` + `DUPLICATE` state | Production Active (`BANK-02/H3`) |
| `dispatchNotificationOutboxWorker` | Firestore Trigger | `onDocumentCreated("notification_outbox/{notificationId}")` | Server Admin SDK + connection `grantVersion` + device eligibility | CAS `(version, leaseOwner)` + `deliveredTokens` exclusion | Production Active (`BANK-01/08`) |
| `retryFailedNotificationOutboxWorker` | Scheduler | `every 5 minutes` (`maxInstances: 1`) | Server Admin SDK | CAS lease claim (`limit = 50`), backoff 30s/2m/8m/30m, max 5 attempts | Production Active (`BG-02`) |
| `recoverPendingWebhookInboxWorker` | Scheduler | `every 5 minutes` (`maxInstances: 1`) | Server Admin SDK | Inbox lease (`60s` TTL, max 6 attempts -> `DEAD_LETTER`) + TTL purge (`limit = 100`) | Production Active (`BANK-02`) |
| `onUserAccountDocumentDeleted` | Firestore Trigger | `onDocumentDeleted("users/{uid}")` | Server Admin SDK | `account_deletion_jobs/{uid}` lease check (`isTrigger: true`) | Production Active (`DEL-04`) |
| `recoverStaleAccountDeletions` | Scheduler | `every 15 minutes` (`maxInstances: 1`) | Server Admin SDK | Resumes expired leases/retryable phases (`limit = 25`), purges terminal TTL | Production Active (`DEL-05/06`) |

> **Lưu ý về alias tên endpoint:** Tài liệu thiết kế ban đầu nhắc tên `connectSePayAccount`; trong mã nguồn sản xuất (`functions/src/index.ts` và Flutter `NotificationsRepositoryImpl`), hàm này được chuẩn hóa thành **`verifyAndLinkBankConnection`** để phản ánh đúng cơ chế xác minh quyền sở hữu qua SePay API trước khi liên kết.

---

## 2. Quy chuẩn Bảo mật Chung (`requestGuards.ts`, `security.ts`)

1. **Firebase Auth & Recent Auth (`auth_time`):**
   - Toàn bộ Callable bắt buộc `request.auth?.uid` hợp lệ (lỗi `unauthenticated` nếu thiếu).
   - `deleteUserAccountData` bắt buộc `auth_time` nằm trong vòng **300 giây** (`RECENT_LOGIN_MAX_AGE_SECONDS = 300`); quá hạn trả về `failed-precondition` với tiền tố `REQUIRES_RECENT_LOGIN`.
   - `joinFamilyByInvite` (khi mã mời đích danh gắn email) bắt buộc `request.auth.token.email_verified === true` (không fallback profile Firestore do client tự ghi).
2. **Firebase App Check:**
   - Điều khiển tập trung qua `enforceAppCheckFlag()`: trả `true` khi `process.env.LIFEOS_ENFORCE_APP_CHECK === "true"`. Khi triển khai giai đoạn enforce (`X02.04`), mọi `onCall` tự động từ chối token App Check không hợp lệ ở tầng Firebase Functions Gen 2.
3. **Account Deletion Freeze Guard (`assertNotAccountDeletionFrozen`):**
   - Mọi Callable tạo/sửa dữ liệu ngân hàng hoặc gia đình kiểm tra sự tồn tại của `account_deletion_tombstones/{uid}` trước khi xử lý; nếu tồn tại trả về `failed-precondition` (`ACCOUNT_DELETION_IN_PROGRESS`).
4. **Input Allowlist & Bounded Validation:**
   - `assertAllowedKeys` từ chối mọi key ngoài danh sách allowlist bằng `invalid-argument` (chống mass assignment / field injection).
   - `assertBoundedString` & `assertOptionalBoolean` kiểm tra kiểu, độ dài tối thiểu/tối đa và định dạng trước khi gọi dịch vụ ngoài hoặc ghi DB.
5. **Rate Limiting theo UID (`assertPerUidRateLimit`):**
   - Fixed-window transactional rate limiter lưu tại `api_rate_limits/{endpoint}_{uid}`:
     - Nhóm Banking Callables (`verifyAndLinkBankConnection`, `disconnectBankConnection`, `migrateLegacySePayToken`, `reconcileBankConnectionViaApi`): **10 req / 60.000 ms / UID**.
     - `deleteUserAccountData`: **5 req / 60.000 ms / UID**.
     - Nhóm Family Invite (`previewFamilyInvite`, `joinFamilyByInvite`): tối đa **10 lần thử sai / 60.000 ms / UID** trong `family_invite_rate_limits/{uid}`.
   - Vượt ngưỡng trả về `resource-exhausted`.
6. **Timeout & Chống rò rỉ bí mật:**
   - `fetchWithTimeout` áp dụng `AbortSignal.timeout(10_000)` cho mọi HTTP call tới SePay REST API; tuyệt đối không ghi log `Authorization` header, `sepayApiToken`, OTP hoặc số tài khoản đầy đủ.

---

## 3. Đặc tả chi tiết HTTP Endpoint & Callables

### 3.1. `sepayWebhook` (HTTP `onRequest`)

- **Endpoint:** `POST /webhooks/sepay` (và `/` trên Cloud Run URL của function).
- **Xác thực & Anti-Replay:**
  - Header bắt buộc:
    - `X-SePay-Signature`: `sha256=<64_hex>` (hoặc `<64_hex>`), tính bằng `HMAC-SHA256(SEPAY_WEBHOOK_SECRET, "${timestamp}.${rawBodyUtf8}")` và so sánh bằng `crypto.timingSafeEqual`.
    - `X-SePay-Timestamp`: Unix epoch seconds (`^\d{9,12}$`), lệch tối đa `±300s` (`MAX_TIMESTAMP_SKEW_SECONDS`).
  - Raw body giới hạn `1..65.536` bytes (`MAX_WEBHOOK_BODY_BYTES = 64 * 1024`). `SEPAY_WEBHOOK_SECRET` phải có độ dài `>= 16` ký tự (fail-closed `500 MISSING_SECRET`).
- **Request Schema (`ValidatedSePayWebhookPayload`):**
  ```json
  {
    "id": 123456,
    "gateway": "Vietcombank",
    "transactionDate": "2026-11-27 10:30:00",
    "accountNumber": "1017588888",
    "subAccount": "",
    "code": null,
    "content": "Thanh toan don hang",
    "transferType": "in",
    "description": "MBVCB.123456",
    "transferAmount": 500000,
    "accumulated": 12500000,
    "referenceCode": "FT263310001"
  }
  ```
  - `transferAmount`: số nguyên dương an toàn (`Number.isSafeInteger && > 0`, đơn vị `VND`).
  - `accumulated`: chỉ công nhận `observedBankBalance` nếu là số nguyên dương (`> 0`); `0` hoặc vắng mặt chuyển thành `accumulatedMinor = null`, `balanceType = "unknownBalance"`.
  - Trường `userId` từ payload ngoài bị bỏ qua hoàn toàn; quyền sở hữu tra cứu từ `server_bank_connections` theo `(bankCode, accountNumber, subAccount)`.
  - Nội dung chứa mẫu OTP/SmartOTP/PIN/CVV (`containsOtpOrSecret`) bị chặn ngay (`400 BLOCKED_OTP_SECRET`).
- **Idempotency Key:** `providerEventKey = "sepay_${matchedConnection.id}_${id}"` (hoặc `"sepay_unlinked_${bankCode}_${sha256(accountNumber)[:10]}_${id}"`). Ghi bền vững vào `sepay_webhook_inbox/{providerEventKey}` qua `createDurableInboxIfAbsent` **trước** khi trả `HTTP 200`.
- **Response Schema:**
  - Thành công: `200 OK` -> `{ "success": true }`
  - Lỗi: `{ "success": false, "error": "<ERROR_CODE>", "message"?: "<string>" }`
- **Mã lỗi HTTP:**
  - `400`: `INVALID_JSON`, `INVALID_OBJECT`, `INVALID_ID`, `INVALID_GATEWAY`, `INVALID_ACCOUNT`, `INVALID_TRANSFER_TYPE`, `INVALID_AMOUNT`, `INVALID_DATE`, `BLOCKED_OTP_SECRET`
  - `401`: `MISSING_HEADERS`, `INVALID_TIMESTAMP`, `REPLAY_EXPIRED`, `INVALID_SIGNATURE`
  - `404`: `NOT_FOUND` (sai path)
  - `405`: `METHOD_NOT_ALLOWED` (không phải `POST`)
  - `413`: `PAYLOAD_TOO_LARGE_OR_EMPTY` (`0` bytes hoặc `> 64 KB`)
  - `500`: `MISSING_SECRET`
  - `503`: `DURABLE_INBOX_UNAVAILABLE` (lỗi ghi inbox — SePay sẽ retry an toàn)

---

### 3.2. `verifyAndLinkBankConnection` *(alias spec: `connectSePayAccount`)*

- **Xác thực:** Firebase Auth `uid` + App Check (theo `LIFEOS_ENFORCE_APP_CHECK`) + not frozen + Rate Limit `10/60s`.
- **Request Schema (Allowlist chặt):**
  ```ts
  {
    bankCode: string;       // required, 2..32 chars, hỗ trợ webhook credit trong BANK_CAPABILITY_CATALOG
    accountNumber: string;  // required, <= 64 chars (>= 6 ký tự alphanumeric sau chuẩn hóa)
    subAccount?: string;    // optional, <= 64 chars (VA / TKP)
    linkedWalletId: string; // required, 1..128 chars (ví tồn tại, thuộc uid, chưa archived)
    sepayApiToken: string;  // required >= 16..512 chars (chỉ dùng xác minh server-side, không lưu plaintext vào user doc)
  }
  ```
- **Idempotency & Concurrency:**
  - `connectionId = conn_<bankCode_lower>_<sha256(uid:accountNumber:subAccount)[:14]>`.
  - Transaction kiểm tra `server_bank_account_claims` (`sepay_acct_*` và `sepay_id_*`) chống hai người dùng cùng chiếm 1 tài khoản SePay; tăng `grantVersion` nếu reconnect.
- **Response Schema:**
  ```ts
  {
    ok: true,
    connectionId: string,
    bankCode: string,
    bankName: string,
    subAccount: string,
    accountMasked: string, // ví dụ "•••• 8888"
    capabilities: BankIntegrationCapability
  }
  ```
- **Mã lỗi (`HttpsError`):**
  - `unauthenticated`: chưa đăng nhập.
  - `invalid-argument`: sai allowlist, thiếu trường, `UNSUPPORTED_PROVIDER_BANK`, `BANK_CODE_REQUIRED`, `INVALID_ACCOUNT_NUMBER`.
  - `failed-precondition`: `sepayApiToken.length < 16`, `ACCOUNT_DELETION_IN_PROGRESS`, `AMBIGUOUS_SEPAY_ACCOUNT`, `INACTIVE_SEPAY_ACCOUNT`.
  - `permission-denied`: token SePay bị từ chối, `ACCOUNT_ALREADY_LINKED_OTHER_USER`, `WALLET_NOT_FOUND_OR_FORBIDDEN`, `WALLET_ARCHIVED_OR_FORBIDDEN`, `SUBACCOUNT_MISMATCH`, `BANK_MISMATCH_OR_UNVERIFIED`.
  - `unavailable`: không kết nối được `my.sepay.vn`.
  - `resource-exhausted`: vượt rate limit.

---

### 3.3. `disconnectBankConnection`

- **Xác thực:** Firebase Auth `uid` + App Check + not frozen + Rate Limit `10/60s`.
- **Request Schema:** `{ connectionId: string }` (required, `1..128` chars).
- **Idempotency:** Transition đồng bộ trên `server_bank_connections/{connectionId}` (nếu tồn tại kiểm tra `ownerId === uid`), `users/{uid}/bank_connections/{connectionId}`, và `server_bank_account_claims`; tăng `grantVersion` và xóa `reconciliationJobId`/`reconciliationLeaseExpiresAtMs`. Chạy lặp lại cho kết quả an toàn.
- **Response Schema:** `{ ok: true }`.
- **Mã lỗi:** `unauthenticated`, `invalid-argument`, `failed-precondition` (`ACCOUNT_DELETION_IN_PROGRESS`), `permission-denied` (`FORBIDDEN_CONNECTION_OWNER`), `resource-exhausted`.

---

### 3.4. `migrateLegacySePayToken`

- **Xác thực:** Firebase Auth `uid` + App Check + not frozen + Rate Limit `10/60s`.
- **Request Schema:** `{}` (allowlist `[]`).
- **Idempotency:** Nếu không còn `users/{uid}/consents/sepay_api` trả `{ migrated: false }`; nếu có thì xóa doc cũ và ghi dấu vết redacted `bank_reconciliation_jobs/mig_{uid}` với `tokenFingerprint = sha256(apiToken)[:16]`.
- **Response Schema:** `{ migrated: boolean }`.
- **Mã lỗi:** `unauthenticated`, `invalid-argument`, `failed-precondition`, `resource-exhausted`.

---

### 3.5. `reconcileBankConnectionViaApi`

- **Xác thực:** Firebase Auth `uid` + App Check + not frozen + Rate Limit `10/60s`.
- **Request Schema:**
  ```ts
  {
    connectionId: string;        // required, 1..128
    sepayApiToken: string;       // required, 16..512
    transactionDateMin?: string; // optional, <= 32
    transactionDateMax?: string; // optional, <= 32 (mặc định ISO tại thời điểm requestStartMs)
    ignoreWatermark?: boolean;   // optional, default false
  }
  ```
- **Idempotency & Fencing:**
  - Lease per-connection trên `server_bank_connections/{connectionId}` (`reconciliationJobId`, `reconciliationJobVersion`, TTL `120_000ms`), chặn concurrent backfill (`aborted_conflict`).
  - Snapshot cố định `upperBoundIso` + overlap `5` phần tử mỗi trang (`pageSize=100`, `maxPages=10`).
  - Mỗi giao dịch đi qua `createDurableInboxIfAbsent` (`sepay_${connId}_${txId}`) -> `processInboxEvent` -> `dispatchNotificationOutbox`.
  - CAS chỉ tiến watermark `lastSyncedExternalTxId` khi `incomplete === false` và `(grantVersion, jobId, jobVersion)` không thay đổi.
- **Response Schema:**
  ```ts
  {
    ok: boolean;
    jobId: string;
    status: "completed" | "incomplete" | "aborted_revoked" | "aborted_conflict";
    upperBoundIso: string;
    pagesFetched: number;
    fetchedCount: number;
    processedCount: number;
    duplicateCount: number;
    invalidCount: number;
    skippedCount: number;
    incomplete: boolean;
    hasMore: boolean;
    watermarkAdvanced: boolean;
    reachedPreviousWatermark: boolean;
    reason?: string;
  }
  ```
- **Mã lỗi:** `unauthenticated`, `invalid-argument`, `permission-denied` (connection không thuộc `uid` hoặc không tồn tại), `failed-precondition` (connection đã ngắt/thu hồi hoặc account frozen), `unavailable` (SePay REST API lỗi HTTP), `resource-exhausted`.

---

### 3.6. Family Invites Callables (`createFamilyInvite`, `previewFamilyInvite`, `joinFamilyByInvite`, `revokeFamilyInvite`)

| Endpoint | Request Schema | Response Schema | Auth, Role & Rate Limit | Idempotency / Atomic Guard |
|---|---|---|---|---|
| `createFamilyInvite` | `{ familyId, invitedByName?, inviteKind?: "oneTime"\|"targeted"\|"reusableGroup", maxUses?, ttlDays?: 1..30, inviteeName?, inviteeContact?, inviteeUid? }` | `{ ok: true, inviteCode, inviteKind, maxUses, expiresAtMs, intendedRecipientHash? }` | `uid` + not frozen + App Check + role `owner`/`admin`; `targeted` bắt buộc có contact hoặc UID; không lưu PII thô lên `family_invites` | Transaction tạo mã `FAM-XXXXXX` mới, lưu song song `family_invites/{code}` và `families/{fid}.pendingInvites.{code}` |
| `previewFamilyInvite` | `{ inviteCode }` | `{ ok: true, inviteCode, familyId, familyName, spaceType, inviteKind, isTargeted, invitedByName, inviteeName?, maxUses, usedCount, expiresAtMs, status }` | `uid` + App Check + Rate Limit `10` lỗi / `60s` (`family_invite_rate_limits/{uid}`) | Read-only kiểm tra `revoked`/`expired`/`consumed` |
| `joinFamilyByInvite` | `{ inviteCode, userName? }` | `{ ok: true, alreadyMember, familyId, familyName, spaceType, role, inviteCode, remainingUses }` | `uid` + not frozen + App Check + Rate Limit `10` lỗi / `60s`; targeted check dùng `inviteeUid` / `token.email_verified === true` / `intendedRecipientHash` | Atomic `runTransaction` tiêu thụ đúng 1 slot (`usedCount + 1 <= maxUses`), gán cố định role `"member"`, trả `alreadyMember: true` nếu đã là thành viên |
| `revokeFamilyInvite` | `{ familyId, inviteCode }` | `{ ok: true, inviteCode, status: "revoked" }` | `uid` + not frozen + App Check + role `owner`/`admin` + khớp `familyId` | Atomic cập nhật `revoked: true, status: "revoked"` và xóa `pendingInvites.{code}` |

- **Mã lỗi chuẩn (`mapFamilyInviteErrorToHttps`):** `unauthenticated`, `invalid-argument`, `permission-denied` (chưa verify email, sai người nhận targeted, banned user, không đủ quyền), `not-found`, `failed-precondition` (thu hồi/hết hạn/hết lượt/account frozen), `resource-exhausted`, `internal`.

---

### 3.7. `deleteUserAccountData`

- **Xác thực:** Firebase Auth `uid` + App Check + Rate Limit `5/60s` + **`auth_time` trong vòng `300s`** (`RECENT_LOGIN_MAX_AGE_SECONDS`).
- **Request Schema:** `{ userId?: string }` (Allowlist `["userId"]`; nếu có bắt buộc `userId === auth.uid`).
- **State Machine & Fencing (`account_deletion_jobs/{uid}` & `account_deletion_tombstones/{uid}`):**
  1. Preflight `assertFamilyOwnerPrecondition`: chặn nếu là `owner` của nhóm còn thành viên khác (`FAMILY_OWNER_TRANSFER_REQUIRED`).
  2. Acquire lease transaction với `(leaseOwner, leaseEpoch += 1, leaseExpiresAtMs = now + 5m)` và tạo tombstone trước khi xóa.
  3. Chạy tuần tự có heartbeat `renewDeletionLease`: `DISCOVERED` (lưu `discoveredFamilies` bền vững trước khi sửa `memberIds`) -> `PURGING_SHARED_REFERENCES` -> `PURGING_PRIVATE_DATA` (7 server collections + `api_rate_limits` + `family_invite_rate_limits` + `db.recursiveDelete(users/{uid})`) -> `VERIFYING` -> `AUTH_DELETED` (`revokeRefreshTokens` + `deleteUser`) -> `COMPLETED`.
- **Response Schema:**
  ```ts
  {
    ok: true,
    status: "completed",
    phase: "COMPLETED",
    deletedCount: number,
    verifiedClean: true,
    authDeleted: boolean,
    jobId: string,
    leaseEpoch: number
  }
  ```
- **Mã lỗi:** `unauthenticated`, `invalid-argument`, `permission-denied`, `failed-precondition` (`REQUIRES_RECENT_LOGIN`, `FAMILY_OWNER_TRANSFER_REQUIRED`), `aborted` (`DELETION_IN_PROGRESS`, `STALE_DELETION_LEASE`), `resource-exhausted`, `internal`.

---

## 4. Đặc tả Scheduled & Firestore Trigger Workers

| Worker | Trigger / Lịch | Lease & Retry Policy | Hành vi Idempotency & An toàn |
|---|---|---|---|
| `processSePayInboxWorker` | `onDocumentCreated("sepay_webhook_inbox/{providerEventKey}")` | Transactional read-before-write; đọc chính xác `inbox.connectionId` (H3) | Kiểm tra tombstone deletion + `grantVersion` + `server_source_events` trước; sinh 1 `CanonicalTransactionRecord` + 1 `FinancialNotification` + 1 `NotificationOutbox`; `minimizeInboxPayload(stripText: true)`. |
| `dispatchNotificationOutboxWorker` | `onDocumentCreated("notification_outbox/{notificationId}")` | CAS lease claim (`version`, `leaseOwner`, `60s` TTL) | Loại trừ `deliveredTokens` đã gửi; kiểm tra `isDeviceEligibleForPush` & `allowDetailedOsNotifications` (mặc định `neutral` `BANK-08`); vô hiệu hóa token lỗi vĩnh viễn; **không bao giờ** rollback giao dịch tài chính khi FCM lỗi. |
| `retryFailedNotificationOutboxWorker` | `onSchedule("every 5 minutes")`, `maxInstances: 1` | Quét tối đa `50` bản ghi due `FAILED_RETRYABLE`, expired `DISPATCHING`, stale `PENDING*` | Backoff `30s -> 2m -> 8m -> 30m`; quá `5` lần (`OUTBOX_MAX_ATTEMPTS`) chuyển `FAILED_PERMANENT` + `deadLetteredAtMs`. |
| `recoverPendingWebhookInboxWorker` | `onSchedule("every 5 minutes")`, `maxInstances: 1` | Claim inbox với `60s` lease, `limit = 50` | Backoff `30s -> 2m -> 8m -> 30m -> 60m`; quá `6` lần (`INBOX_MAX_ATTEMPTS`) chuyển `DEAD_LETTER` + TTL 30 ngày; đồng thời gọi `purgeExpiredInboxRecords(nowMs, 100)` dọn TTL 7 ngày/30 ngày. |
| `onUserAccountDocumentDeleted` | `onDocumentDeleted("users/{uid}")` | Kiểm tra lease đang chạy trong `account_deletion_jobs/{uid}` | Dự phòng khi tài liệu `users/{uid}` bị xóa trực tiếp; nối lại pipeline `runAccountDeletion` với `isTrigger: true`. |
| `recoverStaleAccountDeletions` | `onSchedule("every 15 minutes")`, `maxInstances: 1` | `batchLimit = 25` | Nối lại job `in_progress` hết hạn lease hoặc `RETRYABLE`/`failed` (tối đa `10` lần trước `NEEDS_OPERATOR`); dọn chỉ job `completed` (`verifiedClean: true`) / `BLOCKED_PRECONDITION` và tombstone `deleted` đã quá `expiresAtMs` (`30` ngày). |

---

## 5. Hợp đồng Kiểm toán Đối soát Định kỳ (`reconciliationAudit.ts` — `X03.04`)

> **Trạng thái tích hợp:** Đã triển khai và kiểm chứng trong `functions/src/reconciliationAudit.ts` và `functions/src/test/reconciliation_audit.test.ts` (chờ Lead nối vào scheduled/admin trigger ở bước tích hợp cuối Wave W3 để giữ zero-overlap trên `functions/src/index.ts`).

- **Entrypoint thuần:** `runPeriodicLedgerReconciliationAudit(input: PeriodicAuditInput): PeriodicAuditReport`
- **Entrypoint bounded I/O:** `executeBoundedPerUidReconciliationAudit(dataSource, params)` (hỗ trợ `FirestorePeriodicAuditDataSource` với `.limit(maxBatchSize + 1)` mỗi collection + `db.getAll` point lookup).
- **Input Bounds:**
  - `ownerId` (bắt buộc, cô lập tuyệt đối per-UID)
  - `windowStartMs <= windowEndMs`, `asOfMs` (mặc định `windowEndMs` để rerun trên cùng snapshot hoàn toàn idempotent)
  - `maxBatchSize` (mặc định `20_000`, giới hạn `1..100_000`)
  - `slaMs` (mặc định `300_000` ms), `observedBalanceToleranceMinor` (mặc định `0`)
- **Output Contract (`PeriodicAuditReport` — 100% Redacted, 0 PII, `readOnly: true`):**
  - Trường chính: `schemaVersion: 1`, `readOnly: true`, `correlationId`, `ownerIdHash` (SHA-256 16 hex), `windowStartMs`, `windowEndMs`, `asOfMs`, `maxBatchSize`, `partial`, `ledgerBalanceCheckSkippedPartial`, `truncatedCollections`, `counts`, `oldestPendingInboxAgeMs`, `oldestPendingOutboxAgeMs`, `hasDiscrepancies`, `alertRecommended`, `discrepancies[]`, `resumeCursors`.
  - 5 loại sai lệch phát hiện (`action: "REVIEW_ONLY"`, **không tự sửa tiền**):
    1. `missingCanonicalTx`: inbox `PROCESSED` hoặc `serverSourceEvent` có/thiếu `linkedTransactionId` không tồn tại trong `canonicalTransactions`.
    2. `duplicateSourceEvent`: trùng `sourceEventKey` (`providerEventKey`) hoặc `externalTransactionId` trong `canonicalTransactions` (bỏ qua `rejected`).
    3. `walletBalanceDrift`: chênh lệch `opening + sum(posted deltas)` vs `wallet.balanceMinor` (bỏ qua bản ghi `balanceObservationSkippedStale: true`, tạm hoãn kiểm tra tổng nếu `canonicalTransactions` bị cắt bởi `maxBatchSize`) hoặc lệch `observedBankBalanceMinor` gần nhất.
    4. `stuckInboxOverSla`: `PENDING_PROCESSING` / `FAILED_RETRYABLE` / `RECEIVED` / `VALIDATED` có `asOfMs - receivedAtMs > slaMs`.
    5. `orphanedOutbox`: `notification_outbox` tham chiếu `transactionId` không tồn tại, hoặc kẹt `DISPATCHING` (hết lease/quá SLA) / `FAILED_RETRYABLE` (quá `nextRetryAtMs`/quá SLA).

---

## 6. Bảng ánh xạ Mã lỗi Chuẩn (`HttpsError` <-> Client `AppException` / `DomainFailure`)

| Firebase `FunctionsErrorCode` | HTTP Status tương đương | Ý nghĩa nghiệp vụ | Retryable? | Hành động khuyến nghị ở Client |
|---|---|---|---|---|
| `unauthenticated` | `401` | Thiếu hoặc hết hạn Firebase ID Token | Không (sau refresh thất bại) | Yêu cầu đăng nhập lại |
| `invalid-argument` | `400` | Sai schema, vượt độ dài, key ngoài allowlist, mã ngân hàng không hỗ trợ | Không | Sửa dữ liệu nhập theo thông báo |
| `failed-precondition` | `400` | `REQUIRES_RECENT_LOGIN`, `FAMILY_OWNER_TRANSFER_REQUIRED`, `ACCOUNT_DELETION_IN_PROGRESS`, token `< 16`, mã mời thu hồi/hết hạn/hết lượt, connection đã ngắt | Có điều kiện | Thực hiện bước điều kiện (re-auth, chuyển trưởng nhóm, kết nối lại) |
| `permission-denied` | `403` | Sai chủ sở hữu ví/kết nối/tài khoản, `ACCOUNT_ALREADY_LINKED_OTHER_USER`, chưa xác minh email cho targeted invite, user bị cấm khỏi nhóm | Không | Dừng thao tác, kiểm tra quyền sở hữu / xác minh email |
| `not-found` | `404` | Không tìm thấy `familyId`, `inviteCode`, hoặc route HTTP sai | Không | Làm mới danh sách / kiểm tra mã |
| `aborted` | `409` | `DELETION_IN_PROGRESS`, `STALE_DELETION_LEASE`, xung đột transaction | Có (sau backoff) | Đợi tiến trình đang chạy hoặc đọc lại trạng thái |
| `resource-exhausted` | `429` | Vượt ngưỡng `assertPerUidRateLimit` hoặc brute-force `family_invite_rate_limits` | Có (sau `60s`) | Backoff tối thiểu 60 giây |
| `unavailable` | `503` | Lỗi tạm thời tới `my.sepay.vn` hoặc `DURABLE_INBOX_UNAVAILABLE` | Có | Retry với exponential backoff |
| `internal` | `500` | Lỗi nội bộ không mong muốn hoặc kiểm tra xóa sạch thất bại | Có hạn chế | Ghi correlationId redacted và cho phép thử lại |

---

## 7. Chính sách Tương thích Ngược & Phiên bản Schema (`Versioning & Compatibility Policy`)

1. **Nguyên tắc mở rộng Additive-Only trên Callable & HTTP Response:**
   - Server **chỉ được thêm** trường mới tùy chọn vào response JSON; không đổi tên, đổi kiểu dữ liệu hoặc xóa trường hiện có (`ok`, `connectionId`, `accountMasked`, `status`, `incomplete`, `hasMore`, `verifiedClean`, `authDeleted`, `inviteCode`, v.v.) khi chưa hết chu kỳ deprecation.
   - Client (`BankReconciliationResult.fromMap`, `FamilyRepositoryImpl`, `NotificationsRepositoryImpl`) luôn đọc an toàn với fallback mặc định (ví dụ `hasMore` fallback về `incomplete` nếu thiếu).
2. **Allowlist & Forward Compatibility ở Request Boundary:**
   - Các callable bảo mật cao (`verifyAndLinkBankConnection`, `disconnectBankConnection`, `migrateLegacySePayToken`, `reconcileBankConnectionViaApi`, `deleteUserAccountData`) dùng `assertAllowedKeys` chặn chặt trường lạ để ngăn Mass Assignment; mọi tham số mới phải được cập nhật đồng bộ trong `API_CONTRACTS.md` và allowlist server **trước** khi client phát hành payload mới.
3. **Tương thích Schema Firestore & Dual-Read:**
   - `transactions` ghi `schemaVersion: 2` cùng cặp trường `occurredAt` (`Timestamp`) + `occurredAtMs` (`number`) để cả client cũ, client mới và worker đều đọc chính xác (`firestoreStore.ts` hỗ trợ cả `Timestamp` và epoch ms).
   - `server_bank_connections` hỗ trợ cả `lastSyncedExternalTxId` và `lastReconciledExternalTxId`, cũng như trạng thái `connected` / `active` và `consentEnabled !== false`.
   - `notification_outbox` hỗ trợ cả trạng thái legacy `"PENDING"` và trạng thái chuẩn `"PENDING_DELIVERY"` trong cùng lease sweeper.
   - `users/{uid}/consents/sepay_api` được dọn an toàn qua `migrateLegacySePayToken` mà không làm gãy client chưa nâng cấp ngay (vẫn xóa sạch khi user đăng nhập phiên bản mới).
4. **Quy trình Nâng phiên bản Breaking Change (nếu cần):**
   - Không tái sử dụng tên callable khi thay đổi semantics không tương thích; xuất callable mới theo tên/hậu tố phiên bản (ví dụ `*V2`), duy trì endpoint cũ tối thiểu qua một chu kỳ hỗ trợ app (`>= 90` ngày sau khi force-update / rollout tối thiểu đạt ngưỡng `RELEASE_READINESS.md`), và ghi nhận mục thay đổi trong `MIGRATION_DRY_RUN_REPORT.md`.
