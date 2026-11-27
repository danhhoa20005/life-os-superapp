import 'dart:convert';
import 'package:equatable/equatable.dart';
import '../../../../core/utils/vnd_amount.dart';
import 'transaction_entities.dart';

class CsvImportRowCandidate extends Equatable {
  final int rowNumber;
  final String externalRef;
  final String operationId;
  final String walletId;
  final String categoryId;
  final String categoryName;
  final TransactionKind kind;
  final String direction;
  final int amountMinor;
  final String merchant;
  final String? note;
  final DateTime occurredAt;
  final bool strippedUntrustedBankVerifiedFields;

  const CsvImportRowCandidate({
    required this.rowNumber,
    required this.externalRef,
    required this.operationId,
    required this.walletId,
    required this.categoryId,
    required this.categoryName,
    required this.kind,
    required this.direction,
    required this.amountMinor,
    required this.merchant,
    this.note,
    required this.occurredAt,
    this.strippedUntrustedBankVerifiedFields = false,
  });

  /// Imports strictly preserve `csv` provenance and NEVER emit `verified` (`bank_verified`).
  TransactionEntity toUntrustedUserEntity({required String ownerId}) {
    final local = occurredAt.toLocal();
    final mk =
        '${local.year.toString().padLeft(4, '0')}-${local.month.toString().padLeft(2, '0')}';
    return TransactionEntity(
      id: operationId,
      ownerId: ownerId,
      walletId: walletId,
      categoryId: categoryId,
      categoryName: categoryName,
      kind: kind,
      direction: direction,
      amountMinor: amountMinor,
      merchant: merchant,
      note: note,
      occurredAt: occurredAt,
      monthKey: mk,
      sourceKind: TransactionSourceKind.csv,
      verification: TransactionVerification.userConfirmed,
      crossSourceFingerprint: 'csv_fp_$operationId',
      verificationStatus: 'user_confirmed',
      operationId: operationId,
    );
  }

  @override
  List<Object?> get props => [
    rowNumber,
    externalRef,
    operationId,
    walletId,
    categoryId,
    categoryName,
    kind,
    direction,
    amountMinor,
    merchant,
    note,
    occurredAt,
    strippedUntrustedBankVerifiedFields,
  ];
}

class CsvImportRowError extends Equatable {
  final int rowNumber;
  final String reason;

  const CsvImportRowError({required this.rowNumber, required this.reason});

  @override
  List<Object?> get props => [rowNumber, reason];
}

class CsvImportPreviewResult extends Equatable {
  final List<CsvImportRowCandidate> validRows;
  final List<CsvImportRowError> malformedRows;
  final List<String> duplicateExternalRefs;
  final int untrustedPrivilegeAttemptCount;

  const CsvImportPreviewResult({
    required this.validRows,
    required this.malformedRows,
    required this.duplicateExternalRefs,
    this.untrustedPrivilegeAttemptCount = 0,
  });

  bool get isEmpty =>
      validRows.isEmpty &&
      malformedRows.isEmpty &&
      duplicateExternalRefs.isEmpty;

  @override
  List<Object?> get props => [
    validRows,
    malformedRows,
    duplicateExternalRefs,
    untrustedPrivilegeAttemptCount,
  ];
}

/// Pure-Dart Transaction CSV/JSON Import Engine (`M03.08`).
///
/// Guarantees:
/// - Strips UTF-8 BOM (`\uFEFF`) cleanly and handles 0 rows / malformed lines gracefully.
/// - Deduplicates by `externalRef` against existing history and assigns deterministic `operationId`.
/// - Explicitly neutralizes any spoofed `bank_verified`, `observedBalanceMinor`, `ledgerApplied`,
///   or `externalTransactionId` values from untrusted user input files.
abstract final class TransactionCsvImportEngine {
  static const Set<String> _forbiddenTrustColumns = <String>{
    'verification',
    'verificationstatus',
    'sourcekind',
    'ledgerapplied',
    'observedbalanceminor',
    'externaltransactionid',
    'bankverified',
    'bank_verified',
    'lastauditid',
  };

  static String stripUtf8Bom(String raw) {
    return raw.startsWith('\uFEFF') ? raw.substring(1) : raw;
  }

