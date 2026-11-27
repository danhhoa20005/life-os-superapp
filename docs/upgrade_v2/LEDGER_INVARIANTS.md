# LIFE OS — LEDGER INVARIANTS, MONEY VALUE OBJECT & RECONCILIATION SPEC (`M03.01`, `X03.01`, `X03.03`)

- **Phạm vi:** Wave W1 (`W1-Money-Ledger` — P0)
- **Nguồn đối chiếu mã nguồn:**
  - `lib/core/utils/vnd_amount.dart` (`VndAmount`)
  - `lib/features/transactions/domain/entities/ledger_integrity_engine.dart` (`LedgerIntegrityEngine`, `LedgerAuditRecord`, `LedgerVerificationStatuses`)
  - `lib/features/transactions/domain/entities/ledger_command_and_reconciler.dart` (`LedgerCommand`, `CanonicalLedgerLeg`, `LedgerReconciler`, `LedgerReconciliationReport`)
  - `lib/features/transactions/domain/entities/transaction_entities.dart` (`WalletEntity`, `TransactionEntity`)
  - `lib/features/transactions/domain/entities/financial_aggregation_engine.dart` (`FinancialAggregationEngine`)
  - `lib/features/transactions/data/datasources/transaction_remote_datasource.dart` & `firestore.rules`

---

## 1. Quy ước Money Value Object (`VndAmount` — `M03.01`)

1. **Đơn vị nguyên thống nhất (Exact Integer Minor Units):**
   - Với đồng Việt Nam (`VND`), `1 VND = 1 int` (`minor`).
   - Toàn bộ tính toán sổ cái, tổng hợp, chuyển khoản, chia tiền và hoàn tiền **TUYỆT ĐỐI KHÔNG** đi qua `double` / IEEE-754 floating-point; mọi phép nhân/chia thập phân ở boundary parser và bộ chia đều dùng số học nguyên `BigInt`.
2. **Phạm vi an toàn (Dart 64-bit, Firestore, JS `Number.MAX_SAFE_INTEGER`):**
   - `VndAmount.maxAllowedMinor = 1000000000000000` ($10^{15}$ VND = 1 triệu tỷ ₫).
   - `VndAmount.jsSafeMaxInt = 9007199254740991` ($2^{53} - 1$).
   - `VndAmount.effectiveMaxMinor = min(maxAllowedMinor, jsSafeMaxInt) = 1000000000000000`.
   - Mọi input vượt ngưỡng `effectiveMaxMinor` (hoặc vượt `jsSafeMaxInt`) bị từ chối ở boundary, không cắt bớt âm thầm (`silent truncation`).
3. **Hợp đồng Parsing & Tương thích ngược:**
   - `VndAmount.tryParseInput(String raw)`: Giữ 100% tương thích ngược cho `BankNotificationParser` và dữ liệu thông báo cũ (tách dấu `+`/`-` ở chuỗi biến động số dư).
   - `VndAmount.tryParsePositiveAmount(String raw)`: Boundary parser nghiêm ngặt cho giao dịch/ngân sách/nhập liệu người dùng:
     - Từ chối nghiêm ngặt số âm (`"-50000"`, `"-50k"`, `"âm 50k"`), `0`, `"0.00"`, `NaN`, `Infinity`, dấu ngoặc âm, chuỗi rác hỗn hợp (`"phở 35k"`, `"35k abc"`), số thập phân sub-VND không có đơn vị (`"1.5"`, `"1.2345k"`), và giá trị vượt `effectiveMaxMinor`.
     - Hỗ trợ chuẩn vi/en & shorthand tiếng Việt qua nhân thập phân `BigInt`: `1.200.000`, `1,200,000`, `1,2 triệu`, `1.5tr`, `1tr2`, `500k`, `35.5k`, `35k5`, `45 nghìn`, `45 ngàn`, `2 tỷ`, `1 triệu 200 nghìn`, `1 triệu rưỡi`, `500.000 đ`, `500,000.00 VND`.
   - `VndAmount.tryParseSignedDelta(String raw)`: Hỗ trợ delta âm/dương/0 hợp lệ trong đoạn `[-effectiveMaxMinor, +effectiveMaxMinor]`.
   - **Bất biến Round-trip:**
     - `VndAmount.tryParsePositiveAmount(VndAmount.format(x)) == x` với mọi `x ∈ [1, effectiveMaxMinor]`.
     - `VndAmount.tryParseSignedDelta(VndAmount.format(x)) == x` với mọi `x ∈ [-effectiveMaxMinor, effectiveMaxMinor]`.
