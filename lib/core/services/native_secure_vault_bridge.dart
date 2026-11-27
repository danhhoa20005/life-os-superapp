import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../error/app_exception.dart';

/// Canonical machine-readable exception codes for hardware vault & secret failures.
abstract final class VaultExceptionCodes {
  static const String keyInvalidated = 'VAULT_KEY_INVALIDATED';
  static const String vaultUnavailable = 'VAULT_UNAVAILABLE';
  static const String ioError = 'VAULT_IO_ERROR';
  static const String writeFailed = 'VAULT_WRITE_FAILED';
  static const String securityError = 'VAULT_SECURITY_ERROR';
}

/// Exception thrown when encrypted vault material fails AEAD authentication,
/// envelope header validation, SHA-256 integrity verification, or hardware
/// Keystore persistence (fail-closed).
class VaultSecurityException extends FormatException implements AppException {
  @override
  final String code;

  @override
  final String? correlationId;

  @override
  final bool? retryable;

  /// True when the native Keystore key was permanently invalidated
  /// (`KEY_PERMANENTLY_INVALIDATED` / `UnrecoverableKey`) and cannot decrypt
  /// older ciphertexts without user recovery / re-linking.
  final bool recoveryRequired;

  const VaultSecurityException(
    super.message, {
    this.code = VaultExceptionCodes.securityError,
    this.correlationId,
    this.retryable = false,
    this.recoveryRequired = false,
  });

  bool get isKeyInvalidated => code == VaultExceptionCodes.keyInvalidated;
  bool get isVaultUnavailable => code == VaultExceptionCodes.vaultUnavailable;

  @override
  String toString() => 'VaultSecurityException($code): $message';
}

/// Backward-compatible status of reading a secret from [NativeSecureVaultBridge].
enum VaultReadStatus { found, missing, keyInvalidated, platformError }

/// Granular fail-closed secret read status distinguishing genuine absence
/// (`notFound`) from key invalidation, locked/unavailable keystore, and I/O errors.
enum VaultSecretReadStatus {
  found,
  notFound,
  keyInvalidated,
  vaultUnavailable,
  ioError,
}

/// Explicit transparency classification for secure key/secret persistence on the
/// current runtime platform (`X06.02` / `M09.02`).
enum VaultStoragePersistenceKind {
  androidKeystoreHardwareBacked,
  ephemeralMemoryOnly,
}

/// Honest platform capability descriptor preventing Web/iOS ephemeral storage
/// from ever being mislabeled as persistent hardware-backed protection.
final class VaultPlatformCapability {
  final VaultStoragePersistenceKind persistenceKind;
  final bool isPersistentAcrossRestarts;
  final bool isHardwareBacked;
  final bool supportsIosKeychain;
  final bool supportsWebPersistentCrypto;
  final String summaryVi;

  const VaultPlatformCapability({
    required this.persistenceKind,
    required this.isPersistentAcrossRestarts,
    required this.isHardwareBacked,
    required this.supportsIosKeychain,
    required this.supportsWebPersistentCrypto,
    required this.summaryVi,
  });
}

/// Structured fail-closed result for [NativeSecureVaultBridge.readSecretResult].
final class VaultSecretReadResult {
  final String? value;
  final VaultSecretReadStatus status;
  final String? errorCode;
  final String? errorMessage;
  final bool recoveryRequired;
  final bool isPersistentHardwareBacked;

  const VaultSecretReadResult({
    required this.value,
    required this.status,
    this.errorCode,
    this.errorMessage,
    this.recoveryRequired = false,
    this.isPersistentHardwareBacked = false,
  });

  bool get isFound => status == VaultSecretReadStatus.found;
  bool get isNotFound => status == VaultSecretReadStatus.notFound;
  bool get isKeyInvalidated => status == VaultSecretReadStatus.keyInvalidated;
  bool get isVaultUnavailable =>
      status == VaultSecretReadStatus.vaultUnavailable;
  bool get isIoError => status == VaultSecretReadStatus.ioError;

  VaultReadOutcome toLegacyOutcome() {
    final legacyStatus = switch (status) {
      VaultSecretReadStatus.found => VaultReadStatus.found,
      VaultSecretReadStatus.notFound => VaultReadStatus.missing,
      VaultSecretReadStatus.keyInvalidated => VaultReadStatus.keyInvalidated,
      VaultSecretReadStatus.vaultUnavailable ||
      VaultSecretReadStatus.ioError => VaultReadStatus.platformError,
    };
    return VaultReadOutcome(
      value: value,
      status: legacyStatus,
      errorCode: errorCode,
      errorMessage: errorMessage,
      detailedStatus: status,
    );
  }
}

