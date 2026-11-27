import 'package:equatable/equatable.dart';

/// Supported compile-time/runtime distribution channels for LifeOS.
enum AppDistributionChannel {
  github,
  play;

  static AppDistributionChannel fromWire(String? raw) {
    final normalized = raw?.trim().toLowerCase() ?? '';
    return switch (normalized) {
      'github' => AppDistributionChannel.github,
      // Fail-closed: unknown or play channel never enables third-party OTA.
      _ => AppDistributionChannel.play,
    };
  }
}

/// Strict SemVer 2.0.0 (`major.minor.patch[-prerelease][+build]`) value object
/// with fail-closed parsing and independent `build` (`versionCode`) metadata.
class SemanticAppVersion extends Equatable
    implements Comparable<SemanticAppVersion> {
  final int major;
  final int minor;
  final int patch;
  final int build;
  final List<String> preReleaseIdentifiers;

  const SemanticAppVersion({
    required this.major,
    required this.minor,
    required this.patch,
    this.build = 0,
    this.preReleaseIdentifiers = const <String>[],
  });

  static final RegExp _numericCorePart = RegExp(r'^(?:0|[1-9][0-9]*)$');
  static final RegExp _digitsOnly = RegExp(r'^[0-9]+$');
  static final RegExp _preReleaseToken = RegExp(r'^[0-9A-Za-z-]+$');
  static final RegExp _buildMetaToken = RegExp(r'^[0-9A-Za-z-]+$');

  bool get isPreRelease => preReleaseIdentifiers.isNotEmpty;

  String? get preReleaseLabel =>
      preReleaseIdentifiers.isEmpty ? null : preReleaseIdentifiers.join('.');

  /// Attempts strict parsing. Returns `null` on empty, negative, incomplete
  /// (`3.27`), non-numeric (`abc`), or malformed pre-release/build inputs.
  static SemanticAppVersion? tryParse(String raw, {int fallbackBuild = 0}) {
    if (fallbackBuild < 0) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty || RegExp(r'\s').hasMatch(trimmed)) {
      return null;
    }

    var withoutPrefix = trimmed;
    if (withoutPrefix.startsWith('v') || withoutPrefix.startsWith('V')) {
      withoutPrefix = withoutPrefix.substring(1);
    }
    if (withoutPrefix.isEmpty) return null;

    // Split optional `+buildMetadata` (at most one `+`).
    final plusIndex = withoutPrefix.indexOf('+');
    var parsedBuild = fallbackBuild;
    String mainPart = withoutPrefix;
    if (plusIndex >= 0) {
      mainPart = withoutPrefix.substring(0, plusIndex);
      final buildRaw = withoutPrefix.substring(plusIndex + 1);
      if (buildRaw.isEmpty ||
          buildRaw.contains('+') ||
          buildRaw.startsWith('-')) {
        return null;
      }
      final buildSegments = buildRaw.split('.');
      if (buildSegments.any(
        (seg) => seg.isEmpty || !_buildMetaToken.hasMatch(seg),
      )) {
        return null;
      }
      if (buildSegments.length == 1 && _digitsOnly.hasMatch(buildSegments[0])) {
        final maybeBuild = int.tryParse(buildSegments[0]);
        if (maybeBuild == null || maybeBuild < 0) {
          return null;
        }
        parsedBuild = maybeBuild;
      }
    }

    if (mainPart.isEmpty) return null;

    // Split optional `-prerelease` (first `-` separates core from prerelease).
    final dashIndex = mainPart.indexOf('-');
    final corePart = dashIndex >= 0
        ? mainPart.substring(0, dashIndex)
        : mainPart;
    final preReleaseIds = <String>[];
    if (dashIndex >= 0) {
      final preRaw = mainPart.substring(dashIndex + 1);
      if (preRaw.isEmpty) return null;
      final segments = preRaw.split('.');
      for (final seg in segments) {
        if (seg.isEmpty || !_preReleaseToken.hasMatch(seg)) {
          return null;
        }
        // SemVer 2.0.0: numeric pre-release identifiers MUST NOT include leading zeroes.
        if (_digitsOnly.hasMatch(seg) &&
            seg.length > 1 &&
            seg.startsWith('0')) {
          return null;
        }
        preReleaseIds.add(seg);
      }
    }

    final coreSegments = corePart.split('.');
    if (coreSegments.length != 3) {
      return null;
    }
    for (final seg in coreSegments) {
      if (!_numericCorePart.hasMatch(seg)) {
        return null;
      }
    }

    final major = int.tryParse(coreSegments[0]);
    final minor = int.tryParse(coreSegments[1]);
    final patch = int.tryParse(coreSegments[2]);
    if (major == null || minor == null || patch == null) {
      return null;
    }
    if (major < 0 || minor < 0 || patch < 0) {
      return null;
    }

    return SemanticAppVersion(
      major: major,
      minor: minor,
      patch: patch,
      build: parsedBuild,
      preReleaseIdentifiers: List<String>.unmodifiable(preReleaseIds),
    );
  }

  /// Parses strict SemVer and throws [FormatException] when malformed (fail-closed).
  factory SemanticAppVersion.parse(String raw, {int fallbackBuild = 0}) {
    final parsed = tryParse(raw, fallbackBuild: fallbackBuild);
    if (parsed == null) {
      throw const FormatException('Invalid semantic version string');
    }
    return parsed;
  }

  /// Compares `major.minor.patch[-prerelease]` strictly according to SemVer 2.0.0.
  /// Build metadata (`build`) does NOT affect SemVer precedence.
  int compareSemVer(SemanticAppVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);

    final aEmpty = preReleaseIdentifiers.isEmpty;
    final bEmpty = other.preReleaseIdentifiers.isEmpty;
    if (aEmpty && bEmpty) return 0;
    // Normal version has higher precedence than pre-release (`3.28.0 > 3.28.0-rc.1`).
    if (aEmpty) return 1;
    if (bEmpty) return -1;

    final minLen =
        preReleaseIdentifiers.length < other.preReleaseIdentifiers.length
        ? preReleaseIdentifiers.length
        : other.preReleaseIdentifiers.length;

    for (var i = 0; i < minLen; i++) {
      final a = preReleaseIdentifiers[i];
      final b = other.preReleaseIdentifiers[i];
      if (a == b) continue;

      final aIsNum = _digitsOnly.hasMatch(a);
      final bIsNum = _digitsOnly.hasMatch(b);
      if (aIsNum && bIsNum) {
        final aNum = int.parse(a);
        final bNum = int.parse(b);
        return aNum.compareTo(bNum);
      }
      // Numeric identifiers always have lower precedence than non-numeric.
      if (aIsNum) return -1;
      if (bIsNum) return 1;
      return a.compareTo(b);
    }

    return preReleaseIdentifiers.length.compareTo(
      other.preReleaseIdentifiers.length,
    );
  }

  @override
  int compareTo(SemanticAppVersion other) {
    final semCmp = compareSemVer(other);
    if (semCmp != 0) return semCmp;
    return build.compareTo(other.build);
  }

  bool isNewerThan(SemanticAppVersion other) => compareTo(other) > 0;

  bool isOlderThanCore(SemanticAppVersion minSupported) {
    return compareSemVer(minSupported) < 0;
  }

  String get coreAndPreRelease => preReleaseIdentifiers.isEmpty
      ? '$major.$minor.$patch'
      : '$major.$minor.$patch-${preReleaseIdentifiers.join('.')}';

  String get formatted =>
      build > 0 ? '$coreAndPreRelease+$build' : coreAndPreRelease;

  @override
  List<Object?> get props => [
    major,
    minor,
    patch,
    build,
    preReleaseIdentifiers,
  ];
}

