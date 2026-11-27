# LIFE OS — KIẾN TRÚC, ADR, LƯỢC ĐỒ & QUY ƯỚC PHÁT TRIỂN (`ARCHITECTURE_ADR_AND_CONVENTIONS.md`)

- **Phạm vi Master Spec v2:** `X01.04`, `X01.05` *(mở rộng [docs/ARCHITECTURE.md](../ARCHITECTURE.md) và [docs/DECISIONS.md](../DECISIONS.md) từ MVP lên toàn bộ 18 module `M01`–`M18` & `X01`–`X15`)*
- **Nhánh / Baseline SHA:** `agy/v3.27.4-security-stabilization` (`df70358`)
- **Ngày cập nhật:** 27/11/2026

---

## 1. Kiến trúc Tổng thể Clean Architecture + Event-Driven BLoC (`X01.01`, `X01.04`)

LifeOS tuân thủ nghiêm ngặt ranh giới **Feature-First Clean Architecture**:

- **Presentation Layer (`lib/features/*/presentation/`, `lib/core/widgets/`, `lib/core/motion/`, `lib/app/`):** 100% Event-driven `Bloc<Event, State>` (`0 Cubit`, `0 context.watch`, `0 .showSnackBar(`), giao diện sử dụng hệ thống token `TammySemanticColors` + `AppTheme` + `LifeOsMotionHost` + `LifeOsTopToastHost`.
- **Domain Layer (`lib/features/*/domain/` & các Pure-Dart Engines trong `lib/core/`):** Không import Flutter UI (`package:flutter/material.dart` hay `widgets.dart`), Firebase (`cloud_firestore`, `firebase_auth`), hay `flutter_bloc` (được bảo vệ tự động bởi `test/unit/architecture_boundary_guard_test.dart`).
- **Data & Platform Layer (`lib/features/*/data/`, `lib/core/services/`, `android/`, `functions/`):** Thực thi Firestore DTO mapping, Kotlin MethodChannel/EventChannel có `bridgeGeneration` chống callback trễ, và Cloud Functions Admin SDK + App Check + Idempotency.

```mermaid
flowchart TD
    UI["Presentation Layer: 41 GoRoutes + Pure BLoC + Motion v2"]
    DOM["Pure-Dart Domain Engines & UseCases: Ledger, Sync, Guard, Drafts"]
    DATA["Data Layer: Repositories, RemoteDataSources, SecureVault Bridges"]
    FB["Firebase Emulator / Cloud: Auth, Firestore Rules, Cloud Functions"]
    AND["Android Kotlin: NotificationListener, Keystore AES-GCM, Alarm, Widget"]

    UI -->|"Dispatch Immutable Event"| DOM
    DOM -->|"Returns Result/Failure (fpdart)"| DATA
    DATA -->|"Strict UID/Family Paths + OpId"| FB
    DATA -->|"Session-Fenced Generation Guard"| AND
```

### 1.1. Danh mục Pure-Dart Engines đã Bóc tách Sạch (`X01.04`)

