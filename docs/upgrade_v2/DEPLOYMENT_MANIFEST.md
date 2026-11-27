# LIFE OS — DEPLOYMENT MANIFEST, COMPATIBILITY MATRIX, SECRET INVENTORY & RETENTION POLICY (`X13.01`, `X13.02`, `X02.05`, `X02.06`, `X05.04`, `X15.01`)

- **Phạm vi tài liệu:** Wave W6 (`Env-Compat-Retention-Backend`)
- **Nhánh baseline:** `agy/v3.27.4-security-stabilization` (baseline `ea46c8d`)
- **Trạng thái thực thi đám mây (Cloud Rollout Status):**
  - **Local Emulator & Unit Verification:** `READY / AUTOMATED`
  - **`X13.03` Live Firebase Staging Deployment:** `BLOCKED` / `NOT RUN` (`allow_firebase_staging_deploy: false`, `staging_project_id: ""` trong `docs/upgrade_v2/state/owner_approvals.json`)
  - **`X13.04` Production Rollout:** `BLOCKED` / `NOT RUN` (`allow_firebase_prod_deploy: false`)

---

## 1. Ma trận Cô lập Môi trường (`X13.01` — Environment Isolation Matrix)

| Thuộc tính cô lập | Local Emulator (Dev/Test) | Staging (Pre-Production — `X13.03`) | Production (`life-os-vn-2026`) |
|---|---|---|---|
| **Firebase Project ID** | Tiền tố bắt buộc `demo-*` (mặc định `demo-life-os` trong `.firebaserc`) | ID riêng được chủ sở hữu cấp qua `owner_approvals.json` (`staging_project_id`, khác `demo-*` và khác `life-os-vn-2026`) | `life-os-vn-2026` (`firebase.json`, `lib/firebase_options.dart`) |
| **Cổng & Runtime** | Auth `0.0.0.0:9199`, Firestore `0.0.0.0:8188`, Functions `127.0.0.1:5001`, UI `127.0.0.1:4100`, `singleProjectMode: true` (`firebase.json`) | Google Cloud / Firebase Spark-or-Blaze dự án Staging vùng `asia-southeast1` | Google Cloud / Firebase Production vùng `asia-southeast1` |
| **IAM & Service Accounts** | Không dùng credential cloud; Emulator bỏ qua IAM thật khi chạy local | Service Account riêng của dự án Staging (least-privilege, tuyệt đối không cấp quyền chéo sang `life-os-vn-2026`) | Service Account riêng của `life-os-vn-2026`, tách biệt quyền deploy và runtime Functions |
| **Secret Manager** | Giá trị test giả lập cục bộ trong unit/emulator test (không nạp secret thật) | Secret Manager riêng trên dự án Staging (`SEPAY_WEBHOOK_SECRET` sandbox) | Secret Manager trên `life-os-vn-2026` (`defineSecret("SEPAY_WEBHOOK_SECRET")` trong `functions/src/index.ts`) |
| **Dữ liệu & Fixture** | Dữ liệu tổng hợp (`synthetic fixtures`), tuyệt đối 0 PII/ngân hàng thật | Chỉ dùng dữ liệu tổng hợp & tài khoản sandbox (`no actual banking credential without permission`) | Dữ liệu người dùng thật, che mặc định qua `PrivacyMaskFormatter` & hash telemetry |
| **Cổng Preflight Fail-Closed** | `python scripts/firebase_env_preflight.py --target emulator --project demo-lifeos-test --json` $\rightarrow$ exit `0` | Chặn mặc định (exit `2`) nếu thiếu `--allow-cloud`, thiếu `allow_firebase_staging_deploy=true`, hoặc `staging_project_id` trống/không khớp | Chặn tuyệt đối mặc định (exit `2`) nếu thiếu `--allow-cloud` hoặc `allow_firebase_prod_deploy=false` |

### Quy tắc thực thi `scripts/firebase_env_preflight.py`
1. **Emulator (`--target emulator`, mặc định):** bắt buộc `--project` khởi đầu bằng `demo-` và không trùng bất kỳ Production Project ID nào phát hiện trong `firebase.json` (`life-os-vn-2026`). Vi phạm trả mã thoát `1`.
2. **Staging / Production (`--target staging|production`):**
   - Kiểm tra tách biệt Project ID (cấm dùng `demo-*`; Staging cấm trùng Production; Production cấm trùng `staging_project_id`). Vi phạm trả mã thoát `1`.
   - Kiểm tra khóa an toàn chủ sở hữu: bắt buộc cờ `--allow-cloud` **VÀ** đọc `docs/upgrade_v2/state/owner_approvals.json` (xác minh `allow_firebase_staging_deploy == true` + khớp `staging_project_id` đối với staging; `allow_firebase_prod_deploy == true` đối với production). Bất kỳ điều kiện nào chưa mở đều từ chối fail-closed với mã thoát `2`.
