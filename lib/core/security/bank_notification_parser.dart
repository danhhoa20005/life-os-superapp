import 'dart:convert';
import 'package:crypto/crypto.dart';
import '../utils/vnd_amount.dart';

/// Pure Dart security redactor and Vietnamese Bank Notification Parser.
/// Zero Flutter/Firebase imports so Domain and Tests can invoke directly.
abstract final class OtpRedactor {
  static const Map<String, String> _diacriticFoldMap = <String, String>{
    'à': 'a',
    'á': 'a',
    'ả': 'a',
    'ã': 'a',
    'ạ': 'a',
    'ă': 'a',
    'ằ': 'a',
    'ắ': 'a',
    'ẳ': 'a',
    'ẵ': 'a',
    'ặ': 'a',
    'â': 'a',
    'ầ': 'a',
    'ấ': 'a',
    'ẩ': 'a',
    'ẫ': 'a',
    'ậ': 'a',
    'đ': 'd',
    'è': 'e',
    'é': 'e',
    'ẻ': 'e',
    'ẽ': 'e',
    'ẹ': 'e',
    'ê': 'e',
    'ề': 'e',
    'ế': 'e',
    'ể': 'e',
    'ễ': 'e',
    'ệ': 'e',
    'ì': 'i',
    'í': 'i',
    'ỉ': 'i',
    'ĩ': 'i',
    'ị': 'i',
    'ò': 'o',
    'ó': 'o',
    'ỏ': 'o',
    'õ': 'o',
    'ọ': 'o',
    'ô': 'o',
    'ồ': 'o',
    'ố': 'o',
    'ổ': 'o',
    'ỗ': 'o',
    'ộ': 'o',
    'ơ': 'o',
    'ờ': 'o',
    'ớ': 'o',
    'ở': 'o',
    'ỡ': 'o',
    'ợ': 'o',
    'ù': 'u',
    'ú': 'u',
    'ủ': 'u',
    'ũ': 'u',
    'ụ': 'u',
    'ư': 'u',
    'ừ': 'u',
    'ứ': 'u',
    'ử': 'u',
    'ữ': 'u',
    'ự': 'u',
    'ỳ': 'y',
    'ý': 'y',
    'ỷ': 'y',
    'ỹ': 'y',
    'ỵ': 'y',
  };

  static const Map<String, Map<String, String>> _vnNfcCompose =
      <String, Map<String, String>>{
        'a': {
          '\u0300': 'à',
          '\u0301': 'á',
          '\u0309': 'ả',
          '\u0303': 'ã',
          '\u0323': 'ạ',
          '\u0306': 'ă',
          '\u0302': 'â',
        },
        'A': {
          '\u0300': 'À',
          '\u0301': 'Á',
          '\u0309': 'Ả',
          '\u0303': 'Ã',
          '\u0323': 'Ạ',
          '\u0306': 'Ă',
          '\u0302': 'Â',
        },
        'ă': {
          '\u0300': 'ằ',
          '\u0301': 'ắ',
          '\u0309': 'ẳ',
          '\u0303': 'ẵ',
          '\u0323': 'ặ',
        },
        'Ă': {
          '\u0300': 'Ằ',
          '\u0301': 'Ắ',
          '\u0309': 'Ẳ',
          '\u0303': 'Ẵ',
          '\u0323': 'Ặ',
        },
        'â': {
          '\u0300': 'ầ',
          '\u0301': 'ấ',
          '\u0309': 'ẩ',
          '\u0303': 'ẫ',
          '\u0323': 'ậ',
        },
        'Â': {
          '\u0300': 'Ầ',
          '\u0301': 'Ấ',
          '\u0309': 'Ẩ',
          '\u0303': 'Ẫ',
          '\u0323': 'Ậ',
        },
        'e': {
          '\u0300': 'è',
          '\u0301': 'é',
          '\u0309': 'ẻ',
          '\u0303': 'ẽ',
          '\u0323': 'ẹ',
          '\u0302': 'ê',
        },
        'E': {
          '\u0300': 'È',
          '\u0301': 'É',
          '\u0309': 'Ẻ',
          '\u0303': 'Ẽ',
          '\u0323': 'Ẹ',
          '\u0302': 'Ê',
        },
        'ê': {
          '\u0300': 'ề',
          '\u0301': 'ế',
          '\u0309': 'ể',
          '\u0303': 'ễ',
          '\u0323': 'ệ',
        },
        'Ê': {
          '\u0300': 'Ề',
          '\u0301': 'Ế',
          '\u0309': 'Ể',
          '\u0303': 'Ễ',
          '\u0323': 'Ệ',
        },
        'i': {
          '\u0300': 'ì',
          '\u0301': 'í',
          '\u0309': 'ỉ',
          '\u0303': 'ĩ',
          '\u0323': 'ị',
        },
        'I': {
          '\u0300': 'Ì',
          '\u0301': 'Í',
          '\u0309': 'Ỉ',
          '\u0303': 'Ĩ',
          '\u0323': 'Ị',
        },
        'o': {
          '\u0300': 'ò',
          '\u0301': 'ó',
          '\u0309': 'ỏ',
          '\u0303': 'õ',
          '\u0323': 'ọ',
          '\u0302': 'ô',
          '\u031B': 'ơ',
        },
        'O': {
          '\u0300': 'Ò',
          '\u0301': 'Ó',
          '\u0309': 'Ỏ',
          '\u0303': 'Õ',
          '\u0323': 'Ọ',
          '\u0302': 'Ô',
          '\u031B': 'Ơ',
        },
        'ô': {
          '\u0300': 'ồ',
          '\u0301': 'ố',
          '\u0309': 'ổ',
          '\u0303': 'ỗ',
          '\u0323': 'ộ',
        },
        'Ô': {
          '\u0300': 'Ồ',
          '\u0301': 'Ố',
          '\u0309': 'Ổ',
          '\u0303': 'Ỗ',
          '\u0323': 'Ộ',
        },
        'ơ': {
          '\u0300': 'ờ',
          '\u0301': 'ớ',
          '\u0309': 'ở',
          '\u0303': 'ỡ',
          '\u0323': 'ợ',
        },
        'Ơ': {
          '\u0300': 'Ờ',
          '\u0301': 'Ớ',
          '\u0309': 'Ở',
          '\u0303': 'Ỡ',
          '\u0323': 'Ợ',
        },
        'u': {
          '\u0300': 'ù',
          '\u0301': 'ú',
          '\u0309': 'ủ',
          '\u0303': 'ũ',
          '\u0323': 'ụ',
          '\u031B': 'ư',
        },
        'U': {
          '\u0300': 'Ù',
          '\u0301': 'Ú',
          '\u0309': 'Ủ',
          '\u0303': 'Ũ',
          '\u0323': 'Ụ',
          '\u031B': 'Ư',
        },
        'ư': {
          '\u0300': 'ừ',
          '\u0301': 'ứ',
          '\u0309': 'ử',
          '\u0303': 'ữ',
          '\u0323': 'ự',
        },
        'Ư': {
          '\u0300': 'Ừ',
          '\u0301': 'Ứ',
          '\u0309': 'Ử',
          '\u0303': 'Ữ',
          '\u0323': 'Ự',
        },
        'y': {
          '\u0300': 'ỳ',
          '\u0301': 'ý',
          '\u0309': 'ỷ',
          '\u0303': 'ỹ',
          '\u0323': 'ỵ',
        },
        'Y': {
          '\u0300': 'Ỳ',
          '\u0301': 'Ý',
          '\u0309': 'Ỷ',
          '\u0303': 'Ỹ',
          '\u0323': 'Ỵ',
        },
      };