enum AppVersionComparisonOutcome {
  upToDate,
  updateAvailable,
  downgradeRejected,
  invalidVersionRejected,
}

/// Independent SemVer + integer `versionCode` evaluator (fail-closed).
class AppVersionComparisonResult extends Equatable {
  final AppVersionComparisonOutcome outcome;
  final SemanticAppVersion? currentSemVer;
  final SemanticAppVersion? remoteSemVer;
  final int currentVersionCode;
  final int remoteVersionCode;
  final bool isForceUpdate;
  final String? rejectionCode;

  const AppVersionComparisonResult({
    required this.outcome,
    required this.currentSemVer,
    required this.remoteSemVer,
    required this.currentVersionCode,
    required this.remoteVersionCode,
    required this.isForceUpdate,
    this.rejectionCode,
  });

  bool get hasUpdate => outcome == AppVersionComparisonOutcome.updateAvailable;

  bool get isDowngrade =>
      outcome == AppVersionComparisonOutcome.downgradeRejected;

  bool get isInvalid =>
      outcome == AppVersionComparisonOutcome.invalidVersionRejected;

  @override
  List<Object?> get props => [
    outcome,
    currentSemVer,
    remoteSemVer,
    currentVersionCode,
    remoteVersionCode,
    isForceUpdate,
    rejectionCode,
  ];
}

