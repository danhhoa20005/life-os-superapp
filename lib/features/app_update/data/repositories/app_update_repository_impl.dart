import '../../../../core/error/app_exception.dart';
import '../../../../core/error/error_mapper.dart';
import '../../../../core/error/failure.dart';
import '../../domain/entities/app_update_entities.dart';
import '../../domain/repositories/app_update_repository.dart';
import '../datasources/app_update_remote_datasource.dart';

class AppUpdateRepositoryImpl implements AppUpdateRepository {
  final AppUpdateRemoteDataSource _remoteDataSource;

  const AppUpdateRepositoryImpl(this._remoteDataSource);

  @override
  Future<Result<AppUpdateCheckResult>> checkForUpdate({
    bool forceRefresh = false,
  }) async {
    try {
      final channel = await _remoteDataSource.getDistributionChannel();
      final installed = await _remoteDataSource.getInstalledVersion();
      final now = DateTime.now();

      // M15.03 [P0]: Short-circuit Play flavor before any GitHub/Firestore check.
      if (channel == AppDistributionChannel.play) {
        return Success(
          AppUpdateCheckResult(
            installedVersion: installed.versionName,
            installedBuildNumber: installed.buildNumber,
            manifest: null,
            hasUpdate: false,
            isForceUpdate: false,
            checkedAt: now,
            distributionChannel: AppDistributionChannel.play,
          ),
        );
      }

      final manifest = await _remoteDataSource.fetchLatestManifest(
        forceRefresh: forceRefresh,
      );

      if (manifest == null) {
        return Success(
          AppUpdateCheckResult(
            installedVersion: installed.versionName,
            installedBuildNumber: installed.buildNumber,
            hasUpdate: false,
            isForceUpdate: false,
            checkedAt: now,
            distributionChannel: AppDistributionChannel.github,
            isOfflineOrDeferred: true,
          ),
        );
      }

      final comparison = AppVersionComparator.evaluate(
        currentVersionName: installed.versionName,
        currentVersionCode: installed.buildNumber,
        remoteVersionName: manifest.latestVersion,
        remoteVersionCode: manifest.latestBuildNumber,
        minSupportedVersion: manifest.minSupportedVersion,
      );

      if (comparison.isInvalid) {
        return Success(
          AppUpdateCheckResult(
            installedVersion: installed.versionName,
            installedBuildNumber: installed.buildNumber,
            manifest: null,
            hasUpdate: false,
            isForceUpdate: false,
            checkedAt: now,
            distributionChannel: AppDistributionChannel.github,
            isInvalidVersion: true,
          ),
        );
      }

      if (comparison.isDowngrade) {
        return Success(
          AppUpdateCheckResult(
            installedVersion: installed.versionName,
            installedBuildNumber: installed.buildNumber,
            manifest: null,
            hasUpdate: false,
            isForceUpdate: false,
            checkedAt: now,
            distributionChannel: AppDistributionChannel.github,
            isDowngradeBlocked: true,
          ),
        );
      }

      return Success(
        AppUpdateCheckResult(
          installedVersion: installed.versionName,
          installedBuildNumber: installed.buildNumber,
          manifest: manifest,
          hasUpdate: comparison.hasUpdate,
          isForceUpdate: comparison.isForceUpdate,
          checkedAt: now,
          distributionChannel: AppDistributionChannel.github,
        ),
      );
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Stream<Result<OtaDownloadProgress>> downloadAndInstallUpdate(
    AppReleaseManifest manifest,
  ) async* {
    try {
      final channel = await _remoteDataSource.getDistributionChannel();
      if (channel == AppDistributionChannel.play) {
        yield const Err(
          UnsupportedFailure(
            code: 'OTA_DISABLED_PLAY_FLAVOR',
            message:
                'Bản cài đặt từ Google Play chỉ cập nhật trực tiếp qua Google Play Store.',
          ),
        );
        return;
      }

      await for (final progress in _remoteDataSource.downloadAndInstall(
        manifest,
      )) {
        yield Success(progress);
      }
    } catch (e) {
      yield Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<bool>> openReleasePage(String url) async {
    try {
      final ok = await _remoteDataSource.openReleasePage(url);
      return Success(ok);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }
}