  static final RegExp _zeroWidthChars = RegExp(r'[\u200B-\u200D\uFEFF\u00AD]');
  static final RegExp _nbspSpaces = RegExp(r'[\u00A0\u2007\u2009\u202F]');
  static final RegExp _combiningMarks = RegExp(
    r'[\u0300-\u036f\u1ab0-\u1aff\u1dc0-\u1dff]',
  );

  /// Normalizes NFD Vietnamese Unicode into canonical NFC Vietnamese and cleans invisible spacing.
  static String normalizeUnicode(String text) {
    if (text.isEmpty) return '';
    final clean = text
        .replaceAll(_zeroWidthChars, '')
        .replaceAll(_nbspSpaces, ' ');
    final out = StringBuffer();
    String? pending;
    for (var i = 0; i < clean.length; i++) {
      final ch = clean[i];
      if (pending != null) {
        final composed = _vnNfcCompose[pending]?[ch];
        if (composed != null) {
          pending = composed;
          continue;
        }
        // Handle non-canonical order where tone appeared before vowel modifier (e.g. o + acute + circumflex)
        if (ch == '\u0302' || ch == '\u0306' || ch == '\u031B') {
          final decomposed = _decomposeToneThenCompose(pending, ch);
          if (decomposed != null) {
            pending = decomposed;
            continue;
          }
        }
        out.write(pending);
        pending = null;
      }
      if (_vnNfcCompose.containsKey(ch)) {
        pending = ch;
      } else {
        out.write(ch);
      }
    }
    if (pending != null) {
      out.write(pending);
    }
    return out.toString();
  }

  static String? _decomposeToneThenCompose(
    String tonedChar,
    String modifierMark,
  ) {
    const reverseMap = <String, (String base, String tone)>{
      'à': ('a', '\u0300'),
      'á': ('a', '\u0301'),
      'ả': ('a', '\u0309'),
      'ã': ('a', '\u0303'),
      'ạ': ('a', '\u0323'),
      'À': ('A', '\u0300'),
      'Á': ('A', '\u0301'),
      'Ả': ('A', '\u0309'),
      'Ã': ('A', '\u0303'),
      'Ạ': ('A', '\u0323'),
      'è': ('e', '\u0300'),
      'é': ('e', '\u0301'),
      'ẻ': ('e', '\u0309'),
      'ẽ': ('e', '\u0303'),
      'ẹ': ('e', '\u0323'),
      'È': ('E', '\u0300'),
      'É': ('E', '\u0301'),
      'Ẻ': ('E', '\u0309'),
      'Ẽ': ('E', '\u0303'),
      'Ẹ': ('E', '\u0323'),
      'ò': ('o', '\u0300'),
      'ó': ('o', '\u0301'),
      'ỏ': ('o', '\u0309'),
      'õ': ('o', '\u0303'),
      'ọ': ('o', '\u0323'),
      'Ò': ('O', '\u0300'),
      'Ó': ('O', '\u0301'),
      'Ỏ': ('O', '\u0309'),
      'Õ': ('O', '\u0303'),
      'Ọ': ('O', '\u0323'),
      'ù': ('u', '\u0300'),
      'ú': ('u', '\u0301'),
      'ủ': ('u', '\u0309'),
      'ũ': ('u', '\u0303'),
      'ụ': ('u', '\u0323'),
      'Ù': ('U', '\u0300'),
      'Ú': ('U', '\u0301'),
      'Ủ': ('U', '\u0309'),
      'Ũ': ('U', '\u0303'),
      'Ụ': ('U', '\u0323'),
    };
    final parts = reverseMap[tonedChar];
    if (parts == null) return null;
    final withMod = _vnNfcCompose[parts.$1]?[modifierMark];
    if (withMod == null) return null;
    return _vnNfcCompose[withMod]?[parts.$2];
  }

  /// Folds NFC/NFD Vietnamese text to lowercase ASCII with collapsed whitespace.
  static String foldVietnamese(String text) {
    if (text.isEmpty) return '';
    final nfc = normalizeUnicode(text).toLowerCase();
    final stripped = nfc.replaceAll(_combiningMarks, '');
    final sb = StringBuffer();
    for (var i = 0; i < stripped.length; i++) {
      final ch = stripped[i];
      sb.write(_diacriticFoldMap[ch] ?? ch);
    }
    return sb.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static final List<RegExp> _otpFoldedPatterns = [
    RegExp(
      r'\b(otp|smart\s*otp|digital\s*otp|s-otp|m-otp|e-?otp|soft\s*otp|3ds|cvv|cvc|passcode)\b',
    ),
    RegExp(
      r'\bma\s*(xac\s*thuc|xac\s*nhan|bao\s*mat|kich\s*hoat|giao\s*dich|pin|otp)\b',
    ),
    RegExp(
      r'\b(verification|security|auth|authentication|activation|one[- ]?time)\s*(code|pin|password|passcode)\b',
    ),
    RegExp(
      r'\b(khong\s*chia\s*se\s*ma|tuyet\s*doi\s*khong\s*chia\s*se|khong\s*cung\s*cap\s*ma|pin\s*code|mat\s*khau)\b',
    ),
  ];

  static final RegExp _bearerTokenRegex = RegExp(
    r'Bearer\s+[A-Za-z0-9._~+/=-]+',
    caseSensitive: false,
  );

  static final RegExp _secretKvRegex = RegExp(
    r'''\b(api[-_]?token|sepay[-_]?api[-_]?token|sepay[-_]?token|api[-_]?key|access[-_]?token|refresh[-_]?token|auth[-_]?token|client[-_]?secret|authorization|token|secret|password|mat\s*khau|passcode)\b(\s*[:=]\s*["']?)([^\s"',;}\])]+)''',
    caseSensitive: false,
  );

  static final RegExp _cardPanRegex = RegExp(
    r'(?<!\d)(?:\d[ -]*?){13,19}(?!\d)(?!\s*(?:đ|d|₫|vnd|vnđ|đồng|dong|k|tr|triệu|trieu|nghìn|nghin|ngàn|ngan)\b)',
    caseSensitive: false,
  );

  static final RegExp _cuedAccountRegex = RegExp(
    r'\b(TK|STK|S[oố]\s*TK|T[aà]i\s*kho[aả]n|accountNumber|account|acct)((?:\s+[A-Z]{2,8})?\s*[:=\s]+)([0-9*xX•●\-]{6,24})(?!\s*(?:VND|VNĐ|đ|₫|d|đồng|dong)\b)',
    caseSensitive: false,
  );

  static final RegExp _standaloneAccountRegex = RegExp(
    r'(?<![A-Za-z0-9_])(?:\d{8,19})(?![A-Za-z0-9_])(?!\s*(?:đ|d|₫|vnd|vnđ|đồng|dong|k|tr|triệu|trieu|nghìn|nghin|ngàn|ngan)\b)',
    caseSensitive: false,
  );

  static final RegExp _emailRegex = RegExp(
    r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}',
  );

