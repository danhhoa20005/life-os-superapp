import 'dart:async';
import '../../../../core/error/app_exception.dart';
import '../../../../core/error/error_mapper.dart';
import '../../domain/entities/financial_aggregation_engine.dart';
import '../../domain/entities/transaction_entities.dart';
import '../../domain/repositories/transaction_repository.dart';
import '../datasources/transaction_remote_datasource.dart';

class TransactionRepositoryImpl implements TransactionRepository {
  final TransactionRemoteDataSource _remoteDataSource;

  const TransactionRepositoryImpl(this._remoteDataSource);

  @override
  Stream<Result<List<WalletEntity>>> watchWallets(String userId) {
    return _remoteDataSource
        .watchWallets(userId)
        .map<Result<List<WalletEntity>>>(
          (models) => Success(models.map((m) => m.toEntity()).toList()),
        )
        .transform(
          StreamTransformer.fromHandlers(
            handleError:
                (
                  Object error,
                  StackTrace _,
                  EventSink<Result<List<WalletEntity>>> sink,
                ) {
                  sink.add(Err(ErrorMapper.map(error)));
                },
          ),
        );
  }

  @override
  Stream<Result<List<CategoryEntity>>> watchCategories(String userId) {
    return _remoteDataSource
        .watchCategories(userId)
        .map<Result<List<CategoryEntity>>>(
          (models) => Success(models.map((m) => m.toEntity()).toList()),
        )
        .transform(
          StreamTransformer.fromHandlers(
            handleError:
                (
                  Object error,
                  StackTrace _,
                  EventSink<Result<List<CategoryEntity>>> sink,
                ) {
                  sink.add(Err(ErrorMapper.map(error)));
                },
          ),
        );
  }

  @override
  Stream<Result<List<TransactionEntity>>> watchTransactions({
    required String userId,
    required String monthKey,
    int limit = 100,
  }) {
    return _remoteDataSource
        .watchTransactions(userId: userId, monthKey: monthKey, limit: limit)
        .map<Result<List<TransactionEntity>>>(
          (models) => Success(models.map((m) => m.entity).toList()),
        )
        .transform(
          StreamTransformer<
            Result<List<TransactionEntity>>,
            Result<List<TransactionEntity>>
          >.fromHandlers(
            handleError:
                (
                  Object error,
                  StackTrace _,
                  EventSink<Result<List<TransactionEntity>>> sink,
                ) {
                  sink.add(Err(ErrorMapper.map(error)));
                },
          ),
        );
  }

  @override
  Stream<Result<List<TransactionEntity>>> watchAllTransactionsForAggregation({
    required String userId,
    required String monthKey,
  }) {
    return _remoteDataSource
        .watchAllTransactionsForAggregation(userId: userId, monthKey: monthKey)
        .map<Result<List<TransactionEntity>>>(
          (models) => Success(models.map((m) => m.entity).toList()),
        )
        .transform(
          StreamTransformer<
            Result<List<TransactionEntity>>,
            Result<List<TransactionEntity>>
          >.fromHandlers(
            handleError:
                (
                  Object error,
                  StackTrace _,
                  EventSink<Result<List<TransactionEntity>>> sink,
                ) {
                  sink.add(Err(ErrorMapper.map(error)));
                },
          ),
        );
  }

  @override
  Stream<Result<List<TransactionEntity>>> watchTransactionsRange({
    required String userId,
    required DateTime startInclusive,
    required DateTime endExclusive,
    int limit = 600,
  }) {
    return _remoteDataSource
        .watchTransactionsRange(
          userId: userId,
          startInclusive: startInclusive,
          endExclusive: endExclusive,
          limit: limit,
        )
        .map<Result<List<TransactionEntity>>>(
          (models) => Success(models.map((m) => m.entity).toList()),
        )
        .transform(
          StreamTransformer<
            Result<List<TransactionEntity>>,
            Result<List<TransactionEntity>>
          >.fromHandlers(
            handleError:
                (
                  Object error,
                  StackTrace _,
                  EventSink<Result<List<TransactionEntity>>> sink,
                ) {
                  sink.add(Err(ErrorMapper.map(error)));
                },
          ),
        );
  }

  @override
  Stream<Result<List<TransactionEntity>>> watchTransactionsInPeriod({
    required String userId,
    required DateTime startInclusive,
    required DateTime endExclusive,
  }) {
    return _remoteDataSource
        .watchTransactionsInPeriod(
          userId: userId,
          startInclusive: startInclusive,
          endExclusive: endExclusive,
        )
        .map<Result<List<TransactionEntity>>>(
          (models) => Success(models.map((m) => m.entity).toList()),
        )
        .transform(
          StreamTransformer<
            Result<List<TransactionEntity>>,
            Result<List<TransactionEntity>>
          >.fromHandlers(
            handleError:
                (
                  Object error,
                  StackTrace _,
                  EventSink<Result<List<TransactionEntity>>> sink,
                ) {
                  sink.add(Err(ErrorMapper.map(error)));
                },
          ),
        );
  }

