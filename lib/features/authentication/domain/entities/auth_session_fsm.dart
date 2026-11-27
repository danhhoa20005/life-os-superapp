import 'package:equatable/equatable.dart';

/// Explicit session boot & recovery finite state machine (`M02.01`).
enum AuthSessionPhase {
  booting,
  restoringSession,
  authenticated,
  unauthenticated,
  recoveryRequired,
}

/// Canonical classification of authentication failures (`M02.02`).
enum AuthErrorKind {
  invalidCredentials,
  network,
  throttled,
  disabled,
  requiresRecentLogin,
  validation,
  unknown,
}

/// Structured user privacy consent audit record (`M02.04`).
class ConsentRecord extends Equatable {
  final String purpose;
  final String version;
  final bool granted;
  final DateTime updatedAtUtc;

  const ConsentRecord({
    required this.purpose,
    required this.version,
    required this.granted,
    required this.updatedAtUtc,
  });

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'purpose': purpose,
      'version': version,
      'granted': granted,
      'updatedAtUtc': updatedAtUtc.toUtc().toIso8601String(),
    };
  }

  static ConsentRecord? fromDynamic(dynamic raw) {
    if (raw is! Map) return null;
    final purpose = raw['purpose']?.toString().trim() ?? '';
    final version = raw['version']?.toString().trim() ?? '';
    if (purpose.isEmpty || version.isEmpty) return null;
    final granted = raw['granted'] == true;
    final tsRaw = raw['updatedAtUtc'];
    DateTime updatedAtUtc = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    if (tsRaw is String) {
      updatedAtUtc = DateTime.tryParse(tsRaw)?.toUtc() ?? updatedAtUtc;
    } else if (tsRaw is DateTime) {
      updatedAtUtc = tsRaw.toUtc();
    } else if (tsRaw is int) {
      updatedAtUtc = DateTime.fromMillisecondsSinceEpoch(tsRaw, isUtc: true);
    }
    return ConsentRecord(
      purpose: purpose,
      version: version,
      granted: granted,
      updatedAtUtc: updatedAtUtc,
    );
  }

  @override
  List<Object?> get props => [purpose, version, granted, updatedAtUtc];
}

/// Pure-Dart authentication error classifier preventing credential/account leaks.
abstract final class AuthErrorClassifier {
  static AuthErrorKind classify({required String code, String message = ''}) {
    final c = code.trim().toLowerCase();
    final m = message.trim().toLowerCase();

    if (c == 'user-disabled' ||
        c == 'auth_account_disabled' ||
        m.contains('user-disabled') ||
        m.contains('bị vô hiệu hóa')) {
      return AuthErrorKind.disabled;
    }
    if (c == 'requires-recent-login' ||
        c == 'requires_recent_login' ||
        m.contains('requires-recent-login') ||
        m.contains('gần đây')) {
      return AuthErrorKind.requiresRecentLogin;
    }
    if (c == 'too-many-requests' ||
        c == 'quota-exceeded' ||
        c == 'auth_throttled' ||
        m.contains('too-many-requests') ||
        m.contains('quá nhiều lần')) {
      return AuthErrorKind.throttled;
    }
    if (c == 'network-request-failed' ||
        c == 'unavailable' ||
        c == 'deadline-exceeded' ||
        c == 'network_failure' ||
        c == 'timeout' ||
        m.contains('network') ||
        m.contains('kết nối mạng') ||
        m.contains('socket')) {
      return AuthErrorKind.network;
    }
    if (c == 'wrong-password' ||
        c == 'user-not-found' ||
        c == 'invalid-credential' ||
        c == 'invalid_login_credentials' ||
        c == 'auth_invalid_credentials' ||
        m.contains('wrong-password') ||
        m.contains('invalid-credential') ||
        m.contains('user-not-found')) {
      return AuthErrorKind.invalidCredentials;
    }
    if (c == 'invalid-email' ||
        c == 'weak-password' ||
        c == 'email-already-in-use' ||
        c == 'validation_failure') {
      return AuthErrorKind.validation;
    }
    return AuthErrorKind.unknown;
  }

