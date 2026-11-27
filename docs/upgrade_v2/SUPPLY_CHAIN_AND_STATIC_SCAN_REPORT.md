# LIFE OS — SUPPLY CHAIN, SBOM & STATIC READINESS SCAN REPORT (`X12.02`, `X12.03`)

- **Thời điểm tạo báo cáo:** `2026-11-27T22:19:41+07:00`
- **Nhánh / HEAD:** `subagent-W6-SupplyChain-CI-Runbook-Eng-developer-d33425f9` @ `ea46c8de14c5fa474d033b93e6721ff84b17ece9`
- **Script sinh tự động:** `scripts/generate_sbom_and_supply_chain_audit.py`
- **Tệp SBOM chuẩn CycloneDX 1.5:** [`docs/upgrade_v2/SBOM_CYCLONEDX.json`](./SBOM_CYCLONEDX.json)
- **Serial Number SBOM:** `urn:uuid:9be0bc88-0cce-5c56-b724-45ba17ebac2a`
- **Nguyên tắc trung thực:** Mọi số liệu bên dưới được trích trực tiếp từ `pubspec.lock`, `functions/package-lock.json`, `assets/models/`, lệnh `npm audit --json --omit=dev` và kiểm tra tĩnh tệp cấu hình Android trên worktree hiện tại. Mọi công cụ bên ngoài chưa cài đặt hoặc thiếu artifact build (`MobSF`, `JADX`, `gitleaks`, `osv-scanner`, `semgrep`, `bundletool`, dynamic device scan) được ghi rõ **`NOT RUN`**.

---

## 1. Tổng hợp SBOM CycloneDX 1.5 (`X12.02`)

| Hệ sinh thái (`ecosystem`) | Nguồn (`lockfile`) | Tổng số component | Phân rã chi tiết |
|---|---|---:|---|
| **`pub` (Dart / Flutter)** | `pubspec.lock` | **124** | `direct main`: 22, `direct dev`: 6, `transitive`: 96 (hosted: 119, sdk: 5) |
| **`npm` (Cloud Functions Gen 2)** | `functions/package-lock.json` | **253** | `unique packages`: 227, `prod`: 252, `dev`: 1 (lockfileVersion 3) |
| **`ml-model` (AI & Voice Assets)** | `assets/models/` | **8** | FastText INT8 `.ftq`: 2, Metadata JSON: 2, ASR/VAD Placeholder (~16 KB, chưa tích hợp runtime): 4 |
| **Tổng cộng SBOM** | — | **385** | Chuẩn `CycloneDX 1.5` (`bomFormat: CycloneDX`, `specVersion: 1.5`) |

### 1.1. Đối chiếu các thành phần trọng yếu trong SBOM

| Thành phần | Ecosystem | Version | PURL | SHA-256 / Integrity |
|---|---|---|---|---|
| `flutter_bloc` | `pub` | `9.1.1` | `pkg:pub/flutter_bloc@9.1.1` | `SHA-256:cf51747952201a45...` |
| `cryptography` | `pub` | `2.9.0` | `pkg:pub/cryptography@2.9.0` | `SHA-256:3eda3029d34ec909...` |
| `firebase_core` | `pub` | `5.2.0` | `pkg:pub/firebase_core@5.2.0` | `SHA-256:1a3a65a71c5a2131...` |
| `firebase-admin` | `npm` | `13.10.0` | `pkg:npm/firebase-admin@13.10.0` | `SHA-512:adbb82ac9bd8470a...` |
| `firebase-functions` | `npm` | `6.6.0` | `pkg:npm/firebase-functions@6.6.0` | `SHA-512:c307e8e8917e37b1...` |
| `vn_financial_fasttext_v1.ftq` | `ml-model` | `3.0.0` | `pkg:generic/lifeos-models/vn_financial_fasttext_v1.ftq@3.0.0` | `SHA-256:10aac86ae5fcb545...` |
| `vn_money_split_fasttext_v1.ftq` | `ml-model` | `2.0.0` | `pkg:generic/lifeos-models/vn_money_split_fasttext_v1.ftq@2.0.0` | `SHA-256:570cd0296740cffa...` |

---

