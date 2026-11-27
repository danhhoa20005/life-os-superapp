import 'package:equatable/equatable.dart';

import '../entities/app_update_entities.dart';

enum MigrationInterruptionKind {
  none,
  backupRestoreInterrupted,
  localSchemaMigrationInterrupted,
  otaDownloadOrInstallInterrupted,
  alarmOrWidgetResyncPending,
}

enum UpgradeRemediationAction {
  proceedInPlace,
  managedByPlayStore,
  freeDiskSpaceFirst,
  recoverInterruptedMigrationFirst,
  exportAndVerifyBackupFirst,
  blockDowngradeOrInvalidVersion,
}

enum RecoveryStrategy {
  none,
  forwardFix,
  rollbackFromCheckpoint,
  exportAndVerifyBackupFirst,
}

enum UpgradeBlockReason {
  invalidVersion,
  downgradeBlocked,
  lowDiskSpace,
  signatureLineageMismatch,
  interruptedMigration,
  incompatibleBackupSchema,
  incompatibleFirestoreRules,
  packageIdentityMismatch,
}

enum UpgradeSubsystemStatus {
  compatible,
  requiresPreUpgradeFlush,
  requiresPostUpgradeResync,
  requiresBackupAndManualReinstall,
  incompatible,
}

class UpgradeStepInstruction extends Equatable {
  final String id;
  final String titleVi;
  final String descriptionVi;
  final bool isMandatory;
  final bool requiresOwnerConfirmation;

  const UpgradeStepInstruction({
    required this.id,
    required this.titleVi,
    required this.descriptionVi,
    this.isMandatory = true,
    this.requiresOwnerConfirmation = false,
  });

  @override
  List<Object?> get props => [
    id,
    titleVi,
    descriptionVi,
    isMandatory,
    requiresOwnerConfirmation,
  ];
}

class UpgradeCompatibilityInput extends Equatable {
  final String currentVersion;
  final int currentBuildNumber;
  final String targetVersion;
  final int targetBuildNumber;
  final AppDistributionChannel currentFlavor;
  final AppDistributionChannel targetFlavor;
  final int backupSchemaVersion;
  final int? availableDiskBytes;
  final int expectedPackageBytes;
  final int minimumSafetyDiskBufferBytes;
  final String currentPackageName;
  final String targetPackageName;
  final String? currentSigningCertSha256;
  final String? targetSigningCertSha256;
  final List<String> targetSigningLineageSha256s;
  final bool isCurrentDebugBuild;
  final bool isTargetReleaseBuild;
  final bool hasPendingBackupRestoreCheckpoint;
  final MigrationInterruptionKind migrationInterruption;
  final int pendingWidgetCommandCount;
  final int pendingOfflineOutboxCount;
  final int? installedModelSchemaVersion;
  final int expectedModelSchemaVersion;
  final int? deviceFirestoreRulesVersion;
  final int minCompatibleFirestoreRulesVersion;

  const UpgradeCompatibilityInput({
    required this.currentVersion,
    required this.currentBuildNumber,
    required this.targetVersion,
    required this.targetBuildNumber,
    this.currentFlavor = AppDistributionChannel.github,
    this.targetFlavor = AppDistributionChannel.github,
    this.backupSchemaVersion = 4,
    this.availableDiskBytes,
    this.expectedPackageBytes = 45 * 1024 * 1024,
    this.minimumSafetyDiskBufferBytes = 64 * 1024 * 1024,
    this.currentPackageName = AppReleaseManifest.defaultExpectedPackageName,
    this.targetPackageName = AppReleaseManifest.defaultExpectedPackageName,
    this.currentSigningCertSha256,
    this.targetSigningCertSha256,
    this.targetSigningLineageSha256s = const <String>[],
    this.isCurrentDebugBuild = false,
    this.isTargetReleaseBuild = true,
    this.hasPendingBackupRestoreCheckpoint = false,
    this.migrationInterruption = MigrationInterruptionKind.none,
    this.pendingWidgetCommandCount = 0,
    this.pendingOfflineOutboxCount = 0,
    this.installedModelSchemaVersion = 1,
    this.expectedModelSchemaVersion = 1,
    this.deviceFirestoreRulesVersion = 4,
    this.minCompatibleFirestoreRulesVersion = 4,
  });

  @override
  List<Object?> get props => [
    currentVersion,
    currentBuildNumber,
    targetVersion,
    targetBuildNumber,
    currentFlavor,
    targetFlavor,
    backupSchemaVersion,
    availableDiskBytes,
    expectedPackageBytes,
    minimumSafetyDiskBufferBytes,
    currentPackageName,
    targetPackageName,
    currentSigningCertSha256,
    targetSigningCertSha256,
    targetSigningLineageSha256s,
    isCurrentDebugBuild,
    isTargetReleaseBuild,
    hasPendingBackupRestoreCheckpoint,
    migrationInterruption,
    pendingWidgetCommandCount,
    pendingOfflineOutboxCount,
    installedModelSchemaVersion,
    expectedModelSchemaVersion,
    deviceFirestoreRulesVersion,
    minCompatibleFirestoreRulesVersion,
  ];
}

