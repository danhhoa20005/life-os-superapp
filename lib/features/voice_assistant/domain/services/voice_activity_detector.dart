import 'dart:math' as math;
import 'dart:typed_data';

import 'package:equatable/equatable.dart';

/// Canonical PCM audio format configuration expected by LifeOS Voice Engine 2.0.
class PcmAudioFormatConfig extends Equatable {
  static const int canonicalSampleRateHz = 16000;
  static const int canonicalChannels = 1;
  static const int canonicalBitsPerSample = 16;

  /// Hard ceiling (30s @ 16kHz mono = 480,000 samples = 960 KB) to prevent RAM bloat.
  static const int maxRingBufferSamples = canonicalSampleRateHz * 30;

  final int sampleRateHz;
  final int channels;
  final int bitsPerSample;

  const PcmAudioFormatConfig({
    this.sampleRateHz = canonicalSampleRateHz,
    this.channels = canonicalChannels,
    this.bitsPerSample = canonicalBitsPerSample,
  });

  bool get isValidMono16kHz =>
      sampleRateHz == canonicalSampleRateHz &&
      channels == canonicalChannels &&
      bitsPerSample == canonicalBitsPerSample;

  bool get isSupportedInput =>
      sampleRateHz >= 8000 &&
      sampleRateHz <= 96000 &&
      channels >= 1 &&
      channels <= 2 &&
      bitsPerSample == canonicalBitsPerSample;

  @override
  List<Object?> get props => <Object?>[sampleRateHz, channels, bitsPerSample];
}

/// Validates and normalizes PCM16 audio frames to bounded 16 kHz mono Int16 samples.
abstract final class Pcm16Normalizer {
  static bool isValidMono16kHz({
    required int sampleRateHz,
    required int channels,
    int bitsPerSample = 16,
  }) {
    return sampleRateHz == PcmAudioFormatConfig.canonicalSampleRateHz &&
        channels == PcmAudioFormatConfig.canonicalChannels &&
        bitsPerSample == PcmAudioFormatConfig.canonicalBitsPerSample;
  }

  /// Decodes raw little-endian PCM16 bytes safely (ignoring trailing odd byte).
  static Int16List fromLittleEndianBytes(Uint8List bytes) {
    final sampleCount = bytes.length ~/ 2;
    if (sampleCount <= 0) return Int16List(0);
    final out = Int16List(sampleCount);
    final bd = ByteData.sublistView(bytes, 0, sampleCount * 2);
    for (var i = 0; i < sampleCount; i++) {
      out[i] = bd.getInt16(i * 2, Endian.little);
    }
    return out;
  }

  /// Downmixes multi-channel interleaved PCM16 to mono and resamples to [targetSampleRateHz].
  static Int16List normalizeToMono16kHz(
    List<int> samples, {
    required int sampleRateHz,
    int channels = 1,
    int targetSampleRateHz = PcmAudioFormatConfig.canonicalSampleRateHz,
  }) {
    if (samples.isEmpty ||
        sampleRateHz <= 0 ||
        channels <= 0 ||
        targetSampleRateHz <= 0) {
      return Int16List(0);
    }

    // 1. Downmix to mono if interleaved multi-channel.
    final Int16List mono;
    if (channels == 1) {
      mono = Int16List(samples.length);
      for (var i = 0; i < samples.length; i++) {
        mono[i] = samples[i].clamp(-32768, 32767);
      }
    } else {
      final frameCount = samples.length ~/ channels;
      mono = Int16List(frameCount);
      for (var i = 0; i < frameCount; i++) {
        var acc = 0;
        final base = i * channels;
        for (var c = 0; c < channels; c++) {
          acc += samples[base + c];
        }
        mono[i] = (acc ~/ channels).clamp(-32768, 32767);
      }
    }

    if (sampleRateHz == targetSampleRateHz || mono.isEmpty) {
      return mono;
    }

    // 2. Deterministic linear resampling to targetSampleRateHz (bounded).
    final ratio = sampleRateHz / targetSampleRateHz;
    final targetLen = math
        .max(1, (mono.length * targetSampleRateHz) ~/ sampleRateHz)
        .clamp(1, PcmAudioFormatConfig.maxRingBufferSamples);
    final resampled = Int16List(targetLen);
    for (var i = 0; i < targetLen; i++) {
      final srcPos = i * ratio;
      final idx0 = srcPos.floor().clamp(0, mono.length - 1);
      final idx1 = (idx0 + 1).clamp(0, mono.length - 1);
      final frac = srcPos - idx0;
      final val = mono[idx0] * (1.0 - frac) + mono[idx1] * frac;
      resampled[i] = val.round().clamp(-32768, 32767);
    }
    return resampled;
  }
}

