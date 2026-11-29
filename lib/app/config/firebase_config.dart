import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../../firebase_options.dart';

/// Storage classification used by local cache eviction sweeps (`X04.03`).
///
/// Only [regenerableCache] entries may be evicted under storage pressure;
/// user drafts, pending offline outbox mutations, cryptographic keys, and
/// quarantine slots are strictly preserved.
enum LocalCacheStorageClass {
  regenerableCache,
  userDraft,
  offlineOutbox,
  securityKeys,
  quarantine,
}

/// Immutable boundary specification describing LifeOS local cache limits and
/// eviction safety rules (`X04.03`).
class LocalCacheBoundarySpec {
  final int localCacheMaxBytes;
  final int firestorePersistenceCacheMaxBytes;
  final bool persistenceEnabled;
  final Set<String> evictableCategories;
  final Set<String> protectedNonEvictableCategories;

  const LocalCacheBoundarySpec({
    required this.localCacheMaxBytes,
    required this.firestorePersistenceCacheMaxBytes,
    required this.persistenceEnabled,
    required this.evictableCategories,
    required this.protectedNonEvictableCategories,
  });

  /// True only when both total local cache and Firestore persistence bounds are
  /// strictly positive, finite (never [Settings.CACHE_SIZE_UNLIMITED]), and
  /// `<= 100 MB`.
  bool get isBounded =>
      localCacheMaxBytes > 0 &&
      localCacheMaxBytes != Settings.CACHE_SIZE_UNLIMITED &&
      localCacheMaxBytes <= FirebaseConfig.localCacheMaxBytes &&
      firestorePersistenceCacheMaxBytes > 0 &&
      firestorePersistenceCacheMaxBytes != Settings.CACHE_SIZE_UNLIMITED &&
      firestorePersistenceCacheMaxBytes <=
          FirebaseConfig.maxFirestoreCacheSizeBytes;

  bool isWithinMaxBound(int currentBytes) =>
      currentBytes >= 0 && currentBytes <= localCacheMaxBytes;

  /// Fail-closed eviction guard: returns `true` ONLY for explicitly declared
  /// regenerable cache categories, and NEVER for drafts, outbox queues, vault
  /// keys, deletion markers, or legacy quarantine stores.
  bool canEvictCategory(String categoryOrKey) {
    final normalized = categoryOrKey.trim().toLowerCase();
    if (normalized.isEmpty) return false;
    if (protectedNonEvictableCategories.contains(normalized)) {
      return false;
    }
    for (final protectedPrefix in _protectedKeyPrefixes) {
      if (normalized.startsWith(protectedPrefix) ||
          normalized.contains(protectedPrefix)) {
        return false;
      }
    }
    return evictableCategories.contains(normalized);
  }

  static const List<String> _protectedKeyPrefixes = <String>[
    'offline_outbox',
    'outbox_',
    'local_draft',
    'draft_',
    'vault_',
    'sepay_',
    '__losv_',
    'sec_',
    'lifeos_pending_local_deletion',
    'lifeos_personal_alarms_legacy_quarantine',
    'lifeos_personal_alarms_v2',
  ];
}

/// Firebase App Check client provider strategy resolved per build mode,
/// distribution channel (`play` vs `github` sideload), and platform (`SEC-005`).
enum AppCheckProviderKind {
  playIntegrity,
  debug,
  appAttest,
  recaptchaEnterprise,
  disabledForUnsupportedChannel,
}

/// Pure-Dart client policy for Firebase App Check (`SEC-005`).
///
/// Truthfully declares [isClientSdkIntegrated] = `false` while `firebase_app_check`
/// and Firebase Console Play Integrity registration remain gated on Owner approval
/// (`SEC-005 EXTERNAL`), and aligns `github` sideload APK builds with backend
/// `LIFEOS_ENFORCE_APP_CHECK` (`functions/src/requestGuards.ts`).
class AppCheckClientPolicy {
  /// Truthful flag: `firebase_app_check` is NOT yet integrated in `pubspec.yaml`
  /// or registered on Firebase Console (`SEC-005 EXTERNAL`).
  static const bool defaultIsClientSdkIntegrated = false;