3. **Kiểm tra vệ sinh kho mã nguồn (Tracked Secret Scan):** quét `git ls-files` và `git diff --cached --name-only` đảm bảo không có tệp `.env` (trừ `.env.example`), `*service-account*.json`, `key.properties` (trừ `.example`), `*.pem`, `*.p12`, `*.jks`, `*.keystore`, hoặc JSON chứa `"type": "service_account"` / private key bị tracked trong working tree (vi phạm trả mã thoát `1`).
4. **Đầu ra & Audit:** in rõ `target`, `project_id`, `git.branch`, `git.sha`, trạng thái `working_tree_secrets`, `owner_approvals`, và hỗ trợ `--json` cho CI/CD.

---

## 2. Kế hoạch Tương thích & Lộ trình Expand-Contract (`X13.02`)

### 2.1. Ma trận Tương thích Phiên bản

| Thành phần hạ tầng | Client cũ (`v3.27.1–v3.27.3`, `pubspec.yaml` `3.27.3+48`) | Client mới (`v3.27.4+`, nhánh `agi/v3.27.4-security-stabilization`) | Chiến lược bảo toàn tương thích |
|---|---|---|---|
| **Firestore Security Rules (`firestore.rules` — 80 `match` scopes)** | Tương thích đọc/ghi dữ liệu cá nhân & nhóm thông thường; các giao dịch thủ công/provisional cũ không có trường provenance server vẫn tạo được nếu thỏa `amountMinor > 0`, `currencyCode == 'VND'`, `isActiveOwner`. **Lưu ý:** client quá cũ cố tạo `medications`/`health_logs`/`medical_profiles` hoặc tự gắn `verified`/`observedBalanceMinor` sẽ bị chặn (`allow create, update: if false`). | Khớp 100% các bất biến `SEC-05/06`, `FIN-01` (linked `adjustment`/`refund`/`reversal`), `BANK-09` (`PaymentOrderVerificationSource` trừ `verifiedByProvider`), và kiểm tra `account_deletion_tombstones` (`isAccountFrozenForDeletion`). | Giữ đọc/xóa cho legacy health paths (Play policy); không xóa trường cũ đột ngột khi client v3.27.3 còn hoạt động. |
| **Cloud Functions Gen 2 (`asia-southeast1`, Node 22)** | Các callable `verifyAndLinkBankConnection`, `disconnectBankConnection`, `migrateLegacySePayToken`, `reconcileBankConnectionViaApi`, `createFamilyInvite`, `previewFamilyInvite`, `joinFamilyByInvite`, `revokeFamilyInvite`, `deleteUserAccountData` giữ nguyên tên hàm & hợp đồng payload cốt lõi. | Hỗ trợ thêm cờ `LIFEOS_ENFORCE_APP_CHECK` (tắt mặc định ở monitor/dev, bật `true` sau khi quan sát App Check 48h), `discoveredFamilies` (`DEL-06`), `requireAuthDeletion`, `AccountDeletionPhase`, và telemetry/retention checkpoint (`X05.04`, `X15.01`). | Deploy theo pha **Expand**: chấp nhận field tùy chọn mới ở request (`assertAllowedKeys`), giữ backward compatibility với `deleteServerOnlyUserAccountData` và trigger `onUserAccountDocumentDeleted`. |
| **24 Composite Indexes (`firestore.indexes.json`)** | Truy vấn lịch sử giao dịch, ngân sách, việc làm, ghi chú, chợ/tủ lạnh, tiện ích đã có đầy đủ index tương ứng. | Bổ sung đầy đủ index cho `server_bank_connections` (2), `notification_outbox` (4), `sepay_webhook_inbox` (3) phục vụ đối soát, thu hồi lease, retry backoff và retention purge. | **Bắt buộc tạo và chờ toàn bộ 24 index ở trạng thái `READY`** trước khi deploy Rules/Functions mới dùng truy vấn đó. |
| **Schema & Backup (`v1`–`v4`)** | Đọc/ghi `UserModel` (`schemaVersion: 2`), `TransactionModels` (`schemaVersion: 2`), hỗ trợ đọc backup `v1`–`v4`. | `LifeOsBackupRestoreEngine` (`schemaVersion: 2`, `min: 1`, fail-closed nếu `schemaVer > currentSchemaVersion`), `BackupArchiveCodec` bắt buộc xuất chuẩn **`LIFEOS_BACKUP_V4`** (`PBKDF2-HMAC-SHA256` 210.000 vòng + `AES-256-GCM`), `PersonalAlarmStore` cách ly `v1` vào `lifeos_personal_alarms_legacy_quarantine_v1`. | Reader chấp nhận `v1`–`v4` (chỉ đọc legacy, cấm xuất mới `< v4`). Không cho phép downgrade schema ngược chiều. |

