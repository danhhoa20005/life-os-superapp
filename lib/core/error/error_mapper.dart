import 'dart:async';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';

import 'app_exception.dart';
import 'failure.dart';

abstract final class ErrorMapper {
  static const int _maxUiMessageLength = 220;

  static final RegExp _stackTracePattern = RegExp(
    r'(?:^|\s)#\d+\s+|package:[a-zA-Z0-9_./-]+|dart:[a-zA-Z0-9_./-]+|[a-zA-Z0-9_]+\.dart:\d+|<asynchronous suspension>|\bStackTrace\b|\bat\s+[a-zA-Z0-9_$.]+\s*\([^)]*\)',
    caseSensitive: false,
  );

  static final RegExp _secretPattern = RegExp(
    r'-----BEGIN[\s\S]*KEY-----|-----BEGIN\b|\bPRIVATE\s+KEY\b|\bBearer\s+\S+|\beyJ[A-Za-z0-9_-]{4,}\.[A-Za-z0-9_-]{4,}(?:\.[A-Za-z0-9_-]*)?|\bAIza[0-9A-Za-z\-_]{10,}\b|\bya29\.[0-9A-Za-z\-_]{6,}\b|\bgh[pousr]_[A-Za-z0-9_]{10,}\b|\bsk-[A-Za-z0-9\-_]{10,}\b|\bxox[baprs]-[A-Za-z0-9\-]{8,}\b|\b(?:access_token|refresh_token|id_token|client_secret|api_key|apikey|private_key|authorization|session_token|auth_token)\s*[:=]\s*\S+|\b(?:token|secret|password|passwd)\s*[:=]\s*[^\s,;]{3,}',
    caseSensitive: false,
  );

