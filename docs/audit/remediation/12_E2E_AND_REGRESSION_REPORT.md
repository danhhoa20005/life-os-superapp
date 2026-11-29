# 12 — E2E, Regression & Real Coverage Report (`QA` & `E2E-01`..`E2E-12`)

- **Commit mã nguồn đã kiểm định:** `dcac1f5` (`agy/v3.27.4-security-stabilization`)
- **Mã lượt chạy cổng đầy đủ:** `GATE-20261129-193745-FULL` (`docs/upgrade_v2/state/evidence_log.jsonl`)
- **Trạng thái tổng thể:** **Automated Tiers `100% PASS` (`0` fail, `0` skip)** · **Real `lcov.info` `70,26%` (dưới mục tiêu `>= 90%`)** · **Physical Device E2E `BLOCKED_PHYSICAL_QA`**

## 1. Bảng kết quả Kiểm thử Đa tầng Thực thi (`dcac1f5`)

| Tầng kiểm thử | Lệnh thực thi | Kết quả | Fail / Skip | Bằng chứng |
|---|---|---:|---:|---|
| Tĩnh & định dạng Dart | `dart format --output=none --set-exit-if-changed lib test` | **PASS (`0` diffs)** | `0 / 0` | `GATE-20261129-193745-FULL` |
| Phân tích tĩnh nghiêm ngặt | `flutter analyze --fatal-infos --fatal-warnings` | **PASS (`0` issues)** | `0 / 0` | `GATE-20261129-193745-FULL` |
| Ràng buộc kiến trúc & bí mật | `arch_zero_cubit`, `context_watch`, `snackbar`, `ellipsis`, `secret_scan_tree` (`944` tệp) | **PASS (`0` vi phạm)** | `0 / 0` | `GATE-20261129-193745-FULL` |
| Flutter Unit / BLoC / Widget / Chaos / Fuzz | `flutter test --no-pub` (`110` tệp test) | **`706 / 706 PASS`** | `0 / 0` | `GATE-20261129-193745-FULL` |
| Cloud Functions Lint + Build | `npm run lint` & `npm run build` (`functions/`) | **PASS** | `0 / 0` | `GATE-20261129-193745-FULL` |
| Live Firebase Auth + Firestore Emulator (Rules + Functions) | `firebase emulators:exec` (`run_emulator_rules_tests.mjs` + `functions/lib/test/*.test.js`) | **`79 / 79 PASS`** | `0 / 0` | `GATE-20261129-193745-FULL` |
| Android Kotlin JVM Dual-Flavor (`play` + `github`) | `.\gradlew.bat testPlayDebugUnitTest testGithubDebugUnitTest` (`5` tệp Kotlin test) | **`52 / 52 PASS`** (`26` Play + `26` GitHub) | `0 / 0` | `GATE-20261129-193745-FULL` |
| Supply-chain SBOM & Preflight Artifact | `generate_sbom_and_supply_chain_audit.py --check` & `verify_release_artifacts.py --repo-preflight` | **`385` components · `14 / 14 PASS`** | `0 / 0` | `docs/upgrade_v2/SBOM_CYCLONEDX.json` |
| `integration_test/app_test.dart` trên thiết bị thật | `flutter test integration_test` | **`NOT_RUN`** *(Lưu ý trung thực: tệp hiện tại chỉ dài `23` dòng mock smoke test, chưa phải E2E thật)* | `NOT_RUN` | `integration_test/app_test.dart` |
| Physical Android Device Matrix (3–4 GB RAM, OEM, 16 KB) | Thiết bị thật (Samsung/Xiaomi/Oppo/Pixel) | **`BLOCKED_PHYSICAL_QA`** | `NOT_RUN` | Không có thiết bị kết nối |

## 2. Độ bao phủ Thực đo (`flutter test --no-pub --coverage` → `coverage/lcov.info`)

> **Đánh giá trung thực:** Toàn bộ `706/706` bài test Flutter đã chạy với cờ `--coverage` trên `dcac1f5`, đạt **`59.930 / 85.298` dòng = `70,26%`** (chưa đạt mục tiêu `>= 90%` của Gate 10.1 ở lớp `presentation` và một số feature phụ; các lớp lõi `data` và `core/security` đạt `80,59%` và `96,8%`). Không tính gộp coverage giả và không loại trừ file nguồn để làm đẹp tỷ lệ.

### 2.1 Theo tầng kiến trúc

| Tầng (`lib/`) | Dòng được phủ / Tổng dòng | Tỷ lệ (%) |
|---|---:|---:|
| `data` | `12.782 / 15.860` | **`80,59%`** |
| `core` | `16.650 / 20.930` | **`79,55%`** |
| `app` | `924 / 1.167` | **`79,18%`** |
| `domain` | `9.032 / 13.090` | **`69,00%`** |
| `presentation` | `20.539 / 34.240` | **`59,99%`** |
| **Tổng cộng (`303` tệp Dart)** | **`59.930 / 85.298`** | **`70,26%`** |

### 2.2 Theo phân hệ tiêu biểu