  static final RegExp _vnPhoneRegex = RegExp(
    r'(?<!\d)(?:\+?84|0)(?:[\s.\-]?\d){8,10}(?!\d)',
  );

  static bool containsOtpOrSecret(String text) {
    if (text.isEmpty) return false;
    final folded = foldVietnamese(text);
    for (final pattern in _otpFoldedPatterns) {
      if (pattern.hasMatch(folded)) return true;
    }
    return false;
  }

  static String maskAccountNumber(String account) {
    final trailingDigits = RegExp(
      r'(\d{2,4})$',
    ).firstMatch(account.replaceAll(RegExp(r'[^0-9*xX•●]'), ''));
    if (RegExp(r'[*xX•●]').hasMatch(account) && trailingDigits != null) {
      return '••••${trailingDigits.group(1)}';
    }
    final digits = account.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length < 4) return '••••';
    return '••••${digits.substring(digits.length - 4)}';
  }

  static String redact(String text) {
    if (text.isEmpty) return '';
    var out = normalizeUnicode(text);
    out = out.replaceAll(_bearerTokenRegex, 'Bearer [REDACTED]');
    out = out.replaceAllMapped(
      _secretKvRegex,
      (m) => '${m.group(1)}${m.group(2)}[REDACTED]',
    );
    out = out.replaceAll(_cardPanRegex, '[REDACTED_CARD]');
    out = out.replaceAllMapped(_cuedAccountRegex, (m) {
      final token = m.group(3) ?? '';
      return '${m.group(1)}${m.group(2)}${maskAccountNumber(token)}';
    });
    if (containsOtpOrSecret(out)) {
      out = out.replaceAll(RegExp(r'\b\d{4,8}\b'), '[REDACTED_OTP]');
    }
    return out;
  }

  /// Strict bank-summary/diagnostics redactor: additionally masks standalone 8–19 digit
  /// non-currency account/ID sequences, email addresses, and phone numbers.
  static String redactBankSummary(String text) {
    if (text.isEmpty) return '';
    var out = redact(text);
    out = out.replaceAll(_emailRegex, '[REDACTED_EMAIL]');
    out = out.replaceAll(_vnPhoneRegex, '[REDACTED_PHONE]');
    out = out.replaceAllMapped(
      _standaloneAccountRegex,
      (m) => maskAccountNumber(m.group(0) ?? ''),
    );
    return out;
  }

  static String maskLicensePlate(String plate) {
    final clean = plate.trim();
    if (clean.length <= 4) return '***';
    final dashIdx = clean.indexOf('-');
    if (dashIdx > 0 && clean.length > dashIdx + 3) {
      return '${clean.substring(0, dashIdx + 1)}***${clean.substring(clean.length - 2)}';
    }
    return '${clean.substring(0, 2)}***${clean.substring(clean.length - 2)}';
  }
}

final class SupportedVnBank {
  final String packageName;
  final String bankCode;
  final String displayName;
  final bool supportsCredit;
  final bool supportsDebit;
  final bool supportsVerifiedBalance;

  const SupportedVnBank({
    required this.packageName,
    required this.bankCode,
    required this.displayName,
    required this.supportsCredit,
    required this.supportsDebit,
    required this.supportsVerifiedBalance,
  });
}

