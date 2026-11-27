# LIFE OS v2 — MIGRATION DRY-RUN & LEGAL DELETION COMPATIBILITY REPORT (`M02.06`, `X05.02`)

- **Workstream:** W2 — Session, Cache & Migration (`M02.06 [P0]`, `X05.02 [P0]`)
- **Ngày lập báo cáo:** 27/11/2026
- **Nguồn đối chiếu trực tiếp:**
  - `firestore.rules` (quy tắc `users/{userId}`, `medications`, `health_logs`, `medical_profiles`, `families`)
  - `functions/src/accountDeletion.ts` (`deleteUserAccountData`, `runAccountDeletion`, `recoverStaleAccountDeletionJobs`)
  - `lib/features/notifications/data/repositories/notifications_repository_impl.dart` (`deleteAccountAndPersonalData`, `resumePendingLocalDeletionCleanupIfAny`)
  - `lib/features/backup/data/datasources/firestore_backup_remote_datasource.dart` (`BackupRestorePlan`, `restoreAllOwnerCollections`)
  - `lib/core/backup/lifeos_backup_restore_engine.dart` & `lib/features/backup/domain/services/backup_archive_codec.dart`
  - `lib/core/services/personal_alarm_service.dart` & `lib/core/offline/offline_outbox_service.dart`
  - `web/delete-account.html` & `web/privacy-policy.html`
  - `docs/upgrade_v2/DATA_INVENTORY.md`

---

## 1. Kiến trúc Pipeline Migration 9 Giai đoạn (`X05.02`)

Mọi thay đổi schema Cloud Firestore, sao lưu/khôi phục và lưu trữ cục bộ trên thiết bị tuân thủ nghiêm ngặt quy trình 9 bước có kiểm soát vòng đời:

```text
discover -> dry-run -> snapshot -> expand -> compatible reads/writes -> chunked backfill -> validate -> switch -> contract
```

### 1.1. Chi tiết từng giai đoạn & Cổng kiểm soát

| STT | Giai đoạn | Mục tiêu kỹ thuật | Cơ chế kiểm soát / Fencing / Ngưỡng dừng |
|---|---|---|---|
| 1 | **`discover`** | Quét kiểm kê toàn bộ collection theo UID (`users/{uid}/**`), tài nguyên nhóm (`families/{fid}/**`), server collections và local vault keys (`_v1`/`_v2`). | Phân trang theo `FieldPath.documentId` (`pageSize = 200`, `firestore_backup_remote_datasource.dart`); phân loại rõ legacy keys và bản ghi thiếu `schemaVersion`. |
| 2 | **`dry-run`** | Xây dựng kế hoạch biến đổi chỉ đọc (`BackupRestorePlan` / migration manifest), tính trước `plannedWriteUnits`, phát hiện xung đột ID, bản ghi sai định dạng (`corruptedPayload`) và đối chiếu số dư sổ cái. | **Stop threshold:** Dừng ngay nếu phát hiện sai lệch số dư ví `verified`, bản ghi hỏng vượt ngưỡng, hoặc `schemaVersion` vượt quá `currentSchemaVersion`. |
| 3 | **`snapshot`** | Chụp bản sao lưu trước biến đổi (mã hóa AES-256-GCM v4 + SHA-256 checksum) hoặc di chuyển key cũ sang vùng cách ly không phá hủy (quarantine). | Không ghi đè hoặc xóa dữ liệu cũ trước khi snapshot/quarantine xác nhận thành công. Ví dụ: `lifeos_personal_alarms_v1` được đưa vào `lifeos_personal_alarms_legacy_quarantine_v1`. |
| 4 | **`expand`** | Mở rộng schema/key đích mới song song với cấu trúc cũ (ví dụ thêm trường có default an toàn hoặc key theo UID `lifeos_personal_alarms_v2__u_<uid>`). | Client cũ và client mới đều đọc/ghi an toàn trong cửa sổ nâng cấp hỗn hợp; không xóa trường/key cũ ở bước này. |
| 5 | **`compatible reads/writes`** | Reader chấp nhận cả schema cũ (`v1`) và mới (`v2`–`v4`) kèm chuẩn hóa tại biên (`fromJson`/`fromFirestore`); writer ghi đồng thời trường tương thích hoặc nâng cấp `schemaVersion` một cách idempotent. | Kiểm tra tương thích 2 phiên bản app cùng hoạt động; bản ghi `verified` từ ngân hàng (`tx_bank_verified`, `w_bank_verified`) được bảo vệ bất biến. |
| 6 | **`chunked backfill`** | Chạy backfill theo lô phân trang (`limit(200..400)`) có checkpoint theo cursor/dải ID và lease fencing (`leaseOwner`, `leaseEpoch`, `leaseExpiresAtMs`). | **Retries & Fencing:** Backoff giới hạn; worker giữ lease quá hạn bị fence ngay bởi kiểm tra `leaseEpoch` trong transaction (giống `accountDeletion.ts`), ngăn double-apply khi chạy lại. |
| 7 | **`validate`** | Đối chiếu tổng số bản ghi theo collection, kiểm tra checksum SHA-256, kiểm chứng bất biến sổ cái (`open + income - expense == close`) và kiểm tra không còn bản ghi dị tật chưa cách ly. | **Fail-closed:** Không cho phép chuyển sang `switch`/`contract` nếu bất kỳ invariant nào fail (`verifiedClean != true`). |
| 8 | **`switch`** | Chuyển nguồn đọc/ghi chính sang schema/key mới (hoặc hoàn tất `replaceConfirmed` sau khi toàn bộ write thành công 100%). | Nếu ghi giữa chừng thất bại ở `restoreAllOwnerCollections`, hủy trước bước `prune` để giữ nguyên 100% dữ liệu gốc. |
| 9 | **`contract`** | Thu gọn/dọn trường hoặc key dư thừa **chỉ sau khi** xác minh tỷ lệ client nâng cấp đạt ngưỡng an toàn và `validate` pass 100%. | Không chạy `contract` tự động trong cùng vòng đời với `discover`; mọi thao tác dọn key legacy phải có xác nhận tường minh hoặc qua TTL kiểm soát. |

