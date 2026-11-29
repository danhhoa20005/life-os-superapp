# 06 — Data Lifecycle, Calendar Sync, Offline Outbox, Vault & Backup Migration Report

- **Commit xác minh:** `dcac1f5` (`GATE-20261129-193745-FULL: PASS`)
- **Tài liệu chi tiết bổ sung:** `docs/upgrade_v2/MIGRATION_DRY_RUN_REPORT.md`, `docs/upgrade_v2/BACKUP_RESTORE_DRILL_REPORT.md`, `docs/upgrade_v2/DEPLOYMENT_MANIFEST.md`

## 1. Google Calendar Two-Way Sync & Delete Saga (`CAL-001` – `CAL-014`)

| Hạng mục | Lỗi gốc tại `41ed426` | Khắc phục tại `dcac1f5` | Kiểm chứng |
|---|---|---|---|
| **CAL-001** | Pull sync gom delta nhiều trang vào 1 `WriteBatch` | `reservePullBatchOps` giới hạn tổng writes (event + availability `<= 400`/batch); chỉ đẩy `syncToken` sau khi commit xong toàn bộ chunk | `v2_w4_calendar_tasks_test.dart`, `v3273_rem_calendar_gemini_appcheck_test.dart` |
| **CAL-002** | `PATCH` không gửi `If-Match` và không xử lý `412` | Gửi `If-Match: <etag>`, bắt HTTP `412` ném `GoogleCalendarConflictException`, gọi `getEvent` & giải quyết xung đột qua `CalendarSyncConflictResolver` | `v3273_rem_calendar_gemini_appcheck_test.dart` |
| **CAL-003** | Full resync sau `410 Gone` cần tránh xóa lịch riêng/pending | Dọn stale có phạm vi `(ownerId, googleCalendarId)`, bảo toàn lịch LifeOS riêng (`googleEventId == null`) và bản sửa local đang pending | `v3273_rem_calendar_gemini_appcheck_test.dart` |
| **CAL-004** | `PATCH` gặp `404/410` tự gọi `insertEvent` hồi sinh sự kiện đã xóa | Mặc định `allowExplicitRecreate: false` → ném `GoogleCalendarRemoteDeletedException`, ghi `syncConflict`/`remote_deleted`, chỉ tạo lại khi user xác nhận khôi phục | `v3273_rem_calendar_gemini_appcheck_test.dart` |
| **CAL-007..014** | Recurrence `29/02`/31, DST, alarm ID trùng, 550+ delete saga, OAuth leak | `CalendarDateOnly` all-day exclusive, `CalendarTimezoneEngine` DST-safe, UID-scoped `CalendarAlarmId`, saga xóa `<= 400`/batch + 404/410 idempotent, token redaction | `v2_w4_calendar_tasks_test.dart` (13/13 PASS) |

## 2. Offline Outbox & Multi-Device Sync (`DATA-001` – `DATA-016`)

- **Giao thức đồng bộ (`lib/core/offline/offline_sync_protocol.dart`):** Triển khai `SyncConflictResolver` cho đủ 4 miền dữ liệu — **tuyệt đối cấm Last-Write-Wins cho tiền và giao dịch xác minh**, kiểm tra idempotency `timeoutAfterCommit`, dừng ngay khi phiên/UID cũ (`stale session abort`), nối trực tiếp vào `OfflineOutboxService.flushDueWithProtocol`.
- **Draft Store theo UID (`lib/core/storage/versioned_draft_store.dart`):** Quản lý theo `(uid, scope, formKey)` có `schemaVersion` & `expiresAtUtc`, chặn fail-closed trường nhạy cảm (`password`, `pin`, `otp`, `token`, `secret`, `rawAudio`), xóa sạch khi đổi user A→B (`v2_w4_ux_accessibility_matrix_test.dart`).
- **Giới hạn cache cục bộ (`LocalCacheBoundarySpec`):** Trần `100 MB`, cấm đẩy dữ liệu thuộc `offlineOutbox`, `userDraft`, `securityKeys`, `quarantine` khi dọn bộ nhớ.

## 3. Vault, Atomic File I/O & Backup/Restore v1–v4 (`VAULT-001..008`, `BACKUP-001..008`)

- **Mã hóa chuẩn hóa (`VAULT-001`):** Đã thay AES-GCM tự viết bằng thư viện được kiểm toán `cryptography: ^2.9.0` (đối chiếu NIST KAT vectors, nonce duy nhất, AAD, giữ đọc ngược v1–v4).
- **Keystore Fail-Closed & File I/O (`VAULT-002..008`):** `NativeSecureVaultBridge` trả `VaultSecretReadStatus` / `VaultSecurityException` (0 fallback RAM âm thầm); `SparkSafeFileStorageService` ghi atomic `.tmp` + SHA-256 + `flush` + `renameSync`, kiểm tra canonical path/symlink containment, cập nhật chỉ mục trước khi unlink chống file mồ côi, gắn nhãn trung thực `'Chỉ lưu trên thiết bị gốc'` (`v2_w2_vault_crypto_fileio_test.dart`).
- **Backup/Restore Drill (`BACKUP-001..008`):** Diễn tập khôi phục **1.026 bản ghi v4** đạt **`0 VND` sai lệch**, `100%` khớp hash, đọc tương thích ngược `v1..v4`, scrubbing đệ quy toàn bộ bí mật/token trước khi xuất, rollback tự động về checkpoint khi bản khôi phục hỏng/sai mật khẩu (`v2_w2_backup_export_drill_test.dart`).

## 4. Rollback & Upgrade Compatibility (`M15.04`, `X13.02`)

- **Schema & Rules Expand-Contract:** Trình tự 6 bước an toàn trong `docs/upgrade_v2/DEPLOYMENT_MANIFEST.md` (24 composite indexes READY → Cloud Functions expand → Firestore Rules → Hosting → Client rollout → Contract sau cửa sổ grace).
- **Nâng cấp Client (`v3.27.1–3 → v3.27.4+`):** `AppUpgradeCompatibilityPlanner` kiểm tra tương thích backup `v1..v4`, dung lượng đĩa và **tuyệt đối cấm tự gỡ cài đặt (`allowAutoUninstall = false`)** nếu khác chữ ký `debug → release` (yêu cầu `exportAndVerifyBackupFirst`).
