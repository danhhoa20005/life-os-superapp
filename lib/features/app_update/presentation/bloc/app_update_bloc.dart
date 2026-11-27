import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:equatable/equatable.dart';

import '../../../../core/error/failure.dart';
import '../../../../core/usecases/usecase.dart';
import '../../domain/entities/app_update_entities.dart';
import '../../domain/services/app_upgrade_compatibility_planner.dart';
import '../../domain/usecases/app_update_usecases.dart';

sealed class AppUpdateEvent extends Equatable {
  const AppUpdateEvent();

  @override
  List<Object?> get props => [];
}

final class AppUpdateCheckRequested extends AppUpdateEvent {
  final bool silent;

  const AppUpdateCheckRequested({this.silent = true});

  @override
  List<Object?> get props => [silent];
}

final class AppUpdateDownloadRequested extends AppUpdateEvent {
  const AppUpdateDownloadRequested();
}

final class AppUpdateBannerDismissed extends AppUpdateEvent {
  const AppUpdateBannerDismissed();
}

final class AppUpdateOpenReleasePageRequested extends AppUpdateEvent {
  final String url;

  const AppUpdateOpenReleasePageRequested(this.url);

  @override
  List<Object?> get props => [url];
}

final class AppUpdateCompatibilityEvaluated extends AppUpdateEvent {
  final UpgradeCompatibilityInput input;

  const AppUpdateCompatibilityEvaluated(this.input);

  @override
  List<Object?> get props => [input];
}

enum AppUpdateStatus {
  idle,
  checking,
  upToDate,
  managedByPlayStore,
  updateAvailable,
  downloading,
  readyToInstall,
  permissionRequired,
  failure,
}

final class AppUpdateState extends Equatable {
  final AppUpdateStatus status;
  final String installedVersion;
  final int installedBuildNumber;
  final AppDistributionChannel distributionChannel;
  final AppReleaseManifest? manifest;
  final bool hasUpdate;
  final bool isForceUpdate;
  final bool isBannerDismissed;
  final OtaDownloadProgress? downloadProgress;
  final UpgradeCompatibilityPlan? compatibilityPlan;
  final Failure? failure;
  final String? infoMessage;

  const AppUpdateState({
    this.status = AppUpdateStatus.idle,
    this.installedVersion = AppUpdateCompileTimePolicy.compileTimeVersion,
    this.installedBuildNumber =
        AppUpdateCompileTimePolicy.compileTimeBuildNumber,
    this.distributionChannel = AppDistributionChannel.github,
    this.manifest,
    this.hasUpdate = false,
    this.isForceUpdate = false,
    this.isBannerDismissed = false,
    this.downloadProgress,
    this.compatibilityPlan,
    this.failure,
    this.infoMessage,
  });

  bool get isManagedByPlayStore =>
      status == AppUpdateStatus.managedByPlayStore ||
      distributionChannel == AppDistributionChannel.play;

  String get installedDisplay => '$installedVersion+$installedBuildNumber';

  AppUpdateState copyWith({
    AppUpdateStatus? status,
    String? installedVersion,
    int? installedBuildNumber,
    AppDistributionChannel? distributionChannel,
    AppReleaseManifest? manifest,
    bool clearManifest = false,
    bool? hasUpdate,
    bool? isForceUpdate,
    bool? isBannerDismissed,
    OtaDownloadProgress? downloadProgress,
    bool clearProgress = false,
    UpgradeCompatibilityPlan? compatibilityPlan,
    bool clearCompatibilityPlan = false,
    Failure? failure,
    bool clearFailure = false,
    String? infoMessage,
    bool clearInfo = false,
  }) {
    return AppUpdateState(
      status: status ?? this.status,
      installedVersion: installedVersion ?? this.installedVersion,
      installedBuildNumber: installedBuildNumber ?? this.installedBuildNumber,
      distributionChannel: distributionChannel ?? this.distributionChannel,
      manifest: clearManifest ? null : (manifest ?? this.manifest),
      hasUpdate: hasUpdate ?? this.hasUpdate,
      isForceUpdate: isForceUpdate ?? this.isForceUpdate,
      isBannerDismissed: isBannerDismissed ?? this.isBannerDismissed,
      downloadProgress: clearProgress
          ? null
          : (downloadProgress ?? this.downloadProgress),
      compatibilityPlan: clearCompatibilityPlan
          ? null
          : (compatibilityPlan ?? this.compatibilityPlan),
      failure: clearFailure ? null : (failure ?? this.failure),
      infoMessage: clearInfo ? null : (infoMessage ?? this.infoMessage),
    );
  }

  @override
  List<Object?> get props => [
    status,
    installedVersion,
    installedBuildNumber,
    distributionChannel,
    manifest,
    hasUpdate,
    isForceUpdate,
    isBannerDismissed,
    downloadProgress,
    compatibilityPlan,
    failure,
    infoMessage,
  ];
}

