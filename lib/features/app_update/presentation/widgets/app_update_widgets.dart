import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:life_os/core/widgets/lifeos_design_system.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_spacing.dart';
import '../../../../core/constants/app_assets.dart';
import '../../../../core/widgets/status_widgets.dart';
import '../../domain/entities/app_update_entities.dart';
import '../bloc/app_update_bloc.dart';

String _downloadingLabel(OtaDownloadProgress? progress) {
  final pct = progress?.percent ?? 0;
  return switch (progress?.stage) {
    OtaInstallStage.verifyingHash => 'Đang xác thực mã SHA-256 & chữ ký APK...',
    OtaInstallStage.launchingInstaller =>
      'Đang mở trình cài đặt hệ thống Android...',
    _ => 'Đang tải gói cài đặt trực tiếp... $pct%',
  };
}

String _shortShaPreview(String? rawSha) {
  if (rawSha == null || rawSha.trim().isEmpty) {
    return 'Chưa có (sẽ chặn cài đặt tự động)';
  }
  final cleaned = rawSha.trim().toLowerCase();
  if (cleaned.length <= 16) return cleaned;
  return '${cleaned.substring(0, 8)}…${cleaned.substring(cleaned.length - 8)}';
}

/// Sleek OTA In-App Update notification card displayed on TodayPage whenever a newer release exists
/// on the `github` distribution flavor. Strictly hidden on the Google Play flavor (`M15.03`).
class AppUpdateBanner extends StatelessWidget {
  const AppUpdateBanner({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<AppUpdateBloc, AppUpdateState>(
      listenWhen: (p, n) =>
          p.failure != n.failure || p.infoMessage != n.infoMessage,
      listener: (context, state) {
        if (!TickerMode.valuesOf(context).enabled) return;
        if (state.failure != null) {
          LifeOsTopToast.show(
            context,
            state.failure!.message,
            kind: LifeOsToastKind.error,
          );
        } else if (state.infoMessage != null) {
          LifeOsTopToast.show(context, state.infoMessage!);
        }
      },
      builder: (context, state) {
        if (state.isManagedByPlayStore) {
          return const SizedBox.shrink();
        }
        if (!state.hasUpdate || state.manifest == null) {
          return const SizedBox.shrink();
        }
        if (state.isBannerDismissed && !state.isForceUpdate) {
          return const SizedBox.shrink();
        }

        final manifest = state.manifest!;
        final c = TammySemanticColors.of(context);
        final isDownloading = state.status == AppUpdateStatus.downloading;
        final compat = state.compatibilityPlan;

        return Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.md),
          child: Container(
            key: const Key('ota_app_update_banner'),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xFF0B3B2E),
                  Color(0xFF0E6248),
                  Color(0xFF0A4D68),
                ],
              ),
              boxShadow: [
                BoxShadow(
                  color: c.primary.withValues(alpha: 0.22),
                  blurRadius: 20,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const BananaGlassIcon(
                      assetPath: AppAssets.icSysOtaUpdate,
                      fallbackIcon: Icons.system_update_rounded,
                      fallbackColor: Color(0xFF86EFAC),
                      size: 42,
                      borderRadius: 12,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            state.isForceUpdate
                                ? 'Cập nhật Bắt buộc · ${manifest.releaseTitle}'
                                : 'Đã có bản cập nhật mới · v${manifest.latestVersion}',
                            softWrap: true,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                            ),
                          ),
                          Text(
                            'Hiện tại: v${state.installedVersion} → Mới: v${manifest.latestVersion}'
                            '${manifest.formattedSizeMb != null ? " (${manifest.formattedSizeMb})" : ""}',
                            softWrap: true,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.82),
                              fontSize: 12,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!state.isForceUpdate && !isDownloading)
                      IconButton(
                        tooltip: 'Tạm ẩn thông báo cập nhật',
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        onPressed: () => context.read<AppUpdateBloc>().add(
                          const AppUpdateBannerDismissed(),
                        ),
                        icon: Icon(
                          Icons.close_rounded,
                          color: Colors.white.withValues(alpha: 0.78),
                          size: 20,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                ...manifest.changelog
                    .take(3)
                    .map(
                      (line) => Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '• ',
                              style: TextStyle(
                                color: Color(0xFF86EFAC),
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Expanded(
                              child: Text(
                                line,
                                softWrap: true,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.92),
                                  fontSize: 12.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                const SizedBox(height: 8),
                LifeOsDetailsDiscloseSection(
                  toggleKey: const Key('ota_banner_details_toggle'),
                  onDarkSurface: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Kênh tải trực tiếp chính thức · Gói: ${manifest.expectedPackageName}',
                        softWrap: true,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.88),
                          fontSize: 11.5,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Build: +${state.installedBuildNumber} → +${manifest.latestBuildNumber} · SHA-256: ${_shortShaPreview(manifest.apkSha256)}',
                        softWrap: true,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.88),
                          fontSize: 11.5,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (compat != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          compat.subsystems.backupSchemaSummaryVi,
                          softWrap: true,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.84),
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (isDownloading) ...[
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      value: (state.downloadProgress?.totalBytes ?? 0) > 0
                          ? state.downloadProgress!.fraction
                          : null,
                      minHeight: 7,
                      backgroundColor: Colors.white.withValues(alpha: 0.18),
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        Color(0xFF86EFAC),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _downloadingLabel(state.downloadProgress),
                    softWrap: true,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ] else ...[
                  if (state.status == AppUpdateStatus.failure &&
                      state.failure != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      key: const Key('ota_banner_error_message'),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF7F1D1D).withValues(alpha: 0.78),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: const Color(
                            0xFFFCA5A5,
                          ).withValues(alpha: 0.55),
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(
                            Icons.gpp_bad_rounded,
                            color: Color(0xFFFECACA),
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              state.failure!.message,
                              softWrap: true,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        key: const Key('ota_install_now_button'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          backgroundColor: const Color(0xFF86EFAC),
                          foregroundColor: const Color(0xFF052E16),
                        ),
                        onPressed: () => context.read<AppUpdateBloc>().add(
                          const AppUpdateDownloadRequested(),
                        ),
                        icon: const Icon(
                          Icons.download_for_offline_rounded,
                          size: 18,
                        ),
                        label: Text(
                          state.status == AppUpdateStatus.permissionRequired ||
                                  state.status == AppUpdateStatus.readyToInstall
                              ? 'Cài đặt bản cập nhật ngay'
                              : 'Tải & Cập nhật ngay',
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Full Version & OTA Update control card embedded inside AccountProfilePage.
/// In the Google Play flavor (`managedByPlayStore`), never exposes GitHub APK download controls.
class AppUpdateSettingsCard extends StatelessWidget {
  static const String _playStoreUrl =
      'https://play.google.com/store/apps/details?id=vn.lifeos.app.life_os';

  const AppUpdateSettingsCard({super.key});

  @override
  Widget build(BuildContext context) {
    final c = TammySemanticColors.of(context);

    return BlocConsumer<AppUpdateBloc, AppUpdateState>(
      listenWhen: (p, n) =>
          p.infoMessage != n.infoMessage || p.failure != n.failure,
      listener: (context, state) {
        if (!TickerMode.valuesOf(context).enabled) return;
        if (state.failure != null) {
          LifeOsTopToast.show(
            context,
            state.failure!.message,
            kind: LifeOsToastKind.error,
          );
        } else if (state.infoMessage != null) {
          LifeOsTopToast.show(context, state.infoMessage!);
        }
      },
      builder: (context, state) {
        final isChecking = state.status == AppUpdateStatus.checking;
        final isDownloading = state.status == AppUpdateStatus.downloading;
        final isPlayManaged = state.isManagedByPlayStore;
        final manifest = isPlayManaged ? null : state.manifest;
        final compat = state.compatibilityPlan;

        final SemanticStatusKind badgeKind;
        final String badgeLabel;
        if (isPlayManaged) {
          badgeKind = SemanticStatusKind.success;
          badgeLabel = 'Kênh Google Play · Tự động cập nhật qua Play Store';
        } else if (state.hasUpdate && manifest != null) {
          badgeKind = SemanticStatusKind.warning;
          badgeLabel = 'Có bản cập nhật mới: v${manifest.latestVersion}';
        } else {
          badgeKind = SemanticStatusKind.success;
          badgeLabel = 'Bạn đang sử dụng phiên bản mới nhất';
        }

        return LifeOsSoftCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  BananaGlassIcon(
                    assetPath: AppAssets.icSysOtaUpdate,
                    fallbackIcon: Icons.rocket_launch_rounded,
                    fallbackColor: c.primary,
                    size: 40,
                    borderRadius: 12,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Phiên bản ứng dụng',
                          softWrap: true,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: c.textPrimary,
                          ),
                        ),
                        Text(
                          'Đang dùng: v${state.installedVersion}+${state.installedBuildNumber}',
                          softWrap: true,
                          style: TextStyle(
                            fontSize: 12.2,
                            color: c.textSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SemanticStatusBadge(kind: badgeKind, label: badgeLabel),
              if (isPlayManaged) ...[
                const SizedBox(height: 8),
                Text(
                  'Bản cài đặt từ Google Play vô hiệu hóa hoàn toàn tải APK ngoài để tuân thủ chính sách Google Play.',
                  softWrap: true,
                  style: TextStyle(fontSize: 12.2, color: c.textSecondary),
                ),
              ],
              if (!isPlayManaged && state.hasUpdate && manifest != null) ...[
                const SizedBox(height: 8),
                Material(
                  color: c.surfaceRaised,
                  borderRadius: BorderRadius.circular(14),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          manifest.releaseTitle,
                          softWrap: true,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: c.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        ...manifest.changelog.map(
                          (item) => Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Text(
                              '• $item',
                              softWrap: true,
                              style: TextStyle(
                                fontSize: 12,
                                color: c.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              LifeOsDetailsDiscloseSection(
                toggleKey: const Key('ota_settings_details_toggle'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isPlayManaged
                          ? 'Kênh phân phối: Google Play (quản lý qua cửa hàng)'
                          : 'Kênh phân phối: Bản tải trực tiếp chính thức (xác minh SHA-256 & chữ ký số)',
                      softWrap: true,
                      style: TextStyle(fontSize: 12, color: c.textSecondary),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Mã gói: ${AppReleaseManifest.defaultExpectedPackageName} · Phiên bản hiện tại: ${state.installedDisplay}',
                      softWrap: true,
                      style: TextStyle(
                        fontSize: 12,
                        color: c.textSecondary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (!isPlayManaged && manifest != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        'Bản đích: v${manifest.latestVersion}+${manifest.latestBuildNumber} · SHA-256: ${_shortShaPreview(manifest.apkSha256)}',
                        softWrap: true,
                        style: TextStyle(
                          fontSize: 12,
                          color: c.textSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                    if (compat != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        compat.subsystems.backupSchemaSummaryVi,
                        softWrap: true,
                        style: TextStyle(fontSize: 12, color: c.textSecondary),
                      ),
                    ],
                  ],
                ),
              ),
              if (!isPlayManaged && isDownloading) ...[
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: (state.downloadProgress?.totalBytes ?? 0) > 0
                      ? state.downloadProgress!.fraction
                      : null,
                ),
                const SizedBox(height: 4),
                Text(
                  _downloadingLabel(state.downloadProgress),
                  softWrap: true,
                  style: TextStyle(
                    fontSize: 11.8,
                    color: c.textSecondary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              if (state.status == AppUpdateStatus.failure &&
                  state.failure != null) ...[
                Container(
                  key: const Key('ota_settings_error_message'),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: c.errorSubtle,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: c.error.withValues(alpha: 0.35)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.gpp_bad_rounded, color: c.error, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          state.failure!.message,
                          softWrap: true,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: c.error,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                children: [
                  if (isPlayManaged)
                    OutlinedButton.icon(
                      key: const Key('play_store_update_button'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: () => context.read<AppUpdateBloc>().add(
                        const AppUpdateOpenReleasePageRequested(_playStoreUrl),
                      ),
                      icon: const Icon(Icons.shop_rounded, size: 18),
                      label: const Text('Mở Google Play Store'),
                    )
                  else ...[
                    if (state.hasUpdate)
                      FilledButton.icon(
                        key: const Key('profile_download_update_button'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: isDownloading
                            ? null
                            : () => context.read<AppUpdateBloc>().add(
                                const AppUpdateDownloadRequested(),
                              ),
                        icon: const Icon(
                          Icons.system_update_alt_rounded,
                          size: 18,
                        ),
                        label: const Text('Tải & Cài đặt bản mới'),
                      ),
                    OutlinedButton.icon(
                      key: const Key('check_app_update_button'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: isChecking || isDownloading
                          ? null
                          : () => context.read<AppUpdateBloc>().add(
                              const AppUpdateCheckRequested(silent: false),
                            ),
                      icon: isChecking
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.sync_rounded, size: 18),
                      label: const Text('Kiểm tra bản mới'),
                    ),
                  ],
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
