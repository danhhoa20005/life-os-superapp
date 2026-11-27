# LIFE OS — UI/UX, ACCESSIBILITY & PRIVACY DISPLAY REPORT (v3.27.4)

- **Ngày kiểm tra:** 27/11/2026
- **Nhánh:** `agy/v3.27.4-security-stabilization`

---

## 1. Xác minh các quy chuẩn giao diện & kiến trúc tĩnh

| Tiêu chí | Phương pháp kiểm tra | Kết quả |
|---|---|---|
| **Kiến trúc trạng thái (`flutter_bloc` thuần)** | `git grep "extends Cubit" lib/` | **0 Cubit** (100% `Bloc`). |
| **Tối ưu rebuild không dùng `context.watch`** | `git grep "context\.watch" lib/` | **0 vi phạm** (dùng `BlocBuilder` / `BlocSelector`). |
| **Thông báo nổi thống nhất (`LifeOsTopToast`)** | `git grep "\.showSnackBar(" lib/` | **0 vi phạm**. |
| **Chữ số dạng bảng (`FontFeature.tabularFigures()`)** | Kiểm tra các widget hiển thị tiền tệ VND, số dư, tỷ lệ | Áp dụng nhất quán trên màn Tài chính, Hôm nay, Gia đình và Tiện ích. |
| **Chuyển động & Reduce Motion** | `lib/core/motion/` (`LifeOsMotionTokens`, `LifeOsMotionPreferences`, `LifeOsPressable`) + widget tests | Đã có bài kiểm thử tự động `test/widget/privacy_masking_and_phase_f_motion_test.dart` & `test/widget/motion_accessibility_test.dart`. |
| **Che mặc định thông tin nhạy cảm** | `PrivacyMaskFormatter` (`lib/core/utils/privacy_mask_formatter.dart`) | Che mặc định email, số điện thoại, số tài khoản, mã mời, mã định danh; người dùng phải chủ động nhấn mở xem. |

---

## 2. Cải tiến UX trung thực tài chính & bảo mật trong `v3.27.4`

1. **`BANK-09` — Phân biệt nguồn xác thực đơn thu VietQR:**
   - Giao diện danh sách/chi tiết đơn thu tiền không còn gắn nhãn dễ gây hiểu lầm là "Đã xác thực từ ngân hàng" cho các khoản đối khớp qua thông báo thiết bị Android hoặc người dùng tự bấm xác nhận.
   - Hiển thị 4 nhãn trung thực theo `PaymentOrderVerificationSource.displayLabelVi`:
     - `none` -> **`Chưa đối chiếu`**
     - `matchedByDevice` -> **`Khớp từ thông báo máy`**
     - `userConfirmed` -> **`Người dùng tự xác nhận`**
     - `verifiedByProvider` -> **`Ngân hàng xác thực`** (chỉ Admin SDK / SePay webhook-API được phép thiết lập).
2. **`FIN-01` — Giao dịch điều chỉnh / hoàn tiền cho giao dịch ngân hàng `VERIFIED`:**
   - Cho phép người dùng tạo bút toán điều chỉnh / hoàn tiền liên kết (`adjustmentOfTxId` / `reversalOfId`) trên giao dịch ngân hàng đã xác thực trong khi giữ nguyên bản gốc bất biến; ngăn lỗi `PERMISSION_DENIED` khi thao tác đảo bút toán từ màn hình Tài chính.
3. **`BANK-07` — Trạng thái đối soát SePay minh bạch:**
   - Khi đối soát bị phân trang dở (`incomplete / hasMore == true`), xung đột job (`aborted_conflict`), hoặc bị thu hồi kết nối (`aborted_revoked`), giao diện hiển thị đúng thông báo trạng thái thực tế thay vì báo "Hoàn tất" giả.
4. **`BANK-08` — Thông báo khóa màn hình trung tính:**
   - Thông báo đẩy hệ thống FCM mặc định dùng nội dung trung tính (`"LifeOS · Biến động tài khoản"`, ẩn số tiền và tên ngân hàng trên màn hình khóa); Soundbox đọc giọng nói chỉ phát khi phiên người dùng đang hoạt động khớp đúng `targetUid`.

---

## 3. Hạng mục kiểm thử thị giác / thiết bị thật (`NOT_RUN`)
- **Golden screenshots trên Linux CI:** Chạy ở chế độ non-gating upload artifact trên CI (do font rendering giữa Windows và Linux khác nhau).
- **Kiểm tra TalkBack / Dynamic Text `125%–200%` / màn hình `360×800` vật lý:** Đã có widget test màn hình hẹp `360×800`, nhưng kiểm thử TalkBack & phản hồi xúc giác trên điện thoại Android thật đang ở trạng thái **`NOT_RUN`**.