class AppUpdateBloc extends Bloc<AppUpdateEvent, AppUpdateState> {
  static const String _playStoreUrl =
      'https://play.google.com/store/apps/details?id=vn.lifeos.app.life_os';

  final CheckForAppUpdateUseCase _checkForUpdate;
  final DownloadAndInstallUpdateUseCase _downloadAndInstall;
  final OpenReleasePageUseCase _openReleasePage;
  final AppUpgradeCompatibilityPlanner _compatibilityPlanner;
  final bool? _isGithubOtaEnabledOverride;

  AppUpdateBloc({
    required CheckForAppUpdateUseCase checkForUpdate,
    required DownloadAndInstallUpdateUseCase downloadAndInstall,
    required OpenReleasePageUseCase openReleasePage,
    AppUpgradeCompatibilityPlanner compatibilityPlanner =
        const AppUpgradeCompatibilityPlanner(),
    bool? isGithubOtaEnabledOverride,
  }) : _checkForUpdate = checkForUpdate,
       _downloadAndInstall = downloadAndInstall,
       _openReleasePage = openReleasePage,
       _compatibilityPlanner = compatibilityPlanner,
       _isGithubOtaEnabledOverride = isGithubOtaEnabledOverride,
       super(const AppUpdateState()) {
    on<AppUpdateCheckRequested>(_onCheckRequested, transformer: droppable());
    on<AppUpdateDownloadRequested>(
      _onDownloadRequested,
      transformer: droppable(),
    );
    on<AppUpdateBannerDismissed>(_onBannerDismissed);
    on<AppUpdateOpenReleasePageRequested>(
      _onOpenReleasePageRequested,
      transformer: droppable(),
    );
    on<AppUpdateCompatibilityEvaluated>(_onCompatibilityEvaluated);
  }

  AppDistributionChannel get _compileTimeChannel =>
      AppUpdateCompileTimePolicy.resolveCompileTimeChannel(
        enableGithubOtaOverride: _isGithubOtaEnabledOverride,
      );

  Future<void> _onCheckRequested(
    AppUpdateCheckRequested event,
    Emitter<AppUpdateState> emit,
  ) async {
    if (_compileTimeChannel == AppDistributionChannel.play) {
      emit(
        state.copyWith(
          status: AppUpdateStatus.managedByPlayStore,
          distributionChannel: AppDistributionChannel.play,
          clearManifest: true,
          clearProgress: true,
          clearFailure: true,
          hasUpdate: false,
          isForceUpdate: false,
          isBannerDismissed: true,
          infoMessage: !event.silent
              ? 'Phiên bản từ Google Play được quản lý cập nhật tự động qua Google Play Store.'
              : null,
          clearInfo: event.silent,
        ),
      );
      return;
    }

    emit(
      state.copyWith(
        status: AppUpdateStatus.checking,
        clearFailure: true,
        clearInfo: true,
      ),
    );
    final result = await _checkForUpdate(const NoParams());
    result.fold(
      (failure) {
        if (event.silent) {
          // Non-blocking startup policy: offline/check errors must never block app launch.
          emit(
            state.copyWith(
              status: AppUpdateStatus.upToDate,
              clearFailure: true,
              clearInfo: true,
            ),
          );
          return;
        }
        emit(state.copyWith(status: AppUpdateStatus.failure, failure: failure));
      },
      (check) {
        if (check.isManagedByPlayStore) {
          emit(
            state.copyWith(
              status: AppUpdateStatus.managedByPlayStore,
              distributionChannel: AppDistributionChannel.play,
              installedVersion: check.installedVersion,
              installedBuildNumber: check.installedBuildNumber,
              clearManifest: true,
              clearProgress: true,
              clearFailure: true,
              hasUpdate: false,
              isForceUpdate: false,
              isBannerDismissed: true,
              infoMessage: !event.silent
                  ? 'Phiên bản từ Google Play được quản lý cập nhật tự động qua Google Play Store.'
                  : null,
              clearInfo: event.silent,
            ),
          );
          return;
        }

        final UpgradeCompatibilityPlan? compatPlan =
            check.hasUpdate && check.manifest != null
            ? _compatibilityPlanner.planUpgrade(
                UpgradeCompatibilityInput(
                  currentVersion: check.installedVersion,
                  currentBuildNumber: check.installedBuildNumber,
                  targetVersion: check.manifest!.latestVersion,
                  targetBuildNumber: check.manifest!.latestBuildNumber,
                  currentFlavor: check.distributionChannel,
                  targetFlavor: check.distributionChannel,
                  expectedPackageBytes:
                      check.manifest!.apkSizeBytes ?? 45 * 1024 * 1024,
                ),
              )
            : null;

        final String? infoMsg;
        if (event.silent) {
          infoMsg = null;
        } else if (check.hasUpdate) {
          infoMsg =
              'Phát hiện phiên bản mới v${check.manifest?.latestVersion}!';
        } else if (check.isOfflineOrDeferred) {
          infoMsg =
              'Không thể kiểm tra máy chủ cập nhật lúc này; tiếp tục sử dụng phiên bản hiện tại (${check.installedVersion}+${check.installedBuildNumber}).';
        } else {
          infoMsg =
              'Bạn đang sử dụng phiên bản mới nhất (${check.installedVersion}+${check.installedBuildNumber}).';
        }

        emit(
          state.copyWith(
            status: check.hasUpdate
                ? AppUpdateStatus.updateAvailable
                : AppUpdateStatus.upToDate,
            distributionChannel: check.distributionChannel,
            installedVersion: check.installedVersion,
            installedBuildNumber: check.installedBuildNumber,
            manifest: check.manifest,
            clearManifest: check.manifest == null,
            hasUpdate: check.hasUpdate,
            isForceUpdate: check.isForceUpdate,
            isBannerDismissed: check.hasUpdate
                ? false
                : state.isBannerDismissed,
            compatibilityPlan: compatPlan,
            clearCompatibilityPlan: compatPlan == null,
            infoMessage: infoMsg,
            clearInfo: infoMsg == null,
          ),
        );
      },
    );
  }