/// Fixed-capacity circular buffer for 16kHz mono PCM16 audio frames with pre-roll preservation.
class Pcm16RingBuffer {
  final int sampleRateHz;
  final int channels;
  final int capacitySamples;
  final int preRollSamples;
  final Int16List _buffer;
  int _writeCursor = 0;
  int _length = 0;
  int _totalWrittenSamples = 0;

  Pcm16RingBuffer._({
    required this.sampleRateHz,
    required this.channels,
    required this.preRollSamples,
    required this.capacitySamples,
  }) : _buffer = Int16List(capacitySamples);

  factory Pcm16RingBuffer({
    int sampleRateHz = PcmAudioFormatConfig.canonicalSampleRateHz,
    int preRollMs = 300,
    int? capacitySamples,
  }) {
    if (sampleRateHz <= 0) {
      throw ArgumentError.value(sampleRateHz, 'sampleRateHz', 'Must be > 0');
    }
    final boundedSampleRate = sampleRateHz.clamp(8000, 48000);
    final boundedPreRoll = ((boundedSampleRate * preRollMs) ~/ 1000).clamp(
      1,
      PcmAudioFormatConfig.maxRingBufferSamples,
    );
    final requestedCapacity =
        capacitySamples ?? math.max(boundedSampleRate * 3, boundedPreRoll);
    final boundedCapacity = requestedCapacity.clamp(
      boundedPreRoll,
      PcmAudioFormatConfig.maxRingBufferSamples,
    );
    if (capacitySamples != null && capacitySamples < boundedPreRoll) {
      throw ArgumentError(
        'capacitySamples ($capacitySamples) must be >= preRollSamples ($boundedPreRoll)',
      );
    }
    return Pcm16RingBuffer._(
      sampleRateHz: boundedSampleRate,
      channels: PcmAudioFormatConfig.canonicalChannels,
      preRollSamples: boundedPreRoll,
      capacitySamples: boundedCapacity,
    );
  }

  int get length => _length;

  int get totalWrittenSamples => _totalWrittenSamples;

  int get memoryBytes => _buffer.lengthInBytes;

  bool get isCleared => _length == 0 && _totalWrittenSamples == 0;

  void writeFrame(List<int> samples) {
    if (samples.isEmpty) return;
    final startOffset = samples.length > capacitySamples
        ? samples.length - capacitySamples
        : 0;
    for (var idx = startOffset; idx < samples.length; idx++) {
      final sample = samples[idx];
      final clamped = sample < -32768
          ? -32768
          : (sample > 32767 ? 32767 : sample);
      _buffer[_writeCursor] = clamped;
      _writeCursor = (_writeCursor + 1) % capacitySamples;
      if (_length < capacitySamples) {
        _length += 1;
      }
      _totalWrittenSamples += 1;
    }
  }

  List<int> readLastSamples(int count) {
    if (count <= 0 || _length == 0) return const <int>[];
    final take = count < _length ? count : _length;
    final out = List<int>.filled(take, 0, growable: false);
    final start = (_writeCursor - take + capacitySamples) % capacitySamples;
    for (var i = 0; i < take; i++) {
      out[i] = _buffer[(start + i) % capacitySamples];
    }
    return out;
  }

  List<int> readPreRoll() => readLastSamples(preRollSamples);

  void clear() {
    _writeCursor = 0;
    _length = 0;
    _totalWrittenSamples = 0;
    _buffer.fillRange(0, _buffer.length, 0);
  }
}

/// Frame-level voice activity classification output.
class VadFrameResult extends Equatable {
  final bool isSpeech;
  final double probability;
  final double energyDbfs;
  final double noiseFloorDbfs;
  final double zeroCrossingRate;
  final int speechDurationMs;
  final int silenceDurationMs;
  final bool isPreRollTriggered;
  final bool isHangoverActive;

  const VadFrameResult({
    required this.isSpeech,
    required this.probability,
    required this.energyDbfs,
    required this.noiseFloorDbfs,
    required this.zeroCrossingRate,
    required this.speechDurationMs,
    required this.silenceDurationMs,
    required this.isPreRollTriggered,
    required this.isHangoverActive,
  });

  @override
  List<Object?> get props => <Object?>[
    isSpeech,
    probability,
    energyDbfs,
    noiseFloorDbfs,
    zeroCrossingRate,
    speechDurationMs,
    silenceDurationMs,
    isPreRollTriggered,
    isHangoverActive,
  ];
}

/// Abstract real-time Voice Activity Detector for PCM16 audio frames.
abstract interface class VoiceActivityDetector {
  VadFrameResult processPcm16Frame(
    List<int> samples, {
    required int sampleRateHz,
    required int monotonicTimestampMs,
    int channels = PcmAudioFormatConfig.canonicalChannels,
  });

  void reset();
}

