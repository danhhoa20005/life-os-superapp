# LIFE OS — RELEASE ARTIFACT VERIFICATION & CI EVIDENCE REGISTRY (`X14.03` & `X12.05`)

- **Phạm vi đặc tả:** LifeOS Master Upgrade Spec v2 — **`X14.03` [P0]** (Release Artifact Check) & **`X12.05` [P1]** (CI Evidence & Regression Prevention)
- **Baseline / Branch gốc:** `agy/v3.27.4-security-stabilization` @ `a5f6cfb`
- **Gói ứng dụng (`pubspec.yaml` & `build.gradle.kts`):** `vn.lifeos.app.life_os` | `version: 3.27.4+49` (`versionName = 3.27.4`, `versionCode = 49`)
- **Công cụ kiểm chứng tự động:** [`scripts/verify_release_artifacts.py`](../../scripts/verify_release_artifacts.py)
- **Kiểm thử hồi quy tự động:** [`test/unit/v2_w7_release_artifact_and_ci_evidence_test.dart`](../../test/unit/v2_w7_release_artifact_and_ci_evidence_test.dart)
- **Nguyên tắc trung thực:** Tuyệt đối **không** tạo khóa ký giả, **không** sửa `docs/upgrade_v2/state/owner_approvals.json`, **không** push/tag/publish GitHub Release. Các bản ký phát hành chính thức (`M15.05`, `X12.04`, `X14.05`), kiểm thử Play Console (`X14.04`) và thiết bị vật lý 16 KB (`X11.05`) giữ nguyên trạng thái **`BLOCKED` / `NOT RUN`**.

---

## Phần 1 — So sánh Merged Manifest `playRelease` vs `githubRelease` (`X14.03`)

### 1.1. Bằng chứng thực thi Gradle & `verify_release_artifacts.py --repo-preflight`

Trên worktree nền (`a5f6cfb`), cấu hình nguồn và **merged manifests do AGP `9.1.0` / Gradle `9.3.1` tổng hợp trực tiếp** đã được kiểm tra qua 3 bước xác thực độc lập:

1. **Kiểm chứng Fail-Closed Signing Gate mặc định (không có keystore phát hành):**
   - Lệnh: `gradle.bat :app:processPlayReleaseMainManifest :app:processGithubReleaseMainManifest --no-daemon`
   - Kết quả thật: **EXIT `1` (`BUILD FAILED`)** tại `prePlayReleaseBuild` với ngoại lệ chuẩn:
     `F16 / APP-02 Security Gate (FAIL-CLOSED): Release build (prePlayReleaseBuild) requires a valid production release keystore via android/key.properties or LIFEOS_RELEASE_STORE_FILE / ... Refusing to fall back to Android Debug signing key.`
   - Kết luận: Không có bất kỳ đường vòng nào âm thầm fallback sang `debug.keystore` khi thiếu khóa phát hành.

2. **Kiểm tra Merged Manifest thực tế (`playDebug` / `githubDebug` & `playRelease` / `githubRelease`):**
   - Lệnh 1: `gradle.bat :app:processPlayDebugMainManifest :app:processGithubDebugMainManifest --no-daemon` $\rightarrow$ **EXIT `0` (`BUILD SUCCESSFUL`)**, xuất `build/app/intermediates/merged_manifest/{playDebug,githubDebug}/.../AndroidManifest.xml`.
   - Lệnh 2 (manifest-merge only với opt-in cục bộ tường minh `LIFEOS_ALLOW_DEBUG_SIGNED_RELEASE=true`, không build hay ký APK/AAB): `gradle.bat :app:processPlayReleaseMainManifest :app:processGithubReleaseMainManifest --no-daemon` $\rightarrow$ **EXIT `0` (`BUILD SUCCESSFUL`)**, xuất `build/app/intermediates/merged_manifest/{playRelease,githubRelease}/.../AndroidManifest.xml` (đã dọn sạch `build/` sau khi kiểm tra để giữ repo sạch).
   - Lưu ý kỹ thuật trung thực: Khi gọi `gradle.bat` trực tiếp (không qua `flutter build`), `FlutterPlugin.kt` dùng mặc định `versionCode="1"` và `versionName="1.0"` (cộng hậu tố `-debugsigned` khi bật `LIFEOS_ALLOW_DEBUG_SIGNED_RELEASE=true`), còn khi build qua `flutter build apk/appbundle`, Flutter CLI truyền `3.27.3` và `48` từ `pubspec.yaml` vào `flutter.versionName` / `flutter.versionCode`.

