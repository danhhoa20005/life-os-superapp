import 'dart:async';
import 'dart:convert';

/// Exception thrown (fail-closed) when a draft operation violates security or
/// schema/denylist invariants (e.g., attempting to autosave `password`, `otp`,
/// `pin`, `token`, `secret`, `passphrase`, `rawAudio`, `privateKey`, `apiKey`,
/// `accessToken`, or `refreshToken`).
class DraftSecurityException implements Exception {
  final String code;
  final String message;
  final List<String> blockedFields;

  const DraftSecurityException({
    required this.code,
    required this.message,
    this.blockedFields = const <String>[],
  });

  @override
  String toString() =>
      'DraftSecurityException($code, blocked=$blockedFields): $message';
}

/// Pure-Dart Vietnamese accent-insensitive normalizer supporting both NFC
/// (precomposed) and NFD (decomposed combining marks) as well as `đ` / `Đ`.
abstract final class VietnameseTextNormalizer {
  static const Map<String, String> _precomposedMap = <String, String>{
    'à': 'a',
    'á': 'a',
    'ả': 'a',
    'ã': 'a',
    'ạ': 'a',
    'ă': 'a',
    'ằ': 'a',
    'ắ': 'a',
    'ẳ': 'a',
    'ẵ': 'a',
    'ặ': 'a',
    'â': 'a',
    'ầ': 'a',
    'ấ': 'a',
    'ẩ': 'a',
    'ẫ': 'a',
    'ậ': 'a',
    'đ': 'd',
    'è': 'e',
    'é': 'e',
    'ẻ': 'e',
    'ẽ': 'e',
    'ẹ': 'e',
    'ê': 'e',
    'ề': 'e',
    'ế': 'e',
    'ể': 'e',
    'ễ': 'e',
    'ệ': 'e',
    'ì': 'i',
    'í': 'i',
    'ỉ': 'i',
    'ĩ': 'i',
    'ị': 'i',
    'ò': 'o',
    'ó': 'o',
    'ỏ': 'o',
    'õ': 'o',
    'ọ': 'o',
    'ô': 'o',
    'ồ': 'o',
    'ố': 'o',
    'ổ': 'o',
    'ỗ': 'o',
    'ộ': 'o',
    'ơ': 'o',
    'ờ': 'o',
    'ớ': 'o',
    'ở': 'o',
    'ỡ': 'o',
    'ợ': 'o',
    'ù': 'u',
    'ú': 'u',
    'ủ': 'u',
    'ũ': 'u',
    'ụ': 'u',
    'ư': 'u',
    'ừ': 'u',
    'ứ': 'u',
    'ử': 'u',
    'ữ': 'u',
    'ự': 'u',
    'ỳ': 'y',
    'ý': 'y',
    'ỷ': 'y',
    'ỹ': 'y',
    'ỵ': 'y',
  };

  // Covers standard Combining Diacritical Marks (including acute, grave, hook
  // above, tilde, dot below, circumflex, breve, horn) + extended combining sets.
  static final RegExp _combiningMarksRegex = RegExp(
    r'[\u0300-\u036f\u1ab0-\u1aff\u1dc0-\u1dff\ufe20-\ufe2f]',
  );
  static final RegExp _whitespaceRegex = RegExp(r'\s+');

  /// Normalizes [input] to lowercase ASCII without Vietnamese diacritics (`đ/Đ` -> `d`),
  /// handling both NFC precomposed glyphs and NFD decomposed combining sequences.
  static String normalize(String input) {
    if (input.isEmpty) return '';
    // Replace Đ/đ before and after lowercasing + strip NFD combining marks first
    // so decomposed pairs like "a\u0306\u0301" (ắ) or "o\u031b\u0300" (ờ) fold cleanly.
    final preFolded = input
        .replaceAll('\u00A0', ' ')
        .replaceAll('Đ', 'd')
        .replaceAll('đ', 'd')
        .toLowerCase()
        .replaceAll(_combiningMarksRegex, '');

    final sb = StringBuffer();
    for (var i = 0; i < preFolded.length; i++) {
      final ch = preFolded[i];
      sb.write(_precomposedMap[ch] ?? ch);
    }
    return sb.toString().replaceAll(_whitespaceRegex, ' ').trim();
  }

  /// Splits [input] into normalized non-empty search tokens.
  static List<String> tokenize(String input) {
    final norm = normalize(input);
    if (norm.isEmpty) return const <String>[];
    return norm.split(' ').where((t) => t.isNotEmpty).toList(growable: false);
  }

  /// Returns `true` when every token of [query] is found in [fields] after
  /// NFC/NFD-safe Vietnamese normalization.
  static bool matchesAllTokens(String query, Iterable<String?> fields) {
    final tokens = tokenize(query);
    if (tokens.isEmpty) return true;
    final haystack = fields
        .where((f) => f != null && f.trim().isNotEmpty)
        .map((f) => normalize(f!))
        .join(' ');
    if (haystack.isEmpty) return false;
    for (final token in tokens) {
      if (!haystack.contains(token)) return false;
    }
    return true;
  }
}

