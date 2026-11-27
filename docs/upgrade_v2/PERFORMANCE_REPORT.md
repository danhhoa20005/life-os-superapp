# LIFE OS — BÁO CÁO HIỆU NĂNG, DUNG LƯỢNG, FIRESTORE & ĐỘ PHỦ (`PERFORMANCE_REPORT.md`)

- **Phạm vi Master Spec v2:** `X10.02`, `X10.03`, `X10.04`, `X10.05` & `X11.04`
- **Nhánh / Baseline SHA:** `agy/v3.27.4-security-stabilization` (`df70358`)
- **Ngày cập nhật kiểm toán:** 27/11/2026

---

## 1. Kiến trúc Chống Jank & Bộ nhớ (`X10.02`)

### 1.1. Các cơ chế tối ưu đang áp dụng trên mã nguồn `lib/`
- **Virtualization & `TickerMode` (`65` tham chiếu trong `lib/`):** Tắt ticker ở nhánh tab ẩn (`StatefulShellRoute.indexedStack` / offstage subtrees) và danh sách ảo hóa `ListView.builder` cho các trang dữ liệu lớn (`MotionGalleryPage`, `FinancePage`).
- **Khoanh vùng dựng lại (`BlocSelector<` — `10` điểm, `RepaintBoundary`):** Tách luồng cập nhật tần suất cao (biểu đồ `ProDonutChart`, `ProCashflowPulseCard`, sóng âm Voice RMS) khỏi toàn bộ cây form.
- **Giới hạn bộ nhớ ảnh (`cacheWidth` — `7` điểm) & Cache Firestore (`100 MB`):** `FirebaseConfig.maxFirestoreCacheSizeBytes` giới hạn trần `100 MB` (`lib/app/config/firebase_config.dart`), **không** bật `CACHE_SIZE_UNLIMITED`.

### 1.2. Kết quả đo Micro-benchmark Widget/Motion thực chạy trên worktree hiện tại
Lệnh đo chạy trực tiếp trên baseline này:
```bash
flutter test --no-pub test/features/motion_gallery/motion_performance_benchmark_test.dart
```
Kết quả JSON thu được (`exit code 0`):

| Chỉ tiêu đo | Baseline (chưa tối ưu) | Sau tối ưu (`W4` hiện hành) | Cải thiện |
|---|---|---|---|
| **Arch 1 — Mount 66 Motion Cards (`eager` vs `lazy`)** | `1.045,56 ms` (`66` cards mount ngay) | `214,21 ms` (`1` card mount trước) | Nhanh hơn **4,88×** |
| **Arch 2 — 30 sự kiện Voice RMS (`setState` vs `ValueNotifier` + `RepaintBoundary`)** | `1.005,64 ms` (`31.332,5 us/event`, `30` rebuilds form) | `49,85 ms` (`1.672,5 us/event`, `0` rebuilds form) | Nhanh hơn **20,17×** |
| **Spring Pure Math Evaluator** | — | `3.330,0 ns/eval` | Pure Dart |
| **Spring Retargeting Widget Tick** | — | Median `956,0 us/tick` (P95 `6.490,0 us/tick`) | Dưới khung 60/120 Hz |
| **28-Particle SoA Canvas Burst Tick** | — | Median `1.135,5 us/tick` (P95 `6.522,0 us/tick`) | Dưới khung 60/120 Hz |

> **Giới hạn kiểm chứng:** Đây là số đo widget/frame trong `flutter_test` host VM (không phải Release/Profile AOT trên ARM64). Các bài đo startup/RSS/scroll với bộ dữ liệu **10k–50k transactions** trên 3 tầng thiết bị low/mid/high được đánh dấu **`NOT RUN`** (thiếu thiết bị thật).

---

## 2. Kiểm kê Listeners, Bounded Queries & Indexes Firestore (`X10.03`)

Quét tĩnh toàn bộ thư mục `lib/` và `firestore.indexes.json` ghi nhận **54 `.snapshots()` listeners**, **16 `.limit(...)` bounds**, **2 `startAfterDocument(...)` cursor paginators**, và **24 composite indexes**. Toàn bộ truy vấn đều cô lập theo `users/{uid}` hoặc `families/{familyId}` (`arrayContains: uid`), **không** có quét collectionGroup mở toàn bộ người dùng.

