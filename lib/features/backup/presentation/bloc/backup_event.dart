import 'package:equatable/equatable.dart';

import '../../../../core/backup/lifeos_backup_restore_engine.dart';

sealed class BackupEvent extends Equatable {
  const BackupEvent();

  @override
  List<Object?> get props => [];
}

final class BackupSummaryRequested extends BackupEvent {
  final String userId;
  const BackupSummaryRequested(this.userId);

  @override
  List<Object?> get props => [userId];
}

final class BackupPendingCheckpointChecked extends BackupEvent {
  final String userId;
  const BackupPendingCheckpointChecked(this.userId);

  @override
  List<Object?> get props => [userId];
}

final class BackupPendingCheckpointRollbackRequested extends BackupEvent {
  final String userId;
  const BackupPendingCheckpointRollbackRequested(this.userId);

  @override
  List<Object?> get props => [userId];
}

final class BackupPendingCheckpointDismissed extends BackupEvent {
  final String userId;
  const BackupPendingCheckpointDismissed(this.userId);

  @override
  List<Object?> get props => [userId];
}

final class BackupRestoreHistoryRequested extends BackupEvent {
  final String userId;
  const BackupRestoreHistoryRequested(this.userId);

  @override
  List<Object?> get props => [userId];
}

final class BackupExportJsonRequested extends BackupEvent {
  final String userId;
  final String passphrase;
  final bool allowPlaintextExport;

  const BackupExportJsonRequested({
    required this.userId,
    this.passphrase = '',
    this.allowPlaintextExport = false,
  });

  @override
  List<Object?> get props => [userId, passphrase, allowPlaintextExport];
}

final class BackupExportCsvRequested extends BackupEvent {
  final String userId;
  const BackupExportCsvRequested(this.userId);

  @override
  List<Object?> get props => [userId];
}

final class BackupArchivePreviewRequested extends BackupEvent {
  final String rawArchiveText;
  final String passphrase;

  const BackupArchivePreviewRequested({
    required this.rawArchiveText,
    this.passphrase = '',
  });

  @override
  List<Object?> get props => [rawArchiveText, passphrase];
}

final class BackupRestoreSubmitted extends BackupEvent {
  final String targetUserId;
  final BackupRestoreMode mode;
  final bool explicitReplaceConfirmation;

  const BackupRestoreSubmitted({
    required this.targetUserId,
    required this.mode,
    this.explicitReplaceConfirmation = false,
  });

  @override
  List<Object?> get props => [targetUserId, mode, explicitReplaceConfirmation];
}

final class BackupFeedbackCleared extends BackupEvent {
  const BackupFeedbackCleared();
}