3. **Kiểm tra tĩnh & merged manifest qua `scripts/verify_release_artifacts.py --repo-preflight --json`:**
   - Kết quả: **`ok: true`**, **14/14 checks `PASS`** (13 check cấu hình nguồn + `merged_manifests_live_verification` trên cả 4 merged manifests `playRelease`, `githubRelease`, `playDebug`, `githubDebug`; exit code `0` cả khi `build/` tồn tại lẫn sau khi dọn sạch `build/`).

---

### 1.2. Bảng đối chiếu `playRelease` vs `githubRelease` (Nguồn + Merged Manifest AGP `9.1.0`)

| Tiêu chí kiểm tra | `playRelease` (Google Play `.aab`) | `githubRelease` (GitHub OTA `.apk`) | Nguồn đối chiếu & Bằng chứng |
|---|---|---|---|
| **`applicationId` / `package` / `namespace`** | `vn.lifeos.app.life_os` | `vn.lifeos.app.life_os` | `android/app/build.gradle.kts`, `google-services.json`, merged `<manifest package="vn.lifeos.app.life_os">` |
| **`minSdk` / `targetSdk` / `compileSdk`** | `24` / `36` / `36` | `24` / `36` / `36` | `build.gradle.kts` (`flutter.*`), `FlutterExtension.kt` (`Flutter 3.47.0`), merged `<uses-sdk android:minSdkVersion="24" android:targetSdkVersion="36" />` |
| **`versionName` & `versionCode`** | `3.27.4` & `49` *(qua `pubspec.yaml` + Flutter CLI)* | `3.27.4` & `49` *(qua `pubspec.yaml` + Flutter CLI)* | `pubspec.yaml` (`version: 3.27.4+49`) $\leftrightarrow$ `build.gradle.kts` (`flutter.versionName` / `flutter.versionCode`) |
| **`BuildConfig.DISTRIBUTION_FLAVOR`** | `"play"` | `"github"` | `android/app/build.gradle.kts` (`productFlavors`) |
| **`BuildConfig.ENABLE_GITHUB_OTA`** | **`false`** (tắt hoàn toàn tự cập nhật APK) | **`true`** (kèm xác minh SHA-256 + signing lineage) | `android/app/build.gradle.kts`, `LifeOsApkSignatureVerifier.kt` |
| **`REQUEST_INSTALL_PACKAGES`** | **KHÔNG CÓ** (gỡ chủ động qua `tools:node="remove"`) | **CÓ** (`android/app/src/github/AndroidManifest.xml`) | `play/AndroidManifest.xml` vs `github/AndroidManifest.xml` + merged manifest |
| **`USE_EXACT_ALARM`** | **KHÔNG CÓ** (`tools:node="remove"` chặn cả dependency kéo vào) | **KHÔNG CÓ** | `play/AndroidManifest.xml`, merged manifest `playRelease` & `githubRelease` |
| **`USE_FULL_SCREEN_INTENT`** | **KHÔNG CÓ** (gỡ qua `tools:node="remove"`) | **CÓ** (kế thừa từ `main/AndroidManifest.xml`) | `play/AndroidManifest.xml` vs merged `githubRelease` |
| **`REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`** | **KHÔNG CÓ** (gỡ qua `tools:node="remove"`) | **CÓ** (kế thừa từ `main/AndroidManifest.xml`) | `play/AndroidManifest.xml` vs merged `githubRelease` |
| **`READ_SMS` / `RECEIVE_SMS` / `SEND_SMS` / `READ_CALL_LOG`** | **KHÔNG CÓ** (`0` quyền SMS/Call Log) | **KHÔNG CÓ** (`0` quyền SMS/Call Log) | `main/AndroidManifest.xml`, `playRelease`, `githubRelease` |
| **Tổng số quyền trong Merged Manifest** | **16 quyền** (10 từ `main` sau strip + 6 từ Firebase/Biometric/AndroidX) | **19 quyền** (`playRelease` + `REQUEST_INSTALL_PACKAGES`, `USE_FULL_SCREEN_INTENT`, `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`) | AGP `9.1.0` `process*ReleaseMainManifest` |
| **`android:allowBackup`** | **`false`** (+ loại trừ vault & bank DB trong `backup_rules.xml` & `data_extraction_rules.xml`) | **`false`** (+ loại trừ vault & bank DB) | `main/AndroidManifest.xml`, merged manifest, `xml/backup_rules.xml`, `xml/data_extraction_rules.xml` |
| **`android:networkSecurityConfig`** | **`@xml/network_security_config`** (`cleartextTrafficPermitted="false"`, `0` domain ngoại lệ HTTP) | **`@xml/network_security_config`** (`cleartextTrafficPermitted="false"`, `0` domain ngoại lệ HTTP) | `main/res/xml/network_security_config.xml` (riêng `src/debug/` chỉ mở `127.0.0.1`, `localhost`, `10.0.2.2`) |
| **`android:debuggable`** | **Không bật** (`false` trong release) | **Không bật** (`false` trong release) | `main/AndroidManifest.xml` + merged `*Release` manifest |
| **`android:extractNativeLibs`** | **`false`** (bắt buộc lưu `.so` không nén & căn chỉnh 16 KB) | **`false`** (bắt buộc lưu `.so` không nén & căn chỉnh 16 KB) | AGP `9.1.0` merged manifest (`targetSdk >= 23`) |
| **`LifeOsBootAlarmReceiver` (`exported`)** | **`android:exported="false"`** | **`android:exported="false"`** | `main/AndroidManifest.xml` & merged manifest |
| **Thành phần nội bộ khác (`exported="false"`)** | `FileProvider`, `LifeOsWidgetActionReceiver`, `LifeOsAlarmReceiver`, `LifeOsWidgetQuickOverlayActivity`, `FlutterFirebaseMessagingService`, `FirebaseMessagingService`, `androidx.startup.InitializationProvider` | Tương tự | Merged manifest `playRelease` & `githubRelease` |
| **Thành phần `exported="true"` hợp lệ** | `MainActivity` (Launcher), `BankNotificationListenerService` (`BIND_NOTIFICATION_LISTENER_SERVICE`), 4 AppWidgets (`APPWIDGET_UPDATE`), Firebase Auth `GenericIdpActivity`/`RecaptchaActivity`, `FlutterFirebaseMessagingReceiver`/`FirebaseInstanceIdReceiver` (`c2dm.permission.SEND`), `RevocationBoundService` (`REVOCATION_NOTIFICATION`), `ProfileInstallReceiver` (`DUMP`) | Tương tự | Merged manifest `playRelease` & `githubRelease` |
| **R8 & Resource Shrinker (Release)** | `isMinifyEnabled = true`, `isShrinkResources = true`, `proguard-android-optimize.txt` + `proguard-rules.pro` | `isMinifyEnabled = true`, `isShrinkResources = true`, `proguard-rules.pro` | `android/app/build.gradle.kts`, `android/app/proguard-rules.pro` |
| **Cờ Linker 16 KB Page Size (NDK C++17)** | `-Wl,-z,max-page-size=16384` (`liblifeos_fasttext.so`, `ndkVersion = 28.2.13676358`) | `-Wl,-z,max-page-size=16384` (`liblifeos_fasttext.so`) | `android/app/src/main/cpp/CMakeLists.txt` |
| **Fail-Closed Signing Gate** | `signingConfig = null` nếu thiếu release keystore; chặn tại `gradle.taskGraph.whenReady` (`GradleException`); cấm `LIFEOS_ALLOW_DEBUG_SIGNED_RELEASE` khi `CI=true`, `LIFEOS_REQUIRE_RELEASE_SIGNING=true`, hoặc tag `v*` | Tương tự | `android/app/build.gradle.kts`, `android/signing/expected_certs.json` |

