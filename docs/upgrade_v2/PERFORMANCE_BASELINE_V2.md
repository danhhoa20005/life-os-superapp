# LIFE OS — PERFORMANCE BASELINE & SLO TRACKING (`X10.01` — W0)

- **Ngày lập mốc:** 27/11/2026
- **Baseline SHA:** `41ed426` (`v3.27.3+48`) -> nhánh `agy/v3.27.4-security-stabilization`

---

## 1. Các chỉ số đo được trực tiếp trên máy chủ phát triển (Verified Local Metrics)

| Hạng mục | Phương pháp đo thực tế | Giá trị Baseline đo được | Mục tiêu SLO đề xuất (`X10.6`) |
|---|---|---:|---|
| **Universal APK Size (3 ABI)** | `life-os-v3.27.3.apk` | `94,513,038` bytes (`90.13 MiB`) | Chuyển phân phối GitHub sang `--split-per-abi` (`arm64-v8a`) + tối ưu asset ở `X10.05`. |
| **Play Release AAB Size** | `app-play-release.aab` | `90,551,430` bytes (`86.36 MiB`) | Play Dynamic Delivery phân phát theo ABI thiết bị. |
| **16 KB Native Page Alignment** | `zipalign -c -P 16 -v 4` & ELF `PT_LOAD` | **12/12 `.so`** đạt `p_align >= 16384` | Bắt buộc 100% `.so` đạt 16 KB (kể cả mọi engine ASR thêm ở W5). |
| **FastText INT8 Model Footprints** | Đo kích thước thực trên đĩa | `1,007,991` B (Finance) + `418,817` B (Split) | Nhỏ gọn (~1.4 MB tổng), tải ngoài UI thread. |
| **Placeholder ASR Assets (cần thay/dọn ở W5)** | Đo trên đĩa (`assets/models/`) | 4 tệp × ~`16.5 KB` (~`66 KB` tổng) | Loại bỏ/thay thế bằng model thật theo ADR ở `M17.03`. |
| **Firestore Cache Cap** | `lib/app/config/firebase_config.dart` | `100 MB` (cứng, không dùng `UNLIMITED`) | Giữ bounded cache, theo dõi bộ nhớ thiết bị 32/64 GB. |
| **10,000-op Seeded Ledger Property Suite** | `v3274_ledger_reversal_banking_test.dart` | Pass toàn bộ trong bộ 487 Flutter tests (`2m 12s`) | 0 sai lệch VND, 0 duplicate effect. |
| **1,000-op Concurrent File Outbox** | `v3274_restore_crypto_outbox_test.dart` | Pass (0 mất, 0 lặp) | 0 lost confirmed ops. |
| **1,250-item Paginated SePay Backfill (Node.js)** | `functions/lib/test/realtime_banking.test.js` | `~549 ms` (trong bộ 61 Emulator tests `37.7s`) | Phân trang ổn định, không bỏ sót. |

---

## 2. Chỉ số hiệu năng trên thiết bị vật lý (`NOT_RUN` — Chờ thiết bị `QA-02`)
*(Tuyệt đối không dùng số liệu máy tính/debug để khai báo hiệu năng release trên điện thoại.)*

| Chỉ tiêu (`X10.6`) | Trạng thái | Điều kiện để đo |
|---|---|---|
| Cold Start mid-tier (20+ runs profile/release, P50/P95 <= 2.5s) | `NOT_RUN` | Thiết bị Android thật gắn ADB chạy `flutter run --profile` / Perfetto. |
| Warm Start (20+ runs, P95 <= 1.0s) | `NOT_RUN` | Thiết bị Android thật. |
| Frame Timings 60Hz / 120Hz (cuộn 10k–50k giao dịch, p95/p99 jank) | `NOT_RUN` | Flutter DevTools Timeline trên thiết bị thật. |
| RAM Peak & Leak Soak (100 lần chuyển tab + 20–50 vòng mở/đóng route) | `NOT_RUN` | Android Studio Profiler / `dumpsys meminfo`. |
| Pin & Mạng 24h Soak (FCM nền, Doze, Voice 30 phút) | `NOT_RUN` | Thiết bị thật (Pixel + OEM Xiaomi/Samsung/OPPO). |
| Chi phí Firestore Reads/Writes thực tế (100 / 1k / 10k users) | `NOT_RUN` | Đếm query trên Staging + bảng giá Firebase chính thức. |