abstract final class AppVersionComparator {
  /// Compares installed `(versionName, versionCode)` vs remote
  /// `(remoteVersionName, remoteVersionCode)` independently.
  ///
  /// Rejects fail-closed when:
  /// - Either SemVer is empty/malformed/negative.
  /// - Either `versionCode` is negative (`< 0`), or `currentVersionCode == 0` when required.
  /// - `remoteSemVer < currentSemVer` (SemVer downgrade).
  /// - `remoteVersionCode > 0 && currentVersionCode > 0 && remoteVersionCode < currentVersionCode` (versionCode downgrade).
  static AppVersionComparisonResult evaluate({
    required String currentVersionName,
    required int currentVersionCode,
    required String remoteVersionName,
    required int remoteVersionCode,
    String minSupportedVersion = '1.0.0',
    bool requirePositiveVersionCodeForInstall = false,
  }) {
    if (currentVersionCode < 0 || remoteVersionCode < 0) {
      return AppVersionComparisonResult(
        outcome: AppVersionComparisonOutcome.invalidVersionRejected,
        currentSemVer: null,
        remoteSemVer: null,
        currentVersionCode: currentVersionCode,
        remoteVersionCode: remoteVersionCode,
        isForceUpdate: false,
        rejectionCode: 'OTA_INVALID_VERSION',
      );
    }

    final currentSem = SemanticAppVersion.tryParse(
      currentVersionName,
      fallbackBuild: currentVersionCode,
    );
    final remoteSem = SemanticAppVersion.tryParse(
      remoteVersionName,
      fallbackBuild: remoteVersionCode,
    );

    if (currentSem == null || remoteSem == null) {
      return AppVersionComparisonResult(
        outcome: AppVersionComparisonOutcome.invalidVersionRejected,
        currentSemVer: currentSem,
        remoteSemVer: remoteSem,
        currentVersionCode: currentVersionCode,
        remoteVersionCode: remoteVersionCode,
        isForceUpdate: false,
        rejectionCode: 'OTA_INVALID_VERSION',
      );
    }

    if (requirePositiveVersionCodeForInstall &&
        (currentVersionCode <= 0 || remoteVersionCode <= 0)) {
      return AppVersionComparisonResult(
        outcome: AppVersionComparisonOutcome.invalidVersionRejected,
        currentSemVer: currentSem,
        remoteSemVer: remoteSem,
        currentVersionCode: currentVersionCode,
        remoteVersionCode: remoteVersionCode,
        isForceUpdate: false,
        rejectionCode: 'OTA_INVALID_VERSION',
      );
    }

    final semCmp = remoteSem.compareSemVer(currentSem);
    if (semCmp < 0) {
      return AppVersionComparisonResult(
        outcome: AppVersionComparisonOutcome.downgradeRejected,
        currentSemVer: currentSem,
        remoteSemVer: remoteSem,
        currentVersionCode: currentVersionCode,
        remoteVersionCode: remoteVersionCode,
        isForceUpdate: false,
        rejectionCode: 'OTA_DOWNGRADE_BLOCKED',
      );
    }

    if (currentVersionCode > 0 &&
        remoteVersionCode > 0 &&
        remoteVersionCode < currentVersionCode) {
      return AppVersionComparisonResult(
        outcome: AppVersionComparisonOutcome.downgradeRejected,
        currentSemVer: currentSem,
        remoteSemVer: remoteSem,
        currentVersionCode: currentVersionCode,
        remoteVersionCode: remoteVersionCode,
        isForceUpdate: false,
        rejectionCode: 'OTA_DOWNGRADE_BLOCKED',
      );
    }

    final isNewerSemVer = semCmp > 0;
    final isNewerVersionCode =
        currentVersionCode > 0 && remoteVersionCode > currentVersionCode;
    final hasUpdate = isNewerSemVer || (semCmp == 0 && isNewerVersionCode);

    final minSem = SemanticAppVersion.tryParse(minSupportedVersion);
    final isForceUpdate =
        hasUpdate && minSem != null && currentSem.compareSemVer(minSem) < 0;

    return AppVersionComparisonResult(
      outcome: hasUpdate
          ? AppVersionComparisonOutcome.updateAvailable
          : AppVersionComparisonOutcome.upToDate,
      currentSemVer: currentSem,
      remoteSemVer: remoteSem,
      currentVersionCode: currentVersionCode,
      remoteVersionCode: remoteVersionCode,
      isForceUpdate: isForceUpdate,
    );
  }
}

