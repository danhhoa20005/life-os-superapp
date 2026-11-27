# LIFE OS — DEPLOYMENT & ARTIFACT MANIFEST (v3.27.4 Stabilization)

- **Ngày lập:** 27/11/2026
- **Trạng thái phát hành:** **CHƯA BUILD RELEASE / CHƯA TAG / CHƯA PUSH / CHƯA DEPLOY** (theo kỷ luật an toàn không tự ý phát hành khi chưa có phê duyệt của Chủ sở hữu).

---

## 1. Thông tin Git & nhánh mã nguồn

| Trường | Giá trị thực đo |
|---|---|
| **Repository** | `https://github.com/danhhoa20005/life-os-superapp` |
| **Baseline Tag / Commit** | `v3.27.3` (`v3.27.3+48`) — `41ed426f8a4a02ed80fb1350ac7692098beb06dc` |
| **Nhánh ổn định cục bộ** | `agy/v3.27.4-security-stabilization` |
| **Commit tích hợp mã nguồn đã xác minh** | `0732d93` (gộp sạch W0 `52a77cf`, W1-A `9589cf4`, W1-B `a0e8b2c`, Lead integration `de54437`, W1-D `a7484a4`, W1-C `740a591`) |
| **Phiên bản `pubspec.yaml` hiện tại** | `3.27.3+48` *(chưa nâng lên `3.27.4+49` vì chưa được giao lệnh phát hành)* |
| **Trạng thái đẩy Remote / GitHub Release** | **CHƯA ĐẨY** (local-only) |

---

## 2. Cấu phần thay đổi cần triển khai (khi có phê duyệt Staging/Production)

| Cấu phần | Đường dẫn | Yêu cầu trước khi triển khai |
|---|---|---|
| **Firestore Security Rules** | `firestore.rules` | Deploy **SAU** Cloud Functions và sau khi xác nhận tương thích phiên bản client `>= v3.27.3`. |
| **Firestore Indexes** | `firestore.indexes.json` | Đảm bảo đủ 24 composite indexes ở trạng thái `ENABLED` trước khi bật các scheduled worker. |
| **Cloud Functions v2 (`asia-southeast1`)** | `functions/src/**` | Build sạch bằng Node.js 22 (`npm ci && npm run lint && npm run build`); giữ `LIFEOS_ENFORCE_APP_CHECK=false` ở bước canary staging đầu tiên. |
| **Android App Bundle (Google Play)** | Flavor `play` (`app-play-release.aab`) | Cần khóa tải lên (Upload Key) qua `android/key.properties` hoặc CI Secrets + Play App Signing; `PLAY_MANIFEST_CLEAN=TRUE`. |
| **Android APK (GitHub OTA)** | Flavor `github` (`--split-per-abi`) | Cần khóa phát hành RSA-4096 sản xuất + tệp `.sha256` kèm nguồn commit. |
| **Web Legal Pages** | `web/privacy-policy.html`, `web/delete-account.html` | Cần deploy lên Firebase Hosting công khai trả HTTP `200` trước khi nộp Google Play. |

---

## 3. Tham chiếu Artifact Baseline đã xác minh trước đó (`v3.27.3+48`, commit `41ed426`)
*(Dùng làm mốc so sánh nhị phân 16 KB và chữ ký; **KHÔNG** chứa các bản vá `v3.27.4` cho đến khi build mới sau khi được phê duyệt.)*
- `life-os-v3.27.3.apk`: `94,513,038` bytes, SHA-256 `a9ed2231fbb1ec99aa48f32a5615dc0e064781982bcf8e841e85ba6a01b08913`, ký RSA-4096 (cert SHA-256 `41dacd832b321b7be6b7039c6fc8399656353a984ad21ec352b23def1080c999`), `zipalign -c -P 16`: `Verification successful`, 12/12 `.so` đạt `p_align >= 16384`.
- `build/app/outputs/bundle/playRelease/app-play-release.aab`: `90,551,430` bytes, SHA-256 `d43f42e0f663de1662e201be5b6caa006656249743b2f2175100e4070cd274b5`, `PLAY_MANIFEST_CLEAN=TRUE`.
