# LIFE OS — MODULE, ROUTE & ARCHITECTURE INVENTORY (`X01.01` — W0)

- **Ngày kiểm kê:** 27/11/2026
- **Nhánh:** `agy/v3.27.4-security-stabilization`
- **Kiểm tra ranh giới Clean Architecture:** `76/76` tệp `lib/features/*/domain/**/*.dart` đạt **0 vi phạm** (`0` import `cloud_firestore`, `firebase_*`, `flutter/material`, `flutter/widgets`, `MethodChannel`).
- **Bất biến kiến trúc toàn cục:** `0` `Cubit`, `0` `context.watch`, `0` `.showSnackBar(`.

---

## 1. Kiểm kê 18 Feature Modules (`lib/features/`)

| Mã | Module | Số tệp Dart | Tổng LOC | BLoC | Pages |
|---|---|---:|---:|---|---|
| **M01** | `dashboard` | 10 | 6,730 | `DashboardBloc` | `TodayPage`, `LifeTimelinePage`, `HomeWidgetsStudioPage` |
| **M02** | `authentication` | 12 | 6,466 | `AuthBloc` | `SplashPage`, `AuthPages`, `AccountProfilePage` |
| **M03** | `transactions` | 16 | 13,467 | `TransactionBloc` | `FinancePage`, `AutoTxAndReportPages` |
| **M04** | `notifications` | 8 | 10,602 | `NotificationIngestionBloc` | `ActivityAndSettingsPages`, `NotificationsPrivacyPage` |
| **M05** | `budgets` | 6 | 3,714 | `BudgetBloc` | *(nhúng trong FinancePage)* |
| **M06** | `family` | 7 | 11,710 | `FamilyBloc` | `FamilyPage`, `FamilyFundsPage` |
| **M07** | `calendar` | 9 | 10,417 | `CalendarBloc` | `PlanningPage`, `EventDetailAndAlarmPages` |
| **M08** | `tasks` | 5 | 2,579 | `TaskBloc` | `TasksBoardPage` |
| **M09** | `documents` | 5 | 2,022 | `DocumentVaultBloc` | `FamilyDocumentsPage` |
| **M10** | `backup` | 15 | 6,641 | `BackupBloc` | *(Studio sheet trong `lib/core/widgets/backup_restore_studio_sheet.dart`)* |
| **M11** | `vehicles` | 8 | 6,658 | `VehicleBloc` | `AssetsPage` |
| **M12** | `daily_life` | 8 | 8,114 | `DailyLifeBloc` | `HomeLivingUtilitiesPage`, `KitchenGroceriesPage`, `SmartNotesSalaryPage`, `SuperAppDirectoryPage` |
| **M13** | `automation` | 6 | 1,353 | `AutomationBloc` | `AutomationStudioPage` |
| **M14** | `pro_utilities` | 13 | 8,676 | `ProUtilitiesBloc` | `HabitsFocusPage`, `ProUtilitiesHubPage`, `SocialLedgerTravelPage`, `SubscriptionsWarrantyPage`, `WealthToolsPage` |
| **M15** | `app_update` | 7 | 1,457 | `AppUpdateBloc` | *(tích hợp Settings & Banner)* |
| **M16** | `financial_ai` | 24 | 13,457 | `FinancialAiBloc`, `GeminiCopilotBloc` | `FinancialAiAssistantPage`, `FinancialAiSettingsPage` |
| **M17** | `voice_assistant` | 27 | 9,356 | `VoiceAssistantBloc` | `VoiceDiagnosticsPage`, `VoiceSmartCaptureSheet` |
| **M18** | `motion_gallery` | 6 | 12,791 | `MotionGalleryBloc` | `MotionGalleryPage` |

---

## 2. Toàn bộ 41 Tuyến Điều Hướng (`lib/app/app_router.dart`)
- **Public / Auth (8):** `/splash`, `/welcome`, `/login`, `/register`, `/forgot-password`, `/verify-otp`, `/reset-password`, `/onboarding`
- **Core StatefulShell Branches (4):** `/today`, `/finance`, `/planning`, `/family`
- **Protected Feature Routes (29):** `/menu`, `/assets`, `/account-profile`, `/notifications-privacy`, `/home-widgets`, `/event-detail`, `/event-alarm`, `/tasks-board`, `/auto-tx-review`, `/finance-report`, `/family-funds`, `/family-documents`, `/activity-notifications`, `/settings-hub`, `/pro-utilities`, `/subscriptions-warranty`, `/habits-focus`, `/social-ledger-travel`, `/wealth-tools`, `/super-app-hub`, `/kitchen-groceries`, `/home-living`, `/smart-notes-hub`, `/financial-ai`, `/financial-ai-settings`, `/motion-gallery`, `/automation-studio`, `/life-timeline`, `/voice-diagnostics`
- **Kiểm chứng tự động:** 0 đường dẫn trùng lặp (`test/unit/architecture_boundary_guard_test.dart`).

---

## 3. Tầng Native Android (14 Kotlin + 2 C++17 NDK) & Backend (10 TypeScript)
- **Kotlin (`android/app/src/main/kotlin/`):** `MainActivity.kt`, `BankNotificationListenerService.kt`, `LifeOsAlarmScheduler.kt`, `LifeOsApkSignatureVerifier.kt`, `LifeOsAudioFocusCoordinator.kt`, `LifeOsDeviceCalendar.kt`, `LifeOsHomeWidgets.kt`, `LifeOsPcmAudioRecorder.kt`, `LifeOsReceiptPickerHelper.kt`, `LifeOsSecureVault.kt`, `LifeOsSoundboxSpeaker.kt`, `LifeOsSpeechRecognizerHelper.kt`, `LifeOsWidgetVoicePolicy.kt`, `VoiceSessionCoordinatorNative.kt`.
- **C++17 NDK (`android/app/src/main/cpp/`):** `CMakeLists.txt`, `lifeos_fasttext_ffi.cpp`.
- **Cloud Functions (`functions/src/`):** `index.ts`, `accountDeletion.ts`, `bankingEngine.ts`, `capabilities.ts`, `familyInvites.ts`, `firestoreStore.ts`, `memoryStore.ts`, `requestGuards.ts`, `schema.ts`, `security.ts`.

---

## 4. Danh sách tệp lớn (> 2,500 LOC) đưa vào lộ trình tách mô-đun có kiểm soát (`X01.04`)
1. `lib/features/motion_gallery/presentation/widgets/motion_samples_part1.dart` (`6,815` LOC) & `part2` (`4,548` LOC)
2. `lib/features/transactions/presentation/pages/finance_page.dart` (`4,974` LOC)
3. `lib/features/family/presentation/pages/family_page.dart` (`4,119` LOC)
4. `lib/features/backup/data/datasources/firestore_backup_remote_datasource.dart` (`3,761` LOC)
5. `lib/core/widgets/quick_create_hub_sheet.dart` (`3,412` LOC)
6. `lib/features/dashboard/presentation/pages/today_page.dart` (`3,276` LOC)
7. `lib/features/notifications/data/repositories/notifications_repository_impl.dart` (`3,257` LOC)
8. `lib/features/calendar/presentation/pages/planning_page.dart` (`3,246` LOC)
9. `lib/core/widgets/lifeos_design_system.dart` (`2,882` LOC)
10. `functions/src/bankingEngine.ts` (`2,808` LOC)