/// Native LifeOS Vietnamese Bank & E-Wallet Notification Capability Matrix (supported banking/e-wallet apps, zero SMS).
const List<SupportedVnBank> kSupportedVnBanks = [
  SupportedVnBank(
    packageName: 'com.VCB',
    bankCode: 'VCB',
    displayName: 'Vietcombank',
    supportsCredit: true,
    supportsDebit: true,
    supportsVerifiedBalance: true,
  ),
  SupportedVnBank(
    packageName: 'com.techcombank.bb.app',
    bankCode: 'TCB',
    displayName: 'Techcombank',
    supportsCredit: true,
    supportsDebit: true,
    supportsVerifiedBalance: true,
  ),
  SupportedVnBank(
    packageName: 'com.mbmobile',
    bankCode: 'MB',
    displayName: 'MB Bank',
    supportsCredit: true,
    supportsDebit: true,
    supportsVerifiedBalance: true,
  ),
  SupportedVnBank(
    packageName: 'mobile.acb.com.vn',
    bankCode: 'ACB',
    displayName: 'ACB One',
    supportsCredit: true,
    supportsDebit: true,
    supportsVerifiedBalance: true,
  ),
  SupportedVnBank(
    packageName: 'com.vietinbank.ipay',
    bankCode: 'CTG',
    displayName: 'VietinBank iPay',
    supportsCredit: true,
    supportsDebit: true,
    supportsVerifiedBalance: true,
  ),
  SupportedVnBank(
    packageName: 'com.tpb.mb.gprsandroid',
    bankCode: 'TPB',
    displayName: 'TPBank Mobile',
    supportsCredit: true,
    supportsDebit: true,
    supportsVerifiedBalance: true,
  ),
  SupportedVnBank(
    packageName: 'com.vnpay.bidv',
    bankCode: 'BIDV',
    displayName: 'BIDV SmartBanking',
    supportsCredit: true,
    supportsDebit: true,
    supportsVerifiedBalance: true,
  ),
  SupportedVnBank(
    packageName: 'com.vnpay.vpbankonline',
    bankCode: 'VPB',
    displayName: 'VPBank NEO',
    supportsCredit: true,
    supportsDebit: true,
    supportsVerifiedBalance: true,
  ),
  SupportedVnBank(
    packageName: 'com.sacombank.ewallet',
    bankCode: 'STB',
    displayName: 'Sacombank Pay',
    supportsCredit: true,
    supportsDebit: true,
    supportsVerifiedBalance: true,
  ),
  SupportedVnBank(
    packageName: 'com.vn.vib.mobileapp',
    bankCode: 'VIB',
    displayName: 'MyVIB',
    supportsCredit: true,
    supportsDebit: true,
    supportsVerifiedBalance: true,
  ),
  SupportedVnBank(
    packageName: 'vn.shb.mbanking',
    bankCode: 'SHB',
    displayName: 'SHB Mobile',
    supportsCredit: true,
    supportsDebit: true,
    supportsVerifiedBalance: true,
  ),
  SupportedVnBank(
    packageName: 'vn.com.msb.smartbanking',
    bankCode: 'MSB',
    displayName: 'MSB mBank',
    supportsCredit: true,
    supportsDebit: true,
    supportsVerifiedBalance: true,
  ),
  SupportedVnBank(
    packageName: 'com.vnpay.hdbank',
    bankCode: 'HDB',
    displayName: 'HDBank',
    supportsCredit: true,
    supportsDebit: true,
    supportsVerifiedBalance: true,
  ),
  SupportedVnBank(
    packageName: 'vn.com.ocb.awe',
    bankCode: 'OCB',
    displayName: 'OCB OMNI',
    supportsCredit: true,
    supportsDebit: true,
    supportsVerifiedBalance: true,
  ),
  SupportedVnBank(
    packageName: 'com.vnpay.eximbank',
    bankCode: 'EIB',
    displayName: 'Eximbank EDigi',
    supportsCredit: true,
    supportsDebit: true,
    supportsVerifiedBalance: true,
  ),
  SupportedVnBank(
    packageName: 'vn.com.lpb.lienviet24h',
    bankCode: 'LPB',
    displayName: 'LPBank LienViet24h',
    supportsCredit: true,
    supportsDebit: true,
    supportsVerifiedBalance: true,
  ),
  SupportedVnBank(
    packageName: 'vn.com.seabank.mb1',
    bankCode: 'SEAB',
    displayName: 'SeABank',
    supportsCredit: true,
    supportsDebit: true,
    supportsVerifiedBalance: true,
  ),
  SupportedVnBank(
    packageName: 'xyz.be.cake',
    bankCode: 'CAKE',
    displayName: 'Cake by VPBank',
    supportsCredit: true,
    supportsDebit: true,
    supportsVerifiedBalance: true,
  ),
  SupportedVnBank(
    packageName: 'io.lifestyle.timo',
    bankCode: 'TIMO',
    displayName: 'Timo Digital Bank',
    supportsCredit: true,
    supportsDebit: true,
    supportsVerifiedBalance: true,
  ),
  SupportedVnBank(
    packageName: 'com.mservice.momotransfer',
    bankCode: 'MOMO',
    displayName: 'Ví MoMo',
    supportsCredit: true,
    supportsDebit: true,
    supportsVerifiedBalance: true,
  ),
  SupportedVnBank(
    packageName: 'vn.com.vng.zalopay',
    bankCode: 'ZALOPAY',
    displayName: 'ZaloPay',
    supportsCredit: true,
    supportsDebit: true,
    supportsVerifiedBalance: true,
  ),
];

/// Verified secondary Android package aliases mapped to canonical bank codes.
const Map<String, String> kSupportedVnBankPackageAliases = <String, String>{
  'vn.com.techcombank.bb.app': 'TCB',
  'com.vnpay.shb': 'SHB',
  'vn.com.eximbank.edigi': 'EIB',
  'com.lpbank.lienviet24h': 'LPB',
};

/// SMS and personal messaging packages strictly blocked from notification ingestion
/// to comply with Google Play SMS / Call Log Data Policy.
const Set<String> kBlockedSmsAndMessagingPackages = <String>{
  'com.google.android.apps.messaging',
  'com.android.mms',
  'com.android.messaging',
  'com.samsung.android.messaging',
  'com.miui.mms',
  'com.coloros.mcs',
  'com.facebook.orca',
  'com.zing.zalo',
  'com.whatsapp',
  'org.telegram.messenger',
  'com.viber.voip',
  'jp.naver.line.android',
  'com.discord',
  'com.slack',
};

final class ParsedBankSignal {
  final int amountMinor;
  final String direction; // 'debit' | 'credit'
  final String bankCode;
  final String merchant;
  final String categorySuggestion;
  final bool isVehicleMaintenanceHint;
  final double confidence;
  final String sourceEventKey;
  final String crossSourceFingerprint;
  final DateTime occurredAt;

  /// Observed post-transaction account balance parsed from `SD:` / `Số dư:` (`> 0` only).
  final int? observedBalanceMinor;

  /// Last 2–4 digits of the bank account parsed from `TK 1029***88` / `STK ***8686` for multi-wallet routing.
  final String? accountTail;

  /// Extracted LifeOS QR / Group Split payment reference code (e.g. `LO482910`, `SPLIT...`) for instant auto-reconciliation!
  final String? matchedPaymentCode;

  /// Extracted bank transfer trace/reference code (e.g. `FT2512...`, `REF...`) when available.
  final String? referenceCode;

  /// On-device provenance status: ONLY `'provisional'` or `'needsReview'` (NEVER `'verified'`).
  final String verificationStatus;

  const ParsedBankSignal({
    required this.amountMinor,
    required this.direction,
    required this.bankCode,
    required this.merchant,
    required this.categorySuggestion,
    required this.isVehicleMaintenanceHint,
    required this.confidence,
    required this.sourceEventKey,
    required this.crossSourceFingerprint,
    required this.occurredAt,
    this.observedBalanceMinor,
    this.accountTail,
    this.matchedPaymentCode,
    this.referenceCode,
    this.verificationStatus = 'provisional',
  });

  bool get needsReview => verificationStatus == 'needsReview';
}

enum BankSignalDropReason { otpOrSecret, nonFinancial, invalidAmount }

final class BankSignalParseOutcome {
  final ParsedBankSignal? signal;
  final BankSignalDropReason? dropReason;

  const BankSignalParseOutcome._({this.signal, this.dropReason});
  const BankSignalParseOutcome.accepted(ParsedBankSignal signal)
    : this._(signal: signal);
  const BankSignalParseOutcome.dropped(BankSignalDropReason reason)
    : this._(dropReason: reason);
}

abstract final class BankNotificationParser {
  static bool isBlockedSmsOrMessagingPackage(String packageName) {
    final clean = packageName.trim().toLowerCase();
    if (clean.isEmpty) return true;
    if (kBlockedSmsAndMessagingPackages.contains(clean)) return true;
    if (clean.endsWith('.mms') ||
        clean.endsWith('.sms') ||
        clean.endsWith('.messaging')) {
      return true;
    }
    return false;
  }

