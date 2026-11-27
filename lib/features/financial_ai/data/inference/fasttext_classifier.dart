import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:flutter/services.dart';

import '../../domain/entities/financial_ai_entities.dart';
import '../../domain/services/financial_classifier.dart';
import 'fasttext_binary_model.dart';
import 'fasttext_ffi_stub.dart' if (dart.library.ffi) 'fasttext_ffi_io.dart';
import 'rule_based_classifier.dart';
import 'taxonomy_catalog.dart';

typedef ModelBytesLoader = Future<Uint8List> Function(String assetPath);
typedef ModelJsonLoader = Future<String> Function(String assetPath);

/// Background worker isolate message protocol so UI thread NEVER blocks on model parsing or inference.
sealed class _WorkerRequest {
  final int id;
  const _WorkerRequest(this.id);
}

final class _PredictWorkerRequest extends _WorkerRequest {
  final String normalizedText;
  const _PredictWorkerRequest(super.id, this.normalizedText);
}

final class _ShutdownWorkerRequest extends _WorkerRequest {
  const _ShutdownWorkerRequest(super.id);
}

final class _WorkerInitPayload {
  final SendPort mainPort;
  final TransferableTypedData modelData;
  final String? expectedSha256;

  const _WorkerInitPayload({
    required this.mainPort,
    required this.modelData,
    this.expectedSha256,
  });
}

void _fastTextWorkerEntryPoint(_WorkerInitPayload init) {
  final commandPort = ReceivePort();
  final rawBytes = init.modelData.materialize().asUint8List();

  FastTextBinaryModel? dartModel;
  final ffiBinding = FastTextNativeFfiBinding();
  var ffiActive = false;

  try {
    dartModel = FastTextBinaryModel.parseAndVerify(
      rawBytes,
      expectedSha256: init.expectedSha256,
    );
    ffiActive = ffiBinding.initializeModel(rawBytes);
    init.mainPort.send({
      'type': 'ready',
      'port': commandPort.sendPort,
      'ffiActive': ffiActive,
      'numClasses': dartModel.numClasses,
      'totalClasses': dartModel.totalClasses,
      'temperature': dartModel.temperature,
      'labels': dartModel.labels,
    });
  } catch (_) {
    ffiBinding.dispose();
    init.mainPort.send({
      'type': 'init_error',
      'error': 'model_integrity_check_failed',
    });
    commandPort.close();
    return;
  }

  commandPort.listen((dynamic msg) {
    if (msg is _ShutdownWorkerRequest) {
      ffiBinding.dispose();
      init.mainPort.send({'id': msg.id, 'shutdown': true});
      commandPort.close();
      return;
    }
    if (msg is _PredictWorkerRequest) {
      final sw = Stopwatch()..start();
      final model = dartModel!;
      final buckets = model.extractFeatureBuckets(msg.normalizedText);
      Float32List? probs;
      var usedNative = false;
      if (ffiActive) {
        probs = ffiBinding.predictProbs(buckets, model.totalClasses);
        if (probs != null) {
          usedNative = true;
        }
      }
      probs ??= model.evaluateProbsFromBuckets(buckets);

      final oodProb = model.oodProbabilityFrom(probs);
      final bestInDomainProb = model.bestInDomainFrom(probs).probability;

      // Rank top-4 predictions in worker isolate to minimize message copy
      final indexed = List<int>.generate(model.totalClasses, (i) => i)
        ..sort((a, b) => probs![b].compareTo(probs[a]));
      final topIndices = indexed.take(4).toList(growable: false);
      final topLabels = <String>[
        for (final idx in topIndices) model.labels[idx],
      ];
      final topProbs = <double>[for (final idx in topIndices) probs[idx]];
      sw.stop();

      init.mainPort.send({
        'id': msg.id,
        'labels': topLabels,
        'probs': topProbs,
        'oodProb': oodProb,
        'bestInDomainProb': bestInDomainProb,
        'micros': sw.elapsedMicroseconds,
        'native': usedNative,
      });
    }
  });
}

