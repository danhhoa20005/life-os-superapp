# 13 — Dependency, Supply-Chain, OTA & APK Security Report (`SEC-008`, `OTA-001`)

- **Commit xác minh:** `dcac1f5`
- **Trạng thái:** **`VERIFIED (Local Supply-Chain, OTA, Manifest & Preflight)` / `BLOCKED_EXTERNAL (External SAST/DAST Tools & Signed Production AAB)`**

## 1. SBOM CycloneDX 1.5 & Quét Phụ thuộc (`SEC-008`)

- **Công cụ kiểm chứng lặp lại được:** `scripts/generate_sbom_and_supply_chain_audit.py --check`
- **Tệp SBOM xuất ra:** `docs/upgrade_v2/SBOM_CYCLONEDX.json` (đồng bộ lockfiles, `0` drift khi kiểm tra `--check`)
- **Tổng số thành phần ghi nhận:** **`385` components** (Flutter/Dart `pubspec.lock`, `functions/package-lock.json`, `firebase/rules_tests/package-lock.json`, Gradle/Android).
- **Kết quả `npm audit` (`functions/` & `firebase/rules_tests/`):**
  - **Critical:** **`0`**
  - **High:** **`0`**
  - **Moderate:** **`8–9` lỗ hổng bắc cầu (transitive)** xuất phát từ chuỗi `firebase-tools` / `uuid` trong `devDependencies` / runtime Firebase CLI (đã triage, không chạm bề mặt thực thi đầu vào người dùng trên Cloud Functions production; theo dõi bản vá upstream `firebase-admin` / `firebase-tools`).
- **Quét bí mật nội bộ (Secret Scan):** **`0` vi phạm** trên toàn bộ **`944` tệp được git theo dõi** (kết hợp `firebase_env_preflight.py` và `GATE-20261129-193745-FULL`).
- **Bảo vệ CI Supply-Chain (`.github/workflows/ci.yml`):**
  - Đã bổ sung job `verify-supply-chain-and-sbom`.
  - Đã bật **fork PR guard** chống lộ secrets khi nhận PR từ fork bên ngoài.
  - Giữ nguyên cổng fail-closed chặn build release nếu thiếu signing secrets production (`45941928005` thất bại đúng thiết kế khi thiếu key).

## 2. Bảo mật OTA & Phân tách Kênh Phân phối (`OTA-001`)

| Yêu cầu | Tình trạng tại `dcac1f5` | Bằng chứng |
|---|---|---|
| Allowlist đường dẫn tải APK chặt | Chỉ cho phép đường dẫn đúng repo `danhhoa20005/life-os-superapp/releases/download/...`, không mở lỏng host | `test/unit/v2_w7_ota_play_policy_upgrade_test.dart` (`18/18 PASS`) |
| Chống chuyển hướng ngầm (`SSRF/Redirect`) | `followRedirects = false`, kiểm tra thủ công từng bước redirect theo allowlist | `lib/features/app_update/data/datasources/app_update_remote_datasource.dart` |
| Ghi tệp nguyên tử & giới hạn dung lượng | Ghi vào tệp tạm `.part`, giới hạn cứng **`200 MB`**, kiểm tra SHA-256 trước khi đổi tên | `test/unit/v2_w7_ota_play_policy_upgrade_test.dart` |
| Xác thực chữ ký APK trước khi cài đặt | Bắt buộc gọi `verifyApkSignature` đối chiếu fingerprint chứng chỉ ký hợp lệ trước `installApk` | `MainActivity.kt` + `test/unit/v2_w7_ota_play_policy_upgrade_test.dart` |
| Cách ly tuyệt đối nhánh Google Play (`playRelease`) | Kênh `play` **không thực hiện bất kỳ yêu cầu HTTP OTA nào** và gỡ bỏ quyền `REQUEST_INSTALL_PACKAGES` ở manifest | `verify_release_artifacts.py --repo-preflight` (`14/14 PASS`) |

## 3. Kiểm tra Merged Manifest & Khả năng căn chỉnh 16 KB ELF

- **Công cụ:** `python scripts/verify_release_artifacts.py --repo-preflight` → **`14 / 14 PASS`** (bao gồm kiểm tra 6 tệp AGP merged manifest mới nhất, tự lọc bản cache build cũ hơn `mtime` của `AndroidManifest.xml`).
- **Trình kiểm tra ELF 16 KB thuần Python tích hợp:** Đã cài đặt bộ đọc ELF header kiểm tra `p_align >= 16384` (0x4000) cho toàn bộ `.so` bên trong `.apk`/`.aab` ngay khi sản phẩm build ký production sẵn sàng.
- **Thuộc tính Manifest đã xác minh:** `android:usesCleartextTraffic="false"`, `android:allowBackup="false"`, `BootReceiver` `android:exported="false"`, không có quyền `READ_SMS` / `RECEIVE_SMS` / `READ_CALL_LOG`.

## 4. Công cụ Độc lập Chưa chạy (`NOT_RUN` / `BLOCKED_EXTERNAL`)

| Công cụ / Kiểm tra | Trạng thái | Nguyên nhân & Yêu cầu để chạy |
|---|---|---|
| **Gitleaks** (quét toàn bộ lịch sử Git) | **`NOT_RUN`** | Binary `gitleaks` chưa được cài trên máy host Windows này |
| **OSV-Scanner** & **Semgrep** | **`NOT_RUN`** | Chưa cài binary độc lập trong môi trường cục bộ; cần thêm vào CI hoặc chạy từ workstation DevSecOps |
| **MobSF** & **JADX** (phân tích tĩnh/động APK & AAB ký production) | **`BLOCKED_EXTERNAL`** | Chưa có tệp `.aab`/`.apk` ký production (`RELEASE-001`) và chưa triển khai container MobSF |
| Kiểm thử sideload & nâng cấp chữ ký trên máy Android thật (`githubRelease`) | **`BLOCKED_PHYSICAL_QA`** | Cần thiết bị Android thật và gói APK ký cùng chứng chỉ phát hành |