/// Structured outcome of a fail-closed secret read.
final class VaultReadOutcome {
  final String? value;
  final VaultReadStatus status;
  final String? errorCode;
  final String? errorMessage;
  final VaultSecretReadStatus? _detailedStatusOverride;

  const VaultReadOutcome({
    required this.value,
    required this.status,
    this.errorCode,
    this.errorMessage,
    VaultSecretReadStatus? detailedStatus,
  }) : _detailedStatusOverride = detailedStatus;

  bool get isKeyInvalidated => status == VaultReadStatus.keyInvalidated;
  bool get isMissing => status == VaultReadStatus.missing;
  bool get isPlatformError => status == VaultReadStatus.platformError;
  bool get recoveryRequired => status == VaultReadStatus.keyInvalidated;

  VaultSecretReadStatus get detailedStatus =>
      _detailedStatusOverride ??
      switch (status) {
        VaultReadStatus.found => VaultSecretReadStatus.found,
        VaultReadStatus.missing => VaultSecretReadStatus.notFound,
        VaultReadStatus.keyInvalidated => VaultSecretReadStatus.keyInvalidated,
        VaultReadStatus.platformError => VaultSecretReadStatus.ioError,
      };
}

/// Hardware-backed Android Keystore (AES-256-GCM) Secret & Document Vault Bridge.
/// Ensures sensitive credentials (such as SePay API tokens) and private document
/// attachments are protected locally on device and NEVER written in plaintext to
/// disk or Cloud Firestore.
///
/// NOTE: On non-Android platforms (unit/widget test VMs, desktop, Web),
/// [_memoryFallback] is STRICTLY ephemeral / test-only RAM storage and does NOT
/// provide persistent hardware-backed storage. On Android runtime, reads are
/// fail-closed: if native Keystore returns `null` or `KEY_INVALIDATED`, any
/// stale RAM cache entry is purged and `null` is returned.
class NativeSecureVaultBridge {
  static const MethodChannel _channel = MethodChannel(
    'vn.lifeos.app/secure_vault',
  );

  /// 4-byte magic header `"LOSV"` + ver=1 (1B) + ivLen=12 (1B).
  static const List<int> magicHeaderBytes = <int>[0x4C, 0x4F, 0x53, 0x56];
  static const int packetVersion = 1;
  static const int ivLengthBytes = 12;
  static const int _dartTagLengthBytes = 32; // HMAC-SHA256
  static const String _dartAeadMasterKeySlot = '__losv_dart_aead_master_v1__';

  static final NativeSecureVaultBridge instance = NativeSecureVaultBridge._();

  /// Ephemeral/test-only RAM store for non-Android host VMs and test harnesses.
  /// Never trusted as fallback when native Android returns `null` or key invalidation.
  final Map<String, String> _memoryFallback = <String, String>{};
  final Random _secureRandom = Random.secure();
  final bool? _forceNativeAndroidOverride;

  bool _lastReadWasKeyInvalidated = false;
  String? _lastPlatformErrorCode;

  NativeSecureVaultBridge._() : _forceNativeAndroidOverride = null;

  @visibleForTesting
  NativeSecureVaultBridge.testable({bool? forceNativeAndroidOverride})
    : _forceNativeAndroidOverride = forceNativeAndroidOverride;

  /// Whether persistent hardware-backed Android Keystore storage is active on
  /// this runtime platform.
  ///
  /// Web and iOS currently do NOT have a persistent hardware Keychain/WebCrypto
  /// bridge enabled in LifeOS and operate strictly as ephemeral RAM storage.
  bool get isPersistentHardwareStorageSupported =>
      !kIsWeb && Platform.isAndroid;

  bool get _useNativeAndroid =>
      _forceNativeAndroidOverride ?? isPersistentHardwareStorageSupported;

