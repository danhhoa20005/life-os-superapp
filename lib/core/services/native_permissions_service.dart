import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum PermissionRequirementTier {
  requiredForFeature,
  optionalEnhanced,
  flavorGated,
}

enum PermissionFlavorScope { allFlavors, androidAllFlavors, githubFlavorOnly }

/// Standardized Permission Coordinator Contract (X07.01):
/// feature -> permission -> purpose -> requirement -> fallback -> revocation -> flavorScope.
final class PermissionCoordinatorSpec extends Equatable {
  final String featureId;
  final String permissionKey;
  final String androidPermissions;
  final String purposeVi;
  final PermissionRequirementTier requirementTier;
  final String fallbackBehaviorVi;
  final String revocationHandlingVi;
  final PermissionFlavorScope flavorScope;

  const PermissionCoordinatorSpec({
    required this.featureId,
    required this.permissionKey,
    required this.androidPermissions,
    required this.purposeVi,
    required this.requirementTier,
    required this.fallbackBehaviorVi,
    required this.revocationHandlingVi,
    required this.flavorScope,
  });

  bool isApplicableForFlavor(String distributionFlavor) {
    final normalized = distributionFlavor.trim().toLowerCase();
    return switch (flavorScope) {
      PermissionFlavorScope.allFlavors ||
      PermissionFlavorScope.androidAllFlavors => true,
      PermissionFlavorScope.githubFlavorOnly => normalized == 'github',
    };
  }

  @override
  List<Object?> get props => [
    featureId,
    permissionKey,
    androidPermissions,
    purposeVi,
    requirementTier,
    fallbackBehaviorVi,
    revocationHandlingVi,
    flavorScope,
  ];
}

