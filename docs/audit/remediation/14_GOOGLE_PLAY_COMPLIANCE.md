# 14 — Google Play Policy & Store Compliance Report (`PLAY-001`..`PLAY-012`)

- **Commit xác minh:** `dcac1f5`
- **Tài liệu nguồn đối chiếu:** `docs/upgrade_v2/PRIVACY_AND_PLAY_COMPLIANCE.md`, `web/privacy-policy.html`, `web/delete-account.html`, `android/app/src/`
- **Trạng thái:** **`VERIFIED (Code, Web Docs & Manifests)` / `BLOCKED_EXTERNAL (Live HTTPS URLs, Physical 16 KB AAB & Play Console)`**

## 1. Bảng đối chiếu Yêu cầu Tuân thủ Google Play (`PLAY-001`..`PLAY-012`)

| Mã | Hạng mục tuân thủ | Tình trạng tại `dcac1f5` | Bằng chứng |
|---|---|---|---|
| `PLAY-001` | Cách ly nhánh `playRelease` vs `githubRelease` | **VERIFIED** — `playRelease` gỡ hoàn toàn 4 quyền nhạy cảm không dùng cho Play (gồm `REQUEST_INSTALL_PACKAGES` và cơ chế tự tải APK ngoài Store), `0` yêu cầu HTTP OTA | `verify_release_artifacts.py --repo-preflight` (`14/14 PASS`), `v2_w7_ota_play_policy_upgrade_test.dart` |
| `PLAY-002` | Không yêu cầu quyền cấm (`SMS`, `CALL_LOG`, `QUERY_ALL_PACKAGES`) | **VERIFIED** — `0` quyền `READ_SMS`/`RECEIVE_SMS`/`READ_CALL_LOG`, `android:usesCleartextTraffic="false"`, `BootReceiver exported="false"` | `verify_release_artifacts.py --repo-preflight`, `v2_w6_privacy_and_play_compliance_test.dart` |
| `PLAY-003` | Trang Chính sách Quyền riêng tư (`web/privacy-policy.html`) song ngữ Việt–Anh truy cập công khai không cần đăng nhập | **VERIFIED (Source)** · **`BLOCKED_EXTERNAL` (Live HTTPS 200 OK)** — Nội dung đã đồng bộ 100% với hành vi thực tế; chưa deploy hosting công khai để kiểm tra HTTP 200 live | `web/privacy-policy.html`, `test/unit/v2_w6_privacy_and_play_compliance_test.dart` |
| `PLAY-004` | Trang Hướng dẫn & Yêu cầu Xóa tài khoản ngoài app (`web/delete-account.html`) | **VERIFIED (Source)** · **`BLOCKED_EXTERNAL` (Live HTTPS 200 OK)** — Đầy đủ Việt–Anh, nêu rõ đường dẫn xóa trong app + dữ liệu xóa/giữ lại theo pháp luật | `web/delete-account.html`, `test/unit/v2_w6_privacy_and_play_compliance_test.dart` |
| `PLAY-005` | Nhất quán tuyên bố tính năng trong app ↔ chính sách ↔ mã nguồn | **VERIFIED** — Đã gỡ bỏ hoàn toàn các chuỗi lỗi thời `"(Offline ASR)"` và `"uống thuốc"` trong `lifeos_legal_policy_dialogs.dart`, `native_permissions_service.dart` và `"GitHub Releases"` trong `app_update_widgets.dart` | `test/unit/v2_w6_privacy_and_play_compliance_test.dart`, `dcac1f5` |
| `PLAY-006` | Thu hồi consent ngay lập tức & minh bạch (`PRIV-004`, `AI-021`) | **VERIFIED** — Thu hồi thông báo ngân hàng tắt native listener/Soundbox cục bộ trước; Gemini yêu cầu tái đồng thuận `cloudAiConsentVersion >= 2` | `test/unit/v3273_rem_privacy_fcm_queue_consent_test.dart`, `test/unit/v3273_rem_calendar_gemini_appcheck_test.dart` |
| `PLAY-007` | Kiểm soát quyền `NotificationListenerService` & giải thích nổi bật (Prominent Disclosure) | **VERIFIED (Code/Dialog)** — Có hộp thoại giải thích phạm vi chỉ đọc biến động giao dịch đã chọn, không đọc OTP/SMS, mặc định tắt | `lib/features/notifications/`, `v2_w6_privacy_and_play_compliance_test.dart` |
| `PLAY-008` | Chống lỗi quyền truy cập tệp / ảnh (Photo Picker / Scoped Storage) | **VERIFIED (Manifest/Code)** — Không xin quyền đọc toàn bộ bộ nhớ ngoài không cần thiết | `android/app/src/main/AndroidManifest.xml`, `verify_release_artifacts.py` |
| `PLAY-009` | Tài liệu khai báo Data Safety & Financial Features | **VERIFIED (Draft Matrix)** — Ma trận dữ liệu thu thập/mã hóa/xóa được tổng hợp sẵn trong `02_THREAT_MODEL_AND_DATA_MAP.md` và `PRIVACY_AND_PLAY_COMPLIANCE.md` | `docs/upgrade_v2/PRIVACY_AND_PLAY_COMPLIANCE.md` |
| `PLAY-010` | Xác minh `targetSdk` mới nhất & trang bộ nhớ `16 KB` trên `.aab` ký production + máy thật | **`BLOCKED_EXTERNAL`** — Đã có script kiểm tra ELF 16 KB, nhưng chưa build được `.aab` ký production (`RELEASE-001`) và chưa chạy máy thật Android 15+ 16 KB | `scripts/verify_release_artifacts.py` |
| `PLAY-011` | Khai báo Play Console (Data Safety Form, Financial Features Declaration, News/Health/AI disclosures, Store Listing) | **`BLOCKED_EXTERNAL`** — Yêu cầu Owner đăng nhập Google Play Console điền và phê duyệt chính thức | Chủ sở hữu tài khoản Play Console |
| `PLAY-012` | Tài khoản thử nghiệm cho Reviewer Google Play (không dùng dữ liệu thật, không cần OTP ngân hàng thật) | **`BLOCKED_EXTERNAL`** — Yêu cầu Owner cấp tài khoản demo ổn định trên Staging/Production kèm hướng dẫn kiểm duyệt | Chủ sở hữu tài khoản Play Console |

## 2. Kết luận tuân thủ Google Play

- **Phía mã nguồn và tài liệu trong repo:** Đã sạch 100% các rào cản từ chối phổ biến (không còn copy sai sự thật về Offline ASR / y tế, phân tách sạch quyền `playRelease`, chuẩn hóa song ngữ Chính sách Quyền riêng tư & Xóa tài khoản).
- **Chưa đủ điều kiện nhấn Submit Play Store** chừng nào 4 cổng ngoại vi (`PLAY-003/004` live HTTPS, `PLAY-010` AAB ký thật + test 16 KB, `PLAY-011` Play Console forms, `PLAY-012` reviewer demo account) chưa được Owner hoàn tất.
