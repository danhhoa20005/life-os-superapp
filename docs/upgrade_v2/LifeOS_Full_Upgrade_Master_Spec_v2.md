# LIFE OS SUPERAPP — MASTER ENGINEERING SPECIFICATION V2

## ĐẶC TẢ NÂNG CẤP TOÀN BỘ, KIỂM THỬ, TRIỂN KHAI VÀ NGHIỆM THU

**Ngày lập:** 27/11/2026 (UTC+7)  
**Baseline đã kiểm toán:** v3.27.3+48, SHA `41ed426f8a4a02ed80fb1350ac7692098beb06dc`  
**Repository:** https://github.com/danhhoa20005/life-os-superapp  
**Đích:** v3.27.4 ổn định dữ liệu và bảo mật → v3.28.x hoàn thiện ASR → v3.29.x trải nghiệm và hiệu năng → v4.0 production theo gate, không theo số phiên bản.  
**Đối tượng:** Antigravity/coding agent, technical lead, Flutter/Android/backend/AI engineer, QA và release owner.  
**Trạng thái baseline:** `BETA_ONLY / HOLD_PRODUCTION_RELEASE`.

> Đây là tài liệu thực thi độc lập, mở rộng và thay thế về phạm vi bản Master Audit & Implementation Plan trước. Giữ nguyên kết quả audit lịch sử; không coi các đề xuất mới là lỗ hổng đã chứng minh. Các thay đổi cụ thể, công nghệ, KPI, ngưỡng và phân kỳ dưới đây là thiết kế đề xuất, phải xác nhận bằng benchmark và review trước khi áp dụng. Không chạy phá hoại hoặc di chuyển dữ liệu thật trong quá trình thực thi.

**Quy mô đặc tả:** 186 task có ID (52 P0, 109 P1, 25 P2, 0 P3); 18 module, 15 nhóm xuyên hệ thống, 42 luồng E2E, 15 release gate. Mức ưu tiên là phân loại công việc đề xuất, không phải số lỗ hổng mới.

## Mục lục và cách sử dụng

| Phần | Nội dung | Cách thực thi |
|---|---|---|
| A | Baseline, quy tắc chấm điểm, ma trận phủ 18 module | Đọc đầu tiên; xác định phạm vi và ưu tiên |
| B | Master audit trước (mục 0–19), bao gồm phát hiện bảo mật và kế hoạch wave | Áp dụng toàn bộ, không bỏ qua các gate đã nêu |
| C | Đặc tả từng module M01–M18, các quy trình nghiệp vụ và test | Mỗi dòng task có ID ổn định; chuyển thành issue registry |
| D | Quy trình xuyên hệ thống X01–X15: kiến trúc, dữ liệu, native, AI, UX, hiệu năng, CI/CD, vận hành | Dùng chung cho mọi module, không triển khai trùng lặp |
| E | Luồng E2E, ma trận thiết bị/dữ liệu/lỗi, scorecard nghiệm thu, kế hoạch wave chi tiết | Chạy lại sau từng wave, evidence-based |
| F | Mẫu báo cáo, release gate, prompt agent và danh sách quyết định owner | Chỉ GO khi có đủ bằng chứng |

Tìm theo ID `Mxx.yy`, `Xxx.yy`, `E2E-xx`, `Gxx` hoặc mã issue lịch sử như `SEC-05`, `DATA-05`. Một task module có thể phụ thuộc một task chung; không sửa lại một cơ chế chung nhiều lần tại từng feature. Nếu HEAD mới hơn baseline, lập bảng đối chiếu theo SHA, tìm lỗi hồi quy và giữ nguyên ID để theo dõi. Nếu một chức năng không còn được hỗ trợ, ghi `NOT_APPLICABLE` kèm bằng chứng, cập nhật UI/marketing và được chủ dự án duyệt; không xóa task im lặng.

# PHẦN A — MA TRẬN ĐÁNH GIÁ VÀ PHẠM VI

## A1. Bằng chứng và giới hạn

- Đã truy xuất cây Git đầy đủ (không truncated) của SHA baseline trong lần lập tài liệu này: **18 thư mục `lib/features/`**, 832 blob toàn repo tại tag. Các đường dẫn module và tên màn hình bên dưới được đối chiếu từ cây Git; tên quy trình chi tiết và các yêu cầu thiết kế là phạm vi nghiệm thu cần kiểm chứng trong workspace, không khẳng định mọi chức năng đã hoạt động.
- Audit trước xác nhận metadata release APK 94.513.038 byte, 469 Flutter test và 52 Firebase/Functions test PASS trên CI, Kotlin JVM hai flavor PASS, CI publish FAIL tại signing gate. APK/AAB thực tế, Firebase production, device runtime, SDK network traffic, CVE chưa được kiểm tra độc lập; không có phép chấm điểm runtime chính thức.
- Baseline được pin theo yêu cầu tiếp nối công việc, không tự chọn release mới nhất. Khi agent bắt đầu, kiểm tra HEAD và changelog để biết mục nào đã sửa. Không đánh dấu regression chỉ vì file đã thay đổi.
- Nguồn: https://github.com/danhhoa20005/life-os-superapp/tree/41ed426f8a4a02ed80fb1350ac7692098beb06dc ; https://github.com/danhhoa20005/life-os-superapp/actions/runs/45941928005 ; https://github.com/danhhoa20005/life-os-superapp/releases/tag/v3.27.3 .

## A2. Scorecard gốc và mục tiêu có thể nghiệm thu

Điểm 6,7/10 ở lần đánh giá trước là đánh giá định tính từ 13 nhóm, làm tròn một chữ số, không phải phép đo thực nghiệm. Không suy ra tỷ lệ lỗi đã đóng từ điểm. Giữ baseline để so sánh; khi có số đo mới, tính bằng rubric ở phần E. Không chấm điểm 0 cho phần chưa kiểm thử; dùng N/A hoặc NOT_RUN đúng nghĩa. ASR độc lập chưa tích hợp là 0 điểm **mức độ hoàn thành tính năng**, khác với an ninh.

| Nhóm | Điểm sơ bộ | Đích đề xuất | Bằng chứng bắt buộc |
|---|---:|---:|---|
| Kiến trúc mã nguồn | 8,0 | 9,5 | Architecture guard, dependency graph, regression, ADR |
| Tính đầy đủ chức năng | 7,5 | 9,5 | 18 module inventory, user journey, module acceptance |
| Bảo mật hệ thống | 6,5 | 9,5 | Threat model, Rules attack tests trong emulator, security scan |
| Toàn vẹn tài chính | 6,0 | 9,5 | Ledger invariants, multi-device, reconciliation |
| Ngân hàng/SePay/VietQR | 7,0 | 9,5 | Synthetic + provider sandbox/live test được phép, pagination, dedup |
| Backup & Restore | 6,0 | 9,5 | Restore drill, crash injection, migration, balance equality |
| AI/giọng nói | 5,5 | 9,0 | Audio benchmark, runtime thật, license, strict offline traffic |
| Kiểm thử tự động | 8,5 | 9,5 | Test tiers, coverage risk, no skip, deterministic logs |
| Phát hành/vận hành | 4,5 | 9,5 | Signed CI artifacts, staging, incident drill, Play gates |
| Quyền riêng tư | 6,5 | 9,5 | Data map, consent/revoke, deletion, SDK traffic |
| Lịch và báo thức | 7,0 | 9,5 | Timezone/recurrence, OAuth, device reboot/Doze |
| Đồng bộ offline | 7,0 | 9,5 | Durable queue, conflict, crash and account switch |
| Kho tài liệu mã hóa | 7,5 | 9,5 | Key lifecycle, file integrity, device isolation, recovery |
| UI/UX | NOT_RUN | 9,0–9,5 | Task usability tests, real screenshots, accessibility |
| Hiệu năng | NOT_RUN | Đạt SLO X10 | Traces profile/release trên thiết bị thật |

### A2.1. Chuyển tất cả tiêu chí con thành tiêu chí kiểm tra

| Nhóm | Tiêu chí phải chấm riêng | Phần thực hiện |
|---|---|---|
| Code | Clean Architecture, BLoC, modularity, extensibility, maintainability, error handling, docs | X01, M01–M18 |
| Security | Auth, Rules, role/ownership, API, trusted provenance, crypto, secrets/token, deletion, session isolation, App Check, APK, dependencies | M02, M03, M04, M09, M10, M13, X02–X05, X12 |
| Finance | Thu/chi, ví, transfer/reversal, ngân sách, thống kê, bank parser, SePay, VietQR, chia tiền, quỹ | M03, M04, M05, M06, M13, X03 |
| Life | Gia đình, Google Calendar, alarm, task, bill, vehicle, documents, habit, grocery, notes, subscription, travel | M07–M12, M14–M15 |
| AI | FastText thu chi, FastText chia tiền, NLP, parser, cloud, personalization, Android OS ASR, local ASR, VAD | M16–M17, X08 |
| UX | Navigation, visual system, typography, layout, tap count, motion, onboarding, error, dark mode, accessibility, consistency | M01, M18, X09 |
| QA | Unit, widget, Rules, Functions, native, E2E, property/fuzz, golden, CI, devices, load, security | X11–X14, E1–E4 |
| Perf | startup, frame latency, typing, NLP, RAM, pin, network, data large, disk, APK size, Firebase cost | X10, E3 |

## A3. Inventory 18 module đã xác nhận từ cây Git

Các đường dẫn dưới đây đều tương đối so với root. Các test, repository, native bridge, rule và backend liên quan cần xác minh trong workspace; không suy ra ownership chỉ từ tên thư mục.

| ID | Module `lib/features/` | Màn hình/entry point chính trong tree | BLoC | Trọng tâm |
|---|---|---|---|---|
| M01 | dashboard | today_page, life_timeline_page, home_widgets_studio_page | dashboard_bloc | Tổng quan, timeline, widget |
| M02 | authentication | splash_page, auth_pages, account_profile_page | auth_bloc | Session, onboarding, account |
| M03 | transactions | finance_page, auto_tx_and_report_pages | transaction_bloc | Ví, ledger, thu chi, reports |
| M04 | notifications | activity_and_settings_pages, notifications_privacy_page | notification_ingestion_bloc | Bank notification, SePay, FCM, QR |
| M05 | budgets | không có pages riêng trong tree | budget_bloc | Ngân sách và cảnh báo |
| M06 | family | family_page, family_funds_page | family_bloc | Nhóm, vai trò, quỹ và chia tiền |
| M07 | calendar | planning_page, event_detail_and_alarm_pages | calendar_bloc | Lịch, alarm, Google/device calendar |
| M08 | tasks | tasks_board_page | task_bloc | Công việc, phân công, lặp |
| M09 | documents | family_documents_page | document_vault_bloc | Metadata và file vault |
| M10 | backup | core/widgets/backup_restore_studio_sheet.dart | backup_bloc | Export/import, crypto, restore |
| M11 | vehicles | assets_page | vehicle_bloc | Xe, chi phí, bảo dưỡng |
| M12 | daily_life | home_living_utilities_page, kitchen_groceries_page, smart_notes_salary_page, super_app_directory_page | daily_life_bloc | Nhà, mua sắm, notes, tiền lương |
| M13 | automation | automation_studio_page | automation_bloc | Quy tắc, draft, audit, dedup |
| M14 | pro_utilities | habits_focus_page, pro_utilities_hub_page, social_ledger_travel_page, subscriptions_warranty_page, wealth_tools_page | pro_utilities_bloc | Tiện ích nâng cao |
| M15 | app_update | không có pages riêng trong tree | app_update_bloc | OTA, flavor policy, signature |
| M16 | financial_ai | financial_ai_assistant_page, financial_ai_settings_page | financial_ai_bloc, gemini_copilot_bloc | AI phân tích và tư vấn |
| M17 | voice_assistant | voice_diagnostics_page, core/widgets/voice_smart_capture_sheet.dart | voice_assistant_bloc | Mic, ASR, voice flow |
| M18 | motion_gallery | motion_gallery_page | motion_gallery_bloc | Design system và animation |

Cross-cutting (không đếm là module feature riêng): `lib/app/`, `lib/core/`, Android Kotlin/C++, Firebase Auth/Rules/Functions/indexes/Hosting, Web, iOS nếu được hỗ trợ, CI, tests, docs, model assets. Xác minh danh sách routes từ `lib/app/app_router.dart` và `lib/core/navigation/feature_registry.dart` để tránh bỏ màn ẩn, bottom sheet, widget, deep link hoặc luồng thiết lập.

## A4. Cách đọc đặc tả từng task

Mỗi task module gồm **quy trình đầu-cuối, yêu cầu thực hiện, test thất bại/biên và điều kiện nghiệm thu**. Dùng mã task ổn định. Quy tắc mặc định: mọi mutation phải xác định UID/scope, có trạng thái `draft/pending/confirmed/failed` phù hợp, chống submit trùng, có xử lý lỗi offline, audit khi nhạy cảm, xác minh Rules/backend tương ứng. Không bắt buộc thêm mọi tính năng đề xuất vào milestone hotfix: P0 trước, P1 theo scope, P2/P3 sau. Agent ghi feature flag, migration, rollback và evidence cho từng task. Module không có màn riêng vẫn phải test nơi tích hợp trên UI.

# PHẦN B — MASTER AUDIT & IMPLEMENTATION PLAN (NỀN TẢNG BẮT BUỘC)

Các mục 0–19 tiếp theo là kế hoạch đã lập trước, được giữ trong tài liệu này để agent không cần tải tệp thứ hai. Phần C–F bổ sung đặc tả thực thi chi tiết. Nếu có mâu thuẫn, nguyên tắc bảo mật và toàn vẹn dữ liệu nghiêm ngặt hơn được ưu tiên; các KPI và phương án thiết kế chỉ được cập nhật bằng ADR/evidence.

## 0. CHỈ THỊ TỔNG CHỈ HUY DÀNH CHO AGENT

Bạn là nhóm kỹ thuật đa chuyên môn chịu trách nhiệm hoàn thiện Life OS từ mã nguồn đến vận hành: Principal Flutter Architect, Firebase/Node.js Engineer, Mobile Security Engineer, AI/ML Engineer, Product Designer, QA Automation Engineer và Release Engineer.

Nhiệm vụ là đọc tài liệu này, đọc toàn bộ workspace thực tế, lập kế hoạch theo dependency, tái hiện lỗi, sửa tận gốc, viết regression test, chạy kiểm thử, kiểm toán lại và triển khai staging. Tiếp tục các công việc khả thi đến khi hoàn thành mọi tiêu chí trong phạm vi được phép. Nếu bị chặn ở một việc, ghi rõ nguyên nhân, xử lý các việc độc lập khác và tổng hợp những yêu cầu còn thiếu. Không tự nhận đã hoàn thành khi chưa có bằng chứng.

### 0.1. Quy tắc không được vi phạm

- Giữ Flutter, Clean Architecture, BLoC (không thay bằng Cubit). Không viết lại toàn app nếu có thể sửa cục bộ và migration từng bước.
- Không bỏ tính năng đang hoạt động để che lỗi; có thể tạm khóa tính năng chưa an toàn bằng feature flag, giải thích rõ và lập kế hoạch phục hồi.
- Không thay đổi test kỳ vọng, bỏ assertion, thêm skip, mock hoặc catch rỗng chỉ để CI xanh. Mock chỉ dùng đúng phạm vi unit test; không gọi mock là E2E.
- Không dùng model placeholder hoặc dữ liệu giả để tuyên bố inference thật. Không tự động ghi giao dịch từ AI khi chưa qua kiểm tra nghiệp vụ và quyền hạn.
- Không gửi thông tin tài chính, token, audio, tài liệu, thông báo ngân hàng, dữ liệu sức khỏe hoặc lịch riêng thật vào log, repo, test fixture hay dịch vụ AI nếu không có căn cứ và đồng ý phù hợp.
- Không tự ý tạo dự án Firebase production, nâng gói trả phí, đổi OAuth scope, rotate/revoke secret, đổi signing key, push tag hoặc phát hành công khai. Không chạy destructive migration trên production. Không bỏ qua release gate.
- Không chỉnh sửa ngầm worktree của người dùng, force-push, reset mất thay đổi hoặc xóa dữ liệu. Bắt đầu bằng git status, lưu baseline và tạo nhánh nếu được phép.
- Không đưa secret vào mã nguồn, output CI, tài liệu hay lệnh được lưu lịch sử. Dùng secrets manager và least privilege; khóa phát hành phải đúng lineage ứng dụng.
- Mọi test gây lỗi, thử quyền truy cập, webhook hoặc giao dịch giả lập chỉ thực hiện trong emulator/staging hoặc môi trường được cấp quyền; không kiểm thử phá hoại production.
- Không kết luận "không còn lỗ hổng". Chỉ kết luận không còn lỗi P0/P1 đã biết trong phạm vi đã kiểm thử, có nêu giới hạn.

### 0.2. Vòng lặp triển khai bắt buộc

`DISCOVER → TRIAGE → REPRODUCE → REGRESSION TEST → ROOT CAUSE FIX → REVIEW → TEST → MIGRATION CHECK → RE-AUDIT → EVIDENCE`

Mỗi issue phải có: ID, severity, trạng thái, commit baseline, file/dòng, điều kiện phát sinh, ảnh hưởng, dữ liệu bị tác động, test tái hiện, nguyên nhân gốc, cách sửa, migration/rollback, test sau sửa, bằng chứng, owner và dependency.

Trạng thái chuẩn: `OPEN`, `REPRODUCED`, `IN_PROGRESS`, `FIXED_CODE`, `VERIFIED_AUTOMATED`, `VERIFIED_STAGING`, `VERIFIED_DEVICE`, `BLOCKED`, `ACCEPTED_RISK`, `CLOSED`. `NOT_RUN` là trạng thái một lần kiểm thử, không phải PASS. Chỉ CLOSE khi đạt đủ gate tương ứng. Nếu một phần đã sửa, mở issue con cho phần chưa hoàn thành thay vì xóa lịch sử.

## 1. BASELINE ĐÃ XÁC MINH VÀ PHẠM VI

### 1.1. Bằng chứng tại tag v3.27.3

| Nội dung | Trạng thái tại lần rà soát |
|---|---|
| Release | v3.27.3+48, phát hành 11:47 ngày 27/11/2026 (UTC+7) |
| Commit | 41ed426f8a4a02ed80fb1350ac7692098beb06dc |
| So với baseline v3.27.2 | 9 commit mới |
| Repository | 832 tệp (cây Git đã truy xuất) |
| APK công khai | life-os-v3.27.3.apk, 94.513.038 byte |
| SHA-256 công bố/GitHub asset metadata | a9ed2231fbb1ec99aa48f32a5615dc0e064781982bcf8e841e85ba6a01b08913 |
| Flutter test CI | 469/469 PASS |
| Firebase/Functions test CI | 52/52 PASS |
| Kotlin JVM tests, web build, debug APK/AAB | CI PASS |
| Job publish release | FAIL: thiếu production release signing secrets |
| Signed AAB/APK provenance từ CI | Chưa xác nhận; signed AAB được release note mô tả là build cục bộ |
| Firebase production | Chưa xác minh phiên bản Rules, Functions, indexes, Hosting, App Check |
| APK runtime / phân tích nhị phân | NOT_RUN trong lần đánh giá trước (không tải được APK vào môi trường) |
| ASR offline | 4 asset khoảng 16 KB vẫn là placeholder; đã được vô hiệu hóa trung thực |

Nguồn chính:
- https://github.com/danhhoa20005/life-os-superapp/releases/tag/v3.27.3
- https://github.com/danhhoa20005/life-os-superapp/actions/runs/45941928005
- https://github.com/danhhoa20005/life-os-superapp/compare/8d5d3a808c6bbaf0a1980676cbd0a3d0a74e71c0...v3.27.3
- https://github.com/danhhoa20005/life-os-superapp/tree/v3.27.3/docs/audit/v3.27.2

### 1.2. Quy mô kiểm toán

Không chỉ kiểm tra code mới. Lập inventory theo feature, platform, dependency và boundary: Flutter/Dart, native Android/Kotlin/C++, Firebase Auth, Firestore Rules, Cloud Functions TypeScript, indexes, Scheduler, FCM, Hosting, Google Calendar/OAuth, SePay/VietQR, local vault, backup, ASR/NLP, CI/CD, Play flavor, GitHub flavor, web và iOS nếu còn được công bố hỗ trợ.

Đọc `AGENTS.md` nếu có, README, `pubspec.yaml`, `pubspec.lock`, package lock, manifest đã merge, Gradle, Firebase config, tất cả report `docs/audit/` và test. So sánh tag baseline với HEAD thực tế; nếu HEAD đã thay đổi, không tự áp patch cũ. Tạo bảng diff và điều chỉnh issue theo commit mới, giữ kết quả audit baseline.

### 1.3. Mức độ ưu tiên và tiêu chuẩn đánh giá

| Mức | Ý nghĩa | Quy tắc phát hành |
|---|---|---|
| P0 | Rủi ro mất dữ liệu tài chính, truy cập/xác minh sai, tiết lộ dữ liệu nghiêm trọng, release gate thất bại | Chặn production |
| P1 | Sai nghiệp vụ, privacy, khả năng phục hồi, bảo mật phòng thủ, tính ổn định nghiêm trọng | Phải đóng hoặc tắt phạm vi tính năng bị ảnh hưởng và được owner chấp thuận bằng văn bản |
| P2 | UX, hiệu năng, maintainability hoặc lỗi có workaround an toàn | Đặt ngân sách và lộ trình, nghiệm thu theo phạm vi |
| P3 | Nâng cao và cải tiến không chặn mục tiêu hiện tại | Backlog có owner |

Phân biệt `STATIC_CONFIRMED` (mâu thuẫn/thiếu ràng buộc thấy rõ trong code), `RUNTIME_REPRO_REQUIRED` (hậu quả cần tái hiện), `EXTERNAL_GATE` (cần deployment, tài khoản, thiết bị, Play Console), `PROPOSED_IMPROVEMENT`. Không đánh đồng rủi ro của dữ liệu thuộc chính người dùng với việc đã chứng minh truy cập trái phép sang tài khoản khác.

## 2. ISSUE REGISTRY — NHÓM CẦN XỬ LÝ TRƯỚC

| ID | P | Phát hiện / yêu cầu | Phân loại |
|---|---|---|---|
| REL-01 | P0 | Release workflow thiếu signing secrets; provenance artifact chưa được CI xác nhận | EXTERNAL_GATE + CI FAIL |
| SEC-05 | P0 | Quyền xóa dữ liệu dựa trên deletionInProgress của client | STATIC_CONFIRMED |
| SEC-06 | P0 | Ledger audit chưa ràng buộc đủ ví/giao dịch/metadata bất biến | STATIC_CONFIRMED |
| DATA-05 | P0 | Restore ghi vào dữ liệu live; đánh dấu complete trước verification, bỏ qua lỗi prune | STATIC_CONFIRMED |
| BANK-07 | P0 | Backfill dùng offset biến động, client bỏ thông tin incomplete/invalid/skipped | STATIC_CONFIRMED |
| FIN-01 | P1 | Reverse verified transaction có nguy cơ xung đột với Rules mới | RUNTIME_REPRO_REQUIRED |
| CRYPTO-01 | P1 | AES-GCM tự triển khai; giảm rủi ro bằng thư viện chuẩn | STATIC_CONFIRMED / thiết kế |
| DEL-05 | P1 | Lease dài hạn và cleanup sau khi Auth bị xóa | RUNTIME_REPRO_REQUIRED |
| BANK-08 | P1 | FCM notification payload có thể hiển thị trước khi kiểm tra UID | RUNTIME_REPRO_REQUIRED |
| BANK-09 | P1 | Đơn VietQR paid/partial phải phân biệt bằng chứng thiết bị và xác minh ngân hàng | RUNTIME_REPRO_REQUIRED |
| DEL-06 | P1 | Crash sau khi xóa membership/nhóm có thể bỏ sót cleanup; kiểm tra tombstone ở family scope | RUNTIME_REPRO_REQUIRED |
| DATA-06 | P1 | Outbox lưu toàn JSON, độ bền khi kill app và chuyển tài khoản chưa xác nhận | PROPOSED_IMPROVEMENT |
| MIG-01 | P0 | Tương thích Rules/Functions mới với client cũ và schema legacy | EXTERNAL_GATE |
| SEC-07 | P1 | App Check monitor/enforce, quota, dependency/CVE, quản lý dữ liệu server | EXTERNAL_GATE |
| AI-02 | P1 | ASR tiếng Việt thực sự chạy offline (không coi honest disable là hoàn thành tính năng) | FEATURE_INCOMPLETE |
| QA-02 | P0 | Chưa có bằng chứng end-to-end Flutter → Functions → Firestore thực tế, thiết bị thật | EXTERNAL_GATE |
| PRIV-02 | P1 | Privacy policy, account deletion web, Data Safety, quyền nhạy cảm, SDK traffic | EXTERNAL_GATE |
| OPS-01 | P1 | Quan sát hệ thống, retry/dead-letter, chi phí, restore diễn tập | PROPOSED_IMPROVEMENT |

Mức độ có thể nâng/hạ sau khi tái hiện có bằng chứng và review. Nếu BANK-08 hoặc DEL-06 gây rò rỉ dữ liệu hay mất dữ liệu thực tế, nâng P0. AI-02 chặn phát hành nếu ứng dụng quảng bá ASR offline độc lập; có thể phát hành phạm vi beta chỉ với text/local OS speech nếu thông tin minh bạch, owner chấp thuận và các gate khác đạt.

## 3. KHẮC PHỤC BẢO MẬT VÀ TOÀN VẸN TÀI CHÍNH

### 3.1. SEC-05 — Xóa dữ liệu bất biến chỉ từ backend

**Mã nguồn:** https://github.com/danhhoa20005/life-os-superapp/blob/v3.27.3/firestore.rules#L14-L27 ; #L226-L238 ; #L397.

Hiện có tombstone server-owned nhưng vẫn giữ logic `isAccountDeletionActive()` dựa vào profile flag `deletionInProgress`; client có quyền cập nhật profile chưa giới hạn trường đầy đủ. Không nên tồn tại hai nguồn thẩm quyền cấp quyền xóa. Kiểm tra cả transactions, snapshots, source_claims, fund_audits và mọi collection liên quan.

Triển khai:
1. Lập bảng ownership của từng field/collection: client-owned, server-owned, immutable, derived. Dùng allowlist `keys/affectedKeys`, type, length, enum, identity và authorization phù hợp.
2. Chặn client tạo/cập nhật field lifecycle xóa tài khoản. Loại bỏ nhánh client delete đối với bản ghi tài chính bất biến. Chỉ backend Admin SDK có quyền xóa theo job có xác thực.
3. Kiểm tra tombstone ở mọi luồng write, bao gồm các collection gia đình, invitations, API backend, FCM device registration và xử lý webhook. Admin SDK bypass Rules nên phải có guard server độc lập.
4. Mọi migration loại bỏ flag legacy phải bảo toàn trạng thái đang xóa thật; không mở lại dữ liệu bị đóng băng nhầm.

Nghiệm thu: Emulator với UID A/B, chưa đăng nhập, revoked account, job in progress/completed; chứng minh client thường không thể xóa dữ liệu bất biến hoặc sửa field server-owned; backend xóa hợp lệ; profile edit hợp lệ vẫn chạy; mọi yêu cầu ngoài quyền bị từ chối. Thêm test chống hồi quy cho client cũ.

### 3.2. SEC-06 — Chuẩn hóa sổ cái, số dư, điều chỉnh và ví

**Mã nguồn:** https://github.com/danhhoa20005/life-os-superapp/blob/v3.27.3/firestore.rules#L240-L286 ; https://github.com/danhhoa20005/life-os-superapp/blob/v3.27.3/firestore.rules#L322-L397.

Rủi ro: audit kiểm tra phép cộng nhưng chưa ràng buộc đủ bản ghi audit với nghiệp vụ gốc và đúng ví; một số metadata bảo vệ ví có thể do client sửa. Cần phân biệt sổ cá nhân cho phép điều chỉnh với số dư ngân hàng đã xác minh.

Thiết kế:
- `Money` value object: VND dùng số nguyên, không dùng double để lưu tiền. Quy định giới hạn nghiệp vụ và số nguyên an toàn giữa Dart/JS/Firestore. Tất cả parser, import, AI, split bill và backend cùng sử dụng quy tắc.
- `LedgerOperation`: operationId/idempotencyKey, UID, kind, direction, currency, walletId, targetWalletId, source, occurredAt, recordedAt, correlationId, schemaVersion. Các field nguồn đáng tin cậy do backend sở hữu.
- `LedgerEntry`: ví, signed delta, operationId, sequence/version, audit reference. Transfer nội bộ cùng tiền tệ có tổng delta bằng 0. Thu/chi có đối ứng kế toán/nguồn ngoài phù hợp. Không sửa lịch sử, dùng adjustment/reversal hợp lệ.
- `Wallet`: phân biệt `bookBalanceMinor`, `observedBankBalanceMinor`, thời điểm quan sát, `pendingDelta`, trạng thái đối soát. Không đánh đồng số dư app tính toán với số dư thực ngân hàng. Xác định rõ công thức projection, không cộng delta hai lần. Không tự ý thay schema production trước migration.
- Sổ cái chuẩn: ưu tiên backend transaction nguyên tử cho nghiệp vụ ảnh hưởng nhiều bản ghi hoặc nguồn ngân hàng; thao tác offline là intent chờ sync, không giả làm giao dịch xác minh. Nếu cần client transaction cho nghiệp vụ cá nhân, Rules phải chứng minh invariants bằng dữ liệu cùng batch/getAfter và giới hạn field; không đưa logic phức tạp vượt giới hạn Rules.
- Archive/soft delete ví có lịch sử; không cho phép orphan transaction; kiểm tra đồng thời cả targetWalletId. Không dựa duy nhất vào cờ do client tự ghi. Không tự hồi sinh ví ngân hàng đã archive khi webhook đến trễ.
- Tách `transaction_provenance`/nguồn server hoặc các field server-only. Không để người dùng chỉnh `ledgerApplied`, external ID, source event key, số dư đã quan sát, bank verification hoặc account ownership.
- Projection/summary: rebuild từ nguồn chuẩn, version hóa, kiểm tra drift, không sử dụng snapshot client làm nguồn xác thực tài chính.

Nghiệm thu: tạo/sửa/đảo/hoàn tiền/chuyển nội bộ, credit card payment, ngân sách, chia tiền, quỹ, nhiều thiết bị. Test tổng delta, idempotency, số dư trước/sau, rollback khi một nửa transaction lỗi, concurrent write, integer overflow, wallet không tồn tại. Property-based test tối thiểu 10.000 chuỗi thao tác sinh ngẫu nhiên với seed ghi lại. Test phải chứng minh không có tiền tự sinh hoặc biến mất trong sổ app ngoài nghiệp vụ hợp lệ; không can thiệp tiền thật ở ngân hàng.

### 3.3. FIN-01 — Reversal và refund đúng nghiệp vụ

**Mã nguồn:** https://github.com/danhhoa20005/life-os-superapp/blob/v3.27.3/lib/features/transactions/data/datasources/transaction_remote_datasource.dart#L480-L665.

Kiểm tra `reverseTransaction()` với Firestore Rules mới (verified transactions chỉ được sửa annotation). Nếu user không thể đảo giao dịch do quyền, cần UI giải thích đúng và cung cấp nghiệp vụ hợp lệ. Giao dịch ngân hàng gốc không thể bị đánh dấu đã hoàn tiền chỉ vì người dùng muốn xóa khỏi báo cáo. Tách điều chỉnh phân loại, refund ngân hàng, reversal thực tế, correction của sổ cá nhân, disputed và void của draft.

Acceptance: cùng operationId chỉ có một reversal; tổng tiền hoàn một phần không vượt giao dịch gốc nếu nghiệp vụ không cho phép; transaction gốc còn nguyên provenance; báo cáo thu/chi không đếm đôi; UI không hiển thị thao tác không hỗ trợ; E2E trên Rules thật, không chỉ FakeFirestore.

### 3.4. SEC-07 — Rà soát an ninh toàn hệ thống

