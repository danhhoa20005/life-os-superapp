# LIFE OS — BACKUP, PORTABILITY & RESTORE DRILL REPORT (`M10.01`, `M10.06`, `M10.07`, `X06.04`)

- **Ngày thực hiện diễn tập:** 27/11/2026
- **Baseline trước thay đổi:** `5398100`
- **Thành phần kiểm chứng:**
  - `lib/features/backup/domain/entities/backup_entities.dart`
  - `lib/features/backup/domain/services/backup_archive_codec.dart`
  - `lib/features/backup/data/datasources/firestore_backup_remote_datasource.dart`
  - `lib/features/backup/data/repositories/backup_repository_impl.dart`
  - `lib/features/backup/presentation/bloc/backup_bloc.dart`
  - `test/unit/v2_w2_backup_export_drill_test.dart`

---

## 1. Ma trận tương thích phiên bản & đa nền tảng (`X06.04`)

### 1.1. Tương thích ngược định dạng sao lưu (`v1` – `v4`)

| Phiên bản | Nhãn định dạng | Thuật toán KDF & Mã hóa | Quyền đọc (Import) | Quyền ghi (Export mới) | `isLegacyFormat` | Xử lý nâng cấp cấu trúc khi Preview/Restore |
|---|---|---|---|---|---|---|
| **v1** | `PersonalDataExport` (JSON thuần không bọc phong bì) | Không mã hóa | Hỗ trợ (Read-only) | **Cấm** | `true` | Chuyển `amount` $\rightarrow$ `amountMinor`, gán `currencyCode: 'VND'`, ánh xạ `privateEvents`/`bankAccounts`, phạm vi `scopedCollectionKeys` chỉ gồm collection thực sự có mặt. |
| **v2** | `LIFEOS_BACKUP_V2` | `PBKDF2-HMAC-SHA256` (4.096 vòng) + `STREAM-SHA256-ETM` (hoặc plaintext có SHA-256) | Hỗ trợ (Read-only) | **Cấm** | `true` | Tự động tổng hợp ví còn thiếu nếu bản ghi `v2` bỏ qua danh sách `wallets`, cảnh báo nâng cấp lên `v4`. |
| **v3** | `LIFEOS_BACKUP_V3` | `PBKDF2-HMAC-SHA256` ($\ge 12.000$ vòng) + `STREAM-SHA256-ETM` | Hỗ trợ (Read-only) | **Cấm** | `true` | Giải mã theo context MAC `PBKDF2-HMAC-SHA256\|<iter>\|STREAM-SHA256-ETM\|`, cảnh báo khuyến nghị xuất lại bản `v4`. |
| **v4 (Chuẩn hiện hành)** | `LIFEOS_BACKUP_V4` (`formatVersion: 4`, `schemaVersion: 4`) | `PBKDF2-HMAC-SHA256` (**210.000 vòng** mặc định; biên giải mã `100.000..1.000.000`) + **AES-256-GCM AEAD** (`package:cryptography`) + AAD gắn phiên bản/KDF/cipher + `plaintextSha256` + `manifest.checksum` | Hỗ trợ đầy đủ | **Mặc định bắt buộc mã hóa** (chỉ cho phép plaintext khi truyền tường minh `allowPlaintextExport: true`) | `false` | Đầy đủ manifest (`schemaVersion`, `createdAtUtc`, `timezoneOffsetMinutes`, `collectionCounts`, `checksum`, `currencyCode: 'VND'`, `attachmentsIncluded: false`, `completeness: 'full'\|'partial'`). |

### 1.2. Tính khả chuyển đa nền tảng (Android / Web / iOS)

