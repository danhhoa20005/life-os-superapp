import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';

import '../../../../core/error/app_exception.dart';
import '../../../../core/error/error_mapper.dart';
import '../../../../core/error/failure.dart';
import '../../domain/entities/backup_entities.dart';
import '../../domain/repositories/backup_file_share_service.dart';
import '../../domain/usecases/backup_usecases.dart';
import 'backup_event.dart';
import 'backup_state.dart';

class BackupBloc extends Bloc<BackupEvent, BackupState> {
  final LoadBackupOwnerSummaryUseCase _loadSummary;
  final ExportFullBackupUseCase _exportFullBackup;
  final ExportTransactionsCsvUseCase _exportTransactionsCsv;
  final PreviewBackupArchiveUseCase _previewArchive;
  final RestoreBackupArchiveUseCase _restoreArchive;
  final BackupFileShareService _fileShareService;
  final CheckPendingRestoreCheckpointUseCase _checkPendingCheckpoint;
  final RollbackPendingRestoreCheckpointUseCase _rollbackPendingCheckpoint;
  final DismissPendingRestoreCheckpointUseCase _dismissPendingCheckpoint;
  final LoadBackupRestoreHistoryUseCase _loadRestoreHistory;

  int _toastSeq = 0;

  BackupBloc({
    required LoadBackupOwnerSummaryUseCase loadSummary,
    required ExportFullBackupUseCase exportFullBackup,
    required ExportTransactionsCsvUseCase exportTransactionsCsv,
    required PreviewBackupArchiveUseCase previewArchive,
    required RestoreBackupArchiveUseCase restoreArchive,
    required BackupFileShareService fileShareService,
    CheckPendingRestoreCheckpointUseCase? checkPendingCheckpoint,
    RollbackPendingRestoreCheckpointUseCase? rollbackPendingCheckpoint,
    DismissPendingRestoreCheckpointUseCase? dismissPendingCheckpoint,
    LoadBackupRestoreHistoryUseCase? loadRestoreHistory,
  }) : _loadSummary = loadSummary,
       _exportFullBackup = exportFullBackup,
       _exportTransactionsCsv = exportTransactionsCsv,
       _previewArchive = previewArchive,
       _restoreArchive = restoreArchive,
       _fileShareService = fileShareService,
       _checkPendingCheckpoint =
           checkPendingCheckpoint ??
           CheckPendingRestoreCheckpointUseCase(loadSummary.backupRepository),
       _rollbackPendingCheckpoint =
           rollbackPendingCheckpoint ??
           RollbackPendingRestoreCheckpointUseCase(
             loadSummary.backupRepository,
           ),
       _dismissPendingCheckpoint =
           dismissPendingCheckpoint ??
           DismissPendingRestoreCheckpointUseCase(loadSummary.backupRepository),
       _loadRestoreHistory =
           loadRestoreHistory ??
           LoadBackupRestoreHistoryUseCase(loadSummary.backupRepository),
       super(const BackupState()) {
    on<BackupSummaryRequested>(_onSummaryRequested, transformer: restartable());
    on<BackupPendingCheckpointChecked>(
      _onPendingCheckpointChecked,
      transformer: restartable(),
    );
    on<BackupPendingCheckpointRollbackRequested>(
      _onPendingCheckpointRollbackRequested,
      transformer: sequential(),
    );
    on<BackupPendingCheckpointDismissed>(
      _onPendingCheckpointDismissed,
      transformer: sequential(),
    );
    on<BackupRestoreHistoryRequested>(
      _onRestoreHistoryRequested,
      transformer: restartable(),
    );
    on<BackupExportJsonRequested>(
      _onExportJsonRequested,
      transformer: sequential(),
    );
    on<BackupExportCsvRequested>(
      _onExportCsvRequested,
      transformer: sequential(),
    );
    on<BackupArchivePreviewRequested>(
      _onPreviewRequested,
      transformer: sequential(),
    );
    on<BackupRestoreSubmitted>(_onRestoreSubmitted, transformer: sequential());
    on<BackupFeedbackCleared>(_onFeedbackCleared);
  }