  /// Environment flag controlling Gen 2 Callable enforcement in `functions/src/requestGuards.ts`.
  static const String backendEnforcementEnvFlag = 'LIFEOS_ENFORCE_APP_CHECK';

  final AppCheckProviderKind providerKind;
  final bool isClientSdkIntegrated;
  final bool isReleaseBuild;
  final bool isWeb;
  final TargetPlatform targetPlatform;
  final String distributionChannel;
  final bool useEmulator;
  final String reasonVi;

  const AppCheckClientPolicy({
    required this.providerKind,
    this.isClientSdkIntegrated = defaultIsClientSdkIntegrated,
    required this.isReleaseBuild,
    required this.isWeb,
    required this.targetPlatform,
    required this.distributionChannel,
    required this.useEmulator,
    required this.reasonVi,
  });

  bool get isSupportedChannel =>
      providerKind != AppCheckProviderKind.disabledForUnsupportedChannel;

  bool get isDebugProvider => providerKind == AppCheckProviderKind.debug;

  bool get isEnforcementActiveOnClient =>
      isClientSdkIntegrated && isSupportedChannel;

  bool get supportsStrictBackendEnforcement =>
      isSupportedChannel && !isDebugProvider;

  static String _normalizeDistributionChannel({
    String? distributionFlavor,
    bool? enableGithubOta,
  }) {
    final explicitFlavor = (distributionFlavor ?? '').trim().toLowerCase();
    if (explicitFlavor.isNotEmpty) {
      return explicitFlavor;
    }
    if (enableGithubOta != null) {
      return enableGithubOta ? 'github' : 'play';
    }
    const envFlavor = String.fromEnvironment(
      'DISTRIBUTION_FLAVOR',
      defaultValue: '',
    );
    final normalizedEnvFlavor = envFlavor.trim().toLowerCase();
    if (normalizedEnvFlavor.isNotEmpty) {
      return normalizedEnvFlavor;
    }
    const envEnableGithubOta = bool.fromEnvironment(
      'ENABLE_GITHUB_OTA',
      defaultValue: true,
    );
    return envEnableGithubOta ? 'github' : 'play';
  }