---

## Phần 2 — Kiểm chứng Binary & Giới hạn Trung thực (`X14.03`)

### 2.1. Quy trình kiểm chứng nhị phân `.aab` (Play) và `.apk` (GitHub)

Sau khi Owner cung cấp keystore phát hành hợp lệ và build tạo ra artifact thật (`app-play-release.aab` hoặc `life-os-v<ver>-github-arm64-v8a.apk`), bắt buộc chạy cổng kiểm chứng nhị phân [`scripts/verify_release_artifacts.py`](../../scripts/verify_release_artifacts.py) trước khi phân phối:

```bash
# Kiểm tra GitHub Release APK
python scripts/verify_release_artifacts.py \
  --artifact build/app/outputs/flutter-apk/app-arm64-v8a-github-release.apk \
  --flavor github \
  --expected-sha256 <64-hex-sha256> \
  --json

# Kiểm tra Google Play Release AAB
python scripts/verify_release_artifacts.py \
  --artifact build/app/outputs/bundle/playRelease/app-play-release.aab \
  --flavor play \
  --expected-sha256 <64-hex-sha256> \
  --json

# Kiểm tra chữ ký độc lập bằng Android SDK Build-Tools (GitHub OTA / Play)
bash scripts/verify_apk_signature.sh --apk <path.apk> --channel github
```