/// Fail-closed denylist guard preventing sensitive credentials or raw audio from
/// ever entering autosaved drafts or local search indexes (`X04.05`).
abstract final class SensitiveDraftGuard {
  static const Set<String> forbiddenExactNormalizedKeys = <String>{
    'password',
    'passwd',
    'passwordhash',
    'pin',
    'pincode',
    'userpin',
    'otp',
    'otpcode',
    'token',
    'authtoken',
    'accesstoken',
    'refreshtoken',
    'idtoken',
    'bearertoken',
    'sessiontoken',
    'apitoken',
    'sepayapitoken',
    'sepaytoken',
    'secret',
    'secretkey',
    'clientsecret',
    'webhooksecret',
    'signingsecret',
    'passphrase',
    'rawaudio',
    'audiobytes',
    'pcmaudio',
    'audiodata',
    'privatekey',
    'privatekeypem',
    'apikey',
    'sepayapikey',
    'encryptionkey',
    'masterkey',
    'credential',
    'credentials',
    'cvv',
  };

  static const Set<String> _forbiddenSingleTokens = <String>{
    'password',
    'passwd',
    'pin',
    'otp',
    'token',
    'secret',
    'passphrase',
    'cvv',
  };

  static const List<(String, String)> _forbiddenAdjacentTokenPairs =
      <(String, String)>[
        ('raw', 'audio'),
        ('private', 'key'),
        ('api', 'key'),
        ('access', 'token'),
        ('refresh', 'token'),
        ('auth', 'token'),
        ('bearer', 'token'),
        ('session', 'token'),
        ('secret', 'key'),
        ('master', 'key'),
        ('encryption', 'key'),
        ('pcm', 'audio'),
        ('audio', 'bytes'),
        ('audio', 'data'),
      ];

  static final RegExp _camelBoundaryRegex = RegExp(
    r'([a-z0-9])([A-Z])|([A-Z]+)([A-Z][a-z])',
  );
  static final RegExp _nonAlnumRegex = RegExp(r'[^a-z0-9]+');

  /// Splits camelCase, snake_case, and kebab-case keys into lowercase tokens.
  static List<String> _splitKeyTokens(String rawKey) {
    final decamelized = rawKey.replaceAllMapped(
      _camelBoundaryRegex,
      (m) => m.group(1) != null
          ? '${m.group(1)}_${m.group(2)}'
          : '${m.group(3)}_${m.group(4)}',
    );
    return decamelized
        .toLowerCase()
        .split(_nonAlnumRegex)
        .where((t) => t.isNotEmpty)
        .toList(growable: false);
  }

  /// Returns `true` if [rawKey] matches any denylisted credential/secret/audio rule.
  static bool isForbiddenKey(String rawKey) {
    final compact = rawKey.toLowerCase().replaceAll(_nonAlnumRegex, '');
    if (compact.isEmpty) return false;
    if (forbiddenExactNormalizedKeys.contains(compact)) {
      return true;
    }
    final tokens = _splitKeyTokens(rawKey);
    for (final token in tokens) {
      if (_forbiddenSingleTokens.contains(token)) {
        return true;
      }
    }
    for (var i = 0; i < tokens.length - 1; i++) {
      final pair = (tokens[i], tokens[i + 1]);
      for (final badPair in _forbiddenAdjacentTokenPairs) {
        if (pair.$1 == badPair.$1 && pair.$2 == badPair.$2) {
          return true;
        }
      }
    }
    return false;
  }

  /// Recursively finds all denylisted keys inside [payload] using dot paths.
  static List<String> findForbiddenKeyPaths(
    Map<String, dynamic> payload, {
    String prefix = '',
  }) {
    final hits = <String>[];
    void visitValue(dynamic value, String path) {
      if (value is Map) {
        for (final entry in value.entries) {
          final key = entry.key.toString();
          final nextPath = path.isEmpty ? key : '$path.$key';
          if (isForbiddenKey(key)) {
            hits.add(nextPath);
          } else {
            visitValue(entry.value, nextPath);
          }
        }
      } else if (value is List) {
        for (var i = 0; i < value.length; i++) {
          visitValue(value[i], '$path[$i]');
        }
      }
    }

    visitValue(payload, prefix);
    return List<String>.unmodifiable(hits);
  }

  /// Deep-clones [payload] while stripping any denylisted fields recursively.
  static Map<String, dynamic> stripForbiddenFields(
    Map<String, dynamic> payload,
  ) {
    dynamic sanitize(dynamic value) {
      if (value is Map) {
        final out = <String, dynamic>{};
        for (final entry in value.entries) {
          final key = entry.key.toString();
          if (isForbiddenKey(key)) continue;
          out[key] = sanitize(entry.value);
        }
        return out;
      }
      if (value is List) {
        return value.map(sanitize).toList(growable: false);
      }
      return value;
    }

    final result = sanitize(payload);
    return result is Map<String, dynamic>
        ? result
        : Map<String, dynamic>.from(result as Map);
  }
}