---

## 2. Kiểm soát `schemaVersion` & Tương thích Đa Phiên bản

Bảng tổng hợp các thực thể mang `schemaVersion` hoặc phiên bản cấu trúc đã kiểm chứng trong mã nguồn hiện tại:

| Thành phần / Tệp nguồn | Khóa / Trường phiên bản | Giá trị hiện tại | Chiến lược đọc tương thích & nâng cấp |
|---|---|---|---|
| `UserModel` (`lib/features/authentication/data/models/user_model.dart`) | `schemaVersion` | `2` | Default fallback `2` khi đọc `DocumentSnapshot`; giữ nguyên các trường bảo mật server-controlled qua Firestore Rules. |
| `TransactionModels` (`lib/features/transactions/data/models/transaction_models.dart`) | `schemaVersion` | `2` | Chuẩn hóa số tiền bằng `int` minor units (`amountMinor`), bảo toàn `verified` provenance khi khôi phục. |
| `NotificationsRepositoryImpl` (`lib/features/notifications/data/repositories/notifications_repository_impl.dart`) | `schemaVersion` | `1` / `2` | Đồng bộ cài đặt thông báo & bản ghi đồng bộ với fallback an toàn theo field. |
| `VehicleRepositoryImpl` (`lib/features/vehicles/data/repositories/vehicle_repository_impl.dart`) | `schemaVersion` | `1` | Đọc/ghi tài liệu phương tiện và bảo dưỡng theo cấu trúc v1 scoped theo UID. |
| `UxMetricsSnapshot` (`lib/core/behavior/behavior_domain.dart`) | `schemaVersion` | `1` | `UxMetricsSnapshot.currentSchemaVersion = 1`; fallback an toàn khi thiếu trường. |
| `LifeOsBackupRestoreEngine` (`lib/core/backup/lifeos_backup_restore_engine.dart`) | `schemaVersion` | `2` (min `1`) | Từ chối `schemaVer > currentSchemaVersion` (fail-closed chống downgrade ngược), tự nâng v1 -> v2 khi preview/restore. |
| `BackupArchiveCodec` (`lib/features/backup/domain/services/backup_archive_codec.dart`) | `schemaVersion` / Format | `v4` (`AES-256-GCM`) | Giới hạn kích thước `<= 25 MB`, giới hạn KDF `100k..1M` vòng, hỗ trợ đọc archive cũ để khôi phục nhưng bắt buộc xuất mới chuẩn v4. |
| `VoiceDiagnostics` (`lib/features/voice_assistant/domain/services/voice_diagnostics.dart`) | `schemaVersion` | `'voice_diag_v2'` | Payload chẩn đoán thuần kỹ thuật, không chứa PII. |
| `PersonalAlarmStore` (`lib/core/services/personal_alarm_service.dart`) | Key storage | `v1` -> `v2__u_<uid>` | `lifeos_personal_alarms_v1` tự động chuyển sang `lifeos_personal_alarms_legacy_quarantine_v1` (không tự hòa trộn vào tài khoản đang đăng nhập); chỉ migrate khi người dùng xác nhận (`importQuarantinedLegacyAlarmsForActiveUser`). |
| `OfflineOutboxService` (`lib/core/offline/offline_outbox_service.dart`) | Key & Atomic File | `v1__u_<uid>` | Tệp nguyên tử `.tmp.<nonce>` -> `flush: true` -> `.bak` -> `renameSync`; lỗi JSON đưa vào quarantine (`__corrupted_<ts>`) thay vì xóa âm thầm. |