/// Pure-Dart sanitizer stripping HTML/script payloads, dangerous URI schemes,
/// untrusted links, and bidirectional/control characters from release notes.
abstract final class AppReleaseSanitizer {
  static final RegExp _dangerousBlockPattern = RegExp(
    r'<\s*(script|style|iframe|object|embed|svg)\b[^>]*>[\s\S]*?<\s*/\s*\1\s*>',
    caseSensitive: false,
  );
  static final RegExp _htmlTagPattern = RegExp(r'<[^>]*>');
  static final RegExp _markdownLinkPattern = RegExp(r'\[([^\]]+)\]\(([^)]+)\)');
  static final RegExp _dangerousSchemePattern = RegExp(
    r'\b(?:javascript|vbscript|data|file|intent)\s*:',
    caseSensitive: false,
  );
  static final RegExp _rawUrlPattern = RegExp(
    r'https?://[^\s<>"\x27\)]+',
    caseSensitive: false,
  );
  static final RegExp _controlAndBidiChars = RegExp(
    r'[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF]',
  );

  static String _decodeBasicHtmlEntities(String input) {
    return input
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");
  }

  static bool _isTrustedDisplayUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || uri.scheme.toLowerCase() != 'https') {
      return false;
    }
    if (uri.userInfo.isNotEmpty) return false;
    final host = uri.host.toLowerCase();
    if (host == 'github.com') {
      return uri.path.startsWith('/danhhoa20005/life-os-superapp/');
    }
    if (host == 'play.google.com') {
      return uri.path == '/store/apps/details' &&
          uri.queryParameters['id'] == 'vn.lifeos.app.life_os';
    }
    return false;
  }

  static String sanitizeLine(String raw, {int maxLength = 220}) {
    if (raw.trim().isEmpty) return '';

    var text = raw.replaceAll(_controlAndBidiChars, '');
    // Decode basic HTML entities first, then strip dangerous blocks & all tags
    // in two passes so entity-encoded `<script>` payloads are neutralized too.
    text = _decodeBasicHtmlEntities(text);
    text = text.replaceAll(_dangerousBlockPattern, ' ');
    text = text.replaceAll(_htmlTagPattern, ' ');
    text = text.replaceAll(_dangerousBlockPattern, ' ');
    text = text.replaceAll(_htmlTagPattern, ' ');
    text = text.replaceAll('<', '').replaceAll('>', '');

    // Sanitize markdown links `[label](url)`: retain safe label, drop link syntax/URLs.
    text = text.replaceAllMapped(_markdownLinkPattern, (match) {
      final label = (match.group(1) ?? '').trim();
      return label;
    });

    // Strip any dangerous pseudo-protocols and untrusted raw URLs.
    text = text.replaceAll(_dangerousSchemePattern, '');
    text = text.replaceAllMapped(_rawUrlPattern, (match) {
      final rawUrl = match.group(0) ?? '';
      return _isTrustedDisplayUrl(rawUrl) ? rawUrl : '';
    });

    text = text
        .replaceAll(RegExp(r'\r?\n+'), ' ')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
    text = text.replaceFirst(RegExp(r'^[-*•#]+\s*'), '').trim();

    if (text.length > maxLength) {
      text = text.substring(0, maxLength).trimRight();
    }
    return text;
  }

  static String sanitizeTitle(
    String? raw, {
    required String fallback,
    int maxLength = 120,
  }) {
    final cleaned = sanitizeLine(raw ?? '', maxLength: maxLength);
    return cleaned.isEmpty ? fallback : cleaned;
  }

  static List<String> sanitizeChangelogLines(
    Iterable<String> rawLines, {
    int maxLines = 8,
    List<String> fallback = const <String>[
      'Cải thiện hiệu năng, bảo mật và trải nghiệm người dùng.',
    ],
  }) {
    final out = <String>[];
    for (final line in rawLines) {
      final cleaned = sanitizeLine(line);
      if (cleaned.isEmpty) continue;
      out.add(cleaned);
      if (out.length >= maxLines) break;
    }
    return out.isEmpty ? fallback : List<String>.unmodifiable(out);
  }

  static List<String> sanitizeMarkdownBody(
    String rawBody, {
    int maxLines = 6,
    List<String> fallback = const <String>[
      'Bản phát hành chính thức mới trên GitHub Releases.',
    ],
  }) {
    if (rawBody.trim().isEmpty) return fallback;
    // Strip multi-line `<script>...</script>` / `<style>...</style>` / `<iframe>` blocks before line splitting.
    final blockCleaned = _decodeBasicHtmlEntities(
      rawBody,
    ).replaceAll(_dangerousBlockPattern, '\n');
    final lines = blockCleaned
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty && !l.startsWith('#'))
        .toList();
    return sanitizeChangelogLines(
      lines,
      maxLines: maxLines,
      fallback: fallback,
    );
  }
}

