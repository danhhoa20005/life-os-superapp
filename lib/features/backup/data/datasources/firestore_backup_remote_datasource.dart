import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../../../../core/backup/lifeos_backup_restore_engine.dart';
import '../../../../core/error/app_exception.dart';
import '../../../../core/error/error_mapper.dart';
import '../../../../core/utils/vnd_amount.dart';
import '../../../transactions/data/models/transaction_models.dart';
import '../../../transactions/domain/entities/ledger_integrity_engine.dart';
import '../../../transactions/domain/entities/transaction_entities.dart';
import '../../../transactions/domain/repositories/transaction_repository.dart';
import '../../../transactions/domain/usecases/transaction_usecases.dart';
import '../../domain/entities/backup_entities.dart';
import '../../domain/services/backup_archive_codec.dart';

typedef BackupWriteHook =
    Future<void> Function(String collectionKey, String docId, int writeIndex);
typedef BackupPruneHook =
    Future<void> Function(String collectionKey, String docId);
typedef BackupRollbackHook =
    Future<void> Function(String collectionKey, String docId);
typedef BackupStageHook = Future<void> Function(String stageName);

/// Dry-run validated restore plan constructed BEFORE mutating any Firestore document.
class BackupRestorePlan {
  final String targetUserId;
  final BackupRestoreMode mode;
  final String importSessionId;
  final Set<String> scopedCollections;
  final Map<String, int> reconciledBalanceByWallet;
  final Set<String> immutableVerifiedTxIds;
  final Set<String> verifiedProtectedWalletIds;
  final int plannedWriteUnits;

  const BackupRestorePlan({
    required this.targetUserId,
    required this.mode,
    required this.importSessionId,
    required this.scopedCollections,
    required this.reconciledBalanceByWallet,
    required this.immutableVerifiedTxIds,
    required this.verifiedProtectedWalletIds,
    required this.plannedWriteUnits,
  });
}

class FirestoreBackupRemoteDataSource {
  final FirebaseFirestore _firestore;
  final TransactionRepository _transactionRepository;
  final CreateTransactionUseCase _createTransactionUseCase;
  final ReverseTransactionUseCase _reverseTransactionUseCase;
  final BackupWriteHook? _onBeforeWrite;
  final BackupPruneHook? _onBeforePrune;
  final BackupRollbackHook? _onBeforeRollbackWrite;
  final BackupStageHook? _onBeforeStage;
  final int _pageSize;

  const FirestoreBackupRemoteDataSource({
    required FirebaseFirestore firestore,
    required TransactionRepository transactionRepository,
    required CreateTransactionUseCase createTransactionUseCase,
    required ReverseTransactionUseCase reverseTransactionUseCase,
    @visibleForTesting BackupWriteHook? onBeforeWrite,
    @visibleForTesting BackupPruneHook? onBeforePrune,
    @visibleForTesting BackupRollbackHook? onBeforeRollbackWrite,
    @visibleForTesting BackupStageHook? onBeforeStage,
    int pageSize = 200,
  }) : _firestore = firestore,
       _transactionRepository = transactionRepository,
       _createTransactionUseCase = createTransactionUseCase,
       _reverseTransactionUseCase = reverseTransactionUseCase,
       _onBeforeWrite = onBeforeWrite,
       _onBeforePrune = onBeforePrune,
       _onBeforeRollbackWrite = onBeforeRollbackWrite,
       _onBeforeStage = onBeforeStage,
       _pageSize = pageSize < 1 ? 1 : pageSize;

  DocumentReference<Map<String, dynamic>> _userRef(String userId) =>
      _firestore.collection('users').doc(userId);

  CollectionReference<Map<String, dynamic>> _userCol(
    String userId,
    String colName,
  ) => _userRef(userId).collection(colName);

  static const Map<String, String>
  _firestoreCollectionByBackupKey = <String, String>{
    BackupCollectionCatalog.wallets: 'wallets',
    BackupCollectionCatalog.categories: 'categories',
    BackupCollectionCatalog.transactions: 'transactions',
    BackupCollectionCatalog.budgets: 'budgets',
    BackupCollectionCatalog.personalFunds: 'personal_funds',
    BackupCollectionCatalog.calendars: 'calendars',
    BackupCollectionCatalog.tasks: 'personal_tasks',
    BackupCollectionCatalog.events: 'private_events',
    BackupCollectionCatalog.vehicles: 'vehicles',
    BackupCollectionCatalog.bills: 'bills',
    BackupCollectionCatalog.notes: 'life_notes',
    BackupCollectionCatalog.documents: 'documents',
    BackupCollectionCatalog.groceryItems: 'grocery_items',
    BackupCollectionCatalog.mealPlans: 'meal_plans',
    BackupCollectionCatalog.utilityReadings: 'utility_readings',
    BackupCollectionCatalog.homeContracts: 'home_contracts',
    BackupCollectionCatalog.subscriptionsWarranties: 'subscriptions_warranties',
    BackupCollectionCatalog.habits: 'habits',
    BackupCollectionCatalog.wellnessDaily: 'wellness_daily',
    BackupCollectionCatalog.giftLedger: 'gift_ledger',
    BackupCollectionCatalog.packingItems: 'packing_items',
    BackupCollectionCatalog.automationRules: 'automation_rules',
    BackupCollectionCatalog.merchantRules: 'merchant_rules',
    BackupCollectionCatalog.aiPersonalizationRules: 'ai_personalization_rules',
    BackupCollectionCatalog.bankAccounts: 'bank_accounts',
  };

  static const Map<String, Set<String>> _defaultTimestampFields =
      <String, Set<String>>{
        BackupCollectionCatalog.wallets: {'createdAt', 'updatedAt'},
        BackupCollectionCatalog.transactions: {
          'occurredAt',
          'receivedAt',
          'createdAt',
          'updatedAt',
        },
        BackupCollectionCatalog.budgets: {'updatedAt'},
        BackupCollectionCatalog.personalFunds: {'createdAt', 'updatedAt'},
        BackupCollectionCatalog.fundContributions: {'createdAt'},
        BackupCollectionCatalog.fundExpenses: {
          'decidedAt',
          'executedAt',
          'disputedAt',
          'createdAt',
          'updatedAt',
        },
        BackupCollectionCatalog.fundAudits: {'createdAt'},
        BackupCollectionCatalog.calendars: {'lastSyncedAt', 'updatedAt'},
        BackupCollectionCatalog.tasks: {'dueAt', 'createdAt', 'updatedAt'},
        BackupCollectionCatalog.events: {
          'startsAt',
          'endsAt',
          'createdAt',
          'updatedAt',
        },
        BackupCollectionCatalog.vehicles: {
          'lastServiceDate',
          'insuranceExpiryDate',
          'inspectionExpiryDate',
          'createdAt',
          'updatedAt',
        },
        BackupCollectionCatalog.vehicleMaintenances: {'serviceDate'},
        BackupCollectionCatalog.bills: {'nextDueDate', 'createdAt'},
        BackupCollectionCatalog.automationRules: {'updatedAt'},
        BackupCollectionCatalog.merchantRules: {'updatedAt'},
        BackupCollectionCatalog.aiPersonalizationRules: {'lastCorrectedAt'},
        BackupCollectionCatalog.bankAccounts: {'createdAt'},
      };

  Future<List<QueryDocumentSnapshot<Map<String, dynamic>>>>
  _fetchCollectionPaginated(Query<Map<String, dynamic>> baseQuery) async {
    final docs = <QueryDocumentSnapshot<Map<String, dynamic>>>[];
    DocumentSnapshot<Map<String, dynamic>>? cursor;
    while (true) {
      var query = baseQuery.orderBy(FieldPath.documentId);
      if (cursor != null) {
        query = query.startAfterDocument(cursor);
      }
      final snap = await query.limit(_pageSize).get();
      if (snap.docs.isEmpty) break;
      docs.addAll(snap.docs);
      if (snap.docs.length < _pageSize) break;
      cursor = snap.docs.last;
    }
    return docs;
  }

  static String _safeErrorMessage(Object error) =>
      ErrorMapper.map(error).message;

  static String _walletConsistencySignature(List<WalletEntity> wallets) {
    final sorted = List<WalletEntity>.from(wallets)
      ..sort((a, b) => a.id.compareTo(b.id));
    return sorted.map((w) => '${w.id}:${w.balanceMinor}').join('|');
  }

  static String _txConsistencySignature(List<TransactionEntity> txs) {
    final sortedIds =
        txs
            .map((t) => '${t.id}:${t.amountMinor}:${t.reversedById ?? ''}')
            .toList()
          ..sort();
    return '${txs.length}:${sha256.convert(utf8.encode(sortedIds.join('|')))}';
  }