  BackupToastFeedback _toast(String messageVi, BackupToastTone tone) {
    _toastSeq++;
    return BackupToastFeedback(
      sequence: _toastSeq,
      messageVi: ErrorMapper.redactMessage(
        messageVi,
        fallback: 'Đã cập nhật trạng thái sao lưu.',
      ),
      tone: tone,
    );
  }

  String _safeFailureMessage(Failure failure, {required String fallback}) {
    final mapped = ErrorMapper.map(failure);
    return ErrorMapper.redactMessage(mapped.message, fallback: fallback);
  }

  String _safeExceptionMessage(Object error, {required String fallback}) {
    final mapped = ErrorMapper.map(error);
    return ErrorMapper.redactMessage(mapped.message, fallback: fallback);
  }

  Future<
    ({
      bool hasPending,
      String? pendingStatus,
      BackupPendingRestoreCheckpoint? checkpoint,
      List<BackupRestoreJobRecord> history,
    })
  >
  _fetchCheckpointAndHistoryQuietly(String userId) async {
    bool hasPending = false;
    String? pendingStatus;
    BackupPendingRestoreCheckpoint? checkpoint;
    List<BackupRestoreJobRecord> history = state.restoreHistory;
    try {
      final cpRes = await _checkPendingCheckpoint(userId);
      if (cpRes is Success<BackupPendingRestoreCheckpoint?>) {
        final cp = cpRes.value;
        if (cp != null && cp.isPending) {
          hasPending = true;
          pendingStatus = cp.status;
          checkpoint = cp;
        }
      }
    } catch (_) {
      // Non-fatal startup check failure keeps state stable without leaking errors.
    }
    try {
      final histRes = await _loadRestoreHistory(userId);
      if (histRes is Success<List<BackupRestoreJobRecord>>) {
        history = histRes.value;
      }
    } catch (_) {
      // Preserve existing history if history fetch fails.
    }
    return (
      hasPending: hasPending,
      pendingStatus: pendingStatus,
      checkpoint: checkpoint,
      history: history,
    );
  }

  Future<void> _onSummaryRequested(
    BackupSummaryRequested event,
    Emitter<BackupState> emit,
  ) async {
    emit(
      state.copyWith(
        operation: BackupOperationKind.loadingSummary,
        clearSummaryError: true,
      ),
    );
    try {
      final res = await _loadSummary(event.userId);
      final cpSnapshot = await _fetchCheckpointAndHistoryQuietly(event.userId);
      res.fold(
        (failure) => emit(
          state.copyWith(
            operation: BackupOperationKind.idle,
            summaryError: _safeFailureMessage(
              failure,
              fallback: 'Không thể tải thống kê dữ liệu sao lưu.',
            ),
            hasPendingRestoreCheckpoint: cpSnapshot.hasPending,
            pendingCheckpointStatus: cpSnapshot.pendingStatus,
            clearPendingCheckpointStatus: !cpSnapshot.hasPending,
            pendingCheckpoint: cpSnapshot.checkpoint,
            clearPendingCheckpoint: !cpSnapshot.hasPending,
            restoreHistory: cpSnapshot.history,
          ),
        ),
        (summary) => emit(
          state.copyWith(
            operation: BackupOperationKind.idle,
            summary: summary,
            clearSummaryError: true,
            hasPendingRestoreCheckpoint: cpSnapshot.hasPending,
            pendingCheckpointStatus: cpSnapshot.pendingStatus,
            clearPendingCheckpointStatus: !cpSnapshot.hasPending,
            pendingCheckpoint: cpSnapshot.checkpoint,
            clearPendingCheckpoint: !cpSnapshot.hasPending,
            restoreHistory: cpSnapshot.history,
          ),
        ),
      );
    } catch (e) {
      emit(
        state.copyWith(
          operation: BackupOperationKind.idle,
          summaryError: _safeExceptionMessage(
            e,
            fallback: 'Không thể tải thống kê dữ liệu sao lưu.',
          ),
        ),
      );
    }
  }