| Phân hệ / Nhiệm vụ | Tệp Pure-Dart / JVM Domain Engine thực tế | Quy mô (LOC) | Trách nhiệm cốt lõi |
|---|---|---|---|
| **Sổ cái & Đối soát (`M03`, `X03.01`–`X03.03`)** | `lib/features/transactions/domain/entities/ledger_command_and_reconciler.dart` | `1.299` | Chuẩn hóa `LedgerCommand`, phân loại provenance (`trustedServerBank` vs `manualAdjustment`), đối soát opening + delta. |
| **Tính toàn vẹn Sổ cái (`X03.02`)** | `lib/features/transactions/domain/entities/ledger_integrity_engine.dart` | `344` | Quản lý bất biến `LedgerAuditRecord`, trạng thái xác minh `PROVISIONAL / VERIFIED / REVERSED`. |
| **Tổng hợp Tiền tệ Nguyên đồng (`M05`)** | `lib/features/transactions/domain/entities/financial_aggregation_engine.dart` | `562` | Tổng hợp thuần `int` minor units VND, tách `internalTransferMinor` và `refundMinor` khỏi thu/chi. |
| **Nhập & Lọc CSV An toàn (`M03`, `M10`)** | `lib/features/transactions/domain/entities/transaction_csv_import_engine.dart` | `598` | Import CSV gắn cờ `userConfirmed` (không bao giờ tự phong `verified`), chống công thức CSV injection. |
| **Sync Protocol & Xung đột (`X04.02`)** | `lib/core/offline/offline_sync_protocol.dart` | `1.670` | `OutboxConflictPolicy` theo domain (`idempotentLedger`, `calendarEtag`, `serverAuthoritativeFamily`, `lastWriteWins`). |
| **Offline Outbox (`X04.01`)** | `lib/core/offline/offline_outbox_service.dart` | `1.333` | Hàng đợi bền vững `(uid, operationId)`, trạng thái `queued -> inFlight -> confirmed/retry/conflict/deadLetter`. |
| **Cô lập Phiên A→B (`X04.04`)** | `lib/core/session/lifeos_session_coordinator.dart` | `1.209` | Session generation barrier chặn late callback khi đổi tài khoản hoặc logout offline. |
| **Draft Store & Search Index (`X04.05`)** | `lib/core/storage/versioned_draft_store.dart` | `1.228` | Draft theo `(uid, scope, formKey)` có `schemaVersion`, `expiresAtUtc`, fail-closed denylist, `VietnameseTextNormalizer`. |
| **Global Search & Command (`M12`, `X04.05`)** | `lib/core/search/global_search_and_command_engine.dart` | `526` | Tìm kiếm theo ngữ nghĩa tiếng Việt & phân quyền scope RBAC. |
| **Bảo vệ Tự động hóa (`M13.02`)** | `lib/features/automation/domain/services/automation_authorization_guard.dart` | `368` | Chặn mọi rule đọc dữ liệu nhóm trái phép, chặn giả mạo `bank_verified`, bắt buộc confirm khi ghi tiền. |
| **Kiểm tra Rule Automation (`M13.01`)** | `lib/features/automation/domain/services/automation_rule_validator.dart` | `933` | Schema DSL & migration v1→v2 fail-closed cho automation rule. |
| **Sao lưu & Giải mã v4 (`M10`, `X06.01`)** | `lib/features/backup/domain/services/backup_archive_codec.dart` | `1.582` | Codec AES-256-GCM + PBKDF2 + dry-run checksum + giải mã ngược v1..v4. |
| **Parser Thông báo Ngân hàng (`M04`)** | `lib/core/security/bank_notification_parser.dart` | `1.285` | Tách `OtpRedactor` & parser thông báo ngân hàng thuần Dart không phụ thuộc Android/Flutter. |
| **Ngân sách & Chu kỳ (`M05`, `F04`)** | `lib/features/budgets/domain/entities/budget_lifecycle_engine.dart` | `381` | Biên thời gian tháng chuẩn kể cả năm nhuận `29/02` và rollover policy. |
| **Cầu nối Native An toàn (`X07.02`)** | `android/app/src/main/kotlin/vn/lifeos/app/life_os/LifeOsBridgeSecurity.kt` | `183` | Session generation Kotlin, canonical path cache export, allowlist host/widget. |

### 1.2. Nợ kỹ thuật Tệp Lớn cần tiếp tục Bóc tách ở các chu kỳ sau (`X01.04`)
Dù logic domain cốt lõi đã tách sang các engine thuần trên, một số trang Presentation & Data Repository vẫn vượt ngưỡng **2.500 LOC** do chứa nhiều sheet/sub-panel nội bộ và nhiều collection stream gộp:
- Presentation lớn: `motion_samples_part1.dart` (`6.815`), `finance_page.dart` (`4.957`), `motion_samples_part2.dart` (`4.548`), `family_page.dart` (`4.186`), `quick_create_hub_sheet.dart` (`3.412`), `today_page.dart` (`3.393`), `planning_page.dart` (`3.246`), `lifeos_design_system.dart` (`2.885`), `auto_tx_and_report_pages.dart` (`2.611`), `notifications_privacy_page.dart` (`2.588`), `family_funds_page.dart` (`2.559`).
- Data/Service lớn: `firestore_backup_remote_datasource.dart` (`4.482`), `notifications_repository_impl.dart` (`3.436`), `file_storage_service.dart` (`2.644`), `family_repository_impl.dart` (`2.514`).
- **Chiến lược khuyến nghị:** Chỉ tách từng widget card/section hoặc repository sub-adapter theo đường may đã có widget/emulator regression test bao phủ, tuyệt đối không viết lại hàng loạt đồng thời.