  static SupportedVnBank? resolveSupportedBank(String packageName) {
    final clean = packageName.trim().toLowerCase();
    if (clean.isEmpty) return null;
    for (final bank in kSupportedVnBanks) {
      if (bank.packageName.toLowerCase() == clean) {
        return bank;
      }
    }
    final aliasCode = kSupportedVnBankPackageAliases[clean];
    if (aliasCode != null) {
      for (final bank in kSupportedVnBanks) {
        if (bank.bankCode == aliasCode) {
          return bank;
        }
      }
    }
    return null;
  }

  static bool isAllowlistedBankPackage(String packageName) {
    if (isBlockedSmsOrMessagingPackage(packageName)) return false;
    return resolveSupportedBank(packageName) != null;
  }

  static List<String> sanitizeAllowedBankPackages(Iterable<String> packages) {
    return packages
        .map((e) => e.trim())
        .where(
          (pkg) =>
              pkg.isNotEmpty &&
              !isBlockedSmsOrMessagingPackage(pkg) &&
              isAllowlistedBankPackage(pkg),
        )
        .toSet()
        .toList(growable: false);
  }

  static String normalizeUnicode(String text) =>
      OtpRedactor.normalizeUnicode(text);

  static String foldVietnamese(String text) => OtpRedactor.foldVietnamese(text);

  static final RegExp _vehicleRegex = RegExp(
    r'\b(thay\s*nhot|thay\s*dau|bao\s*duong\s*xe|head\s*honda|yamaha\s*town|sua\s*xe|lop\s*xe|ac\s*quy|gara)\b',
  );

  static final RegExp _loginOrSecurityAlertRegex = RegExp(
    r'\b(canh\s*bao\s*(?:dang\s*nhap|bao\s*mat|lua\s*dao|giao\s*dich\s*la)|phat\s*hien\s*dang\s*nhap|dang\s*nhap\s*(?:thanh\s*cong|tu\s*thiet\s*bi|tren\s*thiet\s*bi|bat\s*thuong|trai\s*phep)|thiet\s*bi\s*(?:la|moi)\s*(?:dang\s*nhap|lien\s*ket)|thay\s*doi\s*(?:mat\s*khau|sinh\s*trac|han\s*muc|thiet\s*bi)|doi\s*mat\s*khau|kich\s*hoat\s*(?:smart\s*otp|ung\s*dung|the)|khoa\s*the\s*(?:khan\s*cap|tam\s*thoi)|new\s*device\s*login|security\s*alert|unauthorized\s*login)\b',
  );

  static final RegExp _failedOrCancelledRegex = RegExp(
    r'\b(giao\s*dich\s*(?:that\s*bai|khong\s*thanh\s*cong|bi\s*huy|da\s*huy|bi\s*tu\s*choi|bi\s*loi|het\s*han|cho\s*duyet|tam\s*giu)|chuyen\s*(?:tien|khoan)\s*(?:that\s*bai|khong\s*thanh\s*cong|bi\s*huy|da\s*huy|bi\s*tu\s*choi)|thanh\s*toan\s*(?:that\s*bai|khong\s*thanh\s*cong|bi\s*huy|da\s*huy|bi\s*tu\s*choi)|khong\s*thanh\s*cong|that\s*bai|bi\s*tu\s*choi|khong\s*du\s*so\s*du|so\s*du\s*khong\s*du|vuot\s*han\s*muc|chua\s*duoc\s*thuc\s*hien|yeu\s*cau\s*xac\s*nhan\s*giao\s*dich|transaction\s*failed|payment\s*failed|transfer\s*failed|declined|unsuccessful|insufficient\s*(?:funds|balance))\b',
  );

  static final RegExp _outsideContentFailureRegex = RegExp(
    r'\b(da\s*bi\s*huy|da\s*huy|het\s*han|cho\s*duyet|tam\s*khoa|cancelled|canceled|expired)\b',
  );

  static final RegExp _promoRegex = RegExp(
    r'\b(khuyen\s*mai|uu\s*dai|vay\s*(?:nhanh|tieu\s*dung|tin\s*chap|von)|mo\s*the|mo\s*tai\s*khoan|mo\s*so\s*tiet\s*kiem|gioi\s*thieu\s*ban\s*be|moi\s*ban|tang\s*(?:ngay|voucher|qua|diem|tien)|nhan\s*(?:ngay|qua)|voucher|hoan\s*tien\s*(?:len\s*den|den|toi\s*da)|toi\s*da|len\s*den|co\s*hoi\s*(?:nhan|trung)|trung\s*thuong|quay\s*thuong|giam\s*gia|flash\s*sale|san\s*deal|tich\s*diem|lai\s*suat|giai\s*ngan|qua\s*tang\s*hap\s*dan|cashback\s*(?:up\s*to|len\s*den))\b',
  );

  static final RegExp _balanceRegex = RegExp(
    r'(?!\bsd\s*tk\s+[0-9*x•])(?:\bsdck|\bsdtk|\bsd|\bso\s*du(?:\s*(?:kha\s*dung|hien\s*tai|cuoi(?:\s*ky)?|sau\s*gd|vi(?:\s*zalopay|\s*momo)?|tk|tai\s*khoan))?|\bbal(?:ance)?)\s*[:=]?\s*[+]?\s*(\d{1,3}(?:[.,]\d{3})+(?:[.,]00)?|\d{4,15}|\d{1,3}(?=\s*(?:vnd|đ|₫|d|dong)\b))(?:\s*(?:vnd|đ|₫|d|dong))?',
  );

  static final RegExp _limitSpanRegex = RegExp(
    r'\b(?:han\s*muc(?:\s*(?:con\s*lai|chi\s*tieu|the|giao\s*dich))?|available\s*limit)\s*[:=]?\s*\d{1,3}(?:[.,]\d{3})*(?:[.,]00)?(?:\s*(?:vnd|đ|₫|d|dong))?',
  );

  static String computeCrossSourceFingerprint({
    required String ownerId,
    required String direction,
    required int amountMinor,
    required DateTime occurredAt,
    String? referenceCode,
  }) {
    final bucket15m = occurredAt.millisecondsSinceEpoch ~/ (15 * 60 * 1000);
    // If distinct official reference code exists (Scenario T06), two same-amount payments stay distinct;
    // when reference code is absent across notification vs bank feed, match by 15m bucket!
    final refSegment =
        (referenceCode != null && referenceCode.trim().isNotEmpty)
        ? referenceCode.trim().toUpperCase()
        : 'BUCKET_$bucket15m';
    final raw = '$ownerId|$direction|$amountMinor|$refSegment';
    return sha256.convert(utf8.encode(raw)).toString().substring(0, 32);
  }