  static final RegExp _piiPattern = RegExp(
    r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}|(?:(?:\+|00)84|0)(?:[\s.-]?\d){8,11}\b|\+\d{1,3}(?:[\s.-]?\d){6,12}\b',
  );

  static final RegExp _sdkOrPathNoisePattern = RegExp(
    r'\[(?:firebase_[a-z_]+|cloud_[a-z_]+|google_sign_in)/[^\]]*\]|\b(?:FirebaseAuthException|FirebaseException|FirebaseFunctionsException|GoogleSignInException|PlatformException|SocketException|TimeoutException|FormatException|HttpException|FileSystemException|HandshakeException|ClientException|ApiException|StateError|RangeError|TypeError|ArgumentError|NoSuchMethodError|Unhandled Exception)\b|^(?:Exception|Error)\s*:|\b(?:com\.google\.|com\.android\.|io\.flutter\.|org\.apache\.|projects/[^/\s]+/databases/|firestore\.googleapis\.com|identitytoolkit\.googleapis\.com)\S*|\b(?:DEVELOPER_ERROR|INTERNAL_ERROR|GmsClient|INVALID_LOGIN_CREDENTIALS|Missing or insufficient permissions|An internal error has occurred)\b|(?:file:///|https?://|/data/user/|/storage/emulated/|[A-Za-z]:\\)',
    caseSensitive: false,
  );

  /// Sanitizes raw error strings so stack traces, tokens, private keys,
  /// PII (email/phone), oversized payloads (> 220 chars), and raw SDK messages
  /// never leak to user-facing UI.
  static String redactMessage(String? raw, {required String fallback}) {
    if (raw == null) return fallback;
    final normalized = raw.replaceAll('\u0000', '').trim();
    if (normalized.isEmpty || normalized.length > _maxUiMessageLength) {
      return fallback;
    }
    if (normalized.contains('\n') || normalized.contains('\r')) {
      return fallback;
    }
    if (_stackTracePattern.hasMatch(normalized) ||
        _secretPattern.hasMatch(normalized) ||
        _piiPattern.hasMatch(normalized) ||
        _sdkOrPathNoisePattern.hasMatch(normalized)) {
      return fallback;
    }
    return normalized;
  }

  static Failure map(Object error, {String? correlationId}) {
    if (error is Failure) {
      return error.withCorrelationId(correlationId);
    }

    if (error is AppException) {
      final cid = correlationId ?? error.correlationId;
      return switch (error.code) {
        'VALIDATION_FAILURE' || 'VALIDATION' => ValidationFailure(
          message: redactMessage(
            error.message,
            fallback: 'Dữ liệu không hợp lệ. Vui lòng kiểm tra lại.',
          ),
          correlationId: cid,
          retryable: error.retryable,
        ),
        'NOT_FOUND' => NotFoundFailure(
          message: redactMessage(
            error.message,
            fallback: 'Không tìm thấy dữ liệu yêu cầu.',
          ),
          correlationId: cid,
          retryable: error.retryable,
        ),
        'CONFLICT_FAILURE' => ConflictFailure(
          message: redactMessage(
            error.message,
            fallback:
                'Dữ liệu vừa được cập nhật ở phiên khác. Vui lòng thử lại.',
          ),
          correlationId: cid,
          retryable: error.retryable,
        ),
        'PERMISSION_DENIED' => PermissionDeniedFailure(
          message: redactMessage(
            error.message,
            fallback:
                'Bạn không có quyền truy cập hoặc thực hiện thao tác trên dữ liệu này.',
          ),
          correlationId: cid,
          retryable: error.retryable,
        ),
        'AUTH_CANCELED' || 'AUTH_FAILURE' => AuthenticationFailure(
          message: redactMessage(
            error.message,
            fallback: 'Xác thực không thành công. Vui lòng thử lại.',
          ),
          correlationId: cid,
          retryable: error.retryable,
        ),
        'AUTH_REQUIRED' || 'REQUIRES_RECENT_LOGIN' => AuthenticationFailure(
          message: redactMessage(
            error.message,
            fallback: 'Vui lòng đăng nhập lại để tiếp tục thao tác.',
          ),
          code: error.code,
          correlationId: cid,
          retryable: error.retryable,
        ),
        'NETWORK_FAILURE' || 'OFFLINE' => NetworkFailure(
          message: redactMessage(
            error.message,
            fallback:
                'Không thể kết nối mạng. Vui lòng kiểm tra kết nối của bạn.',
          ),
          code: error.code == 'OFFLINE' ? 'NETWORK_FAILURE' : error.code,
          correlationId: cid,
          retryable: error.retryable ?? true,
        ),
        'TIMEOUT_FAILURE' || 'TIMEOUT' => TimeoutFailure(
          message: redactMessage(
            error.message,
            fallback: 'Yêu cầu quá thời gian chờ phản hồi. Vui lòng thử lại.',
          ),
          code: error.code == 'TIMEOUT' ? 'TIMEOUT_FAILURE' : error.code,
          correlationId: cid,
          retryable: error.retryable ?? true,
        ),
        'QUOTA_EXCEEDED' || 'RATE_LIMITED' => QuotaExceededFailure(
          message: redactMessage(
            error.message,
            fallback:
                'Hệ thống đang quá tải hoặc vượt giới hạn lượt truy cập. Vui lòng thử lại sau ít phút.',
          ),
          code: error.code,
          correlationId: cid,
          retryable: error.retryable ?? true,
        ),
        'STORAGE_FULL' => QuotaExceededFailure(
          message: redactMessage(
            error.message,
            fallback:
                'Bộ nhớ thiết bị đã đầy. Vui lòng giải phóng dung lượng rồi thử lại.',
          ),
          code: 'STORAGE_FULL',
          correlationId: cid,
          retryable: error.retryable ?? false,
        ),
        'DATA_CORRUPTION' || 'CORRUPTED_PAYLOAD' => CorruptionFailure(
          message: redactMessage(
            error.message,
            fallback:
                'Dữ liệu không hợp lệ hoặc bị hỏng cấu trúc. Không thể tiếp tục xử lý an toàn.',
          ),
          code: error.code,
          correlationId: cid,
          retryable: error.retryable,
        ),
        'UNSUPPORTED_OPERATION' || 'UNSUPPORTED_PLATFORM' => UnsupportedFailure(
          message: redactMessage(
            error.message,
            fallback:
                'Tính năng hoặc định dạng này chưa được hỗ trợ trên thiết bị hoặc phiên bản hiện tại.',
          ),
          code: error.code,
          correlationId: cid,
          retryable: error.retryable,
        ),
        _ => UnexpectedFailure(
          message: redactMessage(
            error.message,
            fallback: 'Đã xảy ra lỗi ngoài dự kiến. Vui lòng thử lại sau.',
          ),
          code: error.code,
          correlationId: cid,
          retryable: error.retryable,
        ),
      };
    }

    if (error is TimeoutException) {
      return TimeoutFailure(correlationId: correlationId, retryable: true);
    }

    if (error is FormatException) {
      return CorruptionFailure(correlationId: correlationId, retryable: false);
    }

    if (error is UnsupportedError) {
      return UnsupportedFailure(correlationId: correlationId);
    }

    if (error is GoogleSignInException) {
      return switch (error.code) {
        GoogleSignInExceptionCode.canceled => AuthenticationFailure(
          message: 'Bạn đã hủy đăng nhập bằng Google.',
          correlationId: correlationId,
        ),
        GoogleSignInExceptionCode.interrupted => AuthenticationFailure(
          message: 'Phiên đăng nhập Google bị gián đoạn. Vui lòng thử lại.',
          correlationId: correlationId,
          retryable: true,
        ),
        GoogleSignInExceptionCode.clientConfigurationError ||
        GoogleSignInExceptionCode
            .providerConfigurationError => AuthenticationFailure(
          message:
              'Chưa hoàn tất cấu hình OAuth SHA-1 trên Firebase Cloud cho Google Sign-In.',
          correlationId: correlationId,
        ),
        _ => AuthenticationFailure(
          message: 'Đăng nhập Google không thành công. Vui lòng thử lại.',
          correlationId: correlationId,
        ),
      };
    }

    if (error is FirebaseAuthException) {
      return switch (error.code) {
        'invalid-email' => ValidationFailure(
          message: 'Địa chỉ email không đúng định dạng.',
          correlationId: correlationId,
        ),
        'user-disabled' => AuthenticationFailure(
          message: 'Tài khoản này đã bị vô hiệu hóa.',
          correlationId: correlationId,
        ),
        'user-not-found' ||
        'wrong-password' ||
        'invalid-credential' => AuthenticationFailure(
          message: 'Email hoặc mật khẩu không chính xác.',
          correlationId: correlationId,
        ),
        'email-already-in-use' => ConflictFailure(
          message: 'Email này đã được sử dụng cho một tài khoản khác.',
          correlationId: correlationId,
        ),
        'account-exists-with-different-credential' => ConflictFailure(
          message:
              'Email này đã đăng ký bằng mật khẩu. Hãy đăng nhập rồi liên kết Google trong Hồ sơ.',
          correlationId: correlationId,
        ),
        'credential-already-in-use' => ConflictFailure(
          message:
              'Tài khoản Google này đã được liên kết với một tài khoản khác.',
          correlationId: correlationId,
        ),
        'provider-already-linked' => ConflictFailure(
          message: 'Phương thức đăng nhập này đã được liên kết sẵn.',
          correlationId: correlationId,
        ),
        'weak-password' => ValidationFailure(
          message: 'Mật khẩu quá yếu (tối thiểu 8 ký tự).',
          correlationId: correlationId,
        ),
        'requires-recent-login' => AuthenticationFailure(
          message:
              'Vì lý do bảo mật, vui lòng đăng xuất và đăng nhập lại trước khi thực hiện thao tác này.',
          correlationId: correlationId,
        ),
        'operation-not-allowed' => AuthenticationFailure(
          message:
              'Phương thức đăng nhập này chưa được kích hoạt trong Firebase Authentication.',
          correlationId: correlationId,
        ),
        'popup-closed-by-user' ||
        'web-context-canceled' ||
        'canceled' => AuthenticationFailure(
          message: 'Bạn đã hủy cửa sổ đăng nhập Google.',
          correlationId: correlationId,
        ),
        'network-request-failed' => NetworkFailure(
          correlationId: correlationId,
          retryable: true,
        ),
        'too-many-requests' => AuthenticationFailure(
          message:
              'Quá nhiều lần thử thất bại. Vui lòng đợi ít phút rồi thử lại.',
          correlationId: correlationId,
          retryable: true,
        ),
        'quota-exceeded' => QuotaExceededFailure(
          correlationId: correlationId,
          retryable: true,
        ),
        _ =>
          (error.message != null &&
                  error.message!.contains('CONFIGURATION_NOT_FOUND'))
              ? AuthenticationFailure(
                  message:
                      'Dự án Cloud life-os-vn-2026 cần bật nút "Get started" 1 lần tại Firebase Console (Authentication → Sign-in method → Bật Email/Password & Google).',
                  correlationId: correlationId,
                )
              : AuthenticationFailure(
                  message: 'Xác thực không thành công. Vui lòng thử lại.',
                  correlationId: correlationId,
                ),
      };
    }

    if (error is FirebaseException) {
      return switch (error.code) {
        'permission-denied' || 'unauthenticated' => PermissionDeniedFailure(
          correlationId: correlationId,
        ),
        'not-found' => NotFoundFailure(correlationId: correlationId),
        'already-exists' || 'aborted' => ConflictFailure(
          message: 'Dữ liệu vừa được cập nhật ở phiên khác. Vui lòng thử lại.',
          correlationId: correlationId,
        ),
        'unavailable' => NetworkFailure(
          correlationId: correlationId,
          retryable: true,
        ),
        'deadline-exceeded' => TimeoutFailure(
          correlationId: correlationId,
          retryable: true,
        ),
        'resource-exhausted' => QuotaExceededFailure(
          correlationId: correlationId,
          retryable: true,
        ),
        'data-loss' => CorruptionFailure(
          correlationId: correlationId,
          retryable: false,
        ),
        'unimplemented' => UnsupportedFailure(
          correlationId: correlationId,
          retryable: false,
        ),
        'invalid-argument' => ValidationFailure(
          message: 'Dữ liệu gửi lên không hợp lệ.',
          correlationId: correlationId,
        ),
        _ => UnexpectedFailure(correlationId: correlationId),
      };
    }

    if (error is PlatformException) {
      final normalizedCode = error.code.toUpperCase().replaceAll('-', '_');
      return switch (normalizedCode) {
        'PERMISSION_DENIED' || 'UNAUTHENTICATED' => PermissionDeniedFailure(
          correlationId: correlationId,
        ),
        'UNAVAILABLE' || 'NETWORK_ERROR' || 'OFFLINE' => NetworkFailure(
          correlationId: correlationId,
          retryable: true,
        ),
        'TIMEOUT' || 'DEADLINE_EXCEEDED' => TimeoutFailure(
          correlationId: correlationId,
          retryable: true,
        ),
        'QUOTA_EXCEEDED' || 'RESOURCE_EXHAUSTED' => QuotaExceededFailure(
          correlationId: correlationId,
          retryable: true,
        ),
        'STORAGE_FULL' => QuotaExceededFailure(
          message:
              'Bộ nhớ thiết bị đã đầy. Vui lòng giải phóng dung lượng rồi thử lại.',
          code: 'STORAGE_FULL',
          correlationId: correlationId,
          retryable: false,
        ),
        'CORRUPTED' ||
        'DATA_LOSS' ||
        'DATA_CORRUPTION' => CorruptionFailure(correlationId: correlationId),
        'UNIMPLEMENTED' || 'UNSUPPORTED' || 'UNSUPPORTED_PLATFORM' =>
          UnsupportedFailure(correlationId: correlationId),
        _ => UnexpectedFailure(
          code: error.code.isNotEmpty ? error.code : 'PLATFORM_ERROR',
          correlationId: correlationId,
        ),
      };
    }

    if (error is FileSystemException) {
      final osCode = error.osError?.errorCode;
      final lowerMsg = '${error.message} ${error.osError?.message ?? ''}'
          .toLowerCase();
      if (osCode == 28 ||
          osCode == 112 ||
          lowerMsg.contains('no space') ||
          lowerMsg.contains('disk full') ||
          lowerMsg.contains('not enough space')) {
        return QuotaExceededFailure(
          message:
              'Bộ nhớ thiết bị đã đầy. Vui lòng giải phóng dung lượng rồi thử lại.',
          code: 'STORAGE_FULL',
          correlationId: correlationId,
          retryable: false,
        );
      }
      if (osCode == 1 || osCode == 13) {
        return PermissionDeniedFailure(correlationId: correlationId);
      }
      if (osCode == 2) {
        return NotFoundFailure(correlationId: correlationId);
      }
      return UnexpectedFailure(correlationId: correlationId);
    }

    if (error is SocketException ||
        error is HttpException ||
        error is HandshakeException) {
      return NetworkFailure(correlationId: correlationId, retryable: true);
    }

    return UnexpectedFailure(correlationId: correlationId);
  }
}