Lập threat model theo tài sản và trust boundary: thiết bị, Flutter/native bridge, Firebase Auth/token, Firestore, Functions, SePay, FCM, OAuth, backup/vault, AI và update APK. Dùng OWASP MASVS/MASTG và OWASP ASVS làm khung tham chiếu; ghi phiên bản tiêu chuẩn đã sử dụng.

- Auth: email verification, reset password, account linking Google/email, recent reauth, token refresh, sign-out, account switching, disabled user, revoked tokens, lock screen tùy chọn và timeout. Không để AuthState cũ điều khiển session mới.
- Firestore: inventory mọi match, deny-by-default, isolation UID/family/role, field-level permissions, schema và query giới hạn. Test actual emulator authorization cho từng operation, không dựa chỉ vào Admin SDK.
- Functions: Auth + resource ownership + account tombstone + schema bounds + quota + timeout; App Check monitor trước khi enforce; App Check không thay thế Auth. Xem xét rate limit theo UID/endpoint/IP tại ingress phù hợp, chống chi phí bất thường. TTL cleanup cho rate-limit documents; tránh lưu token hoặc raw body nhạy cảm.
- HTTP: chỉ endpoint cần thiết, HTTPS, webhook xác thực đúng hợp đồng provider, anti-replay, giới hạn payload, canonical parsing, secret rotation có kế hoạch. Chỉ test chữ ký với secret giả trong emulator/staging.
- Secrets: quét Git history và tree (Gitleaks), dependency advisory (OSV-Scanner/Dependabot/npm audit), manifest, logs, crash reports. Firebase client config không mặc định là secret; bảo vệ thực bằng Rules/Auth/App Check. Nếu tìm thấy credential thật, không in ra báo cáo; cách ly và yêu cầu owner xử lý rotation.
- Mobile: exported components, pending intent mutability, deep link allowlist, WebView/JS bridge, network security config, backup rules, storage permission, clipboard, screenshot, Android Keystore, logcat, update integrity. Không dùng certificate pinning tùy tiện nếu không có kế hoạch rotation và threat model phù hợp.
- Web: CSP, XSS/HTML injection, OAuth callback, session lifecycle, không lưu token nhạy cảm trong localStorage tùy tiện. Không tuyên bố web/iOS vault bền vững nếu fallback chỉ RAM.
- Server: least-privilege service accounts, secret access, indexes, IAM, logs redaction, alerting, retention. Kiểm tra secret manager, dependency lockfile, SBOM, build provenance.

Nghiệm thu: không còn lỗ hổng critical/high có thể áp dụng chưa xử lý trong phạm vi; findings có bằng chứng, false positive có lý do, không bỏ qua scan lỗi. Không tự upgrade major dependency hàng loạt khi chưa kiểm thử tương thích.

## 4. NGÂN HÀNG REAL-TIME, SEPAY, FCM VÀ VIETQR

### 4.1. BANK-07 — Backfill ổn định và đồng bộ đầy đủ

**Nguồn:** https://github.com/danhhoa20005/life-os-superapp/blob/v3.27.3/functions/src/index.ts#L420-L483 ; https://github.com/danhhoa20005/life-os-superapp/blob/v3.27.3/functions/src/bankingEngine.ts#L2081-L2292 ; https://github.com/danhhoa20005/life-os-superapp/blob/v3.27.3/lib/features/notifications/data/repositories/notifications_repository_impl.dart#L2379-L2389.

Hiện đã có cursor logic nhưng request REST vẫn dùng offset; dữ liệu mới có thể làm thay đổi thứ tự giữa các trang. Client chỉ đọc processedCount nên có nguy cơ báo đồng bộ xong khi còn incomplete/invalid/skipped. Kiểm tra thêm query date range, watermark, concurrent backfill, token hết hạn và API trả schema lạ.

Triển khai:
1. Đọc tài liệu SePay hiện hành, xác minh paging, sorting, filter, giới hạn, semantics ID và retry. Không tự phát minh parameter cursor mà provider không hỗ trợ.
2. Ưu tiên keyset/cursor chính thức hoặc fixed upper bound/snapshot window. Nếu chỉ có offset, dùng cửa sổ cố định nếu API bảo đảm thứ tự; overlap/rescan, durable dedup, đối soát count và không cam kết tuyệt đối khi provider không hỗ trợ snapshot.
3. Checkpoint gắn với UID, connectionId, grantVersion, query fingerprint/date range, watermark cũ, upper bound, page/cursor, pending watermark mới, processed/invalid/failed. Serialize job per connection hoặc CAS có job version/fencing; không ghi đè cursor mới bởi worker cũ.
4. Chỉ advance watermark sau khi phạm vi được xác nhận đầy đủ; lỗi transient, kết quả schema không hợp lệ, row chưa phân loại phải được ghi nhận, quarantine/retry hoặc xử lý rõ ràng. Không coi response thiếu transactions là hết dữ liệu nếu contract yêu cầu trường đó.
5. Trả typed `ReconciliationResult` xuyên Dart/TypeScript gồm `status`, `processed`, `duplicates`, `invalid`, `skipped`, `incomplete`, `hasMore`, `jobId`, `watermarkAdvanced`, `reason` và tiến độ. UI hỗ trợ tiếp tục, hủy, retry và giải thích kết quả.
6. Kiểm tra account/subAccount/currency từ dữ liệu provider; không tự gán các giá trị đó mà không xác minh response. Không bỏ qua quyền thu hồi khi job đang chạy.

Test: 0, 1, 999, 1000, 1001, 1250, 10000 bản ghi tổng hợp; giao dịch mới giữa trang; trang lặp, đảo thứ tự, response rỗng bất thường, lỗi 429/5xx/timeout; đổi token, thu hồi, đổi liên kết, job song song. Assert không bỏ sót giao dịch đủ điều kiện, không trùng hiệu ứng ledger, watermark không vượt vùng chưa xử lý. Tách test provider contract thực tế (staging) khỏi fixture.

### 4.2. BANK-01/02/08 — Inbox/Outbox và FCM an toàn

**Nguồn:** https://github.com/danhhoa20005/life-os-superapp/blob/v3.27.3/functions/src/bankingEngine.ts ; https://github.com/danhhoa20005/life-os-superapp/blob/v3.27.3/functions/src/firestoreStore.ts ; https://github.com/danhhoa20005/life-os-superapp/blob/v3.27.3/lib/core/services/fcm_banking_messaging_service.dart#L8-L16.

- Durable inbox trước ACK; key idempotency gắn provider/connection/identity đúng phạm vi. Worker at-least-once, transaction ghi ledger + dedup + outbox, retry có backoff/jitter, lease/fencing, dead letter có lý do, retention phù hợp. Kiểm tra legacy source event migration để webhook cũ không ghi lại.
- Trước commit và dispatch: kiểm tra UID, grantVersion, wallet, consent, tombstone; thu hồi giữa chừng phải fail-closed. Không chỉ tin client mirror. Kiểm tra TTL không xóa sự kiện chưa xử lý và không mở đường ghi trùng sau khi dedup hết hạn.
- FCM: mỗi token gắn installation/account/session generation server-authorized. Hủy liên kết ở logout, rotate token khi cần, cache token TTL, xử lý offline logout, dọn pending notification và widget. Không coi FCM token là bằng chứng đăng nhập. Kiểm tra cả registration races và callback đến sau logout.
- Notification payload do OS tự hiển thị có thể bỏ qua Dart audience check. Mặc định push trung tính (không số tiền, tên, nội dung nhạy cảm), xác thực người nhận trước khi đọc chi tiết. Nếu dùng data-only/local notification, kiểm thử giới hạn background Android/OEM; không hứa giao nhận tuyệt đối. Không đọc Soundbox khi session không hợp lệ, màn hình khóa hoặc user không đồng ý.
- Per-device retry: ghi receipt theo device/token hợp lệ, không gửi lại device đã ghi nhận thành công nếu có thể; mobile dedup theo notificationId. FCM acceptance không đồng nghĩa người dùng thực sự thấy thông báo; ghi đúng metric.

Test: kill worker trước/sau gửi; partial FCM success; 2–3 thiết bị; expired lease; invalid token; message đến muộn; A→B→A cùng máy khi offline; locked screen, killed, foreground, background; notification access bị thu hồi. Test log không có PII. Có dashboard backlog/oldest age/dead-letter.

### 4.3. BANK-09 — VietQR và parser thông báo

**Nguồn:** https://github.com/danhhoa20005/life-os-superapp/blob/v3.27.3/firestore.rules#L505-L524 ; kiểm tra `notifications_repository_impl.dart` và payment order models/UI.

- Phân biệt `matchedByDevice`, `userConfirmed`, `verifiedByProvider` (tên enum thống nhất với code thực tế), không hiển thị "ngân hàng xác minh" khi chỉ đọc notification hoặc khi người dùng đánh dấu thủ công.
- Kiểm tra đơn pending/partial/paid/overpaid/expired/canceled/needsReview, mã thanh toán, số tiền, account/subaccount, bank code, tiền tệ, idempotency và tổng contributions. Chỉ backend ghi trạng thái provider-verified; client workflow thủ công phải có provenance khác.
- Parser: fixture đã ẩn danh theo 18 app hỗ trợ, OTP/personal messages không được ingest; unicode/dấu tiếng Việt, format số, nhiều số tiền trong một message, số dư khác số tiền phát sinh, nội dung quảng cáo, hoàn tiền/phí, ngoại tệ, notification update. Ưu tiên fail-safe `needsReview` thay vì auto-confirm sai.
- Không tạo chuyển tiền thực trong test. VietQR là tạo thông tin thanh toán; không được coi mã QR tự chứng minh đã thanh toán.

Nghiệm thu: hai giao dịch cùng số tiền gần nhau không gộp nhầm; một giao dịch đến nhiều nguồn chỉ có một hiệu ứng ledger; thiếu bằng chứng không đóng order là provider-verified; QR payload hợp lệ trên mẫu giả lập; UI phân biệt mức xác minh.

## 5. XÓA TÀI KHOẢN, SESSION VÀ QUYỀN RIÊNG TƯ

### 5.1. DEL-05/06 — Job xóa tài khoản có thể phục hồi toàn diện

**Nguồn:** https://github.com/danhhoa20005/life-os-superapp/blob/v3.27.3/functions/src/accountDeletion.ts ; https://github.com/danhhoa20005/life-os-superapp/blob/v3.27.3/lib/features/notifications/data/repositories/notifications_repository_impl.dart#L1983-L2055.

Backend đã là nguồn chính và có tombstone, recent auth, lease, sweeper. Cần xác minh các tình huống chạy quá lease 5 phút, client mất kết nối sau khi Auth bị xóa, crash giữa xóa family document và recursiveDelete hoặc giữa remove member và dọn availability. Nếu family query chỉ dựa memberIds, sau crash có thể không tìm lại đối tượng cần cleanup. Kiểm tra cả family permissions không dựa duy nhất vào membership nếu tài khoản đang frozen.

Thiết kế state machine đề xuất:
`REQUESTED → AUTHORIZED → FROZEN → DISCOVERED → PURGING_SHARED_REFERENCES → PURGING_PRIVATE_DATA → VERIFYING → AUTH_REVOKED/DELETED → COMPLETED`

Các trạng thái lỗi: `RETRYABLE`, `BLOCKED_PRECONDITION`, `NEEDS_OPERATOR`, không báo completed nếu còn bước chưa xác minh.

- Xác thực UID và auth_time server-side; app phải reauthenticate + refresh token đúng cách. Dùng deletion request ID, lease renewal/heartbeat, fencing epoch; mọi transition kiểm tra worker/version hiện hành; thao tác dài phải chia nhỏ.
- Trước xóa, lưu danh sách mục tiêu tối thiểu trong job (family ID, action, cursor, bước cleanup) để resume sau khi mất membership/doc cha. Không lưu PII không cần thiết. Chặn join/update concurrent phù hợp khi freeze.
- Dữ liệu gia đình nhiều chủ thể: không xóa toàn bộ lịch sử của người khác; xử lý owner transfer, nghĩa vụ giữ dữ liệu chung, anonymization theo chính sách. Kiểm tra invites, tasks, availability, document references, comments, shared funds và storage assets.
- Chỉ backend thực hiện cloud purge, recursive deletion, Auth revoke/delete; verification bao gồm subtree, server collections, family references, storage, integrations và các loại job. Xác minh lại trước mark completed.
- Client tạo durable local cleanup marker theo UID trước khi yêu cầu; xử lý ở startup kể cả khi Auth đã mất hoặc response không đến. Dọn vault, outbox, cache, alarms, FCM, widgets, native queue, exports tạm và session data mà không ảnh hưởng UID khác. Nếu phải giữ Firestore cache theo SDK, đánh giá cơ chế clearPersistence an toàn và thời điểm thực hiện; không giả định signOut tự xóa cache.
- Không cho phép retry phụ thuộc duy nhất vào việc đăng nhập bằng tài khoản đã xóa. UI hiển thị trạng thái đang xử lý/đã hoàn tất trên máy chủ/dọn thiết bị còn lại; hỗ trợ kênh yêu cầu xóa ngoài app.
- Retention/tombstone TTL phải hợp lý, không xóa job active hoặc orphaned dữ liệu; không để job chứa UID vô thời hạn nếu không có căn cứ.

Acceptance: fault injection sau MỌI bước; timeout và worker trùng sau lease; mất mạng ngay khi Auth xóa; app bị kill; 0/1/nhiều family; owner transfer; concurrent join; nhiều nghìn record; xác minh dữ liệu UID B không bị xóa. Test live Auth emulator, Functions emulator và Rules; mock riêng các lỗi hạ tầng không dễ tái hiện. Diễn tập staging với tài khoản test, không dùng tài khoản thật.

### 5.2. PRIV-02 — Data map và privacy controls

Lập data inventory từng field: nguồn, mục đích, nơi lưu, encryption, thời hạn, ai được đọc, sharing, quyền xóa/xuất, đường truyền, SDK thu thập. Bao gồm financial data, thông báo, microphone/audio/transcript, danh bạ nếu có, vị trí nếu có, lịch Google, family, tài liệu, sức khỏe/legacy, device identifiers, analytics/crash, Gemini context.

- Xin quyền theo thời điểm sử dụng; prominent disclosure trước Android Notification Access/microphone khi cần; decline vẫn cho dùng chức năng không phụ thuộc quyền; revoke dừng ingest và xử lý dữ liệu còn lưu theo lựa chọn phù hợp.
- AI cloud opt-in riêng, tắt mặc định với dữ liệu nhạy cảm; tối thiểu hóa context, mask PII, không gửi raw OTP/tokens/audio khi không cần, kiểm tra network trace bằng dữ liệu test. Không đồng nhất "mask PII" với ẩn danh tuyệt đối.
- Google Calendar: OAuth least scope, token refresh/revoke, phân biệt lịch riêng và busy availability được chia sẻ, không tự mở quyền lịch của thành viên.
- Privacy policy và account deletion web phải truy cập khi logged out, chính xác với hành vi thật, có kênh support hoạt động và kiểm chứng xử lý. Không ghi SLA không có khả năng thực hiện.
- Với dữ liệu nhạy cảm và tài liệu, mặc định riêng tư; thông báo khóa màn hình/ảnh preview/clipboard/export có kiểm soát. Không đưa dữ liệu thật vào telemetry.

Nghiệm thu: mapping SDK → data categories → user disclosure → Data Safety; kiểm tra thực tế permission revoke, traffic khi tắt consent, account deletion web và in-app, export dữ liệu, xóa cache/session; owner xác nhận chính sách và yêu cầu pháp lý hiện hành tại thị trường phát hành. Không tự kết luận tuân thủ pháp luật tuyệt đối.

## 6. OFFLINE, BACKUP, VAULT VÀ MIGRATION DỮ LIỆU

### 6.1. DATA-05 — Restore không phá hủy dữ liệu đang sử dụng

**Nguồn:** https://github.com/danhhoa20005/life-os-superapp/blob/v3.27.3/lib/features/backup/data/datasources/firestore_backup_remote_datasource.dart#L640-L850 ; #L1099-L1165 ; #L1245-L1343.

Phiên bản mới đã hoãn prune đến sau ghi restore, nhưng ghi trực tiếp dữ liệu live, reset số dư trong lúc restore, bỏ qua một số lỗi delete và checkpoint completed trước đối soát cuối. Có thể mất dữ liệu mới từ thiết bị khác hoặc tạo ví/giao dịch mất tham chiếu. Không dựa vào lời thông báo "dữ liệu cũ giữ nguyên" nếu đã ghi đè.

Kiến trúc đề xuất:
1. `RestorePlan`: archive ID, checksum/authentication, owner mapping, schemaVersion, mode, collection selection, counts, conflict policy, expected invariants, estimated cost. Validate archive trên worker/isolate; không write live.
2. Preview rõ thêm/sửa/trùng/bỏ qua/xóa, khoản tiền, ví ảnh hưởng; backup cũ/partial không được coi collection thiếu là yêu cầu xóa sạch. Yêu cầu xác nhận riêng với replace. Không restore credentials, bank verification, server claim hoặc Auth state từ archive người dùng.
3. Tạo rollback snapshot có xác minh, quyền truy cập và TTL. Chọn chiến lược staging theo quy mô: namespace generation/manifest switch nguyên tử với reader version, hoặc durable restore job chia batch và khóa nghiệp vụ có journal rollback. Không hứa Firestore transaction nguyên tử cho hàng nghìn tệp/doc.
4. Stage mapping deterministic, khóa ngoại, enums, money, duplicate IDs, size limits, schema migration; staging không hiển thị như dữ liệu chính. Checkpoint bền vững theo phase/chunk, job ID ổn định xuyên retry; chống import trùng giữa các thiết bị.
5. Control concurrency: snapshot generation/version trước commit, reject hoặc rebase khi có thay đổi; khóa có lease và giới hạn thời gian, phối hợp banking worker/queued intents; không bỏ mất webhook trong lúc restore.
6. Kiểm tra invariants trước commit: tồn tại wallet/target wallet, không xóa immutable verified tx, provenance đúng, expected delta, số dư đối soát, liên kết quỹ/vehicle/document. Giữ dữ liệu ngân hàng đã xác minh; import từ backup người dùng chỉ là dữ liệu không có xác minh độc lập trừ khi đối chiếu server.
7. Commit/activate theo chiến lược, kiểm tra read-after-write và đối soát. Prune lỗi phải ghi nhận, không swallow exception; không xóa ví nếu transaction liên quan chưa xử lý. Không xóa dữ liệu ngoài selection. Chỉ status COMPLETED sau verification thành công; rollback hoặc partial state có thể resume an toàn nếu thất bại.
8. Cleanup staging và snapshot đúng retention; audit report không chứa chi tiết tài chính thật. UI hiển thị tiến trình, resume/retry, cancel chỉ ở phase an toàn, thông báo failure chính xác.

Test: merge/replace/import-as-new; archive v1–v4; checksum sai, mật khẩu sai, archive truncated, file lớn, dữ liệu thiếu hoặc trùng; 1/499/500/501/10000 record; process kill trước/sau mỗi chunk; lỗi Rules thực, offline, disk-full; hai thiết bị cùng restore; webhook đến khi restore; data mới ngoài archive; retry cùng archive không nhân đôi tiền. Verify dữ liệu trước và sau thất bại bằng snapshot/hash và money invariants. Nếu rollback chưa hoàn chỉnh, khóa replace khỏi release scope.

### 6.2. CRYPTO-01 — Dùng thư viện mã hóa đáng tin cậy

**Nguồn:** https://github.com/danhhoa20005/life-os-superapp/blob/v3.27.3/lib/features/backup/domain/services/aes_gcm_256.dart ; `backup_archive_codec.dart`.

AES-256-GCM là cải tiến, nhưng code tự triển khai AES/GCM làm tăng chi phí đảm bảo đúng, side-channel và tương thích. Không có bằng chứng thuật toán hiện tại đã bị phá vỡ.

- Chọn thư viện được duy trì, có test vectors và hỗ trợ Android/Web/iOS theo phạm vi. Đánh giá dependency, license, native backend và khả năng xử lý web. Ưu tiên primitive chuẩn; không tự viết AES, GHASH hoặc KDF mới.
- Giữ version envelope tương thích nếu byte format không đổi; nếu thay đổi format tạo version mới và document migration. Duy trì decode v3/v4 legacy, không âm thầm hạ encryption. Backup mới mặc định encrypted; plaintext chỉ khi thật sự cần, có xác nhận rõ.
- Nonce unique theo key, salt CSPRNG, AEAD tag, authenticated metadata (AAD), KDF cost có giới hạn chống DoS và benchmark thiết bị. Xem xét Argon2id/PBKDF2 phù hợp nền tảng, hướng dẫn hiện hành và compatibility; không áp số vòng lặp cứng không đo.
- Key management: Android Keystore, iOS Keychain nếu hỗ trợ; web phải ghi rõ ephemeral/persistent boundary. Recovery/đổi máy không phụ thuộc khóa không xuất được nếu mục tiêu backup portable; phân biệt vault local và backup passphrase.
- Giới hạn kích thước archive, depth, số lượng record, trường string, base64, compression expansion nếu có, memory usage; xử lý ở isolate/worker; không log mật khẩu/key/cleartext; xóa temporary plaintext theo lifecycle.

Nghiệm thu: NIST test vector, OpenSSL/library interoperability, roundtrip v3/v4, tamper từng trường, wrong key/password, truncation, invalid nonce/tag, random nonce test, large archive, cross-platform; benchmark KDF/crypto latency và memory. Security review độc lập trước production.

### 6.3. DATA-06 — Durable offline outbox

**Nguồn:** https://github.com/danhhoa20005/life-os-superapp/blob/v3.27.3/lib/core/offline/offline_outbox_service.dart.

Serialization và quarantine JSON đã giảm race; chưa chứng minh độ bền process-kill, nhiều isolate, disk-full. Nghiên cứu SQLite/Drift với database phân lập UID, phù hợp nền tảng và migration. Không chuyển toàn app database một lần nếu không cần.

- Mỗi row: operationId unique, UID, type, version, payload tối thiểu, createdAt, state, attempts, nextRetryAt, lease, errorCode, dependencies. Mã hóa payload nhạy cảm theo threat model; SQLite mặc định không mã hóa toàn bộ DB.
- Transaction enqueue + optimistic local projection; chỉ báo "đã lưu trên thiết bị" sau local durable commit. Trạng thái `PENDING / IN_FLIGHT / ACKED / CONFLICT / DEAD_LETTER`; server idempotency là bắt buộc. Lease expired được recover, retry backoff/jitter, giới hạn batch.
- Session generation/cancellation: không dùng UID mới để flush queue UID cũ; không ghi state cũ vào UI mới. Người dùng được biết pending records trước sign-out; xóa tài khoản khác sign-out thông thường. Dedupe operation; replay không gây ghi tiền hai lần.
- Migration từ JSON: read/validate/quarantine, import transaction, count/hash verify, marker; giữ dữ liệu cũ tới khi xác minh; idempotent rerun. Lỗi không được biến thành queue rỗng mà không cảnh báo.
- Conflict strategy theo nghiệp vụ: last-write-wins chỉ dữ liệu ít rủi ro; sổ tiền cần idempotency/version/merge có kiểm soát; calendar dùng ETag; family quyền quyết định server. Không áp một conflict policy cho mọi feature.

Acceptance: 100/1000 concurrent enqueue + flush, process kill sau ACK nhưng trước local update, network timeout sau server commit, isolate concurrency, logout/relogin, migration hỏng, corrupted payload, retry, dead letter và manual recovery. Không mất intent đã báo lưu, không ghi trùng hiệu ứng ledger.

### 6.4. VAULT-01..04 — Kho tài liệu

- Kiểm tra physical path theo attachmentId; legacy attachment dùng chung cần migration hoặc reference-count cleanup. Không xóa file còn tham chiếu.
- Metadata cloud tách file local: khi file không có trên thiết bị mới phải hiển thị trạng thái thật, không giả như đã đồng bộ. Nếu phát triển cloud encrypted attachments, thiết kế encryption/access/retention riêng trước khi triển khai.
- Atomic write/temp/rename + index transaction hoặc DB; cleanup job bền vững, retry; verify checksum/AEAD, không cho path traversal/symlink vượt UID. File MIME/size và open-with an toàn; preview cache nhạy cảm được dọn.
- Attachment replacement: upload/verify, update reference, cleanup file cũ; cloud write fail không mất file chính. Kiểm tra file corrupt, lost key, reinstall, storage full, account deletion, family member leave.
- Native secure vault fail-closed khi plugin/key lỗi; không âm thầm fallback RAM trong release Android. Test Android Keystore thật và lifecycle; iOS/web chưa có persistence phải ghi rõ hoặc tắt tính năng tương ứng.

## 7. AI LOCAL, MICROPHONE VÀ HIỂU TIẾNG VIỆT

### 7.1. AI-02 — ASR thật, không còn placeholder trong tính năng quảng bá

Bốn asset 16 KB của Vosk, Sherpa Whisper, Silero VAD, Zipformer ở v3.27.3 không phải bộ trọng số đầy đủ. Agent đã đặt `runtimeUnavailable`, đây là honest disable chứ chưa hoàn thiện ASR. FastText NLP là bài toán khác với speech recognition.

Nguồn: https://github.com/danhhoa20005/life-os-superapp/blob/v3.27.3/docs/audit/v3.27.2/AI_RUNTIME_VERIFICATION.md.

Chọn một engine thực tế cho MVP (ví dụ Sherpa-ONNX hoặc Vosk). Trước quyết định, khảo sát upstream hiện hành, model tiếng Việt, streaming/non-streaming, license code/model/dataset, Android ABI, 16 KB page support, Flutter/Kotlin/C++ bridge, RAM, APK size. Không tải model từ nguồn không rõ, không khẳng định giấy phép chỉ dựa tên repo. Lưu manifest version, checksum, source URL, model license, expected file layout, runtime compatibility, signed manifest nếu tải động. Có feature flag và remove model an toàn; không cài executable ngoài quy trình cập nhật được phép.

Pipeline đề xuất:

```
Permission & Voice Session Coordinator
  -> AudioRecord / PCM mono, sample rate theo engine
  -> Real VAD / segmentation / audio preprocessing
  -> ASR engine local (partial + final transcript)
  -> Vietnamese text normalization
  -> Intent classifier + entity extractor
  -> Deterministic finance/calendar validation
  -> Draft / clarification / correction
  -> Explicit confirmation for consequential actions
  -> Idempotent executor + undo/adjustment
```

- Tách `strictOffline`, OS on-device (phụ thuộc pack), optional cloud (explicit consent). Strict offline tuyệt đối không fallback online. Nếu không có runtime, hiển thị lý do và nhập tay; không bắt user tải placeholder.
- Session state: idle, requestingPermission, listening, processing, draft, error, canceled; sessionId/generation cho callback; start/stop/cancel idempotent; không double-start, không callback ghi đè sau cancel.
- Audio lifecycle: quyền mic, audio focus, cuộc gọi, Bluetooth, headset rút ra, ứng dụng khác chiếm mic, screen lock, background, interruption, app kill, timeout, locale và thiết bị không hỗ trợ. Không giữ mic khi UI đã đóng, không thu background không cần thiết.
- Model runtime: load lazy, warmup có đo, tránh block UI, release memory, progress download, resume/checksum, quota storage, version rollback model. Thử trên ARM64 và ABI hỗ trợ. Không dùng checksum để thay bằng chứng inference.
- AI action: chỉ JSON/schema output có type, confidence và provenance; không cho model tự gọi thao tác tùy ý; deterministic validation số tiền/ví/danh mục/thời gian/quyền. Có correction, clarification, preview và undo; không giả lập xác minh ngân hàng.

### 7.2. NLP tiếng Việt và bộ dữ liệu

- Dùng FastText hiện tại làm baseline, đánh giá training/test leakage, trùng paraphrase, class imbalance, OOD, split theo người nói/nhóm câu/source. Không train bằng dữ liệu cá nhân thật nếu chưa có quyền; dùng dữ liệu tổng hợp/đã ẩn danh có license.
- Bổ sung bộ test audio độc lập, giọng Bắc/Trung/Nam, nam/nữ và nhiều độ tuổi phù hợp, tiếng ồn, accent, tốc độ nói. Đánh giá ASR riêng WER/CER; NLP riêng intent/entity; end-to-end riêng amount exact match, date, wallet, action, correction. Không dùng Accuracy văn bản làm WER audio.
- Normalizer: k/nghìn/ngàn/củ/triệu/rưỡi/xị (ngữ cảnh mơ hồ phải hỏi), VND/ngoại tệ, số lẻ, dấu phân cách, phủ định, sửa câu, ngày tương đối theo timezone, từ đồng âm, tên ví/người tương tự, nhiều ý định. Calendar lunar nếu có phải xác định phạm vi hỗ trợ rõ.
- Không suy đoán ví hoặc loại giao dịch khi thiếu dữ liệu quan trọng; giữ bản nháp. Chi phí dự kiến và nhắc lịch khác giao dịch đã thanh toán. Chuyển ví nội bộ không phải thu/chi.

| Câu kiểm thử | Kết quả mong muốn |
|---|---|
| Trưa nay ăn cơm 45 nghìn | Draft chi 45.000 VND |
| Mẹ gửi hai triệu | Draft thu 2.000.000 VND |
| Chuyển 500k từ tiền mặt sang ngân hàng | Transfer, không tăng thu/chi tổng |
| Mai đóng điện 350k | Lịch nhắc, chưa ghi khoản chi |
| Không phải 500k, chỉ 50k | Sửa draft thành 50.000 VND |
| Ăn sáng 30k, trưa 50k, tối xăng 70k | 3 draft riêng, xác nhận tổng |
| Ăn 600k chia đều ba người | 200.000 mỗi phần, không ghi trùng ledger |
| Mua 300k, được hoàn 50k | Chi và refund/adjustment đúng nghiệp vụ |
| Hôm qua đổ xăng, không nhớ hết bao nhiêu | Hỏi số tiền, không tự ghi |

Mục tiêu nghiệm thu đề xuất sau khi đo baseline: amount exact match ≥ 98% trên câu rõ ràng trong bộ test độc lập, intent macro-F1 ≥ 95% cho tập intent trong scope; WER/CER báo cáo theo nhóm giọng/tiếng ồn, không đặt mục tiêu giả khi chưa đo; 100% trường hợp mơ hồ nguy hiểm trong regression không tự commit; 0 cloud request khi strict offline. Chỉ coi đây là target, không phải kết quả đã đạt. Chốt threshold theo dữ liệu và thiết bị thực.

## 8. KIỂM THỬ NGHIỆP VỤ TOÀN BỘ MODULE

Lập feature inventory từ workspace, route, BLoC, use case, repository, data sources, schema, permissions và test. Bảng này là phạm vi tối thiểu; mở rộng các feature khác nếu có trong bản hiện tại. Mỗi flow phải có happy path, empty/loading/error, offline/retry, permission denied, account switch, concurrent operation, migration, accessibility và test bảo mật phù hợp.