Cơ chế kiểm chứng nhị phân thực hiện **5 lớp kiểm tra fail-closed** (thuần Python `zipfile` + `struct` + `hashlib`, kết hợp tự động `apksigner` / `aapt2` khi có Android Build-Tools):

1. **Toàn vẹn tệp & SHA-256:** Đọc từng chunk 64 KiB tính `sha256sum` thật, kiểm tra CRC toàn bộ ZIP archive (`zipfile.testzip()`), đối chiếu khớp 100% với `--expected-sha256` nếu được cung cấp.
2. **ZIP 16 KB Data Offset (`extractNativeLibs="false"`):** Đọc trực tiếp **Local File Header** (`PK\x03\x04` tại `header_offset`) của từng tệp `.so` (`lib/<abi>/*.so` trong `.apk` hoặc `<module>/lib/<abi>/*.so` trong `.aab`), tính `data_offset = header_offset + 30 + fname_len + extra_len`:
   - Trong `.apk`: bắt buộc `.so` lưu không nén (`ZIP_STORED`) và `data_offset % 16384 == 0`.
   - Trong `.aab`: nếu `.so` lưu `ZIP_STORED` thì bắt buộc `data_offset % 16384 == 0`.
3. **Phân tích trực tiếp ELF32 / ELF64 `PT_LOAD` (`p_align >= 16384`):** Phân tích header ELF bằng `struct.unpack` (hỗ trợ cả ELF32 & ELF64, little/big endian), duyệt toàn bộ bảng `Elf*_Phdr` cho mọi segment `PT_LOAD` (`p_type == 1`). **FAIL-CLOSED ngay lập tức** nếu phát hiện bất kỳ thư viện `.so` nào có `p_align < 16384` (chẳng hạn binary 4 KB `p_align == 4096`).
4. **Kiểm kê ABI bắt buộc:** Thống kê toàn bộ ABI có mặt (`arm64-v8a`, `armeabi-v7a`, `x86_64`, ...) và từ chối nếu thiếu `arm64-v8a`.
5. **Chữ ký phát hành & Chặn cứng Android Debug Key:**
   - Kiểm tra bắt buộc sự tồn tại của `META-INF/*.RSA` / `*.DSA` / `*.EC` hoặc **APK Signing Block v2/v3** (`APK Sig Block 42`). Artifact chưa ký bị từ chối ngay (`NO_SIGNATURE_FOUND`).
   - Quét trực tiếp payload chữ ký + chạy `apksigner verify --verbose --print-certs` (với `.apk` đã biên dịch): **FAIL-CLOSED** nếu thấy `CN=Android Debug` / `Android Debug` / `androiddebugkey` hoặc SHA-256 debug bị chặn (`3c1738043f4ed47e6f5f5724ab3e9fd0b24e89fde667af43670cb630e4d5176b` trong `android/signing/expected_certs.json`), hoặc chứng chỉ ký thực tế không khớp `channels.<flavor>.cert_sha256` (`41dacd832b321b7be6b7039c6fc8399656353a984ad21ec352b23def1080c999`).
   - Khi có `aapt2` trên `.apk` đã biên dịch: xác minh `package: name='vn.lifeos.app.life_os'`, `sdkVersion:'24'`, `targetSdkVersion:'36'`, không chứa hậu tố `-debugsigned`, và kiểm tra tập quyền theo đúng flavor (`play` vs `github`).

