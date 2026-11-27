# LIFE OS — ARCHITECTURE & THREAT MODEL (v3.27.4 Security Stabilization)

- **Ngày lập:** 27/11/2026
- **Baseline:** `v3.27.3+48` (commit `41ed426f8a4a02ed80fb1350ac7692098beb06dc`)
- **Nhánh làm việc:** `agy/v3.27.4-security-stabilization` (local, chưa đẩy production)
- **Phạm vi:** Ứng dụng Flutter Android/Web (`lib/`), Android Native Kotlin + C++17 NDK (`android/`), Cloud Firestore Security Rules (`firestore.rules`), và Cloud Functions TypeScript (`functions/src/`).

---

## 1. Kiến trúc hệ thống & ranh giới tin cậy (Trust Boundaries)

```mermaid
flowchart LR
    U["Người dùng / Thiết bị Android"] -->|"Firebase Auth + App Check (config)"| APP["Flutter App (BLoC + Clean Architecture)"]
    APP -->|"MethodChannel"| KOTLIN["Android Native Kotlin + C++17 NDK\n(Keystore AES-GCM, AlarmManager, NotificationListener, FastText FFI)"]
    APP -->|"HTTPS Callable / SDK"| FS[("Cloud Firestore\n(firestore.rules)")]
    APP -->|"HTTPS onCall (asia-southeast1)"| CF["Cloud Functions v2\n(accountDeletion, bankingEngine, familyInvites)"]
    SEPAY["SePay Webhook / REST API"] -->|"HMAC-SHA256 / Bearer Token"| CF
    CF -->|"Admin SDK (runTransaction)"| FS
    CF -->|"FCM Data/Neutral Banner"| FCM["Firebase Cloud Messaging"]
    FCM --> APP
```

### 1.1. Nguyên tắc phân tách thẩm quyền (v3.27.4)
| Ranh giới | Trạng thái tin cậy | Biện pháp cưỡng chế trong mã nguồn |
|---|---|---|
| **Flutter Client -> Firestore (`users/{uid}/**`)** | Untrusted client | `firestore.rules` ép `isActiveOwner(userId)` (chặn toàn bộ khi có `account_deletion_tombstones/{uid}`), khóa provenance server (`externalTransactionId`, `providerEventKey`, `observedBalanceMinor`, `bankVerifiedAt`), ép `ledger_audits` gắn `txId` + `walletId`, không cho client xóa `transactions`, `ledger_audits`, `users/{uid}`, `server_*`. |
| **Flutter Client -> Firestore (`families/{familyId}/**`)** | Untrusted multi-user | `firestore.rules` ép `isActiveFamilyMember` / `isActiveFamilyManager` (chặn thành viên đang có tombstone xóa tài khoản), khóa tạo quỹ số dư `> 0`, ép FSM 9 trạng thái chi quỹ + separation-of-duties (không tự duyệt), ép tổng tỷ lệ `split_bills == totalAmountMinor`. |
| **SePay -> Cloud Functions (`sepayWebhook`)** | External untrusted until HMAC verified | Xác thực HMAC-SHA256 + cửa sổ replay, ghi durable inbox (`sepay_webhook_inbox`) trước khi trả HTTP `200`, đối chiếu kết nối server-owned (`server_bank_connections`) và claims độc quyền (`server_bank_account_claims`). |
| **Cloud Functions -> Firestore** | Server-authoritative (Admin SDK) | Thực thi toàn bộ xóa tài khoản (`deleteUserAccountData`), đối soát ngân hàng (`reconcileBankConnectionViaApi`), phát FCM (`dispatchNotificationOutbox`), và xử lý lời mời gia đình (`familyInvites`). |
| **Thiết bị dùng chung (Shared Device)** | Semi-trusted local storage | Cô lập theo UID cho Secure Vault (`<vaultRoot>/<safeUid>/`), Personal Alarms (`lifeos_personal_alarms_v2__u_<uid>`), Offline Outbox (`_sessionGeneration` + UID scope), và thông báo FCM khóa màn hình trung tính (`BANK-08`). |

---

## 2. Mô hình đe dọa STRIDE & các biện pháp đã gia cố (`v3.27.4`)