  static String computeSoftWindowFingerprint({
    required String ownerId,
    required String direction,
    required int amountMinor,
    required DateTime occurredAt,
  }) {
    final bucket15m = occurredAt.millisecondsSinceEpoch ~/ (15 * 60 * 1000);
    final raw = '$ownerId|$direction|$amountMinor|SOFT_$bucket15m';
    return sha256.convert(utf8.encode(raw)).toString().substring(0, 32);
  }

  /// Returns overlapping adjacent 15-minute bucket fingerprints `[prev, current, next]`
  /// so events straddling `:00`, `:15`, `:30`, or `:45` clock boundaries still match reliably.
  static List<String> computeOverlappingSoftWindowFingerprints({
    required String ownerId,
    required String direction,
    required int amountMinor,
    required DateTime occurredAt,
  }) {
    const window = Duration(minutes: 15);
    return <String>{
      computeSoftWindowFingerprint(
        ownerId: ownerId,
        direction: direction,
        amountMinor: amountMinor,
        occurredAt: occurredAt.subtract(window),
      ),
      computeSoftWindowFingerprint(
        ownerId: ownerId,
        direction: direction,
        amountMinor: amountMinor,
        occurredAt: occurredAt,
      ),
      computeSoftWindowFingerprint(
        ownerId: ownerId,
        direction: direction,
        amountMinor: amountMinor,
        occurredAt: occurredAt.add(window),
      ),
    }.toList(growable: false);
  }

  static String computeSourceEventKey(String source, String uniqueHint) {
    return sha256
        .convert(utf8.encode('$source:$uniqueHint'))
        .toString()
        .substring(0, 36);
  }

  /// Generates a deterministic native LifeOS / VietQR transfer reference code (e.g. `LIFEOS SPLIT8A1F20`).
  static String buildLifeOsPaymentCode({
    required String scopePrefix,
    required String seed,
  }) {
    final cleanPrefix = scopePrefix
        .replaceAll(RegExp(r'[^A-Za-z0-9]'), '')
        .toUpperCase();
    final digest = sha256
        .convert(utf8.encode('$cleanPrefix:$seed'))
        .toString()
        .toUpperCase();
    return 'LIFEOS $cleanPrefix${digest.substring(0, 6)}';
  }

  /// Backward-compatible alias generating native LifeOS payment codes.
  static String buildSePayTransferCode({
    required String scopePrefix,
    required String seed,
  }) => buildLifeOsPaymentCode(scopePrefix: scopePrefix, seed: seed);

  static ({String category, bool isVehicleMaintenance}) inferCategory(
    String text,
    String direction,
  ) {
    final folded = foldVietnamese(text);
    final isVeh = _vehicleRegex.hasMatch(folded);
    if (direction == 'credit') {
      if (RegExp(r'\b(luong|salary|thuong)\b').hasMatch(folded)) {
        return (category: 'Lương & Thu nhập', isVehicleMaintenance: false);
      }
      if (RegExp(r'\b(hoan\s*tien|hoan\s*tra|refund)\b').hasMatch(folded)) {
        return (category: 'Hoàn tiền', isVehicleMaintenance: false);
      }
      return (category: 'Thu nhập khác', isVehicleMaintenance: false);
    }

    if (RegExp(
      r'\b(phi\s*thuong\s*nien|phi\s*sms|phi\s*duy\s*tri|phi\s*chuyen\s*(?:khoan|tien)|phi\s*quan\s*ly\s*tai\s*khoan|phi\s*dich\s*vu|phi\s*rut\s*tien|phi\s*gd|thu\s*phi)\b',
    ).hasMatch(folded)) {
      return (category: 'Phí ngân hàng', isVehicleMaintenance: false);
    }
    if (isVeh ||
        RegExp(
          r'\b(xang|petrolimex|pvoil|grab|xanh\s*sm|gui\s*xe|epass|vetc)\b',
        ).hasMatch(folded)) {
      return (category: 'Xe cộ & Di chuyển', isVehicleMaintenance: isVeh);
    }
    if (RegExp(
      r'\b(quan|com|pho|bun|cafe|coffee|highlands|phuc\s*long|kfc|pizza|an|uong)\b',
    ).hasMatch(folded)) {
      return (category: 'Ăn uống', isVehicleMaintenance: false);
    }
    if (RegExp(
      r'\b(viec\s*nha|don\s*nha|don\s*dep|giat\s*ui|btaskee|giup\s*viec|nuoc\s*rua\s*chen|bot\s*giat)\b',
    ).hasMatch(folded)) {
      return (category: 'Việc nhà & Gia dụng', isVehicleMaintenance: false);
    }
    if (RegExp(
      r'\b(thue\s*nha|tien\s*tro|phi\s*chung\s*cu|phi\s*quan\s*ly\s*chung\s*cu)\b',
    ).hasMatch(folded)) {
      return (category: 'Nhà cửa & Thuê nhà', isVehicleMaintenance: false);
    }
    if (RegExp(
      r'\b(evn|dien|nuoc|sawaco|viettel|vnpt|fpt|internet|wifi|tien\s*nha)\b',
    ).hasMatch(folded)) {
      return (category: 'Điện/Nước/Internet', isVehicleMaintenance: false);
    }
    if (RegExp(
      r'\b(benh\s*vien|phong\s*kham|nha\s*thuoc|pharmacity|long\s*chau|hoc\s*phi)\b',
    ).hasMatch(folded)) {
      return (category: 'Sức khỏe & Giáo dục', isVehicleMaintenance: false);
    }
    if (RegExp(
      r'\b(netflix|spotify|youtube|icloud|google\s*one)\b',
    ).hasMatch(folded)) {
      return (category: 'Giải trí & Đăng ký', isVehicleMaintenance: false);
    }
    if (RegExp(
      r'\b(sieu\s*thi|coopmart|winmart|aeon|bach\s*hoa\s*xanh|shopee|lazada|mua\s*sam)\b',
    ).hasMatch(folded)) {
      return (category: 'Chợ & Mua sắm', isVehicleMaintenance: false);
    }
    if (RegExp(
      r'\b(tra\s*gop|khoan\s*vay|fe\s*credit|home\s*credit|tra\s*no)\b',
    ).hasMatch(folded)) {
      return (category: 'Trả nợ & Cho vay', isVehicleMaintenance: false);
    }
    return (category: 'Chi tiêu khác', isVehicleMaintenance: false);
  }

  /// Safely interprets SePay IPN `accumulated` field (Scenario T15: accumulated=0 NEVER means 0 VND!).
  static int? safeObservedBalanceFromIpn({
    required int? accumulated,
    required bool bankSupportsBalance,
  }) {
    if (!bankSupportsBalance || accumulated == null || accumulated <= 0) {
      return null;
    }
    return accumulated;
  }

