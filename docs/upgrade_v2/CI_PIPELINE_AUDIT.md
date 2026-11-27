# LIFE OS — REPRODUCIBLE CI PIPELINE AUDIT (`X12.01` — W0)

- **Ngày kiểm toán:** 27/11/2026
- **Tệp nguồn:** [.github/workflows/ci.yml](file:///g:/superapp/.github/workflows/ci.yml)

---

## 1. Ma trận Toolchain & Gating Jobs hiện tại

| Job CI | Toolchain Pinned | Lệnh kiểm soát | Tính chất | Trạng thái cục bộ (`v3.27.4`) |
|---|---|---|---|---|
| `verify-flutter-and-android-flavors` | Flutter `3.47.0` (stable), JDK `17` (Temurin) | `flutter pub get`, `dart format --output=none --set-exit-if-changed lib test`, `flutter analyze --fatal-infos --fatal-warnings`, `flutter test --coverage`, `flutter build web --release`, `flutter build apk --debug --flavor github`, `flutter build appbundle --debug --flavor play`, `./gradlew :app:testPlayDebugUnitTest :app:testGithubDebugUnitTest` | **Bắt buộc (Gating)** *(trừ bước render Linux golden là `continue-on-error: true` upload artifact cho review)* | **PASS** (Format 365 files, Analyze 0, Flutter 487/487, Gradle Play+GitHub BUILD SUCCESSFUL). |
| `verify-cloud-functions` | Node.js `22`, `npm ci` | `npm run typecheck`, `npm test` | **Bắt buộc (Gating)** | **PASS** (`0` errors). |
| `verify-firebase-emulator` | JDK `21`, Node.js `22`, `firebase-tools` | `firebase emulators:exec --only auth,firestore --project demo-life-os "node --test --test-concurrency=1 ..."` | **Bắt buộc (Gating)** | **PASS** (`61/61`, `0` fail, `0` skip). |
| `publish-android-ota-release` | Chỉ chạy trên tag `refs/tags/v*`, `needs` 3 job trên | `LIFEOS_REQUIRE_RELEASE_SIGNING=true`, `LIFEOS_ALLOW_DEBUG_SIGNED_RELEASE=false`, build signed GitHub Split-ABI APK + Play AAB, `scripts/verify_apk_signature.sh`, recompute SHA-256 + commit provenance | **Fail-Closed Release Gate** | **`BLOCKED` (`REL-01`)** trên GitHub Actions run `45941928005` do chưa cấu hình 4 secrets ký số trong GitHub Repository Settings (đúng thiết kế fail-closed, không được phép hạ gate). |

---

## 2. Khoảng trống CI cần bổ sung ở Wave W6 (`X12.02`, `X12.03`, `X12.05`)
1. **Supply Chain & Secret Scanning:** Thêm job `gitleaks`, `osv-scanner` (cho `pubspec.lock`, `functions/package-lock.json`, Gradle), `semgrep`, và xuất SBOM CycloneDX/SPDX.
2. **Flutter Live Functions Emulator E2E (`G07`):** Mở rộng job emulator thành `--only auth,firestore,functions` kèm bài chạy Flutter integration test kết nối trực tiếp vào Emulator (`demo-life-os`).
3. **Architecture Guard Test (`X01.01`):** Đã thêm trực tiếp [architecture_boundary_guard_test.dart](file:///g:/superapp/test/unit/architecture_boundary_guard_test.dart) vào `flutter test` để CI tự động chặn mọi vi phạm ranh giới Domain/BLoC/Route từ hôm nay.
4. **Release Signing Secrets (`REL-01`):** Chủ sở hữu cần nạp 5 bí mật ký số trên GitHub Actions trước khi đẩy tag `v3.27.4+`.