| Tệp Datasource / Repository | `.snapshots()` | `.limit()` | `startAfterDocument()` | Ghi chú chi phí & Giới hạn trang thực tế |
|---|---|---|---|---|
| `lib/features/transactions/data/datasources/transaction_remote_datasource.dart` | 6 | 3 (`100`, `600`, `pageSize=200`) | 1 (dòng `142`) | `watchTransactions` giới hạn `100`; `watchTransactionsRange` giới hạn `600`; có `_fetchAllDocsPaginated(pageSize=200)`. Riêng `watchAllTransactionsForAggregation` và `watchTransactionsInPeriod` cố ý không đặt `.limit` để bảo toàn tổng VND nguyên (`FIX-001`) → với user > 10k giao dịch/tháng cần chuyển sang pre-aggregated `users/{uid}/monthly_summaries`. |
| `lib/features/backup/data/datasources/firestore_backup_remote_datasource.dart` | 0 | 1 | 1 (dòng `168`) | Truy vấn sao lưu dùng cursor pagination theo lô. |
| `lib/features/daily_life/data/repositories/daily_life_repository_impl.dart` | 7 | 4 (`100`, `31`, `36`, `80`) | 0 | `grocery_items (100)`, `meal_plans (31)`, `utility_readings (36)`, `life_notes (80)` đã bounded; `home_contracts` chưa có `.limit`. |
| `lib/features/notifications/data/repositories/notifications_repository_impl.dart` | 7 | 2 (`100`, `200`) | 0 | Export GDPR có `.limit(100/200)`, nhưng `watchFinancialNotifications` & `watchPaymentOrders` **chưa có `.limit`** — khuyến nghị giới hạn `limit(200)` + "Tải thêm" để tối ưu lượt đọc Firestore Free Spark tier. |
| `lib/features/budgets/data/repositories/budget_repository_impl.dart` | 7 | 0 | 0 | Lọc theo `monthKey == YYYY-MM`; nên thêm index & giới hạn hợp lý khi lịch sử dài. |
| `lib/features/family/data/repositories/family_repository_impl.dart` | 5 | 0 | 0 | `shopping_items`, `split_bills`, `settlements`, `settlement_requests` sắp xếp `createdAt DESC` nhưng **chưa có `.limit`** — khuyến nghị bổ sung `.limit(100)` + phân trang. |
| `lib/features/pro_utilities/data/repositories/pro_utilities_repository_impl.dart` | 5 | 0 | 0 | `subscriptions_warranties`, `habits`, `gift_ledger`, `packing_items` **chưa có `.limit`** — nên đặt `.limit(100..200)`. |
| `lib/features/vehicles/data/repositories/vehicle_repository_impl.dart` | 5 | 2 (`100`, `20`) | 0 | `maintenances` stream giới hạn `20`; batch delete giới hạn `100` (cần lặp cursor nếu >100 log). |
| `lib/features/calendar/data/repositories/calendar_repository_impl.dart` | 4 | 0 | 0 | Cần bổ sung cửa sổ thời gian/limit cho lịch sử sự kiện nhiều năm (`550+ events` trong `E2E-17`). |
| `lib/features/financial_ai/data/datasources/financial_ai_local_sync_datasource.dart` | 3 | 1 | 0 | Bổ sung bounded query ở lượt sync rule & merchant. |
| `lib/features/financial_ai/data/repositories/financial_ai_repository_impl.dart` | 0 | 2 | 0 | Truy vấn read-only giới hạn trang. |
| `lib/features/documents/data/repositories/document_vault_repository_impl.dart` | 2 | 0 | 0 | Danh mục tài liệu thường ít (<100), nhưng nên đặt `.limit(200)` bảo vệ quota. |
| `lib/features/tasks/data/repositories/task_repository_impl.dart` | 2 | 0 | 0 | Cần `.limit(200)` + tách tab nhiệm vụ đã hoàn thành cũ. |
| `lib/features/automation/data/repositories/automation_repository_impl.dart` | 0 | 1 | 0 | Bounded fetch cho automation rules. |
| `lib/features/authentication/data/datasources/firebase_auth_remote_datasource.dart` | 1 | 0 | 0 | Document đơn `users/{uid}`. |

### Phân bổ 24 Composite Indexes (`firestore.indexes.json`)
- `transactions`: **7** | `notification_outbox`: **4** | `sepay_webhook_inbox`: **3** | `server_bank_connections`: **2** | `tasks`: **2** | `budgets`: **1** | `financial_notifications`: **1** | `grocery_items`: **1** | `ledger_audits`: **1** | `life_notes`: **1** | `utility_readings`: **1** (`fieldOverrides: 0`).