/// Abstract pure-Dart persistence backend for [VersionedDraftStore].
abstract interface class DraftStorageAdapter {
  Future<void> write({required String key, required String value});
  Future<String?> read(String key);
  Future<void> delete(String key);
  Future<List<String>> listKeys({String? prefix});
}

/// Pure-Dart ephemeral in-memory storage adapter for tests and non-persistent hosts.
class InMemoryDraftStorageAdapter implements DraftStorageAdapter {
  final Map<String, String> _store = <String, String>{};

  @override
  Future<void> write({required String key, required String value}) async {
    _store[key] = value;
  }

  @override
  Future<String?> read(String key) async => _store[key];

  @override
  Future<void> delete(String key) async {
    _store.remove(key);
  }

  @override
  Future<List<String>> listKeys({String? prefix}) async {
    if (prefix == null || prefix.isEmpty) {
      return _store.keys.toList(growable: false);
    }
    return _store.keys
        .where((k) => k.startsWith(prefix))
        .toList(growable: false);
  }

  Map<String, String> debugSnapshot() =>
      Map<String, String>.unmodifiable(_store);
}

/// Callback-based persistence bridge allowing optional wiring to
/// `NativeSecureVaultBridge` or encrypted disk storage without introducing a
/// Flutter dependency into `versioned_draft_store.dart`.
class CallbackDraftStorageAdapter implements DraftStorageAdapter {
  final Future<void> Function({required String key, required String value})
  onWrite;
  final Future<String?> Function(String key) onRead;
  final Future<void> Function(String key) onDelete;
  final Future<List<String>> Function({String? prefix})? onListKeys;

  const CallbackDraftStorageAdapter({
    required this.onWrite,
    required this.onRead,
    required this.onDelete,
    this.onListKeys,
  });

  @override
  Future<void> write({required String key, required String value}) =>
      onWrite(key: key, value: value);

  @override
  Future<String?> read(String key) => onRead(key);

  @override
  Future<void> delete(String key) => onDelete(key);

  @override
  Future<List<String>> listKeys({String? prefix}) async {
    if (onListKeys != null) {
      return onListKeys!(prefix: prefix);
    }
    return const <String>[];
  }
}

enum DraftLoadStatus {
  found,
  notFound,
  expired,
  schemaMismatch,
  ownerMismatch,
  securityRejected,
  corrupted,
}

/// Persisted, UID-scoped, schema-versioned draft envelope with TTL expiry.
class VersionedDraftRecord {
  final String uid;
  final String scope;
  final String formKey;
  final int schemaVersion;
  final DateTime createdAtUtc;
  final DateTime updatedAtUtc;
  final DateTime expiresAtUtc;
  final Map<String, dynamic> payload;

  const VersionedDraftRecord({
    required this.uid,
    required this.scope,
    required this.formKey,
    required this.schemaVersion,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    required this.expiresAtUtc,
    required this.payload,
  });

  bool isExpiredAt(DateTime utcNow) => !expiresAtUtc.isAfter(utcNow);

  Map<String, dynamic> toEnvelopeMap() => <String, dynamic>{
    'uid': uid,
    'scope': scope,
    'formKey': formKey,
    'schemaVersion': schemaVersion,
    'createdAtUtc': createdAtUtc.toUtc().toIso8601String(),
    'updatedAtUtc': updatedAtUtc.toUtc().toIso8601String(),
    'expiresAtUtc': expiresAtUtc.toUtc().toIso8601String(),
    'payload': payload,
  };

  static VersionedDraftRecord? tryFromEnvelopeMap(Map<String, dynamic> map) {
    final uid = (map['uid'] as String?)?.trim();
    final scope = (map['scope'] as String?)?.trim();
    final formKey = (map['formKey'] as String?)?.trim();
    final schemaVersion = (map['schemaVersion'] as num?)?.toInt();
    final createdRaw = map['createdAtUtc'] as String?;
    final updatedRaw = map['updatedAtUtc'] as String?;
    final expiresRaw = map['expiresAtUtc'] as String?;
    final rawPayload = map['payload'];
    if (uid == null ||
        uid.isEmpty ||
        scope == null ||
        scope.isEmpty ||
        formKey == null ||
        formKey.isEmpty ||
        schemaVersion == null ||
        schemaVersion < 1 ||
        createdRaw == null ||
        updatedRaw == null ||
        expiresRaw == null ||
        rawPayload is! Map) {
      return null;
    }

    final created = DateTime.tryParse(createdRaw)?.toUtc();
    final updated = DateTime.tryParse(updatedRaw)?.toUtc();
    final expires = DateTime.tryParse(expiresRaw)?.toUtc();
    if (created == null || updated == null || expires == null) {
      return null;
    }

    return VersionedDraftRecord(
      uid: uid,
      scope: scope,
      formKey: formKey,
      schemaVersion: schemaVersion,
      createdAtUtc: created,
      updatedAtUtc: updated,
      expiresAtUtc: expires,
      payload: Map<String, dynamic>.from(rawPayload),
    );
  }
}