  Future<void> _onDownloadRequested(
    AppUpdateDownloadRequested event,
    Emitter<AppUpdateState> emit,
  ) async {
    // M15.03 [P0]: Short-circuit Play flavor completely at BLoC layer.
    if (state.isManagedByPlayStore ||
        _compileTimeChannel == AppDistributionChannel.play) {
      emit(
        state.copyWith(
          status: AppUpdateStatus.managedByPlayStore,
          distributionChannel: AppDistributionChannel.play,
          clearManifest: true,
          clearProgress: true,
          clearFailure: true,
          hasUpdate: false,
          isForceUpdate: false,
          infoMessage:
              'Bản cài đặt từ Google Play chỉ cập nhật trực tiếp qua Google Play Store.',
        ),
      );
      return;
    }

    final targetManifest = state.manifest;
    if (targetManifest == null) return;

    emit(
      state.copyWith(
        status: AppUpdateStatus.downloading,
        clearFailure: true,
        clearInfo: true,
      ),
    );

    await emit.forEach(
      _downloadAndInstall(targetManifest),
      onData: (res) => res.fold(
        (failure) =>
            state.copyWith(status: AppUpdateStatus.failure, failure: failure),
        (progress) {
          return switch (progress.stage) {
            OtaInstallStage.downloading ||
            OtaInstallStage.verifyingHash ||
            OtaInstallStage.launchingInstaller => state.copyWith(
              status: AppUpdateStatus.downloading,
              downloadProgress: progress,
            ),
            OtaInstallStage.permissionRequired => state.copyWith(
              status: AppUpdateStatus.permissionRequired,
              downloadProgress: progress,
              infoMessage:
                  'Hãy bật "Cho phép cài đặt ứng dụng từ nguồn này" rồi bấm Cài đặt lại.',
            ),
            OtaInstallStage.installerLaunched => state.copyWith(
              status: AppUpdateStatus.readyToInstall,
              downloadProgress: progress,
              infoMessage:
                  'Đã mở trình cài đặt hệ thống Android cho bản cập nhật mới!',
            ),
            OtaInstallStage.openedExternalReleasePage => state.copyWith(
              status: AppUpdateStatus.updateAvailable,
              downloadProgress: progress,
              infoMessage:
                  'Đã mở trang tải bản phát hành chính thức trên trình duyệt.',
            ),
          };
        },
      ),
    );
  }

  void _onBannerDismissed(
    AppUpdateBannerDismissed event,
    Emitter<AppUpdateState> emit,
  ) {
    if (state.isForceUpdate) return;
    emit(state.copyWith(isBannerDismissed: true));
  }

  Future<void> _onOpenReleasePageRequested(
    AppUpdateOpenReleasePageRequested event,
    Emitter<AppUpdateState> emit,
  ) async {
    final targetUrl =
        (state.isManagedByPlayStore ||
            _compileTimeChannel == AppDistributionChannel.play)
        ? _playStoreUrl
        : event.url;
    await _openReleasePage(targetUrl);
  }

  void _onCompatibilityEvaluated(
    AppUpdateCompatibilityEvaluated event,
    Emitter<AppUpdateState> emit,
  ) {
    final plan = _compatibilityPlanner.planUpgrade(event.input);
    emit(state.copyWith(compatibilityPlan: plan));
  }
}