| Nền tảng | Đường dẫn thực thi Crypto | Export / Share tệp | Trạng thái kiểm chứng thực tế |
|---|---|---|---|
| **Android (Dart VM + Isolate)** | `runBackupCryptoTask` dùng `Isolate.run` + `package:cryptography` (`AesGcm.with256bits` + `DartPbkdf2`) ngoài UI thread | `MethodChannel('vn.lifeos.app/app_updater')` -> `shareTextFile` (không ghi clipboard) | **Đã kiểm chứng trong VM unit/widget tests** (`createArchiveAsync` $\leftrightarrow$ `previewAndValidateSync` byte-for-byte). Test trên thiết bị Android vật lý: `NOT_RUN`. |
| **Web (`dart.library.isolate == false`)** | Fallback `backup_isolate_runner_stub.dart` chạy đồng bộ trên đường dẫn `Aes256Gcm` + `BackupArchiveCodec.pbkdf2HmacSha256` | Yêu cầu trình duyệt tải tệp qua share/download; không lưu cục bộ ngoài phiên trình duyệt | **Đã kiểm chứng logic tương thích chéo** (`createArchiveSync` giải mã sạch bởi `previewAndValidateAsync` và ngược lại trong `v2_w2_backup_export_drill_test.dart`). Chạy trên trình duyệt thật: `NOT_RUN`. |
| **iOS** | Dùng chung đường dẫn Dart `package:cryptography` + `Isolate.run` như Android | Không có kênh native iOS `shareTextFile` riêng trong workspace hiện tại (fallback ghi tệp cục bộ hoặc cần bổ sung plugin chia sẻ khi mở rộng iOS) | Logic thuần Dart tương thích chéo đã kiểm chứng; chạy trên thiết bị/simulator iOS: `NOT_RUN`. |

---

## 2. Chính sách bảo mật, mật khẩu & giới hạn tệp đính kèm

### 2.1. Chính sách mất mật khẩu / quên passphrase (Zero-Knowledge)
- Tệp sao lưu mã hóa `v4` (`LifeOS_Backup_v4.lfbk.json`) sử dụng mật khẩu do người dùng tự đặt làm đầu vào duy nhất cho `PBKDF2-HMAC-SHA256` (210.000 vòng, salt ngẫu nhiên 16 byte, nonce 12 byte, tag AEAD 16 byte).
- **LifeOS KHÔNG lưu trữ mật khẩu sao lưu, KHÔNG lưu khóa giải mã và KHÔNG có cơ chế escrow/recovery key trên máy chủ Firebase.**
- **Hậu quả trung thực:** Nếu người dùng **quên hoặc làm mất passphrase** của một tệp sao lưu đã mã hóa (`v2`/`v3`/`v4`), **KHÔNG THỂ khôi phục hay bẻ khóa nội dung tệp sao lưu đó** dưới bất kỳ hình thức nào. Khi khôi phục nhập sai mật khẩu hoặc tệp bị chỉnh sửa dù chỉ 1 bit ở header/AAD/ciphertext/tag, bộ giải mã fail-closed ngay (`FormatException`), không ghi bất kỳ log nào chứa passphrase.

### 2.2. Ranh giới tệp đính kèm cục bộ (`attachmentsIncluded: false`)
- Ảnh hóa đơn và giấy tờ trong **Kho giấy tờ (`documents`)** được mã hóa cục bộ trên thiết bị tại `<vaultRoot>/<safeUid>/<attachmentId>.enc` bằng **Android Keystore AES-256-GCM** (`NativeSecureVaultBridge`, khóa phần cứng gắn chặt với thiết bị).
- Khi xuất sao lưu JSON (`exportOwnerData`), `BackupArchiveCodec` và `FirestoreBackupRemoteDataSource`:
  1. **Chỉ xuất metadata tài liệu** (`title`, `folder`, `referenceCode`, `note`, ...), **loại bỏ hoàn toàn** `localAttachmentPath` và đặt `localAttachmentOmitted: true`.
  2. Ghi rõ trong manifest **`attachmentsIncluded: false`** và `limitationsVi` — tuyệt đối không tạo cảm giác giả rằng tệp `.enc` vật lý đã nằm trong tệp sao lưu JSON.
- Nếu đổi máy hoặc gỡ ứng dụng mất dữ liệu cục bộ, bản sao lưu JSON khôi phục lại danh mục và metadata giấy tờ nhưng không khôi phục được tệp ảnh/PDF nhị phân `.enc` đã mất trên máy cũ.