  @override
  Future<Result<List<WalletEntity>>> fetchAllWalletsPaginated({
    required String userId,
    int pageSize = 200,
  }) async {
    try {
      final models = await _remoteDataSource.fetchAllWalletsPaginated(
        userId: userId,
        pageSize: pageSize,
      );
      return Success(models.map((m) => m.toEntity()).toList());
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<List<CategoryEntity>>> fetchAllCategoriesPaginated({
    required String userId,
    int pageSize = 200,
  }) async {
    try {
      final models = await _remoteDataSource.fetchAllCategoriesPaginated(
        userId: userId,
        pageSize: pageSize,
      );
      return Success(models.map((m) => m.toEntity()).toList());
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<List<TransactionEntity>>> fetchAllTransactionsPaginated({
    required String userId,
    int pageSize = 200,
  }) async {
    try {
      final models = await _remoteDataSource.fetchAllTransactionsPaginated(
        userId: userId,
        pageSize: pageSize,
      );
      return Success(models.map((m) => m.entity).toList());
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<WalletEntity>> createWallet({
    required String userId,
    required String name,
    required WalletType type,
    required int openingBalanceMinor,
    String? bankCode,
    String? maskedAccount,
  }) async {
    try {
      final model = await _remoteDataSource.createWallet(
        userId: userId,
        name: name,
        type: type,
        openingBalanceMinor: openingBalanceMinor,
        bankCode: bankCode,
        maskedAccount: maskedAccount,
      );
      return Success(model.toEntity());
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<TransactionEntity>> createTransaction({
    required String operationId,
    required String userId,
    required String walletId,
    String? targetWalletId,
    String? categoryId,
    required String categoryName,
    required TransactionKind kind,
    required int amountMinor,
    required String merchant,
    String? note,
    required DateTime occurredAt,
    List<TransactionSplitLine> splitLines = const [],
  }) async {
    try {
      final model = await _remoteDataSource.createTransaction(
        operationId: operationId,
        userId: userId,
        walletId: walletId,
        targetWalletId: targetWalletId,
        categoryId: categoryId,
        categoryName: categoryName,
        kind: kind,
        amountMinor: amountMinor,
        merchant: merchant,
        note: note,
        occurredAt: occurredAt,
        splitLines: splitLines,
      );
      return Success(model.entity);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<TransactionEntity>> reverseTransaction({
    required String userId,
    required String transactionId,
    required String reason,
  }) async {
    try {
      final model = await _remoteDataSource.reverseTransaction(
        userId: userId,
        transactionId: transactionId,
        reason: reason,
      );
      return Success(model.entity);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<void>> decideProvisionalTransaction({
    required String userId,
    required String transactionId,
    required bool approve,
    String? updatedCategoryName,
    String? updatedMerchant,
    int? updatedAmountMinor,
    String? updatedNote,
  }) async {
    try {
      await _remoteDataSource.decideProvisionalTransaction(
        userId: userId,
        transactionId: transactionId,
        approve: approve,
        updatedCategoryName: updatedCategoryName,
        updatedMerchant: updatedMerchant,
        updatedAmountMinor: updatedAmountMinor,
        updatedNote: updatedNote,
      );
      return const Success(null);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<void>> saveNetWorthSnapshot({
    required String userId,
    required String monthKey,
    required FinanceOverviewSummary summary,
  }) async {
    try {
      await _remoteDataSource.upsertNetWorthSnapshot(
        userId: userId,
        monthKey: monthKey,
        summary: summary,
      );
      return const Success(null);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<void>> saveMonthlySummary({
    required String userId,
    required String monthKey,
    required FinancialAggregationResult summary,
  }) async {
    try {
      await _remoteDataSource.upsertMonthlySummary(
        userId: userId,
        monthKey: monthKey,
        summary: summary,
      );
      return const Success(null);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<CategoryEntity>> renameCategory({
    required String userId,
    required String categoryId,
    required String nextName,
  }) async {
    try {
      final model = await _remoteDataSource.renameCategory(
        userId: userId,
        categoryId: categoryId,
        nextName: nextName,
      );
      return Success(model.toEntity());
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<int>> archiveAndRemapCategory({
    required String userId,
    required String sourceCategoryId,
    required String targetCategoryId,
  }) async {
    try {
      final count = await _remoteDataSource.archiveAndRemapCategory(
        userId: userId,
        sourceCategoryId: sourceCategoryId,
        targetCategoryId: targetCategoryId,
      );
      return Success(count);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<int>> importCsvTransactions({
    required String userId,
    required String walletId,
    required String rawCsv,
  }) async {
    try {
      final count = await _remoteDataSource.importCsvTransactions(
        userId: userId,
        walletId: walletId,
        rawCsv: rawCsv,
      );
      return Success(count);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }
}