### Quy tắc xử lý lỗi bản ghi & gián đoạn migration
- **Dữ liệu hỗn hợp / hai phiên bản app cùng chạy:** Giai đoạn `expand` và `compatible reads/writes` bắt buộc giữ nguyên các trường đọc cũ cho tới khi `validate` hoàn tất trên toàn tập dữ liệu.
- **Bản ghi sai cấu trúc (`malformed record`):** Cách ly vào khóa/bảng quarantine có log `correlationId` (không chứa PII), tăng bộ đếm lỗi; nếu vượt ngưỡng dừng thì ngắt lô backfill và giữ nguyên checkpoint cuối cùng hợp lệ.
- **Migration bị gián đoạn giữa chừng:** Ghi checkpoint theo cursor `FieldPath.documentId` và `leaseEpoch`; lần chạy kế tiếp khôi phục từ checkpoint, kiểm tra idempotency theo `operationId`/`docId` để không bao giờ áp dụng trùng.

---

## 3. Kế hoạch Xử lý Dữ liệu Legacy Sức khỏe (`medications`, `health_logs`, `medical_profiles`)

Để tuân thủ chặt chẽ chính sách **Google Play Health Apps Policy** sau khi LifeOS ngừng cung cấp tính năng y tế/sức khỏe, các subcollection legacy dưới `users/{userId}/` được xử lý theo mô hình **Read + Delete Only (chỉ đọc để người dùng tự kiểm tra/xuất và xóa sạch)**:

1. **Khóa ghi ở tầng Security Rules (`firestore.rules`, dòng 770–787):**
   - `match /medications/{medId}`, `match /health_logs/{logId}`, `match /medical_profiles/{profileId}` đều áp dụng:
     - `allow read: if isOwner(userId);`
     - `allow delete: if isActiveOwner(userId);`
     - `allow create, update: if false;`
2. **Không tạo mới / không khôi phục ghi đè từ client:**
   - Không nằm trong `FirestoreBackupRemoteDataSource._firestoreCollectionByBackupKey`, ngăn việc restore từ bản sao lưu cũ tái tạo dữ liệu y tế vào Firestore.
3. **Xóa sạch hoàn toàn khi xóa tài khoản (`DEL-05/06`):**
   - Cloud Function `deleteUserAccountData` (`functions/src/accountDeletion.ts`) dùng Admin SDK `recursiveDelete` trên `users/{uid}`, đảm bảo toàn bộ `medications`, `health_logs`, `medical_profiles` bị xóa triệt để và được xác minh sạch ở pha `VERIFYING` (đã có test kiểm chứng trong `functions/src/test/firestore_emulator.test.ts` và `test/unit/audit_2026_11_27_vietqr_sepay_deletion_test.dart`).

---

## 4. Chiến lược Rollback & Forward-Fix

| Tình huống sự cố | Thời điểm phát hiện | Hành động bắt buộc | Đảm bảo toàn vẹn |
|---|---|---|---|
| Lỗi kiểm tra schema / checksum / sai lệch dry-run | Trước `chunked backfill` (`discover`/`dry-run`) | Hủy pipeline ngay; không tạo bản ghi mới. | 0 ghi lên dữ liệu live. |
| Lỗi mạng / timeout / xung đột ghi trong `chunked backfill` | Trước `switch` | Dừng lô hiện tại, giữ checkpoint + snapshot; cho phép **rollback** bằng cách giữ nguồn đọc cũ và vô hiệu hóa đường đọc mới, hoặc **retry** an toàn nhờ idempotency + `leaseEpoch`. | Không xóa dữ liệu cũ; không làm hỏng trạng thái giao dịch đang chạy. |
| Phát hiện bản ghi hỏng cục bộ / thiếu trường phụ sau `switch` | Sau `switch`, trước `contract` | **Forward-fix:** chạy backfill vá theo `schemaVersion` từ checkpoint mới với fallback reader tương thích ngược; **tuyệt đối không downgrade ngược schema** gây mất dữ liệu user mới tạo. | Bảo toàn dữ liệu phát sinh sau thời điểm `switch`. |
| Lỗi giữa chừng khi `replaceConfirmed` restore | Trong `FirestoreBackupRemoteDataSource.restoreAllOwnerCollections` | Dừng ngay trước bước `prune`; giữ nguyên dữ liệu cũ và các bản ghi `tx_bank_verified` / `w_bank_verified`. | Zero data loss cho giao dịch ngân hàng đã xác minh. |

