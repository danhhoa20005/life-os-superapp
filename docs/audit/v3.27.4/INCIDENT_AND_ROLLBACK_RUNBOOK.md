# LIFE OS — INCIDENT RESPONSE & ROLLBACK RUNBOOK (v3.27.4)

- **Ngày lập:** 27/11/2026
- **Đối tượng sử dụng:** Kỹ sư trực vận hành (On-call), Release Engineer, Chủ sở hữu dự án Firebase/Play Console.

---

## 1. Ma trận kịch bản sự cố & quy trình xử lý khẩn cấp

### Kịch bản 1 — Client bị lỗi hàng loạt `PERMISSION_DENIED` sau khi deploy `firestore.rules`
- **Triệu chứng:** Tăng đột biến mã lỗi `permission-denied` trên giao dịch thủ công, duyệt giao dịch tạm, hoặc thao tác gia đình.
- **Chẩn đoán nhanh:**
  1. Kiểm tra phiên bản app của người dùng bị ảnh hưởng (client `<= v3.27.1` không còn được phép tự ghi `users/{uid}.deletionInProgress`).
  2. Kiểm tra liệu bản ghi người dùng có tồn tại `account_deletion_tombstones/{uid}` bị kẹt hay không.
- **Hoàn tác tức thì (< 2 phút):**
  ```bash
  git checkout v3.27.3 -- firestore.rules
  firebase deploy --only firestore:rules --project <PROJECT_ID>
  ```
- **Khắc phục sau sự cố:** Tái hiện payload thực tế bằng test mới trong `firebase/rules_tests/run_emulator_rules_tests.mjs`, vá rules, rồi mới deploy lại.

### Kịch bản 2 — Kẹt tiến trình xóa tài khoản (`account_deletion_jobs` ở `NEEDS_OPERATOR` hoặc `in_progress` quá hạn)
- **Triệu chứng:** Job không chuyển `completed` sau nhiều lượt `recoverStaleAccountDeletions` (vượt `MAX_DELETION_RECOVERY_ATTEMPTS`), hoặc còn tài liệu mồ côi.
- **Xử lý:**
  1. Đọc tài liệu `account_deletion_jobs/{uid}` (xem `phase`, `lastError`, `discoveredFamilies`, `attemptCount`, `leaseEpoch`).
  2. Nếu `phase == "BLOCKED_PRECONDITION"` (`FAMILY_OWNER_TRANSFER_REQUIRED`): đây là hành vi bảo vệ đúng — hướng dẫn chủ hộ chuyển quyền chủ nhóm hoặc giải tán nhóm trước khi xóa.
  3. Nếu `phase == "NEEDS_OPERATOR"` do lỗi hạ tầng tạm thời (ví dụ Firebase Auth outage): xác nhận hạ tầng đã phục hồi, đặt lại `attemptCount = 0` và `phase = "RETRYABLE"` hoặc kích hoạt lại `runAccountDeletion` bằng tài khoản quản trị; tuyệt đối **không** xóa tay `account_deletion_tombstones/{uid}` khi dữ liệu chưa dọn sạch.

### Kịch bản 3 — Trễ hoặc trùng đối soát SePay (`BANK-07` / `sepay_webhook_inbox` / `notification_outbox`)
- **Triệu chứng:** Webhook trả `503` (inbox không ghi được), job `reconcileBankConnectionViaApi` liên tục trả `aborted_conflict`, hoặc thông báo FCM chậm.
- **Xử lý:**
  1. Kiểm tra `sepay_webhook_inbox` với `state == "DEAD_LETTER"` và `errorReason`.
  2. Kiểm tra `server_bank_connections/{connectionId}`: xem `reconciliationJobId` và `reconciliationLeaseExpiresAtMs` (lease tự động hết hạn theo TTL; không cần can thiệp tay trừ khi đồng hồ lệch).
  3. Kiểm tra chỉ số `invalidCount` trong `bank_reconciliation_jobs`: nếu tăng vọt, đối chiếu thay đổi định dạng JSON của SePay API; cơ chế fail-safe `BANK-07` đã tự động giữ nguyên watermark (`watermarkAdvanced = false`) để không bỏ sót giao dịch.
  4. Kiểm tra trạng thái `ENABLED` của composite indexes trên `sepay_webhook_inbox` và `notification_outbox`.

### Kịch bản 4 — Lỗi khôi phục sao lưu người dùng (`DATA-05`)
- **Triệu chứng:** Ứng dụng báo lỗi `RESTORE_ROLLED_BACK` hoặc `RESTORE_CONCURRENCY_CONFLICT`.
- **Ý nghĩa & xử lý:**
  - Cơ chế `DATA-05` đã tự động hoàn tác về `preRestoreSnapshot` để bảo vệ dữ liệu ví/giao dịch gốc (không để ví bị về `0` hay mất một nửa dữ liệu).
  - Yêu cầu người dùng đảm bảo không mở song song thiết bị khác đang ghi giao dịch rồi chạy lại khôi phục.
  - Nếu tệp sao lưu hỏng khóa ngoại ví (`RESTORE_VALIDATION_FAILED`), giữ nguyên dữ liệu live và yêu cầu chọn bản sao lưu hợp lệ khác.

### Kịch bản 5 — Nghi ngờ lộ khóa ký số APK hoặc bí mật Webhook SePay
- **SePay Webhook Secret:** Xoay khóa bí mật ngay trên cổng SePay + cập nhật Firebase Secret Manager (`SEPAY_WEBHOOK_SECRET`), deploy lại Cloud Function `sepayWebhook`.
- **Android Upload Key (Play):** Liên hệ Google Play Support yêu cầu đặt lại Upload Key (khóa App Signing do Google giữ vẫn an toàn).
- **Android GitHub OTA Key:** Ngừng phát hành OTA mới, thu hồi release đáng ngờ trên GitHub Releases, thông báo người dùng cài bản mới có chứng chỉ cập nhật.

---

## 2. Danh sách kiểm tra sau hoàn tác (Post-Rollback Verification)
1. Xác nhận tỷ lệ lỗi HTTP 5xx / `permission-denied` trở về mức bình thường trong 15 phút.
2. Xác nhận không có giao dịch ngân hàng trùng lặp (`server_source_events`) và không có số dư ví sai lệch so với `ledger_audits`.
3. Lập biên bản hậu kiểm (Postmortem) trong `docs/audit/` kèm regression test bắt buộc trước khi triển khai lại.
