# LIFE OS — THREAT MODEL & ACCESS CONTROL MATRIX (`X02.01` — W0)

- **Ngày lập:** 27/11/2026
- **Khung tham chiếu:** OWASP MASVS / MASTG v2, Firestore Deny-by-Default Security Rules (`firestore.rules` — 80 `match` scopes).

---

## 1. Phân loại tài sản dữ liệu (Data Classification)

| Cấp độ | Dữ liệu thuộc nhóm | Nơi lưu trữ | Yêu cầu bảo vệ bắt buộc |
|---|---|---|---|
| **C4 — Secret / Credential** | Keystore AES-256-GCM master key, SePay Webhook Secret, Firebase Auth tokens, Google OAuth tokens, Release Keystore | Android Keystore / Firebase Secret Manager / GitHub Secrets | Cấm commit Git, cấm ghi Firestore plaintext, cấm in log, fail-closed khi Keystore lỗi. |
| **C3 — Financial & Legal PII** | `transactions`, `wallets`, `ledger_audits`, `payment_orders`, `bank_accounts`, `bank_connections`, `documents` (`.enc`), encrypted backup archives v4 | Firestore `users/{uid}/**`, Server collections, `<vaultRoot>/<safeUid>/` | Cô lập chặt theo UID, bất biến giao dịch ngân hàng, che mặc định bằng `PrivacyMaskFormatter`, FCM khóa màn hình trung tính (`BANK-08`). |
| **C2 — Private Personal Life** | `private_events`, `calendars`, `personal_tasks`, `life_notes`, `habits`, `daily_preferences`, personal alarms | Firestore `users/{uid}/**`, local UID-scoped secure storage | Thành viên/chủ hộ nhóm gia đình **TUYỆT ĐỐI KHÔNG** có quyền đọc (`isOwner(userId)`). |
| **C1 — Shared Family Scoped** | `families/{fid}/funds`, `split_bills`, `settlements`, `tasks`, `shared_events`, `availability` (chỉ free/busy), `shopping_items`, `documents` (shared opt-in) | Firestore `families/{fid}/**` | Yêu cầu `isActiveFamilyMember(fid)`; role changes/fund approval yêu cầu `isActiveFamilyManager(fid)` + separation-of-duties. |
| **C0 — Public / Config** | `app_config`, `web/privacy-policy.html`, `web/delete-account.html`, public model metadata | Firestore read-only / Firebase Hosting | Chỉ Admin ghi; client read-only. |

---

## 2. Ma trận phân quyền theo Actor trên 80 `match` scopes trong `firestore.rules`

| Nhóm Collection | Guest | Owner (Active) | Owner (Frozen Tombstone) | Family Owner/Admin | Family Member | Outsider | Admin SDK Worker |
|---|---|---|---|---|---|---|---|
| `users/{uid}` | Deny | R/C/U (cấm sửa `deletionInProgress`, `accountFrozen`, `role`, `deletedAt`); D=Deny | R only (Mọi ghi=Deny) | Deny | Deny | Deny | Full (có guard) |
| `users/{uid}/wallets/{wid}` | Deny | R/C/U (bắt buộc `ledger_audit` mới cho đổi số dư; khóa `linkedBankConnectionId`, `observedBank*`); D=chặn ví có tx/bank | R only | Deny | Deny | Deny | Full |
| `users/{uid}/transactions/{txId}` | Deny | R/C (cấm 4 trường provenance server; `FIN-01` linked adjustment); U (khóa verified/bank chỉ sửa annotation; khóa `ledgerApplied` trừ `provisional`); D=Deny | R only | Deny | Deny | Deny | Full |
| `users/{uid}/ledger_audits/{aid}` | Deny | R/C (bắt buộc `existsAfter(tx)` + khớp `walletId`/`targetWalletId` + phương trình số dư); U/D=Deny | R only | Deny | Deny | Deny | Full |
| `users/{uid}/payment_orders/{oid}` | Deny | R/C/U (cấm `verificationSource == 'verifiedByProvider'`); D=Deny | R only | Deny | Deny | Deny | Full |
| `users/{uid}/bank_connections`, `financial_notifications` | Deny | R; U giới hạn allowlist (`pendingRevocation` / `read`/`dismissed`); C/D=Deny | R only | Deny | Deny | Deny | Full |
| `users/{uid}/private_events`, `calendars`, `life_notes`, `documents`, `vehicles`, `daily_life/*` | Deny | R/W (`isActiveOwner`) | R only | Deny | Deny | Deny | Full |
| `families/{fid}` & `funds`, `split_bills`, `settlements`, `tasks`, `shared_events`, `availability` | Deny | N/A | **MỌI GHI=DENY** (`SEC-05`) | R/W theo role + 9-state FSM + tách duyệt | R/W trong giới hạn member (cấm self-promote, cấm duyệt chi) | Deny | Full |
| `family_invites/{code}` | Deny | N/A | **MỌI GHI=DENY** | R/C/U/D (chặn plaintext PII) | R/U tiêu thụ 1 slot atomic | R nếu khớp target hash/code | Full |
| `server_*`, `sepay_webhook_inbox`, `notification_outbox`, `account_deletion_*`, `api_rate_limits` | Deny | Deny | Deny | Deny | Deny | Deny | **Server-Only** |

---

## 3. Bề mặt cần tiếp tục siết ở các Wave tiếp theo
1. **`X02.04` (W6):** Bật Play Integrity App Check từ `monitor` -> `enforce` sau khi triển khai staging.
2. **`X02.05` & `X02.06` (W6):** Bổ sung `gitleaks` (quét toàn lịch sử Git), `osv-scanner`, `semgrep` vào CI và nâng cấp `firebase-admin@14.x` để xử lý 9 cảnh báo moderate `uuid < 11.1.1`.
3. **`X05.01` / Legacy cleanup:** Các đường dẫn `medications`, `health_logs`, `medical_profiles` trong `firestore.rules` (từ phiên bản trước khi gỡ module thuốc) vẫn còn block `match` cho tương thích xóa tài khoản — cần khóa `allow create: if false` sau khi xác nhận không còn client nào tạo mới (theo dõi trong `W1/W2`).