  /// Resolves the deterministic client App Check policy for the given build & platform.
  ///
  /// Security guarantees:
  /// - Release builds NEVER select [AppCheckProviderKind.debug] (even if `useEmulator: true`).
  /// - `play` release Android builds resolve to [AppCheckProviderKind.playIntegrity].
  /// - `github` sideload release builds resolve to
  ///   [AppCheckProviderKind.disabledForUnsupportedChannel] so sideload users are
  ///   never falsely locked out when backend syncs `LIFEOS_ENFORCE_APP_CHECK`.
  /// - Web builds resolve to [AppCheckProviderKind.recaptchaEnterprise] (or
  ///   [AppCheckProviderKind.debug] only in non-release local emulator mode).
  /// - Non-release debug / local emulator builds resolve to [AppCheckProviderKind.debug].
  static AppCheckClientPolicy resolve({
    bool isReleaseBuild = kReleaseMode,
    bool isWeb = kIsWeb,
    TargetPlatform? targetPlatform,
    String? distributionFlavor,
    bool? enableGithubOta,
    bool useEmulator = false,
  }) {
    final platform = targetPlatform ?? defaultTargetPlatform;
    final channel = isWeb
        ? 'web'
        : _normalizeDistributionChannel(
            distributionFlavor: distributionFlavor,
            enableGithubOta: enableGithubOta,
          );

    if (!isReleaseBuild) {
      if (isWeb && !useEmulator) {
        return AppCheckClientPolicy(
          providerKind: AppCheckProviderKind.recaptchaEnterprise,
          isClientSdkIntegrated: defaultIsClientSdkIntegrated,
          isReleaseBuild: isReleaseBuild,
          isWeb: isWeb,
          targetPlatform: platform,
          distributionChannel: channel,
          useEmulator: useEmulator,
          reasonVi:
              'Web sử dụng reCAPTCHA Enterprise (đang chờ tích hợp firebase_app_check & site key).',
        );
      }
      return AppCheckClientPolicy(
        providerKind: AppCheckProviderKind.debug,
        isClientSdkIntegrated: defaultIsClientSdkIntegrated,
        isReleaseBuild: isReleaseBuild,
        isWeb: isWeb,
        targetPlatform: platform,
        distributionChannel: channel,
        useEmulator: useEmulator,
        reasonVi: useEmulator
            ? 'Môi trường Firebase Emulator cục bộ sử dụng App Check debug provider.'
            : 'Bản Debug sử dụng App Check debug provider (tuyệt đối cấm trên bản Release).',
      );
    }

    // Release builds NEVER permit debug provider even if useEmulator is erroneously set.
    if (isWeb) {
      return AppCheckClientPolicy(
        providerKind: AppCheckProviderKind.recaptchaEnterprise,
        isClientSdkIntegrated: defaultIsClientSdkIntegrated,
        isReleaseBuild: isReleaseBuild,
        isWeb: isWeb,
        targetPlatform: platform,
        distributionChannel: channel,
        useEmulator: false,
        reasonVi:
            'Web Release sử dụng reCAPTCHA Enterprise (đang chờ tích hợp firebase_app_check & kích hoạt $backendEnforcementEnvFlag).',
      );
    }

    if (platform == TargetPlatform.iOS || platform == TargetPlatform.macOS) {
      return AppCheckClientPolicy(
        providerKind: AppCheckProviderKind.appAttest,
        isClientSdkIntegrated: defaultIsClientSdkIntegrated,
        isReleaseBuild: isReleaseBuild,
        isWeb: isWeb,
        targetPlatform: platform,
        distributionChannel: channel,
        useEmulator: false,
        reasonVi:
            'Apple Release sử dụng App Attest (đang chờ tích hợp firebase_app_check).',
      );
    }

    if (platform == TargetPlatform.android) {
      if (channel == 'play') {
        return AppCheckClientPolicy(
          providerKind: AppCheckProviderKind.playIntegrity,
          isClientSdkIntegrated: defaultIsClientSdkIntegrated,
          isReleaseBuild: isReleaseBuild,
          isWeb: isWeb,
          targetPlatform: platform,
          distributionChannel: channel,
          useEmulator: false,
          reasonVi:
              'Google Play Release sử dụng Play Integrity (đang chờ Owner phê duyệt SEC-005 EXTERNAL & đồng bộ $backendEnforcementEnvFlag).',
        );
      }

      return AppCheckClientPolicy(
        providerKind: AppCheckProviderKind.disabledForUnsupportedChannel,
        isClientSdkIntegrated: defaultIsClientSdkIntegrated,
        isReleaseBuild: isReleaseBuild,
        isWeb: isWeb,
        targetPlatform: platform,
        distributionChannel: channel,
        useEmulator: false,
        reasonVi:
            'Kênh sideload ($channel) ngoài Google Play tắt Play Integrity để không khóa oan người dùng và đồng bộ cờ $backendEnforcementEnvFlag ở backend.',
      );
    }

    return AppCheckClientPolicy(
      providerKind: AppCheckProviderKind.disabledForUnsupportedChannel,
      isClientSdkIntegrated: defaultIsClientSdkIntegrated,
      isReleaseBuild: isReleaseBuild,
      isWeb: isWeb,
      targetPlatform: platform,
      distributionChannel: channel,
      useEmulator: false,
      reasonVi:
          'Nền tảng ${platform.name} chưa có attestation provider được hỗ trợ.',
    );
  }
}