/// Phase 9 & Phase 19 — Offline Vietnamese FastText Classifier:
/// - Loads quantized `vn_financial_fasttext_v1.ftq` lazily ONCE.
/// - Verifies SHA-256 integrity & header magic bytes.
/// - Runs 100% off the main UI isolate inside a dedicated persistent worker `Isolate`.
/// - Uses C++17 Android NDK `dart:ffi` (`liblifeos_fasttext.so`) when available on device,
///   or bit-identical INT8 tensor evaluation inside the worker `Isolate` on Desktop/Tests.
/// - Automatically degrades gracefully to [RuleBasedClassifier] if model file is missing or corrupt.
class FastTextClassifier implements FinancialClassifier {
  static const String defaultModelAsset =
      'assets/models/vn_financial_fasttext_v1.ftq';
  static const String defaultMetaAsset =
      'assets/models/vn_financial_fasttext_v1_meta.json';

  final String modelAssetPath;
  final String metaAssetPath;
  final ModelBytesLoader _bytesLoader;
  final ModelJsonLoader _jsonLoader;
  final RuleBasedClassifier _fallbackClassifier;
  final bool useWorkerIsolate;

  Isolate? _workerIsolate;
  ReceivePort? _mainReceivePort;
  SendPort? _workerSendPort;
  FastTextBinaryModel? _inlineModel;
  Completer<void>? _initCompleter;
  final Map<int, Completer<Map<String, dynamic>>> _pendingRequests = {};
  final Map<String, ClassificationResult> _predictionCache = {};
  static const int _maxPredictionCacheEntries = 128;
  int _nextRequestId = 1;
  bool _disposed = false;

  FinancialModelMetadata _metadata = const FinancialModelMetadata(
    modelId: 'vn_financial_fasttext_v1',
    modelVersion: '3.0.0',
    architecture: 'FastText QAT Subword + Word Bigram (INT8 LFTQ v1)',
    sizeBytes: 0,
    sha256: '',
    numClasses: 30,
  );

  FastTextClassifier({
    this.modelAssetPath = defaultModelAsset,
    this.metaAssetPath = defaultMetaAsset,
    ModelBytesLoader? bytesLoader,
    ModelJsonLoader? jsonLoader,
    RuleBasedClassifier? fallbackClassifier,
    this.useWorkerIsolate = true,
  }) : _bytesLoader = bytesLoader ?? _defaultLoadAssetBytes,
       _jsonLoader = jsonLoader ?? rootBundle.loadString,
       _fallbackClassifier = fallbackClassifier ?? RuleBasedClassifier();