  Future<void> _onPendingCheckpointChecked(
    BackupPendingCheckpointChecked event,
    Emitter<BackupState> emit,
  ) async {
    emit(
      state.copyWith(
        operation: BackupOperationKind.checkingCheckpoint,
        clearRestoreError: true,
      ),
    );
    try {
      final cpRes = await _checkPendingCheckpoint(event.userId);
      final histRes = await _loadRestoreHistory(event.userId);
      final history = histRes is Success<List<BackupRestoreJobRecord>>
          ? histRes.value
          : state.restoreHistory;

      if (cpRes is Err<BackupPendingRestoreCheckpoint?>) {
        final msg = _safeFailureMessage(
          cpRes.failure,
          fallback: 'Không thể kiểm tra trạng thái khôi phục trước đó.',
        );
        emit(
          state.copyWith(
            operation: BackupOperationKind.idle,
            restoreHistory: history,
            restoreError: msg,
            toastFeedback: _toast(msg, BackupToastTone.error),
          ),
        );
        return;
      }

      final cp = (cpRes as Success<BackupPendingRestoreCheckpoint?>).value;
      if (cp != null && cp.isPending) {
        emit(
          state.copyWith(
            operation: BackupOperationKind.idle,
            hasPendingRestoreCheckpoint: true,
            pendingCheckpointStatus: cp.status,
            pendingCheckpoint: cp,
            restoreHistory: history,
            toastFeedback: _toast(
              cp.safeMessageVi ??
                  'Phát hiện phiên khôi phục dữ liệu bị gián đoạn trước đó.',
              BackupToastTone.warning,
            ),
          ),
        );
      } else {
        emit(
          state.copyWith(
            operation: BackupOperationKind.idle,
            hasPendingRestoreCheckpoint: false,
            clearPendingCheckpointStatus: true,
            clearPendingCheckpoint: true,
            restoreHistory: history,
          ),
        );
      }
    } catch (e) {
      final msg = _safeExceptionMessage(
        e,
        fallback: 'Không thể kiểm tra trạng thái khôi phục trước đó.',
      );
      emit(
        state.copyWith(
          operation: BackupOperationKind.idle,
          restoreError: msg,
          toastFeedback: _toast(msg, BackupToastTone.error),
        ),
      );
    }
  }