const List<PermissionCoordinatorSpec>
kLifeOsPermissionCoordinatorMatrix = <PermissionCoordinatorSpec>[
  PermissionCoordinatorSpec(
    featureId: 'voice_assistant',
    permissionKey: 'microphone',
    androidPermissions: 'android.permission.RECORD_AUDIO',
    purposeVi:
        'Thu âm câu lệnh tiếng Việt trực tiếp để ghi chi tiêu/thu nhập nhanh.',
    requirementTier: PermissionRequirementTier.requiredForFeature,
    fallbackBehaviorVi:
        'Giữ ô nhập văn bản + gợi ý lệnh nhanh hoạt động bình thường; không khóa màn hình.',
    revocationHandlingVi:
        'Phát lỗi PERMISSION_DENIED/PERMISSION_PERMANENTLY_DENIED, giải phóng AudioFocus & hiện nút mở Cài đặt khi người dùng bấm.',
    flavorScope: PermissionFlavorScope.androidAllFlavors,
  ),
  PermissionCoordinatorSpec(
    featureId: 'bank_ingestion',
    permissionKey: 'bankNotificationListener',
    androidPermissions: 'android.permission.BIND_NOTIFICATION_LISTENER_SERVICE',
    purposeVi:
        'Đọc thông báo biến động số dư từ ứng dụng ngân hàng khi người dùng bật đồng thuận rõ ràng.',
    requirementTier: PermissionRequirementTier.optionalEnhanced,
    fallbackBehaviorVi:
        'Tự động dựa vào webhook SePay/Casso, nhập giao dịch thủ công hoặc quét hóa đơn.',
    revocationHandlingVi:
        'Dừng thu thập ngay khi thu hồi trong Cài đặt, hạ cấp trạng thái về chưa cấp mà không lặp popup.',
    flavorScope: PermissionFlavorScope.androidAllFlavors,
  ),
  PermissionCoordinatorSpec(
    featureId: 'notifications_and_reminders',
    permissionKey: 'notifications',
    androidPermissions: 'android.permission.POST_NOTIFICATIONS',
    purposeVi:
        'Hiển thị nhắc nhở lịch hẹn, công việc, hạn hóa đơn/bảo dưỡng xe và thông báo biến động ngân hàng.',
    requirementTier: PermissionRequirementTier.optionalEnhanced,
    fallbackBehaviorVi:
        'Ghi nhận nhắc nhở và đồng bộ dữ liệu trong app; hiển thị thẻ nhắc trên màn hình Hôm nay.',
    revocationHandlingVi:
        'Trả false cho showImmediateReminderNotification/checkAll, không nag-loop xin quyền nền.',
    flavorScope: PermissionFlavorScope.androidAllFlavors,
  ),
  PermissionCoordinatorSpec(
    featureId: 'device_calendar_sync',
    permissionKey: 'calendar',
    androidPermissions:
        'android.permission.READ_CALENDAR, android.permission.WRITE_CALENDAR',
    purposeVi: 'Đồng bộ hai chiều sự kiện LifeOS với Lịch hệ thống Android.',
    requirementTier: PermissionRequirementTier.optionalEnhanced,
    fallbackBehaviorVi:
        'Dùng kho lịch nội bộ LifeOS + Firestore hoạt động đầy đủ ngoại tuyến/trực tuyến.',
    revocationHandlingVi:
        'listCalendars/listEvents trả rỗng an toàn, bỏ qua ghi CalendarContract và giữ dữ liệu nội bộ nguyên vẹn.',
    flavorScope: PermissionFlavorScope.androidAllFlavors,
  ),
  PermissionCoordinatorSpec(
    featureId: 'exact_alarms',
    permissionKey: 'exactAlarm',
    androidPermissions: 'android.permission.SCHEDULE_EXACT_ALARM',
    purposeVi:
        'Đặt báo thức sự kiện/nhắc nhở đúng giờ qua AlarmManager khi hệ thống ở chế độ Doze.',
    requirementTier: PermissionRequirementTier.optionalEnhanced,
    fallbackBehaviorVi:
        'Hạ cấp an toàn sang inexact alarm (setAndAllowWhileIdle) + thông báo nhắc nhở chuẩn.',
    revocationHandlingVi:
        'canScheduleExactAlarms trả false, hiển thị banner hướng dẫn nhẹ trong trang Báo thức khi cần.',
    flavorScope: PermissionFlavorScope.androidAllFlavors,
  ),
  PermissionCoordinatorSpec(
    featureId: 'background_reliability',
    permissionKey: 'batteryUnrestricted',
    androidPermissions:
        'android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS',
    purposeVi:
        'Giảm nguy cơ OEM Android đóng băng dịch vụ nhắc nhở và hàng đợi nền.',
    requirementTier: PermissionRequirementTier.flavorGated,
    fallbackBehaviorVi:
        'Flavor Play gỡ REQUEST_IGNORE_BATTERY_OPTIMIZATIONS và chỉ mở màn hình Cài đặt pin chung theo chính sách Google Play.',
    revocationHandlingVi:
        'Cảnh báo trung thực trạng thái tối ưu pin trong Cài đặt mà không ép miễn trừ.',
    flavorScope: PermissionFlavorScope.githubFlavorOnly,
  ),
  PermissionCoordinatorSpec(
    featureId: 'receipt_and_files',
    permissionKey: 'receipt_picker',
    androidPermissions:
        'Scoped ACTION_GET_CONTENT & MediaStore Cache (No Storage Perm)',
    purposeVi:
        'Chọn ảnh hóa đơn hoặc chụp ảnh vào cacheDir/receipt_captures để OCR.',
    requirementTier: PermissionRequirementTier.requiredForFeature,
    fallbackBehaviorVi:
        'Không yêu cầu READ_EXTERNAL_STORAGE hay MANAGE_EXTERNAL_STORAGE; nếu hủy trả null để nhập tay.',
    revocationHandlingVi:
        'Trả null an toàn khi người dùng từ chối camera/hệ thống chọn tệp.',
    flavorScope: PermissionFlavorScope.allFlavors,
  ),
  PermissionCoordinatorSpec(
    featureId: 'in_app_ota_install',
    permissionKey: 'install_packages',
    androidPermissions: 'android.permission.REQUEST_INSTALL_PACKAGES',
    purposeVi:
        'Cho phép cài đặt gói APK bản phát hành GitHub đã xác minh SHA-256 và chữ ký số.',
    requirementTier: PermissionRequirementTier.flavorGated,
    fallbackBehaviorVi:
        'Flavor Play tắt hoàn toàn tính năng OTA và gỡ REQUEST_INSTALL_PACKAGES bằng tools:node="remove".',
    revocationHandlingVi:
        'Khi tắt cài từ nguồn không xác định: mở ACTION_MANAGE_UNKNOWN_APP_SOURCES đúng 1 lần theo thao tác người dùng.',
    flavorScope: PermissionFlavorScope.githubFlavorOnly,
  ),
];

enum LifeOsPermissionKind {
  notifications,
  microphone,
  calendar,
  exactAlarm,
  batteryUnrestricted,
  bankNotificationListener,
}

/// Immutable snapshot of all OS permissions & system capabilities used by LifeOS.
final class AppPermissionsSnapshot extends Equatable {
  final bool notifications;
  final bool microphone;
  final bool calendar;
  final bool exactAlarm;
  final bool batteryUnrestricted;
  final bool bankNotificationListener;

  const AppPermissionsSnapshot({
    required this.notifications,
    required this.microphone,
    required this.calendar,
    required this.exactAlarm,
    required this.batteryUnrestricted,
    required this.bankNotificationListener,
  });

  static const AppPermissionsSnapshot allGranted = AppPermissionsSnapshot(
    notifications: true,
    microphone: true,
    calendar: true,
    exactAlarm: true,
    batteryUnrestricted: true,
    bankNotificationListener: true,
  );

