# LIFE OS — RELEASE READINESS ASSESSMENT (v3.27.4 Security Stabilization)

- **Ngày đánh giá:** 27/11/2026
- **Baseline:** `v3.27.3+48` (`41ed426f8a4a02ed80fb1350ac7692098beb06dc`)
- **Nhánh ứng viên (local):** `agy/v3.27.4-security-stabilization` (code integration HEAD: `0732d93`)
- **Quyết định chính thức:** **`BETA_ONLY / HOLD_PRODUCTION_RELEASE`**

---

## 1. Bảng trạng thái 15 Cổng Phát Hành (`G01`–`G15`)

| Cổng | Hạng mục kiểm soát | Trạng thái | Bằng chứng / Lý do chặn |
|---|---|---|---|
| **G01** | Đóng toàn bộ P0 tầng mã nguồn (`SEC-05`, `SEC-06`, `DATA-05`, `BANK-07`) | **PASS** | 4/4 mục đã triển khai, tích hợp sạch tại `0732d93`, pass 487 Flutter + 61 Emulator tests. |
| **G02** | Đóng toàn bộ P1 tầng mã nguồn (`FIN-01`, `CRYPTO-01`, `DEL-05`, `DEL-06`, `BANK-08`, `BANK-09`, `DATA-06`) | **PASS** | 7/7 mục đã triển khai, thay AES tự viết bằng `cryptography: ^2.9.0`, pass 487 Flutter + 61 Emulator tests. |
| **G03** | Format + Static Analysis nghiêm ngặt (0 error, 0 warning, 0 info) | **PASS** | `dart format --set-exit-if-changed` (365 files, 0 changed) + `flutter analyze --fatal-infos --fatal-warnings` (0 issues) + `tsc --noEmit` (0 errors). |
| **G04** | Toàn bộ kiểm thử tự động Flutter (`flutter test`) | **PASS** | **487/487 PASS** (`0` fail, `0` skip; gồm 10.000-op ledger property test, 1.000-op durable outbox test, NIST AES-GCM vectors). |
| **G05** | Toàn bộ kiểm thử Firestore Rules & Cloud Functions trên Emulator thật | **PASS** | **61/61 PASS** (`23` Rules attacks + `38` Functions/Firestore Emulator tests; `0` fail, `0` skip). |
| **G06** | Kiểm thử Android Native Kotlin (2 flavor `play` & `github`) | **PASS** | `:app:testPlayDebugUnitTest :app:testGithubDebugUnitTest` -> **`BUILD SUCCESSFUL`**. |
| **G07** | Triển khai & diễn tập di trú trên Firebase Staging (`MIG-01`) | **BLOCKED** | Chưa được cấp quyền triển khai lên dự án Firebase Staging/Production (`NOT_RUN`). |
| **G08** | App Check Play Integrity `monitor -> enforce` & bộ quét SAST/OSV/Gitleaks (`SEC-07`) | **BLOCKED** | `LIFEOS_ENFORCE_APP_CHECK=false`; thiếu công cụ ngoài `gitleaks`/`osv-scanner`/`semgrep`; `npm audit` còn 9 moderate bắc cầu từ `firebase-admin@13.x`. |
| **G09** | Trung thực năng lực AI / không giả lập offline ASR (`AI-01`) | **PASS** | 4 tệp 16 KB bị vô hiệu hóa trung thực (`runtimeUnavailable`, `verifiedInferenceCapable: false`); 2 mô hình FastText INT8 thật đã kiểm thử. |
| **G10** | Tích hợp ASR offline nhúng thật sự (`AI-02` — mốc `v3.28.x`) | **DEFERRED (v3.28.x)** | Chưa thuộc phạm vi ổn định bảo mật `v3.27.4`; ứng dụng đang dùng trung thực Android 13+ On-Device SpeechRecognizer hoặc nhập tay. |
| **G11** | Kiểm thử E2E thật (Flutter app -> Functions Emulator + thiết bị Android thật 16 KB / khóa màn hình / Doze) (`QA-02`) | **BLOCKED** | Chưa có thiết bị Android vật lý & chưa chạy E2E Flutter client -> deployed/emulated Functions (`NOT_RUN`). |
| **G12** | Căn chỉnh nhị phân 16 KB mức tệp & tách sạch flavor `play` | **PASS (baseline)** | Baseline `v3.27.3`: `zipalign -P 16` PASS, 12/12 `.so` `p_align >= 16384`, `PLAY_MANIFEST_CLEAN=TRUE`. Cần lặp lại bước kiểm tra sau khi build `v3.27.4`. |
| **G13** | Ký phát hành tự động trên CI & thiết lập Play App Signing (`REL-01`) | **BLOCKED** | Chưa xác minh GitHub Secrets ký số CI (`LIFEOS_RELEASE_KEYSTORE_BASE64`, v.v.) và chưa chạy tag release `v3.27.4`. |
| **G14** | Công khai Privacy Policy, Delete Account URL, hộp thư hỗ trợ & Data Safety (`PRIV-02`) | **BLOCKED** | `web/privacy-policy.html` và `web/delete-account.html` mới ở trong repo; chưa deploy công khai HTTP `200` và chưa đối chiếu Play Console Data Safety. |
| **G15** | Giám sát vận hành, cảnh báo chi phí & Runbook xử lý sự cố (`OPS-01`) | **PARTIAL / BLOCKED** | Đã hoàn thiện Runbook (`INCIDENT_AND_ROLLBACK_RUNBOOK.md`), nhưng cảnh báo production (Alerting/Budget/Crashlytics) chưa thiết lập trên Cloud Console. |

---

## 2. Kết luận sẵn sàng phát hành
- **Phù hợp ngay cho:** **Review mã nguồn nội bộ -> Merge có kiểm soát -> Triển khai Firebase Staging -> Closed Beta / Internal Testing**.
- **Chưa phù hợp cho:** **Phát hành Production rộng rãi / Nộp duyệt công khai Google Play** cho đến khi chủ sở hữu hoàn tất 5 cổng chặn ngoài mã nguồn (**G07, G08, G11, G13, G14**).