  Future<void> _onPendingCheckpointRollbackRequested(
    BackupPendingCheckpointRollbackRequested event,
    Emitter<BackupState> emit,
  ) async {
    emit(
      state.copyWith(
        operation: BackupOperationKind.rollingBack,
        restoreStatus: BackupRestoreLifecycleStatus.restoring,
        clearRestoreError: true,
        progress: const BackupExecutionProgress(
          stageLabelVi: 'Đang hoàn tác phiên khôi phục bị gián đoạn...',
          completedUnits: 0,
          totalUnits: 0,
        ),
      ),
    );
    try {
      final res = await _rollbackPendingCheckpoint(event.userId);
      if (res is Err<BackupRestoreExecutionReport>) {
        final msg = _safeFailureMessage(
          res.failure,
          fallback: 'Không thể hoàn tác phiên khôi phục bị gián đoạn.',
        );
        emit(
          state.copyWith(
            operation: BackupOperationKind.idle,
            restoreStatus: BackupRestoreLifecycleStatus.failed,
            clearProgress: true,
            restoreError: msg,
            toastFeedback: _toast(msg, BackupToastTone.error),
          ),
        );
        return;
      }

      final report = (res as Success<BackupRestoreExecutionReport>).value;
      final refreshedSummaryRes = await _loadSummary(event.userId);
      final refreshedSummary =
          refreshedSummaryRes is Success<BackupOwnerDataSummary>
          ? refreshedSummaryRes.value
          : state.summary;
      final cpSnapshot = await _fetchCheckpointAndHistoryQuietly(event.userId);

      emit(
        state.copyWith(
          operation: BackupOperationKind.idle,
          restoreStatus: BackupRestoreLifecycleStatus.rolledBack,
          clearProgress: true,
          summary: refreshedSummary,
          hasPendingRestoreCheckpoint: cpSnapshot.hasPending,
          pendingCheckpointStatus: cpSnapshot.hasPending
              ? cpSnapshot.pendingStatus
              : 'rolled_back',
          pendingCheckpoint: cpSnapshot.checkpoint,
          clearPendingCheckpoint: !cpSnapshot.hasPending,
          restoreHistory: cpSnapshot.history,
          lastRestoreReport: report,
          clearRestoreError: true,
          toastFeedback: _toast(
            'Đã hoàn tác phiên khôi phục bị gián đoạn về trạng thái an toàn.',
            BackupToastTone.info,
          ),
        ),
      );
    } catch (e) {
      final msg = _safeExceptionMessage(
        e,
        fallback: 'Không thể hoàn tác phiên khôi phục bị gián đoạn.',
      );
      emit(
        state.copyWith(
          operation: BackupOperationKind.idle,
          restoreStatus: BackupRestoreLifecycleStatus.failed,
          clearProgress: true,
          restoreError: msg,
          toastFeedback: _toast(msg, BackupToastTone.error),
        ),
      );
    }
  }

  Future<void> _onPendingCheckpointDismissed(
    BackupPendingCheckpointDismissed event,
    Emitter<BackupState> emit,
  ) async {
    try {
      final res = await _dismissPendingCheckpoint(event.userId);
      if (res is Err<void>) {
        final msg = _safeFailureMessage(
          res.failure,
          fallback: 'Không thể đóng cảnh báo phiên khôi phục.',
        );
        emit(state.copyWith(toastFeedback: _toast(msg, BackupToastTone.error)));
        return;
      }
      emit(
        state.copyWith(
          hasPendingRestoreCheckpoint: false,
          clearPendingCheckpointStatus: true,
          clearPendingCheckpoint: true,
        ),
      );
    } catch (e) {
      emit(
        state.copyWith(
          toastFeedback: _toast(
            _safeExceptionMessage(
              e,
              fallback: 'Không thể đóng cảnh báo phiên khôi phục.',
            ),
            BackupToastTone.error,
          ),
        ),
      );
    }
  }

  Future<void> _onRestoreHistoryRequested(
    BackupRestoreHistoryRequested event,
    Emitter<BackupState> emit,
  ) async {
    try {
      final res = await _loadRestoreHistory(event.userId);
      if (res is Success<List<BackupRestoreJobRecord>>) {
        emit(state.copyWith(restoreHistory: res.value));
      } else if (res is Err<List<BackupRestoreJobRecord>>) {
        emit(
          state.copyWith(
            toastFeedback: _toast(
              _safeFailureMessage(
                res.failure,
                fallback: 'Không thể tải lịch sử khôi phục.',
              ),
              BackupToastTone.error,
            ),
          ),
        );
      }
    } catch (e) {
      emit(
        state.copyWith(
          toastFeedback: _toast(
            _safeExceptionMessage(
              e,
              fallback: 'Không thể tải lịch sử khôi phục.',
            ),
            BackupToastTone.error,
          ),
        ),
      );
    }
  }