4. **Chia tiền xác định (`VndAmount.splitDeterministic` & `splitWeightedDeterministic`):**
   - Áp dụng **Hamilton Largest Remainder Method** (số học nguyên / `BigInt`).
   - Bảo đảm $\sum_{i=0}^{parts-1} share_i = totalMinor$ chính xác đến từng `1 VND`:
     - `splitDeterministic(1, 3)` $\rightarrow$ `[1, 0, 0]` (tổng `= 1`).
     - `splitDeterministic(100000, 3)` $\rightarrow$ `[33334, 33333, 33333]` (tổng `= 100000`).
     - `splitDeterministic(100007, 20)` $\rightarrow$ `7 × 5001 + 13 × 5000 = 100007`.

---

## 2. Canonical Ledger Command & Append-Only Event (`X03.01`)

1. **Cấu trúc `LedgerCommand` (`Equatable`, Domain thuần Dart):**
   - `operationId`: khóa idempotency ổn định theo thao tác (`(ownerId, operationId)` duy nhất).
   - `actorId`: chủ thể thực hiện lệnh (backend vẫn luôn xác minh từ `auth.uid`).
   - `kind`: `TransactionKind` (`income`, `expense`, `transfer`, `creditCardPayment`, `reversal`).
   - `direction`: `'debit'` hoặc `'credit'`, phải khớp `kind` (`income` $\leftrightarrow$ `credit`, `expense`/`transfer`/`creditCardPayment` $\leftrightarrow$ `debit`).
   - `walletId` & `targetWalletId`:
     - `income`/`expense`: cấm gán `targetWalletId`.
     - `transfer`/`creditCardPayment`: bắt buộc có `targetWalletId` và `targetWalletId != walletId`.
   - `amountMinor`: số nguyên dương thuộc `[1, effectiveMaxMinor]`.
   - `currencyCode`: mặc định `'VND'` (từ chối ngoại tệ khi chưa có schema tỷ giá & provenance).
   - `expectedVersion`: số nguyên `>= 0` phục vụ optimistic concurrency control.
   - `source`: nguồn phát sinh (`manual`, `manual_reversal`, `bankWebhook`, `sepay_webhook`, ...).
   - `occurredAt`: thời điểm phát sinh nghiệp vụ.
2. **Phân loại tin cậy & tách `provisional` khỏi `posted`:**
   - `LedgerCommandTrustClass`: phân tách rõ `trustedServerBank` (bắt buộc `isServerTrustedContext == true` và có `sourceEventKey` hoặc `externalTransactionId`), `manualAdjustment`, và `userConfirmedManual`. Client **KHÔNG** được phép phát hành lệnh `trustedServerBank`.
   - `LedgerCommand.toCanonicalLegs(nextProjectionVersion: ...)`:
     - Từ chối ngay nếu `isProvisional == true` — trạng thái tạm (`provisional`) **không bao giờ** đi thẳng vào bút toán `posted`.
     - Sinh danh sách `CanonicalLedgerLeg` với `entryId` và `auditId` xác định (`leg_<op>_0` / `aud_<op>`, hoặc cặp `leg_<op>_src` + `leg_<op>_dst` / `aud_<op>_src` + `aud_<op>_dst`).

---

## 3. Bất biến Sổ cái: Balance, Transfer, Split & Reversal (`X03.02`)

1. **Phương trình số dư ví:**
   $$\text{balance}(w) = \text{opening}(w) + \sum_{l \in \text{PostedLegs}(w)} \Delta_l$$
   và với từng bản ghi `LedgerAuditRecord`:
   $$\text{previousBalanceMinor} + \text{deltaAmountMinor} = \text{newBalanceMinor}$$
2. **Bất biến chuyển khoản nội bộ (`transfer` / `creditCardPayment` / đảo chuyển khoản):**
   - Luôn có đúng 2 chân đối ứng trên 2 ví khác nhau (`walletId != targetWalletId`).
   - Tổng đại số các chân chuyển khoản luôn bằng `0`:
     $$\Delta_{\text{src}} + \Delta_{\text{dst}} = (-A) + (+A) = 0$$
   - Không làm phình `incomeMinor` hoặc `grossExpenseMinor` trong `FinancialAggregationEngine`.
