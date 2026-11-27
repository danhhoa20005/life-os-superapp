# LIFE OS — FIREBASE MIGRATION & DEPLOYMENT PLAN (v3.27.3 -> v3.27.4)

- **Ngày lập:** 27/11/2026
- **Baseline đã deploy (tham chiếu):** `v3.27.3+48` (`41ed426f8a4a02ed80fb1350ac7692098beb06dc`)
- **Phạm vi thay đổi backend:** `firestore.rules`, `functions/src/accountDeletion.ts`, `functions/src/bankingEngine.ts`, `functions/src/firestoreStore.ts`, `functions/src/index.ts`, `functions/src/requestGuards.ts`, `functions/src/schema.ts`.
- **Trạng thái deploy thực tế:** **`NOT_RUN / BLOCKED`** — Chưa được cấp quyền triển khai lên dự án Firebase Staging/Production. Mọi xác minh hiện tại chạy trên **Firebase Local Auth + Firestore Emulator** (`demo-life-os`).

---

## 1. Thứ tự triển khai bắt buộc (Zero-Downtime Rollout Order)

> [!IMPORTANT]
> Phải triển khai đúng thứ tự **Indexes -> Cloud Functions -> Firestore Rules -> Mobile Client -> App Check Enforcement**. Đảo thứ tự (ví dụ đẩy `firestore.rules` trước khi nâng client hoặc Functions) có thể làm lỗi ứng dụng phiên bản cũ.

### Bước 1 — Firestore Composite Indexes (`firestore.indexes.json`)
- Xác nhận toàn bộ 24 composite indexes trong `firestore.indexes.json` đã ở trạng thái `ENABLED` trên Firebase Console (đặc biệt các nhóm `notification_outbox`, `sepay_webhook_inbox`, `server_bank_connections`, `transactions`, `ledger_audits`).
- Các truy vấn mới trong `v3.27.4`:
  - `accountDeletion.ts` (`recoverStaleAccountDeletionJobs`): dùng truy vấn đơn trường (`status == "in_progress"`, `status == "failed"`, `phase == "RETRYABLE"`, `expiresAtMs <= nowMs`) và lọc `leaseExpiresAtMs` trong bộ nhớ -> **không yêu cầu tạo thêm composite index mới**.
  - `firestoreStore.ts` (`disconnectConnection`): truy vấn bằng (`ownerId == ...` AND `connectionId == ...`) trên `server_bank_account_claims` dùng automatic single-field index merge của Firestore (khuyến nghị bổ sung composite index nếu số lượng claim tăng lớn trên production).
- Lệnh dự kiến (khi có phê duyệt):
  ```bash
  firebase deploy --only firestore:indexes --project <STAGING_OR_PROD_PROJECT_ID>
  ```

### Bước 2 — Cloud Functions v2 (`functions/`)
- Build sạch: `npm --prefix functions ci && npm --prefix functions run lint && npm --prefix functions run build`.
- Các hàm cập nhật chính trong `v3.27.4`:
  1. `deleteUserAccountData` & `recoverStaleAccountDeletions` (`DEL-05`, `DEL-06`):
     - Bổ sung `leaseEpoch`, gia hạn lease định kỳ (`heartbeat`), lưu danh sách `discoveredFamilies` trước khi sửa `memberIds`, tiếp tục phục hồi an toàn sau crash ở mọi phase (`DISCOVERED`, `PURGING_*`, `VERIFYING`, `AUTH_DELETED`, `RETRYABLE`).
     - Không yêu cầu migration schema phá vỡ tương thích ngược: các job cũ thiếu `leaseEpoch` được mặc định về `0` và nâng cấp khi nhận lease mới.
  2. `reconcileBankConnectionViaApi` (`BANK-07`):
     - Cố định cửa sổ `upperBoundIso` (`transaction_date_max`), khóa độc quyền theo kết nối (`reconciliationJobId`, `reconciliationLeaseExpiresAtMs`, `reconciliationJobVersion`), đối chiếu `accountNumber`/`subAccount`/`currency == VND`, và trả kết quả định kiểu (`status`: `completed | incomplete | aborted_revoked | aborted_conflict`, `hasMore`, `watermarkAdvanced`).
     - Tương thích ngược với các tài liệu `server_bank_connections` cũ chưa có trường `reconciliationJobVersion` (mặc định `0`).
  3. `sepayWebhook`, `processWebhookInboxWorker`, `retryFailedNotificationOutboxWorker` (`BANK-08`):
     - Đổi payload FCM hiển thị OS sang thông báo trung tính `"LifeOS · Biến động tài khoản"`, gắn `targetUid`, `android.notification.visibility = "PRIVATE"`, và lọc thiết bị đã đăng xuất/hết hạn/sai chủ sở hữu.
- Giữ `LIFEOS_ENFORCE_APP_CHECK=false` trong giai đoạn canary 24h đầu tiên trên staging.
- Lệnh dự kiến:
  ```bash
  firebase deploy --only functions --project <STAGING_OR_PROD_PROJECT_ID>
  ```

