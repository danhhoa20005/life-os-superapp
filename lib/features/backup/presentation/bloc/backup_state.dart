import 'package:equatable/equatable.dart';

import '../../domain/entities/backup_entities.dart';

enum BackupOperationKind {
  idle,
  loadingSummary,
  checkingCheckpoint,
  exportingJson,
  exportingCsv,
  previewing,
  restoring,
  rollingBack,
}

enum BackupToastTone { success, info, warning, error }

final class BackupToastFeedback extends Equatable {
  final int sequence;
  final String messageVi;
  final BackupToastTone tone;

  const BackupToastFeedback({
    required this.sequence,
    required this.messageVi,
    required this.tone,
  });

  @override
  List<Object?> get props => [sequence, messageVi, tone];
}

final class BackupState extends Equatable {
  final BackupOperationKind operation;
  final BackupRestoreLifecycleStatus restoreStatus;
  final BackupOwnerDataSummary? summary;
  final String? summaryError;
  final bool hasPendingRestoreCheckpoint;
  final String? pendingCheckpointStatus;
  final BackupPendingRestoreCheckpoint? pendingCheckpoint;
  final List<BackupRestoreJobRecord> restoreHistory;
  final String? lastExportedArchive;
  final BackupExportBundle? lastExportBundle;
  final BackupShareOutcome? lastShareOutcome;
  final BackupArchivePreview? preview;
  final String? previewError;
  final BackupRestoreExecutionReport? lastRestoreReport;
  final String? restoreError;
  final BackupExecutionProgress? progress;
  final BackupToastFeedback? toastFeedback;

  const BackupState({
    this.operation = BackupOperationKind.idle,
    this.restoreStatus = BackupRestoreLifecycleStatus.idle,
    this.summary,
    this.summaryError,
    this.hasPendingRestoreCheckpoint = false,
    this.pendingCheckpointStatus,
    this.pendingCheckpoint,
    this.restoreHistory = const <BackupRestoreJobRecord>[],
    this.lastExportedArchive,
    this.lastExportBundle,
    this.lastShareOutcome,
    this.preview,
    this.previewError,
    this.lastRestoreReport,
    this.restoreError,
    this.progress,
    this.toastFeedback,
  });

  bool get isBusy => operation != BackupOperationKind.idle;

  BackupState copyWith({
    BackupOperationKind? operation,
    BackupRestoreLifecycleStatus? restoreStatus,
    BackupOwnerDataSummary? summary,
    String? summaryError,
    bool clearSummaryError = false,
    bool? hasPendingRestoreCheckpoint,
    String? pendingCheckpointStatus,
    bool clearPendingCheckpointStatus = false,
    BackupPendingRestoreCheckpoint? pendingCheckpoint,
    bool clearPendingCheckpoint = false,
    List<BackupRestoreJobRecord>? restoreHistory,
    String? lastExportedArchive,
    BackupExportBundle? lastExportBundle,
    BackupShareOutcome? lastShareOutcome,
    BackupArchivePreview? preview,
    bool clearPreview = false,
    String? previewError,
    bool clearPreviewError = false,
    BackupRestoreExecutionReport? lastRestoreReport,
    bool clearLastRestoreReport = false,
    String? restoreError,
    bool clearRestoreError = false,
    BackupExecutionProgress? progress,
    bool clearProgress = false,
    BackupToastFeedback? toastFeedback,
    bool clearToastFeedback = false,
  }) {
    return BackupState(
      operation: operation ?? this.operation,
      restoreStatus: restoreStatus ?? this.restoreStatus,
      summary: summary ?? this.summary,
      summaryError: clearSummaryError
          ? null
          : (summaryError ?? this.summaryError),
      hasPendingRestoreCheckpoint:
          hasPendingRestoreCheckpoint ?? this.hasPendingRestoreCheckpoint,
      pendingCheckpointStatus: clearPendingCheckpointStatus
          ? null
          : (pendingCheckpointStatus ?? this.pendingCheckpointStatus),
      pendingCheckpoint: clearPendingCheckpoint
          ? null
          : (pendingCheckpoint ?? this.pendingCheckpoint),
      restoreHistory: restoreHistory ?? this.restoreHistory,
      lastExportedArchive: lastExportedArchive ?? this.lastExportedArchive,
      lastExportBundle: lastExportBundle ?? this.lastExportBundle,
      lastShareOutcome: lastShareOutcome ?? this.lastShareOutcome,
      preview: clearPreview ? null : (preview ?? this.preview),
      previewError: clearPreviewError
          ? null
          : (previewError ?? this.previewError),
      lastRestoreReport: clearLastRestoreReport
          ? null
          : (lastRestoreReport ?? this.lastRestoreReport),
      restoreError: clearRestoreError
          ? null
          : (restoreError ?? this.restoreError),
      progress: clearProgress ? null : (progress ?? this.progress),
      toastFeedback: clearToastFeedback
          ? null
          : (toastFeedback ?? this.toastFeedback),
    );
  }

  @override
  List<Object?> get props => [
    operation,
    restoreStatus,
    summary,
    summaryError,
    hasPendingRestoreCheckpoint,
    pendingCheckpointStatus,
    pendingCheckpoint,
    restoreHistory,
    lastExportedArchive,
    lastExportBundle,
    lastShareOutcome,
    preview,
    previewError,
    lastRestoreReport,
    restoreError,
    progress,
    toastFeedback,
  ];
}
