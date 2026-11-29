# 10 — UI/UX & Accessibility Report (`UX-001`..`UX-022`)

- **Phạm vi kiểm định:** `lib/app/theme/`, `lib/core/widgets/`, `lib/core/motion/`, các trang lõi (`TodayPage`, `FinancePage`, `BudgetsPage`, `FamilyPage`, `CalendarPage`, `NotificationsPage`, `SettingsPage`, `AppUpdateWidgets`, `LifeOsLegalPolicyDialogs`)
- **Commit xác minh:** `dcac1f5` (tổng hợp cải tiến từ `c4e5b10`, `860deac`, `d5372a7`, `dcac1f5`)
- **Trạng thái:** **`VERIFIED (Automated)` / `PARTIAL (External Human Study & Physical Screenshots)`**

## 1. Kiểm định WCAG 2.2 AA & Hệ thống Thiết kế Pro Max

| Hạng mục | Kiểm tra thực đo | Trạng thái | Bằng chứng |
|---|---|---|---|
| Tương phản màu Light & Dark (`UX-001..004`) | Đã rà soát và nâng độ tương phản chữ/nền phụ trong `app_colors.dart` và `app_theme.dart` đạt tối thiểu `4,5:1` cho văn bản thường và `3,0:1` cho văn bản lớn / biểu tượng tương tác | **VERIFIED** | `test/unit/v2_w4_ux_accessibility_matrix_test.dart` |
| Kích thước vùng chạm tối thiểu `48×48 dp` (`UX-005`) | Mọi nút hành động chính, chip bộ lọc, toggle, và nút thao tác nhanh đều đạt chuẩn ergonomics `>= 48 dp` | **VERIFIED** | `test/unit/v2_w4_ux_accessibility_matrix_test.dart`, `test/widget/top_toast_and_pro_max_redesign_test.dart` |
| Phóng chữ `112%–125%` & `200%` tại `360×800` (`UX-006..008`) | Đã khắc phục lỗi tràn `42 px` của `ProDonutChart` ở `200%` text scaling và tinh chỉnh padding hero `TodayPage` để `today_hero_details_toggle` luôn nằm trên thanh điều hướng nổi (`0 px` RenderFlex overflow) | **VERIFIED** | `test/unit/v2_w4_ux_accessibility_matrix_test.dart`, `test/widget/top_toast_and_pro_max_redesign_test.dart` |
| `FontFeature.tabularFigures()` & chống cắt chữ (`UX-009..011`) | Toàn bộ số tiền tệ, phần trăm ngân sách, ODO xe bật `tabularFigures()`; `0` vị trí sử dụng `TextOverflow.ellipsis` gây mất số hoặc chữ bị cắt | **VERIFIED** | `GATE-20261129-193745-FULL` (`arch_zero_ellipsis: 0`), `test/unit/architecture_boundary_guard_test.dart` |
| Thông báo nổi chuẩn (`UX-012`) | `0` lệnh gọi `.showSnackBar(` trên toàn codebase; thống nhất dùng `LifeOsTopToast` kèm ngữ nghĩa TalkBack `explicitChildNodes` / live region | **VERIFIED** | `GATE-20261129-193745-FULL` (`arch_zero_snackbar: 0`), `test/widget/top_toast_and_pro_max_redesign_test.dart` |
| Reduce Motion & OS Accessibility (`UX-013..015`) | Mọi chuyển động đi qua `lib/core/motion/` (`LifeOsMotionPreferences`, `LifeOsPressable`, `LifeOsAnimatedVisibility`, `LifeOsTruthfulNumericText`); tự tắt chuyển động khi bật Android `disableAnimations` hoặc iOS `reduceMotion`; không hiển thị trạng thái thành công tài chính giả trước khi BLoC xác nhận | **VERIFIED** | `test/unit/v2_w4_ux_accessibility_matrix_test.dart`, `test/unit/v2_w5_voice_fsm_audio_lifecycle_test.dart` |
| Che dữ liệu riêng tư mặc định (`UX-016..018`) | `PrivacyMaskFormatter` che mặc định email, SĐT, mã mời, mã giấy tờ, mã BHYT, STK nhận tiền, JSON sao lưu thô cho đến khi người dùng chủ động nhấn mở | **VERIFIED** | `lib/core/utils/privacy_mask_formatter.dart`, `test/unit/v2_w6_privacy_and_play_compliance_test.dart` |
| Ngôn ngữ tiếng Việt nhất quán & trung thực tính năng (`UX-019..022`) | Đã gỡ thuật ngữ kỹ thuật `"GitHub Releases"` khỏi `app_update_widgets.dart` và gỡ copy lỗi thời `"(Offline ASR)"`, `"uống thuốc"` khỏi `lifeos_legal_policy_dialogs.dart` và `native_permissions_service.dart` để khớp 100% tính năng thực tế | **VERIFIED** | `test/unit/v2_w6_privacy_and_play_compliance_test.dart`, `test/unit/v2_w7_ota_play_policy_upgrade_test.dart` |

## 2. Hạng mục chưa thực hiện (Trung thực `NOT_RUN` / `BLOCKED_EXTERNAL`)

1. **Khảo sát khả năng sử dụng với 5–10 người dùng thật (`X09.07` / `UX-003`):** **`NOT_RUN`** — cần tuyển nhóm người dùng thực tế thực hiện các luồng lõi (ghi thu chi, chia tiền nhóm, cài ngân sách, sao lưu) và đo tỷ lệ hoàn thành/thời gian thao tác.
2. **Ảnh chụp màn hình trên thiết bị Android vật lý (`playRelease` / `githubRelease`, Light/Dark, `100%`/`125%`/`200%`) & kiểm thử TalkBack thực tế trên phần cứng:** **`BLOCKED_PHYSICAL_QA`** — chưa có điện thoại Android vật lý kết nối và chưa có APK/AAB ký production.
3. **Golden review gating trên CI:** CI hiện đánh dấu golden review là non-gating cho đến khi chốt bộ baseline ảnh chuẩn trên runner Linux cố định phông chữ.
