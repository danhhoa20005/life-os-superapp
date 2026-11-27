import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:life_os/app/theme/app_theme.dart';
import 'package:life_os/core/error/app_exception.dart';
import 'package:life_os/core/services/native_app_updater_bridge.dart';
import 'package:life_os/core/usecases/usecase.dart';
import 'package:life_os/core/widgets/lifeos_top_toast.dart';
import 'package:life_os/features/app_update/data/datasources/app_update_remote_datasource.dart';
import 'package:life_os/features/app_update/data/repositories/app_update_repository_impl.dart';
import 'package:life_os/features/app_update/domain/entities/app_update_entities.dart';
import 'package:life_os/features/app_update/domain/repositories/app_update_repository.dart';
import 'package:life_os/features/app_update/domain/services/app_upgrade_compatibility_planner.dart';
import 'package:life_os/features/app_update/domain/usecases/app_update_usecases.dart';
import 'package:life_os/features/app_update/presentation/bloc/app_update_bloc.dart';
import 'package:life_os/features/app_update/presentation/widgets/app_update_widgets.dart';

class _SpyAppUpdateRepository implements AppUpdateRepository {
  int checkCount = 0;
  int downloadCount = 0;
  int openPageCount = 0;
  String? lastOpenedUrl;

  @override
  Future<Result<AppUpdateCheckResult>> checkForUpdate() async {
    checkCount++;
    return Success(
      AppUpdateCheckResult(
        installedVersion: '3.27.3',
        installedBuildNumber: 48,
        hasUpdate: false,
        isForceUpdate: false,
        checkedAt: DateTime(2026, 11, 27),
      ),
    );
  }

  @override
  Stream<Result<OtaDownloadProgress>> downloadAndInstallUpdate(
    AppReleaseManifest manifest,
  ) async* {
    downloadCount++;
    yield const Success(
      OtaDownloadProgress(
        stage: OtaInstallStage.downloading,
        receivedBytes: 1,
        totalBytes: 1,
      ),
    );
  }

  @override
  Future<Result<bool>> openReleasePage(String url) async {
    openPageCount++;
    lastOpenedUrl = url;
    return const Success(true);
  }
}

class _ChannelSpyBridge extends NativeAppUpdaterBridge {
  final String cacheDirPath;

  const _ChannelSpyBridge({required this.cacheDirPath})
    : super(
        fixedDistributionFlavor: 'github',
        fixedGitHubOtaEnabled: true,
        fixedInstalledMeta: const InstalledAppMeta(
          versionName: '3.27.3',
          buildNumber: 48,
          packageName: 'vn.lifeos.app.life_os',
          abi: 'arm64-v8a',
        ),
        forceAndroidPlatformForTest: true,
      );

  @override
  Future<String> getUpdateCacheDir() async => cacheDirPath;
}

