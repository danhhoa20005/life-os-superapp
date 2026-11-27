import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../../../core/error/app_exception.dart';
import '../../../../core/services/native_app_updater_bridge.dart';
import '../../domain/entities/app_update_entities.dart';
import '../../domain/usecases/app_update_usecases.dart';

class _ManifestCacheEntry {
  final AppReleaseManifest? manifest;
  final DateTime fetchedAt;
  final bool isErrorCooldown;

  const _ManifestCacheEntry({
    required this.manifest,
    required this.fetchedAt,
    this.isErrorCooldown = false,
  });
}

class AppUpdateRemoteDataSource {
  static const String expectedPackageName =
      AppReleaseManifest.defaultExpectedPackageName;
  static const String githubOwner = 'danhhoa20005';
  static const String githubRepo = 'life-os-superapp';
  static const String defaultGithubReleasesUrl =
      'https://github.com/$githubOwner/$githubRepo/releases';
  static const String trustedGithubDownloadPrefix =
      '/$githubOwner/$githubRepo/releases/download/';
  static const String githubLatestApiUrl =
      'https://api.github.com/repos/$githubOwner/$githubRepo/releases/latest';
  static const String playStoreWebUrl =
      'https://play.google.com/store/apps/details?id=$expectedPackageName';

  static const Set<String> trustedOtaHosts = <String>{
    'github.com',
    'objects.githubusercontent.com',
    'release-assets.githubusercontent.com',
  };

  static const int defaultMaxApkBytes = 200 * 1024 * 1024; // 200 MB hard cap
  static const int _maxSidecarChecksumBytes = 32 * 1024;
  static const int _maxMetadataJsonBytes = 512 * 1024;
  static const int _maxRedirects = 5;
  static const Duration defaultCacheTtl = Duration(minutes: 15);
  static const Duration defaultErrorCooldown = Duration(seconds: 30);
  static const Duration defaultMetadataTimeout = Duration(seconds: 6);
  static const Duration defaultDownloadTimeout = Duration(seconds: 45);
  static const Duration defaultInitialBackoff = Duration(milliseconds: 200);
  static const int defaultMaxRetries = 2;

  static final RegExp _sha256HexRegex = RegExp(r'^[a-fA-F0-9]{64}$');
  static final RegExp _bodySha256Regex = RegExp(
    r'(?:sha[-_]?256\s*[:=]\s*|`|\b)([a-fA-F0-9]{64})\b',
    caseSensitive: false,
  );
  static final RegExp _controlCharsRegex = RegExp(r'[\u0000-\u001F\u007F]');

  final FirebaseFirestore _firestore;
  final NativeAppUpdaterBridge _updaterBridge;
  final http.Client _httpClient;
  final Duration _cacheTtl;
  final Duration _errorCooldown;
  final Duration _metadataTimeout;
  final Duration _downloadTimeout;
  final Duration _initialBackoff;
  final int _maxRetries;
  final int _maxApkBytes;
  final DateTime Function() _clock;
  final Future<void> Function(Duration) _delayFn;
  final bool? _compileTimeGithubOtaOverride;
  final String? _compileTimeDistChannelOverride;
  final bool _requireSignatureVerificationOnHost;

  _ManifestCacheEntry? _manifestCache;

  AppUpdateRemoteDataSource({
    required FirebaseFirestore firestore,
    required NativeAppUpdaterBridge updaterBridge,
    http.Client? httpClient,
    Duration cacheTtl = defaultCacheTtl,
    Duration errorCooldown = defaultErrorCooldown,
    Duration metadataTimeout = defaultMetadataTimeout,
    Duration downloadTimeout = defaultDownloadTimeout,
    Duration initialBackoff = defaultInitialBackoff,
    int maxRetries = defaultMaxRetries,
    int maxApkBytes = defaultMaxApkBytes,
    DateTime Function()? clock,
    Future<void> Function(Duration)? delayFn,
    bool? compileTimeGithubOtaOverride,
    String? compileTimeDistChannelOverride,
    bool requireSignatureVerificationOnHost = false,
  }) : _firestore = firestore,
       _updaterBridge = updaterBridge,
       _httpClient = httpClient ?? http.Client(),
       _cacheTtl = cacheTtl,
       _errorCooldown = errorCooldown,
       _metadataTimeout = metadataTimeout,
       _downloadTimeout = downloadTimeout,
       _initialBackoff = initialBackoff,
       _maxRetries = maxRetries < 0 ? 0 : maxRetries,
       _maxApkBytes = maxApkBytes > 0 ? maxApkBytes : defaultMaxApkBytes,
       _clock = clock ?? DateTime.now,
       _delayFn = delayFn ?? Future<void>.delayed,
       _compileTimeGithubOtaOverride = compileTimeGithubOtaOverride,
       _compileTimeDistChannelOverride = compileTimeDistChannelOverride,
       _requireSignatureVerificationOnHost = requireSignatureVerificationOnHost;

  @visibleForTesting
  void clearCache() {
    _manifestCache = null;
  }

  static Uri? _parseSafeHttpsUri(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty ||
        trimmed.length > 2048 ||
        trimmed.contains('\\') ||
        _controlCharsRegex.hasMatch(trimmed) ||
        RegExp(r'\s').hasMatch(trimmed)) {
      return null;
    }

    // Reject path traversal across raw and up to two URL-decoded passes.
    var decoded = trimmed;
    for (var pass = 0; pass < 2; pass++) {
      if (decoded.contains('..') || decoded.contains('\\')) {
        return null;
      }
      try {
        decoded = Uri.decodeFull(decoded);
      } catch (_) {
        return null;
      }
    }
    if (decoded.contains('..') || decoded.contains('\\')) {
      return null;
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.host.trim().isEmpty ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    if (uri.hasPort && uri.port != 443) {
      return null;
    }
    if (uri.pathSegments.any(
      (seg) => seg == '..' || seg == '.' || seg.contains('\\'),
    )) {
      return null;
    }
    return uri;
  }