*(Ghi chú: Đã kiểm chứng logic kiểm tra nhị phân này bằng 2 APK giả lập tổng hợp trong `test/unit/v2_w7_release_artifact_and_ci_evidence_test.dart`: Case 1 ELF64 `p_align == 16384` + ZIP offset bội `16384` PASS; Case 2 ELF64 4 KB `p_align == 4096` và Case chứa `CN=Android Debug` trong `META-INF/CERT.RSA` đều FAIL-CLOSED với exit code `!= 0`.)*

---

### 2.2. Giới hạn Trung thực — Các Hạng mục Release & Thiết bị đang `BLOCKED` / `NOT RUN`

Tại thời điểm lập hồ sơ (worktree baseline `a5f6cfb`), **không có** bản `.aab` Play hay `.apk` GitHub phát hành chính thức nào được ký thật trong kho mã nguồn, vì các bí mật ký số và thao tác phê duyệt bên ngoài thuộc quyền kiểm soát độc quyền của Owner:

| Task ID | Hạng mục | Trạng thái thực tế | Lý do chặn & Điều kiện mở khóa bởi Owner |
|---|---|---|---|
| **`M15.05`** | Release governance & phát hành chính thức (`W7`, P0) | **`BLOCKED` / `NOT RUN`** | Thiếu 4 secrets ký số + biến chứng chỉ trên GitHub Actions (`REL-01`) và khóa `allow_release_publish: false`, `allow_git_tag: false`, `allow_git_push: false` trong `docs/upgrade_v2/state/owner_approvals.json`. |
| **`X12.04`** | Signed CI release pipeline (`W7`, P0) | **`BLOCKED` / `NOT RUN`** | Workflow `publish-android-ota-release` bị khóa fail-closed (`LIFEOS_REQUIRE_RELEASE_SIGNING='true'`, `LIFEOS_ALLOW_DEBUG_SIGNED_RELEASE='false'`) cho tới khi Owner nạp `LIFEOS_RELEASE_KEYSTORE_BASE64`, `LIFEOS_RELEASE_STORE_PASSWORD`, `LIFEOS_RELEASE_KEY_ALIAS`, `LIFEOS_RELEASE_KEY_PASSWORD` và `LIFEOS_GITHUB_RELEASE_CERT_SHA256` trong GitHub Repository Settings. |
| **`X11.05`** | Kiểm thử thiết bị vật lý đa OEM & trang bộ nhớ **16 KB** (`W7`, P1) | **`BLOCKED` / `NOT RUN`** | Chưa gắn thiết bị Android 15/16 chạy kernel 16 KB page-size (hoặc Pixel 16 KB emulator / Play Internal Testing track) để cài đặt và chạy thực tế `.aab`/`.apk` (`QA-02`). Hiện mới xác minh ở mức cờ linker CMake (`-Wl,-z,max-page-size=16384`) và trình phân tích ELF/ZIP tự động. |
| **`X14.04`** | Store listing, Data Safety & Play Reviewer path (`W7`, P1) | **`BLOCKED` / `NOT RUN`** | Yêu cầu quyền truy cập Google Play Console của Owner (`PRIV-02`) để hoàn thiện Data Safety, Permissions Declaration, tài khoản reviewer tổng hợp và xác nhận URL HTTPS công khai (`privacy-policy.html`, `delete-account.html`). |
| **`X14.05`** | Quyết định phát hành Production & Go-Live (`W7`, P0) | **`BLOCKED` / `NOT RUN`** | Yêu cầu toàn bộ 15 cổng `G01..G15` đạt `PASS` và chữ ký chấp thuận tường minh từ Owner trong `RELEASE_READINESS.md` + `owner_approvals.json`. |

