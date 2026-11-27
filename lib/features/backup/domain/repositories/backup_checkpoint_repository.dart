import '../../../../core/error/app_exception.dart';
import '../entities/backup_entities.dart';

/// Optional repository capability for startup checkpoint inspection, manual
/// rollback/cleanup of interrupted restores, and non-PII restore job history.
abstract interface class BackupCheckpointRepository {
  Future<Result<BackupPendingRestoreCheckpoint?>> loadPendingCheckpoint({
    required String ownerId,
  });

  Future<Result<BackupRestoreExecutionReport>> rollbackPendingCheckpoint({
    required String ownerId,
  });

  Future<Result<void>> dismissPendingCheckpoint({required String ownerId});

  Future<Result<List<BackupRestoreJobRecord>>> loadRestoreJobHistory({
    required String ownerId,
  });
}