## 2. Kết quả `npm audit --json --omit=dev` & Phân loại Triage (`functions/`)

- **Lệnh thực thi:** `npm --prefix functions audit --json --omit=dev` (exit code `1`)
- **Tổng hợp lỗ hổng production (`--omit=dev`):** **Critical: `0`**, **High: `0`**, **Moderate: `9`**, **Low: `0`**, **Info: `0`** (Total: **`9`**).

| Package | Severity | Direct? | Chuỗi phụ thuộc / Advisory | Exploitability & Triage tại LifeOS | Hướng khắc phục |
|---|---|---|---|---|---|
| `@google-cloud/firestore` | `moderate` | `False` | Transitive via: google-gax | Không khai thác được trực tiếp trong `functions/src/`: mã nguồn chỉ dùng `node:crypto` (`randomUUID`/`randomBytes`/`sha256Hex`), không gọi `uuid` v3/v5/v6 với `buf` tùy chỉnh. | `firebase-admin@14.5.1 (major=True)` |
| `@google-cloud/storage` | `moderate` | `False` | Transitive via: retry-request, teeny-request | Không khai thác được trực tiếp trong `functions/src/`: mã nguồn chỉ dùng `node:crypto` (`randomUUID`/`randomBytes`/`sha256Hex`), không gọi `uuid` v3/v5/v6 với `buf` tùy chỉnh. | `firebase-admin@14.5.1 (major=True)` |
| `firebase-admin` | `moderate` | `True` | Transitive via: @google-cloud/firestore, @google-cloud/storage | Không khai thác được trực tiếp trong `functions/src/`: mã nguồn chỉ dùng `node:crypto` (`randomUUID`/`randomBytes`/`sha256Hex`), không gọi `uuid` v3/v5/v6 với `buf` tùy chỉnh. | `firebase-admin@14.5.1 (major=True)` |
| `firebase-functions` | `moderate` | `True` | Transitive via: firebase-admin | Không khai thác được trực tiếp trong `functions/src/`: mã nguồn chỉ dùng `node:crypto` (`randomUUID`/`randomBytes`/`sha256Hex`), không gọi `uuid` v3/v5/v6 với `buf` tùy chỉnh. | `firebase-functions@7.4.0 (major=True)` |
| `gaxios` | `moderate` | `False` | Transitive via: uuid | Không khai thác được trực tiếp trong `functions/src/`: mã nguồn chỉ dùng `node:crypto` (`randomUUID`/`randomBytes`/`sha256Hex`), không gọi `uuid` v3/v5/v6 với `buf` tùy chỉnh. | `minor/patch update (constrained by parent firebase-admin@14.5.1)` |
| `google-gax` | `moderate` | `False` | Transitive via: retry-request, uuid | Không khai thác được trực tiếp trong `functions/src/`: mã nguồn chỉ dùng `node:crypto` (`randomUUID`/`randomBytes`/`sha256Hex`), không gọi `uuid` v3/v5/v6 với `buf` tùy chỉnh. | `firebase-admin@14.5.1 (major=True)` |
| `retry-request` | `moderate` | `False` | Transitive via: teeny-request | Không khai thác được trực tiếp trong `functions/src/`: mã nguồn chỉ dùng `node:crypto` (`randomUUID`/`randomBytes`/`sha256Hex`), không gọi `uuid` v3/v5/v6 với `buf` tùy chỉnh. | `firebase-admin@14.5.1 (major=True)` |
| `teeny-request` | `moderate` | `False` | Transitive via: uuid | Không khai thác được trực tiếp trong `functions/src/`: mã nguồn chỉ dùng `node:crypto` (`randomUUID`/`randomBytes`/`sha256Hex`), không gọi `uuid` v3/v5/v6 với `buf` tùy chỉnh. | `firebase-admin@14.5.1 (major=True)` |
| `uuid` | `moderate` | `False` | uuid: Missing buffer bounds check in v3/v5/v6 when buf is provided (CVSS 7.5, CWE-787, CWE-1285) | Không khai thác được trực tiếp trong `functions/src/`: mã nguồn chỉ dùng `node:crypto` (`randomUUID`/`randomBytes`/`sha256Hex`), không gọi `uuid` v3/v5/v6 với `buf` tùy chỉnh. | `firebase-admin@14.5.1 (major=True)` |