  static CsvImportPreviewResult previewCsv({
    required String rawCsv,
    required String walletId,
    Set<String> existingExternalRefs = const <String>{},
    String defaultCategoryId = 'cat_other_expense',
    String defaultCategoryName = 'Chi tiêu khác',
  }) {
    final cleaned = stripUtf8Bom(rawCsv).trim();
    if (cleaned.isEmpty) {
      return const CsvImportPreviewResult(
        validRows: [],
        malformedRows: [],
        duplicateExternalRefs: [],
      );
    }

    final parsedRecords = _parseCsvLines(cleaned);
    if (parsedRecords.isEmpty) {
      return const CsvImportPreviewResult(
        validRows: [],
        malformedRows: [],
        duplicateExternalRefs: [],
      );
    }

    final header = parsedRecords.first
        .map((h) => h.trim().toLowerCase().replaceAll(RegExp(r'[\s_-]+'), ''))
        .toList();
    if (parsedRecords.length == 1) {
      // Header-only file: 0 data rows cleanly.
      return const CsvImportPreviewResult(
        validRows: [],
        malformedRows: [],
        duplicateExternalRefs: [],
      );
    }

    final hasUntrustedTrustCols = header.any(_forbiddenTrustColumns.contains);
    final idxDate = _findCol(header, const [
      'thoigian',
      'occurredat',
      'date',
      'ngay',
    ]);
    final idxRef = _findCol(header, const [
      'mabutToan',
      'externalref',
      'ref',
      'id',
      'magd',
    ]);
    final idxAmount = _findCol(header, const [
      'sotienvnd',
      'sotien',
      'amount',
      'amountminor',
    ]);
    final idxKind = _findCol(header, const [
      'phanloai',
      'loai',
      'kind',
      'type',
    ]);
    final idxCategory = _findCol(header, const [
      'hangmuc',
      'danhmuc',
      'category',
      'categoryname',
    ]);
    final idxMerchant = _findCol(header, const [
      'noidung',
      'donvi',
      'merchant',
      'description',
      'mota',
    ]);
    final idxNote = _findCol(header, const ['ghichu', 'note']);

    if (idxAmount < 0 || idxDate < 0) {
      return const CsvImportPreviewResult(
        validRows: [],
        malformedRows: [
          CsvImportRowError(
            rowNumber: 1,
            reason: 'Thiếu cột bắt buộc Thời gian hoặc Số tiền VND.',
          ),
        ],
        duplicateExternalRefs: [],
      );
    }

    final seenRefs = <String>{for (final r in existingExternalRefs) r.trim()};
    final valid = <CsvImportRowCandidate>[];
    final malformed = <CsvImportRowError>[];
    final duplicates = <String>[];
    var untrustedPrivilegeAttempts = hasUntrustedTrustCols ? 1 : 0;

    for (var i = 1; i < parsedRecords.length; i++) {
      final rowNo = i + 1;
      final row = parsedRecords[i];
      if (row.every((c) => c.trim().isEmpty)) continue;

      if (idxAmount >= row.length || idxDate >= row.length) {
        malformed.add(
          CsvImportRowError(
            rowNumber: rowNo,
            reason: 'Số lượng cột không khớp tiêu đề.',
          ),
        );
        continue;
      }

      final rawDate = row[idxDate].trim();
      final occurredAt = _parseDateFlexible(rawDate);
      if (occurredAt == null) {
        malformed.add(
          CsvImportRowError(
            rowNumber: rowNo,
            reason: 'Định dạng ngày giờ không hợp lệ: "$rawDate".',
          ),
        );
        continue;
      }

      final rawAmt = row[idxAmount].trim();
      final parsedDelta = VndAmount.tryParseSignedDelta(rawAmt);
      if (parsedDelta == null || parsedDelta == 0) {
        malformed.add(
          CsvImportRowError(
            rowNumber: rowNo,
            reason: 'Số tiền không hợp lệ hoặc bằng 0: "$rawAmt".',
          ),
        );
        continue;
      }

      final rawKind = idxKind >= 0 && idxKind < row.length
          ? row[idxKind].trim().toLowerCase()
          : '';
      final kind = switch (rawKind) {
        'income' || 'thu' || 'credit' => TransactionKind.income,
        'transfer' || 'chuyenkhoan' => TransactionKind.transfer,
        _ =>
          parsedDelta > 0 && rawKind.isEmpty && rawAmt.startsWith('+')
              ? TransactionKind.income
              : TransactionKind.expense,
      };
      final direction = kind == TransactionKind.income ? 'credit' : 'debit';
      final amountMinor = parsedDelta.abs();

      final merchant = idxMerchant >= 0 && idxMerchant < row.length
          ? row[idxMerchant].trim()
          : '';
      if (merchant.isEmpty) {
        malformed.add(
          CsvImportRowError(
            rowNumber: rowNo,
            reason: 'Thiếu nội dung hoặc đơn vị giao dịch.',
          ),
        );
        continue;
      }

      final categoryName =
          idxCategory >= 0 &&
              idxCategory < row.length &&
              row[idxCategory].trim().isNotEmpty
          ? row[idxCategory].trim()
          : defaultCategoryName;
      final note =
          idxNote >= 0 && idxNote < row.length && row[idxNote].trim().isNotEmpty
          ? row[idxNote].trim()
          : null;

      final rawRef = idxRef >= 0 && idxRef < row.length
          ? row[idxRef].trim()
          : '';
      final externalRef = rawRef.isNotEmpty
          ? rawRef
          : 'row_${occurredAt.toUtc().millisecondsSinceEpoch}_${amountMinor}_${merchant.hashCode}';

      if (!seenRefs.add(externalRef)) {
        duplicates.add(externalRef);
        continue;
      }

      final rawLineJoined = row.join(' ').toLowerCase();
      final rowHasSpoof =
          rawLineJoined.contains('bank_verified') ||
          rawLineJoined.contains('bankverified');
      if (rowHasSpoof) {
        untrustedPrivilegeAttempts += 1;
      }

      final safeRefSlug = externalRef.replaceAll(
        RegExp(r'[^A-Za-z0-9_-]'),
        '_',
      );
      valid.add(
        CsvImportRowCandidate(
          rowNumber: rowNo,
          externalRef: externalRef,
          operationId: 'csv_${safeRefSlug}_$amountMinor',
          walletId: walletId,
          categoryId: defaultCategoryId,
          categoryName: categoryName,
          kind: kind,
          direction: direction,
          amountMinor: amountMinor,
          merchant: merchant,
          note: note,
          occurredAt: occurredAt,
          strippedUntrustedBankVerifiedFields:
              hasUntrustedTrustCols || rowHasSpoof,
        ),
      );
    }

    return CsvImportPreviewResult(
      validRows: List<CsvImportRowCandidate>.unmodifiable(valid),
      malformedRows: List<CsvImportRowError>.unmodifiable(malformed),
      duplicateExternalRefs: List<String>.unmodifiable(duplicates),
      untrustedPrivilegeAttemptCount: untrustedPrivilegeAttempts,
    );
  }