---

## 3. Phân tích Kích thước `assets/` & Artifact APK/AAB (`X10.05`)

### 3.1. Số đo APK/AAB Baseline (`docs/upgrade_v2/PERFORMANCE_BASELINE_V2.md`)
- **Baseline APK (debug/universal reference):** `94.513.038 bytes` (~90,13 MiB / 94,51 MB thập phân).
- **Baseline Play AAB:** `90.551.430 bytes` (~86,36 MiB / 90,55 MB thập phân).
- **16KB Page Size Native Libs:** `12/12` tệp `.so` căn chỉnh `2**14` (16KB ELF alignment).

### 3.2. Kiểm kê thực tế thư mục `assets/` (83 tệp — Tổng **`10.084.740 bytes` / `9,62 MiB`**)

| Thư mục Asset | Số tệp | Dung lượng (Bytes) | Dung lượng (KB/MiB) | Tỷ trọng `assets/` | Các tệp lớn / Điểm đáng chú ý |
|---|---|---|---|---|---|
| `assets/bank_cards/` | 7 | `3.226.255` | `3.150,6 KB` (`3,08 MiB`) | **31,99%** | 7 PNG thẻ ngân hàng dung lượng cao (`card_vcb_emerald.png` `575.082 B`, `card_mbb_royal.png` `559.028 B`, `card_savings_gold.png` `436.675 B`, `card_bidv_teal.png` `435.356 B`, `card_black_titanium.png` `431.743 B`, `card_tcb_crimson.png` `410.211 B`, `card_tpb_violet.png` `378.160 B`). |
| `assets/images/` | 10 | `2.543.208` | `2.483,6 KB` (`2,43 MiB`) | **25,22%** | `hero_3d_welcome_ecosystem.png` (`703.724 B`), `hero_3d_wealth_vault.png` (`565.256 B`), `family_split_illustration.png` (`233.490 B`), `finance_illustration.png` (`231.809 B`), `splash_hero.png` (`228.871 B`). |
| `assets/motion/` | 4 | `1.581.642` | `1.544,6 KB` (`1,51 MiB`) | **15,68%** | `banner_motion_studio_3d.jpg` (`666.774 B`), `ic_motion_physics_3d.jpg` (`449.414 B`), `mascot_leafy_guardian.jpg` (`431.483 B`). |
| `assets/models/` | 8 | `1.496.778` | `1.461,7 KB` (`1,43 MiB`) | **14,84%** | **2 FastText thật:** `vn_financial_fasttext_v1.ftq` (`1.007.991 B`), `vn_money_split_fasttext_v1.ftq` (`418.817 B`) + 2 JSON meta (`3.715 B`).<br>**4 Placeholder ASR/VAD ~16,5 KB (CHƯA phải model thật):** `sherpa_onnx_zipformer_vi_30m_int8.bin` (`16.600 B`), `sherpa_onnx_whisper_tiny_int8.bin` (`16.596 B`), `vosk_model_small_vn_0_4.bin` (`16.590 B`), `silero_vad_v5.onnx` (`16.469 B`). |
| `assets/icons/` | 32 | `843.485` | `823,7 KB` (`0,80 MiB`) | **8,36%** | 32 icon kính 3D/tính năng. |
| `assets/branding/` | 18 | `382.985` | `374,0 KB` (`0,37 MiB`) | **3,80%** | Logo vector/raster thương hiệu & biến thể launcher. |
| `assets/lottie/` | 4 | `10.387` | `10,1 KB` (`0,01 MiB`) | **0,10%** | Nhỏ, tải tức thì. |
| **TỔNG CỘNG** | **83** | **`10.084.740`** | **`9.848,4 KB` (`9,62 MiB`)** | **100%** | — |

### 3.3. Đề xuất tối ưu APK/AAB cụ thể (không cắt chức năng thật)
1. **Chuyển đổi ảnh 3D/thẻ ngân hàng sang WebP lossless/lossy chất lượng 85–90%** (`assets/bank_cards/`, `assets/images/`, `assets/motion/` hiện chiếm **72,89%** = `7,35 MiB` của `assets/`): ước tính giảm ~55–70% dung lượng ảnh tĩnh (khoảng **4,0–5,0 MiB**) mà không mất độ sắc nét trên mật độ điểm ảnh 2x–3x.
2. **Gỡ bỏ 4 tệp ASR placeholder (`66.255 B`) khỏi bundle khi đóng gói release (`pubspec.yaml`):** Tránh hiểu nhầm năng lực Offline ASR khi chưa tích hợp runtime thật; phân phối model thật theo cơ chế tải qua Wi-Fi có xác thực SHA-256 (`M17.03` / `M17.08`).
3. **Bật R8 shrinking + Split-ABI cho kênh GitHub OTA (`X10.05`):** AAB trên Google Play đã tách ABI tự động; với APK GitHub trực tiếp (`github` flavor), phát hành tách `arm64-v8a` / `armeabi-v7a` giảm mạnh tải cho thiết bị 64-bit phổ biến.