| Mối đe dọa (STRIDE) | Bề mặt tấn công cụ thể | Mã vấn đề | Biện pháp kiểm soát trong mã nguồn (`v3.27.4`) | Trạng thái xác minh |
|---|---|---|---|---|
| **Spoofing (Giả mạo)** | Client giả mạo giao dịch `verified` / `bankApi` hoặc `payment_orders.verificationSource = verifiedByProvider` | `SEC-01`, `SEC-06`, `BANK-09` | `firestore.rules` chặn client ghi các trường provenance ngân hàng và chặn `verificationSource == 'verifiedByProvider'`; UI tách rõ 3 nhãn: `Tự khớp trên máy`, `Người dùng xác nhận`, `Đã xác thực từ ngân hàng`. | Xác minh trên Firestore Emulator (`23/23` Rules tests) & Flutter tests. |
| **Tampering (Sửa đổi dữ liệu)** | Client ghi `users/{uid}.deletionInProgress = true` để phá quyền bất biến sổ cái hoặc tạo `ledger_audits` giả không gắn giao dịch | `SEC-05`, `SEC-06` | Loại bỏ hoàn toàn `isAccountDeletionActive(userId)` khỏi `firestore.rules`; khóa client ghi `deletionInProgress`, `accountFrozen`, `deletedAt`; ép `ledger_audits` xác thực `existsAfter(transactions/{txId})` và `walletId`/`targetWalletId` khớp; khóa `wallet.linkedBankConnectionId`, `hasTransactions`, `observedBankBalanceMinor`. | Xác minh trên Firestore Emulator (attack cases #21, #22). |
| **Tampering (Khôi phục sao lưu)** | Bản sao lưu thiếu collection hoặc sai khóa ngoại phá hỏng ví/giao dịch live hoặc đặt số dư ví về `0` | `DATA-05`, `CRYPTO-01` | Dry-run `BackupRestorePlan`, pre-restore rollback snapshot, giữ nguyên số dư tính sẵn không qua trạng thái `0`, không nuốt lỗi prune, xác minh bất biến trước khi đánh dấu `completed`, hạ quyền provenance giao dịch import, thay AES-GCM tự viết bằng `cryptography: ^2.9.0`. | Xác minh unit & integration tests (NIST SP 800-38D TC 13–16 + rollback snapshot hash). |
| **Repudiation / Race Condition** | Hai lệnh backfill SePay chạy song song, xóa tài khoản crash sau khi rời nhóm gây mồ côi dữ liệu, hoặc lease xóa hết hạn giữa chừng | `BANK-07`, `DEL-05`, `DEL-06` | Fencing lease `reconciliationJobId` + `reconciliationJobVersion` + cửa sổ cố định `upperBoundIso`; `accountDeletion.ts` gia hạn lease heartbeat + kiểm tra `leaseEpoch` và lưu `discoveredFamilies` bền vững trước khi sửa `memberIds`. | Xác minh trên Functions unit + Firestore Emulator (`61/61` tests). |
| **Information Disclosure** | Thông báo FCM khóa màn hình lộ số tiền/số tài khoản; thiết bị dùng chung đọc nhầm Soundbox hoặc outbox của người trước | `BANK-08`, `DATA-06`, `PRIV-01` | FCM mặc định tiêu đề trung tính `"LifeOS · Biến động tài khoản"`, `visibility: PRIVATE`, ràng buộc `targetUid` + trạng thái đăng nhập thiết bị; `OfflineOutboxService` hủy `flushDue` đang bay qua `_sessionGeneration` khi đổi/đăng xuất tài khoản. | Xác minh unit + Emulator tests; kiểm thử thiết bị vật lý khóa màn hình `NOT_RUN`. |
| **Denial of Service / Abuse** | Tấn công gọi lặp callable Functions hoặc payload ngoại cỡ | `SEC-04`, `SEC-07` | Transactional rate limiter (`api_rate_limits`), key allowlist, bounded string validation, fetch timeout trong `requestGuards.ts`; App Check có cờ `LIFEOS_ENFORCE_APP_CHECK`. | Unit test `SEC-04` PASS; App Check Play Integrity production rollout `BLOCKED` (chờ deploy staging/production). |

---

## 3. Điểm còn hạn chế / rủi ro chưa đóng ở mức vận hành
1. **App Check chưa cưỡng chế trên môi trường thật (`SEC-07`):** Cờ `LIFEOS_ENFORCE_APP_CHECK` mặc định `false` để tránh ngắt client chưa có Play Integrity token; cần lộ trình `monitor -> enforce` trên staging trước production.
2. **Client-side Firestore writes cho giao dịch thủ công:** Giao dịch thủ công vẫn ghi trực tiếp qua Firestore SDK + `firestore.rules` (đã gia cố `SEC-06` bằng `existsAfter` + `getAfter`). Chưa chuyển hoàn toàn giao dịch thủ công qua Cloud Functions.
3. **Keystore / iOS Keychain (`VAULT-04`):** Android đã dùng Android Keystore AES-256-GCM; iOS chưa có native Keychain bridge (phạm vi phát hành hiện tại chỉ Android).