/// Adaptive RMS dBFS + Zero-Crossing Rate + hangover VAD with bounded pre-roll ring buffer.
class AdaptiveEnergyZcrVad implements VoiceActivityDetector {
  final double speechMarginDb;
  final double minSpeechDbfs;
  final double maxSpeechZcr;
  final double noiseFloorAlpha;
  final int hangoverMs;
  final Pcm16RingBuffer ringBuffer;

  double _noiseFloorDbfs = -58.0;
  bool _noiseFloorInitialized = false;
  bool _inSpeech = false;
  int? _speechStartMs;
  int? _lastSpeechFrameMs;
  int? _silenceStartMs;

  AdaptiveEnergyZcrVad({
    this.speechMarginDb = 8.0,
    this.minSpeechDbfs = -44.0,
    this.maxSpeechZcr = 0.45,
    this.noiseFloorAlpha = 0.08,
    this.hangoverMs = 240,
    Pcm16RingBuffer? ringBuffer,
  }) : ringBuffer = ringBuffer ?? Pcm16RingBuffer();

  double get noiseFloorDbfs => _noiseFloorDbfs;

  @override
  VadFrameResult processPcm16Frame(
    List<int> samples, {
    required int sampleRateHz,
    required int monotonicTimestampMs,
    int channels = PcmAudioFormatConfig.canonicalChannels,
  }) {
    if (samples.isEmpty || sampleRateHz <= 0 || channels <= 0) {
      return VadFrameResult(
        isSpeech: false,
        probability: 0.0,
        energyDbfs: -120.0,
        noiseFloorDbfs: _noiseFloorDbfs,
        zeroCrossingRate: 0.0,
        speechDurationMs: 0,
        silenceDurationMs: 0,
        isPreRollTriggered: false,
        isHangoverActive: false,
      );
    }

    final normalizedSamples =
        (sampleRateHz == ringBuffer.sampleRateHz && channels == 1)
        ? samples
        : Pcm16Normalizer.normalizeToMono16kHz(
            samples,
            sampleRateHz: sampleRateHz,
            channels: channels,
            targetSampleRateHz: ringBuffer.sampleRateHz,
          );
    if (normalizedSamples.isEmpty) {
      return VadFrameResult(
        isSpeech: false,
        probability: 0.0,
        energyDbfs: -120.0,
        noiseFloorDbfs: _noiseFloorDbfs,
        zeroCrossingRate: 0.0,
        speechDurationMs: 0,
        silenceDurationMs: 0,
        isPreRollTriggered: false,
        isHangoverActive: false,
      );
    }

    ringBuffer.writeFrame(normalizedSamples);

    // Compute DC mean so hardware stuck-DC offset does not masquerade as speech energy.
    var sumRaw = 0.0;
    for (var i = 0; i < normalizedSamples.length; i++) {
      sumRaw += normalizedSamples[i];
    }
    final dcMean = sumRaw / normalizedSamples.length;

    var sumSquares = 0.0;
    var zeroCrossings = 0;
    final firstAc = normalizedSamples.first - dcMean;
    var prevSign = firstAc >= 0;

    for (var i = 0; i < normalizedSamples.length; i++) {
      final ac = normalizedSamples[i] - dcMean;
      final norm = ac / 32768.0;
      sumSquares += norm * norm;
      if (i > 0) {
        final curSign = ac >= 0;
        if (curSign != prevSign) {
          zeroCrossings += 1;
        }
        prevSign = curSign;
      }
    }

    final rms = math.sqrt(sumSquares / normalizedSamples.length);
    final energyDbfs = 20.0 * (math.log(math.max(rms, 1e-6)) / math.ln10);
    final zcr = normalizedSamples.length > 1
        ? zeroCrossings / (normalizedSamples.length - 1)
        : 0.0;

    if (!_noiseFloorInitialized) {
      // Only seed noise floor directly from non-speech frames; keep default if speech starts on frame 1.
      if (energyDbfs < minSpeechDbfs) {
        _noiseFloorDbfs = energyDbfs.clamp(-85.0, -52.0);
      }
      _noiseFloorInitialized = true;
    }

    final snrDb = energyDbfs - _noiseFloorDbfs;
    final notBroadbandHiss = zcr <= 0.65;
    final zcrWithinVoiceBand =
        notBroadbandHiss && (zcr <= maxSpeechZcr || snrDb >= 14.0);
    final rawSpeech =
        snrDb >= speechMarginDb &&
        energyDbfs >= minSpeechDbfs &&
        zcrWithinVoiceBand;

    var preRollTriggered = false;
    var hangoverActive = false;
    var isSpeech = rawSpeech;

    if (rawSpeech) {
      if (!_inSpeech) {
        _inSpeech = true;
        preRollTriggered = true;
        _speechStartMs ??= monotonicTimestampMs;
      }
      _lastSpeechFrameMs = monotonicTimestampMs;
      _silenceStartMs = null;
    } else {
      final lastSpeechMs = _lastSpeechFrameMs;
      if (_inSpeech &&
          lastSpeechMs != null &&
          (monotonicTimestampMs - lastSpeechMs) <= hangoverMs) {
        isSpeech = true;
        hangoverActive = true;
      } else {
        _inSpeech = false;
        _silenceStartMs ??= monotonicTimestampMs;
        // Adapt noise floor slowly during non-speech frames.
        final clampedFrame = energyDbfs.clamp(-90.0, -25.0);
        _noiseFloorDbfs =
            (_noiseFloorDbfs * (1.0 - noiseFloorAlpha)) +
            (clampedFrame * noiseFloorAlpha);
      }
    }

    final probRaw = ((snrDb - 2.0) / 18.0).clamp(0.0, 1.0);
    final probability = zcrWithinVoiceBand ? probRaw : probRaw * 0.35;
    final speechDurationMs = _inSpeech && _speechStartMs != null
        ? math.max(0, monotonicTimestampMs - _speechStartMs!)
        : 0;
    final silenceDurationMs = !_inSpeech && _silenceStartMs != null
        ? math.max(0, monotonicTimestampMs - _silenceStartMs!)
        : 0;

    return VadFrameResult(
      isSpeech: isSpeech,
      probability: probability,
      energyDbfs: energyDbfs,
      noiseFloorDbfs: _noiseFloorDbfs,
      zeroCrossingRate: zcr,
      speechDurationMs: speechDurationMs,
      silenceDurationMs: silenceDurationMs,
      isPreRollTriggered: preRollTriggered,
      isHangoverActive: hangoverActive,
    );
  }