---

## Phần 3 — CI Evidence & Regression Prevention Registry (`X12.05`)

### 3.1. Ánh xạ Toàn bộ Jobs trong `.github/workflows/ci.yml` $\rightarrow$ Artifacts & Evidence

| Job trong `.github/workflows/ci.yml` | Trigger & Quyền (`permissions`) | Toolchain Pinned | Kiểm tra thực thi | Artifacts / Bằng chứng xuất ra | Trạng thái thiết kế |
|---|---|---|---|---|---|
| **`verify-flutter-and-android-flavors`** | `push` (`main`, `v*`), `pull_request` (`main`); `contents: read` | `Temurin JDK 17`, `Flutter 3.47.0` (`stable`) | `flutter pub get`, `dart format --output=none --set-exit-if-changed lib test`, `flutter analyze --fatal-infos --fatal-warnings`, `flutter test --coverage --reporter expanded`, `flutter test test/widget/ux_golden_qa_test.dart --update-goldens` (review-only), `flutter build web --release`, `flutter build apk --debug --flavor github --target-platform android-arm64`, `flutter build appbundle --debug --flavor play`, `./gradlew :app:testPlayDebugUnitTest :app:testGithubDebugUnitTest` | Báo cáo test Flutter + `coverage/lcov.info` (JUnit/coverage), artifact **`golden-review-${{ github.sha }}`** (`test/failures/` + ảnh golden Linux), web release bundle `build/web/`, dual-flavor Android debug artifacts & Gradle unit test reports | **Gating (Active)** *(bước render Linux golden đặt `continue-on-error: true` phục vụ review hình ảnh)* |
| **`verify-cloud-functions`** | `push` (`main`, `v*`), `pull_request` (`main`); `contents: read` | `Node.js 22`, `npm ci` (`functions/package-lock.json`) | `npm run typecheck`, `npm test` (working-directory: `functions`) | Kết quả biên dịch TypeScript strict & unit test Cloud Functions Gen 2 (`security`, `requestGuards`, `bankingEngine`, `accountDeletion`, `reconciliationAudit`, `env_security_retention`) trên GitHub Actions log | **Gating (Active)** |
| **`verify-firebase-emulator`** | `push` (`main`, `v*`), `pull_request` (`main`); `contents: read` | `Temurin JDK 21`, `Node.js 22`, `firebase-tools` | `npm --prefix functions ci && npm --prefix functions run build`; `firebase emulators:exec --only auth,firestore --project demo-life-os "node --test --test-concurrency=1 firebase/rules_tests/run_emulator_rules_tests.mjs functions/lib/test/realtime_banking.test.js functions/lib/test/family_invites.test.js functions/lib/test/account_deletion.test.js functions/lib/test/reconciliation_audit.test.js functions/lib/test/firestore_emulator.test.js"` | Live Auth + Firestore Emulator logs & kết quả Node test runner cho Rules security attacks (`run_emulator_rules_tests.mjs`) và 5 suite integration banking/family/deletion/audit | **Gating (Active)** |
| **`verify-supply-chain-and-sbom`** | `push` (`main`, `v*`), `pull_request` (`main`); `contents: read`; `persist-credentials: false` | `Python 3.12`, `Node.js 22` | Ghi nhận cảnh báo cô lập Fork PR (`X02.05` / `X12.02`), chạy `python scripts/generate_sbom_and_supply_chain_audit.py --check` | Artifact **`supply-chain-sbom-${{ github.sha }}`** gồm `docs/upgrade_v2/SBOM_CYCLONEDX.json` (CycloneDX 1.5) & `docs/upgrade_v2/SUPPLY_CHAIN_AND_STATIC_SCAN_REPORT.md` (`retention-days: 30`, `if-no-files-found: error`) | **Gating (Active)** |
| **`publish-android-ota-release`** | `needs` cả 4 job trên; **CHỈ** chạy khi `push` tag `refs/tags/v*` và không phải fork PR; `contents: write` | `Temurin JDK 17`, `Flutter 3.47.0` (`stable`) | Khóa `LIFEOS_REQUIRE_RELEASE_SIGNING: 'true'`, `LIFEOS_ALLOW_DEBUG_SIGNED_RELEASE: 'false'`; check fail-closed 4 keystore secrets; build signed GitHub Split-ABI APK + Play AAB (`LIFEOS_BUILD_COMMIT`); `bash scripts/verify_apk_signature.sh --apk ... --channel github`; `aapt2 dump badging`; tính `sha256sum` | GitHub Release asset **`life-os-${BASE_VER}-github-arm64-v8a.apk`** + **`life-os-${BASE_VER}-github-arm64-v8a.apk.sha256`** kèm `SOURCE_COMMIT` & Play AAB trong build output | **Fail-Closed (`BLOCKED` `REL-01` chờ secrets)** |