| Module | Kịch bản trọng tâm | Bằng chứng nghiệm thu |
|---|---|---|
| Auth/onboarding | Đăng ký, email/password, Google linking, reset, logout, token expiry, account disabled, reauth, A→B→A | Widget + integration + emulator Auth |
| Dashboard | Số dư đúng, hôm nay, dữ liệu rỗng, stale cache, loading/error, pull refresh, dark mode | Golden + end-to-end projection |
| Ví/thu chi | CRUD hợp lệ, transfer/refund/reversal, trùng, tiền âm/zero/overflow, phân loại, thời điểm | Property + ledger integration |
| Ngân sách | Chuyển tháng, recurring, vượt hạn, hoàn tiền, transfer không tính chi, timezone | Domain + timezone test |
| Quỹ cá nhân | Đóng/rút, đóng góp trùng, thiếu số dư, audit, xóa/archived fund | Atomicity + Rules test |
| Gia đình | Tạo/mời/join, role, owner transfer, leave, đồng bộ, quyền riêng tư | Rules matrix + two-account E2E |
| Quỹ chung/chia tiền | Chia lẻ, nhiều người trả, nhiều lần góp, partial settlement, dispute, member leave | Tổng phần chia bằng tổng tiền; không ghi trùng |
| Banking/SePay/VietQR | 18 app nếu còn được hỗ trợ, grant/revoke, webhook, duplicate, backfill, payment order, FCM | Emulator + provider staging + device |
| Calendar | OAuth, sync hai chiều, ETag, update/delete, recurring, all-day, timezone/DST, nhiều trang, 404/410 | Provider fake contract + staging |
| Tasks | Assign, role, deadline, recurrence, completion, concurrent updates, người nhận rời nhóm | Widget + integration |
| Báo thức/nhắc việc | Exact alarm permission, fallback, reboot, Doze, timezone, app kill, OEM, UID isolation | Thiết bị thật và Android instrumentation |
| Xe máy | Km tăng/giảm, đổi xe, lịch bảo dưỡng, nhiên liệu, chi phí, nguồn dữ liệu xe | Domain + UI; không khẳng định lịch nhà sản xuất nếu chưa kiểm chứng |
| Hóa đơn/subscriptions/warranty | Đến hạn, thanh toán một phần, trùng recurring job, hủy, thay đổi giá | Time simulation + integration |
| Vault/attachments | Upload/open/replace/delete, file lỗi, path, key loss, đổi thiết bị, role | Native + disk fault + security |
| Backup/import/export | Merge/replace, rollback, legacy, archive lớn, user consent | Fault injection + emulator |
| Grocery/meal/home utilities | Duplicate, đơn vị, list sync, lịch, xóa, conflict | Domain + widget |
| Habits/wellness/notes/legacy health | Streak timezone, privacy, delete/export, schema cũ, không chia sẻ ngoài ý muốn | Privacy + migration |
| AI/voice | Mic, strict offline, NLP, draft, correction, action validation | Audio benchmark + device |
| Settings/localization | VI/EN, font scale, theme, haptic, notification/privacy toggles, quyền, language fallback | Widget/golden + device |
| App update | GitHub flavor kiểm signature/cert/version/hash, interrupted download, downgrade; Play flavor không tự cài APK | APK analysis + upgrade path |
| Web/iOS/desktop nếu công bố | Layout, auth, platform capability, vault/push/voice limitations, unsupported paths | Platform-specific smoke/integration |

### 8.1. Google Calendar chi tiết

Đọc contract Google Calendar API và OAuth hiện hành. SyncToken/incremental sync, pagination, token invalidation/full resync, ETag/conflict, recurring event exceptions, all-day timezone, deletion/tombstone, cancel/partial failure, account revoke. Phân biệt source of truth theo calendar owner. Chỉ publish free/busy tối thiểu nếu gia đình được phép, không tự hiển thị tên hoặc nội dung lịch riêng. Xóa local và remote phải có trạng thái pending/reconcile, không báo thành công toàn bộ khi một bên lỗi. Test 501+ events, token hết hạn, 404/410, sửa ở Google và app đồng thời, DST dù VN không có DST.

### 8.2. Báo thức và Android lifecycle

Không coi scheduled là delivered. Kiểm tra quyền exact alarms theo loại app/phiên bản OS hiện hành, fallback inexact có thông báo, boot receiver, timezone/time change, Doze, battery optimization, notification permission, user force-stop và OEM behavior. Không xin quyền rộng khi tính năng không dùng. A→B→A nhanh, same alarm IDs, logout offline, reboot và pending cleanup không hiển thị nhắc việc UID cũ. Test trên thiết bị Pixel/AOSP và ít nhất một OEM có battery policy nghiêm ngặt nếu khả thi.

## 9. UI/UX, ACCESSIBILITY VÀ HIỆU NĂNG

### 9.1. Nguyên tắc thiết kế

Không làm lại màu sắc toàn bộ tùy tiện. Kiểm kê design system hiện có, giữ nhận diện Life OS, chuẩn hóa Material/Flutter component, token màu, typography, spacing, radius, icon, elevation, haptic và animation. Thiết kế mobile-first, tối ưu cho thao tác một tay. Ưu tiên các luồng người dùng thực thay vì thêm màn hình trưng bày.

- Home = hôm nay + tài chính tóm tắt + thao tác nhanh + việc đến hạn. Navigation nhóm theo mục đích, không để 18+ module cùng cấp. Shortcut tùy chỉnh; đo khả năng tìm chức năng.
- Finance: tổng số dư có timestamp và trạng thái verified/estimated/pending; thu/chi, lọc và tìm kiếm; thao tác phổ biến 2–3 bước nếu khả thi; hide balance; cảnh báo trùng; adjustment/undo đúng nghiệp vụ.
- Voice: mic state rõ, transcript live, trạng thái offline/online thực tế, sửa draft, xác nhận; không tự bật quyền/cloud khi mở màn.
- Calendar/tasks: ngày/tuần/tháng, lịch riêng và được chia sẻ phân biệt, overdue, recurring, thao tác tạo nhanh, conflict resolution.
- Backup/bank sync: progress có phase dễ hiểu, incomplete/retry rõ, không đưa watermark hay stacktrace thô ra UI. Khi thất bại giữ input, hỗ trợ recovery.
- Permission onboarding theo nhu cầu, giải thích trước khi mở Settings hệ thống, từ chối không khóa app toàn bộ. Accessibility: semantic labels, TalkBack, text scaling 200%, contrast, touch target tối thiểu phù hợp platform (ưu tiên 48 dp), focus traversal, keyboard/web, dark mode, reduced motion. Không truyền trạng thái chỉ bằng màu.
- Animation: dùng transition có mục đích (feedback, state, navigation), tránh animate toàn layout tốn frame; không chạy timer/animation khi màn không thấy; Reduce Motion. Không copy animation quá nặng chỉ vì đẹp.

Nghiệm thu UX: lập screenshot inventory mỗi route (light/dark, empty/loading/error/data, small/large screen, VI/EN, font 1.0/1.3/2.0), golden test có review; 5–8 người thử beta nếu có, nhiệm vụ tạo thu/chi, xem số dư, tạo lịch, tìm cài đặt quyền, restore preview, mic draft. Đo task success/time/errors; không coi UI mock đẹp là bằng chứng runtime.

### 9.2. Performance budget (mục tiêu đề xuất, chưa đo)

| Hạng mục | Mục tiêu / cách đo |
|---|---|
| Cold startup | P50 ≤ 2.5s trên thiết bị tầm trung đã định danh; P95 báo cáo riêng; profile/release build |
| Hot startup/navigation | Phản hồi sớm, không block main isolate; đo P50/P95 |
| Frame rendering | 60 Hz ~16.7 ms/frame; 120 Hz ~8.3 ms nếu hỗ trợ; đo jank bằng DevTools/Perfetto, không cam kết mọi thiết bị |
| Danh sách giao dịch | 10k+ record với pagination/virtualization, không tải toàn bộ listener |
| Backup/restore | Parse/crypto ngoài UI thread, progress/cancel an toàn, memory budget theo archive size |
| Voice | Đo time-to-first-partial, final latency, RTF, RAM peak, thermal 10–30 phút |
| Firestore | Theo dõi reads/writes/listeners theo flow và ngày; cache 100 MB đã đặt, xác minh thực tế |
| Pin | Idle, 30 phút voice, background sync, alarm; không giữ wakelock/mic không cần thiết |
| APK/AAB | ABI split/AAB delivery, asset inventory, loại placeholder/dead asset khi an toàn; đo download/install size |
| Memory | Không tăng vô hạn sau 20–50 vòng mở/đóng route, switch account, mic session |

Đo baseline trước tối ưu và sau mỗi thay đổi trên cùng thiết bị/dữ liệu/conditions. Chốt budget với owner; nếu vượt, ghi trace, root cause, trade-off. Dùng Flutter DevTools profile, Android Studio Profiler, Perfetto, Firebase Performance/Crashlytics nếu phù hợp consent/privacy. Không thêm SDK chỉ để tạo báo cáo khi chưa đánh giá quyền riêng tư và chi phí.

## 10. KIẾN TRÚC VÀ CHẤT LƯỢNG MÃ NGUỒN

### 10.1. Boundary đề xuất

```
Presentation (Flutter UI, BLoC, route, design system)
  -> Application (use cases, coordinator, validation, session)
  -> Domain (entities, money, invariants, repository contracts)
  <- Data (repositories, DTO mappers, local/remote data sources)
       -> Sync/Outbox/Conflict resolution
       -> Firebase/Functions/Provider APIs
       -> Native bridges (mic, ASR, vault, alarm, notification)
```

Domain không phụ thuộc Flutter widget, Firebase, MethodChannel. Data layer chuyển lỗi thành typed failure, không trả success giả. BLoC không trực tiếp gọi Firestore. Dùng DI lifecycle đúng phạm vi session; listener/subscription/timer/controller được dispose. Không chuyển tất cả service thành singleton khi state gắn UID.

### 10.2. Thành phần chuẩn hóa dùng chung

Money/Clock/Timezone, IdempotencyKey, SessionGeneration, OperationCoordinator, PermissionCoordinator, ErrorMapper, Redaction, RetryPolicy, LedgerIntegrity, FeatureFlags, AuditEvents, Telemetry, SchemaVersion/Migration, Result/Failure. Kiểm tra file lớn nhiều trách nhiệm (notifications repo, banking engine, backup data source) và tách theo domain boundary với regression test trước; tránh refactor rộng trong hotfix P0 nếu không cần. Giảm duplicated parser, enum drift giữa Dart/TypeScript/Kotlin/Rules; dùng schema contract và fixtures thống nhất, không bắt Rules phụ thuộc runtime generator không kiểm soát.

### 10.3. Static audit checklist

Tìm và review có ngữ cảnh: `catch (_)`, unawaited futures, async race, stale session, force unwrap, `dynamic`, unbounded queries, hardcoded secret, raw log, TODO/placeholder/mock production, insecure fallback, unguarded native bridge, timeout thiếu, local storage nhạy cảm, transaction write trước read, loop batch quá lớn, listener không dispose, integer conversion, date parsing, API response thiếu validation. Không thay tất cả `catch`/`unawaited` cơ học; phân loại lỗi thật và thiết kế hợp lệ.

## 11. CHIẾN LƯỢC KIỂM THỬ VÀ CI/CD

### 11.1. Các tầng kiểm thử bắt buộc

1. Unit/property: money, parser, NLP, invariants, state machines, KDF/AEAD adapter, retry, dates, migration mapping.
2. BLoC/widget/golden: trạng thái màn hình, permissions, UX, accessibility. Golden thay đổi phải review ảnh, không auto-accept snapshot.
3. Firestore Rules emulator: CRUD/auth/roles/tombstone/schema/immutable fields bằng client SDK/REST, không chỉ Admin SDK. Tạo ma trận collection × actor × operation × expected status.
4. Backend integration: Functions + Auth + Firestore emulators cùng lúc, webhook sandbox, Scheduler invoked controlled test, FCM fake transport có fault injection. Test thật provider/staging tách riêng.
5. App E2E: Flutter integration_test/Patrol/Maestro theo nhu cầu; app thật kết nối Auth/Firestore/Functions emulator cùng project/region. Kiểm thử đăng nhập, ledger, backup, deletion, family, bank sync; không dùng stub thay Cloud Functions và tuyên bố E2E.
6. Native/instrumentation: Kotlin JVM, Android instrumented tests, Keystore, notification, alarm, mic, foreground/background/kill, app upgrade, 16 KB page. Test thiết bị vật lý và Android emulator đúng API/ABI.
7. Security supply chain: dependency/SAST/secret, APK/AAB static scan, permission merged manifests, certificate/provenance, dynamic network test bằng tài khoản tổng hợp.
8. Load/soak/recovery: dataset lớn, latency, 429, downtime, restart, retry, dead-letter, scheduler crash, multiple devices, quota/cost; tối thiểu một đợt soak staging có số liệu, đề xuất 24h nếu đủ điều kiện.

### 11.2. Ma trận thiết bị / môi trường

| Trục | Phạm vi tối thiểu đề xuất |
|---|---|
| Android OS | minSdk thực tế, Android 13/14/15/16 hoặc API hiện hành theo support matrix; không tuyên bố support OS chưa thử |
| ABI/page size | ARM64 vật lý; emulator x86_64 nếu hỗ trợ; môi trường page size 16 KB cho native libraries |
| Thiết bị | Máy RAM 3–4 GB, máy tầm trung, máy cao cấp; OEM Doze; tablet nếu công bố |
| Mạng | Wi-Fi, mobile, offline, airplane, mất mạng giữa commit, slow, timeout, 429/5xx |
| Tài khoản | Guest nếu có, 1 UID, 2 UID cùng máy, 2–3 máy cùng UID, family roles, tài khoản frozen/deleted |
| Dữ liệu | Empty, typical, 10k+ transactions, >500 calendar events, >1k backfill, large docs, archive legacy |
| Locale/time | vi-VN, en-US, timezone VN và DST, đổi timezone, cuối tháng/năm, leap day |
| Build | Debug (test), profile (perf), signed release GitHub và Play AAB; web/iOS nếu trong scope |

Dùng fixture tổng hợp; reset emulator có kiểm soát. Không dùng tài khoản ngân hàng thật cho fuzz/load. Quota staging có giới hạn, không phát sinh chi phí ngoài phê duyệt.

### 11.3. Lệnh chạy baseline (tham khảo, xác minh toolchain và script trước)

```bash
git status --short
git rev-parse HEAD
git log -1 --oneline
flutter --version
flutter doctor -v
flutter pub get
dart format --output=none --set-exit-if-changed lib test
flutter analyze --fatal-infos --fatal-warnings --no-pub
flutter test --coverage --no-pub
npm --prefix functions ci
npm --prefix functions run lint
npm --prefix functions run build
```

Đọc `.github/workflows/ci.yml` để chạy đúng phiên bản pinned, test commands, môi trường và flavors. Ví dụ suite đã xuất hiện trong audit v3.27.3:

```bash
firebase emulators:exec --only auth,firestore --project demo-life-os \
  'node --test --test-concurrency=1 firebase/rules_tests/run_emulator_rules_tests.mjs functions/lib/test/realtime_banking.test.js functions/lib/test/family_invites.test.js functions/lib/test/account_deletion.test.js functions/lib/test/firestore_emulator.test.js'
```

Bổ sung suite `--only auth,firestore,functions` và Flutter integration runner kết nối đúng host/ports/project. Trên Android emulator có thể cần địa chỉ host bridge theo môi trường (thường 10.0.2.2), tuyệt đối không dùng production fallback. Mọi test cần xác minh `projectId` bắt đầu từ demo/test hoặc allowlist staging trước khi mutation. Lệnh runner chính xác viết vào script CI sau khi cấu hình integration target.

```bash
flutter build web --release
flutter build apk --debug --flavor github
flutter build appbundle --debug --flavor play
# Run from android/ (Windows: gradlew.bat)
./gradlew :app:testPlayDebugUnitTest :app:testGithubDebugUnitTest
```

Kiểm tra entrypoint/flavor options trong CI; không coi ví dụ trên là lệnh đã chạy trong tài liệu này. Thêm coverage report theo module và critical branch; ưu tiên invariants hơn coverage % hình thức. Đề xuất gate ≥ 80% branch/line ở domain/security critical mới nếu tooling đo được, điều chỉnh với baseline; không giảm coverage hoặc test để qua gate.

### 11.4. Security scanners và artifact verification

Cài công cụ từ nguồn tin cậy, pin phiên bản, ghi ngày advisory DB. Scan môi trường được phép; tránh gửi APK/private source lên SaaS chưa được duyệt. Toolchain tối thiểu:

| Công cụ | Mục đích | Output cần lưu |
|---|---|---|
| Gitleaks | Secret trong tree/history | Redacted findings, commit, remediation |
| OSV-Scanner, npm audit, Dependabot | CVE dependency Dart/Node/Gradle/native | Lockfile/SBOM, advisory, applicability |
| Semgrep hoặc SAST phù hợp | Source/insecure patterns | Finding, source line, triage |
| MobSF local, JADX, Android SDK tools | APK manifest/permissions/native/embedded data | Redacted scan report + manually reviewed findings |
| apksigner, bundletool, zipalign, ELF tools | Signature, AAB validation, alignment, ABI | Certificate fingerprints, artifact hash, output logs |
| Network inspection staging | Privacy/consent/TLS, strict offline | Synthetic traffic trace đã redacted |

Ví dụ lệnh (điều chỉnh theo phiên bản tool và SDK; các path là placeholder):

```bash
sha256sum path/to/life-os.apk
apksigner verify --verbose --print-certs path/to/life-os.apk
bundletool validate --bundle=path/to/app-play-release.aab
zipalign -c -P 16 -v 4 path/to/life-os.apk
npm --prefix functions audit
```

Kiểm tra cả ELF LOAD alignment của mọi `.so` trong artifact và APK sinh từ AAB, không chỉ zipalign. Dùng hướng dẫn Android chính thức phù hợp bản build tools hiện tại. So sánh SHA-256 APK release tag với metadata (ở mục 1), certificate lineage với khóa production đã được owner xác minh; khác fingerprint phải dừng release, không tự tạo key mới. Kiểm tra versionCode/versionName, targetSdk, minSdk, merged manifest, debuggable, exported components, permissions và OTA endpoints.

## 12. MIG-01 — MIGRATION, FIREBASE STAGING VÀ TRIỂN KHAI AN TOÀN

### 12.1. Nguyên tắc compatibility

APK mới không deploy Cloud Functions/Firestore Rules/indexes. Nếu rules mới chạy cùng client cũ có thể từ chối thao tác hợp lệ; nếu app mới chạy backend cũ có thể thiếu field/response. Lập compatibility matrix và migration plan trước deploy. Không chỉ dựa vào version app; backend kiểm schema/capability và quyền thật. Tách server version, schema version, min supported client version, feature flags.

| Trường hợp | Kiểm thử |
|---|---|
| Client v3.27.1/2/3 + backend hiện tại | Baseline behavior, schema legacy |
| Client cũ + backend/rules mới | Không mất dữ liệu, lỗi có hướng dẫn nếu chức năng không còn hỗ trợ |
| Client mới + backend/rules cũ | Capability check, fail-closed và không ghi sai ledger |
| Client mới + backend/rules mới | Toàn bộ regression/E2E |
| Dữ liệu đã migrate + client cũ | Không downgrade schema/ghi đè field protected |
| Rollback app/backend sau migration | Không mở lại lỗ hổng, dữ liệu đọc được hoặc có forward-fix |

### 12.2. Quy trình staging

1. Inventory Firebase projects, billing, region, service accounts, quotas, current deployment versions, secrets references, indexes, scheduled jobs, Hosting, App Check. Chỉ đọc nếu được cấp quyền. Không in credential ra log.
2. Tạo hoặc chọn staging riêng (được owner phê duyệt), project alias rõ ràng, synthetic data, OAuth credentials/callback phù hợp staging, SePay sandbox nếu có. CI phải chống nhầm project bằng allowlist và explicit project flags.
3. Export/backup dữ liệu test và diễn tập restore; lập kế hoạch migration dry-run, count/hash, duplicate/invalid field, schemaVersion, before/after sample đã ẩn danh. Nếu cần production backup/export có thể tốn phí, chỉ tiến hành sau phê duyệt.
4. Triển khai additive indexes trước, đợi ready; backend tương thích hai schema/client; migrations additive/dry-run rồi execute ở staging; Rules tightening theo compatibility; Hosting policies sau review. Thứ tự cuối cùng phụ thuộc dependency thực tế, không chạy máy móc nếu Rules mới cần Functions mới hoặc ngược lại.
5. Chạy smoke, integration, staging E2E với signed test artifact; kiểm tra job scheduler, FCM, Auth, account deletion, bank reconciliation, backup restore, app versions cũ/mới. Rollout App Check monitor → enforce sau khi attestation hoạt động; GitHub flavor và Play flavor có thể cần phương án khác, không dùng debug token ở production.
6. Soak staging, đo error rate, backlog, duplicate/ledger drift, permission-denied, latency, cost; kiểm tra alert đi tới owner. Ghi deployment manifest chứa git SHA, versions, indexes state, rules hash, Functions revision, test run IDs.
7. Chuẩn bị rollback/forward-fix, stop switch cho các tính năng rủi ro. Đừng rollback Rules sang phiên bản có lỗ hổng đã biết. Nếu migration không đảo được, yêu cầu snapshot và forward-only recovery đã diễn tập.

Lệnh minh họa chỉ dùng khi project staging được xác nhận và có quyền triển khai:

```bash
firebase projects:list
firebase deploy --only firestore:indexes --project STAGING_PROJECT_ID
firebase deploy --only functions --project STAGING_PROJECT_ID
firebase deploy --only firestore:rules --project STAGING_PROJECT_ID
firebase deploy --only hosting --project STAGING_PROJECT_ID
```

`STAGING_PROJECT_ID` là placeholder, không phải ID thật. Không chạy chuỗi trên với production, không deploy rules chung nếu chưa kiểm compatibility. Kiểm tra IAM, Blaze/Scheduler/Functions costs và quota trước khi bật dịch vụ; không tự nâng cấp thanh toán. Nếu không có staging hoặc quyền, chạy emulator đầy đủ và ghi `BLOCKED_STAGING`.

### 12.3. Production rollout (chỉ sau phê duyệt)

- Review checklist, snapshot/backup, maintenance window nếu cần, monitoring owner, rollback plan, release notes, customer communication và support.
- Deploy từng thành phần có version/provenance, verify health, canary/feature flag theo scope; không deploy đồng loạt nếu dependency chưa sẵn sàng. Giữ backward compatibility cho client cũ.
- Release internal testing/closed testing theo yêu cầu Play Console áp dụng cho tài khoản; không tự submit public. Theo dõi crash/ANR, ledger mismatch, queue, permissions, support tickets. Mọi rollout dừng nếu chạm tiêu chí sự cố nghiêm trọng.

## 13. REL-01 — APK/AAB VÀ GOOGLE PLAY

CI `45941928005` của tag v3.27.3 đã thất bại tại release signing gate. Sửa infrastructure, không sửa gate thành bỏ qua khi thiếu secret. Cấu hình signing secrets được workflow yêu cầu (tên có thể thay đổi theo CI hiện tại): `LIFEOS_RELEASE_KEYSTORE_BASE64`, `LIFEOS_RELEASE_STORE_PASSWORD`, `LIFEOS_RELEASE_KEY_ALIAS`, `LIFEOS_RELEASE_KEY_PASSWORD`, `LIFEOS_GITHUB_RELEASE_CERT_SHA256`. Giá trị thực phải do owner cung cấp qua secret manager/GitHub Actions Settings, không dán vào chat/file/source. Kiểm tra khác biệt upload key và Play App Signing key; không thay app signing lineage tùy tiện.

### 13.1. Release gates kỹ thuật

- Protected branch, required checks, pinned dependencies/toolchain, immutable tag, build from exact SHA, trusted runner, artifact hash/signature/metadata, SBOM nếu khả thi, provenance/attestation theo CI. Signed APK và Play AAB từ cùng commit, flavor policy độc lập, versionCode tăng đúng quy trình.
- GitHub flavor: update HTTPS, host allowlist, signature/cert pin theo lineage của app update, checksum/provenance, không downgrade, xử lý interrupted download và người dùng xác nhận; không tự cài background. Play flavor không dùng self-update APK ngoài Play nếu trái quy định; kiểm tra manifest merge, không chỉ source manifest.
- Test upgrade signed release từ v3.27.1/2/3 với dữ liệu tổng hợp thực tế, schema migration và Keystore; không chỉ fresh install. Test split ABI, Android 16 KB page runtime, dynamic features/model downloads, R8/native libraries, signed AAB qua Play Internal Testing nếu được phép.
- Không công bố AAB "sạch quyền cấm" chỉ vì release note. Kiểm permission inventory và Data Safety dựa trên artifact cuối cùng và traffic thực tế.

### 13.2. Compliance checklist (cần xác minh chính sách mới nhất khi thực thi)

Đối chiếu Google Play Console, chính sách Developer Program, target API, 16 KB support, tài khoản developer và yêu cầu testing áp dụng tại ngày nộp. Không dùng quy định cũ thay cho chính sách hiện hành. Các link tham khảo chính thức:
- https://support.google.com/googleplay/android-developer/ — chính sách, target API, Data Safety, account deletion, testing và financial features.
- https://developer.android.com/guide/practices/page-sizes — native 16 KB support.
- https://developer.android.com/google/play/integrity — Play Integrity.
- https://firebase.google.com/docs/app-check — App Check.
- https://mas.owasp.org/ — MASVS/MASTG.

| Hạng mục | Bằng chứng cần có |
|---|---|
| Target API/minSdk/16 KB | AAB manifest, all native ELF alignment, test runtime |
| Quyền nhạy cảm | Merged manifest theo flavor, justification, prominent disclosure, permission-denied flows |
| Notification access/mic/alarm | Consent screenshots, revoke handling, no SMS/Call Log access không phù hợp |
| Data Safety | Field/SDK mapping với xử lý thật, sharing, encryption, deletion |
| Financial Features | Khai đúng phạm vi quản lý tài chính/VietQR/SePay; không quảng bá như ngân hàng nếu không có thẩm quyền |
| Privacy policy | Public URL, nội dung đúng thực tế, contact/retention, privacy options |
| Account deletion | In-app + ngoài app, test thực tế, xử lý shared data, SLA có căn cứ |
| AI/health nếu liên quan | Disclosures và chính sách áp dụng, không misleading, không đưa chẩn đoán y tế nếu ngoài phạm vi |
| Reviewer access | Tài khoản test an toàn, hướng dẫn flow không dùng dữ liệu thật, không yêu cầu quyền không cần |
| Store listing | Screenshots thật, mô tả đúng tính năng, no fake offline ASR claims, nội dung/age rating phù hợp |
| Release/Test tracks | Owner approval, internal/closed testing requirements, signed bundle, review artifacts |

## 14. VẬN HÀNH, OBSERVABILITY, CHI PHÍ VÀ SỰ CỐ

- CorrelationId, operationId, jobId không chứa PII. Structured logs: stage, result, errorCode, latency, counts; không raw tokens, số tài khoản, OTP, audio, nội dung giao dịch. Redaction test và retention.
- Metrics: Functions errors/latency, Firestore usage, Auth failures, webhook oldest age, inbox/outbox backlog, dead-letter counts, retries, FCM token failures, reconciliation incomplete, deletion job stuck, restore failures, ledger drift, crash-free sessions/ANR, app startup và AI latency. Phân biệt client errors với server errors.
- Alerting: P0 khi xác nhận sai số dư nghiêm trọng, mất dữ liệu, quyền truy cập trái phép, private notification leakage, release signature mismatch; P1 khi backlog/SLA quá ngưỡng đã chốt, lỗi đồng bộ tăng. Tạo runbook và owner escalation, không gửi thông tin nhạy cảm trong cảnh báo.
- Chi phí: ước tính read/write/delete, index/storage, Functions invocation/time, Scheduler, logs, backups, FCM, AI cloud, bandwidth/model hosting. Ước lượng theo 100/1k/10k người dùng và usage assumptions, kiểm tra giá chính thức tại thời điểm tính. Budget alerts không phải hard spending cap. Không tự mua/nâng gói.
- Incident response: freeze feature, bảo toàn bằng chứng redacted, isolate credentials, xác định phạm vi, recover từ snapshot/idempotency, thông báo phù hợp, postmortem và regression test. Không xóa log để che lỗi.
- Định kỳ: dependency scan, secret scan, SDK/license review, backup restore drill, Rules regression, permission review, App Check coverage, model benchmark, stale job cleanup. Owner quyết định cadence và người trực.

## 15. KẾ HOẠCH TRIỂN KHAI THEO WAVE

| Wave | Công việc bắt buộc | Điều kiện chuyển bước |
|---|---|---|
| W0 Baseline | Pin SHA, inventory, run CI tương đương, issue registry, threat model, compatibility matrix | Baseline evidence, xác định blocker và phạm vi |
| W1 Security/Ledger | SEC-05/06, FIN-01, Rules/schema, trusted field ownership | Rules + domain + integration + migration dry-run pass |
| W2 Data lifecycle | DEL-05/06, DATA-05, CRYPTO-01, durable cleanup | Fault injection và restore invariants pass, rollback plan |
| W3 Banking/Sync | BANK-07/08/09, outbox recovery, DATA-06, provider contract | Dedup/ledger, pagination, FCM session matrix pass |
| W4 Full product QA | Toàn bộ modules, UX, native, Calendar/alarms, vault, app upgrades | Regression không giảm, device tests, performance baseline |
| W5 Voice AI | AI-02 model/runtime, NLP, consent, real-device offline | Audio benchmark, strict offline traffic, license/provenance |
| W6 Staging | MIG-01, SEC-07, PRIV-02, OPS-01, deploy/soak | Staging manifest, monitoring, end-to-end evidence |
| W7 Release | REL-01, signed artifacts, Play package, owner review | Tất cả production gates đạt hoặc tính năng ngoài scope được tắt/ghi rõ |

Các wave độc lập có thể song song nhưng tránh sửa cùng module/file khi chưa có coordinator. Đề xuất phân vai: Lead/Architect chịu trách nhiệm dependency + review, Backend/Security xử lý Rules/Functions, Flutter/Data xử lý BLoC/repo/UX, Native/AI xử lý runtime, QA độc lập viết test, Release/Ops chịu trách nhiệm CI/staging. Nếu chỉ có một agent, thực hiện tuần tự theo dependency; không tự nhận là nhiều agent nếu hệ thống không hỗ trợ.

Hotfix v3.27.4 ưu tiên W0–W3 + gate regression; ASR thật có thể là milestone v3.28.x nếu chưa đủ thiết bị/model/license. Không trì hoãn sửa P0 chỉ để hoàn thiện thêm tính năng mới. Mốc phiên bản là đề xuất, không phải cam kết thời gian.

## 16. DEFINITION OF DONE VÀ RELEASE DECISION

Agent tạo `RELEASE_READINESS.md` với từng gate: `PASS`, `FAIL`, `NOT_RUN`, `BLOCKED`, `NOT_APPLICABLE` (có lý do và scope). Không tự chuyển PASS vì code compile. Gate `NOT_APPLICABLE` không được dùng để bỏ qua chức năng đang công bố.

| Gate | Bằng chứng bắt buộc | Trạng thái ban đầu theo audit v3.27.3 |
|---|---|---|
| G01 | Đúng SHA, CI formatting/analyze/test xanh; không bỏ test | Baseline PASS; chạy lại sau sửa |
| G02 | SEC-05/06 và ledger/reversal rules emulator + property tests | Chưa đạt xác minh mới |
| G03 | Backup restore rollback/verification, offline crash recovery | Chưa đạt xác minh mới |
| G04 | SePay backfill, duplicate, revoke, FCM session isolation | Chưa đạt xác minh mới |
| G05 | Account deletion end-to-end, cleanup và recovery | Chưa đạt xác minh mới |
| G06 | Dependency/secret/APK security scan triaged | NOT_RUN |
| G07 | Auth+Firestore+Functions emulator với Flutter client thật | NOT_RUN trong report trước |
| G08 | Android physical device, mic/alarms/Keystore/16 KB, upgrade | NOT_RUN |
| G09 | Strict offline ASR thật nếu công bố hỗ trợ; nếu không phải tắt và minh bạch | ASR độc lập chưa tích hợp |
| G10 | UX/accessibility, performance budget, regression toàn module | Cần đo/kiểm thử |
| G11 | Firebase staging Rules/Functions/indexes/Hosting + compatibility | Chưa xác minh |
| G12 | App Check, consent, privacy, account deletion web, support | Chưa xác minh production |
| G13 | Signed APK + AAB CI, provenance, cert/version/hash | FAIL tại signing gate |
| G14 | Play Console declarations, review access, testing, owner approval | Chưa xác minh |
| G15 | Monitoring/alerts, backup drill, rollback/forward-fix runbook | Cần xác minh |

Quyết định cuối:
- `HOLD`: còn P0, CI/artifact thất bại, data integrity/security không đảm bảo, deployment không tương thích, test bắt buộc không đạt.
- `BETA_ONLY`: chỉ với phạm vi test được kiểm soát, thông tin rõ giới hạn, không có lỗi nghiêm trọng chưa được cách ly, được owner đồng ý; không dùng dữ liệu thật quan trọng nếu còn nguy cơ mất dữ liệu.
- `RELEASE_READY`: mọi gate bắt buộc đạt, không còn P0/P1 chưa xử lý trong scope (hoặc P1 ngoài scope đã tắt và chấp thuận có căn cứ), xác minh staging/device/signed artifact, owner duyệt. Không có nghĩa an toàn tuyệt đối.

