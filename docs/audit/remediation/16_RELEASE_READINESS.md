# 16 — Release Readiness & Mandatory Gate Verdict (Section 10.1)

- **Baseline đánh giá:** `v3.27.3+48` (`41ed426`)
- **Commit mã nguồn xác minh:** `dcac1f5` (`agy/v3.27.4-security-stabilization`)
- **Bằng chứng cổng tự động:** `GATE-20261129-193745-FULL` (`706/706` Flutter · `79/79` Live Auth+Firestore Emulator · `52/52` Kotlin Dual-Flavor Gradle · `0` analyze/format/secret errors)

## 1. Bảng Kiểm 14 Cổng Phát hành Bắt buộc (Mục 10.1 — Đánh giá trung thực)

- [ ] **Gate 1 — Không còn P0 hoặc P1 chưa xử lý trong phạm vi release:**
  - *Cục bộ (Mã nguồn / Rules / Backend / Kotlin):* **ĐẠT (`0` lỗi P0/P1 mở trong mã nguồn).**
  - *Toàn phạm vi Production Release:* **CHƯA ĐẠT** do còn các cổng P0/P1 ngoại vi (`SEC-005` App Check Play Integrity, `RELEASE-001` CI signing secrets, `OPS-001/002` Staging & Monitoring, `PLAY-003/010/011/012` live HTTPS & Play Console, `AI-001..005` nếu phát hành claim Offline ASR).