  /// Explicit platform storage boundary descriptor (`X06.02` / `M09.02`).
  VaultPlatformCapability get platformCapability {
    if (_useNativeAndroid) {
      return const VaultPlatformCapability(
        persistenceKind:
            VaultStoragePersistenceKind.androidKeystoreHardwareBacked,
        isPersistentAcrossRestarts: true,
        isHardwareBacked: true,
        supportsIosKeychain: false,
        supportsWebPersistentCrypto: false,
        summaryVi:
            'Android Keystore AES-256-GCM bảo vệ phần cứng bền vững trên thiết bị.',
      );
    }
    if (kIsWeb) {
      return const VaultPlatformCapability(
        persistenceKind: VaultStoragePersistenceKind.ephemeralMemoryOnly,
        isPersistentAcrossRestarts: false,
        isHardwareBacked: false,
        supportsIosKeychain: false,
        supportsWebPersistentCrypto: false,
        summaryVi:
            'Trình duyệt Web chỉ lưu tạm thời trên RAM (ephemeral); khóa và tệp mã hóa không tồn tại bền vững sau khi tải lại trang.',
      );
    }
    if (Platform.isIOS) {
      return const VaultPlatformCapability(
        persistenceKind: VaultStoragePersistenceKind.ephemeralMemoryOnly,
        isPersistentAcrossRestarts: false,
        isHardwareBacked: false,
        supportsIosKeychain: false,
        supportsWebPersistentCrypto: false,
        summaryVi:
            'iOS chưa bật cầu nối Keychain bền vững; khóa phiên chỉ lưu tạm thời trên RAM (ephemeral).',
      );
    }
    return const VaultPlatformCapability(
      persistenceKind: VaultStoragePersistenceKind.ephemeralMemoryOnly,
      isPersistentAcrossRestarts: false,
      isHardwareBacked: false,
      supportsIosKeychain: false,
      supportsWebPersistentCrypto: false,
      summaryVi:
          'Môi trường host/kiểm thử chỉ dùng kho RAM tạm thời (ephemeral), không phải Android Keystore phần cứng.',
    );
  }

  /// True when the most recent [readSecret] / [readSecretOutcome] /
  /// [readSecretResult] observed a native Keystore key invalidation
  /// (`KEY_INVALIDATED` / `KEY_PERMANENTLY_INVALIDATED` / `UnrecoverableKey`).
  bool get lastReadWasKeyInvalidated => _lastReadWasKeyInvalidated;

  String? get lastPlatformErrorCode => _lastPlatformErrorCode;

  @visibleForTesting
  bool debugHasMemoryCacheEntry(String key) => _memoryFallback.containsKey(key);

  @visibleForTesting
  void debugSeedMemoryFallback(String key, String value) {
    _memoryFallback[key] = value;
  }

  static bool _isKeyInvalidatedCode(String code, String? message) {
    final upperCode = code.trim().toUpperCase();
    if (upperCode == 'KEY_INVALIDATED' ||
        upperCode == 'KEY_PERMANENTLY_INVALIDATED' ||
        upperCode == 'VAULT_KEY_INVALIDATED' ||
        upperCode == 'UNRECOVERABLE_KEY') {
      return true;
    }
    final upperMsg = (message ?? '').toUpperCase();
    return upperMsg.contains('KEY_INVALIDATED') ||
        upperMsg.contains('KEY_PERMANENTLY_INVALIDATED') ||
        upperMsg.contains('KEYPERMANENTLYINVALIDATED') ||
        upperMsg.contains('UNRECOVERABLEKEY') ||
        upperMsg.contains('UNRECOVERABLE_KEY') ||
        upperMsg.contains('INVALIDATED BY OS SECURITY POLICY') ||
        upperMsg.contains('NO LONGER RECOVERABLE');
  }

  static bool _isVaultUnavailableCode(String code, String? message) {
    final upperCode = code.trim().toUpperCase();
    if (upperCode == 'VAULT_UNAVAILABLE' ||
        upperCode == 'DEVICE_LOCKED' ||
        upperCode == 'USER_NOT_AUTHENTICATED' ||
        upperCode == 'KEYSTORE_LOCKED' ||
        upperCode == 'KEYSTORE_UNAVAILABLE' ||
        upperCode == 'BRIDGE_UNAVAILABLE' ||
        upperCode == 'NO_HARDWARE_KEYSTORE' ||
        upperCode == 'MISSING_PLUGIN') {
      return true;
    }
    final upperMsg = (message ?? '').toUpperCase();
    return upperMsg.contains('DEVICE_LOCKED') ||
        upperMsg.contains('USER_NOT_AUTHENTICATED') ||
        upperMsg.contains('KEYSTORE LOCKED') ||
        upperMsg.contains('KEYSTORE UNAVAILABLE') ||
        upperMsg.contains('VAULT_UNAVAILABLE');
  }

  VaultSecurityException _mapPlatformException(
    PlatformException e, {
    required String contextLabel,
    String fallbackCode = VaultExceptionCodes.ioError,
  }) {
    _lastPlatformErrorCode = e.code;
    if (_isKeyInvalidatedCode(e.code, e.message)) {
      _lastReadWasKeyInvalidated = true;
      return VaultSecurityException(
        '$contextLabel: Hardware Keystore key invalidated (${e.code}): ${e.message ?? e.code}',
        code: VaultExceptionCodes.keyInvalidated,
        recoveryRequired: true,
      );
    }
    if (_isVaultUnavailableCode(e.code, e.message)) {
      return VaultSecurityException(
        '$contextLabel: Hardware vault unavailable (${e.code}): ${e.message ?? e.code}',
        code: VaultExceptionCodes.vaultUnavailable,
      );
    }
    return VaultSecurityException(
      '$contextLabel (${e.code}): ${e.message ?? e.code}',
      code: fallbackCode,
    );
  }

