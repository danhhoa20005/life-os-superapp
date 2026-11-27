# LIFE OS — PRIVACY & GOOGLE PLAY POLICY COMPLIANCE REPORT (v3.27.4)

- **Ngày đánh giá:** 27/11/2026
- **Gói ứng dụng:** `vn.lifeos.app.life_os` | `minSdk` theo Flutter (`>= 24`), `targetSdk` 36
- **Kênh phân phối tách biệt (Flavors):** `play` (`ENABLE_GITHUB_OTA = false`, không có quyền `REQUEST_INSTALL_PACKAGES`) và `github` (`ENABLE_GITHUB_OTA = true`).

---

## 1. Bảng đối chiếu yêu cầu Google Play & Quyền riêng tư

| Hạng mục chính sách Google Play | Trạng thái mã nguồn (`v3.27.4`) | Bằng chứng kiểm chứng | Hạng mục vận hành còn mở (`BLOCKED` / `NOT_RUN`) |
|---|---|---|---|
| **Đọc SMS / Call Log** | **ĐẠT (Không dùng)** | Không khai báo `READ_SMS` / `RECEIVE_SMS`; đã gỡ hoàn toàn việc đọc tin nhắn qua Google Messages từ `v3.27.1`. | Không. |
| **Tủ thuốc / Nội dung y tế nhạy cảm** | **ĐẠT (Đã gỡ)** | Đã gỡ bỏ hoàn toàn module thuốc thang/sức khỏe theo chỉ đạo sản phẩm để tránh rủi ro chính sách Health/Medical trên Google Play. | Khai báo không thu thập dữ liệu Health trên Play Console. |
| **Quyền cài đặt gói ngoài (`REQUEST_INSTALL_PACKAGES`)** | **ĐẠT (Tách flavor `play`)** | Flavor `play` có `PLAY_MANIFEST_CLEAN=TRUE`, loại bỏ quyền cài APK và vô hiệu hóa OTA GitHub. | Tải tệp `app-play-release.aab` (không tải flavor `github`) lên Play Console. |
| **Xóa tài khoản & dữ liệu (Account Deletion Policy)** | **ĐẠT mức mã nguồn (`DEL-01..06`)** | Xóa trong app qua callable `deleteUserAccountData` xác thực `auth_time <= 5 phút`, thu hồi & xóa Firebase Auth, dọn sạch 30+ collection cá nhân, xử lý nhóm gia đình an toàn, có trang web `web/delete-account.html`, client đánh dấu dọn dẹp cục bộ bền vững. | **`BLOCKED (PRIV-02)`:** Cần deploy trang `web/delete-account.html` & `web/privacy-policy.html` lên domain HTTPS công khai (Firebase Hosting), xác minh hộp thư hỗ trợ hoạt động và điền URL vào Play Console. |
| **Chính sách quyền riêng tư (Privacy Policy)** | **Có sẵn tệp tĩnh (`web/privacy-policy.html`)** | Tệp HTML hiện diện trong repo (`web/privacy-policy.html`). | **`BLOCKED (PRIV-02)`:** Cần xác nhận URL công khai trả HTTP `200`, nội dung khớp 100% với biểu mẫu Data Safety trên Play Console. |
| **Quyền nhạy cảm (`RECORD_AUDIO`, `SCHEDULE_EXACT_ALARM`, `NotificationListenerService`, `USE_FULL_SCREEN_INTENT`)** | **Có giải trình & phân tách luồng** | `NotificationListenerService` chỉ kích hoạt khi người dùng tự bật; `USE_FULL_SCREEN_INTENT` dùng cho báo thức cá nhân; `RECORD_AUDIO` chỉ dùng khi bấm micro. | Chủ sở hữu cần nộp bản khai báo giải trình quyền (Permissions Declaration) & video demo trên Play Console khi gửi duyệt. |
| **Bảo vệ quyền riêng tư màn hình khóa & máy dùng chung (`BANK-08`, `VAULT-01..03`, `ALARM-01`, `DATA-06`)** | **ĐẠT mức mã nguồn** | FCM mặc định tiêu đề trung tính ẩn số tiền/ngân hàng; Vault, Báo thức và Outbox cô lập chặt theo UID và hủy phiên đang bay khi đăng xuất. | Kiểm thử trên thiết bị Android thật màn hình khóa & chuyển tài khoản `NOT_RUN`. |
| **Định dạng AAB & Play App Signing & API 36 & 16 KB** | **ĐẠT mức cấu hình/tệp** | `targetSdk = 36`, 12/12 `.so` căn chỉnh 16 KB, Gradle fail-closed bắt buộc khóa phát hành. | **`BLOCKED (REL-01)`:** Cần thiết lập Play App Signing bằng Upload Key trên Play Console và chạy thử AAB trên emulator/thiết bị Android trang 16 KB. |

---

## 2. Kết luận tuân thủ Google Play
- **Về mã nguồn sản phẩm:** Đã giải quyết các rủi ro chặn duyệt chính (không đọc SMS, không nội dung y tế/thuốc, tách sạch flavor `play`, luồng xóa tài khoản server-authoritative hoàn chỉnh, ẩn dữ liệu tài chính trên khóa màn hình, mật mã chuẩn `cryptography`).
- **Về điều kiện nộp xét duyệt chính thức:** **CHƯA ĐỦ ĐIỀU KIỆN NỘP NGAY** vì còn các đầu việc ngoài mã nguồn thuộc quyền Chủ sở hữu (`PRIV-02`: deploy công khai trang Privacy Policy + Delete Account + vận hành hộp thư hỗ trợ + điền Data Safety; `REL-01`: bí mật ký số CI + Play App Signing; `MIG-01`: triển khai Firebase Rules/Functions tương ứng lên production).