  static int? _parseVndToken(String raw) {
    final cleaned = normalizeUnicode(raw)
        .replaceFirst(RegExp(r'\s*(?:đồng|dong)\s*$', caseSensitive: false), '')
        .trim();
    return VndAmount.tryParseInput(cleaned);
  }

  static BankSignalParseOutcome parseAndroidNotification({
    required String ownerId,
    required String packageName,
    required String title,
    required String body,
    DateTime? postedAt,
    String? notificationId,
    bool enforcePackageAllowlist = true,
  }) {
    if (isBlockedSmsOrMessagingPackage(packageName)) {
      return const BankSignalParseOutcome.dropped(
        BankSignalDropReason.nonFinancial,
      );
    }

    final bankMeta = resolveSupportedBank(packageName);
    if (enforcePackageAllowlist && bankMeta == null) {
      return const BankSignalParseOutcome.dropped(
        BankSignalDropReason.nonFinancial,
      );
    }

    final combined = normalizeUnicode('$title $body').trim();
    if (combined.isEmpty) {
      return const BankSignalParseOutcome.dropped(
        BankSignalDropReason.nonFinancial,
      );
    }
    if (OtpRedactor.containsOtpOrSecret(combined)) {
      return const BankSignalParseOutcome.dropped(
        BankSignalDropReason.otpOrSecret,
      );
    }

    final folded = foldVietnamese(combined);

    // Block login / device / security / limit alerts before parsing any numbers
    if (_loginOrSecurityAlertRegex.hasMatch(folded)) {
      return const BankSignalParseOutcome.dropped(
        BankSignalDropReason.nonFinancial,
      );
    }

    // Separate optional `ND:`/`Nội dung:` segment so failure statuses outside content are reliably blocked
    final contentCueInFolded = RegExp(
      r'\b(?:nd|noi\s*dung|mo\s*ta|dien\s*giai)[:\s]',
    ).firstMatch(folded);
    final outsideContentFolded = contentCueInFolded != null
        ? folded.substring(0, contentCueInFolded.start)
        : folded;

    if (_failedOrCancelledRegex.hasMatch(folded) ||
        _outsideContentFailureRegex.hasMatch(outsideContentFolded)) {
      return const BankSignalParseOutcome.dropped(
        BankSignalDropReason.nonFinancial,
      );
    }

    // Extract observed post-transaction balance (`SD:` / `Số dư:` / `SDCK:`) FIRST
    // and strip balance/limit spans before searching for the transaction amount.
    int? observedBalanceMinor;
    var txSearchFolded = folded;
    final balMatches = _balanceRegex.allMatches(folded).toList();
    if (balMatches.isNotEmpty) {
      final lastBal = balMatches.last;
      final parsedBal = _parseVndToken(lastBal.group(1) ?? '');
      if (parsedBal != null && parsedBal > 0) {
        observedBalanceMinor = parsedBal;
      }
      // Strip all balance spans from txSearchFolded so SD is never confused with transaction amount
      final sb = StringBuffer();
      var cursor = 0;
      for (final m in balMatches) {
        sb.write(txSearchFolded.substring(cursor, m.start));
        sb.write(' ');
        cursor = m.end;
      }
      sb.write(txSearchFolded.substring(cursor));
      txSearchFolded = sb.toString();
    }
    txSearchFolded = txSearchFolded.replaceAll(_limitSpanRegex, ' ');

    // Filter promotional / referral marketing notifications unless they carry a positive post-tx balance (`SD: > 0`).
    final hasPositiveBalanceCue =
        observedBalanceMinor != null && observedBalanceMinor > 0;
    if (_promoRegex.hasMatch(folded) && !hasPositiveBalanceCue) {
      return const BankSignalParseOutcome.dropped(
        BankSignalDropReason.nonFinancial,
      );
    }

    // Also strip masked/full account tokens (`TK 0071000886868` / `STK 1029***88`) before amount extraction
    final txSearchNoAccount = txSearchFolded.replaceAll(
      RegExp(
        r'\b(?:so\s*tk|stk|tk|tai\s*khoan)(?:\s+[a-z]{2,8})?[:\s]+[0-9*xX•●\-]{4,24}',
      ),
      ' ',
    );

    // Search for explicit signed transaction amount (safe left boundary avoids dates `27-11-2026` & phones `1900-545413`)
    final signedCandidates = RegExp(
      r'(?<![a-z0-9])([+-])\s*(\d{1,3}(?:[.,]\d{3})+(?:[.,]00)?|\d{4,15})(?:\s*(?:vnd|đ|₫|d|dong))?(?![a-z0-9])|(?<![a-z0-9])([+-])\s*(\d{1,3})\s*(?:vnd|đ|₫|dong)(?![a-z0-9])',
    ).allMatches(txSearchNoAccount).toList();

    String? direction;
    int? amountMinor;
    var hasExplicitSign = false;
    var hasStrongVerb = false;

    if (signedCandidates.isNotEmpty) {
      final firstSigned = signedCandidates.first;
      final sign = firstSigned.group(1) ?? firstSigned.group(3);
      final rawDigits = firstSigned.group(2) ?? firstSigned.group(4) ?? '';
      direction = sign == '-' ? 'debit' : 'credit';
      amountMinor = _parseVndToken(rawDigits);
      hasExplicitSign = true;
    } else {
      final verbMatch = RegExp(
        r'\b(thanh\s*toan(?:\s*(?:thanh\s*cong|hoa\s*don|qua|bang\s*the))?|da\s*thanh\s*toan|chi\s*tieu|da\s*chi|bi\s*tru|tru(?:\s*(?:tien|phi))?|thu\s*phi(?:\s+[a-z0-9]{1,12}){0,3}|giam|rut\s*tien(?:\s*thanh\s*cong)?|chuyen\s*(?:tien|khoan)(?:\s*(?:thanh\s*cong|di|toi|den))?|ghi\s*no|mua\s*hang|vua\s*nhan(?:\s*duoc)?|da\s*nhan(?:\s*duoc)?|nhan\s*(?:duoc|tien(?:\s*thanh\s*cong)?|chuyen\s*khoan)?|cong(?:\s*tien)?|chuyen\s*vao|ghi\s*co|tang(?:\s*them)?|nap\s*(?:tien|vao)(?:\s*thanh\s*cong)?|hoan\s*tien(?:\s*thanh\s*cong)?|hoan\s*tra)\b(?:\s+(?:bang\s*the|qua\s*vi|so\s*tien|tu|vao|tai|cho|[a-z][a-z0-9*•\-]{0,15}|[*•]{1,8}[0-9]{0,6})){0,4}\s*[:=]?\s*(\d{1,3}(?:[.,]\d{3})+(?:[.,]00)?|\d{3,15})\s*(vnd|đ|₫|d|dong)\b',
      ).firstMatch(txSearchNoAccount);
      if (verbMatch != null) {
        final verb = verbMatch.group(1) ?? '';
        final isCredit = RegExp(
          r'^(?:vua\s*nhan|da\s*nhan|nhan|cong|chuyen\s*vao|ghi\s*co|tang|nap|hoan\s*tien|hoan\s*tra)',
        ).hasMatch(verb);
        direction = isCredit ? 'credit' : 'debit';
        amountMinor = _parseVndToken(verbMatch.group(2) ?? '');
        hasStrongVerb = true;
      }
    }

    if (direction == null) {
      return const BankSignalParseOutcome.dropped(
        BankSignalDropReason.nonFinancial,
      );
    }
    if (amountMinor == null || amountMinor <= 0) {
      return const BankSignalParseOutcome.dropped(
        BankSignalDropReason.invalidAmount,
      );
    }

    final occurred = (postedAt ?? DateTime.now()).toUtc();

    // Extract merchant / description from NFC combined text and redact PII / full account numbers
    var merchant = combined;
    final contentMatch = RegExp(
      r'\b(?:ND|N[oộ]i\s*dung|M[oô]\s*t[aả]|Di[eễ]n\s*gi[aả]i|t[aạ]i|tai)[:\s]+([^.;|\n]{3,120})',
      caseSensitive: false,
    ).firstMatch(combined);
    if (contentMatch != null) {
      merchant = contentMatch.group(1)!.trim();
    }
    merchant = merchant
        .replaceFirst(
          RegExp(
            r'\s*[|.;]?\s*\b(?:SDCK|SDTK|SD|S[oố]\s*d[uư](?:\s*(?:kh[aả]\s*d[uụ]ng|hi[eệ]n\s*t[aạ]i|cu[oố]i|sau\s*GD|v[ií]))?|Bal(?:ance)?)[:\s].*$',
            caseSensitive: false,
          ),
          '',
        )
        .replaceAll('|', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    merchant = OtpRedactor.redactBankSummary(merchant);
    if (merchant.length > 72) {
      merchant = merchant.substring(0, 72).trim();
    }

    // Extract referenceCode (requires at least one digit so Vietnamese names like `Ref NGUYEN` don't match)
    final refMatch = RegExp(
      r'\b(FT[A-Z0-9_]*\d[A-Z0-9_]{2,22}|(?:REF|MA\s*GD|TRACE)[:\s#]*([A-Z0-9_-]*\d[A-Z0-9_-]{3,22}))\b',
      caseSensitive: false,
    ).firstMatch(combined);
    final refCode = refMatch?.group(2) ?? refMatch?.group(1);

    // Extract account tail (last 2–4 digits) across space, `:`, `|`, and common VN bank prefixes
    String? accountTail;
    final accMatch = RegExp(
      r'\b(?:S[oố]\s*TK|STK|TK|T[aà]i\s*kho[aả]n)(?:\s+[A-Z]{2,8})?[:\s]+([0-9*xX•●.\-]{3,24}(?:\s+[0-9*xX•●.\-]{2,8})?)',
      caseSensitive: false,
    ).firstMatch(combined);
    if (accMatch != null) {
      final token = accMatch.group(1)!.trim();
      final afterToken = combined.substring(accMatch.end).trimLeft();
      final followedByCurrency = RegExp(
        r'^(?:VND|VNĐ|đồng|dong|đ|₫|d)\b',
        caseSensitive: false,
      ).hasMatch(afterToken);
      final looksLikeVndAmount = RegExp(
        r'^\d{1,3}(?:[.,]\d{3})+$',
      ).hasMatch(token);
      final hasMaskOrManyDigits =
          RegExp(r'[*xX•●]').hasMatch(token) ||
          token.replaceAll(RegExp(r'[^0-9]'), '').length >= 4;
      if (!followedByCurrency && !looksLikeVndAmount && hasMaskOrManyDigits) {
        final compactDigits = token.replaceAll(RegExp(r'[^0-9*xX•●]'), '');
        final trailingDigits = RegExp(r'(\d{2,4})$').firstMatch(compactDigits);
        accountTail = trailingDigits?.group(1);
      }
    }

    // Extract native LifeOS QR / Group Split payment code (`LO482910`, `LIFEOS SPLIT8A1F20`, etc.)
    String? matchedPaymentCode;
    final lifeOsSplitMatch = RegExp(
      r'\bLIFEOS\s+([A-Z0-9]{6,18})\b',
      caseSensitive: false,
    ).firstMatch(combined);
    if (lifeOsSplitMatch != null) {
      matchedPaymentCode = 'LIFEOS ${lifeOsSplitMatch.group(1)!.toUpperCase()}';
    } else {
      final shortOrderMatch = RegExp(
        r'\b(LO[2-9A-HJ-NP-Z]{5,10})\b',
        caseSensitive: false,
      ).firstMatch(combined);
      if (shortOrderMatch != null) {
        matchedPaymentCode = shortOrderMatch.group(1)!.toUpperCase();
      }
    }

    final inferred = inferCategory(combined, direction);
    final uniqueHint = notificationId != null && notificationId.isNotEmpty
        ? '$packageName:$notificationId'
        : '$packageName:${occurred.toIso8601String()}:$direction:$amountMinor:$merchant';

    // On-device parser NEVER emits 'verified'; missing bank metadata or weak signal evidence -> 'needsReview'.
    final verificationStatus =
        (bankMeta == null || (!hasExplicitSign && !hasStrongVerb))
        ? 'needsReview'
        : 'provisional';

    return BankSignalParseOutcome.accepted(
      ParsedBankSignal(
        amountMinor: amountMinor,
        direction: direction,
        bankCode: bankMeta?.bankCode ?? 'BANK',
        merchant: merchant.isEmpty ? 'Giao dịch ngân hàng' : merchant,
        categorySuggestion: inferred.category,
        isVehicleMaintenanceHint: inferred.isVehicleMaintenance,
        confidence: bankMeta != null && hasExplicitSign
            ? 0.92
            : (bankMeta != null ? 0.78 : 0.55),
        sourceEventKey: computeSourceEventKey(
          'android_notification',
          uniqueHint,
        ),
        crossSourceFingerprint: computeCrossSourceFingerprint(
          ownerId: ownerId,
          direction: direction,
          amountMinor: amountMinor,
          occurredAt: occurred,
          referenceCode: refCode ?? matchedPaymentCode,
        ),
        occurredAt: occurred,
        observedBalanceMinor: observedBalanceMinor,
        accountTail: accountTail,
        matchedPaymentCode: matchedPaymentCode,
        referenceCode: refCode,
        verificationStatus: verificationStatus,
      ),
    );
  }
}
