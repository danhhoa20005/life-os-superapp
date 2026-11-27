import 'package:equatable/equatable.dart';

/// Canonical domain error taxonomy (`X01.03` — Master Spec v2).
enum FailureCategory {
  validation,
  permission,
  authentication,
  conflict,
  offline,
  timeout,
  quota,
  corruption,
  unsupported,
  unknown,
}

sealed class Failure extends Equatable {
  final String message;
  final String code;
  final String? correlationId;
  final bool? _retryableOverride;

  const Failure({
    required this.message,
    required this.code,
    this.correlationId,
    bool? retryable,
  }) : _retryableOverride = retryable;

  FailureCategory get category;

  bool get defaultRetryable => false;

  bool get retryable => _retryableOverride ?? defaultRetryable;

  /// Localized Vietnamese primary recovery action hint for error UI.
  String get localizedAction => switch (category) {
    FailureCategory.offline ||
    FailureCategory.timeout ||
    FailureCategory.quota => 'Thử lại',
    FailureCategory.authentication => 'Đăng nhập lại',
    FailureCategory.validation => 'Kiểm tra thông tin',
    FailureCategory.permission => 'Kiểm tra quyền truy cập',
    FailureCategory.conflict => 'Tải lại dữ liệu',
    FailureCategory.corruption => 'Khôi phục dữ liệu',
    FailureCategory.unsupported => 'Cập nhật ứng dụng',
    FailureCategory.unknown => retryable ? 'Thử lại' : 'Đóng',
  };

  /// Returns a copy of this failure annotated with [correlationId] when valid.
  Failure withCorrelationId(String? correlationId) {
    if (correlationId == null ||
        correlationId.isEmpty ||
        this.correlationId == correlationId) {
      return this;
    }
    return switch (this) {
      NetworkFailure() => NetworkFailure(
        message: message,
        code: code,
        correlationId: correlationId,
        retryable: retryable,
      ),
      AuthenticationFailure() => AuthenticationFailure(
        message: message,
        code: code,
        correlationId: correlationId,
        retryable: retryable,
      ),
      PermissionDeniedFailure() => PermissionDeniedFailure(
        message: message,
        code: code,
        correlationId: correlationId,
        retryable: retryable,
      ),
      NotFoundFailure() => NotFoundFailure(
        message: message,
        code: code,
        correlationId: correlationId,
        retryable: retryable,
      ),
      ValidationFailure() => ValidationFailure(
        message: message,
        code: code,
        correlationId: correlationId,
        retryable: retryable,
      ),
      ConflictFailure() => ConflictFailure(
        message: message,
        code: code,
        correlationId: correlationId,
        retryable: retryable,
      ),
      TimeoutFailure() => TimeoutFailure(
        message: message,
        code: code,
        correlationId: correlationId,
        retryable: retryable,
      ),
      QuotaExceededFailure() => QuotaExceededFailure(
        message: message,
        code: code,
        correlationId: correlationId,
        retryable: retryable,
      ),
      CorruptionFailure() => CorruptionFailure(
        message: message,
        code: code,
        correlationId: correlationId,
        retryable: retryable,
      ),
      UnsupportedFailure() => UnsupportedFailure(
        message: message,
        code: code,
        correlationId: correlationId,
        retryable: retryable,
      ),
      UnexpectedFailure() => UnexpectedFailure(
        message: message,
        code: code,
        correlationId: correlationId,
        retryable: retryable,
      ),
    };
  }

  @override
  List<Object?> get props => [
    code,
    message,
    category,
    retryable,
    correlationId,
  ];
}

final class NetworkFailure extends Failure {
  const NetworkFailure({
    super.message =
        'Không thể kết nối mạng. Vui lòng kiểm tra kết nối của bạn.',
    super.code = 'NETWORK_FAILURE',
    super.correlationId,
    super.retryable,
  });

  @override
  FailureCategory get category => FailureCategory.offline;

  @override
  bool get defaultRetryable => true;
}

final class AuthenticationFailure extends Failure {
  const AuthenticationFailure({
    required super.message,
    super.code = 'AUTH_FAILURE',
    super.correlationId,
    super.retryable,
  });

  @override
  FailureCategory get category => FailureCategory.authentication;
}

final class PermissionDeniedFailure extends Failure {
  const PermissionDeniedFailure({
    super.message =
        'Bạn không có quyền truy cập hoặc thực hiện thao tác trên dữ liệu này.',
    super.code = 'PERMISSION_DENIED',
    super.correlationId,
    super.retryable,
  });

  @override
  FailureCategory get category => FailureCategory.permission;
}

final class NotFoundFailure extends Failure {
  const NotFoundFailure({
    super.message = 'Không tìm thấy dữ liệu yêu cầu.',
    super.code = 'NOT_FOUND',
    super.correlationId,
    super.retryable,
  });

  @override
  FailureCategory get category => FailureCategory.unknown;
}

final class ValidationFailure extends Failure {
  const ValidationFailure({
    required super.message,
    super.code = 'VALIDATION_FAILURE',
    super.correlationId,
    super.retryable,
  });

  @override
  FailureCategory get category => FailureCategory.validation;
}

final class ConflictFailure extends Failure {
  const ConflictFailure({
    required super.message,
    super.code = 'CONFLICT_FAILURE',
    super.correlationId,
    super.retryable,
  });

  @override
  FailureCategory get category => FailureCategory.conflict;
}

final class TimeoutFailure extends Failure {
  const TimeoutFailure({
    super.message = 'Yêu cầu quá thời gian chờ phản hồi. Vui lòng thử lại.',
    super.code = 'TIMEOUT_FAILURE',
    super.correlationId,
    super.retryable,
  });

  @override
  FailureCategory get category => FailureCategory.timeout;

  @override
  bool get defaultRetryable => true;
}

final class QuotaExceededFailure extends Failure {
  const QuotaExceededFailure({
    super.message =
        'Hệ thống đang quá tải hoặc vượt giới hạn lượt truy cập. Vui lòng thử lại sau ít phút.',
    super.code = 'QUOTA_EXCEEDED',
    super.correlationId,
    super.retryable,
  });

  @override
  FailureCategory get category => FailureCategory.quota;

  @override
  bool get defaultRetryable => true;
}

final class CorruptionFailure extends Failure {
  const CorruptionFailure({
    super.message =
        'Dữ liệu không hợp lệ hoặc bị hỏng cấu trúc. Không thể tiếp tục xử lý an toàn.',
    super.code = 'DATA_CORRUPTION',
    super.correlationId,
    super.retryable,
  });

  @override
  FailureCategory get category => FailureCategory.corruption;
}

final class UnsupportedFailure extends Failure {
  const UnsupportedFailure({
    super.message =
        'Tính năng hoặc định dạng này chưa được hỗ trợ trên thiết bị hoặc phiên bản hiện tại.',
    super.code = 'UNSUPPORTED_OPERATION',
    super.correlationId,
    super.retryable,
  });

  @override
  FailureCategory get category => FailureCategory.unsupported;
}

final class UnexpectedFailure extends Failure {
  const UnexpectedFailure({
    super.message = 'Đã xảy ra lỗi ngoài dự kiến. Vui lòng thử lại sau.',
    super.code = 'UNEXPECTED_FAILURE',
    super.correlationId,
    super.retryable,
  });

  @override
  FailureCategory get category => FailureCategory.unknown;
}