  static const AppPermissionsSnapshot allMissing = AppPermissionsSnapshot(
    notifications: false,
    microphone: false,
    calendar: false,
    exactAlarm: false,
    batteryUnrestricted: false,
    bankNotificationListener: false,
  );

  factory AppPermissionsSnapshot.fromMap(Map<Object?, Object?> raw) {
    return AppPermissionsSnapshot(
      notifications: raw['notifications'] == true,
      microphone: raw['microphone'] == true,
      calendar: raw['calendar'] == true,
      exactAlarm: raw['exactAlarm'] == true,
      batteryUnrestricted: raw['batteryUnrestricted'] == true,
      bankNotificationListener: raw['bankNotificationListener'] == true,
    );
  }

  bool isGranted(LifeOsPermissionKind kind) => switch (kind) {
    LifeOsPermissionKind.notifications => notifications,
    LifeOsPermissionKind.microphone => microphone,
    LifeOsPermissionKind.calendar => calendar,
    LifeOsPermissionKind.exactAlarm => exactAlarm,
    LifeOsPermissionKind.batteryUnrestricted => batteryUnrestricted,
    LifeOsPermissionKind.bankNotificationListener => bankNotificationListener,
  };

  int get essentialGrantedCount =>
      (notifications ? 1 : 0) + (microphone ? 1 : 0) + (calendar ? 1 : 0);

  bool get isAllEssentialGranted => notifications && microphone && calendar;

  int get advancedGrantedCount =>
      (exactAlarm ? 1 : 0) +
      (batteryUnrestricted ? 1 : 0) +
      (bankNotificationListener ? 1 : 0);

  int get totalGrantedCount => essentialGrantedCount + advancedGrantedCount;

  bool get isAllGranted => totalGrantedCount == 6;

  AppPermissionsSnapshot copyWith({
    bool? notifications,
    bool? microphone,
    bool? calendar,
    bool? exactAlarm,
    bool? batteryUnrestricted,
    bool? bankNotificationListener,
  }) {
    return AppPermissionsSnapshot(
      notifications: notifications ?? this.notifications,
      microphone: microphone ?? this.microphone,
      calendar: calendar ?? this.calendar,
      exactAlarm: exactAlarm ?? this.exactAlarm,
      batteryUnrestricted: batteryUnrestricted ?? this.batteryUnrestricted,
      bankNotificationListener:
          bankNotificationListener ?? this.bankNotificationListener,
    );
  }

  @override
  List<Object?> get props => [
    notifications,
    microphone,
    calendar,
    exactAlarm,
    batteryUnrestricted,
    bankNotificationListener,
  ];
}

abstract interface class PermissionsDriver {
  bool get isSupportedPlatform;
  Future<AppPermissionsSnapshot> checkAll();
  Future<AppPermissionsSnapshot> requestEssential();
  Future<AppPermissionsSnapshot> requestSingle(LifeOsPermissionKind kind);
  Future<void> openAppSettings();
}

class MethodChannelPermissionsDriver implements PermissionsDriver {
  static const MethodChannel _channel = MethodChannel(
    'vn.lifeos.app/permissions',
  );

  const MethodChannelPermissionsDriver();

  @override
  bool get isSupportedPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool get _hasServicesBinding {
    try {
      ServicesBinding.instance;
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<AppPermissionsSnapshot> checkAll() async {
    if (!isSupportedPlatform || !_hasServicesBinding) {
      return AppPermissionsSnapshot.allMissing;
    }
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'checkAll',
      );
      if (raw == null) return AppPermissionsSnapshot.allMissing;
      return AppPermissionsSnapshot.fromMap(raw);
    } on MissingPluginException {
      return AppPermissionsSnapshot.allMissing;
    } catch (_) {
      return AppPermissionsSnapshot.allMissing;
    }
  }

  @override
  Future<AppPermissionsSnapshot> requestEssential() async {
    if (!isSupportedPlatform || !_hasServicesBinding) {
      return AppPermissionsSnapshot.allMissing;
    }
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'requestEssential',
      );
      if (raw == null) return AppPermissionsSnapshot.allMissing;
      return AppPermissionsSnapshot.fromMap(raw);
    } on MissingPluginException {
      return AppPermissionsSnapshot.allMissing;
    } catch (_) {
      return checkAll();
    }
  }

  @override
  Future<AppPermissionsSnapshot> requestSingle(
    LifeOsPermissionKind kind,
  ) async {
    if (!isSupportedPlatform || !_hasServicesBinding) {
      return AppPermissionsSnapshot.allMissing;
    }
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'requestSingle',
        <String, dynamic>{'kind': kind.name},
      );
      if (raw == null) return AppPermissionsSnapshot.allMissing;
      return AppPermissionsSnapshot.fromMap(raw);
    } on MissingPluginException {
      return AppPermissionsSnapshot.allMissing;
    } catch (_) {
      return checkAll();
    }
  }

  @override
  Future<void> openAppSettings() async {
    if (!isSupportedPlatform || !_hasServicesBinding) return;
    try {
      await _channel.invokeMethod<Object?>(
        'requestSingle',
        const <String, dynamic>{'kind': 'appSettings'},
      );
    } catch (_) {}
  }
}