  /// Strictly allows HTTPS official LifeOS GitHub release downloads and
  /// GitHub Release CDN hosts (`objects.githubusercontent.com`,
  /// `release-assets.githubusercontent.com`) without path traversal.
  static bool isTrustedDownloadUrl(String rawUrl) {
    final uri = _parseSafeHttpsUri(rawUrl);
    if (uri == null) return false;

    final host = uri.host.toLowerCase();
    if (!trustedOtaHosts.contains(host)) {
      return false;
    }

    if (host == 'github.com') {
      if (!uri.path.startsWith(trustedGithubDownloadPrefix)) {
        return false;
      }
      // Expect `/<owner>/<repo>/releases/download/<tag>/<asset>`
      return uri.pathSegments.length >= 6 && uri.pathSegments.last.isNotEmpty;
    }

    return uri.pathSegments.isNotEmpty && uri.pathSegments.last.isNotEmpty;
  }

  static bool isTrustedReleasePageUrl(String rawUrl) {
    final uri = _parseSafeHttpsUri(rawUrl);
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    if (host == 'github.com') {
      return uri.path == '/$githubOwner/$githubRepo/releases' ||
          uri.path.startsWith('/$githubOwner/$githubRepo/releases/');
    }
    if (host == 'play.google.com') {
      return uri.path == '/store/apps/details' &&
          uri.queryParameters['id'] == expectedPackageName;
    }
    return false;
  }

  static bool isTrustedApiUrl(String rawUrl) {
    final uri = _parseSafeHttpsUri(rawUrl);
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    if (host == 'api.github.com') {
      return uri.path.startsWith('/repos/$githubOwner/$githubRepo/releases');
    }
    if (host == 'github.com') {
      return uri.path.startsWith('/$githubOwner/$githubRepo/releases');
    }
    return false;
  }

  static String? normalizeSha256(String? raw) {
    if (raw == null) return null;
    var cleaned = raw.trim();
    if (cleaned.toLowerCase().startsWith('sha256:')) {
      cleaned = cleaned.substring(7).trim();
    }
    if (_sha256HexRegex.hasMatch(cleaned)) {
      return cleaned.toLowerCase();
    }
    return null;
  }

  static String? extractSha256FromReleaseNotes(String body) {
    final m = _bodySha256Regex.firstMatch(body);
    return normalizeSha256(m?.group(1));
  }

  Future<AppDistributionChannel> getDistributionChannel() async {
    final compileChannel = AppUpdateCompileTimePolicy.resolveCompileTimeChannel(
      enableGithubOtaOverride: _compileTimeGithubOtaOverride,
      appDistChannelOverride: _compileTimeDistChannelOverride,
    );
    if (compileChannel == AppDistributionChannel.play) {
      return AppDistributionChannel.play;
    }

    if (!await _updaterBridge.isGitHubOtaEnabled()) {
      return AppDistributionChannel.play;
    }

    final bridgeFlavor = await _updaterBridge.getDistributionFlavor();
    return AppDistributionChannel.fromWire(bridgeFlavor);
  }

  Future<bool> isGitHubOtaEnabled() async =>
      (await getDistributionChannel()) == AppDistributionChannel.github;

  Future<InstalledAppMeta> getInstalledVersion() =>
      _updaterBridge.getInstalledAppVersion();

  Future<AppReleaseManifest?> fetchLatestManifest({
    bool forceRefresh = false,
  }) async {
    // Google Play Device & Network Abuse Policy compliance:
    // When running in the `play` distribution flavor (ENABLE_GITHUB_OTA=false),
    // never check or prompt for external GitHub APK updates.
    if (await getDistributionChannel() == AppDistributionChannel.play) {
      return null;
    }

    final now = _clock();
    final cached = _manifestCache;
    if (!forceRefresh && cached != null) {
      final ttl = cached.isErrorCooldown ? _errorCooldown : _cacheTtl;
      if (now.difference(cached.fetchedAt) < ttl) {
        return cached.manifest;
      }
    }

    final installed = await _safeGetInstalledMeta();
    final results = await Future.wait<_SourceFetchOutcome>([
      _fetchFromFirestore(),
      _fetchFromGithubReleases(preferredAbi: installed?.abi),
    ]);

    AppReleaseManifest? best;
    var anySuccess = false;
    for (final outcome in results) {
      if (outcome.succeeded) {
        anySuccess = true;
      }
      final candidate = outcome.manifest;
      if (candidate == null) continue;
      if (best == null) {
        best = candidate;
        continue;
      }
      best = _selectPreferredManifest(best, candidate);
    }

    if (best != null || anySuccess) {
      _manifestCache = _ManifestCacheEntry(
        manifest: best,
        fetchedAt: _clock(),
        isErrorCooldown: false,
      );
      return best;
    }

    // All sources failed (e.g. offline/5xx): keep non-blocking, short cooldown.
    _manifestCache = _ManifestCacheEntry(
      manifest: null,
      fetchedAt: _clock(),
      isErrorCooldown: true,
    );
    return null;
  }

  Future<InstalledAppMeta?> _safeGetInstalledMeta() async {
    try {
      return await _updaterBridge.getInstalledAppVersion();
    } catch (_) {
      return null;
    }
  }

  AppReleaseManifest _selectPreferredManifest(
    AppReleaseManifest currentBest,
    AppReleaseManifest candidate,
  ) {
    final curSem = currentBest.trySemanticVersion;
    final candSem = candidate.trySemanticVersion;
    if (curSem == null && candSem != null) return candidate;
    if (candSem == null) return currentBest;

    final semCmp = candSem.compareSemVer(curSem!);
    if (semCmp > 0) return candidate;
    if (semCmp < 0) return currentBest;

    if (candidate.latestBuildNumber > currentBest.latestBuildNumber) {
      return candidate;
    }
    if (candidate.latestBuildNumber < currentBest.latestBuildNumber) {
      return currentBest;
    }

    final curHasSha = normalizeSha256(currentBest.apkSha256) != null;
    final candHasSha = normalizeSha256(candidate.apkSha256) != null;
    if (!curHasSha && candHasSha) {
      return candidate;
    }
    if (curHasSha == candHasSha &&
        currentBest.apkDownloadUrl == null &&
        candidate.apkDownloadUrl != null) {
      return candidate;
    }
    return currentBest;
  }

