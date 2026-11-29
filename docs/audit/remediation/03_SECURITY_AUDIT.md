# 03 — Security & Privacy Audit Report (`SEC-001..008`, `FAM-001..008`, `PRIV-001..006`)

- **Commit xác minh:** `dcac1f5` (`GATE-20261129-193745-FULL: PASS`)
- **Bằng chứng live emulator:** `79 / 79 PASS` (`25` Live Auth+Firestore Rules tests + `54` Cloud Functions & Firestore Emulator tests, `0` fail, `0` skip)
- **Bằng chứng Kotlin JVM Dual-Flavor:** `26 Play + 26 GitHub = 52 / 52 PASS` (`BankNotificationQueueIsolationTest`, `LifeOsBridgeSecurityTest`, `LifeOsApkSignatureVerifierTest`, `LifeOsSecureVaultUserIsolationTest`, `LifeOsWidgetVoicePolicyTest`)

## 1. Bảng Xác minh Allow / Deny (SEC & FAM)

| Hạng mục | Thực trạng tại `41ed426` | Khắc phục tại `dcac1f5` | Bằng chứng thực thi | Trạng thái |
|---|---|---|---|---|
| **SEC-001** (P0) | Client sửa được `deletionInProgress` | Server-owned `account_deletion_tombstones/{uid}`; client bị chặn sửa 7 trường lifecycle/role | `run_emulator_rules_tests.mjs` + `account_deletion.test.ts` | **VERIFIED** |
| **SEC-002** (P0) | `ledger_audits` chưa ràng buộc đủ ví/tiền tệ/biên số | Yêu cầu `existsAfter(wallets/walletId)`, `existsAfter(transactions/txId)`, `isSafeMinorAmount`, `currencyCode == 'VND'`, non-empty `operationId` | `run_emulator_rules_tests.mjs` #19, #24 (deny missing wallet, overflow, USD, empty opId) | **VERIFIED** |
| **SEC-003** (P0) | `payment_orders` chưa khóa enum/transition/delete verified | Whitelist `isClientAllowedPaymentOrderStatus`, chặn đảo trạng thái từ `expired`/`cancelled`, chặn cả `update` và `delete` trên `verifiedByProvider`/`paid_verified` | `run_emulator_rules_tests.mjs` #24 | **VERIFIED** |
| **SEC-004** (P1) | `monthly_summaries` mở rộng không schema | `isValidMonthlySummaryWrite`: regex `YYYY-MM`, `ownerId == userId`, 17 keys allowlist, chặn trường server | `run_emulator_rules_tests.mjs` #21, #24 | **VERIFIED** |
| **SEC-005** (P0) | Chưa có `firebase_app_check` | Tạo `AppCheckClientPolicy` (`firebase_config.dart`) tách Play/GitHub/Debug/Web (`isClientSdkIntegrated = false` trung thực) | `v3273_rem_calendar_gemini_appcheck_test.dart` | **BLOCKED (EXTERNAL)** |
| **SEC-006** (P0/P1) | Rủi ro cache 100 MB & session switch | `LocalCacheBoundarySpec`, `LifeOsSessionCoordinator` A→B→A wipe, non-enumerating password reset, owner-only profile validator | `v2_w2_session_cache_migration_test.dart`, `v2_w4_dashboard_finance_budgets_test.dart` | **VERIFIED** |
| **SEC-007** (P1) | Validation & SSRF / rate limit | `requireServerSecret`, `validateHttpsAllowlistedUrl` (chặn IPv4/IPv6/hex/int private IP), payload/MIME bounds, transactional rate limit | `env_security_retention.test.ts`, `family_invites.test.ts` | **VERIFIED (Local)** |
| **FAM-001** (P0) | `family_invites` `allow get: if isSignedIn()` | Khóa `allow get`: đích danh chỉ manager hoặc `isAuthorizedForInvite`; thường phải active/unrevoked/unexpired/not banned | `run_emulator_rules_tests.mjs` #25 (outsider/unverified/banned/revoked 403) | **VERIFIED** |
| **FAM-002** (P1) | `previewFamilyInvite` bỏ qua kiểm tra người nhận | Tái dùng `assertTargetedInviteRecipientAuthorized` với token claims thật (`email_verified`, `phone_number`) | `family_invites.test.ts` #1, #5 | **VERIFIED** |
| **FAM-003** (P1) | Rate limit không atomic | `checkAndReserveRateLimit` / `incrementRateLimitAtomic` trong `runTransaction` | `family_invites.test.ts` #6 (20 concurrent preview + 15 concurrent join: đúng 10 lọt, 0 lost update) | **VERIFIED** |
| **FAM-004** (P0) | Admin SDK thiếu tombstone check & orphan family refs | Kiểm tra `isAccountFrozenForDeletion(uid)` trên mọi method `familyInvites`; dọn & verify `pendingInvites`, `family_invites`, `availability` trong `accountDeletion.ts` | `family_invites.test.ts` #7–#8, `run_emulator_rules_tests.mjs` #25 | **VERIFIED** |
| **FAM-005** (P1) | Member bất kỳ sửa được vehicle/bill của người khác | Yêu cầu `ownerId == request.auth.uid \|\| isActiveFamilyManager(familyId)` | `run_emulator_rules_tests.mjs` #25 | **VERIFIED** |
| **FAM-006** (P1) | Creator/manager giả đồng thuận `accepted/declined` task | Chặn creator/manager gán `accepted`/`declined` khi `assigneeId != uid`; mở đủ trường hoàn thành cho assignee | `run_emulator_rules_tests.mjs` #25 | **VERIFIED** |
| **FAM-007** (P1) | Rủi ro role mồ côi & user bị ban còn trong `memberIds` | `hasValidFamilyMembershipInvariants` trên cả nhánh owner và admin | `run_emulator_rules_tests.mjs` #25 | **VERIFIED** |

