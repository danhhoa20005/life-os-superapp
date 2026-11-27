# LIFE OS — STRUCTURED TELEMETRY, MONITORING, INCIDENT RESPONSE, CAPACITY & SUPPORT RUNBOOK (`X15.01`–`X15.05`)

- **Ngày ban hành / đối chiếu:** 27/11/2026
- **Nhánh baseline:** `agy/v3.27.4-security-stabilization` (`ea46c8d`)
- **Phạm vi Master Spec v2:** `X15.01`, `X15.02`, `X15.03`, `X15.04`, `X15.05` (liên kết `X10.03`, `X13.03`, `X14.02`, `G12`, `G15`)
- **Đối tượng sử dụng:** Engineering Lead, On-call / Release Engineer, Chủ sở hữu dự án (`Owner`), Bộ phận Hỗ trợ & Bảo vệ Dữ liệu.
- **Trạng thái cổng phê duyệt hiện tại (`docs/upgrade_v2/state/owner_approvals.json`):**
  - `allow_firebase_staging_deploy: false`, `allow_firebase_prod_deploy: false`, `allow_key_rotation: false`, `allow_paid_billing_change: false`, `staging_project_id: ""`.
  - Mọi bài diễn tập trên Firebase Staging thực tế (`X13.03`) và cấu hình Cloud Monitoring Live Alerts (`G15`) hiện ở trạng thái **`NOT RUN` / `BLOCKED`** cho tới khi Owner mở khóa quyền triển khai Staging.

---

## Phần 1 — `X15.01`: Hợp đồng Telemetry Có cấu trúc & Chính sách Che PII (Structured Telemetry Contract)

### 1.1. Nguyên tắc bất biến
1. **Không PII, không số tiền, không bí mật:** Mọi sự kiện telemetry, crash context, log Cloud Functions và gói chẩn đoán người dùng xuất ra (`BankSyncDiagnosticsReport`, `VoiceDiagnostics`) **tuyệt đối không** chứa họ tên, email, số điện thoại, số tài khoản ngân hàng, số tiền VND, nội dung giao dịch, mã OTP, khóa API hay passphrase.
2. **Phân biệt rạch ròi trạng thái hàng đợi (`queued/provisional`) vs đã chốt sổ (`committed/verified`):** Dashboard và log phải tách biệt `pending_sync` / `PENDING_PROCESSING` / `provisional` khỏi `synced` / `PROCESSED` / `verified` để tránh đếm nhầm sự kiện đang chờ retry là đã hạch toán.
3. **Liên kết đầu-cuối qua `correlationId`:** Một thao tác tài chính hoặc đồng bộ liên kết Client Outbox (`OfflineOutboxService` / `NotificationIngestionBloc`), Cloud Function (`sepayWebhook` -> `sepay_webhook_inbox` -> `processSePayInboxWorker` -> `notification_outbox` -> `dispatchNotificationOutboxWorker`) và `ErrorMapper` bằng cùng một `correlationId` phi PII.

### 1.2. Schema JSON chuẩn cho sự kiện Telemetry (`v1`)

Mọi log/event có cấu trúc từ Client Diagnostics hoặc Cloud Functions Worker phải tuân theo schema JSON dưới đây:

```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "LifeOsStructuredTelemetryEvent",
  "type": "object",
  "additionalProperties": false,
  "required": [
    "correlationId",
    "eventCode",
    "status",
    "latencyMs",
    "retryCount",
    "env",
    "appVersion"
  ],
  "properties": {
    "correlationId": {
      "type": "string",
      "pattern": "^[A-Za-z0-9._:-]{8,64}$",
      "description": "UUID v4 hoặc mã đối chiếu tổng hợp phi PII (ví dụ corr_sync_8f1a2c3d)"
    },
    "eventCode": {
      "type": "string",
      "pattern": "^[A-Z0-9_]{3,64}$",
      "description": "Mã sự kiện chuẩn hóa, ví dụ SEPAY_INBOX_PROCESS, OUTBOX_FLUSH, BACKUP_RESTORE_COMMIT, ACCOUNT_DELETION_PHASE"
    },
    "status": {
      "type": "string",
      "enum": [
        "queued",
        "in_progress",
        "committed",
        "retryable_failure",
        "conflict",
        "dead_letter",
        "blocked_precondition",
        "rolled_back",
        "failed_permanent"
      ]
    },
    "latencyMs": {
      "type": "integer",
      "minimum": 0,
      "maximum": 3600000
    },
    "retryCount": {
      "type": "integer",
      "minimum": 0,
      "maximum": 100
    },
    "env": {
      "type": "string",
      "enum": ["emulator", "staging", "production"]
    },
    "appVersion": {
      "type": "string",
      "pattern": "^\\d+\\.\\d+\\.\\d+(\\+\\d+)?$"
    },
    "flavor": {
      "type": "string",
      "enum": ["play", "github", "web", "backend"]
    },
    "pipelineStage": {
      "type": "string",
      "enum": ["client_queue", "server_inbox", "ledger_committed", "fcm_outbox", "deletion_job", "backup_restore"]
    },
    "uidHash": {
      "type": "string",
      "pattern": "^[a-f0-9]{12,16}$",
      "description": "Tiền tố SHA-256 băm kèm salt theo môi trường; không lưu UID thô trong telemetry tổng hợp"
    },
    "errorCode": {
      "type": "string",
      "maxLength": 64
    },
    "timestampUtc": {
      "type": "string",
      "format": "date-time"
    }
  }
}
```

**Ví dụ sự kiện hợp lệ (đã che PII, phân biệt rõ `queued` vs `committed`):**

```json
{
  "correlationId": "corr_9f3c7a12_04b1",
  "eventCode": "SEPAY_INBOX_PROCESS",
  "status": "committed",
  "pipelineStage": "ledger_committed",
  "latencyMs": 142,
  "retryCount": 0,
  "env": "staging",
  "appVersion": "3.27.3+48",
  "flavor": "backend",
  "uidHash": "4a91d0e8c2b7",
  "timestampUtc": "2026-11-27T15:00:00Z"
}
```

### 1.3. Danh sách trường CẤM ghi log (Absolute Redaction Deny-List)