  static String canonicalCode(
    AuthErrorKind kind, {
    String fallback = 'AUTH_FAILURE',
  }) {
    return switch (kind) {
      AuthErrorKind.invalidCredentials => 'AUTH_INVALID_CREDENTIALS',
      AuthErrorKind.network => 'NETWORK_FAILURE',
      AuthErrorKind.throttled => 'AUTH_THROTTLED',
      AuthErrorKind.disabled => 'AUTH_ACCOUNT_DISABLED',
      AuthErrorKind.requiresRecentLogin => 'REQUIRES_RECENT_LOGIN',
      AuthErrorKind.validation => 'VALIDATION_FAILURE',
      AuthErrorKind.unknown => fallback,
    };
  }

  static String safeMessageFor(AuthErrorKind kind, {String? fallbackMessage}) {
    return switch (kind) {
      AuthErrorKind.invalidCredentials =>
        'Email hoặc mật khẩu không đúng. Vui lòng kiểm tra và thử lại.',
      AuthErrorKind.network =>
        'Kết nối mạng không ổn định. Phiên cục bộ tạm giữ chế độ ngoại tuyến cho đến khi đồng bộ lại.',
      AuthErrorKind.throttled =>
        'Bạn đã thử quá nhiều lần. Vui lòng chờ một lát rồi thử lại.',
      AuthErrorKind.disabled =>
        'Tài khoản này đang bị tạm khóa hoặc vô hiệu hóa. Liên hệ hỗ trợ để khôi phục.',
      AuthErrorKind.requiresRecentLogin =>
        'Thao tác bảo mật này yêu cầu xác thực lại gần đây. Vui lòng đăng nhập lại.',
      AuthErrorKind.validation =>
        fallbackMessage ?? 'Thông tin xác thực chưa hợp lệ.',
      AuthErrorKind.unknown =>
        fallbackMessage ?? 'Không thể xác thực lúc này. Vui lòng thử lại.',
    };
  }

  /// Password reset MUST NOT enumerate whether an email exists (`M02.02`).
  static const String passwordResetNeutralMessage =
      'Nếu email đã đăng ký trong hệ thống, liên kết đặt lại mật khẩu đã được gửi.';

  static bool shouldSuppressPasswordResetEnumeration({
    required String code,
    String message = '',
  }) {
    final c = code.trim().toLowerCase();
    final m = message.trim().toLowerCase();
    return c == 'user-not-found' ||
        c == 'auth/user-not-found' ||
        m.contains('user-not-found');
  }
}

/// Validates owner-only self-profile / consent mutations (`M02.04`).
abstract final class AuthProfilePatchValidator {
  static const Set<String> allowedOwnerProfileKeys = <String>{
    'fullName',
    'phoneNumber',
    'timezone',
    'photoUrl',
    'onboardingCompleted',
    'availabilityOptIn',
    'activeFamilyId',
    'consents',
    'updatedAt',
  };

  static const Set<String> forbiddenPrivilegedKeys = <String>{
    'id',
    'uid',
    'ownerId',
    'role',
    'roles',
    'serverRole',
    'isAdmin',
    'claims',
    'authProviders',
    'emailVerified',
    'deletedAt',
    'isDeleted',
    'deletionRequestedAt',
    'securityLevel',
    'schemaVersion',
    'createdAt',
  };

  /// Returns `null` when allowed; otherwise returns violation message.
  static String? validateOwnerMutation({
    required String? authenticatedUid,
    required String targetUserId,
    required Iterable<String> updateKeys,
  }) {
    final authUid = authenticatedUid?.trim() ?? '';
    final target = targetUserId.trim();
    if (authUid.isEmpty || target.isEmpty || authUid != target) {
      return 'Chỉ chủ tài khoản mới có quyền cập nhật hồ sơ cá nhân.';
    }
    for (final rawKey in updateKeys) {
      final key = rawKey.trim();
      if (forbiddenPrivilegedKeys.contains(key) ||
          !allowedOwnerProfileKeys.contains(key)) {
        return 'Trường "$key" thuộc quản trị hệ thống và không thể chỉnh sửa từ máy khách.';
      }
    }
    return null;
  }
}
