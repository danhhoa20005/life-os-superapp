/// Pure-Dart PII, secret, and internal-exception redactor for Automation logs,
/// rule validation messages, and user-facing audit summaries.
abstract final class AutomationPrivacyRedactor {
  static final RegExp _emailRegex = RegExp(
    r'[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}',
    caseSensitive: false,
  );
  static final RegExp _phoneRegex = RegExp(
    r'(?<!\d)(?:\+?84|0)(?:3|5|7|8|9)(?:[\s.\-]*\d){8}(?!\d)',
  );
  static final RegExp _bearerRegex = RegExp(
    r'\bBearer\s+[A-Za-z0-9._\-]{6,}',
    caseSensitive: false,
  );
  static final RegExp _secretKvRegex = RegExp(
    r'\b(otp|pin|passcode|password|mat_khau|token|secret|api_?key|authorization)\b(\s*[:=]\s*)([^\s,;]{2,})',
    caseSensitive: false,
  );
  static final RegExp _pemHeaderRegex = RegExp(
    r'-----BEGIN [A-Z0-9 ]+-----[\s\S]*?(?:-----END [A-Z0-9 ]+-----|$)',
    caseSensitive: false,
  );
  static final RegExp _famCodeRegex = RegExp(
    r'\bFAM[-_\s]?[A-Z0-9]{4,12}\b',
    caseSensitive: false,
  );
  static final RegExp _bhytRegex = RegExp(
    r'\b[A-Z]{2}\d{13}\b',
    caseSensitive: false,
  );
  static final RegExp _cardOrAccountRegex = RegExp(
    r'(?<!\d)(?:\d{4}[\s\-]){3}\d{4}(?!\d)|(?<!\d)\d{9,19}(?!\d)(?!\s*(?:đ|d|₫|vnd|vnđ|đồng|dong|k|tr|triệu|trieu)\b)',
    caseSensitive: false,
  );
  static final RegExp _rawStackOrExceptionPrefix = RegExp(
    r'(?:FirebaseException|PlatformException|SocketException|TimeoutException|StateError|FormatException|Exception|Error)\s*[:(][^\n]*',
    caseSensitive: false,
  );

  static String redact(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    var out = trimmed;
    out = out.replaceAll(_pemHeaderRegex, '[ẨN_KHÓA_BÍ_MẬT]');
    out = out.replaceAll(_bearerRegex, 'Bearer [ẨN_TOKEN]');
    out = out.replaceAllMapped(
      _secretKvRegex,
      (m) => '${m.group(1)}${m.group(2)}[ẨN_BÍ_MẬT]',
    );
    out = out.replaceAll(_emailRegex, '[ẨN_EMAIL]');
    out = out.replaceAll(_famCodeRegex, 'FAM-••••');
    out = out.replaceAll(_bhytRegex, '[ẨN_BHYT]');
    out = out.replaceAll(_phoneRegex, '[ẨN_SĐT]');
    out = out.replaceAllMapped(_cardOrAccountRegex, (m) {
      final rawMatch = m.group(0) ?? '';
      final digitsOnly = rawMatch.replaceAll(RegExp(r'[^0-9]'), '');
      if (digitsOnly.length >= 4) {
        return '•••• ${digitsOnly.substring(digitsOnly.length - 4)}';
      }
      return '••••';
    });
    return out;
  }

  static String redactErrorSummary(
    String rawError, {
    String fallbackVi =
        'Không thể xử lý quy tắc tự động hóa do lỗi dữ liệu hoặc quyền truy cập.',
  }) {
    final clean = rawError.trim();
    if (clean.isEmpty) return fallbackVi;
    if (_rawStackOrExceptionPrefix.hasMatch(clean) ||
        clean.contains('#0 ') ||
        clean.contains('package:')) {
      return fallbackVi;
    }
    final redacted = redact(clean);
    if (redacted.length > 180) {
      return '${redacted.substring(0, 177).trim()}...';
    }
    return redacted;
  }
}