## 17. BỘ TÀI LIỆU VÀ BẰNG CHỨNG PHẢI TẠO TRONG REPOSITORY

Đề xuất `docs/audit/v3.27.4/` (đổi theo version thực tế), không ghi đè audit lịch sử. Mọi báo cáo có SHA, timestamp, môi trường, test command, exit code, kết quả, đường dẫn log/artifact redacted.

| Tệp | Nội dung |
|---|---|
| MASTER_AUDIT_REPORT.md | Executive summary, scope, baseline, findings, remaining risks |
| ISSUE_REGISTRY.md | Toàn bộ issue và regression evidence, trạng thái rõ |
| ARCHITECTURE_AND_THREAT_MODEL.md | Trust boundaries, data flow, ownership, invariants |
| DATA_INTEGRITY_REPORT.md | Ledger, restore, sync, migration, reconciliation |
| FIREBASE_MIGRATION_PLAN.md | Compatibility, staging, production approval, rollback |
| SECURITY_SCAN_REPORT.md | Dependency/secret/SAST/MobSF/APK results redacted |
| AI_RUNTIME_VERIFICATION.md | Models, licenses, checksum, real inference/audio metrics, limits |
| UI_UX_ACCESSIBILITY_REPORT.md | Routes, screenshots thật, state QA, task metrics |
| PERFORMANCE_REPORT.md | Baseline/post-fix traces, device profile, cost assumptions |
| REGRESSION_TEST_REPORT.md | Unit/widget/emulator/E2E/native/device test inventory |
| PRIVACY_AND_PLAY_COMPLIANCE.md | Data map, consent, policy verification date, declarations |
| DEPLOYMENT_MANIFEST.md | SHA, Rules/Functions/indexes/Hosting revisions, artifacts |
| INCIDENT_AND_ROLLBACK_RUNBOOK.md | Alerts, recovery, owner escalation |
| RELEASE_READINESS.md | G01–G15 status, risk acceptance, go/no-go |
| BLOCKED_TASKS.md | Thiếu quyền/thiết bị/secret/tooling, tác động, cách gỡ |
| FINAL_ENGINEERING_REPORT.md | Tổng kết thay đổi, test evidence, open risks, next action |

Mẫu issue:

```text
ID: SEC-05
Severity: P0
Baseline SHA: ...
Classification: STATIC_CONFIRMED / RUNTIME_REPRO_REQUIRED / ...
Status: OPEN
Source: file:line, link immutable commit
Observed behavior: ...
Expected invariant: ...
Affected scope: ...
Reproduction: synthetic fixture, emulator/staging only
Regression test: path + test name
Root cause: ...
Fix: commit/diff
Migration + rollback: ...
Evidence: command, exit code, log/artifact path
Remaining limitations: ...
Owner / dependencies: ...
```

Mẫu tổng kết cuối của agent:

```text
BASELINE SHA:
FINAL SHA / BRANCH:
ISSUES: total / fixed-code / verified-automated / verified-staging / verified-device / open / blocked
TESTS: suite, passed, failed, skipped, NOT_RUN, log link
MIGRATIONS: dry-run / staging / production (approved only)
ARTIFACTS: file, versionCode, SHA-256, certificate, source provenance
SECURITY: open P0/P1, scope, scan applicability
AI: real inference vs placeholder, offline evidence, benchmark
RELEASE DECISION: HOLD / BETA_ONLY / RELEASE_READY
BLOCKERS & OWNER ACTIONS:
NEXT SAFE ACTION:
```

## 18. LỆNH KHỞI ĐỘNG DÀNH CHO ANTIGRAVITY

Đọc toàn bộ tài liệu này và repository Life OS ở workspace hiện tại. Xác định chính xác HEAD, so sánh với v3.27.3+48, bảo toàn thay đổi chưa commit. Tạo issue registry cho tất cả phát hiện và bổ sung lỗi mới trong quá trình audit. Lập dependency graph và triển khai từ W0 theo mức ưu tiên. Mỗi P0 phải có test tái hiện, root-cause fix, regression test và bằng chứng chạy thật. Tập trung sửa Firestore ownership, ledger, restore, banking, deletion, migration và CI trước khi mở rộng tính năng. Không giả lập model AI, không đánh dấu hoàn thành khi chỉ tắt tính năng. Không bỏ qua các lỗi mới phát sinh từ việc khóa quyền. Sau mỗi wave, chạy test liên quan và full regression thích hợp; nếu thất bại thì sửa trước khi mở rộng. Tự tiếp tục các nhiệm vụ kỹ thuật thông thường, ghi rõ blocker và thực hiện phần độc lập còn lại. Chỉ deploy emulator/staging khi có quyền, không deploy production hoặc phát hành công khai khi chưa được phê duyệt. Cuối cùng xuất đầy đủ báo cáo, bằng chứng và release decision; nếu không đạt, ghi HOLD/BETA_ONLY và những hành động cụ thể owner cần thực hiện.

## 19. GIỚI HẠN VÀ NGUỒN THAM CHIẾU

Tài liệu này sử dụng kết quả rà soát tĩnh v3.27.3, metadata GitHub, CI và audit reports của dự án đã được xem trong cuộc trao đổi. Không thực hiện đợt quét mới, không chạy test, không giải mã APK, không truy cập Firebase production, không triển khai hoặc push code khi lập tài liệu. Các lệnh là hướng dẫn thực thi, các KPI là mục tiêu đề xuất. Các rủi ro runtime phải có test tái hiện; các yêu cầu Google Play/SePay/Google Calendar và dependency phải được xác minh lại bằng tài liệu chính thức tại thời điểm triển khai. Các thay đổi kiến trúc (backend ledger, SQLite, restore staging, ASR engine, version rollout) là phương án đề xuất, cần chọn theo compatibility, nguồn lực, chi phí và kết quả benchmark, không phải quyết định đã được chủ dự án phê duyệt.

Nguồn mở rộng để agent xác minh:
- https://github.com/danhhoa20005/life-os-superapp/tree/v3.27.3
- https://github.com/danhhoa20005/life-os-superapp/blob/v3.27.3/docs/audit/v3.27.2/ISSUE_REGISTRY.md
- https://github.com/danhhoa20005/life-os-superapp/blob/v3.27.3/docs/audit/v3.27.2/E2E_TEST_REPORT.md
- https://github.com/danhhoa20005/life-os-superapp/blob/v3.27.3/docs/audit/v3.27.2/RELEASE_READINESS.md
- https://firebase.google.com/docs/emulator-suite
- https://firebase.google.com/docs/firestore/security/get-started
- https://developers.google.com/calendar/api
- https://docs.flutter.dev/testing
- https://developer.android.com/guide/practices/page-sizes
- https://support.google.com/googleplay/android-developer/
- https://mas.owasp.org/




# PHẦN C — ĐẶC TẢ 18 MODULE THEO LUỒNG NGHIỆP VỤ

## M01 — Dashboard, Today, timeline và widget

**Mục tiêu:** một nguồn tổng hợp đáng tin, ưu tiên hành động hôm nay, không lộ số dư/lịch riêng giữa các tài khoản. **Baseline:** `lib/features/dashboard/`, `today_page.dart`, `life_timeline_page.dart`, `home_widgets_studio_page.dart`, `dashboard_bloc.dart`; native `LifeOsHomeWidgets.kt`; core `feature_registry.dart`, `global_search_and_command_engine.dart`, `user_behavior_prefs.dart`.

- [ ] **M01.01 — P1 | Tổng hợp dữ liệu trang chủ.** Khi khởi động/đổi ngày/đổi UID: lấy snapshot ví, budget, lịch, việc và nhắc hạn theo session; dùng selector/derived state cho từng thẻ thay vì đọc lại cả collection. Hiển thị thời điểm cập nhật, nguồn và trạng thái pending/offline. Không cộng ví lưu trữ vào số dư khả dụng trừ khi có lựa chọn rõ; không cộng giao dịch đang chờ vào số dư xác nhận. Test: null, 0, âm, nhiều ví, giao dịch pending, lỗi một nguồn, mạng yếu, timezone đổi ngày. Đạt khi số liệu cùng một kỳ khớp Finance, lỗi một thẻ không làm sập dashboard, dữ liệu A biến mất trước khi hiện B.
- [ ] **M01.02 — P1 | Today & Life Timeline.** Chuẩn hóa projection các loại event/task/reminder/payment; dùng UTC để sắp xếp, ngày địa phương để nhóm, ID kết hợp source+entityId để chống trùng; ưu tiên due/overdue, không tự coi nhiệm vụ quá hạn là hoàn thành. Khi mở mục, router xác minh quyền hiện tại và route tồn tại. Test event lặp, cùng timestamp, lịch bị xóa, giao dịch hoàn tiền, DST, offline, 5.000 entries. Đạt khi kết quả có thứ tự ổn định, pagination không lặp/mất mục, deep link không vượt quyền.
- [ ] **M01.03 — P1 | Quick create và command palette.** Tạo thu/chi, sự kiện, task, note từ một entry point; route tới form đúng loại, truyền draft có version; validate trước submit, lưu draft khi đóng, hỗ trợ undo nếu nghiệp vụ cho phép. Hủy không ghi dữ liệu; long press/double tap không tạo hai mutation. Test voice/keyboard, Back, rotate, system kill, reconnect, UID đổi lúc draft. Đạt khi không có ghi ngầm, luồng thu/chi thường dùng tối đa 3 hành động chính sau mở form (mục tiêu UX đo thực tế).
- [ ] **M01.04 — P1 | Widget Android và privacy.** Tách read-model widget khỏi cache tài khoản; chỉ xuất trường tối thiểu, khóa hiển thị số tiền/nội dung khi user bật riêng tư; cập nhật theo UID + generation + widgetId; khi logout/deletion phải xóa snapshot, pending intent và cache cũ. Tap mở app và kiểm tra auth; không ghi giao dịch trực tiếp khi chưa có xác nhận. Test multi-widget, A→B→A, app force-stop, process restart, thiết bị khóa, airplane mode. Đạt khi không còn dữ liệu A trên widget của B và stale widget tự báo chưa cập nhật.
- [ ] **M01.05 — P2 | Cá nhân hóa dashboard và thông tin.** Sắp xếp/ẩn thẻ, lưu theo user, có reset mặc định; thử nghiệm bố cục ưu tiên hôm nay, ngân sách, việc, nhắc hạn; dùng empty state có CTA phù hợp và không upsell sai thời điểm. Test reorder, font lớn, dark mode, tablet, accessibility. Đạt khi thao tác chính được tìm thấy qua nghiên cứu 5–10 người dùng đại diện (mục tiêu vòng thử đầu, không thay cho số liệu thực tế).

**Regression suite:** dashboard projection unit; widget golden các trạng thái; route/session integration; native widget device. **Phụ thuộc:** M02, M03, M05, M07, M08, X04, X09, X10. **Không làm:** sửa số dư hoặc trạng thái lịch trực tiếp từ aggregate.

## M02 — Authentication, onboarding, hồ sơ, session và xóa tài khoản

**Nguồn:** `lib/features/authentication/`, `auth_bloc.dart`, `auth_repository_impl.dart`; `functions/src/accountDeletion.ts`, `functions/src/index.ts`, `firestore.rules`; `NativeSecureVaultBridge`, FCM, alarm, widget. **P0:** SEC-05, DEL-01..06, MIG-01.

- [ ] **M02.01 — P1 | Splash/khởi tạo session.** FSM `booting → restoringSession → authenticated/unauthenticated/recoveryRequired`; app init Firebase, config, migration local và capability check có timeout; kiểm tra user/token, deletion state trước khi mở protected routes. Lỗi mạng không biến thành logout nếu session local còn hợp lệ, nhưng không coi quyền server đã được kiểm tra. Test cold/warm, lỗi init, revoked token, deleted user, outdated config, network captive portal. Đạt khi không treo splash vô hạn, UI luôn có retry/manual route thích hợp; route bảo vệ không hiện dữ liệu cũ.
- [ ] **M02.02 — P1 | Đăng ký/đăng nhập/khôi phục.** Kiểm tra danh sách provider thật trong workspace; chuẩn hóa form email/password/SSO đã hỗ trợ, xử lý link account và cancellation, password reset không tiết lộ tài khoản tồn tại, verify email nếu chính sách yêu cầu, rate-limit qua backend/provider. Password không lưu log/cache; lỗi phân loại invalid credentials, network, throttled, disabled, requires recent login. Test email sai, password yếu, double submit, SSO cancel, provider collision, link/reauth. Đạt khi form truy cập bằng screen reader, lỗi không lộ PII, không tạo hồ sơ trùng.
- [ ] **M02.03 — P0 | Session coordinator.** Dùng session generation theo UID, serialize bind/unbind, hủy subscription và operation cũ, cô lập Firestore streams/local database/draft/AI/history/notification/secure vault/alarm/widget. Kiểm tra generation trước và sau await, invalidate cache trước khi mở session mới. Thực hiện logout idempotent, phân biệt logout với xóa dữ liệu. Test A→B→A rất nhanh, FCM token rotation, dữ liệu stream đến trễ, background tasks, offline signout, crash giữa logout. Đạt khi không render/ghi dữ liệu sai UID, session cleanup có evidence, cache cũ không tái hydrate vào B.
- [ ] **M02.04 — P1 | Hồ sơ, quyền và privacy center.** Chỉ sửa trường hồ sơ thuộc owner; server fields, roles, deletion flags và security metadata không cho client viết. Quản lý consent theo purpose/version/time, notification/mic/calendar/AI riêng, revoke theo từng chức năng; UX giải thích hậu quả và phương án nhập tay. Test toggle đồng thời, cấp quyền bị từ chối vĩnh viễn, đổi thiết bị, revoked provider token. Đạt khi consent và runtime thực tế khớp, không xin quyền không cần thiết lúc onboarding.
- [ ] **M02.05 — P0 | Account deletion backend-only.** Theo phần B: reauth (`auth_time` server), idempotent job, tombstone/freeze mọi write scope, family preflight và concurrent join, durable lease/heartbeat/fencing, list cleanup theo từng tài nguyên, auth revoke/delete, verify data, job result có retention. Client yêu cầu phản hồi schema đầy đủ (`ok`, `status`, `verifiedClean`, `authDeleted`), không coi thiếu field là thành công; local marker ghi trước request, cleanup được resume khi app chết, không tự xóa Auth lần hai trong release. Test family sole/member/owner, 401/403, 10k docs, token revoke, mất response sau commit, lease expiry, hai worker và crash giữa từng step. Đạt khi dữ liệu trong phạm vi policy xóa hết, chia sẻ giữ đúng thỏa thuận, không orphan hoặc tái tạo user, freeze không tồn tại vô hạn nếu job thất bại có thể gỡ an toàn; log không chứa dữ liệu đã xóa.
- [ ] **M02.06 — P0 | Migration & xóa hợp pháp.** Lập data map cho user subcollections, family resources, server collections, local cache, logs, provider links, shared records; quyết định anonymize/reassign/delete và retention theo policy. Cập nhật route web xóa tài khoản, support flow có xác minh quyền; test tài khoản không còn app, pending job và đã xóa. Đạt khi quy trình in-app và web rõ ràng, backend phiên bản được xác minh trên staging, direct user profile delete và client `deletionInProgress` không bypass Rules.

**Regression:** auth Bloc/repository tests; emulator Auth+Functions+Rules thật; multi-account native integration; account deletion drill. **Phụ thuộc:** X02/X04/X05/X12, M06/M09/M10/M04/M07. Không test xóa bằng tài khoản thật không có phê duyệt.

## M03 — Giao dịch, ví, ledger, danh mục, báo cáo và chia tiền

**Nguồn:** `lib/features/transactions/`, `transaction_entities.dart`, `ledger_integrity_engine.dart`, `financial_aggregation_engine.dart`, `transaction_remote_datasource.dart`, `finance_page.dart`; `core/utils/vnd_amount.dart`, `smart_money_split_ai_engine.dart`; backend banking, Rules. **P0:** SEC-05/06, FIN-01, DATA-05.

- [ ] **M03.01 — P0 | Money Value Object và input.** VND lưu int minor thống nhất (đơn vị đồng với VND nếu contract hiện hành như vậy), không dùng float cho phép tính ledger. Xác nhận range theo Firestore, JS safe integer, Dart và UI; chuyển đổi format `1.200.000`, `1,2 triệu`, dấu âm, khoảng trắng, ký hiệu đ, locale vi/en một lần tại boundary; cấm NaN/overflow, amount <=0 cho mutation thông thường. Giá trị tiền loại khác chỉ hỗ trợ nếu có schema và tỷ giá/provenance phù hợp. Test boundary, locale, amount parser fuzz, overflow, split rounding. Đạt khi `parse(format(x)) == x` trong phạm vi hỗ trợ, tổng chính xác đến 1 VND, không silently truncate.
- [ ] **M03.02 — P0 | Tạo và xác nhận thu/chi.** UI draft → validate wallet active, owner, amount/date/category → tạo operationId ổn định → backend hoặc atomic transaction đúng thẩm quyền → confirmed/pending → projection. Không chỉnh số dư bằng UI; nếu offline dùng outbox và hiển thị pending, reconcile khi online. Tách server-owned `verification`, `sourceKind`, external IDs, ledgerApplied từ manual client. Test double tap, response lost, retry 100 lần, offline, race hai thiết bị, category đã xóa, ví archived, UID mismatch. Đạt khi một operation tạo đúng một ledger effect; retry trả cùng kết quả hoặc conflict rõ ràng.
- [ ] **M03.03 — P0 | Ví/tài khoản và ledger.** Create wallet opening entry riêng (không giả giao dịch ngân hàng); balance projection = opening + posted deltas; bank observed balance và app calculated balance phân biệt; archive/restore không delete ví còn tham chiếu. Audit server-owned cho trusted bank, append-only; bind walletId/txId/auditId/operationId và previous/new/delta, validate existence/balance. Kiểm tra wallet metadata không thể tự sửa để bypass xóa. Test sửa balance riêng, fake audit, mismatch wallet, duplicate audit, two concurrent writes, stale version, archived wallet notification. Đạt khi snapshot recomputation khớp ledger, không orphan, transfer sum zero, không ghi trusted metadata bằng client.
- [ ] **M03.04 — P0 | Transfer/refund/reversal.** Transfer có source/target khác nhau, hai delta atomic, một correlationId; phí là leg riêng có diễn giải. Refund/reversal phải link original, loại/chiều đúng, kiểm tra số tiền đã hoàn/đảo, idempotent, không sửa amount/source của verified original. Với bank verified, dùng adjustment server hoặc reconciliation theo policy; không coi đảo sổ ghi chép là hoàn tiền ngân hàng thật. Test transfer partial failure, same wallet, reverse twice, partial refund > original, archived wallet, race refund/reversal; kiểm tra Rules mới không làm UI treo. Đạt khi invariants và audit chain bảo toàn, không negative refund/duplicate effects.
- [ ] **M03.05 — P1 | Danh mục, merchant rules, chỉnh sửa giao dịch.** Category/user-owned, default seed idempotent, rename giữ ID, archive hoặc remap có preview; merchant rules không tự áp vào giao dịch verified ngoài metadata cho phép. Chỉnh giao dịch manual nếu đã posted dùng ledger adjustment hoặc workflow đã định nghĩa, không thay raw transaction mà lệch balance. Test rename/delete category có nhiều giao dịch, unknown merchant, rule precedence, two-device edit. Đạt khi report cũ không mất liên kết và tất cả trạng thái provenance hiển thị rõ.
- [ ] **M03.06 — P1 | Báo cáo và tài sản ròng.** Tính theo kỳ địa phương, phân loại transfer không là thu/chi, reversal/refund theo policy nhất quán, bỏ rejected và phân biệt provisional. Dùng incremental aggregation hoặc phân trang server với kiểm tra đối chiếu raw ledger; không tải toàn lịch sử mỗi frame. Export CSV UTF-8, escape formula injection, quyền chia sẻ rõ, không export token/bank secret. Test ngày cuối tháng/năm, 29/2, timezone, 10k/50k tx, transfer/refund, amount rất lớn. Đạt khi dashboard/report/export dùng cùng invariant, tổng từng nhóm bằng nguồn, filtering ổn định.
- [ ] **M03.07 — P1 | Chia tiền và debt settlement.** Xác định participant ID thay vì tên, tổng share = total, rounding deterministic (largest remainder hoặc phương án được chấp thuận), payer/participant membership, debt netting không tự thanh toán tiền thật; tạo QR settlement chỉ là yêu cầu. Test 1 VND/3 người, 20 shares và giới hạn hiện hành, trùng tên, partial settlement, remove member, negative shares, two concurrent settle. Đạt khi tổng nợ/phải thu khớp, không settle vượt dư, client không tự xác minh bank transfer.
- [ ] **M03.08 — P1 | Nhập/export/import transactions.** Preview, map cột, locale, duplicates, provenance `csv`/manual; import chunked có operationId và report accepted/rejected, không gửi file tài chính ra ngoài; backup verified source không được tái tạo trusted fields từ file do người dùng cung cấp. Test 0 dòng, BOM, malformed CSV, duplicate external ref, reimport, cancel mid-batch, max size. Đạt khi import retry không ghi trùng và invalid rows được báo, export round-trip không mất số tiền.

**Nghiệm thu P0:** property test với generated sequence ≥ 10.000 operations (mục tiêu), adversarial Rules trong emulator, actual repository/backend integration, cross-device fault injection. Test không được chỉ so mock balance; đối chiếu raw ledger, projection và report. **Phụ thuộc:** M04/M05/M06/M10, X02/X03/X04/X05. Không tuyên bố app có chức năng chuyển tiền thật nếu chỉ ghi sổ/QR.

## M04 — Thông báo ngân hàng, SePay, FCM, VietQR và quyền truy cập

**Nguồn:** `lib/features/notifications/`, `notification_ingestion_bloc.dart`, `notifications_repository_impl.dart`, `bank_notification_parser.dart`, `BankNotificationListenerService.kt`, `LifeOsSoundboxSpeaker.kt`, `fcm_banking_messaging_service.dart`, `functions/src/bankingEngine.ts`, `firestoreStore.ts`, `index.ts`, `schema.ts`, `security.ts`, Rules/indexes. **P0:** BANK-01..09, SEC-01/03/04, PRIV-02.

- [ ] **M04.01 — P1 | Permission và consent ngân hàng.** Tách Android Notification Access khỏi POST_NOTIFICATIONS và cloud SePay consent. Disclosure ngay trước chuyển Settings, cho chọn app ngân hàng cụ thể, default deny non-bank, no SMS/OTP ingestion, parser chạy local trước khi gửi dữ liệu tối thiểu. Khi revoke, dừng listener/queue, disable soundbox và purge theo retention. Test grant/deny/revoke ở Settings, app không có quyền, package bị đổi, reboot, multiple users. Đạt khi không đọc notification không cần thiết, không lưu OTP/raw sensitive ngoài policy, UI đúng trạng thái hệ điều hành.
- [ ] **M04.02 — P0 | Parser notification và mapping.** Normalize Unicode/locale, kiểm tra package allowlist, amount/direction/date/currency/account tail, transaction ref; redaction OTP, token và số tài khoản đầy đủ. Xếp `provisional/needsReview` khi thiếu bằng chứng; không dùng parser local tạo bank verified. Test sanitized fixture theo từng ngân hàng thực được hỗ trợ, cùng bank nhiều ví, account tail thiếu, âm/dương, balance vs amount, failed transfer, reversal, promotional text, OTP, notification update/group summary. Đạt khi exact amount/direction đúng fixture, false-positive ghi ledger bằng 0 trong test negative; mẫu không rõ tạo draft/review thay vì đoán.
- [ ] **M04.03 — P0 | Link/unlink SePay.** Theo contract hiện hành: xác minh token ở backend, owner/connection/wallet/consent/grantVersion đúng; không lưu API token plaintext Firestore; xử lý rotate, revoke, timeout sau commit bằng reload authoritative state. Ngắt kết nối phải chặn event tiếp theo ở backend; pendingRevocation UI phân biệt đã ngắt/chưa xác nhận, không ghi đè mirror backend thành connected. Test invalid/revoked token, wrong UID/account, link same bank nhiều ví, reconnect old webhook, retry timeout. Đạt khi no stale connection có thể ghi ledger sau revoke theo contract; client không thể forge mirror.
- [ ] **M04.04 — P0 | Webhook/inbox và idempotent ingest.** Kiểm tra provider signature/timestamp/secret theo tài liệu SePay thực tại thời điểm làm, request schema và size, return success chỉ sau durable inbox; event key scoped theo provider/connection; process transaction atomic kiểm tra grantVersion, deletion tombstone, ledger dedup server-side; classify retry/dead-letter, lease CAS + fencing, TTL phù hợp privacy. Test authorized synthetic webhook duplicate/reorder, signature invalid, stale timestamp, payload invalid, crash sau persist/before process, concurrent trigger, revoke giữa ingest/process. Đạt khi một event chỉ tạo một ledger effect, inbox recover, invalid không ghi ledger, alert backlog, raw payload TTL có evidence.
- [ ] **M04.05 — P0 | REST reconciliation/backfill.** Không chỉ lưu offset: xác minh API hỗ trợ cursor/order/time range; snapshot upper bound ổn định hoặc chiến lược overlap + dedup + reconcile gap khi provider không có cursor. Persist range, grantVersion, previous watermark, cursor, fetched/processed/duplicate/invalid/skipped, lease/revision. Không advance nếu chưa phủ đủ range, có gap chưa xử lý, response schema sai hoặc CAS conflict; retry tiếp tục với same job. Client hiển thị `incomplete`, tiến độ, cảnh báo và resume, không chỉ processedCount. Test 1.250/10k records, new insert/delete giữa pages, timestamp same, invalid first/middle row, malformed empty response, two jobs racing, provider 429/503, timeout, revoke. Đạt khi expected IDs == observed canonical IDs trong phạm vi test, no gap, no duplicate ledger; thử provider sandbox nếu có.
- [ ] **M04.06 — P1 | FCM lifecycle, token ownership và Soundbox.** Canonical data server trước push; delivery per-device, token rotation, session-generation check, dedup notificationId, stale token cleanup. Notification payload mặc định tối thiểu; OS auto-display không bypass privacy; cân nhắc data-only + local render theo capability, chấp nhận giới hạn background delivery; không tự đọc to tên/số tiền khi khóa máy hoặc không consent. Test A→B offline, terminated, delayed push, multi-device partial success, expired lease, network loss, lockscreen, audio focus/DND, duplicate sound. Đạt khi không thấy dữ liệu A trên B ở foreground/background/lockscreen, duplicate UI/sound 0 trong test, push delivery chỉ là tín hiệu không phải nguồn ledger.
- [ ] **M04.07 — P1 | VietQR/payment order.** Validate account/bank BIN/amount/reference theo chuẩn thật, QR local, state `created/pending/partial/paid/overpaid/expired/needsReview/cancelled`; trust level tách device match và bank verified, positive evidence theo đúng wallet/account/reference; manual mark paid ghi rõ do người dùng. Test amount thiếu/thừa, two installments, multiple wallets same bank, wrong tail/reference, expired order, duplicate, cancel, scanner khác. Đạt khi không false paid/verified cho evidence thiếu, số dư chỉ áp một lần qua ledger; không gọi QR tạo ra là đã chuyển tiền.
- [ ] **M04.08 — P1 | Activity Center & observability.** Hiển thị ingestion, transaction link, reason needsReview, permission status, latest sync; user sửa phân loại không sửa source fields, retry an toàn, export log redacted. Backend metrics age of oldest inbox/outbox, dedup rate, processing latency, auth failure, unmatched accounts, reconciliation gap; alert theo X15. Test offline, failure counts, dead-letter replay trong staging, hidden amounts. Đạt khi QA truy vết từ source event đến ledger/audit/push bằng correlation ID mà không ghi PII/token.

**Regression suite:** `test/unit/realtime_banking_fcm_and_reconciliation_test.dart`, `native_payment_gateway_and_qr_test.dart`, Functions `realtime_banking.test.ts`, `firestore_emulator.test.ts`, sanitized provider fixtures, real device listener. **Phụ thuộc:** M02/M03/M06, X02/X03/X04/X05/X07/X12/X15.

## M05 — Ngân sách cá nhân và mục tiêu tiết kiệm

**Nguồn:** `lib/features/budgets/`, `budget_entities.dart`, `budget_bloc.dart`, `budget_repository_impl.dart`; liên hệ transactions/dashboard. Module không có pages riêng trong tree, kiểm tra entry point trong Finance.

- [ ] **M05.01 — P1 | Tạo/sửa ngân sách.** Chọn kỳ, danh mục hoặc toàn bộ, số tiền, ngày bắt đầu, timezone, rollover policy và phạm vi ví. Validate tiền và kỳ; khi sửa giữa kỳ, lưu version/effectiveAt thay vì thay lịch sử mơ hồ. Test budget trùng, category archive, start/end same day, leap month, amount 0, currency. Đạt khi một budget version có phạm vi/kỳ rõ ràng, không ghi trùng, dữ liệu cũ có thể xem lại.
- [ ] **M05.02 — P1 | Tính spent/remaining.** Dùng ledger projection cùng báo cáo, không đếm transfer, rejected, duplicate; refund/reversal/partial xử lý theo policy, phân biệt pending spend. Tính % không chia 0, cho overspend >100% và số còn lại âm; không clamp làm sai số. Test 0 tx, nhiều category, split transaction, date boundary, refund, offline pending. Đạt khi tổng spent bằng nhóm ledger và user nhìn rõ provisional vs posted.
- [ ] **M05.03 — P1 | Cảnh báo và rollover.** Ngưỡng user chọn, dedup theo budgetId+period+threshold+version, quiet hours và consent; rollover explicit, tạo period mới idempotent khi đổi tháng/timezone. Test vượt 80/100% nhiều lần, refund rồi vượt lại, reboot, reconnect, multi-device. Đạt khi không spam, không tự chuyển khoản, kỳ mới không ghi đè kỳ cũ.
- [ ] **M05.04 — P2 | Kế hoạch tiết kiệm.** Nếu goal hiện có, phân biệt số tiền dành dụm với tài sản thật; link contribution/withdrawal theo ledger và không đếm đôi với ví. Nếu chưa có, design backlog sau khi ledger P0 ổn định; dự báo theo giả định rõ. Test đóng/mở goal, đóng góp trùng, target 0, target đạt, offline edit. Đạt khi số tiến độ truy được nguồn và không tạo tiền ảo.
- [ ] **M05.05 — P2 | UI và insight.** Card ngân sách, progress, top category, transaction list drilldown, explain overspend; empty/error/loading, chart accessible text. Khuyến nghị giảm chi chỉ dựa dữ liệu được phép, không ép người dùng. Test font 200%, dark, long category, negative remaining. Đạt khi người dùng biết còn bao nhiêu trong kỳ và sửa budget với ít thao tác; so UI với M03 report.

**Phụ thuộc:** M03, M01, M16, X03, X09. Nghiệm thu bằng ledger fixture có period boundaries, UI state và notifications; không đánh giá budget bằng số màn hình.

## M06 — Gia đình, vai trò, quỹ chung, giao việc và chia sẻ dữ liệu

**Nguồn:** `lib/features/family/`, `family_entities.dart`, `family_repository_impl.dart`, `family_bloc.dart`, `family_page.dart`, `family_funds_page.dart`, `functions/src/familyInvites.ts`, `firestore.rules`. **P0:** ownership/role, privacy lịch riêng, DEL-03/06.

