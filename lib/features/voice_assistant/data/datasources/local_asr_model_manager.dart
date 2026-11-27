import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;

import '../../domain/entities/voice_model_package.dart';
import '../../domain/repositories/local_asr_model_repository.dart';

class LocalAsrModelException implements Exception {
  final String code;
  final String messageVi;

  const LocalAsrModelException(this.code, this.messageVi);

  @override
  String toString() => 'LocalAsrModelException($code): $messageVi';
}

class LocalAsrLicenseBlockedException extends LocalAsrModelException {
  const LocalAsrLicenseBlockedException(String modelId, String license)
    : super(
        'LICENSE_BLOCKED',
        'Mô hình $modelId sử dụng giấy phép $license không cho phép phân phối thương mại.',
      );
}

class LocalAsrInsufficientStorageException extends LocalAsrModelException {
  const LocalAsrInsufficientStorageException(int requiredBytes, int freeBytes)
    : super(
        'INSUFFICIENT_STORAGE',
        'Thiết bị không đủ dung lượng trống (cần ${requiredBytes ~/ (1024 * 1024)} MB, còn ${freeBytes ~/ (1024 * 1024)} MB).',
      );
}

class LocalAsrCorruptedModelException extends LocalAsrModelException {
  const LocalAsrCorruptedModelException(String modelId)
    : super(
        'CHECKSUM_MISMATCH',
        'Gói mô hình $modelId không khớp mã kiểm tra SHA-256 và đã bị từ chối.',
      );
}

class LocalAsrDownloadException extends LocalAsrModelException {
  const LocalAsrDownloadException(String detail)
    : super(
        'DOWNLOAD_FAILED',
        'Không thể tải mô hình giọng nói offline ($detail). Vui lòng thử lại sau.',
      );
}

class LocalAsrRuntimeUnavailableException extends LocalAsrModelException {
  const LocalAsrRuntimeUnavailableException(String modelId, String runtimeName)
    : super(
        'RUNTIME_UNAVAILABLE',
        'Gói mô hình $modelId chưa khả dụng vì bộ chạy gốc ($runtimeName) chưa được tích hợp trong bản dựng này. Vui lòng dùng chế độ Chỉ Offline (Android On-Device).',
      );
}

/// Real filesystem + HTTP Range resume + SHA-256 verified + atomic rollback ASR model manager.
class LocalAsrModelManager implements LocalAsrModelRepository {
  static const int maxAllowedModelBytes = 256 * 1024 * 1024;
  static const int minRealAsrModelBytes =
      LocalAsrModelSpec.minRealisticAsrModelBytes;
  static final RegExp _sha256HexRegex = RegExp(r'^[a-fA-F0-9]{64}$');
  static final Map<String, List<int>> _bundledAssetBytesCache =
      <String, List<int>>{};

  final Future<Directory> Function() _rootDirectoryProvider;
  final http.Client _httpClient;
  final List<LocalAsrModelSpec> _catalog;
  final Future<int> Function(Directory dir)? _freeSpaceBytesProvider;
  final int _minFreeSpaceBufferBytes;
  final bool _autoPreloadBundled;
  final int? _minAsrModelBytes;

  final Map<String, LocalAsrModelInstallState> _transientStates =
      <String, LocalAsrModelInstallState>{};
  final Set<String> _explicitlyDeletedIds = <String>{};

  LocalAsrModelManager({
    required Directory rootDirectory,
    http.Client? httpClient,
    List<LocalAsrModelSpec> catalog = LocalAsrModelCatalog.defaults,
    Future<int> Function(Directory dir)? freeSpaceBytesProvider,
    int minFreeSpaceBufferBytes = 1024 * 1024,
    bool autoPreloadBundled = true,
    int? minAsrModelBytes,
  }) : _rootDirectoryProvider = (() async => rootDirectory),
       _httpClient = httpClient ?? http.Client(),
       _catalog = catalog,
       _freeSpaceBytesProvider = freeSpaceBytesProvider,
       _minFreeSpaceBufferBytes = minFreeSpaceBufferBytes,
       _autoPreloadBundled = autoPreloadBundled,
       _minAsrModelBytes = minAsrModelBytes;

  LocalAsrModelManager.lazy({
    required Future<Directory> Function() rootDirectoryProvider,
    http.Client? httpClient,
    List<LocalAsrModelSpec> catalog = LocalAsrModelCatalog.defaults,
    Future<int> Function(Directory dir)? freeSpaceBytesProvider,
    int minFreeSpaceBufferBytes = 1024 * 1024,
    bool autoPreloadBundled = true,
    int? minAsrModelBytes,
  }) : _rootDirectoryProvider = rootDirectoryProvider,
       _httpClient = httpClient ?? http.Client(),
       _catalog = catalog,
       _freeSpaceBytesProvider = freeSpaceBytesProvider,
       _minFreeSpaceBufferBytes = minFreeSpaceBufferBytes,
       _autoPreloadBundled = autoPreloadBundled,
       _minAsrModelBytes = minAsrModelBytes;

  @override
  Future<List<LocalAsrModelInstallState>> listModels() async {
    final states = <LocalAsrModelInstallState>[];
    for (final spec in _catalog) {
      states.add(await _inspectSpecState(spec));
    }
    return List<LocalAsrModelInstallState>.unmodifiable(states);
  }