  Future<_SourceFetchOutcome> _fetchFromFirestore() async {
    try {
      final snap = await _firestore
          .collection('app_config')
          .doc('release_manifest')
          .get()
          .timeout(_metadataTimeout);
      if (!snap.exists) {
        return const _SourceFetchOutcome(succeeded: true, manifest: null);
      }
      final d = snap.data();
      if (d == null) {
        return const _SourceFetchOutcome(succeeded: true, manifest: null);
      }

      final latestVersionRaw = (d['latestVersion'] as String?)?.trim() ?? '';
      final parsedBuild = (d['latestBuildNumber'] as num?)?.toInt() ?? 0;
      final parsedSemVer = SemanticAppVersion.tryParse(
        latestVersionRaw,
        fallbackBuild: parsedBuild,
      );
      if (parsedSemVer == null || parsedBuild < 0) {
        return const _SourceFetchOutcome(succeeded: true, manifest: null);
      }

      final minVerRaw =
          (d['minSupportedVersion'] as String?)?.trim() ?? '1.0.0';
      final validMinVer = SemanticAppVersion.tryParse(minVerRaw) != null
          ? minVerRaw
          : '1.0.0';

      final rawPkg = (d['expectedPackageName'] as String?)?.trim();
      if (rawPkg != null &&
          rawPkg.isNotEmpty &&
          rawPkg != expectedPackageName) {
        return const _SourceFetchOutcome(succeeded: true, manifest: null);
      }

      final rawChangelog = d['changelog'];
      final changelog = rawChangelog is Iterable
          ? AppReleaseSanitizer.sanitizeChangelogLines(
              rawChangelog.map((e) => e.toString()),
            )
          : const <String>[
              'Cải thiện hiệu năng, bảo mật và trải nghiệm người dùng.',
            ];

      final rawApkUrl = (d['apkDownloadUrl'] as String?)?.trim();
      final trustedApkUrl = rawApkUrl != null && isTrustedDownloadUrl(rawApkUrl)
          ? rawApkUrl
          : null;

      final rawHtmlUrl = (d['htmlReleaseUrl'] as String?)?.trim() ?? '';
      final safeHtmlUrl = isTrustedReleasePageUrl(rawHtmlUrl)
          ? rawHtmlUrl
          : defaultGithubReleasesUrl;

      final pubTs = d['publishedAt'];
      final publishedAt = pubTs is Timestamp
          ? pubTs.toDate()
          : DateTime.tryParse((d['publishedAt'] ?? '').toString()) ?? _clock();

      final rawSize = (d['apkSizeBytes'] as num?)?.toInt();
      final validSize =
          (rawSize != null && rawSize > 0 && rawSize <= _maxApkBytes)
          ? rawSize
          : null;

      return _SourceFetchOutcome(
        succeeded: true,
        manifest: AppReleaseManifest(
          latestVersion: parsedSemVer.coreAndPreRelease,
          latestBuildNumber: parsedSemVer.build,
          minSupportedVersion: validMinVer,
          releaseTitle: AppReleaseSanitizer.sanitizeTitle(
            d['releaseTitle'] as String?,
            fallback: 'Life OS v${parsedSemVer.coreAndPreRelease}',
          ),
          changelog: changelog,
          apkDownloadUrl: trustedApkUrl,
          htmlReleaseUrl: safeHtmlUrl,
          apkSizeBytes: validSize,
          apkSha256: normalizeSha256(d['apkSha256'] as String?),
          publishedAt: publishedAt,
          sourceName: 'Firebase Cloud',
          expectedPackageName: expectedPackageName,
        ),
      );
    } catch (_) {
      return const _SourceFetchOutcome(succeeded: false, manifest: null);
    }
  }

  Future<http.StreamedResponse> _sendWithValidatedRedirects(
    Uri initialUri, {
    required bool Function(String) urlValidator,
    required Duration timeout,
    Map<String, String> headers = const <String, String>{},
  }) async {
    if (!urlValidator(initialUri.toString())) {
      throw const AppException(
        code: 'OTA_UNTRUSTED_ORIGIN',
        message:
            'Nguồn tải gói cập nhật không nằm trong danh sách máy chủ tin cậy HTTPS. Đã chặn cài đặt.',
      );
    }

    var currentUri = initialUri;
    for (var hop = 0; hop <= _maxRedirects; hop++) {
      final request = http.Request('GET', currentUri)
        ..followRedirects = false
        ..headers['User-Agent'] = 'LifeOS-SuperApp-Updater'
        ..headers.addAll(headers);

      final streamed = await _httpClient.send(request).timeout(timeout);
      final code = streamed.statusCode;
      if (code == 301 ||
          code == 302 ||
          code == 303 ||
          code == 307 ||
          code == 308) {
        try {
          await streamed.stream.drain<void>();
        } catch (_) {}
        final location = streamed.headers['location']?.trim();
        if (location == null || location.isEmpty) {
          throw const AppException(
            code: 'OTA_UNTRUSTED_REDIRECT',
            message:
                'Máy chủ phản hồi chuyển hướng không hợp lệ khi tải bản cập nhật. Đã chặn an toàn.',
          );
        }
        final nextUri = currentUri.resolve(location);
        if (!urlValidator(nextUri.toString())) {
          throw const AppException(
            code: 'OTA_UNTRUSTED_REDIRECT',
            message:
                'Phát hiện chuyển hướng ra ngoài máy chủ tin cậy HTTPS. Đã chặn tải bản cập nhật.',
          );
        }
        currentUri = nextUri;
        continue;
      }
      return streamed;
    }

    throw const AppException(
      code: 'OTA_UNTRUSTED_REDIRECT',
      message:
          'Vượt quá số lần chuyển hướng cho phép khi tải bản cập nhật. Đã hủy an toàn.',
    );
  }

