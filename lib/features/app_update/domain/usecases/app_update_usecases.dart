import '../../../../core/error/app_exception.dart';
import '../../../../core/error/failure.dart';
import '../../../../core/usecases/usecase.dart';
import '../entities/app_update_entities.dart';
import '../repositories/app_update_repository.dart';
import '../services/app_upgrade_compatibility_planner.dart';

/// Compile-time policy guard resolving `github` vs `play` distribution channel
/// purely in Dart (`ENABLE_GITHUB_OTA` / `APP_DIST_CHANNEL` / `DISTRIBUTION_FLAVOR`).
abstract final class AppUpdateCompileTimePolicy {
  static const bool enableGithubOta = bool.fromEnvironment(
    'ENABLE_GITHUB_OTA',
    defaultValue: true,
  );
  static const String appDistChannel = String.fromEnvironment(
    'APP_DIST_CHANNEL',
    defaultValue: '',
  );
  static const String distributionFlavor = String.fromEnvironment(
    'DISTRIBUTION_FLAVOR',
    defaultValue: 'github',
  );
  static const String compileTimeVersion = String.fromEnvironment(
    'APP_VERSION_NAME',
    defaultValue: '3.27.4',
  );
  static const int compileTimeBuildNumber = int.fromEnvironment(
    'APP_BUILD_NUMBER',
    defaultValue: 49,
  );

  static AppDistributionChannel resolveCompileTimeChannel({
    bool? enableGithubOtaOverride,
    String? appDistChannelOverride,
    String? distributionFlavorOverride,
  }) {
    final otaFlag = enableGithubOtaOverride ?? enableGithubOta;
    if (!otaFlag) {
      return AppDistributionChannel.play;
    }
    final distChannel = (appDistChannelOverride ?? appDistChannel)
        .trim()
        .toLowerCase();
    if (distChannel.isNotEmpty) {
      return AppDistributionChannel.fromWire(distChannel);
    }
    final flavor = (distributionFlavorOverride ?? distributionFlavor)
        .trim()
        .toLowerCase();
    if (flavor.isNotEmpty) {
      return AppDistributionChannel.fromWire(flavor);
    }
    return AppDistributionChannel.github;
  }
}

class CheckForAppUpdateUseCase
    implements UseCase<AppUpdateCheckResult, NoParams> {
  final AppUpdateRepository _repository;
  final bool? _isGithubOtaEnabledOverride;

  const CheckForAppUpdateUseCase(
    this._repository, {
    bool? isGithubOtaEnabledOverride,
  }) : _isGithubOtaEnabledOverride = isGithubOtaEnabledOverride;

  @override
  Future<Result<AppUpdateCheckResult>> call(NoParams params) async {
    final compileChannel = AppUpdateCompileTimePolicy.resolveCompileTimeChannel(
      enableGithubOtaOverride: _isGithubOtaEnabledOverride,
    );
    if (compileChannel == AppDistributionChannel.play) {
      return Success(
        AppUpdateCheckResult(
          installedVersion: AppUpdateCompileTimePolicy.compileTimeVersion,
          installedBuildNumber:
              AppUpdateCompileTimePolicy.compileTimeBuildNumber,
          manifest: null,
          hasUpdate: false,
          isForceUpdate: false,
          checkedAt: DateTime.now(),
          distributionChannel: AppDistributionChannel.play,
        ),
      );
    }
    return _repository.checkForUpdate();
  }
}

class DownloadAndInstallUpdateUseCase {
  final AppUpdateRepository _repository;
  final bool? _isGithubOtaEnabledOverride;

  const DownloadAndInstallUpdateUseCase(
    this._repository, {
    bool? isGithubOtaEnabledOverride,
  }) : _isGithubOtaEnabledOverride = isGithubOtaEnabledOverride;

  Stream<Result<OtaDownloadProgress>> call(AppReleaseManifest manifest) async* {
    final compileChannel = AppUpdateCompileTimePolicy.resolveCompileTimeChannel(
      enableGithubOtaOverride: _isGithubOtaEnabledOverride,
    );
    if (compileChannel == AppDistributionChannel.play) {
      yield const Err(
        UnsupportedFailure(
          code: 'OTA_DISABLED_PLAY_FLAVOR',
          message:
              'Bản cài đặt từ Google Play chỉ cập nhật trực tiếp qua Google Play Store.',
        ),
      );
      return;
    }
    yield* _repository.downloadAndInstallUpdate(manifest);
  }
}

class OpenReleasePageUseCase implements UseCase<bool, String> {
  final AppUpdateRepository _repository;
  final bool? _isGithubOtaEnabledOverride;

  const OpenReleasePageUseCase(
    this._repository, {
    bool? isGithubOtaEnabledOverride,
  }) : _isGithubOtaEnabledOverride = isGithubOtaEnabledOverride;

  @override
  Future<Result<bool>> call(String url) {
    final compileChannel = AppUpdateCompileTimePolicy.resolveCompileTimeChannel(
      enableGithubOtaOverride: _isGithubOtaEnabledOverride,
    );
    if (compileChannel == AppDistributionChannel.play) {
      return _repository.openReleasePage(
        'https://play.google.com/store/apps/details?id=vn.lifeos.app.life_os',
      );
    }
    return _repository.openReleasePage(url);
  }
}

class PlanAppUpgradeCompatibilityUseCase
    implements UseCase<UpgradeCompatibilityPlan, UpgradeCompatibilityInput> {
  final AppUpgradeCompatibilityPlanner _planner;

  const PlanAppUpgradeCompatibilityUseCase([
    this._planner = const AppUpgradeCompatibilityPlanner(),
  ]);

  @override
  Future<Result<UpgradeCompatibilityPlan>> call(
    UpgradeCompatibilityInput params,
  ) async {
    return Success(_planner.planUpgrade(params));
  }
}
