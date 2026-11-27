# LIFE OS — BÁO CÁO KIỂM TOÁN UI/UX, MOTION & ACCESSIBILITY (`UI_UX_ACCESSIBILITY_REPORT.md`)

- **Phạm vi Master Spec v2:** `M18.01` .. `M18.05` & `X09.01` .. `X09.07`
- **Nhánh / Baseline SHA:** `agy/v3.27.4-security-stabilization` (`df70358`)
- **Ngày kiểm toán:** 27/11/2026
- **Bộ kiểm chứng tự động:**
  - `test/widget/v2_w4_ux_accessibility_matrix_test.dart`
  - `test/widget/top_toast_and_pro_max_redesign_test.dart`
  - `test/widget/ui_optimization_matrix_test.dart`
  - `test/core/motion/` (5 suites) & `test/features/motion_gallery/advanced_motion_design_system_test.dart`

---

## 1. Kết quả Đo lường Tương phản WCAG 2.2 AA (`M18.01`, `X09.05`)

Tất cả cặp màu chữ và thành phần UI được kiểm toán bằng công thức độ chói tương đối sRGB (`L = 0.2126R + 0.7152G + 0.0722B`, tuyến tính hóa gamma chuẩn W3C) trong cả **4 chủ đề** (`Light`, `Dark`, `HighContrastLight`, `HighContrastDark`), `LifeOsAccentTone`, `FinancialTrustStatus` (8 trạng thái), `LifeOsTopToast` và `ProHeroGradientCard`.

### 1.1. Các lỗi WCAG phát hiện & Đã sửa tận gốc trong đợt W4

| Hạng mục lỗi phát hiện | Vị trí mã nguồn | Giá trị trước sửa | Tỷ lệ trước sửa | Khắc phục đã áp dụng | Tỷ lệ sau sửa | Trạng thái |
|---|---|---|---|---|---|---|
| Lỗi `light.error` trên nền `light.errorSubtle` | `lib/app/theme/app_colors.dart:63` | `#DC2626` trên `#FEE2E2` | **3.95:1** *(FAIL < 4.5:1)* | Đổi `light.error` thành `#B91C1C` | **5.30:1** trên `#FEE2E2`, **6.47:1** trên `#FFFFFF` | **PASS** |
| Chữ trắng trên nút/nền `error` ở Dark & HCDark | `lib/app/theme/app_colors.dart:135`, `lib/app/theme/app_theme.dart:54`, `lib/core/widgets/status_widgets.dart:326` | `#FFFFFF` trên `#F87171` (Dark) / `#FCA5A5` (HCDark) do `estimateBrightnessForColor` YIQ sai lệch | **2.77:1** (Dark) / **1.90:1** (HCDark) *(FAIL)* | Thêm `TammySemanticColors.onError` dùng `error.computeLuminance() > 0.179 ? #1A0505 : #FFFFFF` và nối vào `ColorScheme.onError` + `showDestructiveConfirmDialog` | **7.11:1** (Dark), **10.36:1** (HCDark), **6.47:1** (Light), **8.31:1** (HCLight) | **PASS** |
| Viền ô nhập & Switch tắt thiếu tương phản UI 3:1 | `lib/app/theme/app_theme.dart:99-109, 257-273` | `#E2E8F0` trên `#FFFFFF` (**1.24:1**), track `#475569` trên `#202731` (**1.99:1**) | **1.24:1 .. 1.99:1** *(FAIL < 3.0:1)* | Cập nhật `inputDecorationTheme` border (`#7A889B` Light = **3.61:1**, `#64748B` Dark = **3.44:1**); thêm `Switch.trackOutlineColor` khi tắt (`#64748B` Light = **4.76:1**, `#94A3B8` Dark = **5.14:1**, `c.border` khi HC); thumb bật dùng `c.onPrimary` (**7.88:1** Dark) | **>= 3.44:1** (border), **>= 4.76:1** (switch track outline), **6.15:1** (thumb/track) | **PASS** |
| Icon nút `LiquidGlassJewelButton` nền `dark.primary` | `lib/core/widgets/liquid_glass.dart` | `Colors.white` trên `#19C23E` | **2.38:1** *(FAIL < 4.5:1)* | Đổi foreground sang `c.onPrimary` (`#021608` Dark / `#FFFFFF` Light) | **7.88:1** (Dark) / **5.48:1** (Light) | **PASS** |
| Nút hành động `LifeOsTopToast` Dark mode | `lib/core/widgets/lifeos_top_toast.dart` | `#7CC0FF` trên `#424E48` | **4.49:1** *(FAIL < 4.5:1)* | Đổi `actionText` Dark sang `#93CCFF` và bổ sung `Semantics(explicitChildNodes: true)` tách nút đóng `Đóng thông báo` cho TalkBack | **5.10:1** (Dark) / **5.05:1** (Light `#0066CC` trên `#F2F4F7`) | **PASS** |
| Gradient sáng trên `ProHeroGradientCard` với chữ trắng | `lib/core/widgets/pro_max_widgets.dart` | Đuôi sáng `#1CB04F` với chữ trắng | **2.85:1** *(FAIL)* | Nâng độ đậm stop gradient Light `[#075722, #0B6E29, #0B7A2A]` và Dark `[#125A2B, #166D34, #125A2B]`, giảm alpha overlay pill (`0.12`/`0.06`) | **5.48:1 .. 8.77:1** (Light) / **>= 6.42:1** (Dark) | **PASS** |