  Future<void> _onExportJsonRequested(
    BackupExportJsonRequested event,
    Emitter<BackupState> emit,
  ) async {
    emit(
      state.copyWith(
        operation: BackupOperationKind.exportingJson,
        clearSummaryError: true,
      ),
    );
    try {
      final res = await _exportFullBackup(
        ExportFullBackupParams(
          ownerId: event.userId,
          passphrase: event.passphrase,
          allowPlaintextExport: event.allowPlaintextExport,
        ),
      );
      if (res is Err<BackupExportBundle>) {
        emit(
          state.copyWith(
            operation: BackupOperationKind.idle,
            toastFeedback: _toast(
              _safeFailureMessage(
                res.failure,
                fallback: 'Không thể tạo bản sao lưu.',
              ),
              BackupToastTone.error,
            ),
          ),
        );
        return;
      }

      final bundle = (res as Success<BackupExportBundle>).value;
      emit(
        state.copyWith(
          summary: bundle.summary,
          lastExportedArchive: bundle.archiveContent,
          lastExportBundle: bundle,
        ),
      );
      final shareOutcome = await _fileShareService.shareTextFile(
        fileName: bundle.fileName,
        content: bundle.archiveContent,
        mimeType: bundle.mimeType,
        title: 'Bản sao lưu đầy đủ LifeOS',
      );
      final tone = switch (shareOutcome.status) {
        BackupShareStatus.shared => BackupToastTone.success,
        BackupShareStatus.cancelled => BackupToastTone.info,
        BackupShareStatus.failed => BackupToastTone.error,
      };
      emit(
        state.copyWith(
          operation: BackupOperationKind.idle,
          summary: bundle.summary,
          lastExportedArchive: bundle.archiveContent,
          lastExportBundle: bundle,
          lastShareOutcome: shareOutcome,
          toastFeedback: _toast(shareOutcome.messageVi, tone),
        ),
      );
    } catch (e) {
      emit(
        state.copyWith(
          operation: BackupOperationKind.idle,
          toastFeedback: _toast(
            _safeExceptionMessage(e, fallback: 'Không thể tạo bản sao lưu.'),
            BackupToastTone.error,
          ),
        ),
      );
    }
  }

  Future<void> _onExportCsvRequested(
    BackupExportCsvRequested event,
    Emitter<BackupState> emit,
  ) async {
    emit(
      state.copyWith(
        operation: BackupOperationKind.exportingCsv,
        clearSummaryError: true,
      ),
    );
    try {
      final res = await _exportTransactionsCsv(event.userId);
      if (res is Err<BackupExportBundle>) {
        emit(
          state.copyWith(
            operation: BackupOperationKind.idle,
            toastFeedback: _toast(
              _safeFailureMessage(
                res.failure,
                fallback: 'Không thể xuất giao dịch CSV.',
              ),
              BackupToastTone.error,
            ),
          ),
        );
        return;
      }

      final bundle = (res as Success<BackupExportBundle>).value;
      final shareOutcome = await _fileShareService.shareTextFile(
        fileName: bundle.fileName,
        content: bundle.archiveContent,
        mimeType: bundle.mimeType,
        title: 'Sao kê giao dịch CSV LifeOS',
      );
      final tone = switch (shareOutcome.status) {
        BackupShareStatus.shared => BackupToastTone.success,
        BackupShareStatus.cancelled => BackupToastTone.info,
        BackupShareStatus.failed => BackupToastTone.error,
      };
      emit(
        state.copyWith(
          operation: BackupOperationKind.idle,
          lastExportBundle: bundle,
          lastShareOutcome: shareOutcome,
          toastFeedback: _toast(shareOutcome.messageVi, tone),
        ),
      );
    } catch (e) {
      emit(
        state.copyWith(
          operation: BackupOperationKind.idle,
          toastFeedback: _toast(
            _safeExceptionMessage(e, fallback: 'Không thể xuất giao dịch CSV.'),
            BackupToastTone.error,
          ),
        ),
      );
    }
  }