/// Unified permission inspection & request coordinator for LifeOS.
class NativePermissionsService {
  static PermissionsDriver _driver = const MethodChannelPermissionsDriver();
  static Future<AppPermissionsSnapshot>? _inFlightPermissionRequest;
  static int _sessionGeneration = 1;
  static final Set<String> _sessionPromptedScopes = <String>{};
  static final Map<String, DateTime> _dismissedCooldownUntil =
      <String, DateTime>{};

  static const NativePermissionsService instance = NativePermissionsService._();

  const NativePermissionsService._();

  @visibleForTesting
  static void setDriverOverride(PermissionsDriver? driver) {
    _driver = driver ?? const MethodChannelPermissionsDriver();
    _inFlightPermissionRequest = null;
    resetPromptPolicyForTest();
  }

  @visibleForTesting
  static void resetPromptPolicyForTest() {
    _sessionPromptedScopes.clear();
    _dismissedCooldownUntil.clear();
  }

  static List<PermissionCoordinatorSpec> matrixForFlavor(
    String distributionFlavor,
  ) {
    return kLifeOsPermissionCoordinatorMatrix
        .where((spec) => spec.isApplicableForFlavor(distributionFlavor))
        .toList(growable: false);
  }

  static PermissionCoordinatorSpec? resolveRevocationFallback(
    String permissionKey,
  ) {
    for (final spec in kLifeOsPermissionCoordinatorMatrix) {
      if (spec.permissionKey == permissionKey) return spec;
    }
    return null;
  }

  void beginSession(String? userId) {
    _sessionGeneration += 1;
    _sessionPromptedScopes.clear();
    _dismissedCooldownUntil.clear();
    _inFlightPermissionRequest = null;
  }

  void invalidateSession() {
    _sessionGeneration += 1;
    _sessionPromptedScopes.clear();
    _dismissedCooldownUntil.clear();
    _inFlightPermissionRequest = null;
  }

  /// Anti-nag coordinator guard: prevents auto-prompt loops within the same
  /// session or before the cooldown period expires after dismissal.
  bool canAutoPrompt(String scopeKey, {bool isGranted = false, DateTime? now}) {
    if (isGranted) return false;
    final cleanKey = scopeKey.trim();
    if (cleanKey.isEmpty) return false;
    if (_sessionPromptedScopes.contains(cleanKey)) return false;
    final current = now ?? DateTime.now();
    final until = _dismissedCooldownUntil[cleanKey];
    if (until != null && current.isBefore(until)) {
      return false;
    }
    return true;
  }

  void recordAutoPromptShown(String scopeKey) {
    final cleanKey = scopeKey.trim();
    if (cleanKey.isNotEmpty) {
      _sessionPromptedScopes.add(cleanKey);
    }
  }

  void recordPromptDismissed(
    String scopeKey, {
    DateTime? now,
    Duration cooldown = const Duration(hours: 24),
  }) {
    final cleanKey = scopeKey.trim();
    if (cleanKey.isEmpty) return;
    _sessionPromptedScopes.add(cleanKey);
    _dismissedCooldownUntil[cleanKey] = (now ?? DateTime.now()).add(cooldown);
  }

  bool get isSupportedPlatform => _driver.isSupportedPlatform;

  Future<AppPermissionsSnapshot> checkAll() => _driver.checkAll();

  Future<AppPermissionsSnapshot> requestEssential() {
    final existing = _inFlightPermissionRequest;
    if (existing != null) return existing;
    final gen = _sessionGeneration;
    final future = _driver.requestEssential().whenComplete(() {
      if (_sessionGeneration == gen) {
        _inFlightPermissionRequest = null;
      }
    });
    _inFlightPermissionRequest = future;
    return future;
  }

  Future<AppPermissionsSnapshot> requestSingle(LifeOsPermissionKind kind) {
    final existing = _inFlightPermissionRequest;
    if (existing != null) return existing;
    final gen = _sessionGeneration;
    final future = _driver.requestSingle(kind).whenComplete(() {
      if (_sessionGeneration == gen) {
        _inFlightPermissionRequest = null;
      }
    });
    _inFlightPermissionRequest = future;
    return future;
  }

  Future<void> openAppSettings() => _driver.openAppSettings();
}