- [ ] **M06.01 — P0 | Tạo nhóm và membership.** Tạo nhóm với owner duy nhất (hoặc policy rõ), memberIds/memberRoles nhất quán, ID ổn định; role change chỉ authorized manager/owner, không cho self-promotion, không tin role từ client. Backend transaction kiểm tra group existence và deletion freeze, invariant owner còn tồn tại. Test tạo trùng, direct role mutation, non-member read, removed member, race create/join. Đạt khi matrix owner/admin/member/outsider đúng và không có nhóm mồ côi.
- [ ] **M06.02 — P0 | Invite.** Token ngẫu nhiên, hash/expiry/scope/revocation, one-time hoặc giới hạn theo policy; preview tiết lộ tối thiểu, rate-limit, join transaction CAS role/member count, idempotent retry. Không cho invite mở quyền đọc private dữ liệu. Test expired/revoked, wrong group, reused token, 2 joins same invite, concurrent owner deletion, non-auth preview. Đạt khi invite lifecycle nhất quán, token không log, không stale join vào group bị xóa.
- [ ] **M06.03 — P0 | Privacy lịch và công việc.** Chia sẻ busy/free hoặc event được chủ động chọn; không đọc private calendar, ngân hàng, note, document chỉ vì thuộc nhóm. Task assignment theo memberId, chỉ người có quyền sửa; khi remove/leave revoke ngay ở server, cache shared scope invalidated. Test member A cố đọc private B, shared task reassignment, stale invitation, cached view khi leave, permissions matrix. Đạt khi Rules/Functions test âm pass và UX giải thích chia sẻ từng loại dữ liệu.
- [ ] **M06.04 — P0 | Quỹ chung/quỹ cá nhân và audit.** Phân biệt quỹ chung với ví cá nhân; transaction/contribution/expense/reversal approved theo role, tổng quỹ = opening + contributions − expenses ± adjustments; không thay số dư trực tiếp, không đếm contribution vừa transfer vừa chi hai lần. Lưu fund audit actor/operationId, phân biệt pledge và actual payment. Test multi-member simultaneous expense, insufficient fund theo policy, partial contribution, duplicate approve, rejected/withdrawn, member leave. Đạt khi totals khớp, không ai có quyền ngoài scope, trusted financial metadata không thể forged.
- [ ] **M06.05 — P1 | Chia tiền, settle và lịch sử chung.** Tái dùng M03.07; chỉ member hoặc participant được cấp quyền xem debt, preserve historical participant ID khi người rời nhóm, anonymize theo policy không phá tổng nợ. QR settlement không đồng nghĩa tiền đã đến. Test split owner vs member, partial settlement, duplicate, rename, dispute. Đạt khi debt net sum zero, history stable, policy clear với dữ liệu shared sau rời nhóm.
- [ ] **M06.06 — P0 | Chuyển owner/rời nhóm/xóa nhóm.** Owner phải chuyển quyền hoặc giải tán có confirm, precondition transaction chống concurrent invite; cleanup private availability/memberNames và shared data theo data policy, durable per-family cleanup checkpoint trước khi xóa parent, verify orphan subcollections và invite. Account deletion phải không mất dấu family ID nếu parent/membership đã xóa. Test last member, owner nhiều member, removed member, crash sau delete parent trước recursiveDelete, retry, concurrent join. Đạt khi không nhóm không owner, không orphan, không làm mất shared data trái policy.
- [ ] **M06.07 — P2 | UX collaboration.** Role badges, invitation status, member list, empty/error state, task/fund permissions explained; destructive confirm nêu phạm vi ảnh hưởng; hỗ trợ offline read stale nhưng không giả confirmed writes. Test long name, 20–50 member synthetic nếu policy cho phép, screen reader, revoked role khi đang form. Đạt khi action bị giới hạn đúng role và lý do rõ ràng.

**Regression:** `family_security_and_reconciliation_test.dart`, `fix_002_003_006_family_invite_debt_test.dart`, backend family invites/account deletion, emulator role matrix. **Phụ thuộc:** M02/M03/M07/M08/M09, X02/X03/X05.

## M07 — Lịch trình, Google Calendar, lịch thiết bị và báo thức

**Nguồn:** `lib/features/calendar/`, `calendar_repository_impl.dart`, `calendar_bloc.dart`, `planning_page.dart`, `event_detail_and_alarm_pages.dart`, `core/services/personal_alarm_service.dart`, `native_alarm_scheduler_bridge.dart`, `native_device_calendar_bridge.dart`; native `LifeOsAlarmScheduler.kt`, `LifeOsDeviceCalendar.kt`. **P0/P1:** ALARM-01, CAL-01, session privacy.

- [ ] **M07.01 — P1 | Model thời gian và sự kiện.** Tách all-day date khỏi timed instant, lưu timezone IANA và start/end UTC cho sự kiện giờ; all-day end exclusive theo contract, validate start<end, reminder offsets hợp lệ. Recurrence rule + exceptions + original occurrenceId, không expand vô hạn; xử lý DST và đổi timezone. Test 29/2, cuối tháng, all-day 1/3 ngày, event qua đêm, đổi VN↔múi giờ DST, recurrence edit one/series. Đạt khi không lệch ngày/giờ, UI và sync cùng model, lịch lặp không trùng occurrence.
- [ ] **M07.02 — P1 | Connect Google Calendar.** OAuth scope tối thiểu đúng tính năng, chọn calendar được phép, không lưu token vào log/backup; reconnect/revoke rõ, read-only calendar không có nút ghi. Kiểm tra account identity khi người dùng đổi Google account. Test cancel OAuth, expired token, revoked scope, shared read-only, nhiều calendars, missing refresh token. Đạt khi manual/local calendar vẫn dùng được nếu Google fail, không sync calendar chưa chọn.
- [ ] **M07.03 — P1 | Sync hai chiều.** Full sync phân trang, incremental token theo calendar/owner, handle token invalid (full resync theo quy trình), remote ID map, ETag/version, tombstone khi xóa, idempotent operations. Nếu push local và remote đổi đồng thời, merge non-overlap hoặc conflict UI; không tạo event mới mỗi retry. Retry backoff + quota, checkpoint cho job lớn. Test remote create/update/delete, local edit offline, 501/1.000 events, expired sync token, network interruption, duplicate page, changed recurrence, 409/412/429. Đạt khi fixture remote/local hội tụ, không mất event, không tự ghi đè private event của người khác.
- [ ] **M07.04 — P1 | Xóa calendar/sự kiện.** Không giả rằng batch cloud + Google API atomic; saga theo operationId, preview scope, từng step remote/local tombstone/checkpoint, retry idempotent 404 chỉ khi đúng đối tượng. Không xóa calendar Google mặc định hay shared nếu chỉ unlink. Test 550+ events, mất mạng sau remote delete, Firestore failure, offline retry, calendar shared read-only. Đạt khi hoàn tất đúng yêu cầu, trạng thái pending/error rõ, không còn ghost event ngoài retention, không xóa nhầm lịch người khác.
- [ ] **M07.05 — P1 | Alarm scheduling.** Alarm ID scoped UID + event/occurrence + reminder kind, schedule/update/cancel cùng state; permission exact alarm theo Android/policy thực tế, fallback inexact có thông báo rõ, không hứa chính xác tuyệt đối. Persist schedule, reschedule on boot/timezone change nếu được hỗ trợ, dismiss/snooze idempotent, quiet hours theo policy. Test permission denied/revoked, device reboot, DST, past reminder, app terminated, battery saver, Doze, alarm edit/delete, 100 future alarms. Đạt khi alarm chỉ thuộc active user, không double fire do retry, độ trễ được đo và phân biệt exact/inexact.
- [ ] **M07.06 — P0 | Quyền riêng tư khi chuyển session.** Serialize switch UID, cancel old alarms, clear pending intents/cache, callback validate generation; không hiển thị nội dung lịch riêng trên lockscreen nếu user bật privacy. Legacy alarm không xác định owner phải quarantine và chỉ migrate khi có xác nhận. Test A→B→A, logout offline, tap old notification, reboot with old schedules, deleted account. Đạt khi không phát alarm/nội dung của A cho B; không làm mất schedule của UID đúng khi logout thông thường nếu policy cho phép restore.
- [ ] **M07.07 — P2 | Planning UX.** Ngày/tuần/tháng, filter calendar, color legend, agenda, conflict visualization, quick add bằng tiếng Việt, search; accessibility focus theo thứ tự thời gian; offline banner và sync status. Test event trùng giờ, all-day, 200 events/ngày synthetic, font lớn, dark mode, swipe/back, new user không có lịch. Đạt khi người dùng thấy hôm nay và tạo/sửa event nhanh, không phải hiểu OAuth/token.

**Regression:** `test/unit/google_calendar_api_and_sync_test.dart`, `test/features/calendar/alarm_system_accuracy_test.dart`, `calendar_deduplication_and_hidden_list_test.dart`, actual OAuth test được phép, Android OEM device matrix. **Phụ thuộc:** M02/M01/M06/M08, X04/X07/X09/X10.

## M08 — Công việc cá nhân và nhóm

**Nguồn:** `lib/features/tasks/`, `task_entities.dart`, `task_repository_impl.dart`, `task_bloc.dart`, `tasks_board_page.dart`; liên kết calendar/family/dashboard.

- [ ] **M08.01 — P1 | Create/edit task.** Form title, due time optional, priority, assignee, scope, notes, recurrence nếu được hỗ trợ; chọn private/shared rõ trước save. Dùng stable ID + operationId, draft autosave, validate assignee membership. Test empty title, overdue, no due date, duplicate submit, offline create, assignee removed giữa save. Đạt khi task có owner/scope đúng, retry không tạo bản sao, draft không lộ UID khác.
- [ ] **M08.02 — P1 | State machine.** Xác minh enum hiện có; quy định transition todo/in-progress/done/cancelled (hoặc tương đương), completion timestamp và completedBy; reopen/undo có audit với task shared. Không tự hoàn thành khi đến hạn; recurring task tạo occurrence duy nhất. Test duplicate complete, reopen, recurrence, user đổi ngày, concurrent edits. Đạt khi status và timeline consistent, không tạo 2 task kỳ tiếp.
- [ ] **M08.03 — P1 | Assignment & collaborative permissions.** Backend/Rules kiểm tra group/role/member, assignee có quyền mark done theo policy, không xem task private của người khác; remove member xử lý reassignment rõ ràng. Test owner/member/outsider, stale permission, invite revoked, deleted account. Đạt khi UI không là lớp bảo vệ duy nhất, unauthorized write/read bị từ chối server-side.
- [ ] **M08.04 — P1 | Reminder và calendar link.** Một reminder record cho mỗi task occurrence; sync/cancel đúng khi sửa due time/complete/delete; nếu tạo calendar event liên kết, lưu mapping và chọn có xóa event cùng task hay không. Test task complete khi alarm imminent, duplicate scheduler, timezone, remote event removed. Đạt khi không ghost reminder, không xóa nhầm event độc lập.
- [ ] **M08.05 — P2 | Board UX & productivity.** Danh sách theo hôm nay/quá hạn/sắp tới, filter assignee, reorder với stable sort, search; drag-and-drop có phương án bàn phím/accessible action. Test 1.000 task, long titles, empty, offline conflict, loading, scroll retention. Đạt khi task thường dùng tạo/complete trong số bước mục tiêu, không full list rebuild khi một task đổi.

**Phụ thuộc:** M02/M06/M07/M01, X04/X07/X09. Nghiệm thu E2E tạo task từ dashboard → giao thành viên → notification đúng scope → hoàn thành → timeline cập nhật.

## M09 — Kho tài liệu, file mã hóa và chia sẻ

**Nguồn:** `lib/features/documents/`, `document_vault_entity.dart`, `document_vault_repository_impl.dart`, `document_vault_bloc.dart`, `family_documents_page.dart`, `core/services/file_storage_service.dart`, `native_secure_vault_bridge.dart`; native `LifeOsSecureVault.kt`, `LifeOsReceiptPickerHelper.kt`. **P0/P1:** VAULT-01..04, PRIV-02, DEL-05.

- [ ] **M09.01 — P1 | Import tài liệu.** Dùng system picker/scoped storage; validate loại/kích thước/content signature hợp lý, không tin filename/path, sanitize hiển thị, random attachmentId + UID namespace + unique physical key; copy vào encrypted staging, hash/size verify, atomic finalize metadata. Nếu cancel/fail, dọn temp có retry. Test file giống tên/nội dung, Unicode filename, path traversal fixture, unsupported MIME, zero bytes, huge file, disk full, picker cancel. Đạt khi hai attachment độc lập hoặc reference counting explicit; xóa một không làm mất bản khác; không ghi ra ngoài scope.
- [ ] **M09.02 — P0 | Crypto và key lifecycle.** Key per-user hoặc per-vault theo threat model, dùng Android Keystore wrapping và thư viện AEAD được kiểm chứng, nonce random/unique, authenticate metadata; native result false/null phải fail-closed, không trả RAM secret cũ. Mất key báo recoveryRequired; không tự tạo key mới ghi đè ciphertext cũ. Phân biệt local-only vault và cross-device backup; iOS/web nếu chưa có secure storage bền vững thì không quảng bá tương đương. Test wrong key, tamper, corrupted metadata, key invalidation, app upgrade, reinstall, lockscreen change, rooted device threat assumptions. Đạt khi không plaintext file ở cache/export không chủ đích, đọc sai key không trả dữ liệu, recovery UX rõ.
- [ ] **M09.03 — P1 | Index/metadata consistency.** Transactional index hoặc durable journal; atomic temp rename, file fsync phù hợp platform, recovery scan `.meta.json` có ownership/hash check, reconcile orphan file vs orphan metadata và quarantine thay vì tự xóa. Mutex single-process không đủ nếu native/background có writer riêng; serialize tại storage boundary. Test 20/100 concurrent imports, delete while preview, kill sau từng write, corrupted JSON, disk full. Đạt khi sau restart không mất file đã confirmed, có report cho pending/orphan.
- [ ] **M09.04 — P1 | Preview, export, chia sẻ.** Decrypt tối thiểu, temp file theo session có TTL, dùng content URI/permission grant tối thiểu, revoke khi đóng; không cho path tùy ý; lock UI khi background theo user setting; nếu share family, xác minh membership và scope tài liệu chứ không tự chia sẻ tất cả. Nếu cloud metadata trỏ file local không tồn tại trên thiết bị khác, báo local-only/unavailable. Test A/B, open with third-party viewer, revoke membership, screenshot/privacy policy, attachment missing, file corrupted. Đạt khi no cross-UID read, no stale plaintext, user hiểu bản nào chỉ local.
- [ ] **M09.05 — P0 | Delete và cleanup.** Xóa metadata có tombstone/intent, local cleanup durable per attachment, kiểm tra result từng native operation; retry nếu file lock hoặc process died. Account deletion phải track vault + thumbnail + export + cache + key, không coi false là complete. Không global clear khiến mất file user khác. Test cloud delete success/local fail, retry, two references legacy, delete B while A exists, app kill sau Auth delete. Đạt khi `deleted` chỉ sau verify hoặc trạng thái pending cleanup hiển thị, không orphan sensitive ngoài retention.
- [ ] **M09.06 — P1 | Migration/backup và restore.** Inventory legacy path/hash refs, migrate copy-verify-switch-delete có checkpoint, không tự decrypt/re-encrypt phá dữ liệu. Backup archive phải công bố có/không file thật, khóa/metadata portability, không export key raw. Test chuyển máy, restore metadata-only, legacy shared file refs, upgrade từ v3.27.1/2/3. Đạt khi user không bị hứa khôi phục file không có backup, migration idempotent và rollback an toàn.

**Regression:** `audit_2026_11_27_vault_documents_alarms_test.dart`, `reaudit_v3272_vault_alarm_ai_cal_test.dart`, native secure vault isolation, file system fault injection và thiết bị thật. **Phụ thuộc:** M02/M06/M10/X04/X05/X06/X07.

## M10 — Sao lưu, nhập/xuất, khôi phục và mã hóa archive

**Nguồn:** `lib/features/backup/`, `backup_archive_codec.dart`, `aes_gcm_256.dart`, `firestore_backup_remote_datasource.dart`, `backup_bloc.dart`, `core/backup/lifeos_backup_restore_engine.dart`, `core/widgets/backup_restore_studio_sheet.dart`. **P0:** DATA-02/05, CRYPTO-01, MIG-01.

- [ ] **M10.01 — P1 | Export nhất quán.** Xác định catalog collection thực được hỗ trợ, snapshot/revision hoặc bounded snapshot time để tránh export lệch giữa collection đang đổi. Manifest có schemaVersion, createdAt/timezone, counts, checksums, currency, include/exclude attachments, origin scope; không chứa access/refresh token, secrets, private dữ liệu nhóm ngoài quyền. Export encrypted mặc định, plaintext chỉ khi explicit opt-in phù hợp policy. Test empty archive, 10k transactions, revoked scope, changes during export, disk full, cancel, offline cached subset. Đạt khi export có completeness flag và counts đúng, partial export không giả full.
- [ ] **M10.02 — P1 | Crypto migration.** Thay custom AES-GCM bằng implementation thư viện được duy trì sau review compatibility; versioned header/AAD authenticate, random salt/nonce, KDF calibrated trên thiết bị mục tiêu, input limit trước parse/KDF/base64, constant-time auth do library; password không log, không hardcode. Giữ decoder v1–v4 được kiểm chứng, không giảm security để tương thích. Test NIST/OpenSSL vectors, cross-platform roundtrip, wrong password, tamper AAD/tag/ciphertext, invalid header, huge iteration count, max archive bytes, weak-password warning. Đạt khi tamper/wrong key fail trước mutation; legacy archive đọc được trong scope, writer mới chỉ format approved.
- [ ] **M10.03 — P0 | Import preview và conflict plan.** Parse sandbox có size/depth/record limits, validate schema + checksums + UID semantics + references + amount, không tin trusted verification flags từ file. Dry-run chỉ đọc, liệt kê create/update/skip/conflict/unsupported/delete, expected balance changes, missing attachment, backup age. User chọn merge/import-as-new/replace và confirm phạm vi; replace yêu cầu rollback snapshot. Test malformed JSON, duplicate IDs, unknown schema, malicious path, verified tx injection, cross-user backup, invalid references. Đạt khi preview không ghi một byte vào dữ liệu live, invalid archive không mở restore, review đầy đủ số liệu.
- [ ] **M10.04 — P0 | Restore state machine.** `PREVIEWED → SNAPSHOT_READY → STAGING → VALIDATING → COMMITTING → VERIFYING → COMPLETED`, lỗi → `PAUSED/FAILED/ROLLING_BACK/ROLLED_BACK`. Unique job ID durable, lease/fencing, idempotent operation IDs và checkpoint từng chunk; staging không mutate active projection. Commit bằng versioned pointer/controlled saga theo kiến trúc Firestore khả thi, không tuyên bố atomic toàn bộ nếu thực tế multi-batch; lock/queue concurrent writes trong cửa sổ commit và reconcile. Chỉ prune dữ liệu sau verify; rollback phải có kế hoạch giữ bank events mới phát sinh. Test crash ở mỗi transition, 1.000+ records, 2 clients, new webhook giữa restore, network fail, insufficient disk. Đạt khi không mất dữ liệu confirmed ngoài thay đổi user đã preview/approve, resumable bằng cùng job ID, không completed trước kiểm tra toàn vẹn.
- [ ] **M10.05 — P0 | Ledger và verified transaction.** Restore manual records qua ledger contract, không import verified bank provenance từ archive user; preserve verified bank canonical events và ví liên quan, đối soát opening/delta/projection trước/sau, tránh double replay. Kiểm tra mọi lỗi prune/delete; orphan reference là FAIL, warnings không thay cho kiểm tra bắt buộc. Test transaction delete bị Rules deny, wallet protected, reversed/transfer/split, archive older than bank data, concurrent manual tx. Đạt khi balance recomputation exact và referential integrity pass; nếu mismatch rollback/partial state và báo người dùng, không báo success.
- [ ] **M10.06 — P1 | UX recovery và lịch sử.** Password confirmation, progress theo bước/record, cancel trước commit an toàn, sau commit dùng resume/recovery; job history report counts, warnings, unknown failures, link debug ID không PII. App restart tự phát hiện pending job và cho resume/rollback phù hợp. Test kill/reopen, screen rotation, double submit, expired job, old app after migration. Đạt khi user biết trạng thái thật, không cần hiểu Firestore, không mất draft archive/passphrase ngoài yêu cầu security.
- [ ] **M10.07 — P1 | Restore drill.** Dựng fixtures với archive v1..v4 + format mới, nhiều UID, 0/1/1k/10k records, shared scopes và file metadata-only. Chạy restore trên fresh staging, so counts/hash/invariants, thử rollback sau commit theo policy. Lập runbook khi mất thiết bị, mất passphrase/key (nói rõ không thể khôi phục nếu mã hóa không có recovery key), corruption. Đạt khi drill có timestamp/SHA, log redacted, RPO/RTO đo được và owner duyệt.

**Regression:** `backup_archive_codec_test.dart`, `backup_restore_integration_test.dart`, `backup_restore_sheet_widget_test.dart`, `reaudit_v3272_deletion_banking_data_test.dart`; thêm real Firestore/Functions E2E, fault injection. **Phụ thuộc:** M02/M03/M09/X03/X04/X05/X06/X12. Tạm khóa replace nếu chưa chứng minh an toàn; không coi việc khóa là hoàn thiện tính năng.

## M11 — Phương tiện, lịch bảo dưỡng, chi phí và tài sản

**Nguồn:** `lib/features/vehicles/`, `vehicle_entities.dart`, `vehicle_repository_impl.dart`, `vehicle_bloc.dart`, `assets_page.dart`. Dữ liệu dòng xe và lịch bảo dưỡng phải lấy từ tài liệu nhà sản xuất/nguồn có giấy phép nếu triển khai catalog, không suy diễn tất cả xe giống nhau.

- [ ] **M11.01 — P1 | Hồ sơ phương tiện.** Loại xe, hãng/model/năm, odo hiện tại, ngày mua, fuel/energy type, timezone, optional thông tin nhạy cảm; VIN/biển số nếu lưu thì tối thiểu hóa, không expose nhóm mặc định. Validate odo không âm, correction có audit, unit km/miles rõ. Test duplicate vehicle, rename, invalid odometer, change unit, offline edit. Đạt khi dữ liệu lịch sử không mất khi sửa tên/model, user có quyền chính xác.
- [ ] **M11.02 — P1 | Maintenance schedule.** Template theo model/năm/điều kiện sử dụng, có nguồn và ngày cập nhật; rule theo km hoặc thời gian, whichever first nếu tài liệu quy định, user override. Không tư vấn sửa chữa an toàn-critical tự động từ dữ liệu thiếu. Khi service done, log actual date/odo/service items/cost và tính lần tới. Test overdue by time/km, odo correction, two services same day, no mileage, leap day, template change. Đạt khi reminder đúng căn cứ và ghi rõ ước tính nếu thiếu thông tin.
- [ ] **M11.03 — P1 | Fuel log và chi phí.** Số lít/kWh, cost, odo, full/partial fill; fuel economy chỉ tính khi đủ cặp dữ liệu hợp lệ, không chia 0, không trộn km/miles. Link cost với transaction ID nếu tạo expense, operationId chống ghi hai lần, delete log không tự xóa ledger mà không confirm nghiệp vụ. Test zero fuel, partial fill, odo decreasing, double submit, refund expense. Đạt khi tổng chi phí khớp Finance và báo cáo phân biệt missing data.
- [ ] **M11.04 — P1 | Reminder và delete vehicle.** Schedule maintenance/registration/insurance nếu được hỗ trợ, consent, dedup; archive mặc định nếu có logs; delete policy xử lý child collections `maintenances`, `fuel_logs`, attachment links, notification schedule, transaction references. Test `vehicle_delete_test.dart` mở rộng: nhiều logs, permission failure, crash, concurrent log, restore, archived vehicle. Đạt khi no orphan/reminder, dữ liệu tài chính liên quan không bị xóa ngầm.
- [ ] **M11.05 — P2 | UX catalog và lịch sử.** Search/filter model, manual fallback, maintenance timeline, upcoming reminders, estimated annual cost; empty state, loading và offline catalog version. Test mẫu xe không có dữ liệu, 10 vehicles, long model names, dark/font large. Đạt khi user biết việc gì đến hạn và lý do, template không quảng bá là hướng dẫn chính hãng nếu không có nguồn.

**Phụ thuộc:** M03/M07/M09/M10/X04/X07/X09. **Mục tiêu:** quản lý lịch và chi phí, không thay thế chuyên gia kỹ thuật phương tiện.

## M12 — Tiện ích đời sống: nhà cửa, mua sắm, bếp, ghi chú và lương

**Nguồn:** `lib/features/daily_life/`, `daily_life_entities.dart`, `daily_life_repository_impl.dart`, `daily_life_bloc.dart`; pages `home_living_utilities_page`, `kitchen_groceries_page`, `smart_notes_salary_page`, `super_app_directory_page`. Các chức năng có tên trong thiết kế cần agent đối chiếu route/entity thật; những chức năng đã loại bỏ vì policy không tự bật lại.

- [ ] **M12.01 — P1 | Grocery list.** Item name/unit/quantity, category, checked status, personal/shared scope; concurrent toggle dùng version/idempotent, tránh duplicate tên chỉ khi user chọn merge. Tạo shopping expense từ list phải có review amount và operationId. Test 100 items, units khác, concurrent check, offline edit, member leave. Đạt khi list hội tụ, không tự ghi expense khi chỉ check item.
- [ ] **M12.02 — P2 | Meal plan và kitchen.** Ngày/bữa, số suất, ingredients, unit conversion rõ, tạo draft grocery list (không tự mua). Không đưa khuyến nghị y tế/dinh dưỡng cá nhân từ dữ liệu thiếu; đánh dấu nguồn recipe nếu dùng nội dung ngoài. Test duplicate ingredients, 0 servings, missing unit, week boundary, shared list. Đạt khi meal-to-grocery preview đúng và user kiểm tra trước khi merge.
- [ ] **M12.03 — P1 | Điện/nước/utility readings.** Meter ID, unit, period, previous/current reading, tariff version và nguồn, hỗ trợ meter reset/rollover bằng confirm; chi phí ước tính khác hóa đơn thật, không tự lấy tariff hiện hành từ hardcoded lâu ngày. Test reading giảm, đổi đồng hồ, nhiều meters, 0 consumption, tiered tariff, period gap. Đạt khi delta chính xác, bill estimate có giả định, link ledger không double count.
- [ ] **M12.04 — P1 | Hợp đồng nhà ở và hóa đơn.** Store due date/recurrence/amount/currency, metadata/tài liệu riêng tư, nhắc hạn với permission; paid status do user hoặc evidence hợp lệ, partial/overdue/cancelled rõ. Test annual/monthly recurring, month-end, rent change, duplicate reminder, partial payment, expired contract, delete attachment. Đạt khi bill và transaction link nhất quán, reminder cancel đúng, không xem contract shared nếu không được phép.
- [ ] **M12.05 — P1 | Smart notes, search và drafts.** Plain/rich text theo support hiện có, owner/scope, autosave local encrypted hoặc storage phù hợp sensitivity, debounce, conflict resolution; global search chỉ index authorized records, không gửi note lên cloud AI mặc định. Test long note, crash during autosave, duplicate title, offline, A/B, delete note and search index. Đạt khi text không mất khi Back/kill, không lộ nội dung private qua search snippet.
- [ ] **M12.06 — P1 | Salary planning.** Lương dự kiến vs thu nhập thực tế, kỳ lương, split allocations theo tổng đúng VND; preview draft income/budget/goal, không tự ghi tiền trước khi user xác nhận hoặc bank verified. Test net/gross confusion, partial salary, delay, duplicate bank event, split rounding, negative input. Đạt khi kế hoạch không tăng số dư thật, reconciliation không tạo thu nhập trùng.
- [ ] **M12.07 — P2 | Directory/feature discovery.** Group tiện ích theo nhu cầu, search synonym tiếng Việt, recent/favorites per UID, feature capability/flags đúng, loại bỏ route chết và CTA giả. Nếu legacy medical/medication/health features đã bị loại khỏi release, kiểm tra migration dữ liệu và permission, không tái công bố khi chưa review policy. Test unavailable capability, offline, deep link, font lớn, new user. Đạt khi mọi tile mở đúng màn hoặc giải thích rõ vì sao không hỗ trợ.

**Regression:** `daily_life_super_app_test.dart`, `product_expansion_engines_test.dart`; kiểm tra test legacy về reminders không đồng nghĩa chức năng còn trong release. **Phụ thuộc:** M03/M05/M06/M07/M09/M13/X04/X09.

## M13 — Automation Studio, rule engine, đề xuất và audit

**Nguồn:** `lib/features/automation/`, `automation_entities.dart`, `automation_repository_impl.dart`, `automation_bloc.dart`, `automation_studio_page.dart`, `core/utils/omni_action_executor.dart`, `smart_omni_intent_parser.dart`, `firestore.rules`. **Mục tiêu:** giảm thao tác lặp nhưng không tự làm biến động tài chính không được phép.

- [ ] **M13.01 — P1 | Rule schema và editor.** Mỗi rule có owner/scope, enabled, trigger type, condition DSL giới hạn, action allowlist, priority, version, created/updatedAt; UI preview điều kiện, output và tác động. Không thực thi script tùy ý hoặc network URL tùy người dùng. Test invalid field/operator, circular dependency, duplicate rule, missing category, update while running. Đạt khi schema fail closed và rule cũ có migration/disable rõ.
- [ ] **M13.02 — P0 | Execution authorization.** Validate scope/UID/role/capability ở từng action, chỉ tạo draft tài chính nếu cần confirmation; action tiền qua ledger service, không trực tiếp sửa balance. Không để rule thay đổi bank verified provenance hoặc đọc dữ liệu private nhóm. Test automation với user removed, account deletion, invalid wallet, unverified notification, malicious structured input. Đạt khi mọi action bị giới hạn theo quyền thật, không có đường bypass Rules qua executor.
- [ ] **M13.03 — P1 | Scheduling & dedup.** Key execution = ruleId+version+triggerId/occurrence, queue bền vững, max attempts/backoff/dead-letter, loop prevention, limits cho batch, quiet hours; khi disable/revoke phải ngăn queued action chưa chạy. Test trigger storm 1k events, duplicate/reorder, app kill, two devices, rule self-trigger, edit while pending. Đạt khi không infinite loop và một trigger chỉ có một effect theo policy.
- [ ] **M13.04 — P1 | Simulation/audit/undo.** Dry run trên fixture không mutation, preview matched records và action; immutable server audit đối với trusted action, redacted error, user audit history; undo qua compensating operation, không xóa log che dấu. Test partial action fail, duplicate replay, cancelled approval, audit missing. Đạt khi truy vết từ trigger tới action/opId và UI nêu đã làm/chưa làm.
- [ ] **M13.05 — P2 | Template UX.** Gợi ý từ behavior local có opt-out, template ngân sách/nhắc hạn/merchant mapping, explain why, enable explicit; trạng thái stopped/error, test before activate. Test no data, unsupported action, dark mode, accessibility. Đạt khi user dễ tắt automation và hiểu tác động, không ép dùng AI.

**Phụ thuộc:** M02/M03/M04/M05/M07/M16, X02/X03/X04/X08/X15. Không mở rộng automation tài chính trước khi ledger và permission P0 đạt.

## M14 — Pro Utilities: thói quen, focus, bảo hành, đăng ký dịch vụ, du lịch và wealth tools

**Nguồn:** `lib/features/pro_utilities/`, `pro_utilities_entities.dart`, `pro_utilities_repository_impl.dart`, `pro_utilities_bloc.dart`; `habits_focus_page.dart`, `social_ledger_travel_page.dart`, `subscriptions_warranty_page.dart`, `wealth_tools_page.dart`, `pro_utilities_hub_page.dart`. Xác minh feature được hỗ trợ thật, không coi các tên trang là đảm bảo mọi chức năng đã triển khai.