  Future<void> _onPreviewRequested(
    BackupArchivePreviewRequested event,
    Emitter<BackupState> emit,
  ) async {
    emit(
      state.copyWith(
        operation: BackupOperationKind.previewing,
        clearPreviewError: true,
        clearRestoreError: true,
      ),
    );
    try {
      final res = await _previewArchive(
        PreviewBackupArchiveParams(
          rawArchiveText: event.rawArchiveText,
          passphrase: event.passphrase,
        ),
      );
      res.fold(
        (failure) => emit(
          state.copyWith(
            operation: BackupOperationKind.idle,
            restoreStatus: BackupRestoreLifecycleStatus.idle,
            clearPreview: true,
            clearLastRestoreReport: true,
            previewError: _safeFailureMessage(
              failure,
              fallback: 'Không thể kiểm tra tệp sao lưu.',
            ),
          ),
        ),
        (preview) => emit(
          state.copyWith(
            operation: BackupOperationKind.idle,
            restoreStatus: BackupRestoreLifecycleStatus.previewed,
            preview: preview,
            clearPreviewError: true,
            clearLastRestoreReport: true,
          ),
        ),
      );
    } catch (e) {
      emit(
        state.copyWith(
          operation: BackupOperationKind.idle,
          restoreStatus: BackupRestoreLifecycleStatus.idle,
          clearPreview: true,
          clearLastRestoreReport: true,
          previewError: _safeExceptionMessage(
            e,
            fallback: 'Không thể kiểm tra tệp sao lưu.',
          ),
        ),
      );
    }
  }

  static const Set<String> _rolledBackErrorCodes = <String>{
    'RESTORE_ROLLED_BACK',
    'RESTORE_PRUNE_ROLLED_BACK',
    'RESTORE_VERIFICATION_ROLLED_BACK',
    'CONFLICT_FAILURE',
  };