class DraftLoadResult {
  final DraftLoadStatus status;
  final VersionedDraftRecord? record;
  final bool migratedFromOlderSchema;

  const DraftLoadResult({
    required this.status,
    this.record,
    this.migratedFromOlderSchema = false,
  });

  bool get isFound => status == DraftLoadStatus.found && record != null;
}

typedef DraftSchemaMigrator =
    Map<String, dynamic>? Function(
      int fromVersion,
      int toVersion,
      Map<String, dynamic> payload,
    );

/// UID-scoped, schema-versioned, fail-closed draft store (`X04.05`):
/// - Keys drafts strictly by `(uid, scope, formKey)` with `expiresAtUtc` TTL GC.
/// - Rejects any denylisted sensitive field (`password`, `pin`, `otp`, `token`,
///   `secret`, `passphrase`, `rawAudio`, `privateKey`, `apiKey`, `accessToken`,
///   `refreshToken`) fail-closed before touching RAM or persistent storage.
/// - Purges/isolates drafts cleanly on `switchUser` (`A -> B`) and `logout`.
class VersionedDraftStore {
  static const String keyPrefix = 'lifeos_draft_v1';
  static const String indexPrefix = 'lifeos_draft_index_v1';
  static const Duration defaultTtl = Duration(hours: 24);

  final DraftStorageAdapter _adapter;
  final DateTime Function() _clockUtc;
  final Duration defaultDraftTtl;
  final int currentSchemaVersion;

  final Map<String, VersionedDraftRecord> _memoryCache =
      <String, VersionedDraftRecord>{};
  final Map<String, Set<String>> _trackedKeysByUid = <String, Set<String>>{};
  String? _activeUid;

  VersionedDraftStore({
    DraftStorageAdapter? adapter,
    DateTime Function()? clockUtc,
    this.defaultDraftTtl = defaultTtl,
    this.currentSchemaVersion = 1,
  }) : _adapter = adapter ?? InMemoryDraftStorageAdapter(),
       _clockUtc = clockUtc ?? (() => DateTime.now().toUtc()) {
    if (currentSchemaVersion < 1) {
      throw ArgumentError.value(
        currentSchemaVersion,
        'currentSchemaVersion',
        'Must be >= 1',
      );
    }
  }

  String? get activeUid => _activeUid;