---

## 4. Thống kê Độ phủ Kiểm thử theo Module (`X11.04`)

Thư mục `coverage/lcov.info` **không tồn tại** sẵn trên baseline HEAD `df70358` trong worktree hiện hành, nên số % line/branch coverage tự động từ `lcov` được ghi nhận là **`NOT RUN`** tại lần chạy offline này. Dưới đây là số liệu thực tế về quy mô mã nguồn (`lib/`) và mật độ tệp kiểm thử (`test/`, `functions/src/test/`, `firebase/rules_tests/`, `android/app/src/test/`) trên từng phân hệ:

- **Tổng số tệp kiểm thử tự động hiện có:** **94** tệp `*_test.dart` (`47` unit, `21` feature, `13` widget, `5` core/motion, `4` integration, `2` bloc, `2` security) + **5** TypeScript Cloud Functions suites + **3** Firebase Rules/Emulator suites + **4** Kotlin Android Bridge JVM suites.

| Phân hệ / Nhóm `lib/` | Số tệp Dart `lib/` | Tổng LOC `lib/` | Bộ test bao phủ chính (`test/`, `functions/`, `android/`) | Đánh giá rủi ro & Khoảng trống coverage |
|---|---|---|---|---|
| `lib/core` (bao gồm `drafts`, `storage`, `motion`, `widgets`, `offline`, `security`, `backup`, `services`) | 80 | 54.829 | `test/core/motion/*` (5), `test/widget/*` (13), `v2_w2_*`, `v2_w3_*`, `v2_w4_native_bridge*`, `v2_w4_ux_accessibility_matrix_test.dart`, Kotlin JVM (4) | Độ phủ logic thuần (`OfflineSyncProtocol`, `BankNotificationParser`, `VersionedDraftStore`, `Motion`) cao; thiếu instrumented test Keystore/Mic thật trên thiết bị. |
| `lib/features/transactions` | 20 | 16.092 | `v2_w1_money_ledger_reconcile_test.dart`, `v3274_ledger_reversal_banking_test.dart`, `fix_001_*`, `functions/reconciliation_audit.test.ts`, `run_full_emulator_e2e.mjs` | Logic nguyên đồng/đối soát phủ sâu cả Dart & Emulator; cần thêm LCOV gate >= 90% branch cho `ledger_command_and_reconciler.dart`. |
| `lib/features/financial_ai` | 24 | 13.457 | `offline_fasttext_v2_model_test.dart`, `gemini_copilot_and_behavior_test.dart`, `smart_money_split_ai_and_voice_fix_test.dart`, `v327_ai_ood_and_nlu_test.dart` | Cần held-out speaker/text benchmark định kỳ (`M16.07`) ngoài synthetic corpus. |
| `lib/features/motion_gallery` | 6 | 12.791 | `advanced_motion_design_system_test.dart`, `motion_performance_benchmark_test.dart` | Đã phủ toàn bộ 66 sample ở `360×800 @ 112%`. |
| `lib/features/family` | 7 | 12.296 | `v2_w1_family_security_matrix_test.dart`, `family_security_and_reconciliation_test.dart`, `functions/family_invites.test.ts`, `firestore.rules.spec.mjs` | Ma trận phân quyền & Rules đã phủ âm tính trên Emulator. |
| `lib/features/notifications` | 8 | 11.666 | `v2_w3_banking_parser_consent_sepay_test.dart`, `realtime_banking_fcm_and_reconciliation_test.dart`, `functions/realtime_banking.test.ts` | Cần test thiết bị vật lý cho Android `NotificationListenerService`. |
| `lib/features/calendar` | 9 | 10.417 | `calendar_deduplication_and_hidden_list_test.dart`, `alarm_system_accuracy_test.dart`, `google_calendar_api_and_sync_test.dart` | Cần bổ sung direct route test `/event-detail` và test Doze/reboot thật. |
| `lib/features/voice_assistant` | 27 | 9.356 | `test/features/voice/*` (6 files), `voice_nlp_and_auto_ledger_test.dart`, `voice_vietnamese_corpus_nlp_test.dart` | FSM & NLP phủ mạnh; offline audio ASR giữ trạng thái `NOT RUN` (thiếu model thật + mic hardware). |
| `lib/features/backup` | 16 | 8.753 | `backup_archive_codec_test.dart`, `backup_restore_integration_test.dart`, `v2_w2_backup_export_drill_test.dart`, `v3274_restore_crypto_outbox_test.dart` | Đã có restore drill v1..v4; thiếu fault-injection trực tiếp qua Flutter -> Firestore Emulator. |
| `lib/features/pro_utilities` | 13 | 8.676 | `pro_utilities_suite_test.dart`, `product_expansion_engines_test.dart`, `product_expansion_ui_flows_test.dart` | Phủ tốt các bộ tính toán & UI chính. |
| `lib/features/daily_life` | 8 | 8.114 | `daily_life_super_app_test.dart`, `water_and_medication_reminders_test.dart`, `v327_ux_forms_drafts_search_test.dart` | Đã phủ grocery, meal plan, EVN tariff, smart notes. |
| `lib/features/dashboard` | 11 | 7.305 | `v2_w4_dashboard_finance_budgets_test.dart`, `v327_life_timeline_test.dart` | Phủ `LifeTimelineEngine`, `LifeInsightsEngine`, BLoC & HomeWidget read-model. |
| `lib/features/authentication` | 13 | 7.040 | `app_widget_test.dart`, `settings_and_account_security_test.dart`, `functions/account_deletion.test.ts`, `reaudit_v3272_deletion_banking_data_test.dart` | Cần bổ sung widget test mở trực tiếp `/forgot-password`. |
| `lib/features/automation` | 11 | 6.719 | `v2_w4_automation_auth_test.dart`, `all_feature_blocs_test.dart` | `AutomationAuthorizationGuard` & rule validator đã có test âm tính chặt chẽ. |
| `lib/features/vehicles` | 8 | 6.658 | `vehicle_delete_test.dart`, `v2_w4_dashboard_finance_budgets_test.dart` | Phủ logic delete & odometer; cần test alarm bảo dưỡng thiết bị thật. |
| `lib/features/budgets` | 7 | 4.410 | `v2_w4_dashboard_finance_budgets_test.dart`, `fix_001_007_008_ledger_aggregation_vault_test.dart` | Phủ leap-day & rollover logic. |
| `lib/features/documents` | 5 | 2.867 | `v2_w2_vault_crypto_fileio_test.dart`, `audit_2026_11_27_vault_documents_alarms_test.dart` | Phủ atomic file I/O & masking; cần Keystore hardware invalidation test. |
| `lib/features/tasks` | 5 | 2.579 | `v2_w4_dashboard_finance_budgets_test.dart`, `v327_trust_ux_notifications_ftue_test.dart` | Đã phủ CRUD & timeline linkage. |
| `lib/features/app_update` | 7 | 1.457 | `app_update_signature_error_test.dart`, `LifeOsApkSignatureVerifierTest.kt` | Đã phủ SHA/cert verify; bị `BLOCKED_EXTERNAL` cho APK ký release thật. |

---

## 5. Hạng mục `NOT RUN` Trung thực (`X10.04` & Thiết bị Vật lý)

| Hạng mục | Trạng thái | Nguyên nhân & Bằng chứng thiếu |
|---|---|---|
| **`X10.04` — Bài đo Soak Pin / Mạng / Background 24 giờ trên thiết bị vật lý** (Perfetto trace, wakelocks, FCM wake-up, Doze, chi phí dữ liệu nền) | **`NOT RUN`** | Không có thiết bị Android vật lý cắm chạy 24h controlled soak và không có Perfetto trace thu trong môi trường worktree CI. Không suy diễn thời lượng pin hay CPU usage từ emulator/host VM. |
| **`X10.01` — Startup & 50k TX Profile-Mode Device Benchmark** | **`NOT RUN`** | Chưa đo P50/P95 cold/warm start trên 3 phân khúc thiết bị low/mid/high bằng `--profile` / `--release`. |
| **`X11.04` — Báo cáo `lcov.info` chi tiết theo từng dòng/nhánh** | **`NOT RUN`** | Thư mục `coverage/` chưa được sinh trong lần kiểm tra offline tại worktree; cần chạy `flutter test --coverage` sau khi tích hợp nhánh. |
