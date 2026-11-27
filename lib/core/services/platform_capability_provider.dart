import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';

import 'native_app_updater_bridge.dart';

enum LifeOsRuntimePlatform { android, ios, web, desktop }

enum LifeOsDistributionFlavor { play, github, appStore, web, desktop }

enum PlatformCapabilityAvailability {
  available,
  requiresUserPermission,
  flavorDisabled,
  unsupported,
}

final class PlatformCapabilityEntry extends Equatable {
  final String capabilityId;
  final PlatformCapabilityAvailability availability;
  final String reason;
  final String fallbackBehavior;

  const PlatformCapabilityEntry({
    required this.capabilityId,
    required this.availability,
    required this.reason,
    required this.fallbackBehavior,
  });

  bool get isSupported =>
      availability == PlatformCapabilityAvailability.available ||
      availability == PlatformCapabilityAvailability.requiresUserPermission;

  Map<String, dynamic> toMap() => <String, dynamic>{
    'capabilityId': capabilityId,
    'availability': availability.name,
    'isSupported': isSupported,
    'reason': reason,
    'fallbackBehavior': fallbackBehavior,
  };

  @override
  List<Object?> get props => [
    capabilityId,
    availability,
    reason,
    fallbackBehavior,
  ];
}

/// Truthful cross-platform capability matrix for Android (`play` & `github`), Web, and iOS.
final class PlatformCapabilitySnapshot extends Equatable {
  final LifeOsRuntimePlatform platform;
  final LifeOsDistributionFlavor flavor;
  final PlatformCapabilityEntry bankNotificationListener;
  final PlatformCapabilityEntry hardwareSecureVault;
  final PlatformCapabilityEntry offlineOnDeviceAsr;
  final PlatformCapabilityEntry exactAlarms;
  final PlatformCapabilityEntry inAppOtaUpdater;
  final PlatformCapabilityEntry homeScreenWidgets;
  final PlatformCapabilityEntry flagSecurePrivacyScreen;
  final PlatformCapabilityEntry deviceCalendarSync;
  final PlatformCapabilityEntry receiptPickerAndCamera;
  final PlatformCapabilityEntry fcmPushMessaging;

  const PlatformCapabilitySnapshot({
    required this.platform,
    required this.flavor,
    required this.bankNotificationListener,
    required this.hardwareSecureVault,
    required this.offlineOnDeviceAsr,
    required this.exactAlarms,
    required this.inAppOtaUpdater,
    required this.homeScreenWidgets,
    required this.flagSecurePrivacyScreen,
    required this.deviceCalendarSync,
    required this.receiptPickerAndCamera,
    required this.fcmPushMessaging,
  });

  List<PlatformCapabilityEntry> get allEntries => <PlatformCapabilityEntry>[
    bankNotificationListener,
    hardwareSecureVault,
    offlineOnDeviceAsr,
    exactAlarms,
    inAppOtaUpdater,
    homeScreenWidgets,
    flagSecurePrivacyScreen,
    deviceCalendarSync,
    receiptPickerAndCamera,
    fcmPushMessaging,
  ];

  PlatformCapabilityEntry? entryFor(String capabilityId) {
    for (final entry in allEntries) {
      if (entry.capabilityId == capabilityId) return entry;
    }
    return null;
  }

  bool supports(String capabilityId) =>
      entryFor(capabilityId)?.isSupported ?? false;

  Map<String, dynamic> toMap() => <String, dynamic>{
    'platform': platform.name,
    'flavor': flavor.name,
    'capabilities': <String, dynamic>{
      for (final entry in allEntries) entry.capabilityId: entry.toMap(),
    },
  };

  @override
  List<Object?> get props => [
    platform,
    flavor,
    bankNotificationListener,
    hardwareSecureVault,
    offlineOnDeviceAsr,
    exactAlarms,
    inAppOtaUpdater,
    homeScreenWidgets,
    flagSecurePrivacyScreen,
    deviceCalendarSync,
    receiptPickerAndCamera,
    fcmPushMessaging,
  ];
}