  static String _sanitizeSegment(String raw) =>
      raw.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_.-]'), '_');

  static String storageKey({
    required String uid,
    required String scope,
    required String formKey,
  }) {
    final safeUid = _sanitizeSegment(uid);
    final safeScope = _sanitizeSegment(scope);
    final safeForm = _sanitizeSegment(formKey);
    return '${keyPrefix}__u_${safeUid}__s_${safeScope}__f_$safeForm';
  }

  static String _indexKey(String uid) =>
      '${indexPrefix}__u_${_sanitizeSegment(uid)}';

  /// Binds the active session UID without clearing previously persisted users.
  void bindActiveUid(String? uid) {
    final clean = uid?.trim();
    _activeUid = (clean == null || clean.isEmpty) ? null : clean;
  }

  /// Persists a schema-versioned draft strictly scoped to `(uid, scope, formKey)`.
  ///
  /// Throws [DraftSecurityException] (fail-closed) without storing anything if
  /// any key in [payload] matches [SensitiveDraftGuard].
  Future<VersionedDraftRecord> saveDraft({
    required String uid,
    required String scope,
    required String formKey,
    required Map<String, dynamic> payload,
    int? schemaVersion,
    Duration? ttl,
  }) async {
    final cleanUid = uid.trim();
    final cleanScope = scope.trim();
    final cleanForm = formKey.trim();
    if (cleanUid.isEmpty || cleanScope.isEmpty || cleanForm.isEmpty) {
      throw ArgumentError('uid, scope, and formKey must all be non-empty.');
    }

    if (_activeUid != null && _activeUid != cleanUid) {
      throw DraftSecurityException(
        code: 'UID_SESSION_MISMATCH',
        message:
            'Refusing to write draft for "$cleanUid" while active session is "$_activeUid".',
      );
    }

    final forbiddenPaths = SensitiveDraftGuard.findForbiddenKeyPaths(payload);
    if (forbiddenPaths.isNotEmpty) {
      throw DraftSecurityException(
        code: 'SENSITIVE_FIELD_DENIED',
        message:
            'Refused to autosave draft containing denylisted sensitive fields.',
        blockedFields: forbiddenPaths,
      );
    }

    final effectiveSchema = schemaVersion ?? currentSchemaVersion;
    if (effectiveSchema < 1) {
      throw ArgumentError.value(schemaVersion, 'schemaVersion', 'Must be >= 1');
    }

    final nowUtc = _clockUtc().toUtc();
    final effectiveTtl = ttl ?? defaultDraftTtl;
    final expiresAtUtc = nowUtc.add(effectiveTtl);
    final key = storageKey(
      uid: cleanUid,
      scope: cleanScope,
      formKey: cleanForm,
    );

    final existing = _memoryCache[key];
    final createdAtUtc = existing?.createdAtUtc ?? nowUtc;
    final clonedPayload = _deepCloneJsonMap(payload);

    final record = VersionedDraftRecord(
      uid: cleanUid,
      scope: cleanScope,
      formKey: cleanForm,
      schemaVersion: effectiveSchema,
      createdAtUtc: createdAtUtc,
      updatedAtUtc: nowUtc,
      expiresAtUtc: expiresAtUtc,
      payload: clonedPayload,
    );

    _memoryCache[key] = record;
    final keys = _trackedKeysByUid.putIfAbsent(cleanUid, () => <String>{});
    final added = keys.add(key);

    await _adapter.write(key: key, value: jsonEncode(record.toEnvelopeMap()));
    if (added) {
      await _persistUidIndex(cleanUid, keys);
    }
    return record;
  }

  /// Loads a draft for `(uid, scope, formKey)` enforcing owner, scope, formKey,
  /// TTL expiry, denylist defense, and schema version checks.
  Future<DraftLoadResult> loadDraftDetailed({
    required String uid,
    required String scope,
    required String formKey,
    int? expectedSchemaVersion,
    DraftSchemaMigrator? migrator,
  }) async {
    final cleanUid = uid.trim();
    final cleanScope = scope.trim();
    final cleanForm = formKey.trim();
    if (cleanUid.isEmpty || cleanScope.isEmpty || cleanForm.isEmpty) {
      return const DraftLoadResult(status: DraftLoadStatus.notFound);
    }

    if (_activeUid != null && _activeUid != cleanUid) {
      return const DraftLoadResult(status: DraftLoadStatus.ownerMismatch);
    }

    final key = storageKey(
      uid: cleanUid,
      scope: cleanScope,
      formKey: cleanForm,
    );
    final expectedSchema = expectedSchemaVersion ?? currentSchemaVersion;
    final nowUtc = _clockUtc().toUtc();

    VersionedDraftRecord? record = _memoryCache[key];
    if (record == null) {
      final raw = await _adapter.read(key);
      if (raw == null || raw.trim().isEmpty) {
        return const DraftLoadResult(status: DraftLoadStatus.notFound);
      }
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! Map) {
          await _deleteCorruptOrInvalid(cleanUid, key);
          return const DraftLoadResult(status: DraftLoadStatus.corrupted);
        }
        record = VersionedDraftRecord.tryFromEnvelopeMap(
          Map<String, dynamic>.from(decoded),
        );
        if (record == null) {
          await _deleteCorruptOrInvalid(cleanUid, key);
          return const DraftLoadResult(status: DraftLoadStatus.corrupted);
        }
      } catch (_) {
        await _deleteCorruptOrInvalid(cleanUid, key);
        return const DraftLoadResult(status: DraftLoadStatus.corrupted);
      }
    }

    // Tamper check: inner envelope must match requested uid/scope/formKey strictly
    if (record.uid != cleanUid ||
        record.scope != cleanScope ||
        record.formKey != cleanForm) {
      _memoryCache.remove(key);
      return const DraftLoadResult(status: DraftLoadStatus.ownerMismatch);
    }

    // Fail-closed defense if persisted data was tampered to include secrets
    if (SensitiveDraftGuard.findForbiddenKeyPaths(record.payload).isNotEmpty) {
      await _deleteCorruptOrInvalid(cleanUid, key);
      return const DraftLoadResult(status: DraftLoadStatus.securityRejected);
    }

    // Automatic TTL expiry & garbage collection
    if (record.isExpiredAt(nowUtc)) {
      await _deleteCorruptOrInvalid(cleanUid, key);
      return const DraftLoadResult(status: DraftLoadStatus.expired);
    }

    // Schema version verification / migration
    if (record.schemaVersion > expectedSchema) {
      // Never downgrade newer schema payloads silently
      return const DraftLoadResult(status: DraftLoadStatus.schemaMismatch);
    }

    if (record.schemaVersion < expectedSchema) {
      if (migrator == null) {
        await _deleteCorruptOrInvalid(cleanUid, key);
        return const DraftLoadResult(status: DraftLoadStatus.schemaMismatch);
      }
      final migratedPayload = migrator(
        record.schemaVersion,
        expectedSchema,
        _deepCloneJsonMap(record.payload),
      );
      if (migratedPayload == null ||
          SensitiveDraftGuard.findForbiddenKeyPaths(
            migratedPayload,
          ).isNotEmpty) {
        await _deleteCorruptOrInvalid(cleanUid, key);
        return const DraftLoadResult(status: DraftLoadStatus.schemaMismatch);
      }
      final upgraded = VersionedDraftRecord(
        uid: record.uid,
        scope: record.scope,
        formKey: record.formKey,
        schemaVersion: expectedSchema,
        createdAtUtc: record.createdAtUtc,
        updatedAtUtc: nowUtc,
        expiresAtUtc: record.expiresAtUtc,
        payload: _deepCloneJsonMap(migratedPayload),
      );
      _memoryCache[key] = upgraded;
      await _adapter.write(
        key: key,
        value: jsonEncode(upgraded.toEnvelopeMap()),
      );
      return DraftLoadResult(
        status: DraftLoadStatus.found,
        record: upgraded,
        migratedFromOlderSchema: true,
      );
    }

    _memoryCache[key] = record;
    _trackedKeysByUid.putIfAbsent(cleanUid, () => <String>{}).add(key);
    return DraftLoadResult(status: DraftLoadStatus.found, record: record);
  }

  /// Convenience helper returning `null` when missing, expired, mismatched, or rejected.
  Future<VersionedDraftRecord?> loadDraft({
    required String uid,
    required String scope,
    required String formKey,
    int? expectedSchemaVersion,
    DraftSchemaMigrator? migrator,
  }) async {
    final res = await loadDraftDetailed(
      uid: uid,
      scope: scope,
      formKey: formKey,
      expectedSchemaVersion: expectedSchemaVersion,
      migrator: migrator,
    );
    return res.isFound ? res.record : null;
  }

  Future<void> deleteDraft({
    required String uid,
    required String scope,
    required String formKey,
  }) async {
    final cleanUid = uid.trim();
    final cleanScope = scope.trim();
    final cleanForm = formKey.trim();
    if (cleanUid.isEmpty || cleanScope.isEmpty || cleanForm.isEmpty) return;
    final key = storageKey(
      uid: cleanUid,
      scope: cleanScope,
      formKey: cleanForm,
    );
    await _deleteCorruptOrInvalid(cleanUid, key);
  }

  /// Garbage-collects all expired or unreadable drafts for [uid] (or all known
  /// users when [uid] is omitted) and returns the number of removed records.
  Future<int> purgeExpiredDrafts({String? uid}) async {
    final nowUtc = _clockUtc().toUtc();
    final targetUids = <String>{
      if (uid != null && uid.trim().isNotEmpty) uid.trim(),
      if (uid == null) ..._trackedKeysByUid.keys,
    };

    var removedCount = 0;
    if (uid == null) {
      final allKeys = await _adapter.listKeys(prefix: '${keyPrefix}__u_');
      for (final k in allKeys) {
        final raw = await _adapter.read(k);
        if (raw == null) continue;
        final rec = _tryDecodeRecord(raw);
        if (rec == null || rec.isExpiredAt(nowUtc)) {
          await _adapter.delete(k);
          _memoryCache.remove(k);
          removedCount++;
        }
      }
    }

    for (final u in targetUids) {
      final tracked = await _collectAllKeysForUid(u);
      final remaining = <String>{};
      for (final key in tracked) {
        final cached = _memoryCache[key];
        VersionedDraftRecord? rec = cached;
        if (rec == null) {
          final raw = await _adapter.read(key);
          if (raw != null) {
            rec = _tryDecodeRecord(raw);
          }
        }
        if (rec == null || rec.uid != u || rec.isExpiredAt(nowUtc)) {
          await _adapter.delete(key);
          _memoryCache.remove(key);
          removedCount++;
        } else {
          remaining.add(key);
        }
      }
      _trackedKeysByUid[u] = remaining;
      await _persistUidIndex(u, remaining);
    }

    return removedCount;
  }

  /// Removes all in-memory and persisted drafts belonging to [uid] without
  /// touching any other user's drafts.
  Future<int> clearUserDrafts(String uid) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return 0;

    final keys = await _collectAllKeysForUid(cleanUid);
    var deletedCount = 0;
    for (final key in keys) {
      _memoryCache.remove(key);
      await _adapter.delete(key);
      deletedCount++;
    }
    _memoryCache.removeWhere((_, rec) => rec.uid == cleanUid);
    _trackedKeysByUid.remove(cleanUid);
    await _adapter.delete(_indexKey(cleanUid));
    return deletedCount;
  }

  /// Handles account transition `A -> B` (`X04.05`):
  /// Clears in-memory state, isolates/purges User A's drafts (and optional search
  /// index), and binds [toUid] atomically.
  Future<void> switchUser({
    String? fromUid,
    required String? toUid,
    bool purgePreviousUserDrafts = true,
    UidScopedSearchIndex? searchIndex,
  }) async {
    final prev = (fromUid ?? _activeUid)?.trim();
    final next = toUid?.trim();
    final cleanNext = (next == null || next.isEmpty) ? null : next;

    _memoryCache.clear();
    if (prev != null && prev.isNotEmpty && prev != cleanNext) {
      if (purgePreviousUserDrafts) {
        await clearUserDrafts(prev);
      }
      searchIndex?.clearUser(prev);
    }
    _activeUid = cleanNext;
  }

  /// Handles user logout: wipes RAM cache and deletes the logged-out user's drafts
  /// and search index entries.
  Future<void> logout({
    String? uid,
    bool purgePersistedDrafts = true,
    UidScopedSearchIndex? searchIndex,
  }) async {
    final target = (uid ?? _activeUid)?.trim();
    _memoryCache.clear();
    if (target != null && target.isNotEmpty) {
      if (purgePersistedDrafts) {
        await clearUserDrafts(target);
      }
      searchIndex?.clearUser(target);
    }
    _activeUid = null;
  }

  void clearInMemoryCacheOnly() {
    _memoryCache.clear();
  }

  Future<Set<String>> _collectAllKeysForUid(String cleanUid) async {
    final uidPrefix = '${keyPrefix}__u_${_sanitizeSegment(cleanUid)}__';
    final fromAdapter = await _adapter.listKeys(prefix: uidPrefix);
    final fromIndex = await _readUidIndex(cleanUid);
    return <String>{
      ...?_trackedKeysByUid[cleanUid],
      ...fromIndex,
      ...fromAdapter,
    };
  }

  Future<void> _deleteCorruptOrInvalid(String cleanUid, String key) async {
    _memoryCache.remove(key);
    final tracked = _trackedKeysByUid[cleanUid];
    if (tracked != null && tracked.remove(key)) {
      await _persistUidIndex(cleanUid, tracked);
    }
    await _adapter.delete(key);
  }

  Future<Set<String>> _readUidIndex(String cleanUid) async {
    final raw = await _adapter.read(_indexKey(cleanUid));
    if (raw == null || raw.trim().isEmpty) return <String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<String>()
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toSet();
      }
    } catch (_) {
      // Ignore corrupt index safely
    }
    return <String>{};
  }

  Future<void> _persistUidIndex(String cleanUid, Set<String> keys) async {
    final idxKey = _indexKey(cleanUid);
    if (keys.isEmpty) {
      await _adapter.delete(idxKey);
      return;
    }
    final sorted = keys.toList()..sort();
    await _adapter.write(key: idxKey, value: jsonEncode(sorted));
  }

  static VersionedDraftRecord? _tryDecodeRecord(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return VersionedDraftRecord.tryFromEnvelopeMap(
        Map<String, dynamic>.from(decoded),
      );
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic> _deepCloneJsonMap(Map<String, dynamic> source) {
    final decoded = jsonDecode(jsonEncode(source));
    return Map<String, dynamic>.from(decoded as Map);
  }
}