> **Quyết định kỹ thuật (`X02.06`):** Giữ nguyên `firebase-admin@^13.0.2` trong phạm vi W6 vì bản vá `firebase-admin@14.5.1` là nâng **semver major**, có nguy cơ thay đổi hành vi runtime Firestore/Auth Gen 2. Đã khóa kế hoạch nâng cấp `firebase-admin@14.x` kèm toàn bộ bộ test Firebase Emulator ở sprint phụ thuộc riêng.

---

## 3. Kiểm tra Secret Patterns trong Working Tree (`X12.02` / `X02.05`)

- **Số tệp văn bản đã quét:** `802` (theo `git ls-files --cached --others --exclude-standard`).
- **Phát hiện khóa bí mật cứng (`PEM private key`, `ghp_`, `sk-`, `AKIA`, `xox`, `ya29.`, raw JWT, service account `private_key`):** **`0`**.
- **Phát hiện `AIza...` ngoài danh sách public Firebase config / test fixture:** **`0`**.
- **Khóa cấu hình công khai Firebase SDK (INFO, không phải secret server):** `5` dòng trong `lib/firebase_options.dart`, `android/app/google-services.json`, `ios/Runner/GoogleService-Info.plist` (bắt buộc bảo vệ bằng Firestore Security Rules + App Check `X02.04`).
- **Chuỗi mẫu tổng hợp trong `test/` (INFO):** `13` dòng dùng để kiểm thử bộ lọc `ErrorMapper` / `GeminiPrivacySanitizer`.
- **Gitleaks toàn lịch sử commit Git:** **`NOT RUN (MISSING_TOOL)`** — `gitleaks` chưa được cài trên máy hiện tại.

---

## 4. Kiểm kê Giấy phép (License Inventory: Dart / Flutter / NPM / AI & Speech Models)

### 4.1. Dart / Flutter (`pubspec.lock`)

| Giấy phép (SPDX) | Số gói | Ghi chú tuân thủ thương mại |
|---|---:|---|
| `BSD-3-Clause` | 92 | Permissive — tương thích phân phối Google Play & GitHub OTA |
| `MIT` | 24 | Permissive — tương thích phân phối Google Play & GitHub OTA |
| `Apache-2.0` | 6 | Permissive — tương thích phân phối Google Play & GitHub OTA |
| `BSD-2-Clause` | 2 | Permissive — tương thích phân phối Google Play & GitHub OTA |

### 4.2. Node.js Cloud Functions (`functions/package-lock.json`)

| Giấy phép | Số gói | Ghi chú |
|---|---:|---|
| `MIT` | 187 | Permissive / Server-side only (không đóng gói vào APK/AAB). |
| `Apache-2.0` | 40 | Permissive / Server-side only (không đóng gói vào APK/AAB). |
| `BSD-3-Clause` | 12 | Permissive / Server-side only (không đóng gói vào APK/AAB). |
| `ISC` | 11 | Permissive / Server-side only (không đóng gói vào APK/AAB). |
| `0BSD` | 1 | Permissive / Server-side only (không đóng gói vào APK/AAB). |
| `BSD-2-Clause` | 1 | Permissive / Server-side only (không đóng gói vào APK/AAB). |
| `Undeclared-In-Lockfile` | 1 | `limiter@1.1.5` không khai báo trường `license` trong `package-lock.json`; cần đối chiếu `package.json` khi rà soát định kỳ. |

### 4.3. Mô hình AI & Bộ máy Giọng nói (`assets/models/` — FastText, Vosk, Sherpa-ONNX)