| Nhóm dữ liệu cấm | Tên trường / mẫu điển hình bị cấm | Cơ chế chặn hiện có trong mã nguồn |
|---|---|---|
| **PII cá nhân** | `email`, `phone`, `phoneNumber`, `displayName`, `fullName`, `cccd`, `bhyt`, `address`, `uid` thô trong log công khai | `PrivacyMaskFormatter` (`lib/core/utils/privacy_mask_formatter.dart`), `ErrorMapper.redactMessage` (`lib/core/error/error_mapper.dart`) |
| **Số tiền & số dư tài chính** | `amount`, `amountMinor`, `transferAmount`, `accumulated`, `observedBalanceMinor`, `balanceMinor`, `walletBalance` | Chỉ ghi `status` / `count` / `latencyMs`; `NEUTRAL_OS_PUSH_BODY` (`functions/src/schema.ts`) ẩn số tiền ở tầng push nền |
| **OTP, mật khẩu & khóa bí mật** | `otp`, `smartOtp`, `pin`, `password`, `passphrase`, `apiKey`, `sepayApiToken`, `webhookSecret`, `accessToken`, `refreshToken`, `idToken`, `authorization`, `privateKey`, PEM header | `containsOtpOrSecret` (`functions/src/security.ts`), `ErrorMapper._secretPattern`, `GeminiRemoteDataSource` (header `x-goog-api-key`, không đưa vào URL/log), `BackupArchiveCodec` (lọc đệ quy khóa nhạy cảm) |
| **Tài khoản ngân hàng & nội dung thô** | `accountNumber`, `subAccount`, `cardNumber`, `content` (nội dung chuyển khoản), `description`, `rawNotificationText`, `rawVoiceTranscript`, file ghi âm `.pcm`/`.wav` | `maskAccountNumber` (`functions/src/security.ts`), `GeminiPrivacySanitizer` (`lib/core/utils/smart_omni_intent_parser.dart`), `minimizeInboxPayload` (`functions/src/schema.ts`) |
| **Stack trace & đường dẫn hệ thống trên UI** | Stack trace Dart/JS, `file:///`, `/data/user/`, đường dẫn project Firestore | `ErrorMapper.redactMessage` cắt mọi payload `> 220` ký tự, nhiều dòng hoặc khớp `_stackTracePattern` / `_sdkOrPathNoisePattern` |

### 1.4. Kiểm soát truy cập & Lưu giữ (Retention)
- **Tài liệu server-only TTL:** `sepay_webhook_inbox` terminal (`PROCESSED`/`DUPLICATE`): `INBOX_TERMINAL_TTL_MS = 7 ngày`; `DEAD_LETTER`: `INBOX_DEAD_LETTER_TTL_MS = 30 ngày` (`functions/src/schema.ts`); `account_deletion_jobs` & tombstones: `DEFAULT_RETENTION_TTL_MS = 30 ngày` (`functions/src/accountDeletion.ts`).
- **Telemetry & Audit Logs:** Chỉ tài khoản quản trị dự án (Owner / IAM Viewer) được đọc Cloud Logging; Client Diagnostics chỉ xuất cục bộ khi người dùng chủ động bấm sao chép và đã qua bộ lọc che PII.

---

## Phần 2 — `X15.02`: Ma trận Giám sát & Cảnh báo SLO (Monitoring & Alert SLO Matrix)

> **Lưu ý triển khai thực tế:** Các ngưỡng dưới đây được tính toán từ kiến trúc thực tế của LifeOS (`functions/src/bankingEngine.ts`, `functions/src/accountDeletion.ts`, `android/app/build.gradle.kts`, `Master Spec v2 X10.6`). Hạ tầng cảnh báo trực tiếp trên Google Cloud Monitoring hiện ở trạng thái **`NOT RUN` / `BLOCKED`** cho đến khi Owner cấp dự án Staging (`X13.03`) và hoàn tất `G15`.

### 2.1. Bảng chỉ số, Ngưỡng SLO & Liên kết Runbook