  @override
  Future<LocalAsrModelInstallState> getModelState(String modelId) async {
    final spec = _findSpec(modelId);
    if (spec != null) {
      return _inspectSpecState(spec);
    }
    final transient = _transientStates[modelId];
    if (transient != null &&
        (transient.status == LocalAsrModelStatus.licenseBlocked ||
            transient.status == LocalAsrModelStatus.corrupted)) {
      return transient;
    }
    final root = await _rootDirectoryProvider();
    final manifest = await _readManifest(_currentDir(root, modelId));
    final fallbackSpec = LocalAsrModelSpec(
      id: modelId,
      displayNameVi: modelId,
      runtimeName: 'local',
      runtimeLicenseSpdx: 'Apache-2.0',
      modelLicenseSpdx: 'MIT',
      commercialAllowed: true,
      version: manifest?['version']?.toString() ?? '0.0.0',
      sizeBytes: (manifest?['sizeBytes'] as num?)?.toInt() ?? 0,
      sha256Hex: manifest?['sha256Hex']?.toString() ?? '',
      downloadUrl: '',
      sampleRateHz: 16000,
      supportsStreaming: true,
      languageCode: 'vi-VN',
      requiredFiles: <String>[
        manifest?['primaryFileName']?.toString() ?? 'model.bin',
      ],
    );
    return _inspectSpecState(fallbackSpec);
  }

  @override
  Future<bool> hasVerifiedInstalledAsrModel() async {
    final models = await listModels();
    for (final item in models) {
      if (!item.spec.isAcousticAsrModel) continue;
      if (item.isUsableOffline) {
        final ok = await verifyModelIntegrity(
          item.spec.id,
          specOverride: item.spec,
        );
        if (ok) return true;
      }
    }
    return false;
  }

  /// Independent defense-in-depth file inspection used by [LocalAsrEngine].
  static bool isInstalledFileValidSync(
    LocalAsrModelInstallState state, {
    int minAsrBytes = minRealAsrModelBytes,
  }) {
    if (!state.isUsableOffline || !state.spec.isAcousticAsrModel) {
      return false;
    }
    final requiredMin = math.max(
      state.spec.effectiveMinValidSizeBytes,
      minAsrBytes,
    );
    if (state.downloadedBytes < requiredMin) return false;
    final path = state.installedPath;
    if (path == null || path.isEmpty) return false;
    final primaryFile = File('$path/${state.spec.primaryFileName}');
    if (!primaryFile.existsSync()) return false;
    final length = primaryFile.lengthSync();
    if (length < requiredMin) return false;
    if (state.spec.sizeBytes > 0 && length != state.spec.sizeBytes) {
      return false;
    }
    final headerBytes = _readFileHeaderSync(primaryFile, 128);
    if (!LocalAsrModelCatalog.isValidPayloadHeader(
      headerBytes,
      expectedMagicHeader: state.spec.expectedMagicHeader,
    )) {
      return false;
    }
    return true;
  }

  static List<int> _readFileHeaderSync(File file, int maxBytes) {
    final raf = file.openSync(mode: FileMode.read);
    try {
      final len = math.min(maxBytes, raf.lengthSync());
      return raf.readSync(len);
    } finally {
      raf.closeSync();
    }
  }

  @override
  Future<LocalAsrModelInstallState> downloadModel(
    LocalAsrModelSpec spec, {
    void Function(LocalAsrDownloadProgress progress)? onProgress,
    bool enforceCommercialLicense = true,
  }) async {
    if (enforceCommercialLicense && !spec.commercialAllowed) {
      final blocked = LocalAsrModelInstallState(
        spec: spec,
        status: LocalAsrModelStatus.licenseBlocked,
        errorMessageVi:
            'Mô hình ${spec.id} (${spec.modelLicenseSpdx}) bị chặn ở bản phát hành thương mại.',
      );
      _transientStates[spec.id] = blocked;
      throw LocalAsrLicenseBlockedException(spec.id, spec.modelLicenseSpdx);
    }

    if (!spec.runtimeIntegrated || !spec.verifiedInferenceCapable) {
      final unavailable = LocalAsrModelInstallState(
        spec: spec,
        status: LocalAsrModelStatus.runtimeUnavailable,
        errorMessageVi:
            'Chưa tích hợp bộ chạy offline (Dùng Android trên máy hoặc nhập tay)',
      );
      _transientStates[spec.id] = unavailable;
      throw LocalAsrRuntimeUnavailableException(spec.id, spec.runtimeName);
    }

    final expectedHash = spec.sha256Hex.trim().toLowerCase();
    if (!_sha256HexRegex.hasMatch(expectedHash) ||
        LocalAsrModelCatalog.isKnownPlaceholderHash(expectedHash)) {
      _transientStates[spec.id] = LocalAsrModelInstallState(
        spec: spec,
        status: LocalAsrModelStatus.corrupted,
        errorMessageVi:
            'Gói mô hình ${spec.id} có mã SHA-256 không hợp lệ hoặc là tệp giữ chỗ.',
      );
      throw LocalAsrCorruptedModelException(spec.id);
    }

    final minRequiredBytes = _effectiveMinBytesFor(spec);
    if (spec.sizeBytes <= 0 ||
        spec.sizeBytes > maxAllowedModelBytes ||
        (minRequiredBytes > 0 && spec.sizeBytes < minRequiredBytes)) {
      _transientStates[spec.id] = LocalAsrModelInstallState(
        spec: spec,
        status: LocalAsrModelStatus.corrupted,
        errorMessageVi:
            'Dung lượng mô hình ${spec.id} (${spec.sizeBytes} bytes) không đạt chuẩn tối thiểu hoặc vượt giới hạn cho phép.',
      );
      throw LocalAsrCorruptedModelException(spec.id);
    }

    _explicitlyDeletedIds.remove(spec.id);

    // Fast path: if pre-bundled asset is packaged with the app and passes ALL
    // anti-placeholder, realistic size, and SHA-256 checks, install atomically.
    if (spec.bundledAssetPath != null) {
      final prebundledState = await _tryInstallFromBundledAsset(
        spec,
        onProgress: onProgress,
      );
      if (prebundledState != null) {
        return prebundledState;
      }
    }

    final uri = Uri.tryParse(spec.downloadUrl.trim());
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.host.isEmpty) {
      throw const LocalAsrDownloadException(
        'URL tải không hợp lệ (chỉ cho phép HTTPS)',
      );
    }

