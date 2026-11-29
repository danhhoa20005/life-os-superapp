# 05 — Banking Reconciliation & SePay/Notification Pipeline Report (`BANK-001` – `BANK-022`)

- **Commit xác minh:** `dcac1f5` (`GATE-20261129-193745-FULL: PASS`)
- **Tài liệu hợp đồng API kèm theo:** `docs/upgrade_v2/API_CONTRACTS.md` (đầy đủ 16 Cloud Functions Gen 2)

## 1. Kết quả Kiểm định Đa tầng Hệ thống Ngân hàng

| Thành phần | Kiểm chứng thực tế | Bằng chứng |
|---|---|---|
| **Parser 21 ngân hàng & ví VN** | Vá lỗi regex STB cắt chữ số đầu (`199.000 -> 9.000`), chuẩn hóa NFD→NFC, `0%` false-positive với OTP / quảng cáo / giao dịch thất bại; `OtpRedactor` che token/correlationId | `test/unit/v2_w3_banking_parser_consent_sepay_test.dart` (`PASS`) |
| **SePay Webhook, API Backfill & Schema Strict (`BANK-007`, `BANK-008`)** | Kiểm tra ngày `min <= max`, giới hạn cửa sổ backfill, cursor gắn scope & connection grant; payload thiếu `transactions` hoặc sai kiểu ném lỗi giao thức và **không** đẩy watermark | `functions/src/test/realtime_banking.test.ts` (20/20 PASS) |
| **Periodic Reconciliation Audit (`reconciliationAudit.ts`)** | Chỉ đọc, phân lô có giới hạn, kiểm toán **10.000 sự kiện tổng hợp trong `85,47 ms`**, phát hiện đủ 5 lớp lệch số dư/trạng thái với `0` PII | `functions/src/test/reconciliation_audit.test.ts` (7/7 PASS) |
| **VietQR Payment Orders (`BANK-013`, `BANK-014`, `SEC-003`)** | Đối chiếu tài khoản nhận/số tiền/đơn vị bên trong transaction; trả thiếu giữ trạng thái `partial`, trả thừa/lệch đẩy `needsReview`; Rules chặn client giả `verified` hay xóa đơn đã `verifiedByProvider` | `run_emulator_rules_tests.mjs` #24, `audit_2026_11_27_vietqr_sepay_deletion_test.dart` |
| **Native Bank Queue Isolation (`PRIV-003`)** | SQLite `bank_signal_queue` v2 có `owner_uid`, `session_generation`, `consent_version`, mã hóa Keystore AES-256-GCM với AAD riêng từng UID (`lifeos_bank_queue_v2_<uid>`), cách ly bản ghi legacy vô chủ (`quarantined_legacy`) | `BankNotificationQueueIsolationTest.kt` (5×2 flavors), `v3273_rem_privacy_fcm_queue_consent_test.dart` |
| **Local-First Consent Revocation (`PRIV-004`)** | Tắt native listener/Soundbox và xóa hàng đợi cục bộ trước khi ghi Firestore; phân trang `<= 400` writes/batch (đã test 520 bản ghi provisional); bảo vệ giao dịch `ledgerApplied == true` chuyển sang `reversalRequired` | `v3273_rem_privacy_fcm_queue_consent_test.dart` (`PASS`) |
| **Fail-Closed FCM Delivery (`PRIV-001`, `PRIV-002`)** | Mặc định push `neutral` (không chứa số tiền/merchant trên OS tray); client `_isAudienceMatch` & Soundbox từ chối tuyệt đối mọi push thiếu/rỗng/lệch `targetUid` | `v3273_rem_privacy_fcm_queue_consent_test.dart`, `realtime_banking_fcm_and_reconciliation_test.dart` |
| **Account Deletion Race (`BANK-012`, `FAM-004`)** | Kiểm tra `account_deletion_tombstones/{uid}` trong cả Rules và Admin SDK trước khi ingest giao dịch mới | `account_deletion.test.ts` (8/8 PASS), `firestore_emulator.test.ts` (6/6 PASS) |

## 2. Phần chưa chạy (`NOT_RUN` / `BLOCKED_EXTERNAL`)

- **SePay Live Staging Webhook / Sandbox API:** Chưa chạy do không có tài khoản/secret SePay thật trong môi trường cục bộ (`BLOCKED_EXTERNAL`).
- **Android Physical `NotificationListenerService` + OS Lockscreen:** Chưa chạy do chưa kết nối thiết bị Android vật lý (`BLOCKED_PHYSICAL_QA`).