class UpgradeSubsystemCompatibility extends Equatable {
  final UpgradeSubsystemStatus backupSchema;
  final UpgradeSubsystemStatus keystoreVault;
  final UpgradeSubsystemStatus alarmScheduler;
  final UpgradeSubsystemStatus homeWidgets;
  final UpgradeSubsystemStatus localModels;
  final UpgradeSubsystemStatus firestoreRules;
  final String backupSchemaSummaryVi;

  const UpgradeSubsystemCompatibility({
    required this.backupSchema,
    required this.keystoreVault,
    required this.alarmScheduler,
    required this.homeWidgets,
    required this.localModels,
    required this.firestoreRules,
    required this.backupSchemaSummaryVi,
  });

  @override
  List<Object?> get props => [
    backupSchema,
    keystoreVault,
    alarmScheduler,
    homeWidgets,
    localModels,
    firestoreRules,
    backupSchemaSummaryVi,
  ];
}

class UpgradeRecoveryPlan extends Equatable {
  final RecoveryStrategy strategy;
  final bool preserveVerifiedBankTransactions;
  final bool allowAutoUninstall;
  final List<UpgradeStepInstruction> rollbackSteps;
  final List<UpgradeStepInstruction> forwardFixSteps;
  final String summaryVi;

  const UpgradeRecoveryPlan({
    required this.strategy,
    this.preserveVerifiedBankTransactions = true,
    this.allowAutoUninstall = false,
    this.rollbackSteps = const <UpgradeStepInstruction>[],
    this.forwardFixSteps = const <UpgradeStepInstruction>[],
    required this.summaryVi,
  });

  @override
  List<Object?> get props => [
    strategy,
    preserveVerifiedBankTransactions,
    allowAutoUninstall,
    rollbackSteps,
    forwardFixSteps,
    summaryVi,
  ];
}

class UpgradeCompatibilityPlan extends Equatable {
  final bool canProceedInPlaceInstall;
  final bool requiresOwnerConfirmation;
  final bool allowAutoUninstall;
  final bool hasLowDiskSpace;
  final bool hasSignatureLineageMismatch;
  final bool isDowngradeBlocked;
  final bool isInvalidVersion;
  final int requiredDiskBytes;
  final AppDistributionChannel targetFlavor;
  final UpgradeRemediationAction requiredAction;
  final List<UpgradeBlockReason> blockReasons;
  final List<String> warningsVi;
  final UpgradeSubsystemCompatibility subsystems;
  final List<UpgradeStepInstruction> steps;
  final UpgradeRecoveryPlan recoveryPlan;

  const UpgradeCompatibilityPlan({
    required this.canProceedInPlaceInstall,
    required this.requiresOwnerConfirmation,
    required this.allowAutoUninstall,
    required this.hasLowDiskSpace,
    required this.hasSignatureLineageMismatch,
    required this.isDowngradeBlocked,
    required this.isInvalidVersion,
    required this.requiredDiskBytes,
    required this.targetFlavor,
    required this.requiredAction,
    required this.blockReasons,
    required this.warningsVi,
    required this.subsystems,
    required this.steps,
    required this.recoveryPlan,
  });

  @override
  List<Object?> get props => [
    canProceedInPlaceInstall,
    requiresOwnerConfirmation,
    allowAutoUninstall,
    hasLowDiskSpace,
    hasSignatureLineageMismatch,
    isDowngradeBlocked,
    isInvalidVersion,
    requiredDiskBytes,
    targetFlavor,
    requiredAction,
    blockReasons,
    warningsVi,
    subsystems,
    steps,
    recoveryPlan,
  ];
}

/// Pure-Dart domain planner evaluating upgrade, rollback, and cross-flavor
/// compatibility (`v3.27.1`/`v3.27.2`/`v3.27.3` -> `v3.27.4+`) across `github`
/// and `play` distribution flavors (`M15.04`).
class AppUpgradeCompatibilityPlanner {
  static const int minSupportedBackupSchema = 1;
  static const int currentBackupSchema = 4;
  static const int defaultMinimumDiskBytes = 120 * 1024 * 1024;

  const AppUpgradeCompatibilityPlanner();