  Future<Map<String, List<Map<String, dynamic>>>> fetchAllOwnerCollections({
    required String ownerId,
  }) async {
    const maxAttempts = 3;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      final walletsRes = await _transactionRepository.fetchAllWalletsPaginated(
        userId: ownerId,
        pageSize: _pageSize,
      );
      if (walletsRes is Err<List<WalletEntity>>) {
        throw AppException(
          code: walletsRes.failure.code,
          message: walletsRes.failure.message,
        );
      }
      final wallets = (walletsRes as Success<List<WalletEntity>>).value;

      if (_onBeforeStage != null) {
        await _onBeforeStage('export_after_wallets');
      }

      final categoriesRes = await _transactionRepository
          .fetchAllCategoriesPaginated(userId: ownerId, pageSize: _pageSize);
      if (categoriesRes is Err<List<CategoryEntity>>) {
        throw AppException(
          code: categoriesRes.failure.code,
          message: categoriesRes.failure.message,
        );
      }
      final categories = (categoriesRes as Success<List<CategoryEntity>>).value;

      final txRes = await _transactionRepository.fetchAllTransactionsPaginated(
        userId: ownerId,
        pageSize: _pageSize,
      );
      if (txRes is Err<List<TransactionEntity>>) {
        throw AppException(
          code: txRes.failure.code,
          message: txRes.failure.message,
        );
      }
      final transactions = (txRes as Success<List<TransactionEntity>>).value;

      final result = <String, List<Map<String, dynamic>>>{
        BackupCollectionCatalog.wallets: wallets
            .map(_walletEntityToMap)
            .toList(),
        BackupCollectionCatalog.categories: categories
            .map(_categoryEntityToMap)
            .toList(),
        BackupCollectionCatalog.transactions: transactions
            .map(_transactionEntityToMap)
            .toList(),
      };

      for (final entry in _firestoreCollectionByBackupKey.entries) {
        final key = entry.key;
        if (result.containsKey(key)) continue;
        final colDocs = await _fetchCollectionPaginated(
          _userCol(ownerId, entry.value),
        );
        if (key == BackupCollectionCatalog.events) {
          result[key] = colDocs
              .where(
                (d) => d.data()['syncStatus']?.toString() != 'pendingDelete',
              )
              .map((d) => _sanitizeFirestoreDoc(d.id, d.data()))
              .toList();
        } else if (key == BackupCollectionCatalog.documents) {
          result[key] = colDocs.map((d) {
            final map = _sanitizeFirestoreDoc(d.id, d.data());
            final hadLocalFile =
                (map['localAttachmentPath']?.toString().isNotEmpty ?? false) ||
                (map['localAttachmentStorageKey']?.toString().isNotEmpty ??
                    false);
            map.remove('localAttachmentPath');
            if (hadLocalFile) {
              map['localAttachmentOmitted'] = true;
            }
            return map;
          }).toList();
        } else {
          result[key] = colDocs
              .map((d) => _sanitizeFirestoreDoc(d.id, d.data()))
              .toList();
        }

        if (key == BackupCollectionCatalog.vehicles) {
          final maintList = <Map<String, dynamic>>[];
          for (final vDoc in colDocs) {
            final mDocs = await _fetchCollectionPaginated(
              vDoc.reference.collection('maintenances'),
            );
            for (final mDoc in mDocs) {
              final mMap = _sanitizeFirestoreDoc(mDoc.id, mDoc.data());
              mMap['vehicleId'] = vDoc.id;
              maintList.add(mMap);
            }
          }
          result[BackupCollectionCatalog.vehicleMaintenances] = maintList;
        }

        if (key == BackupCollectionCatalog.personalFunds) {
          final contribs = <Map<String, dynamic>>[];
          final expenses = <Map<String, dynamic>>[];
          final audits = <Map<String, dynamic>>[];
          for (final fDoc in colDocs) {
            final cDocs = await _fetchCollectionPaginated(
              fDoc.reference.collection('contributions'),
            );
            for (final cDoc in cDocs) {
              final cMap = _sanitizeFirestoreDoc(cDoc.id, cDoc.data());
              cMap['fundId'] = fDoc.id;
              contribs.add(cMap);
            }
            final eDocs = await _fetchCollectionPaginated(
              fDoc.reference.collection('expenses'),
            );
            for (final eDoc in eDocs) {
              final eMap = _sanitizeFirestoreDoc(eDoc.id, eDoc.data());
              eMap['fundId'] = fDoc.id;
              expenses.add(eMap);
            }
            final aDocs = await _fetchCollectionPaginated(
              fDoc.reference.collection('fund_audits'),
            );
            for (final aDoc in aDocs) {
              final aMap = _sanitizeFirestoreDoc(aDoc.id, aDoc.data());
              aMap['fundId'] = fDoc.id;
              audits.add(aMap);
            }
          }
          result[BackupCollectionCatalog.fundContributions] = contribs;
          result[BackupCollectionCatalog.fundExpenses] = expenses;
          result[BackupCollectionCatalog.fundAudits] = audits;
        }
      }

      if (_onBeforeStage != null) {
        await _onBeforeStage('export_after_collections');
      }

      // Bounded consistency verification: ensure wallets & transactions did not
      // mutate between the start and end of the snapshot read.
      final verifyWalletsRes = await _transactionRepository
          .fetchAllWalletsPaginated(userId: ownerId, pageSize: _pageSize);
      final verifyTxRes = await _transactionRepository
          .fetchAllTransactionsPaginated(userId: ownerId, pageSize: _pageSize);
      final walletsStable =
          verifyWalletsRes is Success<List<WalletEntity>> &&
          _walletConsistencySignature(wallets) ==
              _walletConsistencySignature(verifyWalletsRes.value);
      final txsStable =
          verifyTxRes is Success<List<TransactionEntity>> &&
          _txConsistencySignature(transactions) ==
              _txConsistencySignature(verifyTxRes.value);

      if (walletsStable && txsStable) {
        return BackupArchiveCodec.sanitizeCollectionsForExport(
          ownerId: ownerId,
          collections: result,
        );
      }

      if (attempt == maxAttempts) {
        throw const AppException(
          code: 'CONFLICT_FAILURE',
          message:
              'Dữ liệu đang thay đổi liên tục khi xuất sao lưu. Vui lòng thử lại.',
        );
      }
    }
    throw const AppException(
      code: 'CONFLICT_FAILURE',
      message:
          'Dữ liệu đang thay đổi liên tục khi xuất sao lưu. Vui lòng thử lại.',
    );
  }

  Future<BackupOwnerDataSummary> loadOwnerSummary({
    required String ownerId,
  }) async {
    final collections = await fetchAllOwnerCollections(ownerId: ownerId);
    final counts = <String, int>{
      for (final entry in collections.entries) entry.key: entry.value.length,
    };
    return BackupOwnerDataSummary(
      ownerId: ownerId,
      countsByCollection: counts,
      loadedAt: DateTime.now().toUtc(),
    );
  }

  static bool _isImmutableVerifiedBankTx(
    TransactionEntity tx, [
    Map<String, dynamic>? rawData,
  ]) {
    final verStatusUpper =
        (tx.verificationStatus ??
                rawData?['verificationStatus']?.toString() ??
                '')
            .toUpperCase();
    final rawVerLower = (rawData?['verification']?.toString() ?? '')
        .toLowerCase();
    final rawSource = rawData?['sourceKind']?.toString() ?? '';
    return tx.verification == TransactionVerification.verified ||
        rawVerLower == 'verified' ||
        rawVerLower == 'verifiedbybank' ||
        rawVerLower == 'verified_by_bank' ||
        verStatusUpper == 'VERIFIED' ||
        verStatusUpper == 'VERIFIEDBYBANK' ||
        verStatusUpper == 'VERIFIED_BY_BANK' ||
        tx.sourceKind == TransactionSourceKind.bankWebhook ||
        tx.sourceKind == TransactionSourceKind.bankApi ||
        rawSource == 'bankWebhook' ||
        rawSource == 'bankApi';
  }

  static bool _hasForgedBankProvenance(Map<String, dynamic> raw) {
    final ver = (raw['verification']?.toString() ?? '').trim().toLowerCase();
    final verStatus = (raw['verificationStatus']?.toString() ?? '')
        .trim()
        .toUpperCase();
    final src = (raw['sourceKind']?.toString() ?? '').trim();
    return ver == 'verified' ||
        ver == 'verifiedbybank' ||
        ver == 'verified_by_bank' ||
        verStatus == 'VERIFIED' ||
        verStatus == 'VERIFIEDBYBANK' ||
        verStatus == 'VERIFIED_BY_BANK' ||
        src == 'bankWebhook' ||
        src == 'bankApi';
  }

  /// Dry-run validation and deterministic planning BEFORE mutating any Firestore document.
  Future<BackupRestorePlan> buildDryRunRestorePlan({
    required String targetUserId,
    required BackupArchivePreview preview,
    required BackupRestoreMode mode,
    required bool explicitReplaceConfirmation,
  }) async {
    if (mode == BackupRestoreMode.replaceConfirmed &&
        !explicitReplaceConfirmation) {
      throw StateError('Chế độ ghi đè yêu cầu người dùng xác nhận tường minh.');
    }
    final built = await _buildDryRunPlanInternal(
      targetUserId: targetUserId,
      preview: preview,
      mode: mode,
      explicitReplaceConfirmation: explicitReplaceConfirmation,
    );
    return built.plan;
  }

  Future<_InternalRestorePlan> _buildDryRunPlanInternal({
    required String targetUserId,
    required BackupArchivePreview preview,
    required BackupRestoreMode mode,
    required bool explicitReplaceConfirmation,
  }) async {
    if (mode == BackupRestoreMode.replaceConfirmed &&
        !explicitReplaceConfirmation) {
      throw StateError('Chế độ ghi đè yêu cầu người dùng xác nhận tường minh.');
    }

    if (!preview.checksumVerified) {
      throw const AppException(
        code: 'VALIDATION_FAILURE',
        message: 'Bản sao lưu chưa được xác thực toàn vẹn SHA-256.',
      );
    }
    if (preview.schemaVersion < BackupArchiveCodec.minSupportedSchemaVersion ||
        preview.schemaVersion > BackupArchiveCodec.currentSchemaVersion) {
      throw AppException(
        code: 'VALIDATION_FAILURE',
        message:
            'Phiên bản schema sao lưu v${preview.schemaVersion} không được hỗ trợ.',
      );
    }

    final scopedCollections = <String>{
      ...preview.scopedCollectionKeys,
      for (final entry in preview.collections.entries)
        if (entry.value.isNotEmpty) entry.key,
    };

    final existingWalletsRes = await _transactionRepository
        .fetchAllWalletsPaginated(userId: targetUserId, pageSize: _pageSize);
    if (existingWalletsRes is Err<List<WalletEntity>>) {
      throw AppException(
        code: existingWalletsRes.failure.code,
        message: existingWalletsRes.failure.message,
      );
    }
    final existingWallets =
        (existingWalletsRes as Success<List<WalletEntity>>).value;
    final existingWalletsById = <String, WalletEntity>{
      for (final w in existingWallets) w.id: w,
    };

    final existingTxRes = await _transactionRepository
        .fetchAllTransactionsPaginated(
          userId: targetUserId,
          pageSize: _pageSize,
        );
    if (existingTxRes is Err<List<TransactionEntity>>) {
      throw AppException(
        code: existingTxRes.failure.code,
        message: existingTxRes.failure.message,
      );
    }
    final existingTxs =
        (existingTxRes as Success<List<TransactionEntity>>).value;
    final existingTxById = <String, TransactionEntity>{
      for (final tx in existingTxs) tx.id: tx,
    };
    final rawExistingTxDocs = await _fetchCollectionPaginated(
      _userCol(targetUserId, 'transactions'),
    );
    final rawExistingTxById = <String, Map<String, dynamic>>{
      for (final d in rawExistingTxDocs) d.id: d.data(),
    };
    final immutableVerifiedTxIds = <String>{};
    final verifiedProtectedWalletIds = <String>{};
    for (final tx in existingTxs) {
      if (_isImmutableVerifiedBankTx(tx, rawExistingTxById[tx.id])) {
        immutableVerifiedTxIds.add(tx.id);
        if (tx.walletId.isNotEmpty) {
          verifiedProtectedWalletIds.add(tx.walletId);
        }
        if (tx.targetWalletId != null && tx.targetWalletId!.isNotEmpty) {
          verifiedProtectedWalletIds.add(tx.targetWalletId!);
        }
      }
    }

    final archiveTag = preview.archiveSha256.length >= 6
        ? preview.archiveSha256.substring(0, 6)
        : 'imp';
    final importSessionId =
        'imp_${DateTime.now().microsecondsSinceEpoch}_$archiveTag';

    String mapDocId(String colKey, String origId, int index) {
      final cleanOrig = origId.trim();
      if (mode != BackupRestoreMode.importAsNew) {
        return cleanOrig.isNotEmpty ? cleanOrig : 'restored_${colKey}_$index';
      }
      return cleanOrig.isNotEmpty
          ? 'imp_${archiveTag}_$cleanOrig'
          : 'imp_${archiveTag}_${colKey}_$index';
    }

    // 1. Parse wallets & build deterministic wallet ID remap.
    final rawWallets =
        preview.collections[BackupCollectionCatalog.wallets] ??
        const <Map<String, dynamic>>[];
    final walletIdMap = <String, String>{};
    final incomingWallets = <_IncomingWalletSpec>[];
    final seenWalletTargets = <String>{};
    for (var i = 0; i < rawWallets.length; i++) {
      final w = rawWallets[i];
      final rawBal = w['balanceMinor'];
      if (rawBal != null && (rawBal is! num || !rawBal.isFinite)) {
        throw AppException(
          code: 'VALIDATION_FAILURE',
          message: 'Số dư ví "${w['id'] ?? i}" trong bản sao lưu không hợp lệ.',
        );
      }
      final origId = (w['id'] ?? '').toString().trim();
      final mappedId = mapDocId(BackupCollectionCatalog.wallets, origId, i);
      if (!seenWalletTargets.add(mappedId)) {
        throw AppException(
          code: 'VALIDATION_FAILURE',
          message: 'Bản sao lưu chứa trùng lặp mã ví "$mappedId".',
        );
      }
      if (origId.isNotEmpty) {
        walletIdMap[origId] = mappedId;
      }
      walletIdMap[mappedId] = mappedId;
      incomingWallets.add(
        _IncomingWalletSpec(
          origId: origId.isNotEmpty ? origId : mappedId,
          targetId: mappedId,
          name: (w['name'] ?? 'Ví khôi phục').toString().trim().isEmpty
              ? 'Ví khôi phục'
              : (w['name'] ?? 'Ví khôi phục').toString().trim(),
          type: _parseWalletType((w['type'] ?? 'cash').toString()),
          recordedBalanceMinor: (rawBal as num?)?.toInt() ?? 0,
          hasRecordedBalance: w.containsKey('balanceMinor'),
          bankCode: w['bankCode']?.toString(),
          maskedAccount: w['maskedAccount']?.toString(),
          creditLimitMinor: (w['creditLimitMinor'] as num?)?.toInt(),
          isEstimatedBalance: (w['isEstimatedBalance'] as bool?) ?? true,
          raw: w,
        ),
      );
    }

    String resolveWalletId(String? origWalletId) {
      final clean = (origWalletId ?? '').trim();
      if (clean.isEmpty) {
        if (incomingWallets.isNotEmpty) return incomingWallets.first.targetId;
        if (existingWallets.isNotEmpty) return existingWallets.first.id;
        return mode == BackupRestoreMode.importAsNew
            ? 'imp_${archiveTag}_wallet_cash_default'
            : 'wallet_cash_default';
      }
      return walletIdMap[clean] ??
          (mode == BackupRestoreMode.importAsNew
              ? 'imp_${archiveTag}_$clean'
              : clean);
    }

    // 2. Parse transactions, validate amounts & foreign keys (`walletId` AND `targetWalletId`),
    //    and normalize provenance (no forged bank claims!).
    final rawTxs =
        preview.collections[BackupCollectionCatalog.transactions] ??
        const <Map<String, dynamic>>[];
    final enforceStrictWalletRefs =
        rawWallets.isNotEmpty || preview.schemaVersion >= 3;

    bool isKnownWalletRef(String wId) {
      if (wId.isEmpty) return true;
      if (walletIdMap.containsKey(wId)) return true;
      if (mode != BackupRestoreMode.replaceConfirmed &&
          existingWalletsById.containsKey(wId)) {
        return true;
      }
      return false;
    }

    if (rawTxs.isNotEmpty) {
      for (var i = 0; i < rawTxs.length; i++) {
        final raw = rawTxs[i];
        final amountMinor =
            ((raw['amountMinor'] ?? raw['amount']) as num?)?.toInt() ?? 0;
        if (amountMinor <= 0) {
          throw AppException(
            code: 'VALIDATION_FAILURE',
            message:
                'Giao dịch "${raw['id'] ?? i}" có số tiền không hợp lệ ($amountMinor).',
          );
        }

        final kind = _parseTransactionKind(
          (raw['kind'] ?? 'expense').toString(),
        );
        final rawWalletId = (raw['walletId'] ?? '').toString().trim();
        final rawTargetWalletId = (raw['targetWalletId'] ?? '')
            .toString()
            .trim();

        if (enforceStrictWalletRefs && !isKnownWalletRef(rawWalletId)) {
          throw AppException(
            code: 'VALIDATION_FAILURE',
            message:
                'Bản sao lưu không nhất quán: giao dịch "${raw['id'] ?? i}" tham chiếu ví "$rawWalletId" không tồn tại.',
          );
        }
        if (enforceStrictWalletRefs && !isKnownWalletRef(rawTargetWalletId)) {
          throw AppException(
            code: 'VALIDATION_FAILURE',
            message:
                'Bản sao lưu không nhất quán: giao dịch "${raw['id'] ?? i}" tham chiếu ví đích "$rawTargetWalletId" không tồn tại.',
          );
        }
        if (kind == TransactionKind.transfer ||
            kind == TransactionKind.creditCardPayment) {
          if (rawTargetWalletId.isEmpty) {
            throw AppException(
              code: 'VALIDATION_FAILURE',
              message:
                  'Giao dịch chuyển/trả thẻ "${raw['id'] ?? i}" thiếu targetWalletId.',
            );
          }
          if (resolveWalletId(rawWalletId) ==
              resolveWalletId(rawTargetWalletId)) {
            throw AppException(
              code: 'VALIDATION_FAILURE',
              message:
                  'Giao dịch chuyển/trả thẻ "${raw['id'] ?? i}" có ví nguồn trùng ví đích.',
            );
          }
        }
      }
    }

    // Validate budgets, vehicles, funds, and foreign wallet references in other collections.
    final rawBudgets =
        preview.collections[BackupCollectionCatalog.budgets] ??
        const <Map<String, dynamic>>[];
    for (var i = 0; i < rawBudgets.length; i++) {
      final limit = (rawBudgets[i]['limitMinor'] as num?)?.toInt() ?? 0;
      if (limit <= 0) {
        throw AppException(
          code: 'VALIDATION_FAILURE',
          message:
              'Ngân sách "${rawBudgets[i]['categoryName'] ?? i}" có hạn mức <= 0.',
        );
      }
    }

    final incomingVehicleIds = <String>{};
    final rawVehicles =
        preview.collections[BackupCollectionCatalog.vehicles] ??
        const <Map<String, dynamic>>[];
    for (var i = 0; i < rawVehicles.length; i++) {
      final origId = (rawVehicles[i]['id'] ?? '').toString().trim();
      final mapped = mapDocId(BackupCollectionCatalog.vehicles, origId, i);
      if (origId.isNotEmpty) incomingVehicleIds.add(origId);
      incomingVehicleIds.add(mapped);
    }
    final liveVehicleIds = mode == BackupRestoreMode.replaceConfirmed
        ? const <String>{}
        : <String>{
            for (final d in await _fetchCollectionPaginated(
              _userCol(targetUserId, 'vehicles'),
            ))
              d.id,
          };
    final rawMaintenances =
        preview.collections[BackupCollectionCatalog.vehicleMaintenances] ??
        const <Map<String, dynamic>>[];
    for (var i = 0; i < rawMaintenances.length; i++) {
      final vId = (rawMaintenances[i]['vehicleId'] ?? '').toString().trim();
      if (vId.isEmpty ||
          (!incomingVehicleIds.contains(vId) &&
              !liveVehicleIds.contains(vId))) {
        throw AppException(
          code: 'VALIDATION_FAILURE',
          message:
              'Bản ghi bảo dưỡng "${rawMaintenances[i]['id'] ?? i}" tham chiếu vehicleId "$vId" không hợp lệ.',
        );
      }
    }

    final incomingFundIds = <String>{};
    final rawFunds =
        preview.collections[BackupCollectionCatalog.personalFunds] ??
        const <Map<String, dynamic>>[];
    for (var i = 0; i < rawFunds.length; i++) {
      final origId = (rawFunds[i]['id'] ?? '').toString().trim();
      final mapped = mapDocId(BackupCollectionCatalog.personalFunds, origId, i);
      if (origId.isNotEmpty) incomingFundIds.add(origId);
      incomingFundIds.add(mapped);
    }
    final liveFundIds = mode == BackupRestoreMode.replaceConfirmed
        ? const <String>{}
        : <String>{
            for (final d in await _fetchCollectionPaginated(
              _userCol(targetUserId, 'personal_funds'),
            ))
              d.id,
          };
    for (final fundSubKey in const [
      BackupCollectionCatalog.fundContributions,
      BackupCollectionCatalog.fundExpenses,
      BackupCollectionCatalog.fundAudits,
    ]) {
      final rows = preview.collections[fundSubKey] ?? const [];
      for (var i = 0; i < rows.length; i++) {
        final fId = (rows[i]['fundId'] ?? '').toString().trim();
        if (fId.isEmpty ||
            (!incomingFundIds.contains(fId) && !liveFundIds.contains(fId))) {
          throw AppException(
            code: 'VALIDATION_FAILURE',
            message:
                'Bản ghi quỹ "$fundSubKey/${rows[i]['id'] ?? i}" tham chiếu fundId "$fId" không hợp lệ.',
          );
        }
        if (fundSubKey == BackupCollectionCatalog.fundContributions &&
            enforceStrictWalletRefs) {
          final srcW = (rows[i]['sourceWalletId'] ?? '').toString().trim();
          if (srcW.isNotEmpty && !isKnownWalletRef(srcW)) {
            throw AppException(
              code: 'VALIDATION_FAILURE',
              message:
                  'Khoản nạp quỹ "${rows[i]['id'] ?? i}" tham chiếu ví nguồn "$srcW" không tồn tại.',
            );
          }
        }
      }
    }

    if (enforceStrictWalletRefs) {
      for (final ba
          in preview.collections[BackupCollectionCatalog.bankAccounts] ??
              const []) {
        final wId = (ba['walletId'] ?? '').toString().trim();
        if (wId.isNotEmpty && !isKnownWalletRef(wId)) {
          throw AppException(
            code: 'VALIDATION_FAILURE',
            message:
                'Tài khoản ngân hàng "${ba['id'] ?? ''}" tham chiếu ví "$wId" không tồn tại.',
          );
        }
      }
      for (final ai
          in preview.collections[BackupCollectionCatalog
                  .aiPersonalizationRules] ??
              const []) {
        final wId = (ai['preferredWalletId'] ?? '').toString().trim();
        if (wId.isNotEmpty && !isKnownWalletRef(wId)) {
          throw AppException(
            code: 'VALIDATION_FAILURE',
            message:
                'Quy tắc AI "${ai['id'] ?? ''}" tham chiếu ví "$wId" không tồn tại.',
          );
        }
      }
    }

    final txIdMap = <String, String>{};
    for (var i = 0; i < rawTxs.length; i++) {
      final raw = rawTxs[i];
      final origId = (raw['id'] ?? '').toString().trim();
      final kind = _parseTransactionKind((raw['kind'] ?? 'expense').toString());
      final revOf = raw['reversalOfId']?.toString().trim();
      if (kind != TransactionKind.reversal && origId.isNotEmpty) {
        txIdMap[origId] = mapDocId(
          BackupCollectionCatalog.transactions,
          origId,
          i,
        );
      } else if (kind == TransactionKind.reversal &&
          origId.isNotEmpty &&
          (revOf == null || revOf.isEmpty)) {
        txIdMap[origId] = mapDocId(
          BackupCollectionCatalog.transactions,
          origId,
          i,
        );
      }
    }

    final incomingTxs = <_IncomingTxSpec>[];
    var strippedForgedClaims = false;
    for (var i = 0; i < rawTxs.length; i++) {
      final raw = rawTxs[i];
      final origId = (raw['id'] ?? '').toString().trim();
      final kind = _parseTransactionKind((raw['kind'] ?? 'expense').toString());
      final origRevOf = raw['reversalOfId']?.toString().trim();
      final mappedRevOf = (origRevOf != null && origRevOf.isNotEmpty)
          ? (txIdMap[origRevOf] ??
                (mode == BackupRestoreMode.importAsNew
                    ? 'imp_${archiveTag}_$origRevOf'
                    : origRevOf))
          : null;

      late final String targetTxId;
      if (kind == TransactionKind.reversal &&
          mappedRevOf != null &&
          origId == 'rev_$origRevOf') {
        targetTxId = 'rev_$mappedRevOf';
      } else if (origId.isNotEmpty && txIdMap.containsKey(origId)) {
        targetTxId = txIdMap[origId]!;
      } else {
        targetTxId = mapDocId(BackupCollectionCatalog.transactions, origId, i);
      }
      if (origId.isNotEmpty) {
        txIdMap[origId] = targetTxId;
      }

      final mappedWalletId = resolveWalletId(raw['walletId']?.toString());
      final rawTargetWallet = raw['targetWalletId']?.toString().trim();
      final mappedTargetWalletId =
          (rawTargetWallet != null && rawTargetWallet.isNotEmpty)
          ? resolveWalletId(rawTargetWallet)
          : null;

      // Never restore forged bank verification or bank webhook/API claims from user archives.
      final hasForgedBankClaim = _hasForgedBankProvenance(raw);
      if (hasForgedBankClaim) {
        strippedForgedClaims = true;
      }
      final rawParsedVer = _parseVerification(raw['verification']?.toString());
      final isProvisionalNonBank =
          !hasForgedBankClaim &&
          raw['ledgerApplied'] == false &&
          (rawParsedVer == TransactionVerification.provisional ||
              rawParsedVer == TransactionVerification.needsReview ||
              rawParsedVer == TransactionVerification.rejected);
      final normalizedVerification = isProvisionalNonBank
          ? rawParsedVer
          : TransactionVerification.userConfirmed;
      final normalizedSourceKind = TransactionSourceKind.manual;
      final normalizedVerificationStatus =
          LedgerVerificationStatuses.fromVerification(normalizedVerification);
      final normalizedLedgerApplied = !isProvisionalNonBank;

      final direction = _resolveDirection(
        kind: kind,
        rawDirection: raw['direction']?.toString(),
      );
      final amountMinor =
          ((raw['amountMinor'] ?? raw['amount']) as num?)?.toInt() ?? 0;
      final splitLines = _parseSplitLines(raw['splitLines']);

      incomingTxs.add(
        _IncomingTxSpec(
          origId: origId,
          targetId: targetTxId,
          mappedWalletId: mappedWalletId,
          mappedTargetWalletId: mappedTargetWalletId,
          mappedReversalOfId: mappedRevOf,
          categoryId: raw['categoryId']?.toString(),
          categoryName: (raw['categoryName'] ?? 'Chi tiêu khác').toString(),
          kind: kind,
          direction: direction,
          amountMinor: amountMinor,
          merchant: (raw['merchant'] ?? '').toString(),
          note: raw['note']?.toString(),
          occurredAt:
              _parseDateTime(raw['occurredAt']) ?? DateTime.now().toUtc(),
          sourceKind: normalizedSourceKind,
          verification: normalizedVerification,
          verificationStatus: normalizedVerificationStatus,
          isRefund: raw['isRefund'] == true,
          isVehicleMaintenanceHint: raw['isVehicleMaintenanceHint'] == true,
          isRecurringCandidate: raw['isRecurringCandidate'] == true,
          splitLines: splitLines,
          balanceAfterMinor: (raw['balanceAfterMinor'] as num?)?.toInt(),
          observedBalanceMinor: null,
          referenceCode: null,
          bankCode: raw['bankCode']?.toString(),
          accountMasked: raw['accountMasked']?.toString(),
          counterpartyDisplay: raw['counterpartyDisplay']?.toString(),
          externalTransactionId: null,
          connectionId: null,
          sourceProvider: null,
          reconciliationStatus: null,
          sourceEventKey: null,
          receivedAt: null,
          ledgerApplied: normalizedLedgerApplied,
          raw: raw,
        ),
      );
    }

    // 3. For legacy v1/v2 archives missing `wallets`, synthesize referenced wallets safely.
    final knownIncomingWalletIds = <String>{
      for (final w in incomingWallets) w.targetId,
    };
    if (!enforceStrictWalletRefs) {
      for (final tx in incomingTxs) {
        for (final wId in [tx.mappedWalletId, tx.mappedTargetWalletId]) {
          if (wId == null || wId.isEmpty) continue;
          if (!knownIncomingWalletIds.contains(wId) &&
              !existingWalletsById.containsKey(wId)) {
            knownIncomingWalletIds.add(wId);
            incomingWallets.add(
              _IncomingWalletSpec(
                origId: wId,
                targetId: wId,
                name: tx.raw['walletName']?.toString().trim().isNotEmpty == true
                    ? tx.raw['walletName'].toString().trim()
                    : (wId.contains('wallet_cash_default')
                          ? 'Ví tiền mặt'
                          : 'Ví khôi phục'),
                type: WalletType.cash,
                recordedBalanceMinor: 0,
                hasRecordedBalance: false,
                raw: const <String, dynamic>{},
              ),
            );
          }
        }
      }
    }

    final incomingTxByTargetId = <String, _IncomingTxSpec>{
      for (final t in incomingTxs) t.targetId: t,
    };
    final incomingTxIdSet = <String>{for (final t in incomingTxs) t.targetId};

    // 4. Compute deterministic balance deltas for replay & reconciliation.
    final pendingDeltaByWallet = <String, int>{};
    final allIncomingDeltaByWallet = <String, int>{};

    void accumulateDelta(Map<String, int> targetMap, _IncomingTxSpec tx) {
      if (!tx.ledgerApplied || tx.amountMinor <= 0) return;
      if (tx.kind == TransactionKind.transfer ||
          tx.kind == TransactionKind.creditCardPayment) {
        targetMap[tx.mappedWalletId] =
            (targetMap[tx.mappedWalletId] ?? 0) - tx.amountMinor;
        if (tx.mappedTargetWalletId != null &&
            tx.mappedTargetWalletId!.isNotEmpty) {
          targetMap[tx.mappedTargetWalletId!] =
              (targetMap[tx.mappedTargetWalletId!] ?? 0) + tx.amountMinor;
        }
      } else if (tx.kind == TransactionKind.income) {
        targetMap[tx.mappedWalletId] =
            (targetMap[tx.mappedWalletId] ?? 0) + tx.amountMinor;
      } else if (tx.kind == TransactionKind.expense) {
        targetMap[tx.mappedWalletId] =
            (targetMap[tx.mappedWalletId] ?? 0) - tx.amountMinor;
      } else if (tx.kind == TransactionKind.reversal) {
        final origInBackup = tx.mappedReversalOfId != null
            ? incomingTxByTargetId[tx.mappedReversalOfId!]
            : null;
        final origExisting = tx.mappedReversalOfId != null
            ? existingTxById[tx.mappedReversalOfId!]
            : null;
        final isTransferReversal =
            (tx.mappedTargetWalletId != null &&
                tx.mappedTargetWalletId!.isNotEmpty) ||
            origInBackup?.kind == TransactionKind.transfer ||
            origInBackup?.kind == TransactionKind.creditCardPayment ||
            origExisting?.kind == TransactionKind.transfer ||
            origExisting?.kind == TransactionKind.creditCardPayment;

        if (isTransferReversal) {
          final revTarget =
              tx.mappedTargetWalletId ??
              origInBackup?.mappedTargetWalletId ??
              origExisting?.targetWalletId;
          targetMap[tx.mappedWalletId] =
              (targetMap[tx.mappedWalletId] ?? 0) + tx.amountMinor;
          if (revTarget != null && revTarget.isNotEmpty) {
            targetMap[revTarget] = (targetMap[revTarget] ?? 0) - tx.amountMinor;
          }
        } else {
          final delta = tx.direction == 'credit'
              ? tx.amountMinor
              : -tx.amountMinor;
          targetMap[tx.mappedWalletId] =
              (targetMap[tx.mappedWalletId] ?? 0) + delta;
        }
      }
    }

    for (final tx in incomingTxs) {
      accumulateDelta(allIncomingDeltaByWallet, tx);
      if (!existingTxById.containsKey(tx.targetId)) {
        accumulateDelta(pendingDeltaByWallet, tx);
      }
    }

    // Preserved immutable server-verified bank transactions not in backup archive
    // must be reflected in reconciled target balances when a live wallet is kept/replaced.
    final preservedVerifiedDeltaByWallet = <String, int>{};
    for (final tx in existingTxs) {
      if (!immutableVerifiedTxIds.contains(tx.id)) continue;
      if (incomingTxIdSet.contains(tx.id)) continue;
      if (!tx.ledgerApplied || tx.amountMinor <= 0) continue;
      if (tx.kind == TransactionKind.transfer ||
          tx.kind == TransactionKind.creditCardPayment) {
        preservedVerifiedDeltaByWallet[tx.walletId] =
            (preservedVerifiedDeltaByWallet[tx.walletId] ?? 0) - tx.amountMinor;
        if (tx.targetWalletId != null && tx.targetWalletId!.isNotEmpty) {
          preservedVerifiedDeltaByWallet[tx.targetWalletId!] =
              (preservedVerifiedDeltaByWallet[tx.targetWalletId!] ?? 0) +
              tx.amountMinor;
        }
      } else if (tx.kind == TransactionKind.income) {
        preservedVerifiedDeltaByWallet[tx.walletId] =
            (preservedVerifiedDeltaByWallet[tx.walletId] ?? 0) + tx.amountMinor;
      } else if (tx.kind == TransactionKind.expense) {
        preservedVerifiedDeltaByWallet[tx.walletId] =
            (preservedVerifiedDeltaByWallet[tx.walletId] ?? 0) - tx.amountMinor;
      } else if (tx.kind == TransactionKind.reversal) {
        final origExisting = tx.reversalOfId != null
            ? existingTxById[tx.reversalOfId!]
            : null;
        final isTrRev =
            (tx.targetWalletId != null && tx.targetWalletId!.isNotEmpty) ||
            origExisting?.kind == TransactionKind.transfer ||
            origExisting?.kind == TransactionKind.creditCardPayment;
        if (isTrRev) {
          final revTarget = tx.targetWalletId ?? origExisting?.targetWalletId;
          preservedVerifiedDeltaByWallet[tx.walletId] =
              (preservedVerifiedDeltaByWallet[tx.walletId] ?? 0) +
              tx.amountMinor;
          if (revTarget != null && revTarget.isNotEmpty) {
            preservedVerifiedDeltaByWallet[revTarget] =
                (preservedVerifiedDeltaByWallet[revTarget] ?? 0) -
                tx.amountMinor;
          }
        } else {
          final delta = tx.direction == 'credit'
              ? tx.amountMinor
              : -tx.amountMinor;
          preservedVerifiedDeltaByWallet[tx.walletId] =
              (preservedVerifiedDeltaByWallet[tx.walletId] ?? 0) + delta;
        }
      }
    }

    final reconciledBalanceByWallet = <String, int>{};
    for (final w in incomingWallets) {
      if (mode == BackupRestoreMode.replaceConfirmed) {
        final baseBalance = w.hasRecordedBalance
            ? w.recordedBalanceMinor
            : (allIncomingDeltaByWallet[w.targetId] ?? 0);
        final preservedDelta = preservedVerifiedDeltaByWallet[w.targetId] ?? 0;
        reconciledBalanceByWallet[w.targetId] = baseBalance + preservedDelta;
      } else {
        final existingWallet = existingWalletsById[w.targetId];
        if (w.hasRecordedBalance) {
          reconciledBalanceByWallet[w.targetId] = w.recordedBalanceMinor;
        } else {
          reconciledBalanceByWallet[w.targetId] =
              (existingWallet?.balanceMinor ?? 0) +
              (pendingDeltaByWallet[w.targetId] ?? 0);
        }
      }
    }

    final otherCollectionsOrder = <String>[
      BackupCollectionCatalog.categories,
      BackupCollectionCatalog.calendars,
      BackupCollectionCatalog.budgets,
      BackupCollectionCatalog.tasks,
      BackupCollectionCatalog.events,
      BackupCollectionCatalog.vehicles,
      BackupCollectionCatalog.vehicleMaintenances,
      BackupCollectionCatalog.bills,
      BackupCollectionCatalog.notes,
      BackupCollectionCatalog.personalFunds,
      BackupCollectionCatalog.fundContributions,
      BackupCollectionCatalog.fundExpenses,
      BackupCollectionCatalog.fundAudits,
      BackupCollectionCatalog.documents,
      BackupCollectionCatalog.groceryItems,
      BackupCollectionCatalog.mealPlans,
      BackupCollectionCatalog.utilityReadings,
      BackupCollectionCatalog.homeContracts,
      BackupCollectionCatalog.subscriptionsWarranties,
      BackupCollectionCatalog.habits,
      BackupCollectionCatalog.wellnessDaily,
      BackupCollectionCatalog.giftLedger,
      BackupCollectionCatalog.packingItems,
      BackupCollectionCatalog.automationRules,
      BackupCollectionCatalog.merchantRules,
      BackupCollectionCatalog.aiPersonalizationRules,
      BackupCollectionCatalog.bankAccounts,
    ];

    final totalPlannedUnits =
        incomingWallets.length +
        incomingTxs.length +
        otherCollectionsOrder.fold<int>(
          0,
          (acc, k) => acc + (preview.collections[k]?.length ?? 0),
        );

    final plan = BackupRestorePlan(
      targetUserId: targetUserId,
      mode: mode,
      importSessionId: importSessionId,
      scopedCollections: Set<String>.unmodifiable(scopedCollections),
      reconciledBalanceByWallet: Map<String, int>.unmodifiable(
        reconciledBalanceByWallet,
      ),
      immutableVerifiedTxIds: Set<String>.unmodifiable(immutableVerifiedTxIds),
      verifiedProtectedWalletIds: Set<String>.unmodifiable(
        verifiedProtectedWalletIds,
      ),
      plannedWriteUnits: totalPlannedUnits,
    );

    return _InternalRestorePlan(
      plan: plan,
      existingWallets: existingWallets,
      existingWalletsById: existingWalletsById,
      existingTxs: existingTxs,
      existingTxById: existingTxById,
      rawExistingTxById: rawExistingTxById,
      immutableVerifiedTxIds: immutableVerifiedTxIds,
      verifiedProtectedWalletIds: verifiedProtectedWalletIds,
      incomingWallets: incomingWallets,
      incomingTxs: incomingTxs,
      pendingDeltaByWallet: pendingDeltaByWallet,
      reconciledBalanceByWallet: reconciledBalanceByWallet,
      otherCollectionsOrder: otherCollectionsOrder,
      mapDocId: mapDocId,
      resolveWalletId: resolveWalletId,
      strippedForgedClaims: strippedForgedClaims,
    );
  }

  Future<BackupRestoreExecutionReport> restoreAllOwnerCollections({
    required String targetUserId,
    required BackupArchivePreview preview,
    required BackupRestoreMode mode,
    required bool explicitReplaceConfirmation,
    void Function(BackupExecutionProgress progress)? onProgress,
    bool throwOnWriteRollback = false,
  }) async {
    // Step 1 (DATA-05): Dry-run validation BEFORE touching ANY Firestore records.
    final built = await _buildDryRunPlanInternal(
      targetUserId: targetUserId,
      preview: preview,
      mode: mode,
      explicitReplaceConfirmation: explicitReplaceConfirmation,
    );
    final plan = built.plan;
    final importSessionId = plan.importSessionId;
    final existingWallets = built.existingWallets;
    final existingWalletsById = Map<String, WalletEntity>.from(
      built.existingWalletsById,
    );
    final existingTxs = built.existingTxs;
    final existingTxById = Map<String, TransactionEntity>.from(
      built.existingTxById,
    );
    final immutableVerifiedTxIds = built.immutableVerifiedTxIds;
    final verifiedProtectedWalletIds = built.verifiedProtectedWalletIds;
    final incomingWallets = built.incomingWallets;
    final incomingTxs = built.incomingTxs;
    final pendingDeltaByWallet = built.pendingDeltaByWallet;
    final reconciledBalanceByWallet = built.reconciledBalanceByWallet;
    final otherCollectionsOrder = built.otherCollectionsOrder;
    final mapDocId = built.mapDocId;
    final resolveWalletId = built.resolveWalletId;

    final warnings = <String>[
      ...preview.warnings,
      if (built.strippedForgedClaims)
        'Đã chuẩn hóa giao dịch nhập từ sao lưu về nguồn thủ công (không chấp nhận xác minh ngân hàng giả mạo từ tệp người dùng).',
    ];
    final failureMessages = <String>[];
    final pruneErrors = <String>[];
    final incomingWalletIdSet = <String>{
      for (final w in incomingWallets) w.targetId,
    };
    final incomingTxIdSet = <String>{for (final t in incomingTxs) t.targetId};

    // Step 2 (DATA-05): Capture pre-restore rollback snapshots & concurrencyToken
    // BEFORE mutating a single live document (including checkpoint).
    final preRestoreSnapshot = await _capturePreRestoreSnapshots(
      targetUserId: targetUserId,
      scopedCollections: plan.scopedCollections,
    );
    final concurrencyToken = preRestoreSnapshot.concurrencyToken;

    final rollbackChunkCount = await _persistRollbackSnapshotChunks(
      targetUserId: targetUserId,
      snapshot: preRestoreSnapshot,
    );

    final startedAt = DateTime.now();
    final checkpointRef = _userCol(
      targetUserId,
      'daily_preferences',
    ).doc('backup_restore_checkpoint');
    await checkpointRef.set({
      'id': 'backup_restore_checkpoint',
      'ownerId': targetUserId,
      'importSessionId': importSessionId,
      'mode': mode.code,
      'status': 'staging',
      'archiveSha256': preview.archiveSha256,
      'concurrencyToken': concurrencyToken,
      'scopedCollections': plan.scopedCollections.toList()..sort(),
      'plannedCount': plan.plannedWriteUnits,
      'committedCount': 0,
      'rollbackChunkCount': rollbackChunkCount,
      'startedAt': Timestamp.fromDate(startedAt),
      'updatedAt': Timestamp.fromDate(startedAt),
      'expiresAt': Timestamp.fromDate(startedAt.add(const Duration(days: 7))),
    });

    // Track doc IDs intentionally touched by this restore session for concurrency guard.
    final sessionTouchedTopDocs = <String, Set<String>>{
      'wallets': <String>{},
      'transactions': <String>{},
    };
    final sessionTouchedSubDocs = <String>{};

    // Track per-collection stats from ACTUAL committed writes ONLY.
    final statsAcc = <String, _MutableStats>{};
    _MutableStats statsFor(String colKey) => statsAcc.putIfAbsent(
      colKey,
      () => _MutableStats(colKey, BackupCollectionCatalog.labelFor(colKey)),
    );

    statsFor(BackupCollectionCatalog.wallets).plannedCount =
        incomingWallets.length;
    statsFor(BackupCollectionCatalog.transactions).plannedCount =
        incomingTxs.length;

    for (final colKey in otherCollectionsOrder) {
      final list =
          preview.collections[colKey] ?? const <Map<String, dynamic>>[];
      if (list.isNotEmpty) {
        statsFor(colKey).plannedCount = list.length;
      }
    }

    final totalPlannedUnits = plan.plannedWriteUnits;
    var completedUnits = 0;
    var writeIndex = 0;
    var aborted = false;

    void reportProgress(String label) {
      onProgress?.call(
        BackupExecutionProgress(
          stageLabelVi: label,
          completedUnits: completedUnits,
          totalUnits: totalPlannedUnits,
        ),
      );
    }

    // Step 3: Stage wallets WITHOUT EVER zeroing live wallet balances mid-restore.
    reportProgress('Đang khôi phục ví & tài khoản...');
    for (final w in incomingWallets) {
      if (aborted) break;
      final existingWallet = existingWalletsById[w.targetId];
      final targetBalance = reconciledBalanceByWallet[w.targetId] ?? 0;

      if (mode == BackupRestoreMode.replaceConfirmed) {
        try {
          writeIndex++;
          if (_onBeforeWrite != null) {
            await _onBeforeWrite(
              BackupCollectionCatalog.wallets,
              w.targetId,
              writeIndex,
            );
          }
          sessionTouchedTopDocs['wallets']!.add(w.targetId);
          if (existingWallet != null) {
            if (existingWallet.balanceMinor != targetBalance) {
              await _resetWalletBalanceWithAudit(
                userId: targetUserId,
                wallet: existingWallet,
                targetBalanceMinor: targetBalance,
                operationTag: 'restore_reconcile_${w.targetId}_$writeIndex',
                lastRestoredSessionId: importSessionId,
              );
            }
            await _upsertWalletMetadata(
              userId: targetUserId,
              spec: w,
              lastRestoredSessionId: importSessionId,
            );
            existingWalletsById[w.targetId] = WalletEntity(
              id: existingWallet.id,
              ownerId: existingWallet.ownerId,
              name: w.name,
              type: w.type,
              bankCode: w.bankCode,
              maskedAccount: w.maskedAccount,
              balanceMinor: targetBalance,
              creditLimitMinor: w.creditLimitMinor,
              isEstimatedBalance: w.isEstimatedBalance,
              lastAuditId: existingWallet.lastAuditId,
            );
          } else {
            final createdWallet = await _createMissingWalletDeterministic(
              userId: targetUserId,
              spec: w,
              openingBalanceMinor: targetBalance,
              lastRestoredSessionId: importSessionId,
            );
            existingWalletsById[w.targetId] = createdWallet;
          }
          statsFor(BackupCollectionCatalog.wallets).committedCount++;
        } catch (e) {
          aborted = true;
          failureMessages.add(
            'Gián đoạn khi khôi phục ví "${w.name}": ${_safeErrorMessage(e)}',
          );
        }
        completedUnits++;
        reportProgress(
          'Đang khôi phục ví (${statsFor(BackupCollectionCatalog.wallets).committedCount}/${incomingWallets.length})...',
        );
        continue;
      }

      // `merge` / `importAsNew` mode: preserve existing wallets intact, only create missing.
      final delta = pendingDeltaByWallet[w.targetId] ?? 0;
      final initialBalance = w.hasRecordedBalance
          ? (w.recordedBalanceMinor - delta)
          : 0;
      if (existingWallet != null) {
        statsFor(BackupCollectionCatalog.wallets).skippedCount++;
        completedUnits++;
        continue;
      }

      try {
        writeIndex++;
        if (_onBeforeWrite != null) {
          await _onBeforeWrite(
            BackupCollectionCatalog.wallets,
            w.targetId,
            writeIndex,
          );
        }
        sessionTouchedTopDocs['wallets']!.add(w.targetId);
        final createdWallet = await _createMissingWalletDeterministic(
          userId: targetUserId,
          spec: w,
          openingBalanceMinor: initialBalance,
          lastRestoredSessionId: importSessionId,
        );
        existingWalletsById[w.targetId] = createdWallet;
        statsFor(BackupCollectionCatalog.wallets).committedCount++;
      } catch (e) {
        aborted = true;
        failureMessages.add(
          'Gián đoạn khi tạo ví "${w.name}": ${_safeErrorMessage(e)}',
        );
      }
      completedUnits++;
      reportProgress(
        'Đang khôi phục ví (${statsFor(BackupCollectionCatalog.wallets).committedCount}/${incomingWallets.length})...',
      );
    }

    // Step 4: Replay/stage transactions (Pass 1 = non-reversals; Pass 2 = reversals).
    if (!aborted) {
      reportProgress('Đang khôi phục lịch sử giao dịch...');
    }
    final nonReversals =
        incomingTxs.where((t) => t.kind != TransactionKind.reversal).toList()
          ..sort((a, b) {
            final cmp = a.occurredAt.compareTo(b.occurredAt);
            return cmp != 0 ? cmp : a.targetId.compareTo(b.targetId);
          });

    final reversals =
        incomingTxs.where((t) => t.kind == TransactionKind.reversal).toList()
          ..sort((a, b) {
            final cmp = a.occurredAt.compareTo(b.occurredAt);
            return cmp != 0 ? cmp : a.targetId.compareTo(b.targetId);
          });

    final reversedByPlanMap = <String, String>{
      for (final rev in reversals)
        if (rev.mappedReversalOfId != null &&
            rev.mappedReversalOfId!.isNotEmpty)
          rev.mappedReversalOfId!: rev.targetId,
    };

    if (mode == BackupRestoreMode.replaceConfirmed) {
      for (final tx in [...nonReversals, ...reversals]) {
        if (aborted) break;
        if (immutableVerifiedTxIds.contains(tx.targetId)) {
          warnings.add(
            'Đã giữ nguyên giao dịch ngân hàng xác thực "${tx.targetId}" (không ghi đè từ bản sao lưu).',
          );
          statsFor(BackupCollectionCatalog.transactions).skippedCount++;
          completedUnits++;
          continue;
        }
        try {
          writeIndex++;
          if (_onBeforeWrite != null) {
            await _onBeforeWrite(
              BackupCollectionCatalog.transactions,
              tx.targetId,
              writeIndex,
            );
          }
          sessionTouchedTopDocs['transactions']!.add(tx.targetId);
          final committed = await _writeRestoredTransactionDirect(
            targetUserId: targetUserId,
            tx: tx,
            reversedByIdInPlan: reversedByPlanMap[tx.targetId],
            walletBalanceSnapshot: reconciledBalanceByWallet[tx.mappedWalletId],
            lastRestoredSessionId: importSessionId,
          );
          existingTxById[tx.targetId] = committed;
          statsFor(BackupCollectionCatalog.transactions).committedCount++;
        } catch (e) {
          aborted = true;
          failureMessages.add(
            'Gián đoạn khi khôi phục giao dịch "${tx.targetId}": ${_safeErrorMessage(e)}',
          );
        }
        completedUnits++;
        if (completedUnits % 10 == 0 || completedUnits == totalPlannedUnits) {
          reportProgress(
            'Đang khôi phục giao dịch ($completedUnits/$totalPlannedUnits)...',
          );
        }
      }
    } else {
      for (final tx in nonReversals) {
        if (aborted) break;
        if (existingTxById.containsKey(tx.targetId)) {
          statsFor(BackupCollectionCatalog.transactions).skippedCount++;
          completedUnits++;
          continue;
        }

        try {
          writeIndex++;
          if (_onBeforeWrite != null) {
            await _onBeforeWrite(
              BackupCollectionCatalog.transactions,
              tx.targetId,
              writeIndex,
            );
          }
          sessionTouchedTopDocs['transactions']!.add(tx.targetId);
          sessionTouchedTopDocs['wallets']!.add(tx.mappedWalletId);
          if (tx.mappedTargetWalletId != null &&
              tx.mappedTargetWalletId!.isNotEmpty) {
            sessionTouchedTopDocs['wallets']!.add(tx.mappedTargetWalletId!);
          }

          final committedTx = await _restoreNonReversalTransaction(
            targetUserId: targetUserId,
            tx: tx,
            lastRestoredSessionId: importSessionId,
          );
          existingTxById[tx.targetId] = committedTx;
          statsFor(BackupCollectionCatalog.transactions).committedCount++;
        } catch (e) {
          aborted = true;
          failureMessages.add(
            'Gián đoạn khi khôi phục giao dịch "${tx.targetId}": ${_safeErrorMessage(e)}',
          );
        }
        completedUnits++;
        if (completedUnits % 10 == 0 || completedUnits == totalPlannedUnits) {
          reportProgress(
            'Đang khôi phục giao dịch ($completedUnits/$totalPlannedUnits)...',
          );
        }
      }

      for (final rev in reversals) {
        if (aborted) break;
        if (existingTxById.containsKey(rev.targetId)) {
          statsFor(BackupCollectionCatalog.transactions).skippedCount++;
          completedUnits++;
          continue;
        }

        try {
          writeIndex++;
          if (_onBeforeWrite != null) {
            await _onBeforeWrite(
              BackupCollectionCatalog.transactions,
              rev.targetId,
              writeIndex,
            );
          }
          sessionTouchedTopDocs['transactions']!.add(rev.targetId);
          if (rev.mappedReversalOfId != null &&
              rev.mappedReversalOfId!.isNotEmpty) {
            sessionTouchedTopDocs['transactions']!.add(rev.mappedReversalOfId!);
          }
          sessionTouchedTopDocs['wallets']!.add(rev.mappedWalletId);
          if (rev.mappedTargetWalletId != null &&
              rev.mappedTargetWalletId!.isNotEmpty) {
            sessionTouchedTopDocs['wallets']!.add(rev.mappedTargetWalletId!);
          }

          final committedRev = await _restoreReversalTransaction(
            targetUserId: targetUserId,
            rev: rev,
            existingTxById: existingTxById,
          );
          existingTxById[rev.targetId] = committedRev;
          statsFor(BackupCollectionCatalog.transactions).committedCount++;
        } catch (e) {
          aborted = true;
          failureMessages.add(
            'Gián đoạn khi khôi phục đảo bút toán "${rev.targetId}": ${_safeErrorMessage(e)}',
          );
        }
        completedUnits++;
        if (completedUnits % 10 == 0 || completedUnits == totalPlannedUnits) {
          reportProgress(
            'Đang khôi phục giao dịch ($completedUnits/$totalPlannedUnits)...',
          );
        }
      }
    }

    // Step 5: Restore remaining collections (vehicles before maintenances, funds before subcollections).
    final vehicleIdMap = <String, String>{};
    final fundIdMap = <String, String>{};

    for (final colKey in otherCollectionsOrder) {
      if (aborted) break;
      final rows =
          preview.collections[colKey] ?? const <Map<String, dynamic>>[];
      if (rows.isEmpty) continue;

      reportProgress(
        'Đang khôi phục ${BackupCollectionCatalog.labelFor(colKey).toLowerCase()}...',
      );

      final existingIds = await _loadExistingIdsForCollection(
        userId: targetUserId,
        colKey: colKey,
        vehicleIdMap: vehicleIdMap,
        fundIdMap: fundIdMap,
      );

      for (var i = 0; i < rows.length; i++) {
        if (aborted) break;
        final row = Map<String, dynamic>.from(rows[i]);
        final origId = (row['id'] ?? '').toString().trim();
        final targetId = mapDocId(colKey, origId, i);

        if (colKey == BackupCollectionCatalog.vehicles && origId.isNotEmpty) {
          vehicleIdMap[origId] = targetId;
        }
        if (colKey == BackupCollectionCatalog.personalFunds &&
            origId.isNotEmpty) {
          fundIdMap[origId] = targetId;
        }

        final compositeExistingKey = _compositeKeyForRow(
          colKey: colKey,
          row: row,
          targetDocId: targetId,
          vehicleIdMap: vehicleIdMap,
          fundIdMap: fundIdMap,
        );

        if (mode != BackupRestoreMode.replaceConfirmed &&
            existingIds.contains(compositeExistingKey)) {
          statsFor(colKey).skippedCount++;
          completedUnits++;
          continue;
        }

        try {
          writeIndex++;
          if (_onBeforeWrite != null) {
            await _onBeforeWrite(colKey, targetId, writeIndex);
          }

          if (colKey == BackupCollectionCatalog.vehicleMaintenances) {
            final origVeh = (row['vehicleId'] ?? '').toString().trim();
            final mappedVeh = vehicleIdMap[origVeh] ?? origVeh;
            sessionTouchedSubDocs.add(
              'vehicles/$mappedVeh/maintenances/$targetId',
            );
          } else if (colKey == BackupCollectionCatalog.fundContributions ||
              colKey == BackupCollectionCatalog.fundExpenses ||
              colKey == BackupCollectionCatalog.fundAudits) {
            final origFund = (row['fundId'] ?? '').toString().trim();
            final mappedFund = fundIdMap[origFund] ?? origFund;
            final subName = switch (colKey) {
              BackupCollectionCatalog.fundContributions => 'contributions',
              BackupCollectionCatalog.fundExpenses => 'expenses',
              _ => 'fund_audits',
            };
            sessionTouchedSubDocs.add(
              'personal_funds/$mappedFund/$subName/$targetId',
            );
          } else {
            final colName = _firestoreCollectionByBackupKey[colKey];
            if (colName != null) {
              sessionTouchedTopDocs
                  .putIfAbsent(colName, () => <String>{})
                  .add(targetId);
            }
          }

          await _writeGenericCollectionDoc(
            targetUserId: targetUserId,
            colKey: colKey,
            targetDocId: targetId,
            rawRow: row,
            resolveWalletId: resolveWalletId,
            vehicleIdMap: vehicleIdMap,
            fundIdMap: fundIdMap,
            overwriteExisting: mode == BackupRestoreMode.replaceConfirmed,
            lastRestoredSessionId: importSessionId,
          );
          existingIds.add(compositeExistingKey);
          statsFor(colKey).committedCount++;
        } catch (e) {
          aborted = true;
          failureMessages.add(
            'Gián đoạn khi ghi ${BackupCollectionCatalog.labelFor(colKey)} "$targetId": ${_safeErrorMessage(e)}',
          );
        }
        completedUnits++;
      }
    }

    // Account for any remaining items not reached because an interruption aborted early.
    for (final stat in statsAcc.values) {
      final accounted =
          stat.committedCount + stat.skippedCount + stat.failedCount;
      if (accounted < stat.plannedCount) {
        stat.failedCount += (stat.plannedCount - accounted);
      }
    }

    final perCollectionStatsBeforeRollback = statsAcc.values
        .map((s) => s.toEntity())
        .toList(growable: false);
    final committedTotal = perCollectionStatsBeforeRollback.fold<int>(
      0,
      (s, item) => s + item.committedCount,
    );
    final skippedTotal = perCollectionStatsBeforeRollback.fold<int>(
      0,
      (s, item) => s + item.skippedCount,
    );
    final failedTotal = perCollectionStatsBeforeRollback.fold<int>(
      0,
      (s, item) => s + item.failedCount,
    );

    // Helper for automatic rollback from `preRestoreSnapshot` on ANY failure.
    Future<({bool rollbackSucceeded, List<String> rollbackErrors})>
    performRollback({required String reason}) async {
      final rb = await _restoreFromPreRestoreSnapshots(
        targetUserId: targetUserId,
        snapshot: preRestoreSnapshot,
      );
      final status = rb.succeeded
          ? 'rolled_back'
          : 'partial_failure_needs_recovery';
      final safeReason = ErrorMapper.redactMessage(
        reason,
        fallback: 'Khôi phục gián đoạn giữa chừng.',
      );
      await checkpointRef.set({
        'status': status,
        'rollbackSucceeded': rb.succeeded,
        'rollbackReason': safeReason,
        if (rb.errors.isNotEmpty) 'rollbackErrors': rb.errors,
        if (failureMessages.isNotEmpty) 'failureMessages': failureMessages,
        if (pruneErrors.isNotEmpty) 'pruneErrors': pruneErrors,
        'committedCount': 0,
        'updatedAt': Timestamp.fromDate(DateTime.now()),
      }, SetOptions(merge: true));
      if (rb.succeeded) {
        await _deleteRollbackSnapshotChunks(
          targetUserId: targetUserId,
          chunkCount: rollbackChunkCount,
        );
      }
      await _appendRestoreJobHistory(
        targetUserId: targetUserId,
        record: BackupRestoreJobRecord(
          jobId: importSessionId,
          mode: mode,
          lifecycleStatus: rb.succeeded
              ? BackupRestoreLifecycleStatus.rolledBack
              : BackupRestoreLifecycleStatus.failed,
          checkpointStatus: status,
          plannedCount: totalPlannedUnits,
          committedCount: 0,
          skippedCount: skippedTotal,
          failedCount: failedTotal > 0 ? failedTotal : totalPlannedUnits,
          warnings: warnings,
          unknownFailureCount: rb.errors.length,
          safeErrorMessage: safeReason,
          recordedAtUtc: DateTime.now().toUtc(),
        ),
      );
      return (rollbackSucceeded: rb.succeeded, rollbackErrors: rb.errors);
    }

    // Step 6: Handle mid-restore write failure BEFORE pruning.
    final writesClean = !aborted && failureMessages.isEmpty && failedTotal == 0;
    if (!writesClean) {
      if (mode == BackupRestoreMode.merge) {
        // Resumable additive merge preserves committed progress and reports partial failure.
        await checkpointRef.set({
          'status': 'partial',
          'committedCount': committedTotal,
          'failureMessages': failureMessages,
          'updatedAt': Timestamp.fromDate(DateTime.now()),
        }, SetOptions(merge: true));
      } else {
        final rb = await performRollback(
          reason: failureMessages.isNotEmpty
              ? failureMessages.first
              : 'Khôi phục bị gián đoạn khi ghi dữ liệu.',
        );
        warnings.add(
          rb.rollbackSucceeded
              ? 'Khôi phục bị gián đoạn — hệ thống đã tự động hoàn tác về ảnh chụp trước khôi phục.'
              : 'Khôi phục gián đoạn và hoàn tác gặp lỗi — cần kiểm tra phục hồi.',
        );
        if (!rb.rollbackSucceeded) {
          throw AppException(
            code: 'RESTORE_ROLLBACK_FAILED',
            message: ErrorMapper.redactMessage(
              'Khôi phục thất bại và quá trình hoàn tác gặp lỗi.',
              fallback: 'Khôi phục thất bại và quá trình hoàn tác gặp lỗi.',
            ),
            correlationId: importSessionId,
          );
        }
        if (throwOnWriteRollback) {
          throw AppException(
            code: 'RESTORE_ROLLED_BACK',
            message:
                'Khôi phục bị gián đoạn giữa chừng; dữ liệu đã được hoàn tác an toàn.',
            correlationId: importSessionId,
          );
        }
        final postChecks = await _buildBalanceChecks(
          targetUserId: targetUserId,
          incomingWallets: incomingWallets,
          expectedByWallet: reconciledBalanceByWallet,
        );
        return BackupRestoreExecutionReport(
          mode: mode,
          plannedCount: totalPlannedUnits,
          committedCount: 0,
          skippedCount: skippedTotal,
          failedCount: failedTotal > 0 ? failedTotal : totalPlannedUnits,
          migratedLegacyRecords: preview.schemaVersion < 3
              ? preview.totalRecordCount
              : 0,
          perCollectionStats: perCollectionStatsBeforeRollback,
          walletBalanceChecks: postChecks,
          failureMessages: failureMessages,
          warnings: warnings,
          detailsVi: [
            'Khôi phục bị gián đoạn và đã hoàn tác về trạng thái ban đầu.',
            ...failureMessages.take(3),
          ],
          rolledBack: true,
          rollbackSucceeded: true,
          checkpointStatus: 'rolled_back',
          debugJobId: importSessionId,
        );
      }
    }

    // Step 7 (DATA-05): Concurrency check & scoped prune in `replaceConfirmed`.
    if (writesClean) {
      if (_onBeforeStage != null) {
        await _onBeforeStage('before_concurrency_check');
      }
      final concurrencyError = await _checkConcurrencyInvariant(
        targetUserId: targetUserId,
        snapshot: preRestoreSnapshot,
        sessionTouchedTopDocs: sessionTouchedTopDocs,
        sessionTouchedSubDocs: sessionTouchedSubDocs,
      );
      if (concurrencyError != null) {
        failureMessages.add(concurrencyError);
        final rb = await performRollback(reason: concurrencyError);
        throw AppException(
          code: rb.rollbackSucceeded
              ? 'CONFLICT_FAILURE'
              : 'RESTORE_ROLLBACK_FAILED',
          message: rb.rollbackSucceeded
              ? 'Phát hiện dữ liệu thay đổi đồng thời; đã hoàn tác an toàn.'
              : 'Phát hiện xung đột đồng thời và hoàn tác gặp lỗi.',
          correlationId: importSessionId,
        );
      }
    }

    if (writesClean && mode == BackupRestoreMode.replaceConfirmed) {
      await _pruneObsoleteRecordsAfterReplaceRestore(
        targetUserId: targetUserId,
        preview: preview,
        scopedCollections: plan.scopedCollections,
        mapDocId: mapDocId,
        importSessionId: importSessionId,
        existingWallets: existingWallets,
        existingTxs: existingTxs,
        incomingWalletIdSet: incomingWalletIdSet,
        incomingTxIdSet: incomingTxIdSet,
        immutableVerifiedTxIds: immutableVerifiedTxIds,
        verifiedProtectedWalletIds: verifiedProtectedWalletIds,
        warnings: warnings,
        pruneErrors: pruneErrors,
      );
      if (pruneErrors.isNotEmpty) {
        failureMessages.addAll(pruneErrors);
        final rb = await performRollback(reason: pruneErrors.first);
        throw AppException(
          code: rb.rollbackSucceeded
              ? 'RESTORE_PRUNE_ROLLED_BACK'
              : 'RESTORE_ROLLBACK_FAILED',
          message: rb.rollbackSucceeded
              ? 'Lỗi dọn bản ghi cũ — đã hoàn tác toàn bộ về trạng thái ban đầu.'
              : 'Lỗi dọn bản ghi cũ và hoàn tác thất bại.',
          correlationId: importSessionId,
        );
      }
    }

    // Step 8 (DATA-05): Read-after-write verification BEFORE marking `completed`.
    if (_onBeforeStage != null && writesClean) {
      await _onBeforeStage('before_verification');
    }
    final balanceChecks = await _buildBalanceChecks(
      targetUserId: targetUserId,
      incomingWallets: incomingWallets,
      expectedByWallet: reconciledBalanceByWallet,
    );
    final hasMismatches = balanceChecks.any((c) => !c.matched);

    if (writesClean) {
      final verificationError = await _verifyPostRestoreInvariants(
        targetUserId: targetUserId,
        mode: mode,
        incomingTxIdSet: incomingTxIdSet,
        immutableVerifiedTxIds: immutableVerifiedTxIds,
        verifiedProtectedWalletIds: verifiedProtectedWalletIds,
        balanceChecks: balanceChecks,
        existingTxById: existingTxById,
      );
      if (verificationError != null) {
        failureMessages.add(verificationError);
        final rb = await performRollback(reason: verificationError);
        throw AppException(
          code: rb.rollbackSucceeded
              ? 'RESTORE_VERIFICATION_ROLLED_BACK'
              : 'RESTORE_ROLLBACK_FAILED',
          message: rb.rollbackSucceeded
              ? 'Xác minh sau ghi thất bại — đã hoàn tác toàn bộ về trạng thái ban đầu.'
              : 'Xác minh sau ghi thất bại và hoàn tác gặp lỗi.',
          correlationId: importSessionId,
        );
      }
    }

    // Step 9: Mark checkpoint `completed` ONLY when failedCount == 0, pruneErrors.isEmpty,
    // and read-after-write verification passed!
    final String finalCheckpointStatus;
    if (!writesClean) {
      finalCheckpointStatus = 'partial';
    } else if (hasMismatches) {
      finalCheckpointStatus = 'completed_with_balance_mismatch';
      await checkpointRef.set({
        'status': finalCheckpointStatus,
        'committedCount': committedTotal,
        'updatedAt': Timestamp.fromDate(DateTime.now()),
      }, SetOptions(merge: true));
      await _deleteRollbackSnapshotChunks(
        targetUserId: targetUserId,
        chunkCount: rollbackChunkCount,
      );
    } else {
      finalCheckpointStatus = 'completed';
      await checkpointRef.set({
        'status': 'completed',
        'committedCount': committedTotal,
        'completedAt': Timestamp.fromDate(DateTime.now()),
        'updatedAt': Timestamp.fromDate(DateTime.now()),
      }, SetOptions(merge: true));
      await _deleteRollbackSnapshotChunks(
        targetUserId: targetUserId,
        chunkCount: rollbackChunkCount,
      );
    }

    final migratedCount = preview.schemaVersion < 3
        ? preview.totalRecordCount
        : 0;

    final detailsVi = <String>[];
    if (failedTotal == 0 && !hasMismatches && pruneErrors.isEmpty) {
      detailsVi.add(
        'Đã ghi thành công $committedTotal bản ghi (${mode.labelVi.split('(').first.trim()}).',
      );
    } else if (failedTotal > 0 || pruneErrors.isNotEmpty) {
      detailsVi.add(
        'Khôi phục bị gián đoạn: đã ghi $committedTotal bản ghi, lỗi/chưa ghi $failedTotal bản ghi.',
      );
    } else {
      detailsVi.add(
        'Đã ghi $committedTotal bản ghi nhưng phát hiện lệch số dư ví — vui lòng kiểm tra chi tiết.',
      );
    }
    if (skippedTotal > 0) {
      detailsVi.add(
        'Đã bỏ qua $skippedTotal bản ghi đã tồn tại (tránh trùng lặp).',
      );
    }
    if (balanceChecks.isNotEmpty) {
      if (!hasMismatches) {
        detailsVi.add(
          'Đối soát số dư ${balanceChecks.length}/${balanceChecks.length} ví khớp 100% với bản sao lưu.',
        );
      } else {
        for (final mismatch in balanceChecks.where((b) => !b.matched)) {
          detailsVi.add(
            'Lệch ví "${mismatch.walletName}": sao lưu ${VndAmount.format(mismatch.expectedBalanceMinor)} vs thực tế ${VndAmount.format(mismatch.actualBalanceMinor)}.',
          );
        }
      }
    }
    if (failureMessages.isNotEmpty) {
      detailsVi.addAll(failureMessages.take(3));
    }

    await _appendRestoreJobHistory(
      targetUserId: targetUserId,
      record: BackupRestoreJobRecord(
        jobId: importSessionId,
        mode: mode,
        lifecycleStatus: writesClean
            ? BackupRestoreLifecycleStatus.completed
            : BackupRestoreLifecycleStatus.partialFailure,
        checkpointStatus: finalCheckpointStatus,
        plannedCount: totalPlannedUnits,
        committedCount: committedTotal,
        skippedCount: skippedTotal,
        failedCount: failedTotal,
        warnings: warnings,
        unknownFailureCount: 0,
        safeErrorMessage: failureMessages.isNotEmpty
            ? ErrorMapper.redactMessage(
                failureMessages.first,
                fallback: 'Khôi phục bị gián đoạn.',
              )
            : null,
        recordedAtUtc: DateTime.now().toUtc(),
      ),
    );

    return BackupRestoreExecutionReport(
      mode: mode,
      plannedCount: totalPlannedUnits,
      committedCount: committedTotal,
      skippedCount: skippedTotal,
      failedCount: failedTotal,
      migratedLegacyRecords: migratedCount,
      perCollectionStats: perCollectionStatsBeforeRollback,
      walletBalanceChecks: balanceChecks,
      failureMessages: failureMessages,
      warnings: warnings,
      detailsVi: detailsVi,
      pruneErrors: pruneErrors,
      checkpointStatus: finalCheckpointStatus,
      debugJobId: importSessionId,
    );
  }

  Future<List<BackupWalletBalanceCheck>> _buildBalanceChecks({
    required String targetUserId,
    required List<_IncomingWalletSpec> incomingWallets,
    required Map<String, int> expectedByWallet,
  }) async {
    final postWalletsRes = await _transactionRepository
        .fetchAllWalletsPaginated(userId: targetUserId, pageSize: _pageSize);
    final postWalletsById = <String, WalletEntity>{
      if (postWalletsRes is Success<List<WalletEntity>>)
        for (final w in postWalletsRes.value) w.id: w,
    };

    final balanceChecks = <BackupWalletBalanceCheck>[];
    for (final w in incomingWallets) {
      if (!w.hasRecordedBalance) continue;
      final live = postWalletsById[w.targetId];
      final actualBal = live?.balanceMinor ?? 0;
      final expectedBal =
          expectedByWallet[w.targetId] ?? w.recordedBalanceMinor;
      final matched = live != null && actualBal == expectedBal;
      balanceChecks.add(
        BackupWalletBalanceCheck(
          walletId: w.targetId,
          walletName: live?.name ?? w.name,
          expectedBalanceMinor: expectedBal,
          actualBalanceMinor: actualBal,
          matched: matched,
          isFromBackup: true,
        ),
      );
    }
    return balanceChecks;
  }

  Future<String?> _verifyPostRestoreInvariants({
    required String targetUserId,
    required BackupRestoreMode mode,
    required Set<String> incomingTxIdSet,
    required Set<String> immutableVerifiedTxIds,
    required Set<String> verifiedProtectedWalletIds,
    required List<BackupWalletBalanceCheck> balanceChecks,
    required Map<String, TransactionEntity> existingTxById,
  }) async {
    final liveWalletDocs = await _fetchCollectionPaginated(
      _userCol(targetUserId, 'wallets'),
    );
    final liveWalletIds = <String>{for (final w in liveWalletDocs) w.id};

    for (final protectedWId in verifiedProtectedWalletIds) {
      if (!liveWalletIds.contains(protectedWId)) {
        return 'Ví bảo vệ giao dịch ngân hàng "$protectedWId" bị thiếu sau khi khôi phục.';
      }
    }

    final liveTxDocs = await _fetchCollectionPaginated(
      _userCol(targetUserId, 'transactions'),
    );
    final liveTxById = <String, Map<String, dynamic>>{
      for (final t in liveTxDocs) t.id: t.data(),
    };

    for (final verifiedTxId in immutableVerifiedTxIds) {
      if (!liveTxById.containsKey(verifiedTxId)) {
        return 'Giao dịch ngân hàng xác thực "$verifiedTxId" bị mất sau khi khôi phục.';
      }
    }

    for (final entry in liveTxById.entries) {
      final isRelevant =
          mode == BackupRestoreMode.replaceConfirmed ||
          incomingTxIdSet.contains(entry.key);
      if (!isRelevant) continue;
      final walletId = (entry.value['walletId'] ?? '').toString().trim();
      if (walletId.isEmpty || !liveWalletIds.contains(walletId)) {
        return 'Giao dịch "${entry.key}" tham chiếu ví "$walletId" không tồn tại trong Firestore.';
      }
      final targetWalletId = (entry.value['targetWalletId'] ?? '')
          .toString()
          .trim();
      if (targetWalletId.isNotEmpty &&
          !liveWalletIds.contains(targetWalletId)) {
        return 'Giao dịch "${entry.key}" tham chiếu ví đích "$targetWalletId" không tồn tại trong Firestore.';
      }
    }

    if (mode != BackupRestoreMode.merge) {
      final mismatch = balanceChecks.where((c) => !c.matched).toList();
      if (mismatch.isNotEmpty) {
        return 'Số dư ví "${mismatch.first.walletName}" không khớp kỳ vọng (${mismatch.first.actualBalanceMinor} != ${mismatch.first.expectedBalanceMinor}).';
      }
    }

    return null;
  }

  Future<_PreRestoreSnapshot> _capturePreRestoreSnapshots({
    required String targetUserId,
    required Set<String> scopedCollections,
  }) async {
    final topLevelColsToSnapshot = <String>{'wallets', 'transactions'};
    for (final key in scopedCollections) {
      final fsCol = _firestoreCollectionByBackupKey[key];
      if (fsCol != null) {
        topLevelColsToSnapshot.add(fsCol);
      }
    }
    if (scopedCollections.contains(
      BackupCollectionCatalog.vehicleMaintenances,
    )) {
      topLevelColsToSnapshot.add('vehicles');
    }
    if (scopedCollections.contains(BackupCollectionCatalog.fundContributions) ||
        scopedCollections.contains(BackupCollectionCatalog.fundExpenses) ||
        scopedCollections.contains(BackupCollectionCatalog.fundAudits)) {
      topLevelColsToSnapshot.add('personal_funds');
    }

    final topLevel = <String, Map<String, Map<String, dynamic>>>{};
    final vehicleSubs =
        <String, Map<String, Map<String, Map<String, dynamic>>>>{};
    final fundSubs = <String, Map<String, Map<String, Map<String, dynamic>>>>{};

    for (final colName in topLevelColsToSnapshot.toList()..sort()) {
      final docs = await _fetchCollectionPaginated(
        _userCol(targetUserId, colName),
      );
      topLevel[colName] = <String, Map<String, dynamic>>{
        for (final d in docs) d.id: _deepCloneFirestoreMap(d.data()),
      };

      if (colName == 'vehicles' &&
          (scopedCollections.contains(BackupCollectionCatalog.vehicles) ||
              scopedCollections.contains(
                BackupCollectionCatalog.vehicleMaintenances,
              ))) {
        for (final vDoc in docs) {
          final subs = <String, Map<String, Map<String, dynamic>>>{};
          for (final subName in const ['maintenances', 'fuel_logs']) {
            final sDocs = await _fetchCollectionPaginated(
              vDoc.reference.collection(subName),
            );
            subs[subName] = <String, Map<String, dynamic>>{
              for (final s in sDocs) s.id: _deepCloneFirestoreMap(s.data()),
            };
          }
          vehicleSubs[vDoc.id] = subs;
        }
      }

      if (colName == 'personal_funds' &&
          (scopedCollections.contains(BackupCollectionCatalog.personalFunds) ||
              scopedCollections.contains(
                BackupCollectionCatalog.fundContributions,
              ) ||
              scopedCollections.contains(
                BackupCollectionCatalog.fundExpenses,
              ) ||
              scopedCollections.contains(BackupCollectionCatalog.fundAudits))) {
        for (final fDoc in docs) {
          final subs = <String, Map<String, Map<String, dynamic>>>{};
          for (final subName in const [
            'contributions',
            'expenses',
            'fund_audits',
          ]) {
            final sDocs = await _fetchCollectionPaginated(
              fDoc.reference.collection(subName),
            );
            subs[subName] = <String, Map<String, dynamic>>{
              for (final s in sDocs) s.id: _deepCloneFirestoreMap(s.data()),
            };
          }
          fundSubs[fDoc.id] = subs;
        }
      }
    }

    final token = _computeSnapshotHash(
      topLevel: topLevel,
      vehicleSubs: vehicleSubs,
      fundSubs: fundSubs,
    );
    return _PreRestoreSnapshot(
      topLevel: topLevel,
      vehicleSubs: vehicleSubs,
      fundSubs: fundSubs,
      concurrencyToken: token,
    );
  }

  Future<String?> _checkConcurrencyInvariant({
    required String targetUserId,
    required _PreRestoreSnapshot snapshot,
    required Map<String, Set<String>> sessionTouchedTopDocs,
    required Set<String> sessionTouchedSubDocs,
  }) async {
    for (final colEntry in snapshot.topLevel.entries) {
      final colName = colEntry.key;
      final expectedSnapDocs = colEntry.value;
      final touchedInCol = sessionTouchedTopDocs[colName] ?? const <String>{};
      final liveDocs = await _fetchCollectionPaginated(
        _userCol(targetUserId, colName),
      );
      final liveById = <String, Map<String, dynamic>>{
        for (final d in liveDocs) d.id: d.data(),
      };

      for (final liveEntry in liveById.entries) {
        final docId = liveEntry.key;
        if (touchedInCol.contains(docId)) continue;
        final orig = expectedSnapDocs[docId];
        if (orig == null) {
          return 'Phát hiện xung đột đồng thời: tài liệu mới "$colName/$docId" xuất hiện trong lúc khôi phục.';
        }
        if (jsonEncode(_canonicalJsonValue(liveEntry.value)) !=
            jsonEncode(_canonicalJsonValue(orig))) {
          return 'Phát hiện xung đột đồng thời: tài liệu "$colName/$docId" bị thay đổi bên ngoài trong lúc khôi phục.';
        }
      }

      for (final origId in expectedSnapDocs.keys) {
        if (touchedInCol.contains(origId)) continue;
        if (!liveById.containsKey(origId)) {
          return 'Phát hiện xung đột đồng thời: tài liệu "$colName/$origId" bị xóa bên ngoài trong lúc khôi phục.';
        }
      }
    }

    for (final vEntry in snapshot.vehicleSubs.entries) {
      final vId = vEntry.key;
      final touchedVehicles =
          sessionTouchedTopDocs['vehicles'] ?? const <String>{};
      if (touchedVehicles.contains(vId)) continue;
      final vRef = _userCol(targetUserId, 'vehicles').doc(vId);
      for (final subEntry in vEntry.value.entries) {
        final subName = subEntry.key;
        final liveSubs = await _fetchCollectionPaginated(
          vRef.collection(subName),
        );
        final liveById = <String, Map<String, dynamic>>{
          for (final d in liveSubs) d.id: d.data(),
        };
        for (final live in liveById.entries) {
          final path = 'vehicles/$vId/$subName/${live.key}';
          if (sessionTouchedSubDocs.contains(path)) continue;
          final orig = subEntry.value[live.key];
          if (orig == null ||
              jsonEncode(_canonicalJsonValue(live.value)) !=
                  jsonEncode(_canonicalJsonValue(orig))) {
            return 'Phát hiện xung đột đồng thời trên "$path" trong lúc khôi phục.';
          }
        }
      }
    }
    return null;
  }

  Future<({bool succeeded, List<String> errors})>
  _restoreFromPreRestoreSnapshots({
    required String targetUserId,
    required _PreRestoreSnapshot snapshot,
  }) async {
    final errors = <String>[];

    // 1. Restore top-level collections.
    for (final colEntry in snapshot.topLevel.entries) {
      final colName = colEntry.key;
      final origDocs = colEntry.value;
      try {
        final currentDocs = await _fetchCollectionPaginated(
          _userCol(targetUserId, colName),
        );
        for (final cur in currentDocs) {
          if (!origDocs.containsKey(cur.id)) {
            if (colName == 'transactions') {
              final d = cur.data();
              final ver = (d['verification'] ?? '').toString().toLowerCase();
              final src = (d['sourceKind'] ?? '').toString();
              if (ver == 'verified' ||
                  src == 'bankWebhook' ||
                  src == 'bankApi') {
                continue;
              }
            }
            if (_onBeforeRollbackWrite != null) {
              await _onBeforeRollbackWrite(colName, cur.id);
            }
            if (colName == 'vehicles') {
              for (final sub in const ['maintenances', 'fuel_logs']) {
                final subDocs = await _fetchCollectionPaginated(
                  cur.reference.collection(sub),
                );
                for (final sd in subDocs) {
                  await sd.reference.delete();
                }
              }
            } else if (colName == 'personal_funds') {
              for (final sub in const [
                'contributions',
                'expenses',
                'fund_audits',
              ]) {
                final subDocs = await _fetchCollectionPaginated(
                  cur.reference.collection(sub),
                );
                for (final sd in subDocs) {
                  await sd.reference.delete();
                }
              }
            }
            await cur.reference.delete();
          }
        }
        for (final origEntry in origDocs.entries) {
          if (_onBeforeRollbackWrite != null) {
            await _onBeforeRollbackWrite(colName, origEntry.key);
          }
          await _userCol(
            targetUserId,
            colName,
          ).doc(origEntry.key).set(_deepCloneFirestoreMap(origEntry.value));
        }
      } catch (e) {
        errors.add(
          'Lỗi hoàn tác collection "$colName": ${_safeErrorMessage(e)}',
        );
      }
    }

    // 2. Restore vehicle subcollections.
    for (final vEntry in snapshot.vehicleSubs.entries) {
      final vRef = _userCol(targetUserId, 'vehicles').doc(vEntry.key);
      for (final subEntry in vEntry.value.entries) {
        final subName = subEntry.key;
        final origSubs = subEntry.value;
        try {
          final currentSubs = await _fetchCollectionPaginated(
            vRef.collection(subName),
          );
          for (final cur in currentSubs) {
            if (!origSubs.containsKey(cur.id)) {
              if (_onBeforeRollbackWrite != null) {
                await _onBeforeRollbackWrite(
                  'vehicles/${vEntry.key}/$subName',
                  cur.id,
                );
              }
              await cur.reference.delete();
            }
          }
          for (final orig in origSubs.entries) {
            if (_onBeforeRollbackWrite != null) {
              await _onBeforeRollbackWrite(
                'vehicles/${vEntry.key}/$subName',
                orig.key,
              );
            }
            await vRef
                .collection(subName)
                .doc(orig.key)
                .set(_deepCloneFirestoreMap(orig.value));
          }
        } catch (e) {
          errors.add(
            'Lỗi hoàn tác subcollection "vehicles/${vEntry.key}/$subName": ${_safeErrorMessage(e)}',
          );
        }
      }
    }

    // 3. Restore personal_funds subcollections.
    for (final fEntry in snapshot.fundSubs.entries) {
      final fRef = _userCol(targetUserId, 'personal_funds').doc(fEntry.key);
      for (final subEntry in fEntry.value.entries) {
        final subName = subEntry.key;
        final origSubs = subEntry.value;
        try {
          final currentSubs = await _fetchCollectionPaginated(
            fRef.collection(subName),
          );
          for (final cur in currentSubs) {
            if (!origSubs.containsKey(cur.id)) {
              if (_onBeforeRollbackWrite != null) {
                await _onBeforeRollbackWrite(
                  'personal_funds/${fEntry.key}/$subName',
                  cur.id,
                );
              }
              await cur.reference.delete();
            }
          }
          for (final orig in origSubs.entries) {
            if (_onBeforeRollbackWrite != null) {
              await _onBeforeRollbackWrite(
                'personal_funds/${fEntry.key}/$subName',
                orig.key,
              );
            }
            await fRef
                .collection(subName)
                .doc(orig.key)
                .set(_deepCloneFirestoreMap(orig.value));
          }
        } catch (e) {
          errors.add(
            'Lỗi hoàn tác subcollection "personal_funds/${fEntry.key}/$subName": ${_safeErrorMessage(e)}',
          );
        }
      }
    }

    return (succeeded: errors.isEmpty, errors: errors);
  }

  static const int _rollbackChunkSize = 150;

  Future<int> _persistRollbackSnapshotChunks({
    required String targetUserId,
    required _PreRestoreSnapshot snapshot,
  }) async {
    final entries = <Map<String, dynamic>>[];
    for (final colEntry in snapshot.topLevel.entries) {
      for (final docEntry in colEntry.value.entries) {
        entries.add(<String, dynamic>{
          'kind': 'top',
          'col': colEntry.key,
          'id': docEntry.key,
          'data': _deepCloneFirestoreMap(docEntry.value),
        });
      }
    }
    for (final vEntry in snapshot.vehicleSubs.entries) {
      for (final subEntry in vEntry.value.entries) {
        for (final docEntry in subEntry.value.entries) {
          entries.add(<String, dynamic>{
            'kind': 'veh',
            'parentId': vEntry.key,
            'sub': subEntry.key,
            'id': docEntry.key,
            'data': _deepCloneFirestoreMap(docEntry.value),
          });
        }
      }
    }
    for (final fEntry in snapshot.fundSubs.entries) {
      for (final subEntry in fEntry.value.entries) {
        for (final docEntry in subEntry.value.entries) {
          entries.add(<String, dynamic>{
            'kind': 'fund',
            'parentId': fEntry.key,
            'sub': subEntry.key,
            'id': docEntry.key,
            'data': _deepCloneFirestoreMap(docEntry.value),
          });
        }
      }
    }
    if (entries.isEmpty) return 0;

    var chunkIndex = 0;
    for (var i = 0; i < entries.length; i += _rollbackChunkSize) {
      final end = (i + _rollbackChunkSize) < entries.length
          ? (i + _rollbackChunkSize)
          : entries.length;
      final slice = entries.sublist(i, end);
      await _userCol(
        targetUserId,
        'daily_preferences',
      ).doc('backup_restore_rb_$chunkIndex').set(<String, dynamic>{
        'chunkIndex': chunkIndex,
        'entries': slice,
        'updatedAt': Timestamp.fromDate(DateTime.now()),
      });
      chunkIndex++;
    }
    return chunkIndex;
  }

  Future<void> _deleteRollbackSnapshotChunks({
    required String targetUserId,
    required int chunkCount,
  }) async {
    for (var i = 0; i < chunkCount; i++) {
      try {
        await _userCol(
          targetUserId,
          'daily_preferences',
        ).doc('backup_restore_rb_$i').delete();
      } catch (_) {
        // Best-effort cleanup after terminal completion/rollback.
      }
    }
  }

  Future<_PreRestoreSnapshot> _loadRollbackSnapshotFromChunks({
    required String targetUserId,
    required List<String> scopedCollections,
    required int chunkCount,
    required String concurrencyToken,
  }) async {
    final topLevel = <String, Map<String, Map<String, dynamic>>>{
      'wallets': <String, Map<String, dynamic>>{},
      'transactions': <String, Map<String, dynamic>>{},
    };
    for (final key in scopedCollections) {
      final fsCol = _firestoreCollectionByBackupKey[key];
      if (fsCol != null) {
        topLevel.putIfAbsent(fsCol, () => <String, Map<String, dynamic>>{});
      }
    }
    if (scopedCollections.contains(
      BackupCollectionCatalog.vehicleMaintenances,
    )) {
      topLevel.putIfAbsent('vehicles', () => <String, Map<String, dynamic>>{});
    }
    if (scopedCollections.contains(BackupCollectionCatalog.fundContributions) ||
        scopedCollections.contains(BackupCollectionCatalog.fundExpenses) ||
        scopedCollections.contains(BackupCollectionCatalog.fundAudits)) {
      topLevel.putIfAbsent(
        'personal_funds',
        () => <String, Map<String, dynamic>>{},
      );
    }

    final vehicleSubs =
        <String, Map<String, Map<String, Map<String, dynamic>>>>{};
    final fundSubs = <String, Map<String, Map<String, Map<String, dynamic>>>>{};

    for (var i = 0; i < chunkCount; i++) {
      final chunkSnap = await _userCol(
        targetUserId,
        'daily_preferences',
      ).doc('backup_restore_rb_$i').get();
      if (!chunkSnap.exists) continue;
      final rawEntries = chunkSnap.data()?['entries'];
      if (rawEntries is! List) continue;
      for (final item in rawEntries) {
        if (item is! Map) continue;
        final map = Map<String, dynamic>.from(item);
        final kind = (map['kind'] ?? '').toString();
        final id = (map['id'] ?? '').toString();
        final rawData = map['data'];
        if (id.isEmpty || rawData is! Map) continue;
        final docData = _deepCloneFirestoreMap(
          Map<String, dynamic>.from(rawData),
        );
        if (kind == 'top') {
          final col = (map['col'] ?? '').toString();
          if (col.isEmpty) continue;
          topLevel.putIfAbsent(col, () => <String, Map<String, dynamic>>{});
          topLevel[col]![id] = docData;
        } else if (kind == 'veh') {
          final parentId = (map['parentId'] ?? '').toString();
          final sub = (map['sub'] ?? '').toString();
          if (parentId.isEmpty || sub.isEmpty) continue;
          vehicleSubs.putIfAbsent(
            parentId,
            () => <String, Map<String, Map<String, dynamic>>>{},
          );
          vehicleSubs[parentId]!.putIfAbsent(
            sub,
            () => <String, Map<String, dynamic>>{},
          );
          vehicleSubs[parentId]![sub]![id] = docData;
        } else if (kind == 'fund') {
          final parentId = (map['parentId'] ?? '').toString();
          final sub = (map['sub'] ?? '').toString();
          if (parentId.isEmpty || sub.isEmpty) continue;
          fundSubs.putIfAbsent(
            parentId,
            () => <String, Map<String, Map<String, dynamic>>>{},
          );
          fundSubs[parentId]!.putIfAbsent(
            sub,
            () => <String, Map<String, dynamic>>{},
          );
          fundSubs[parentId]![sub]![id] = docData;
        }
      }
    }

    return _PreRestoreSnapshot(
      topLevel: topLevel,
      vehicleSubs: vehicleSubs,
      fundSubs: fundSubs,
      concurrencyToken: concurrencyToken,
    );
  }

  static BackupRestoreMode _parseRestoreModeCode(String? code) =>
      switch (code) {
        'replace' => BackupRestoreMode.replaceConfirmed,
        'import_as_new' => BackupRestoreMode.importAsNew,
        _ => BackupRestoreMode.merge,
      };

  static BackupRestoreLifecycleStatus _parseLifecycleStatusName(String? name) =>
      switch (name) {
        'previewed' => BackupRestoreLifecycleStatus.previewed,
        'restoring' => BackupRestoreLifecycleStatus.restoring,
        'rolledBack' => BackupRestoreLifecycleStatus.rolledBack,
        'completed' => BackupRestoreLifecycleStatus.completed,
        'partialFailure' => BackupRestoreLifecycleStatus.partialFailure,
        'failed' => BackupRestoreLifecycleStatus.failed,
        _ => BackupRestoreLifecycleStatus.idle,
      };

  Future<BackupPendingRestoreCheckpoint?> loadPendingRestoreCheckpoint({
    required String ownerId,
    DateTime? nowOverride,
  }) async {
    final snap = await _userCol(
      ownerId,
      'daily_preferences',
    ).doc('backup_restore_checkpoint').get();
    if (!snap.exists) return null;
    final data = snap.data() ?? const <String, dynamic>{};
    final rawStatus = (data['status'] ?? '').toString().trim();
    const terminalStatuses = <String>{
      'completed',
      'completed_with_balance_mismatch',
      'rolled_back',
      'dismissed',
    };
    if (rawStatus.isEmpty || terminalStatuses.contains(rawStatus)) {
      return null;
    }

    final now = (nowOverride ?? DateTime.now()).toUtc();
    final startedAt = _parseDateTime(data['startedAt']);
    final updatedAt = _parseDateTime(data['updatedAt']);
    final expiresAt =
        _parseDateTime(data['expiresAt']) ??
        startedAt?.add(const Duration(days: 7));
    final isExpired = expiresAt != null && now.isAfter(expiresAt);
    final effectiveStatus = isExpired ? 'expired' : rawStatus;

    final rawFailures = data['failureMessages'];
    final firstFailure = rawFailures is List && rawFailures.isNotEmpty
        ? rawFailures.first.toString()
        : data['rollbackReason']?.toString();
    final safeMessage = ErrorMapper.redactMessage(
      firstFailure,
      fallback: isExpired
          ? 'Phiên khôi phục trước đã hết hạn và chưa hoàn tất. Bạn có thể hoàn tác hoặc bỏ qua.'
          : 'Phát hiện phiên khôi phục dữ liệu trước bị gián đoạn ($rawStatus). Bạn có thể tiếp tục hoặc hoàn tác an toàn.',
    );

    final importSessionId = (data['importSessionId'] ?? '').toString();
    return BackupPendingRestoreCheckpoint(
      importSessionId: importSessionId,
      mode: _parseRestoreModeCode(data['mode']?.toString()),
      status: effectiveStatus,
      archiveSha256: (data['archiveSha256'] ?? '').toString(),
      plannedCount: (data['plannedCount'] as num?)?.toInt() ?? 0,
      committedCount: (data['committedCount'] as num?)?.toInt() ?? 0,
      startedAt: startedAt,
      updatedAt: updatedAt,
      expiresAt: expiresAt,
      isExpired: isExpired,
      canResume: !isExpired && rawStatus == 'partial',
      canRollback: true,
      safeMessageVi: safeMessage,
      debugJobId: importSessionId.isNotEmpty ? importSessionId : null,
    );
  }

  Future<BackupRestoreExecutionReport> rollbackPendingCheckpoint({
    required String ownerId,
  }) async {
    final checkpointRef = _userCol(
      ownerId,
      'daily_preferences',
    ).doc('backup_restore_checkpoint');
    final snap = await checkpointRef.get();
    if (!snap.exists) {
      throw const AppException(
        code: 'NOT_FOUND',
        message: 'Không có phiên khôi phục nào đang chờ hoàn tác.',
      );
    }
    final data = snap.data() ?? const <String, dynamic>{};
    final rawStatus = (data['status'] ?? '').toString().trim();
    if (rawStatus == 'completed' ||
        rawStatus == 'completed_with_balance_mismatch' ||
        rawStatus == 'rolled_back' ||
        rawStatus == 'dismissed') {
      throw const AppException(
        code: 'VALIDATION_FAILURE',
        message: 'Phiên khôi phục này đã kết thúc, không cần hoàn tác.',
      );
    }

    final importSessionId = (data['importSessionId'] ?? '').toString();
    final mode = _parseRestoreModeCode(data['mode']?.toString());
    final plannedCount = (data['plannedCount'] as num?)?.toInt() ?? 0;
    final chunkCount = (data['rollbackChunkCount'] as num?)?.toInt() ?? 0;
    final scopedCollections = data['scopedCollections'] is List
        ? (data['scopedCollections'] as List).map((e) => e.toString()).toList()
        : BackupCollectionCatalog.allKeys;

    final snapshot = await _loadRollbackSnapshotFromChunks(
      targetUserId: ownerId,
      scopedCollections: scopedCollections,
      chunkCount: chunkCount,
      concurrencyToken: (data['concurrencyToken'] ?? '').toString(),
    );

    final rb = await _restoreFromPreRestoreSnapshots(
      targetUserId: ownerId,
      snapshot: snapshot,
    );
    final finalStatus = rb.succeeded
        ? 'rolled_back'
        : 'partial_failure_needs_recovery';
    await checkpointRef.set({
      'status': finalStatus,
      'rollbackSucceeded': rb.succeeded,
      'rollbackReason':
          'Người dùng chủ động hoàn tác phiên khôi phục gián đoạn.',
      if (rb.errors.isNotEmpty) 'rollbackErrors': rb.errors,
      'committedCount': 0,
      'updatedAt': Timestamp.fromDate(DateTime.now()),
    }, SetOptions(merge: true));

    if (rb.succeeded) {
      await _deleteRollbackSnapshotChunks(
        targetUserId: ownerId,
        chunkCount: chunkCount,
      );
    }

    await _appendRestoreJobHistory(
      targetUserId: ownerId,
      record: BackupRestoreJobRecord(
        jobId: importSessionId,
        mode: mode,
        lifecycleStatus: rb.succeeded
            ? BackupRestoreLifecycleStatus.rolledBack
            : BackupRestoreLifecycleStatus.failed,
        checkpointStatus: finalStatus,
        plannedCount: plannedCount,
        committedCount: 0,
        skippedCount: 0,
        failedCount: rb.errors.length,
        warnings: const <String>[],
        unknownFailureCount: rb.errors.length,
        safeErrorMessage: rb.succeeded
            ? null
            : 'Hoàn tác checkpoint gặp sự cố một phần.',
        recordedAtUtc: DateTime.now().toUtc(),
      ),
    );

    if (!rb.succeeded) {
      throw AppException(
        code: 'RESTORE_ROLLBACK_FAILED',
        message: 'Hoàn tác phiên khôi phục gặp lỗi. Vui lòng thử lại.',
        correlationId: importSessionId,
      );
    }

    return BackupRestoreExecutionReport(
      mode: mode,
      plannedCount: plannedCount,
      committedCount: 0,
      skippedCount: 0,
      failedCount: 0,
      migratedLegacyRecords: 0,
      perCollectionStats: const <BackupCollectionCommitStats>[],
      walletBalanceChecks: const <BackupWalletBalanceCheck>[],
      detailsVi: const <String>[
        'Đã hoàn tác phiên khôi phục bị gián đoạn về trạng thái trước đó.',
      ],
      rolledBack: true,
      rollbackSucceeded: true,
      checkpointStatus: 'rolled_back',
      debugJobId: importSessionId.isNotEmpty ? importSessionId : null,
    );
  }

  Future<void> dismissPendingCheckpoint({required String ownerId}) async {
    final checkpointRef = _userCol(
      ownerId,
      'daily_preferences',
    ).doc('backup_restore_checkpoint');
    final snap = await checkpointRef.get();
    if (!snap.exists) return;
    final chunkCount =
        (snap.data()?['rollbackChunkCount'] as num?)?.toInt() ?? 0;
    await checkpointRef.set({
      'status': 'dismissed',
      'updatedAt': Timestamp.fromDate(DateTime.now()),
    }, SetOptions(merge: true));
    await _deleteRollbackSnapshotChunks(
      targetUserId: ownerId,
      chunkCount: chunkCount,
    );
  }

  Future<void> _appendRestoreJobHistory({
    required String targetUserId,
    required BackupRestoreJobRecord record,
  }) async {
    try {
      final historyRef = _userCol(
        targetUserId,
        'daily_preferences',
      ).doc('backup_restore_history');
      final existingSnap = await historyRef.get();
      final existingJobs = existingSnap.data()?['jobs'] is List
          ? (existingSnap.data()!['jobs'] as List)
                .whereType<Map<dynamic, dynamic>>()
                .map((m) => Map<String, dynamic>.from(m))
                .toList()
          : <Map<String, dynamic>>[];

      final nextEntry = <String, dynamic>{
        'jobId': record.jobId,
        'mode': record.mode.code,
        'lifecycleStatus': record.lifecycleStatus.name,
        'checkpointStatus': record.checkpointStatus,
        'plannedCount': record.plannedCount,
        'committedCount': record.committedCount,
        'skippedCount': record.skippedCount,
        'failedCount': record.failedCount,
        'warnings': record.warnings
            .take(5)
            .map((w) => ErrorMapper.redactMessage(w, fallback: w))
            .toList(),
        'unknownFailureCount': record.unknownFailureCount,
        if (record.safeErrorMessage != null)
          'safeErrorMessage': ErrorMapper.redactMessage(
            record.safeErrorMessage,
            fallback: 'Khôi phục gặp lỗi.',
          ),
        'recordedAtUtc': record.recordedAtUtc.toUtc().toIso8601String(),
      };

      final merged = <Map<String, dynamic>>[
        nextEntry,
        ...existingJobs.where((e) => e['jobId'] != record.jobId),
      ];
      if (merged.length > 20) {
        merged.removeRange(20, merged.length);
      }
      await historyRef.set(<String, dynamic>{
        'id': 'backup_restore_history',
        'ownerId': targetUserId,
        'jobs': merged,
        'updatedAt': Timestamp.fromDate(DateTime.now()),
      });
    } catch (_) {
      // History logging must never fail the primary restore/rollback outcome.
    }
  }

  Future<List<BackupRestoreJobRecord>> loadRestoreJobHistory({
    required String ownerId,
  }) async {
    final snap = await _userCol(
      ownerId,
      'daily_preferences',
    ).doc('backup_restore_history').get();
    if (!snap.exists) return const <BackupRestoreJobRecord>[];
    final rawJobs = snap.data()?['jobs'];
    if (rawJobs is! List) return const <BackupRestoreJobRecord>[];
    final out = <BackupRestoreJobRecord>[];
    for (final raw in rawJobs) {
      if (raw is! Map) continue;
      final m = Map<String, dynamic>.from(raw);
      final rawWarnings = m['warnings'] is List
          ? (m['warnings'] as List).map((w) => w.toString()).toList()
          : const <String>[];
      final recordedAt =
          DateTime.tryParse((m['recordedAtUtc'] ?? '').toString())?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
      out.add(
        BackupRestoreJobRecord(
          jobId: (m['jobId'] ?? '').toString(),
          mode: _parseRestoreModeCode(m['mode']?.toString()),
          lifecycleStatus: _parseLifecycleStatusName(
            m['lifecycleStatus']?.toString(),
          ),
          checkpointStatus: (m['checkpointStatus'] ?? '').toString(),
          plannedCount: (m['plannedCount'] as num?)?.toInt() ?? 0,
          committedCount: (m['committedCount'] as num?)?.toInt() ?? 0,
          skippedCount: (m['skippedCount'] as num?)?.toInt() ?? 0,
          failedCount: (m['failedCount'] as num?)?.toInt() ?? 0,
          warnings: rawWarnings,
          unknownFailureCount: (m['unknownFailureCount'] as num?)?.toInt() ?? 0,
          safeErrorMessage: m['safeErrorMessage']?.toString(),
          recordedAtUtc: recordedAt,
        ),
      );
    }
    return out;
  }

  String _computeSnapshotHash({
    required Map<String, Map<String, Map<String, dynamic>>> topLevel,
    required Map<String, Map<String, Map<String, Map<String, dynamic>>>>
    vehicleSubs,
    required Map<String, Map<String, Map<String, Map<String, dynamic>>>>
    fundSubs,
  }) {
    final payload = <String, dynamic>{
      'topLevel': {
        for (final colKey in topLevel.keys.toList()..sort())
          colKey: {
            for (final docId in topLevel[colKey]!.keys.toList()..sort())
              docId: _canonicalJsonValue(topLevel[colKey]![docId]!),
          },
      },
      'vehicleSubs': {
        for (final vId in vehicleSubs.keys.toList()..sort())
          vId: {
            for (final subKey in vehicleSubs[vId]!.keys.toList()..sort())
              subKey: {
                for (final dId
                    in vehicleSubs[vId]![subKey]!.keys.toList()..sort())
                  dId: _canonicalJsonValue(vehicleSubs[vId]![subKey]![dId]!),
              },
          },
      },
      'fundSubs': {
        for (final fId in fundSubs.keys.toList()..sort())
          fId: {
            for (final subKey in fundSubs[fId]!.keys.toList()..sort())
              subKey: {
                for (final dId in fundSubs[fId]![subKey]!.keys.toList()..sort())
                  dId: _canonicalJsonValue(fundSubs[fId]![subKey]![dId]!),
              },
          },
      },
    };
    return sha256.convert(utf8.encode(jsonEncode(payload))).toString();
  }

  dynamic _canonicalJsonValue(dynamic val) {
    if (val is Timestamp) {
      return '__ts:${val.toDate().toUtc().toIso8601String()}';
    }
    if (val is DateTime) {
      return '__dt:${val.toUtc().toIso8601String()}';
    }
    if (val is Map) {
      final sortedKeys = val.keys.map((k) => k.toString()).toList()..sort();
      return <String, dynamic>{
        for (final k in sortedKeys) k: _canonicalJsonValue(val[k]),
      };
    }
    if (val is List) {
      return val.map(_canonicalJsonValue).toList();
    }
    return val;
  }

  Map<String, dynamic> _deepCloneFirestoreMap(Map<String, dynamic> source) {
    return <String, dynamic>{
      for (final entry in source.entries)
        entry.key: _deepCloneFirestoreValue(entry.value),
    };
  }

  dynamic _deepCloneFirestoreValue(dynamic val) {
    if (val is Map) {
      return <String, dynamic>{
        for (final e in val.entries)
          e.key.toString(): _deepCloneFirestoreValue(e.value),
      };
    }
    if (val is List) {
      return val.map(_deepCloneFirestoreValue).toList();
    }
    return val;
  }

  Future<void> _pruneObsoleteRecordsAfterReplaceRestore({
    required String targetUserId,
    required BackupArchivePreview preview,
    required Set<String> scopedCollections,
    required String Function(String colKey, String origId, int index) mapDocId,
    required String importSessionId,
    required List<WalletEntity> existingWallets,
    required List<TransactionEntity> existingTxs,
    required Set<String> incomingWalletIdSet,
    required Set<String> incomingTxIdSet,
    required Set<String> immutableVerifiedTxIds,
    required Set<String> verifiedProtectedWalletIds,
    required List<String> warnings,
    required List<String> pruneErrors,
  }) async {
    for (final colEntry in _firestoreCollectionByBackupKey.entries) {
      final colKey = colEntry.key;
      if (colKey == BackupCollectionCatalog.wallets ||
          colKey == BackupCollectionCatalog.transactions) {
        continue;
      }
      // DATA-05: Partial/old backups missing a collection MUST NEVER wipe omitted collections!
      if (!scopedCollections.contains(colKey)) {
        continue;
      }
      final incomingRows =
          preview.collections[colKey] ?? const <Map<String, dynamic>>[];
      final incomingIds = <String>{
        for (var i = 0; i < incomingRows.length; i++)
          mapDocId(colKey, (incomingRows[i]['id'] ?? '').toString(), i),
      };
      final existingDocs = await _fetchCollectionPaginated(
        _userCol(targetUserId, colEntry.value),
      );
      for (final doc in existingDocs) {
        if (incomingIds.contains(doc.id)) {
          // Prune obsolete vehicle/fund subcollections ONLY if those subcollections are in scope.
          if (colKey == BackupCollectionCatalog.vehicles &&
              scopedCollections.contains(
                BackupCollectionCatalog.vehicleMaintenances,
              )) {
            await _pruneSubcollectionKeepingSession(
              parentDocRef: doc.reference,
              subName: 'maintenances',
              colKey: BackupCollectionCatalog.vehicleMaintenances,
              importSessionId: importSessionId,
              pruneErrors: pruneErrors,
            );
          } else if (colKey == BackupCollectionCatalog.personalFunds) {
            for (final pair in const [
              (BackupCollectionCatalog.fundContributions, 'contributions'),
              (BackupCollectionCatalog.fundExpenses, 'expenses'),
              (BackupCollectionCatalog.fundAudits, 'fund_audits'),
            ]) {
              if (scopedCollections.contains(pair.$1)) {
                await _pruneSubcollectionKeepingSession(
                  parentDocRef: doc.reference,
                  subName: pair.$2,
                  colKey: pair.$1,
                  importSessionId: importSessionId,
                  pruneErrors: pruneErrors,
                );
              }
            }
          }
          continue;
        }
        if (doc.data()['lastRestoredSessionId'] == importSessionId) continue;

        if (colKey == BackupCollectionCatalog.vehicles) {
          for (final sub in const ['maintenances', 'fuel_logs']) {
            try {
              final subDocs = await _fetchCollectionPaginated(
                doc.reference.collection(sub),
              );
              for (final s in subDocs) {
                if (_onBeforePrune != null) {
                  await _onBeforePrune(
                    BackupCollectionCatalog.vehicleMaintenances,
                    s.id,
                  );
                }
                await s.reference.delete();
              }
            } catch (e) {
              pruneErrors.add(
                'Lỗi xóa subcollection "$sub" của xe "${doc.id}": ${_safeErrorMessage(e)}',
              );
            }
          }
        } else if (colKey == BackupCollectionCatalog.personalFunds) {
          for (final sub in const [
            'contributions',
            'expenses',
            'fund_audits',
          ]) {
            try {
              final subDocs = await _fetchCollectionPaginated(
                doc.reference.collection(sub),
              );
              for (final s in subDocs) {
                if (_onBeforePrune != null) {
                  await _onBeforePrune(
                    BackupCollectionCatalog.personalFunds,
                    s.id,
                  );
                }
                await s.reference.delete();
              }
            } catch (e) {
              pruneErrors.add(
                'Lỗi xóa subcollection "$sub" của quỹ "${doc.id}": ${_safeErrorMessage(e)}',
              );
            }
          }
        }
        try {
          if (_onBeforePrune != null) {
            await _onBeforePrune(colKey, doc.id);
          }
          await doc.reference.delete();
        } catch (e) {
          pruneErrors.add(
            'Lỗi xóa bản ghi cũ "$colKey/${doc.id}": ${_safeErrorMessage(e)}',
          );
        }
      }
    }

    if (scopedCollections.contains(BackupCollectionCatalog.transactions)) {
      for (final tx in existingTxs) {
        if (incomingTxIdSet.contains(tx.id)) continue;
        if (immutableVerifiedTxIds.contains(tx.id)) {
          warnings.add(
            'Đã giữ nguyên giao dịch ngân hàng xác thực "${tx.id}" (bất biến).',
          );
          continue;
        }
        try {
          if (_onBeforePrune != null) {
            await _onBeforePrune(BackupCollectionCatalog.transactions, tx.id);
          }
          await _userCol(targetUserId, 'transactions').doc(tx.id).delete();
        } catch (e) {
          pruneErrors.add(
            'Lỗi xóa giao dịch cũ "${tx.id}": ${_safeErrorMessage(e)}',
          );
        }
      }
    }

    if (scopedCollections.contains(BackupCollectionCatalog.wallets)) {
      for (final w in existingWallets) {
        if (incomingWalletIdSet.contains(w.id)) continue;
        if (verifiedProtectedWalletIds.contains(w.id)) {
          try {
            if (_onBeforePrune != null) {
              await _onBeforePrune(BackupCollectionCatalog.wallets, w.id);
            }
            await _userCol(targetUserId, 'wallets').doc(w.id).update({
              'isArchived': true,
              'archivedByRestoreSessionId': importSessionId,
              'updatedAt': Timestamp.fromDate(DateTime.now()),
            });
            warnings.add(
              'Đã giữ lại ví "${w.name}" (chuyển sang lưu trữ) vì còn giao dịch ngân hàng đã xác thực.',
            );
          } catch (e) {
            pruneErrors.add(
              'Lỗi lưu trữ ví bảo vệ "${w.name}": ${_safeErrorMessage(e)}',
            );
          }
          continue;
        }
        try {
          if (_onBeforePrune != null) {
            await _onBeforePrune(BackupCollectionCatalog.wallets, w.id);
          }
          await _userCol(targetUserId, 'wallets').doc(w.id).delete();
        } catch (e) {
          pruneErrors.add('Lỗi xóa ví cũ "${w.name}": ${_safeErrorMessage(e)}');
        }
      }
    }
  }

  Future<void> _pruneSubcollectionKeepingSession({
    required DocumentReference<Map<String, dynamic>> parentDocRef,
    required String subName,
    required String colKey,
    required String importSessionId,
    required List<String> pruneErrors,
  }) async {
    try {
      final subDocs = await _fetchCollectionPaginated(
        parentDocRef.collection(subName),
      );
      for (final s in subDocs) {
        if (s.data()['lastRestoredSessionId'] == importSessionId) continue;
        if (_onBeforePrune != null) {
          await _onBeforePrune(colKey, s.id);
        }
        await s.reference.delete();
      }
    } catch (e) {
      pruneErrors.add(
        'Lỗi dọn subcollection "$colKey": ${_safeErrorMessage(e)}',
      );
    }
  }

  Future<void> _upsertWalletMetadata({
    required String userId,
    required _IncomingWalletSpec spec,
    required String lastRestoredSessionId,
  }) async {
    final docRef = _userCol(userId, 'wallets').doc(spec.targetId);
    await docRef.update({
      'name': spec.name,
      'type': spec.type.name,
      'bankCode': spec.bankCode,
      'maskedAccount': spec.maskedAccount,
      if (spec.creditLimitMinor != null)
        'creditLimitMinor': spec.creditLimitMinor,
      'isEstimatedBalance': spec.isEstimatedBalance,
      'lastRestoredSessionId': lastRestoredSessionId,
      'updatedAt': Timestamp.fromDate(DateTime.now()),
    });
  }

  Future<TransactionEntity> _writeRestoredTransactionDirect({
    required String targetUserId,
    required _IncomingTxSpec tx,
    required String? reversedByIdInPlan,
    required int? walletBalanceSnapshot,
    required String lastRestoredSessionId,
  }) async {
    final txRef = _userCol(targetUserId, 'transactions').doc(tx.targetId);
    final now = DateTime.now();
    final resolvedCategoryName = tx.categoryName.trim().isEmpty
        ? 'Chi tiêu khác'
        : tx.categoryName.trim();
    final resolvedVerificationStatus = reversedByIdInPlan != null
        ? LedgerVerificationStatuses.reversed
        : (tx.verificationStatus ??
              LedgerVerificationStatuses.fromVerification(tx.verification));
    final resolvedFingerprint =
        tx.raw['crossSourceFingerprint']?.toString() ??
        'restore_${tx.targetId}';
    final resolvedBalanceAfter = tx.balanceAfterMinor ?? walletBalanceSnapshot;
    final payload = TransactionModel.toFirestoreMap(
      id: tx.targetId,
      operationId: tx.targetId,
      ownerId: targetUserId,
      walletId: tx.mappedWalletId,
      targetWalletId: tx.mappedTargetWalletId,
      categoryId: tx.categoryId,
      categoryName: resolvedCategoryName,
      kind: tx.kind,
      direction: tx.direction,
      amountMinor: tx.amountMinor,
      merchant: tx.merchant,
      note: tx.note,
      occurredAt: tx.occurredAt,
      sourceKind: tx.sourceKind,
      verification: tx.verification,
      verificationStatus: resolvedVerificationStatus,
      crossSourceFingerprint: resolvedFingerprint,
      reversalOfId: tx.mappedReversalOfId,
      reversedById: reversedByIdInPlan,
      isVehicleMaintenanceHint: tx.isVehicleMaintenanceHint,
      isRefund: tx.isRefund,
      splitLines: tx.splitLines,
      balanceAfterMinor: resolvedBalanceAfter,
      observedBalanceMinor: null,
      walletName: tx.raw['walletName']?.toString(),
      now: now,
    );
    payload['ledgerApplied'] = tx.ledgerApplied;
    payload['lastRestoredSessionId'] = lastRestoredSessionId;
    final rawMonthKey = tx.raw['monthKey']?.toString().trim();
    if (rawMonthKey != null && rawMonthKey.isNotEmpty) {
      payload['monthKey'] = rawMonthKey;
    }
    if (tx.isRecurringCandidate) {
      payload['isRecurringCandidate'] = true;
    }
    await txRef.set(payload);
    final resolvedMonthKey =
        (payload['monthKey'] as String?) ??
        '${tx.occurredAt.year.toString().padLeft(4, '0')}-${tx.occurredAt.month.toString().padLeft(2, '0')}';
    return TransactionEntity(
      id: tx.targetId,
      operationId: tx.targetId,
      ownerId: targetUserId,
      walletId: tx.mappedWalletId,
      targetWalletId: tx.mappedTargetWalletId,
      categoryId: tx.categoryId,
      categoryName: resolvedCategoryName,
      kind: tx.kind,
      direction: tx.direction,
      amountMinor: tx.amountMinor,
      merchant: tx.merchant,
      note: tx.note,
      occurredAt: tx.occurredAt,
      monthKey: resolvedMonthKey,
      sourceKind: tx.sourceKind,
      verification: tx.verification,
      verificationStatus: resolvedVerificationStatus,
      crossSourceFingerprint: resolvedFingerprint,
      reversalOfId: tx.mappedReversalOfId,
      reversedById: reversedByIdInPlan,
      isVehicleMaintenanceHint: tx.isVehicleMaintenanceHint,
      isRefund: tx.isRefund,
      isRecurringCandidate: tx.isRecurringCandidate,
      splitLines: tx.splitLines,
      balanceAfterMinor: resolvedBalanceAfter,
      balanceType: resolvedBalanceAfter != null
          ? TransactionBalanceType.estimatedWalletBalance
          : TransactionBalanceType.unknownBalance,
      ledgerApplied: tx.ledgerApplied,
      walletName: tx.raw['walletName']?.toString(),
    );
  }

  Future<WalletEntity> _createMissingWalletDeterministic({
    required String userId,
    required _IncomingWalletSpec spec,
    required int openingBalanceMinor,
    String? lastRestoredSessionId,
  }) async {
    final docRef = _userCol(userId, 'wallets').doc(spec.targetId);
    final now = DateTime.now();
    await _firestore.runTransaction((tx) async {
      final snap = await tx.get(docRef);
      if (snap.exists) return;
      tx.set(docRef, {
        'id': spec.targetId,
        'ownerId': userId,
        'name': spec.name,
        'type': spec.type.name,
        'bankCode': spec.bankCode,
        'maskedAccount': spec.maskedAccount,
        'balanceMinor': openingBalanceMinor,
        if (spec.creditLimitMinor != null)
          'creditLimitMinor': spec.creditLimitMinor,
        'isEstimatedBalance': spec.isEstimatedBalance,
        if (lastRestoredSessionId != null)
          'lastRestoredSessionId': lastRestoredSessionId,
        'createdAt': Timestamp.fromDate(now),
        'updatedAt': Timestamp.fromDate(now),
      });
    });
    final snap = await docRef.get();
    return WalletModel.fromFirestore(snap).toEntity();
  }

  Future<void> _resetWalletBalanceWithAudit({
    required String userId,
    required WalletEntity wallet,
    required int targetBalanceMinor,
    required String operationTag,
    String? lastRestoredSessionId,
  }) async {
    final walletRef = _userCol(userId, 'wallets').doc(wallet.id);
    final auditId = 'aud_$operationTag';
    final auditRef = _userCol(userId, 'ledger_audits').doc(auditId);
    final now = DateTime.now();
    final ts = Timestamp.fromDate(now);

    await _firestore.runTransaction((tx) async {
      final wSnap = await tx.get(walletRef);
      if (!wSnap.exists) return;
      final currBal = (wSnap.data()?['balanceMinor'] as num?)?.toInt() ?? 0;
      if (currBal == targetBalanceMinor) return;
      final delta = targetBalanceMinor - currBal;
      final auditRes = LedgerIntegrityEngine.buildAndValidateAudit(
        auditId: auditId,
        operationId: operationTag,
        transactionId: operationTag,
        walletId: wallet.id,
        previousBalanceMinor: currBal,
        deltaAmountMinor: delta,
        newBalanceMinor: targetBalanceMinor,
        createdAt: now,
        actorId: userId,
        source: 'backup_restore_reset',
        verificationStatus: LedgerVerificationStatuses.userConfirmed,
        walletName: wallet.name,
        kind: 'adjustment',
      );
      if (auditRes is Err<LedgerAuditRecord>) {
        throw AppException(
          code: auditRes.failure.code,
          message: auditRes.failure.message,
        );
      }
      tx.set(
        auditRef,
        (auditRes as Success<LedgerAuditRecord>).value.toPayloadMap(
          createdAtValue: ts,
        ),
      );
      tx.update(walletRef, {
        'balanceMinor': targetBalanceMinor,
        'lastAuditId': auditId,
        if (lastRestoredSessionId != null)
          'lastRestoredSessionId': lastRestoredSessionId,
        'updatedAt': ts,
      });
    });
  }

  Future<TransactionEntity> _restoreNonReversalTransaction({
    required String targetUserId,
    required _IncomingTxSpec tx,
    String? lastRestoredSessionId,
  }) async {
    if (!tx.ledgerApplied) {
      // Provisional / needsReview / rejected transactions do NOT mutate wallet balance.
      final txRef = _userCol(targetUserId, 'transactions').doc(tx.targetId);
      final now = DateTime.now();
      await _firestore.runTransaction((fTx) async {
        final existing = await fTx.get(txRef);
        if (existing.exists) return;
        final payload = TransactionModel.toFirestoreMap(
          id: tx.targetId,
          operationId: tx.targetId,
          ownerId: targetUserId,
          walletId: tx.mappedWalletId,
          targetWalletId: tx.mappedTargetWalletId,
          categoryId: tx.categoryId,
          categoryName: tx.categoryName,
          kind: tx.kind,
          direction: tx.direction,
          amountMinor: tx.amountMinor,
          merchant: tx.merchant,
          note: tx.note,
          occurredAt: tx.occurredAt,
          sourceKind: tx.sourceKind,
          verification: tx.verification,
          verificationStatus:
              tx.verificationStatus ??
              LedgerVerificationStatuses.fromVerification(tx.verification),
          crossSourceFingerprint:
              tx.raw['crossSourceFingerprint']?.toString() ??
              'restore_${tx.targetId}',
          isVehicleMaintenanceHint: tx.isVehicleMaintenanceHint,
          isRefund: tx.isRefund,
          splitLines: tx.splitLines,
          balanceAfterMinor: tx.balanceAfterMinor,
          observedBalanceMinor: tx.observedBalanceMinor,
          walletName: tx.raw['walletName']?.toString(),
          now: now,
        );
        payload['ledgerApplied'] = false;
        if (lastRestoredSessionId != null) {
          payload['lastRestoredSessionId'] = lastRestoredSessionId;
        }
        fTx.set(txRef, payload);
      });
      final snap = await txRef.get();
      return TransactionModel.fromFirestore(snap).entity;
    }

    final validSplitLines =
        (tx.kind == TransactionKind.expense &&
            tx.splitLines.isNotEmpty &&
            tx.splitLines.fold<int>(0, (s, l) => s + l.amountMinor) ==
                tx.amountMinor)
        ? tx.splitLines
        : const <TransactionSplitLine>[];

    final res = await _createTransactionUseCase(
      CreateTransactionParams(
        operationId: tx.targetId,
        userId: targetUserId,
        walletId: tx.mappedWalletId,
        targetWalletId: tx.mappedTargetWalletId,
        categoryId: tx.categoryId,
        categoryName: tx.categoryName.trim().isEmpty
            ? 'Chi tiêu khác'
            : tx.categoryName.trim(),
        kind: tx.kind,
        amountMinor: tx.amountMinor,
        merchant: tx.merchant,
        note: tx.note,
        occurredAt: tx.occurredAt,
        splitLines: validSplitLines,
      ),
    );
    if (res is Err<TransactionEntity>) {
      throw AppException(code: res.failure.code, message: res.failure.message);
    }
    var created = (res as Success<TransactionEntity>).value;

    // Preserve extended verification / provenance / monthKey metadata when present.
    final rawMonthKey = tx.raw['monthKey']?.toString().trim();
    final needsMonthKeyRestore =
        rawMonthKey != null &&
        rawMonthKey.isNotEmpty &&
        rawMonthKey != created.monthKey;
    final needsMetadataMerge =
        needsMonthKeyRestore ||
        tx.isRefund ||
        tx.isRecurringCandidate ||
        tx.sourceKind != TransactionSourceKind.manual ||
        tx.verification == TransactionVerification.verified ||
        tx.verification == TransactionVerification.matchedPaymentOrder ||
        tx.referenceCode != null ||
        tx.observedBalanceMinor != null ||
        tx.bankCode != null ||
        tx.accountMasked != null ||
        tx.counterpartyDisplay != null ||
        tx.externalTransactionId != null ||
        tx.connectionId != null ||
        tx.sourceProvider != null ||
        tx.reconciliationStatus != null ||
        tx.sourceEventKey != null ||
        tx.receivedAt != null;

    if (needsMetadataMerge &&
        !LedgerIntegrityEngine.isImmutableVerified(created)) {
      final txRef = _userCol(targetUserId, 'transactions').doc(tx.targetId);
      final updates = <String, dynamic>{
        if (needsMonthKeyRestore) 'monthKey': rawMonthKey,
        'sourceKind': tx.sourceKind.name,
        'verification': tx.verification.name,
        'verificationStatus':
            tx.verificationStatus ??
            LedgerVerificationStatuses.fromVerification(tx.verification),
        if (tx.isRefund) 'isRefund': true,
        if (tx.isRecurringCandidate) 'isRecurringCandidate': true,
        if (tx.referenceCode != null) 'referenceCode': tx.referenceCode,
        if (tx.observedBalanceMinor != null)
          'observedBalanceMinor': tx.observedBalanceMinor,
        if (tx.observedBalanceMinor != null && tx.observedBalanceMinor! > 0)
          'balanceType': TransactionBalanceType.observedBankBalance.name,
        if (tx.bankCode != null) 'bankCode': tx.bankCode,
        if (tx.accountMasked != null) 'accountMasked': tx.accountMasked,
        if (tx.counterpartyDisplay != null)
          'counterpartyDisplay': tx.counterpartyDisplay,
        if (tx.externalTransactionId != null)
          'externalTransactionId': tx.externalTransactionId,
        if (tx.connectionId != null) 'connectionId': tx.connectionId,
        if (tx.sourceProvider != null) 'sourceProvider': tx.sourceProvider,
        if (tx.reconciliationStatus != null)
          'reconciliationStatus': tx.reconciliationStatus,
        if (tx.sourceEventKey != null) 'sourceEventKey': tx.sourceEventKey,
        if (tx.receivedAt != null)
          'receivedAt': Timestamp.fromDate(tx.receivedAt!),
      };
      await txRef.update(updates);
      final refreshed = await txRef.get();
      created = TransactionModel.fromFirestore(refreshed).entity;
    }

    return created;
  }

  Future<TransactionEntity> _restoreReversalTransaction({
    required String targetUserId,
    required _IncomingTxSpec rev,
    required Map<String, TransactionEntity> existingTxById,
  }) async {
    final origId = rev.mappedReversalOfId;
    final origExisting = origId != null ? existingTxById[origId] : null;
    final canUseCanonicalReversal =
        origId != null &&
        origExisting != null &&
        !origExisting.isReversed &&
        origExisting.kind != TransactionKind.reversal &&
        origExisting.isConfirmedInLedger &&
        rev.targetId == 'rev_$origId';

    if (canUseCanonicalReversal) {
      final res = await _reverseTransactionUseCase(
        ReverseTransactionParams(
          userId: targetUserId,
          transactionId: origId,
          reason: (rev.note != null && rev.note!.trim().isNotEmpty)
              ? rev.note!.trim()
              : (rev.merchant.trim().isNotEmpty
                    ? rev.merchant.trim()
                    : 'Hoàn tiền / Đảo bút toán'),
        ),
      );
      if (res is Err<TransactionEntity>) {
        throw AppException(
          code: res.failure.code,
          message: res.failure.message,
        );
      }
      existingTxById[origId] = TransactionEntity(
        id: origExisting.id,
        ownerId: origExisting.ownerId,
        walletId: origExisting.walletId,
        targetWalletId: origExisting.targetWalletId,
        categoryId: origExisting.categoryId,
        categoryName: origExisting.categoryName,
        kind: origExisting.kind,
        direction: origExisting.direction,
        amountMinor: origExisting.amountMinor,
        currencyCode: origExisting.currencyCode,
        merchant: origExisting.merchant,
        note: origExisting.note,
        occurredAt: origExisting.occurredAt,
        monthKey: origExisting.monthKey,
        sourceKind: origExisting.sourceKind,
        verification: origExisting.verification,
        crossSourceFingerprint: origExisting.crossSourceFingerprint,
        reversalOfId: origExisting.reversalOfId,
        reversedById: rev.targetId,
        isVehicleMaintenanceHint: origExisting.isVehicleMaintenanceHint,
        splitLines: origExisting.splitLines,
        balanceAfterMinor: origExisting.balanceAfterMinor,
        balanceType: origExisting.balanceType,
        ledgerApplied: origExisting.ledgerApplied,
        walletName: origExisting.walletName,
        verificationStatus: LedgerVerificationStatuses.reversed,
      );

      // Preserve the backup's historical occurredAt / monthKey / merchant on the reversal record.
      final revRef = _userCol(targetUserId, 'transactions').doc(rev.targetId);
      final rawRevMonthKey = rev.raw['monthKey']?.toString().trim();
      final monthKey = (rawRevMonthKey != null && rawRevMonthKey.isNotEmpty)
          ? rawRevMonthKey
          : '${rev.occurredAt.year.toString().padLeft(4, '0')}-${rev.occurredAt.month.toString().padLeft(2, '0')}';
      await revRef.update({
        'occurredAt': Timestamp.fromDate(rev.occurredAt),
        'monthKey': monthKey,
        if (rev.merchant.trim().isNotEmpty) 'merchant': rev.merchant.trim(),
      });
      final refreshed = await revRef.get();
      return TransactionModel.fromFirestore(refreshed).entity;
    }

    // Fallback atomic reversal for orphan reversals or non-canonical reversal doc IDs.
    final revRef = _userCol(targetUserId, 'transactions').doc(rev.targetId);
    final srcWalletRef = _userCol(
      targetUserId,
      'wallets',
    ).doc(rev.mappedWalletId);
    final targetWalletRef =
        (rev.mappedTargetWalletId != null &&
            rev.mappedTargetWalletId!.isNotEmpty)
        ? _userCol(targetUserId, 'wallets').doc(rev.mappedTargetWalletId)
        : null;
    final origRef = origId != null
        ? _userCol(targetUserId, 'transactions').doc(origId)
        : null;

    await _firestore.runTransaction((fTx) async {
      final existingRev = await fTx.get(revRef);
      if (existingRev.exists) return;

      final srcSnap = await fTx.get(srcWalletRef);
      if (!srcSnap.exists) {
        throw const AppException(
          code: 'NOT_FOUND',
          message: 'Không tìm thấy ví nguồn cho bút toán đảo.',
        );
      }
      final srcBal = (srcSnap.data()?['balanceMinor'] as num?)?.toInt() ?? 0;
      final srcName = srcSnap.data()?['name']?.toString() ?? 'Ví nguồn';
      final now = DateTime.now();
      final tsNow = Timestamp.fromDate(now);

      final isTransferRev = targetWalletRef != null;
      final srcDelta = isTransferRev
          ? rev.amountMinor
          : (rev.direction == 'credit' ? rev.amountMinor : -rev.amountMinor);
      final newSrcBal = srcBal + srcDelta;
      final srcAuditId = 'aud_${rev.targetId}_src';
      final srcAudit = LedgerIntegrityEngine.buildAndValidateAudit(
        auditId: srcAuditId,
        operationId: rev.targetId,
        transactionId: rev.targetId,
        walletId: rev.mappedWalletId,
        previousBalanceMinor: srcBal,
        deltaAmountMinor: srcDelta,
        newBalanceMinor: newSrcBal,
        createdAt: now,
        actorId: targetUserId,
        source: 'backup_restore_reversal',
        verificationStatus: LedgerVerificationStatuses.userConfirmed,
        walletName: srcName,
        kind: TransactionKind.reversal.name,
      );
      if (srcAudit is Err<LedgerAuditRecord>) {
        throw AppException(
          code: srcAudit.failure.code,
          message: srcAudit.failure.message,
        );
      }

      DocumentSnapshot<Map<String, dynamic>>? dstSnap;
      if (targetWalletRef != null) {
        dstSnap = await fTx.get(targetWalletRef);
      }
      DocumentSnapshot<Map<String, dynamic>>? origSnap;
      if (origRef != null) {
        origSnap = await fTx.get(origRef);
      }

      fTx.update(srcWalletRef, {
        'balanceMinor': newSrcBal,
        'lastAuditId': srcAuditId,
        'updatedAt': tsNow,
      });
      fTx.set(
        _userCol(targetUserId, 'ledger_audits').doc(srcAuditId),
        (srcAudit as Success<LedgerAuditRecord>).value.toPayloadMap(
          createdAtValue: tsNow,
        ),
      );

      if (targetWalletRef != null && dstSnap != null && dstSnap.exists) {
        final dstBal = (dstSnap.data()?['balanceMinor'] as num?)?.toInt() ?? 0;
        final dstName = dstSnap.data()?['name']?.toString() ?? 'Ví đích';
        final newDstBal = dstBal - rev.amountMinor;
        final dstAuditId = 'aud_${rev.targetId}_dst';
        final dstAudit = LedgerIntegrityEngine.buildAndValidateAudit(
          auditId: dstAuditId,
          operationId: rev.targetId,
          transactionId: rev.targetId,
          walletId: rev.mappedTargetWalletId!,
          previousBalanceMinor: dstBal,
          deltaAmountMinor: -rev.amountMinor,
          newBalanceMinor: newDstBal,
          createdAt: now,
          actorId: targetUserId,
          source: 'backup_restore_reversal',
          verificationStatus: LedgerVerificationStatuses.userConfirmed,
          walletName: dstName,
          kind: TransactionKind.reversal.name,
        );
        if (dstAudit is Err<LedgerAuditRecord>) {
          throw AppException(
            code: dstAudit.failure.code,
            message: dstAudit.failure.message,
          );
        }
        fTx.update(targetWalletRef, {
          'balanceMinor': newDstBal,
          'lastAuditId': dstAuditId,
          'updatedAt': tsNow,
        });
        fTx.set(
          _userCol(targetUserId, 'ledger_audits').doc(dstAuditId),
          (dstAudit as Success<LedgerAuditRecord>).value.toPayloadMap(
            createdAtValue: tsNow,
          ),
        );
      }

      if (origRef != null && origSnap != null && origSnap.exists) {
        fTx.update(origRef, {
          'reversedById': rev.targetId,
          'verificationStatus': LedgerVerificationStatuses.reversed,
          'updatedAt': tsNow,
        });
      }

      fTx.set(
        revRef,
        TransactionModel.toFirestoreMap(
          id: rev.targetId,
          operationId: rev.targetId,
          ownerId: targetUserId,
          walletId: rev.mappedWalletId,
          targetWalletId: rev.mappedTargetWalletId,
          categoryId: rev.categoryId,
          categoryName: rev.categoryName,
          kind: TransactionKind.reversal,
          direction: rev.direction,
          amountMinor: rev.amountMinor,
          merchant: rev.merchant.isEmpty ? '[Đảo bút toán]' : rev.merchant,
          note: rev.note,
          occurredAt: rev.occurredAt,
          sourceKind: rev.sourceKind,
          verification: TransactionVerification.userConfirmed,
          verificationStatus: LedgerVerificationStatuses.userConfirmed,
          crossSourceFingerprint:
              rev.raw['crossSourceFingerprint']?.toString() ??
              'rev_${rev.targetId}',
          reversalOfId: origId,
          balanceAfterMinor: newSrcBal,
          walletName: srcName,
          now: now,
        ),
      );
    });

    final snap = await revRef.get();
    return TransactionModel.fromFirestore(snap).entity;
  }

  Future<Set<String>> _loadExistingIdsForCollection({
    required String userId,
    required String colKey,
    required Map<String, String> vehicleIdMap,
    required Map<String, String> fundIdMap,
  }) async {
    if (colKey == BackupCollectionCatalog.vehicleMaintenances) {
      final ids = <String>{};
      final vehiclesSnap = await _fetchCollectionPaginated(
        _userCol(userId, 'vehicles'),
      );
      for (final vDoc in vehiclesSnap) {
        final mDocs = await _fetchCollectionPaginated(
          vDoc.reference.collection('maintenances'),
        );
        for (final m in mDocs) {
          ids.add('${vDoc.id}::${m.id}');
        }
      }
      return ids;
    }

    if (colKey == BackupCollectionCatalog.fundContributions ||
        colKey == BackupCollectionCatalog.fundExpenses ||
        colKey == BackupCollectionCatalog.fundAudits) {
      final subName = switch (colKey) {
        BackupCollectionCatalog.fundContributions => 'contributions',
        BackupCollectionCatalog.fundExpenses => 'expenses',
        _ => 'fund_audits',
      };
      final ids = <String>{};
      final fSnap = await _fetchCollectionPaginated(
        _userCol(userId, 'personal_funds'),
      );
      for (final fDoc in fSnap) {
        final subDocs = await _fetchCollectionPaginated(
          fDoc.reference.collection(subName),
        );
        for (final sd in subDocs) {
          ids.add('${fDoc.id}::${sd.id}');
        }
      }
      return ids;
    }

    final colName = _firestoreCollectionByBackupKey[colKey];
    if (colName == null) return <String>{};
    final docs = await _fetchCollectionPaginated(_userCol(userId, colName));
    return <String>{for (final d in docs) d.id};
  }

  String _compositeKeyForRow({
    required String colKey,
    required Map<String, dynamic> row,
    required String targetDocId,
    required Map<String, String> vehicleIdMap,
    required Map<String, String> fundIdMap,
  }) {
    if (colKey == BackupCollectionCatalog.vehicleMaintenances) {
      final origVeh = (row['vehicleId'] ?? '').toString().trim();
      final mappedVeh = vehicleIdMap[origVeh] ?? origVeh;
      return '$mappedVeh::$targetDocId';
    }
    if (colKey == BackupCollectionCatalog.fundContributions ||
        colKey == BackupCollectionCatalog.fundExpenses ||
        colKey == BackupCollectionCatalog.fundAudits) {
      final origFund = (row['fundId'] ?? '').toString().trim();
      final mappedFund = fundIdMap[origFund] ?? origFund;
      return '$mappedFund::$targetDocId';
    }
    return targetDocId;
  }

  Future<void> _writeGenericCollectionDoc({
    required String targetUserId,
    required String colKey,
    required String targetDocId,
    required Map<String, dynamic> rawRow,
    required String Function(String? origWalletId) resolveWalletId,
    required Map<String, String> vehicleIdMap,
    required Map<String, String> fundIdMap,
    bool overwriteExisting = false,
    String? lastRestoredSessionId,
  }) async {
    late final DocumentReference<Map<String, dynamic>> docRef;
    if (colKey == BackupCollectionCatalog.vehicleMaintenances) {
      final origVeh = (rawRow['vehicleId'] ?? '').toString().trim();
      final mappedVeh = vehicleIdMap[origVeh] ?? origVeh;
      if (mappedVeh.isEmpty) {
        throw const AppException(
          code: 'VALIDATION_FAILURE',
          message: 'Bản ghi bảo dưỡng thiếu vehicleId.',
        );
      }
      docRef = _userCol(
        targetUserId,
        'vehicles',
      ).doc(mappedVeh).collection('maintenances').doc(targetDocId);
    } else if (colKey == BackupCollectionCatalog.fundContributions ||
        colKey == BackupCollectionCatalog.fundExpenses ||
        colKey == BackupCollectionCatalog.fundAudits) {
      final origFund = (rawRow['fundId'] ?? '').toString().trim();
      final mappedFund = fundIdMap[origFund] ?? origFund;
      if (mappedFund.isEmpty) {
        throw const AppException(
          code: 'VALIDATION_FAILURE',
          message: 'Bản ghi quỹ thiếu fundId.',
        );
      }
      final subName = switch (colKey) {
        BackupCollectionCatalog.fundContributions => 'contributions',
        BackupCollectionCatalog.fundExpenses => 'expenses',
        _ => 'fund_audits',
      };
      docRef = _userCol(
        targetUserId,
        'personal_funds',
      ).doc(mappedFund).collection(subName).doc(targetDocId);
    } else {
      final colName = _firestoreCollectionByBackupKey[colKey];
      if (colName == null) return;
      docRef = _userCol(targetUserId, colName).doc(targetDocId);
    }

    final payload = _prepareFirestorePayload(
      colKey: colKey,
      targetUserId: targetUserId,
      targetDocId: targetDocId,
      rawRow: rawRow,
      resolveWalletId: resolveWalletId,
      vehicleIdMap: vehicleIdMap,
      fundIdMap: fundIdMap,
    );
    if (lastRestoredSessionId != null) {
      payload['lastRestoredSessionId'] = lastRestoredSessionId;
    }

    await _firestore.runTransaction((tx) async {
      final snap = await tx.get(docRef);
      if (snap.exists && !overwriteExisting) return;
      tx.set(docRef, payload);
    });
  }

  static const Set<String> _forbiddenRestoredKeys = <String>{
    '__tsFields',
    'password',
    'pin',
    'otp',
    'apiToken',
    'accessToken',
    'refreshToken',
    'webhookSecret',
    'secretKey',
    'privateKey',
    'credentials',
    'serverBankClaims',
    'sepayToken',
    'sepayApiKey',
    'bearerToken',
    'authToken',
    'verifiedByBank',
    'bankClaimSignature',
  };

  Map<String, dynamic> _prepareFirestorePayload({
    required String colKey,
    required String targetUserId,
    required String targetDocId,
    required Map<String, dynamic> rawRow,
    required String Function(String? origWalletId) resolveWalletId,
    required Map<String, String> vehicleIdMap,
    required Map<String, String> fundIdMap,
  }) {
    final tsFields = <String>{
      ...?_defaultTimestampFields[colKey],
      if (rawRow['__tsFields'] is List)
        for (final f in rawRow['__tsFields'] as List) f.toString(),
    };

    final payload = <String, dynamic>{};
    for (final entry in rawRow.entries) {
      if (_forbiddenRestoredKeys.contains(entry.key)) continue;
      final val = entry.value;
      if (tsFields.contains(entry.key) && val is String && val.isNotEmpty) {
        final dt = DateTime.tryParse(val);
        if (dt != null) {
          payload[entry.key] = Timestamp.fromDate(dt);
          continue;
        }
      }
      payload[entry.key] = val;
    }

    // Rebind identity & deterministic IDs cleanly per collection schema.
    payload['id'] = targetDocId;

    switch (colKey) {
      case BackupCollectionCatalog.tasks:
        payload['createdBy'] = targetUserId;
        payload['assigneeId'] = targetUserId;
        payload['familyId'] = null;
        payload.putIfAbsent('creatorName', () => 'Cá nhân');
        payload.putIfAbsent('assigneeName', () => 'Cá nhân');
        payload.putIfAbsent('priority', () => 'medium');
        payload.putIfAbsent('status', () => 'accepted');
        payload.putIfAbsent('recurrence', () => 'none');
        payload.putIfAbsent(
          'createdAt',
          () => Timestamp.fromDate(DateTime.now()),
        );
        payload.putIfAbsent(
          'updatedAt',
          () => Timestamp.fromDate(DateTime.now()),
        );
      case BackupCollectionCatalog.events:
        payload['ownerId'] = targetUserId;
        payload['familyId'] = null;
        payload['visibility'] = 'privateEvent';
        payload.putIfAbsent('calendarId', () => 'primary');
        payload.putIfAbsent('ownerName', () => 'Cá nhân');
        payload.putIfAbsent('syncStatus', () => 'localOnly');
        payload.putIfAbsent(
          'startsAt',
          () => Timestamp.fromDate(DateTime.now()),
        );
        payload.putIfAbsent('endsAt', () => Timestamp.fromDate(DateTime.now()));
        payload.putIfAbsent(
          'updatedAt',
          () => Timestamp.fromDate(DateTime.now()),
        );
      case BackupCollectionCatalog.vehicles:
        payload['ownerId'] = targetUserId;
        payload.remove('familyId');
        payload.putIfAbsent(
          'lastServiceDate',
          () => Timestamp.fromDate(DateTime.now()),
        );
      case BackupCollectionCatalog.vehicleMaintenances:
        final origVeh = (rawRow['vehicleId'] ?? '').toString().trim();
        payload['vehicleId'] = vehicleIdMap[origVeh] ?? origVeh;
      case BackupCollectionCatalog.bills:
        payload['ownerId'] = targetUserId;
        payload.remove('familyId');
        payload.putIfAbsent(
          'nextDueDate',
          () => Timestamp.fromDate(DateTime.now()),
        );
      case BackupCollectionCatalog.personalFunds:
        payload['ownerId'] = targetUserId;
        payload['familyId'] = null;
        payload['scope'] = 'personal';
      case BackupCollectionCatalog.fundContributions:
        final origFund = (rawRow['fundId'] ?? '').toString().trim();
        payload['fundId'] = fundIdMap[origFund] ?? origFund;
        payload['contributorId'] = targetUserId;
        if (payload['sourceWalletId'] != null &&
            payload['sourceWalletId'].toString().trim().isNotEmpty) {
          payload['sourceWalletId'] = resolveWalletId(
            payload['sourceWalletId'].toString(),
          );
        }
      case BackupCollectionCatalog.fundExpenses:
        final origFund = (rawRow['fundId'] ?? '').toString().trim();
        payload['fundId'] = fundIdMap[origFund] ?? origFund;
        payload['requesterId'] = targetUserId;
      case BackupCollectionCatalog.fundAudits:
        final origFund = (rawRow['fundId'] ?? '').toString().trim();
        payload['fundId'] = fundIdMap[origFund] ?? origFund;
        payload['actorId'] = targetUserId;
      case BackupCollectionCatalog.bankAccounts:
        payload['ownerId'] = targetUserId;
        if (payload['walletId'] != null) {
          payload['walletId'] = resolveWalletId(payload['walletId'].toString());
        }
      case BackupCollectionCatalog.aiPersonalizationRules:
        payload['userId'] = targetUserId;
        payload['ownerId'] = targetUserId;
        if (payload['preferredWalletId'] != null) {
          payload['preferredWalletId'] = resolveWalletId(
            payload['preferredWalletId'].toString(),
          );
        }
      case BackupCollectionCatalog.documents:
        payload['ownerId'] = targetUserId;
        payload['uploadedBy'] = targetUserId;
        payload['familyId'] = null;
        payload['isFamilyShared'] = false;
        payload.remove('localAttachmentPath');
      case BackupCollectionCatalog.notes:
        payload['ownerId'] = targetUserId;
        payload.putIfAbsent(
          'updatedAt',
          () => DateTime.now().toUtc().toIso8601String(),
        );
      case BackupCollectionCatalog.wellnessDaily:
        payload.remove('id');
        payload['dateKey'] = targetDocId;
        payload['ownerId'] = targetUserId;
      case BackupCollectionCatalog.mealPlans:
        payload.remove('id');
        payload['ownerId'] = targetUserId;
      case BackupCollectionCatalog.automationRules:
        payload['ownerId'] = targetUserId;
      default:
        payload['ownerId'] = targetUserId;
    }

    return payload;
  }

  Map<String, dynamic> _walletEntityToMap(WalletEntity w) {
    return <String, dynamic>{
      'id': w.id,
      'ownerId': w.ownerId,
      'name': w.name,
      'type': w.type.name,
      if (w.bankCode != null) 'bankCode': w.bankCode,
      if (w.maskedAccount != null) 'maskedAccount': w.maskedAccount,
      'balanceMinor': w.balanceMinor,
      if (w.creditLimitMinor != null) 'creditLimitMinor': w.creditLimitMinor,
      'isEstimatedBalance': w.isEstimatedBalance,
      if (w.lastAuditId != null) 'lastAuditId': w.lastAuditId,
    };
  }

  Map<String, dynamic> _categoryEntityToMap(CategoryEntity c) {
    return <String, dynamic>{
      'id': c.id,
      'ownerId': c.ownerId,
      'name': c.name,
      'direction': c.direction,
      'iconKey': c.iconKey,
    };
  }

  Map<String, dynamic> _transactionEntityToMap(TransactionEntity t) {
    return <String, dynamic>{
      'id': t.id,
      if (t.operationId != null) 'operationId': t.operationId,
      'ownerId': t.ownerId,
      'walletId': t.walletId,
      if (t.targetWalletId != null) 'targetWalletId': t.targetWalletId,
      if (t.categoryId != null) 'categoryId': t.categoryId,
      'categoryName': t.categoryName,
      'kind': t.kind.name,
      'direction': t.direction,
      'amountMinor': t.amountMinor,
      'currencyCode': t.currencyCode,
      'merchant': t.merchant,
      if (t.note != null) 'note': t.note,
      'occurredAt': t.occurredAt.toUtc().toIso8601String(),
      'monthKey': t.monthKey,
      'sourceKind': t.sourceKind.name,
      'verification': t.verification.name,
      if (t.verificationStatus != null)
        'verificationStatus': t.verificationStatus,
      'crossSourceFingerprint': t.crossSourceFingerprint,
      if (t.reversalOfId != null) 'reversalOfId': t.reversalOfId,
      if (t.reversedById != null) 'reversedById': t.reversedById,
      if (t.isVehicleMaintenanceHint) 'isVehicleMaintenanceHint': true,
      if (t.isRefund) 'isRefund': true,
      if (t.isRecurringCandidate) 'isRecurringCandidate': true,
      if (t.splitLines.isNotEmpty)
        'splitLines': t.splitLines
            .map(
              (s) => <String, dynamic>{
                'categoryName': s.categoryName,
                'amountMinor': s.amountMinor,
                if (s.note != null && s.note!.isNotEmpty) 'note': s.note,
              },
            )
            .toList(),
      if (t.balanceAfterMinor != null) 'balanceAfterMinor': t.balanceAfterMinor,
      if (t.observedBalanceMinor != null)
        'observedBalanceMinor': t.observedBalanceMinor,
      'balanceType': t.balanceType.name,
      'ledgerApplied': t.ledgerApplied,
      if (t.walletName != null) 'walletName': t.walletName,
      if (t.connectionId != null) 'connectionId': t.connectionId,
      if (t.sourceProvider != null) 'sourceProvider': t.sourceProvider,
      if (t.externalTransactionId != null)
        'externalTransactionId': t.externalTransactionId,
      if (t.referenceCode != null) 'referenceCode': t.referenceCode,
      if (t.bankCode != null) 'bankCode': t.bankCode,
      if (t.accountMasked != null) 'accountMasked': t.accountMasked,
      if (t.counterpartyDisplay != null)
        'counterpartyDisplay': t.counterpartyDisplay,
      if (t.receivedAt != null)
        'receivedAt': t.receivedAt!.toUtc().toIso8601String(),
      if (t.reconciliationStatus != null)
        'reconciliationStatus': t.reconciliationStatus,
      if (t.sourceEventKey != null) 'sourceEventKey': t.sourceEventKey,
    };
  }

  Map<String, dynamic> _sanitizeFirestoreDoc(
    String docId,
    Map<String, dynamic> data,
  ) {
    final tsFields = <String>[];
    final out = <String, dynamic>{'id': docId};
    for (final entry in data.entries) {
      final val = entry.value;
      if (val is Timestamp) {
        tsFields.add(entry.key);
        out[entry.key] = val.toDate().toUtc().toIso8601String();
      } else {
        out[entry.key] = _sanitizeNestedValue(val);
      }
    }
    if (tsFields.isNotEmpty) {
      out['__tsFields'] = tsFields;
    }
    return out;
  }

  dynamic _sanitizeNestedValue(dynamic value) {
    if (value is Timestamp) {
      return value.toDate().toUtc().toIso8601String();
    }
    if (value is Map) {
      return <String, dynamic>{
        for (final entry in value.entries)
          entry.key.toString(): _sanitizeNestedValue(entry.value),
      };
    }
    if (value is List) {
      return value.map(_sanitizeNestedValue).toList();
    }
    return value;
  }

  static WalletType _parseWalletType(String raw) => switch (raw) {
    'bank' => WalletType.bank,
    'creditCard' || 'credit_card' => WalletType.creditCard,
    'savings' || 'investment' => WalletType.savings,
    _ => WalletType.cash,
  };

  static TransactionKind _parseTransactionKind(String raw) => switch (raw) {
    'income' => TransactionKind.income,
    'transfer' => TransactionKind.transfer,
    'creditCardPayment' => TransactionKind.creditCardPayment,
    'reversal' => TransactionKind.reversal,
    _ => TransactionKind.expense,
  };

  static TransactionVerification _parseVerification(String? raw) =>
      switch (raw) {
        'provisional' => TransactionVerification.provisional,
        'matchedPaymentOrder' => TransactionVerification.matchedPaymentOrder,
        'verified' => TransactionVerification.verified,
        'rejected' => TransactionVerification.rejected,
        'needsReview' => TransactionVerification.needsReview,
        _ => TransactionVerification.userConfirmed,
      };

  static String _resolveDirection({
    required TransactionKind kind,
    String? rawDirection,
  }) {
    if (rawDirection == 'credit' || rawDirection == 'debit') {
      return rawDirection!;
    }
    return kind == TransactionKind.income ? 'credit' : 'debit';
  }

  static DateTime? _parseDateTime(Object? raw) {
    if (raw is Timestamp) return raw.toDate().toUtc();
    if (raw is DateTime) return raw.toUtc();
    if (raw is String && raw.trim().isNotEmpty) {
      return DateTime.tryParse(raw.trim())?.toUtc();
    }
    if (raw is int) {
      return DateTime.fromMillisecondsSinceEpoch(raw, isUtc: true);
    }
    return null;
  }

  static List<TransactionSplitLine> _parseSplitLines(Object? raw) {
    if (raw is! List) return const <TransactionSplitLine>[];
    return raw
        .whereType<Map<dynamic, dynamic>>()
        .map(
          (item) => TransactionSplitLine(
            categoryName: (item['categoryName'] ?? 'Chi tiêu khác').toString(),
            amountMinor: (item['amountMinor'] as num?)?.toInt() ?? 0,
            note: item['note']?.toString(),
          ),
        )
        .where((l) => l.amountMinor > 0)
        .toList(growable: false);
  }
}

