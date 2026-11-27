# LIFE OS — PERFORMANCE & RESOURCE SAFETY REPORT (v3.27.4)

- **Ngày lập:** 27/11/2026
- **Nhánh:** `agy/v3.27.4-security-stabilization`

---

## 1. Các cải tiến hiệu năng & tài nguyên đã xác minh trong mã nguồn

| Hạng mục | Cơ chế kỹ thuật | Bằng chứng kiểm thử |
|---|---|---|
| **Mã hóa sao lưu ngoài UI isolate (`CRYPTO-01`)** | `runBackupCryptoTask` hỗ trợ `FutureOr<R>` chạy `package:cryptography` (`Pbkdf2` 210.000 vòng + `AesGcm.with256bits()`) trên worker isolate; dùng `DartPbkdf2(pausePeriod: Duration.zero)` trong worker isolate để tránh overhead nhường event-loop thừa. | `backup_archive_codec_test.dart` & `v3274_restore_crypto_outbox_test.dart` PASS. |
| **Giới hạn bộ nhớ đệm Firestore cục bộ (`DATA-04`)** | `firebase_config.dart` giới hạn `cacheSizeBytes` ở mức `100 MB` (thay cho `CACHE_SIZE_UNLIMITED` gây phình ổ đĩa). | `reaudit_v3272_deletion_banking_data_test.dart` PASS. |
| **Giới hạn tải đồng thời & hàng đợi tệp bền vững (`DATA-06`)** | `OfflineOutboxService` tuần tự hóa qua hàng đợi FIFO `_opChain`, ghi nguyên tử (`.tmp` -> `flush` -> `.bak` -> `renameSync`), đã kiểm thử tải 1.000 thao tác đồng thời. | `v3274_restore_crypto_outbox_test.dart` (1.000 ops: 0 mất, 0 lặp) PASS. |
| **Kiểm thử tải sổ cái (`SEC-06`)** | Kiểm thử thuộc tính ngẫu nhiên cố định seed 10.000 thao tác (thu/chi/chuyển ví/hoàn tiền/đảo bút toán/chạm giới hạn) xác minh bất biến số dư và kiểm toán sổ cái. | `v3274_ledger_reversal_banking_test.dart` PASS (khi hoàn tất Wave 3). |
| **Phân trang đối soát có cửa sổ cố định (`BANK-07`)** | Giới hạn `pageSize <= 200`, `maxPages <= 25`, khóa lease mỗi kết nối ngăn trùng tải API SePay, giữ ổn định 1.250 giao dịch nhiều trang. | `realtime_banking.test.js` (1.250 items + mid-pagination insert) PASS (~549 ms trên Node.js). |
| **Chặn tải lại rebuild thừa & quản lý ticker** | `0` `context.watch` trong `lib/`, `TickerMode` cho nhánh ẩn, cache `DateFormat`/`NumberFormat`. | Kiểm tra tĩnh `git grep` & widget tests PASS. |

---

## 2. Kích thước gói ứng dụng baseline (`v3.27.3`) & căn chỉnh 16 KB
- **Universal Release APK (`life-os-v3.27.3.apk`):** `94,513,038` bytes (~90.1 MB, chứa đủ 3 ABI `arm64-v8a`, `armeabi-v7a`, `x86_64`).
- **Google Play Release AAB (`app-play-release.aab`):** `90,551,430` bytes (~86.4 MB; Google Play chia nhỏ theo ABI khi phân phối người dùng).
- **CI GitHub Split-ABI:** CI đã cấu hình `--split-per-abi` để tách riêng `arm64-v8a` giảm dung lượng tải OTA.
- **Căn chỉnh 16 KB:** 12/12 thư viện `.so` đạt `p_align >= 16384` và `zipalign -c -P 16 -v 4` trả `Verification successful`.

---

## 3. Hạng mục đo đạc hiệu năng trên thiết bị thật (`NOT_RUN`)
Các chỉ số dưới đây **chưa đo được** do không có thiết bị Android vật lý gắn vào máy chủ thực thi:
- Thời gian khởi động lạnh (cold-start TTID / TTFD) trên thiết bị tầm trung (RAM 4 GB).
- Biểu đồ frame build/raster `60 Hz / 120 Hz` (p95/p99 jank) khi cuộn 5.000 giao dịch thật.
- Mức tiêu thụ RAM/pin và nhiệt độ khi chạy FastText C++17 NDK FFI liên tục và nhận FCM nền trong Doze Mode (Xiaomi/OPPO/Samsung).
