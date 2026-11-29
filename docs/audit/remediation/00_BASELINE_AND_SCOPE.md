# 00 — Baseline, Diff & Remediation Scope (`v3.27.3` → `v3.27.4` Remediation)

- **Ngày lập báo cáo:** `2026-11-29`
- **Repository:** `https://github.com/danhhoa20005/life-os-superapp`
- **Baseline review (`LifeOS_MASTER_REMEDIATION_v3.27.3.md`):** `v3.27.3+48` — commit `41ed426f8a4a02ed80fb1350ac7692098beb06dc` (`main`, giữ nguyên không chỉnh sửa)
- **Nhánh triển khai & Commit mã nguồn đã kiểm định:** `agy/v3.27.4-security-stabilization` @ `dcac1f5` (tất cả báo cáo trong thư mục này đóng gói ở commit liền kề ngay sau `dcac1f5`)
- **Môi trường kiểm thử thực thi:** Windows host · Flutter/Dart SDK (chạy `flutter test --no-pub --coverage`) · Firebase CLI Auth + Firestore Emulator (`demo-life-os`) · Gradle `9.3.1` / AGP `9.1.0` (`playDebug` + `githubDebug` JVM unit tests) · Python 3.x (`firebase_env_preflight.py`, `generate_sbom_and_supply_chain_audit.py`, `verify_release_artifacts.py`)

## 1. Kiểm kê mã nguồn thực đo tại `dcac1f5`

| Thành phần | Số tệp tại `41ed426` (Baseline) | Số tệp tại `dcac1f5` (Hiện tại) | Ghi chú |
|---|---:|---:|---|
| Dart nguồn (`lib/**/*.dart`) | 281 | **303** | 18 feature modules, thuần `flutter_bloc` (`0` Cubit, `0` `context.watch`, `0` `.showSnackBar(`, `0` `TextOverflow.ellipsis`) |
| Dart kiểm thử (`test/**/*.dart`) | ~81 | **110** | Thêm 29 tệp kiểm thử hồi quy, bảo mật, concurrency, fault-injection & compliance |
| Android Kotlin nguồn (`android/app/src/main/kotlin/`) | 14 | **15** | Thêm `LifeOsBridgeSecurity.kt`; nâng cấp `BankNotificationListenerService.kt` lên SQLite v2 theo UID |
| Android Kotlin kiểm thử (`android/app/src/test/kotlin/`) | 3 | **5** | Thêm `LifeOsBridgeSecurityTest.kt` & `BankNotificationQueueIsolationTest.kt` (26 tests × 2 flavors = 52 executions) |
| Cloud Functions TypeScript (`functions/src/`) | 13 | **17** | Thêm `reconciliationAudit.ts`, `reconciliation_audit.test.ts`, `env_security_retention.test.ts`; gia cố `familyInvites.ts`, `requestGuards.ts`, `accountDeletion.ts` |
| Routes duy nhất (`lib/app/app_router.dart`) | 41 | **41** | 8 công khai, 4 shell tab + `/menu`, 29 route bảo vệ |
| Tài sản (`assets/`) | 83 | **83** (`9,62 MiB`) | Gồm 2 mô hình FastText INT8 thật + 4 tệp ASR/VAD placeholder ~16 KB đã bị khóa đa tầng |

## 2. Chênh lệch kiểm định thực đo (Baseline `41ed426` → `dcac1f5`)

| Cổng kiểm định | Baseline (`41ed426`) | Hiện tại (`dcac1f5`) | Bằng chứng (`run_id`) |
|---|---:|---:|---|
| Flutter tests (`flutter test --no-pub`) | 469 PASS | **`706 / 706 PASS`** (`0` skip) | `GATE-20261129-193745-FULL` |
| Flutter `lcov.info` line coverage | Chưa đo | **`70,26%`** (`59.930 / 85.298`; `data` `80,59%`, `core` `79,55%`, `core/security` `96,8%`) | `flutter test --no-pub --coverage` |
| Live Firebase Auth + Firestore Emulator | 52 PASS | **`79 / 79 PASS`** (`0` fail, `0` skip) | `GATE-20261129-193745-FULL` |
| Android Dual-Flavor Gradle (`play` + `github`) | PASS | **`BUILD SUCCESSFUL`** (`26 + 26 = 52` Kotlin tests) | `GATE-20261129-193745-FULL` |
| `flutter analyze --fatal-infos --fatal-warnings` | 0 issues | **`0` errors, `0` warnings, `0` infos** | `GATE-20261129-193745-FULL` |
| `dart format --output=none --set-exit-if-changed lib test` | 0 diffs | **`0` diffs** | `GATE-20261129-193745-FULL` |
| Secret scan (`944` tracked files) | Chưa tự động | **`0` vi phạm** | `firebase_env_preflight.py` & `GATE-20261129-193745-FULL` |
| SBOM CycloneDX 1.5 + `npm audit` | Chưa có | **`385` components · `0` critical/high** (`8–9` moderate transitive `uuid` đã triage) | `generate_sbom_and_supply_chain_audit.py --check` |
| Release Artifact & Manifest Preflight | Chưa có | **`14 / 14 PASS`** (gồm 6 AGP merged manifests mới nhất) | `verify_release_artifacts.py --repo-preflight` |

## 3. Ranh giới Phạm vi & Điều kiện Ngoại vi

- **Đã thực hiện trọn vẹn cục bộ:** Toàn bộ mã nguồn Flutter, Android Kotlin, Firestore Rules, Cloud Functions Gen 2, Emulator Rules/Functions tests, Dual-Flavor Gradle unit tests, SBOM/supply-chain audit, manifest/ELF-16KB preflight, và đồng bộ tài liệu quyền riêng tư/tuân thủ Play.
- **Không tự ý thực hiện (bị khóa an toàn theo `docs/upgrade_v2/state/owner_approvals.json`):** Không `git push`/`tag`, không deploy Firebase Staging/Production, không tạo khóa ký giả, không phát hành GitHub Release hay Play Store, không giả lập kết quả thiết bị Android vật lý hay khảo sát người dùng thật.