class _IncomingWalletSpec {
  final String origId;
  final String targetId;
  final String name;
  final WalletType type;
  final int recordedBalanceMinor;
  final bool hasRecordedBalance;
  final String? bankCode;
  final String? maskedAccount;
  final int? creditLimitMinor;
  final bool isEstimatedBalance;
  final Map<String, dynamic> raw;

  const _IncomingWalletSpec({
    required this.origId,
    required this.targetId,
    required this.name,
    required this.type,
    required this.recordedBalanceMinor,
    required this.hasRecordedBalance,
    this.bankCode,
    this.maskedAccount,
    this.creditLimitMinor,
    this.isEstimatedBalance = true,
    required this.raw,
  });
}

class _IncomingTxSpec {
  final String origId;
  final String targetId;
  final String mappedWalletId;
  final String? mappedTargetWalletId;
  final String? mappedReversalOfId;
  final String? categoryId;
  final String categoryName;
  final TransactionKind kind;
  final String direction;
  final int amountMinor;
  final String merchant;
  final String? note;
  final DateTime occurredAt;
  final TransactionSourceKind sourceKind;
  final TransactionVerification verification;
  final String? verificationStatus;
  final bool isRefund;
  final bool isVehicleMaintenanceHint;
  final bool isRecurringCandidate;
  final List<TransactionSplitLine> splitLines;
  final int? balanceAfterMinor;
  final int? observedBalanceMinor;
  final String? referenceCode;
  final String? bankCode;
  final String? accountMasked;
  final String? counterpartyDisplay;
  final String? externalTransactionId;
  final String? connectionId;
  final String? sourceProvider;
  final String? reconciliationStatus;
  final String? sourceEventKey;
  final DateTime? receivedAt;
  final bool ledgerApplied;
  final Map<String, dynamic> raw;