- [x] **Gate 2 — Authorization, lifecycle, account isolation, consent đều PASS cả allow và deny paths:**
  - *Bằng chứng:* `79/79 PASS` trên Live Firebase Auth + Firestore Emulator (`run_emulator_rules_tests.mjs` #1–#25, `family_invites.test.ts`, `account_deletion.test.ts`), `v3273_rem_privacy_fcm_queue_consent_test.dart`, `v3273_rem_calendar_gemini_appcheck_test.dart`, `BankNotificationQueueIsolationTest.kt` (`52/52` Dual-Flavor Gradle).
- [x] **Gate 3 — Financial invariants và idempotency PASS; không sai số dư trong test suite:**
  - *Bằng chứng:* `INV-01..16` đạt `100% PASS` (`v2_w1_money_ledger_reconcile_test.dart`, `reconciliation_audit.test.ts` đối soát `10.000` sự kiện trong `85,47 ms` với `0 VND` sai lệch, `v2_w2_backup_export_drill_test.dart` khôi phục `1.026` bản ghi với `0 VND` drift, `SEC-002`/`SEC-003`/`FAM-008`).
- [x] **Gate 4 — All required automated tests PASS, không có skip không được giải thích; Flutter analyze sạch:**
  - *Bằng chứng:* `GATE-20261129-193745-FULL`: `706/706` Flutter (`0` skip), `79/79` Emulator (`0` skip), `52/52` Kotlin Dual-Flavor (`0` skip), `flutter analyze --fatal-infos --fatal-warnings` (`0` issues), `dart format` (`0` diffs).
- [ ] **Gate 5 — Coverage nghiệp vụ trọng yếu mục tiêu `>= 90%` line/branch theo công cụ đo:**
  - *Bằng chứng thực đo (`coverage/lcov.info`):* Tổng line coverage hiện là **`70,26%`** (`59.930 / 85.298`). Dù `core/security` đạt `96,8%`, `core/drafts` `99,0%`, `data` `80,59%`, các phân hệ nghiệp vụ như `features/transactions` (`70,8%`), `features/calendar` (`68,1%`), `features/notifications` (`66,2%`), `features/family` (`64,6%`), `features/financial_ai` (`64,0%`) và lớp `presentation` (`59,99%`) vẫn dưới ngưỡng `90%` (và chưa đo branch coverage).
- [ ] **Gate 6 — Device E2E và native/permission/lifecycle tests PASS trên matrix thiết bị thống nhất:**
  - *Bằng chứng:* **`BLOCKED_PHYSICAL_QA`** — chưa có điện thoại Android vật lý (3–4 GB RAM, OEM Samsung/Xiaomi/Oppo, 16 KB page size) để chạy E2E thật, và `integration_test/app_test.dart` hiện mới là smoke test mock `23` dòng.
- [ ] **Gate 7 — Migration, restore, recovery và upgrade PASS; rollback plan đã kiểm chứng:**
  - *Cục bộ:* **PASS** trên unit/emulator (`v1..v4` backup restore `1.026` bản ghi, SQLite v1→v2 transaction migration, `AppUpgradeCompatibilityPlanner`, `INCIDENT_AND_ROLLBACK_RUNBOOK.md`).
  - *Toàn diện:* **CHƯA ĐẠT** do chưa chạy nâng cấp thực tế từ bản APK/AAB ký production trước đó trên thiết bị vật lý (`E2E-10` / `RELEASE-001`).
- [x] **Gate 8 — ASR/AI claims đúng runtime thực tế; benchmark có holdout, consent và no direct mutations:**
  - *Bằng chứng:* Đã gỡ toàn bộ chuỗi quảng cáo sai `"(Offline ASR)"` trong app & web policy, khóa cứng đa tầng 4 tệp ASR/VAD placeholder ~16 KB, đạt `210/210` trên `HARD_V2_CORPUS` (`P95 = 7,955 ms`), `AI-021..023` (consent v2 + `GeminiRequestSnapshot` pre/post-HTTP + model allowlist + 0 direct ledger mutation). *(Lưu ý: tính năng Offline ASR thật vẫn nằm trong lộ trình `v3.28.x` chờ Owner phê duyệt engine & corpus 3 miền.)*
- [ ] **Gate 9 — Performance đạt KPI đã thống nhất, có baseline và evidence:**
  - *Cục bộ:* VM benchmarks đạt (`2,33×` NLP speedup, `6,29×` list virtualization, `26,14×` RMS).
  - *Thiết bị thật:* **`BLOCKED_PHYSICAL_QA`** — chưa có số đo `--profile`/`--release`, RAM 3–4 GB và soak pin 24 giờ trên phần cứng mục tiêu.
- [ ] **Gate 10 — Security scanning và review hoàn tất; findings được xử lý:**
  - *Cục bộ:* `0` secret trên `944` tệp, SBOM `385` components, `npm audit` `0` critical/high (`8–9` moderate transitive đã triage), `14/14` manifest preflight.
  - *Độc lập:* **`NOT_RUN` / `BLOCKED_EXTERNAL`** — chưa chạy Gitleaks (full git history), OSV-Scanner, Semgrep và MobSF/JADX trên bản `.aab`/`.apk` ký production.
- [ ] **Gate 11 — Firebase staging/prod config, App Check, IAM và monitoring được xác minh bởi người có quyền:**
  - *Trạng thái:* **`BLOCKED_EXTERNAL`** (`SEC-005`, `OPS-001`, `OPS-002`) — chờ Owner cấu hình Play Integrity trên Firebase Console, deploy Staging và kích hoạt IAM/Monitoring/Budget Alerts.
- [ ] **Gate 12 — Production CI ký APK/AAB thành công từ đúng commit; version, checksum, cert và provenance được verify:**
  - *Trạng thái:* **`BLOCKED_EXTERNAL`** (`RELEASE-001`) — CI vẫn thiếu production signing secrets (đang fail-closed an toàn đúng thiết kế).
- [ ] **Gate 13 — Play policy checklist cập nhật, merged manifest/AAB checked, reviewer access và privacy/deletion URLs hoạt động:**
  - *Trạng thái:* **`BLOCKED_EXTERNAL`** (`PLAY-003/004/010/011/012`) — repo & merged manifest debug/preflight đã sạch (`14/14 PASS`), nhưng URL HTTPS công khai live, AAB ký thật kiểm tra 16 KB, Play Console forms và tài khoản Reviewer chưa hoàn tất.
- [ ] **Gate 14 — Có incident/rollback/recovery runbook và phê duyệt release:**
  - *Trạng thái:* Runbook đã hoàn chỉnh (`docs/upgrade_v2/INCIDENT_AND_ROLLBACK_RUNBOOK.md` & báo cáo `15`), nhưng **chưa có phê duyệt release chính thức của Owner** (`owner_approvals.json`).

## 2. Quyết định Phát hành Chính thức

- **Số cổng đạt đầy đủ bằng chứng:** **`4 / 14`** (thêm `5` cổng đạt trọn vẹn phần tự động/cục bộ nhưng đang chờ phần cứng vật lý hoặc xác minh Cloud/Owner).
- **Quyết định bắt buộc (theo Mục 10.1):**
  - **`RELEASE_STATUS: HOLD_PRODUCTION_RELEASE`** *(chỉ phù hợp phạm vi **`BETA_ONLY`** nội bộ trên Emulator / thiết bị debug nội bộ sau khi Owner đánh giá; **KHÔNG** đủ điều kiện phát hành Google Play hay Public Production).*