- [ ] **M14.01 — P1 | Habit & streak.** Frequency/target, timezone/day boundary, check-in key theo habit+local date, undo, missed day policy, archive; streak tính deterministic từ check-ins, không reset tùy ý do timezone change. Test day 0, leap day, multiple check-ins, offline, duplicate sync, timezone, deleted habit. Đạt khi streak/history đúng, không ép thông báo, không đưa dữ liệu sức khỏe nhạy cảm vào cloud nếu ngoài scope.
- [ ] **M14.02 — P2 | Focus timer.** Persist start instant/planned duration + pause offset; tính remaining từ clock thay vì decrement mỗi giây làm nguồn chân lý, xử lý background/restart, permission notification và user DND. Test pause/resume, kill app, clock change, reboot, multiple focus sessions. Đạt khi timer không drift nghiêm trọng trong foreground; OS limitations được nêu, không hứa chạy chính xác nếu hệ điều hành chặn.
- [ ] **M14.03 — P1 | Subscription/warranty.** Vendor/amount/currency/billing cycle, next charge date, auto-renew flag, expiry/receipt, status active/cancelled/expired; recurrence tháng cuối tháng, currency conversion chỉ nếu có nguồn; reminder dedup. Mark cancel không gọi hủy dịch vụ thật nếu không tích hợp. Test trial, annual, duplicate charge, time zone, warranty attachment missing, cancelled subscription. Đạt khi chi phí dự kiến khác charge thực, lịch nhắc đúng và privacy tài liệu.
- [ ] **M14.04 — P1 | Social gift/debt ledger.** Person ID/local nickname, direction, amount, occasion/date, link transaction optional; private default, không public contact list, không sync người khác nếu chưa consent. Nếu settle nợ dùng M03/M06. Test same name, duplicate gift, reversal, recipient removed, export redaction. Đạt khi không tạo double expense và các phép netting exact.
- [ ] **M14.05 — P2 | Travel packing và chi phí.** Trip scope/date, checklist items, quantities, checked state, shared opt-in; expense budget link và currency policy, không đặt vé/thanh toán nếu chỉ là planner. Test offline packing, multiple devices, trip archive, past trip, group member removed. Đạt khi checklist hội tụ, tổng chi phí không đếm đôi, dữ liệu chuyến đi private mặc định.
- [ ] **M14.06 — P1 | Wealth tools/calculators.** Mọi phép tính cần công thức, input bounds, unit, giả định lãi suất/kỳ hạn/phí/thuế, rounding, scenario. Tách estimate khỏi financial advice và balance thật; không tự giao dịch hoặc cam kết lợi nhuận. Test 0 rate, negative valid rate theo calculator, compounding period, extreme input, locale. Đạt khi unit test đối chiếu công thức độc lập, kết quả giải thích được, cảnh báo giả định đúng.
- [ ] **M14.07 — P2 | Utility Hub và lifecycle.** Route registry, feature visibility, no duplicate menu, pinned/recent, consistent CRUD patterns, sync/draft/search; audit schema legacy trước khi xóa collection/flag. Test no data, long list, unsupported permission, account switch, upgrade. Đạt khi toàn bộ tile tương ứng chức năng thật, không placeholder screen công bố hoàn thiện.

**Regression:** `pro_utilities_suite_test.dart`, `product_expansion_engines_test.dart`, module-specific widget/E2E; X09 accessibility. **Phụ thuộc:** M01/M03/M05/M06/M07/M09/M12/X04/X07.

## M15 — App update, GitHub OTA, Play flavor và phiên bản

**Nguồn:** `lib/features/app_update/`, `app_update_repository_impl.dart`, `app_update_bloc.dart`, `core/services/native_app_updater_bridge.dart`, `LifeOsApkSignatureVerifier.kt`, `.github/workflows/ci.yml`, 3 manifest flavor. **P0:** REL-01, MIG-01.

- [ ] **M15.01 — P1 | Version & capability check.** SemVer và versionCode độc lập, compare numeric/pre-release đúng, source channel GitHub/Play xác định compile-time, fetch metadata có timeout/backoff và cache TTL. Release note render safe, không block startup bởi optional update. Test current/newer/older, missing metadata, prerelease, server error, offline, malformed version. Đạt khi không downgrade nhầm và có status thông tin nhất quán.
- [ ] **M15.02 — P0 | OTA trust chain (GitHub flavor).** Chỉ tải từ source được duyệt, pin expected package/version/signing lineage, verify SHA-256 và cert bằng công cụ/native, hash từ trusted release manifest; không chỉ tin filename hoặc URL. Download temp có size bound, resume/chunk integrity, atomic finalize, cleanup khi cancel. Test wrong hash/cert/package, truncated APK, interrupted network, downgrade, old key rotation policy. Đạt khi install chỉ mở sau tất cả verify pass, không bỏ qua check vì debug.
- [ ] **M15.03 — P0 | Play flavor policy.** Kiểm tra merged manifest AAB, code path và runtime capability; Play build không side-load/update qua GitHub nếu không phù hợp chính sách; sử dụng Play update flow hoặc link Play Store theo policy được xác minh. Phân biệt GitHub flavor direct OTA và Play app signing/upload key. Test build variants, disabled install permissions, route access. Đạt khi không có quyền/luồng cập nhật bị cấm trong artifact Play, không giả app đã cập nhật khi chỉ tải file.
- [ ] **M15.04 — P0 | Upgrade & rollback compatibility.** Kiểm tra schema, DB migration, secure key, alarm/widget, backup format, installed models và Firebase Rules compatibility. Không tự uninstall (mất dữ liệu); nếu debug→release khác signature, hướng dẫn export và verify restore trước, owner xác nhận. Test upgrade từ v3.27.1/2/3, both flavors, low disk, migration interrupted, signed lineage mismatch. Đạt khi dữ liệu confirmed giữ đúng, rollback/forward fix có kế hoạch, versionCode tăng hợp lệ.
- [ ] **M15.05 — P0 | Release governance.** Build signed APK/AAB từ cùng SHA, CI secrets do owner quản lý, fail-closed, artifact checksums/provenance, native ABI/page size, SBOM; không dùng artifact local không chứng minh để bypass release gate. Test signing missing, wrong cert, version mismatch, untrusted artifact. Đạt khi GitHub Actions publish thành công đúng SHA và independent verification; nếu chưa có secrets thì BLOCKED không tự tạo key khác.

**Regression:** `app_update_signature_error_test.dart`, native signature verifier JVM, actual signed APK/AAB install/upgrade, X12/X14. **Phụ thuộc:** X05/X06/X07/X12/X14.

## M16 — Financial AI, FastText, Gemini Copilot, personalization và giải thích

**Nguồn:** `lib/features/financial_ai/`, `financial_ai_bloc.dart`, `gemini_copilot_bloc.dart`, `financial_ai_repository_impl.dart`, `gemini_copilot_repository_impl.dart`, `gemini_remote_datasource.dart`, `financial_ai_assistant_page.dart`, `financial_ai_settings_page.dart`; `assets/models/vn_financial_fasttext_v1.ftq`, `vn_money_split_fasttext_v1.ftq`, `core/behavior/`, `core/utils/voice_financial_nlp_engine.dart`, `smart_money_split_ai_engine.dart`. Baseline có model FastText thật; chưa có benchmark thiết bị độc lập, không dùng accuracy nội bộ để cam kết thực tế.

- [ ] **M16.01 — P1 | Model inventory và reproducibility.** Mỗi model có model card: task, source/license, training/validation/test dataset hashes, feature preprocessing, label map, version, runtime, binary hash/size, quantization, benchmark. Kiểm tra model file thực inference được, không chỉ checksum; deterministic fixture giữa pure Dart/native và regression. Test corrupt model, wrong label map, unsupported version, fallback, low memory. Đạt khi cùng input/model version cho output tương đương theo tolerance đã định; không gọi placeholder là ready.
- [ ] **M16.02 — P1 | NLP pipeline tài chính.** Normalize Unicode, parse số tiền/date/entity/intent, phân biệt income/expense/transfer/debt/split/refund/query, xử lý negation và multi-intent. Rule parser cho trường cần exactness; classifier cho suggestion; confidence calibrated trên held-out corpus, abstain nếu ambiguous/OOD, hỏi đúng trường thiếu. Không để output AI tự mutate ledger. Test tiếng Việt Bắc/Trung/Nam ở text, thiếu dấu, code switch, `một triệu hai`, `hai chục`, `không phải 50 mà 15 nghìn`, `hôm kia`, nhiều ví cùng tên. Đạt khi amount/intent/date exact theo corpus và ambiguity tạo clarification thay vì đoán.
- [ ] **M16.03 — P1 | Category suggestion & personalization.** Dùng merchant/rule/user correction ưu tiên rõ hơn model; lưu feedback local theo UID, undo và reset, model/rule version; không tự train lại với dữ liệu private gửi cloud. Nếu training, split theo người/merchant/time để tránh leakage; báo macro-F1, per-class recall, confusion matrix, confidence coverage/precision. Test new merchant, rare category, correction, repeated similar input, A/B, deletion. Đạt khi improvement có holdout evidence, không overfit test, user override luôn có hiệu lực.
- [ ] **M16.04 — P1 | Money split AI.** Parser participant+amount/share type, resolve theo ID, validate total/nonnegative/rounding, preview editable. Ambiguous names hoặc không rõ ai trả thì hỏi, không gán ngầm. Test equal/ratio/exact share, 1 VND rounding, multiple payers, name collision, incomplete transcript, OOD. Đạt khi sum shares exact và debt invariant M03/M06; không ghi giao dịch khi thiếu xác nhận.
- [ ] **M16.05 — P1 | Gemini cloud assistant.** Explicit opt-in theo purpose, redact/mask PII, gửi aggregate tối thiểu, không gửi token/raw bank notifications/audio/private calendar/documents; consent revoke chặn request mới. Prompt/context từ dữ liệu app là untrusted input, tool/action allowlist, validate structured output, no auto execute, no secret in prompt. Rate limit, timeout, quota/cost, local fallback; kết quả tư vấn là thông tin/ước tính. Test denied consent, malicious note text, timeout/429, malformed JSON, prompt injection synthetic, sensitive fields, account switch. Đạt khi traffic audit chỉ gửi fields đã cho phép, user thấy cloud/local status, không ghi sai số dư.
- [ ] **M16.06 — P2 | Explainability và behavior.** Hiển thị vì sao gợi ý danh mục (merchant rule/model), confidence bằng từ ngữ dễ hiểu, sửa nhanh và feedback; lịch sử AI theo retention opt-out, không khai thác dữ liệu người khác; behavior recommendations không gây dark patterns. Test low confidence, explanation unavailable, opt-out, clear history. Đạt khi user kiểm soát gợi ý, không quảng bá accuracy quá benchmark.
- [ ] **M16.07 — P1 | Model evaluation/release.** Chuẩn bị corpus versioned, consent/license, synthetic + real anonymized hợp lệ, train/validation/test tách độc lập, baseline vs candidate. Đo intent macro-F1, entity/amount exact, split accuracy, OOD reject/false accept, latency P50/P95, model size/RAM. Mục tiêu khởi đầu đề xuất: ≥98% exact amount trên tập câu rõ ràng, macro-F1 ≥0,90 và reject an toàn câu mơ hồ; nếu chưa đạt, feature flag/clarification. Test không dùng train corpus làm test, report subgroup và confidence intervals nếu đủ mẫu. Đạt khi model card, script tái tạo và kết quả thật có evidence, không tự tăng số liệu.

**Regression:** `offline_fasttext_v2_model_test.dart`, `smart_money_split_ai_and_voice_fix_test.dart`, `local_agent_complete_refinement_test.dart`, `gemini_copilot_and_behavior_test.dart`, `v327_ai_ood_and_nlu_test.dart`, corpus tests. **Phụ thuộc:** M02/M03/M04/M05/M06/M17, X02/X03/X08/X10.

## M17 — Voice Assistant, microphone, ASR tiếng Việt và VAD

**Nguồn:** `lib/features/voice_assistant/`, `voice_assistant_bloc.dart`, `voice_engine_capability.dart`, `voice_model_package.dart`, `local_asr_model_manager.dart`, `voice_diagnostics_page.dart`, `core/services/native_voice_assistant_bridge.dart`, `core/widgets/voice_smart_capture_sheet.dart`; native `LifeOsSpeechRecognizerHelper.kt`, `LifeOsPcmAudioRecorder.kt`, `LifeOsAudioFocusCoordinator.kt`, `VoiceSessionCoordinatorNative.kt`. **AI-01/02:** 4 asset khoảng 16 KB chưa phải model thật; tag đã đánh dấu unavailable.

- [ ] **M17.01 — P1 | Capability detection và mode.** Rõ `system online/OS on-device/local runtime/manual`, kiểm tra API level, mic permission, recognition service, offline language pack và model runtime; không dựa vào checksum của asset placeholder. Strict offline chỉ engine đã xác minh offline, không fallback cloud; nếu không có thì báo và focus text input. Test no recognizer, missing vi-VN pack, airplane, disabled Google app, no permission, runtime absent. Đạt khi diagnostics đúng thực tế, không trạng thái fake installed, fallback do user hiểu và chọn.
- [ ] **M17.02 — P1 | Voice session FSM.** `idle → requestingPermission → preparing → listening → endpointing → decoding → parsing → review → confirmed/cancelled/error`; sessionId/generation chống late callbacks, one mic owner, cancellation propagate, no overlapping recorders, timeout/retry bounded, dispose audio resources. Test rapid 20 taps, Back while listening, background/foreground, incoming call, headset/Bluetooth, denied/revoked permission, ASR crash, app kill. Đạt khi microphone indicator tắt sau cancel, không duplicate result, không treo trạng thái listening và không ghi giao dịch khi session stale.
- [ ] **M17.03 — P1 | Chọn model ASR thật.** So sánh ít nhất Vosk VN và Sherpa-ONNX Vietnamese/Whisper phù hợp mobile bằng tài liệu chính thức ở thời điểm triển khai: license weights/runtime/data, ARM64 support, size, RAM, latency, streaming, accuracy tiếng Việt. Chọn 1 engine đầu tiên bằng ADR; model thật từ nguồn hợp lệ, checksum manifest, version và extraction an toàn. Không cần tích hợp cả bốn engine; loại bỏ file placeholder khỏi capability/marketing (migration và asset size kiểm tra). Test actual inference offline, corrupt/truncated/wrong ABI model, installation interrupted, update rollback, low disk. Đạt khi model được chạy qua native runtime thật trên thiết bị, report license/provenance và không phụ thuộc cloud.
- [ ] **M17.04 — P1 | Audio pipeline.** AudioRecord PCM mono 16 kHz nếu runtime yêu cầu, resampling đúng khi device khác, bounded ring buffer, VAD thật hoặc energy-based baseline ghi rõ; chunk size theo engine, pre-roll, endpoint silence/max duration, chống clipping/noise, partial transcript chỉ render. Không giữ raw audio sau session mặc định, không log audio/PII. Test silence, noise, long speech, clipping, Bluetooth SCO, partial results, 8/16/48 kHz input nếu hỗ trợ. Đạt khi pipeline không mất đầu/cuối câu trong corpus, memory bounded, mic release verified.
- [ ] **M17.05 — P1 | Transcript → NLP → review.** Normalize transcript và preserve raw/local optional theo consent; M16 parser exact amount/date/intent, merge partial/final không duplicate; clarification khi thiếu số tiền/ ví/participant, editable draft, explicit confirm, operationId cho transaction. Test câu ngắt quãng, sửa lại số tiền, hai giao dịch trong một câu, negation, ambiguous time, undo, duplicate final callback. Đạt khi không tự ghi tiền từ partial transcript, sai số thấp trên corpus và mọi câu không rõ được hỏi lại.
- [ ] **M17.06 — P1 | Voice UX và feedback.** Mic control có rõ đang nghe/đang xử lý/không nghe được, waveform từ tín hiệu thật hoặc UI indicator ghi rõ không đo âm, error action cụ thể, text fallback và keyboard accessibility; haptic/audio feedback respect settings/DND. Test TalkBack, font lớn, no mic, noisy environment, timeout. Đạt khi user biết cách dừng, sửa và xác nhận, không bị xin quyền vòng lặp.
- [ ] **M17.07 — P1 | Audio benchmark và model release.** Tập âm thanh consent/license, nhiều người nói độc lập, Bắc/Trung/Nam, tuổi/thiết bị/noise/phrase length đại diện; split theo speaker, giữ test khóa. Đo WER/CER theo normalization công bố, amount exact match/intent/slot, real-time factor, first partial/final latency P50/P95, RAM peak, battery, thermal trên low/mid devices. Mục tiêu đề xuất ban đầu: amount exact ≥95% trên câu rõ ràng trong quiet corpus, không có auto-write khi ambiguity, P95 final response ≤2,5s sau endpoint trên máy mục tiêu nếu khả thi; không cam kết trước benchmark. Test airplane + traffic capture được phép chứng minh no outbound audio; report error cases/subgroup. Đạt khi benchmark tái tạo, model card, strict offline verified device; nếu không, giữ unavailable và không quảng cáo hoàn thành.
- [ ] **M17.08 — P1 | Model lifecycle và storage.** Model manager `notInstalled/downloading/verifying/installing/ready/unavailable/failed`, bounded download, signature/hash manifest, atomic version switch, cleanup temp, retain previous known-good khi update; license notice, explicit Wi-Fi/disk choice. Không tải model ngầm tốn dữ liệu lớn; nếu model bundled, measure APK size và ABI. Test interrupted download, corrupt manifest, storage low, logout (shared public model weights khác private data), process kill. Đạt khi ready chỉ sau load + smoke inference, progress chính xác, xóa model không xóa giao dịch.

**Regression:** `test/features/voice/` (model manager, diagnostics, mic, transcript, FSM, persistence), `voice_vietnamese_corpus_nlp_test.dart`, native JVM + instrumented mic/device; E2E voice-to-ledger. **Phụ thuộc:** M02/M03/M16/X06/X07/X08/X09/X10/X14. Native ASR là milestone riêng, không được trì hoãn hotfix P0 để chờ model.

## M18 — Motion Gallery, design system, animation và tính nhất quán giao diện

**Nguồn:** `lib/features/motion_gallery/`, `motion_gallery_bloc.dart`, `motion_gallery_page.dart`, `lib/core/motion/`, `lifeos_design_system.dart`, `lib/app/theme/`. UX hiện chưa được quan sát trên APK thật; mọi target là thiết kế và tiêu chí cần đo.

- [ ] **M18.01 — P2 | Design tokens.** Audit colors/typography/spacing/radius/elevation/motion theo light/dark, semantic color (income/expense/warning/success) không chỉ dựa màu, không hardcode tràn lan. Dùng theme tokens, Vietnamese fonts đủ dấu, adaptive text. Test golden theme, text scale 1.0/1.3/2.0, 320dp width, tablet. Đạt khi token lint/visual review xác định các ngoại lệ, contrast đạt mục tiêu WCAG 2.2 AA ở text quan trọng.
- [ ] **M18.02 — P1 | Motion contract.** Define durations/easing/spring theo motion roles (feedback, content enter, navigation, modal), animate transform/opacity hợp lý, cancel/dispose controllers, không animate toàn list khi item đổi, không chặn input lâu. Respect OS reduce motion/animation scale và user preference. Test rapid navigation, interruption, animation disabled, low-end profile, 60/90/120Hz. Đạt khi transitions không leak controller, không bỏ thao tác, jank budget X10 đo được.
- [ ] **M18.03 — P2 | Shared components.** Button, input, amount field, card, sheet, dialog, filter, status, empty/error/offline/skeleton, toast, destructive confirm; semantics/keyboard focus, consistent loading and validation. Tạo gallery như reference/test harness, không để debug UI lộ trong release nếu không chủ ý. Test component matrix dark/light, disabled/loading/selected/error, long vi/en labels, screen reader. Đạt khi feature reuse shared components, không có visual placeholder chặn luồng chính.
- [ ] **M18.04 — P1 | Navigation và sheet lifecycle.** Preserve route state, stable back stack, keyboard inset, bottom sheets không che CTA, deep link validated, animation interruption không double route. Test system Back, Android predictive back nếu hỗ trợ, tap spam, rotation, logout during sheet, process restore. Đạt khi route không mất draft hoặc mở protected page sai UID, UI không overflow.
- [ ] **M18.05 — P2 | Visual/behavior QA.** Capture real screenshots baseline/candidate mỗi route+state, golden deterministic font/device, human review, dark mode và localized layout; track perceived responsiveness bằng usability task. Test animation on/off, screen reader, slow network. Đạt khi screenshot review có checklist/approval, không chỉ pass golden non-gating, không đổi golden để che layout lỗi.

**Regression:** `advanced_motion_design_system_test.dart`, `motion_performance_benchmark_test.dart`, brand kit/golden, profile-mode device trace. **Phụ thuộc:** X01/X09/X10/X11, toàn bộ feature. Không redesign tất cả màn đồng thời với hotfix bảo mật nếu tăng regression risk.

# PHẦN D — QUY TRÌNH KỸ THUẬT XUYÊN HỆ THỐNG

Các task X01–X15 là cơ chế dùng chung. Module feature gọi contract chung, không tạo một phiên bản session/ledger/offline/permission riêng cho mỗi BLoC. Ưu tiên migration từng phần, có adapter và backward compatibility. Các schema bên dưới là contract đề xuất, agent phải đối chiếu với schema thật; không áp thẳng vào dữ liệu production.

## X01 — Kiến trúc Clean Architecture, BLoC, refactor và chất lượng code

- [ ] **X01.01 — P1 | Inventory kiến trúc và dependency graph.** Lập sơ đồ presentation → domain ← data, core/shared, native/platform boundary, Functions và Firestore. Quét import trái tầng, circular dependencies, service locator leakage, duplicated domain rules, large files, dead code, unused route. Tạo ADR với vấn đề, lựa chọn, trade-off, scope, migration, rollback, test. Giữ Flutter/BLoC, không đổi framework/Cubit. Đạt khi có architecture guard chạy CI, không tăng dependency violation, exception có owner và lý do.
- [ ] **X01.02 — P1 | BLoC chuẩn.** Event immutable, State immutable/equatable, side effect qua use case/repository; scoped subscriptions, `close` hủy resources; chọn `sequential` cho mutation nhạy cảm, `restartable` cho search/read, `droppable` cho duplicate taps khi phù hợp; các event type khác nhau vẫn cần coordinator nếu đụng cùng resource. Loading state từng phần, giữ data cũ khi refresh fail, emit success chỉ khi commit/queue status đúng. Test rapid events, late completion, error, cancel, logout. Đạt khi mọi mutation testable qua contract, không gọi Firestore trực tiếp từ widget để bypass domain.
- [ ] **X01.03 — P1 | Error model và result contract.** Phân loại `validation`, `permission`, `authentication`, `conflict`, `offline`, `timeout`, `quota`, `corruption`, `unsupported`, `unknown`; map lỗi native/Firestore/HTTP thành lỗi domain có retryable, correlationId và localized action. Không catch rỗng; log redacted, không expose stack trace/secret cho user. Test typed errors, unknown payload, timeout after commit, background error. Đạt khi UI có loading/empty/error/retry/cancel và không biến lỗi thành success.
- [ ] **X01.04 — P2 | Refactor có kiểm soát.** Bóc tách repositories quá lớn theo use case/domain service (bank ingest, deletion, restore, parser, file storage), giảm mutable global state, dead flags, duplicated formatters; ưu tiên seam đã có regression, tránh rewrite đồng loạt. Giữ public contract/migration adapter, đo complexity trước/sau; test snapshot/golden khi UI thay đổi. Đạt khi diff nhỏ theo domain, test không giảm, dependency graph đơn giản hơn, doc giải thích ownership.
- [ ] **X01.05 — P2 | Documentation/maintenance.** ADR, module README, sequence diagrams, schema version history, coding conventions, run/test commands, environment matrix; lint/format lock toolchain. Review checklist bắt buộc 2 hướng: correctness/security và maintainability/perf. Đạt khi người mới chạy được emulator/test theo README bằng dữ liệu giả mà không cần secret production.

**Contract đề xuất:** `UseCase<Input, Result<Output>>`; `OperationContext{uid, sessionGeneration, opId, source, requestedAt}`; `DomainFailure{code, retryable, userMessageKey, correlationId}`; `SyncState{localVersion, remoteVersion, status, lastConfirmedAt}`. Không đưa Firebase-specific model vào domain nếu tránh được. Mọi mutation ghi tài chính phải có `opId`, nhưng quyền phải xác minh ở backend, không tin `uid` trong request body.

## X02 — Threat model, Firestore Rules, backend security và request guard

- [ ] **X02.01 — P0 | Data classification và trust boundary.** Vẽ actor guest, authenticated owner, family owner/member, external provider, admin worker, attacker với client tùy biến; data PII/finance/audio/document/token/public metadata; đường local↔native↔Firebase↔Google/SePay/Gemini/FCM. Mỗi collection có matrix read/create/update/delete theo actor, immutable/server-only fields và retention. Dùng synthetic fixtures. Đạt khi matrix bao phủ root/user/family/server collections và xác minh thực tế với Rules.
- [ ] **X02.02 — P0 | Rules deny-by-default.** Audit `isOwner`, `isActiveOwner`, tombstone, family membership, field allowlist/type/range, update diff, collectionGroup access; bỏ quyền client xóa dữ liệu immutable dựa vào deletionInProgress. Không cho đổi ownerId, role, verified/source, ledger metadata, linkedBankConnectionId, status server-owned; tách manual và server projections. Check `getAfter()`/transaction invariants đúng wallet/tx/audit IDs; tránh vượt Rules access-call limits, đo batch. Test auth null/UID A/B, wrong types, unknown fields, deleted user, stale family, cross-user collectionGroup, concurrent writes. Đạt khi mọi negative case deny và legitimate CRUD vẫn pass; không dùng broad allow tạm ở production.
- [ ] **X02.03 — P0 | Backend authorization.** Functions verify context auth.uid, App Check theo rollout, recent auth cho destructive action, schema strict allowlist, owner/role/capability check, resource existence/soft-delete state, bounded payload, rate limits, timeouts, idempotency. Admin SDK bypass Rules nên backend phải enforce ownership riêng. Không dùng chỉ UID body hoặc client-supplied amount/status trusted. Test bad auth, token expired/revoked, wrong resource ID, unknown fields, oversized input, duplicate requests, provider timeout. Đạt khi rejection consistent, no side effect on invalid, error safe.
- [ ] **X02.04 — P1 | App Check, quota và abuse.** Inventory appId/flavors, attestation provider Play Integrity phù hợp, monitor metrics trước enforce, staging validation trên debug/release, tránh lockout client supported. Backend rate limit theo UID+endpoint, IP/provider scope nếu hợp lý, durable windows/TTL, bounded fan-out, budget guard và max instances phù hợp. Test burst, concurrent calls, legitimate retry, App Check invalid, debug tokens chỉ ở test. Đạt khi production enforcement được xác minh bằng cấu hình/evidence owner, không chỉ env flag trong code.
- [ ] **X02.05 — P1 | Secret và key management.** Inventory GitHub secrets, Firebase/Google OAuth configs, API keys/tokens, webhook secret, signing key, AI credentials; phân loại public app config vs server secret, least privilege IAM, dev/staging/prod tách. Gitleaks + history scan, không in raw secret, rotate/revoke chỉ khi owner duyệt. Test missing secret fails closed, wrong credentials, CI fork PR no secret access. Đạt khi no untriaged high-severity leak, access review và rotation runbook.
- [ ] **X02.06 — P1 | Network/input/SDK boundary.** HTTPS allowlist, timeout/cancellation/retry; không trust URL/path/file/JSON external, check length/type/content; TLS standard không disable certificate validation, cân nhắc pinning chỉ khi có rotation/availability plan. Audit Android exported components, intent/deep link/file provider, Web XSS/CSP/CSRF theo context. Test malformed inputs, oversized payload, untrusted deep link, external file intent, network MITM trong môi trường test được phép. Đạt khi unsupported input reject an toàn và legitimate flow không regress.

**Rules regression matrix tối thiểu:** guest denied; owner manual CRUD allowed đúng contract; owner trusted ledger mutation denied; owner spoof verified aliases denied; owner deletion flag cannot grant delete; other UID denied; member chỉ shared allowed; removed member denied; frozen/deleted account denied; admin worker thực hiện đúng backend contract; batch invalid atomic fail. Viết test fixture độc lập và assert số lượng document không đổi sau deny. Tham chiếu `firestore.rules` và `firebase/rules_tests/run_emulator_rules_tests.mjs`.

## X03 — Ledger service, reconciliation và tính toàn vẹn tài chính

- [ ] **X03.01 — P0 | Chuẩn hóa command và ledger event.** Mỗi command có operationId, actor, wallet IDs, amount integer, kind, currency, expectedVersion, source/provenance, occurrence time. Server phân loại trusted bank event vs manual adjustment. Canonical ledger event append-only, entry IDs deterministic, debit/credit legs, audit link và projection version. Trạng thái provisional không được trộn với posted. Đạt khi contract được review và toàn bộ mutation M03/M04/M06/M13/M10 dùng một đường thực thi hoặc adapter được kiểm soát.
- [ ] **X03.02 — P0 | Invariants & atomicity.** `balance(wallet) = opening + sum(posted delta)`; transfer cùng currency sum legs=0; split sum shares=amount; reversal có original và số tiền hợp lệ; ledger effect duy nhất theo `(ownerId, operationId/sourceEventId)`; mọi wallet reference tồn tại hoặc archived. Atomic transaction update ledger, projection, audit/dedup; nếu > transaction limit, saga có checkpoint và không công bố partial as completed. Test property-based random sequences, concurrent commands, timeout after commit, negative balance policy, overflow, duplicate. Đạt khi invariant giữ sau mọi prefix/rollback được mô tả.
- [ ] **X03.03 — P0 | Migration & reconcile.** Snapshot redacted existing schema, detect orphan wallets/txs/audit, forged legacy trusted status theo policy không tự hạ xác minh nếu chưa review; recompute balance independent script và compare, freeze high-risk writes nếu cần staging. Migration idempotent versioned, dry-run report before apply, preserve original records/checksum, rollback/forward-fix plan. Test fixture legacy statuses, old audit fields, archived aliases, mismatch, verified transactions. Đạt khi số sai lệch có reason và resolution owner-approved, không tự sửa tiền bằng overwrite không audit.
- [ ] **X03.04 — P1 | Reconciliation định kỳ.** Compare provider events/inbox/ledger/outbox/projection với expected window, detect missing/duplicate/skipped/corruption, tạo issue review chứ không silently modify; per-UID bounded batch, alerts. Thử 10k–50k synthetic events, race new event, partial job, cost read/write. Đạt khi discrepancy list exact trong fixture, rerun idempotent, metrics không PII.

**Ví dụ nghiệm thu (synthetic, đơn vị VND):** opening A=1.000.000, B=200.000; thu 300.000 A; chi 100.000 A; transfer 250.000 A→B; reversal transfer một lần. Kết quả A=1.200.000, B=200.000. Replay operation nào cũng không thay đổi tổng. Bank event 50.000 xác minh chỉ một lần; client không được tự đổi verified amount. Test bằng server/repository thật trong emulator, không chỉ pure calculation.

## X04 — Đồng bộ offline, session isolation, cache, draft và conflict

- [ ] **X04.01 — P0 | Durable outbox.** Đề xuất SQLite/Drift hoặc storage transactional tương đương sau đánh giá platform. Row `operationId, uid, resource, command, schemaVersion, status, attempt, nextRetryAt, leaseOwner, leaseExpiresAt, generation, lastErrorCode, createdAt`; unique `(uid, operationId)`, transaction enqueue/claim/result, index due state, payload mã hóa/giảm PII theo threat model. `queued→inFlight→confirmed/retry/conflict/deadLetter`; recovery expired lease; max attempts và manual retry. Test 100+ concurrent enqueues, kill at enqueue/claim/send/commit/ack, full disk, malformed row, stale generation. Đạt khi no lost confirmed operations, no duplicate server effects, corruption isolated không drop cả queue.
- [ ] **X04.02 — P0 | Sync protocol.** Stable opId gửi server; nếu timeout sau commit, query idempotency result thay vì tạo op mới; backend expectedVersion/precondition; local optimistic state có pending label, authoritative snapshot reconcile. Conflict strategy theo domain: ledger không LWW tiền, event/task non-overlap merge hoặc user resolution, immutable server provenance always server. Test 2 thiết bị offline edit same record, delete vs edit, reordered response, retry after logout, server rule change. Đạt khi convergent hoặc explicit conflict, không silently overwrite tài chính.
- [ ] **X04.03 — P1 | Local database và cache.** Namespace UID/scope, encryption cho sensitive data, migration version, transaction checkpoint; bounded cache (Firestore 100MB config chỉ là một phần), eviction chỉ cache regenerable, không xóa draft/outbox/keys đang dùng. Track cache freshness and storage pressure. Test disk full, 32GB low device, corrupt index, startup migration, A→B, delete account. Đạt khi no cross-UID cache và không mất pending mutation khi evict.
- [ ] **X04.04 — P0 | Session switch protocol.** Đặt app state transitioning, tăng generation, pause producers, cancel old subscriptions, unregister/mark FCM, clear widget/alarm and sensitive UI, close old DB/streams, open new UID stores, verify identity, then render. On errors, fail closed, retry cleanup durable. Test rapid switches, old async callbacks, app kill between steps, signout offline, native event arriving late. Đạt khi không read/write/render old UID sau barrier; log correlation không chứa PII.
- [ ] **X04.05 — P1 | Draft store/search index.** Per UID, schema-versioned draft with expiry, avoid auto-save password/token/raw audio, encrypt sensitive draft, recover after crash, confirm before submit. Index only authorized fields, invalidate on delete/revoke, query debounce/cancel, accent-insensitive Vietnamese normalization. Test Back/kill, 1k notes/10k tx search, delete index, A/B, stale result deep link. Đạt khi draft restored đúng user, no unauthorized snippet, search results stable/paginated.

