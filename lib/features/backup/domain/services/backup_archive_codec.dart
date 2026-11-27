import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto_pkg;
import 'package:cryptography/cryptography.dart' as cryptography;
import 'package:cryptography/dart.dart' as cryptography_dart;

import '../../../../core/backup/lifeos_backup_restore_engine.dart';
import '../../../../core/utils/csv_sanitizer.dart';
import '../entities/backup_entities.dart';
import 'aes_gcm_256.dart';
import 'backup_isolate_runner.dart';

/// Pure-Dart versioned (`v4`) backup archive serializer, PBKDF2-HMAC-SHA256 +
/// audited `package:cryptography` AES-256-GCM authenticated encryptor, and
/// backward-compatible (`v1`/`v2`/`v3`/`v4`) validator.
class BackupArchiveCodec {
  static const int currentSchemaVersion = 4;
  static const int currentFormatVersion = 4;
  static const int minSupportedSchemaVersion = 1;

  static const String magicEnvelopeV4 = 'LIFEOS_BACKUP_V4';
  static const String magicEnvelopeV3 = 'LIFEOS_BACKUP_V3';
  static const String kdfLabel = 'PBKDF2-HMAC-SHA256';
  static const String cipherLabelV4 = 'AES-256-GCM';
  static const String cipherLabelV3 = 'STREAM-SHA256-ETM';
  static const String cipherLabel = cipherLabelV4;

  static const int defaultKdfIterations = 210000;
  static const int minV4DecodeIterations = 100000;
  static const int maxV4DecodeIterations = 1000000;
  static const int minV3DecodeIterations = 12000;
  static const int maxV3DecodeIterations = 2000000;
  static const int maxArchiveBytes = 25 * 1024 * 1024; // 25 MB

  static const String plaintextExportWarningVi =
      'CẢNH BÁO BẢO MẬT: Tệp sao lưu này KHÔNG được mã hóa — dữ liệu nhạy cảm lưu ở dạng văn bản thuần.';

  static const Set<String> _forbiddenExportKeysNormalized = <String>{
    'apitoken',
    'refreshtoken',
    'accesstoken',
    'sepayapitoken',
    'webhooksecret',
    'password',
    'passwd',
    'passwordhash',
    'credential',
    'credentials',
    'pin',
    'otp',
    'secretkey',
    'privatekey',
    'privatekeypem',
    'serverbankclaims',
    'sepaytoken',
    'sepayapikey',
    'bearertoken',
    'authtoken',
    'idtoken',
    'clientsecret',
    'apikey',
    'sessiontoken',
    'passphrase',
    'encryptionkey',
    'masterkey',
    'webhooksignature',
    'signingsecret',
    'bankclaimsignature',
  };

  static String _normalizeKey(String key) =>
      key.toLowerCase().replaceAll(RegExp(r'[_\-\s]'), '');

  static dynamic _sanitizeExportValue(dynamic value) {
    if (value is Map) {
      final out = <String, dynamic>{};
      for (final entry in value.entries) {
        final key = entry.key.toString();
        if (_forbiddenExportKeysNormalized.contains(_normalizeKey(key))) {
          continue;
        }
        out[key] = _sanitizeExportValue(entry.value);
      }
      return out;
    }
    if (value is List) {
      return value.map(_sanitizeExportValue).toList();
    }
    return value;
  }