| Phân hệ | Tỷ lệ line coverage | Phân hệ | Tỷ lệ line coverage |
|---|---:|---|---:|
| `core/drafts` | **`99,0%`** | `features/tasks` | **`71,8%`** |
| `core/constants` | **`96,9%`** | `features/authentication` | **`70,8%`** |
| `core/security` | **`96,8%`** | `features/transactions` | **`70,8%`** |
| `core/di` | **`96,8%`** | `features/calendar` | **`68,1%`** |
| `core/search` | **`89,8%`** | `features/notifications` | **`66,2%`** |
| `core/storage` | **`85,3%`** | `features/automation` | **`65,4%`** |
| `core/utils` | **`83,3%`** | `features/family` | **`64,6%`** |
| `features/app_update` | **`80,3%`** | `features/financial_ai` | **`64,0%`** |
| `core/widgets` | **`79,4%`** | `features/vehicles` | **`53,3%`** |
| `core/motion` | **`79,1%`** | `features/daily_life` | **`50,7%`** |
| `features/documents` | **`77,0%`** | `features/pro_utilities` | **`45,1%`** |
| `core/services` | **`76,2%`** | `features/dashboard` | **`74,5%`** |
| `features/backup` | **`75,5%`** | `features/budgets` | **`73,6%`** |
| `features/voice_assistant` | **`73,1%`** | — | — |

## 3. Ma trận 12 Luồng E2E Bắt buộc (`E2E-01`..`E2E-12`)

| Mã luồng | Kiểm chứng Tự động (Unit / BLoC / Live Emulator / Kotlin JVM) | Kiểm chứng Thiết bị Vật lý | Trạng thái tổng |
|---|---|---|---|
| `E2E-01` Đăng ký → onboarding → ví → giao dịch → đối soát sổ cái | **PASS** (`v2_w1_money_ledger_reconcile_test.dart`, `run_emulator_rules_tests.mjs`) | `BLOCKED_PHYSICAL_QA` | **PARTIAL (Automated PASS)** |
| `E2E-02` Bank/SePay → webhook/notif → dedup → reconcile → revoke | **PASS** (`realtime_banking.test.ts`, `v3273_rem_privacy_fcm_queue_consent_test.dart`) | `BLOCKED_PHYSICAL_QA` + SePay Sandbox | **PARTIAL (Automated PASS)** |
| `E2E-03` Voice mic → capture → draft → xác nhận → ghi 1 lần | **PASS** (`v2_w5_voice_fsm_audio_lifecycle_test.dart`, `107` voice tests) | `BLOCKED_PHYSICAL_QA` (mic/BT thật) | **PARTIAL (Automated PASS)** |
| `E2E-04` Nhóm → mời → join → giao việc → chia tiền → quyết toán | **PASS** (`family_invites.test.ts`, `run_emulator_rules_tests.mjs` #25, `v2_w1_family_security_matrix_test.dart`) | `BLOCKED_PHYSICAL_QA` | **PARTIAL (Automated PASS)** |
| `E2E-05` Google OAuth → CRUD → `If-Match`/`412` → `410` → alarm | **PASS** (`v3273_rem_calendar_gemini_appcheck_test.dart`, `v2_w4_calendar_tasks_test.dart`) | `BLOCKED_PHYSICAL_QA` (OAuth + Alarm thật) | **PARTIAL (Automated PASS)** |
| `E2E-06` Offline transaction → kill/restart → khôi phục mạng → reconcile | **PASS** (`v2_w3_sync_protocol_conflict_test.dart`, `v2_w2_session_cache_migration_test.dart`) | `BLOCKED_PHYSICAL_QA` (process death OS) | **PARTIAL (Automated PASS)** |
| `E2E-07` Backup mã hóa → dry run → khôi phục 1.026 bản ghi → đối soát `0 VND` | **PASS** (`v2_w2_backup_export_drill_test.dart`, `v2_w2_vault_crypto_fileio_test.dart`) | `BLOCKED_PHYSICAL_QA` (đổi máy thật) | **PARTIAL (Automated PASS)** |
| `E2E-08` Tài khoản A → logout offline → B login → FCM/queue/alarm cũ → A login | **PASS** (`BankNotificationQueueIsolationTest.kt`, `v3273_rem_privacy_fcm_queue_consent_test.dart`) | `BLOCKED_PHYSICAL_QA` (lockscreen OS) | **PARTIAL (Automated PASS)** |
| `E2E-09` Xóa tài khoản → tombstone → dọn `pendingInvites`/`availability` → verify | **PASS** (`account_deletion.test.ts`, `family_invites.test.ts` #7–8, `run_emulator_rules_tests.mjs`) | `BLOCKED_PHYSICAL_QA` + Staging | **PARTIAL (Automated PASS)** |
| `E2E-10` Nâng cấp từ bản ký cũ `v3.27.x` → migration (`play` & `github`) | **PASS (Planner/Migration Unit)** (`v2_w7_ota_play_policy_upgrade_test.dart`) | `BLOCKED_PHYSICAL_QA` + `RELEASE-001` | **BLOCKED_EXTERNAL** |
| `E2E-11` Từ chối / thu hồi quyền khi app chạy → local-first revoke | **PASS** (`v3273_rem_privacy_fcm_queue_consent_test.dart`) | `BLOCKED_PHYSICAL_QA` | **PARTIAL (Automated PASS)** |
| `E2E-12` Dữ liệu lỗi / đĩa đầy / khóa sai / token hết hạn → fail-closed | **PASS** (`v2_w2_vault_crypto_fileio_test.dart`, `v3273_rem_calendar_gemini_appcheck_test.dart`) | `BLOCKED_PHYSICAL_QA` | **PARTIAL (Automated PASS)** |
