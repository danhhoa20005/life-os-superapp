import 'package:equatable/equatable.dart';
import '../../../../core/utils/csv_sanitizer.dart';
import 'financial_aggregation_engine.dart';
import 'transaction_entities.dart';

class PeriodReportSummary extends Equatable {
  final DateTime startInclusive;
  final DateTime endExclusive;
  final FinancialAggregationResult aggregation;
  final List<TransactionEntity> confirmedTransactions;
  final List<TransactionEntity> provisionalTransactions;

  const PeriodReportSummary({
    required this.startInclusive,
    required this.endExclusive,
    required this.aggregation,
    required this.confirmedTransactions,
    required this.provisionalTransactions,
  });

  int get confirmedIncomeMinor => aggregation.incomeMinor;
  int get confirmedExpenseMinor => aggregation.grossExpenseMinor;
  int get refundMinor => aggregation.refundMinor;
  int get internalTransferMinor => aggregation.internalTransferMinor;
  int get netCashFlowMinor => aggregation.netCashFlowMinor;
  int get provisionalAmountMinor => aggregation.provisionalAmountMinor;

  @override
  List<Object?> get props => [
    startInclusive,
    endExclusive,
    aggregation,
    confirmedTransactions,
    provisionalTransactions,
  ];
}

/// Pure-Dart Financial Reporting & Formula-Safe CSV Export Engine (`M03.06`).
///
/// Security guarantees:
/// - Escapes ALL spreadsheet formula injection prefixes (`=`, `+`, `-`, `@`, `\t`, `\r`,
///   and leading whitespace before them) via [CsvSanitizer.escapeQuotedCell].
/// - Redacts bearer tokens, bank secrets, API keys, and passwords from free-text cells.
/// - Excludes `transfer`/`creditCardPayment` from income/expense, skips `rejected`
///   and cross-period reversed entries, separates `provisional`, and handles leap day
///   `29/02`, month-end, and year-end boundaries accurately.
abstract final class TransactionReportAndCsvEngine {
  static final RegExp _secretPattern = RegExp(
    r'(bearer\s+[a-z0-9._-]+|access_token=[^\s,;]+|refresh_token=[^\s,;]+|token=[a-z0-9._-]+|secret=[a-z0-9._-]+|api[_-]?key=[a-z0-9._-]+|password=[^\s,;]+)',
    caseSensitive: false,
  );

  /// Redacts tokens/secrets before escaping any CSV cell for formula injection.
  static String sanitizeCsvCell(String? raw) {
    final text = raw ?? '';
    if (text.isEmpty) {
      return CsvSanitizer.escapeQuotedCell('');
    }
    final redacted = text.replaceAll(_secretPattern, '[REDACTED_SECRET]');
    return CsvSanitizer.escapeQuotedCell(redacted);
  }

  /// Generates RFC-4180 UTF-8 CSV statement content safe against formula injection.
  static String exportStatementCsv({
    required List<TransactionEntity> transactions,
    List<WalletEntity> wallets = const [],
    bool includeUtf8Bom = false,
  }) {
    final walletNames = <String, String>{for (final w in wallets) w.id: w.name};
    final buf = StringBuffer();
    if (includeUtf8Bom) {
      buf.write('\uFEFF');
    }
    buf.writeln(
      'ThoiGian,MaButToan,TaiKhoanVi,PhanLoai,HangMuc,NoiDung,SoTienVND,SoDuSauGD,TrangThai',
    );

    for (final tx in transactions) {
      final local = tx.occurredAt.toLocal();
      final dt =
          '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')} '
          '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
      final wName = tx.walletName ?? walletNames[tx.walletId] ?? tx.walletId;
      final signedAmt = tx.direction == 'credit'
          ? tx.amountMinor
          : -tx.amountMinor;
      final balAfter = tx.balanceAfterMinor?.toString() ?? '';
      final status = tx.isReversed
          ? 'REVERSED'
          : tx.verification.name.toUpperCase();
      buf.writeln(
        '${sanitizeCsvCell(dt)},'
        '${sanitizeCsvCell(tx.id)},'
        '${sanitizeCsvCell(wName)},'
        '${sanitizeCsvCell(tx.kind.name)},'
        '${sanitizeCsvCell(tx.categoryName)},'
        '${sanitizeCsvCell(tx.merchant)},'
        '$signedAmt,'
        '${sanitizeCsvCell(balAfter)},'
        '${sanitizeCsvCell(status)}',
      );
    }
    return buf.toString();
  }

  /// Generates concise period report CSV safe against formula injection (`M03.06`).
  static String exportPeriodReportCsv({
    required List<TransactionEntity> transactions,
    bool includeUtf8Bom = false,
  }) {
    final buf = StringBuffer();
    if (includeUtf8Bom) {
      buf.write('\uFEFF');
    }
    buf.writeln('ThoiGian,HangMuc,DonVi,Loai,TrangThai,SoTienVND');
    for (final tx in transactions) {
      final signed = tx.direction == 'credit'
          ? tx.amountMinor
          : -tx.amountMinor;
      final local = tx.occurredAt.toLocal();
      buf.writeln(
        '${sanitizeCsvCell(local.toIso8601String())},'
        '${sanitizeCsvCell(tx.categoryName)},'
        '${sanitizeCsvCell(tx.merchant)},'
        '${sanitizeCsvCell(tx.kind.name)},'
        '${sanitizeCsvCell(tx.verification.name.toUpperCase())},'
        '$signed',
      );
    }
    return buf.toString();
  }

  /// Builds accurate period breakdown for `[startInclusive, endExclusive)`.
  /// Handles leap day `29/02`, cross-period reversals, transfers, and provisional items.
  static PeriodReportSummary buildPeriodReport(
    List<TransactionEntity> allTransactions, {
    required DateTime startInclusive,
    required DateTime endExclusive,
    List<WalletEntity> wallets = const [],
  }) {
    final reversedTargetIds = <String>{};
    for (final tx in allTransactions) {
      if (tx.kind == TransactionKind.reversal &&
          tx.verification != TransactionVerification.rejected &&
          tx.reversalOfId != null &&
          tx.reversalOfId!.isNotEmpty) {
        reversedTargetIds.add(tx.reversalOfId!);
      }
    }

    final inRange = allTransactions
        .where(
          (tx) =>
              !tx.occurredAt.isBefore(startInclusive) &&
              tx.occurredAt.isBefore(endExclusive),
        )
        .toList(growable: false);

    final confirmed = <TransactionEntity>[];
    final provisional = <TransactionEntity>[];

    for (final tx in inRange) {
      if (tx.verification == TransactionVerification.rejected) continue;
      if (tx.verification == TransactionVerification.provisional ||
          tx.verification == TransactionVerification.needsReview) {
        provisional.add(tx);
        continue;
      }
      if (tx.isReversed ||
          reversedTargetIds.contains(tx.id) ||
          tx.kind == TransactionKind.reversal) {
        continue;
      }
      confirmed.add(tx);
    }

    final agg = FinancialAggregationEngine.forRange(
      allTransactions,
      startInclusive: startInclusive,
      endExclusive: endExclusive,
      wallets: wallets,
    );

    return PeriodReportSummary(
      startInclusive: startInclusive,
      endExclusive: endExclusive,
      aggregation: agg,
      confirmedTransactions: List<TransactionEntity>.unmodifiable(confirmed),
      provisionalTransactions: List<TransactionEntity>.unmodifiable(
        provisional,
      ),
    );
  }
}
