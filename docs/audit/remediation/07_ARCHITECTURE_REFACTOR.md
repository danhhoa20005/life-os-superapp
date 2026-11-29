# 07 — Architecture & Maintainability Audit (`ARCH-001` – `ARCH-014`)

- **Commit xác minh:** `dcac1f5` (`GATE-20261129-193745-FULL: PASS`)
- **Tài liệu kiến trúc & ADR chi tiết:** `docs/upgrade_v2/ARCHITECTURE_ADR_AND_CONVENTIONS.md`, `docs/upgrade_v2/MODULE_INVENTORY.md`

## 1. Bất biến Kiến trúc đã Khóa bằng Test Tự động (`ARCH-007`, `ARCH-008`, `ARCH-010`)

| Tiêu chí | Kết quả đo tại `dcac1f5` | Guard / Kiểm chứng |
|---|---|---|
| Thuần `flutter_bloc` (0 `Cubit`) | **`0` vi phạm** (`19/19` BLoC) | `arch_zero_cubit` + `architecture_boundary_guard_test.dart` |
| Không dùng `context.watch` / `.showSnackBar(` / `TextOverflow.ellipsis` | **`0` vi phạm** trên toàn bộ `303` file `lib/` | `arch_zero_context_watch`, `arch_zero_snackbar`, `top_toast_and_pro_max_redesign_test.dart` |
| Tầng Domain thuần Dart (`lib/features/*/domain/**`) | **`0` import Flutter / Firebase / MethodChannel** | `architecture_boundary_guard_test.dart` |
| Chuẩn hóa lỗi & che PII (`ARCH-008`) | `10` phân lớp `FailureCategory`, `ErrorMapper.redactMessage`, `0` raw `$e` trong repository trọng yếu | `v2_w1_bloc_error_fault_injection_test.dart`, `v327_trust_ux_notifications_ftue_test.dart` |
| Event concurrency BLoC (`ARCH-010`) | `sequential()` cho các thao tác vòng đời nhạy cảm (`VoiceAssistantBloc`, chống double-submit trên `TaskBloc`/Quick Create) | `bloc_concurrency_and_state_test.dart`, `v2_w5_voice_fsm_audio_lifecycle_test.dart` |

## 2. Domain Engines Đã Bóc tách Khỏi Lớp Dữ liệu/UI (`ARCH-001` – `ARCH-004`)

Thay vì rewrite phá vỡ tính năng, đã trích xuất có kiểm soát hơn 14 domain/policy module thuần Dart & Kotlin có characterization + regression test đầy đủ:
1. `lib/features/transactions/domain/entities/ledger_command_and_reconciler.dart`
2. `lib/features/transactions/domain/entities/transaction_report_and_csv_engine.dart` & `transaction_csv_import_engine.dart` & `category_and_rule_engine.dart`
3. `lib/features/budgets/domain/entities/budget_lifecycle_engine.dart`
4. `lib/features/authentication/domain/entities/auth_session_fsm.dart`
5. `lib/features/dashboard/domain/entities/home_widget_read_model.dart`
6. `lib/features/automation/domain/services/` (`automation_authorization_guard.dart`, `automation_rule_validator.dart`, `automation_execution_scheduler.dart`, `automation_privacy_redactor.dart`, `automation_template_service.dart`)
7. `lib/features/calendar/domain/services/calendar_domain_policies.dart` & `lib/features/tasks/domain/services/task_domain_policies.dart`
8. `lib/features/app_update/domain/services/app_upgrade_compatibility_planner.dart`
9. `lib/core/offline/offline_sync_protocol.dart`, `lib/core/session/lifeos_session_coordinator.dart`, `lib/core/storage/versioned_draft_store.dart`, `lib/core/services/platform_capability_provider.dart`
10. `android/app/src/main/kotlin/vn/lifeos/app/life_os/LifeOsBridgeSecurity.kt` & `functions/src/reconciliationAudit.ts`

## 3. Nợ Cấu trúc P2 Còn lại (Ghi nhận trung thực cho chu kỳ bảo trì tiếp theo)

Các tệp giao diện và coordinator lâu đời vẫn còn kích thước lớn (`finance_page.dart`, `family_page.dart`, `notifications_repository_impl.dart`, `bankingEngine.ts`, `LifeOsHomeWidgets.kt`, `MainActivity.kt`, `firestore.rules`). Việc tách vật lý các widget con / handler channel (`ARCH-001..004`, `ARCH-012`) được giữ nguyên ở mức P2 backlog để ưu tiên độ ổn định P0/P1 hiện tại và tránh tạo diff lớn không cần thiết trước khi có golden baseline gating (`RELEASE-005`).
