import '../../../../core/backup/lifeos_backup_restore_engine.dart';
import '../../../../core/error/app_exception.dart';
import '../../../../core/error/error_mapper.dart';
import '../../../../core/error/failure.dart';
import '../../domain/entities/backup_entities.dart';
import '../../domain/repositories/backup_checkpoint_repository.dart';
import '../../domain/repositories/backup_repository.dart';
import '../../domain/services/backup_archive_codec.dart';
import '../datasources/firestore_backup_remote_datasource.dart';

class BackupRepositoryImpl
    implements BackupRepository, BackupCheckpointRepository {
  final FirestoreBackupRemoteDataSource _remoteDataSource;
  final BackupArchiveCodec _codec;

  const BackupRepositoryImpl({
    required FirestoreBackupRemoteDataSource remoteDataSource,
    BackupArchiveCodec codec = const BackupArchiveCodec(),
  }) : _remoteDataSource = remoteDataSource,
       _codec = codec;

  @override
  Future<Result<BackupOwnerDataSummary>> loadOwnerSummary({
    required String ownerId,
  }) async {
    try {
      final summary = await _remoteDataSource.loadOwnerSummary(
        ownerId: ownerId,
      );
      return Success(summary);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<BackupExportBundle>> exportOwnerData({
    required String ownerId,
    String? passphrase,
    bool allowPlaintextExport = false,
  }) async {
    try {
      final rawCollections = await _remoteDataSource.fetchAllOwnerCollections(
        ownerId: ownerId,
      );
      final collections = BackupArchiveCodec.sanitizeCollectionsForExport(
        ownerId: ownerId,
        collections: rawCollections,
      );
      final cleanPass = (passphrase ?? '').trim();
      final encrypted = cleanPass.isNotEmpty;
      final nowLocal = DateTime.now();
      final nowUtc = nowLocal.toUtc();
      final tzOffsetMinutes = nowLocal.timeZoneOffset.inMinutes;

      final archive = await _codec.createArchiveAsync(
        ownerId: ownerId,
        collections: collections,
        passphrase: cleanPass,
        exportedAtOverride: nowLocal,
        timezoneOffsetMinutesOverride: tzOffsetMinutes,
        allowPlaintextExport: allowPlaintextExport,
      );
      final counts = <String, int>{
        for (final entry in collections.entries) entry.key: entry.value.length,
      };
      final completeness =
          BackupCollectionCatalog.allKeys.every(collections.containsKey)
          ? 'full'
          : 'partial';
      final collectionsChecksum = BackupArchiveCodec.computeCollectionsChecksum(
        collections,
      );
      final manifest = BackupManifest(
        schemaVersion: BackupArchiveCodec.currentSchemaVersion,
        ownerId: ownerId,
        createdAtUtc: nowUtc,
        timezoneOffsetMinutes: tzOffsetMinutes,
        collectionCounts: counts,
        checksum: collectionsChecksum,
        currencyCode: 'VND',
        attachmentsIncluded: false,
        completeness: completeness,
        originScope: 'owner_personal',
        encrypted: encrypted,
      );
      final summary = BackupOwnerDataSummary(
        ownerId: ownerId,
        countsByCollection: counts,
        loadedAt: nowUtc,
      );
      return Success(
        BackupExportBundle(
          archiveContent: archive,
          fileName: encrypted
              ? 'LifeOS_Backup_v4.lfbk.json'
              : 'LifeOS_Backup_v4.json',
          mimeType: 'application/json',
          summary: summary,
          encrypted: encrypted,
          schemaVersion: BackupArchiveCodec.currentSchemaVersion,
          archiveSha256: BackupArchiveCodec.computeArchiveSha256(archive),
          limitationsVi: encrypted
              ? BackupCollectionCatalog.defaultLimitationsVi
              : <String>[
                  BackupArchiveCodec.plaintextExportWarningVi,
                  ...BackupCollectionCatalog.defaultLimitationsVi,
                ],
          manifest: manifest,
        ),
      );
    } on FormatException catch (e) {
      return Err(
        ValidationFailure(
          message: ErrorMapper.redactMessage(
            e.message,
            fallback: 'Không thể tạo tệp sao lưu hợp lệ.',
          ),
        ),
      );
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<BackupExportBundle>> exportTransactionsCsv({
    required String ownerId,
  }) async {
    try {
      final rawCollections = await _remoteDataSource.fetchAllOwnerCollections(
        ownerId: ownerId,
      );
      final collections = BackupArchiveCodec.sanitizeCollectionsForExport(
        ownerId: ownerId,
        collections: rawCollections,
      );
      final wallets =
          collections[BackupCollectionCatalog.wallets] ??
          const <Map<String, dynamic>>[];
      final transactions =
          collections[BackupCollectionCatalog.transactions] ??
          const <Map<String, dynamic>>[];
      final walletNamesById = <String, String>{
        for (final w in wallets)
          if ((w['id'] ?? '').toString().isNotEmpty)
            (w['id'] ?? '').toString(): (w['name'] ?? '').toString(),
      };
      final csv = BackupArchiveCodec.exportTransactionsCsv(
        transactions,
        walletNamesById: walletNamesById,
      );
      final counts = <String, int>{
        BackupCollectionCatalog.wallets: wallets.length,
        BackupCollectionCatalog.transactions: transactions.length,
      };
      final nowLocal = DateTime.now();
      final nowUtc = nowLocal.toUtc();
      final csvSha = BackupArchiveCodec.computeArchiveSha256(csv);
      final summary = BackupOwnerDataSummary(
        ownerId: ownerId,
        countsByCollection: counts,
        loadedAt: nowUtc,
      );
      final manifest = BackupManifest(
        schemaVersion: BackupArchiveCodec.currentSchemaVersion,
        ownerId: ownerId,
        createdAtUtc: nowUtc,
        timezoneOffsetMinutes: nowLocal.timeZoneOffset.inMinutes,
        collectionCounts: counts,
        checksum: csvSha,
        currencyCode: 'VND',
        attachmentsIncluded: false,
        completeness: 'partial',
        originScope: 'owner_personal_transactions_csv',
        encrypted: false,
      );
      return Success(
        BackupExportBundle(
          archiveContent: csv,
          fileName: 'LifeOS_Transactions.csv',
          mimeType: 'text/csv',
          summary: summary,
          encrypted: false,
          schemaVersion: BackupArchiveCodec.currentSchemaVersion,
          archiveSha256: csvSha,
          manifest: manifest,
        ),
      );
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<BackupArchivePreview>> previewAndValidateArchive({
    required String rawArchiveText,
    String? passphrase,
  }) async {
    try {
      final preview = await _codec.previewAndValidateAsync(
        rawArchiveText,
        passphrase: passphrase,
      );
      return Success(preview);
    } on FormatException catch (e) {
      return Err(
        ValidationFailure(
          message: ErrorMapper.redactMessage(
            e.message,
            fallback:
                'Không thể đọc tệp sao lưu — vui lòng kiểm tra mật khẩu hoặc toàn vẹn dữ liệu.',
          ),
        ),
      );
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<BackupRestoreExecutionReport>> restoreOwnerData({
    required String targetUserId,
    required BackupArchivePreview preview,
    required BackupRestoreMode mode,
    required bool explicitReplaceConfirmation,
    void Function(BackupExecutionProgress progress)? onProgress,
  }) async {
    try {
      final report = await _remoteDataSource.restoreAllOwnerCollections(
        targetUserId: targetUserId,
        preview: preview,
        mode: mode,
        explicitReplaceConfirmation: explicitReplaceConfirmation,
        onProgress: onProgress,
        throwOnWriteRollback: mode == BackupRestoreMode.replaceConfirmed,
      );
      return Success(report);
    } on StateError catch (e) {
      return Err(
        ValidationFailure(
          message: ErrorMapper.redactMessage(
            e.message,
            fallback: 'Thao tác khôi phục chưa được xác nhận hợp lệ.',
          ),
        ),
      );
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<BackupPendingRestoreCheckpoint?>> loadPendingCheckpoint({
    required String ownerId,
  }) async {
    try {
      final cp = await _remoteDataSource.loadPendingRestoreCheckpoint(
        ownerId: ownerId,
      );
      return Success(cp);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<BackupRestoreExecutionReport>> rollbackPendingCheckpoint({
    required String ownerId,
  }) async {
    try {
      final report = await _remoteDataSource.rollbackPendingCheckpoint(
        ownerId: ownerId,
      );
      return Success(report);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<void>> dismissPendingCheckpoint({
    required String ownerId,
  }) async {
    try {
      await _remoteDataSource.dismissPendingCheckpoint(ownerId: ownerId);
      return const Success<void>(null);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<List<BackupRestoreJobRecord>>> loadRestoreJobHistory({
    required String ownerId,
  }) async {
    try {
      final history = await _remoteDataSource.loadRestoreJobHistory(
        ownerId: ownerId,
      );
      return Success(history);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }
}