  @override
  void reset() {
    ringBuffer.clear();
    _noiseFloorDbfs = -58.0;
    _noiseFloorInitialized = false;
    _inSpeech = false;
    _speechStartMs = null;
    _lastSpeechFrameMs = null;
    _silenceStartMs = null;
  }
}

/// Truthful audio energy sample that NEVER fabricates synthetic speech peaks.
class VoiceWaveformSample extends Equatable {
  final double normalizedLevel;
  final double? rmsDb;
  final bool isRealAudioLevel;
  final bool isIndeterminateActive;
  final int monotonicTimestampMs;

  const VoiceWaveformSample({
    required this.normalizedLevel,
    required this.rmsDb,
    required this.isRealAudioLevel,
    required this.isIndeterminateActive,
    required this.monotonicTimestampMs,
  });

  factory VoiceWaveformSample.silent({int monotonicTimestampMs = 0}) {
    return VoiceWaveformSample(
      normalizedLevel: 0.0,
      rmsDb: null,
      isRealAudioLevel: false,
      isIndeterminateActive: false,
      monotonicTimestampMs: monotonicTimestampMs,
    );
  }

  /// Active listening state when native engine does not emit real RMS callbacks.
  factory VoiceWaveformSample.indeterminateActive({
    required int monotonicTimestampMs,
  }) {
    return VoiceWaveformSample(
      normalizedLevel: 0.0,
      rmsDb: null,
      isRealAudioLevel: false,
      isIndeterminateActive: true,
      monotonicTimestampMs: monotonicTimestampMs,
    );
  }

  /// Real Android SpeechRecognizer RMS dB callback (`-2..10 dB` typical).
  factory VoiceWaveformSample.fromRmsDb(
    double rmsDb, {
    required int monotonicTimestampMs,
  }) {
    if (!rmsDb.isFinite) {
      return VoiceWaveformSample.silent(
        monotonicTimestampMs: monotonicTimestampMs,
      );
    }
    final normalized = ((rmsDb + 2.0) / 12.0).clamp(0.0, 1.0);
    return VoiceWaveformSample(
      normalizedLevel: normalized,
      rmsDb: rmsDb,
      isRealAudioLevel: true,
      isIndeterminateActive: false,
      monotonicTimestampMs: monotonicTimestampMs,
    );
  }

  /// Real PCM16 energy in dBFS (`-60..0 dBFS` speech range).
  factory VoiceWaveformSample.fromPcmEnergy(
    double energyDbfs, {
    required int monotonicTimestampMs,
  }) {
    if (!energyDbfs.isFinite) {
      return VoiceWaveformSample.silent(
        monotonicTimestampMs: monotonicTimestampMs,
      );
    }
    final normalized = ((energyDbfs + 55.0) / 45.0).clamp(0.0, 1.0);
    return VoiceWaveformSample(
      normalizedLevel: normalized,
      rmsDb: energyDbfs,
      isRealAudioLevel: true,
      isIndeterminateActive: false,
      monotonicTimestampMs: monotonicTimestampMs,
    );
  }

  @override
  List<Object?> get props => <Object?>[
    normalizedLevel,
    rmsDb,
    isRealAudioLevel,
    isIndeterminateActive,
    monotonicTimestampMs,
  ];
}