### 1.2. Bảng đối chiếu tỷ lệ WCAG 2.2 AA đo được sau chuẩn hóa (`test/widget/v2_w4_ux_accessibility_matrix_test.dart`)

| Cặp màu / Thành phần | Light | Dark | HC Light | HC Dark | Ngưỡng |
|---|---|---|---|---|---|
| `textPrimary` / `background` | **16.77:1** | **16.53:1** | **20.17:1** | **17.79:1** | `>= 4.5:1` |
| `textPrimary` / `surface` | **17.85:1** | **14.38:1** | **20.17:1** | **15.80:1** | `>= 4.5:1` |
| `textSecondary` / `background` | **5.40:1** | **11.65:1** | **14.63:1** | **16.24:1** | `>= 4.5:1` |
| `textSecondary` / `surface` | **5.75:1** | **10.13:1** | **14.63:1** | **14.42:1** | `>= 4.5:1` |
| `onPrimary` / `primary` | **5.48:1** | **7.88:1** | **7.88:1** | **11.13:1** | `>= 4.5:1` |
| `primary` / `primarySubtle` | **5.20:1** | **5.63:1** | **6.95:1** | **7.51:1** | `>= 4.5:1` |
| `secondary` / `surface` | **5.17:1** | **5.92:1** | **6.70:1** | **8.76:1** | `>= 4.5:1` |
| `warning` / `warningSubtle` | **4.51:1** | **8.01:1** | **6.37:1** | **9.61:1** | `>= 4.5:1` |
| `error` / `errorSubtle` | **5.30:1** | **5.45:1** | **6.80:1** | **7.81:1** | `>= 4.5:1` |
| `onError` / `error` | **6.47:1** | **7.11:1** | **8.31:1** | **10.36:1** | `>= 4.5:1` |
| `inputEnabledBorder` / `inputFill` (UI) | **3.61:1** | **3.44:1** | **10.35:1** | **11.03:1** | `>= 3.0:1` |
| `switchTrackOutlineOff` / `surface` (UI) | **4.76:1** | **5.14:1** | **10.35:1** | **10.22:1** | `>= 3.0:1` |

- Toàn bộ 6 sắc thái `LifeOsAccentTone` (`emerald`, `blue`, `purple`, `amber`, `coral`, `neutral`) đạt **4.69:1 .. 8.44:1** cả Light & Dark.
- Toàn bộ 8 trạng thái `FinancialTrustStatus` (`saved`, `pendingConfirmation`, `syncing`, `syncFailed`, `reconciled`, `needsReview`, `reversed`, `disputed`) đều kết hợp **Màu + Biểu tượng + Nhãn tiếng Việt + Bo góc/Viền phân biệt**, không phụ thuộc màu đơn thuần (`Color-only` = 0).

---

## 2. Kiểm toán Touch Target (`>= 48dp`), Font Scale `200%` (`360×800`) & Overflow (`M18.03`, `M18.04`, `X09.03`, `X09.05`)