### Bước 3 — Firestore Security Rules (`firestore.rules`)
- Thay đổi quan trọng cần kiểm tra tương thích với phiên bản client trước khi đẩy production:
  1. **`SEC-05`:** Xóa hoàn toàn `isAccountDeletionActive(userId)` (client không thể tự đặt `users/{uid}.deletionInProgress = true`); đóng băng mọi thao tác ghi trên cả `users/{uid}/**`, `families/{familyId}/**` và `family_invites/{code}` khi tồn tại `account_deletion_tombstones/{uid}` do Admin SDK tạo.
     - **Tác động tương thích ngược:** Client `<= v3.27.1` nếu tự ghi `deletionInProgress` trên `users/{uid}` sẽ bị từ chối `403`. Client `v3.27.3+` đã dùng callable `deleteUserAccountData`.
  2. **`SEC-06`:**
     - `ledger_audits.create` bắt buộc `existsAfter(transactions/{txId})` và `tx.walletId == walletId || tx.targetWalletId == walletId`.
     - `wallets.update` cấm client thay đổi `linkedBankConnectionId`, hạ `hasTransactions` từ `true` xuống `false`, hoặc ghi `observedBankBalanceMinor` / `lastObservedBalanceAtEpochMs` / `lastObservedBalanceEventId`.
     - `transactions.create/update` cấm client ghi `externalTransactionId`, `providerEventKey`, `observedBalanceMinor`, `bankVerifiedAt`; khóa `ledgerApplied` trừ chuyển trạng thái hợp lệ `provisional/needsReview -> userConfirmed/rejected`; cho phép `balanceAfterMinor` kiểu `int` khi tạo giao dịch thủ công hoặc duyệt/từ chối giao dịch tạm, nhưng khóa bất biến trên giao dịch `userConfirmed`, `verified`, `bankApi`, `bankWebhook`, `REVERSED`.
  3. **`FIN-01`:** Cho phép client tạo giao dịch `kind in ['adjustment', 'refund', 'reversal']` khi `sourceKind == 'manual'`, `verification == 'userConfirmed'`, và có `adjustmentOfTxId` hoặc `reversalOfId` tồn tại qua `existsAfter(...)`, giữ giao dịch ngân hàng gốc `verified` bất biến.
  4. **`BANK-09`:** Cấm client tạo hoặc nâng cấp `payment_orders.verificationSource` thành `'verifiedByProvider'`; chỉ cho phép `'none' | 'matchedByDevice' | 'userConfirmed'`.
- Lệnh dự kiến:
  ```bash
  firebase deploy --only firestore:rules --project <STAGING_OR_PROD_PROJECT_ID>
  ```

### Bước 4 — Kiểm toán dữ liệu hiện có trên Staging/Production (Dry-Run trước khi khóa cứng)
1. Quét `users/*/transactions` tìm bản ghi cũ có `verification in ['verified', 'verifiedByBank']` nhưng thiếu `externalTransactionId` hoặc `sourceKind not in ['bankWebhook', 'bankApi']` -> lập báo cáo trước khi hạ về `userConfirmed`.
2. Quét `account_deletion_jobs` kẹt ở trạng thái `in_progress` quá TTL -> xác nhận `recoverStaleAccountDeletions` thu hồi sạch.
3. Quét `users/*/payment_orders` chưa có trường `verificationSource` -> Rules `isClientAllowedPaymentOrderVerificationSource` chấp nhận trường vắng mặt (`!('verificationSource' in data)`), đảm bảo **100% tương thích ngược** với đơn VietQR cũ.

### Bước 5 — Lộ trình bật App Check (`SEC-07`)
1. Đăng ký SHA-256 chứng chỉ phát hành (Play App Signing + GitHub Release key) trên Firebase Console -> App Check -> Play Integrity.
2. Quan sát metric App Check ở chế độ `monitor` tối thiểu 48h trên staging & beta kín (xác nhận tỷ lệ request hợp lệ `>= 99%`).
3. Chỉ bật `LIFEOS_ENFORCE_APP_CHECK=true` trên Cloud Functions và bật Enforcement cho Firestore sau khi xác nhận không có client hợp lệ bị chặn oan.

---

## 2. Kế hoạch hoàn tác nhanh (Rollback)
- **Rules Rollback (< 2 phút):** Checkout `firestore.rules` từ tag ổn định trước (`git checkout v3.27.3 -- firestore.rules`) và chạy `firebase deploy --only firestore:rules`.
- **Functions Rollback (< 5 phút):** Deploy lại artifact/commit tag `v3.27.3` (`git checkout v3.27.3`) hoặc rollback revision Cloud Run tương ứng trong Google Cloud Console.
- **Backup/Restore Client Rollback (`DATA-05`):** Không cần migration chiều ngược vì `BackupArchiveCodec` v4 giữ tương thích đọc toàn bộ định dạng `v1`, `v2`, `v3`, và `v4`.
