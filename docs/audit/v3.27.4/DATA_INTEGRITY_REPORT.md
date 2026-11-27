# LIFE OS — DATA INTEGRITY & LEDGER INVARIANT REPORT (v3.27.4)

- **Ngày lập:** 27/11/2026
- **Nhánh:** `agy/v3.27.4-security-stabilization` (code integration HEAD: `0732d93`)

---

## 1. Bất biến sổ cái kép (Double-Entry Ledger Invariants — `SEC-06`, `FIN-01`)

### 1.1. Bất biến được cưỡng chế đồng thời ở Client + Firestore Rules + Backend
1. **Phương trình kiểm toán ví (`ledger_audits`):**
   - `previousBalanceMinor + deltaMinor == newBalanceMinor` (số nguyên VND `int`, không dùng số thực dấu phẩy động).
   - `ledger_audits.create` trong `firestore.rules` bắt buộc `existsAfter(users/{uid}/transactions/{txId})` và `tx.walletId == walletId || tx.targetWalletId == walletId`.
   - `wallets.update` khi thay đổi `balanceMinor` bắt buộc `lastAuditId` là một bản ghi `ledger_audits` mới hoàn toàn (`!exists` trước tx và `existsAfter` trong cùng tx), cùng đúng `walletId`, `previousBalanceMinor == oldBalance`, `newBalanceMinor == newBalance`.
2. **Bảo vệ nguồn xác thực ngân hàng (`SEC-06`, `FIN-01`):**
   - Client bị cấm tuyệt đối tạo/sửa `externalTransactionId`, `providerEventKey`, `observedBalanceMinor`, `bankVerifiedAt` trên `transactions`, và bị cấm sửa `linkedBankConnectionId`, hạ `hasTransactions`, hoặc ghi `observedBankBalanceMinor` trên `wallets`.
   - Khi đảo bút toán (`reverseTransaction`) hoặc hoàn tiền một phần (`createPartialRefundAdjustment`) trên giao dịch ngân hàng đã xác thực (`VERIFIED` / `bankApi` / `bankWebhook`), client **không bao giờ sửa bản gốc**; hệ thống tạo bút toán bù trừ liên kết idempotent (`adj_rev_<txId>` hoặc `refund_<txId>_<opId>`) thỏa mãn `isValidFin01LinkedCreate` trong `firestore.rules` và kiểm soát trần hoàn tiền tích lũy `refundedSoFar + refundAmountMinor <= orig.amountMinor`.
3. **Bằng chứng kiểm thử thuộc tính 10.000 thao tác (Seeded Property Test):**
   - Trong `test/unit/v3274_ledger_reversal_banking_test.dart`, bộ kiểm thử cố định seed `Random(20261127)` thực thi **10.000 thao tác hỗn hợp** (thu, chi, chuyển khoản nội bộ 2 ví, hoàn tiền một phần hợp lệ & vượt trần, đảo bút toán thường & giao dịch ngân hàng bất biến, lặp idempotent) trên 5 ví -> **khớp chính xác 100% số nguyên VND từng ví so với mô hình tham chiếu, 0 sai lệch, 0 âm bất hợp lệ, 0 sửa bản gốc ngân hàng**.

---

## 2. Toàn vẹn khôi phục sao lưu & mật mã (`DATA-05`, `CRYPTO-01`)

1. **Mật mã chuẩn `cryptography: ^2.9.0` (`CRYPTO-01`):**
   - Loại bỏ hoàn toàn 100% mã AES-GCM tự cài đặt (`S-box`, `MixColumns`, `GHASH`, `GCTR`); ủy thác sang `AesGcm.with256bits()` và `Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: 210000)`.
   - Xác minh bằng 4 bộ vector chuẩn **NIST SP 800-38D (TC 13, 14, 15, 16)**, kiểm thử giả mạo ciphertext/tag/AAD, sai mật khẩu, 50 nonce/salt ngẫu nhiên không trùng, và tương thích đọc ngược `v1`/`v2`/`v3`.