    final root = await _rootDirectoryProvider();
    final modelRoot = _modelRootDir(root, spec.id);
    final stagingDir = Directory('${modelRoot.path}/staging');
    await _cleanupTempArtifacts(modelRoot);

    final partFile = File('${stagingDir.path}/${spec.id}-${spec.version}.part');
    final tmpDownloadFile = File(
      '${stagingDir.path}/${spec.id}-${spec.version}.tmp',
    );
    var existingBytes = await partFile.exists() ? await partFile.length() : 0;
    if (existingBytes > spec.sizeBytes) {
      await _safeDeleteFile(partFile);
      existingBytes = 0;
    }

    final remainingNeeded =
        (spec.sizeBytes > existingBytes ? spec.sizeBytes - existingBytes : 0) +
        _minFreeSpaceBufferBytes;
    if (_freeSpaceBytesProvider != null) {
      final freeBytes = await _freeSpaceBytesProvider(root);
      if (freeBytes < remainingNeeded) {
        await _safeDeleteFile(tmpDownloadFile);
        await _safeDeleteFile(partFile);
        await _cleanupTempArtifacts(modelRoot);
        throw LocalAsrInsufficientStorageException(remainingNeeded, freeBytes);
      }
    }

    if (!await stagingDir.exists()) {
      await stagingDir.create(recursive: true);
    }

    var downloadedBytes = existingBytes;
    onProgress?.call(
      LocalAsrDownloadProgress(
        modelId: spec.id,
        downloadedBytes: downloadedBytes,
        totalBytes: spec.sizeBytes,
        status: LocalAsrModelStatus.downloading,
      ),
    );

    final req = http.Request('GET', uri);
    if (existingBytes > 0) {
      req.headers['Range'] = 'bytes=$existingBytes-';
    }

    http.StreamedResponse response;
    try {
      response = await _httpClient.send(req);
    } on TimeoutException {
      await _cleanupStagingAfterFailure(stagingDir, partFile, tmpDownloadFile);
      throw const LocalAsrDownloadException('TIMEOUT');
    } catch (_) {
      await _cleanupStagingAfterFailure(stagingDir, partFile, tmpDownloadFile);
      throw const LocalAsrDownloadException('NETWORK_ERROR');
    }

    final maxStreamAllowed = math.min(spec.sizeBytes, maxAllowedModelBytes);

    try {
      if (response.statusCode == 206) {
        final sink = partFile.openWrite(mode: FileMode.append);
        try {
          await for (final chunk in response.stream) {
            downloadedBytes += chunk.length;
            if (downloadedBytes > maxStreamAllowed) {
              throw LocalAsrCorruptedModelException(spec.id);
            }
            sink.add(chunk);
            onProgress?.call(
              LocalAsrDownloadProgress(
                modelId: spec.id,
                downloadedBytes: downloadedBytes,
                totalBytes: spec.sizeBytes,
                status: LocalAsrModelStatus.downloading,
              ),
            );
          }
          await sink.flush();
        } finally {
          await sink.close();
        }
      } else if (response.statusCode == 200) {
        final contentLength = response.contentLength;
        if (contentLength != null && contentLength > maxStreamAllowed) {
          throw LocalAsrCorruptedModelException(spec.id);
        }
        await _safeDeleteFile(partFile);
        downloadedBytes = 0;
        final sink = tmpDownloadFile.openWrite(mode: FileMode.write);
        try {
          await for (final chunk in response.stream) {
            downloadedBytes += chunk.length;
            if (downloadedBytes > maxStreamAllowed) {
              throw LocalAsrCorruptedModelException(spec.id);
            }
            sink.add(chunk);
            onProgress?.call(
              LocalAsrDownloadProgress(
                modelId: spec.id,
                downloadedBytes: downloadedBytes,
                totalBytes: spec.sizeBytes,
                status: LocalAsrModelStatus.downloading,
              ),
            );
          }
          await sink.flush();
        } finally {
          await sink.close();
        }
        await tmpDownloadFile.rename(partFile.path);
      } else if (response.statusCode == 416 && existingBytes > 0) {
        // Partial file may already hold full payload; fall through to size + SHA-256 check.
      } else {
        throw LocalAsrDownloadException('HTTP_${response.statusCode}');
      }
    } on LocalAsrModelException {
      await _cleanupStagingAfterFailure(stagingDir, partFile, tmpDownloadFile);
      rethrow;
    } catch (_) {
      await _cleanupStagingAfterFailure(stagingDir, partFile, tmpDownloadFile);
      throw const LocalAsrDownloadException('STREAM_INTERRUPTED');
    }