3. **Bất biến Split Transaction:**
   - Mọi dòng tách (`TransactionSplitLine`) phải có `amountMinor > 0` và `categoryName` khác rỗng.
   - $\sum \text{splitLines.amountMinor} = \text{tx.amountMinor}$.
4. **Bất biến Reversal & Partial Refund:**
   - Bút toán đảo (`kind == reversal`) hoặc hoàn một phần phải liên kết `reversalOfId` tới giao dịch gốc, không vượt số tiền gốc còn lại, và idempotent theo `operationId` (`rev_<id>` hoặc `adj_rev_<id>`).
   - Giao dịch ngân hàng đã `VERIFIED` là **bất biến**: client không sửa đổi bản ghi gốc; mọi điều chỉnh đối ứng tạo doc mới (`adj_rev_<id>` / `refund_<id>_<op>`) với `sourceKind = manual`, `verification = userConfirmed`.

---

## 4. Reconciler Độc lập & Chính sách Kiểm toán (`X03.03`)

`LedgerReconciler.reconcile(...)` là bộ đối soát **chỉ đọc (non-destructive)**:
- Tính lại độc lập `expectedBalance = opening + sum(posted deltas)` cho mọi ví.
- Kiểm tra bất biến `transferNetDelta == 0` và đối khớp leg audit.
- Phát hiện:
  1. `balanceDrifts`: lệch giữa số dư thực tế trên ví và sổ cái độc lập.
  2. `orphanWalletRefs`: giao dịch/audit trỏ tới `walletId` không tồn tại trong `wallets` hoặc `archivedWalletIds` (có hỗ trợ `walletIdAliases`).
  3. `missingAuditTxIds`: giao dịch đã ghi sổ (`isConfirmedInLedger && ledgerApplied`) nhưng thiếu bản ghi `ledger_audits` tương ứng.
  4. `brokenAuditIds` & `duplicateAuditIds`: audit sai phương trình số dư, sai delta hoặc trùng `auditId` / `(operationId, walletId)`.
  5. `unpostedWithLedgerAppliedTxIds`: `provisional` / `needsReview` / `rejected` nhưng lại mang cờ `ledgerApplied == true`.
  6. `suspiciousLegacyVerifiedTxIds`: bản ghi gắn nhãn `VERIFIED` (hoặc alias `verifiedByBank`) nhưng xuất phát từ nguồn không phải bank server (`manual`, `csv`, `androidNotification`) hoặc thiếu toàn bộ provenance server (`sourceProvider` + `externalTransactionId`/`sourceEventKey`/`connectionId`/`referenceCode`).
- **Chính sách bất khả xâm phạm:** Reconciler **KHÔNG** tự ý ghi đè số dư ví và **KHÔNG** tự ý hạ cấp trạng thái `verified` nếu chưa có kiểm duyệt của owner/admin có audit trail đầy đủ.

---

## 5. Kịch bản Kiểm chứng Synthetic Chuẩn (Spec X03)

| Bước | Thao tác | `A` (expected) | `B` (expected) | Tổng `A + B` | Bất biến kiểm tra |
|---|---|---:|---:|---:|---|
| 0 | Opening balance | `1.000.000` | `200.000` | `1.200.000` | Trạng thái khởi đầu sạch |
| 1 | Thu `+300.000` vào `A` | `1.300.000` | `200.000` | `1.500.000` | `+300.000` trên `A`, 1 audit |
| 2 | Chi `-100.000` từ `A` | `1.200.000` | `200.000` | `1.400.000` | `-100.000` trên `A`, 1 audit |
| 3 | Chuyển `250.000` (`A -> B`) | `950.000` | `450.000` | `1.400.000` | Transfer sum `= -250k + 250k = 0`, 2 audit |
| 4 | Đảo chuyển khoản `250.000` (1 lần) | **`1.200.000`** | **`200.000`** | **`1.400.000`** | Reversal sum `= +250k - 250k = 0`, idempotent khi replay |

Kết quả đối soát qua `LedgerReconciler.reconcile(...)`:
- `expectedBalancesByWalletId == {'A': 1200000, 'B': 200000}`
- `totalTransferNetDeltaMinor == 0`
- `transferConservationValid == true`
- `isClean == true`