/// Cancellation token for debounced / superseded search index queries (`X04.05`).
class SearchCancellationToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() {
    _cancelled = true;
  }
}

/// Authorized searchable document entry scoped strictly to `(uid, scope, id)`.
class IndexedSearchDocument {
  final String uid;
  final String scope;
  final String id;
  final String title;
  final String subtitle;
  final List<String> tags;
  final String targetRoute;
  final DateTime updatedAtUtc;

  const IndexedSearchDocument({
    required this.uid,
    required this.scope,
    required this.id,
    required this.title,
    this.subtitle = '',
    this.tags = const <String>[],
    required this.targetRoute,
    required this.updatedAtUtc,
  });
}

class SearchIndexPage {
  final List<IndexedSearchDocument> items;
  final int totalMatched;
  final int offset;
  final int limit;
  final bool cancelled;

  const SearchIndexPage({
    required this.items,
    required this.totalMatched,
    required this.offset,
    required this.limit,
    this.cancelled = false,
  });

  bool get hasMore => offset + items.length < totalMatched;
}

class _IndexedEntry {
  final IndexedSearchDocument doc;
  final String normalizedTitle;
  final String normalizedCombined;

  const _IndexedEntry({
    required this.doc,
    required this.normalizedTitle,
    required this.normalizedCombined,
  });
}