  static String? _normalizeHex(String? raw) {
    if (raw == null) return null;
    var cleaned = raw.trim().toLowerCase();
    if (cleaned.startsWith('sha256:')) {
      cleaned = cleaned.substring(7).trim();
    }
    cleaned = cleaned
        .replaceAll(':', '')
        .replaceAll('-', '')
        .replaceAll(' ', '');
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(cleaned)) {
      return null;
    }
    return cleaned;
  }

  static bool _isSignatureLineageCompatible(UpgradeCompatibilityInput input) {
    // Switching from a debug-signed build to a production release-signed build
    // (or switching between distinct signing keys across Play/GitHub) has a
    // different signing certificate unless valid forward rotation lineage exists.
    if (input.isCurrentDebugBuild && input.isTargetReleaseBuild) {
      return false;
    }

    final currentCert = _normalizeHex(input.currentSigningCertSha256);
    final targetCert = _normalizeHex(input.targetSigningCertSha256);
    if (currentCert == null || targetCert == null) {
      // If cross-flavor transition (e.g. github <-> play) occurs without matching
      // signing certificates verified, treat conservatively if certs differ or
      // debug-to-release; same-flavor verified builds without explicit cert mismatch pass.
      return input.currentFlavor == input.targetFlavor;
    }

    if (currentCert == targetCert) {
      return true;
    }

    final normalizedLineage = input.targetSigningLineageSha256s
        .map(_normalizeHex)
        .whereType<String>()
        .toList();
    if (normalizedLineage.isEmpty) {
      return false;
    }
    final currentIdx = normalizedLineage.indexOf(currentCert);
    final targetIdx = normalizedLineage.indexOf(targetCert);
    return currentIdx >= 0 &&
        targetIdx >= currentIdx &&
        targetIdx == normalizedLineage.length - 1;
  }

  UpgradeCompatibilityPlan planUpgrade(UpgradeCompatibilityInput input) {
    final blockReasons = <UpgradeBlockReason>[];
    final warningsVi = <String>[];
    final steps = <UpgradeStepInstruction>[];

    // 1. Version & versionCode check (independent SemVer + integer buildNumber).
    final versionEval = AppVersionComparator.evaluate(
      currentVersionName: input.currentVersion,
      currentVersionCode: input.currentBuildNumber,
      remoteVersionName: input.targetVersion,
      remoteVersionCode: input.targetBuildNumber,
    );
    final isInvalidVersion = versionEval.isInvalid;
    final isDowngradeBlocked = versionEval.isDowngrade;
    if (isInvalidVersion) {
      blockReasons.add(UpgradeBlockReason.invalidVersion);
    }
    if (isDowngradeBlocked) {
      blockReasons.add(UpgradeBlockReason.downgradeBlocked);
    }

    // 2. Package identity check.
    final packageMismatch =
        input.currentPackageName.trim() !=
            AppReleaseManifest.defaultExpectedPackageName ||
        input.targetPackageName.trim() !=
            AppReleaseManifest.defaultExpectedPackageName;
    if (packageMismatch) {
      blockReasons.add(UpgradeBlockReason.packageIdentityMismatch);
    }

    // 3. Signature lineage & debug->release check (NEVER auto-uninstall!).
    final signatureMismatch = !_isSignatureLineageCompatible(input);
    if (signatureMismatch) {
      blockReasons.add(UpgradeBlockReason.signatureLineageMismatch);
    }

    // 4. Backup schema v1..v4 evaluation.
    final UpgradeSubsystemStatus backupStatus;
    final String backupSummaryVi;
    if (input.backupSchemaVersion < minSupportedBackupSchema ||
        input.backupSchemaVersion > currentBackupSchema) {
      backupStatus = UpgradeSubsystemStatus.incompatible;
      backupSummaryVi =
          'Định dạng sao lưu v${input.backupSchemaVersion} không tương thích với biên v$minSupportedBackupSchema..v$currentBackupSchema.';
      blockReasons.add(UpgradeBlockReason.incompatibleBackupSchema);
    } else if (input.backupSchemaVersion < currentBackupSchema) {
      backupStatus = UpgradeSubsystemStatus.requiresPreUpgradeFlush;
      backupSummaryVi =
          'Hỗ trợ đọc bản sao lưu cũ v${input.backupSchemaVersion}; khuyến nghị xuất bản mã hóa AES-256-GCM v$currentBackupSchema trước khi nâng cấp.';
      warningsVi.add(backupSummaryVi);
    } else {
      backupStatus = UpgradeSubsystemStatus.compatible;
      backupSummaryVi =
          'Chuẩn sao lưu v$currentBackupSchema (PBKDF2-HMAC-SHA256 210.000 vòng + AES-256-GCM) tương thích đầy đủ.';
    }

    // 5. Keystore, Alarms, Home Widgets, Local Models & Firestore Rules checks.
    final keystoreStatus = signatureMismatch
        ? UpgradeSubsystemStatus.requiresBackupAndManualReinstall
        : UpgradeSubsystemStatus.compatible;
    if (signatureMismatch) {
      warningsVi.add(
        'Khoa Keystore phần cứng và tệp .enc cục bộ trong Kho giấy tờ gắn với chữ ký hiện tại (attachmentsIncluded: false trong JSON sao lưu). Tuyệt đối không tự gỡ ứng dụng.',
      );
    }

    final currentSem = versionEval.currentSemVer;
    final crossesOlder327 =
        currentSem != null &&
        currentSem.major == 3 &&
        currentSem.minor == 27 &&
        currentSem.patch < 3;

    final effectiveInterruption =
        input.hasPendingBackupRestoreCheckpoint &&
            input.migrationInterruption == MigrationInterruptionKind.none
        ? MigrationInterruptionKind.backupRestoreInterrupted
        : input.migrationInterruption;

    final alarmStatus =
        effectiveInterruption ==
                MigrationInterruptionKind.alarmOrWidgetResyncPending ||
            crossesOlder327 ||
            input.targetFlavor == AppDistributionChannel.play
        ? UpgradeSubsystemStatus.requiresPostUpgradeResync
        : UpgradeSubsystemStatus.compatible;
    if (input.targetFlavor == AppDistributionChannel.play) {
      warningsVi.add(
        'Flavor Google Play dùng SCHEDULE_EXACT_ALARM / fallback an toàn (không dùng USE_EXACT_ALARM); kiểm tra lại quyền nhắc lịch sau nâng cấp.',
      );
    }

    final widgetStatus =
        input.pendingWidgetCommandCount > 0 ||
            effectiveInterruption ==
                MigrationInterruptionKind.alarmOrWidgetResyncPending
        ? UpgradeSubsystemStatus.requiresPreUpgradeFlush
        : UpgradeSubsystemStatus.compatible;
    if (input.pendingWidgetCommandCount > 0) {
      warningsVi.add(
        'Có ${input.pendingWidgetCommandCount} lệnh Widget nền đang chờ đồng bộ; cần đẩy hàng đợi trước khi nâng cấp.',
      );
    }

    final modelStatus =
        input.installedModelSchemaVersion != input.expectedModelSchemaVersion
        ? UpgradeSubsystemStatus.requiresPostUpgradeResync
        : UpgradeSubsystemStatus.compatible;
    if (modelStatus != UpgradeSubsystemStatus.compatible) {
      warningsVi.add(
        'Cần kiểm tra lại cache mô hình AI cục bộ sau nâng cấp (không ảnh hưởng dữ liệu sổ cái).',
      );
    }

    final rulesOk =
        (input.deviceFirestoreRulesVersion ??
            input.minCompatibleFirestoreRulesVersion) >=
        input.minCompatibleFirestoreRulesVersion;
    final firestoreRulesStatus = !rulesOk
        ? UpgradeSubsystemStatus.incompatible
        : (crossesOlder327 || input.pendingOfflineOutboxCount > 0)
        ? UpgradeSubsystemStatus.requiresPreUpgradeFlush
        : UpgradeSubsystemStatus.compatible;
    if (!rulesOk) {
      blockReasons.add(UpgradeBlockReason.incompatibleFirestoreRules);
    } else if (input.pendingOfflineOutboxCount > 0) {
      warningsVi.add(
        'Cần đồng bộ ${input.pendingOfflineOutboxCount} thao tác Outbox offline trước khi nâng cấp lên v${input.targetVersion}.',
      );
    }

    // 6. Disk space verification (.part + atomic .apk + safety buffer).
    final pkgEstimate = input.expectedPackageBytes > 0
        ? input.expectedPackageBytes
        : 45 * 1024 * 1024;
    final computedNeed =
        (input.targetFlavor == AppDistributionChannel.github
            ? pkgEstimate * 2
            : pkgEstimate) +
        input.minimumSafetyDiskBufferBytes;
    final requiredDiskBytes = computedNeed > defaultMinimumDiskBytes
        ? computedNeed
        : defaultMinimumDiskBytes;
    final availableDisk = input.availableDiskBytes;
    final hasLowDiskSpace =
        availableDisk != null && availableDisk < requiredDiskBytes;
    if (hasLowDiskSpace) {
      blockReasons.add(UpgradeBlockReason.lowDiskSpace);
    }

    // 7. Interrupted migration detection & recovery plan.
    final hasInterruptedMigration =
        effectiveInterruption != MigrationInterruptionKind.none;
    if (hasInterruptedMigration) {
      blockReasons.add(UpgradeBlockReason.interruptedMigration);
    }

    final recoveryPlan = _buildRecoveryPlan(
      input: input,
      effectiveInterruption: effectiveInterruption,
      signatureMismatch: signatureMismatch,
      isDowngradeBlocked: isDowngradeBlocked,
    );

    // 8. Build ordered remediation steps & final action.
    final UpgradeRemediationAction requiredAction;
    if (isInvalidVersion || isDowngradeBlocked || packageMismatch || !rulesOk) {
      requiredAction = UpgradeRemediationAction.blockDowngradeOrInvalidVersion;
      steps.addAll(
        _buildBlockedVersionOrIntegritySteps(
          isDowngrade: isDowngradeBlocked,
          isInvalid: isInvalidVersion,
          packageMismatch: packageMismatch,
          rulesIncompatible: !rulesOk,
        ),
      );
    } else if (signatureMismatch) {
      requiredAction = UpgradeRemediationAction.exportAndVerifyBackupFirst;
      steps.addAll(_buildExportAndVerifyBackupFirstSteps(input));
    } else if (hasInterruptedMigration) {
      requiredAction =
          UpgradeRemediationAction.recoverInterruptedMigrationFirst;
      steps.addAll(
        recoveryPlan.strategy == RecoveryStrategy.rollbackFromCheckpoint
            ? recoveryPlan.rollbackSteps
            : recoveryPlan.forwardFixSteps,
      );
    } else if (hasLowDiskSpace) {
      requiredAction = UpgradeRemediationAction.freeDiskSpaceFirst;
      steps.add(
        UpgradeStepInstruction(
          id: 'step_free_disk_space',
          titleVi: 'Giải phóng bộ nhớ thiết bị',
          descriptionVi:
              'Cần tối thiểu ${(requiredDiskBytes / (1024 * 1024)).ceil()} MB dung lượng trống để tải an toàn tệp .part, kiểm tra SHA-256 và chuyển đổi atomic.',
        ),
      );
    } else if (input.targetFlavor == AppDistributionChannel.play) {
      requiredAction = UpgradeRemediationAction.managedByPlayStore;
      if (input.pendingOfflineOutboxCount > 0 ||
          input.pendingWidgetCommandCount > 0) {
        steps.add(
          const UpgradeStepInstruction(
            id: 'step_flush_local_queues',
            titleVi: 'Đồng bộ hàng đợi Outbox & Widget trước khi cập nhật',
            descriptionVi:
                'Mở ứng dụng kết nối mạng để đẩy toàn bộ lệnh Widget nền và Outbox giao dịch trước khi cập nhật qua Google Play.',
          ),
        );
      }
      steps.add(
        const UpgradeStepInstruction(
          id: 'step_update_via_play_store',
          titleVi: 'Cập nhật qua Google Play Store',
          descriptionVi:
              'Bản phân phối Play cập nhật trực tiếp từ Google Play Store (không tải APK từ GitHub, giữ nguyên dữ liệu cục bộ).',
        ),
      );
    } else {
      requiredAction = UpgradeRemediationAction.proceedInPlace;
      if (input.backupSchemaVersion < currentBackupSchema || crossesOlder327) {
        steps.add(
          const UpgradeStepInstruction(
            id: 'step_optional_backup_v4',
            titleVi: 'Khuyến nghị sao lưu bản mã hóa v4 trước nâng cấp',
            descriptionVi:
                'Xuất nhanh tệp .lfbk.json chuẩn v4 để dự phòng an toàn trước khi nâng cấp từ nhánh v3.27.x cũ.',
            isMandatory: false,
          ),
        );
      }
      if (input.pendingOfflineOutboxCount > 0 ||
          input.pendingWidgetCommandCount > 0) {
        steps.add(
          const UpgradeStepInstruction(
            id: 'step_flush_local_queues',
            titleVi: 'Đẩy hàng đợi Widget & Outbox trước cài đặt',
            descriptionVi:
                'Hoàn tất đồng bộ các bản ghi tạm đang chờ để giữ số dư sổ cái nhất quán.',
          ),
        );
      }
      steps.add(
        const UpgradeStepInstruction(
          id: 'step_verified_ota_install',
          titleVi: 'Tải & Xác minh chữ ký OTA trước khi cài đặt',
          descriptionVi:
              'Tải vào tệp .part, kiểm tra SHA-256 + package vn.lifeos.app.life_os + chứng chỉ ký qua Android PackageInstaller, giữ nguyên toàn bộ dữ liệu.',
        ),
      );
    }

    final canProceedInPlaceInstall =
        blockReasons.isEmpty &&
        !signatureMismatch &&
        !hasLowDiskSpace &&
        !hasInterruptedMigration &&
        !isDowngradeBlocked &&
        !isInvalidVersion &&
        !packageMismatch &&
        rulesOk &&
        backupStatus != UpgradeSubsystemStatus.incompatible;

    return UpgradeCompatibilityPlan(
      canProceedInPlaceInstall: canProceedInPlaceInstall,
      requiresOwnerConfirmation: signatureMismatch,
      // HARD INVARIANT: Never auto-uninstall the existing app under any circumstance!
      allowAutoUninstall: false,
      hasLowDiskSpace: hasLowDiskSpace,
      hasSignatureLineageMismatch: signatureMismatch,
      isDowngradeBlocked: isDowngradeBlocked,
      isInvalidVersion: isInvalidVersion,
      requiredDiskBytes: requiredDiskBytes,
      targetFlavor: input.targetFlavor,
      requiredAction: requiredAction,
      blockReasons: List<UpgradeBlockReason>.unmodifiable(blockReasons),
      warningsVi: List<String>.unmodifiable(warningsVi),
      subsystems: UpgradeSubsystemCompatibility(
        backupSchema: backupStatus,
        keystoreVault: keystoreStatus,
        alarmScheduler: alarmStatus,
        homeWidgets: widgetStatus,
        localModels: modelStatus,
        firestoreRules: firestoreRulesStatus,
        backupSchemaSummaryVi: backupSummaryVi,
      ),
      steps: List<UpgradeStepInstruction>.unmodifiable(steps),
      recoveryPlan: recoveryPlan,
    );
  }

  List<UpgradeStepInstruction> _buildExportAndVerifyBackupFirstSteps(
    UpgradeCompatibilityInput input,
  ) {
    final targetChannelLabel = input.targetFlavor == AppDistributionChannel.play
        ? 'Google Play Store'
        : 'GitHub Releases (đã xác minh chữ ký release)';
    return <UpgradeStepInstruction>[
      const UpgradeStepInstruction(
        id: 'step_export_v4_backup',
        titleVi: '1. Xuất bản sao lưu mã hóa chuẩn v4 trước tiên',
        descriptionVi:
            'Mở Sao lưu & Khôi phục Toàn vẹn, tạo tệp .lfbk.json chuẩn v4 (PBKDF2 210.000 vòng + AES-256-GCM) và lưu ra ngoài bộ nhớ ứng dụng.',
        requiresOwnerConfirmation: true,
      ),
      const UpgradeStepInstruction(
        id: 'step_verify_restore_readiness',
        titleVi: '2. Kiểm tra giải mã & tính toàn vẹn bản sao lưu',
        descriptionVi:
            'Thực hiện Preview/Validate tệp sao lưu vừa xuất bằng đúng mật khẩu để chắc chắn tệp đọc được 100% trước khi thay đổi ứng dụng.',
        requiresOwnerConfirmation: true,
      ),
      const UpgradeStepInstruction(
        id: 'step_preserve_vault_attachments',
        titleVi: '3. Bảo toàn tệp đính kèm Kho giấy tờ cục bộ',
        descriptionVi:
            'Tệp sao lưu JSON chỉ lưu metadata (attachmentsIncluded: false). Khóa Android Keystore sẽ bị hủy nếu gỡ bản cũ, vì vậy hãy xuất/sao chép thủ công ảnh giấy tờ quan trọng trước.',
        requiresOwnerConfirmation: true,
      ),
      UpgradeStepInstruction(
        id: 'step_manual_owner_confirm_reinstall',
        titleVi: '4. Xác nhận thủ công của Chủ sở hữu & Cài đặt sạch',
        descriptionVi:
            'LifeOS tuyệt đối KHÔNG tự gỡ cài đặt. Chỉ sau khi đã xác nhận bản sao lưu an toàn, bạn tự gỡ bản chữ ký cũ (${input.isCurrentDebugBuild ? "debug" : "chữ ký khác"}), cài bản mới từ $targetChannelLabel và khôi phục từ tệp v4.',
        requiresOwnerConfirmation: true,
      ),
    ];
  }

  List<UpgradeStepInstruction> _buildBlockedVersionOrIntegritySteps({
    required bool isDowngrade,
    required bool isInvalid,
    required bool packageMismatch,
    required bool rulesIncompatible,
  }) {
    final out = <UpgradeStepInstruction>[];
    if (isInvalid) {
      out.add(
        const UpgradeStepInstruction(
          id: 'step_reject_invalid_version',
          titleVi: 'Từ chối phiên bản sai định dạng',
          descriptionVi:
              'Chuỗi SemVer hoặc versionCode không hợp lệ; hệ thống chặn cài đặt theo cơ chế fail-closed.',
        ),
      );
    }
    if (isDowngrade) {
      out.add(
        const UpgradeStepInstruction(
          id: 'step_block_downgrade_forward_fix',
          titleVi: 'Chặn hạ cấp (Downgrade) — dùng bản vá tăng tiến',
          descriptionVi:
              'Android và LifeOS không cho phép hạ cấp versionCode/SemVer trực tiếp. Nếu gặp sự cố, hãy phát hành bản forward-fix có versionCode cao hơn hoặc khôi phục dữ liệu từ checkpoint sao lưu.',
        ),
      );
    }
    if (packageMismatch) {
      out.add(
        const UpgradeStepInstruction(
          id: 'step_block_package_mismatch',
          titleVi: 'Từ chối gói khác Application ID',
          descriptionVi:
              'Chỉ chấp nhận gói có packageName vn.lifeos.app.life_os.',
        ),
      );
    }
    if (rulesIncompatible) {
      out.add(
        const UpgradeStepInstruction(
          id: 'step_sync_firestore_rules',
          titleVi: 'Cập nhật tương thích Firestore Rules',
          descriptionVi:
              'Phiên bản đích yêu cầu triển khai đồng bộ Firestore Rules v4 trước khi nâng cấp client.',
        ),
      );
    }
    return out;
  }

  UpgradeRecoveryPlan _buildRecoveryPlan({
    required UpgradeCompatibilityInput input,
    required MigrationInterruptionKind effectiveInterruption,
    required bool signatureMismatch,
    required bool isDowngradeBlocked,
  }) {
    if (signatureMismatch) {
      return UpgradeRecoveryPlan(
        strategy: RecoveryStrategy.exportAndVerifyBackupFirst,
        preserveVerifiedBankTransactions: true,
        allowAutoUninstall: false,
        rollbackSteps: const <UpgradeStepInstruction>[
          UpgradeStepInstruction(
            id: 'rb_keep_installed_app',
            titleVi: 'Giữ nguyên bản đang cài để bảo vệ Keystore & dữ liệu',
            descriptionVi:
                'Không gỡ cài đặt ứng dụng hiện tại cho đến khi tệp sao lưu v4 đã được kiểm tra giải mã thành công.',
          ),
        ],
        forwardFixSteps: _buildExportAndVerifyBackupFirstSteps(input),
        summaryVi:
            'Phát hiện lệch chuỗi chữ ký (signature lineage mismatch): bắt buộc xuất và kiểm tra khôi phục bản sao lưu v4 trước khi chủ sở hữu tự gỡ & cài mới.',
      );
    }

    switch (effectiveInterruption) {
      case MigrationInterruptionKind.backupRestoreInterrupted:
        return const UpgradeRecoveryPlan(
          strategy: RecoveryStrategy.rollbackFromCheckpoint,
          preserveVerifiedBankTransactions: true,
          allowAutoUninstall: false,
          rollbackSteps: <UpgradeStepInstruction>[
            UpgradeStepInstruction(
              id: 'rb_checkpoint_restore',
              titleVi: 'Hoàn tác an toàn từ checkpoint khôi phục',
              descriptionVi:
                  'Khôi phục ảnh chụp trước đó từ các chunk backup_restore_rb_*, giữ nguyên toàn bộ giao dịch ngân hàng live đã xác minh (verified).',
            ),
            UpgradeStepInstruction(
              id: 'rb_reconcile_balances',
              titleVi: 'Đối soát lại số dư ví & đóng checkpoint',
              descriptionVi:
                  'Xác nhận số dư các ví khớp với sổ cái trước khi bắt đầu lại luồng nâng cấp phiên bản.',
            ),
          ],
          forwardFixSteps: <UpgradeStepInstruction>[
            UpgradeStepInstruction(
              id: 'ff_resume_after_checkpoint_clean',
              titleVi: 'Tiếp tục nâng cấp sau khi checkpoint sạch',
              descriptionVi:
                  'Khi trạng thái backup_restore_checkpoint đã sạch hoặc hoàn tác xong, tiếp tục cài đặt bản v3.27.4+.',
            ),
          ],
          summaryVi:
              'Phát hiện phiên khôi phục dữ liệu bị gián đoạn giữa chừng: ưu tiên hoàn tác an toàn từ checkpoint (giữ giao dịch ngân hàng verified) trước khi nâng cấp.',
        );
      case MigrationInterruptionKind.localSchemaMigrationInterrupted:
        return UpgradeRecoveryPlan(
          strategy: RecoveryStrategy.forwardFix,
          preserveVerifiedBankTransactions: true,
          allowAutoUninstall: false,
          rollbackSteps: const <UpgradeStepInstruction>[
            UpgradeStepInstruction(
              id: 'rb_preserve_snapshot',
              titleVi: 'Đóng băng ghi cục bộ & giữ bản sao lưu gần nhất',
              descriptionVi:
                  'Không xóa dữ liệu cục bộ; giữ nguyên snapshot sổ cái và cấu hình đã lưu.',
            ),
          ],
          forwardFixSteps: <UpgradeStepInstruction>[
            UpgradeStepInstruction(
              id: 'ff_idempotent_schema_resume',
              titleVi: 'Chạy tiếp bước di trú schema theo cơ chế idempotent',
              descriptionVi:
                  'Hoàn tất nốt migration cục bộ lên v${input.targetVersion}, sau đó đồng bộ lại báo thức và Home Widgets.',
            ),
          ],
          summaryVi:
              'Migration schema cục bộ bị gián đoạn: áp dụng forward-fix idempotent để hoàn tất nâng cấp mà không mất dữ liệu.',
        );
      case MigrationInterruptionKind.otaDownloadOrInstallInterrupted:
        return const UpgradeRecoveryPlan(
          strategy: RecoveryStrategy.forwardFix,
          preserveVerifiedBankTransactions: true,
          allowAutoUninstall: false,
          rollbackSteps: <UpgradeStepInstruction>[
            UpgradeStepInstruction(
              id: 'rb_purge_partial_ota',
              titleVi: 'Dọn sạch tệp tải dở .part và APK chưa xác minh',
              descriptionVi:
                  'Xóa tệp tạm trong cacheDir/ota_updates, giữ nguyên bản ứng dụng đang chạy ổn định.',
            ),
          ],
          forwardFixSteps: <UpgradeStepInstruction>[
            UpgradeStepInstruction(
              id: 'ff_redownload_verified_ota',
              titleVi: 'Tải lại gói OTA sạch và xác minh SHA-256 + chữ ký',
              descriptionVi:
                  'Thực hiện tải mới vào .part, kiểm tra Content-Length, SHA-256 và signing lineage trước khi mở PackageInstaller.',
            ),
          ],
          summaryVi:
              'Quá trình tải/cài đặt OTA bị ngắt giữa chừng: dọn tệp .part tạm và tải lại an toàn, không ảnh hưởng bản đang cài.',
        );
      case MigrationInterruptionKind.alarmOrWidgetResyncPending:
        return const UpgradeRecoveryPlan(
          strategy: RecoveryStrategy.forwardFix,
          preserveVerifiedBankTransactions: true,
          allowAutoUninstall: false,
          rollbackSteps: <UpgradeStepInstruction>[
            UpgradeStepInstruction(
              id: 'rb_keep_queued_widget_cmds',
              titleVi: 'Giữ nguyên hàng đợi lệnh Widget & danh sách báo thức',
              descriptionVi:
                  'Không xóa SharedPreferences của Widget/Alarm khi chưa đồng bộ xong.',
            ),
          ],
          forwardFixSteps: <UpgradeStepInstruction>[
            UpgradeStepInstruction(
              id: 'ff_flush_widget_and_reschedule_alarms',
              titleVi:
                  'Xả hàng đợi Widget & lên lịch lại báo thức sau nâng cấp',
              descriptionVi:
                  'Đọc và áp dụng hết QueuedHomeWidgetCommand còn tồn, đồng thời gọi lại bộ lên lịch báo thức cho mọi sự kiện/thuốc/nước còn hiệu lực.',
            ),
          ],
          summaryVi:
              'Cần đồng bộ lại hàng đợi Home Widget và báo thức bị gián đoạn trước khi hoàn tất nâng cấp.',
        );
      case MigrationInterruptionKind.none:
        if (isDowngradeBlocked) {
          return const UpgradeRecoveryPlan(
            strategy: RecoveryStrategy.forwardFix,
            preserveVerifiedBankTransactions: true,
            allowAutoUninstall: false,
            rollbackSteps: <UpgradeStepInstruction>[
              UpgradeStepInstruction(
                id: 'rb_no_apk_downgrade',
                titleVi: 'Không hạ cấp APK trực tiếp',
                descriptionVi:
                    'Giữ nguyên phiên bản hiện tại; chỉ hoàn tác dữ liệu qua backup/checkpoint nếu cần.',
              ),
            ],
            forwardFixSteps: <UpgradeStepInstruction>[
              UpgradeStepInstruction(
                id: 'ff_ship_higher_version_code',
                titleVi: 'Phát hành bản vá tăng tiến (versionCode cao hơn)',
                descriptionVi:
                    'Đóng gói bản sửa lỗi với SemVer và versionCode cao hơn bản hiện tại để cập nhật an toàn không mất dữ liệu.',
              ),
            ],
            summaryVi:
                'Chặn hạ cấp APK; sử dụng chiến lược forward-fix với versionCode cao hơn.',
          );
        }
        return const UpgradeRecoveryPlan(
          strategy: RecoveryStrategy.none,
          preserveVerifiedBankTransactions: true,
          allowAutoUninstall: false,
          summaryVi:
              'Không phát hiện gián đoạn migration; trạng thái sẵn sàng.',
        );
    }
  }
}