abstract final class FirebaseConfig {
  static const bool useEmulatorFlag = bool.fromEnvironment(
    'USE_FIREBASE_EMULATOR',
    defaultValue: false,
  );

  static const String emulatorHostOverride = String.fromEnvironment(
    'FIREBASE_EMULATOR_HOST',
    defaultValue: '',
  );

  /// Official Web OAuth 2.0 Client ID (`client_type: 3`) provisioned by Firebase Authentication
  /// for `life-os-vn-2026`. Used as `serverClientId` on Android/iOS so Play Services Credential
  /// Manager returns a verified `idToken` for both Firebase Auth & Google Calendar API v3.
  static const String defaultGoogleWebClientId =
      '913180533540-0guqo9do0n0varqhfstc7hae2g84c6dt.apps.googleusercontent.com';

  /// Official iOS OAuth 2.0 Client ID (`client_type: 2`) from `GoogleService-Info.plist`.
  static const String defaultGoogleIosClientId =
      '913180533540-3drd28gcsvh57175vg1d5h2qkhan5qg3.apps.googleusercontent.com';

  static const String _envGoogleWebClientId = String.fromEnvironment(
    'GOOGLE_WEB_CLIENT_ID',
    defaultValue: defaultGoogleWebClientId,
  );

  static String get googleWebClientId => _envGoogleWebClientId.isNotEmpty
      ? _envGoogleWebClientId
      : defaultGoogleWebClientId;

  static Future<void>? _googleSignInInitFuture;

  static bool get isGoogleSignInInitialized => _googleSignInInitFuture != null;

  /// Ensures `GoogleSignIn.instance.initialize` runs at most once per app lifecycle
  /// with unified `serverClientId` (and `clientId` on iOS) across Auth and Calendar.
  static Future<void> ensureGoogleSignInInitialized() {
    return _googleSignInInitFuture ??= GoogleSignIn.instance.initialize(
      clientId: (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS)
          ? defaultGoogleIosClientId
          : null,
      serverClientId: googleWebClientId,
    );
  }

  /// F20 / OPS-01: Production builds NEVER probe local ports or silently fall back to Firebase Emulator.
  /// Emulator is used ONLY when explicitly requested in non-release builds (`--dart-define=USE_FIREBASE_EMULATOR=true`
  /// or explicit `demo-*` test project).
  static bool canUseEmulatorFor({
    required bool isReleaseBuild,
    required bool explicitEmulatorFlag,
    required String projectId,
  }) {
    if (isReleaseBuild) return false;
    return explicitEmulatorFlag || projectId.startsWith('demo-');
  }

  static bool get shouldUseEmulator => canUseEmulatorFor(
    isReleaseBuild: kReleaseMode,
    explicitEmulatorFlag: useEmulatorFlag,
    projectId: DefaultFirebaseOptions.currentPlatform.projectId,
  );

  static bool get isCloudProduction => !shouldUseEmulator;

  /// Resolved Firebase App Check client policy for the current build/channel (`SEC-005`).
  static AppCheckClientPolicy get appCheckPolicy =>
      AppCheckClientPolicy.resolve(
        isReleaseBuild: kReleaseMode,
        isWeb: kIsWeb,
        targetPlatform: defaultTargetPlatform,
        useEmulator: shouldUseEmulator,
      );

