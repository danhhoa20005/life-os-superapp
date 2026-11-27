# LifeOS Device, Native Bridge, Permissions & Build Variants Matrix (W4 / X07)

**Phạm vi:** `X07.01` – `X07.05` | **Nhánh baseline:** `agy/v3.27.4-security-stabilization` | **SDK mục tiêu:** Android `minSdk 24` / `targetSdk 36` / `compileSdk 36` (`ndkVersion 28.2.13676358`)

---

## 1. Native Bridge Inventory & Contracts (`X07.02` [P0])

Hệ thống cầu nối native của LifeOS gồm **10 `MethodChannel`**, **2 `EventChannel`** đăng ký trong `MainActivity.kt` (`android/app/src/main/kotlin/vn/lifeos/app/life_os/MainActivity.kt`) và **1 thư viện `dart:ffi`** (`liblifeos_fasttext.so`). Ngoài ra `BackupFileShareServiceImpl` dùng lại kênh `vn.lifeos.app/app_updater` (`shareTextFile`).

### 1.1 Bảng kiểm kê kênh giao tiếp (MethodChannel / EventChannel / FFI)

| Kênh / Thư viện | Loại | Dart Bridge Owner | Kotlin / Native Owner | Thread Safety | Lifecycle & UID/Session Guard |
|---|---|---|---|---|---|
| `vn.lifeos.app/bank_listener_methods` | `MethodChannel` | `AndroidNotificationBridge` | `MainActivity` + `LifeOsBankSignalQueueDb` + `LifeOsSoundboxSpeaker` | Main thread; SQLite `synchronized` WAL/DB lock | `clearBankSignalQueue` gọi `LifeOsBridgeSecurity.invalidateSession()`, xóa toàn bộ queue & listener prefs; Dart giữ `_sessionGeneration` |
| `vn.lifeos.app/bank_listener_events` | `EventChannel` | `AndroidNotificationBridge.watchIncomingBankNotifications()` | `BankNotificationListenerService.eventSink` | Phát event về main thread qua `Handler(Looper.getMainLooper())` | `onListen`/`onCancel` gắn/gỡ `eventSink`; `onDestroy` đặt `eventSink = null`; Dart stream lọc theo `_isSessionActive && _sessionGeneration == capturedGen` |
| `vn.lifeos.app/home_widgets` | `MethodChannel` (2-chiều) | `NativeHomeWidgetBridge` | `MainActivity` + `LifeOsWidgetStore` + 4 `AppWidgetProvider`s | Main thread; callback nền `runOnUiThread` | `clearWidgets` gọi `invalidateSession()`, xóa dữ liệu tài chính widget; `onBackgroundWidgetCommandPing` kiểm tra `isBridgeDestroyed` & `isSessionDeliveryAllowed(capturedGen)`; Dart có `dispose()`, `invalidateSession()` |
| `vn.lifeos.app/voice_assistant` | `MethodChannel` (2-chiều) | `NativeVoiceAssistantBridge` (`MethodChannelVoiceAssistantDriver`) | `MainActivity` + `LifeOsSpeechRecognizerHelper` + `VoiceSessionCoordinatorNative` + `LifeOsAudioFocusCoordinator` + `LifeOsPcmAudioRecorder` | SpeechRecognizer trên Main thread; PCM `AudioRecord` thread riêng với `AtomicBoolean` | `voiceStartGeneration`, `activeVoiceSessionId`, process-wide mic owner arbitration, `onStop`/`onDestroy` dừng capture & release mic session; Dart giữ `_sessionGeneration` + `_activeOwnerSessionToken` |
| `vn.lifeos.app/voice_events` | `EventChannel` | `NativeVoiceAssistantBridge.watchSignals()` | `MainActivity.voiceEventSink` | Emit qua `runOnUiThread` | `onListen`/`onCancel` + `onDestroy` đặt `voiceEventSink = null`; Dart lọc theo `_sessionGeneration` & `sessionToken` |
| `vn.lifeos.app/app_updater` | `MethodChannel` | `NativeAppUpdaterBridge`, `BackupFileShareServiceImpl` | `MainActivity` + `LifeOsApkSignatureVerifier` | Main thread (File/PackageInstaller/Intent launch) | `play` flavor chặn `installApk` (`OTA_DISABLED_PLAY_FLAVOR`); canonical containment trong `cacheDir/ota_updates` & `cacheDir` |
| `vn.lifeos.app/secure_vault` | `MethodChannel` | `NativeSecureVaultBridge` | `MainActivity` + `LifeOsSecureVault` | Keystore AES-256-GCM đồng bộ theo caller + UID prefix | Cách ly thư mục & alias theo `uid`; từ chối key chứa `/`, `\`, `..`, `\u0000`; catch `Exception` thành `VAULT_*_FAILED` |
| `vn.lifeos.app/alarm_scheduler` | `MethodChannel` (2-chiều) | `NativeAlarmSchedulerBridge` | `MainActivity` + `LifeOsAlarmScheduler` + `LifeOsAlarmRinger` | Main thread (`runOnUiThread` cho ping nền) | `capturedGen` + `isBridgeDestroyed` trên `onBackgroundHealthActionPing`; `onDestroy` gỡ channel & ping; Dart có `beginSession`/`invalidateSession` |
| `vn.lifeos.app/device_calendar` | `MethodChannel` | `NativeDeviceCalendarBridge` | `MainActivity` + `LifeOsDeviceCalendar` | Chạy `CalendarContract` trên `Thread` nền, trả kết quả qua `runOnUiThread` | `onDestroy` hoàn tất an toàn `pendingCalendarPermissionResult` tránh leaked callback |
| `vn.lifeos.app/permissions` | `MethodChannel` | `NativePermissionsService` | `MainActivity` | Main thread; single in-flight lock phía Dart | `onDestroy` hoàn tất `pendingBatchPermissionsResult`; Dart serialize request đồng thời & chặn nag-loop |
| `vn.lifeos.app/receipt_picker` | `MethodChannel` | `NativeReceiptPickerBridge` | `MainActivity` + `LifeOsReceiptPickerHelper` | Main thread; single in-flight lock phía Dart | `onDestroy` hoàn tất `pendingReceiptPickerResult(null)` & xóa `pendingCameraReceiptFile`; path sanitization chống `..` |
| `vn.lifeos.app/privacy_screen` | `MethodChannel` | `NativePrivacyScreenBridge` | `MainActivity` (`WindowManager.FLAG_SECURE` + `setRecentsScreenshotEnabled`) | `runOnUiThread` cập nhật window flags | `invalidateSession()` tắt flag bảo vệ về mặc định an toàn khi đăng xuất |
| `liblifeos_fasttext.so` | `dart:ffi` | `FastTextFfiIo` (`lib/features/financial_ai/data/inference/`) | `android/app/src/main/cpp/lifeos_fasttext_ffi.cpp` | Mutex nội bộ C++ bảo vệ handle mô hình | Giải phóng handle khi đóng isolate/engine; `CMakeLists.txt` bật `-Wl,-z,max-page-size=16384` |

### 1.2 Input Validation, Security Hardening & Error Codes chuẩn hóa

Các biện pháp siết chặt trong `LifeOsBridgeSecurity.kt` (`android/app/src/main/kotlin/vn/lifeos/app/life_os/LifeOsBridgeSecurity.kt`), `MainActivity.kt`, và `lib/core/services/*.dart`:

1. **Path Traversal & File Containment (`app_updater` & `receipt_picker`):**
   - `shareTextFile`: Chặn tên tệp chứa `/`, `\`, `..`, `\u0000`, ký tự điều khiển, độ dài > 160; kiểm tra `canonicalFile.parentFile == cacheDir.canonicalFile`. Phía Dart (`NativeAppUpdaterBridge.sanitizeExportFileName`) cũng lọc trước khi gửi qua channel.
   - `verifyApkSignature` & `installApk`: Bắt buộc tệp `.apk` nằm trực tiếp trong `cacheDir/ota_updates` (`resolveSafeOtaApkFile`), không có segment `..` hoặc null-byte. Trả `INVALID_PATH` nếu sai phạm.
   - `receipt_picker`: Dart `MethodChannelReceiptPickerDriver._parseResult` từ chối `filePath` rỗng/chứa `..`/`\u0000`, làm sạch `fileName`, chặn `sizeBytes < 0`.
2. **URL & Intent Extras Validation (`openExternalUrl` & `captureAlarmIntent`):**
   - `openExternalUrl`: Chỉ cho phép scheme `https://` với `host` hợp lệ (hoặc `http://` loopback `127.0.0.1`/`localhost`/`10.0.2.2` **duy nhất** khi `BuildConfig.DEBUG == true`). Chặn `file://`, `content://`, `intent://`, `javascript://` với mã `INVALID_URL`.
   - `captureAlarmIntent`: Từ chối launch lock-screen nếu thiếu `eventId`; làm sạch ký tự điều khiển, loại bỏ `..`/`/`/`\` và giới hạn độ dài (`eventId <= 128`, `title <= 160`, `subtitle <= 400`).
3. **Domain Parameter Bounds & Error Codes:**
   - `vn.lifeos.app/home_widgets`: `requestPinWidget` kiểm tra allowlist `{"voice", "wealth", "group", "safe_spend"}`, sai trả `INVALID_WIDGET_KIND`; `dailyUsedPct` kẹp `0..100`, `groupMemberCount` kẹp `2..20`, `amountMinor >= 0`.
   - `vn.lifeos.app/alarm_scheduler`: `scheduleAlarm` yêu cầu `isSafeAlarmEventId(eventId)` và `triggerAtEpochMs > 0`, sai trả `INVALID_ALARM`; kẹp `minutesBefore` (`0..43200`) & `cupMl` (`50..2000`).
   - `vn.lifeos.app/device_calendar`: `upsertEvent` yêu cầu `title.trim().isNotEmpty` và `endsAtMs >= startsAtMs` (`INVALID_CALENDAR_EVENT`); `deleteEvent` yêu cầu `deviceEventId > 0` (`INVALID_CALENDAR_EVENT_ID`); `listEvents` trả rỗng an toàn nếu `windowEnd < windowStart`.
   - `vn.lifeos.app/secure_vault`: `writeSecret`/`readSecret`/`deleteSecret` kiểm tra `isSafeVaultKey(key)` (`INVALID_KEY`), bắt ngoại lệ Keystore trả `VAULT_WRITE_FAILED` / `VAULT_READ_FAILED` / `VAULT_DELETE_FAILED` / `VAULT_ENCRYPT_FAILED` / `VAULT_DECRYPT_FAILED`.
   - `vn.lifeos.app/permissions`: `requestSingle` trả `INVALID_PERMISSION_KIND` cho `kind` lạ; `MethodChannelPermissionsDriver` trả `AppPermissionsSnapshot.allMissing` thay vì `allGranted` khi nền tảng không hỗ trợ, thiếu plugin (`MissingPluginException`), hoặc `raw == null`.

---

## 2. Permission Coordinator Matrix (`X07.01`)

Chuẩn hóa tại `lib/core/services/native_permissions_service.dart` (`kLifeOsPermissionCoordinatorMatrix`):

| Feature | Permission Key | Android Permission / Mechanism | Mục đích (Purpose) | Mức độ | Fallback khi từ chối | Xử lý khi bị thu hồi trong Settings | Flavor Scope |
|---|---|---|---|---|---|---|---|
| `voice_assistant` | `microphone` | `RECORD_AUDIO` | Thu âm câu lệnh chi tiêu/thu nhập tiếng Việt | `requiredForFeature` | Ô nhập liệu văn bản + gợi ý lệnh nhanh hoạt động bình thường | Phát `PERMISSION_DENIED` / `PERMISSION_PERMANENTLY_DENIED`, nhả AudioFocus, hiện nút mở Cài đặt khi user chủ động bấm | Android (`play`, `github`) |
| `bank_ingestion` | `bankNotificationListener` | `BIND_NOTIFICATION_LISTENER_SERVICE` | Đọc biến động số dư ngân hàng khi bật đồng thuận | `optionalEnhanced` | Webhook SePay/Casso, nhập giao dịch thủ công, OCR hóa đơn | Dừng thu thập tức thì, cập nhật trạng thái về chưa cấp, không popup ép buộc | Android (`play`, `github`) |
| `notifications_and_reminders` | `notifications` | `POST_NOTIFICATIONS` | Hiển thị nhắc lịch hẹn, uống nước, thuốc, cảnh báo giao dịch | `optionalEnhanced` | Hiển thị thẻ nhắc trong app tại màn Hôm nay; vẫn đồng bộ sổ cái | Trả `false` ở bridge, ghi nhận trạng thái thiếu quyền trong `checkAll()` không nag-loop | Android (`play`, `github`) |
| `device_calendar_sync` | `calendar` | `READ_CALENDAR`, `WRITE_CALENDAR` | Đồng bộ 2 chiều với Lịch thiết bị Android | `optionalEnhanced` | Kho lịch nội bộ LifeOS + Firestore chạy đầy đủ | `listCalendars`/`listEvents` trả `[]` an toàn, giữ nguyên dữ liệu lịch nội bộ | Android (`play`, `github`) |
| `exact_alarms` | `exactAlarm` | `SCHEDULE_EXACT_ALARM` | Đặt báo thức chính xác xuyên Doze qua `AlarmManager` | `optionalEnhanced` | Hạ cấp sang `setAndAllowWhileIdle` (inexact) + thông báo nhắc chuẩn | `canScheduleExactAlarms()` trả `false`, hiển thị banner hướng dẫn nhẹ tại màn Báo thức | Android (`play`, `github`) |
| `background_reliability` | `batteryUnrestricted` | `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` | Giữ tiến trình nhắc/listener ít bị OEM đóng băng | `flavorGated` | Flavor `play` gỡ quyền khỏi manifest và chỉ mở trang cài đặt pin chung | Phản ánh trung thực qua `isBatteryOptimizationIgnored()`; không tự mở popup xin miễn | `github` only (Direct exempt prompt disabled on `play`) |
| `receipt_and_files` | `receipt_picker` | Scoped `ACTION_GET_CONTENT` & `MediaStore.ACTION_IMAGE_CAPTURE` (`cacheDir`) | Chọn/chụp ảnh hóa đơn OCR không xin `READ_EXTERNAL_STORAGE` / `MANAGE_EXTERNAL_STORAGE` | `requiredForFeature` | Trả `null` an toàn, người dùng nhập giao dịch tay | Từ chối camera/picker chỉ hủy thao tác hiện tại | All flavors |
| `in_app_ota_install` | `install_packages` | `REQUEST_INSTALL_PACKAGES` | Cài đặt bản cập nhật APK GitHub đã xác minh SHA-256 + chữ ký | `flavorGated` | Flavor `play` tắt `ENABLE_GITHUB_OTA` và gỡ quyền khỏi manifest | Mở `ACTION_MANAGE_UNKNOWN_APP_SOURCES` đúng 1 lần khi user bấm cài đặt trên `github` | `github` only |

### Chính sách chống Nag-Loop & Concurrency
- `NativePermissionsService.requestEssential()` và `requestSingle(...)` dùng chung khóa single-flight `_inFlightPermissionRequest` để ngăn bấm đúp làm chồng chéo Android permission dialog.
- `canAutoPrompt(scopeKey)` chặn mở prompt tự động lần thứ hai trong cùng phiên (`_sessionPromptedScopes`) và áp dụng thời gian nghỉ 24 giờ (`_dismissedCooldownUntil`) khi người dùng đã từ chối/đóng popup.
- Đổi tài khoản / đăng xuất (`beginSession` / `invalidateSession`) reset trạng thái prompt theo phiên mới.

---

## 3. Android Manifests, Exported Components & Build Variants (`X07.02` & `X07.04` [P0])

### 3.1 Kiểm toán Exported Components (`android/app/src/main/AndroidManifest.xml`)

| Component | Loại | `android:exported` | Permission / Intent-Filter | Đánh giá |
|---|---|---|---|---|
| `.MainActivity` | Activity | `true` | `MAIN` + `LAUNCHER`, `launchMode="singleTask"` | Hợp lệ (Launcher entry duy nhất); extras từ `ACTION_OPEN_RINGING_UI` được lọc qua `LifeOsBridgeSecurity.sanitizeAlarmIntentExtras` |
| `.LifeOsWidgetQuickOverlayActivity` | Activity | `false` | Không export | Hợp lệ (nội bộ widget overlay) |
| `.BankNotificationListenerService` | Service | `true` | `android:permission="android.permission.BIND_NOTIFICATION_LISTENER_SERVICE"` + `NotificationListenerService` | Hợp lệ (hệ thống bảo vệ bởi permission cấp OS) |
| `.VoiceQuickWidgetProvider`, `.WealthNetWorthWidgetProvider`, `.GroupSplitWidgetProvider`, `.DailySafeSpendWidgetProvider` | Receiver | `true` | `android.appwidget.action.APPWIDGET_UPDATE` | Hợp lệ (AppWidgetProvider chuẩn Android) |
| `.LifeOsWidgetActionReceiver` | Receiver | `false` | Internal explicit PendingIntent | Hợp lệ |
| `.LifeOsAlarmReceiver` | Receiver | `false` | Internal explicit PendingIntent | Hợp lệ |
| `.LifeOsBootAlarmReceiver` | Receiver | `false` (đã siết từ `true`) | `BOOT_COMPLETED`, `MY_PACKAGE_REPLACED`, `TIME_SET`, `TIMEZONE_CHANGED`, `QUICKBOOT_POWERON` | Đã siết `exported="false"` để chặn app thứ 3 gửi explicit broadcast giả mạo while `SYSTEM_UID` vẫn phát được protected system broadcasts |
| `androidx.core.content.FileProvider` | Provider | `false` | `grantUriPermissions="true"`, paths giới hạn `cacheDir/ota_updates/` & `cacheDir/` | Hợp lệ |

### 3.2 So sánh Build Variants & Manifests (`main` vs `github` vs `play` vs `debug` vs `profile`)

| Tiêu chí | `main` (Baseline) | `github` Flavor | `play` Flavor | `debug` BuildType | `profile` / `release` BuildType |
|---|---|---|---|---|---|
| `applicationId` / `namespace` | `vn.lifeos.app.life_os` | `vn.lifeos.app.life_os` | `vn.lifeos.app.life_os` | + `.debug`? Không đổi suffix | `vn.lifeos.app.life_os` |
| `BUILD_CONFIG`: `DISTRIBUTION_FLAVOR` | — | `"github"` | `"play"` | Theo flavor | Theo flavor |
| `BUILD_CONFIG`: `ENABLE_GITHUB_OTA` | — | `true` | `false` | Theo flavor | Theo flavor |
| `REQUEST_INSTALL_PACKAGES` | Khai báo trong `main` | Giữ nguyên | **Đã gỡ** (`tools:node="remove"`) | Theo flavor | Theo flavor |
| `USE_EXACT_ALARM` | Không khai báo | Không khai báo | **Chặn tuyệt đối** (`tools:node="remove"`) | Không khai báo | Không khai báo |
| `SCHEDULE_EXACT_ALARM` | Khai báo | Giữ nguyên | Giữ nguyên | Giữ nguyên | Giữ nguyên |
| `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` | Khai báo | Giữ nguyên | **Đã gỡ** (`tools:node="remove"`) | Theo flavor | Theo flavor |
| `USE_FULL_SCREEN_INTENT` | Khai báo | Giữ nguyên | **Đã gỡ** (`tools:node="remove"`) | Theo flavor | Theo flavor |
| `READ_SMS` / `RECEIVE_SMS` / `READ_CALL_LOG` | **Không có** | **Không có** | **Không có** | **Không có** | **Không có** |
| `networkSecurityConfig` | `main/res/xml/network_security_config.xml`: **chỉ** `<base-config cleartextTrafficPermitted="false"/>` (đã xóa `192.168.1.29` và toàn bộ domain HTTP) | Kế thừa `main` (strict HTTPS) | Kế thừa `main` (strict HTTPS) | `debug/res/xml/network_security_config.xml`: chỉ cho phép `127.0.0.1`, `localhost`, `10.0.2.2` | Kế thừa `main` (**0 cleartext HTTP**, **0 LAN IP**) |
| `android:usesCleartextTraffic` | Không bật (`false` qua `networkSecurityConfig`) | Không bật | Không bật | Không bật trong manifest | Không bật |
| R8 & Resource Shrinking | — | Debug: tắt | Debug: tắt | Tắt | Release: `isMinifyEnabled = true`, `isShrinkResources = true` + `proguard-rules.pro` |
| Signing Config Release | Fail-closed `GradleException` nếu thiếu keystore/signing properties | Fail-closed gate | Fail-closed gate | Debug keystore | Keystore release bắt buộc |

### 3.3 Binary & 16KB Page Size Compliance Checklist

| Hạng mục kiểm tra | Trạng thái | Bằng chứng / Ghi chú |
|---|---|---|
| `minSdk 24`, `targetSdk 36`, `compileSdk 36` | **PASS** (Static / Build) | Đọc từ `FlutterExtension.kt` & `android/app/build.gradle.kts`, xác nhận qua Gradle `:app:processPlayDebugMainManifest` & `:app:processGithubDebugMainManifest` |
| CMake 16KB ELF Page Size (`liblifeos_fasttext.so`) | **PASS** (Config) | `android/app/src/main/cpp/CMakeLists.txt` gắn `-Wl,-z,max-page-size=16384`; NDK `28.2.13676358` |
| Release APK/AAB runtime trên thiết bị / emulator 16KB vật lý | **NOT RUN** | Chưa kết nối thiết bị/emulator 16KB page-size vật lý hoặc chạy `bundletool` trong môi trường hiện tại |
| `network_security_config.xml` sạch trên release | **PASS** | Đã xóa `192.168.1.29` và tất cả cleartext rule khỏi `src/main/res/xml/network_security_config.xml`; cô lập loopback emulator vào `src/debug/res/xml/network_security_config.xml` |
| Release ProGuard / R8 rules | **PASS** (Config) | `isMinifyEnabled = true`, `isShrinkResources = true`, `proguard-rules.pro` giữ `-keep class vn.lifeos.app.life_os.**` |

---

## 4. Background / Doze / Reboot Policy Matrix (`X07.03`)

| Cơ chế nền | Hành vi chuẩn trên Android (API 24–36) | Doze / App Standby | Sau Reboot / App Update | Sau Force-Stop bởi người dùng | Tuân thủ Google Play Policy |
|---|---|---|---|---|---|
| **FCM Banking Push** (`FirebaseMessagingService`) | Nhận payload qua Google Play Services; deduplicate theo `notificationId`; chỉ cập nhật UI / soundbox khi UID & generation khớp | Tin nhắn priority cao đánh thức tạm thời trong giới hạn OS; nếu throttle sẽ trễ đến maintenance window | Hệ thống Google Play Services tự khôi phục kênh FCM mà app không cần chạy ngầm trước | **OS chặn mọi delivery** cho tới khi người dùng mở lại app | Không chạy foreground service giả hay wakelock giữ kết nối liên tục |
| **Bank Notification Listener** (`BankNotificationListenerService`) | Chỉ hoạt động khi `KEY_ENABLED == true` và người dùng cấp quyền hệ thống `BIND_NOTIFICATION_LISTENER_SERVICE`; lưu vào `LifeOsBankSignalQueueDb` (tối đa 1000 bản ghi, TTL 7 ngày, 5 lần thử, ACK sau khi Firestore commit) | Hệ thống giữ binding cho NotificationListener active; viết DB cục bộ không phụ thuộc mạng | Android `NotificationManagerService` tự bind lại listener sau reboot nếu app chưa bị force-stop | **OS dừng binding** cho đến khi người dùng mở lại app/bật lại dịch vụ | Chặn SMS packages mặc định, lọc OTP 4-8 số, che PAN thẻ, mặc định tắt trước khi đồng thuận |
| **Alarms & Hydration Daemon** (`LifeOsAlarmScheduler`) | Dùng `setAlarmClock` (full-screen alarm) hoặc `setExactAndAllowWhileIdle` (khi có `SCHEDULE_EXACT_ALARM`), hạ cấp về `setAndAllowWhileIdle` nếu thiếu exact alarm | `AllowWhileIdle` cho phép đánh thức theo cửa sổ OS cho phép | `LifeOsBootAlarmReceiver` nhận `BOOT_COMPLETED`, `MY_PACKAGE_REPLACED`, `TIME_SET`, `TIMEZONE_CHANGED` (với WakeLock 5s) để nạp lại toàn bộ báo thức đã lưu | **Không thể chạy sau force-stop** — OS hủy toàn bộ `AlarmManager` PendingIntent; khôi phục khi user mở lại app | `play` gỡ `USE_EXACT_ALARM`, `USE_FULL_SCREEN_INTENT` và `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` |
| **Home Screen Widgets** (`LifeOsHomeWidgets`) | Lưu hàng đợi lệnh vào SharedPreferences cục bộ (`LifeOsWidgetStore`), ghi nhận nhanh mà không mở Activity cho tác vụ thường; drain + ACK khi app mở | `PendingIntent.getBroadcast` chạy nhanh trên main thread Receiver khi user bấm widget | OS giữ danh sách widget; dữ liệu số dư bị xóa ngay trên `clearWidgets` khi đăng xuất | Broadcast từ widget sau force-stop: user bấm widget cần mở app/overlay hoặc kích hoạt lại app theo trạng thái OS | Không hiển thị dữ liệu tài chính cũ sau sign-out |
| **Audio Focus & TTS Soundbox** (`LifeOsAudioFocusCoordinator` & `LifeOsSoundboxSpeaker`) | Xin `AUDIOFOCUS_GAIN_TRANSIENT_EXCLUSIVE` cho mic (có generation check khi `onAudioFocusChange`) và `AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK` cho TTS; tắt TTS ngay khi mic bắt đầu thu | Chỉ chạy khi người dùng tương tác trực tiếp hoặc thông báo foreground có consent | Giải phóng focus ngay khi dừng phiên / `onStop` / `onDestroy` | Giải phóng hoàn toàn bởi OS | Kiểm tra Android 12+ `SensorPrivacyManager` hardware mic toggle trước khi thu |
| **Outbox / Sync Engine** | Đồng bộ Firestore/Outbox khi có mạng & app active/foreground hoặc qua trigger FCM refresh | Nhường lịch mạng trong Doze; retry theo backoff có kiểm soát | Tiếp tục drain hàng đợi cục bộ khi app khởi chạy lại | Tạm hoãn cho tới lần mở app kế tiếp (không mất dữ liệu nhờ hàng đợi cục bộ) | Không lạm dụng quyền miễn pin trên Google Play |

---

## 5. Platform Support Matrix (`X07.05`)

Chuẩn hóa lập trình tại `lib/core/services/platform_capability_provider.dart` (`PlatformCapabilityProvider.instance`). Hệ thống **không bao giờ giả lập thành công (`true` / `allGranted` / `allReady`)** trên nền tảng hoặc flavor không hỗ trợ:

| Capability ID | Android (`play`) | Android (`github`) | Web | iOS | Fallback trung thực |
|---|---|---|---|---|---|
| `bank_notification_listener` | `requiresUserPermission` | `requiresUserPermission` | `unsupported` | `unsupported` | Webhook SePay/Casso, nhập giao dịch tay, OCR hóa đơn |
| `hardware_secure_vault` | `available` (Android Keystore AES-256-GCM) | `available` (Android Keystore AES-256-GCM) | `unsupported` (Ephemeral RAM) | `unsupported` (chưa nối Keychain native) | Web dùng RAM phiên tạm tự xóa khi đóng tab; iOS fail-closed |
| `offline_on_device_asr` | `available` (API 33+ / Google Speech) | `available` (API 33+ / Google Speech) | `unsupported` | `unsupported` | Nhập lệnh văn bản trực tiếp không mở mic giả |
| `exact_alarms` | `requiresUserPermission` (`SCHEDULE_EXACT_ALARM`) | `requiresUserPermission` (`SCHEDULE_EXACT_ALARM`) | `unsupported` | `unsupported` | Nhắc nhở trong ứng dụng + FCM push chuẩn |
| `in_app_ota_updater` | `flavorDisabled` (`ENABLE_GITHUB_OTA=false`) | `available` (SHA-256 + signing lineage) | `unsupported` | `unsupported` | Play Store / App Store / tải lại trang Web |
| `home_screen_widgets` | `available` (4 AppWidgets) | `available` (4 AppWidgets) | `unsupported` | `unsupported` | Tóm tắt trực tiếp trên thẻ giao diện trong app |
| `flag_secure_privacy_screen` | `available` (`FLAG_SECURE` + API 33+) | `available` (`FLAG_SECURE` + API 33+) | `unsupported` | `unsupported` | Che mặc định toàn bộ PII/số dư qua `PrivacyMaskFormatter` |
| `device_calendar_sync` | `requiresUserPermission` (`CalendarContract`) | `requiresUserPermission` (`CalendarContract`) | `unsupported` | `unsupported` | Kho Lịch LifeOS nội bộ + đồng bộ Firestore |
| `receipt_picker_and_camera` | `available` (Scoped Picker/Camera) | `available` (Scoped Picker/Camera) | `unsupported` (native bridge) | `unsupported` (native bridge) | Trình chọn tệp chuẩn hoặc nhập hóa đơn thủ công |
| `fcm_push_messaging` | `available` | `available` | `requiresUserPermission` | `requiresUserPermission` | Tự làm mới sổ cái khi mở app nếu quyền thông báo tắt |