---

## 2. Nhật ký Quyết định Kiến trúc Bổ sung (`ADR-006` .. `ADR-011`)

*(Nối tiếp `ADR-001` .. `ADR-005` trong [docs/DECISIONS.md](../DECISIONS.md))*

### ADR-006: Hợp đồng Bút toán Lũy đẳng & Nguồn Chân lý Provenance (`X03.01`)
- **Vấn đề:** Trước đây giao dịch thủ công, CSV import, thông báo Android và SePay webhook dễ ghi đè trường xác minh hoặc tạo trùng khi retry mạng.
- **Quyết định:** Chuẩn hóa mọi thay đổi ví qua `LedgerCommand` mang `operationId` duy nhất (`LedgerCommandSources`), phân biệt rõ `trustedServerBank` vs `userConfirmedManual` vs `manualAdjustment`. Cloud Firestore Rules và `TransactionCsvImportEngine` từ chối mọi gói ghi từ client tự gán `verified`/`bank_verified`.
- **Đánh đổi & Rollback:** Tạo thêm lớp chuyển đổi tại data source nhưng loại bỏ 100% nguy cơ cộng đúp tiền khi retry ngoại tuyến.

### ADR-007: Hàng đợi Ngoại tuyến & Giao thức Giải quyết Xung đột theo Domain (`X04.01`–`X04.02`)
- **Vấn đề:** Chiến lược "Last-Write-Wins" cho toàn app sẽ làm ghi đè sai số dư tiền tệ khi hai thiết bị sửa đồng thời offline.
- **Quyết định:** Áp dụng `OutboxConflictPolicy`: `idempotentLedger` (không LWW tiền, reconcile từ projection/audit), `calendarEtag` (gộp field không trùng hoặc hỏi người dùng), `serverAuthoritativeFamily` (Rules & Functions quyết định quyền nhóm).

### ADR-008: Rào chắn Phiên A→B & Bridge Generation (`X04.04`, `X07.02`)
- **Vấn đề:** Callback bất đồng bộ (AI stream, Firestore listener, Android MethodChannel) của User A hoàn thành chậm có thể render hoặc ghi vào không gian User B.
- **Quyết định:** Dùng `LifeOsSessionCoordinator` trên Dart và `LifeOsBridgeSecurity.bridgeGeneration` bên Kotlin; mọi giao dịch chuyển user `A -> B` tăng generation, hủy listener cũ và fail-closed mọi kết quả sai generation.

### ADR-009: Kho Bản nháp Phiên bản Hóa & Fail-Closed Sensitive Denylist (`X04.05`)
- **Vấn đề:** Lưu bản nháp dùng chung key dễ làm lộ nội dung giữa các tài khoản hoặc vô tình lưu `otp`/`password`/`token`/`rawAudio` ra đĩa.
- **Quyết định:** Tạo `VersionedDraftStore` thuần Dart phân vùng cứng `(uid, scope, formKey)` kèm `schemaVersion` + `expiresAtUtc` TTL và bộ lọc `SensitiveDraftGuard` (ném `DraftSecurityException` trước khi chạm RAM hay storage adapter). Cho phép nạp adapter mã hóa `CallbackDraftStorageAdapter` nối `NativeSecureVaultBridge` mà không kéo phụ thuộc Flutter vào tầng core storage.

### ADR-010: Backup Archive v4 AES-256-GCM + Tương thích Ngược v1..v4 (`X06.01`, `M10`)
- **Vấn đề:** Cần mã hóa mặc định sao lưu kèm kiểm tra toàn vẹn nhưng không làm mất khả năng khôi phục dữ liệu cũ của người dùng.
- **Quyết định:** `BackupArchiveCodec` chuẩn hóa header v4 có KDF + AES-GCM authenticated encryption, preview read-only (`PREVIEWED -> SNAPSHOT_READY -> STAGING -> VALIDATING -> COMMITTING -> VERIFYING -> COMPLETED`), không tin cờ `verified` từ tệp JSON bên ngoài, vẫn hỗ trợ bộ đọc chuyển đổi `v1..v3`.