### 2.3. Lọc bí mật & cô lập quyền riêng tư thành viên
- Quá trình export tự động loại bỏ đệ quy mọi trường nhạy cảm/bí mật (`apiToken`, `refreshToken`, `accessToken`, `sepayApiToken`, `webhookSecret`, `password`, `credential`, `privateKey`, `secretKey`, `pin`, `otp`, ...).
- Export cá nhân chỉ bao gồm bản ghi thuộc quyền sở hữu của `ownerId`, loại bỏ dữ liệu thuộc thành viên khác (`ownerId`/`userId` khác) và dữ liệu chia sẻ không gian gia đình (`familyId != null`, `isFamilyShared: true`, `scope: 'family'`).
- Khi khôi phục (`restoreAllOwnerCollections`), mọi cờ xác minh ngân hàng giả mạo từ tệp người dùng bị hạ cấp về `manual` / `userConfirmed`, đồng thời bảo toàn nguyên vẹn các giao dịch ngân hàng live `verified` và ví được bảo vệ.

---

## 3. Runbook xử lý sự cố (Mất thiết bị / Gián đoạn khôi phục / Hỏng tệp)

1. **Mất thiết bị cũ, còn tệp `.lfbk.json` và nhớ passphrase:**
   - Cài đặt LifeOS, đăng nhập tài khoản đích, mở **Sao lưu & Khôi phục Toàn vẹn**, nhập nội dung tệp `.lfbk.json` + passphrase.
   - Hệ thống chạy dry-run kiểm tra AES-256-GCM AEAD + SHA-256 + toàn vẹn khóa ngoại (`walletId`, `targetWalletId`, `vehicleId`, `fundId`) trước khi ghi bất kỳ tài liệu Firestore nào.
   - Chọn `merge` (an toàn, giữ dữ liệu live) hoặc `replaceConfirmed` (cần tích xác nhận tường minh; tự tạo snapshot hoàn tác).
2. **Gián đoạn giữa chừng (tắt app, rớt mạng, lỗi quyền ghi):**
   - Lần mở tiếp theo, `BackupPendingCheckpointChecked` (và `BackupSummaryRequested`) tự kiểm tra `users/{uid}/daily_preferences/backup_restore_checkpoint`.
   - `BackupState` phản ánh trung thực `hasPendingRestoreCheckpoint == true` và `pendingCheckpointStatus` (`staging`, `partial`, `partial_failure_needs_recovery`, hoặc `expired` nếu quá 7 ngày).
   - Người dùng có thể **Hoàn tác an toàn** (`BackupPendingCheckpointRollbackRequested`) để khôi phục lại ảnh chụp trước đó từ các chunk `backup_restore_rb_*` (hoặc dọn các tài liệu tạm của phiên lỗi mà vẫn giữ giao dịch ngân hàng `verified`), hoặc đóng cảnh báo nếu checkpoint đã hết hạn.
   - Toàn bộ thông báo lỗi đều đi qua `ErrorMapper`, không bao giờ hiển thị stack trace Firestore hay đường dẫn/PII.
3. **Mất passphrase hoặc tệp bị cắt xén/chỉnh sửa:**
   - Giải mã thất bại fail-closed. Không có biện pháp phá mã; cần tìm bản sao lưu khác còn nguyên vẹn hoặc đồng bộ lại dữ liệu hiện có trên Cloud Firestore (nếu vẫn còn phiên đăng nhập/dữ liệu trên máy chủ).

---

## 4. Kết quả đo thực tế bài diễn tập tự động (Restore Drill)

- **Lệnh kiểm chứng:** `flutter test --no-pub test/unit/v2_w2_backup_export_drill_test.dart`
- **Môi trường đo:** Flutter Host VM (`Windows`) với `FakeFirebaseFirestore`, `LifeOsSyntheticFixtureFactory` (seed `20261127`), `LifeOsFaultInjector`, cấu hình phân trang `pageSize: 200`, và `BackupArchiveCodec` sản xuất (`PBKDF2-HMAC-SHA256` **210.000 vòng** + `AES-256-GCM` trên Isolate).