  Future<String?> _readBoundedResponseText(
    http.StreamedResponse response, {
    required int maxBytes,
  }) async {
    final len = response.contentLength;
    if (len != null && len > maxBytes) {
      try {
        await response.stream.drain<void>();
      } catch (_) {}
      return null;
    }
    final completer = Completer<String?>();
    final builder = BytesBuilder(copy: false);
    late final StreamSubscription<List<int>> sub;
    sub = response.stream.listen(
      (chunk) {
        if (builder.length + chunk.length > maxBytes) {
          sub.cancel();
          if (!completer.isCompleted) {
            completer.complete(null);
          }
          return;
        }
        builder.add(chunk);
      },
      onError: (Object error, StackTrace st) {
        if (!completer.isCompleted) {
          completer.completeError(error, st);
        }
      },
      onDone: () {
        if (!completer.isCompleted) {
          try {
            completer.complete(
              utf8.decode(builder.takeBytes(), allowMalformed: false),
            );
          } catch (e, st) {
            completer.completeError(e, st);
          }
        }
      },
      cancelOnError: true,
    );
    return completer.future.timeout(
      _metadataTimeout,
      onTimeout: () {
        sub.cancel();
        throw TimeoutException('Metadata response timed out');
      },
    );
  }

  bool _isTransientHttpStatus(int statusCode) =>
      statusCode >= 500 && statusCode <= 599;

  Future<_SourceFetchOutcome> _fetchFromGithubReleases({
    String? preferredAbi,
  }) async {
    for (var attempt = 0; attempt <= _maxRetries; attempt++) {
      try {
        final streamed = await _sendWithValidatedRedirects(
          Uri.parse(githubLatestApiUrl),
          urlValidator: isTrustedApiUrl,
          timeout: _metadataTimeout,
          headers: const <String, String>{
            'Accept': 'application/vnd.github+json',
          },
        );

        final statusCode = streamed.statusCode;
        if (statusCode != 200) {
          try {
            await streamed.stream.drain<void>();
          } catch (_) {}
          if (_isTransientHttpStatus(statusCode) && attempt < _maxRetries) {
            await _delayFn(_initialBackoff * (1 << attempt));
            continue;
          }
          // Non-retryable client/rate-limit codes (403, 404, 429) must not spam API.
          return _SourceFetchOutcome(
            succeeded: statusCode == 404,
            manifest: null,
          );
        }

        final bodyText = await _readBoundedResponseText(
          streamed,
          maxBytes: _maxMetadataJsonBytes,
        );
        if (bodyText == null) {
          return const _SourceFetchOutcome(succeeded: false, manifest: null);
        }

        final data = jsonDecode(bodyText);
        if (data is! Map<String, dynamic>) {
          return const _SourceFetchOutcome(succeeded: false, manifest: null);
        }
        if (data['draft'] == true) {
          return const _SourceFetchOutcome(succeeded: true, manifest: null);
        }

        final tagName = (data['tag_name'] as String?)?.trim() ?? '';
        final parsedSemVer = SemanticAppVersion.tryParse(tagName);
        if (parsedSemVer == null) {
          return const _SourceFetchOutcome(succeeded: true, manifest: null);
        }

        final selectedAssets = _selectGithubReleaseAssets(
          data['assets'],
          preferredAbi: preferredAbi,
        );

        String? officialDigest = selectedAssets.apkDigestSha256;
        String? sidecarDigest;
        final sidecarUrl = selectedAssets.sidecarSha256Url;
        if (sidecarUrl != null && isTrustedDownloadUrl(sidecarUrl)) {
          sidecarDigest = await _fetchTrustedSidecarSha256(sidecarUrl);
        }

        // Fail-closed if both official digest and sidecar checksum exist and disagree.
        var hadChecksumConflict = false;
        if (officialDigest != null &&
            sidecarDigest != null &&
            officialDigest != sidecarDigest) {
          officialDigest = null;
          sidecarDigest = null;
          hadChecksumConflict = true;
        }

        final rawBody = (data['body'] as String?) ?? '';
        final verifiedSha256 = hadChecksumConflict
            ? null
            : (officialDigest ??
                  sidecarDigest ??
                  extractSha256FromReleaseNotes(rawBody));

        final parsedNotes = AppReleaseSanitizer.sanitizeMarkdownBody(rawBody);
        final rawHtmlUrl = (data['html_url'] as String?)?.trim() ?? '';
        final safeHtmlUrl = isTrustedReleasePageUrl(rawHtmlUrl)
            ? rawHtmlUrl
            : defaultGithubReleasesUrl;

        final validSize =
            selectedAssets.apkSizeBytes != null &&
                selectedAssets.apkSizeBytes! > 0 &&
                selectedAssets.apkSizeBytes! <= _maxApkBytes
            ? selectedAssets.apkSizeBytes
            : null;

        return _SourceFetchOutcome(
          succeeded: true,
          manifest: AppReleaseManifest(
            latestVersion: parsedSemVer.coreAndPreRelease,
            latestBuildNumber: parsedSemVer.build,
            minSupportedVersion: '1.0.0',
            releaseTitle: AppReleaseSanitizer.sanitizeTitle(
              data['name'] as String?,
              fallback: 'Life OS $tagName',
            ),
            changelog: parsedNotes,
            apkDownloadUrl: selectedAssets.apkUrl,
            htmlReleaseUrl: safeHtmlUrl,
            apkSizeBytes: validSize,
            apkSha256: verifiedSha256,
            publishedAt:
                DateTime.tryParse((data['published_at'] ?? '').toString()) ??
                _clock(),
            sourceName: 'GitHub Releases',
            expectedPackageName: expectedPackageName,
          ),
        );
      } on AppException {
        return const _SourceFetchOutcome(succeeded: false, manifest: null);
      } on TimeoutException {
        if (attempt < _maxRetries) {
          await _delayFn(_initialBackoff * (1 << attempt));
          continue;
        }
        return const _SourceFetchOutcome(succeeded: false, manifest: null);
      } on SocketException {
        if (attempt < _maxRetries) {
          await _delayFn(_initialBackoff * (1 << attempt));
          continue;
        }
        return const _SourceFetchOutcome(succeeded: false, manifest: null);
      } on http.ClientException {
        if (attempt < _maxRetries) {
          await _delayFn(_initialBackoff * (1 << attempt));
          continue;
        }
        return const _SourceFetchOutcome(succeeded: false, manifest: null);
      } catch (_) {
        return const _SourceFetchOutcome(succeeded: false, manifest: null);
      }
    }
    return const _SourceFetchOutcome(succeeded: false, manifest: null);
  }