### ADR-011: Chuẩn Hóa WCAG 2.2 AA bằng Relative Luminance & Touch Target 48dp (`M18.01`, `X09.05`)
- **Vấn đề:** `ThemeData.estimateBrightnessForColor` của Flutter dùng công thức YIQ cũ chọn sai màu chữ trắng trên đỏ `Dark` `#F87171` (**2.77:1**), một số viền ô nhập/gradient/nút phụ dưới 3:1 hoặc 48dp.
- **Quyết định:** Dùng `error.computeLuminance() > 0.179` cho `TammySemanticColors.onError`, nâng tối đa tương phản trên cả 4 theme (`>= 4.5:1` chữ, `>= 3.0:1` UI border/switch) và ép kích thước tối thiểu `48×48dp` cho nút/chip tương tác chia sẻ (giữ ngoại lệ `44×48dp` có kiểm soát cho cụm 5 nút trên Top Bar `360dp`).

---

## 3. Luồng Dữ liệu Phiên làm việc, Draft & Bảo vệ Đọc/Ghi

```mermaid
sequenceDiagram
    participant U as User Session
    participant SC as LifeOsSessionCoordinator
    participant DS as VersionedDraftStore
    participant VA as CallbackDraftStorageAdapter

    U->>SC: switchUser A -> B
    SC->>DS: switchUser(fromUid: A, toUid: B)
    DS->>DS: Clear in-memory cache
    DS->>VA: Delete all draft keys of uid A
    DS->>DS: Bind activeUid = B
    U->>DS: saveDraft(uid: B, scope, formKey, payload)
    DS->>DS: SensitiveDraftGuard check denylist
    alt Contains password / otp / token / rawAudio
        DS-->>U: Throw DraftSecurityException (0 bytes written)
    else Payload clean
        DS->>VA: Write versioned JSON envelope with schemaVersion & expiresAtUtc
        DS-->>U: Return VersionedDraftRecord
    end
```

---

## 4. Lịch sử Phiên bản Schema (`Schema Version History`)

| Thành phần / Collection | Vị trí khai báo thật trong code | Các phiên bản | Chính sách tương thích & Nâng cấp |
|---|---|---|---|
| **Backup Archive (`BackupArchiveCodec`)** | `lib/features/backup/domain/services/backup_archive_codec.dart:19` | `v1 .. v4` *(hiện tại `v4`)* | Hỗ trợ đọc & nâng cấp `v1..v3 -> v4` khi restore; từ chối bản > `v4` (`Unsupported`). |
| **Core Backup Engine** | `lib/core/backup/lifeos_backup_restore_engine.dart:113` | `v1 -> v2` *(hiện tại `v2`)* | Tự nâng cấp v1 lên v2 trong bộ nhớ, bảo toàn checksum SHA-256. |
| **Automation Rules** | `lib/features/automation/domain/entities/automation_entities.dart:441` | `v1 -> v2` *(hiện tại `v2`)* | `AutomationRuleValidator` đọc bản `v1`, điền trường an toàn thành `v2`, từ chối action ngoài allowlist. |
| **Draft Store** | `lib/core/storage/versioned_draft_store.dart:519` | `v1+` *(mặc định `v1`)* | Cho phép truyền `DraftSchemaMigrator` nâng `old -> expected`; fail-closed `schemaMismatch` nếu bản lưu > `expected` hoặc thiếu migrator. |
| **User Profile (`UserModel`)** | `lib/features/authentication/data/models/user_model.dart:35` | `v1 -> v2` *(hiện tại `v2`)* | Fallback an toàn sang `2` với user document cũ chưa có trường `schemaVersion`. |
| **Transactions (`TransactionModel`)** | `lib/features/transactions/data/models/transaction_models.dart:328` | `v1 -> v2` *(hiện tại `v2`)* | Hỗ trợ `amountMinor` int64 VND và trường `verificationStatus` chuẩn hóa. |
| **Banking Notifications & Inbox** | `notifications_repository_impl.dart:1322, 1775, 2001` & `functions/src/firestoreStore.ts:485` | `v1`, `v2` | `bank_connections` / `payment_orders` dùng `v2`; log đối soát `reconciliationAudit.ts:109` dùng `v1`. |
| **Vehicles & Behavior Metrics** | `vehicle_repository_impl.dart:483`, `behavior_domain.dart:598` | `v1` | `UxMetricsSnapshot` và `vehicle` / `maintenances` đang ở `v1`; `voice_diagnostics.dart:183` dùng `'voice_diag_v2'`. |