/// Pure-Dart UID-scoped, Vietnamese-normalized search index over authorized
/// non-sensitive fields (`X04.05`).
class UidScopedSearchIndex {
  final Map<String, Map<String, _IndexedEntry>> _entriesByUid =
      <String, Map<String, _IndexedEntry>>{};

  static String _compoundId(String scope, String id) => '$scope::$id';

  /// Indexes only authorized metadata fields. Throws [DraftSecurityException]
  /// if [metadataForValidation] contains any denylisted secret/credential field.
  void upsert(
    IndexedSearchDocument doc, {
    Map<String, dynamic>? metadataForValidation,
  }) {
    if (doc.uid.trim().isEmpty ||
        doc.scope.trim().isEmpty ||
        doc.id.trim().isEmpty) {
      throw ArgumentError('uid, scope, and id must be non-empty.');
    }
    if (metadataForValidation != null) {
      final forbidden = SensitiveDraftGuard.findForbiddenKeyPaths(
        metadataForValidation,
      );
      if (forbidden.isNotEmpty) {
        throw DraftSecurityException(
          code: 'UNAUTHORIZED_SEARCH_INDEX_FIELD',
          message: 'Refused to index denylisted sensitive metadata fields.',
          blockedFields: forbidden,
        );
      }
    }

    final normTitle = VietnameseTextNormalizer.normalize(doc.title);
    final normSub = VietnameseTextNormalizer.normalize(doc.subtitle);
    final normTags = doc.tags
        .map(VietnameseTextNormalizer.normalize)
        .where((e) => e.isNotEmpty)
        .join(' ');
    final combined = '$normTitle $normSub $normTags'.trim();

    final bucket = _entriesByUid.putIfAbsent(
      doc.uid,
      () => <String, _IndexedEntry>{},
    );
    bucket[_compoundId(doc.scope, doc.id)] = _IndexedEntry(
      doc: doc,
      normalizedTitle: normTitle,
      normalizedCombined: combined,
    );
  }