  static String get resolvedEmulatorHost {
    if (emulatorHostOverride.isNotEmpty) return emulatorHostOverride;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return '10.0.2.2';
    }
    return '127.0.0.1';
  }

  /// Hard upper bound (100 MB) for bounded local regenerable caches and
  /// Firestore offline persistence (`X04.03`, `DATA-04`).
  static const int localCacheMaxBytes = 100 * 1024 * 1024;

  /// Bounded Firestore local offline persistence cache limit (100 MB).
  ///
  /// Bounds local cache growth while retaining persistent offline writes across
  /// app restarts without calling `clearPersistence()` on account switches,
  /// preventing unsynced writes from being discarded.
  static const int maxFirestoreCacheSizeBytes = localCacheMaxBytes;

  static const Settings firestoreSettings = Settings(
    persistenceEnabled: true,
    cacheSizeBytes: maxFirestoreCacheSizeBytes,
  );

  /// Declarative local cache boundary policy (`X04.03`):
  /// evicts ONLY regenerable caches while protecting user drafts, offline
  /// outbox mutations, cryptographic keys, and legacy quarantine slots.
  static const LocalCacheBoundarySpec localCacheBoundaryPolicy =
      LocalCacheBoundarySpec(
        localCacheMaxBytes: localCacheMaxBytes,
        firestorePersistenceCacheMaxBytes: maxFirestoreCacheSizeBytes,
        persistenceEnabled: true,
        evictableCategories: <String>{
          'firestore_persistence_cache',
          'read_query_snapshots',
          'regenerable_search_index',
          'regenerable_thumbnails',
          'ephemeral_ui_cache',
        },
        protectedNonEvictableCategories: <String>{
          'offline_outbox',
          'local_drafts',
          'vault_encryption_keys',
          'pending_deletion_markers',
          'legacy_alarm_quarantine',
          'personal_alarms_scoped_store',
        },
      );

  /// Validates and describes local cache bounds (`<= 100 MB`, never
  /// [Settings.CACHE_SIZE_UNLIMITED]) along with non-evictable store guards.
  static LocalCacheBoundarySpec describeLocalCacheBoundary({
    int? overrideMaxBytes,
  }) {
    final bound = overrideMaxBytes ?? localCacheMaxBytes;
    if (bound == Settings.CACHE_SIZE_UNLIMITED ||
        bound <= 0 ||
        bound > localCacheMaxBytes) {
      throw ArgumentError.value(
        overrideMaxBytes,
        'overrideMaxBytes',
        'Local cache bound must be within 1..$localCacheMaxBytes bytes (never CACHE_SIZE_UNLIMITED).',
      );
    }
    return LocalCacheBoundarySpec(
      localCacheMaxBytes: bound,
      firestorePersistenceCacheMaxBytes: bound < maxFirestoreCacheSizeBytes
          ? bound
          : maxFirestoreCacheSizeBytes,
      persistenceEnabled: firestoreSettings.persistenceEnabled ?? true,
      evictableCategories: localCacheBoundaryPolicy.evictableCategories,
      protectedNonEvictableCategories:
          localCacheBoundaryPolicy.protectedNonEvictableCategories,
    );
  }

  /// Returns `true` ONLY when [storageClass] represents regenerable cache.
  static bool isEvictableLocalStore(LocalCacheStorageClass storageClass) =>
      storageClass == LocalCacheStorageClass.regenerableCache;

  /// Returns `true` when [storeKeyOrCategory] MUST NOT be deleted by local
  /// cache eviction (drafts, offline outbox, vault keys, quarantine).
  static bool shouldPreserveAcrossCacheEviction(String storeKeyOrCategory) =>
      !localCacheBoundaryPolicy.canEvictCategory(storeKeyOrCategory);

  static Future<void> initialize() async {
    final options = DefaultFirebaseOptions.currentPlatform;
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(options: options);
    }

    if (shouldUseEmulator) {
      final host = resolvedEmulatorHost;
      await FirebaseAuth.instance.useAuthEmulator(host, 9199);
      FirebaseFirestore.instance.useFirestoreEmulator(host, 8188);
    }

    // Deliver password-reset & email-verification emails in Vietnamese
    try {
      await FirebaseAuth.instance.setLanguageCode('vi');
    } catch (_) {}

    FirebaseFirestore.instance.settings = firestoreSettings;
  }
}
