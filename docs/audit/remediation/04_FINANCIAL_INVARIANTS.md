# 04 — Financial Invariants Verification (`INV-01` – `INV-16` & `FIN-001` – `FIN-009`)

- **Commit xác minh:** `dcac1f5` (`GATE-20261129-193745-FULL: PASS`)
- **Tài liệu nền bổ sung:** `docs/upgrade_v2/LEDGER_INVARIANTS.md`

## 1. Bảng Xác minh 16 Bất biến Sổ cái Bắt buộc (`INV-01` – `INV-16`)

| ID | Bất biến | Cơ chế thực thi tại `dcac1f5` | Bộ kiểm thử xác minh | Kết quả |
|---|---|---|---|---|
| **INV-01** | Số dư từ opening + bút toán hợp lệ | `LedgerReconciler` (thuần Dart chỉ đọc) + `wallets.lastAuditId` atomic trong `firestore.rules` | `v2_w1_money_ledger_reconcile_test.dart` | **PASS** |
| **INV-02** | Operation ID chỉ có 1 hiệu ứng | `operationId` idempotency ở `OfflineSyncProtocol`, `TransactionRemoteDataSource`, `bankingEngine.ts` & `ledger_audits` | `v2_w3_sync_protocol_conflict_test.dart`, `realtime_banking.test.ts` | **PASS** |
| **INV-03** | Transfer nội bộ không sinh thu/chi mới | `FinancialAggregationEngine` & `TransactionReportAndCsvEngine` loại trừ `transfer` khỏi thu/chi & ngân sách | `v2_w4_dashboard_finance_budgets_test.dart`, `v2_w1_money_ledger_reconcile_test.dart` | **PASS** |
| **INV-04** | Reversal tham chiếu bút toán gốc | `isValidFin01LinkedCreate` trong `firestore.rules` bắt buộc `adjustmentOfTxId` hoặc `reversalOfId` tồn tại | `run_emulator_rules_tests.mjs`, `v3274_ledger_reversal_banking_test.dart` | **PASS** |
| **INV-05** | Không đảo lặp trái nghiệp vụ | Kiểm tra trạng thái `REVERSED` + deterministic reversal ID | `v3274_ledger_reversal_banking_test.dart`, `run_emulator_rules_tests.mjs` | **PASS** |
| **INV-06** | Tổng chia hóa đơn bằng total | `SplitBillCalculator` thuần `BigInt` (`1 VND / 3 người`), chặn trọng số âm, tối đa 20 thành viên; Rules `hasValidSplitBillShares` xác minh tổng `== totalAmountMinor` | `v2_w4_dashboard_finance_budgets_test.dart`, `run_emulator_rules_tests.mjs` | **PASS** |
| **INV-07** | Settlement không tính hai lần | `DebtSettlementRequested` chờ xác nhận; QR không tự quyết toán; Rules kiểm tra creditor consent | `v2_w4_dashboard_finance_budgets_test.dart`, `v2_w1_family_security_matrix_test.dart` | **PASS** |
| **INV-08** | Verified không sửa amount/source trực tiếp | `firestore.rules` khóa bất biến giao dịch `isServerVerifiedOrBankTx`, `payment_orders` khóa cả `update`/`delete` khi `verifiedByProvider` | `run_emulator_rules_tests.mjs` #24, `v2_w3_banking_parser_consent_sepay_test.dart` | **PASS** |
| **INV-09** | Đổi category không thay đổi balance | `CategoryAndMerchantRuleEngine` chỉ cập nhật metadata category, giữ nguyên provenance & số dư | `v2_w3_banking_parser_consent_sepay_test.dart`, `v2_w4_dashboard_finance_budgets_test.dart` | **PASS** |
| **INV-10** | Rejected không tác động balance | `BudgetLifecycleEngine` & `FinancialAggregationEngine` bỏ qua `rejected`; `PRIV-004` chặn ghi đè trực tiếp `ledgerApplied == true` | `v2_w4_dashboard_finance_budgets_test.dart`, `v3273_rem_privacy_fcm_queue_consent_test.dart` | **PASS** |
| **INV-11** | Không đếm đôi ví/quỹ/tài sản | `SavingsGoalIntegrityGuard` tách quỹ mục tiêu khỏi ví khả dụng; `WalletEntity` lọc ví `isArchived`/`isDeleted` | `v2_w4_dashboard_finance_budgets_test.dart` | **PASS** |
| **INV-12** | Monthly rollup khớp canonical events | `monthly_summaries` có schema chặt (`SEC-004`) và đối chiếu qua `TransactionReportAndCsvEngine` (xử lý `29/02`, timezone địa phương) | `v2_w4_dashboard_finance_budgets_test.dart`, `run_emulator_rules_tests.mjs` #24 | **PASS** |
| **INV-13** | Restore không tạo tiền ngoài dự kiến | Diễn tập 1.026 bản ghi v4 đạt `0 VND` sai lệch, rollback nguyên vẹn khi lỗi | `v2_w2_backup_export_drill_test.dart` | **PASS** |
| **INV-14** | Không hồi sinh dữ liệu đã xóa | `account_deletion_tombstones/{uid}` chặn cả client (Rules) lẫn Admin SDK (`familyInvites`, `bankingEngine`, `OfflineSyncProtocol`) | `family_invites.test.ts` #7–#8, `account_deletion.test.ts`, `v2_w3_sync_protocol_conflict_test.dart` | **PASS** |
| **INV-15** | Không dùng floating point cho tiền | `VndAmount` & `SplitBillCalculator` & `VietnamEvnUtilityEngine` & `CompoundSavingsEngine` dùng `int`/`BigInt` nguyên | `v2_w1_money_ledger_reconcile_test.dart`, `v2_w4_life_utilities_test.dart` | **PASS** |
| **INV-16** | Giới hạn số tiền & chống tràn xuyên nền tảng | Trần `999.999.999.999.999` (`< 2^53`) thống nhất ở Dart `FinancialTextNormalizer`, `VndAmount`, `firestore.rules` (`isSafeMinorAmount`) & TypeScript | `run_emulator_rules_tests.mjs` #24, `v2_w5_financial_ai_governance_test.dart` | **PASS** |