---

## 5. Quy ước Lập trình & Checklist Review 2 Hướng (`X01.05`)

### 5.1. Quy ước Bắt buộc Dự án LifeOS
1. **State management:** 100% `Bloc<Event, State>` + `Equatable` + `bloc_concurrency` (`0 Cubit`, `0 context.watch`).
2. **UI & Accessibility:** 100% dùng `LifeOsTopToast` (0 `.showSnackBar(`), dùng `softWrap: true` + `Expanded`/`Flexible`/`Wrap`/`FittedBox` (0 `TextOverflow.ellipsis`), bật `FontFeature.tabularFigures()` cho số tiền/ODO/phần trăm, vùng chạm tương tác `>= 48×48dp` (trừ Top Bar `44×48dp`), che mặc định PII qua `PrivacyMaskFormatter`.
3. **Motion:** Đi qua `lib/core/motion/` (`LifeOsMotionScope`), luôn tôn trọng OS `disableAnimations` / `reduceMotion`.
4. **Money & Security:** Tiền tệ chỉ dùng `int amountMinor` VND, mutation tiền phải qua `operationId` + server provenance, không autosave secrets.

### 5.2. Checklist Review 2 Hướng trước khi Merge
- **Hướng 1 — Tính đúng đắn & Bảo mật (Correctness / Security):**
  - [ ] Mutation tài chính có `operationId`, giữ bất biến tổng ví và không giả mạo trạng thái `verified` từ client/CSV/backup?
  - [ ] Mọi đường đọc/ghi Firestore và native callback có rào UID/generation chống rò A→B?
  - [ ] Không lọt PII, OTP, token, passphrase hay URL/secret production vào code hoặc log?
- **Hướng 2 — Bảo trì & Hiệu năng (Maintainability / Performance):**
  - [ ] Domain logic nằm ở Pure Dart (không import Flutter/Firebase), test được qua unit/property test?
  - [ ] Query danh sách lớn có `.limit` / pagination hoặc selector/virtualization; không tạo ticker rò rỉ hay animation leak?
  - [ ] `dart format`, `flutter analyze --fatal-infos --fatal-warnings`, và toàn bộ suite regression chạy xanh không skip test quan trọng?

---

## 6. Môi trường & Lệnh Kiểm thử Chuẩn Không Cần Secret Production

```bash
# Chuẩn bị thư viện (hỗ trợ offline)
flutter pub get --offline

# 1. Định dạng & Phân tích tĩnh mức nghiêm ngặt
dart format --output=none --set-exit-if-changed lib test
flutter analyze --fatal-infos --fatal-warnings --no-pub

# 2. Chạy kiểm thử Flutter (Architecture Guard, Ledger, Draft Store, UX/WCAG 2.2 AA)
flutter test --no-pub test/unit/architecture_boundary_guard_test.dart
flutter test --no-pub test/widget/v2_w4_ux_accessibility_matrix_test.dart
flutter test --no-pub

# 3. Chạy Cloud Functions & Firebase Local Emulator (dữ liệu giả demo-life-os, 0 secret thật)
cd functions && npm ci && npm run typecheck && npm test
firebase emulators:exec --only auth,firestore --project demo-life-os "node --test --test-concurrency=1 firebase/rules_tests/firestore.rules.spec.mjs firebase/rules_tests/run_emulator_rules_tests.mjs firebase/rules_tests/run_full_emulator_e2e.mjs"

# 4. Chạy Android Native JVM Security Unit Tests
cd android && ./gradlew :app:testPlayDebugUnitTest :app:testGithubDebugUnitTest
```