  /// Parses JSON transaction list import while stripping ANY trusted ledger/bank flags.
  static CsvImportPreviewResult previewJson({
    required String rawJson,
    required String walletId,
    Set<String> existingExternalRefs = const <String>{},
    String defaultCategoryId = 'cat_other_expense',
    String defaultCategoryName = 'Chi tiêu khác',
  }) {
    final cleaned = stripUtf8Bom(rawJson).trim();
    if (cleaned.isEmpty) {
      return const CsvImportPreviewResult(
        validRows: [],
        malformedRows: [],
        duplicateExternalRefs: [],
      );
    }
    final dynamic decoded;
    try {
      decoded = jsonDecode(cleaned);
    } catch (_) {
      return const CsvImportPreviewResult(
        validRows: [],
        malformedRows: [
          CsvImportRowError(rowNumber: 1, reason: 'JSON không hợp lệ.'),
        ],
        duplicateExternalRefs: [],
      );
    }
    final list = decoded is List
        ? decoded
        : (decoded is Map && decoded['transactions'] is List
              ? decoded['transactions'] as List
              : null);
    if (list == null) {
      return const CsvImportPreviewResult(
        validRows: [],
        malformedRows: [
          CsvImportRowError(
            rowNumber: 1,
            reason: 'Cần mảng transactions JSON hợp lệ.',
          ),
        ],
        duplicateExternalRefs: [],
      );
    }

    final seenRefs = <String>{for (final r in existingExternalRefs) r.trim()};
    final valid = <CsvImportRowCandidate>[];
    final malformed = <CsvImportRowError>[];
    final duplicates = <String>[];
    var spoofCount = 0;

    for (var i = 0; i < list.length; i++) {
      final rowNo = i + 1;
      final item = list[i];
      if (item is! Map) {
        malformed.add(
          CsvImportRowError(
            rowNumber: rowNo,
            reason: 'Phần tử không phải đối tượng JSON.',
          ),
        );
        continue;
      }
      final hasSpoof =
          _forbiddenTrustColumns.any(
            (key) =>
                item.keys.any((k) => k.toString().trim().toLowerCase() == key),
          ) ||
          item['verificationStatus'] == 'bank_verified' ||
          item['verification'] == 'verified';
      if (hasSpoof) {
        spoofCount += 1;
      }

      final occurredAt = _parseDateFlexible(
        item['occurredAt']?.toString() ?? item['date']?.toString() ?? '',
      );
      final rawAmt =
          item['amountMinor']?.toString() ?? item['amount']?.toString() ?? '';
      final parsedDelta = VndAmount.tryParseSignedDelta(rawAmt);
      final merchant = item['merchant']?.toString().trim() ?? '';

      if (occurredAt == null ||
          parsedDelta == null ||
          parsedDelta == 0 ||
          merchant.isEmpty) {
        malformed.add(
          CsvImportRowError(
            rowNumber: rowNo,
            reason: 'Thiếu thời gian, số tiền > 0 hoặc nội dung giao dịch.',
          ),
        );
        continue;
      }

      final extRef = (item['externalRef'] ?? item['id'] ?? '')
          .toString()
          .trim();
      final normalizedRef = extRef.isNotEmpty
          ? extRef
          : 'json_${occurredAt.toUtc().millisecondsSinceEpoch}_${parsedDelta.abs()}_${merchant.hashCode}';
      if (!seenRefs.add(normalizedRef)) {
        duplicates.add(normalizedRef);
        continue;
      }

      final rawKind = (item['kind'] ?? 'expense')
          .toString()
          .trim()
          .toLowerCase();
      final kind = rawKind == 'income'
          ? TransactionKind.income
          : (rawKind == 'transfer'
                ? TransactionKind.transfer
                : TransactionKind.expense);
      final direction = kind == TransactionKind.income ? 'credit' : 'debit';
      final safeRefSlug = normalizedRef.replaceAll(
        RegExp(r'[^A-Za-z0-9_-]'),
        '_',
      );
      valid.add(
        CsvImportRowCandidate(
          rowNumber: rowNo,
          externalRef: normalizedRef,
          operationId: 'json_${safeRefSlug}_${parsedDelta.abs()}',
          walletId: walletId,
          categoryId: defaultCategoryId,
          categoryName:
              item['categoryName']?.toString().trim().isNotEmpty == true
              ? item['categoryName'].toString().trim()
              : defaultCategoryName,
          kind: kind,
          direction: direction,
          amountMinor: parsedDelta.abs(),
          merchant: merchant,
          note: item['note']?.toString().trim(),
          occurredAt: occurredAt,
          strippedUntrustedBankVerifiedFields: hasSpoof,
        ),
      );
    }

    return CsvImportPreviewResult(
      validRows: List<CsvImportRowCandidate>.unmodifiable(valid),
      malformedRows: List<CsvImportRowError>.unmodifiable(malformed),
      duplicateExternalRefs: List<String>.unmodifiable(duplicates),
      untrustedPrivilegeAttemptCount: spoofCount,
    );
  }