---

## 5. Kế hoạch Tương thích Xóa Tài khoản Hợp pháp (`M02.06` — In-App & Web)

### 5.1. Bản đồ phạm vi dữ liệu khi xóa tài khoản
1. **Không gian cá nhân Firestore (`users/{uid}/**`):** Toàn bộ ví, giao dịch, kiểm toán sổ cái, ngân sách, lịch riêng, công việc, phương tiện, tài liệu, quy tắc AI, thói quen, ghi chú, `bank_accounts`, `consents`, và 3 subcollection legacy (`medications`, `health_logs`, `medical_profiles`).
2. **Không gian nhóm gia đình (`families/{fid}/**`):**
   - Chủ sở hữu nhóm có `> 1` thành viên: **Chặn fail-closed** với mã `FAMILY_OWNER_TRANSFER_REQUIRED` (`BLOCKED_PRECONDITION`), hủy tombstone nếu chưa xóa dữ liệu nào, buộc chuyển quyền chủ nhóm hoặc xóa thành viên khác trước.
   - Chủ sở hữu nhóm đơn (`solo family`): Xóa toàn bộ cây dữ liệu nhóm và `family_invites` liên quan.
   - Thành viên thường: Gỡ `uid` khỏi `memberIds`/`memberRoles`/`memberNames`, xóa `availability` cá nhân, **bảo toàn lịch sử sổ quỹ chung** của các thành viên còn lại.
3. **Collection chỉ máy chủ (`OWNER_SCOPED_SERVER_COLLECTIONS` trong `functions/src/accountDeletion.ts`):**
   - `server_bank_connections`, `server_bank_account_claims`, `server_source_events`, `sepay_webhook_inbox`, `notification_outbox`, `bank_reconciliation_jobs`, `family_invite_rate_limits`.
   - Thu hồi kết nối ngân hàng, tăng `grantVersion`, giải phóng claim và xóa toàn bộ bản ghi thuộc `uid`.
4. **Dữ liệu cục bộ trên thiết bị:**
   - `SparkSafeFileStorageService` (`<vaultRoot>/<safeUid>/`), `NativeSecureVaultBridge.clearSecretsForUser(uid)`, `OfflineOutboxService` (`offline_outbox_queue_v1__u_<uid>`), `PersonalAlarmStore` (`palarm_<safeUid>_*`), `UserBehaviorPrefs`, `NativeHomeWidgetBridge` — cô lập chặt chẽ theo UID để **không ảnh hưởng dữ liệu của UID khác trên thiết bị dùng chung**.

### 5.2. Quy trình xóa tức thì trong ứng dụng (In-App Flow)
1. Người dùng vào **Hồ sơ & Bảo mật Tài khoản -> Xóa tài khoản** (`lib/features/authentication/presentation/pages/account_profile_page.dart`).
2. `NotificationsRemoteDataSource.deleteAccountAndPersonalData(uid)` thực hiện tuần tự:
   - Kiểm tra precondition chủ nhóm (`FAMILY_OWNER_TRANSFER_REQUIRED`) và xác thực đăng nhập gần đây `<= 5 phút` (`REQUIRES_RECENT_LOGIN`, khớp `RECENT_LOGIN_MAX_AGE_SECONDS = 300` trên backend).
   - Ghi marker bền vững `lifeos_pending_local_deletion_v1__u_<uid>` vào Vault **trước khi** gọi Cloud Function (`DEL-05`).
   - Gọi Cloud Function `deleteUserAccountData` (vùng `asia-southeast1`), xác minh server trả về `ok == true && verifiedClean == true && status == 'completed' && authDeleted != false` (fail-closed: không xóa local vault nếu server chưa xác nhận sạch).
   - Thực thi `_completeLocalDeletionCleanup(uid)` và gỡ marker `lifeos_pending_local_deletion_v1__u_<uid>`.
3. **Chống bypass Security Rules (`firestore.rules`, dòng 259–284):**
   - Client bị chặn hoàn toàn `allow delete: if false;` trên `users/{userId}` và cấm tự ghi `deletionInProgress`, `deletionStartedAt`, `accountFrozen`, `deletedAt`, `serverRole`, `role`. Máy chủ là tác nhân duy nhất điều phối xóa dữ liệu.