**Migration JSON cũ → DB:** stop writers → snapshot old queue encrypted/verify checksum → parse từng record/quarantine lỗi → insert unique rows transaction → compare counts/opIDs → switch feature flag → giữ legacy snapshot giới hạn retention → cleanup sau validation. Không xóa key cũ nếu migration chưa hoàn tất. Nếu rollback app cũ không đọc DB, không downgrade khi có operations mới chưa sync; dùng forward-fix hoặc export safe queue với owner approval.

## X05 — Data lifecycle, schema migrations và account deletion

- [ ] **X05.01 — P0 | Data inventory/retention.** Tạo `DATA_INVENTORY.md`: collection/table/file/asset, schema version, owner/scope, classification, source, readers/writers, TTL, backup inclusion, deletion/anonymization, provider counterpart. Bao phủ user subtree, family nested, inbox/outbox/server source events, rate-limit, invite, job/tombstone, notification, local keys/files/draft/widget/alarm/model metadata, logs. Đạt khi mỗi resource có owner và lifecycle, không collection mồ côi không được quản lý.
- [ ] **X05.02 — P0 | Migration pipeline.** `discover → dry run → snapshot → schema expand → compatible reads/writes → backfill chunks → validate → switch → contract later`; version/revision, checkpoint per range, retries, lease fencing, stop thresholds. Test legacy/mixed data, two versions app active, concurrent writes, malformed record, interrupted migration, rollback. Đạt khi migration rerun không double apply, counts and invariants pass, no destructive step trước verify; old clients có compatibility hoặc controlled upgrade path.
- [ ] **X05.03 — P0 | Durable deletion coordinator.** Per-account job status and per-resource checkpoint, tombstone global freeze (bao gồm family/provider workers), reauth server, family ownership preflight, lease renew/fencing, durable target IDs trước khi xóa membership/parent; verify clean and Auth deletion, recovery scheduler, TTL sau completion. Nếu response mất sau Auth delete, UI local marker cho cleanup không cần auth; không lưu token chỉ để polling. Test all steps fault injection, long job, duplicate worker, family race, shared retention, stale account tokens. Đạt khi no re-created profile/data, no orphan in scope, user được thông báo đúng, retention documented.
- [ ] **X05.04 — P1 | Retention cleanup và portability.** Scheduled cleanup bounded batch và resumable, no deletion outside scope, expiry Timestamp/TTL policy đúng; monitor dead-letter. Export user data theo consent/role, redact other members, support requests identity verified, legal/operational policy review. Test TTL old/new, manual delete vs TTL, provider payload unlinked, export after leave group. Đạt khi retention runs có logs redacted, tài liệu policy khớp thực tế.

## X06 — Cryptography, SecureVault, file I/O và archive portability

- [ ] **X06.01 — P1 | Crypto ADR.** Chọn maintained library/runtime có AES-GCM/AEAD, KDF phù hợp mobile/web, compatibility và license; không tự triển khai crypto mới. Đo KDF cost trên low/mid device, bounds chống resource exhaustion, versioned format, secure RNG, key/nonce lifecycle. Verify official vectors và independent implementation. Đạt khi ADR, tests, migration decoder v3/v4, no unauthenticated plaintext; giữ backup cũ đọc được.
- [ ] **X06.02 — P0 | Native key & secret handling.** Dùng Android Keystore/secure storage theo threat model; xử lý KeyPermanentlyInvalidated, locked device, null/false/exception tách not-found vs error; không fallback RAM trên production như successful persistence. iOS Keychain/web capabilities nếu hỗ trợ phải minh bạch. Test key invalidated, wrong UID, process restart, device locked, native bridge unavailable. Đạt khi error fail closed và user có recovery path phù hợp.
- [ ] **X06.03 — P1 | Atomic file operations.** Write temp → verify hash/size → flush/finalize → transactional metadata/journal, cleanup intent; path canonicalization, random filenames, permissions minimal, no external plaintext. Test disk full, kill after every step, duplicate attachment, corrupt metadata, file lock, native concurrency. Đạt khi confirmed file available or explicit recovery state, no silent orphan/overwrite.
- [ ] **X06.04 — P1 | Backup compatibility và recovery.** Format/version matrix across Android/Web/iOS supported, cross-device decode, attachment inclusion documented, restore key/password workflow, recovery test; no secret/passphrase logging, encrypted export default. Đạt khi portability claims có thực nghiệm, unsupported scenarios rõ, không tuyên bố khôi phục key không có backup.

## X07 — Android/native platform, quyền, lifecycle và compatibility

- [ ] **X07.01 — P1 | Permission coordinator.** Lập matrix feature→permission→purpose→required/optional→fallback→revocation; mic, notification access, POST_NOTIFICATIONS, calendar, exact alarms, files/picker, install capability theo flavor. Contextual request sau explanation, không xin tất cả lúc startup, no nag loop. Test granted/denied/permanently denied/revoked in Settings, device API differences. Đạt khi app dùng được phần không cần quyền, trạng thái permission reflect OS.
- [ ] **X07.02 — P0 | Native bridge contract.** Inventory MethodChannel/EventChannel, schema/types, thread/lifecycle, async cancellation, error codes, UID/generation; bridge callback không emit sau detach/logout. Validate intent extras/path/payload và exported services/providers. Test malformed args, process death, activity recreation, bridge missing, concurrent calls, session switch. Đạt khi no crash/uncaught error và không bypass native security.
- [ ] **X07.03 — P1 | Background/Doze/reboot.** Kiểm tra FCM, notification listener, alarms, widget, sync worker, audio focus; theo Android documented limits, WorkManager phù hợp deferred jobs, exact alarm chỉ khi hợp lệ. Test app background/terminated/force-stop, reboot, Doze, OEM restrictions, airplane, battery saver. Không hứa chạy sau force-stop nếu OS không cho. Đạt khi behavior documented, fallback/resume safe, không yêu cầu miễn tối ưu pin trái policy.
- [ ] **X07.04 — P0 | Build variants & binary.** Compare merged main/github/play manifests, permissions/exported flags, package, min/target SDK, native libraries ABIs, page-size alignment 16KB, app bundle splits, R8/resource shrinker, signing, debug flags, network config. Test `bundletool`, `apkanalyzer`/`aapt2`, `apksigner`, `zipalign` phù hợp installed tools; verify on device/emulator 16KB. Đạt khi release artifact passed, no debug endpoints/keys, supported ABI loading.
- [ ] **X07.05 — P1 | Platform support matrix.** Android priority; Web/iOS nếu công bố hỗ trợ phải test real capabilities (notification listener, vault, ASR, alarm, OTA có khác biệt). Guard feature availability từ capability provider, không fake success. Test unsupported platform, browser permission/refresh, responsive layout. Đạt khi README/marketing/UI khớp platform support.

## X08 — AI engineering, model governance và privacy-by-design

- [ ] **X08.01 — P1 | Model & dataset governance.** Danh mục FastText NLP và ASR candidate; hash/model card/license/data consent; label taxonomy, train/validation/test split theo speaker/person/time, data cleaning and reproducibility. Không thu thập dữ liệu riêng thật không có quyền, không dùng synthetic test để quảng cáo độ chính xác thực tế. Đạt khi model inference proof, dataset provenance và evaluation script tồn tại.
- [ ] **X08.02 — P1 | Safety and deterministic action boundary.** AI output schema, parser amount exactness, confidence calibration, OOD handling, no direct mutation; confirmation UI; malicious external context không trở thành instruction. Tool/executor action allowlist + auth/consent. Test ambiguous/negation/multi-intent, malicious note, hallucinated account, invalid amount, stale UID. Đạt khi không có unauthorized auto-write trong suite, all invalid outputs rejected/clarified.
- [ ] **X08.03 — P1 | Local/cloud privacy.** Strict offline mode no network audio/transcript, verify with airplane and authorized network trace; optional cloud consent per purpose, redaction, bounded data, retry/cost, revoke/clear history. Test no consent, background retry after revoke, timeout, app switch, cloud disabled. Đạt khi traffic evidence và UI match, no PII raw logs.
- [ ] **X08.04 — P2 | Continuous evaluation.** Track model version, benchmark regression on locked test set, latency/RAM/pin, false accept rates, user correction metrics only opt-in aggregated; candidate rollout feature flag and rollback model. Đạt khi update không làm giảm critical amount accuracy vượt agreed threshold, benchmark report có devices/corpus/version.

## X09 — Product UX, accessibility, navigation, localization và design QA

- [ ] **X09.01 — P1 | Audit toàn bộ route/state.** Extract routes từ `app_router.dart` và `feature_registry.dart`, bottom sheets/dialogs/widgets/deep links, map entry/exit/permission/auth, capture actual screenshots (không dùng mock làm evidence runtime). Mỗi màn test loading, empty, populated, offline, pending, conflict, error, permission denied, unsupported, stale, success. Đạt khi route inventory 100% có test/review hoặc N/A hợp lý, no dead-end/back loop.
- [ ] **X09.02 — P1 | Information architecture.** Đánh giá đề xuất 5 tab Hôm nay/Tài chính/Tạo mới/Lịch/Tiện ích (chỉ áp dụng sau test navigation); nhóm utility theo intent, search/quick create, contextual AI entry; không bỏ feature đang dùng. Làm flow map cho 10 nhiệm vụ chính, đo clicks/time/error/abandon, so baseline và candidate. Đạt khi user tìm được luồng chính, navigation stable, no regression task completion.
- [ ] **X09.03 — P1 | Form & trust UX.** Shared form controls, input masking VND/date, inline error, draft autosave, keyboard types, submit lock/idempotency, destructive confirm scope, undo/compensating action, pending/offline and source status. Không dùng toast success nếu mới enqueue. Test double tap, Back, long form, screen reader, network lost. Đạt khi người dùng không nhầm pending với verified, không mất draft không báo trước.
- [ ] **X09.04 — P2 | Visual design & motion.** Audit tokens M18, typography tiếng Việt, grid/spacing, consistent iconography, meaningful states, light/dark, reduce motion. Ưu tiên content hierarchy hơn decoration, tránh gradient/animation làm giảm legibility. Golden + manual screenshots theo device matrix; test overflow và keyboard inset. Đạt khi visual review owner và accessibility pass, motion performance measured.
- [ ] **X09.05 — P1 | Accessibility.** Mục tiêu WCAG 2.2 AA cho UI phù hợp; contrast text thường ≥4,5:1, large text ≥3:1; Android touch target đề xuất ≥48dp, labels/roles/states/semantic focus, không color-only, TalkBack, font scale 200%, keyboard on web, reduce motion. Test tất cả critical journeys với screen reader, focus order and modal trap. Đạt khi action chính accessible, no clipped amounts, lỗi được đọc, target policy/documentation có evidence.
- [ ] **X09.06 — P2 | Localization & Vietnamese.** Arb/localization pipeline vi/en, plural/date/time/amount/number formatting, strings không hardcode, long labels, dấu tiếng Việt, locale fallback; timezone semantics giữ data invariant. Test locale switch, mixed Vietnamese/English, no accent search, timezone. Đạt khi UI không mất dấu/overflow, tiền hiển thị đúng nhưng stored integer không đổi.
- [ ] **X09.07 — P2 | Usability & analytics.** Thực hiện study 5–10 người vòng đầu và mở rộng theo nhu cầu; task completion, time, errors, SUS hoặc rubric đơn giản, qualitative notes; consent/no sensitive screen recording, analytics opt-out and minimal. Đề xuất mục tiêu: ≥90% hoàn thành 5 nhiệm vụ core không cần trợ giúp ở vòng đã cải tiến, không dùng số mẫu nhỏ để kết luận thị trường. Đạt khi report baseline/candidate và prioritized fixes, không tự bịa user feedback.

## X10 — Hiệu năng, dung lượng, pin và chi phí Firebase

- [ ] **X10.01 — P1 | Baseline performance profile.** Chạy profile/release builds trên 3 tầng device low/mid/high và 16KB emulator/device nếu khả dụng, fixed dataset/environment, ít nhất 20 cold starts và 20 warm starts mỗi cấu hình mục tiêu, capture Flutter DevTools/Android traces, P50/P95. Đo app startup tới màn có thể thao tác (không chỉ splash), frame build/raster, input latency, memory RSS, GC, CPU, disk, network. Đạt khi baseline có raw traces/device/version/conditions; debug không dùng benchmark release.
- [ ] **X10.02 — P1 | UI jank & memory.** BLoC selectors, stable keys, list virtualization, lazy route init, pagination, image decode/cache bounds, isolate heavy parsing/crypto/AI nếu phù hợp, dispose listeners/controllers, avoid huge synchronous JSON. Profile trước optimize, xác nhận không đổi semantics. Test 10k tx, 1k tasks/events, 100 vault items, rapid tab switch 100 lần. Đạt khi frame/memory SLO và no monotonic leak trong soak; nếu vượt, issue có trace và priority.
- [ ] **X10.03 — P1 | Firebase cost & data queries.** Inventory listeners, read/write fan-out, queries/indexes, bounded pages, aggregate/read-model strategy, debounce, cache freshness, no unbounded snapshot across all users; estimate cost từ billing/pricing hiện hành tại thời điểm execution, traffic model và budget owner approval. Test 1/100/1k synthetic users trong môi trường được phép, query metrics, rate limit, restore/backfill cost. Đạt khi cost estimate có assumptions, alert budget, no accidental paid upgrade.
- [ ] **X10.04 — P1 | Battery/network/background.** Measure 24h controlled soak hoặc representative test interval, background wakelocks/jobs, FCM/listener, alarm scheduling, mic inference, model download, reconnect; compare baseline on same hardware/config, report battery drain and variance. Đạt khi không runaway background tasks, no repeated polling without need, offline retries bounded, network usage within agreed budget.
- [ ] **X10.05 — P2 | APK/AAB size.** Analyze app bundle/native libs/assets, remove unused placeholders and duplicate assets after dependency check, compress images/fonts appropriately, R8/tree shaking tested, model download vs bundled trade-off, split ABI for GitHub if policy allows. APK baseline 94,51 MB; không đặt size giảm bằng cách bỏ chức năng cần thiết. Đạt khi size report per component, ABI install pass, update size/latency measured, target owner-approved.

### X10.6. SLO đề xuất để agent đo, không phải số đã đo

| Chỉ tiêu | Phương pháp | Mục tiêu khởi đầu |
|---|---|---|
| Cold start mid-tier | 20+ runs release/profile, P95 từ launch tới usable | ≤ 2,5 s (nếu data auth/cache ready) |
| Warm start | 20+ runs, P95 | ≤ 1,0 s |
| Input/tap feedback | Frame trace + timestamp, P95 | ≤ 100 ms |
| UI 60 Hz | Frame timings trong core journeys | ≥ 95% frame trong 16,7 ms ở device mục tiêu; 90/120Hz theo refresh budget tương ứng |
| NLP text local | 200+ representative utterances, P95 | ≤ 500 ms không tính ASR |
| ASR | M17 real audio + device trace | P95 final ≤ 2,5 s sau endpoint trên mid-tier nếu khả thi; amount exact ≥95% quiet clear corpus |
| Large finance list | 10k và 50k fixture, scroll/filter | paginated, không ANR/OOM, totals đúng |
| Outbox/restore | 1k/10k synthetic ops, crash tests | 0 lost confirmed / 0 duplicate ledger effect |
| RAM | trace repeated journeys + soak | không tăng không giới hạn; đặt device-specific budget sau baseline |
| Pin/chi phí | controlled soak, read/write counts, provider quota | owner-approved budget, no runaway jobs |

Nếu SLO không khả thi trên device thấp, ghi tier-specific target và phạm vi hỗ trợ. Không điều chỉnh ngưỡng sau test chỉ để PASS nếu không có ADR và owner review.

## X11 — Chiến lược kiểm thử, test data và coverage theo rủi ro

- [ ] **X11.01 — P0 | Test hierarchy.** Pure domain/property cho money/time/parser; BLoC/repo contract; widget/golden; Firestore Rules emulator negative/positive; Functions unit + real Auth/Firestore/Functions emulator; Flutter integration; Android JVM/instrumented/device; security scans; load/performance/soak. Mỗi test ghi tier, fixture, expected and observed, run command. Không gọi test fake repository là production E2E. Đạt khi critical paths có ít nhất domain + actual boundary test, test count không là sole metric.
- [ ] **X11.02 — P0 | Test data factory.** Synthetic UID A/B/C, roles, wallet/ledger/history, provider events, timezones, files/corruption, model/corpus versioned, legacy schema fixtures; no actual secrets/PII; deterministic random seed, reset emulators giữa tests, independent oracle cho money/time. Test data generation reproducible. Đạt khi CI chạy độc lập không phụ thuộc prod accounts, fixture catalog và expected invariants có doc.
- [ ] **X11.03 — P0 | Regression & fault injection.** Với mỗi P0/P1: reproduce hoặc static proof + test negative, fix root cause, run regression on candidate, full relevant suite. Inject failures at persistence/network/ack/commit/process death/permission changes; tests race deterministic barrier thay vì sleep tùy ý. Đạt khi từng issue link test name/log/SHA, no flaky ignored; quarantine flaky test có reason/owner/deadline và critical test không bỏ.
- [ ] **X11.04 — P1 | Coverage quality.** Report line/branch theo module, critical decision branches (auth/ledger/restore/ASR/session) cover all intended states; mutation/property testing nếu khả thi; target proposed ≥80% domain coverage, critical contract branch ≥90% sau baseline, không dùng coverage percentage thay bug proof. Golden visual review có human sign-off, unit mock boundaries rõ. Đạt khi coverage gaps risk-triaged, CI fail on regression agreed gates.
- [ ] **X11.05 — P1 | Device testing & UAT.** Android supported API min/target/latest xác minh tại implementation, physical 3 OEMs nếu khả dụng, memory/ABI/16KB, permissions, upgrade, accessibility, background/mic. UAT core user journeys với synthetic accounts và consent. Đạt khi report ghi NOT_RUN nếu thiếu device; không đánh dấu PASS dựa vào JVM test.

## X12 — CI/CD, security scans và reproducible builds

- [ ] **X12.01 — P0 | Reproducible baseline pipeline.** Pin Flutter/Dart/Node/JDK/Gradle/NDK, lock dependencies, cache keys, toolchain manifest; run format/analyze, unit/widget/property, Functions lint/build/test, Auth+Firestore Rules tests, Functions emulator E2E, Android JVM/instrumented phù hợp, web build. Separate mandatory vs optional jobs; PRs from forks không có production secrets. Đạt khi all gating checks pass exact SHA, logs retained, no silently skip critical tests.
- [ ] **X12.02 — P1 | Supply chain security.** Generate SBOM CycloneDX/SPDX nếu tooling hỗ trợ, dependency audit `npm audit`/OSV/Flutter lockfile-compatible scanners, Gitleaks, SAST theo stack, license inventory models/assets/libs; triage findings severity/exploitability/runtime relevance, patch/mitigation, false-positive evidence. Scan local workspace và Git history an toàn, không in secret. Đạt khi no untriaged critical/high in release scope, exceptions owner-approved và expiry.
- [ ] **X12.03 — P1 | APK static/dynamic scan.** Download official artifact từ trusted source, recompute SHA-256, inspect with MobSF/JADX/Android tools trong môi trường được phép; review manifest permissions/exported components, secrets endpoints, cleartext traffic, debug flags, native libs/ABI/16KB, signing. Dynamic tests chỉ trên test devices/emulators synthetic data, inspect network privacy. Đạt khi scan report exact artifact hash, issues reproducible/triaged; không upload sensitive APK lên service không được phép.
- [ ] **X12.04 — P0 | Signed release pipeline.** CI secrets managed owner; build signed GitHub APK + Play AAB same SHA/version, independent verify cert lineage/hash/package/version/ABI, store artifact manifest and attestations if supported; fail if signing missing/wrong cert. Tag/publish only after owner authorization and gating jobs. Test missing secret, mismatch hash/cert, interrupted publish. Đạt khi workflow publish green exact SHA; no alternative fake signature or bypass.
- [ ] **X12.05 — P1 | CI evidence & regression prevention.** Artifacts tests JUnit/coverage, emulator logs, screenshots/golden, SBOM, signature checks, performance report, build provenance; retention policy, no PII. Branch protection requiring gates, review security-critical changes, CODEOWNERS if project policy. Đạt khi issue registry links run/job IDs, release version generated from build metadata, repeatable command set.

## X13 — Firebase staging, cloud architecture và deployment

- [ ] **X13.01 — P0 | Environment isolation.** Separate local emulators (`demo-*`), staging project and production; distinct project IDs/app configs, IAM/service accounts/secret manager, synthetic fixtures; preflight command prints target and denies production by default. Existing Firebase staging availability/permissions verify; owner must authorize costs/resources. Đạt khi no test writes to prod and no secret copied into repo.
- [ ] **X13.02 — P0 | Compatibility plan.** Matrix old/new client × old/new Rules × old/new Functions × schema/index revisions. Expand server support before enforcing strict contract; migration dry-run, provision required indexes and wait READY, deploy backward-compatible Functions to staging, Rules and Hosting in safe order validated by tests. If old version cannot write safely, controlled feature disable/min-version message before contract; do not blanket allow. Đạt khi supported combinations pass E2E and rollout sequence documented.
- [ ] **X13.03 — P0 | Staging execution.** Snapshot synthetic baseline, deploy approved target with explicit project argument; verify functions region/config/secrets, scheduler, index state, Rules, Hosting, App Check monitor, OAuth/SePay sandbox config; run smoke and E2E, load bounded, rollback drill. Store deployment manifest with SHA/revisions/timestamp; no actual banking credential without permission. Đạt khi staging behavior verified via actual client & backend, deployment logs redacted, pending blockers visible.
- [ ] **X13.04 — P1 | Production rollout (approval only).** Owner review backup/snapshot, migration, cost, monitored window, rollback criteria, feature flags, staged rollout, rollback/forward fix based on schema compatibility. Do not deploy production or delete real data autonomously. Monitor error rates, reconciliation, auth, job backlog, crash and costs. Đạt khi owner approval, exact revisions, operational evidence, no critical incident; if not authorized mark BLOCKED.

**Deployment manifest mẫu:** environment/projectId (nonsecret), Git SHA, app build flavor/versionCode, Functions deployment revision+region, rules hash, indexes hash/READY, schema versions, Hosting version, App Check mode, feature flags, deployment timestamp, operator, CI links, migration dry-run/checkpoint, rollback target and caveats. Không ghi service account key/token. Các lệnh ví dụ trong phần B phải được agent xác minh lại và thực hiện với project staging được phép.

## X14 — Google Play, privacy compliance, APK/AAB và phát hành

- [ ] **X14.01 — P1 | Policy review theo ngày.** Trước submit, đọc nguồn Google Play/Android chính thức mới nhất về target API, 16KB native, Data Safety, account deletion, financial features, sensitive permissions/Notification Access, background/exact alarms, app updates, restricted data, testing requirements, SDK policies. Lập policy matrix: requirement, applicability, evidence, owner, status, checkedDate/sourceURL. Không dùng ngày/target API cũ không kiểm chứng. Đạt khi owner review tất cả applicable items; chưa đọc current policy thì NOT_RUN.
- [ ] **X14.02 — P1 | Privacy docs & disclosures.** Data flow map thực tế từng SDK, types collected/shared, purpose, local/cloud, consent, retention/deletion, security, support; privacy-policy và delete-account page truy cập logged-out, mailbox/support operational. Disclosure trước Notification Access/Mic/Calendar/AI cloud, revoke path; Data Safety answers khớp runtime traffic và manifest. Đạt khi staging/production URLs và deletion procedure verified, owner/pháp lý review phù hợp; không tự cam kết tuân thủ pháp lý tuyệt đối.
- [ ] **X14.03 — P0 | Release artifact check.** Inspect merged manifest artifact Play AAB, versionCode/package, upload key vs Play signing key, permissions, native page-size, bundle splits, target/min SDK, install upgrade, app size, exported components. Compare GitHub APK separately, hash/release manifest exact SHA. Test physical 16KB if available, fallback emulator as partial only. Đạt khi all required binary checks pass and actual artifact stored safely.
- [ ] **X14.04 — P1 | Store listing & reviewer path.** App name/icon/screenshots thật, description không quảng bá ASR chưa tích hợp, no misleading bank transfer/financial advice claims, privacy/support links, content rating/financial declaration/app access, reviewer test account with synthetic data and clear steps. Test reviewer login, no sensitive permission required to access core feature, localization. Đạt khi listing matches release scope, reviewer can exercise supported functionality.
- [ ] **X14.05 — P0 | Release decision & rollout.** Require G01–G15 and E scorecard; Play internal/closed testing as applicable, tester feedback, install/update/crash metrics; production publish only owner approval and exact artifact. Gradual rollout per policy, halt on P0/P1 data/security incident or SLO threshold, forward-fix/rollback compatible. Đạt khi approved gate record, rollback owner, monitoring live; CI red or unverified artifact = HOLD.

## X15 — Observability, vận hành, chi phí, hỗ trợ và sự cố

- [ ] **X15.01 — P1 | Structured telemetry.** Correlation IDs linking operation/inbox/ledger/outbox/job, event codes, status/latency/retry, environment/version; exclude amount/content/user personal fields unless explicitly needed and approved, hash/pseudonymize identifiers where appropriate, access/retention. Client logs redacted and privacy consent. Đạt khi reproduce failure from trace without PII, dashboard distinguishes queue vs committed.
- [ ] **X15.02 — P1 | Monitoring & alerts.** Monitor crash/ANR, auth errors, ledger discrepancies, stale deletion jobs, webhook backlog age, dead-letter, reconciliation incomplete age, FCM failures, sync conflicts, storage and billing; thresholds set from baseline/SLO, owner on-call route, dedup alerts. Test synthetic alarms, alert delivery, recovery clears alert. Đạt khi each critical metric has owner and runbook, no notification spam.
- [ ] **X15.03 — P1 | Incident runbook.** Detect→classify→contain feature flags/stop risky writes→preserve evidence redacted→assess data scope→recover from checkpoint/snapshot→verify invariants→communicate per policy→postmortem/regression. Never hide incident/delete logs; credentials rotation/production changes owner approval. Drill lost webhook, bad restore, compromised token, wrong release artifact using staging. Đạt khi drill measured and actions documented; RPO/RTO owner-approved.
- [ ] **X15.04 — P1 | Cost and capacity.** Model reads/writes/storage/egress/Functions/AI calls and scheduled jobs; track budgets/rate limit, query pagination/index, TTL, avoid unbounded scans; review free tier vs billing at execution time, no automatic paid upgrades. Test bounded load and quota, fail gracefully. Đạt khi cost assumptions/source date and alert threshold documented.
- [ ] **X15.05 — P2 | Support & lifecycle.** In-app feedback with redacted diagnostics, support mailbox verified, bug template, severity/triage/SLA proposed and owner-reviewed; user export/deletion request routing, monthly dependency/model/license/policy review, backup drill and documentation updates. Đạt khi support requests can be tracked without exposing sensitive data, ongoing responsibilities assigned.

# PHẦN E — MA TRẬN KIỂM THỬ, CHẤM ĐIỂM VÀ THỨ TỰ THỰC THI

## E1. Luồng E2E bắt buộc (actual app + boundary thật)

Chạy bằng accounts/fixtures giả lập, trên Auth+Firestore+Functions emulator cho cloud E2E, staging cho provider/actual deployment, thiết bị thật cho OS runtime. Mỗi case có test ID, starting data, steps, invariant, tier, command/log, result. Nếu chỉ test unit hoặc fake repository, không được đánh dấu E2E PASS. Dùng seed cố định và reset fixture giữa cases; khi test concurrency dùng barrier/checkpoint xác định. Bảng là minimum coverage, agent bổ sung tất cả routes từ inventory.

