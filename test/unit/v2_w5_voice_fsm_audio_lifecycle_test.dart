import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:life_os/app/theme/app_theme.dart';
import 'package:life_os/core/di/dependency_injection.dart';
import 'package:life_os/core/motion/lifeos_motion_preferences.dart';
import 'package:life_os/core/motion/lifeos_motion_scope.dart';
import 'package:life_os/core/utils/voice_utterance_completeness.dart';
import 'package:life_os/core/widgets/lifeos_top_toast.dart';
import 'package:life_os/features/voice_assistant/data/datasources/local_asr_model_manager.dart';
import 'package:life_os/features/voice_assistant/data/datasources/voice_native_channel_datasource.dart';
import 'package:life_os/features/voice_assistant/data/engines/local_asr_engine.dart';
import 'package:life_os/features/voice_assistant/data/repositories/voice_capability_repository_impl.dart';
import 'package:life_os/features/voice_assistant/domain/entities/voice_engine_capability.dart';
import 'package:life_os/features/voice_assistant/domain/entities/voice_event.dart';
import 'package:life_os/features/voice_assistant/domain/entities/voice_model_package.dart';
import 'package:life_os/features/voice_assistant/domain/entities/voice_session.dart';
import 'package:life_os/features/voice_assistant/domain/services/engine_selection_policy.dart';
import 'package:life_os/features/voice_assistant/domain/services/monotonic_clock.dart';
import 'package:life_os/features/voice_assistant/domain/services/speech_engine_adapter.dart';
import 'package:life_os/features/voice_assistant/domain/services/transcript_manager.dart';
import 'package:life_os/features/voice_assistant/domain/services/voice_activity_detector.dart';
import 'package:life_os/features/voice_assistant/domain/services/voice_session_coordinator.dart';
import 'package:life_os/features/voice_assistant/presentation/bloc/voice_assistant_bloc.dart';
import 'package:life_os/features/voice_assistant/presentation/bloc/voice_assistant_event.dart';
import 'package:life_os/features/voice_assistant/presentation/pages/voice_diagnostics_page.dart';
import 'package:life_os/features/voice_assistant/presentation/widgets/voice_live_waveform.dart';

class _TestSpeechAdapter implements SpeechEngineAdapter {
  @override
  final VoiceEngineId engineId;

  @override
  final bool isStrictlyOffline;

  @override
  bool get supportsStreamingPartials => true;

  final FakeMonotonicClock clock;
  final StreamController<VoiceEnvelopeEvent> _controller =
      StreamController<VoiceEnvelopeEvent>.broadcast(sync: true);

  bool available = true;
  bool supportsVietnamese = true;
  bool autoEmitReady = true;
  Duration? startDelay;
  int startCalls = 0;
  int stopCalls = 0;
  int cancelCalls = 0;
  int _seq = 0;

  _TestSpeechAdapter({
    required this.engineId,
    required this.isStrictlyOffline,
    required this.clock,
  });

  @override
  Stream<VoiceEnvelopeEvent> get events => _controller.stream;