### 2.2. Kiểm kê 24 Composite Indexes (`firestore.indexes.json`)

1. `transactions` (`monthKey ASC`, `occurredAt DESC`)
2. `transactions` (`verification ASC`, `occurredAt DESC`)
3. `transactions` (`walletId ASC`, `occurredAt DESC`)
4. `transactions` (`categoryName ASC`, `occurredAt DESC`)
5. `transactions` (`kind ASC`, `occurredAt DESC`)
6. `transactions` (`softWindowFingerprint ASC`, `occurredAt DESC`)
7. `transactions` (`direction ASC`, `occurredAt DESC`)
8. `ledger_audits` (`walletId ASC`, `createdAt DESC`)
9. `budgets` (`monthKey ASC`, `limitMinor DESC`)
10. `tasks` (`status ASC`, `dueAt ASC`)
11. `tasks` (`assigneeId ASC`, `dueAt ASC`)
12. `grocery_items` (`inFridgeStorage ASC`, `expiryDate ASC`)
13. `life_notes` (`isPinned DESC`, `updatedAt DESC`)
14. `utility_readings` (`monthKey ASC`, `recordedAt DESC`)
15. `financial_notifications` (`direction ASC`, `occurredAt DESC`)
16. `server_bank_connections` (`accountNumber ASC`, `status ASC`)
17. `server_bank_connections` (`bankCode ASC`, `accountNumber ASC`, `status ASC`)
18. `notification_outbox` (`state ASC`, `updatedAt ASC`)
19. `notification_outbox` (`state ASC`, `nextRetryAtMs ASC`)
20. `notification_outbox` (`state ASC`, `leaseExpiresAtMs ASC`)
21. `notification_outbox` (`state ASC`, `createdAtMs ASC`)
22. `sepay_webhook_inbox` (`state ASC`, `receivedAtMs ASC`)
23. `sepay_webhook_inbox` (`state ASC`, `nextRetryAtMs ASC`)
24. `sepay_webhook_inbox` (`ownerId ASC`, `receivedAtMs ASC`)

*(Lưu ý thiết kế truy vấn: `recoverStaleAccountDeletionJobs` sử dụng truy vấn đơn trường `expiresAtMs <= nowMs`, `status == ...`, `phase == ...` trên `account_deletion_jobs` và `account_deletion_tombstones`, không yêu cầu composite index bổ sung ngoài single-field index mặc định của Firestore.)*

### 2.3. Thứ tự Triển khai An toàn (Safe Expand-Contract Rollout Sequence)

```text
[0] Preflight Gate (X13.01) -> [1] Composite Indexes READY -> [2] Expand Cloud Functions
 -> [3] Firestore Security Rules -> [4] Firebase Hosting -> [5] Staged Client Rollout -> [6] Contract Old Paths
```

