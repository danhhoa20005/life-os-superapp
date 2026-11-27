import 'package:equatable/equatable.dart';
import '../error/failure.dart';

/// Immutable Value Object representing exact Vietnamese Dong (VND) minor units (1 VND = 1 integer).
/// Never uses floating-point arithmetic for ledger accounting.
final class VndAmount extends Equatable {
  static const int maxAllowedMinor = 1000000000000000; // 1 quadrillion VND
  static const int jsSafeMaxInt =
      9007199254740991; // 2^53 - 1 (JS safe integer)
  static const int effectiveMaxMinor = maxAllowedMinor < jsSafeMaxInt
      ? maxAllowedMinor
      : jsSafeMaxInt;

  static final RegExp _trailingCurrencyRegex = RegExp(
    r'(?:\s*(?:vnđ|vnd|đồng|dong|₫|đ)|(?<=[\d\s])d)\s*$',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _billionCompoundRegex = RegExp(
    r'^(\d+)(?:[.,](\d+))?\s*(?:tỷ|ty|tỉ|ti)(?:\s*(?:(\d+)\s*(?:triệu|trieu|tr)?|(rưỡi|ruoi)))?$',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _millionCompoundRegex = RegExp(
    r'^(\d+)(?:[.,](\d+))?\s*(?:tr|triệu|trieu|củ|cu)(?:\s*(?:(\d+)\s*(nghìn|nghin|ngàn|ngan|k)?|(rưỡi|ruoi)))?$',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _thousandCompoundRegex = RegExp(
    r'^(\d+)(?:[.,](\d+))?\s*(?:k|nghìn|nghin|ngàn|ngan)(?:\s*(\d+))?$',
    caseSensitive: false,
    unicode: true,
  );

  final int minor;

  const VndAmount._(this.minor);

  factory VndAmount.fromMinor(int value) {
    if (value < 0 || value > effectiveMaxMinor) {
      throw const ValidationFailure(message: 'Số tiền VND không hợp lệ.');
    }
    return VndAmount._(value);
  }

  factory VndAmount.positiveFromMinor(
    int value, {
    String fieldLabel = 'Số tiền',
  }) {
    if (value <= 0 || value > effectiveMaxMinor) {
      throw ValidationFailure(message: '$fieldLabel phải lớn hơn 0 ₫.');
    }
    return VndAmount._(value);
  }

  static bool isValidPositiveMinor(int value) =>
      value > 0 && value <= effectiveMaxMinor;

  static bool isValidSignedMinor(int value) =>
      value >= -effectiveMaxMinor && value <= effectiveMaxMinor;

  /// Legacy notification/UI parser preserved for 100% backward compatibility
  /// (strips leading +/- signs for bank notification extraction).
  static int? tryParseInput(String raw) {
    var cleaned = raw
        .trim()
        .replaceFirst(
          RegExp(r'^(GD:|PS:|So tien:?)\s*', caseSensitive: false),
          '',
        )
        .replaceFirst(
          RegExp(r'\s*(VND|VNĐ|₫|đ|d)\s*$', caseSensitive: false),
          '',
        )
        .trim();

    cleaned = cleaned.replaceFirst(RegExp(r'^[+-]\s*'), '');

    if (RegExp(r'^\d{1,3}(,\d{3})+\.00$').hasMatch(cleaned)) {
      cleaned = cleaned.substring(0, cleaned.length - 3).replaceAll(',', '');
    } else if (RegExp(r'^\d{1,3}(\.\d{3})+,00$').hasMatch(cleaned)) {
      cleaned = cleaned.substring(0, cleaned.length - 3).replaceAll('.', '');
    } else if (RegExp(r'^\d+[.,]00$').hasMatch(cleaned)) {
      cleaned = cleaned.substring(0, cleaned.length - 3);
    } else if (RegExp(r'^\d{1,3}(\.\d{3})+$').hasMatch(cleaned)) {
      cleaned = cleaned.replaceAll('.', '');
    } else if (RegExp(r'^\d{1,3}(,\d{3})+$').hasMatch(cleaned)) {
      cleaned = cleaned.replaceAll(',', '');
    } else if (!RegExp(r'^\d+$').hasMatch(cleaned)) {
      return null;
    }

    final parsed = int.tryParse(cleaned);
    if (parsed == null || parsed <= 0 || parsed > maxAllowedMinor) {
      return null;
    }
    return parsed;
  }

  /// Strict positive VND boundary parser (`M03.01`):
  /// - Rejects negatives (`-50000`, `âm 50k`), `0`, `NaN`, `Infinity`, malformed text,
  ///   sub-VND fractional truncation (e.g. `1.5`, `1.2345k`), and values exceeding
  ///   [effectiveMaxMinor] (`min(maxAllowedMinor, jsSafeMaxInt)`).
  /// - Supports Vietnamese & English grouping (`1.200.000`, `1,200,000`, `500.000 đ`)
  ///   and shorthands (`1,2 triệu`, `1.5tr`, `500k`, `45 nghìn`, `45 ngàn`, `2 tỷ`)
  ///   using exact `BigInt` integer decimal scaling (zero IEEE-754 float arithmetic).
  static int? tryParsePositiveAmount(String raw) {
    return _parseBoundaryAmount(raw, allowNegative: false, allowZero: false);
  }

  /// Signed VND delta parser (`M03.01`):
  /// Accepts negative, zero, and positive deltas within `[-effectiveMaxMinor, effectiveMaxMinor]`
  /// using exact `BigInt` integer scaling (never routes through `double`).
  static int? tryParseSignedDelta(String raw) {
    return _parseBoundaryAmount(raw, allowNegative: true, allowZero: true);
  }

  /// Largest-remainder deterministic integer VND split (`M03.01` / `M03.07`):
  /// Guarantees `result.fold(0, +) == totalMinor` down to 1 VND with zero rounding drift.
  static List<int> splitDeterministic(
    int totalMinor,
    int parts, {
    int remainderStartIndex = 0,
  }) {
    if (parts <= 0) {
      throw const ValidationFailure(message: 'Số phần chia phải lớn hơn 0.');
    }
    if (totalMinor < 0 || totalMinor > effectiveMaxMinor) {
      throw const ValidationFailure(
        message: 'Tổng số tiền chia nằm ngoài phạm vi VND cho phép.',
      );
    }
    if (remainderStartIndex < 0 || remainderStartIndex >= parts) {
      throw const ValidationFailure(
        message: 'Chỉ số ưu tiên nhận phần dư không hợp lệ.',
      );
    }

    final base = totalMinor ~/ parts;
    final remainder = totalMinor % parts;
    return List<int>.unmodifiable(
      List<int>.generate(parts, (index) {
        final shiftedIndex = (index - remainderStartIndex + parts) % parts;
        return base + (shiftedIndex < remainder ? 1 : 0);
      }),
    );
  }

  /// Hamilton largest-remainder weighted deterministic integer VND split using `BigInt`.
  /// Guarantees `result.fold(0, +) == totalMinor` with tie-breaking by ascending index.
  static List<int> splitWeightedDeterministic(
    int totalMinor,
    List<int> weights,
  ) {
    if (weights.isEmpty) {
      throw const ValidationFailure(
        message: 'Danh sách trọng số chia tiền không được rỗng.',
      );
    }
    if (totalMinor < 0 || totalMinor > effectiveMaxMinor) {
      throw const ValidationFailure(
        message: 'Tổng số tiền chia nằm ngoài phạm vi VND cho phép.',
      );
    }
    var totalWeight = BigInt.zero;
    for (final w in weights) {
      if (w < 0) {
        throw const ValidationFailure(
          message: 'Trọng số chia tiền không được âm.',
        );
      }
      totalWeight += BigInt.from(w);
    }
    if (totalWeight <= BigInt.zero) {
      throw const ValidationFailure(
        message: 'Tổng trọng số chia tiền phải lớn hơn 0.',
      );
    }
    if (totalMinor == 0) {
      return List<int>.unmodifiable(List<int>.filled(weights.length, 0));
    }

    final totalBig = BigInt.from(totalMinor);
    final floors = List<int>.filled(weights.length, 0);
    final remainders = <({int index, BigInt rem})>[];
    var floorSum = 0;

    for (var i = 0; i < weights.length; i++) {
      final numerator = totalBig * BigInt.from(weights[i]);
      final q = (numerator ~/ totalWeight).toInt();
      floors[i] = q;
      floorSum += q;
      remainders.add((index: i, rem: numerator % totalWeight));
    }

    final leftover = totalMinor - floorSum;
    remainders.sort((a, b) {
      final cmp = b.rem.compareTo(a.rem);
      return cmp != 0 ? cmp : a.index.compareTo(b.index);
    });
    for (var i = 0; i < leftover; i++) {
      floors[remainders[i].index] += 1;
    }
    return List<int>.unmodifiable(floors);
  }

  static int? _parseBoundaryAmount(
    String raw, {
    required bool allowNegative,
    required bool allowZero,
  }) {
    var s = raw
        .replaceAll('\u00A0', ' ')
        .trim()
        .replaceAll(RegExp(r'\s+'), ' ');
    if (s.isEmpty) return null;
    if (s.contains('(') || s.contains(')')) return null;

    var isNegative = false;
    final negWordMatch = RegExp(
      r'^(?:âm|am)\b',
      caseSensitive: false,
      unicode: true,
    ).firstMatch(s);
    if (s.startsWith('-') || s.startsWith('\u2212')) {
      isNegative = true;
      s = s.substring(1).trimLeft();
    } else if (negWordMatch != null) {
      isNegative = true;
      s = s.substring(negWordMatch.end).trimLeft();
    } else if (s.startsWith('+')) {
      s = s.substring(1).trimLeft();
    }

    if (s.isEmpty) return null;
    if (s.startsWith('-') ||
        s.startsWith('\u2212') ||
        s.startsWith('+') ||
        RegExp(
          r'^(?:âm|am)\b',
          caseSensitive: false,
          unicode: true,
        ).hasMatch(s)) {
      return null;
    }
    if (isNegative && !allowNegative) {
      return null;
    }

    // Strip trailing currency unit once at boundary.
    s = s.replaceFirst(_trailingCurrencyRegex, '').trim();
    if (s.isEmpty) return null;
    if (s.startsWith('-') || s.startsWith('\u2212') || s.startsWith('+')) {
      return null;
    }

    final mag = _parseUnsignedMagnitudeBigInt(s);
    if (mag == null) return null;

    if (mag == BigInt.zero) {
      return allowZero ? 0 : null;
    }

    final maxBig = BigInt.from(effectiveMaxMinor);
    if (mag > maxBig) {
      return null;
    }
    final intVal = mag.toInt();
    return isNegative ? -intVal : intVal;
  }

  static BigInt? _parseUnsignedMagnitudeBigInt(String s) {
    // 1. Plain integer digits (e.g. "1200000", "0", "50000").
    if (RegExp(r'^\d+$').hasMatch(s)) {
      return BigInt.tryParse(s);
    }

    // 2. Vietnamese dot-grouped thousands (e.g. "1.200.000", "500.000").
    if (RegExp(r'^[1-9]\d{0,2}(\.\d{3})+$').hasMatch(s)) {
      return BigInt.tryParse(s.replaceAll('.', ''));
    }

    // 3. English comma-grouped thousands (e.g. "1,200,000", "500,000").
    if (RegExp(r'^[1-9]\d{0,2}(,\d{3})+$').hasMatch(s)) {
      return BigInt.tryParse(s.replaceAll(',', ''));
    }

    // 4. Space-grouped thousands (e.g. "1 200 000").
    if (RegExp(r'^[1-9]\d{0,2}( \d{3})+$').hasMatch(s)) {
      return BigInt.tryParse(s.replaceAll(' ', ''));
    }

    // 5. Grouped thousands with explicit zero fraction ("1.200.000,00" or "1,200,000.00").
    // Limit fraction to 1-2 zeros so mixed thousands like "1,200.000" are rejected.
    final viGroupedDec = RegExp(
      r'^([1-9]\d{0,2}(?:\.\d{3})+),(0{1,2})$',
    ).firstMatch(s);
    if (viGroupedDec != null) {
      return BigInt.tryParse(viGroupedDec.group(1)!.replaceAll('.', ''));
    }

    final enGroupedDec = RegExp(
      r'^([1-9]\d{0,2}(?:,\d{3})+)\.(0{1,2})$',
    ).firstMatch(s);
    if (enGroupedDec != null) {
      return BigInt.tryParse(enGroupedDec.group(1)!.replaceAll(',', ''));
    }

    // 6. Plain integer with .00/.0 or ,00/,0 decimal ("50000.00", "0.00") — reject non-zero sub-VND fraction.
    final plainDec = RegExp(r'^(\d+)[.,](0{1,2})$').firstMatch(s);
    if (plainDec != null) {
      return BigInt.tryParse(plainDec.group(1)!);
    }

    // 7. Half-unit Vietnamese phrases ("nửa triệu", "nửa tỷ").
    if (RegExp(
      r'^(?:nửa|nua)\s+(?:triệu|trieu|củ|cu)$',
      caseSensitive: false,
      unicode: true,
    ).hasMatch(s)) {
      return BigInt.from(500000);
    }
    if (RegExp(
      r'^(?:nửa|nua)\s+(?:tỷ|ty|tỉ|ti)$',
      caseSensitive: false,
      unicode: true,
    ).hasMatch(s)) {
      return BigInt.from(500000000);
    }

    // 8. Billion units ("2 tỷ", "1,2 tỷ", "1 tỷ 200 triệu", "1 tỷ rưỡi", "1ty2").
    final bMatch = _billionCompoundRegex.firstMatch(s);
    if (bMatch != null) {
      final wholeStr = bMatch.group(1)!;
      final fracStr = bMatch.group(2);
      final tailDigits = bMatch.group(3);
      final half = bMatch.group(4);
      if (fracStr != null && (tailDigits != null || half != null)) {
        return null;
      }
      if (fracStr != null) {
        return _scaleDecimalUnitBigInt(
          wholeDigits: wholeStr,
          fracDigits: fracStr,
          scalePower: 9,
        );
      }
      final whole = BigInt.tryParse(wholeStr);
      if (whole == null) return null;
      var total = whole * BigInt.from(1000000000);
      if (half != null) {
        return total + BigInt.from(500000000);
      }
      if (tailDigits != null) {
        final hasExplicitMil = RegExp(
          r'(?:triệu|trieu|\btr\b)',
          caseSensitive: false,
          unicode: true,
        ).hasMatch(s);
        if (hasExplicitMil) {
          if (tailDigits.length > 3) return null;
          total += BigInt.parse(tailDigits) * BigInt.from(1000000);
          return total;
        }
        return _scaleDecimalUnitBigInt(
          wholeDigits: wholeStr,
          fracDigits: tailDigits,
          scalePower: 9,
        );
      }
      return total;
    }

    // 9. Million units ("1,2 triệu", "1.5tr", "1tr2", "1 triệu 200 nghìn", "1 triệu rưỡi").
    final mMatch = _millionCompoundRegex.firstMatch(s);
    if (mMatch != null) {
      final wholeStr = mMatch.group(1)!;
      final fracStr = mMatch.group(2);
      final tailDigits = mMatch.group(3);
      final tailUnit = mMatch.group(4);
      final half = mMatch.group(5);
      if (fracStr != null && (tailDigits != null || half != null)) {
        return null;
      }
      if (fracStr != null) {
        return _scaleDecimalUnitBigInt(
          wholeDigits: wholeStr,
          fracDigits: fracStr,
          scalePower: 6,
        );
      }
      final whole = BigInt.tryParse(wholeStr);
      if (whole == null) return null;
      var total = whole * BigInt.from(1000000);
      if (half != null) {
        return total + BigInt.from(500000);
      }
      if (tailDigits != null) {
        if (tailUnit != null && tailUnit.isNotEmpty) {
          if (tailDigits.length > 3) return null;
          total += BigInt.parse(tailDigits) * BigInt.from(1000);
          return total;
        }
        return _scaleDecimalUnitBigInt(
          wholeDigits: wholeStr,
          fracDigits: tailDigits,
          scalePower: 6,
        );
      }
      return total;
    }

    // 10. Thousand units ("500k", "45 nghìn", "45 ngàn", "35.5k", "35k5").
    final kMatch = _thousandCompoundRegex.firstMatch(s);
    if (kMatch != null) {
      final wholeStr = kMatch.group(1)!;
      final fracStr = kMatch.group(2);
      final tailDigits = kMatch.group(3);
      if (fracStr != null && tailDigits != null) {
        return null;
      }
      final effectiveFrac = fracStr ?? tailDigits;
      return _scaleDecimalUnitBigInt(
        wholeDigits: wholeStr,
        fracDigits: effectiveFrac,
        scalePower: 3,
      );
    }

    return null;
  }

  static BigInt? _scaleDecimalUnitBigInt({
    required String wholeDigits,
    required String? fracDigits,
    required int scalePower,
  }) {
    final whole = BigInt.tryParse(wholeDigits);
    if (whole == null) return null;
    final scaleFactor = BigInt.from(10).pow(scalePower);
    if (fracDigits == null || fracDigits.isEmpty) {
      return whole * scaleFactor;
    }
    final trimmedFrac = fracDigits.replaceFirst(RegExp(r'0+$'), '');
    if (trimmedFrac.length > scalePower) {
      // Refuse silent sub-VND truncation!
      return null;
    }
    final fracValue = trimmedFrac.isEmpty
        ? BigInt.zero
        : BigInt.parse(trimmedFrac.padRight(scalePower, '0'));
    return whole * scaleFactor + fracValue;
  }

  static String format(int amountMinor, {bool showPlus = false}) {
    final isNegative = amountMinor < 0;
    final absStr = amountMinor.abs().toString();
    final buffer = StringBuffer();
    for (var i = 0; i < absStr.length; i++) {
      if (i > 0 && (absStr.length - i) % 3 == 0) {
        buffer.write('.');
      }
      buffer.write(absStr[i]);
    }
    final sign = isNegative ? '-' : (showPlus && amountMinor > 0 ? '+' : '');
    return '$sign${buffer.toString()} ₫';
  }

  static String formatCompact(int amountMinor) {
    final abs = amountMinor.abs();
    final sign = amountMinor < 0 ? '-' : '';
    if (abs >= 1000000000) {
      final ty = (abs / 1000000000).toStringAsFixed(1).replaceAll('.0', '');
      return '$sign$ty tỷ';
    }
    if (abs >= 1000000) {
      final tr = (abs / 1000000).toStringAsFixed(1).replaceAll('.0', '');
      return '$sign$tr tr';
    }
    if (abs >= 1000) {
      final k = (abs ~/ 1000);
      return '$sign${k}k ₫';
    }
    return format(amountMinor);
  }

  /// Exact integer decimal parser for VND amounts (NEVER routes through IEEE-754 `double`).
  /// Handles strings such as `"500000.00"`, `"12,345,678.50"`, `"-45000"`, or integer inputs.
  static int parseExactDecimalVnd(Object? raw) {
    if (raw == null) return 0;
    if (raw is int) return raw;
    final rawText = raw.toString().trim();
    if (rawText.isEmpty) return 0;

    final isNegative = rawText.startsWith('-');
    final cleaned = rawText
        .replaceAll(',', '')
        .replaceAll(RegExp(r'[^0-9.]'), '');
    if (cleaned.isEmpty) return 0;

    final dotIndex = cleaned.indexOf('.');
    if (dotIndex < 0) {
      final whole = int.tryParse(cleaned) ?? 0;
      return isNegative ? -whole : whole;
    }

    final wholePartStr = dotIndex == 0 ? '0' : cleaned.substring(0, dotIndex);
    final fracPartStr = cleaned.substring(dotIndex + 1).replaceAll('.', '');
    var whole = int.tryParse(wholePartStr) ?? 0;
    if (fracPartStr.isNotEmpty) {
      final firstFracDigit = int.tryParse(fracPartStr[0]) ?? 0;
      if (firstFracDigit >= 5) {
        whole += 1;
      }
    }
    return isNegative ? -whole : whole;
  }

  @override
  List<Object?> get props => [minor];
}