    final actualLength = await partFile.exists() ? await partFile.length() : 0;
    onProgress?.call(
      LocalAsrDownloadProgress(
        modelId: spec.id,
        downloadedBytes: actualLength,
        totalBytes: spec.sizeBytes,
        status: LocalAsrModelStatus.verifying,
      ),
    );

    final sizeValid =
        actualLength == spec.sizeBytes &&
        (minRequiredBytes == 0 || actualLength >= minRequiredBytes);
    final headerBytes = await partFile.exists()
        ? _readFileHeaderSync(partFile, 128)
        : const <int>[];
    final headerValid = LocalAsrModelCatalog.isValidPayloadHeader(
      headerBytes,
      expectedMagicHeader: spec.expectedMagicHeader,
    );
    final actualSha256 = await partFile.exists()
        ? await _computeFileSha256(partFile)
        : '';

    if (!sizeValid || !headerValid || actualSha256 != expectedHash) {
      await _cleanupStagingAfterFailure(stagingDir, partFile, tmpDownloadFile);
      _transientStates[spec.id] = LocalAsrModelInstallState(
        spec: spec,
        status: LocalAsrModelStatus.corrupted,
        errorMessageVi:
            'Tệp mô hình ${spec.id} không đạt kiểm tra toàn vẹn SHA-256 hoặc chữ ký tệp và đã tự động xóa.',
      );
      throw LocalAsrCorruptedModelException(spec.id);
    }

    // Atomic staged install + rollback backup of prior version.
    onProgress?.call(
      LocalAsrDownloadProgress(
        modelId: spec.id,
        downloadedBytes: actualLength,
        totalBytes: spec.sizeBytes,
        status: LocalAsrModelStatus.installing,
      ),
    );

    final installStageDir = Directory(
      '${stagingDir.path}/install_${spec.version}_${DateTime.now().microsecondsSinceEpoch}',
    );
    await installStageDir.create(recursive: true);

    final stagedPayload = File(
      '${installStageDir.path}/${spec.primaryFileName}',
    );
    await partFile.rename(stagedPayload.path);

    final payloadSize = await stagedPayload.length();
    final manifestTmp = File('${installStageDir.path}/manifest.json.tmp');
    final manifestFile = File('${installStageDir.path}/manifest.json');
    await manifestTmp.writeAsString(
      jsonEncode(
        _buildManifestPayload(
          spec: spec,
          sha256Hex: expectedHash,
          sizeBytes: payloadSize,
          prebundled: false,
        ),
      ),
      flush: true,
    );
    await manifestTmp.rename(manifestFile.path);

    final currentDir = _currentDir(root, spec.id);
    final backupDir = _backupDir(root, spec.id);

    if (await currentDir.exists()) {
      if (await backupDir.exists()) {
        await backupDir.delete(recursive: true);
      }
      await currentDir.rename(backupDir.path);
    }

    try {
      await installStageDir.rename(currentDir.path);
    } catch (_) {
      if (await backupDir.exists() && !await currentDir.exists()) {
        await backupDir.rename(currentDir.path);
      }
      await _cleanupTempArtifacts(modelRoot);
      throw const LocalAsrDownloadException('INSTALL_PROMOTE_FAILED');
    }

    await _cleanupTempArtifacts(modelRoot);