1. **Bước 0 — Preflight & Backup Snapshot:** Chạy `scripts/firebase_env_preflight.py` với `--target` tường minh; xác nhận `owner_approvals.json` đã được chủ sở hữu mở đúng môi trường đích; chụp snapshot baseline.
2. **Bước 1 — Provision & Chờ `READY` 24 Composite Indexes:** Triển khai `firestore.indexes.json` trước tiên; **chờ toàn bộ 24/24 composite indexes chuyển sang trạng thái `READY`** trước khi chuyển bước để tránh lỗi `FAILED_PRECONDITION: The query requires an index` ở runtime.
3. **Bước 2 — Triển khai Cloud Functions Gen 2 Tương thích Ngược (Expand):** Deploy `functions/` lên vùng `asia-southeast1` với `LIFEOS_ENFORCE_APP_CHECK=false` ở pha monitor ban đầu; giữ nguyên chữ ký callable và hỗ trợ đồng thời dữ liệu cũ/mới; xác minh Secret Manager (`SEPAY_WEBHOOK_SECRET`) qua `requireServerSecret` fail-closed.
4. **Bước 3 — Triển khai `firestore.rules`:** Áp dụng 80 `match` scopes bảo toàn tính bất biến sổ cái (`ledger_audits`, `transactions`, `wallets`), khóa ghi legacy health (`medications`/`health_logs`/`medical_profiles`), và chặn ghi khi tồn tại `account_deletion_tombstones`.
5. **Bước 4 — Triển khai Firebase Hosting (`web/`):** Build `flutter build web --release` và deploy tài sản tĩnh (`web/privacy-policy.html`, `web/delete-account.html`, `web/index.html`, rewrite `/webhooks/sepay` -> `sepayWebhook`) để URL pháp lý công khai hoạt động trước khi phát hành client.
6. **Bước 5 — Phát hành Client Theo Giai đoạn (Staged Rollout):** Phát hành Play Internal / Beta $\rightarrow$ 10% $\rightarrow$ 50% $\rightarrow$ 100% và kênh GitHub Signed OTA (`v*` tag). Nếu phát hiện client cũ (`< v3.27.4`) không thể ghi an toàn vào đường dẫn mới, kích hoạt thông báo nâng cấp / tắt tính năng có kiểm soát phía server thay vì nới lỏng Rules. Sau 48h App Check monitor sạch trên Staging/Prod mới bật `LIFEOS_ENFORCE_APP_CHECK=true`.
7. **Bước 6 — Thu gọn Pha Contract (Sau Cửa sổ Grace):** Chỉ sau khi tỷ lệ client nâng cấp đạt ngưỡng an toàn và xác nhận telemetry 0 lỗi tương thích, tiến hành dọn các nhánh tương thích legacy (ví dụ bản ghi inbox không có `expiresAtMs` đã quá hạn TTL, nhánh migration token legacy `migrateLegacySePayToken`).

### 2.4. Nguyên tắc Rollback & Forward-Fix
- **Không hạ cấp schema gây mất dữ liệu:** Khi gặp lỗi sau bước 5, chỉ rollback mã client/Functions hoặc chuyển `LIFEOS_ENFORCE_APP_CHECK=false` (monitor), **tuyệt đối không** xóa trường đã ghi mới hay hạ cấp backup v4.
- **Sửa lỗi dữ liệu theo Forward-Fix:** Sử dụng `accountDeletion.ts` (`recoverStaleAccountDeletionJobs`) và `reconciliationAudit.ts` (chỉ đọc, `REVIEW_ONLY`, `correlationId`) để nối lại tiến trình từ checkpoint có `leaseEpoch` chống ghi đè.

---

## 3. Kiểm kê Bí mật & Quản lý Khóa (`X02.05` — Secret & Key Inventory)

### 3.1. Phân loại Tài sản Cấu hình Công khai vs Bí mật Máy chủ / Ký số

| Nhóm phân loại | Thành phần cụ thể | Vị trí lưu trữ | Mức nhạy cảm | Quy tắc bảo vệ & Tách môi trường |
|---|---|---|---|---|
| **Public App Config (C0 — Không phải Secret)** | `DefaultFirebaseOptions` (`apiKey`, `appId`, `messagingSenderId`, `projectId: 'life-os-vn-2026'`, `authDomain`, `storageBucket`), `android/app/google-services.json`, `ios/Runner/GoogleService-Info.plist` | Trong repo client (`lib/firebase_options.dart`, `android/app/`, `ios/Runner/`) | C0 (Public identifier) | Cho phép nằm trong bundle app; mọi truy cập dữ liệu được bảo vệ bởi Auth, Firestore Rules (`firestore.rules`) và Firebase App Check. Dự án Staging dùng file/options riêng, không dùng chung với `life-os-vn-2026`. |
| **Public Cert Pin Metadata (C0)** | SHA-256 certificate fingerprints cho kênh OTA & Play | `android/signing/expected_certs.json` & GitHub `vars.LIFEOS_GITHUB_RELEASE_CERT_SHA256` | C0 (Public digest) | Chỉ chứa mã băm công khai để xác minh chữ ký APK (`scripts/verify_apk_signature.sh` / `.ps1`), không chứa khóa bí mật. |
| **Webhook HMAC Secret (C4)** | `SEPAY_WEBHOOK_SECRET` | Firebase Secret Manager (`defineSecret("SEPAY_WEBHOOK_SECRET")` tại `functions/src/index.ts`) | **C4 — Critical** | Độ dài tối thiểu `>= 16` ký tự; kiểm tra fail-closed bằng `requireServerSecret` (`requestGuards.ts`) và `verifySePayWebhookSignature` (`security.ts`, trả `500 MISSING_SECRET`). Cấm in vào log/error; tách riêng giữa Emulator, Staging sandbox và Production. |
| **User SePay REST Token (C4)** | `sepayApiToken` (token cá nhân của người dùng khi đối soát) | Thiết bị: Android Keystore AES-256-GCM (`NativeSecureVaultBridge`); Server: chỉ nhận qua HTTPS Callable, **không lưu vào Firestore `users/{uid}`** | **C4 — Critical** | Firestore Rules dòng 594 & 654 chặn tuyệt đối trường `apiToken` trong `consents` và `bank_connections`. Token legacy được dọn qua `migrateLegacySePayToken` (chỉ lưu fingerprint SHA-256 rút gọn 16 ký tự). |
| **AI Provider Key (C4 — BYOK)** | `GEMINI_API_KEY` (tùy chọn do người dùng tự cấu hình nếu bật Cố vấn Gemini) | Chỉ lưu cục bộ trên thiết bị người dùng (không commit repo, không nhúng vào `firebase_options.dart` hoặc Cloud Functions env mặc định) | **C4 — Critical** | Nếu triển khai proxy backend trong tương lai, bắt buộc nạp qua Firebase Secret Manager + `requireServerSecret` và chỉ gọi `https://generativelanguage.googleapis.com` qua `validateHttpsAllowlistedUrl`. |
| **Android Release Signing Key (C4)** | `LIFEOS_RELEASE_KEYSTORE_BASE64`, `LIFEOS_RELEASE_STORE_PASSWORD`, `LIFEOS_RELEASE_KEY_ALIAS`, `LIFEOS_RELEASE_KEY_PASSWORD` (`android/key.properties` gitignored) | GitHub Repository Secrets (chỉ nhánh tag `refs/tags/v*`) hoặc máy chủ ký offline của chủ sở hữu | **C4 — Critical** | `android/app/build.gradle.kts` fail-closed khi `LIFEOS_REQUIRE_RELEASE_SIGNING=true` hoặc `CI=true` mà thiếu keystore; cấm âm thầm fallback về debug keystore. |
| **CI Release Token (C4)** | `GH_TOKEN` (`github.token`) | GitHub Actions ephemeral token | **C4 — Restricted** | Mặc định Workflow `.github/workflows/ci.yml` đặt `permissions: contents: read`; chỉ job `publish-android-ota-release` (khi chạy tag `v*` sau khi 3 job kiểm chứng pass) mới có `contents: write`. |

