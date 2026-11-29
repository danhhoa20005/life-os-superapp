# 18 — Blockers, Owner Approvals & Next Actions

- **Commit mã nguồn đã hoàn thiện:** `dcac1f5` (`agy/v3.27.4-security-stabilization`)
- **Nhánh `main`:** Giữ nguyên an toàn tại `41ed426` (`v3.27.3+48`), chưa `push`, chưa `tag`, chưa deploy Cloud, chưa phát hành.
- **Trạng thái phát hành hiện tại:** **`HOLD_PRODUCTION_RELEASE`** (`BETA_ONLY` trong phạm vi nội bộ/emulator).

## 1. Bảng các Cổng Bị Chặn Ngoại vi / Phần cứng (Cần Owner hoặc Thiết bị thật)

| STT | Mã Issue / Gate | Mức độ | Nguyên nhân bị chặn | Người giải quyết | Điều kiện & Cách xác minh đóng cổng |
|---:|---|---|---|---|---|
| 1 | `RELEASE-001` (Gate 12) | **P0** | GitHub Actions chưa có production signing secrets (`KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, `KEY_PASSWORD`) | **Owner / Release Lead** | Nạp secrets vào GitHub Environments bảo vệ, chạy workflow ký build `.aab` (`playRelease`) & `.apk` (`githubRelease`), xác minh bằng `python scripts/verify_release_artifacts.py --artifact <file>` (chữ ký không phải debug + ELF 16 KB + SHA-256) |
| 2 | `SEC-005` (Gate 11) | **P0** | Chưa đăng ký Play Integrity trên Firebase Console và chưa phê duyệt thêm gói `firebase_app_check` vào `pubspec.yaml` | **Owner + Mobile Lead** | Đăng ký Play Integrity (Play) & Web reCAPTCHA Enterprise, duyệt thêm `firebase_app_check`, cập nhật `AppCheckClientPolicy.defaultIsClientSdkIntegrated = true`, chạy monitor-only trên Staging trước khi bật `LIFEOS_ENFORCE_APP_CHECK=true` |
| 3 | `OPS-001`, `OPS-002`, `OPS-006` (Gate 11) | **P0** | Chưa có phê duyệt `owner_approvals.json` & quyền tài khoản để deploy Firebase Staging, thiết lập IAM/Cloud Monitoring/Budget Alerts và chạy load test Staging | **Owner / DevOps** | Cung cấp Staging project ID, chạy `firebase_env_preflight.py --target staging`, deploy theo trình tự Expand–Contract 6 bước (`15_PRODUCTION_OPERATIONS_RUNBOOK.md`), bật SLO alerts & chạy k6 load test có giới hạn |
| 4 | `PLAY-003`, `PLAY-004`, `PLAY-010`, `PLAY-011`, `PLAY-012` (Gate 13) | **P0** | Chưa deploy HTTPS live cho `web/privacy-policy.html` & `web/delete-account.html`, chưa điền Play Console Data Safety/Financial Features, chưa tạo Reviewer account, chưa kiểm tra AAB 16 KB trên máy thật | **Owner / Legal** | Xuất bản 2 trang tĩnh trả về HTTP `200 OK` khi chưa đăng nhập, hoàn tất biểu mẫu Play Console, tạo tài khoản Reviewer không chứa dữ liệu thật, kiểm thử cài AAB 16 KB trên Android 15+ |
| 5 | `BLOCKED_PHYSICAL_QA` (`E2E-01..12`, `PERF-007..015`, `VOICE`, `PRIV-001/003`, `CAL`, `VAULT`) (Gates 6, 7, 9) | **P0/P1** | Không có thiết bị Android vật lý kết nối (máy RAM 3–4 GB, OEM Samsung/Xiaomi/Oppo, Android 15+ 16 KB) | **QA Engineer + Thiết bị thật** | Cắm thiết bị theo ma trận Mục 8.3: chạy E2E-01..12, đo `--profile`/`--release` startup/frame/RAM, soak 24 giờ, test Keystore phần cứng, NotificationListenerService, lockscreen FCM neutral, AlarmManager sau reboot, mic/Bluetooth & nâng cấp từ bản ký cũ |
| 6 | `SEC-008` (Gate 10) | **P0/P1** | Chưa cài binary Gitleaks / OSV-Scanner / Semgrep / MobSF / JADX cục bộ và chưa có AAB ký production để phân tích | **DevSecOps** | Chạy Gitleaks (full history), OSV-Scanner, Semgrep trên CI/workstation và phân tích `.aab`/`.apk` ký production bằng MobSF + JADX; đóng toàn bộ phát hiện High/Critical |
| 7 | `AI-001`..`AI-005` | **P1** *(chặn nếu claim Offline ASR)* | Chưa có quyết định Owner chọn engine Offline ASR (`sherpa-onnx` vs `vosk`) và chưa có bộ dữ liệu âm thanh tiếng Việt 3 miền có đồng thuận (consent) | **Owner + AI Lead** | Phê duyệt ADR `docs/upgrade_v2/offline_asr_status_and_adr.md`, thu thập/đánh giá held-out 3 miền (`WER`), thay thế 4 tệp placeholder ~16 KB bằng weights thật ở mốc `v3.28.x` |
| 8 | `UX-003` / `X09.07` | **P1** | Chưa tổ chức khảo sát khả năng sử dụng với 5–10 người dùng thật và chụp ảnh màn hình APK trên thiết bị vật lý | **Product / UX** | Thực hiện phiên test người dùng trên bản beta staging, ghi nhận tỷ lệ hoàn thành tác vụ và đính kèm screenshot Light/Dark/`200%` |

## 2. Tác vụ Kỹ thuật Độc lập Còn Có Thể Làm Ngay Trên Nhánh Cục Bộ (Không bị chặn ngoại vi)

1. **Nâng độ bao phủ `lcov.info` từ `70,26%` lên `>= 90%` (Gate 5):** Ưu tiên tăng test cho các phân hệ dưới `75%`: `features/pro_utilities` (`45,1%`), `features/daily_life` (`50,7%`), `features/vehicles` (`53,3%`), `features/financial_ai` (`64,0%`), `features/family` (`64,6%`), `features/notifications` (`66,2%`), `features/calendar` (`68,1%`), `features/transactions` (`70,8%`) và lớp `presentation` (`59,99%`).
2. **Nâng cấp `integration_test/app_test.dart`:** Thay thế tệp smoke test mock `23` dòng hiện tại bằng bộ kịch bản integration test thật (giao dịch, ngân hàng, gia đình, lịch, backup, đổi tài khoản A→B→A) sẵn sàng chạy ngay khi có emulator/thiết bị Android.
3. **Làm sạch 55 cặp gần trùng lặp trong `hard_v2` corpus:** Thay thế bằng mẫu độc lập có holdout sạch để tăng độ tin cậy đánh giá NLP.
4. **Tách dần các tệp UI lớn (`ARCH-001..004`, P2):** Chia nhỏ `finance_page.dart` (`4.908` LOC) và các trang monolith khác theo chiến lược Strangler có widget regression tests bảo vệ, giữ nguyên 100% hành vi.

## 3. Trình tự Phê duyệt Khuyến nghị cho Chủ sở hữu (Owner)

1. **Bước 1 (Review nhánh cục bộ):** Xem diff `41ed426..HEAD` trên nhánh `agy/v3.27.4-security-stabilization` và duyệt hợp nhất vào nhánh phát triển / `main` khi sẵn sàng.
2. **Bước 2 (Mở khóa Staging & Signing):** Nạp signing secrets CI (`RELEASE-001`), bật Firebase Staging + Play Integrity (`SEC-005`, `OPS-001/002`), xuất bản URL HTTPS cho `web/privacy-policy.html` & `web/delete-account.html` (`PLAY-003/004`).
3. **Bước 3 (QA Thiết bị vật lý & Quét độc lập):** Chạy E2E-01..12, benchmark `--profile`/`--release`, MobSF/Gitleaks/OSV trên `.aab` ký thật; cập nhật lại `16_RELEASE_READINESS.md` & `17_FINAL_SCORECARD.md` để xác nhận vượt `>= 95/100` và `14/14` cổng trước khi phát hành Google Play.