## 2. Xác minh Nghiệp vụ Tài chính Mở rộng (`FIN-001` – `FIN-009`)

- **FIN-001 (Ngân sách & Rollover):** `BudgetLifecycleEngine` không clamp `>100%`, hiển thị đúng `remainingMinor` âm, cảnh báo dedup `budgetId|monthKey|threshold|version`, rollover idempotent (`v2_w4_dashboard_finance_budgets_test.dart`).
- **FIN-002 (Quỹ mục tiêu):** `SavingsGoalIntegrityGuard` không đếm đôi với số dư ví.
- **FIN-003..005 (Định kỳ, Công cụ tài chính & Dự báo):** `SubscriptionStatus` lăn ngày `31/01 → 28/29-02` chuẩn UTC; `LoanAmortizationEngine`/`FireWealthSimulatorEngine`/`CompoundSavingsEngine` an toàn tại lãi suất `0%` và gắn nhãn `"Ước tính tham khảo"` tách biệt tiền thật (`v2_w4_life_utilities_test.dart`).
- **FIN-006 (CSV Import/Export an toàn):** `TransactionReportAndCsvEngine` escape CSV Formula Injection (`=`, `+`, `-`, `@`, `\t`, `\r`) + redact bí mật; `TransactionCsvImportEngine` bỏ UTF-8 BOM, dedup `externalRef` qua `operationId`, chặn giả mạo `bank_verified` (`v2_w4_dashboard_finance_budgets_test.dart`).
- **FIN-007..009 (OCR/AI Draft, Báo cáo & Quy tắc cá nhân hóa):** Mọi đầu ra AI/OCR/Automation chỉ tạo draft cần xác nhận (`M13.02`, `M16.03`); quy tắc người dùng có ưu tiên rõ > model + undo/reset theo UID.