### 3.2. Chính sách CI/CD, Fork PR & Luân chuyển Khóa (Rotation Policy)
- **Cô lập Fork PR (Zero Secret Exposure):** Trên `.github/workflows/ci.yml`, sự kiện `pull_request` chỉ chạy 3 job kiểm chứng (`verify-flutter-and-android-flavors`, `verify-cloud-functions`, `verify-firebase-emulator`) với `permissions: contents: read`. Job `publish-android-ota-release` chỉ kích hoạt khi `startsWith(github.ref, 'refs/tags/v')`, đảm bảo pull request từ fork **không bao giờ** tiếp cận release keystore secrets hay `contents: write`.
- **Fail-Closed Secret Validation:** Mọi secret máy chủ phải đi qua `requireServerSecret(name, value)` trong `functions/src/requestGuards.ts`; thiếu, rỗng, ngắn `< 16` ký tự hoặc mang tiền tố placeholder (`CHANGE_ME`, `replace_with`, ...) đều ném `HttpsError("failed-precondition")` mà **không bao giờ in giá trị secret** ra thông báo lỗi.
- **Rotation & Revocation:** Cờ `allow_key_rotation` trong `docs/upgrade_v2/state/owner_approvals.json` đang khóa `false`. Mọi thao tác xoay vòng/thu hồi khóa (`SEPAY_WEBHOOK_SECRET`, Upload Keystore, Google OAuth credentials) chỉ được thực hiện khi chủ sở hữu phê duyệt tường minh và phải kiểm chứng lại signature/pinning trước khi thu hồi khóa cũ.

---

## 4. Kiểm toán Ranh giới Mạng, Đầu vào & SDK (`X02.06` — Boundary Audit)