  const _IncomingTxSpec({
    required this.origId,
    required this.targetId,
    required this.mappedWalletId,
    this.mappedTargetWalletId,
    this.mappedReversalOfId,
    this.categoryId,
    required this.categoryName,
    required this.kind,
    required this.direction,
    required this.amountMinor,
    required this.merchant,
    this.note,
    required this.occurredAt,
    required this.sourceKind,
    required this.verification,
    this.verificationStatus,
    this.isRefund = false,
    this.isVehicleMaintenanceHint = false,
    this.isRecurringCandidate = false,
    this.splitLines = const <TransactionSplitLine>[],
    this.balanceAfterMinor,
    this.observedBalanceMinor,
    this.referenceCode,
    this.bankCode,
    this.accountMasked,
    this.counterpartyDisplay,
    this.externalTransactionId,
    this.connectionId,
    this.sourceProvider,
    this.reconciliationStatus,
    this.sourceEventKey,
    this.receivedAt,
    required this.ledgerApplied,
    required this.raw,
  });

  bool get isConfirmedInLedger => ledgerApplied;
}

class _MutableStats {
  final String colKey;
  final String labelVi;
  int plannedCount = 0;
  int committedCount = 0;
  int skippedCount = 0;
  int failedCount = 0;

  _MutableStats(this.colKey, this.labelVi);