    final installedState = LocalAsrModelInstallState(
      spec: spec,
      status: LocalAsrModelStatus.installed,
      downloadedBytes: payloadSize,
      installedVersion: spec.version,
      installedPath: currentDir.path,
      hasRollbackBackup: await backupDir.exists(),
    );
    _transientStates[spec.id] = installedState;
    onProgress?.call(
      LocalAsrDownloadProgress(
        modelId: spec.id,
        downloadedBytes: payloadSize,
        totalBytes: payloadSize,
        status: LocalAsrModelStatus.installed,
      ),
    );
    return installedState;
  }

  @override
  Future<bool> verifyModelIntegrity(
    String modelId, {
    LocalAsrModelSpec? specOverride,
  }) async {
    final root = await _rootDirectoryProvider();
    final currentDir = _currentDir(root, modelId);
    if (!currentDir.existsSync()) return false;

    final manifest = await _readManifest(currentDir);
    if (manifest == null) return false;
    if (manifest['id']?.toString() != modelId) return false;
    if (manifest['commercialAllowed'] == false) return false;

    final spec = specOverride ?? _findSpec(modelId);
    if (spec != null &&
        (!spec.runtimeIntegrated ||
            !spec.verifiedInferenceCapable ||
            !spec.commercialAllowed)) {
      return false;
    }

    final manifestVersion = manifest['version']?.toString() ?? '';
    final manifestHash = (manifest['sha256Hex']?.toString() ?? '')
        .trim()
        .toLowerCase();
    final manifestSize = (manifest['sizeBytes'] as num?)?.toInt() ?? 0;

    // If disk manifest lacks a valid manifestDigest, require version + hash to match catalog spec.
    if (!_verifyManifestDigest(manifest)) {
      if (spec == null ||
          manifestVersion != spec.version ||
          manifestHash != spec.sha256Hex.trim().toLowerCase()) {
        return false;
      }
    }

    final requiredFiles =
        spec?.requiredFiles ??
        ((manifest['requiredFiles'] as List<dynamic>?)
                ?.map((e) => e.toString())
                .toList(growable: false) ??
            <String>[manifest['primaryFileName']?.toString() ?? 'model.bin']);

    for (final fileName in requiredFiles) {
      final f = File('${currentDir.path}/$fileName');
      if (!f.existsSync() || f.lengthSync() <= 0) {
        return false;
      }
    }

    final primaryName =
        spec?.primaryFileName ??
        manifest['primaryFileName']?.toString() ??
        'model.bin';
    final primaryFile = File('${currentDir.path}/$primaryName');
    if (!primaryFile.existsSync()) return false;

    final actualSize = primaryFile.lengthSync();
    final minRequiredBytes = spec != null
        ? _effectiveMinBytesFor(spec)
        : (_minAsrModelBytes ?? 0);
    if (actualSize <= 0 ||
        actualSize > maxAllowedModelBytes ||
        (minRequiredBytes > 0 && actualSize < minRequiredBytes)) {
      return false;
    }
    if (manifestSize > 0 && actualSize != manifestSize) {
      return false;
    }
    if (specOverride != null &&
        specOverride.sizeBytes > 0 &&
        actualSize != specOverride.sizeBytes) {
      return false;
    }
    if (spec != null &&
        manifestVersion == spec.version &&
        spec.sizeBytes > 0 &&
        actualSize != spec.sizeBytes) {
      return false;
    }

    final headerBytes = _readFileHeaderSync(primaryFile, 128);
    if (!LocalAsrModelCatalog.isValidPayloadHeader(
      headerBytes,
      expectedMagicHeader: spec?.expectedMagicHeader,
    )) {
      return false;
    }

    final String expectedHash;
    if (specOverride != null) {
      expectedHash = specOverride.sha256Hex.trim().toLowerCase();
    } else if (spec != null && manifestVersion == spec.version) {
      expectedHash = spec.sha256Hex.trim().toLowerCase();
    } else {
      expectedHash = manifestHash;
    }

    if (!_sha256HexRegex.hasMatch(expectedHash) ||
        LocalAsrModelCatalog.isKnownPlaceholderHash(expectedHash)) {
      return false;
    }

    final actualHash = await _computeFileSha256(primaryFile);
    final valid = actualHash == expectedHash;
    if (!valid && spec != null) {
      _transientStates[modelId] = LocalAsrModelInstallState(
        spec: spec,
        status: LocalAsrModelStatus.corrupted,
        downloadedBytes: actualSize,
        installedVersion: manifest['version']?.toString(),
        installedPath: currentDir.path,
        hasRollbackBackup: _backupDir(root, modelId).existsSync(),
        errorMessageVi: 'Phát hiện tệp mô hình $modelId bị thay đổi hoặc hỏng.',
      );
    }
    return valid;
  }

  @override
  Future<bool> rollbackModel(String modelId) async {
    final root = await _rootDirectoryProvider();
    final backupDir = _backupDir(root, modelId);
    final currentDir = _currentDir(root, modelId);
    if (!backupDir.existsSync()) return false;

    final backupManifest = await _readManifest(backupDir);
    if (backupManifest == null) return false;
    if (backupManifest['id']?.toString() != modelId ||
        !_verifyManifestDigest(backupManifest)) {
      return false;
    }

    final primaryName =
        backupManifest['primaryFileName']?.toString() ?? 'model.bin';
    final primaryFile = File('${backupDir.path}/$primaryName');
    final expectedHash = (backupManifest['sha256Hex']?.toString() ?? '')
        .trim()
        .toLowerCase();
    if (!primaryFile.existsSync() ||
        !_sha256HexRegex.hasMatch(expectedHash) ||
        LocalAsrModelCatalog.isKnownPlaceholderHash(expectedHash)) {
      return false;
    }
    final spec = _findSpec(modelId);
    final minRequiredBytes = spec != null ? _effectiveMinBytesFor(spec) : 0;
    final actualSize = primaryFile.lengthSync();
    if (actualSize <= 0 ||
        (minRequiredBytes > 0 && actualSize < minRequiredBytes)) {
      return false;
    }
    final headerBytes = _readFileHeaderSync(primaryFile, 128);
    if (!LocalAsrModelCatalog.isValidPayloadHeader(
      headerBytes,
      expectedMagicHeader: spec?.expectedMagicHeader,
    )) {
      return false;
    }
    final actualHash = await _computeFileSha256(primaryFile);
    if (actualHash != expectedHash) {
      return false;
    }

    Directory? tempOld;
    if (currentDir.existsSync()) {
      tempOld = Directory(
        '${_modelRootDir(root, modelId).path}/trash_${DateTime.now().microsecondsSinceEpoch}',
      );
      currentDir.renameSync(tempOld.path);
    }

    try {
      backupDir.renameSync(currentDir.path);
      if (tempOld != null && tempOld.existsSync()) {
        tempOld.deleteSync(recursive: true);
      }
      _transientStates.remove(modelId);
      return true;
    } catch (_) {
      if (tempOld != null && tempOld.existsSync() && !currentDir.existsSync()) {
        tempOld.renameSync(currentDir.path);
      }
      return false;
    }
  }

  @override
  Future<void> deleteModel(String modelId) async {
    _explicitlyDeletedIds.add(modelId);
    _transientStates.remove(modelId);
    final root = await _rootDirectoryProvider();
    final modelRoot = _modelRootDir(root, modelId);
    if (modelRoot.existsSync()) {
      modelRoot.deleteSync(recursive: true);
    }
  }

  Future<List<int>?> _loadBundledAssetBytes(String assetPath) async {
    final cached = _bundledAssetBytesCache[assetPath];
    if (cached != null) {
      return cached;
    }
    try {
      final localFile = File(assetPath);
      if (localFile.existsSync()) {
        final bytes = localFile.readAsBytesSync();
        _bundledAssetBytesCache[assetPath] = bytes;
        return bytes;
      }
    } catch (_) {}
    try {
      final data = await rootBundle.load(assetPath);
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      _bundledAssetBytesCache[assetPath] = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  Future<LocalAsrModelInstallState?> _tryInstallFromBundledAsset(
    LocalAsrModelSpec spec, {
    void Function(LocalAsrDownloadProgress progress)? onProgress,
  }) async {
    final assetPath = spec.bundledAssetPath;
    if (assetPath == null ||
        !spec.commercialAllowed ||
        !spec.runtimeIntegrated ||
        !spec.verifiedInferenceCapable) {
      return null;
    }
    final bytes = await _loadBundledAssetBytes(assetPath);
    if (bytes == null || bytes.isEmpty) return null;

    final minBytes = _effectiveMinBytesFor(spec);
    if (bytes.length < minBytes ||
        bytes.length > maxAllowedModelBytes ||
        !LocalAsrModelCatalog.isValidPayloadHeader(
          bytes,
          expectedMagicHeader: spec.expectedMagicHeader,
        )) {
      return null;
    }

    final expectedHash = spec.sha256Hex.trim().toLowerCase();
    if (LocalAsrModelCatalog.isKnownPlaceholderHash(expectedHash)) {
      return null;
    }
    final actualHash = sha256.convert(bytes).toString().toLowerCase();
    if (actualHash != expectedHash) return null;

    onProgress?.call(
      LocalAsrDownloadProgress(
        modelId: spec.id,
        downloadedBytes: bytes.length,
        totalBytes: bytes.length,
        status: LocalAsrModelStatus.downloading,
      ),
    );
    onProgress?.call(
      LocalAsrDownloadProgress(
        modelId: spec.id,
        downloadedBytes: bytes.length,
        totalBytes: bytes.length,
        status: LocalAsrModelStatus.verifying,
      ),
    );
    onProgress?.call(
      LocalAsrDownloadProgress(
        modelId: spec.id,
        downloadedBytes: bytes.length,
        totalBytes: bytes.length,
        status: LocalAsrModelStatus.installing,
      ),
    );

    final root = await _rootDirectoryProvider();
    final currentDir = _currentDir(root, spec.id);
    if (!currentDir.existsSync()) {
      currentDir.createSync(recursive: true);
    }
    final payloadTmp = File('${currentDir.path}/${spec.primaryFileName}.tmp');
    final payloadFile = File('${currentDir.path}/${spec.primaryFileName}');
    payloadTmp.writeAsBytesSync(bytes, flush: true);
    payloadTmp.renameSync(payloadFile.path);

    final manifestTmp = File('${currentDir.path}/manifest.json.tmp');
    final manifestFile = File('${currentDir.path}/manifest.json');
    manifestTmp.writeAsStringSync(
      jsonEncode(
        _buildManifestPayload(
          spec: spec,
          sha256Hex: expectedHash,
          sizeBytes: bytes.length,
          prebundled: true,
        ),
      ),
      flush: true,
    );
    manifestTmp.renameSync(manifestFile.path);

    final state = LocalAsrModelInstallState(
      spec: spec,
      status: LocalAsrModelStatus.installed,
      downloadedBytes: bytes.length,
      installedVersion: spec.version,
      installedPath: currentDir.path,
      hasRollbackBackup: _backupDir(root, spec.id).existsSync(),
    );
    _transientStates[spec.id] = state;
    onProgress?.call(
      LocalAsrDownloadProgress(
        modelId: spec.id,
        downloadedBytes: bytes.length,
        totalBytes: bytes.length,
        status: LocalAsrModelStatus.installed,
      ),
    );
    return state;
  }

  Future<LocalAsrModelInstallState> _inspectSpecState(
    LocalAsrModelSpec spec,
  ) async {
    if (!spec.commercialAllowed) {
      final transient = _transientStates[spec.id];
      if (transient != null &&
          transient.status == LocalAsrModelStatus.licenseBlocked) {
        return transient;
      }
      return LocalAsrModelInstallState(
        spec: spec,
        status: LocalAsrModelStatus.licenseBlocked,
        errorMessageVi:
            'Mô hình ${spec.id} (${spec.modelLicenseSpdx}) bị chặn ở bản phát hành thương mại.',
      );
    }

    // AI-01: Truthful offline ASR reporting. Never auto-extract 16KB placeholder
    // blobs or report `installed` when the native inference runtime is not integrated.
    if (!spec.runtimeIntegrated || !spec.verifiedInferenceCapable) {
      return LocalAsrModelInstallState(
        spec: spec,
        status: LocalAsrModelStatus.runtimeUnavailable,
        errorMessageVi:
            'Chưa tích hợp bộ chạy offline (Dùng Android trên máy hoặc nhập tay)',
      );
    }

    final root = await _rootDirectoryProvider();
    final currentDir = _currentDir(root, spec.id);
    if (!currentDir.existsSync() &&
        _autoPreloadBundled &&
        spec.commercialAllowed &&
        spec.runtimeIntegrated &&
        spec.verifiedInferenceCapable &&
        spec.bundledAssetPath != null &&
        !_explicitlyDeletedIds.contains(spec.id)) {
      final preloaded = await _tryInstallFromBundledAsset(spec);
      if (preloaded != null) {
        return preloaded;
      }
    }
    final backupDir = _backupDir(root, spec.id);
    final hasBackup = backupDir.existsSync();

    if (!currentDir.existsSync()) {
      final transient = _transientStates[spec.id];
      if (transient != null &&
          (transient.status == LocalAsrModelStatus.corrupted ||
              transient.status == LocalAsrModelStatus.licenseBlocked)) {
        return transient;
      }
      return LocalAsrModelInstallState(
        spec: spec,
        status: spec.commercialAllowed
            ? LocalAsrModelStatus.notDownloaded
            : LocalAsrModelStatus.licenseBlocked,
        hasRollbackBackup: hasBackup,
      );
    }

    final manifest = await _readManifest(currentDir);
    if (manifest == null) {
      return LocalAsrModelInstallState(
        spec: spec,
        status: LocalAsrModelStatus.corrupted,
        installedPath: currentDir.path,
        hasRollbackBackup: hasBackup,
        errorMessageVi: 'Thiếu manifest mô hình offline.',
      );
    }

    final version = manifest['version']?.toString();
    final manifestSize = (manifest['sizeBytes'] as num?)?.toInt();
    final primaryFile = File('${currentDir.path}/${spec.primaryFileName}');
    final fileBytes = primaryFile.existsSync() ? primaryFile.lengthSync() : 0;

    final effectiveSpecForCheck = (version != null && version != spec.version)
        ? spec.copyWithVersionHashAndSize(
            version: version,
            sha256Hex: manifest['sha256Hex']?.toString() ?? spec.sha256Hex,
            sizeBytes: manifestSize ?? spec.sizeBytes,
          )
        : spec;

    final intact = await verifyModelIntegrity(
      spec.id,
      specOverride: effectiveSpecForCheck,
    );
    if (!intact) {
      return LocalAsrModelInstallState(
        spec: spec,
        status: LocalAsrModelStatus.corrupted,
        downloadedBytes: fileBytes,
        installedVersion: version,
        installedPath: currentDir.path,
        hasRollbackBackup: hasBackup,
        errorMessageVi: 'Mô hình ${spec.id} bị hỏng kiểm tra SHA-256.',
      );
    }

    return LocalAsrModelInstallState(
      spec: spec,
      status: LocalAsrModelStatus.installed,
      downloadedBytes: fileBytes,
      installedVersion: version,
      installedPath: currentDir.path,
      hasRollbackBackup: hasBackup,
    );
  }

  int _effectiveMinBytesFor(LocalAsrModelSpec spec) {
    var minBytes = spec.effectiveMinValidSizeBytes;
    if (_minAsrModelBytes != null && spec.isAcousticAsrModel) {
      minBytes = math.max(minBytes, _minAsrModelBytes);
    }
    if (spec.bundledAssetPath != null) {
      minBytes = math.max(minBytes, minRealAsrModelBytes);
    }
    return minBytes;
  }

  Map<String, Object?> _buildManifestPayload({
    required LocalAsrModelSpec spec,
    required String sha256Hex,
    required int sizeBytes,
    required bool prebundled,
  }) {
    final digest = _computeManifestDigest(
      id: spec.id,
      version: spec.version,
      sha256Hex: sha256Hex,
      sizeBytes: sizeBytes,
      primaryFileName: spec.primaryFileName,
      commercialAllowed: spec.commercialAllowed,
    );
    return <String, Object?>{
      'id': spec.id,
      'version': spec.version,
      'sha256Hex': sha256Hex,
      'sizeBytes': sizeBytes,
      'primaryFileName': spec.primaryFileName,
      'requiredFiles': spec.requiredFiles,
      'commercialAllowed': spec.commercialAllowed,
      'prebundled': prebundled,
      'manifestDigest': digest,
      'installedAtEpochMs': DateTime.now().millisecondsSinceEpoch,
    };
  }

  static String _computeManifestDigest({
    required String id,
    required String version,
    required String sha256Hex,
    required int sizeBytes,
    required String primaryFileName,
    required bool commercialAllowed,
  }) {
    final payload =
        'LifeOS_ModelManifest_v2|$id|$version|$sha256Hex|$sizeBytes|$primaryFileName|$commercialAllowed';
    return sha256.convert(utf8.encode(payload)).toString().toLowerCase();
  }

  static bool _verifyManifestDigest(Map<String, dynamic> manifest) {
    final actualDigest = (manifest['manifestDigest']?.toString() ?? '')
        .trim()
        .toLowerCase();
    if (!_sha256HexRegex.hasMatch(actualDigest)) return false;
    final id = manifest['id']?.toString() ?? '';
    final version = manifest['version']?.toString() ?? '';
    final shaHex = (manifest['sha256Hex']?.toString() ?? '')
        .trim()
        .toLowerCase();
    final sizeBytes = (manifest['sizeBytes'] as num?)?.toInt() ?? 0;
    final primaryFileName = manifest['primaryFileName']?.toString() ?? '';
    final commercialAllowed = manifest['commercialAllowed'] == true;
    final expected = _computeManifestDigest(
      id: id,
      version: version,
      sha256Hex: shaHex,
      sizeBytes: sizeBytes,
      primaryFileName: primaryFileName,
      commercialAllowed: commercialAllowed,
    );
    return actualDigest == expected;
  }

  Future<void> _cleanupStagingAfterFailure(
    Directory stagingDir,
    File partFile,
    File tmpDownloadFile,
  ) async {
    await _safeDeleteFile(tmpDownloadFile);
    await _safeDeleteFile(partFile);
    await _cleanupTempArtifacts(stagingDir.parent);
  }

  Future<void> _cleanupTempArtifacts(Directory modelRoot) async {
    if (!modelRoot.existsSync()) return;
    try {
      for (final entity in modelRoot.listSync(recursive: true)) {
        if (entity is File) {
          final lower = entity.path.toLowerCase();
          if (lower.endsWith('.tmp')) {
            await _safeDeleteFile(entity);
          }
        } else if (entity is Directory) {
          final segments = entity.uri.pathSegments
              .where((s) => s.isNotEmpty)
              .toList(growable: false);
          final name = segments.isEmpty ? '' : segments.last;
          if (name.startsWith('install_') || name.startsWith('trash_')) {
            try {
              if (entity.existsSync()) {
                await entity.delete(recursive: true);
              }
            } catch (_) {}
          }
        }
      }
      final stagingDir = Directory('${modelRoot.path}/staging');
      if (stagingDir.existsSync() && stagingDir.listSync().isEmpty) {
        await stagingDir.delete();
      }
    } catch (_) {}
  }

  Future<void> _safeDeleteFile(File file) async {
    try {
      if (file.existsSync()) {
        await file.delete();
      }
    } catch (_) {}
  }

  LocalAsrModelSpec? _findSpec(String modelId) {
    for (final s in _catalog) {
      if (s.id == modelId) return s;
    }
    return null;
  }

  Directory _modelRootDir(Directory root, String modelId) =>
      Directory('${root.path}/voice_models/$modelId');

  Directory _currentDir(Directory root, String modelId) =>
      Directory('${_modelRootDir(root, modelId).path}/current');

  Directory _backupDir(Directory root, String modelId) =>
      Directory('${_modelRootDir(root, modelId).path}/backup');

  Future<Map<String, dynamic>?> _readManifest(Directory dir) async {
    final file = File('${dir.path}/manifest.json');
    if (!file.existsSync()) return null;
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<String> _computeFileSha256(File file) async {
    final digest = sha256.convert(file.readAsBytesSync());
    return digest.toString().toLowerCase();
  }
}

extension _LocalAsrModelSpecCopy on LocalAsrModelSpec {
  LocalAsrModelSpec copyWithVersionHashAndSize({
    required String version,
    required String sha256Hex,
    required int sizeBytes,
  }) {
    return LocalAsrModelSpec(
      id: id,
      displayNameVi: displayNameVi,
      runtimeName: runtimeName,
      runtimeLicenseSpdx: runtimeLicenseSpdx,
      modelLicenseSpdx: modelLicenseSpdx,
      commercialAllowed: commercialAllowed,
      version: version,
      sizeBytes: sizeBytes,
      minValidSizeBytes: minValidSizeBytes,
      expectedMagicHeader: expectedMagicHeader,
      sha256Hex: sha256Hex,
      downloadUrl: downloadUrl,
      sampleRateHz: sampleRateHz,
      supportsStreaming: supportsStreaming,
      languageCode: languageCode,
      requiredFiles: requiredFiles,
      runtimeIntegrated: runtimeIntegrated,
      verifiedInferenceCapable: verifiedInferenceCapable,
      bundledAssetPath: bundledAssetPath,
    );
  }
}