  void remove({
    required String uid,
    required String scope,
    required String id,
  }) {
    final bucket = _entriesByUid[uid];
    if (bucket == null) return;
    bucket.remove(_compoundId(scope, id));
    if (bucket.isEmpty) {
      _entriesByUid.remove(uid);
    }
  }

  void invalidateScope({required String uid, required String scope}) {
    final bucket = _entriesByUid[uid];
    if (bucket == null) return;
    bucket.removeWhere((_, entry) => entry.doc.scope == scope);
    if (bucket.isEmpty) {
      _entriesByUid.remove(uid);
    }
  }

  void clearUser(String uid) {
    _entriesByUid.remove(uid);
  }

  int countForUser(String uid) => _entriesByUid[uid]?.length ?? 0;

  /// Searches documents strictly within [uid] (and optional [scope]) using
  /// accent-insensitive Vietnamese normalization and deterministic pagination.
  SearchIndexPage search({
    required String uid,
    required String query,
    String? scope,
    int offset = 0,
    int limit = 20,
    SearchCancellationToken? cancellationToken,
  }) {
    final safeOffset = offset < 0 ? 0 : offset;
    final safeLimit = limit <= 0 ? 20 : limit;
    if (cancellationToken?.isCancelled ?? false) {
      return SearchIndexPage(
        items: const <IndexedSearchDocument>[],
        totalMatched: 0,
        offset: safeOffset,
        limit: safeLimit,
        cancelled: true,
      );
    }

    final bucket = _entriesByUid[uid];
    if (bucket == null || bucket.isEmpty) {
      return SearchIndexPage(
        items: const <IndexedSearchDocument>[],
        totalMatched: 0,
        offset: safeOffset,
        limit: safeLimit,
      );
    }

    final tokens = VietnameseTextNormalizer.tokenize(query);
    final normalizedQuery = tokens.join(' ');
    final scored = <({IndexedSearchDocument doc, int score})>[];

    for (final entry in bucket.values) {
      if (cancellationToken?.isCancelled ?? false) {
        return SearchIndexPage(
          items: const <IndexedSearchDocument>[],
          totalMatched: 0,
          offset: safeOffset,
          limit: safeLimit,
          cancelled: true,
        );
      }
      if (scope != null && entry.doc.scope != scope) continue;

      if (tokens.isEmpty) {
        scored.add((doc: entry.doc, score: 1));
        continue;
      }

      var allMatched = true;
      var score = 0;
      for (final t in tokens) {
        if (entry.normalizedTitle.contains(t)) {
          score += 20;
        } else if (entry.normalizedCombined.contains(t)) {
          score += 10;
        } else {
          allMatched = false;
          break;
        }
      }
      if (!allMatched) continue;
      if (entry.normalizedTitle == normalizedQuery) {
        score += 100;
      } else if (entry.normalizedTitle.startsWith(normalizedQuery)) {
        score += 50;
      }
      scored.add((doc: entry.doc, score: score));
    }

    scored.sort((a, b) {
      final scoreCmp = b.score.compareTo(a.score);
      if (scoreCmp != 0) return scoreCmp;
      final timeCmp = b.doc.updatedAtUtc.compareTo(a.doc.updatedAtUtc);
      if (timeCmp != 0) return timeCmp;
      return a.doc.id.compareTo(b.doc.id);
    });

    final total = scored.length;
    if (safeOffset >= total) {
      return SearchIndexPage(
        items: const <IndexedSearchDocument>[],
        totalMatched: total,
        offset: safeOffset,
        limit: safeLimit,
      );
    }
    final end = (safeOffset + safeLimit) > total
        ? total
        : (safeOffset + safeLimit);
    return SearchIndexPage(
      items: scored
          .sublist(safeOffset, end)
          .map((e) => e.doc)
          .toList(growable: false),
      totalMatched: total,
      offset: safeOffset,
      limit: safeLimit,
    );
  }
}