2. **Khôi phục an toàn không phá dữ liệu (`DATA-05`):**
   - **Dry-run `BackupRestorePlan`:** Xác thực toàn bộ schema, khóa ngoại `walletId` và `targetWalletId` trước khi ghi bất kỳ tài liệu nào; xác định `scopedCollections` dựa trên `presentCollectionKeys` để bản sao lưu cũ/thiếu không xóa nhầm collection không có trong gói (ví dụ `documents`, `vehicles`).
   - **Pre-restore Snapshot & Auto-Rollback:** Chụp trạng thái trước khi ghi kèm `concurrencyToken`; tính và ghi số dư ví đối soát trực tiếp (**không bao giờ đặt số dư ví về `0` giữa chừng**); không nuốt lỗi khi prune (`pruneErrors`); xác minh bất biến hậu khôi phục (`_verifyPostRestoreInvariants`) trước khi đánh dấu `backup_restore_checkpoint.status = 'completed'`; tự động hoàn tác về snapshot gốc nếu gặp lỗi ghi, xung đột đồng thời hoặc lỗi prune.
   - **Hạ quyền provenance:** Mọi giao dịch nhập từ tệp sao lưu người dùng bị hạ về `sourceKind: 'manual'`, `verification: 'userConfirmed'` và tước sạch các trường ngân hàng (`observedBalanceMinor`, `referenceCode`, `sourceEventKey`...), đồng thời bảo toàn nguyên vẹn giao dịch ngân hàng live `verified`.

---

## 3. Toàn vẹn hàng đợi ngoại tuyến, đối soát ngân hàng & xóa tài khoản (`DATA-06`, `BANK-07`, `DEL-05`, `DEL-06`)

1. **Durable File-Backed Outbox (`DATA-06`):**
   - Ghi tệp nguyên tử `<file>.tmp.<nonce>` -> `flush: true` -> `.bak` -> `renameSync`; khôi phục tự động từ `.bak` và cách ly tệp JSON hỏng không xóa im lặng.
   - Bộ đếm `_sessionGeneration` + `activeUserId` hủy toàn bộ `flushDue` đang bay ngay lập tức khi đổi hoặc đăng xuất tài khoản.
   - Kiểm thử tải **1.000 thao tác `enqueue` + `flushDue` đồng thời**: **0 thao tác bị mất, 0 thao tác thực thi trùng**.
2. **Đối soát SePay an toàn (`BANK-07`):**
   - Cố định cửa sổ `upperBoundIso` (`transaction_date_max`) + vùng chồng lấp `overlapItems` + khóa độc quyền mỗi kết nối (`reconciliationJobId` + `reconciliationJobVersion`) + xác thực `accountNumber`/`subAccount`/`currency == VND` từng dòng.
   - Kiểm thử **1.250 giao dịch nhiều trang có chèn giao dịch mới giữa chừng**: mọi giao dịch hợp lệ xử lý đúng 1 lần, watermark không bao giờ tiến trước khi hoàn tất hoặc khi có xung đột/thu hồi.
3. **Xóa tài khoản toàn vẹn không mồ côi (`DEL-05`, `DEL-06`):**
   - Backend lưu bền vững `discoveredFamilies` vào `account_deletion_jobs/{uid}` trước khi sửa `memberIds`, gia hạn lease theo heartbeat và kiểm tra fencing `leaseEpoch` chống worker cũ ghi đè.
   - Client ghi marker bền vững `lifeos_pending_local_deletion_v1__u_<uid>` trước khi gọi xóa và hỗ trợ tiếp tục dọn cục bộ ngay cả khi phiên Firebase Auth đã bị thu hồi, giữ nguyên 100% dữ liệu/vault/báo thức/outbox của tài khoản khác trên cùng thiết bị.