## 2. Bảng Xác minh Privacy & Native Isolation (`PRIV-001..006`)

| Hạng mục | Khắc phục đã triển khai tại `dcac1f5` | Bằng chứng thực thi |
|---|---|---|
| **PRIV-001** (P0) | `FirebaseAdminFcmSender` mặc định `isNeutralMode` (`NEUTRAL_OS_PUSH_TITLE`/`BODY` + `sanitizeNeutralFcmData`), chỉ hiện chi tiết khi `rich_opt_in` | `realtime_banking.test.ts`, `v327_voice_fsm_banking_privacy_test.dart` (OS lockscreen máy thật: `NOT_RUN`) |
| **PRIV-002** (P0/P1) | `_isAudienceMatch` & `maybeSpeakBankingPushAnnouncement` fail-closed: từ chối `targetUid` null/rỗng/lệch UID | `v3273_rem_privacy_fcm_queue_consent_test.dart`, `realtime_banking_fcm_and_reconciliation_test.dart` |
| **PRIV-003** (P0) | `LifeOsBankSignalQueueDb` DB v2 transaction migration (`owner_uid`, `session_generation`, `consent_version`), AAD theo UID `lifeos_bank_queue_v2_<uid>`, quarantine bản ghi legacy vô chủ (`quarantined_legacy`), bỏ empty catch trên `clearAllQueuedNotifications` | `BankNotificationQueueIsolationTest.kt` (5 tests × 2 flavors), `v3273_rem_privacy_fcm_queue_consent_test.dart` |
| **PRIV-004** (P0) | `NotificationsRepositoryImpl.updateConsent(enabled: false)`: tắt native listener/Soundbox & xóa queue CỤC BỘ TRƯỚC khi gọi Firestore, lưu `pendingCloudRevoke`, phân trang `<=400` writes/batch (test 520 docs), không ghi đè thẳng `ledgerApplied==true` | `v3273_rem_privacy_fcm_queue_consent_test.dart` |
| **Native Bridge (`X07.02`)** | Xóa IP LAN cleartext `192.168.1.29` khỏi `main/res/xml/network_security_config.xml`; `LifeOsBridgeSecurity.kt` chặn path traversal (`shareTextFile`/`installApk`/`verifyApkSignature`) & lọc scheme `https://`; `LifeOsBootAlarmReceiver exported="false"` | `LifeOsBridgeSecurityTest.kt` (6 tests × 2 flavors), `v2_w4_native_bridge_and_flavors_test.dart` |