  @override
  Future<EngineAvailabilityCheck> checkAvailability({
    required String locale,
  }) async {
    return EngineAvailabilityCheck(
      engineId: engineId,
      isAvailable: available,
      supportsVietnamese: supportsVietnamese,
      serviceVersion: 'test_adapter_v2',
      checkedAtEpochMs: clock.wallNow.millisecondsSinceEpoch,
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
    startCalls += 1;
    if (startDelay != null) {
      await Future<void>.delayed(startDelay!);
    }
    if (autoEmitReady) {
      emitEvent(
        sessionId: sessionId,
        attemptId: attemptId,
        type: VoiceEnvelopeEventType.readyForSpeech,
      );
    }
    return EngineStartOutcome.success(
      awaitsExternalActivity: engineId == VoiceEngineId.systemDialog,
    );
  }

  @override
  Future<void> stopSession({
    required String sessionId,
    required int attemptId,
  }) async {
    stopCalls += 1;
  }

  @override
  Future<void> cancelSession({
    required String sessionId,
    required int attemptId,
  }) async {
    cancelCalls += 1;
  }

  void emitEvent({
    required String sessionId,
    required int attemptId,
    required VoiceEnvelopeEventType type,
    String? text,
    double? rmsDb,
    bool isRealPcmEnergy = false,
    VoiceErrorKind? errorKind,
    int? generationToken,
    int? sequenceNumber,
  }) {
    _seq += 1;
    _controller.add(
      VoiceEnvelopeEvent(
        sessionId: sessionId,
        attemptId: attemptId,
        ownerId: 'voice_sheet',
        sequenceNumber: sequenceNumber ?? _seq,
        engineId: engineId.wireValue,
        eventType: type,
        monotonicTimestampMs: clock.elapsedMilliseconds,
        text: text,
        rmsDb: rmsDb,
        isRealPcmEnergy: isRealPcmEnergy,
        errorKind: errorKind,
        generationToken: generationToken,
      ),
    );
  }

  @override
  Future<void> dispose() async {
    await _controller.close();
  }
}

Future<void> _flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

void main() {
  group('W5 M17 Voice FSM, Anti-Placeholder, Audio & Lifecycle Suite', () {
    late Directory tempDir;
    late FakeMonotonicClock clock;
    late FakeVoiceTimerFactory timerFactory;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('lifeos_w5_voice_test_');
      clock = FakeMonotonicClock(initialElapsedMs: 1000);
      timerFactory = FakeVoiceTimerFactory(clock);
    });

    tearDown(() async {
      await sl.reset();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'M17.01a: All 4 repo 16KB placeholder model files are rejected by magic header, size, manager & LocalAsrEngine',
      () async {
        const assetFiles = <String>[
          'assets/models/vosk_model_small_vn_0_4.bin',
          'assets/models/sherpa_onnx_whisper_tiny_int8.bin',
          'assets/models/silero_vad_v5.onnx',
          'assets/models/sherpa_onnx_zipformer_vi_30m_int8.bin',
        ];

        for (final path in assetFiles) {
          final file = File(path);
          expect(file.existsSync(), isTrue, reason: 'Missing asset: $path');
          final bytes = file.readAsBytesSync();
          expect(bytes.length, lessThan(20 * 1024));
          expect(
            LocalAsrModelCatalog.hasPlaceholderMagicHeader(bytes),
            isTrue,
            reason: 'Expected placeholder header detection for $path',
          );
        }

        // Even if someone attempts to force runtimeIntegrated=true + verifiedInferenceCapable=true
        // on the 16KB Vosk placeholder file, BOTH manager and LocalAsrEngine MUST refuse ready!
        final realPlaceholderBytes = File(
          'assets/models/vosk_model_small_vn_0_4.bin',
        ).readAsBytesSync();
        final placeholderSha = sha256.convert(realPlaceholderBytes).toString();
        final spoofedSpec = LocalAsrModelSpec(
          id: 'vosk-model-small-vn-0.4',
          displayNameVi: 'Spoofed 16KB Placeholder',
          runtimeName: 'vosk',
          runtimeLicenseSpdx: 'Apache-2.0',
          modelLicenseSpdx: 'Apache-2.0',
          commercialAllowed: true,
          version: '0.4.0',
          sizeBytes: realPlaceholderBytes.length,
          minValidSizeBytes: LocalAsrModelSpec.minRealisticAsrModelBytes,
          sha256Hex: placeholderSha,
          downloadUrl: 'https://example.com/spoofed.bin',
          sampleRateHz: 16000,
          supportsStreaming: true,
          languageCode: 'vi-VN',
          requiredFiles: const <String>['model.bin'],
          runtimeIntegrated: true,
          verifiedInferenceCapable: true,
          bundledAssetPath: 'assets/models/vosk_model_small_vn_0_4.bin',
        );

        final client = MockClient(
          (_) async => http.Response.bytes(realPlaceholderBytes, 200),
        );
        final manager = LocalAsrModelManager(
          rootDirectory: tempDir,
          httpClient: client,
          catalog: <LocalAsrModelSpec>[spoofedSpec],
        );

        final initialList = await manager.listModels();
        expect(initialList.single.isUsableOffline, isFalse);
        expect(
          initialList.single.lifecyclePhase,
          isNot(VoiceModelLifecyclePhase.ready),
        );
        expect(await manager.hasVerifiedInstalledAsrModel(), isFalse);

        await expectLater(
          manager.downloadModel(spoofedSpec),
          throwsA(isA<LocalAsrCorruptedModelException>()),
        );
        expect(await manager.hasVerifiedInstalledAsrModel(), isFalse);

        // Even if someone writes a 16KB file + self-signed manifest directly to disk,
        // LocalAsrModelManager & LocalAsrEngine still reject it!
        final forgedDir = Directory(
          '${tempDir.path}/voice_models/${spoofedSpec.id}/current',
        )..createSync(recursive: true);
        File(
          '${forgedDir.path}/model.bin',
        ).writeAsBytesSync(realPlaceholderBytes);
        File('${forgedDir.path}/manifest.json').writeAsStringSync(
          jsonEncode(<String, Object?>{
            'id': spoofedSpec.id,
            'version': '0.4.0',
            'sha256Hex': placeholderSha,
            'sizeBytes': realPlaceholderBytes.length,
            'primaryFileName': 'model.bin',
            'requiredFiles': const <String>['model.bin'],
            'commercialAllowed': true,
          }),
        );

        expect(await manager.verifyModelIntegrity(spoofedSpec.id), isFalse);
        expect(await manager.hasVerifiedInstalledAsrModel(), isFalse);

        final ds = VoiceNativeChannelDataSource(clock: clock);
        addTearDown(ds.dispose);
        final localEngine = LocalAsrEngine(
          modelRepository: manager,
          dataSource: ds,
        );
        final check = await localEngine.checkAvailability(locale: 'vi-VN');
        expect(check.isAvailable, isFalse);
        expect(check.supportsVietnamese, isFalse);

        final startAttempt = await localEngine.startSession(
          sessionId: 's_spoof',
          attemptId: 1,
          ownerId: 'test',
          locale: 'vi-VN',
          strictOffline: true,
        );
        expect(startAttempt.started, isFalse);
        expect(startAttempt.errorKind, VoiceErrorKind.offlineModelMissing);
      },
    );

    test(
      'M17.01b: Honest 4-mode capability assessment & safe fallback to OS on-device or manual entry',
      () {
        const policy = EngineSelectionPolicy();
        final now = clock.wallNow.millisecondsSinceEpoch;

        // 1. All 3 speech modes unavailable (no net, old SDK, no real local model) -> manual only
        final manualOnlyEnv = VoiceEnvironmentSnapshot(
          androidSdkInt: 29,
          osBuildFingerprint: 'oem/old/10',
          recognitionServiceVersion: 'none',
          isNetworkAvailable: false,
          isGoogleSpeechAvailable: false,
          isAndroidOnDeviceAvailable: false,
          isSystemDialogAvailable: false,
          nowEpochMs: now,
        );
        final manualSummary = policy.assessCapabilities(
          environment: manualOnlyEnv,
          capabilityEntries: const <VoiceEngineCapabilityEntry>[],
          allowOnlineConsent: true,
          localModelInstalled: false,
        );
        expect(manualSummary.systemOnlineAvailable, isFalse);
        expect(manualSummary.osOnDeviceAvailable, isFalse);
        expect(manualSummary.localRuntimeAvailable, isFalse);
        expect(manualSummary.manualFallbackAvailable, isTrue);
        expect(manualSummary.hasAnySpeechEngine, isFalse);

        final blockedHybrid = policy.selectEngines(
          preference: VoiceRecognitionPreference.hybridAuto,
          environment: manualOnlyEnv,
          capabilityEntries: const <VoiceEngineCapabilityEntry>[],
          allowOnlineConsent: true,
          localModelInstalled: false,
        );
        expect(blockedHybrid.isBlocked, isTrue);

        // 2. Network down, Android 13 On-Device available -> honest fallback to OS On-Device
        final osOnDeviceEnv = VoiceEnvironmentSnapshot(
          androidSdkInt: 33,
          osBuildFingerprint: 'pixel/13',
          recognitionServiceVersion: 'google@13',
          isNetworkAvailable: false,
          isGoogleSpeechAvailable: true,
          isAndroidOnDeviceAvailable: true,
          isSystemDialogAvailable: true,
          nowEpochMs: now,
        );
        final osSummary = policy.assessCapabilities(
          environment: osOnDeviceEnv,
          capabilityEntries: const <VoiceEngineCapabilityEntry>[],
          allowOnlineConsent: true,
          localModelInstalled: false,
        );
        expect(osSummary.systemOnlineAvailable, isFalse);
        expect(osSummary.osOnDeviceAvailable, isTrue);
        expect(osSummary.localRuntimeAvailable, isFalse);
        expect(osSummary.manualFallbackAvailable, isTrue);

        final fallbackSel = policy.selectEngines(
          preference: VoiceRecognitionPreference.hybridAuto,
          environment: osOnDeviceEnv,
          capabilityEntries: const <VoiceEngineCapabilityEntry>[],
          allowOnlineConsent: true,
          localModelInstalled: false,
        );
        expect(fallbackSel.isBlocked, isFalse);
        expect(fallbackSel.orderedEngines, <VoiceEngineId>[
          VoiceEngineId.androidOnDevice,
        ]);
      },
    );

    test(
      'M17.02a: Strict FSM, rapid double-tap mic via BLoC, and stale generation callback drop',
      () async {
        final googleEngine = _TestSpeechAdapter(
          engineId: VoiceEngineId.androidSpeech,
          isStrictlyOffline: false,
          clock: clock,
        )..startDelay = const Duration(milliseconds: 20);
        addTearDown(googleEngine.dispose);

        final modelManager = LocalAsrModelManager(
          rootDirectory: tempDir,
          httpClient: MockClient((_) async => http.Response('', 404)),
        );
        final coordinator = VoiceSessionCoordinator(
          engineRegistry: SpeechEngineRegistry(<SpeechEngineAdapter>[
            googleEngine,
          ]),
          capabilityRepository: VoiceCapabilityRepositoryImpl(
            store: InMemoryVoiceCapabilityStore(),
            clock: clock,
          ),
          modelRepository: modelManager,
          clock: clock,
          timerFactory: timerFactory,
          initialUserId: 'uid_A',
          environmentProvider: () async => VoiceEnvironmentSnapshot(
            androidSdkInt: 34,
            osBuildFingerprint: 'pixel/14',
            recognitionServiceVersion: 'tts@1',
            isNetworkAvailable: true,
            isGoogleSpeechAvailable: true,
            nowEpochMs: clock.wallNow.millisecondsSinceEpoch,
          ),
        );
        final bloc = VoiceAssistantBloc(
          coordinator: coordinator,
          modelRepository: modelManager,
          disposeCoordinatorOnClose: true,
        );
        addTearDown(bloc.close);

        final listeningFuture = bloc.stream
            .firstWhere((s) => s.phase == VoiceSessionPhase.listening)
            .timeout(const Duration(seconds: 5));

        // Rapid double-tap VoiceStartRequested
        bloc.add(
          const VoiceStartRequested(
            ownerId: 'sheet',
            entryPoint: VoiceEntryPoint.voiceSheet,
            userId: 'uid_A',
          ),
        );
        bloc.add(
          const VoiceStartRequested(
            ownerId: 'sheet_duplicate',
            entryPoint: VoiceEntryPoint.voiceSheet,
            userId: 'uid_A',
          ),
        );
        await listeningFuture;
        await _flush();

        expect(googleEngine.startCalls, 1);
        expect(bloc.state.phase, VoiceSessionPhase.listening);
        final activeSid = bloc.state.session.sessionId;
        final activeGen = bloc.state.session.generationToken;
        expect(activeGen, greaterThan(0));

        // Emit event with STALE generationToken -> MUST be dropped!
        googleEngine.emitEvent(
          sessionId: activeSid,
          attemptId: 1,
          generationToken: activeGen - 1,
          type: VoiceEnvelopeEventType.finalResult,
          text: 'STALE GENERATION LEAK 999k',
        );
        await _flush();
        expect(bloc.state.phase, VoiceSessionPhase.listening);
        expect(bloc.state.effectiveText, isEmpty);

        // Emit valid partial + stop -> finalizing -> review -> completed
        googleEngine.emitEvent(
          sessionId: activeSid,
          attemptId: 1,
          generationToken: activeGen,
          type: VoiceEnvelopeEventType.partialResult,
          text: 'Mua cà phê 35k',
        );
        await _flush();
        expect(bloc.state.effectiveText, 'Mua cà phê 35k');

        bloc.add(VoiceStopRequested(sessionId: activeSid));
        await _flush();
        expect(bloc.state.phase, VoiceSessionPhase.finalizing);
        expect(
          bloc.state.session.processingStage,
          VoiceProcessingStage.endpointing,
        );

        googleEngine.emitEvent(
          sessionId: activeSid,
          attemptId: 1,
          generationToken: activeGen,
          type: VoiceEnvelopeEventType.finalResult,
          text: 'Mua cà phê 35k',
        );
        await _flush();
        expect(bloc.state.phase, VoiceSessionPhase.review);
        expect(bloc.state.effectiveText, 'Mua cà phê 35k');

        bloc.add(const VoiceSubmitStarted());
        await _flush();
        expect(bloc.state.phase, VoiceSessionPhase.submitting);

        bloc.add(const VoiceSubmitCompleted());
        await _flush();
        expect(bloc.state.phase, VoiceSessionPhase.completed);
        expect(bloc.state.session.isConfirmed, isTrue);
      },
    );

    test(
      'M17.02b: Mid-listening permission revocation & UID switch (A -> B) abort session and wipe transcript/audio buffer',
      () async {
        final googleEngine = _TestSpeechAdapter(
          engineId: VoiceEngineId.androidSpeech,
          isStrictlyOffline: false,
          clock: clock,
        );
        addTearDown(googleEngine.dispose);

        final modelManager = LocalAsrModelManager(
          rootDirectory: tempDir,
          httpClient: MockClient((_) async => http.Response('', 404)),
        );
        final coordinator = VoiceSessionCoordinator(
          engineRegistry: SpeechEngineRegistry(<SpeechEngineAdapter>[
            googleEngine,
          ]),
          capabilityRepository: VoiceCapabilityRepositoryImpl(
            store: InMemoryVoiceCapabilityStore(),
            clock: clock,
          ),
          modelRepository: modelManager,
          clock: clock,
          timerFactory: timerFactory,
          initialUserId: 'uid_A',
          environmentProvider: () async => VoiceEnvironmentSnapshot(
            androidSdkInt: 34,
            osBuildFingerprint: 'pixel/14',
            recognitionServiceVersion: 'tts@1',
            isNetworkAvailable: true,
            isGoogleSpeechAvailable: true,
            nowEpochMs: clock.wallNow.millisecondsSinceEpoch,
          ),
        );
        addTearDown(coordinator.dispose);

        // Start UID A session and buffer PCM + partial transcript
        final s1 = await coordinator.startSession(
          ownerId: 'sheet',
          entryPoint: VoiceEntryPoint.quickCreate,
          userId: 'uid_A',
        );
        expect(s1.accepted, isTrue);

        final speechSamples = List<int>.generate(320, (i) {
          return (math.sin(2 * math.pi * 400 * i / 16000) * 12000).round();
        });
        coordinator.feedPcm16AudioFrame(speechSamples);
        expect(coordinator.bufferedAudioSampleCount, 320);

        googleEngine.emitEvent(
          sessionId: s1.sessionId!,
          attemptId: 1,
          type: VoiceEnvelopeEventType.partialResult,
          text: 'Chuyển khoản 5 triệu cho An',
        );
        expect(
          coordinator.currentSnapshot.transcript.effectiveText,
          'Chuyển khoản 5 triệu cho An',
        );

        // 1. Mid-listening permission revocation aborts, cancels adapter, wipes audio & transcript
        await coordinator.onMicrophonePermissionRevoked();
        expect(coordinator.currentSession.phase, VoiceSessionPhase.error);
        expect(
          coordinator.currentSession.lastErrorKind,
          VoiceErrorKind.permissionDenied,
        );
        expect(coordinator.bufferedAudioSampleCount, 0);
        expect(coordinator.currentSnapshot.transcript.effectiveText, isEmpty);
        expect(googleEngine.cancelCalls, 1);

        // 2. Restart for UID A, then switch UID A -> UID B mid-session
        await coordinator.resetToIdle();
        final s2 = await coordinator.startSession(
          ownerId: 'sheet',
          entryPoint: VoiceEntryPoint.quickCreate,
          userId: 'uid_A',
        );
        coordinator.feedPcm16AudioFrame(speechSamples);
        googleEngine.emitEvent(
          sessionId: s2.sessionId!,
          attemptId: 1,
          type: VoiceEnvelopeEventType.partialResult,
          text: 'Lương 20 triệu',
        );
        expect(coordinator.bufferedAudioSampleCount, 320);

        await coordinator.onActiveUserChanged('uid_B');
        expect(coordinator.boundUserId, 'uid_B');
        expect(coordinator.currentSession.phase, VoiceSessionPhase.idle);
        expect(coordinator.currentSession.sessionId, isEmpty);
        expect(coordinator.currentSnapshot.transcript.effectiveText, isEmpty);
        expect(coordinator.bufferedAudioSampleCount, 0);
        expect(coordinator.currentSnapshot.diagnostics.recentTimeline, isEmpty);

        // Late callback from UID A session is ignored completely
        googleEngine.emitEvent(
          sessionId: s2.sessionId!,
          attemptId: 1,
          type: VoiceEnvelopeEventType.finalResult,
          text: 'Lương 20 triệu',
        );
        expect(coordinator.currentSession.phase, VoiceSessionPhase.idle);
        expect(coordinator.currentSnapshot.transcript.effectiveText, isEmpty);
      },
    );

    test(
      'M17.04: PCM mono 16kHz normalization, hard-bounded ring buffer, VAD silence/DC/hiss rejection & buffer cleanup',
      () {
        // 1. Format validation & normalization (LE bytes, stereo->mono, 48kHz->16kHz)
        expect(
          Pcm16Normalizer.isValidMono16kHz(sampleRateHz: 16000, channels: 1),
          isTrue,
        );
        expect(
          Pcm16Normalizer.isValidMono16kHz(sampleRateHz: 48000, channels: 2),
          isFalse,
        );

        final leBytes = Uint8List(8);
        final bd = ByteData.sublistView(leBytes);
        bd.setInt16(0, 1000, Endian.little);
        bd.setInt16(2, -1000, Endian.little);
        bd.setInt16(4, 2000, Endian.little);
        bd.setInt16(6, -2000, Endian.little);
        expect(Pcm16Normalizer.fromLittleEndianBytes(leBytes), <int>[
          1000,
          -1000,
          2000,
          -2000,
        ]);

        // Stereo [1000, 3000, -2000, -4000] at 48kHz (6 frames = 12 samples -> 2 mono 16kHz samples)
        final stereo48k = <int>[
          1000,
          3000,
          1000,
          3000,
          1000,
          3000,
          -2000,
          -4000,
          -2000,
          -4000,
          -2000,
          -4000,
        ];
        final normalized = Pcm16Normalizer.normalizeToMono16kHz(
          stereo48k,
          sampleRateHz: 48000,
          channels: 2,
        );
        expect(normalized.length, 2);
        expect(normalized[0], 2000);
        expect(normalized[1], -3000);

        // 2. Hard-bounded ring buffer caps RAM even if huge capacity requested
        final boundedRing = Pcm16RingBuffer(
          sampleRateHz: 16000,
          preRollMs: 300,
          capacitySamples: 100000000, // 100M samples requested
        );
        expect(
          boundedRing.capacitySamples,
          PcmAudioFormatConfig.maxRingBufferSamples,
        );
        expect(
          boundedRing.memoryBytes,
          PcmAudioFormatConfig.maxRingBufferSamples * 2,
        );

        // 3. VAD accuracy: absolute silence, stuck DC bias, and extreme ZCR hiss NEVER trigger speech
        final vad = AdaptiveEnergyZcrVad(
          ringBuffer: Pcm16RingBuffer(
            sampleRateHz: 16000,
            preRollMs: 300,
            capacitySamples: 16000,
          ),
        );

        final absoluteSilence = List<int>.filled(320, 0);
        final silenceRes = vad.processPcm16Frame(
          absoluteSilence,
          sampleRateHz: 16000,
          monotonicTimestampMs: 20,
        );
        expect(silenceRes.isSpeech, isFalse);
        expect(silenceRes.energyDbfs, lessThanOrEqualTo(-110.0));

        // Stuck DC fault: [12000, 12000, ...] has zero AC energy -> must NOT trigger speech!
        final stuckDc = List<int>.filled(320, 12000);
        final dcRes = vad.processPcm16Frame(
          stuckDc,
          sampleRateHz: 16000,
          monotonicTimestampMs: 40,
        );
        expect(dcRes.isSpeech, isFalse);
        expect(dcRes.energyDbfs, lessThanOrEqualTo(-110.0));

        // High-frequency Nyquist hiss: [+15000, -15000, ...] has ZCR = 1.0 -> rejected!
        final hissFrame = List<int>.generate(
          320,
          (i) => i.isEven ? 15000 : -15000,
        );
        final hissRes = vad.processPcm16Frame(
          hissFrame,
          sampleRateHz: 16000,
          monotonicTimestampMs: 60,
        );
        expect(hissRes.isSpeech, isFalse);
        expect(hissRes.zeroCrossingRate, greaterThan(0.9));

        // Real 400 Hz speech starting directly on a fresh VAD -> detected cleanly!
        final freshVad = AdaptiveEnergyZcrVad();
        final moderateSpeech = List<int>.generate(
          320,
          (i) => (math.sin(2 * math.pi * 400 * i / 16000) * 2600).round(),
        );
        final speechOnFrame1 = freshVad.processPcm16Frame(
          moderateSpeech,
          sampleRateHz: 16000,
          monotonicTimestampMs: 100,
        );
        expect(speechOnFrame1.isSpeech, isTrue);

        // Reset wipes ring buffer completely
        freshVad.reset();
        expect(freshVad.ringBuffer.isCleared, isTrue);
        expect(freshVad.ringBuffer.length, 0);
      },
    );

    test(
      'M17.05: Transcript partial->final dedup prevents doubled amount ("mua cà phê 35k") and honors no-store consent',
      () {
        final tm = TranscriptManager();
        tm.beginTurn(sessionId: 's1', attemptId: 1);

        tm.onPartial(
          sessionId: 's1',
          attemptId: 1,
          sequenceNumber: 1,
          text: 'mua cà phê',
        );
        tm.onPartial(
          sessionId: 's1',
          attemptId: 1,
          sequenceNumber: 2,
          text: 'mua cà phê 35k',
        );
        tm.onFinal(
          sessionId: 's1',
          attemptId: 1,
          sequenceNumber: 3,
          text: 'mua cà phê 35k',
        );

        // Even if recognizer emits a semantic equivalent ("35 nghìn") or immediate double-emit,
        // TranscriptManager produces ONE canonical clause -> ONE 35,000 VND draft!
        tm.beginTurn(sessionId: 's2', attemptId: 1, clearExisting: false);
        tm.onFinal(
          sessionId: 's2',
          attemptId: 1,
          sequenceNumber: 1,
          text: 'mua cà phê 35 nghìn',
        );
        expect(tm.effectiveText, 'mua cà phê 35k');

        tm.beginTurn(sessionId: 's3', attemptId: 1, clearExisting: true);
        tm.onFinal(
          sessionId: 's3',
          attemptId: 1,
          sequenceNumber: 1,
          text: 'mua cà phê 35k mua cà phê 35k',
        );
        expect(tm.effectiveText, 'mua cà phê 35k');

        final eval = VoiceUtteranceEvaluator.evaluate(
          tm.effectiveText,
          currentUserId: 'u_test',
          currentUserName: 'Tester',
        );
        expect(eval.financialAnalysis, isNotNull);
        expect(eval.financialAnalysis!.personalEntries.length, 1);
        expect(
          eval.financialAnalysis!.personalEntries.single.amountMinor,
          35000,
        );

        // Disabling persistence consent blocks persistableText and purges buffer
        expect(tm.persistableText, 'mua cà phê 35k');
        tm.setPersistTranscriptConsent(false);
        expect(tm.persistableText, isNull);
        expect(tm.effectiveText, isEmpty);
      },
    );

    test(
      'M17.08: Model manager enforces bounded size, emits installing state, cleans .tmp on hash mismatch/short read, and deletes cleanly',
      () async {
        final payload = List<int>.generate(
          2048,
          (i) => (i * 37 + 11) % 251 + 1,
        );
        final validHash = sha256.convert(payload).toString();
        final spec = LocalAsrModelSpec(
          id: 'real-bounded-asr-v1',
          displayNameVi: 'Bounded ASR Test',
          runtimeName: 'vosk',
          runtimeLicenseSpdx: 'Apache-2.0',
          modelLicenseSpdx: 'Apache-2.0',
          commercialAllowed: true,
          version: '1.0.0',
          sizeBytes: payload.length,
          sha256Hex: validHash,
          downloadUrl: 'https://example.com/model.bin',
          sampleRateHz: 16000,
          supportsStreaming: true,
          languageCode: 'vi-VN',
          requiredFiles: const <String>['model.bin'],
          runtimeIntegrated: true,
          verifiedInferenceCapable: true,
        );

        // 1. Oversized / unbounded stream payload (> spec.sizeBytes) rejected & .tmp cleaned
        final oversizedClient = MockClient.streaming((req, _) async {
          final big = List<int>.filled(payload.length + 512, 65);
          return http.StreamedResponse(Stream<List<int>>.value(big), 200);
        });
        final oversizedMgr = LocalAsrModelManager(
          rootDirectory: tempDir,
          httpClient: oversizedClient,
          catalog: <LocalAsrModelSpec>[spec],
        );
        await expectLater(
          oversizedMgr.downloadModel(spec),
          throwsA(isA<LocalAsrCorruptedModelException>()),
        );
        final stagingDir = Directory(
          '${tempDir.path}/voice_models/${spec.id}/staging',
        );
        expect(
          stagingDir.existsSync() ? stagingDir.listSync() : const [],
          isEmpty,
        );

        // 2. Hash mismatch cleans up .tmp/.part and leaves zero corrupted current/
        final badHashClient = MockClient(
          (_) async =>
              http.Response.bytes(List<int>.filled(payload.length, 42), 200),
        );
        final badMgr = LocalAsrModelManager(
          rootDirectory: tempDir,
          httpClient: badHashClient,
          catalog: <LocalAsrModelSpec>[spec],
        );
        await expectLater(
          badMgr.downloadModel(spec),
          throwsA(isA<LocalAsrCorruptedModelException>()),
        );
        expect(
          stagingDir.existsSync() ? stagingDir.listSync() : const [],
          isEmpty,
        );

        // 3. Valid download emits downloading -> verifying -> installing -> installed,
        //    projects VoiceModelLifecyclePhase.ready, and deleteModel wipes all artifacts.
        final progressStatuses = <LocalAsrModelStatus>[];
        final goodClient = MockClient(
          (_) async => http.Response.bytes(payload, 200),
        );
        final goodMgr = LocalAsrModelManager(
          rootDirectory: tempDir,
          httpClient: goodClient,
          catalog: <LocalAsrModelSpec>[spec],
        );
        final installed = await goodMgr.downloadModel(
          spec,
          onProgress: (p) {
            if (progressStatuses.isEmpty || progressStatuses.last != p.status) {
              progressStatuses.add(p.status);
            }
          },
        );
        expect(progressStatuses, <LocalAsrModelStatus>[
          LocalAsrModelStatus.downloading,
          LocalAsrModelStatus.verifying,
          LocalAsrModelStatus.installing,
          LocalAsrModelStatus.installed,
        ]);
        expect(installed.lifecyclePhase, VoiceModelLifecyclePhase.ready);

        await goodMgr.deleteModel(spec.id);
        final modelRoot = Directory('${tempDir.path}/voice_models/${spec.id}');
        expect(modelRoot.existsSync(), isFalse);
        final afterDelete = await goodMgr.getModelState(spec.id);
        expect(
          afterDelete.lifecyclePhase,
          VoiceModelLifecyclePhase.notInstalled,
        );
      },
    );

    testWidgets(
      'M17.06a: VoiceLiveWaveform reflects real signal, error/no-hear/processing states, and honors OS Reduce Motion',
      (tester) async {
        // Under OS disableAnimations / Reduce Motion, indeterminate listening does not animate
        // and real signal renders calm static meter with clear status caption.
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: LifeOsMotionScope(
                preferences: const LifeOsMotionPreferences(
                  userMode: LifeOsMotionMode.reduced,
                  platformDisableAnimations: true,
                ),
                child: child!,
              ),
            ),
            home: Scaffold(
              body: Column(
                children: [
                  VoiceLiveWaveform(
                    sample: VoiceWaveformSample.fromPcmEnergy(
                      -18.0,
                      monotonicTimestampMs: 100,
                    ),
                    phase: VoiceSessionPhase.listening,
                    showExtendedStatusCaption: true,
                  ),
                  VoiceLiveWaveform(
                    sample: VoiceWaveformSample.silent(),
                    phase: VoiceSessionPhase.finalizing,
                    showExtendedStatusCaption: true,
                  ),
                  VoiceLiveWaveform(
                    sample: VoiceWaveformSample.silent(),
                    phase: VoiceSessionPhase.error,
                    errorKind: VoiceErrorKind.noMatch,
                    showExtendedStatusCaption: true,
                  ),
                  VoiceLiveWaveform(
                    sample: VoiceWaveformSample.silent(),
                    phase: VoiceSessionPhase.error,
                    errorKind: VoiceErrorKind.permissionDenied,
                    showExtendedStatusCaption: true,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Đang nghe (chế độ giảm chuyển động)'),
          findsOneWidget,
        );
        expect(find.text('Đang xử lý câu nói...'), findsOneWidget);
        expect(
          find.text('Không nghe được câu nói — bấm Mic để nói lại'),
          findsOneWidget,
        );
        expect(
          find.text('Vui lòng cấp quyền Micro để thu âm giọng nói.'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'M17.06b: Zero TextOverflow.ellipsis and zero Cubit/showSnackBar in voice_assistant',
      () {
        final root = Directory('lib/features/voice_assistant');
        final files = root
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart'));
        for (final f in files) {
          final src = f.readAsStringSync();
          expect(src.contains('TextOverflow.ellipsis'), isFalse);
          expect(src.contains('extends Cubit'), isFalse);
          expect(src.contains('.showSnackBar('), isFalse);
        }
      },
    );

    testWidgets(
      'M17.06c: VoiceDiagnosticsPage displays 4-mode pills and honest mic privacy warning in Dark mode at 360x800 @ 1.25x',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final ds = VoiceNativeChannelDataSource(
          clock: clock,
          client: _PrivacyBlockedMockClient(),
        );
        sl.registerSingleton<VoiceNativeChannelDataSource>(ds);

        final modelMgr = LocalAsrModelManager(
          rootDirectory: tempDir,
          httpClient: MockClient((_) async => http.Response('', 404)),
        );
        final coordinator = VoiceSessionCoordinator(
          engineRegistry: SpeechEngineRegistry(const <SpeechEngineAdapter>[]),
          capabilityRepository: VoiceCapabilityRepositoryImpl(
            store: InMemoryVoiceCapabilityStore(),
            clock: clock,
          ),
          modelRepository: modelMgr,
          clock: clock,
          nativeDiagnosticsProvider: ds.getVoiceDiagnosticsV2,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.25)),
              child: LifeOsTopToastHost(child: child!),
            ),
            home: BlocProvider<VoiceAssistantBloc>(
              create: (_) => VoiceAssistantBloc(
                coordinator: coordinator,
                modelRepository: modelMgr,
                disposeCoordinatorOnClose: true,
              ),
              child: const VoiceDiagnosticsPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('✓ Nhập tay'), findsOneWidget);
        expect(
          find.textContaining(
            'Công tắc riêng tư Micro của hệ điều hành đang BẬT khóa',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}

class _PrivacyBlockedMockClient implements VoiceMethodChannelClient {
  @override
  bool get isSupportedPlatform => true;

  @override
  Future<Map<String, dynamic>?> invokeMapMethod(
    String method, [
    Object? arguments,
  ]) async {
    if (method == 'getVoiceDiagnosticsV2' || method == 'getDiagnostics') {
      return const <String, dynamic>{
        'hardwareMicAvailable': true,
        'hasRecordPermission': true,
        'isMicPrivacyBlocked': true,
        'isRecognitionAvailable': false,
        'isOnDeviceAvailable': false,
        'hasSystemSpeechDialog': false,
        'availableEngines': <String>[],
        'sdkInt': 34,
        'manufacturer': 'Google',
        'model': 'Pixel',
      };
    }
    return null;
  }

  @override
  Future<T?> invokeMethod<T>(String method, [Object? arguments]) async => null;

  @override
  void setMethodCallHandler(
    Future<dynamic> Function(MethodCall call)? handler,
  ) {}
}
