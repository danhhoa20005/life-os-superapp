import 'dart:async';
import 'dart:math' as math;

import '../../domain/entities/voice_engine_capability.dart';
import '../../domain/entities/voice_event.dart';
import '../../domain/entities/voice_model_package.dart';
import '../../domain/entities/voice_session.dart';
import '../../domain/repositories/local_asr_model_repository.dart';
import '../../domain/services/speech_engine_adapter.dart';
import '../datasources/local_asr_model_manager.dart';
import '../datasources/voice_native_channel_datasource.dart';

/// Optional local offline ASR adapter backed by downloaded Apache-2.0 / MIT model packages.
class LocalAsrEngine implements SpeechEngineAdapter {
  final LocalAsrModelRepository _modelRepository;
  final VoiceNativeChannelDataSource _dataSource;
  final int _minRealAsrModelBytes;

  LocalAsrEngine({
    required LocalAsrModelRepository modelRepository,
    required VoiceNativeChannelDataSource dataSource,
    int minRealAsrModelBytes = LocalAsrModelSpec.minRealisticAsrModelBytes,
  }) : _modelRepository = modelRepository,
       _dataSource = dataSource,
       _minRealAsrModelBytes = minRealAsrModelBytes;

  @override
  VoiceEngineId get engineId => VoiceEngineId.localAsr;

  @override
  bool get isStrictlyOffline => true;

  @override
  bool get supportsStreamingPartials => true;

  @override
  Stream<VoiceEnvelopeEvent> get events =>
      _dataSource.events.where((e) => e.engineId == engineId.wireValue);

  @override
  Future<EngineAvailabilityCheck> checkAvailability({
    required String locale,
  }) async {
    final hasModel = await _modelRepository.hasVerifiedInstalledAsrModel();
    final models = await _modelRepository.listModels();
    if (!hasModel) {
      final hasPlaceholderOrUnintegrated = models.any(
        (m) =>
            m.spec.isAcousticAsrModel &&
            (!m.spec.runtimeIntegrated || !m.spec.verifiedInferenceCapable),
      );
      final hasCorrupted = models.any(
        (m) =>
            m.spec.isAcousticAsrModel &&
            m.status == LocalAsrModelStatus.corrupted,
      );
      return EngineAvailabilityCheck(
        engineId: engineId,
        isAvailable: false,
        supportsVietnamese: false,
        reason: hasCorrupted
            ? 'CORRUPTED_OR_PLACEHOLDER_MODEL'
            : (hasPlaceholderOrUnintegrated
                  ? 'RUNTIME_NOT_INTEGRATED'
                  : 'OFFLINE_MODEL_MISSING'),
        serviceVersion: 'local_asr_v2',
        checkedAtEpochMs: DateTime.now().millisecondsSinceEpoch,
      );
    }

    // Defense-in-depth anti-placeholder check when real model list is present:
    // reject any 16 KB stub or unverified runtime even if a repository flag was optimistic.
    if (models.isNotEmpty) {
      var foundRealAcousticModel = false;
      for (final m in models) {
        if (!m.spec.isAcousticAsrModel) continue;
        if (!m.isUsableOffline) continue;
        final requiredMinBytes = math.max(
          m.spec.effectiveMinValidSizeBytes,
          _minRealAsrModelBytes,
        );
        if (m.downloadedBytes < requiredMinBytes) continue;
        if (LocalAsrModelCatalog.isKnownPlaceholderHash(m.spec.sha256Hex)) {
          continue;
        }
        if (m.installedPath != null &&
            !LocalAsrModelManager.isInstalledFileValidSync(
              m,
              minAsrBytes: requiredMinBytes,
            )) {
          continue;
        }
        foundRealAcousticModel = true;
        break;
      }
      if (!foundRealAcousticModel) {
        return EngineAvailabilityCheck(
          engineId: engineId,
          isAvailable: false,
          supportsVietnamese: false,
          reason: 'PLACEHOLDER_OR_BELOW_MIN_SIZE',
          serviceVersion: 'local_asr_v2',
          checkedAtEpochMs: DateTime.now().millisecondsSinceEpoch,
        );
      }
    }

    return EngineAvailabilityCheck(
      engineId: engineId,
      isAvailable: true,
      supportsVietnamese: true,
      reason: 'VERIFIED_LOCAL_MODEL',
      serviceVersion: 'local_asr_v2',
      checkedAtEpochMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  @override
  Future<EngineStartOutcome> startSession({
    required String sessionId,
    required int attemptId,
    required String ownerId,
    required String locale,
    required bool strictOffline,
  }) async {
    final availability = await checkAvailability(locale: locale);
    if (!availability.isAvailable || !availability.supportsVietnamese) {
      return EngineStartOutcome.failure(
        errorKind: VoiceErrorKind.offlineModelMissing,
        errorCode: availability.reason ?? 'OFFLINE_MODEL_MISSING',
      );
    }

    final status = await _dataSource.startListening(
      sessionId: sessionId,
      attemptId: attemptId,
      ownerId: ownerId,
      engineMode: engineId.wireValue,
      preferSystemDialog: false,
      strictOffline: true,
      locale: locale,
    );
    if (status == 'UNSUPPORTED' || status == 'ERROR') {
      return EngineStartOutcome.failure(
        errorKind: VoiceErrorKind.noEngineAvailable,
        errorCode: status,
      );
    }
    return const EngineStartOutcome.success();
  }

  @override
  Future<void> stopSession({
    required String sessionId,
    required int attemptId,
  }) {
    return _dataSource.stopListening(
      sessionId: sessionId,
      attemptId: attemptId,
    );
  }

  @override
  Future<void> cancelSession({
    required String sessionId,
    required int attemptId,
  }) {
    return _dataSource.cancelListening(
      sessionId: sessionId,
      attemptId: attemptId,
    );
  }

  @override
  Future<void> dispose() async {}
}