4. **Phục hồi job bị treo / crash giữa chừng:**
   - **Backend:** Máy trạng thái `account_deletion_jobs/{uid}` (`REQUESTED -> AUTHORIZED -> FROZEN -> DISCOVERED -> PURGING_SHARED_REFERENCES -> PURGING_PRIVATE_DATA -> VERIFYING -> AUTH_DELETED -> COMPLETED`) kết hợp `account_deletion_tombstones/{uid}` (`DEFAULT_RETENTION_TTL_MS = 30 ngày`). Sweeper `recoverStaleAccountDeletionJobs` chạy mỗi 15 phút tự động nối lại các job quá hạn lease (`DEFAULT_DELETION_LEASE_MS = 5 phút`) hoặc ở trạng thái `RETRYABLE` (tối đa `MAX_DELETION_RECOVERY_ATTEMPTS = 10`, sau đó chuyển `NEEDS_OPERATOR`), và chỉ dọn `completed` jobs / `deleted` tombstones sau khi hết `expiresAtMs`.
   - **Client:** Nếu app mất mạng/crash sau khi server đã xóa Auth, lần khởi động kế tiếp `resumePendingLocalDeletionCleanupIfAny(uid)` đọc marker bền vững và hoàn tất dọn cục bộ mà không cần phiên Firebase Auth còn hiệu lực.

### 5.3. Quy trình xóa qua Web công khai (`web/delete-account.html`)
- **URL công khai:** `https://life-os-vn-2026.web.app/delete-account.html` (được liên kết từ `web/privacy-policy.html` và `lib/core/widgets/lifeos_legal_policy_dialogs.dart`).
- **Đối tượng áp dụng:** Người dùng đã gỡ ứng dụng hoặc không còn đăng nhập được vào app.
- **Cơ chế chống giả mạo & SLA:**
  - Biểu mẫu Web tạo sẵn email xác minh chính chủ (`mailto:support@lifeos.vn`) kèm Email đăng ký, UID (tùy chọn) và phạm vi yêu cầu (`full_account` hoặc `data_only`).
  - Hỗ trợ viên xác minh quyền sở hữu qua email đăng ký trước khi kích hoạt xóa phía máy chủ; cam kết xử lý hoàn tất trong tối đa **7 ngày làm việc**.
- **Chính sách lưu giữ (Retention):** Không giữ lại dữ liệu cá nhân sau khi xóa hoàn tất; nhật ký hệ thống ẩn danh không gắn UID tự động hết hạn sau **30 ngày**; tombstones/job metadata hết hạn sau `DEFAULT_RETENTION_TTL_MS` (30 ngày).

### 5.4. Ma trận kịch bản kiểm thử tương thích xóa tài khoản

| Kịch bản | Cơ chế xử lý kỳ vọng | Trạng thái kiểm chứng tại W2 |
|---|---|---|
| **Tài khoản còn app (xóa trực tiếp)** | `deleteUserAccountData` hoàn tất xóa Firestore + Server collections + Auth; client dọn vault/outbox/alarms theo đúng UID. | Đã kiểm chứng trong Emulator & Unit tests (`reaudit_v3272_deletion_banking_data_test.dart`, `v3274_ledger_reversal_banking_test.dart`). |
| **Người dùng đã gỡ app (Web/Email)** | Truy cập `web/delete-account.html`, gửi email xác minh tới `support@lifeos.vn`, SLA tối đa 7 ngày làm việc. | Đã xác minh nội dung & liên kết `web/delete-account.html` + `web/privacy-policy.html`. |
| **Job bị gián đoạn (Pending job / crash)** | Server `recoverStaleAccountDeletionJobs` nối lại các pha `DISCOVERED`/`PURGING_*`/`VERIFYING`/`AUTH_DELETED`; client `resumePendingLocalDeletionCleanupIfAny` dọn tiếp dù đã mất Auth. | Đã kiểm chứng logic trong `accountDeletion.ts` & `v3274_ledger_reversal_banking_test.dart`. |
| **Tài khoản đã xóa (`already deleted`)** | `isAuthUserNotFoundError` (`auth/user-not-found`) không làm sập bước xóa Auth; tombstone ngăn tái kích hoạt trái phép trong TTL; client signOut sạch. | Đã xác minh xử lý `auth/user-not-found` trong `accountDeletion.ts` & `notifications_repository_impl.dart`. |
| **Staging/Production Live Firebase Deployment** | Triển khai thực tế hàm Cloud Functions & Hosting `web/delete-account.html` lên project staging/production để kiểm tra end-to-end. | `NOT RUN` (ngoài phạm vi offline worktree W2; thực hiện tại Gate Staging/Release). |