### 2.1. Vùng chạm & Tràn layout đã sửa
1. **Lỗi tràn `ProDonutChart` ở `TextScaler.linear(2.0)` (tìm thấy qua test `360×800 @ 2.0x`):** Cột tóm tắt giữa lỗ tròn `176×176` của `ProDonutChart` bị tràn dọc **42 px** ở chữ tỷ lệ 200%. Đã bọc bằng `FittedBox(fit: BoxFit.scaleDown)` kết hợp `ConstrainedBox(maxWidth: 120)` trong `lib/core/widgets/pro_max_widgets.dart`, đưa tràn về **0 px**.
2. **Nâng vùng chạm `>= 48×48dp` cho các control dùng chung:**
   - `LifeOsTopToast` (`lib/core/widgets/lifeos_top_toast.dart`): nút action (`minimumSize: Size(48, 48)` bọc `FittedBox`) và nút đóng (`ConstrainedBox(minWidth: 48, minHeight: 48)`).
   - `ProHeroQuickAction`, `ProDonutChart` legend item, `ProCashflowPulseCard` thanh ngày tuần (`lib/core/widgets/pro_max_widgets.dart`).
   - `LifeOsDetailsDiscloseSection` (`lib/core/widgets/lifeos_design_system.dart`): nút mở/thu gọn `Chi tiết` đạt tối thiểu `48×48dp`.
   - `omni_clear_recent_searches_btn`, `quick_hub_toggle_all_actions_btn`, nút retry/chi tiết trong `voice_smart_capture_sheet.dart`, nút đóng trong `lifeos_permissions_popup.dart`, nút sao chép/suffix trong `vietqr_settlement_sheet.dart`: tất cả đã nâng lên tối thiểu `48×48dp`.
   - `_buildTimeChip` (`lib/core/widgets/smart_form_inputs.dart`) và `lifeos_legal_policy_dialogs.dart`: bọc `Flexible` + `softWrap: true`, `ErrorRetryView` bọc `SingleChildScrollView`.
3. **Ngoại lệ có chủ đích trên Top Bar (`360dp`):** Các nút tròn trên Top AppBar (`_HeaderEdgeAvatarButton`, `_FbTopCircleIconBtn` trong `lib/core/widgets/lifeos_design_system.dart`) sử dụng `minWidth: 44, minHeight: 48` để vừa tối đa 5 cụm điều khiển + Wordmark trên chiều rộng hẹp `360dp` mà không cắt chữ tiêu đề.

### 2.2. Quét bất biến UI trên toàn bộ `lib/`
- `TextOverflow.ellipsis` trong `lib/`: **0 kết quả** (dùng `softWrap: true`, `Expanded`, `Flexible`, `Wrap`, `FittedBox`).
- `.showSnackBar(` trong `lib/`: **0 kết quả** (100% đi qua `LifeOsTopToast`).
- `extends Cubit` / `context.watch`: **0 kết quả** (100% Event-driven `Bloc`).

---

## 3. Kiểm toán Motion Contract & OS Reduce Motion (`M18.02`)

1. **Lỗi phát hiện & đã sửa trong `LifeOsMotionPreferences` (`lib/core/motion/lifeos_motion_preferences.dart`):** Trước đây `fromPlatform` và `readFromPlatform` chỉ đẩy `disableAnimations` của `PlatformDispatcher` vào `platformReduceMotion`, khiến một số trường hợp `viewFeatures?.disableAnimations` không kích hoạt `isMotionOff == true`. Đã sửa gộp cả `MediaQuery.maybeDisableAnimationsOf(context)`, `viewFeatures?.disableAnimations`, và `globalFeatures.disableAnimations` vào `platformDisableAnimations`.
2. **Fast-path không hoạt ảnh:** `LifeOsAnimatedVisibility` (`lib/core/motion/widgets/lifeos_animated_visibility.dart`) bỏ qua `AnimatedOpacity`/`AnimatedSize` khi `resolvedDuration == Duration.zero`, và `LifeOsTopToast` bỏ `FadeTransition` khi `motion.isMotionOff == true`.
3. **Thay thế optimistic financial success giả (`X09.03`):** Toàn bộ luồng thu/chi/chuyển khoản/thanh toán chia tiền qua `FinancialTrustStatusBadge` tách bạch rõ `pendingConfirmation` (`Chờ xác nhận`), `syncing` (`Đang đồng bộ`), `saved` (`Đã lưu`), `reconciled` (`Đã đối soát`), và `needsReview` (`Cần kiểm tra lại`).