  BackupCollectionCommitStats toEntity() => BackupCollectionCommitStats(
    collectionKey: colKey,
    labelVi: labelVi,
    plannedCount: plannedCount,
    committedCount: committedCount,
    skippedCount: skippedCount,
    failedCount: failedCount,
  );
}

class _InternalRestorePlan {
  final BackupRestorePlan plan;
  final List<WalletEntity> existingWallets;
  final Map<String, WalletEntity> existingWalletsById;
  final List<TransactionEntity> existingTxs;
  final Map<String, TransactionEntity> existingTxById;
  final Map<String, Map<String, dynamic>> rawExistingTxById;
  final Set<String> immutableVerifiedTxIds;
  final Set<String> verifiedProtectedWalletIds;
  final List<_IncomingWalletSpec> incomingWallets;
  final List<_IncomingTxSpec> incomingTxs;
  final Map<String, int> pendingDeltaByWallet;
  final Map<String, int> reconciledBalanceByWallet;
  final List<String> otherCollectionsOrder;
  final String Function(String colKey, String origId, int index) mapDocId;
  final String Function(String? origWalletId) resolveWalletId;
  final bool strippedForgedClaims;

  const _InternalRestorePlan({
    required this.plan,
    required this.existingWallets,
    required this.existingWalletsById,
    required this.existingTxs,
    required this.existingTxById,
    required this.rawExistingTxById,
    required this.immutableVerifiedTxIds,
    required this.verifiedProtectedWalletIds,
    required this.incomingWallets,
    required this.incomingTxs,
    required this.pendingDeltaByWallet,
    required this.reconciledBalanceByWallet,
    required this.otherCollectionsOrder,
    required this.mapDocId,
    required this.resolveWalletId,
    required this.strippedForgedClaims,
  });
}

class _PreRestoreSnapshot {
  final Map<String, Map<String, Map<String, dynamic>>> topLevel;
  final Map<String, Map<String, Map<String, Map<String, dynamic>>>> vehicleSubs;
  final Map<String, Map<String, Map<String, Map<String, dynamic>>>> fundSubs;
  final String concurrencyToken;

  const _PreRestoreSnapshot({
    required this.topLevel,
    required this.vehicleSubs,
    required this.fundSubs,
    required this.concurrencyToken,
  });
}