/// Pure-Dart provider reporting actual OS and distribution flavor capabilities
/// without faking unsupported features on Web, iOS, or restricted Google Play builds.
class PlatformCapabilityProvider {
  static const PlatformCapabilityProvider instance =
      PlatformCapabilityProvider._();

  const PlatformCapabilityProvider._();

  LifeOsRuntimePlatform detectRuntimePlatform() {
    if (kIsWeb) return LifeOsRuntimePlatform.web;
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => LifeOsRuntimePlatform.android,
      TargetPlatform.iOS => LifeOsRuntimePlatform.ios,
      _ => LifeOsRuntimePlatform.desktop,
    };
  }

  Future<PlatformCapabilitySnapshot> currentSnapshot({
    NativeAppUpdaterBridge updaterBridge = const NativeAppUpdaterBridge(),
  }) async {
    final runtimePlatform = detectRuntimePlatform();
    final flavor = switch (runtimePlatform) {
      LifeOsRuntimePlatform.android =>
        (await updaterBridge.getDistributionFlavor()).trim().toLowerCase() ==
                'play'
            ? LifeOsDistributionFlavor.play
            : LifeOsDistributionFlavor.github,
      LifeOsRuntimePlatform.ios => LifeOsDistributionFlavor.appStore,
      LifeOsRuntimePlatform.web => LifeOsDistributionFlavor.web,
      LifeOsRuntimePlatform.desktop => LifeOsDistributionFlavor.desktop,
    };
    return resolve(platform: runtimePlatform, flavor: flavor);
  }

  PlatformCapabilitySnapshot resolve({
    required LifeOsRuntimePlatform platform,
    required LifeOsDistributionFlavor flavor,
  }) {
    final isAndroid = platform == LifeOsRuntimePlatform.android;
    final isIos = platform == LifeOsRuntimePlatform.ios;
    final isWeb = platform == LifeOsRuntimePlatform.web;
    final isGithubOtaAndroid =
        isAndroid && flavor == LifeOsDistributionFlavor.github;

    return PlatformCapabilitySnapshot(
      platform: platform,
      flavor: flavor,
      bankNotificationListener: isAndroid
          ? const PlatformCapabilityEntry(
              capabilityId: 'bank_notification_listener',
              availability:
                  PlatformCapabilityAvailability.requiresUserPermission,
              reason:
                  'Android hỗ trợ NotificationListenerService sau khi người dùng bật đồng thuận và cấp quyền hệ thống.',
              fallbackBehavior:
                  'Khi từ chối hoặc thu hồi: dùng webhook SePay/Casso, nhập giao dịch thủ công hoặc quét hóa đơn.',
            )
          : PlatformCapabilityEntry(
              capabilityId: 'bank_notification_listener',
              availability: PlatformCapabilityAvailability.unsupported,
              reason: isIos
                  ? 'iOS không cho phép ứng dụng bên thứ ba đọc thông báo hệ thống của ứng dụng ngân hàng khác.'
                  : 'Trình duyệt Web/Desktop không có Android NotificationListenerService.',
              fallbackBehavior:
                  'Đồng bộ biến động qua webhook SePay/Casso, nhập sao kê CSV hoặc ghi chép thủ công.',
            ),
      hardwareSecureVault: isAndroid
          ? const PlatformCapabilityEntry(
              capabilityId: 'hardware_secure_vault',
              availability: PlatformCapabilityAvailability.available,
              reason:
                  'Android Keystore AES-256-GCM (MasterKey + TEE/StrongBox khi có) mã hóa file vault theo từng UID.',
              fallbackBehavior:
                  'Nếu khóa phần cứng bị vô hiệu hóa khi đổi khóa màn hình: Fail-closed, yêu cầu xác thực lại và khôi phục từ bản sao lưu.',
            )
          : PlatformCapabilityEntry(
              capabilityId: 'hardware_secure_vault',
              availability: PlatformCapabilityAvailability.unsupported,
              reason: isIos
                  ? 'iOS chưa nối plugin native Keychain Secure Enclave trong repo hiện tại.'
                  : 'Web/Desktop chỉ giữ dữ liệu khóa phiên trong RAM tạm thời (ephemeral), không lưu bền vững vào Keystore phần cứng.',
              fallbackBehavior: isWeb
                  ? 'Ephemeral RAM session fallback (tự xóa khi đóng tab/đăng xuất); không lưu bí mật thô xuống localStorage.'
                  : 'Fail-closed: không giả lập lưu khóa phần cứng khi plugin nền tảng chưa khả dụng.',
            ),
      offlineOnDeviceAsr: isAndroid
          ? const PlatformCapabilityEntry(
              capabilityId: 'offline_on_device_asr',
              availability: PlatformCapabilityAvailability.available,
              reason:
                  'Android hỗ trợ nhận dạng giọng nói on-device (API 33+) hoặc dịch vụ SpeechRecognizer kèm bộ kiểm tra gói tiếng Việt.',
              fallbackBehavior:
                  'Khi thiếu gói offline hoặc bị tắt micro: chuyển Google Speech dialog hệ thống hoặc nhập liệu văn bản.',
            )
          : PlatformCapabilityEntry(
              capabilityId: 'offline_on_device_asr',
              availability: PlatformCapabilityAvailability.unsupported,
              reason: isIos
                  ? 'iOS chưa triển khai bridge Speech/SFSpeechRecognizer trong runner hiện tại.'
                  : 'Web/Desktop không có bridge SpeechRecognizer + AudioFocus native.',
              fallbackBehavior:
                  'Sử dụng nhập lệnh chi tiêu dạng văn bản nhanh thay vì giả lập phiên thu âm.',
            ),
      exactAlarms: isAndroid
          ? const PlatformCapabilityEntry(
              capabilityId: 'exact_alarms',
              availability:
                  PlatformCapabilityAvailability.requiresUserPermission,
              reason:
                  'Android dùng SCHEDULE_EXACT_ALARM (và tắt hoàn toàn USE_EXACT_ALARM trên flavor Play); có hồi phục sau khởi động lại qua BOOT_COMPLETED.',
              fallbackBehavior:
                  'Khi từ chối quyền báo thức chính xác: dùng setAndAllowWhileIdle inexact alarm + nhắc nhở thông báo tiêu chuẩn.',
            )
          : const PlatformCapabilityEntry(
              capabilityId: 'exact_alarms',
              availability: PlatformCapabilityAvailability.unsupported,
              reason:
                  'AlarmManager toàn màn hình nền và BOOT_COMPLETED là cơ chế riêng của Android.',
              fallbackBehavior:
                  'Hiển thị lịch nhắc trong ứng dụng và thông báo FCM chuẩn khi ứng dụng hoạt động.',
            ),
      inAppOtaUpdater: isGithubOtaAndroid
          ? const PlatformCapabilityEntry(
              capabilityId: 'in_app_ota_updater',
              availability: PlatformCapabilityAvailability.available,
              reason:
                  'Flavor GitHub bật ENABLE_GITHUB_OTA=true, kiểm tra SHA-256 + xác minh chữ ký APK lineage trước khi mở PackageInstaller.',
              fallbackBehavior:
                  'Nếu chưa cấp REQUEST_INSTALL_PACKAGES: mở trang Cài đặt quyền cài đặt hoặc chuyển link tải GitHub HTTPS.',
            )
          : PlatformCapabilityEntry(
              capabilityId: 'in_app_ota_updater',
              availability: isAndroid
                  ? PlatformCapabilityAvailability.flavorDisabled
                  : PlatformCapabilityAvailability.unsupported,
              reason: isAndroid
                  ? 'Flavor Google Play vô hiệu hóa hoàn toàn OTA APK (ENABLE_GITHUB_OTA=false, gỡ REQUEST_INSTALL_PACKAGES khỏi manifest).'
                  : 'Chỉ bản phân phối Android GitHub mới hỗ trợ tải & cài APK OTA trong app.',
              fallbackBehavior: isAndroid
                  ? 'Cập nhật qua Google Play Store.'
                  : 'Cập nhật qua App Store hoặc tải lại trang Web.',
            ),
      homeScreenWidgets: isAndroid
          ? const PlatformCapabilityEntry(
              capabilityId: 'home_screen_widgets',
              availability: PlatformCapabilityAvailability.available,
              reason:
                  'Hỗ trợ 4 Android AppWidgets (Wealth, Safe Spend, Group Split, Voice) + hàng đợi lệnh nền bảo toàn khi đóng app.',
              fallbackBehavior:
                  'Launcher không hỗ trợ pin tự động -> người dùng thêm widget thủ công từ màn hình chính.',
            )
          : const PlatformCapabilityEntry(
              capabilityId: 'home_screen_widgets',
              availability: PlatformCapabilityAvailability.unsupported,
              reason:
                  'AppWidgetProvider là API riêng của Android (iOS WidgetKit chưa cấu hình extension).',
              fallbackBehavior:
                  'Thao tác trực tiếp trên các thẻ tóm tắt trong ứng dụng.',
            ),
      flagSecurePrivacyScreen: isAndroid
          ? const PlatformCapabilityEntry(
              capabilityId: 'flag_secure_privacy_screen',
              availability: PlatformCapabilityAvailability.available,
              reason:
                  'Android hỗ trợ FLAG_SECURE và setRecentsScreenshotEnabled (API 33+) để che số dư trong màn hình đa nhiệm.',
              fallbackBehavior:
                  'Không dùng để chặn thao tác chính nếu thiết bị không hỗ trợ API Recents.',
            )
          : const PlatformCapabilityEntry(
              capabilityId: 'flag_secure_privacy_screen',
              availability: PlatformCapabilityAvailability.unsupported,
              reason:
                  'WindowManager.LayoutParams.FLAG_SECURE chỉ tồn tại trên Android.',
              fallbackBehavior:
                  'Dùng PrivacyMaskFormatter che số dư/PII trực tiếp trên lớp giao diện.',
            ),
      deviceCalendarSync: isAndroid
          ? const PlatformCapabilityEntry(
              capabilityId: 'device_calendar_sync',
              availability:
                  PlatformCapabilityAvailability.requiresUserPermission,
              reason:
                  'Đồng bộ hai chiều qua Android CalendarContract khi được cấp READ_CALENDAR / WRITE_CALENDAR.',
              fallbackBehavior:
                  'Lưu và đồng bộ sự kiện độc lập trong sổ lịch nội bộ LifeOS + Firestore.',
            )
          : const PlatformCapabilityEntry(
              capabilityId: 'device_calendar_sync',
              availability: PlatformCapabilityAvailability.unsupported,
              reason:
                  'Bridge CalendarContract chỉ áp dụng trên Android trong cấu hình hiện tại.',
              fallbackBehavior:
                  'Sử dụng hoàn toàn Lịch LifeOS nội bộ đồng bộ qua đám mây.',
            ),
      receiptPickerAndCamera: isAndroid
          ? const PlatformCapabilityEntry(
              capabilityId: 'receipt_picker_and_camera',
              availability: PlatformCapabilityAvailability.available,
              reason:
                  'Dùng ACTION_GET_CONTENT và MediaStore ACTION_IMAGE_CAPTURE ghi vào cacheDir/receipt_captures, không cần quyền lưu trữ toàn cục.',
              fallbackBehavior:
                  'Nếu người dùng hủy chọn ảnh -> trả về null an toàn và cho phép nhập tay.',
            )
          : PlatformCapabilityEntry(
              capabilityId: 'receipt_picker_and_camera',
              availability: PlatformCapabilityAvailability.unsupported,
              reason:
                  'Bridge Android receipt_picker chưa có cài đặt native trên ${platform.name}.',
              fallbackBehavior:
                  'Chụp/chọn qua trình chọn tệp chuẩn của trình duyệt/nền tảng hoặc nhập khoản chi thủ công.',
            ),
      fcmPushMessaging: PlatformCapabilityEntry(
        capabilityId: 'fcm_push_messaging',
        availability: isIos || isWeb
            ? PlatformCapabilityAvailability.requiresUserPermission
            : PlatformCapabilityAvailability.available,
        reason:
            'Firebase Cloud Messaging hỗ trợ nhận cảnh báo ngân hàng/nhắc nhở đa nền tảng có kiểm tra UID & generation.',
        fallbackBehavior:
            'Khi tắt thông báo hoặc không có Google Play Services: tự đồng bộ làm mới sổ cái khi mở app.',
      ),
    );
  }
}