---

## 4. Kiến trúc Thông tin 5 Tab & Nội địa hóa Tiếng Việt (`X09.02`, `X09.06`)

- **Kiến trúc điều hướng (`lib/app/app_router.dart` & `lifeos_design_system.dart`):** Thanh đáy gồm 5 điểm chạm gắn đáy: **Hôm nay** (`/today`), **Tài chính** (`/finance`), **Kế hoạch** (`/planning`), **Gia đình** (`/family`) (4 nhánh stateful trong `StatefulShellRoute.indexedStack`), và tab **Menu / Tiện ích** (`/menu`) mở `SuperAppDirectoryPage` nhóm tiện ích theo nhu cầu, kết hợp nút **Tạo nhanh (`QuickCreateHubSheet`)** và **Tìm kiếm toàn cục (`OmniCommandPaletteSheet`)** tích hợp `VietnameseTextNormalizer`. Không tính năng nào bị xóa ngầm; các màn chưa hỗ trợ thiết bị hiện đại diện rõ trạng thái.
- **Chuỗi 10 nhiệm vụ chính (`X09.02` - kiểm toán cấu trúc tĩnh):**
  1. Ghi thu/chi thủ công (1–2 chạm qua `QuickCreateHubSheet` / `FinancePage`).
  2. Ghi bằng giọng nói/văn bản tự nhiên (`VoiceSmartCaptureSheet` -> draft review -> BLoC confirm).
  3. Đối soát/duyệt giao dịch ngân hàng tạm (`/auto-tx-review`).
  4. Tạo & theo dõi ngân sách tháng (`/finance`).
  5. Tạo & chia hóa đơn gia đình + VietQR (`/family`, `/family-funds`).
  6. Tạo lịch hẹn & báo thức nhắc nhở (`/planning`, `/event-alarm`).
  7. Quản lý công việc & timeline (`/tasks-board`, `/life-timeline`).
  8. Xuất/khôi phục sao lưu mã hóa AES-GCM v4 (`/settings-hub`, `BackupRestoreStudioSheet`).
  9. Quản lý phương tiện, bảo dưỡng & ODO (`/assets`).
  10. Tìm kiếm toàn cục & lệnh nhanh không dấu (`OmniCommandPaletteSheet` + `UidScopedSearchIndex`).
- **Tiếng Việt & Chuẩn hóa (`X09.06`):** `VndAmount` định dạng nguyên đồng nhất quán kết hợp `FontFeature.tabularFigures()`; `VietnameseTextNormalizer` (`lib/core/storage/versioned_draft_store.dart`) và `VietnameseSearchMatcher` hỗ trợ đầy đủ NFC/NFD + `đ/Đ`. *Ghi nhận giới hạn:* Ứng dụng đang viết trực tiếp nhãn tiếng Việt chuẩn (`vi_VN`) — bộ `.arb` chuyển đổi đa ngôn ngữ `vi`/`en` chưa được triển khai đầy đủ (còn `OPEN` mức P2 ở `X09.06`).

---

## 5. Hạng mục `NOT RUN` Trung thực (Cần Thiết bị Thật / Con người)

| Task ID | Hạng mục | Trạng thái | Lý do & Điều kiện mở khóa |
|---|---|---|---|
| `M18.05` | Chụp screenshot & human review toàn bộ 41 route ở trạng thái runtime thật trên thiết bị vật lý (APK thật, bàn phím ảo, OEM TalkBack) | **`NOT RUN`** | Chưa có thiết bị Android vật lý gắn CI và human sign-off screenshot review trong worktree này; các kiểm tra hiện tại chạy qua `flutter test` (`ui_optimization_matrix_test`, `v2_w4_ux_accessibility_matrix_test`, `ux_golden_qa_test`). |
| `X09.07` | Nghiên cứu khả dụng thực tế với **5–10 người dùng thật** (đo task completion, thời gian, tỷ lệ lỗi, điểm SUS, mục tiêu cải tiến >= 90% hoàn thành 5 nhiệm vụ cốt lõi không trợ giúp) | **`NOT RUN`** | Chưa tổ chức phiên usability testing với người dùng thật có consent; tuyệt đối không tự bịa phản hồi hoặc số liệu khảo sát người dùng. |