| Bề mặt ranh giới | Cơ chế phòng vệ đã triển khai & xác minh | Tệp nguồn đối chiếu |
|---|---|---|
| **Outbound HTTPS & Anti-SSRF (Backend)** | `validateHttpsAllowlistedUrl(rawUrl, allowedHosts)` + `isPrivateOrReservedIp` + `fetchAllowlistedHttpsWithTimeout` (`redirect: "error"`, `AbortSignal.timeout`): chỉ chấp nhận `https://` cổng mặc định 443, tên miền nằm trong allowlist; chặn `http://`, `file://`, `javascript:`, userinfo (`user:pass@`), ký tự điều khiển/CRLF, `localhost`, `.internal`, `.local`, mọi địa chỉ IP trực tiếp kể cả IPv4/IPv6 nội bộ & metadata (`127.0.0.1`, `169.254.169.254`, `10.x`, `172.16.x`, `192.168.x`, `100.64.x`, `::1`, `fe80::`, `fc00::`, `::ffff:127.0.0.1`, dạng số nguyên/hex). | `functions/src/requestGuards.ts`, `functions/src/index.ts` |
| **Payload Size, Schema & MIME Safety (Backend)** | `assertAllowedKeys`, `assertBoundedString`, `assertOptionalBoolean`, `assertBoundedPayloadSize` (mặc định `<= 64 KB`), `assertAllowedMimeType` (chỉ cho phép MIME trong allowlist, chặn `text/html`, `image/svg+xml`, `application/javascript`, CRLF header injection), `assertSafeContentInput`. Webhook SePay giới hạn `MAX_WEBHOOK_BODY_BYTES = 64 * 1024`, `MAX_TIMESTAMP_SKEW_SECONDS = 300`, HMAC-SHA256 constant-time (`crypto.timingSafeEqual`). | `functions/src/requestGuards.ts`, `functions/src/security.ts` |
| **TLS Chuẩn (Không tắt kiểm tra chứng chỉ)** | Android `network_security_config.xml` khóa `<base-config cleartextTrafficPermitted="false" />`. Không có cờ bỏ qua TLS (`badCertificateCallback` hay `NODE_TLS_REJECT_UNAUTHORIZED=0`) trong mã nguồn sản xuất. | `android/app/src/main/res/xml/network_security_config.xml` |
| **Android Exported Components & Native Bridges** | `android:allowBackup="false"`, `FileProvider` đặt `exported="false"` + `grantUriPermissions="true"`, `LifeOsWidgetActionReceiver` đặt `exported="false"`, `BankNotificationListenerService` giới hạn bởi `android.permission.BIND_NOTIFICATION_LISTENER_SERVICE`. `LifeOsBridgeSecurity` kiểm tra `isAllowedExternalUrl` (chỉ HTTPS; chỉ cho loopback HTTP khi `allowDebugLoopbackHttp=true`), `resolveSafeCacheExportFile` & `resolveSafeOtaApkFile` chống path traversal (`..`, `/`, `\`, null byte), và session generation fencing theo UID. | `android/app/src/main/AndroidManifest.xml`, `android/app/src/main/kotlin/vn/lifeos/app/life_os/LifeOsBridgeSecurity.kt` |
| **Web Hosting XSS / CSRF Context** | `sepayWebhook` cấu hình `cors: false` và xác thực chữ ký HMAC-SHA256 (`X-SePay-Signature` + `X-SePay-Timestamp`). Trang tĩnh `web/privacy-policy.html` và `web/delete-account.html` không gọi API đột biến không xác thực (biểu mẫu web tạo email `mailto:support@lifeos.vn` để xác minh chính chủ qua email đã đăng ký). | `functions/src/index.ts`, `web/privacy-policy.html`, `web/delete-account.html`, `web/index.html` |

---

## 5. Chính sách Retention Cleanup, Portability & Telemetry (`X05.04`, `X15.01`)

### 5.1. Chính sách TTL & Quét Dọn Theo Lô Có Giới Hạn (`X05.04`)

| Collection / Kho lưu trữ | Chính sách TTL / Thời hạn giữ | Lịch quét & Giới hạn lô (`Batch Bound`) | Cơ chế Resumable, Phạm vi UID & Dead-Letter |
|---|---|---|---|
| **`account_deletion_jobs` & `account_deletion_tombstones`** | `DEFAULT_RETENTION_TTL_MS = 30 ngày` (`accountDeletion.ts`). Tombstone ở trạng thái `deleting` khóa mọi ghi từ client (`firestore.rules`) cho tới khi hoàn tất xóa chuyển sang `deleted` và hết hạn TTL. | `recoverStaleAccountDeletions` chạy mỗi **15 phút** (`maxInstances: 1`, vùng `asia-southeast1`). `recoverStaleAccountDeletionJobs` kẹp chặt `batchLimit` vào `[1, 400]` (`MAX_RETENTION_CLEANUP_BATCH_SIZE = 400` < giới hạn 500 của Firestore WriteBatch). | **Phạm vi UID:** `validateScopedUid` chặn UID rỗng, `/`, `\`, `..`; `purgeServerCollectionsForOwner` và `deleteQueryInBatches` chỉ xóa bản ghi có `ownerId == uid` hoặc `uid == uid`, và xác minh `doc.id == data.uid` trước khi xóa job/tombstone hết hạn. **Resumable:** hỗ trợ `RetentionCleanupCheckpoint` (`system_retention_checkpoints/account_deletion`) + `hasMore`. **Dead-letter:** job vượt `MAX_DELETION_RECOVERY_ATTEMPTS = 10` chuyển sang `NEEDS_OPERATOR`, **không bao giờ tự động xóa**, được xuất hash ẩn danh trong `deadLetterRefHashes` và `telemetry`. |
| **`sepay_webhook_inbox`** | `INBOX_TERMINAL_TTL_MS = 7 ngày`; `INBOX_DEAD_LETTER_TTL_MS = 30 ngày` (`schema.ts`). Bản ghi quá hạn (bao gồm bản ghi cũ chưa liên kết `ownerId == null` quá `INBOX_TERMINAL_TTL_MS`) được đặt `expiresAtMs`. | `recoverPendingWebhookInboxWorker` chạy mỗi **5 phút** (`maxInstances: 1`), gọi `recoverPendingWebhookInbox(nowMs, 50)` và `purgeExpiredInboxRecords(nowMs, 100)`. | Lô giới hạn `100` docs/lần; payload terminal được rút gọn văn bản nhạy cảm (`stripText: true`), dead-letter giữ `30 ngày` phục vụ điều tra sự cố. |
| **`notification_outbox`** | Retry tối đa 5 lần với exponential backoff (`nextRetryAtMs`) trước khi chuyển `FAILED_PERMANENT` dead-letter. | `retryFailedNotificationOutboxWorker` chạy mỗi **5 phút** (`maxInstances: 1`), giới hạn `50` items/lần (`recoverNotificationOutbox`). | CAS version + lease TTL (`OUTBOX_DEFAULT_LEASE_TTL_MS = 60s`), nội dung đẩy khóa màn hình trung tính (`BANK-08`). |
| **`api_rate_limits` & `family_invite_rate_limits`** | Cửa sổ cố định có `expiresAtMs = windowStartMs + windowMs`. | Dọn sạch tức thì theo UID trong `purgeServerCollectionsForOwner` khi xóa tài khoản. | Cô lập khóa theo `{endpoint}_{uid}`. |

### 5.2. Phạm vi Export Dữ liệu Cá nhân & Xác minh Yêu cầu (`Data Portability`)
- **Phạm vi xuất (`BackupArchiveCodec` v4 & `FirestoreBackupRemoteDataSource`):**
  - Chỉ xuất các collection thuộc quyền sở hữu trực tiếp của `uid` (`users/{uid}/**`).
  - **Loại bỏ tuyệt đối** dữ liệu của thành viên khác (`ownerId`/`userId` khác), dữ liệu không gian gia đình chung (`familyId != null`, `isFamilyShared: true`, `scope: 'family'`), mọi trường secret/token (`apiToken`, `refreshToken`, `accessToken`, `sepayApiToken`, `webhookSecret`, `password`, `credential`, `privateKey`, `secretKey`, `pin`, `otp`), và các collection sức khỏe legacy không còn phục vụ (`medications`, `health_logs`, `medical_profiles`).
  - Đặt `attachmentsIncluded: false` và bỏ `localAttachmentPath` vì tệp `.enc` được mã hóa phần cứng bằng Android Keystore gắn thiết bị (`docs/upgrade_v2/BACKUP_RESTORE_DRILL_REPORT.md`).
  - Hỗ trợ **export sau khi rời nhóm gia đình**: người dùng vẫn xuất được toàn bộ dữ liệu tài chính cá nhân thuộc `uid` mà không mang theo dữ liệu quỹ chung của nhóm đã rời.
- **Xác minh danh tính khi xóa/hỗ trợ:**
  - Trong ứng dụng: bắt buộc đăng nhập lại gần đây `<= 5 phút` (`RECENT_LOGIN_MAX_AGE_SECONDS = 300`, `assertRecentAuthTime`) và kiểm tra điều kiện chuyển quyền trưởng nhóm (`FAMILY_OWNER_TRANSFER_REQUIRED`).
  - Qua Web (`https://life-os-vn-2026.web.app/delete-account.html`): người dùng gửi email xác minh chính chủ từ địa chỉ email đã đăng ký tới `support@lifeos.vn` (SLA tối đa 7 ngày làm việc).

### 5.3. Chuẩn Telemetry Có Cấu trúc Không PII (`X15.01`)
- Hàm chuẩn `buildRedactedTelemetryEvent` + `hashTelemetryActor` trong `functions/src/requestGuards.ts` đảm bảo mọi sự kiện log/telemetry backend đều mang:
  - `schemaVersion: 1`, `timestampMs`, `correlationId` (liên kết xuyên suốt request -> inbox/queue -> ledger/committed -> outbox/cleanup), `eventCode`, `status`, `stage` (`queue` | `committed` | `dead_letter` | `cleanup` | `auth` | `security`), `latencyMs`, `retryCount`, `environment`, `serviceVersion`, `actorHash` (SHA-256 rút gọn 16 ký tự hex, không lưu raw `uid`).
  - **Loại bỏ đệ quy 100%** các khóa nhạy cảm (`amount`, `amountMinor`, `otp`, `token`, `secret`, `email`, `phone`, `rawBody`, `bankAccount`, `password`, `authorization`, `uid`, `ownerId`, ...) cùng các chuỗi chứa email/Bearer token/dãy số dài trong `metadata`, đồng thời loại bỏ ký tự điều khiển `\r\n` chống log injection.
- Kết hợp với `reconciliationAudit.ts` (`redactAuditIdentifier`), hệ thống cho phép truy vết lỗi từ `correlationId` và phân biệt trạng thái `queue` vs `committed` vs `dead_letter` mà không làm lộ PII tài chính.

---

## 6. Bằng chứng Kiểm chứng & Trạng thái Hạng mục (`W6`)

| Hạng mục | Trạng thái kỹ thuật hiện tại | Bằng chứng kiểm chứng cục bộ |
|---|---|---|
| **`X13.01` [P0] Environment Isolation** | **Hoàn tất tầng script & cấu hình local** (`VERIFIED_AUTOMATED` trên emulator/preflight; cloud target khóa fail-closed) | `scripts/firebase_env_preflight.py` (pass `--target emulator --project demo-lifeos-test --json` exit `0`; chặn `--target production --project lifeos-prod` exit `2`; chặn `--target staging` exit `2`; chặn `--target emulator --project life-os-vn-2026` exit `1`). |
| **`X13.02` [P0] Compatibility Plan** | **Hoàn tất tài liệu & đối chiếu code/indexes/Rules** | `docs/upgrade_v2/DEPLOYMENT_MANIFEST.md` đối chiếu trực tiếp `firestore.indexes.json` (24 indexes), `firestore.rules` (80 scopes), `functions/src/index.ts`, `pubspec.yaml` (`3.27.3+48`), `MIGRATION_DRY_RUN_REPORT.md`, `BACKUP_RESTORE_DRILL_REPORT.md`. |
| **`X02.05` Secret & Key Management** | **Hoàn tất kiểm kê & `requireServerSecret` fail-closed** | `functions/src/requestGuards.ts` + `functions/src/test/env_security_retention.test.ts` (thiếu/rỗng/ngắn/placeholder fail-closed, 0 rò rỉ giá trị secret); `ci.yml` tách `pull_request` read-only khỏi `refs/tags/v*` release secrets. *(Gitleaks/osv-scanner CI workflow do owner/team CI phụ trách ở `X12.02`.)* |
| **`X02.06` Network/Input/SDK Boundary** | **Hoàn tất helper backend & đối chiếu boundary Android/Web** | `validateHttpsAllowlistedUrl`, `isPrivateOrReservedIp`, `assertBoundedPayloadSize`, `assertAllowedMimeType`, `assertSafeContentInput`, `fetchAllowlistedHttpsWithTimeout` trong `requestGuards.ts` + unit tests chặn HTTP, SSRF (`127.0.0.1`, `169.254.169.254`, `10.x`, `192.168.x`, IPv6/mapped), payload `> 64 KB`, MIME nguy hiểm. |
| **`X05.04` Retention Cleanup & Portability** | **Hoàn tất kiểm toán & siết lô `<= 400` + checkpoint + scope** | `functions/src/accountDeletion.ts` (`MAX_RETENTION_CLEANUP_BATCH_SIZE = 400`, `validateScopedUid`, `RetentionCleanupCheckpoint`, `deadLetterRefHashes`) + unit tests `env_security_retention.test.ts` & `account_deletion.test.ts`. |
| **`X15.01` Structured Telemetry** | **Hoàn tất helper chuẩn zero-PII** | `buildRedactedTelemetryEvent` & `hashTelemetryActor` trong `requestGuards.ts`, tích hợp vào `recoverStaleAccountDeletionJobs` + unit tests scrubbing PII/financial keys & `correlationId`. |
| **`X13.03` Live Staging Execution** | **`BLOCKED` / `NOT RUN`** | Giữ nguyên khóa an toàn trong `docs/upgrade_v2/state/owner_approvals.json` (`allow_firebase_staging_deploy: false`, `staging_project_id: ""`). Tuyệt đối không deploy cloud khi chưa có phê duyệt của chủ sở hữu. |