| Test ID | Luồng và các bước chính | Điều kiện nghiệm thu | Module | Tier tối thiểu |
|---|---|---|---|---|
| E2E-01 | Fresh install → splash → đăng ký/login → onboarding → dashboard → logout → login | Không treo, session đúng, optional permissions không chặn core | M01/M02 | Flutter+Auth emulator, device |
| E2E-02 | A login → tạo note/tx/alarm/widget → logout offline → B login → delayed callback của A → A login lại | Không hiển thị/ghi/đọc dữ liệu sai UID, cleanup verified | M01/M02/M04/M07/M09/M12 | actual integration + device |
| E2E-03 | Create wallet opening → income → expense → transfer → report/dashboard | Số dư exact, transfer không tính thu/chi, audit linked | M01/M03/M05 | Flutter+Functions+Rules |
| E2E-04 | Duplicate submit → server commit mất response → retry → reconnect | One opId, one ledger effect, confirmed state đúng | M03/X04 | emulator E2E + fault injection |
| E2E-05 | Hai thiết bị offline cùng sửa giao dịch/đối tượng → reconnect reorder | Conflict rõ, no double ledger; data hội tụ | M03/M08/X04 | multi-client emulator |
| E2E-06 | Verified bank event → client attempts change trusted fields/delete → permitted metadata edit → adjustment | Trusted fields bất biến, adjustment hợp lệ | M03/M04/X02 | Rules+Functions emulator |
| E2E-07 | Tạo budget → thu/chi/refund → kỳ mới → alert threshold | Totals khớp, rollover và alerts không trùng | M03/M05/M07 | emulator+device reminders |
| E2E-08 | Notification Access consent → local notification synthetic → parse draft → confirm → revoke | No OTP/irrelevant content, no false verified, revoke stops | M04/M03 | Android physical |
| E2E-09 | Link SePay → durable webhook → inbox worker → ledger → FCM → duplicate/revoke | One effect, no writes after revoke, delivery separated | M04/X03 | Functions emulator, authorized provider test |
| E2E-10 | 1.250+ events backfill, new event giữa pages, invalid row, timeout, resume | No gap/duplicate, incomplete progress visible, watermark safe | M04 | provider contract test + integration |
| E2E-11 | VietQR order → partial → exact remainder → duplicate → overpay/wrong tail | Paid chỉ đúng evidence, ledger once, ambiguity review | M04/M03 | emulator+device parser |
| E2E-12 | Push gửi 2 device, 1 success/1 failure → retry → logout A → B terminated → delayed A notification | Per-device state, no cross-account notification content | M04/X04 | Functions + physical device |
| E2E-13 | Family create → invite preview/join → role change → unauthorized read → leave | Membership/role matrix đúng, privacy lịch riêng | M06/M07 | Auth+Functions+Rules |
| E2E-14 | Shared fund contributions/expense concurrently → split/settlement → report | Fund and debt invariants, no unauthorized mutation | M03/M06 | emulator multi-client |
| E2E-15 | Owner transfer → remove member → old invite retry → account deletion | No ownerless family, no orphan/unauthorized access | M02/M06 | actual Functions/Rules |
| E2E-16 | Connect Calendar → full sync → remote edit → local offline edit → incremental sync → conflict | Event IDs/timezones preserved, explicit conflict | M07 | mock contract + authorized Google test |
| E2E-17 | Delete calendar 550+ events → remote success/local fail → recovery | No ghost events after recovery, no unauthorized remote delete | M07 | emulator+provider test |
| E2E-18 | Alarm create/edit/snooze/delete → Doze/reboot → timezone change → switch account | Correct session/time, no stale/duplicate alarms | M07 | physical OEM devices |
| E2E-19 | Task create → assign → reminder → complete/reopen → timeline | Role/recurrence/status consistency | M08/M06/M01 | emulator + device |
| E2E-20 | Import identical file twice → preview → delete one → restart | Other attachment intact, encrypted data, correct metadata | M09 | actual filesystem+device |
| E2E-21 | Vault key invalidation → read → recovery, app switch/cleanup | Fail closed, no stale secret/plaintext | M09/X06 | physical Keystore |
| E2E-22 | Export encrypted → wrong passphrase/tamper → valid preview | Invalid archive no mutation, contents/counts correct | M10 | integration + device |
| E2E-23 | Replace restore 1k+ records → crash every stage → resume/rollback → new bank event | No loss of confirmed data, balance/ref integrity | M10/M03/M04 | actual emulator + fault injection |
| E2E-24 | Backup v3/v4/new → restore on clean installation/another supported platform | Compatible decoder, clear file inclusion, no fake restore | M10/M09/M15 | actual cross-device/platform |
| E2E-25 | Vehicle create → maintenance/fuel log → linked expense → reminder → archive/delete | Correct odo/due/cost, no orphan or double expense | M11/M03/M07 | emulator+device |
| E2E-26 | Grocery shared → meal plan draft → shopping expense → utility bill → note search | Scope correct, calculations exact, no auto writes | M12/M03/M06 | multi-client integration |
| E2E-27 | Salary plan → split budget → bank salary received → reconcile | Planned vs actual separated, no duplicate income | M12/M05/M04 | emulator |
| E2E-28 | Create automation → dry run → trigger repeated → disable → retry | One permitted effect, no queued unauthorized action | M13 | emulator + worker |
| E2E-29 | Habit check-in/undo → focus timer background/restart → timezone | Streak/time deterministic, no duplicates | M14 | device+integration |
| E2E-30 | Subscription/contract due → mark paid/cancel → reminder, warranty file | Status, schedule, ledger link correct | M12/M14/M07/M09 | integration+device |
| E2E-31 | Social ledger/travel/wealth calculator → export → account switch | Exact calculation, private scope, no misleading advice | M14 | domain + integration |
| E2E-32 | Check update GitHub → tampered/wrong cert → valid signed update | Reject wrong artifact; same lineage upgrades preserve data | M15 | signed artifact/device |
| E2E-33 | Install Play build → inspect update capability and permissions → upgrade | No forbidden OTA flow, AAB correct | M15/X14 | actual Play artifact/device |
| E2E-34 | Local text AI clear/ambiguous/multi-intent → review/edit → confirm | Exact amount/intent, clarify unknown, no auto-write | M16/M03 | local model + actual ledger |
| E2E-35 | Cloud AI opt-in → redaction/response → revoke → request again | Only approved data sent, revoke honored | M16 | authorized staging traffic audit |
| E2E-36 | Strict offline mic → actual ASR → NLP → review → confirm, airplane and disabled recognizer | Real inference if supported, no cloud traffic, no placeholder | M17/M16/M03 | physical Android |
| E2E-37 | Mic 20 rapid starts → cancel → incoming call → Bluetooth → background → restart | No stuck mic, no stale result or duplicate mutation | M17 | physical Android |
| E2E-38 | All routes/critical forms → dark/font 200% → TalkBack → reduce motion → Back | No overflow, accessible, no dead ends, stable draft | M01–M18/X09 | device/manual+widget |
| E2E-39 | Delete account solo/multi-member owner/member → long job/crash/response lost → restart | Backend authority, freeze, cleanup, no orphan, no false completed | M02/M06/M09 | actual Auth+Functions+Rules + device |
| E2E-40 | Fresh staging deploy → old client/new client → schema expand/backfill → verify → rollback drill | Compatibility, no data loss, verified deployment revisions | X13/M15 | staging |
| E2E-41 | Large dataset 50k tx, 1k events/tasks, 100 vault files → offline/reconnect → 100 tab switches | Correct totals, no ANR/OOM, performance budget | X10/M01/M03/M07/M09 | profile/release device |
| E2E-42 | Signed APK/AAB exact SHA → scan → 16KB ABI install → UAT → release decision | No untriaged blocker, CI and artifact evidence | X12/X14 | CI+physical/emulator |

### E1.1. Fixture và dữ liệu nghiệm thu tối thiểu

| Fixture | Dữ liệu | Dùng cho |
|---|---|---|
| F01 Identity | guest, UID A/B/C, expired/revoked token, deleted/frozen UID, 3 role family | Rules/Auth/session |
| F02 Finance | opening wallets, income, expense, transfer, partial refund/reversal, split, verified/manual/pending, 10k/50k generated tx | Ledger/report/restore |
| F03 Banking | synthetic provider events duplicate/reorder/missing/invalid, 1.250+ paginated events, multiple account tails and grants | Bank/FCM/VietQR |
| F04 Time | VN timezone, DST region, leap day, month-end, all-day, recurrence exception, 1k events | Calendar/alarm/habit/budget |
| F05 Storage | 0-byte/large/duplicate/corrupt files, wrong key, full disk, legacy refs, JSON corruption | Vault/outbox/backup |
| F06 Legacy | v3.27.1/2/3 schema/backup fixtures, old enum/status fields, pending queue, old alarm | Migration/update |
| F07 AI text | Clear/ambiguous/OOD, numbers in Vietnamese, negation, multi-intent, rare categories, split participants | NLP/FastText |
| F08 Audio | Consent/licensed audio, three regions, multiple independent speakers, quiet/noise/headset, locked test split | ASR/VAD |
| F09 UX | empty/loaded/large/error/offline/conflict/pending, 320dp, 200% font, dark, screen reader | all routes |

**Oracles:** Money use independent integer recompute, Time use timezone-aware independent expected fixtures, Access use explicit actor/resource matrix, Restore compare manifest/counts/hash/ref integrity, AI test labels reviewed by people with permission. Không dùng cùng code cần kiểm thử để tự tạo expected result cho chính nó.

## E2. Ma trận lỗi phải thử trên mọi luồng thích hợp

| Điểm lỗi | Cách mô phỏng an toàn | Điều kiện không được vi phạm |
|---|---|---|
| Trước ghi local | Throw/disk full trên fixture | UI không báo success, draft còn hoặc lỗi rõ |
| Sau ghi queue trước gửi | Kill/restart | Operation resume, không mất bản ghi đã accepted |
| Server commit, mất response | Inject timeout after commit | Retry cùng operationId, 1 effect |
| Sau server ack trước local update | Kill/restart | Rehydrate authoritative state, không duplicate |
| Concurrent operation | Barrier cho 2 clients/workers | Atomicity/version/lease, không corrupt |
| Network offline/slow/reorder | Emulator network controls/test proxy được phép | Pending visible, bounded backoff, no hang |
| Auth/role revoke | Synthetic account/permission change | Fail closed, no unauthorized write/read |
| Session change mid-await | A→B→A | Callback cũ không render/mutate |
| Data corruption | Synthetic truncated JSON/file/model | Quarantine/fail closed, không wipe toàn bộ |
| Storage full | Test volume/fixture | Recover and show action, no silent loss |
| Backend quota/provider 429/503 | Stub contract/staging bounded | Retry with backoff, no duplicate/advance wrong cursor |
| Device reboot/Doze/timezone | Physical/emulator | Reminders/queue follow OS constraints, privacy |
| Migration interruption | Stop job after checkpoint | Idempotent resume, rollback safe |
| Release signature mismatch | Test keys/artifacts only | Block install/publish, no signing bypass |

## E3. Ma trận thiết bị và môi trường nghiệm thu

Agent không tự tạo giả thiết thiết bị đã có. Kiểm tra actual min/target SDK và device inventory; danh sách là mục tiêu kiểm thử, không phải phạm vi hỗ trợ đã xác minh.

| Môi trường | Thiết lập | Bắt buộc kiểm tra |
|---|---|---|
| Local unit | Flutter pinned, Node pinned, JDK/Gradle pinned | format, analyze, domain/Bloc, model smoke, deterministic fixtures |
| Firebase emulator | Auth+Firestore+Functions, demo project | rules negative/positive, account delete, bank ledger, family invite, actual callable |
| Android emulator min-supported | API min thực tế, low RAM/profile | installation, permission fallback, basic UI, migration |
| Android emulator target/current | API target thực tế, 4KB/16KB phù hợp | merged manifest, ABI, notifications, edge-to-edge, lifecycle |
| Android physical low-tier | Thiết bị thật, storage low, 60Hz | startup/RAM, offline, mic, vault, scroll, alarm |
| Android physical mid-tier | Android 14+ hoặc supported current, OEM khác | ASR, FCM terminated, Google Calendar, upgrade, battery |
| Android physical 16KB | nếu có thiết bị hỗ trợ | native load, signed AAB/APK install, inference, crypto |
| OEM battery restricted | Samsung/Xiaomi/OPPO hoặc tương đương sẵn có | Doze/reboot/notification/alarm constraints |
| Web | browser supported, desktop/mobile, keyboard | responsive, Auth/session, supported backup, unsupported native capability |
| iOS | chỉ nếu release quảng bá support và có tooling/device | secure storage, permission, alarms/calendar/ASR availability |
| Staging | project riêng, synthetic users/provider sandbox | real deployment, OAuth, functions, scheduler, indexes, App Check |
| Play testing | approved signed bundle, test track owner-managed | installation/upgrade, declarations, reviewer access, crash metrics |

## E4. Cách chấm điểm có bằng chứng (thay điểm cảm tính)

### E4.1. Rubric từng task

| Điểm mức | Bằng chứng |
|---:|---|
| 0 | Chức năng trong scope chưa có implementation hoặc test tái hiện cho thấy không hoạt động |
| 2 | Có thiết kế/implementation sơ khai nhưng chưa chứng minh đúng contract |
| 4 | Core behavior chạy ở unit/domain hoặc static, còn thiếu boundary hoặc negative case |
| 6 | Unit/contract/widget và regression pass, boundary tích hợp còn thiếu |
| 8 | E2E/emulator/staging đúng scope, edge cases, migration/fault tests pass; còn thiếu một số runtime/operational proof |
| 9 | Critical flow trên device/staging thật, security/UX/perf/ops đạt gate liên quan |
| 10 | Tất cả tiêu chí đã định, evidence reproducible đúng SHA/artifact, review độc lập và không có blocker trong phạm vi task |

`NOT_RUN/BLOCKED` không gán điểm giả. Nếu chưa có evidence đủ để chấm, ghi `UNKNOWN` và đưa vào coverage denominator. `NOT_APPLICABLE` chỉ khi documented scope + owner-approved. Task có P0 unresolved không được che bằng điểm trung bình, dù các task khác 10. Chấm riêng các tiêu chí code-level và runtime để tránh đánh giá thấp/chấm cao quá mức một module chưa test thiết bị.

### E4.2. Cách tính theo module và toàn dự án

1. Mỗi task M/X có weight severity: P0=5, P1=3, P2=1, P3=1 (đề xuất, pin trước khi chạy). Điểm module = tổng(weight × task score) / tổng weight của task đã chấm. Báo riêng coverage = weight đã chấm / weight applicable. Không so điểm hai phiên bản nếu coverage/rubric khác mà không chú thích.
2. Báo `verified coverage`: tỷ lệ task có evidence đúng tầng nghiệm thu (không chỉ score 6). Báo số P0/P1 open, blocked, deferred, N/A; evidence quality và device coverage.
3. Score tổng cho mục tiêu sản phẩm dùng nhóm và trọng số bên dưới; mỗi nhóm liên kết task IDs, deduplicate task khi tính tổng để tránh một lỗi được đếm nhiều lần. Mỗi điểm cần evidence link/notes. Nếu thiếu nhóm, báo điểm phần đã chấm và coverage, không renormalize thành chứng nhận production.
4. Điểm mục tiêu 9–9,5/10 là mục tiêu chất lượng đề xuất, không phải cam kết hoặc yêu cầu chính sách. Quyết định phát hành vẫn theo gates G01–G15 và issue scope.

| Nhóm chấm điểm | Trọng số đề xuất (%) | Task/nguồn chính | Mục tiêu |
|---|---:|---|---:|
| Architecture/maintainability | 8 | X01 | 9,5 |
| Functional completeness | 8 | M01–M18 (functional tasks) | 9,0 |
| Security/auth/privacy | 15 | X02, M02, X05, X14.02 | 9,5 |
| Financial integrity | 12 | X03, M03, M05, M06.04 | 9,5 |
| Banking & reconciliation | 9 | M04 | 9,5 |
| Backup/storage/offline | 10 | M09/M10, X04/X06 | 9,5 |
| AI & voice | 8 | M16/M17/X08 | 9,0 |
| UX/accessibility/localization | 8 | X09/M18 | 9,0 |
| Calendar/device & core utilities | 5 | M07/M08/M11–M14/X07 | 9,0 |
| Test/quality evidence | 7 | X11/E1–E3 | 9,5 |
| Performance/cost | 4 | X10/X15.04 | 9,0 |
| Release/operations | 6 | M15/X12–X15 | 9,5 |
| **Tổng** | **100** | Không thay cho release gate | **≥9,0** |

### E4.3. Scorecard cần xuất sau mỗi wave

```text
SHA / BUILD HASH:
MODULE / TASK ID:
BASELINE SCORE (nếu có):
CANDIDATE SCORE (0..10 hoặc UNKNOWN):
RUBRIC LEVEL / WEIGHT:
REQUIRED TEST TIER:
EVIDENCE PATH + RUN ID + EXIT CODE:
TEST RESULTS: PASS / FAIL / NOT_RUN / BLOCKED / N/A
ACCEPTANCE CHECK:
OPEN P0/P1 / MIGRATION / DEVICE LIMITATIONS:
REVIEWER / DATE:
```

## E5. Wave execution chi tiết và dependency

| Wave | Phạm vi chính | Đầu vào và checkpoint | Đầu ra nghiệm thu |
|---|---|---|---|
| W0 Discovery | A1–A4, X01.01, X02.01, X05.01, X10.01, X11.01–02 | pin SHA, git status, đọc docs/rules/route tree, baseline CI; lập issue registry và data inventory | `BASELINE.md`, coverage matrix, threat model, priority/dependency, blockers |
| W1 Ledger/security | M03.01–04, X02.02–03, X03.01–03, SEC-05/06, FIN-01, M06.01–04 | regression trước fix, schema ADR, emulator rules matrix | ledger invariant report, all P0 financial tests, compatibility dry run |
| W2 Lifecycle/storage | M02.03/05/06, M09, M10, X04, X05, X06, DEL-05/06, DATA-05, CRYPTO-01 | rollback snapshot, deletion target inventory, outbox migration plan | no-loss restore tests, scoped session, deletion E2E, crypto compatibility |
| W3 Banking/sync | M04, X03.04, X04.02, BANK-07..09, FCM/SePay | contract provider verified, ledger service ready | 1.250+/10k pagination fixture, queue/fencing, privacy device test, reconciliation report |
| W4 Product QA & UX | M01/M05–M08/M11–M14/M18, remaining M02/M03, X07/X09/X10/X11 | critical P0 closed or scope safely gated, actual route inventory | module tests, UX report, performance baseline/candidate, native matrix |
| W5 AI | M16/M17/X08, AI-02 | model candidate/license ADR, data corpus consent, device availability | model cards, inference proof, WER/CER/amount, latency/RAM, honest offline mode |
| W6 Staging/ops | X02.04–06, X12.02–03, X13, X14.01–02, X15 | isolated project approval, indexes/config/compatibility | staging manifest, E2E, scans, privacy policy evidence, incident drills |
| W7 Release | M15, X12.04–05, X14.03–05, G01–15 | owner-approved keys/artifacts/test tracks, complete evidence | signed artifact verification, release readiness, decision + remaining risks |

Đây là thứ tự mặc định, không cấm chạy việc độc lập sớm: kiểm tra signing blocker từ W0; X11 regression, X12 CI và X15 logging làm liên tục; X01/X02/X04 primitives trước mọi refactor; X14 policy review sớm tránh xây tính năng không được phép. W5 có thể chạy song song nghiên cứu model khi W1/W2 sửa P0, nhưng không merge native runtime chưa có test và license. Chỉ nâng wave khi entry criteria của task cụ thể đạt, không dùng wave để trì hoãn sửa lỗi bảo mật mới.

### E5.1. Quy trình mỗi task và mỗi PR

1. Đọc issue, nguồn và baseline. Kiểm tra còn tồn tại ở HEAD; nếu đã fix, chạy regression độc lập và đóng đúng trạng thái, không sửa thừa.
2. Lập test tái hiện an toàn trên synthetic fixture, mô tả invariant và expected failure. Nếu static issue, viết negative test xác nhận boundary.
3. Xác định root cause, chọn fix nhỏ nhất đáp ứng contract; nếu thay schema/architecture, ADR và migration/rollback bắt buộc.
4. Sửa code, chạy test target, format/analyze; reviewer đọc diff đặc biệt auth, trusted fields, money, data lifecycle.
5. Chạy full relevant regression, integration/emulator, device nếu có; ghi PASS/FAIL/NOT_RUN thật. Không dừng vì một test xanh.
6. Update issue registry, docs, schema compatibility, evidence; nếu blocker, ghi cause/action owner và tiếp tục task độc lập.
7. Trước merge/release, re-audit diff so baseline, security scans, verify feature flags and release gate. Không push/merge/tag/deploy nếu chưa được quyền.

### E5.2. Điều phối nhiều agent nếu công cụ hỗ trợ

| Vai trò | Phạm vi | Quy tắc phối hợp |
|---|---|---|
| Coordinator/Architect | dependency, contracts, decisions, scorecard | pin SHA, phân công file ownership, review cross-module changes |
| Backend/Security | Rules, Functions, indexes, ledger, deletion, banking | emulator fixtures, no production writes |
| Flutter/Data | BLoC/repositories, outbox, backup, migration | giữ domain contract, không bypass backend |
| Native/AI | Android bridges, permissions, mic, model runtime, 16KB | license/device proof, no placeholder |
| UX/Product | route inventory, shared components, accessibility | benchmark + actual screenshots, không thay schema tùy ý |
| QA/Release/Ops | independent tests, CI, scans, staging manifest, readiness | không chấm PASS dựa trên claim của implementer |

Dùng branches/worktrees riêng nếu agent hỗ trợ và owner cho phép; không để nhiều worker chỉnh cùng `firestore.rules`, `index.ts`, lockfile, app router hoặc shared schema đồng thời. Contract changes qua coordinator/ADR trước. Nếu môi trường chỉ có một agent, thực hiện các vai trò tuần tự và kiểm tra độc lập theo test, không tuyên bố đã dùng nhiều agent.

# PHẦN F — CHECKLIST RELEASE, BÁO CÁO VÀ LỆNH THỰC THI

## F1. Danh sách deliverables bắt buộc (bổ sung phần B mục 17)

Tạo thư mục audit theo version thực tế, ví dụ `docs/audit/v3.27.4/`; test artifacts/logs có retention, không commit PII/secrets. Báo cáo phải có baseline SHA, candidate SHA, command/exit code, environment, timestamp, evidence location, limitations.

| Deliverable | Nội dung bổ sung |
|---|---|
| `MODULE_INVENTORY.md` | 18 module, toàn routes/screens/bottom sheets/widgets, dependencies, feature flags, supported platform |
| `TASK_REGISTRY.md` | tất cả IDs M/X và issue cũ, priority, owner, state, dependencies, test, evidence |
| `SCORECARD.md` | điểm baseline/candidate theo rubric E4, coverage, gate status, UNKNOWN rõ |
| `DATA_INVENTORY.md` | schema/ownership/access/retention/deletion/export, provider and local stores |
| `API_CONTRACTS.md` | request/response types, auth, idempotency, errors, compatibility/versioning |
| `LEDGER_INVARIANTS.md` | money/time definitions, balance/reversal/split, reconciliation script/results |
| `USER_JOURNEY_TEST_MATRIX.md` | E2E-01..42 và route-state inventory, actual results |
| `DEVICE_MATRIX.md` | real devices/emulators, API/ABI/page size, foreground/background/permissions, NOT_RUN |
| `MIGRATION_DRY_RUN_REPORT.md` | old/new schema, snapshots, counts, checksums, rollback and compatibility |
| `MODEL_CARDS/` | FastText/ASR, license/provenance, dataset version, real metrics, runtime proof |
| `UI_UX_ACCESSIBILITY_REPORT.md` | actual screenshots, user test methods/results, issues, design token review |
| `PERFORMANCE_REPORT.md` | raw traces, P50/P95, RAM/battery/cost, device config, before/after |
| `SECURITY_SCAN_REPORT.md` | Rules/Functions findings, SBOM/CVE/SAST/secrets/MobSF/JADX results triaged |
| `DEPLOYMENT_MANIFEST.md` | staging revisions/flags, migration, smoke and rollback evidence |
| `PRIVACY_AND_PLAY_COMPLIANCE.md` | current official policy sources/check dates, applicable evidence, store forms |
| `RELEASE_READINESS.md` | gate G01..G15, approved scope, decision, signatures/hashes, owner actions |
| `BLOCKED_TASKS.md` | concrete missing permission/tool/device/secret, impact and next action |
| `FINAL_ENGINEERING_REPORT.md` | what changed, tests passed/failed/skipped/not run, remaining risks, next safe action |

## F2. Gate bổ sung chi tiết để xác minh G01–G15

Giữ gate IDs phần B, dùng các câu hỏi sau trước quyết định cuối. Mỗi gate record gồm status, SHA/artifact hash, scope, test tier, evidence, reviewer, date, unresolved dependencies. Nếu gate áp dụng và chưa có proof thì HOLD/BETA_ONLY theo risk; không dùng N/A để lách.

| Gate | Kiểm tra chi tiết | Điều kiện HOLD |
|---|---|---|
| G01 Baseline/CI | đúng SHA, all gating jobs, no skipped critical, lockfiles | CI mandatory FAIL hoặc không chứng minh đúng commit |
| G02 Security/ledger | Rules actor matrix, trusted fields, auth/role, money invariants, reversal | P0/P1 applicable security/data bug chưa đóng |
| G03 Data recovery | outbox no-loss, backup restore crash/rollback, migration | restore có thể mất dữ liệu hoặc completed giả |
| G04 Banking | inbox/outbox, backfill completeness, revoke, QR trust, FCM session | missing/duplicate ledger, unsafe verification/privacy |
| G05 Deletion | recent auth, backend-only, family cleanup, local recovery, verify | account/data còn ngoài policy hoặc xóa nhầm scope |
| G06 Scans | exact APK/SHA, dependencies/SBOM/license/secrets, triage | untriaged critical/high in release scope |
| G07 E2E | Flutter client thật → Auth/Functions/Rules, E1 critical cases | chỉ mock/unit, thiếu actual boundary proof |
| G08 Device | supported devices, 16KB/ABI, mic/vault/alarms, upgrade | native crash, permission mismatch, unsafe upgrade |
| G09 AI | inference thật nếu công bố, offline traffic, corpus/license | placeholder/fake offline claim, auto mutation unsafe |
| G10 UX/perf | actual route state review, accessibility, SLO, task usability | critical journey không dùng được / severe regression |
| G11 Staging | isolated project/revisions/indexes/Functions/Rules/Hosting, migration compatibility | chưa xác minh deployed backend matching app |
| G12 Privacy | data map/consent/revoke, App Check rollout, support/deletion URLs | sensitive data handling chưa an toàn hoặc không minh bạch |
| G13 Release artifacts | signed CI APK/AAB same SHA, cert lineage, versionCode/hash | signing gate fail, artifact mismatch/unverified provenance |
| G14 Play | policy checkedDate/source, declarations, reviewer, test track, owner approval | applicable policy blocker hoặc thiếu owner authorization |
| G15 Ops | alerts, backlog/ledger monitor, incident/restore drill, budget, rollback | không có khả năng phát hiện/khôi phục sự cố nghiêm trọng |

**Ghi chú phạm vi:** G09 có thể `NOT_APPLICABLE` đối với ASR độc lập nếu tính năng không được công bố và đã khóa/minh bạch, nhưng AI text/OS speech được hỗ trợ vẫn phải kiểm thử. Không coi score 9,5 hoặc all unit tests pass là điều kiện đủ. BETA_ONLY không đồng nghĩa an toàn để nhập dữ liệu ngân hàng/tài liệu thật khi P0 chưa được cách ly.

## F3. Quyết định cần chủ dự án phê duyệt, không tự thực thi

| Quyết định | Agent chuẩn bị gì | Chủ dự án xác nhận gì |
|---|---|---|
| Supported platforms/feature scope | capability matrix, cost, tests | Android/Web/iOS và tính năng nào public |
| Ledger/DB migration | ADR, dry-run, legacy compatibility, rollback | schema & migration on real data |
| Crypto/ASR library/model | license, benchmark, size, migration | dependency/license/product trade-off |
| Firebase staging/production | target project, IAM, costs, deployment plan | authorization, budget, rollout window |
| OAuth/SePay live integration | provider scopes/contracts, synthetic tests | authorized test account/credentials through secure channels |
| Sensitive data policy | data map, retention/deletion, disclosures | policy/legal review and operational commitments |
| Signing keys/Play | exact hashes/cert lineage, CI requirements | secure provision, track/publish approval |
| Product UX changes | baseline/candidate evidence, usability | navigation/brand/feature priorities |
| Risk acceptance | issue severity, scope, mitigation, expiry | written acceptance only where allowed, never conceal P0 |

## F4. Prompt giao việc cho Antigravity (bản thực thi chi tiết)

```text
Bạn là Principal Engineer/Technical Lead chịu trách nhiệm hoàn thiện Life OS SuperApp.
Đọc TOÀN BỘ LifeOS_Full_Upgrade_Master_Spec_v2.md. Đây là đặc tả triển khai chính, bao gồm 18 module M01–M18, 15 nhóm kỹ thuật X01–X15, 42 luồng E2E, toàn bộ issue lịch sử và gate G01–G15.

BẮT ĐẦU:
1. Kiểm tra git status, branch, HEAD SHA, version, toolchain, CI, quyền và thiết bị. Không reset hoặc ghi đè thay đổi chưa commit. So sánh HEAD với baseline v3.27.3+48 SHA 41ed426f8a4a02ed80fb1350ac7692098beb06dc; nếu mới hơn, revalidate từng finding.
2. Inventory toàn bộ route, feature, schema, collection, native bridge, API, SDK, asset/model, build flavor. Kiểm tra module nào đã có/không còn hỗ trợ; không suy diễn từ tên file.
3. Tạo TASK_REGISTRY với tất cả ID M/X, issue cũ, severity, dependency, owner, state, source file/line, test, expected invariant, migration/rollback, evidence. Không bỏ task. Thêm issue mới nếu phát hiện.
4. Chạy baseline tests và scan trong local/emulator, dùng synthetic fixtures. Ghi kết quả thực tế, không coi report cũ là kết quả run mới.

THỰC THI:
- Đi theo Wave W0–W7 và dependency. P0 sửa trước, P1 theo phạm vi phát hành, P2/P3 theo evidence và owner priorities.
- Mỗi task: reproduce/negative test → root cause → fix → targeted tests → full regression → review → migration/fault test → re-audit → evidence. Nếu đã fix ở HEAD, verify độc lập thay vì sửa thừa.
- Giữ Flutter + Clean Architecture + BLoC. Dùng shared ledger/session/offline/permission contracts. Không rewrite toàn app đồng thời.
- Không tạo fake model, fake API, fake tests, fake screenshots/metrics. Không giảm assertion/skip để PASS. Mock chỉ unit/contract, không gọi là E2E.
- Rà soát cả 18 modules, tất cả route/state, native Android, Functions, Rules, indexes, Hosting, CI và Play/GitHub flavors. Làm từng quy trình trong phần C/D, kiểm thử E1–E3.
- Tự tiếp tục công việc kỹ thuật an toàn, không hỏi lại từng bước. Nếu một task thiếu thiết bị, credential, quyền, provider hoặc tooling, ghi BLOCKED/NOT_RUN với owner action; tiếp tục task độc lập. Không bypass safety gate.
- Không deploy production, thay signing key, push/tag/publish, dùng dữ liệu thật, tăng billing, rotate secrets hoặc destructive migration nếu chưa được chủ dự án phê duyệt. Chỉ sử dụng staging được phép và synthetic/test accounts.
- Đo điểm bằng rubric E4, báo evidence coverage và các UNKNOWN; không nâng điểm vì code tồn tại. Mục tiêu 9–9,5 là đề xuất, release gate mới quyết định.

KẾT THÚC MỖI WAVE:
- Update registry, scorecard, evidence logs, git diff, migration status, blockers và kế hoạch next wave.
- Tạo đủ deliverables phần B/F1. Run CI equivalent và kiểm tra test regressions. Tất cả evidence có SHA/command/exit code/environment.
- Cuối cùng báo G01–G15 với PASS/FAIL/NOT_RUN/BLOCKED/N/A có lý do. Chỉ RELEASE_READY khi đủ gate và không có P0/P1 unresolved trong phạm vi công bố. Nếu thiếu, HOLD/BETA_ONLY + điều kiện cụ thể để gỡ.
- Không dừng ở kế hoạch: thực thi mọi task khả thi được phép trong workspace, tự kiểm tra lại, không tuyên bố background work hoặc hứa kết quả khi không có công cụ thực thi.
```

## F5. Nguồn tham chiếu và giới hạn cuối cùng

Nguồn đã đối chiếu trong lần lập tài liệu: cây Git tại SHA baseline, tên 18 feature module/domain/repository/BLoC/pages/native/tests; báo cáo master trước và kết quả CI đã kiểm tra trong cuộc trao đổi. Link cố định: https://github.com/danhhoa20005/life-os-superapp/tree/41ed426f8a4a02ed80fb1350ac7692098beb06dc ; https://github.com/danhhoa20005/life-os-superapp/actions/runs/45941928005 ; https://github.com/danhhoa20005/life-os-superapp/blob/v3.27.3/docs/audit/v3.27.2/RELEASE_READINESS.md .

Nguồn để agent xác minh tại thời điểm thực thi (không coi như đã đọc chính sách mới nhất trong lần viết đặc tả): Flutter testing/performance https://docs.flutter.dev/ ; Firebase Emulator/Rules https://firebase.google.com/docs/emulator-suite và https://firebase.google.com/docs/firestore/security/get-started ; Google Calendar API https://developers.google.com/calendar/api ; Android developers https://developer.android.com/ ; 16KB page sizes https://developer.android.com/guide/practices/page-sizes ; Google Play policy https://support.google.com/googleplay/android-developer/ ; OWASP MASVS https://mas.owasp.org/ ; WCAG 2.2 https://www.w3.org/TR/WCAG22/ ; SePay API docs và upstream model runtime/license chính thức do agent kiểm tra phiên bản phù hợp.

Tài liệu chưa chạy lại tests, chưa cài APK, chưa quét binary, chưa benchmark, chưa đọc tất cả nội dung file mới, chưa xác minh production, chưa thay đổi repository hay deploy. Các đường dẫn lấy từ cây Git là scope locator, còn nội dung đặc tả là yêu cầu/giải pháp đề xuất, không phải phát hiện lỗi đã tái hiện ở mỗi module. Những task ngoài feature hiện có cần được owner chấp thuận hoặc xếp backlog, không tự mở rộng scope. Mọi tiêu chí số và trọng số do người lập đặc tả đề xuất để agent đo và owner xác nhận. Các source URLs, policy/dependency versions và provider contract cần xác minh khi thực thi. Không tài liệu nào bảo đảm không còn lỗ hổng.

**HẾT — ĐIỀU KIỆN DUY NHẤT ĐỂ ĐÓNG TASK LÀ BẰNG CHỨNG NGHIỆM THU ĐÚNG PHẠM VI.**