| Tài sản / Bộ máy | Giấy phép | Trạng thái thực tế trong bản dựng hiện hành | Tuân thủ & Chặn rủi ro |
|---|---|---|---|
| `vn_financial_fasttext_v1.ftq` (`v3.0.0`) | **`MIT`** | **Đang tích hợp production** (Dart Isolate + C++17 NDK `liblifeos_fasttext.so`) | Đạt thương mại; có SHA-256 cố định trong SBOM & Model Card. |
| `vn_money_split_fasttext_v1.ftq` (`v2.0.0`) | **`MIT`** | **Đang tích hợp production** | Đạt thương mại; chỉ phân loại ý định, toán chia tiền chạy thuật toán `BigInt` Hamilton. |
| **Vosk** (`vosk_model_small_vn_0_4.bin`) | `Apache-2.0` (ứng viên) | **Placeholder 16.590 bytes — CHƯA TÍCH HỢP RUNTIME** | Bị khóa tại `LocalAsrModelCatalog` (`runtimeIntegrated: false`); `M17.03` đang `BLOCKED` chờ Owner ADR. |
| **Sherpa-ONNX + Silero VAD** (`sherpa_onnx_whisper_tiny_int8.bin`, `sherpa_onnx_zipformer_vi_30m_int8.bin`, `silero_vad_v5.onnx`) | Runtime `Apache-2.0` / `MIT`; trọng số cộng đồng một số bản mang `CC-BY-NC-ND-4.0` | **Placeholder ~16 KB — CHƯA TÍCH HỢP RUNTIME** | Cấm cứng các checkpoint `CC-BY-NC-ND-4.0` qua `LocalAsrLicenseBlockedException` (`commercialAllowed: false`). |

---

## 5. Kiểm tra Tĩnh Cấu hình Android, Manifest, Network Security & Flavor (`X12.03` Static Readiness)

| Hạng mục kiểm tra | Trạng thái | Mức độ | Bằng chứng thực tế |
|---|---|---|---|
| `android_allow_backup_false` | **PASS** | HIGH | android/app/src/main/AndroidManifest.xml: android:allowBackup="false" |
| `android_no_debuggable_flag_in_main` | **PASS** | HIGH | android/app/src/main/AndroidManifest.xml: android:debuggable not set |
| `android_no_uses_cleartext_flag_in_main` | **PASS** | HIGH | android/app/src/main/AndroidManifest.xml: android:usesCleartextTraffic not set |
| `android_network_security_config_bound` | **PASS** | HIGH | android:networkSecurityConfig="@xml/network_security_config" |
| `android_no_sms_calllog_contacts_location_permissions` | **PASS** | HIGH | Declared permissions (12): INTERNET, MODIFY_AUDIO_SETTINGS, POST_NOTIFICATIONS, READ_CALENDAR, RECEIVE_BOOT_COMPLETED, RECORD_AUDIO, REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, SCHEDULE_EXACT_ALARM, USE_FULL_SCREEN_INTENT, VIBRATE, WAKE_LOCK, WRITE_CALENDAR; forbidden found=[] |
| `android_notification_listener_protected` | **PASS** | HIGH | BankNotificationListenerService gated by BIND_NOTIFICATION_LISTENER_SERVICE |
| `android_file_provider_not_exported` | **PASS** | HIGH | FileProvider android:exported="false" |
| `release_cleartext_traffic_disabled` | **PASS** | HIGH | android/app/src/main/res/xml/network_security_config.xml: base-config cleartextTrafficPermitted="false" |
| `debug_cleartext_restricted_to_loopback_only` | **PASS** | MEDIUM | debug network_security_config base=false, cleartext domains=['127.0.0.1', 'localhost', '10.0.2.2'] |
| `play_manifest_removes_restricted_permissions` | **PASS** | HIGH | play/AndroidManifest.xml tools:node=remove for ['REQUEST_IGNORE_BATTERY_OPTIMIZATIONS', 'REQUEST_INSTALL_PACKAGES', 'USE_EXACT_ALARM', 'USE_FULL_SCREEN_INTENT'] |
| `github_manifest_scopes_ota_install_permission` | **PASS** | HIGH | github/AndroidManifest.xml declares REQUEST_INSTALL_PACKAGES solely in github flavor |
| `android_backup_and_extraction_exclude_vault_and_bank_queue` | **PASS** | HIGH | backup_rules.xml & data_extraction_rules.xml exclude Keystore vault prefs & bank signal queue |
| `gradle_flavor_ota_flags_isolated` | **PASS** | HIGH | build.gradle.kts: github ENABLE_GITHUB_OTA=true, play ENABLE_GITHUB_OTA=false |
| `gradle_release_r8_minify_and_shrink_enabled` | **PASS** | HIGH | build.gradle.kts release: isMinifyEnabled=true, isShrinkResources=true |
| `gradle_release_signing_fail_closed` | **PASS** | HIGH | build.gradle.kts enforces fail-closed release signing gate |
| `ndk_cpp_16kb_page_size_linker_flag` | **PASS** | HIGH | android/app/src/main/cpp/CMakeLists.txt sets -Wl,-z,max-page-size=16384 |
| `signing_expected_certs_pinned_and_debug_rejected` | **PASS** | HIGH | expected_certs.json pins github/play SHA-256 (41dacd832b32...) & blocks Android Debug |

