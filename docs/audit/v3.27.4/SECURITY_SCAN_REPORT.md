# LIFE OS — SECURITY SCAN & BINARY AUDIT REPORT (v3.27.4)

- **Ngày kiểm tra:** 27/11/2026
- **Nhánh:** `agy/v3.27.4-security-stabilization`
- **Nguyên tắc trung thực:** Chỉ báo cáo kết quả từ các công cụ đã chạy thật trên máy; mọi bộ quét bên ngoài chưa cài đặt (`gitleaks`, `osv-scanner`, `semgrep`, `bundletool`) được ghi rõ **`NOT_RUN / MISSING_TOOL`**. Không tuyên bố "0 lỗ hổng tuyệt đối".

---

## 1. Tổng hợp kết quả các bộ quét bảo mật đã chạy

| Hạng mục kiểm tra | Công cụ / Lệnh đã chạy | Trạng thái | Kết quả đo được |
|---|---|---|---|
| **Quét bí mật / khóa riêng trong Git** | `git grep -nE "BEGIN (RSA\|EC\|DSA\|OPENSSH\|PGP)? ?PRIVATE KEY\|ghp_[A-Za-z0-9]{20,}\|sk-[A-Za-z0-9]{20,}"` | **PASS** | **0 phát hiện** private key, GitHub PAT, hay API key bí mật bị commit. |
| **Kiểm toán phụ thuộc Node.js (`functions/`)** | `npm --prefix functions audit --omit=dev` | **WARN (9 moderate)** | **0 critical, 0 high, 9 moderate, 0 low**. Toàn bộ 9 cảnh báo mức trung bình phát sinh từ chuỗi phụ thuộc bắc cầu `uuid < 11.1.1` (ReDoS/parse advisory) đi qua `firebase-admin@13.x`. Bản sửa tự động yêu cầu nâng semver major lên `firebase-admin@14.5.1` (chưa tự ý nâng major trong bản vá ổn định `v3.27.4`; theo dõi để nâng ở sprint phụ thuộc riêng kèm kiểm thử hồi quy). |
| **Kiểm toán phụ thuộc mật mã Dart (`CRYPTO-01`)** | Kiểm tra `pubspec.yaml` + `pubspec.lock` | **PASS** | Đã thay toàn bộ AES-256-GCM & PBKDF2-HMAC-SHA256 tự cài đặt bằng thư viện chuẩn `cryptography: ^2.9.0` (giấy phép Apache-2.0); xác minh bằng vector NIST SP 800-38D (TC 13, 14, 15, 16). |
| **Kiểm toán căn chỉnh trang 16 KB (ZIP & ELF)** | `zipalign -c -P 16 -v 4 life-os-v3.27.3.apk` & script Python đọc ELF `PT_LOAD p_align` trên toàn bộ 12 tệp `.so` | **PASS (mức tệp)** | `zipalign`: **`Verification successful`**. ELF `PT_LOAD`: **12/12 thư viện `.so`** (`arm64-v8a`, `armeabi-v7a`, `x86_64`) đều có `p_align >= 16384` (`16KB_OK = True`). Kiểm thử chạy thật trên thiết bị/emulator Android 16 KB page size: **`NOT_RUN`**. |
| **Xác minh chữ ký phát hành APK/AAB baseline (`v3.27.3`)** | `apksigner verify` & SHA-256 | **PASS (baseline)** | `life-os-v3.27.3.apk` ký RSA-4096 (cert SHA-256 `41dacd832b321b7be6b7039c6fc8399656353a984ad21ec352b23def1080c999`, KHÔNG phải Android Debug); `app-play-release.aab` có `PLAY_MANIFEST_CLEAN=TRUE`. Build mới cho `v3.27.4` chưa thực hiện phát hành vì chưa được cấp lệnh release. |
| **Kiểm toán tĩnh kiến trúc Flutter** | `git grep` trên `lib/` | **PASS** | `extends Cubit`: **0**; `context.watch`: **0**; `.showSnackBar(`: **0**. |
| **Kiểm toán Firestore Security Rules** | Live Firebase Auth + Firestore Emulator (`firebase/rules_tests/run_emulator_rules_tests.mjs`) | **PASS** | **23/23 bộ kịch bản tấn công PASS** (bao gồm `SEC-01..06`, `DEL-03..06`, `FIN-01`, `BANK-09`). |

---

## 2. Công cụ quét bên ngoài chưa có trên môi trường máy (`NOT_RUN`)

| Công cụ | Mục đích | Trạng thái | Hành động cần thiết |
|---|---|---|---|
| `gitleaks` | Quét toàn bộ lịch sử commit Git (không chỉ working tree HEAD) | `NOT_RUN (MISSING_TOOL)` | Chạy `gitleaks detect --source . --redact` trên máy trạm có cài công cụ hoặc thêm job CI riêng. |
| `osv-scanner` | Quét lỗ hổng CVE/OSV cho `pubspec.lock`, `functions/package-lock.json`, `android/gradle` | `NOT_RUN (MISSING_TOOL)` | Bổ sung vào GitHub Actions CI. |
| `semgrep` | SAST cho TypeScript / Kotlin / Dart | `NOT_RUN (MISSING_TOOL)` | Bổ sung ruleset OWASP Mobile + TypeScript vào CI. |
| `bundletool` | Tạo APKs từ `app-play-release.aab` để kiểm tra kích thước tải & chạy thử cấu hình 16 KB | `NOT_RUN (MISSING_TOOL)` | Cài `bundletool` hoặc xác minh trên Google Play Console Internal Testing. |

---

## 3. Ghi chú về xử lý lỗ hổng `npm audit` (9 moderate)
- Toàn bộ 9 cảnh báo mức trung bình đều thuộc cùng một nguyên nhân gốc: gói `uuid` bắc cầu trong nhánh `firebase-admin@13.x`.
- `functions/` KHÔNG sử dụng gói `uuid` của `firebase-admin` để sinh token bảo mật (mã dự án sử dụng `node:crypto` `crypto.randomUUID()` / `crypto.randomBytes()`).
- Chưa chạy `npm audit fix --force` vì thao tác đó ép nâng major lên `firebase-admin@14.5.1`, có nguy cơ phá vỡ tương thích runtime Node/Emulator khi chưa kiểm định riêng. Cần lên lịch nâng cấp `firebase-admin` có kiểm thử riêng sau giai đoạn ổn định `v3.27.4`.