class AppReleaseManifest extends Equatable {
  static const String defaultExpectedPackageName = 'vn.lifeos.app.life_os';

  final String latestVersion;
  final int latestBuildNumber;
  final String minSupportedVersion;
  final String releaseTitle;
  final List<String> changelog;
  final String? apkDownloadUrl;
  final String htmlReleaseUrl;
  final int? apkSizeBytes;
  final String? apkSha256;
  final DateTime publishedAt;
  final String sourceName;
  final String expectedPackageName;

  const AppReleaseManifest({
    required this.latestVersion,
    required this.latestBuildNumber,
    this.minSupportedVersion = '1.0.0',
    required this.releaseTitle,
    required this.changelog,
    this.apkDownloadUrl,
    required this.htmlReleaseUrl,
    this.apkSizeBytes,
    this.apkSha256,
    required this.publishedAt,
    required this.sourceName,
    this.expectedPackageName = defaultExpectedPackageName,
  });

  SemanticAppVersion? get trySemanticVersion => SemanticAppVersion.tryParse(
    latestVersion,
    fallbackBuild: latestBuildNumber,
  );

  SemanticAppVersion get semanticVersion =>
      SemanticAppVersion.parse(latestVersion, fallbackBuild: latestBuildNumber);

  String? get formattedSizeMb {
    final bytes = apkSizeBytes;
    if (bytes == null || bytes <= 0) return null;
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }

  @override
  List<Object?> get props => [
    latestVersion,
    latestBuildNumber,
    minSupportedVersion,
    releaseTitle,
    changelog,
    apkDownloadUrl,
    htmlReleaseUrl,
    apkSizeBytes,
    apkSha256,
    publishedAt,
    sourceName,
    expectedPackageName,
  ];
}

class AppUpdateCheckResult extends Equatable {
  final String installedVersion;
  final int installedBuildNumber;
  final AppReleaseManifest? manifest;
  final bool hasUpdate;
  final bool isForceUpdate;
  final DateTime checkedAt;
  final AppDistributionChannel distributionChannel;
  final bool isDowngradeBlocked;
  final bool isInvalidVersion;
  final bool isOfflineOrDeferred;

  const AppUpdateCheckResult({
    required this.installedVersion,
    required this.installedBuildNumber,
    this.manifest,
    required this.hasUpdate,
    required this.isForceUpdate,
    required this.checkedAt,
    this.distributionChannel = AppDistributionChannel.github,
    this.isDowngradeBlocked = false,
    this.isInvalidVersion = false,
    this.isOfflineOrDeferred = false,
  });

  bool get isManagedByPlayStore =>
      distributionChannel == AppDistributionChannel.play;

  @override
  List<Object?> get props => [
    installedVersion,
    installedBuildNumber,
    manifest,
    hasUpdate,
    isForceUpdate,
    checkedAt,
    distributionChannel,
    isDowngradeBlocked,
    isInvalidVersion,
    isOfflineOrDeferred,
  ];
}

enum OtaInstallStage {
  downloading,
  verifyingHash,
  launchingInstaller,
  installerLaunched,
  permissionRequired,
  openedExternalReleasePage,
}

class OtaDownloadProgress extends Equatable {
  final OtaInstallStage stage;
  final int receivedBytes;
  final int totalBytes;
  final String? localApkPath;

  const OtaDownloadProgress({
    required this.stage,
    required this.receivedBytes,
    required this.totalBytes,
    this.localApkPath,
  });

  double get fraction {
    if (totalBytes <= 0) return 0.0;
    return (receivedBytes / totalBytes).clamp(0.0, 1.0);
  }

  int get percent => (fraction * 100).round();

  @override
  List<Object?> get props => [stage, receivedBytes, totalBytes, localApkPath];
}