- **Tổng quyền khai báo trong `main/AndroidManifest.xml` (12):** `INTERNET`, `MODIFY_AUDIO_SETTINGS`, `POST_NOTIFICATIONS`, `READ_CALENDAR`, `RECEIVE_BOOT_COMPLETED`, `RECORD_AUDIO`, `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`, `SCHEDULE_EXACT_ALARM`, `USE_FULL_SCREEN_INTENT`, `VIBRATE`, `WAKE_LOCK`, `WRITE_CALENDAR`
- **Thành phần `android:exported="true"` (6):** `activity:.MainActivity`, `service:.BankNotificationListenerService [perm=BIND_NOTIFICATION_LISTENER_SERVICE]`, `receiver:.VoiceQuickWidgetProvider`, `receiver:.WealthNetWorthWidgetProvider`, `receiver:.GroupSplitWidgetProvider`, `receiver:.DailySafeSpendWidgetProvider`

---

## 6. Công cụ Quét Ngoài & Kiểm thử Thiết bị Chưa Chạy (`NOT RUN` — Báo cáo Trung thực)

> Không có tệp `.apk` hoặc `.aab` nào được build sẵn trong `build/` của worktree hiện tại, và các công cụ quét nhị phân ngoài chưa được cài đặt trên máy trạm này. Tuyệt đối không tạo kết quả MobSF/JADX giả.

| Công cụ / Kiểm tra | Mục đích | Trạng thái thực tế | Điều kiện mở khóa |
|---|---|---|---|
| **MobSF (Static + Dynamic)** | Quét APK/AAB toàn diện theo OWASP MASVS | **`NOT RUN (MISSING_TOOL & NO_BUILT_ARTIFACT)`** | Cài MobSF local + build signed APK/AAB sau khi mở khóa `REL-01`. |
| **JADX** | Kiểm tra mã dịch ngược DEX/Smali & chuỗi nhúng trong APK thật | **`NOT RUN (MISSING_TOOL & NO_BUILT_ARTIFACT)`** | Cài `jadx` + build APK release `github`/`play`. |
| **Gitleaks** | Quét toàn bộ lịch sử commit Git (không chỉ HEAD working tree) | **`NOT RUN (MISSING_TOOL)`** | Cài `gitleaks` hoặc chạy trong GitHub Actions security job. |
| **OSV-Scanner** | Đối chiếu `pubspec.lock`, `package-lock.json`, Gradle với OSV DB | **`NOT RUN (MISSING_TOOL)`** | Cài `osv-scanner` trên CI/máy trạm. |
| **Semgrep** | SAST quy tắc bảo mật TypeScript / Kotlin / Dart | **`NOT RUN (MISSING_TOOL)`** | Cài `semgrep` với ruleset OWASP. |
| **apksigner / bundletool / zipalign / readelf (fresh W6 binary)** | Xác minh chữ ký release, bundle splits và ELF 16 KB trên artifact W6 mới | **`NOT RUN (MISSING_TOOL & NO_BUILT_ARTIFACT)`** | Chạy trên GitHub Actions `publish-android-ota-release` hoặc máy trạm có Android SDK Build-Tools & NDK. |
| **Dynamic Device / MITM TLS Inspection** | Bắt gói mạng runtime (Strict Offline, Certificate/TLS, Play Integrity) | **`NOT RUN (NO_PHYSICAL_DEVICE / BLOCKED)`** | Cắm thiết bị Android vật lý (`X11.05`) + staging (`X13.03`). |