  _SelectedReleaseAssets _selectGithubReleaseAssets(
    dynamic rawAssets, {
    String? preferredAbi,
  }) {
    if (rawAssets is! Iterable) {
      return const _SelectedReleaseAssets();
    }

    final normalizedAbi = preferredAbi?.trim().toLowerCase() ?? '';
    String? bestApkUrl;
    String? bestApkName;
    int? bestApkSize;
    String? bestApkDigest;
    var bestScore = -1;

    final sidecarCandidates = <({String name, String url})>[];

    for (final item in rawAssets) {
      if (item is! Map<String, dynamic>) continue;
      final name = (item['name'] as String?)?.trim() ?? '';
      final lower = name.toLowerCase();
      final url = (item['browser_download_url'] as String?)?.trim() ?? '';

      if (lower.endsWith('.apk')) {
        if (!isTrustedDownloadUrl(url)) continue;
        var score = 1;
        if (lower.contains('github')) score += 1;
        if (normalizedAbi.isNotEmpty && lower.contains(normalizedAbi)) {
          score += 10;
        } else if (lower.contains('universal')) {
          score += 5;
        }
        if (score > bestScore) {
          bestScore = score;
          bestApkUrl = url;
          bestApkName = lower;
          bestApkSize = (item['size'] as num?)?.toInt();
          bestApkDigest = normalizeSha256(item['digest'] as String?);
        }
      } else if (lower.endsWith('.apk.sha256') || lower.endsWith('.sha256')) {
        if (isTrustedDownloadUrl(url)) {
          sidecarCandidates.add((name: lower, url: url));
        }
      }
    }

    String? sidecarUrl;
    if (sidecarCandidates.isNotEmpty) {
      if (bestApkName != null) {
        final exactMatch = sidecarCandidates
            .where((c) => c.name == '$bestApkName.sha256')
            .firstOrNull;
        sidecarUrl = exactMatch?.url;
      }
      sidecarUrl ??= sidecarCandidates
          .where(
            (c) => normalizedAbi.isNotEmpty && c.name.contains(normalizedAbi),
          )
          .firstOrNull
          ?.url;
      sidecarUrl ??= sidecarCandidates.first.url;
    }

    return _SelectedReleaseAssets(
      apkUrl: bestApkUrl,
      apkSizeBytes: bestApkSize,
      apkDigestSha256: bestApkDigest,
      sidecarSha256Url: sidecarUrl,
    );
  }

  Future<String?> _fetchTrustedSidecarSha256(String sidecarUrl) async {
    try {
      final res = await _sendWithValidatedRedirects(
        Uri.parse(sidecarUrl),
        urlValidator: isTrustedDownloadUrl,
        timeout: _metadataTimeout,
      );
      if (res.statusCode != 200) {
        try {
          await res.stream.drain<void>();
        } catch (_) {}
        return null;
      }
      final body = await _readBoundedResponseText(
        res,
        maxBytes: _maxSidecarChecksumBytes,
      );
      if (body == null) return null;
      final firstToken = body.trim().split(RegExp(r'\s+')).firstOrNull;
      return normalizeSha256(firstToken);
    } catch (_) {
      return null;
    }
  }

