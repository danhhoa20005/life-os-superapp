# LIFE OS — REGRESSION & VERIFICATION TEST REPORT (v3.27.4)

- **Ngày thực thi:** 27/11/2026
- **Nhánh:** `agy/v3.27.4-security-stabilization` (code integration HEAD: `0732d93`)
- **Môi trường chạy thực tế:** Windows PowerShell, Flutter Stable `3.47.0` (Dart `3.10+`), Node.js `22`, Java `17/21`, Firebase CLI Local Emulators (`auth`, `firestore`, project `demo-life-os`).

---

## 1. Bảng kết quả kiểm thử toàn diện (Đo trực tiếp, 0 skip)

| Tầng kiểm thử | Lệnh chính xác đã chạy | Exit Code | Số test Pass / Tổng | Thời gian | Ghi chú |
|---|---|---:|---:|---:|---|
| **Dart Formatting** | `dart format --output=none --set-exit-if-changed lib test` | `0` | **365 / 365 file** | `16.79s` | 0 file lệch định dạng. |
| **Static Analysis (Strict)** | `flutter analyze --fatal-infos --fatal-warnings --no-pub` | `0` | **0 issues** | `40.2s` | 0 error, 0 warning, 0 info. |
| **Flutter Full Test Suite** | `flutter test --no-pub` | `0` | **487 / 487 PASS** | `2m 12s` | `0` fail, `0` skipped (+18 test mới so với 469 baseline `v3.27.3`). |
| **Cloud Functions Lint (TypeScript)** | `npm --prefix functions run lint` | `0` | **0 errors** | `< 5s` | `tsc --noEmit --pretty`. |
| **Cloud Functions Build** | `npm --prefix functions run build` | `0` | **0 errors** | `< 5s` | `tsc`. |
| **Live Auth + Firestore Emulator Suite** | `firebase emulators:exec --only auth,firestore --project demo-life-os "node --test --test-concurrency=1 firebase/rules_tests/run_emulator_rules_tests.mjs functions/lib/test/realtime_banking.test.js functions/lib/test/family_invites.test.js functions/lib/test/account_deletion.test.js functions/lib/test/firestore_emulator.test.js"` | `0` | **61 / 61 PASS** | `37.7s` | `0` fail, `0` skipped (+9 test mới so với 52 baseline `v3.27.3`). |
| **Android Native Gradle (Dual Flavor)** | `cd android; .\gradlew.bat :app:testPlayDebugUnitTest :app:testGithubDebugUnitTest` | `0` | **`BUILD SUCCESSFUL`** | `2m 49s` | Bao gồm test cô lập Keystore Vault, Widget/Voice Policy, OTA Signature trên cả 2 flavor `play` và `github`. |

---

## 2. Chi tiết các bộ test mới bổ sung trong `v3.27.4`

### 2.1. Flutter & Dart (`+18` test mới trong 2 file mới + cập nhật)
1. **`test/unit/v3274_ledger_reversal_banking_test.dart`** (1.633 dòng):
   - `SEC-06`: Kiểm thử thuộc tính 10.000 thao tác ngẫu nhiên cố định seed (`Random(20261127)`) trên 5 ví, bảo toàn chính xác số nguyên VND và bất biến kiểm toán.
   - `FIN-01`: Đảo bút toán & hoàn tiền một phần trên giao dịch ngân hàng `VERIFIED` không sửa bản gốc, kiểm soát trần hoàn tiền, tương thích UI `FinancePage`.
   - `BANK-07`: Client phân tích và hiển thị đầy đủ trạng thái `incomplete` / `hasMore` / `invalidCount` / `aborted_conflict` / `aborted_revoked`.
   - `BANK-08`: Xử lý FCM trung tính (`privacyMode == 'neutral'`), chặn Soundbox khi khóa màn hình/lệch `targetUid`/lệch phiên.
   - `BANK-09`: Xác minh nhãn `PaymentOrderVerificationSource` (`matchedByDevice`, `userConfirmed`, `verifiedByProvider`) trong repository và widget `NotificationsPrivacyPage` ở `360×800 @ 1.25x`.
   - `DEL-05`: Ngắt kết nối sau khi backend xóa Auth, phục hồi dọn cục bộ theo marker bền vững cho `u_a` trong khi giữ nguyên 100% vault, báo thức và outbox của `u_b`.
2. **`test/unit/v3274_restore_crypto_outbox_test.dart`** (1.176 dòng):
   - `CRYPTO-01`: Vector kiểm chuẩn NIST SP 800-38D (TC 13, 14, 15, 16), roundtrip v4, tamper tag/ciphertext/AAD, sai mật khẩu, tương thích ngược v3, 50 nonce/salt ngẫu nhiên.
   - `DATA-05`: Khôi phục sao lưu thiếu collection không xóa nhầm dữ liệu ngoài phạm vi, lỗi khóa ngoại `targetWalletId` chặn ở dry-run, auto-rollback giữ nguyên hash snapshot khi lỗi ghi hoặc lỗi prune, không đặt số dư ví về `0`, hạ quyền provenance giao dịch giả mạo.
   - `DATA-06`: 1.000 thao tác `enqueue` + `flushDue` đồng thời trên tệp nguyên tử (0 mất, 0 lặp), hủy `flushDue` giữa chừng khi đổi/đăng xuất tài khoản, khôi phục `.bak` & cách ly tệp hỏng, lưu `OutboxConflictPolicy`.

### 2.2. Firestore Rules & Cloud Functions Emulator (`+9` test mới -> tổng `61/61`)
- `firebase/rules_tests/run_emulator_rules_tests.mjs`: **23/23 PASS** (thêm kịch bản #21 `SEC-05`, #22 `SEC-06 & FIN-01` kèm kiểm thử `balanceAfterMinor` + chuyển trạng thái `provisional -> userConfirmed`, #23 `BANK-09`).
- `functions/src/test/account_deletion.test.ts`: **8/8 PASS** (thêm kịch bản #7 `DEL-05` heartbeat/fencing epoch & #8 `DEL-06` crash sau khi sửa `memberIds`).
- `functions/src/test/realtime_banking.test.ts`: **20/20 PASS** (thêm kịch bản `BANK-07` fencing/validation, `BANK-07` 1.250-item snapshot window + overlap dedup, `BANK-08` neutral FCM & device filtering).
- `functions/src/test/firestore_emulator.test.ts`: **6/6 PASS** (thêm kịch bản #6 `BANK-07 & BANK-08` trên Firestore Emulator thật).
- `functions/src/test/family_invites.test.ts`: **4/4 PASS**.

---

## 3. Hạng mục kiểm thử chưa chạy (`NOT_RUN` — Không được suy diễn là đã E2E)
- Live Flutter client kết nối trực tiếp Cloud Functions Emulator / Staging Firebase (`QA-02`).
- Kiểm thử tích hợp có giao diện trên thiết bị Android vật lý (`integration_test`, 16 KB page size device, Android Doze Mode, khóa màn hình FCM/Soundbox, TalkBack, chụp ảnh/chọn tệp thật).
- Kiểm thử Webhook/API trực tiếp với môi trường SePay thật và Google Calendar OAuth thật.