  Future<void> writeSecret({required String key, required String value}) async {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      await deleteSecret(key);
      return;
    }
    if (_useNativeAndroid) {
      try {
        final wrote = await _channel.invokeMethod<bool>(
          'writeSecret',
          <String, dynamic>{'key': key, 'value': trimmed},
        );
        if (wrote != true) {
          _memoryFallback.remove(key);
          _lastPlatformErrorCode = VaultExceptionCodes.writeFailed;
          throw const VaultSecurityException(
            'Native hardware vault rejected secret persistence (returned false/null).',
            code: VaultExceptionCodes.writeFailed,
          );
        }
        _memoryFallback[key] = trimmed;
      } on MissingPluginException {
        // Fail-closed: on Android / native mode, NEVER silently pretend RAM is persistent!
        _memoryFallback.remove(key);
        _lastPlatformErrorCode = VaultExceptionCodes.vaultUnavailable;
        throw const VaultSecurityException(
          'Native hardware vault channel unavailable; refusing insecure RAM fallback.',
          code: VaultExceptionCodes.vaultUnavailable,
        );
      } on PlatformException catch (e) {
        _memoryFallback.remove(key);
        throw _mapPlatformException(
          e,
          contextLabel: 'Native hardware vault write failed',
          fallbackCode: VaultExceptionCodes.writeFailed,
        );
      }
      return;
    }
    _memoryFallback[key] = trimmed;
  }

  /// Fail-closed secret read distinguishing `notFound`, `keyInvalidated`,
  /// `vaultUnavailable`, and `ioError`. Never falls back to stale RAM cache when
  /// native Android fails or returns empty.
  Future<VaultSecretReadResult> readSecretResult(String key) async {
    _lastReadWasKeyInvalidated = false;
    _lastPlatformErrorCode = null;
    if (_useNativeAndroid) {
      try {
        final dynamic res = await _channel.invokeMethod<dynamic>(
          'readSecret',
          <String, dynamic>{'key': key},
        );
        if (res is String) {
          if (res.isNotEmpty) {
            _memoryFallback[key] = res;
            return VaultSecretReadResult(
              value: res,
              status: VaultSecretReadStatus.found,
              isPersistentHardwareBacked: true,
            );
          }
          _memoryFallback.remove(key);
          return const VaultSecretReadResult(
            value: null,
            status: VaultSecretReadStatus.notFound,
            isPersistentHardwareBacked: true,
          );
        }
        if (res == null) {
          // Fail-closed: NEVER fall back to stale RAM cache when native Android
          // returns null (missing or previously purged invalidated secret)!
          _memoryFallback.remove(key);
          return const VaultSecretReadResult(
            value: null,
            status: VaultSecretReadStatus.notFound,
            isPersistentHardwareBacked: true,
          );
        }
        if (res == false) {
          _memoryFallback.remove(key);
          _lastPlatformErrorCode = VaultExceptionCodes.vaultUnavailable;
          return const VaultSecretReadResult(
            value: null,
            status: VaultSecretReadStatus.vaultUnavailable,
            errorCode: VaultExceptionCodes.vaultUnavailable,
            errorMessage: 'Native vault returned false on read.',
            isPersistentHardwareBacked: true,
          );
        }
        _memoryFallback.remove(key);
        _lastPlatformErrorCode = VaultExceptionCodes.ioError;
        return VaultSecretReadResult(
          value: null,
          status: VaultSecretReadStatus.ioError,
          errorCode: VaultExceptionCodes.ioError,
          errorMessage:
              'Unexpected native vault read response type: ${res.runtimeType}.',
          isPersistentHardwareBacked: true,
        );
      } on PlatformException catch (e) {
        // Fail-closed: purge any stale RAM entry and surface exact failure class.
        _memoryFallback.remove(key);
        _lastPlatformErrorCode = e.code;
        if (_isKeyInvalidatedCode(e.code, e.message)) {
          _lastReadWasKeyInvalidated = true;
          return VaultSecretReadResult(
            value: null,
            status: VaultSecretReadStatus.keyInvalidated,
            errorCode: e.code,
            errorMessage: e.message,
            recoveryRequired: true,
            isPersistentHardwareBacked: true,
          );
        }
        if (_isVaultUnavailableCode(e.code, e.message)) {
          return VaultSecretReadResult(
            value: null,
            status: VaultSecretReadStatus.vaultUnavailable,
            errorCode: e.code,
            errorMessage: e.message,
            isPersistentHardwareBacked: true,
          );
        }
        return VaultSecretReadResult(
          value: null,
          status: VaultSecretReadStatus.ioError,
          errorCode: e.code,
          errorMessage: e.message,
          isPersistentHardwareBacked: true,
        );
      } on MissingPluginException {
        _memoryFallback.remove(key);
        _lastPlatformErrorCode = VaultExceptionCodes.vaultUnavailable;
        return const VaultSecretReadResult(
          value: null,
          status: VaultSecretReadStatus.vaultUnavailable,
          errorCode: VaultExceptionCodes.vaultUnavailable,
          errorMessage: 'Native hardware vault bridge is unavailable.',
          isPersistentHardwareBacked: true,
        );
      }
    }

    final mem = _memoryFallback[key];
    return VaultSecretReadResult(
      value: mem,
      status: (mem != null && mem.isNotEmpty)
          ? VaultSecretReadStatus.found
          : VaultSecretReadStatus.notFound,
      isPersistentHardwareBacked: false,
    );
  }

  Future<VaultReadOutcome> readSecretOutcome(String key) async {
    final result = await readSecretResult(key);
    return result.toLegacyOutcome();
  }

  Future<String?> readSecret(String key) async {
    final outcome = await readSecretOutcome(key);
    return outcome.value;
  }

  /// Strict read that returns `null` ONLY on genuine `notFound` and throws a
  /// typed [VaultSecurityException] (`implements AppException`) for
  /// `VAULT_KEY_INVALIDATED`, `VAULT_UNAVAILABLE`, or `VAULT_IO_ERROR`.
  Future<String?> readSecretOrThrow(String key) async {
    final res = await readSecretResult(key);
    return switch (res.status) {
      VaultSecretReadStatus.found => res.value,
      VaultSecretReadStatus.notFound => null,
      VaultSecretReadStatus.keyInvalidated => throw VaultSecurityException(
        'Hardware vault key invalidated (${res.errorCode ?? VaultExceptionCodes.keyInvalidated}).',
        code: VaultExceptionCodes.keyInvalidated,
        recoveryRequired: true,
      ),
      VaultSecretReadStatus.vaultUnavailable => throw VaultSecurityException(
        'Hardware vault unavailable (${res.errorCode ?? VaultExceptionCodes.vaultUnavailable}).',
        code: VaultExceptionCodes.vaultUnavailable,
      ),
      VaultSecretReadStatus.ioError => throw VaultSecurityException(
        'Hardware vault I/O error (${res.errorCode ?? VaultExceptionCodes.ioError}).',
        code: VaultExceptionCodes.ioError,
      ),
    };
  }

  Future<void> deleteSecret(String key) async {
    _memoryFallback.remove(key);
    if (_useNativeAndroid) {
      try {
        final deleted = await _channel.invokeMethod<bool>(
          'deleteSecret',
          <String, dynamic>{'key': key},
        );
        if (deleted != true) {
          throw const VaultSecurityException(
            'Native hardware vault failed to confirm secret deletion.',
            code: VaultExceptionCodes.ioError,
          );
        }
      } on MissingPluginException {
        throw const VaultSecurityException(
          'Native hardware vault channel unavailable during deleteSecret.',
          code: VaultExceptionCodes.vaultUnavailable,
        );
      } on PlatformException catch (e) {
        throw _mapPlatformException(
          e,
          contextLabel: 'Native hardware vault delete failed',
          fallbackCode: VaultExceptionCodes.ioError,
        );
      }
    }
  }

  /// Clears ephemeral RAM cache on sign-out / session reset so stale user secrets
  /// never persist in memory across accounts.
  void clearMemoryFallbackOnSessionReset({bool includeAeadMasterKey = false}) {
    _lastReadWasKeyInvalidated = false;
    _lastPlatformErrorCode = null;
    if (_useNativeAndroid || includeAeadMasterKey) {
      _memoryFallback.clear();
      return;
    }
    _memoryFallback.removeWhere((key, _) => key != _dartAeadMasterKeySlot);
  }

  Future<void> clearAllSecrets() async {
    _memoryFallback.clear();
    _lastReadWasKeyInvalidated = false;
    _lastPlatformErrorCode = null;
    if (_useNativeAndroid) {
      try {
        final cleared = await _channel.invokeMethod<bool>('clearAllSecrets');
        if (cleared != true) {
          throw const VaultSecurityException(
            'Native hardware vault failed to confirm clearAllSecrets.',
            code: VaultExceptionCodes.ioError,
          );
        }
      } on MissingPluginException {
        throw const VaultSecurityException(
          'Native hardware vault channel unavailable during clearAllSecrets.',
          code: VaultExceptionCodes.vaultUnavailable,
        );
      } on PlatformException catch (e) {
        throw _mapPlatformException(
          e,
          contextLabel: 'Native hardware vault clearAllSecrets failed',
          fallbackCode: VaultExceptionCodes.ioError,
        );
      }
    }
  }

  static String? _sanitizeUidOrNull(String? userId) {
    final trimmed = (userId ?? '').trim();
    if (trimmed.isEmpty || trimmed == '.' || trimmed == '..') return null;
    final sanitized = trimmed.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    if (sanitized.isEmpty || sanitized == '.' || sanitized == '..') return null;
    return sanitized;
  }

  /// Returns true iff [key] is explicitly scoped to [userId] (or its sanitized
  /// segment), ensuring other users' secrets & global AEAD keys stay intact.
  @visibleForTesting
  static bool isKeyScopedToUser(String key, String userId) {
    final trimmed = userId.trim();
    final safeUid = _sanitizeUidOrNull(trimmed);
    if (safeUid == null ||
        key.trim().isEmpty ||
        key == _dartAeadMasterKeySlot) {
      return false;
    }
    final candidates = <String>{trimmed, safeUid};

    if (key.contains('__u_')) {
      final afterMarker = key.split('__u_').skip(1).join('__u_');
      return candidates.any(
        (uid) =>
            afterMarker == uid ||
            afterMarker.startsWith('${uid}__') ||
            afterMarker.startsWith('$uid:'),
      );
    }

    return candidates.any(
      (uid) =>
          key.startsWith('${uid}_') ||
          key.endsWith('_$uid') ||
          key.contains(':$uid:') ||
          key.startsWith('$uid:') ||
          key.endsWith(':$uid'),
    );
  }

  /// Account-scoped secret purge (H4 + VAULT-03): deletes ONLY secrets belonging
  /// to [userId] (never calling `clearAllSecrets` or touching another user's credentials).
  /// Returns `true` when all target user secrets/directories/export caches were
  /// verified removed, or `false` if native cleanup failed or [userId] is invalid.
  Future<bool> clearSecretsForUser(String userId) async {
    final cleanUid = userId.trim();
    if (_sanitizeUidOrNull(cleanUid) == null) return false;

    final keysToRemove = _memoryFallback.keys
        .where(
          (k) => k != _dartAeadMasterKeySlot && isKeyScopedToUser(k, cleanUid),
        )
        .toList();
    for (final key in keysToRemove) {
      _memoryFallback.remove(key);
    }

    if (_useNativeAndroid) {
      try {
        final cleared = await _channel.invokeMethod<bool>(
          'clearUserSecrets',
          <String, dynamic>{'userId': cleanUid},
        );
        return cleared ?? false;
      } on MissingPluginException {
        return false;
      } on PlatformException {
        return false;
      }
    }
    return true;
  }

  Future<String?> getVaultDirectoryPath() async {
    if (_useNativeAndroid) {
      try {
        return await _channel.invokeMethod<String>('getVaultDirectoryPath');
      } on MissingPluginException {
        return null;
      } on PlatformException {
        return null;
      }
    }
    return null;
  }

  /// Optional legacy `filesDir/secure_doc_vault` fallback path for reading
  /// attachments created before migration to `noBackupFilesDir`.
  Future<String?> getLegacyVaultDirectoryPath() async {
    if (_useNativeAndroid) {
      try {
        return await _channel.invokeMethod<String>(
          'getLegacyVaultDirectoryPath',
        );
      } on MissingPluginException {
        return null;
      } on PlatformException {
        return null;
      }
    }
    return null;
  }

  /// Encrypts [plainBytes] using Android Keystore AES-256-GCM (`LifeOsSecureVault`)
  /// on Android, or pure-Dart 256-bit CTR + HMAC-SHA256 AEAD in VM/non-Android
  /// environments. Envelope format: `"LOSV"(4B) + ver=1(1B) + ivLen=12(1B) + iv(12B) + payloadWithTag`.
  Future<Uint8List> encryptBytes({
    required Uint8List plainBytes,
    String aad = '',
  }) async {
    if (_useNativeAndroid) {
      try {
        final encrypted = await _channel.invokeMethod<Uint8List>(
          'encryptBytes',
          <String, dynamic>{'plainBytes': plainBytes, 'aad': aad},
        );
        if (encrypted == null || encrypted.isEmpty) {
          _lastPlatformErrorCode = VaultExceptionCodes.vaultUnavailable;
          throw const VaultSecurityException(
            'Native hardware vault returned empty ciphertext.',
            code: VaultExceptionCodes.vaultUnavailable,
          );
        }
        return encrypted;
      } on MissingPluginException {
        _lastPlatformErrorCode = VaultExceptionCodes.vaultUnavailable;
        throw const VaultSecurityException(
          'Native hardware vault channel unavailable during encryptBytes; refusing insecure RAM key fallback.',
          code: VaultExceptionCodes.vaultUnavailable,
        );
      } on PlatformException catch (e) {
        throw _mapPlatformException(
          e,
          contextLabel: 'Native hardware vault encryption failed',
          fallbackCode: VaultExceptionCodes.securityError,
        );
      }
    }
    return _encryptDartAead(plainBytes, aad: aad);
  }

  /// Decrypts and authenticates [cipherPack] bound to [aad]. Fails closed with
  /// [VaultSecurityException] (`is FormatException`, `implements AppException`)
  /// on any tag/AAD/header mismatch or Keystore key invalidation.
  Future<Uint8List> decryptBytes({
    required Uint8List cipherPack,
    String aad = '',
  }) async {
    if (_useNativeAndroid) {
      try {
        final decrypted = await _channel.invokeMethod<Uint8List>(
          'decryptBytes',
          <String, dynamic>{'cipherPack': cipherPack, 'aad': aad},
        );
        if (decrypted == null) {
          _lastPlatformErrorCode = VaultExceptionCodes.vaultUnavailable;
          throw const VaultSecurityException(
            'Native hardware vault returned null plaintext on decryption.',
            code: VaultExceptionCodes.vaultUnavailable,
          );
        }
        return decrypted;
      } on MissingPluginException {
        _lastPlatformErrorCode = VaultExceptionCodes.vaultUnavailable;
        throw const VaultSecurityException(
          'Native hardware vault channel unavailable during decryptBytes.',
          code: VaultExceptionCodes.vaultUnavailable,
        );
      } on PlatformException catch (e) {
        throw _mapPlatformException(
          e,
          contextLabel: 'Native hardware vault decryption rejected payload',
          fallbackCode: VaultExceptionCodes.securityError,
        );
      }
    }
    return _decryptDartAead(cipherPack, aad: aad);
  }

  Uint8List? _readExistingDartMasterKeyOrNull() {
    final existingB64 = _memoryFallback[_dartAeadMasterKeySlot];
    if (existingB64 == null || existingB64.isEmpty) return null;
    try {
      final decoded = base64Decode(existingB64);
      if (decoded.length == 32) {
        return decoded;
      }
    } catch (_) {}
    return null;
  }

  Uint8List _getOrCreateDartMasterKey() {
    final existing = _readExistingDartMasterKeyOrNull();
    if (existing != null) {
      return existing;
    }
    final key = Uint8List(32);
    for (var i = 0; i < key.length; i++) {
      key[i] = _secureRandom.nextInt(256);
    }
    _memoryFallback[_dartAeadMasterKeySlot] = base64Encode(key);
    return key;
  }

  ({List<int> encKey, List<int> macKey}) _deriveSubkeys(Uint8List masterKey) {
    final encKey = Hmac(
      sha256,
      masterKey,
    ).convert(utf8.encode('LOSV_ENC_CTR_V1')).bytes;
    final macKey = Hmac(
      sha256,
      masterKey,
    ).convert(utf8.encode('LOSV_AUTH_MAC_V1')).bytes;
    return (encKey: encKey, macKey: macKey);
  }

  Uint8List _xorCtrKeystream({
    required List<int> encKey,
    required Uint8List iv,
    required Uint8List input,
  }) {
    final output = Uint8List(input.length);
    final hmac = Hmac(sha256, encKey);
    final blockInput = Uint8List(iv.length + 4)..setRange(0, iv.length, iv);
    var offset = 0;
    var counter = 0;
    while (offset < input.length) {
      blockInput[iv.length] = (counter >> 24) & 0xFF;
      blockInput[iv.length + 1] = (counter >> 16) & 0xFF;
      blockInput[iv.length + 2] = (counter >> 8) & 0xFF;
      blockInput[iv.length + 3] = counter & 0xFF;
      final keystream = hmac.convert(blockInput).bytes;
      final chunkLen = min(32, input.length - offset);
      for (var i = 0; i < chunkLen; i++) {
        output[offset + i] = input[offset + i] ^ keystream[i];
      }
      offset += chunkLen;
      counter += 1;
    }
    return output;
  }

  List<int> _computeAuthTag({
    required List<int> macKey,
    required Uint8List headerAndIv,
    required Uint8List ciphertext,
    required String aad,
  }) {
    final aadBytes = utf8.encode(aad);
    final authBuffer = Uint8List(
      headerAndIv.length + 4 + aadBytes.length + ciphertext.length,
    );
    var cursor = 0;
    authBuffer.setRange(cursor, cursor + headerAndIv.length, headerAndIv);
    cursor += headerAndIv.length;
    authBuffer[cursor++] = (aadBytes.length >> 24) & 0xFF;
    authBuffer[cursor++] = (aadBytes.length >> 16) & 0xFF;
    authBuffer[cursor++] = (aadBytes.length >> 8) & 0xFF;
    authBuffer[cursor++] = aadBytes.length & 0xFF;
    if (aadBytes.isNotEmpty) {
      authBuffer.setRange(cursor, cursor + aadBytes.length, aadBytes);
      cursor += aadBytes.length;
    }
    if (ciphertext.isNotEmpty) {
      authBuffer.setRange(cursor, cursor + ciphertext.length, ciphertext);
    }
    return Hmac(sha256, macKey).convert(authBuffer).bytes;
  }

  Uint8List _encryptDartAead(Uint8List plainBytes, {String aad = ''}) {
    final masterKey = _getOrCreateDartMasterKey();
    final subkeys = _deriveSubkeys(masterKey);
    final iv = Uint8List(ivLengthBytes);
    for (var i = 0; i < iv.length; i++) {
      iv[i] = _secureRandom.nextInt(256);
    }

    const headerLen = 6;
    final headerAndIv = Uint8List(headerLen + ivLengthBytes)
      ..setRange(0, 4, magicHeaderBytes)
      ..[4] = packetVersion
      ..[5] = ivLengthBytes
      ..setRange(6, 6 + ivLengthBytes, iv);

    final ciphertext = _xorCtrKeystream(
      encKey: subkeys.encKey,
      iv: iv,
      input: plainBytes,
    );
    final tag = _computeAuthTag(
      macKey: subkeys.macKey,
      headerAndIv: headerAndIv,
      ciphertext: ciphertext,
      aad: aad,
    );

    final packet = Uint8List(
      headerAndIv.length + ciphertext.length + _dartTagLengthBytes,
    );
    packet.setRange(0, headerAndIv.length, headerAndIv);
    if (ciphertext.isNotEmpty) {
      packet.setRange(
        headerAndIv.length,
        headerAndIv.length + ciphertext.length,
        ciphertext,
      );
    }
    packet.setRange(headerAndIv.length + ciphertext.length, packet.length, tag);
    return packet;
  }

  Uint8List _decryptDartAead(Uint8List cipherPack, {String aad = ''}) {
    const minLen = 6 + ivLengthBytes + _dartTagLengthBytes;
    if (cipherPack.length < minLen) {
      throw VaultSecurityException(
        'Invalid vault packet length (${cipherPack.length} bytes).',
      );
    }
    for (var i = 0; i < magicHeaderBytes.length; i++) {
      if (cipherPack[i] != magicHeaderBytes[i]) {
        throw const VaultSecurityException(
          'Vault payload missing valid LOSV magic header.',
        );
      }
    }
    if (cipherPack[4] != packetVersion) {
      throw VaultSecurityException(
        'Unsupported vault packet version: ${cipherPack[4]}.',
      );
    }
    final ivLen = cipherPack[5];
    if (ivLen != ivLengthBytes ||
        cipherPack.length < 6 + ivLen + _dartTagLengthBytes) {
      throw VaultSecurityException('Invalid vault IV length: $ivLen.');
    }

    final headerAndIvLen = 6 + ivLen;
    final headerAndIv = Uint8List.sublistView(cipherPack, 0, headerAndIvLen);
    final iv = Uint8List.sublistView(cipherPack, 6, headerAndIvLen);
    final ctEnd = cipherPack.length - _dartTagLengthBytes;
    final ciphertext = Uint8List.sublistView(cipherPack, headerAndIvLen, ctEnd);
    final actualTag = Uint8List.sublistView(cipherPack, ctEnd);

    // Fail-closed: NEVER create a fresh master key during decryption!
    final masterKey = _readExistingDartMasterKeyOrNull();
    if (masterKey == null) {
      _lastReadWasKeyInvalidated = true;
      throw const VaultSecurityException(
        'Ephemeral vault key unavailable; cannot decrypt existing ciphertext.',
        code: VaultExceptionCodes.keyInvalidated,
        recoveryRequired: true,
      );
    }
    final subkeys = _deriveSubkeys(masterKey);
    final expectedTag = _computeAuthTag(
      macKey: subkeys.macKey,
      headerAndIv: headerAndIv,
      ciphertext: ciphertext,
      aad: aad,
    );

    var diff = 0;
    for (var i = 0; i < _dartTagLengthBytes; i++) {
      diff |= expectedTag[i] ^ actualTag[i];
    }
    if (diff != 0) {
      throw const VaultSecurityException(
        'AEAD authentication tag verification failed (tampered or wrong AAD/key).',
      );
    }

    return _xorCtrKeystream(encKey: subkeys.encKey, iv: iv, input: ciphertext);
  }
}