AppReleaseManifest _validManifest({
  String version = '3.27.4',
  int buildNumber = 49,
  String minSupported = '1.0.0',
  String? apkUrl =
      'https://github.com/danhhoa20005/life-os-superapp/releases/download/v3.27.4/life-os-v3.27.4-github-arm64-v8a.apk',
  int? apkSizeBytes,
  String? apkSha256,
  String expectedPackageName = 'vn.lifeos.app.life_os',
}) {
  return AppReleaseManifest(
    latestVersion: version,
    latestBuildNumber: buildNumber,
    minSupportedVersion: minSupported,
    releaseTitle: 'LifeOS v$version',
    changelog: const ['Cải thiện bảo mật OTA'],
    apkDownloadUrl: apkUrl,
    htmlReleaseUrl:
        'https://github.com/danhhoa20005/life-os-superapp/releases/tag/v$version',
    apkSizeBytes: apkSizeBytes,
    apkSha256: apkSha256,
    publishedAt: DateTime(2026, 11, 27),
    sourceName: 'GitHub Releases',
    expectedPackageName: expectedPackageName,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const updaterChannel = MethodChannel('vn.lifeos.app/app_updater');

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(updaterChannel, null);
  });

  group('M15.01 — Version, Capability, Cache TTL, Backoff & Sanitization', () {
    test(
      'SemVer parses & compares numeric components, pre-release precedence, and rejects malformed/negative versions fail-closed',
      () {
        // Numeric comparison: 3.27.10 > 3.27.2
        final v3272 = SemanticAppVersion.parse('3.27.2+47');
        final v32710 = SemanticAppVersion.parse('3.27.10+55');
        expect(v32710.compareSemVer(v3272), greaterThan(0));
        expect(v32710.isNewerThan(v3272), isTrue);
        expect(v3272.isNewerThan(v32710), isFalse);

        // Pre-release ordering: alpha.2 < alpha.10 < beta < rc.1 < release
        final alpha2 = SemanticAppVersion.parse('3.28.0-alpha.2');
        final alpha10 = SemanticAppVersion.parse('3.28.0-alpha.10');
        final beta = SemanticAppVersion.parse('3.28.0-beta');
        final rc1 = SemanticAppVersion.parse('3.28.0-rc.1');
        final stable = SemanticAppVersion.parse('3.28.0');

        expect(alpha2.compareSemVer(alpha10), lessThan(0));
        expect(alpha10.compareSemVer(beta), lessThan(0));
        expect(beta.compareSemVer(rc1), lessThan(0));
        expect(rc1.compareSemVer(stable), lessThan(0));
        expect(stable.compareSemVer(rc1), greaterThan(0));
        expect(rc1.coreAndPreRelease, equals('3.28.0-rc.1'));

        // Fail-closed malformed versions
        const malformedInputs = <String>[
          '',
          '   ',
          'abc',
          '3.27',
          '3',
          'v',
          '-1.0.0',
          '3.-27.4',
          '3.27.-1',
          '3.27.4.5',
          '01.2.3',
          '3.02.4',
          '3.27.4-',
          '3.27.4+',
          '3.27.4-01',
          '3.27.4+-5',
          '3.27.4 rc1',
        ];
        for (final bad in malformedInputs) {
          expect(
            SemanticAppVersion.tryParse(bad),
            isNull,
            reason: 'Expected malformed version "$bad" to fail closed',
          );
          expect(
            () => SemanticAppVersion.parse(bad),
            throwsFormatException,
            reason: 'Expected parse("$bad") to throw FormatException',
          );
        }
      },
    );

    test(
      'AppVersionComparator evaluates SemVer and versionCode independently and blocks downgrades',
      () {
        // SemVer downgrade blocked even if versionCode is higher
        final semDowngrade = AppVersionComparator.evaluate(
          currentVersionName: '3.27.4',
          currentVersionCode: 49,
          remoteVersionName: '3.27.3',
          remoteVersionCode: 60,
        );
        expect(semDowngrade.isDowngrade, isTrue);
        expect(semDowngrade.hasUpdate, isFalse);
        expect(semDowngrade.rejectionCode, 'OTA_DOWNGRADE_BLOCKED');

        // versionCode downgrade blocked even if SemVer is higher
        final codeDowngrade = AppVersionComparator.evaluate(
          currentVersionName: '3.27.3',
          currentVersionCode: 48,
          remoteVersionName: '3.27.4',
          remoteVersionCode: 45,
        );
        expect(codeDowngrade.isDowngrade, isTrue);
        expect(codeDowngrade.hasUpdate, isFalse);
        expect(codeDowngrade.rejectionCode, 'OTA_DOWNGRADE_BLOCKED');

        // Malformed / negative versionCode rejected fail-closed
        final invalidVer = AppVersionComparator.evaluate(
          currentVersionName: '3.27.3',
          currentVersionCode: 48,
          remoteVersionName: '3.27',
          remoteVersionCode: 49,
        );
        expect(invalidVer.isInvalid, isTrue);
        expect(invalidVer.hasUpdate, isFalse);

        final negativeCode = AppVersionComparator.evaluate(
          currentVersionName: '3.27.3',
          currentVersionCode: 48,
          remoteVersionName: '3.27.4',
          remoteVersionCode: -1,
        );
        expect(negativeCode.isInvalid, isTrue);

        // Pre-release remote < stable installed -> downgrade blocked!
        final preDowngrade = AppVersionComparator.evaluate(
          currentVersionName: '3.28.0',
          currentVersionCode: 50,
          remoteVersionName: '3.28.0-rc.1',
          remoteVersionCode: 50,
        );
        expect(preDowngrade.isDowngrade, isTrue);
        expect(preDowngrade.hasUpdate, isFalse);

        // Same SemVer with higher versionCode -> valid build update
        final buildBump = AppVersionComparator.evaluate(
          currentVersionName: '3.27.4',
          currentVersionCode: 49,
          remoteVersionName: '3.27.4',
          remoteVersionCode: 50,
        );
        expect(buildBump.hasUpdate, isTrue);

        // Force update check against minSupportedVersion
        final forced = AppVersionComparator.evaluate(
          currentVersionName: '3.27.1',
          currentVersionCode: 40,
          remoteVersionName: '3.27.4',
          remoteVersionCode: 49,
          minSupportedVersion: '3.27.3',
        );
        expect(forced.hasUpdate, isTrue);
        expect(forced.isForceUpdate, isTrue);
      },
    );

    test(
      'Cache TTL avoids spamming GitHub API, exponential backoff retries transient 5xx, and offline/errors never block startup',
      () async {
        var now = DateTime.utc(2026, 11, 27, 10, 0, 0);
        var githubCalls = 0;
        final recordedDelays = <Duration>[];
        final sha = 'b' * 64;

        final ds = AppUpdateRemoteDataSource(
          firestore: FakeFirebaseFirestore(),
          updaterBridge: const NativeAppUpdaterBridge(
            fixedDistributionFlavor: 'github',
            fixedGitHubOtaEnabled: true,
            fixedInstalledMeta: InstalledAppMeta(
              versionName: '3.27.3',
              buildNumber: 48,
              packageName: 'vn.lifeos.app.life_os',
              abi: 'arm64-v8a',
            ),
          ),
          cacheTtl: const Duration(minutes: 15),
          initialBackoff: const Duration(milliseconds: 200),
          maxRetries: 2,
          clock: () => now,
          delayFn: (d) async => recordedDelays.add(d),
          httpClient: MockClient((req) async {
            githubCalls++;
            // Fail first 2 attempts with 503, succeed on 3rd attempt
            if (githubCalls <= 2) {
              return http.Response('Service Unavailable', 503);
            }
            return http.Response.bytes(
              utf8.encode(
                jsonEncode({
                  'tag_name': 'v3.28.0-rc.1+52',
                  'name':
                      '<script>alert(1)</script>LifeOS v3.28.0-rc.1 [evil](http://evil.example/a)',
                  'body':
                      '- Khắc phục OTA <img src=x onerror=alert(1)>\n'
                      '- Xem [chi tiết](javascript:alert(9)) và http://phish.example/steal\n'
                      '- SHA-256: $sha',
                  'html_url': 'http://phish.example/fake-release',
                  'published_at': '2026-11-27T10:00:00Z',
                  'assets': [
                    {
                      'name': 'life-os-v3.28.0-rc.1-github-arm64-v8a.apk',
                      'browser_download_url':
                          'https://github.com/danhhoa20005/life-os-superapp/releases/download/v3.28.0-rc.1/life-os.apk',
                      'size': 2048,
                      'digest': 'sha256:$sha',
                    },
                  ],
                }),
              ),
              200,
              headers: const {
                'content-type': 'application/json; charset=utf-8',
              },
            );
          }),
        );

        final first = await ds.fetchLatestManifest();
        expect(first, isNotNull);
        expect(first!.latestVersion, '3.28.0-rc.1');
        expect(first.latestBuildNumber, 52);
        expect(recordedDelays, const <Duration>[
          Duration(milliseconds: 200),
          Duration(milliseconds: 400),
        ]);
        expect(githubCalls, 3);

        // Sanitized title, changelog, and untrusted htmlReleaseUrl replaced with official default
        expect(first.releaseTitle, isNot(contains('<script')));
        expect(first.releaseTitle, isNot(contains('http://evil')));
        expect(
          first.changelog.join('\n'),
          isNot(
            anyOf(
              contains('<img'),
              contains('javascript:'),
              contains('http://phish'),
            ),
          ),
        );
        expect(
          first.htmlReleaseUrl,
          AppUpdateRemoteDataSource.defaultGithubReleasesUrl,
        );

        // Subsequent calls within 15 min TTL make 0 HTTP calls!
        now = now.add(const Duration(minutes: 10));
        final second = await ds.fetchLatestManifest();
        expect(second, equals(first));
        expect(githubCalls, 3);

        // After TTL expires, refreshes cleanly (1 more HTTP call)
        now = now.add(const Duration(minutes: 6));
        final third = await ds.fetchLatestManifest();
        expect(third, equals(first));
        expect(githubCalls, 4);

        // Offline / server error must NEVER throw or block startup in Repository / BLoC
        var offlineCalls = 0;
        final offlineDs = AppUpdateRemoteDataSource(
          firestore: FakeFirebaseFirestore(),
          updaterBridge: const NativeAppUpdaterBridge(
            fixedDistributionFlavor: 'github',
            fixedGitHubOtaEnabled: true,
          ),
          delayFn: (_) async {},
          httpClient: MockClient((_) async {
            offlineCalls++;
            throw const SocketException('Network unreachable');
          }),
        );
        final repo = AppUpdateRepositoryImpl(offlineDs);
        final checkRes = await repo.checkForUpdate();
        expect(checkRes.isSuccess, isTrue);
        expect(checkRes.valueOrNull?.hasUpdate, isFalse);
        expect(checkRes.valueOrNull?.isOfflineOrDeferred, isTrue);
        expect(offlineCalls, 3); // 1 initial + 2 retries

        // Rate-limited 429 must NOT spam retries
        var rateLimitedCalls = 0;
        final rateLimitDs = AppUpdateRemoteDataSource(
          firestore: FakeFirebaseFirestore(),
          updaterBridge: const NativeAppUpdaterBridge(
            fixedDistributionFlavor: 'github',
            fixedGitHubOtaEnabled: true,
          ),
          delayFn: (_) async {},
          httpClient: MockClient((_) async {
            rateLimitedCalls++;
            return http.Response('rate limited', 429);
          }),
        );
        expect(await rateLimitDs.fetchLatestManifest(), isNull);
        expect(rateLimitedCalls, 1);
      },
    );

    test(
      'AppReleaseSanitizer strips HTML, entity-encoded script tags, dangerous schemes & bidi chars',
      () {
        final cleaned = AppReleaseSanitizer.sanitizeLine(
          '&lt;script&gt;steal()&lt;/script&gt;<iframe src="x"></iframe>\u202E[Bấm đây](javascript:alert(1)) https://evil.com/a http://x.y Bảo mật &amp; Ổn định',
        );
        expect(cleaned, isNot(contains('script')));
        expect(cleaned, isNot(contains('iframe')));
        expect(cleaned, isNot(contains('javascript:')));
        expect(cleaned, isNot(contains('evil.com')));
        expect(cleaned, isNot(contains('\u202E')));
        expect(cleaned, contains('Bấm đây'));
        expect(cleaned, contains('Bảo mật & Ổn định'));
      },
    );

    test(
      'Repeated silent check (startup + auth transition) keeps updateAvailable state cleanly via cache TTL',
      () async {
        final fakeFs = FakeFirebaseFirestore();
        await fakeFs.collection('app_config').doc('release_manifest').set({
          'latestVersion': '1.1.0',
          'latestBuildNumber': 2,
          'minSupportedVersion': '1.0.0',
          'releaseTitle': 'Life OS v1.1.0 — Bản nâng cấp Siêu ứng dụng',
          'changelog': <String>[
            'Thêm cơ chế cập nhật OTA tự động trực tiếp từ GitHub Releases',
          ],
          'htmlReleaseUrl':
              'https://github.com/danhhoa20005/life-os-superapp/releases/tag/v1.1.0',
        });
        final dsCompat = AppUpdateRemoteDataSource(
          firestore: fakeFs,
          updaterBridge: const NativeAppUpdaterBridge(
            fixedInstalledMeta: InstalledAppMeta(
              versionName: '1.0.0',
              buildNumber: 1,
              packageName: 'vn.lifeos.app.life_os',
              abi: 'arm64-v8a',
            ),
          ),
          httpClient: MockClient(
            (_) async => http.Response(
              '{"tag_name":"v1.1.0+2","name":"Life OS v1.1.0","body":"- OTA Auto Update","html_url":"https://github.com/danhhoa20005/life-os-superapp/releases/tag/v1.1.0"}',
              200,
            ),
          ),
        );
        final repoCompat = AppUpdateRepositoryImpl(dsCompat);
        final blocCompat = AppUpdateBloc(
          checkForUpdate: CheckForAppUpdateUseCase(repoCompat),
          downloadAndInstall: DownloadAndInstallUpdateUseCase(repoCompat),
          openReleasePage: OpenReleasePageUseCase(repoCompat),
        );
        addTearDown(blocCompat.close);
        blocCompat.add(const AppUpdateCheckRequested(silent: true));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        blocCompat.add(const AppUpdateCheckRequested(silent: true));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(blocCompat.state.status, AppUpdateStatus.updateAvailable);
        expect(blocCompat.state.hasUpdate, isTrue);
        expect(blocCompat.state.manifest?.latestVersion, '1.1.0');
      },
    );

    testWidgets(
      'AppUpdateBanner renders ota_app_update_banner cleanly with 1.0.0+1 -> 1.1.0+2 double check in Light & Dark modes at 360x800 @ 1.25x',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeFs = FakeFirebaseFirestore();
        await fakeFs.collection('app_config').doc('release_manifest').set({
          'latestVersion': '1.1.0',
          'latestBuildNumber': 2,
          'minSupportedVersion': '1.0.0',
          'releaseTitle': 'Life OS v1.1.0 — Bản nâng cấp Siêu ứng dụng',
          'changelog': <String>[
            'Thêm cơ chế cập nhật OTA tự động trực tiếp từ GitHub Releases',
            'Tích hợp Mã QR quyết toán nhóm chuẩn VietQR / SePay',
          ],
          'htmlReleaseUrl':
              'https://github.com/danhhoa20005/life-os-superapp/releases/tag/v1.1.0',
        });
        final dsCompat = AppUpdateRemoteDataSource(
          firestore: fakeFs,
          updaterBridge: const NativeAppUpdaterBridge(
            fixedInstalledMeta: InstalledAppMeta(
              versionName: '1.0.0',
              buildNumber: 1,
              packageName: 'vn.lifeos.app.life_os',
              abi: 'arm64-v8a',
            ),
          ),
          httpClient: MockClient(
            (_) async => http.Response(
              '{"tag_name":"v1.1.0+2","name":"Life OS v1.1.0","body":"- OTA Auto Update\\n- VietQR Settlement","html_url":"https://github.com/danhhoa20005/life-os-superapp/releases/tag/v1.1.0"}',
              200,
            ),
          ),
        );
        final repoCompat = AppUpdateRepositoryImpl(dsCompat);

        for (final theme in <ThemeData>[AppTheme.light(), AppTheme.dark()]) {
          await tester.pumpWidget(
            MediaQuery(
              data: const MediaQueryData(
                size: Size(360, 800),
                textScaler: TextScaler.linear(1.25),
              ),
              child: MaterialApp(
                key: ValueKey<Brightness>(theme.brightness),
                theme: theme,
                builder: (context, child) => LifeOsTopToastHost(child: child!),
                home: BlocProvider<AppUpdateBloc>(
                  create: (_) => AppUpdateBloc(
                    checkForUpdate: CheckForAppUpdateUseCase(repoCompat),
                    downloadAndInstall: DownloadAndInstallUpdateUseCase(
                      repoCompat,
                    ),
                    openReleasePage: OpenReleasePageUseCase(repoCompat),
                  )..add(const AppUpdateCheckRequested(silent: true)),
                  child: Scaffold(
                    body: ListView.builder(
                      itemCount: 1,
                      itemBuilder: (_, _) => const AppUpdateBanner(),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('ota_app_update_banner')),
            findsOneWidget,
          );
          expect(find.textContaining('v1.1.0'), findsWidgets);

          final detailsToggle = find.byKey(
            const Key('ota_banner_details_toggle'),
          );
          await tester.ensureVisible(detailsToggle);
          await tester.tap(detailsToggle);
          await tester.pumpAndSettle();
          expect(find.textContaining('vn.lifeos.app.life_os'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      },
    );
  });

  group('M15.02 [P0] — OTA Trust Chain (GitHub Flavor)', () {
    test(
      'Allowlist rejects HTTP, foreign GitHub repos, firebasestorage, userinfo spoofing, custom ports & path traversal',
      () {
        expect(
          AppUpdateRemoteDataSource.isTrustedDownloadUrl(
            'https://github.com/danhhoa20005/life-os-superapp/releases/download/v3.27.4/life-os.apk',
          ),
          isTrue,
        );
        expect(
          AppUpdateRemoteDataSource.isTrustedDownloadUrl(
            'https://objects.githubusercontent.com/github-production-release-asset-2e65be/app.apk',
          ),
          isTrue,
        );
        expect(
          AppUpdateRemoteDataSource.isTrustedDownloadUrl(
            'https://release-assets.githubusercontent.com/gh-assets/app.apk',
          ),
          isTrue,
        );

        const untrusted = <String>[
          'http://github.com/danhhoa20005/life-os-superapp/releases/download/v3.27.4/app.apk',
          'https://github.com/attacker/life-os-superapp/releases/download/v3.27.4/app.apk',
          'https://github.com/danhhoa20005/other-repo/releases/download/v3.27.4/app.apk',
          'https://github.com/danhhoa20005/life-os-superapp/archive/main.zip',
          'https://firebasestorage.googleapis.com/v0/b/x/o/app.apk',
          'https://github.com@evil.com/danhhoa20005/life-os-superapp/releases/download/v3.27.4/app.apk',
          'https://github.com:8443/danhhoa20005/life-os-superapp/releases/download/v3.27.4/app.apk',
          'https://github.com/danhhoa20005/life-os-superapp/releases/download/v3.27.4/../../evil.apk',
          'https://github.com/danhhoa20005/life-os-superapp/releases/download/v3.27.4/%2e%2e/evil.apk',
          'https://github.com/danhhoa20005/life-os-superapp/releases/download/v3.27.4/%252e%252e/evil.apk',
          'https://objects.githubusercontent.com/bucket/..\\evil.apk',
          'https://evil-cdn.example.com/app.apk',
        ];
        for (final url in untrusted) {
          expect(
            AppUpdateRemoteDataSource.isTrustedDownloadUrl(url),
            isFalse,
            reason: 'Expected $url to be rejected by strict OTA allowlist',
          );
        }
      },
    );

    test(
      'Blocks redirects outside trusted CDN allowlist, allows trusted GitHub -> objects CDN redirect, and cleans up on failure',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final tempDir = await Directory.systemTemp.createTemp('w7_ota_redir_');
        addTearDown(() async {
          if (tempDir.existsSync()) await tempDir.delete(recursive: true);
        });

        var installInvocations = 0;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(updaterChannel, (call) async {
              if (call.method == 'verifyApkSignature') {
                return <String, dynamic>{
                  'signatureStatus': 'MATCH',
                  'status': 'MATCH',
                  'valid': true,
                };
              }
              if (call.method == 'installApk') {
                installInvocations++;
                return 'INSTALLER_LAUNCHED';
              }
              return null;
            });

        final apkBytes = utf8.encode('LIFEOS_SIGNED_3274_PAYLOAD');
        final sha = sha256.convert(apkBytes).toString();
        final bridge = _ChannelSpyBridge(cacheDirPath: tempDir.path);

        // 1. Malicious 302 redirect to http:// or evil host MUST fail-closed with 0 installApk!
        final evilRedirectDs = AppUpdateRemoteDataSource(
          firestore: FakeFirebaseFirestore(),
          updaterBridge: bridge,
          httpClient: MockClient.streaming((req, _) async {
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              302,
              headers: const {
                'location': 'https://evil-attacker.example/malware.apk',
              },
            );
          }),
        );

        await expectLater(
          evilRedirectDs
              .downloadAndInstall(
                _validManifest(apkSizeBytes: apkBytes.length, apkSha256: sha),
              )
              .drain<void>(),
          throwsA(
            isA<AppException>().having(
              (e) => e.code,
              'code',
              'OTA_UNTRUSTED_REDIRECT',
            ),
          ),
        );
        expect(installInvocations, 0);
        expect(tempDir.listSync(), isEmpty);

        // 2. Trusted 302 redirect from github.com -> objects.githubusercontent.com succeeds!
        final trustedRedirectDs = AppUpdateRemoteDataSource(
          firestore: FakeFirebaseFirestore(),
          updaterBridge: bridge,
          httpClient: MockClient.streaming((req, _) async {
            if (req.url.host == 'github.com') {
              return http.StreamedResponse(
                const Stream<List<int>>.empty(),
                302,
                headers: const {
                  'location':
                      'https://objects.githubusercontent.com/github-production-release-asset/life-os.apk',
                },
              );
            }
            return http.StreamedResponse(
              Stream<List<int>>.fromIterable([apkBytes]),
              200,
              contentLength: apkBytes.length,
            );
          }),
        );

        final stages = await trustedRedirectDs
            .downloadAndInstall(
              _validManifest(apkSizeBytes: apkBytes.length, apkSha256: sha),
            )
            .map((p) => p.stage)
            .toList();
        expect(stages, contains(OtaInstallStage.verifyingHash));
        expect(stages.last, OtaInstallStage.installerLaunched);
        expect(installInvocations, 1);
        expect(File('${tempDir.path}/life-os-3.27.4.apk').existsSync(), isTrue);
        expect(
          File('${tempDir.path}/life-os-3.27.4.apk.part').existsSync(),
          isFalse,
        );
      },
    );

    test(
      'Never invokes installApk on wrong cert, unreadable cert, wrong package, truncated APK, oversized APK, interrupted stream, cancellation, or downgrade, and always deletes temp/bad files',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final tempDir = await Directory.systemTemp.createTemp('w7_ota_p0_');
        addTearDown(() async {
          if (tempDir.existsSync()) await tempDir.delete(recursive: true);
        });

        final apkBytes = utf8.encode('VALID_BINARY_FOR_TRUST_TESTS_3274');
        final sha = sha256.convert(apkBytes).toString();
        final bridge = _ChannelSpyBridge(cacheDirPath: tempDir.path);

        var installInvocations = 0;
        var sigStatusToReturn = 'MISMATCH';
        var sigErrCodeToReturn = 'CERT_MISMATCH';

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(updaterChannel, (call) async {
              if (call.method == 'verifyApkSignature') {
                return <String, dynamic>{
                  'signatureStatus': sigStatusToReturn,
                  'status': sigStatusToReturn,
                  'valid': sigStatusToReturn == 'MATCH',
                  'errorCode': sigErrCodeToReturn,
                  'reason': 'Chữ ký không khớp ($sigErrCodeToReturn)',
                };
              }
              if (call.method == 'installApk') {
                installInvocations++;
                return 'INSTALLER_LAUNCHED';
              }
              return null;
            });

        // A. Wrong signing cert -> deletes APK, 0 installApk
        final validHttpDs = AppUpdateRemoteDataSource(
          firestore: FakeFirebaseFirestore(),
          updaterBridge: bridge,
          httpClient: MockClient(
            (_) async => http.Response.bytes(apkBytes, 200),
          ),
        );
        await expectLater(
          validHttpDs
              .downloadAndInstall(
                _validManifest(apkSizeBytes: apkBytes.length, apkSha256: sha),
              )
              .drain<void>(),
          throwsA(
            isA<AppException>().having(
              (e) => e.code,
              'code',
              'OTA_CERT_MISMATCH',
            ),
          ),
        );
        expect(installInvocations, 0);
        expect(tempDir.listSync(), isEmpty);

        // B. Unreadable cert -> deletes APK, 0 installApk
        sigStatusToReturn = 'UNREADABLE';
        sigErrCodeToReturn = 'CERT_UNREADABLE';
        await expectLater(
          validHttpDs
              .downloadAndInstall(
                _validManifest(apkSizeBytes: apkBytes.length, apkSha256: sha),
              )
              .drain<void>(),
          throwsA(
            isA<AppException>().having(
              (e) => e.code,
              'code',
              'OTA_CERT_UNREADABLE',
            ),
          ),
        );
        expect(installInvocations, 0);
        expect(tempDir.listSync(), isEmpty);

        // C. Wrong expected packageName -> 0 HTTP, 0 installApk
        var httpCalledForWrongPkg = false;
        final wrongPkgDs = AppUpdateRemoteDataSource(
          firestore: FakeFirebaseFirestore(),
          updaterBridge: bridge,
          httpClient: MockClient((_) async {
            httpCalledForWrongPkg = true;
            return http.Response.bytes(apkBytes, 200);
          }),
        );
        await expectLater(
          wrongPkgDs
              .downloadAndInstall(
                _validManifest(
                  apkSizeBytes: apkBytes.length,
                  apkSha256: sha,
                  expectedPackageName: 'com.evil.clone',
                ),
              )
              .drain<void>(),
          throwsA(
            isA<AppException>().having(
              (e) => e.code,
              'code',
              'OTA_PACKAGE_MISMATCH',
            ),
          ),
        );
        expect(httpCalledForWrongPkg, isFalse);
        expect(installInvocations, 0);

        // D. Truncated APK (stream ends early with fewer bytes than Content-Length / expectedSize)
        sigStatusToReturn = 'MATCH';
        sigErrCodeToReturn = '';
        final truncatedDs = AppUpdateRemoteDataSource(
          firestore: FakeFirebaseFirestore(),
          updaterBridge: bridge,
          httpClient: MockClient.streaming((req, _) async {
            return http.StreamedResponse(
              Stream<List<int>>.fromIterable([apkBytes.sublist(0, 10)]),
              200,
              contentLength: apkBytes.length,
            );
          }),
        );
        await expectLater(
          truncatedDs
              .downloadAndInstall(
                _validManifest(apkSizeBytes: apkBytes.length, apkSha256: sha),
              )
              .drain<void>(),
          throwsA(
            isA<AppException>().having(
              (e) => e.code,
              'code',
              'OTA_TRUNCATED_APK',
            ),
          ),
        );
        expect(installInvocations, 0);
        expect(tempDir.listSync(), isEmpty);

        // E. Exceeds hard maxApkBytes cap -> aborts and cleans .part!
        final cappedDs = AppUpdateRemoteDataSource(
          firestore: FakeFirebaseFirestore(),
          updaterBridge: bridge,
          maxApkBytes: 16,
          httpClient: MockClient.streaming((req, _) async {
            return http.StreamedResponse(
              Stream<List<int>>.fromIterable([List<int>.filled(24, 65)]),
              200,
            );
          }),
        );
        await expectLater(
          cappedDs
              .downloadAndInstall(_validManifest(apkSha256: sha))
              .drain<void>(),
          throwsA(
            isA<AppException>().having(
              (e) => e.code,
              'code',
              'OTA_APK_TOO_LARGE',
            ),
          ),
        );
        expect(installInvocations, 0);
        expect(tempDir.listSync(), isEmpty);

        // F. Interrupted network stream -> cleans .part, 0 installApk
        final interruptedDs = AppUpdateRemoteDataSource(
          firestore: FakeFirebaseFirestore(),
          updaterBridge: bridge,
          httpClient: MockClient.streaming((req, _) async {
            return http.StreamedResponse(
              Stream<List<int>>.fromFutures([
                Future.value(apkBytes.sublist(0, 12)),
                Future<List<int>>.error(
                  const SocketException('Connection reset'),
                ),
              ]),
              200,
              contentLength: apkBytes.length,
            );
          }),
        );
        await expectLater(
          interruptedDs
              .downloadAndInstall(
                _validManifest(apkSizeBytes: apkBytes.length, apkSha256: sha),
              )
              .drain<void>(),
          throwsA(isA<SocketException>()),
        );
        expect(installInvocations, 0);
        expect(tempDir.listSync(), isEmpty);

        // G. Stream cancelled mid-download -> cleans .part, 0 installApk
        final chunk1Ready = Completer<void>();
        final cancelController = StreamController<List<int>>();
        final cancelDs = AppUpdateRemoteDataSource(
          firestore: FakeFirebaseFirestore(),
          updaterBridge: bridge,
          httpClient: MockClient.streaming((req, _) async {
            cancelController.add(apkBytes.sublist(0, 8));
            if (!chunk1Ready.isCompleted) chunk1Ready.complete();
            return http.StreamedResponse(
              cancelController.stream,
              200,
              contentLength: apkBytes.length,
            );
          }),
        );
        final sub = cancelDs
            .downloadAndInstall(
              _validManifest(apkSizeBytes: apkBytes.length, apkSha256: sha),
            )
            .listen((_) {});
        await chunk1Ready.future;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(
          File('${tempDir.path}/life-os-3.27.4.apk.part').existsSync(),
          isTrue,
        );
        await sub.cancel();
        await cancelController.close();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(tempDir.listSync(), isEmpty);
        expect(installInvocations, 0);
      },
    );

    test(
      'Blocks downgrade, rejects cached APK on cert mismatch, and cleans .part on download timeout',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final tempDir = await Directory.systemTemp.createTemp('w7_ota_p0_b_');
        addTearDown(() async {
          if (tempDir.existsSync()) await tempDir.delete(recursive: true);
        });

        final apkBytes = utf8.encode('VALID_BINARY_FOR_TRUST_TESTS_3274');
        final sha = sha256.convert(apkBytes).toString();
        final bridge = _ChannelSpyBridge(cacheDirPath: tempDir.path);
        var installInvocations = 0;
        var sigStatusToReturn = 'MISMATCH';
        final sigErrCodeToReturn = 'CERT_MISMATCH';

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(updaterChannel, (call) async {
              if (call.method == 'verifyApkSignature') {
                return <String, dynamic>{
                  'signatureStatus': sigStatusToReturn,
                  'status': sigStatusToReturn,
                  'valid': sigStatusToReturn == 'MATCH',
                  'errorCode': sigErrCodeToReturn,
                  'reason': 'Chữ ký không khớp ($sigErrCodeToReturn)',
                };
              }
              if (call.method == 'installApk') {
                installInvocations++;
                return 'INSTALLER_LAUNCHED';
              }
              return null;
            });

        final validHttpDs = AppUpdateRemoteDataSource(
          firestore: FakeFirebaseFirestore(),
          updaterBridge: bridge,
          httpClient: MockClient(
            (_) async => http.Response.bytes(apkBytes, 200),
          ),
        );

        // H. Downgrade in downloadAndInstall -> OTA_DOWNGRADE_BLOCKED, 0 installApk
        await expectLater(
          validHttpDs
              .downloadAndInstall(
                _validManifest(
                  version: '3.27.2',
                  buildNumber: 47,
                  apkSizeBytes: apkBytes.length,
                  apkSha256: sha,
                ),
              )
              .drain<void>(),
          throwsA(
            isA<AppException>().having(
              (e) => e.code,
              'code',
              'OTA_DOWNGRADE_BLOCKED',
            ),
          ),
        );
        expect(installInvocations, 0);

        // I. Cached APK with valid SHA-256 MUST still pass verifyApkSignature; MISMATCH deletes cache & 0 installApk!
        final preCached = File('${tempDir.path}/life-os-3.27.4.apk');
        await preCached.writeAsBytes(apkBytes);
        var httpHitForCache = false;
        final cacheVerifyDs = AppUpdateRemoteDataSource(
          firestore: FakeFirebaseFirestore(),
          updaterBridge: bridge,
          httpClient: MockClient((_) async {
            httpHitForCache = true;
            return http.Response.bytes(apkBytes, 200);
          }),
        );
        await expectLater(
          cacheVerifyDs
              .downloadAndInstall(
                _validManifest(apkSizeBytes: apkBytes.length, apkSha256: sha),
              )
              .drain<void>(),
          throwsA(
            isA<AppException>().having(
              (e) => e.code,
              'code',
              'OTA_CERT_MISMATCH',
            ),
          ),
        );
        expect(httpHitForCache, isFalse);
        expect(preCached.existsSync(), isFalse);
        expect(installInvocations, 0);

        // J. Download stream timeout cleans `.part` and never invokes installApk
        sigStatusToReturn = 'MATCH';
        final stallController = StreamController<List<int>>();
        final timeoutDs = AppUpdateRemoteDataSource(
          firestore: FakeFirebaseFirestore(),
          updaterBridge: bridge,
          downloadTimeout: const Duration(milliseconds: 25),
          httpClient: MockClient.streaming((req, _) async {
            stallController.add(apkBytes.sublist(0, 6));
            return http.StreamedResponse(
              stallController.stream,
              200,
              contentLength: apkBytes.length,
            );
          }),
        );
        await expectLater(
          timeoutDs
              .downloadAndInstall(
                _validManifest(apkSizeBytes: apkBytes.length, apkSha256: sha),
              )
              .drain<void>(),
          throwsA(
            isA<AppException>().having(
              (e) => e.code,
              'code',
              'TIMEOUT_FAILURE',
            ),
          ),
        );
        await stallController.close();
        expect(tempDir.listSync(), isEmpty);
        expect(installInvocations, 0);
      },
    );

    test(
      'Sidecar checksum mismatch with GitHub asset digest fails closed and ignores filename inside .sha256',
      () async {
        final realBytes = utf8.encode('OFFICIAL_APK');
        final shaA = sha256.convert(realBytes).toString();
        final shaB = 'f' * 64;

        final conflictDs = AppUpdateRemoteDataSource(
          firestore: FakeFirebaseFirestore(),
          updaterBridge: const NativeAppUpdaterBridge(
            fixedDistributionFlavor: 'github',
            fixedGitHubOtaEnabled: true,
          ),
          httpClient: MockClient((req) async {
            if (req.url.host == 'api.github.com') {
              return http.Response(
                jsonEncode({
                  'tag_name': 'v3.27.4+49',
                  'name': 'LifeOS 3.27.4',
                  'body': 'SHA-256: $shaA',
                  'html_url':
                      'https://github.com/danhhoa20005/life-os-superapp/releases/tag/v3.27.4',
                  'published_at': '2026-11-27T10:00:00Z',
                  'assets': [
                    {
                      'name': 'life-os-v3.27.4.apk',
                      'browser_download_url':
                          'https://github.com/danhhoa20005/life-os-superapp/releases/download/v3.27.4/life-os-v3.27.4.apk',
                      'size': realBytes.length,
                      'digest': 'sha256:$shaA',
                    },
                    {
                      'name': 'life-os-v3.27.4.apk.sha256',
                      'browser_download_url':
                          'https://github.com/danhhoa20005/life-os-superapp/releases/download/v3.27.4/life-os-v3.27.4.apk.sha256',
                    },
                  ],
                }),
                200,
              );
            }
            if (req.url.path.endsWith('.sha256')) {
              // Conflicting digest + malicious filename inside sidecar
              return http.Response('$shaB  ../../evil.apk', 200);
            }
            return http.Response('', 404);
          }),
        );

        final manifest = await conflictDs.fetchLatestManifest();
        expect(manifest, isNotNull);
        // Conflict forces apkSha256 to null (fail-closed -> cannot install!)
        expect(manifest!.apkSha256, isNull);
      },
    );
  });

  group('M15.03 [P0] — Play Flavor Policy Short-Circuit Across All Layers', () {
    test(
      'Domain, Repository, DataSource, and BLoC short-circuit Play flavor with 0 HTTP and 0 installApk',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        var httpRequests = 0;
        final channelInvocations = <String>[];

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(updaterChannel, (call) async {
              channelInvocations.add(call.method);
              if (call.method == 'getInstalledAppVersion') {
                return <String, dynamic>{
                  'versionName': '3.27.3',
                  'buildNumber': 48,
                  'packageName': 'vn.lifeos.app.life_os',
                  'abi': 'arm64-v8a',
                };
              }
              return null;
            });

        // 1. Domain layer short-circuit via compile-time/policy override
        final spyRepo = _SpyAppUpdateRepository();
        final domainCheckUseCase = CheckForAppUpdateUseCase(
          spyRepo,
          isGithubOtaEnabledOverride: false,
        );
        final domainDownloadUseCase = DownloadAndInstallUpdateUseCase(
          spyRepo,
          isGithubOtaEnabledOverride: false,
        );
        final domainCheckRes = await domainCheckUseCase(const NoParams());
        expect(domainCheckRes.isSuccess, isTrue);
        expect(domainCheckRes.valueOrNull?.isManagedByPlayStore, isTrue);
        expect(domainCheckRes.valueOrNull?.hasUpdate, isFalse);
        expect(spyRepo.checkCount, 0);

        final domainDlRes = await domainDownloadUseCase(
          _validManifest(apkSha256: 'a' * 64),
        ).toList();
        expect(domainDlRes.single.isFailure, isTrue);
        expect(
          domainDlRes.single.failureOrNull?.code,
          'OTA_DISABLED_PLAY_FLAVOR',
        );
        expect(spyRepo.downloadCount, 0);

        // 2. DataSource + Repository + BLoC short-circuit with Play bridge
        final firestore = FakeFirebaseFirestore();
        await firestore.collection('app_config').doc('release_manifest').set({
          'latestVersion': '9.9.9',
          'latestBuildNumber': 999,
          'apkDownloadUrl':
              'https://github.com/danhhoa20005/life-os-superapp/releases/download/v9.9.9/app.apk',
          'apkSha256': 'a' * 64,
        });

        const playBridge = NativeAppUpdaterBridge(
          fixedDistributionFlavor: 'play',
          fixedGitHubOtaEnabled: false,
          forceAndroidPlatformForTest: true,
        );
        final playDs = AppUpdateRemoteDataSource(
          firestore: firestore,
          updaterBridge: playBridge,
          httpClient: MockClient((_) async {
            httpRequests++;
            return http.Response('{}', 200);
          }),
        );
        final playRepo = AppUpdateRepositoryImpl(playDs);
        final playBloc = AppUpdateBloc(
          checkForUpdate: CheckForAppUpdateUseCase(playRepo),
          downloadAndInstall: DownloadAndInstallUpdateUseCase(playRepo),
          openReleasePage: OpenReleasePageUseCase(playRepo),
        );
        addTearDown(playBloc.close);

        final playStateFuture = playBloc.stream.firstWhere(
          (s) => s.status == AppUpdateStatus.managedByPlayStore,
        );
        playBloc.add(const AppUpdateCheckRequested(silent: false));
        final playState = await playStateFuture;

        expect(playState.status, AppUpdateStatus.managedByPlayStore);
        expect(playState.isManagedByPlayStore, isTrue);
        expect(playState.hasUpdate, isFalse);
        expect(playState.manifest, isNull);

        // Attempting download on Play flavor short-circuits cleanly
        playBloc.add(const AppUpdateDownloadRequested());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(playBloc.state.status, AppUpdateStatus.managedByPlayStore);
        expect(httpRequests, 0);
        expect(channelInvocations, isNot(contains('installApk')));
        expect(channelInvocations, isNot(contains('verifyApkSignature')));
        expect(channelInvocations, isNot(contains('getUpdateCacheDir')));
      },
    );

    testWidgets(
      'Play flavor widgets hide GitHub OTA banner/download controls and render Play Store action cleanly at 360x800 @ 1.25x in Light & Dark modes',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        for (final brightness in [Brightness.light, Brightness.dark]) {
          final spyRepo = _SpyAppUpdateRepository();

          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('play_app_${brightness.name}'),
              theme: brightness == Brightness.light
                  ? AppTheme.light()
                  : AppTheme.dark(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(1.25)),
                child: LifeOsTopToastHost(child: child!),
              ),
              home: BlocProvider<AppUpdateBloc>(
                create: (_) => AppUpdateBloc(
                  checkForUpdate: CheckForAppUpdateUseCase(
                    spyRepo,
                    isGithubOtaEnabledOverride: false,
                  ),
                  downloadAndInstall: DownloadAndInstallUpdateUseCase(
                    spyRepo,
                    isGithubOtaEnabledOverride: false,
                  ),
                  openReleasePage: OpenReleasePageUseCase(
                    spyRepo,
                    isGithubOtaEnabledOverride: false,
                  ),
                  isGithubOtaEnabledOverride: false,
                )..add(const AppUpdateCheckRequested(silent: true)),
                child: const Scaffold(
                  body: SingleChildScrollView(
                    child: Column(
                      children: [AppUpdateBanner(), AppUpdateSettingsCard()],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('ota_app_update_banner')), findsNothing);
          expect(find.byKey(const Key('ota_install_now_button')), findsNothing);
          expect(
            find.byKey(const Key('profile_download_update_button')),
            findsNothing,
          );
          expect(
            find.byKey(const Key('play_store_update_button')),
            findsOneWidget,
          );

          await tester.ensureVisible(
            find.byKey(const Key('play_store_update_button')),
          );
          await tester.tap(find.byKey(const Key('play_store_update_button')));
          await tester.pumpAndSettle();
          expect(spyRepo.openPageCount, 1);
          expect(
            spyRepo.lastOpenedUrl,
            AppUpdateRemoteDataSource.playStoreWebUrl,
          );
          expect(tester.takeException(), isNull);
        }
      },
    );
  });

  group('M15.04 [P0] — Upgrade & Rollback Compatibility Planner', () {
    const planner = AppUpgradeCompatibilityPlanner();

    test(
      'Evaluates v3.27.1, v3.27.2, v3.27.3 -> v3.27.4+ across github and play flavors with backup schema v1..v4',
      () {
        for (final origin in const [
          (ver: '3.27.1', build: 45),
          (ver: '3.27.2', build: 47),
          (ver: '3.27.3', build: 48),
        ]) {
          for (final flavor in const [
            AppDistributionChannel.github,
            AppDistributionChannel.play,
          ]) {
            for (final schemaVer in const [1, 2, 3, 4]) {
              final plan = planner.planUpgrade(
                UpgradeCompatibilityInput(
                  currentVersion: origin.ver,
                  currentBuildNumber: origin.build,
                  targetVersion: '3.27.4',
                  targetBuildNumber: 49,
                  currentFlavor: flavor,
                  targetFlavor: flavor,
                  backupSchemaVersion: schemaVer,
                  availableDiskBytes: 512 * 1024 * 1024,
                  currentSigningCertSha256: 'a' * 64,
                  targetSigningCertSha256: 'a' * 64,
                ),
              );

              expect(plan.canProceedInPlaceInstall, isTrue);
              expect(plan.allowAutoUninstall, isFalse);
              expect(plan.hasSignatureLineageMismatch, isFalse);
              expect(
                plan.requiredAction,
                flavor == AppDistributionChannel.github
                    ? UpgradeRemediationAction.proceedInPlace
                    : UpgradeRemediationAction.managedByPlayStore,
              );
              if (schemaVer < 4) {
                expect(
                  plan.subsystems.backupSchema,
                  UpgradeSubsystemStatus.requiresPreUpgradeFlush,
                );
              } else {
                expect(
                  plan.subsystems.backupSchema,
                  UpgradeSubsystemStatus.compatible,
                );
              }
            }
          }
        }

        // Unsupported backup schema v5 / v0 is blocked fail-closed
        final futureSchemaPlan = planner.planUpgrade(
          const UpgradeCompatibilityInput(
            currentVersion: '3.27.3',
            currentBuildNumber: 48,
            targetVersion: '3.27.4',
            targetBuildNumber: 49,
            backupSchemaVersion: 5,
            availableDiskBytes: 512 * 1024 * 1024,
          ),
        );
        expect(futureSchemaPlan.canProceedInPlaceInstall, isFalse);
        expect(
          futureSchemaPlan.blockReasons,
          contains(UpgradeBlockReason.incompatibleBackupSchema),
        );
      },
    );

    test('Low disk space blocks install safely without data loss', () {
      final plan = planner.planUpgrade(
        const UpgradeCompatibilityInput(
          currentVersion: '3.27.3',
          currentBuildNumber: 48,
          targetVersion: '3.27.4',
          targetBuildNumber: 49,
          availableDiskBytes: 20 * 1024 * 1024,
          expectedPackageBytes: 60 * 1024 * 1024,
        ),
      );

      expect(plan.hasLowDiskSpace, isTrue);
      expect(plan.canProceedInPlaceInstall, isFalse);
      expect(plan.allowAutoUninstall, isFalse);
      expect(plan.requiredAction, UpgradeRemediationAction.freeDiskSpaceFirst);
      expect(plan.blockReasons, contains(UpgradeBlockReason.lowDiskSpace));
    });

    test(
      'Debug->release or cross-cert signatureLineageMismatch NEVER auto-uninstalls and enforces exportAndVerifyBackupFirst with manual owner confirmation',
      () {
        final debugToReleasePlan = planner.planUpgrade(
          UpgradeCompatibilityInput(
            currentVersion: '3.27.3',
            currentBuildNumber: 48,
            targetVersion: '3.27.4',
            targetBuildNumber: 49,
            currentFlavor: AppDistributionChannel.github,
            targetFlavor: AppDistributionChannel.github,
            isCurrentDebugBuild: true,
            isTargetReleaseBuild: true,
            currentSigningCertSha256: '1' * 64,
            targetSigningCertSha256: '2' * 64,
            availableDiskBytes: 512 * 1024 * 1024,
          ),
        );

        expect(debugToReleasePlan.hasSignatureLineageMismatch, isTrue);
        expect(debugToReleasePlan.canProceedInPlaceInstall, isFalse);
        expect(debugToReleasePlan.allowAutoUninstall, isFalse);
        expect(debugToReleasePlan.requiresOwnerConfirmation, isTrue);
        expect(
          debugToReleasePlan.requiredAction,
          UpgradeRemediationAction.exportAndVerifyBackupFirst,
        );
        expect(
          debugToReleasePlan.recoveryPlan.strategy,
          RecoveryStrategy.exportAndVerifyBackupFirst,
        );
        expect(debugToReleasePlan.recoveryPlan.allowAutoUninstall, isFalse);
        expect(
          debugToReleasePlan.subsystems.keystoreVault,
          UpgradeSubsystemStatus.requiresBackupAndManualReinstall,
        );
        expect(
          debugToReleasePlan.steps.map((s) => s.id),
          containsAll(<String>[
            'step_export_v4_backup',
            'step_verify_restore_readiness',
            'step_preserve_vault_attachments',
            'step_manual_owner_confirm_reinstall',
          ]),
        );

        // Forward signing key rotation WITH valid lineage is allowed in-place
        final rotatedPlan = planner.planUpgrade(
          UpgradeCompatibilityInput(
            currentVersion: '3.27.3',
            currentBuildNumber: 48,
            targetVersion: '3.27.4',
            targetBuildNumber: 49,
            isCurrentDebugBuild: false,
            isTargetReleaseBuild: true,
            currentSigningCertSha256: '1' * 64,
            targetSigningCertSha256: '2' * 64,
            targetSigningLineageSha256s: <String>['1' * 64, '2' * 64],
            availableDiskBytes: 512 * 1024 * 1024,
          ),
        );
        expect(rotatedPlan.hasSignatureLineageMismatch, isFalse);
        expect(rotatedPlan.canProceedInPlaceInstall, isTrue);
        expect(rotatedPlan.allowAutoUninstall, isFalse);
      },
    );

    test(
      'Interrupted migrations produce safe rollback/forward-fix recovery plans and downgrades are blocked',
      () {
        // Interrupted backup restore -> rollback from checkpoint preserving verified bank tx
        final restoreInterrupted = planner.planUpgrade(
          const UpgradeCompatibilityInput(
            currentVersion: '3.27.2',
            currentBuildNumber: 47,
            targetVersion: '3.27.4',
            targetBuildNumber: 49,
            hasPendingBackupRestoreCheckpoint: true,
            availableDiskBytes: 512 * 1024 * 1024,
          ),
        );
        expect(restoreInterrupted.canProceedInPlaceInstall, isFalse);
        expect(restoreInterrupted.allowAutoUninstall, isFalse);
        expect(
          restoreInterrupted.requiredAction,
          UpgradeRemediationAction.recoverInterruptedMigrationFirst,
        );
        expect(
          restoreInterrupted.recoveryPlan.strategy,
          RecoveryStrategy.rollbackFromCheckpoint,
        );
        expect(
          restoreInterrupted.recoveryPlan.preserveVerifiedBankTransactions,
          isTrue,
        );
        expect(restoreInterrupted.recoveryPlan.rollbackSteps, isNotEmpty);

        // Interrupted OTA download / local schema migration -> forward-fix idempotent plan
        final schemaInterrupted = planner.planUpgrade(
          const UpgradeCompatibilityInput(
            currentVersion: '3.27.3',
            currentBuildNumber: 48,
            targetVersion: '3.27.4',
            targetBuildNumber: 49,
            migrationInterruption:
                MigrationInterruptionKind.localSchemaMigrationInterrupted,
            availableDiskBytes: 512 * 1024 * 1024,
          ),
        );
        expect(schemaInterrupted.canProceedInPlaceInstall, isFalse);
        expect(schemaInterrupted.allowAutoUninstall, isFalse);
        expect(
          schemaInterrupted.recoveryPlan.strategy,
          RecoveryStrategy.forwardFix,
        );
        expect(schemaInterrupted.recoveryPlan.forwardFixSteps, isNotEmpty);

        // Downgrade v3.27.4 -> v3.27.3 is blocked & plans forward-fix
        final downgradePlan = planner.planUpgrade(
          const UpgradeCompatibilityInput(
            currentVersion: '3.27.4',
            currentBuildNumber: 49,
            targetVersion: '3.27.3',
            targetBuildNumber: 48,
            availableDiskBytes: 512 * 1024 * 1024,
          ),
        );
        expect(downgradePlan.isDowngradeBlocked, isTrue);
        expect(downgradePlan.canProceedInPlaceInstall, isFalse);
        expect(downgradePlan.allowAutoUninstall, isFalse);
        expect(
          downgradePlan.requiredAction,
          UpgradeRemediationAction.blockDowngradeOrInvalidVersion,
        );
        expect(
          downgradePlan.recoveryPlan.strategy,
          RecoveryStrategy.forwardFix,
        );
      },
    );

    test(
      'LifeOS module invariants hold across lib/features/app_update/** (0 ellipsis, 0 snackbar, 0 Cubit, 0 raw \$e)',
      () {
        final dir = Directory('lib/features/app_update');
        final files = dir
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart'))
            .toList();
        expect(files.length, greaterThanOrEqualTo(8));

        for (final file in files) {
          final content = file.readAsStringSync();
          expect(
            content,
            isNot(contains('TextOverflow.ellipsis')),
            reason: file.path,
          );
          expect(content, isNot(contains('.showSnackBar(')), reason: file.path);
          expect(content, isNot(contains('extends Cubit')), reason: file.path);
          expect(content, isNot(contains('context.watch')), reason: file.path);
          expect(
            content,
            isNot(contains('UnexpectedFailure(')),
            reason: file.path,
          );
        }
      },
    );
  });
}