---

### 3.2. Chính sách Retention, Zero-PII & Cô lập Bằng chứng

1. **Thời hạn lưu giữ (Retention Policy):**
   - **GitHub Actions Artifacts:** Artifact `supply-chain-sbom-${{ github.sha }}` khóa rõ `retention-days: 30` (bắt buộc tồn tại qua `if-no-files-found: error`); artifact `golden-review-${{ github.sha }}` lưu theo cấu hình retention mặc định của repository để kiểm tra sai khác giao diện.
   - **Local Immutable Gate Evidence:** Công cụ `scripts/lifeos_upgrade_harness.py verify-gate` ghi nối tiếp (**append-only**) vào `docs/upgrade_v2/state/evidence_log.jsonl` kèm `run_id`, `timestamp`, `sha`, `branch`, `tier`, `overall_ok`, `exit_code`, `duration_s` và đồng bộ `docs/upgrade_v2/state/checkpoint.json` chỉ khi `overall_ok == true`.
   - **Runtime Backend & Retention (`X05.04`):** `account_deletion_jobs` / `account_deletion_tombstones` có TTL `30 ngày`, `sepay_webhook_inbox` terminal `7 ngày` / dead-letter `30 ngày` (chi tiết tại `docs/upgrade_v2/DEPLOYMENT_MANIFEST.md`).
2. **Chính sách Zero-PII & Không lộ Secret trong CI/Artifacts:**
   - Toàn bộ job kiểm chứng dùng `demo-life-os` emulator và **dữ liệu tổng hợp (synthetic fixtures)**; không bao giờ nạp dữ liệu ngân hàng thật, OTP, hay tài khoản người dùng thật vào unit test / golden test / emulator test.
   - `verify-supply-chain-and-sbom` cấu hình `persist-credentials: false`, quét mẫu secret cứng (`PEM private key`, `ghp_`, `sk-`, `AKIA`, `ya29.`, raw JWT, `service_account`) qua `generate_sbom_and_supply_chain_audit.py --check`, và `lifeos_upgrade_harness.py` chạy `secret_scan_tree`.
   - Telemetry & log chuẩn hóa qua `buildRedactedTelemetryEvent` (`actorHash` SHA-256 rút gọn 16 hex, xóa đệ quy khóa nhạy cảm `amount`, `otp`, `token`, `secret`, `email`, `phone`, `bankAccount`, `rawBody`, `uid`) và che PII giao diện bằng `PrivacyMaskFormatter`.

---

### 3.3. Quy tắc Branch Protection, Least-Privilege & Chống Hồi quy (Regression Prevention)

1. **Least-Privilege & Fork PR Secret Isolation:**
   - Top-level `.github/workflows/ci.yml` khóa `permissions: contents: read`; tất cả 4 job kiểm chứng đều giữ `contents: read` và **không** tham chiếu bất kỳ `${{ secrets.LIFEOS_RELEASE_* }}` nào.
   - Chỉ `publish-android-ota-release` mới có `contents: write`, bị giới hạn cứng bởi điều kiện `github.event_name == 'push' && startsWith(github.ref, 'refs/tags/v')` và phải đợi cả 4 job kiểm chứng (`needs`) vượt qua hoàn toàn.