  static Future<Uint8List> _defaultLoadAssetBytes(String path) async {
    final bd = await rootBundle.load(path);
    return bd.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes);
  }

  @override
  FinancialModelMetadata get metadata => _metadata;

  @override
  Future<void> initialize() async {
    if (_disposed) {
      _disposed = false;
      _metadata = const FinancialModelMetadata(
        modelId: 'vn_financial_fasttext_v1',
        modelVersion: '3.0.0',
        architecture: 'FastText QAT Subword + Word Bigram (INT8 LFTQ v1)',
        sizeBytes: 0,
        sha256: '',
        numClasses: 30,
      );
    }
    if (_workerSendPort != null ||
        _inlineModel != null ||
        _metadata.usingRuleFallback) {
      return;
    }
    if (_initCompleter != null) {
      return _initCompleter!.future;
    }

    final completer = Completer<void>();
    _initCompleter = completer;

    try {
      final rawJson = await _jsonLoader(metaAssetPath);
      final decodedMeta = jsonDecode(rawJson);
      if (decodedMeta is! Map<String, dynamic>) {
        throw const FormatException('Invalid model metadata JSON structure.');
      }
      final expectedSha = (decodedMeta['sha256'] as String?)?.trim() ?? '';
      if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(expectedSha)) {
        throw const FormatException('Missing or invalid model SHA-256 digest.');
      }
      final modelId =
          (decodedMeta['modelId'] as String?)?.trim().isNotEmpty == true
          ? (decodedMeta['modelId'] as String).trim()
          : 'vn_financial_fasttext_v1';
      final modelVer =
          (decodedMeta['modelVersion'] as String?)?.trim().isNotEmpty == true
          ? (decodedMeta['modelVersion'] as String).trim()
          : '3.0.0';
      final expectedSizeBytes = (decodedMeta['sizeBytes'] as num?)?.toInt();
      final expectedNumClasses = (decodedMeta['numClasses'] as num?)?.toInt();
      final expectedTotalClasses = (decodedMeta['totalOutputClasses'] as num?)
          ?.toInt();
      final metaLabels = decodedMeta['labels'] is List
          ? (decodedMeta['labels'] as List<dynamic>)
                .map((e) => e.toString().trim())
                .toList(growable: false)
          : const <String>[];
      if (metaLabels.isNotEmpty &&
          !FinancialTaxonomyCatalog.hasValidModelTaxonomy(metaLabels)) {
        throw const FormatException(
          'Model metadata taxonomy does not match FinancialTaxonomyCatalog.',
        );
      }

      var highTh = 0.87;
      var medTh = 0.52;
      var lowTh = 0.34;
      var oodRejTh = 0.40;
      final th = decodedMeta['thresholds'];
      if (th is Map) {
        highTh = (th['highConfidence'] as num?)?.toDouble() ?? highTh;
        medTh = (th['mediumConfidence'] as num?)?.toDouble() ?? medTh;
        lowTh = (th['lowConfidence'] as num?)?.toDouble() ?? lowTh;
        oodRejTh = (th['oodReject'] as num?)?.toDouble() ?? oodRejTh;
      }
      if (!highTh.isFinite ||
          !medTh.isFinite ||
          !lowTh.isFinite ||
          !oodRejTh.isFinite ||
          lowTh <= 0 ||
          lowTh >= medTh ||
          medTh >= highTh ||
          oodRejTh <= 0 ||
          oodRejTh >= 1) {
        throw const FormatException('Invalid model confidence thresholds.');
      }

      final modelBytes = await _bytesLoader(modelAssetPath);
      if (expectedSizeBytes != null && modelBytes.length != expectedSizeBytes) {
        throw const FormatException(
          'Model byte length mismatches metadata specification.',
        );
      }

      if (!useWorkerIsolate) {
        final parsed = FastTextBinaryModel.parseAndVerify(
          modelBytes,
          expectedSha256: expectedSha,
        );
        if (!FinancialTaxonomyCatalog.hasValidModelTaxonomy(parsed.labels)) {
          throw const FormatException(
            'Binary model labels mismatch FinancialTaxonomyCatalog.',
          );
        }
        if (expectedNumClasses != null &&
            parsed.numClasses != expectedNumClasses) {
          throw const FormatException('Binary model numClasses mismatch.');
        }
        if (expectedTotalClasses != null &&
            parsed.totalClasses != expectedTotalClasses) {
          throw const FormatException(
            'Binary model totalOutputClasses mismatch.',
          );
        }
        if (metaLabels.isNotEmpty && !_listsEqual(metaLabels, parsed.labels)) {
          throw const FormatException(
            'Binary model label order mismatches metadata labels.',
          );
        }

        _inlineModel = parsed;
        _metadata = FinancialModelMetadata(
          modelId: modelId,
          modelVersion: modelVer,
          architecture: 'FastText INT8 LFTQ v1 (Deterministic Test Mode)',
          sizeBytes: modelBytes.length,
          sha256: expectedSha.toLowerCase(),
          numClasses: parsed.numClasses,
          totalOutputClasses: parsed.totalClasses,
          calibratedTemperature: parsed.temperature,
          highConfidenceThreshold: highTh,
          mediumConfidenceThreshold: medTh,
          lowConfidenceThreshold: lowTh,
          oodRejectThreshold: oodRejTh,
          isLoaded: true,
          isNativeFfiActive: false,
          usingRuleFallback: false,
          integrityVerified: true,
          supportedLabels: parsed.labels,
        );
        completer.complete();
        return;
      }

      final receivePort = ReceivePort();
      _mainReceivePort = receivePort;

      final initReady = Completer<Map<String, dynamic>>();
      receivePort.listen((dynamic message) {
        if (message is Map) {
          final map = Map<String, dynamic>.from(message);
          if (map['type'] == 'ready' || map['type'] == 'init_error') {
            if (!initReady.isCompleted) {
              initReady.complete(map);
            }
            return;
          }
          final reqId = map['id'] as int?;
          if (reqId != null) {
            final reqCompleter = _pendingRequests.remove(reqId);
            reqCompleter?.complete(map);
          }
        }
      });

      _workerIsolate = await Isolate.spawn<_WorkerInitPayload>(
        _fastTextWorkerEntryPoint,
        _WorkerInitPayload(
          mainPort: receivePort.sendPort,
          modelData: TransferableTypedData.fromList([modelBytes]),
          expectedSha256: expectedSha,
        ),
        debugName: 'LifeOS_FastText_AI_Worker',
      );

      final readyMsg = await initReady.future.timeout(
        const Duration(seconds: 5),
      );
      if (readyMsg['type'] == 'init_error') {
        throw const FormatException('Model worker initialization rejected.');
      }

      _workerSendPort = readyMsg['port'] as SendPort;
      final ffiActive = (readyMsg['ffiActive'] as bool?) ?? false;
      final numClasses = (readyMsg['numClasses'] as int?) ?? 30;
      final totalClasses = (readyMsg['totalClasses'] as int?) ?? numClasses;
      final temp = (readyMsg['temperature'] as num?)?.toDouble() ?? 1.0;
      final workerLabels = readyMsg['labels'] is List
          ? (readyMsg['labels'] as List<dynamic>)
                .map((e) => e.toString())
                .toList(growable: false)
          : const <String>[];
      if (!FinancialTaxonomyCatalog.hasValidModelTaxonomy(workerLabels) ||
          (expectedNumClasses != null && numClasses != expectedNumClasses) ||
          (expectedTotalClasses != null &&
              totalClasses != expectedTotalClasses) ||
          (metaLabels.isNotEmpty && !_listsEqual(metaLabels, workerLabels))) {
        throw const FormatException(
          'Worker model taxonomy mismatches expected contract.',
        );
      }

      _metadata = FinancialModelMetadata(
        modelId: modelId,
        modelVersion: modelVer,
        architecture: ffiActive
            ? 'FastText C++17 NDK FFI + Worker Isolate (INT8 LFTQ v1)'
            : 'FastText Worker Isolate (INT8 LFTQ v1)',
        sizeBytes: modelBytes.length,
        sha256: expectedSha.toLowerCase(),
        numClasses: numClasses,
        totalOutputClasses: totalClasses,
        calibratedTemperature: temp,
        highConfidenceThreshold: highTh,
        mediumConfidenceThreshold: medTh,
        lowConfidenceThreshold: lowTh,
        oodRejectThreshold: oodRejTh,
        isLoaded: true,
        isNativeFfiActive: ffiActive,
        usingRuleFallback: false,
        integrityVerified: true,
        supportedLabels: workerLabels,
      );
      completer.complete();
    } catch (_) {
      // Missing, tampered, or mismatched model/meta -> degrade safely with zero silent high-confidence claims!
      _cleanupWorkerSync();
      await _fallbackClassifier.initialize();
      _metadata = FinancialModelMetadata.degradedFallback(
        reasonVi:
            'Mô hình FastText bị thiếu hoặc không khớp chữ ký toàn vẹn — hệ thống chuyển sang bộ quy tắc an toàn và luôn chờ bạn xác nhận.',
      );
      completer.complete();
    } finally {
      _initCompleter = null;
    }
  }

  @override
  Future<ClassificationResult> classify(String normalizedText) async {
    if (_workerSendPort == null &&
        _inlineModel == null &&
        !_metadata.usingRuleFallback) {
      await initialize();
    }
    final cacheKey = normalizedText.trim();
    final cached = _predictionCache[cacheKey];
    if (cached != null) {
      return cached;
    }
    final inline = _inlineModel;
    if (inline != null) {
      final sw = Stopwatch()..start();
      final buckets = inline.extractFeatureBuckets(normalizedText);
      final probs = inline.evaluateProbsFromBuckets(buckets);
      final indexed = List<int>.generate(inline.totalClasses, (i) => i)
        ..sort((a, b) => probs[b].compareTo(probs[a]));
      final preds = <CategoryPrediction>[
        for (final idx in indexed.take(4))
          CategoryPrediction(
            semanticKey: inline.labels[idx],
            suggestedDisplayName: FinancialTaxonomyCatalog.bySemanticKey(
              inline.labels[idx],
            ).suggestedDisplayNameVi,
            probability: probs[idx],
            origin: ClassifierInferenceOrigin.fastTextIsolateInt8,
          ),
      ];
      final oodProb = inline.oodProbabilityFrom(probs);
      final bestInDomainProb = inline.bestInDomainFrom(probs).probability;
      final isOod = inline.isRejectedAsOod(
        probs,
        oodRejectThreshold: _metadata.oodRejectThreshold,
        lowConfidenceThreshold: _metadata.lowConfidenceThreshold,
      );
      sw.stop();
      final result = ClassificationResult(
        predictions: preds,
        latencyMicros: sw.elapsedMicroseconds,
        modelVersion: _metadata.modelVersion,
        origin: ClassifierInferenceOrigin.fastTextIsolateInt8,
        isOutOfDomain:
            isOod || bestInDomainProb < _metadata.lowConfidenceThreshold,
        oodProbability: oodProb,
      );
      _putCache(cacheKey, result);
      return result;
    }
    if (_metadata.usingRuleFallback || _workerSendPort == null) {
      return _fallbackClassifier.classify(normalizedText);
    }

    final reqId = _nextRequestId++;
    final completer = Completer<Map<String, dynamic>>();
    _pendingRequests[reqId] = completer;
    _workerSendPort!.send(_PredictWorkerRequest(reqId, normalizedText));

    try {
      final resp = await completer.future.timeout(const Duration(seconds: 2));
      final rawLabels = (resp['labels'] as List<dynamic>).cast<String>();
      final rawProbs = (resp['probs'] as List<dynamic>)
          .map((e) => (e as num).toDouble())
          .toList();
      final oodProb = (resp['oodProb'] as num?)?.toDouble() ?? 0.0;
      final bestInDomainProb =
          (resp['bestInDomainProb'] as num?)?.toDouble() ??
          (rawLabels.isNotEmpty &&
                  rawLabels.first != CategoryPrediction.oodSemanticKey
              ? rawProbs.first
              : (rawProbs.length > 1 ? rawProbs[1] : 0.0));
      final micros = (resp['micros'] as int?) ?? 0;
      final usedNative = (resp['native'] as bool?) ?? false;
      final origin = usedNative
          ? ClassifierInferenceOrigin.fastTextNativeFfi
          : ClassifierInferenceOrigin.fastTextIsolateInt8;

      final preds = <CategoryPrediction>[];
      for (var i = 0; i < rawLabels.length; i++) {
        final spec = FinancialTaxonomyCatalog.bySemanticKey(rawLabels[i]);
        preds.add(
          CategoryPrediction(
            semanticKey: rawLabels[i],
            suggestedDisplayName: spec.suggestedDisplayNameVi,
            probability: rawProbs[i],
            origin: origin,
          ),
        );
      }
      final topLabel = rawLabels.isNotEmpty ? rawLabels.first : '';
      final isOod =
          topLabel == CategoryPrediction.oodSemanticKey ||
          oodProb >= _metadata.oodRejectThreshold ||
          bestInDomainProb < _metadata.lowConfidenceThreshold;
      final result = ClassificationResult(
        predictions: preds,
        latencyMicros: micros,
        modelVersion: _metadata.modelVersion,
        origin: origin,
        isOutOfDomain: isOod,
        oodProbability: oodProb,
      );
      _putCache(cacheKey, result);
      return result;
    } catch (_) {
      _pendingRequests.remove(reqId);
      await _fallbackClassifier.initialize();
      return _fallbackClassifier.classify(normalizedText);
    }
  }

  static bool _listsEqual(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _putCache(String key, ClassificationResult result) {
    if (key.length > 180) return;
    if (_predictionCache.length >= _maxPredictionCacheEntries) {
      _predictionCache.remove(_predictionCache.keys.first);
    }
    _predictionCache[key] = result;
  }

  void _cleanupWorkerSync() {
    for (final c in _pendingRequests.values) {
      if (!c.isCompleted) {
        c.completeError(StateError('Worker disposed'));
      }
    }
    _pendingRequests.clear();
    _predictionCache.clear();
    _workerSendPort = null;
    _inlineModel = null;
    _mainReceivePort?.close();
    _mainReceivePort = null;
    _workerIsolate?.kill(priority: Isolate.immediate);
    _workerIsolate = null;
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    final port = _workerSendPort;
    if (port != null) {
      final id = _nextRequestId++;
      final c = Completer<Map<String, dynamic>>();
      _pendingRequests[id] = c;
      port.send(_ShutdownWorkerRequest(id));
      try {
        await c.future.timeout(const Duration(milliseconds: 250));
      } catch (_) {}
    }
    _cleanupWorkerSync();
    await _fallbackClassifier.dispose();
  }
}