  Future<bool> _matchesFileSha256(File file, String expectedSha256Lower) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase() == expectedSha256Lower;
  }

  void _safeDeleteFile(File file) {
    try {
      if (file.existsSync()) {
        file.deleteSync();
      }
    } catch (_) {}
  }

  Future<void> _verifySignatureBeforeInstall(File targetFile) async {
    final sigOutcome = await _updaterBridge.verifyApkSignature(targetFile.path);
    if (sigOutcome.errorCode == 'OTA_DISABLED_PLAY_FLAVOR') {
      _safeDeleteFile(targetFile);
      throw AppException(
        code: 'OTA_DISABLED_PLAY_FLAVOR',
        message:
            sigOutcome.reasonVi ??
            'Bản cài đặt từ Google Play chỉ cập nhật trực tiếp qua Google Play Store.',
      );
    }
    if (sigOutcome.isMatch) {
      return;
    }

    final allowLegacyHostTestBridgeBypass =
        !_requireSignatureVerificationOnHost &&
        !Platform.isAndroid &&
        sigOutcome.status == AppSignatureVerificationStatus.unreadable &&
        sigOutcome.errorCode == 'UNSUPPORTED_PLATFORM';
    if (allowLegacyHostTestBridgeBypass) {
      return;
    }

    _safeDeleteFile(targetFile);
    final mappedCode = switch (sigOutcome.errorCode) {
      'CERT_MISMATCH' || 'OTA_CERT_MISMATCH' => 'OTA_CERT_MISMATCH',
      'CERT_UNREADABLE' || 'OTA_CERT_UNREADABLE' => 'OTA_CERT_UNREADABLE',
      'PACKAGE_MISMATCH' || 'OTA_PACKAGE_MISMATCH' => 'OTA_PACKAGE_MISMATCH',
      final String code when code.isNotEmpty => code,
      _ =>
        sigOutcome.status == AppSignatureVerificationStatus.mismatch
            ? 'OTA_CERT_MISMATCH'
            : 'OTA_CERT_UNREADABLE',
    };
    final reason = sigOutcome.reasonVi?.trim();
    throw AppException(
      code: mappedCode,
      message: (reason != null && reason.isNotEmpty)
          ? reason
          : 'Không thể xác minh chữ ký số của gói APK cập nhật. Đã hủy cài đặt an toàn.',
    );
  }

  Future<OtaDownloadProgress> _launchVerifiedInstaller(
    File targetFile,
    int fileBytes,
  ) async {
    try {
      final status = await _updaterBridge.installApk(targetFile.path);
      return OtaDownloadProgress(
        stage: status == 'PERMISSION_REQUIRED'
            ? OtaInstallStage.permissionRequired
            : OtaInstallStage.installerLaunched,
        receivedBytes: fileBytes,
        totalBytes: fileBytes,
        localApkPath: targetFile.path,
      );
    } catch (e) {
      if (e is AppException &&
          (e.code == 'OTA_CERT_MISMATCH' ||
              e.code == 'OTA_CERT_UNREADABLE' ||
              e.code == 'OTA_PACKAGE_MISMATCH' ||
              e.code == 'OTA_DISABLED_PLAY_FLAVOR')) {
        _safeDeleteFile(targetFile);
      }
      rethrow;
    }
  }

  Stream<OtaDownloadProgress> downloadAndInstall(AppReleaseManifest manifest) {
    late final StreamController<OtaDownloadProgress> controller;
    var isCancelled = false;
    StreamSubscription<List<int>>? upstreamSub;
    Timer? chunkTimeoutTimer;
    IOSink? activeSink;
    File? activePartFile;
    var promotedToFinal = false;

    Future<void> cleanupAbortedResources() async {
      chunkTimeoutTimer?.cancel();
      chunkTimeoutTimer = null;

      if (upstreamSub != null) {
        try {
          await upstreamSub?.cancel();
        } catch (_) {}
        upstreamSub = null;
      }

      final sink = activeSink;
      activeSink = null;
      if (sink != null && !promotedToFinal) {
        try {
          await sink.close();
        } catch (_) {}
      }

      final pf = activePartFile;
      activePartFile = null;
      if (pf != null && !promotedToFinal) {
        _safeDeleteFile(pf);
      }
    }

    controller = StreamController<OtaDownloadProgress>(
      onListen: () async {
        try {
          // 1. P0 Play Flavor short-circuit (zero HTTP, zero cacheDir, zero installApk).
          if (await getDistributionChannel() == AppDistributionChannel.play) {
            throw const AppException(
              code: 'OTA_DISABLED_PLAY_FLAVOR',
              message:
                  'Bản cài đặt từ Google Play chỉ cập nhật trực tiếp qua Google Play Store.',
            );
          }

          final apkUrl = manifest.apkDownloadUrl?.trim();
          if (kIsWeb ||
              defaultTargetPlatform != TargetPlatform.android ||
              apkUrl == null ||
              apkUrl.isEmpty) {
            if (!isTrustedReleasePageUrl(manifest.htmlReleaseUrl)) {
              throw const AppException(
                code: 'OTA_UNTRUSTED_ORIGIN',
                message:
                    'Liên kết trang phát hành không nằm trong danh sách HTTPS tin cậy. Đã chặn.',
              );
            }
            await _updaterBridge.openExternalUrl(manifest.htmlReleaseUrl);
            if (!isCancelled && !controller.isClosed) {
              controller.add(
                const OtaDownloadProgress(
                  stage: OtaInstallStage.openedExternalReleasePage,
                  receivedBytes: 1,
                  totalBytes: 1,
                ),
              );
            }
            return;
          }

          // 2. Pin expected package identity.
          if (manifest.expectedPackageName.trim() != expectedPackageName) {
            throw const AppException(
              code: 'OTA_PACKAGE_MISMATCH',
              message:
                  'Gói cập nhật không khớp định danh ứng dụng vn.lifeos.app.life_os. Đã chặn cài đặt.',
            );
          }

          // 3. Enforce HTTPS + trusted release host allowlist (fail-closed).
          if (!isTrustedDownloadUrl(apkUrl)) {
            throw const AppException(
              code: 'OTA_UNTRUSTED_ORIGIN',
              message:
                  'Nguồn tải gói cập nhật không nằm trong danh sách máy chủ tin cậy HTTPS. Đã chặn cài đặt.',
            );
          }

          // 4. Mandatory SHA-256 checksum on ALL OTA install paths (fail-closed).
          final expectedSha256 = normalizeSha256(manifest.apkSha256);
          if (expectedSha256 == null) {
            throw const AppException(
              code: 'OTA_MISSING_CHECKSUM',
              message:
                  'Bản cập nhật thiếu mã băm SHA-256 xác thực toàn vẹn. Đã chặn tự động cài đặt để bảo vệ thiết bị.',
            );
          }

          // 5. Enforce APK size bounds on manifest metadata when provided.
          if (manifest.apkSizeBytes != null) {
            if (manifest.apkSizeBytes! <= 0) {
              throw const AppException(
                code: 'OTA_TRUNCATED_APK',
                message:
                    'Kích thước tệp APK trong manifest không hợp lệ. Đã hủy cập nhật.',
              );
            }
            if (manifest.apkSizeBytes! > _maxApkBytes) {
              throw const AppException(
                code: 'OTA_APK_TOO_LARGE',
                message:
                    'Gói cập nhật vượt quá giới hạn dung lượng an toàn cho phép. Đã hủy tải xuống.',
              );
            }
          }

          // 6. Prevent downgrade & package spoofing via independent SemVer + versionCode check.
          final installed = await _updaterBridge.getInstalledAppVersion();
          if (installed.packageName.trim() != expectedPackageName) {
            throw const AppException(
              code: 'OTA_PACKAGE_MISMATCH',
              message:
                  'Định danh gói đang cài đặt không khớp vn.lifeos.app.life_os. Đã hủy cập nhật.',
            );
          }

          final versionEval = AppVersionComparator.evaluate(
            currentVersionName: installed.versionName,
            currentVersionCode: installed.buildNumber,
            remoteVersionName: manifest.latestVersion,
            remoteVersionCode: manifest.latestBuildNumber,
            minSupportedVersion: manifest.minSupportedVersion,
          );
          if (versionEval.isInvalid) {
            throw const AppException(
              code: 'OTA_INVALID_VERSION',
              message:
                  'Chuỗi phiên bản hoặc mã bản dựng không hợp lệ. Đã chặn cài đặt theo cơ chế fail-closed.',
            );
          }
          if (versionEval.isDowngrade ||
              (manifest.latestBuildNumber > 0 &&
                  installed.buildNumber > 0 &&
                  manifest.latestBuildNumber <= installed.buildNumber)) {
            throw const AppException(
              code: 'OTA_DOWNGRADE_BLOCKED',
              message:
                  'Phiên bản gói APK không mới hơn bản đang cài đặt trên máy. Đã hủy cập nhật.',
            );
          }

          // 7. Resolve safe canonical OTA cache directory & `.part` / `.apk` targets.
          final cacheDirPath = (await _updaterBridge.getUpdateCacheDir())
              .trim();
          if (cacheDirPath.isEmpty ||
              cacheDirPath.contains('\u0000') ||
              cacheDirPath.split(RegExp(r'[/\\]')).any((seg) => seg == '..')) {
            throw const AppException(
              code: 'INVALID_PATH',
              message: 'Thư mục bộ nhớ đệm cập nhật không hợp lệ.',
            );
          }
          final cacheDir = Directory(cacheDirPath);
          if (!cacheDir.existsSync()) {
            cacheDir.createSync(recursive: true);
          }

          final safeVer = manifest.latestVersion
              .replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_')
              .replaceAll('..', '_');
          final targetFile = File(
            '${cacheDir.path}${Platform.pathSeparator}life-os-$safeVer.apk',
          );
          final partFile = File(
            '${cacheDir.path}${Platform.pathSeparator}life-os-$safeVer.apk.part',
          );
          if (targetFile.parent.absolute.path != cacheDir.absolute.path ||
              partFile.parent.absolute.path != cacheDir.absolute.path) {
            throw const AppException(
              code: 'INVALID_PATH',
              message:
                  'Đường dẫn tệp APK nằm ngoài thư mục bộ nhớ đệm an toàn.',
            );
          }

          if (isCancelled) return;

          // 8. Cache hit path: NEVER trust byte size alone; MUST verify SHA-256 + signing cert lineage!
          if (targetFile.existsSync()) {
            final len = targetFile.lengthSync();
            final sizeOk =
                len > 0 &&
                len <= _maxApkBytes &&
                (manifest.apkSizeBytes == null || len == manifest.apkSizeBytes);
            if (sizeOk) {
              if (!isCancelled && !controller.isClosed) {
                controller.add(
                  OtaDownloadProgress(
                    stage: OtaInstallStage.verifyingHash,
                    receivedBytes: len,
                    totalBytes: len,
                    localApkPath: targetFile.path,
                  ),
                );
              }
              final cacheValid = await _matchesFileSha256(
                targetFile,
                expectedSha256,
              );
              if (cacheValid) {
                await _verifySignatureBeforeInstall(targetFile);
                if (isCancelled) return;
                if (!controller.isClosed) {
                  controller.add(
                    OtaDownloadProgress(
                      stage: OtaInstallStage.launchingInstaller,
                      receivedBytes: len,
                      totalBytes: len,
                      localApkPath: targetFile.path,
                    ),
                  );
                }
                final doneProgress = await _launchVerifiedInstaller(
                  targetFile,
                  len,
                );
                if (!isCancelled && !controller.isClosed) {
                  controller.add(doneProgress);
                }
                return;
              }
            }
            _safeDeleteFile(targetFile);
          }

          if (isCancelled) return;

          // 9. Clean any stale `.part` and stream download with validated redirects & hard size cap.
          _safeDeleteFile(partFile);
          final http.StreamedResponse streamed;
          try {
            streamed = await _sendWithValidatedRedirects(
              Uri.parse(apkUrl),
              urlValidator: isTrustedDownloadUrl,
              timeout: _metadataTimeout,
            );
          } on TimeoutException {
            throw const AppException(
              code: 'TIMEOUT_FAILURE',
              message:
                  'Kết nối tải gói cập nhật quá thời gian chờ. Vui lòng thử lại.',
            );
          }

          if (isCancelled) {
            try {
              await streamed.stream.drain<void>();
            } catch (_) {}
            return;
          }

          if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
            try {
              await streamed.stream.drain<void>();
            } catch (_) {}
            throw AppException(
              code: 'OTA_DOWNLOAD_ERROR',
              message:
                  'Không thể tải gói cập nhật APK (HTTP ${streamed.statusCode}).',
            );
          }

          final headerLength = streamed.contentLength;
          if (headerLength != null) {
            if (headerLength <= 0) {
              try {
                await streamed.stream.drain<void>();
              } catch (_) {}
              throw const AppException(
                code: 'OTA_TRUNCATED_APK',
                message: 'Gói APK tải về bị rỗng hoặc cắt cụt. Đã hủy cài đặt.',
              );
            }
            if (headerLength > _maxApkBytes) {
              try {
                await streamed.stream.drain<void>();
              } catch (_) {}
              throw const AppException(
                code: 'OTA_APK_TOO_LARGE',
                message:
                    'Dung lượng tệp APK vượt quá giới hạn an toàn cho phép. Đã hủy tải xuống.',
              );
            }
            if (manifest.apkSizeBytes != null &&
                headerLength != manifest.apkSizeBytes) {
              try {
                await streamed.stream.drain<void>();
              } catch (_) {}
              throw const AppException(
                code: 'OTA_SIZE_MISMATCH',
                message:
                    'Dung lượng phản hồi từ máy chủ không khớp manifest phát hành. Đã hủy tải xuống.',
              );
            }
          }

          final totalBytes = headerLength ?? manifest.apkSizeBytes ?? 0;
          activePartFile = partFile;
          final sink = partFile.openWrite();
          activeSink = sink;

          var received = 0;
          var lastEmittedPercent = -1;
          final streamCompleter = Completer<void>();

          void armTimeout() {
            chunkTimeoutTimer?.cancel();
            chunkTimeoutTimer = Timer(_downloadTimeout, () {
              if (!streamCompleter.isCompleted) {
                streamCompleter.completeError(
                  const AppException(
                    code: 'TIMEOUT_FAILURE',
                    message:
                        'Quá thời gian chờ khi tải gói APK cập nhật. Đã dọn tệp tạm.',
                  ),
                );
              }
            });
          }

          armTimeout();
          upstreamSub = streamed.stream.listen(
            (chunk) {
              if (isCancelled || streamCompleter.isCompleted) return;
              armTimeout();
              received += chunk.length;
              if (received > _maxApkBytes) {
                streamCompleter.completeError(
                  const AppException(
                    code: 'OTA_APK_TOO_LARGE',
                    message:
                        'Gói tải về vượt quá giới hạn dung lượng an toàn. Đã dọn tệp tạm.',
                  ),
                );
                return;
              }
              if (totalBytes > 0 && received > totalBytes) {
                streamCompleter.completeError(
                  const AppException(
                    code: 'OTA_SIZE_MISMATCH',
                    message:
                        'Dữ liệu tải về vượt quá kích thước dự kiến. Đã dọn tệp tạm.',
                  ),
                );
                return;
              }
              sink.add(chunk);

              final pct = totalBytes > 0 ? ((received * 100) ~/ totalBytes) : 0;
              if (pct != lastEmittedPercent) {
                lastEmittedPercent = pct;
                if (!controller.isClosed) {
                  controller.add(
                    OtaDownloadProgress(
                      stage: OtaInstallStage.downloading,
                      receivedBytes: received,
                      totalBytes: totalBytes,
                      localApkPath: partFile.path,
                    ),
                  );
                }
              }
            },
            onError: (Object error, StackTrace st) {
              chunkTimeoutTimer?.cancel();
              if (!streamCompleter.isCompleted) {
                streamCompleter.completeError(error, st);
              }
            },
            onDone: () {
              chunkTimeoutTimer?.cancel();
              if (!streamCompleter.isCompleted) {
                streamCompleter.complete();
              }
            },
            cancelOnError: true,
          );

          try {
            await streamCompleter.future;
          } catch (_) {
            await cleanupAbortedResources();
            rethrow;
          }

          chunkTimeoutTimer?.cancel();
          chunkTimeoutTimer = null;
          upstreamSub = null;

          if (isCancelled) {
            await cleanupAbortedResources();
            return;
          }

          await sink.flush();
          await sink.close();
          activeSink = null;

          // 10. Truncated / empty / Content-Length / expectedSize integrity check.
          if (received <= 0 ||
              (headerLength != null && received != headerLength) ||
              (manifest.apkSizeBytes != null &&
                  received != manifest.apkSizeBytes) ||
              !partFile.existsSync() ||
              partFile.lengthSync() != received) {
            throw const AppException(
              code: 'OTA_TRUNCATED_APK',
              message:
                  'Gói APK tải xuống chưa đầy đủ hoặc bị cắt cụt giữa chừng. Đã xóa tệp tạm an toàn.',
            );
          }

          // 11. Verify SHA-256 on `.part` BEFORE atomic rename to `.apk`.
          if (!isCancelled && !controller.isClosed) {
            controller.add(
              OtaDownloadProgress(
                stage: OtaInstallStage.verifyingHash,
                receivedBytes: received,
                totalBytes: totalBytes > 0 ? totalBytes : received,
                localApkPath: partFile.path,
              ),
            );
          }

          final hashValid = await _matchesFileSha256(partFile, expectedSha256);
          if (!hashValid) {
            throw const AppException(
              code: 'OTA_CHECKSUM_MISMATCH',
              message:
                  'Mã kiểm tra toàn vẹn SHA-256 của gói APK không khớp. Đã xóa tệp và hủy cài đặt an toàn.',
            );
          }

          // 12. Atomic promote `.part` -> `.apk`.
          _safeDeleteFile(targetFile);
          await partFile.rename(targetFile.path);
          promotedToFinal = true;
          activePartFile = null;

          if (isCancelled) return;

          // 13. Native signing certificate lineage & package verification BEFORE installApk.
          await _verifySignatureBeforeInstall(targetFile);

          if (isCancelled) return;
          if (!controller.isClosed) {
            controller.add(
              OtaDownloadProgress(
                stage: OtaInstallStage.launchingInstaller,
                receivedBytes: received,
                totalBytes: totalBytes > 0 ? totalBytes : received,
                localApkPath: targetFile.path,
              ),
            );
          }

          final finalProgress = await _launchVerifiedInstaller(
            targetFile,
            received,
          );
          if (!isCancelled && !controller.isClosed) {
            controller.add(finalProgress);
          }
        } catch (error, stackTrace) {
          await cleanupAbortedResources();
          if (!isCancelled && !controller.isClosed) {
            controller.addError(error, stackTrace);
          }
        } finally {
          await cleanupAbortedResources();
          if (!controller.isClosed) {
            await controller.close();
          }
        }
      },
      onCancel: () async {
        isCancelled = true;
        await cleanupAbortedResources();
      },
    );

    return controller.stream;
  }

  Future<bool> openReleasePage(String url) async {
    if (await getDistributionChannel() == AppDistributionChannel.play) {
      return _updaterBridge.openExternalUrl(playStoreWebUrl);
    }
    if (!isTrustedReleasePageUrl(url)) {
      return false;
    }
    return _updaterBridge.openExternalUrl(url);
  }
}

class _SourceFetchOutcome {
  final bool succeeded;
  final AppReleaseManifest? manifest;

  const _SourceFetchOutcome({required this.succeeded, required this.manifest});
}

class _SelectedReleaseAssets {
  final String? apkUrl;
  final int? apkSizeBytes;
  final String? apkDigestSha256;
  final String? sidecarSha256Url;

  const _SelectedReleaseAssets({
    this.apkUrl,
    this.apkSizeBytes,
    this.apkDigestSha256,
    this.sidecarSha256Url,
  });
}