| # | Chỉ số (`Metric`) | Mục tiêu SLO (Baseline) | Ngưỡng Cảnh báo (`WARN / Sev2`) | Ngưỡng Báo động (`PAGE / Sev0–Sev1`) | Chủ sở hữu (`Owner`) | Liên kết Runbook |
|---|---|---|---|---|---|---|
| 1 | **Crash-free sessions** | `>= 99,5%` (7d rolling) | `< 99,3%` | `< 99,0%` (`Sev1`) hoặc `< 98,0%` (`Sev0`) | Mobile / Release Lead | [Phần 3.2 (Phân loại Sev)](#32-quy-trình-8-bước-xử-lý-sự-cố) & [Drill 4](#drill-4--đóng-nhầm-artifact-hoặc-flavor-release) |
| 2 | **ANR rate (Android)** | `<= 0,30%` | `> 0,35%` | `> 0,47%` (ngưỡng bad-behavior Google Play — `Sev1`) | Android Native Lead | [Phần 3.2](#32-quy-trình-8-bước-xử-lý-sự-cố) & kiểm tra UI isolate (`FastText` / `Backup`) |
| 3 | **Auth errors** *(5xx / App Check fail / Google Sign-In internal)* | `< 0,5%` tổng phiên (không tính sai mật khẩu người dùng) | `> 2,0%` trong 10 phút | `> 5,0%` trong 5 phút hoặc `100%` fail (`Sev1` / `Sev0`) | Auth & Security Owner | [Drill 3](#drill-3--lộ-hoặc-thu-hồi-token-oauth--webhook-secret) & App Check Rollback (`X02.04`) |
| 4 | **Ledger reconciliation drift (`> 0`)** | **`0 ₫` sai lệch** (`closeSum == openSum + income - expense`) | Bất kỳ `invalidCount > 0` từ SePay API (`BANK-07`) | **Bất kỳ drift `> 0` nào** hoặc trùng `server_source_events` (**`Sev0` tức thì**) | Finance & Backend Lead | [Drill 1](#drill-1--mất-hoặc-gián-đoạn-webhook-sepay) & [Drill 2](#drill-2--restore-lỗi-hoặc-nhầm-phiên-bản) |
| 5 | **Stale deletion jobs (`> 24h`)** | `0` job quá 24h | `>= 1` job ở `RETRYABLE` quá `4h` | `>= 1` job `> 24h` chưa xong hoặc `phase == "NEEDS_OPERATOR"` (`attemptCount >= 10` — `Sev1`) | Privacy / Deletion Owner | [Phần 3.2](#32-quy-trình-8-bước-xử-lý-sự-cố) & `recoverStaleAccountDeletions` (`accountDeletion.ts`) |
| 6 | **Webhook backlog age** *(tuổi bản ghi cũ nhất chưa `PROCESSED` trong `sepay_webhook_inbox`)* | P95 `< 30 giây` | Tuổi cũ nhất `> 5 phút` (`PENDING_PROCESSING` / `FAILED_RETRYABLE`) | Tuổi cũ nhất `> 15 phút` hoặc `> 50` bản ghi kẹt (`Sev1`) | Banking Backend Owner | [Drill 1](#drill-1--mất-hoặc-gián-đoạn-webhook-sepay) |
| 7 | **Dead-letter queue count** | `0` bản ghi | `>= 1` bản ghi mới trong 15 phút (`sepay_webhook_inbox.DEAD_LETTER` / `notification_outbox.FAILED_PERMANENT`) | `>= 5` bản ghi/15 phút hoặc tăng liên tục (`Sev1`) | Banking Backend Owner | [Drill 1](#drill-1--mất-hoặc-gián-đoạn-webhook-sepay) |
| 8 | **FCM failure rate** *(loại trừ `NO_ACTIVE_DEVICES` & `SUPPRESSED_BY_PREFS`)* | `< 1,0%` | `> 3,0%` trong 15 phút | `> 10,0%` trong 10 phút (`Sev1`) | Notifications / Messaging Owner | [Phần 3.2](#32-quy-trình-8-bước-xử-lý-sự-cố) & `retryFailedNotificationOutboxWorker` |
| 9 | **Sync conflicts** *(`CONFLICT_FAILURE`, `aborted_conflict`, `aborted_lease_lost`, `OfflineSyncStage.conflict`)* | `< 0,5%` thao tác | `> 2,0%` phiên đồng bộ/giờ | `> 5,0%` trong 15 phút (`Sev1`) | Offline & Sync Owner | [Drill 2](#drill-2--restore-lỗi-hoặc-nhầm-phiên-bản) |
| 10 | **Storage / Billing spike** | Trong `<= 80%` ngân sách tháng đã duyệt | Đạt `50%` hoặc `80%` dự báo tháng, hoặc reads/min tăng `> 2x` baseline | Đạt `>= 100%` ngân sách dự kiến hoặc tăng `> 3x` trong 30 phút (`Sev1`) | Project Owner & Ops Lead | [Phần 4 (`X15.04`)](#phần-4--x1504-mô-hình-chi-phí--năng-lực-tải-27112026) |

### 2.2. Chính sách Chống Spam Cảnh báo (Alert Deduplication & Hysteresis Policy)
1. **Khóa gom nhóm (`Dedup / Grouping Key`):** `{env}:{alertCode}:{region}` (ví dụ `production:WEBHOOK_BACKLOG_AGE:asia-southeast1`). Không phát cảnh báo riêng lẻ theo từng `uid` hoặc từng `providerEventKey`.
2. **Cửa sổ làm dịu (`Cooldown / Suppression Window`):**
   - `Sev0`: nhắc lại tối đa 1 lần mỗi **15 phút** cho đến khi được xác nhận (`Ack`) hoặc tự phục hồi.
   - `Sev1`: nhắc lại tối đa 1 lần mỗi **30 phút**; tối đa `1` ticket sự cố đang mở cho mỗi cặp `(env, alertCode)`.
   - `Sev2`: tổng hợp digest mỗi **6 giờ**, không đánh thức ngoài giờ.
3. **Tự động đóng cảnh báo khi phục hồi (`Auto-Clear Hysteresis`):** Cảnh báo chỉ tự chuyển `RESOLVED` khi chỉ số giảm xuống dưới `80%` ngưỡng kích hoạt trong **2 chu kỳ đánh giá liên tiếp** (ví dụ `2 x 5 phút = 10 phút`).
4. **Bảo mật thông điệp cảnh báo:** Payload cảnh báo gửi qua Email/Slack/Pager chỉ chứa `alertCode`, `env`, `metricValue`, `threshold`, `sampleCorrelationId`, `runbookAnchor` — **cấm** đính kèm PII hay payload giao dịch.
5. **Kiểm thử cảnh báo tổng hợp (`Synthetic Alarm Test`):** Khi Staging (`X13.03`) được mở khóa, tiêm 1 bản ghi tổng hợp với `correlationId` đánh dấu `SYNTHETIC_ALERT_TEST`, xác nhận nhận đúng 1 thông báo tới kênh trực, không lặp spam trong cửa sổ dedup, và tự clear sau khi dọn bản ghi tổng hợp. Hiện tại trên Staging: **`NOT RUN`**.

---

## Phần 3 — `X15.03`: Sổ tay Ứng phó Sự cố & Diễn tập (Incident Response & Drill Playbook)

### 3.1. Ma trận Phân loại Mức độ (`Sev0`..`Sev3`)

| Mức độ | Tiêu chí xác định | Thời gian phản hồi đầu (`Ack`) | Yêu cầu leo thang |
|---|---|---|---|
| **Sev0 (P0 — Khẩn cấp)** | Sai lệch sổ cái/số dư `verified` (`drift > 0`), mất dữ liệu người dùng, lộ khóa/token/PII liên tài khoản, phát hành nhầm chứng chỉ/flavor vi phạm Play, toàn bộ Auth/Webhook sập hoàn toàn. | `<= 15 phút` (24/7) | Báo ngay **Project Owner**, đóng băng rollout/ghi rủi ro ngay lập tức. |
| **Sev1 (P1 — Nghiêm trọng)** | Backlog webhook `> 15 phút`, dead-letter tăng liên tục, job xóa tài khoản kẹt `> 24h`, crash rate `> 1%` hoặc ANR `> 0,47%`, lỗi thanh toán/billing spike `> 100%`. | `<= 30 phút` | Thông báo Engineering Lead + Owner trong vòng 1 giờ. |
| **Sev2 (P2 — Trung bình)** | Suy giảm tính năng phụ trợ (FCM trễ cục bộ, sync conflict tăng nhẹ, Gemini BYOK lỗi upstream nhưng local FastText vẫn chạy bình thường). | `<= 4 giờ làm việc` | Xử lý trong ngày làm việc, gom vào bản vá kế tiếp. |
| **Sev3 (P3 — Thấp)** | Lỗi hiển thị nhỏ không ảnh hưởng số liệu, không ảnh hưởng quyền riêng tư hay luồng chính. | `<= 2 ngày làm việc` | Đưa vào backlog sprint kế tiếp. |

### 3.2. Quy trình 8 bước xử lý sự cố (`Detect -> Postmortem`)

1. **`Detect` (Phát hiện):** Tiếp nhận tín hiệu từ Cloud Monitoring alert, Crashlytics/Play Vitals, webhook healthcheck, CI failure hoặc ticket từ `support@lifeos.vn` kèm `correlationId`.
2. **`Classify` (`Sev0..Sev3`):** Áp bảng mục 3.1. Chỉ định **Incident Commander (IC)** chịu trách nhiệm điều phối duy nhất và mở kênh ghi nhận sự cố theo thời gian thực.
3. **`Contain via feature flags` (Khoanh vùng tức thì qua cờ tính năng / cấu hình an toàn):**
   - **Chặn phiên bản client lỗi:** Nâng `minSupportedVersion` trong `app_config/release_manifest` (Firestore) để client cũ hiển thị thông báo cập nhật an toàn thay vì tiếp tục ghi sai.
   - **Ngắt Cloud AI / ép Offline Strict:** Client chuyển sang `strictOfflineMode: true` trong `GeminiConnectionConfig`; FastText INT8 cục bộ và thuật toán `BigInt` Hamilton tiếp tục chạy 100% offline.
   - **Kiểm soát App Check:** Bật/tắt `LIFEOS_ENFORCE_APP_CHECK` (`functions/src/requestGuards.ts`) tùy theo sự cố attestation hay bị tấn công bot.
   - **Hạn chế luồng ghi rủi ro:** Giảm `maxInstances` hoặc tạm ngừng nhận webhook mới (`sepayWebhook` trả `503` có kiểm soát — SePay sẽ retry theo chính sách nhà cung cấp mà không đánh dấu thành công giả) hoặc tạm dừng phát hành OTA trên GitHub Releases. **Tuyệt đối không rollback `firestore.rules` về bản có lỗ hổng bảo mật đã biết (`SEC-05`/`SEC-06`/`FIN-01`).**
4. **`Preserve redacted evidence` (Bảo toàn bằng chứng đã che PII):**
   - **Cấm tuyệt đối** xóa log hệ thống, xóa `ledger_audits`, xóa `bank_reconciliation_jobs` hay che giấu sự cố.
   - Xuất snapshot trạng thái các tài liệu kỹ thuật (`sepay_webhook_inbox`, `notification_outbox`, `account_deletion_jobs`, `bank_reconciliation_jobs`) qua script redacted (loại bỏ toàn bộ `content`, `accountNumber`, `amount`, email, token) và lưu kèm `correlationId` + Git SHA.
5. **`Assess scope` (Đánh giá phạm vi ảnh hưởng):**
   - Xác định mốc thời gian bắt đầu–kết thúc (`UTC`), `appVersion` / `flavor` (`play` vs `github`), số lượng `uidHash` bị ảnh hưởng, liệu có dữ liệu ví/sổ cái hoặc tài khoản gia đình nào bị tác động hay chỉ bị trễ hàng đợi.
6. **`Recover from snapshot/checkpoint` (Khôi phục từ snapshot / checkpoint an toàn):**
   - **Dữ liệu khôi phục client (`DATA-05`):** Sử dụng `backup_restore_checkpoint` và snapshot hoàn tác `backup_restore_rb_*` (`BackupPendingCheckpointRollbackRequested`); giữ nguyên giao dịch `verified` từ ngân hàng.
   - **Đối soát ngân hàng (`BANK-07`):** Kích hoạt lại `recoverPendingWebhookInboxWorker` hoặc chạy `reconcileBankConnectionViaApi` (`ignoreWatermark: false`, `upperBoundIso` chốt thời điểm) — cơ chế idempotent `providerEventKey` và `server_source_events` tự động chống ghi trùng.
   - **Xóa tài khoản (`DEL-05/06`):** Chạy `recoverStaleAccountDeletions` sau khi khắc phục hạ tầng; giữ nguyên `account_deletion_tombstones/{uid}` cho tới khi xác minh sạch 100%.
   - **Backend / Rules:** Ưu tiên **forward-fix** tương thích cả client cũ lẫn mới (`X13.02`); chỉ rollback Functions revision khi đã kiểm chứng tương thích schema và không mở lại lỗ hổng.
7. **`Verify invariants` (Kiểm chứng bất biến sau khôi phục):**
   - Chạy kiểm tra bất biến tài chính: `closeSum == openSum + totalIncome - totalExpense` với sai số `0 ₫` trên tập tài khoản ảnh hưởng.
   - Kiểm tra `0` trùng lặp trong `server_source_events`, `0` tombstone mồ côi không khớp job, tỷ lệ lỗi 5xx/`permission-denied` trở về mức baseline tối thiểu **15 phút** liên tục.
8. **`Postmortem` (Hậu kiểm & Ngăn tái diễn):**
   - Lập báo cáo Postmortem không đổ lỗi cá nhân (Blameless RCA) lưu tại `docs/upgrade_v2/` (đã che toàn bộ PII), ghi rõ nguyên nhân gốc, dòng thời gian, tác động, bài học, và **bắt buộc bổ sung regression test** (Unit / Emulator / CI guard) trước khi đóng sự cố.
   - **Mục tiêu RPO / RTO đề xuất (chờ Owner phê duyệt chính thức):**
     - `Sev0` (Sổ cái / Webhook / Bảo mật): Đề xuất **RPO = `0` giao dịch đã xác nhận**, **RTO <= `60 phút`**.
     - `Sev1` (Gián đoạn dịch vụ / Backlog): Đề xuất **RPO <= `5 phút`**, **RTO <= `4 giờ`**.
     - Lưu ý: Số liệu đo thực tế `BACKUP_RESTORE_DRILL_REPORT.md` (`2.757 ms` export / `1.462 ms` restore `1.026` bản ghi) được đo trên `FakeFirebaseFirestore` cục bộ, chưa bao gồm độ trễ mạng Cloud Firestore thật.

---

### 3.3. Bốn Kịch bản Diễn tập Sự cố Cụ thể (Drill Playbooks)

> **Tình trạng diễn tập thực tế trên Firebase Staging:** **`NOT RUN`** — Nguyên nhân: nhiệm vụ **`X13.03` đang `BLOCKED`** do `docs/upgrade_v2/state/owner_approvals.json` chưa có `staging_project_id` và `allow_firebase_staging_deploy: false`. Các kịch bản dưới đây sẵn sàng chạy ngay khi Staging được Owner phê duyệt; phần logic idempotency, fault injection và fail-closed signing đã được kiểm chứng trên Host VM & Firebase Emulator cục bộ.

#### Drill 1 — Mất webhook SePay (`sepayWebhook` / `sepay_webhook_inbox`)
- **Tình huống giả lập:** Kết nối HTTPS tới `sepayWebhook` bị gián đoạn 30 phút hoặc `SEPAY_WEBHOOK_SECRET` lệch tạm thời dẫn đến SePay webhook không vào được `sepay_webhook_inbox` (hoặc bản ghi kẹt ở `FAILED_RETRYABLE` / `DEAD_LETTER`).
- **Quy trình diễn tập / xử lý:**
  1. **Detect & Contain:** Alert `WEBHOOK_BACKLOG_AGE` hoặc `DEAD_LETTER_COUNT` kích hoạt. Kiểm tra logs `sepayWebhook` (status `401`/`503`) và số bản ghi `DEAD_LETTER` trong `sepay_webhook_inbox`.
  2. **Preserve:** Xuất thống kê theo `errorReason` và `correlationId` (tuyệt đối không xuất `content`, `accountNumber`, `transferAmount`).
  3. **Recover:**
     - Nếu lỗi do sự cố tạm thời đã khôi phục: `recoverPendingWebhookInboxWorker` (`every 5 minutes`, tối đa `INBOX_MAX_ATTEMPTS = 6`, lease `60s`) tự động xử lý lại `FAILED_RETRYABLE`. Với bản ghi đã rơi vào `DEAD_LETTER`, sau khi sửa nguyên nhân gốc, reset `state = "PENDING_PROCESSING"`, `attemptCount = 0` trong script admin có kiểm soát.
     - Đối với các giao dịch bị mất hoàn toàn ở cổng webhook: kích hoạt đồng bộ bù **Source B** qua `reconcileBankConnectionViaApi` (`pageSize: 100`, `maxPages: 10`, `overlapItems: 5`, giữ nguyên `lastReconciledExternalTxId` watermark).
  4. **Verify Invariants:** Xác nhận mọi giao dịch bù đi qua cùng `providerEventKey` và `server_source_events` (0 bản ghi trùng nếu webhook gửi bù muộn), `watermarkAdvanced == true` chỉ khi `incomplete == false`, và số dư ví khớp `observedBankBalance` khi monotonic.
- **Trạng thái diễn tập live trên Staging:** **`NOT RUN`** (`X13.03` `BLOCKED`; logic backfill 1.250 bản ghi & dedup đã pass trên Emulator tại `functions/src/test/realtime_banking.test.js`).

#### Drill 2 — Restore lỗi hoặc nhầm phiên bản (`BackupArchiveCodec` / `DATA-05` / Compatibility)
- **Tình huống giả lập:** Người dùng khôi phục tệp sao lưu `v1`/`v2`/`v3`/`v4` bị mất mạng giữa chừng, xung đột ghi đồng thời từ thiết bị thứ 2 (`RESTORE_CONCURRENCY_CONFLICT`), hoặc deploy client/Rules lệch schema gây lỗi khôi phục hàng loạt.
- **Quy trình diễn tập / xử lý:**
  1. **Detect & Contain:** Tăng đột biến `RESTORE_ROLLED_BACK` / `RESTORE_CONCURRENCY_CONFLICT` / `permission-denied` tại luồng `backup_restore`. Nếu do rollout bản build mới gây lỗi khôi phục, nâng cờ tương thích hoặc giữ cấu trúc Rules backward-compatible (`X13.02`).
  2. **Recover:**
     - Ở mức tài khoản người dùng (`DATA-05`): Mở lại app kích hoạt `BackupPendingCheckpointChecked` -> thực thi `BackupPendingCheckpointRollbackRequested` để hoàn nguyên toàn vẹn từ các chunk `backup_restore_rb_*` tại `users/{uid}/daily_preferences/backup_restore_checkpoint`.
     - Bảo đảm các giao dịch ngân hàng live `verified` và ví được bảo vệ (`isArchived: true`) **không bị xóa hoặc đặt về `0`**.
  3. **Verify Invariants:** Kiểm tra hash snapshot trước/sau hoàn tác khớp 100%, chênh lệch số dư `0 ₫`, không còn tài liệu tạm mồ côi.
- **Trạng thái diễn tập live trên Staging:** **`NOT RUN`** (`X13.03` `BLOCKED`; kịch bản tiêm lỗi `beforeWrite`, `midBatch`, `pruneError`, `concurrentWrite` trên `1.026` bản ghi đã pass trên Host VM tại `BACKUP_RESTORE_DRILL_REPORT.md`).

#### Drill 3 — Lộ hoặc thu hồi token OAuth / webhook secret
- **Tình huống giả lập:** Nghi ngờ rò rỉ `SEPAY_WEBHOOK_SECRET`, cấu hình OAuth Web/Android Client, API token SePay của tài khoản test, hoặc khóa Gemini BYOK trên thiết bị mất cắp.
- **Quy trình diễn tập / xử lý (Bắt buộc Gate Phê duyệt Owner):**
  1. **Detect & Contain tức thì:** Thu thập `correlationId` và mốc thời gian nghi lộ. Tạm dừng endpoint bị ảnh hưởng hoặc nâng `allow_key_rotation` trong quy trình phê duyệt.
  2. **Kiểm tra cổng phê duyệt bắt buộc (`FAIL-CLOSED`):** Kiểm tra `docs/upgrade_v2/state/owner_approvals.json` -> `"allow_key_rotation": false`. **Kỹ sư/Agent KHÔNG tự ý xoay khóa bí mật production/staging hoặc thay đổi OAuth credentials khi chưa có phê duyệt tường minh của Owner.**
  3. **Quy trình phối hợp khi Owner phê duyệt Rotate:**
     - **SePay Webhook Secret:** Owner tạo secret mới trên cổng SePay -> cập nhật Firebase Secret Manager (`firebase functions:secrets:set SEPAY_WEBHOOK_SECRET`) -> deploy lại `sepayWebhook` -> test HMAC-SHA256 hợp lệ & kiểm chứng chữ ký cũ bị từ chối `401`.
     - **SePay User API Token:** Gọi `disconnectBankConnection` (tăng `grantVersion += 1`, hủy quyền đồng bộ cũ) và yêu cầu người dùng liên kết lại bằng token mới.
     - **Google OAuth / Gemini BYOK:** Thu hồi phiên trên Google Cloud Console (bởi Owner) hoặc xóa khóa theo UID trên thiết bị qua `GeminiConnectionDisconnected`.
  4. **Verify Invariants:** Không có log nào in raw secret trước/trong/sau quá trình xoay khóa; webhook/token cũ bị từ chối 100%.
- **Trạng thái diễn tập live trên Staging:** **`NOT RUN`** (`X13.03` `BLOCKED` & `allow_key_rotation: false`).

#### Drill 4 — Đóng nhầm artifact hoặc flavor release (`github` vs `play` / Signing Mismatch)
- **Tình huống giả lập:** Build nhầm APK `github` (có `ENABLE_GITHUB_OTA=true` và `REQUEST_INSTALL_PACKAGES`) để đẩy lên Google Play track, hoặc build AAB/APK ký bằng chứng chỉ `Android Debug` (`CN=Android Debug` / SHA-256 `3c173804...`) thay vì chứng chỉ phát hành (`41dacd83...`).
- **Quy trình diễn tập / xử lý:**
  1. **Detect (Ngăn chặn tự động từ gốc):**
     - `android/app/build.gradle.kts` (`gradle.taskGraph.whenReady`) **fail-closed** nếu chạy release build thiếu keystore production.
     - `scripts/generate_sbom_and_supply_chain_audit.py --check` xác minh `play/AndroidManifest.xml` gỡ `REQUEST_INSTALL_PACKAGES` và `ENABLE_GITHUB_OTA == false`.
     - `scripts/verify_apk_signature.sh --apk <file> --channel <github|play>` đối chiếu với `android/signing/expected_certs.json` -> chặn cứng nếu `CN=Android Debug` hoặc sai SHA-256 `41dacd832b321b7be6b7039c6fc8399656353a984ad21ec352b23def1080c999`.
  2. **Contain & Recover:** Nếu artifact sai đã kịp tải lên bản nháp (Draft/Pre-release): dừng ngay rollout (`0%`), xóa bản nháp/thu hồi release tag sai (chỉ thực hiện khi Owner cho phép), không ghi đè bản release cùng `versionCode` trên kênh khác, rebuild từ đúng commit SHA sau khi xác minh `flavor` & `cert_sha256`.
  3. **Verify Invariants:** Xác nhận `aapt2 dump badging` đúng `package: name='vn.lifeos.app.life_os'`, đúng `versionCode`, khớp file `.sha256`, và Play flavor không còn `REQUEST_INSTALL_PACKAGES`.
- **Trạng thái diễn tập live trên Staging / CI Signing:** **`NOT RUN`** (`X12.04` / `M15.05` `BLOCKED` thiếu 5 GitHub signing secrets `REL-01`).

---

## Phần 4 — `X15.04`: Mô hình Chi phí & Năng lực Tải (Cost & Capacity Model — 27/11/2026)

### 4.1. Ngày đối chiếu & Giả định định giá tham khảo (`27/11/2026`)
- **Ngày lập mô hình:** `27/11/2026`
- **Nguồn đơn giá tham chiếu cần đối chiếu lại tại thời điểm bật billing trên Firebase Console:**
  - Cloud Firestore & Cloud Functions Gen 2 (Blaze Plan, region `asia-southeast1` / Singapore): `https://firebase.google.com/pricing`
  - Gemini Developer API (`gemini-2.5-flash` / `gemini-2.5-pro`): `https://ai.google.dev/pricing`
- **Đơn giá giả định tính toán tham khảo (USD, dùng cho mô hình hóa ngân sách — không phải hóa đơn cam kết):**
  - **Firestore Free Quota (mỗi ngày, Spark & Blaze no-cost tier):** `50.000` reads/ngày, `20.000` writes/ngày, `20.000` deletes/ngày, `1 GiB` storage.
  - **Firestore Blaze vượt hạn mức (ước lượng tham khảo):** `~$0,06 / 100.000 reads`, `~$0,18 / 100.000 writes`, `~$0,02 / 100.000 deletes`, `~$0,18 / GiB-tháng` storage.
  - **Cloud Functions Gen 2 (no-cost tier):** `2.000.000 invocations/tháng`, `400.000 GB-s/tháng`, `200.000 GHz-s/tháng`, `5 GB outbound network/tháng`; vượt ngưỡng `~$0,40 / 1.000.000 invocations` + compute.
  - **Gemini Cloud Opt-in:** Hiện tại LifeOS dùng kiến trúc **BYOK (`GeminiRemoteDataSource`)** — người dùng tự cấu hình khóa trong Android Keystore (`NativeSecureVaultBridge`) và gọi trực tiếp từ thiết bị sau khi qua `GeminiPrivacySanitizer`, nên **chi phí token Gemini phía hạ tầng LifeOS = `$0,00/tháng`**. Bảng dưới vẫn mô hình hóa lượng token opt-in dự kiến (giả sử `15%` MAU bật Cloud AI, trung bình `20` lượt/tháng, `~1.200` input + `400` output tokens/lượt trên `gemini-2.5-flash`) để phục vụ quy hoạch năng lực nếu sau này chuyển sang proxy server.

### 4.2. Giả định hành vi người dùng trung bình mỗi MAU/tháng (Bounded Usage Profile)
- Hoạt động trung bình mỗi MAU/tháng: `10` ngày mở app tích cực, `~40` giao dịch/tháng (kết hợp sync cached + delta), `~8` giao dịch webhook SePay (với nhóm người dùng liên kết ngân hàng ~25% MAU), `~15` thao tác task/calendar/note, `~1` lần sync delta hoặc backup/export.
- Nhờ `LocalCacheBoundarySpec` (Firestore persistence `<= 100 MB`) và phân trang có chặn biên, trung bình 1 MAU tiêu thụ ước tính:
  - **Firestore Reads:** `~900 reads / MAU / tháng` (30 reads/ngày hoạt động)
  - **Firestore Writes:** `~250 writes / MAU / tháng` (bao gồm `ledger_audits`, `inbox`/`outbox` server docs)
  - **Firestore Deletes:** `~60 deletes / MAU / tháng` (chủ yếu dọn TTL `sepay_webhook_inbox` & outbox/rate-limit)
  - **Lưu trữ Firestore + Index overhead (~2,2x):** `~0,45 MB / MAU`
- **Tác vụ định kỳ cố định (`Scheduled Jobs` trong `functions/src/index.ts`, độc lập với MAU):**
  - `retryFailedNotificationOutboxWorker` (`every 5 minutes`, `maxInstances: 1`, batch `50`): `8.640 invocations/tháng`
  - `recoverPendingWebhookInboxWorker` (`every 5 minutes`, `maxInstances: 1`, batch `50+100`): `8.640 invocations/tháng`
  - `recoverStaleAccountDeletions` (`every 15 minutes`, `maxInstances: 1`, batch `25`): `2.880 invocations/tháng`
  - **Tổng nền định kỳ cố định:** **`20.160 invocations/tháng`** (`~1,0%` trong 2M lượt miễn phí/tháng). Lưu ý: Cloud Scheduler yêu cầu gói Blaze khi triển khai thực tế (>3 jobs hoặc Cloud Functions Gen 2).

### 4.3. Bảng Dự báo Năng lực & Chi phí Theo Mốc `1K` / `10K` / `50K` MAU

| Chỉ tiêu / Thành phần | `1.000 MAU` (1K) | `10.000 MAU` (10K) | `50.000 MAU` (50K) | Giới hạn miễn phí & Ghi chú |
|---|---:|---:|---:|---|
| **Firestore Reads / tháng** | `900.000` (~30K/ngày) | `9.000.000` (~300K/ngày) | `45.000.000` (~1,5M/ngày) | Free `1,5M/tháng` (50K/ngày). Vượt ngưỡng tại ~1,7K MAU. |
| **Firestore Writes / tháng** | `250.000` (~8,3K/ngày) | `2.500.000` (~83,3K/ngày) | `12.500.000` (~416,7K/ngày) | Free `600K/tháng` (20K/ngày). Vượt ngưỡng tại ~2,4K MAU. |
| **Firestore Deletes / tháng** | `60.000` (~2K/ngày) | `600.000` (~20K/ngày) | `3.000.000` (~100K/ngày) | Free `600K/tháng` (20K/ngày). |
| **Firestore Storage (Data + 24 Indexes)** | `~0,45 GiB` | `~4,5 GiB` | `~22,5 GiB` | Free `1 GiB`. TTL `7d`/`30d` giữ dung lượng `inbox`/`outbox` phẳng. |
| **Ước tính chi phí Firestore / tháng** | **`~$0,00`** *(trong hạn mức ngày)* | **`~$8,56`** *(trừ free tier)* | **`~$45,00`** | Chưa gồm egress đột biến nếu thiếu cache client. |
| **Cloud Functions Invocations / tháng** *(user + webhook + scheduled)* | `~55.000` *(35K event + 20,16K cron)* | `~370.000` *(350K event + 20,16K cron)* | `~1.770.000` *(1,75M event + 20,16K cron)* | Free `2.000.000/tháng`; dưới 50K MAU vẫn nằm trong hạn mức invocation miễn phí (chỉ phát sinh chi phí compute/Artifact Registry nhỏ nếu vượt GB-s). |
| **Ước tính chi phí Functions + Logs / tháng** | **`~$0,50 – $2,00`** *(Cloud Build/Artifact Registry/Scheduler baseline)* | **`~$3,00 – $8,00`** | **`~$12,00 – $25,00`** | Cần kiểm tra giá Artifact Registry cleanup policy & Cloud Logging exclusion filter. |
| **Gemini Cloud Opt-in Tokens (nếu ước lượng tải 15% MAU)** | `~4,8M tokens` (`$0` BYOK; `~$1,0` nếu server-proxy Flash) | `~48M tokens` (`$0` BYOK; `~$10` nếu server-proxy Flash) | `~240M tokens` (`$0` BYOK; `~$50` nếu server-proxy Flash) | **Hiện hành: `$0` cho hệ thống** vì `GeminiRemoteDataSource` dùng BYOK của người dùng (`cloudAiConsentGranted == true`). |
| **Tổng ngân sách ước tính hạ tầng / tháng (BYOK giữ nguyên)** | **`~$1 – $3 / tháng`** *(Blaze tối thiểu)* | **`~$12 – $17 / tháng`** | **`~$57 – $70 / tháng`** | Đề xuất đặt Budget Alert ở mức `2x` dự toán theo từng giai đoạn tăng trưởng. |

### 4.4. Ràng buộc Bảo vệ Chi phí & Năng lực Tải đã Cài đặt
1. **Pagination & Query Bounds (Cấm quét toàn bảng không giới hạn):**
   - `reconcileBankConnectionViaApi` (`functions/src/index.ts`): chặn cứng `pageSize: 100`, `maxPages: 10` (`<= 1.000` giao dịch mỗi lượt đồng bộ), dừng sớm khi chạm watermark `lastReconciledExternalTxId`.
   - `FirestoreBackupRemoteDataSource`: phân trang `pageSize: 200`, chunk rollback có kiểm soát.
   - Scheduled sweepers: giới hạn mỗi lượt `50` (`recoverNotificationOutbox`, `recoverPendingWebhookInbox`), `100` (`purgeExpiredInboxRecords`), `25` (`recoverStaleAccountDeletions`) và `maxInstances: 1` chống bùng nổ song song.
2. **Client Local Cache Cap:** `FirebaseConfig` / `LocalCacheBoundarySpec` (`lib/app/config/firebase_config.dart`) khóa cứng `<= 100 MB`, cấm `Settings.CACHE_SIZE_UNLIMITED`.
3. **Composite Indexes & TTL:** `firestore.indexes.json` quản lý tập trung `24` composite indexes phục vụ đúng truy vấn lọc theo `(ownerId, occurredAt)`, `(state, nextRetryAtMs)`, `(state, leaseExpiresAtMs)`, `(state, receivedAtMs)`. Dữ liệu tạm tự hết hạn sau `7 ngày` (`INBOX_TERMINAL_TTL_MS`) và `30 ngày` (`INBOX_DEAD_LETTER_TTL_MS`, `DEFAULT_RETENTION_TTL_MS`).
4. **Rate Limiting theo UID (`api_rate_limits`):** `10 req / 60s / UID` cho nhóm banking/invite, `5 req / 60s / UID` cho `deleteUserAccountData`, chống spam gọi Functions.
5. **Ngưỡng Cảnh báo Ngân sách & Cam kết Fail-Closed Chi phí:**
   - Thiết lập Google Cloud Billing Budget Alerts ở các mốc **`50%`**, **`80%`**, **`100%`** và **`120%`** gửi tới email Owner.
   - **CAM KẾT BẤT BIẾN:** Hệ thống và tác nhân tự động **KHÔNG BAO GIỜ tự động nâng cấp gói trả phí hoặc mở rộng hạn mức thanh toán tự động** (`docs/upgrade_v2/state/owner_approvals.json`: `"allow_paid_billing_change": false`). Lưu ý: Budget Alert của Google Cloud chỉ gửi cảnh báo (không tự cắt dịch vụ); mọi hành động tăng quota hoặc nâng cấp thanh toán phải do Owner phê duyệt trực tiếp.

---

## Phần 5 — `X15.05`: Hỗ trợ Người dùng, Chẩn đoán & Vòng đời Bảo trì (Support & Maintenance Lifecycle)

### 5.1. Luồng Phản hồi & Chẩn đoán Trong Ứng dụng (Redacted Diagnostics)
1. **Chẩn đoán Đồng bộ Ngân hàng (`ActivityCenter` — `lib/features/notifications/presentation/pages/activity_and_settings_pages.dart`):**
   - Người dùng mở **Chi tiết -> Chẩn đoán đồng bộ (đã che PII)** (`LifeOsDetailsDiscloseSection`).
   - `NotificationIngestionState.buildRedactedSyncDiagnostics()` xuất JSON qua `exportRedactedJsonString()`, chỉ chứa `correlationId`, số lượng kết nối (`connectedCount/totalConnections`), số tin tạm/chờ đối soát và `redactedErrorStatus` (đã qua `ErrorMapper.redactMessage`). **Không chứa số tài khoản, số tiền hay nội dung tin nhắn.**
2. **Chẩn đoán Giọng nói (`VoiceDiagnosticsPage` — `/voice-diagnostics`):**
   - Hiển thị trạng thái trung thực của bộ nhận dạng offline OS và 4 placeholder `LocalAsrModelStatus.runtimeUnavailable`, không ghi âm thanh hay transcript thô.
3. **Che PII mặc định trên giao diện Hồ sơ (`AccountProfilePage`):**
   - Sử dụng `PrivacyMaskFormatter` che mặc định email, số điện thoại và UID cho đến khi người dùng chủ động nhấn mở xem.

### 5.2. Quy trình Tiếp nhận Yêu cầu Xuất & Xóa Dữ liệu Người dùng (`PRIV-02`)
- **Tự xuất dữ liệu (Portability):** Trong ứng dụng -> **Sao lưu & Khôi phục Toàn vẹn** -> xuất tệp mã hóa chuẩn `v4` (`LifeOS_Backup_v4.lfbk.json`, `PBKDF2-HMAC-SHA256` 210.000 vòng + `AES-256-GCM`). Tệp chứng từ `.enc` cục bộ được giải thích rõ `attachmentsIncluded: false`.
- **Xóa tài khoản tức thì trong app:** **Hồ sơ & Bảo mật Tài khoản -> Xóa tài khoản** -> yêu cầu đăng nhập lại trong `<= 300s` (`RECENT_LOGIN_MAX_AGE_SECONDS`), kiểm tra precondition chủ hộ nhóm gia đình (`FAMILY_OWNER_TRANSFER_REQUIRED`), thực thi `deleteUserAccountData` xóa toàn bộ Firestore cá nhân, server collections và đánh dấu dọn vault cục bộ qua `lifeos_pending_local_deletion_v1__u_<uid>`.
- **Yêu cầu qua Web / Email khi đã gỡ app:**
  - Trang web tĩnh công khai (`web/delete-account.html` & `web/privacy-policy.html`): `https://life-os-vn-2026.web.app/delete-account.html`
  - Hộp thư hỗ trợ & bảo vệ dữ liệu: **`support@lifeos.vn`** *(trạng thái xác minh vận hành hộp thư live & URL public trên Play Console: `BLOCKED` / `G12` chờ Owner xác nhận tại `X14.02`)*.
  - Quy trình xử lý yêu cầu qua Email: Đối chiếu gửi từ đúng email đã đăng ký -> xác nhận tác động nhóm gia đình -> thực thi xóa qua Admin SDK & ghi log redacted -> phản hồi xác nhận hoàn tất trong **tối đa 7 ngày làm việc**.

### 5.3. Mẫu Báo lỗi Chuẩn hóa (Bug & Support Triage Template)

```text
[LIFEOS SUPPORT / BUG REPORT — KHÔNG ĐÍNH KÈM OTP, MẬT KHẨU HOẶC SỐ TÀI KHOẢN]
- Correlation ID: <corr_...>
- App Version & Flavor: <ví dụ: 3.27.3+48 (play | github | web)>
- Thiết bị & OS: <ví dụ: Android 15 (API 35), ARM64>
- Phân hệ (Module): <Auth | Finance/Ledger | SePay Bank Sync | Backup | Family | Calendar | Voice AI>
- Mức độ đề xuất (Sev0..Sev3): <Sev?>
- Mô tả triệu chứng & Các bước tái hiện:
  1. ...
  2. ...
- Kết quả mong đợi vs Thực tế quan sát được:
  ...
- Redacted Diagnostics JSON (dán từ mục "Chẩn đoán đồng bộ (đã che PII)"):
  { ... }
```

### 5.4. Bảng SLA Hỗ trợ Đề xuất theo Mức độ (Proposed — Awaiting Owner Review)

| Mức độ | Phạm vi áp dụng | Thời gian phản hồi đầu (SLA) | Thời gian xử lý mục tiêu / cập nhật |
|---|---|---|---|
| **Sev0** | Sai lệch số dư `verified`, mất dữ liệu, lộ quyền riêng tư, sự cố bảo mật/xóa tài khoản khẩn cấp | `<= 1 giờ` | Cập nhật mỗi `1 giờ`, khắc phục/khoanh vùng mục tiêu `<= 4 giờ` |
| **Sev1** | Không đăng nhập được, đồng bộ ngân hàng/FCM tê liệt diện rộng, crash hàng loạt | `<= 4 giờ` | Mục tiêu khắc phục/workaround `<= 24 giờ` |
| **Sev2** | Lỗi chức năng đơn lẻ có phương án nhập tay thay thế, lỗi khôi phục cần hỗ trợ | `<= 1 ngày làm việc` | Mục tiêu xử lý `<= 3 ngày làm việc` |
| **Sev3** | Góp ý UX, câu hỏi hướng dẫn sử dụng, yêu cầu xuất/xóa dữ liệu qua Web | `<= 2 ngày làm việc` | Hoàn tất xóa/xuất dữ liệu `<= 7 ngày làm việc` |

### 5.5. Lịch Bảo trì & Rà soát Định kỳ Hàng tháng (Monthly Maintenance Lifecycle)

| Chu kỳ | Hạng mục kiểm tra | Công cụ / Bằng chứng thực hiện | Người chịu trách nhiệm |
|---|---|---|---|
| **Mỗi PR / Hàng tuần** | Format, Strict Analyze, Full Flutter Test, Functions Test, Auth+Firestore Emulator & SBOM/Secret Parity | `python scripts/generate_sbom_and_supply_chain_audit.py --check` + `.github/workflows/ci.yml` | CI Automation & Dev Team |
| **Hàng tháng (Tuần 1)** | Kiểm toán phụ thuộc & CVE (`pubspec.lock`, `functions/package-lock.json`, `uuid`/`firebase-admin@14.x` roadmap) | `npm --prefix functions audit --omit=dev`, cập nhật `SBOM_CYCLONEDX.json` | Security / Backend Lead |
| **Hàng tháng (Tuần 2)** | Rà soát mô hình AI & Giấy phép (`assets/models/` SHA-256, `FastText`, kiểm tra trạng thái ADR `Vosk`/`Sherpa-ONNX`, zero `NC`/`ND`) | `flutter test test/unit/v2_w5_ai_model_cards_and_offline_eval_test.dart` + đối chiếu `MODEL_CARDS/` | AI & Compliance Owner |
| **Hàng tháng (Tuần 3)** | Diễn tập Restore & Dọn dẹp job cũ (`v2_w2_backup_export_drill_test.dart`, kiểm tra `account_deletion_jobs` `NEEDS_OPERATOR`, TTL `sepay_webhook_inbox`) | Cập nhật `BACKUP_RESTORE_DRILL_REPORT.md` & log đối soát | Reliability / Ops Lead |
| **Hàng tháng (Tuần 4)** | Đối soát chính sách Google Play Developer Program, Target API, 16 KB ELF, Data Safety, quyền nhạy cảm & xác minh hộp thư `support@lifeos.vn` | Cập nhật `PRIVACY_AND_PLAY_COMPLIANCE.md` & `RELEASE_READINESS.md` | Release Owner |