  /// Strips secret/credential fields recursively and strips local vault file
  /// paths from `documents` while marking `localAttachmentOmitted: true`.
  static Map<String, dynamic> sanitizeExportRecord(
    String colKey,
    Map<String, dynamic> raw,
  ) {
    final sanitized = <String, dynamic>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      if (_forbiddenExportKeysNormalized.contains(_normalizeKey(key))) {
        continue;
      }
      sanitized[key] = _sanitizeExportValue(entry.value);
    }
    if (colKey == BackupCollectionCatalog.documents) {
      final hadLocalFile =
          (sanitized['localAttachmentPath']?.toString().trim().isNotEmpty ??
              false) ||
          (sanitized['localAttachmentStorageKey']
                  ?.toString()
                  .trim()
                  .isNotEmpty ??
              false);
      sanitized.remove('localAttachmentPath');
      if (hadLocalFile) {
        sanitized['localAttachmentOmitted'] = true;
      }
    }
    return sanitized;
  }

  /// Returns `true` only when the record belongs to [ownerId] (or has no
  /// explicit ownership marker) and is NOT private/shared data of a family or
  /// another member.
  static bool isRecordOwnedByExportOwner(
    String ownerId,
    String colKey,
    Map<String, dynamic> rec,
  ) {
    final cleanOwner = ownerId.trim();
    if (cleanOwner.isEmpty) return true;

    final familyId = rec['familyId']?.toString().trim() ?? '';
    if (familyId.isNotEmpty) return false;
    if (rec['isFamilyShared'] == true) return false;
    final scope = rec['scope']?.toString().trim().toLowerCase() ?? '';
    if (scope == 'family' || scope == 'shared_family') return false;
    final visibility = rec['visibility']?.toString().trim().toLowerCase() ?? '';
    if (visibility == 'family' || visibility == 'familyshared') return false;

    for (final field in const [
      'ownerId',
      'userId',
      'uploadedBy',
      'actorId',
      'memberId',
      'privateToUserId',
    ]) {
      final val = rec[field]?.toString().trim() ?? '';
      if (val.isNotEmpty && val != cleanOwner) {
        return false;
      }
    }

    if (colKey == BackupCollectionCatalog.tasks) {
      final createdBy = rec['createdBy']?.toString().trim() ?? '';
      final assigneeId = rec['assigneeId']?.toString().trim() ?? '';
      if (createdBy.isNotEmpty &&
          createdBy != cleanOwner &&
          assigneeId != cleanOwner) {
        return false;
      }
    }
    return true;
  }

  /// Filters out foreign-member/family records and strips secret fields across
  /// all collections while preserving exact collection key presence.
  static Map<String, List<Map<String, dynamic>>> sanitizeCollectionsForExport({
    required String ownerId,
    required Map<String, List<Map<String, dynamic>>> collections,
  }) {
    final out = <String, List<Map<String, dynamic>>>{};
    void addKey(String key, List<Map<String, dynamic>> rows) {
      out[key] = rows
          .where((rec) => isRecordOwnedByExportOwner(ownerId, key, rec))
          .map((rec) => sanitizeExportRecord(key, rec))
          .toList();
    }

    for (final key in BackupCollectionCatalog.allKeys) {
      final list = collections[key];
      if (list != null) {
        addKey(key, list);
      }
    }
    for (final entry in collections.entries) {
      if (!out.containsKey(entry.key)) {
        addKey(entry.key, entry.value);
      }
    }
    return out;
  }

  static dynamic _canonicalSortValue(dynamic value) {
    if (value is Map) {
      final sortedKeys = value.keys.map((k) => k.toString()).toList()..sort();
      return <String, dynamic>{
        for (final k in sortedKeys) k: _canonicalSortValue(value[k]),
      };
    }
    if (value is List) {
      return value.map(_canonicalSortValue).toList();
    }
    return value;
  }

  /// Cross-platform canonical SHA-256 checksum over the exported collections map.
  static String computeCollectionsChecksum(Map<String, dynamic> collections) {
    final canonical = _canonicalSortValue(collections);
    return crypto_pkg.sha256
        .convert(utf8.encode(jsonEncode(canonical)))
        .toString();
  }

  static const List<int> _hkdfEncInfo = <int>[
    108,
    105,
    102,
    101,
    111,
    115,
    45,
    98,
    97,
    99,
    107,
    117,
    112,
    45,
    118,
    51,
    45,
    101,
    110,
    99, // "lifeos-backup-v3-enc"
  ];
  static const List<int> _hkdfMacInfo = <int>[
    108,
    105,
    102,
    101,
    111,
    115,
    45,
    98,
    97,
    99,
    107,
    117,
    112,
    45,
    118,
    51,
    45,
    109,
    97,
    99, // "lifeos-backup-v3-mac"
  ];

  final int encryptIterations;
  final int minDecodeIterations;
  final int maxDecodeIterations;

  const BackupArchiveCodec()
    : encryptIterations = defaultKdfIterations,
      minDecodeIterations = minV4DecodeIterations,
      maxDecodeIterations = maxV4DecodeIterations;

  /// Test-only constructor allowing lower iteration counts inside fast unit/widget
  /// tests without ever permitting an archive file to weaken production bounds.
  const BackupArchiveCodec.forTesting({
    int kdfIterations = minV4DecodeIterations,
    int? minDecodeIterations,
    int maxDecodeIterations = maxV4DecodeIterations,
  }) : assert(kdfIterations >= 1),
       assert((minDecodeIterations ?? kdfIterations) >= 1),
       assert(maxDecodeIterations >= (minDecodeIterations ?? kdfIterations)),
       encryptIterations = kdfIterations,
       minDecodeIterations = minDecodeIterations ?? kdfIterations,
       maxDecodeIterations = maxDecodeIterations;

  static String buildV4Aad({
    required String format,
    required int formatVersion,
    required int schemaVersion,
    required String kdf,
    required int iterations,
    required String cipher,
  }) => '$format|$formatVersion|$schemaVersion|$kdf|$iterations|$cipher';

  static cryptography.Pbkdf2 _buildPbkdf2({
    required int iterations,
    required bool insideBackgroundIsolate,
  }) {
    final base = cryptography.Pbkdf2(
      macAlgorithm: cryptography.Hmac.sha256(),
      iterations: iterations,
      bits: 256,
    );
    if (insideBackgroundIsolate && base is cryptography_dart.DartPbkdf2) {
      return cryptography_dart.DartPbkdf2(
        macAlgorithm: cryptography.Hmac.sha256(),
        iterations: iterations,
        bits: 256,
        pauseFrequency: 0,
        pausePeriod: Duration.zero,
      );
    }
    return base;
  }

  Future<String> encodeArchiveAsync({
    required String ownerId,
    required Map<String, List<Map<String, dynamic>>> collections,
    String? passphrase,
    DateTime? exportedAtOverride,
    int? timezoneOffsetMinutesOverride,
    String? completenessOverride,
    String originScope = 'owner_personal',
    bool allowPlaintextExport = false,
  }) => createArchiveAsync(
    ownerId: ownerId,
    collections: collections,
    passphrase: passphrase,
    exportedAtOverride: exportedAtOverride,
    timezoneOffsetMinutesOverride: timezoneOffsetMinutesOverride,
    completenessOverride: completenessOverride,
    originScope: originScope,
    allowPlaintextExport: allowPlaintextExport,
  );

  String encodeArchive({
    required String ownerId,
    required Map<String, List<Map<String, dynamic>>> collections,
    String? passphrase,
    DateTime? exportedAtOverride,
    int? timezoneOffsetMinutesOverride,
    String? completenessOverride,
    String originScope = 'owner_personal',
    bool allowPlaintextExport = false,
  }) => createArchiveSync(
    ownerId: ownerId,
    collections: collections,
    passphrase: passphrase,
    exportedAtOverride: exportedAtOverride,
    timezoneOffsetMinutesOverride: timezoneOffsetMinutesOverride,
    completenessOverride: completenessOverride,
    originScope: originScope,
    allowPlaintextExport: allowPlaintextExport,
  );

  Future<BackupArchivePreview> decodeArchiveAsync(
    String rawArchiveText, {
    String? passphrase,
  }) => previewAndValidateAsync(rawArchiveText, passphrase: passphrase);

  BackupArchivePreview decodeArchive(
    String rawArchiveText, {
    String? passphrase,
  }) => previewAndValidateSync(rawArchiveText, passphrase: passphrase);

  Future<String> createArchiveAsync({
    required String ownerId,
    required Map<String, List<Map<String, dynamic>>> collections,
    String? passphrase,
    DateTime? exportedAtOverride,
    int? timezoneOffsetMinutesOverride,
    String? completenessOverride,
    String originScope = 'owner_personal',
    bool allowPlaintextExport = false,
  }) async {
    final cleanPass = (passphrase ?? '').trim();
    if (cleanPass.isEmpty) {
      return createArchiveSync(
        ownerId: ownerId,
        collections: collections,
        passphrase: cleanPass,
        exportedAtOverride: exportedAtOverride,
        timezoneOffsetMinutesOverride: timezoneOffsetMinutesOverride,
        completenessOverride: completenessOverride,
        originScope: originScope,
        allowPlaintextExport: allowPlaintextExport,
      );
    }
    final clonedCollections = <String, List<Map<String, dynamic>>>{
      for (final entry in collections.entries)
        entry.key: entry.value
            .map((m) => Map<String, dynamic>.from(m))
            .toList(),
    };
    final codec = this;
    return runBackupCryptoTask(
      () => codec._createEncryptedArchiveWithCryptography(
        ownerId: ownerId,
        collections: clonedCollections,
        passphrase: cleanPass,
        exportedAtOverride: exportedAtOverride,
        timezoneOffsetMinutesOverride: timezoneOffsetMinutesOverride,
        completenessOverride: completenessOverride,
        originScope: originScope,
      ),
    );
  }

  Future<BackupArchivePreview> previewAndValidateAsync(
    String rawArchiveText, {
    String? passphrase,
  }) async {
    _enforceMaxArchiveBytes(rawArchiveText);
    final dynamic rootDecoded = jsonDecode(rawArchiveText);
    if (rootDecoded is! Map) {
      throw const FormatException('Định dạng tệp sao lưu không hợp lệ.');
    }
    final isEncrypted = rootDecoded['encrypted'] == true;
    if (!isEncrypted) {
      return previewAndValidateSync(rawArchiveText, passphrase: passphrase);
    }
    final format = rootDecoded['format']?.toString() ?? '';
    final codec = this;
    if (format == magicEnvelopeV4) {
      return runBackupCryptoTask(
        () => codec._decodeV4ArchiveAsync(
          Map<String, dynamic>.from(rootDecoded),
          passphrase: passphrase,
          insideBackgroundIsolate: true,
        ),
      );
    }
    return runBackupCryptoTask(
      () =>
          codec.previewAndValidateSync(rawArchiveText, passphrase: passphrase),
    );
  }

  Future<String> _createEncryptedArchiveWithCryptography({
    required String ownerId,
    required Map<String, List<Map<String, dynamic>>> collections,
    required String passphrase,
    DateTime? exportedAtOverride,
    int? timezoneOffsetMinutesOverride,
    String? completenessOverride,
    String originScope = 'owner_personal',
  }) async {
    final canonicalData = _buildCanonicalPayloadData(
      ownerId: ownerId,
      collections: collections,
      exportedAtOverride: exportedAtOverride,
      timezoneOffsetMinutesOverride: timezoneOffsetMinutesOverride,
      completenessOverride: completenessOverride,
      originScope: originScope,
      encrypted: true,
    );
    final payloadJson = jsonEncode(canonicalData);
    final payloadBytes = Uint8List.fromList(utf8.encode(payloadJson));
    if (payloadBytes.length > maxArchiveBytes) {
      throw const FormatException(
        'Dữ liệu sao lưu vượt quá giới hạn tối đa 25 MB.',
      );
    }
    final sha256Hex = crypto_pkg.sha256.convert(payloadBytes).toString();

    final rng = math.Random.secure();
    final salt = Uint8List.fromList(
      List<int>.generate(16, (_) => rng.nextInt(256)),
    );
    final aesGcm = cryptography.AesGcm.with256bits();
    final nonce = Uint8List.fromList(aesGcm.newNonce());
    final aad = buildV4Aad(
      format: magicEnvelopeV4,
      formatVersion: currentFormatVersion,
      schemaVersion: currentSchemaVersion,
      kdf: kdfLabel,
      iterations: encryptIterations,
      cipher: cipherLabelV4,
    );

    final pbkdf2 = _buildPbkdf2(
      iterations: encryptIterations,
      insideBackgroundIsolate: true,
    );
    final derivedKey = await pbkdf2.deriveKey(
      secretKey: cryptography.SecretKeyData(utf8.encode(passphrase)),
      nonce: salt,
    );
    final secretBox = await aesGcm.encrypt(
      payloadBytes,
      secretKey: derivedKey,
      nonce: nonce,
      aad: utf8.encode(aad),
    );

    final encodedEncrypted = const JsonEncoder.withIndent('  ')
        .convert(<String, dynamic>{
          'format': magicEnvelopeV4,
          'formatVersion': currentFormatVersion,
          'schemaVersion': currentSchemaVersion,
          'encrypted': true,
          'kdf': kdfLabel,
          'iterations': encryptIterations,
          'cipher': cipherLabelV4,
          'aad': aad,
          'saltB64': base64Encode(salt),
          'nonceB64': base64Encode(secretBox.nonce),
          'tagB64': base64Encode(secretBox.mac.bytes),
          'ciphertextB64': base64Encode(secretBox.cipherText),
          'plaintextSha256': sha256Hex,
        });
    _enforceMaxArchiveBytes(encodedEncrypted);
    return encodedEncrypted;
  }

  Map<String, dynamic> _buildCanonicalPayloadData({
    required String ownerId,
    required Map<String, List<Map<String, dynamic>>> collections,
    DateTime? exportedAtOverride,
    int? timezoneOffsetMinutesOverride,
    String? completenessOverride,
    String originScope = 'owner_personal',
    bool encrypted = true,
  }) {
    final refTime = exportedAtOverride ?? DateTime.now();
    final exportedAt = refTime.toUtc();
    final tzOffsetMinutes =
        timezoneOffsetMinutesOverride ?? refTime.timeZoneOffset.inMinutes;

    // Preserve ONLY collections explicitly present in `collections` so partial
    // backups never masquerade as full wipes of omitted collections, while
    // stripping secret/credential fields and excluding foreign/family records.
    final sanitizedCols = sanitizeCollectionsForExport(
      ownerId: ownerId,
      collections: collections,
    );
    final canonicalCollections = <String, dynamic>{
      for (final entry in sanitizedCols.entries) entry.key: entry.value,
    };
    final collectionCounts = <String, int>{
      for (final entry in sanitizedCols.entries) entry.key: entry.value.length,
    };

    final isFullOwnerBackup = completenessOverride == 'full'
        ? true
        : (completenessOverride == 'partial'
              ? false
              : BackupCollectionCatalog.allKeys.every(
                  canonicalCollections.containsKey,
                ));
    final completeness = isFullOwnerBackup ? 'full' : 'partial';
    final collectionsChecksum = computeCollectionsChecksum(
      canonicalCollections,
    );
    final manifest = BackupManifest(
      schemaVersion: currentSchemaVersion,
      ownerId: ownerId,
      createdAtUtc: exportedAt,
      timezoneOffsetMinutes: tzOffsetMinutes,
      collectionCounts: collectionCounts,
      checksum: collectionsChecksum,
      currencyCode: 'VND',
      attachmentsIncluded: false,
      completeness: completeness,
      originScope: originScope,
      encrypted: encrypted,
    );

    return <String, dynamic>{
      'schemaVersion': currentSchemaVersion,
      'ownerId': ownerId,
      'createdAtUtc': exportedAt.toIso8601String(),
      'exportedAtUtc': exportedAt.toIso8601String(),
      'timezoneOffsetMinutes': tzOffsetMinutes,
      'currencyCode': 'VND',
      'attachmentsIncluded': false,
      'completeness': completeness,
      'originScope': originScope,
      'archiveKind': isFullOwnerBackup ? 'full_owner_backup' : 'partial_backup',
      'collectionCounts': collectionCounts,
      'checksum': collectionsChecksum,
      'manifest': manifest.toJson(),
      'limitations': BackupCollectionCatalog.defaultLimitationsVi,
      'collections': canonicalCollections,
    };
  }

  String createArchiveSync({
    required String ownerId,
    required Map<String, List<Map<String, dynamic>>> collections,
    String? passphrase,
    DateTime? exportedAtOverride,
    int? timezoneOffsetMinutesOverride,
    String? completenessOverride,
    String originScope = 'owner_personal',
    bool allowPlaintextExport = false,
  }) {
    final cleanPass = (passphrase ?? '').trim();
    if (cleanPass.isEmpty && !allowPlaintextExport) {
      throw const FormatException(
        'Xuất sao lưu bắt buộc phải nhập mật khẩu mã hóa AES-256-GCM (hoặc bật allowPlaintextExport cho bản kiểm tra).',
      );
    }

    final canonicalData = _buildCanonicalPayloadData(
      ownerId: ownerId,
      collections: collections,
      exportedAtOverride: exportedAtOverride,
      timezoneOffsetMinutesOverride: timezoneOffsetMinutesOverride,
      completenessOverride: completenessOverride,
      originScope: originScope,
      encrypted: cleanPass.isNotEmpty,
    );
    final payloadJson = jsonEncode(canonicalData);
    final payloadBytes = utf8.encode(payloadJson);
    if (payloadBytes.length > maxArchiveBytes) {
      throw const FormatException(
        'Dữ liệu sao lưu vượt quá giới hạn tối đa 25 MB.',
      );
    }
    final sha256Hex = crypto_pkg.sha256.convert(payloadBytes).toString();

    if (cleanPass.isEmpty) {
      final encodedPlain = const JsonEncoder.withIndent('  ')
          .convert(<String, dynamic>{
            'format': magicEnvelopeV4,
            'formatVersion': currentFormatVersion,
            'schemaVersion': currentSchemaVersion,
            'encrypted': false,
            'plaintextWarning': plaintextExportWarningVi,
            'sha256': sha256Hex,
            'payload': canonicalData,
          });
      _enforceMaxArchiveBytes(encodedPlain);
      return encodedPlain;
    }

    final encryptedPack = _encryptV4AesGcmPayloadSync(
      plainBytes: Uint8List.fromList(payloadBytes),
      passphrase: cleanPass,
      iterations: encryptIterations,
    );
    final encodedEncrypted = const JsonEncoder.withIndent('  ')
        .convert(<String, dynamic>{
          'format': magicEnvelopeV4,
          'formatVersion': currentFormatVersion,
          'schemaVersion': currentSchemaVersion,
          'encrypted': true,
          'kdf': kdfLabel,
          'iterations': encryptIterations,
          'cipher': cipherLabelV4,
          'aad': encryptedPack.aad,
          'saltB64': base64Encode(encryptedPack.salt),
          'nonceB64': base64Encode(encryptedPack.nonce),
          'tagB64': base64Encode(encryptedPack.tag),
          'ciphertextB64': base64Encode(encryptedPack.ciphertext),
          'plaintextSha256': sha256Hex,
        });
    _enforceMaxArchiveBytes(encodedEncrypted);
    return encodedEncrypted;
  }

  BackupArchivePreview previewAndValidateSync(
    String rawArchiveText, {
    String? passphrase,
  }) {
    _enforceMaxArchiveBytes(rawArchiveText);
    final dynamic rootDecoded = jsonDecode(rawArchiveText);
    if (rootDecoded is! Map) {
      throw const FormatException('Định dạng tệp sao lưu không hợp lệ.');
    }
    final root = Map<String, dynamic>.from(rootDecoded);
    final format = root['format']?.toString() ?? '';

    if (format == magicEnvelopeV4) {
      return _decodeV4ArchiveSync(root, passphrase: passphrase);
    }

    if (format == magicEnvelopeV3) {
      return _decodeV3Archive(root, passphrase: passphrase);
    }

    // Read-only backward compatibility with v2 (`LIFEOS_BACKUP_V2`, PBKDF2-HMAC-SHA256-4096)
    // and v1 (`PersonalDataExport`).
    final legacy = LifeOsBackupRestoreEngine.previewAndValidateArchive(
      rawArchiveText,
      passphrase: passphrase,
    );
    final normalizedCols = <String, List<Map<String, dynamic>>>{
      for (final key in BackupCollectionCatalog.allKeys)
        key: List<Map<String, dynamic>>.from(
          legacy.collections[key] ?? const <Map<String, dynamic>>[],
        ),
    };

    final legacyPresentKeys = <String>{};
    if (format == LifeOsBackupRestoreEngine.magicEnvelope) {
      if (root['encrypted'] == true) {
        // v2 archives export coreKeys.
        legacyPresentKeys.addAll(BackupCollectionCatalog.coreKeys);
      } else if (root['payload'] is Map &&
          (root['payload'] as Map)['collections'] is Map) {
        final cols = (root['payload'] as Map)['collections'] as Map;
        legacyPresentKeys.addAll(cols.keys.map((k) => k.toString()));
      } else {
        legacyPresentKeys.addAll(BackupCollectionCatalog.coreKeys);
      }
    } else {
      if (root['collections'] is Map) {
        legacyPresentKeys.addAll(
          (root['collections'] as Map).keys.map((k) => k.toString()),
        );
      } else {
        for (final key in BackupCollectionCatalog.allKeys) {
          if (root.containsKey(key)) {
            legacyPresentKeys.add(key);
          }
        }
        if (root.containsKey('privateEvents')) {
          legacyPresentKeys.add(BackupCollectionCatalog.events);
        }
        if (root.containsKey('bankAccounts')) {
          legacyPresentKeys.add(BackupCollectionCatalog.bankAccounts);
        }
      }
    }

    if (root['encrypted'] != true &&
        format != LifeOsBackupRestoreEngine.magicEnvelope) {
      if ((normalizedCols[BackupCollectionCatalog.events] ?? const [])
              .isEmpty &&
          root['privateEvents'] is List) {
        normalizedCols[BackupCollectionCatalog.events] =
            (root['privateEvents'] as List)
                .whereType<Map<dynamic, dynamic>>()
                .map((m) => Map<String, dynamic>.from(m))
                .toList();
      }
      if ((normalizedCols[BackupCollectionCatalog.bankAccounts] ?? const [])
              .isEmpty &&
          root['bankAccounts'] is List) {
        normalizedCols[BackupCollectionCatalog.bankAccounts] =
            (root['bankAccounts'] as List)
                .whereType<Map<dynamic, dynamic>>()
                .map((m) => Map<String, dynamic>.from(m))
                .toList();
      }
    }

    final legacyPayloadSha = crypto_pkg.sha256
        .convert(utf8.encode(jsonEncode(normalizedCols)))
        .toString();

    final legacyCounts = <String, int>{
      for (final key in legacyPresentKeys)
        key: (normalizedCols[key] ?? const []).length,
    };
    final legacyManifest = BackupManifest(
      schemaVersion: legacy.summary.schemaVersion,
      ownerId: legacy.summary.ownerId,
      createdAtUtc: legacy.summary.exportedAt.toUtc(),
      timezoneOffsetMinutes: 0,
      collectionCounts: legacyCounts,
      checksum: legacyPayloadSha,
      currencyCode: 'VND',
      attachmentsIncluded: false,
      completeness:
          BackupCollectionCatalog.allKeys.every(legacyPresentKeys.contains)
          ? 'full'
          : 'partial',
      originScope: 'owner_personal',
      encrypted: legacy.summary.wasEncrypted,
    );

    final warnings = <String>[
      'Định dạng sao lưu cũ (v${legacy.summary.schemaVersion}) — chỉ hỗ trợ đọc để khôi phục; hãy xuất lại bản sao lưu v$currentFormatVersion (AES-256-GCM).',
      if (!legacy.summary.wasEncrypted) plaintextExportWarningVi,
      if (legacy.summary.schemaVersion < currentSchemaVersion)
        'Đã tự động nâng cấp cấu trúc dữ liệu từ v${legacy.summary.schemaVersion} lên v$currentSchemaVersion.',
    ];

    return BackupArchivePreview(
      schemaVersion: legacy.summary.schemaVersion,
      ownerId: legacy.summary.ownerId,
      exportedAt: legacy.summary.exportedAt,
      checksumVerified: legacy.summary.checksumVerified,
      wasEncrypted: legacy.summary.wasEncrypted,
      isLegacyFormat: true,
      archiveSha256: legacyPayloadSha,
      collections: normalizedCols,
      presentCollectionKeys: legacyPresentKeys,
      warnings: warnings,
      manifest: legacyManifest,
    );
  }

  static String createArchive({
    required String ownerId,
    required Map<String, List<Map<String, dynamic>>> collections,
    String? passphrase,
    DateTime? exportedAtOverride,
    int? timezoneOffsetMinutesOverride,
    String? completenessOverride,
    String originScope = 'owner_personal',
    bool allowPlaintextExport = false,
  }) => const BackupArchiveCodec().createArchiveSync(
    ownerId: ownerId,
    collections: collections,
    passphrase: passphrase,
    exportedAtOverride: exportedAtOverride,
    timezoneOffsetMinutesOverride: timezoneOffsetMinutesOverride,
    completenessOverride: completenessOverride,
    originScope: originScope,
    allowPlaintextExport: allowPlaintextExport,
  );

  static BackupArchivePreview previewAndValidateArchive(
    String rawArchiveText, {
    String? passphrase,
  }) => const BackupArchiveCodec().previewAndValidateSync(
    rawArchiveText,
    passphrase: passphrase,
  );

  static void _enforceMaxArchiveBytes(String rawArchiveText) {
    if (rawArchiveText.length > maxArchiveBytes ||
        utf8.encode(rawArchiveText).length > maxArchiveBytes) {
      throw const FormatException(
        'Kích thước tệp sao lưu vượt quá giới hạn tối đa 25 MB.',
      );
    }
  }

  ({
    int headerSchemaVer,
    String cleanPass,
    int iterations,
    String expectedAad,
    Uint8List salt,
    Uint8List nonce,
    Uint8List tag,
    Uint8List ciphertext,
    String expectedSha,
  })
  _parseAndValidateV4EncryptedHeader(
    Map<String, dynamic> root, {
    required int headerSchemaVer,
    String? passphrase,
  }) {
    final cleanPass = (passphrase ?? '').trim();
    if (cleanPass.isEmpty) {
      throw const FormatException(
        'Bản sao lưu được mã hóa — vui lòng nhập mật khẩu giải mã.',
      );
    }
    final kdf = (root['kdf'] ?? '').toString();
    if (kdf != kdfLabel) {
      throw FormatException(
        'Thuật toán KDF không được hỗ trợ cho bản sao lưu v4: $kdf.',
      );
    }
    final cipher = (root['cipher'] ?? '').toString();
    if (cipher != cipherLabelV4) {
      throw FormatException(
        'Thuật toán mã hóa không được hỗ trợ cho bản sao lưu v4: $cipher.',
      );
    }
    final rawIter = root['iterations'];
    if (rawIter is! num || !rawIter.isFinite || rawIter != rawIter.toInt()) {
      throw const FormatException(
        'Thiếu hoặc sai số vòng lặp KDF trong tệp sao lưu v4.',
      );
    }
    final iterations = rawIter.toInt();
    if (iterations < minDecodeIterations || iterations > maxDecodeIterations) {
      throw FormatException(
        'Số vòng lặp KDF ($iterations) nằm ngoài ngưỡng an toàn ($minDecodeIterations..$maxDecodeIterations).',
      );
    }

    final expectedAad = buildV4Aad(
      format: magicEnvelopeV4,
      formatVersion: currentFormatVersion,
      schemaVersion: headerSchemaVer,
      kdf: kdf,
      iterations: iterations,
      cipher: cipher,
    );
    if (root.containsKey('aad') && root['aad']?.toString() != expectedAad) {
      throw const FormatException(
        'Thông tin AAD trên tiêu đề tệp sao lưu không khớp — từ chối giải mã.',
      );
    }

    late final Uint8List salt;
    late final Uint8List nonce;
    late final Uint8List tag;
    late final Uint8List ciphertext;
    try {
      salt = base64Decode((root['saltB64'] ?? '').toString());
      nonce = base64Decode((root['nonceB64'] ?? '').toString());
      tag = base64Decode((root['tagB64'] ?? '').toString());
      ciphertext = base64Decode((root['ciphertextB64'] ?? '').toString());
    } on FormatException {
      throw const FormatException(
        'Cấu trúc mã hóa Base64 không hợp lệ hoặc tệp bị hỏng.',
      );
    }
    if (salt.length != 16 ||
        nonce.length != Aes256Gcm.recommendedNonceLengthBytes ||
        tag.length != Aes256Gcm.tagLengthBytes) {
      throw const FormatException(
        'Tham số mã hóa AES-256-GCM không hợp lệ hoặc tệp bị cắt xén.',
      );
    }
    if (ciphertext.length > maxArchiveBytes) {
      throw const FormatException(
        'Kích thước dữ liệu giải mã vượt quá giới hạn 25 MB.',
      );
    }
    final expectedSha = (root['plaintextSha256'] ?? '').toString();
    return (
      headerSchemaVer: headerSchemaVer,
      cleanPass: cleanPass,
      iterations: iterations,
      expectedAad: expectedAad,
      salt: salt,
      nonce: nonce,
      tag: tag,
      ciphertext: ciphertext,
      expectedSha: expectedSha,
    );
  }

  int _validateV4HeaderVersions(Map<String, dynamic> root) {
    final rawFormatVer = root['formatVersion'];
    if (rawFormatVer is! num ||
        !rawFormatVer.isFinite ||
        rawFormatVer.toInt() != currentFormatVersion) {
      throw FormatException(
        'Phiên bản định dạng v4 không hợp lệ: $rawFormatVer.',
      );
    }
    final rawHeaderSchemaVer = root['schemaVersion'];
    if (rawHeaderSchemaVer is! num ||
        !rawHeaderSchemaVer.isFinite ||
        rawHeaderSchemaVer.toInt() != currentSchemaVersion) {
      throw FormatException(
        'Phiên bản schema header v4 không hợp lệ: $rawHeaderSchemaVer.',
      );
    }
    return rawHeaderSchemaVer.toInt();
  }

  Future<BackupArchivePreview> _decodeV4ArchiveAsync(
    Map<String, dynamic> root, {
    String? passphrase,
    bool insideBackgroundIsolate = false,
  }) async {
    final headerSchemaVer = _validateV4HeaderVersions(root);
    if (root['encrypted'] != true) {
      return _decodeV4ArchiveSync(root, passphrase: passphrase);
    }

    final hdr = _parseAndValidateV4EncryptedHeader(
      root,
      headerSchemaVer: headerSchemaVer,
      passphrase: passphrase,
    );

    final pbkdf2 = _buildPbkdf2(
      iterations: hdr.iterations,
      insideBackgroundIsolate: insideBackgroundIsolate,
    );
    final derivedKey = await pbkdf2.deriveKey(
      secretKey: cryptography.SecretKeyData(utf8.encode(hdr.cleanPass)),
      nonce: hdr.salt,
    );

    final aesGcm = cryptography.AesGcm.with256bits();
    late final List<int> plainBytes;
    try {
      plainBytes = await aesGcm.decrypt(
        cryptography.SecretBox(
          hdr.ciphertext,
          nonce: hdr.nonce,
          mac: cryptography.Mac(hdr.tag),
        ),
        secretKey: derivedKey,
        aad: utf8.encode(hdr.expectedAad),
      );
    } on cryptography.SecretBoxAuthenticationError {
      throw const FormatException(
        'Xác thực AEAD AES-256-GCM thất bại (sai mật khẩu hoặc tệp bị chỉnh sửa).',
      );
    }

    final actualSha = crypto_pkg.sha256.convert(plainBytes).toString();
    if (hdr.expectedSha.isEmpty || hdr.expectedSha != actualSha) {
      throw const FormatException(
        'Checksum SHA-256 sau giải mã không khớp — tệp bị hỏng.',
      );
    }
    final decoded = jsonDecode(utf8.decode(plainBytes));
    if (decoded is! Map) {
      throw const FormatException('Dữ liệu sao lưu sau giải mã không hợp lệ.');
    }
    final payloadMap = Map<String, dynamic>.from(decoded);
    if ((payloadMap['schemaVersion'] as num?)?.toInt() != headerSchemaVer) {
      throw const FormatException(
        'Phiên bản schema bên trong payload không khớp tiêu đề tệp sao lưu.',
      );
    }

    return _buildPreviewFromPayload(
      payloadMap: payloadMap,
      sha256Hex: actualSha,
      isEncrypted: true,
      isLegacyFormat: false,
    );
  }

  BackupArchivePreview _decodeV4ArchiveSync(
    Map<String, dynamic> root, {
    String? passphrase,
  }) {
    final headerSchemaVer = _validateV4HeaderVersions(root);
    final isEncrypted = root['encrypted'] == true;
    late final Map<String, dynamic> payloadMap;
    late final String sha256Hex;
    final warnings = <String>[];

    if (isEncrypted) {
      final hdr = _parseAndValidateV4EncryptedHeader(
        root,
        headerSchemaVer: headerSchemaVer,
        passphrase: passphrase,
      );
      final key = pbkdf2HmacSha256(
        passwordBytes: utf8.encode(hdr.cleanPass),
        salt: hdr.salt,
        iterations: hdr.iterations,
        dkLen: Aes256Gcm.keyLengthBytes,
      );
      final plainBytes = Aes256Gcm.decrypt(
        key: key,
        nonce: hdr.nonce,
        ciphertext: hdr.ciphertext,
        tag: hdr.tag,
        aad: Uint8List.fromList(utf8.encode(hdr.expectedAad)),
      );

      final actualSha = crypto_pkg.sha256.convert(plainBytes).toString();
      if (hdr.expectedSha.isEmpty || hdr.expectedSha != actualSha) {
        throw const FormatException(
          'Checksum SHA-256 sau giải mã không khớp — tệp bị hỏng.',
        );
      }
      sha256Hex = actualSha;
      final decoded = jsonDecode(utf8.decode(plainBytes));
      if (decoded is! Map) {
        throw const FormatException(
          'Dữ liệu sao lưu sau giải mã không hợp lệ.',
        );
      }
      payloadMap = Map<String, dynamic>.from(decoded);
      if ((payloadMap['schemaVersion'] as num?)?.toInt() != headerSchemaVer) {
        throw const FormatException(
          'Phiên bản schema bên trong payload không khớp tiêu đề tệp sao lưu.',
        );
      }
    } else {
      final rawPayload = root['payload'];
      if (rawPayload is! Map) {
        throw const FormatException('Thiếu payload trong tệp sao lưu v4.');
      }
      final mapPayload = Map<String, dynamic>.from(rawPayload);
      final expectedSha = (root['sha256'] ?? '').toString();
      final actualSha = crypto_pkg.sha256
          .convert(utf8.encode(jsonEncode(mapPayload)))
          .toString();
      if (expectedSha.isEmpty || expectedSha != actualSha) {
        throw const FormatException(
          'Mã kiểm tra toàn vẹn SHA-256 không khớp — từ chối nhập dữ liệu bị sửa đổi.',
        );
      }
      sha256Hex = actualSha;
      payloadMap = mapPayload;
      warnings.add(plaintextExportWarningVi);
    }

    return _buildPreviewFromPayload(
      payloadMap: payloadMap,
      sha256Hex: sha256Hex,
      isEncrypted: isEncrypted,
      isLegacyFormat: false,
      extraWarnings: warnings,
    );
  }

  BackupArchivePreview _decodeV3Archive(
    Map<String, dynamic> root, {
    String? passphrase,
  }) {
    final isEncrypted = root['encrypted'] == true;
    late final Map<String, dynamic> payloadMap;
    late final String sha256Hex;
    final minV3Iter = math.min(minDecodeIterations, minV3DecodeIterations);

    if (isEncrypted) {
      final cleanPass = (passphrase ?? '').trim();
      if (cleanPass.isEmpty) {
        throw const FormatException(
          'Bản sao lưu được mã hóa — vui lòng nhập mật khẩu giải mã.',
        );
      }
      final kdf = (root['kdf'] ?? '').toString();
      if (kdf != kdfLabel) {
        throw FormatException(
          'Thuật toán KDF không được hỗ trợ cho bản sao lưu v3: $kdf.',
        );
      }
      final cipher = (root['cipher'] ?? '').toString();
      if (cipher != cipherLabelV3) {
        throw FormatException(
          'Thuật toán mã hóa không được hỗ trợ cho bản sao lưu v3: $cipher.',
        );
      }
      final rawIter = root['iterations'];
      if (rawIter is! num || !rawIter.isFinite || rawIter != rawIter.toInt()) {
        throw const FormatException(
          'Thiếu hoặc sai số vòng lặp KDF trong tệp sao lưu v3.',
        );
      }
      final iterations = rawIter.toInt();
      if (iterations < minV3Iter || iterations > maxV3DecodeIterations) {
        throw FormatException(
          'Số vòng lặp KDF ($iterations) không đạt ngưỡng an toàn tối thiểu ($minV3Iter).',
        );
      }

      late final Uint8List salt;
      late final Uint8List nonce;
      late final Uint8List mac;
      late final Uint8List ciphertext;
      try {
        salt = base64Decode((root['saltB64'] ?? '').toString());
        nonce = base64Decode((root['nonceB64'] ?? '').toString());
        mac = base64Decode((root['macB64'] ?? '').toString());
        ciphertext = base64Decode((root['ciphertextB64'] ?? '').toString());
      } on FormatException {
        throw const FormatException(
          'Cấu trúc mã hóa Base64 không hợp lệ hoặc tệp bị hỏng.',
        );
      }
      if (salt.isEmpty || nonce.isEmpty || mac.length != 32) {
        throw const FormatException(
          'Tham số mã hóa không hợp lệ hoặc tệp bị cắt xén.',
        );
      }

      final plainBytes = _decryptLegacyV3PortablePayload(
        ciphertext: ciphertext,
        salt: salt,
        nonce: nonce,
        expectedMac: mac,
        passphrase: cleanPass,
        iterations: iterations,
      );
      final expectedSha = (root['plaintextSha256'] ?? '').toString();
      final actualSha = crypto_pkg.sha256.convert(plainBytes).toString();
      if (expectedSha.isEmpty || expectedSha != actualSha) {
        throw const FormatException(
          'Checksum SHA-256 sau giải mã không khớp — tệp bị hỏng.',
        );
      }
      sha256Hex = actualSha;
      final decoded = jsonDecode(utf8.decode(plainBytes));
      if (decoded is! Map) {
        throw const FormatException(
          'Dữ liệu sao lưu sau giải mã không hợp lệ.',
        );
      }
      payloadMap = Map<String, dynamic>.from(decoded);
    } else {
      final rawPayload = root['payload'];
      if (rawPayload is! Map) {
        throw const FormatException('Thiếu payload trong tệp sao lưu v3.');
      }
      final mapPayload = Map<String, dynamic>.from(rawPayload);
      final expectedSha = (root['sha256'] ?? '').toString();
      final actualSha = crypto_pkg.sha256
          .convert(utf8.encode(jsonEncode(mapPayload)))
          .toString();
      if (expectedSha.isEmpty || expectedSha != actualSha) {
        throw const FormatException(
          'Mã kiểm tra toàn vẹn SHA-256 không khớp — từ chối nhập dữ liệu bị sửa đổi.',
        );
      }
      sha256Hex = actualSha;
      payloadMap = mapPayload;
    }

    return _buildPreviewFromPayload(
      payloadMap: payloadMap,
      sha256Hex: sha256Hex,
      isEncrypted: isEncrypted,
      isLegacyFormat: true,
      extraWarnings: <String>[
        'Định dạng sao lưu cũ (v3) — chỉ hỗ trợ đọc để khôi phục; hãy xuất lại bản sao lưu v$currentFormatVersion (AES-256-GCM).',
        if (!isEncrypted) plaintextExportWarningVi,
      ],
    );
  }

  BackupArchivePreview _buildPreviewFromPayload({
    required Map<String, dynamic> payloadMap,
    required String sha256Hex,
    required bool isEncrypted,
    required bool isLegacyFormat,
    List<String> extraWarnings = const <String>[],
  }) {
    final schemaVer =
        (payloadMap['schemaVersion'] as num?)?.toInt() ?? currentSchemaVersion;
    if (schemaVer < minSupportedSchemaVersion ||
        schemaVer > currentSchemaVersion) {
      throw FormatException(
        'Phiên bản cấu trúc sao lưu v$schemaVer không tương thích (hỗ trợ v$minSupportedSchemaVersion..v$currentSchemaVersion).',
      );
    }

    final rawCols = payloadMap['collections'] is Map
        ? Map<String, dynamic>.from(payloadMap['collections'] as Map)
        : const <String, dynamic>{};

    final computedCollectionsChecksum = computeCollectionsChecksum(rawCols);
    final rawManifest = payloadMap['manifest'] is Map
        ? Map<String, dynamic>.from(payloadMap['manifest'] as Map)
        : null;
    final expectedColChecksum =
        (payloadMap['checksum'] ?? rawManifest?['checksum'] ?? '')
            .toString()
            .trim();
    if (schemaVer >= 4 &&
        expectedColChecksum.isNotEmpty &&
        expectedColChecksum != computedCollectionsChecksum) {
      throw const FormatException(
        'Checksum dữ liệu trong manifest không khớp — từ chối nhập tệp bị sửa đổi.',
      );
    }

    final presentKeys = <String>{
      for (final key in rawCols.keys) key.toString(),
    };
    final collections = <String, List<Map<String, dynamic>>>{};
    for (final key in BackupCollectionCatalog.allKeys) {
      collections[key] = _readMapList(rawCols[key]);
    }
    for (final entry in rawCols.entries) {
      if (!collections.containsKey(entry.key)) {
        collections[entry.key] = _readMapList(entry.value);
      }
    }

    final limitations = payloadMap['limitations'] is List
        ? (payloadMap['limitations'] as List)
              .map((e) => e.toString())
              .where((s) => s.trim().isNotEmpty)
              .toList()
        : BackupCollectionCatalog.defaultLimitationsVi;

    final exportedAt =
        DateTime.tryParse(
          (payloadMap['createdAtUtc'] ?? payloadMap['exportedAtUtc'] ?? '')
              .toString(),
        ) ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

    final tzOffsetMinutes =
        (payloadMap['timezoneOffsetMinutes'] as num?)?.toInt() ??
        (rawManifest?['timezoneOffsetMinutes'] as num?)?.toInt() ??
        0;
    final rawCompleteness =
        (payloadMap['completeness'] ?? rawManifest?['completeness'] ?? '')
            .toString()
            .trim();
    final completeness =
        rawCompleteness == 'full' || rawCompleteness == 'partial'
        ? rawCompleteness
        : (BackupCollectionCatalog.allKeys.every(presentKeys.contains)
              ? 'full'
              : 'partial');
    final countsMap = <String, int>{
      for (final key in presentKeys) key: (collections[key] ?? const []).length,
    };
    final claimedAttachmentsIncluded =
        payloadMap['attachmentsIncluded'] == true ||
        rawManifest?['attachmentsIncluded'] == true;

    final manifest = BackupManifest(
      schemaVersion: schemaVer,
      ownerId: (payloadMap['ownerId'] ?? '').toString(),
      createdAtUtc: exportedAt.toUtc(),
      timezoneOffsetMinutes: tzOffsetMinutes,
      collectionCounts: countsMap,
      checksum: expectedColChecksum.isNotEmpty
          ? expectedColChecksum
          : computedCollectionsChecksum,
      currencyCode:
          (payloadMap['currencyCode'] ?? rawManifest?['currencyCode'] ?? 'VND')
              .toString(),
      attachmentsIncluded: false,
      completeness: completeness,
      originScope:
          (payloadMap['originScope'] ??
                  rawManifest?['originScope'] ??
                  'owner_personal')
              .toString(),
      encrypted: isEncrypted,
    );

    final warnings = <String>[
      ...extraWarnings,
      if (claimedAttachmentsIncluded)
        'Bản sao lưu đánh dấu kèm tệp đính kèm nhưng tệp JSON chỉ chứa metadata tài liệu (attachmentsIncluded: false).',
      if (schemaVer < currentSchemaVersion)
        'Đã tự động nâng cấp cấu trúc dữ liệu từ v$schemaVer lên v$currentSchemaVersion.',
    ];

    return BackupArchivePreview(
      schemaVersion: schemaVer,
      ownerId: (payloadMap['ownerId'] ?? '').toString(),
      exportedAt: exportedAt,
      checksumVerified: true,
      wasEncrypted: isEncrypted,
      isLegacyFormat: isLegacyFormat,
      archiveSha256: sha256Hex,
      collections: collections,
      presentCollectionKeys: presentKeys,
      warnings: warnings,
      limitationsVi: limitations.isEmpty
          ? BackupCollectionCatalog.defaultLimitationsVi
          : limitations,
      manifest: manifest,
    );
  }

  static List<Map<String, dynamic>> _readMapList(Object? raw) {
    if (raw is! List) return <Map<String, dynamic>>[];
    return raw
        .whereType<Map<dynamic, dynamic>>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
  }

  static String exportTransactionsCsv(
    List<Map<String, dynamic>> transactions, {
    Map<String, String> walletNamesById = const <String, String>{},
  }) {
    final buf = StringBuffer();
    buf.writeln(
      'MaGiaoDich,NgayPhatSinh,Loai,DanhMuc,MoTa,SoTienVND,TrangThaiXacMinh,ViNguon,ViDich,GhiChu',
    );
    for (final tx in transactions) {
      final id = CsvSanitizer.escapeQuotedCell((tx['id'] ?? '').toString());
      final date = CsvSanitizer.escapeQuotedCell(
        (tx['occurredAt'] ?? '').toString(),
      );
      final kind = CsvSanitizer.escapeQuotedCell(
        (tx['kind'] ?? 'expense').toString(),
      );
      final cat = CsvSanitizer.escapeQuotedCell(
        (tx['categoryName'] ?? 'Khác').toString(),
      );
      final merchant = CsvSanitizer.escapeQuotedCell(
        (tx['merchant'] ?? '').toString(),
      );
      final amt = ((tx['amountMinor'] as num?)?.toInt() ?? 0).toString();
      final ver = CsvSanitizer.escapeQuotedCell(
        (tx['verification'] ?? 'userConfirmed').toString(),
      );
      final walletId = (tx['walletId'] ?? '').toString();
      final walletLabel = walletNamesById[walletId] ?? walletId;
      final targetWalletId = (tx['targetWalletId'] ?? '').toString();
      final targetWalletLabel = targetWalletId.isEmpty
          ? ''
          : (walletNamesById[targetWalletId] ?? targetWalletId);
      final note = (tx['note'] ?? '').toString();

      buf.writeln(
        '$id,$date,$kind,$cat,$merchant,$amt,$ver,'
        '${CsvSanitizer.escapeQuotedCell(walletLabel)},'
        '${CsvSanitizer.escapeQuotedCell(targetWalletLabel)},'
        '${CsvSanitizer.escapeQuotedCell(note)}',
      );
    }
    return buf.toString();
  }

  static String computeArchiveSha256(String archiveContent) =>
      crypto_pkg.sha256.convert(utf8.encode(archiveContent)).toString();

  /// RFC 2898 / NIST SP 800-132 PBKDF2-HMAC-SHA256 key derivation backed by
  /// `package:cryptography`'s `Hmac.sha256().toSync()`.
  static Uint8List pbkdf2HmacSha256({
    required List<int> passwordBytes,
    required List<int> salt,
    required int iterations,
    int dkLen = 32,
  }) {
    final macAlgorithm = cryptography.Hmac.sha256().toSync();
    final secretKeyData = cryptography.SecretKeyData(passwordBytes);
    final macSink = macAlgorithm.newMacSinkSync(secretKeyData: secretKeyData);
    try {
      final numBlocks = (dkLen + 31) ~/ 32;
      final out = Uint8List(dkLen);
      final blockInput = Uint8List(salt.length + 4);
      blockInput.setAll(0, salt);

      for (var blockIdx = 1; blockIdx <= numBlocks; blockIdx++) {
        blockInput[salt.length] = (blockIdx >> 24) & 0xFF;
        blockInput[salt.length + 1] = (blockIdx >> 16) & 0xFF;
        blockInput[salt.length + 2] = (blockIdx >> 8) & 0xFF;
        blockInput[salt.length + 3] = blockIdx & 0xFF;

        macSink.initializeSync(secretKey: secretKeyData, nonce: const <int>[]);
        macSink.addSlice(blockInput, 0, blockInput.length, true);
        final first = Uint8List.fromList(macSink.macBytes);
        final t = Uint8List.fromList(first);
        final previous = Uint8List.fromList(first);

        for (var i = 1; i < iterations; i++) {
          macSink.initializeSync(
            secretKey: secretKeyData,
            nonce: const <int>[],
          );
          macSink.addSlice(previous, 0, previous.length, true);
          final u = macSink.macBytes;
          for (var j = 0; j < 32; j++) {
            t[j] ^= u[j];
            previous[j] = u[j];
          }
        }
        final offset = (blockIdx - 1) * 32;
        final toCopy = math.min(32, dkLen - offset);
        out.setRange(offset, offset + toCopy, t);
      }
      return out;
    } finally {
      macSink.close();
    }
  }

  static ({
    Uint8List salt,
    Uint8List nonce,
    String aad,
    Uint8List ciphertext,
    Uint8List tag,
  })
  _encryptV4AesGcmPayloadSync({
    required Uint8List plainBytes,
    required String passphrase,
    required int iterations,
  }) {
    final rng = math.Random.secure();
    final salt = Uint8List.fromList(
      List<int>.generate(16, (_) => rng.nextInt(256)),
    );
    final nonce = Uint8List.fromList(
      cryptography.AesGcm.with256bits().newNonce(),
    );
    final aad = buildV4Aad(
      format: magicEnvelopeV4,
      formatVersion: currentFormatVersion,
      schemaVersion: currentSchemaVersion,
      kdf: kdfLabel,
      iterations: iterations,
      cipher: cipherLabelV4,
    );
    final key = pbkdf2HmacSha256(
      passwordBytes: utf8.encode(passphrase),
      salt: salt,
      iterations: iterations,
      dkLen: Aes256Gcm.keyLengthBytes,
    );
    final sealed = Aes256Gcm.encrypt(
      key: key,
      nonce: nonce,
      plaintext: plainBytes,
      aad: Uint8List.fromList(utf8.encode(aad)),
    );
    return (
      salt: salt,
      nonce: nonce,
      aad: aad,
      ciphertext: sealed.ciphertext,
      tag: sealed.tag,
    );
  }

  static List<int> _buildLegacyV3MacContextPrefix(int iterations) =>
      utf8.encode('$kdfLabel|$iterations|$cipherLabelV3|');

  static Uint8List _decryptLegacyV3PortablePayload({
    required Uint8List ciphertext,
    required Uint8List salt,
    required Uint8List nonce,
    required Uint8List expectedMac,
    required String passphrase,
    required int iterations,
  }) {
    final keys = _deriveLegacyV3EncAndMacKeys(passphrase, salt, iterations);
    final actualMac =
        crypto_pkg.Hmac(crypto_pkg.sha256, keys.macKey).convert(<int>[
          ..._buildLegacyV3MacContextPrefix(iterations),
          ...salt,
          ...nonce,
          ...ciphertext,
        ]).bytes;
    if (actualMac.length != expectedMac.length) {
      throw const FormatException(
        'Mật khẩu giải mã không đúng hoặc tệp bị sửa đổi.',
      );
    }
    var diff = 0;
    for (var i = 0; i < actualMac.length; i++) {
      diff |= actualMac[i] ^ expectedMac[i];
    }
    if (diff != 0) {
      throw const FormatException(
        'Mật khẩu giải mã không đúng hoặc tệp bị sửa đổi.',
      );
    }
    return _xorLegacyV3Keystream(ciphertext, keys.encKey, nonce);
  }

  static ({List<int> encKey, List<int> macKey}) _deriveLegacyV3EncAndMacKeys(
    String passphrase,
    Uint8List salt,
    int iterations,
  ) {
    final masterKey = pbkdf2HmacSha256(
      passwordBytes: utf8.encode(passphrase),
      salt: salt,
      iterations: iterations,
      dkLen: 32,
    );
    final expand = crypto_pkg.Hmac(crypto_pkg.sha256, masterKey);
    final encKey = expand.convert(const <int>[..._hkdfEncInfo, 0x01]).bytes;
    final macKey = expand.convert(const <int>[..._hkdfMacInfo, 0x01]).bytes;
    return (encKey: encKey, macKey: macKey);
  }

  static Uint8List _xorLegacyV3Keystream(
    List<int> input,
    List<int> encKey,
    Uint8List nonce,
  ) {
    final out = Uint8List(input.length);
    final hmac = crypto_pkg.Hmac(crypto_pkg.sha256, encKey);
    var counter = 0;
    var offset = 0;
    while (offset < input.length) {
      final ctrBytes = <int>[
        ...nonce,
        (counter >> 24) & 0xFF,
        (counter >> 16) & 0xFF,
        (counter >> 8) & 0xFF,
        counter & 0xFF,
      ];
      final keyBlock = hmac.convert(ctrBytes).bytes;
      final chunk = math.min(32, input.length - offset);
      for (var i = 0; i < chunk; i++) {
        out[offset + i] = input[offset + i] ^ keyBlock[i];
      }
      offset += chunk;
      counter++;
    }
    return out;
  }
}