2. **Quy tắc Branch Protection cho `main` & Security Review:**
   - Bắt buộc PR hợp lệ trước khi merge vào `main` (cấm push thẳng, cấm force-push, cấm xóa nhánh).
   - Bắt buộc **4 status checks** đạt xanh: `verify-flutter-and-android-flavors`, `verify-cloud-functions`, `verify-firebase-emulator`, `verify-supply-chain-and-sbom`.
   - Bắt buộc Security / Architecture review khi PR chạm các ranh giới trọng yếu: `firestore.rules`, `functions/src/`, `android/app/build.gradle.kts`, `android/app/src/*/AndroidManifest.xml`, `android/signing/expected_certs.json`, `.github/workflows/`, `scripts/verify_*`.
3. **Các chốt chặn chống hồi quy tự động chạy trong `flutter test` & Harness:**
   - **Architecture & UI Guard (`X01`):** `architecture_boundary_guard_test.dart`, `architecture_guard_test.dart`, cùng các bước `arch_zero_cubit`, `arch_zero_context_watch`, `arch_zero_snackbar` trong `verify-gate` chặn tuyệt đối `extends Cubit`, `context.watch`, `.showSnackBar(`.
   - **Privacy, Supply Chain & Release Guard (`W6` + `W7`):** `v2_w6_privacy_and_play_compliance_test.dart`, `v2_w6_supply_chain_and_ci_guard_test.dart`, và `v2_w7_release_artifact_and_ci_evidence_test.dart` tự động chạy cùng `flutter test` để khóa drift giữa `.github/workflows/ci.yml`, `pubspec.yaml`, `AndroidManifest.xml`, `SBOM_CYCLONEDX.json`, `verify_release_artifacts.py` và tài liệu nghiệm thu.

---

### 3.4. Bộ Lệnh Tái lập 100% (Reproducibility Commands)

Mọi kỹ sư hoặc CI runner có thể tái lập toàn bộ chuỗi kiểm chứng an toàn, bảo mật, supply chain và release artifact preflight bằng bộ lệnh sau (100% không đụng cloud production/staging):

```bash
# 1. Cổng kiểm chứng tổng hợp đầy đủ (Static guards + Flutter + Backend + Firebase Emulator + Gradle Unit Tests)
python scripts/lifeos_upgrade_harness.py verify-gate --tier full

# 2. Kiểm tra cô lập môi trường Firebase & vệ sinh secret trong working tree (X13.01)
python scripts/firebase_env_preflight.py --target emulator --project demo-life-os --json

# 3. Kiểm tra CycloneDX 1.5 SBOM parity, secret patterns, Android static readiness & npm audit (X12.02 / X12.03)
python scripts/generate_sbom_and_supply_chain_audit.py --check

# 4. Kiểm tra tiền phát hành Play vs GitHub flavor, R8, CMake 16KB, expected_certs & signing fail-closed (X14.03)
python scripts/verify_release_artifacts.py --repo-preflight --json

# 5. (Tùy chọn khi muốn xuất & kiểm tra merged manifests trực tiếp bằng Gradle không cần keystore):
#    a) Chứng minh fail-closed exit != 0 (không opt-in debug signing):
#       cd android && gradle :app:processPlayReleaseMainManifest :app:processGithubReleaseMainManifest --no-daemon
#    b) Tạo merged manifests playDebug/githubDebug để kiểm tra tập quyền & exported components:
#       cd android && gradle :app:processPlayDebugMainManifest :app:processGithubDebugMainManifest --no-daemon

# 6. Chạy bài kiểm thử W7 kiểm chứng script 16KB ELF/ZIP, fail-closed debug key & CI evidence registry
flutter test --no-pub test/unit/v2_w7_release_artifact_and_ci_evidence_test.dart
```