  Future<void> _onRestoreSubmitted(
    BackupRestoreSubmitted event,
    Emitter<BackupState> emit,
  ) async {
    final currentPreview = state.preview;
    if (currentPreview == null) {
      emit(
        state.copyWith(
          toastFeedback: _toast(
            'Vui lòng kiểm tra toàn vẹn tệp sao lưu trước khi khôi phục.',
            BackupToastTone.warning,
          ),
        ),
      );
      return;
    }

    emit(
      state.copyWith(
        operation: BackupOperationKind.restoring,
        restoreStatus: BackupRestoreLifecycleStatus.restoring,
        clearLastRestoreReport: true,
        clearRestoreError: true,
        progress: const BackupExecutionProgress(
          stageLabelVi: 'Đang chuẩn bị khôi phục dữ liệu...',
          completedUnits: 0,
          totalUnits: 0,
        ),
      ),
    );

    try {
      final res = await _restoreArchive(
        RestoreBackupArchiveParams(
          targetUserId: event.targetUserId,
          preview: currentPreview,
          mode: event.mode,
          explicitReplaceConfirmation: event.explicitReplaceConfirmation,
          onProgress: (p) {
            if (!emit.isDone) {
              emit(
                state.copyWith(
                  progress: BackupExecutionProgress(
                    stageLabelVi: ErrorMapper.redactMessage(
                      p.stageLabelVi,
                      fallback: 'Đang khôi phục dữ liệu...',
                    ),
                    completedUnits: p.completedUnits,
                    totalUnits: p.totalUnits,
                  ),
                ),
              );
            }
          },
        ),
      );

      if (res is Err<BackupRestoreExecutionReport>) {
        final isRolledBack = _rolledBackErrorCodes.contains(res.failure.code);
        final msg = _safeFailureMessage(
          res.failure,
          fallback: isRolledBack
              ? 'Khôi phục bị gián đoạn và đã hoàn tác về trạng thái an toàn.'
              : 'Khôi phục dữ liệu không thành công. Vui lòng thử lại.',
        );
        final cpSnapshot = await _fetchCheckpointAndHistoryQuietly(
          event.targetUserId,
        );
        emit(
          state.copyWith(
            operation: BackupOperationKind.idle,
            restoreStatus: isRolledBack
                ? BackupRestoreLifecycleStatus.rolledBack
                : BackupRestoreLifecycleStatus.failed,
            clearProgress: true,
            hasPendingRestoreCheckpoint: cpSnapshot.hasPending,
            pendingCheckpointStatus: isRolledBack
                ? 'rolled_back'
                : cpSnapshot.pendingStatus,
            clearPendingCheckpointStatus:
                !isRolledBack && !cpSnapshot.hasPending,
            pendingCheckpoint: cpSnapshot.checkpoint,
            clearPendingCheckpoint: !cpSnapshot.hasPending,
            restoreHistory: cpSnapshot.history,
            restoreError: msg,
            toastFeedback: _toast(
              msg,
              isRolledBack ? BackupToastTone.warning : BackupToastTone.error,
            ),
          ),
        );
        return;
      }

      final report = (res as Success<BackupRestoreExecutionReport>).value;
      // Refresh live owner summary, checkpoint & job history after commit.
      final refreshedSummaryRes = await _loadSummary(event.targetUserId);
      final refreshedSummary =
          refreshedSummaryRes is Success<BackupOwnerDataSummary>
          ? refreshedSummaryRes.value
          : state.summary;
      final cpSnapshot = await _fetchCheckpointAndHistoryQuietly(
        event.targetUserId,
      );

      final nextLifecycleStatus = report.rolledBack
          ? BackupRestoreLifecycleStatus.rolledBack
          : (report.isPartialFailure
                ? BackupRestoreLifecycleStatus.partialFailure
                : BackupRestoreLifecycleStatus.completed);

      final tone = report.isCleanSuccess
          ? BackupToastTone.success
          : (report.isPartialFailure
                ? BackupToastTone.error
                : BackupToastTone.warning);

      emit(
        state.copyWith(
          operation: BackupOperationKind.idle,
          restoreStatus: nextLifecycleStatus,
          clearProgress: true,
          summary: refreshedSummary,
          hasPendingRestoreCheckpoint: cpSnapshot.hasPending,
          pendingCheckpointStatus:
              cpSnapshot.pendingStatus ?? report.checkpointStatus,
          clearPendingCheckpointStatus:
              !cpSnapshot.hasPending && report.checkpointStatus == null,
          pendingCheckpoint: cpSnapshot.checkpoint,
          clearPendingCheckpoint: !cpSnapshot.hasPending,
          restoreHistory: cpSnapshot.history,
          lastRestoreReport: report,
          clearRestoreError: true,
          toastFeedback: _toast(
            report.detailsVi.isNotEmpty
                ? ErrorMapper.redactMessage(
                    report.detailsVi.first,
                    fallback: 'Đã hoàn tất xử lý khôi phục.',
                  )
                : 'Đã hoàn tất xử lý khôi phục.',
            tone,
          ),
        ),
      );
    } catch (e) {
      final msg = _safeExceptionMessage(
        e,
        fallback: 'Khôi phục dữ liệu bị gián đoạn. Vui lòng thử lại.',
      );
      final cpSnapshot = await _fetchCheckpointAndHistoryQuietly(
        event.targetUserId,
      );
      emit(
        state.copyWith(
          operation: BackupOperationKind.idle,
          restoreStatus: BackupRestoreLifecycleStatus.failed,
          clearProgress: true,
          hasPendingRestoreCheckpoint: cpSnapshot.hasPending,
          pendingCheckpointStatus: cpSnapshot.pendingStatus,
          clearPendingCheckpointStatus: !cpSnapshot.hasPending,
          pendingCheckpoint: cpSnapshot.checkpoint,
          clearPendingCheckpoint: !cpSnapshot.hasPending,
          restoreHistory: cpSnapshot.history,
          restoreError: msg,
          toastFeedback: _toast(msg, BackupToastTone.error),
        ),
      );
    }
  }

  void _onFeedbackCleared(
    BackupFeedbackCleared event,
    Emitter<BackupState> emit,
  ) {
    emit(state.copyWith(clearToastFeedback: true));
  }
}