### 4.1. Bảng kết quả theo quy mô dữ liệu

| Quy mô diễn tập | Số bản ghi | Export + Mã hóa | Giải mã + Kiểm tra SHA-256 | Khôi phục (`replaceConfirmed` / `merge`) | Kích thước tệp `.lfbk.json` | Sai lệch số dư VND | Khớp Hash Snapshot & Re-export Checksum |
|---|---:|---:|---:|---:|---:|---:|---|
| **Empty Archive** | `0` | — | — | Thành công (`committed: 0`) | — | `0 ₫` | Khớp 100% |
| **Single Record** | `1` (1 ví `777.000 ₫`) | — | — | Thành công (`committed: 1`) | — | `0 ₫` (`777.000 ₫`) | Khớp 100% |
| **1.000+ Scale Drill (vượt mốc batch 500 Firestore)** | **`1.026`** (4 ví + 1.008 giao dịch thu/chi/chuyển khoản + danh mục + ngân sách + việc + ghi chú + metadata giấy tờ) | **`2.757 ms`** | **`1.460 ms`** | **`1.462 ms`** (`committed: 1.026`, re-run `merge` idempotent `skipped: 1.026`, `committed: 0`) | **`808.443 bytes`** (~789,5 KiB) | **`0 ₫`** trên cả 4/4 ví so với oracle độc lập | **Khớp 100%** (cả hash Firestore nghiệp vụ giữa `uidA` $\rightarrow$ `uidB` lẫn canonical checksum vòng kín `export(uidA) -> restore(uidB) -> export(uidB)`) |

> **Lưu ý trung thực phạm vi đo:** Số liệu thời gian (`RTO`) trên được đo trên `FakeFirebaseFirestore` cục bộ tại host VM, chưa bao gồm độ trễ mạng thực tế tới Cloud Firestore Staging/Production (độ trễ mạng Firestore thật trên thiết bị vật lý hiện ở trạng thái `NOT_RUN`). **RPO = 0 giao dịch đã ghi nhận** đối với mọi snapshot xuất nhất quán thành công nhờ cơ chế kiểm tra bất biến `wallets`/`transactions` đầu-cuối khi export.

### 4.2. Kết quả diễn tập tiêm lỗi theo giai đoạn (`LifeOsFaultInjector`)

| Điểm tiêm lỗi (`LifeOsFaultPoint`) | Giai đoạn xảy ra | Kết quả mong đợi & quan sát thực tế |
|---|---|---|
| `beforeWrite` (`writeIndex == 1`, `permissionRevoked`) | Trước khi ghi ví đầu tiên | Hủy khôi phục, rollback về trạng thái trước đó, `checkpoint.status == 'rolled_back'`, snapshot hash giữ nguyên 100%. |
| `midBatch` (`writeIndex == 10`, `timeoutAfterCommit`) | Giữa chừng ghi 15 giao dịch | Tự động rollback toàn bộ bản ghi đã staging, `checkpoint.status == 'rolled_back'`, 0 rò rỉ dữ liệu dở dang. |
| `pruneError` (`onBeforePrune`, `permissionRevoked`) | Giai đoạn dọn bản ghi cũ trong `replaceConfirmed` | Không nuốt lỗi prune; rollback toàn bộ, giữ nguyên ghi chú/ví/giao dịch gốc 100%. |
| `concurrentWrite` (`before_concurrency_check`) | Có tiến trình khác sửa tài liệu trong khi đang khôi phục | Phát hiện `CONFLICT_FAILURE`, tự động rollback an toàn về ảnh chụp ban đầu. |
| Bảo toàn giao dịch ngân hàng live `verified` | Khi `replaceConfirmed` thành công sau cùng | Giao dịch `bankWebhook`/`verified` (`tx_live_verified`) giữ nguyên bất biến; ví bảo vệ chuyển sang `isArchived: true`, không bị xóa. |