  static int _findCol(List<String> header, List<String> aliases) {
    final normalizedAliases = aliases.map((a) => a.toLowerCase()).toSet();
    for (var i = 0; i < header.length; i++) {
      if (normalizedAliases.contains(header[i])) return i;
    }
    return -1;
  }

  static DateTime? _parseDateFlexible(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) return null;
    final iso = DateTime.tryParse(clean.replaceFirst(' ', 'T'));
    if (iso != null) return iso;
    final slashMatch = RegExp(
      r'^(\d{1,2})/(\d{1,2})/(\d{4})(?:\s+(\d{1,2}):(\d{2}))?$',
    ).firstMatch(clean);
    if (slashMatch != null) {
      final d = int.parse(slashMatch.group(1)!);
      final m = int.parse(slashMatch.group(2)!);
      final y = int.parse(slashMatch.group(3)!);
      final hh = int.tryParse(slashMatch.group(4) ?? '0') ?? 0;
      final mm = int.tryParse(slashMatch.group(5) ?? '0') ?? 0;
      if (m < 1 || m > 12 || d < 1 || d > 31) return null;
      final dt = DateTime(y, m, d, hh, mm);
      if (dt.year != y || dt.month != m || dt.day != d) return null;
      return dt;
    }
    return null;
  }

  static List<List<String>> _parseCsvLines(String raw) {
    final rows = <List<String>>[];
    var currentRow = <String>[];
    final cell = StringBuffer();
    var inQuotes = false;

    for (var i = 0; i < raw.length; i++) {
      final ch = raw[i];
      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < raw.length && raw[i + 1] == '"') {
            cell.write('"');
            i += 1;
          } else {
            inQuotes = false;
          }
        } else {
          cell.write(ch);
        }
      } else {
        if (ch == '"') {
          inQuotes = true;
        } else if (ch == ',') {
          currentRow.add(cell.toString());
          cell.clear();
        } else if (ch == '\r') {
          if (i + 1 < raw.length && raw[i + 1] == '\n') {
            i += 1;
          }
          currentRow.add(cell.toString());
          cell.clear();
          rows.add(currentRow);
          currentRow = <String>[];
        } else if (ch == '\n') {
          currentRow.add(cell.toString());
          cell.clear();
          rows.add(currentRow);
          currentRow = <String>[];
        } else {
          cell.write(ch);
        }
      }
    }
    if (cell.isNotEmpty || currentRow.isNotEmpty) {
      currentRow.add(cell.toString());
      rows.add(currentRow);
    }
    return rows;
  }
}
