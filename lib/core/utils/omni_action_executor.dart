import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../features/authentication/domain/entities/user_entity.dart';
import '../../features/automation/domain/services/automation_rule_validator.dart';
import '../../features/budgets/domain/usecases/budget_usecases.dart';
import '../../features/budgets/presentation/bloc/budget_bloc.dart';
import '../../features/calendar/domain/entities/calendar_entities.dart';
import '../../features/calendar/domain/repositories/calendar_repository.dart';
import '../../features/calendar/presentation/bloc/calendar_bloc.dart';
import '../../features/daily_life/domain/entities/daily_life_entities.dart';
import '../../features/daily_life/presentation/bloc/daily_life_bloc.dart';
import '../../features/family/domain/entities/family_entities.dart';
import '../../features/family/domain/usecases/family_usecases.dart';
import '../../features/family/presentation/bloc/family_bloc.dart';
import '../../features/tasks/domain/entities/task_entities.dart';
import '../../features/tasks/domain/repositories/task_repository.dart';
import '../../features/tasks/presentation/bloc/task_bloc.dart';
import '../../features/transactions/domain/entities/transaction_entities.dart';
import '../../features/transactions/presentation/bloc/transaction_bloc.dart';
import '../../features/transactions/presentation/bloc/transaction_event.dart';
import '../../features/transactions/presentation/bloc/transaction_state.dart';
import '../../features/vehicles/presentation/bloc/vehicle_bloc.dart';
import '../di/dependency_injection.dart';
import '../widgets/lifeos_top_toast.dart';
import 'smart_omni_intent_parser.dart';
import 'user_behavior_prefs.dart';
import 'vnd_amount.dart';

/// Unified cross-domain action dispatcher with RFM habit learning and 1-Tap Undo
/// (inspired by Revolut, Todoist & MoMo ergonomics).
abstract final class OmniActionExecutor {
  static const Uuid _uuid = Uuid();
  static const Duration _kConfirmTimeout = Duration(seconds: 8);

  static const Set<OmniActionKind> defaultAllowedKinds = <OmniActionKind>{
    OmniActionKind.transaction,
    OmniActionKind.groupSplit,
    OmniActionKind.calendarEvent,
    OmniActionKind.task,
    OmniActionKind.grocery,
    OmniActionKind.waterLog,
  };

  static const Set<String> _forbiddenOriginTags = <String>{
    'bank_verified',
    'verified_by_bank',
    'verifiedbybank',
    'bankapi',
    'bankwebhook',
    'sepayapi',
    'sepaywebhook',
  };

  /// Fail-closed pre-execution authorization & allowlist check (M13.02).
  static (bool allowed, String? deniedReasonVi) validateDraftAuthorization({
    required OmniActionDraft draft,
    required UserEntity user,
    required String walletId,
    List<WalletEntity> availableWallets = const <WalletEntity>[],
    bool isAccountDeleting = false,
    bool fromAutomation = false,
    bool userConfirmedAutomation = false,
    bool isSourceVerified = true,
    Set<String>? allowedFamilyIds,
    Set<String>? allowedWalletIds,
    Set<OmniActionKind> allowedKinds = defaultAllowedKinds,
    Map<String, Object?>? structuredMetadata,
  }) {
    if (user.id.trim().isEmpty || isAccountDeleting) {
      return (
        false,
        'Tài khoản đang trong quá trình xóa hoặc chưa xác thực — đã chặn thao tác.',
      );
    }
    if (!allowedKinds.contains(draft.kind)) {
      return (false, 'Hành động không nằm trong danh sách được phép thực thi.');
    }
    if (fromAutomation && !isSourceVerified) {
      return (
        false,
        'Thông báo chưa được xác thực không thể tự động thực thi hành động.',
      );
    }
    if ((fromAutomation || draft.requiresConfirmation) &&
        !userConfirmedAutomation) {
      return (
        false,
        'Hành động tự động hóa bắt buộc có xác nhận trực tiếp từ người dùng.',
      );
    }

    // Reject script/URL/NoSQL/prototype-pollution & bank_verified provenance tampering
    final textFields = <String?>[
      draft.id,
      draft.title,
      draft.categoryId,
      draft.categoryName,
      draft.noteText,
      draft.originLabel,
      draft.sourceWalletHint,
      draft.destinationWalletHint,
      draft.vehicleHint,
      draft.location,
    ];
    for (final text in textFields) {
      if (AutomationRuleValidator.containsForbiddenScriptOrUrl(text)) {
        return (
          false,
          'Nội dung lệnh chứa script hoặc URL ngoài không được phép.',
        );
      }
    }

    final normalizedOrigin = draft.originLabel.trim().toLowerCase();
    for (final tag in _forbiddenOriginTags) {
      if (normalizedOrigin.contains(tag)) {
        return (
          false,
          'Từ chối lệnh cố gắng giả mạo nguồn xác thực ngân hàng.',
        );
      }
    }

    if (structuredMetadata != null &&
        AutomationRuleValidator.containsForbiddenInputValue(
          structuredMetadata,
        )) {
      return (
        false,
        'Dữ liệu đầu vào chứa khóa cấu hình nhạy cảm hoặc cố gắng vượt quyền.',
      );
    }

    // Family scope check for group/shared operations
    final subtype = draft.resolvedSubtype;
    if ((draft.kind == OmniActionKind.groupSplit ||
            subtype == OmniIntentSubtype.groupBillSplit) &&
        allowedFamilyIds != null &&
        user.activeFamilyId != null &&
        user.activeFamilyId!.trim().isNotEmpty &&
        !allowedFamilyIds.contains(user.activeFamilyId!.trim())) {
      return (false, 'Bạn không còn quyền thực hiện thao tác trong nhóm này.');
    }

    // Wallet ownership check for financial writes when wallet catalog or allowlist is provided
    final isFinancialWrite =
        draft.kind == OmniActionKind.transaction ||
        (subtype == OmniIntentSubtype.vehicleMaintenance &&
            draft.amountMinor > 0);
    if (isFinancialWrite &&
        (availableWallets.isNotEmpty || allowedWalletIds != null)) {
      final resolvedSource =
          _resolveWalletId(
            hint: draft.sourceWalletHint,
            wallets: availableWallets,
          ) ??
          walletId;
      if (!_isWalletAuthorized(
        walletId: resolvedSource,
        userId: user.id,
        availableWallets: availableWallets,
        allowedWalletIds: allowedWalletIds,
      )) {
        return (
          false,
          'Ví nguồn không tồn tại hoặc không thuộc quyền sở hữu của tài khoản.',
        );
      }
      if (draft.transactionKind == TransactionKind.transfer ||
          subtype == OmniIntentSubtype.internalTransfer) {
        final resolvedDest = _resolveWalletId(
          hint: draft.destinationWalletHint,
          wallets: availableWallets,
          excludeWalletId: resolvedSource,
        );
        if (resolvedDest == null ||
            !_isWalletAuthorized(
              walletId: resolvedDest,
              userId: user.id,
              availableWallets: availableWallets,
              allowedWalletIds: allowedWalletIds,
            )) {
          return (
            false,
            'Ví đích không hợp lệ hoặc không thuộc quyền sở hữu của tài khoản.',
          );
        }
      }
    }

    return (true, null);
  }

  static bool _isWalletAuthorized({
    required String walletId,
    required String userId,
    required List<WalletEntity> availableWallets,
    Set<String>? allowedWalletIds,
  }) {
    final cleanId = walletId.trim();
    if (cleanId.isEmpty) return false;
    if (allowedWalletIds != null && !allowedWalletIds.contains(cleanId)) {
      return false;
    }
    if (availableWallets.isNotEmpty) {
      for (final w in availableWallets) {
        if (w.id == cleanId && w.ownerId.trim() == userId.trim()) {
          return true;
        }
      }
      return false;
    }
    return true;
  }

  static Future<bool> executeDraft({
    required BuildContext toastContext,
    required OmniActionDraft draft,
    required UserEntity user,
    required String walletId,
    List<WalletEntity> availableWallets = const <WalletEntity>[],
    TransactionActionBloc? txActionBloc,
    CalendarBloc? calBloc,
    TaskBloc? taskBloc,
    FamilyBloc? familyBloc,
    DailyLifeBloc? dailyBloc,
    BudgetBloc? budgetBloc,
    VehicleBloc? vehicleBloc,
    bool showSuccessToast = true,
    bool isAccountDeleting = false,
    bool fromAutomation = false,
    bool userConfirmedAutomation = false,
    bool isSourceVerified = true,
    Set<String>? allowedFamilyIds,
    Set<String>? allowedWalletIds,
    Set<OmniActionKind> allowedKinds = defaultAllowedKinds,
    Map<String, Object?>? structuredMetadata,
  }) async {
    final (allowed, deniedReasonVi) = validateDraftAuthorization(
      draft: draft,
      user: user,
      walletId: walletId,
      availableWallets: availableWallets,
      isAccountDeleting: isAccountDeleting,
      fromAutomation: fromAutomation,
      userConfirmedAutomation: userConfirmedAutomation,
      isSourceVerified: isSourceVerified,
      allowedFamilyIds: allowedFamilyIds,
      allowedWalletIds: allowedWalletIds,
      allowedKinds: allowedKinds,
      structuredMetadata: structuredMetadata,
    );
    if (!allowed) {
      if (toastContext.mounted && deniedReasonVi != null) {
        LifeOsTopToast.show(
          toastContext,
          deniedReasonVi,
          kind: LifeOsToastKind.error,
        );
      }
      return false;
    }

    final subtype = draft.resolvedSubtype;

    // 1. Read-only financial query -> never mutates ledger
    if (subtype == OmniIntentSubtype.financialOverviewQuery) {
      return false;
    }

    // 2. Smart Note -> DailyLifeBloc SmartNoteSaved
    if (subtype == OmniIntentSubtype.smartNote) {
      if (dailyBloc == null || dailyBloc.isClosed) return false;
      final waiter = dailyBloc.stream
          .firstWhere((s) => s.successBanner != null || s.failure != null)
          .timeout(_kConfirmTimeout, onTimeout: () => dailyBloc.state);
      dailyBloc.add(
        SmartNoteSaved(
          userId: user.id,
          title: draft.title,
          content: draft.noteText ?? draft.title,
          categoryTag: 'Ghi nhanh AI',
        ),
      );
      final noteState = await waiter;
      if (noteState.failure != null) {
        if (toastContext.mounted) {
          LifeOsTopToast.show(
            toastContext,
            noteState.failure!.message,
            kind: LifeOsToastKind.error,
          );
        }
        return false;
      }
      if (showSuccessToast && toastContext.mounted) {
        LifeOsTopToast.show(toastContext, 'Đã lưu ghi chú: "${draft.title}".');
      }
      return true;
    }

    // 3. Budget setup -> BudgetBloc BudgetUpsertSubmitted
    if (subtype == OmniIntentSubtype.budgetSetup) {
      if (draft.amountMinor <= 0) return false;
      if (budgetBloc != null && !budgetBloc.isClosed) {
        final now = DateTime.now();
        final monthKey = '${now.year}-${now.month.toString().padLeft(2, '0')}';
        final waiter = budgetBloc.stream
            .firstWhere((s) => s.actionMessage != null || s.failure != null)
            .timeout(_kConfirmTimeout, onTimeout: () => budgetBloc.state);
        budgetBloc.add(
          BudgetUpsertSubmitted(
            UpsertBudgetParams(
              userId: user.id,
              categoryId: draft.categoryId,
              categoryName: draft.categoryName,
              monthKey: monthKey,
              limitMinor: draft.amountMinor,
            ),
          ),
        );
        final bState = await waiter;
        if (bState.failure != null) {
          if (toastContext.mounted) {
            LifeOsTopToast.show(
              toastContext,
              bState.failure!.message,
              kind: LifeOsToastKind.error,
            );
          }
          return false;
        }
        if (showSuccessToast && toastContext.mounted) {
          LifeOsTopToast.show(
            toastContext,
            'Đã thiết lập ngân sách ${draft.categoryName}: ${VndAmount.format(draft.amountMinor)}',
          );
        }
        return true;
      }
      if (toastContext.mounted) {
        LifeOsTopToast.show(
          toastContext,
          'Chưa mở sổ ngân sách để lưu hạn mức "${draft.categoryName}".',
          kind: LifeOsToastKind.warning,
        );
      }
      return false;
    }

    // 4. Vehicle Maintenance / Odometer Log -> VehicleBloc (when available)
    if (subtype == OmniIntentSubtype.vehicleMaintenance &&
        vehicleBloc != null &&
        !vehicleBloc.isClosed &&
        vehicleBloc.state.vehicles.isNotEmpty) {
      final vehicles = vehicleBloc.state.vehicles
          .where((v) => v.ownerId.trim().isEmpty || v.ownerId == user.id)
          .toList(growable: false);
      if (vehicles.isEmpty) {
        if (toastContext.mounted) {
          LifeOsTopToast.show(
            toastContext,
            'Không tìm thấy phương tiện thuộc quyền sở hữu của bạn.',
            kind: LifeOsToastKind.error,
          );
        }
        return false;
      }
      var matchedVehicle = vehicles.first;
      if (draft.vehicleHint != null && draft.vehicleHint!.trim().isNotEmpty) {
        final hintLower = draft.vehicleHint!.toLowerCase();
        for (final v in vehicles) {
          if (v.name.toLowerCase().contains(hintLower) ||
              v.plateNumber.toLowerCase().contains(hintLower)) {
            matchedVehicle = v;
            break;
          }
        }
      }
      final newOdo = draft.odometerKm ?? matchedVehicle.currentOdometerKm;
      if (draft.amountMinor > 0) {
        final srcWalletId =
            _resolveWalletId(
              hint: draft.sourceWalletHint,
              wallets: availableWallets,
            ) ??
            walletId;
        vehicleBloc.add(
          VehicleMaintenanceLogged(
            vehicle: matchedVehicle,
            serviceTitle: draft.title,
            odometerKm: newOdo,
            costMinor: draft.amountMinor,
            walletIdForExpense: srcWalletId,
          ),
        );
        if (showSuccessToast && toastContext.mounted) {
          LifeOsTopToast.show(
            toastContext,
            'Đã ghi bảo dưỡng ${matchedVehicle.name}: ${draft.title} (${VndAmount.format(draft.amountMinor)})',
          );
        }
        return true;
      } else if (draft.odometerKm != null) {
        vehicleBloc.add(
          VehicleOdometerLogged(
            vehicle: matchedVehicle,
            newOdometerKm: draft.odometerKm!,
          ),
        );
        if (showSuccessToast && toastContext.mounted) {
          LifeOsTopToast.show(
            toastContext,
            'Đã cập nhật ODO ${matchedVehicle.name}: ${draft.odometerKm} km',
          );
        }
        return true;
      }
    }

    switch (draft.kind) {
      case OmniActionKind.transaction:
        if (txActionBloc == null || draft.amountMinor <= 0) return false;
        final resolvedSourceWalletId =
            _resolveWalletId(
              hint: draft.sourceWalletHint,
              wallets: availableWallets,
            ) ??
            walletId;
        String? resolvedTargetWalletId;
        if (draft.transactionKind == TransactionKind.transfer ||
            subtype == OmniIntentSubtype.internalTransfer) {
          resolvedTargetWalletId = _resolveWalletId(
            hint: draft.destinationWalletHint,
            wallets: availableWallets,
            excludeWalletId: resolvedSourceWalletId,
          );
          if (resolvedTargetWalletId == null ||
              resolvedTargetWalletId == resolvedSourceWalletId) {
            if (toastContext.mounted) {
              LifeOsTopToast.show(
                toastContext,
                'Không tìm thấy ví đích khác ví nguồn cho lệnh chuyển tiền "${draft.title}".',
                kind: LifeOsToastKind.warning,
              );
            }
            return false;
          }
        }
        final opId = draft.id.trim().isNotEmpty
            ? 'omni_tx_${draft.id.trim()}'
            : _uuid.v4();
        final outcome = await txActionBloc.submitAndAwaitCreate(
          TransactionCreateSubmitted(
            operationId: opId,
            userId: user.id,
            walletId: resolvedSourceWalletId,
            targetWalletId: resolvedTargetWalletId,
            categoryId: draft.categoryId,
            categoryName: draft.categoryName,
            kind: draft.transactionKind,
            amountMinor: draft.amountMinor,
            merchant: draft.title,
            note: 'Ghi thông minh (${draft.originLabel})',
            occurredAt: DateTime.now(),
          ),
          timeout: _kConfirmTimeout,
        );
        final createdTx = outcome.lastCreatedTransaction;
        if (outcome.status != ActionStatus.success || createdTx == null) {
          if (toastContext.mounted) {
            LifeOsTopToast.show(
              toastContext,
              outcome.failure?.message ??
                  'Không thể lưu khoản "${draft.title}" — vui lòng thử lại.',
              kind: LifeOsToastKind.error,
            );
          }
          return false;
        }
        await UserBehaviorPrefs.rememberWallet(resolvedSourceWalletId);
        await UserBehaviorPrefs.recordHabitExecution(
          label: '${draft.title} ${(draft.amountMinor / 1000).round()}k',
          commandText: '${draft.title} ${(draft.amountMinor / 1000).round()}k',
          categoryName: draft.categoryName,
          amountMinor: draft.amountMinor,
        );
        if (showSuccessToast && toastContext.mounted) {
          final confirmedTxId = createdTx.id;
          LifeOsTopToast.show(
            toastContext,
            'Đã lưu: ${draft.title} (${VndAmount.format(draft.amountMinor)})',
            actionLabel: 'Hoàn tác',
            onAction: () {
              txActionBloc.add(
                TransactionReverseRequested(
                  userId: user.id,
                  transactionId: confirmedTxId,
                  reason: 'Hoàn tác thao tác ghi nhanh',
                ),
              );
              if (toastContext.mounted) {
                LifeOsTopToast.show(
                  toastContext,
                  'Đã hoàn tác khoản "${draft.title}".',
                  kind: LifeOsToastKind.info,
                );
              }
            },
          );
        }
        return true;

      case OmniActionKind.groupSplit:
        if (familyBloc == null || draft.amountMinor <= 0) return false;
        var targetFamily = familyBloc.state.activeFamily;
        if (targetFamily == null) {
          final createRes = await sl<CreateFamilyUseCase>()(
            CreateFamilyParams(
              userId: user.id,
              userName: user.fullName,
              familyName: 'Nhóm Chia Tiền Nhanh',
              spaceType: CollaborationSpaceType.group,
            ),
          );
          targetFamily = createRes.fold((_) => null, (fam) => fam);
        }
        final famId = targetFamily?.id ?? user.activeFamilyId;
        if (famId == null || famId.isEmpty) {
          if (toastContext.mounted) {
            LifeOsTopToast.show(
              toastContext,
              'Không thể khởi tạo nhóm chia tiền — vui lòng thử lại.',
              kind: LifeOsToastKind.error,
            );
          }
          return false;
        }
        final activeMembers =
            targetFamily?.members ?? const <FamilyMemberInfo>[];
        final isRemovedFromGroup =
            (allowedFamilyIds != null && !allowedFamilyIds.contains(famId)) ||
            (activeMembers.isNotEmpty &&
                !activeMembers.any((m) => m.userId == user.id));
        if (isRemovedFromGroup) {
          if (toastContext.mounted) {
            LifeOsTopToast.show(
              toastContext,
              'Bạn không còn là thành viên hợp lệ của nhóm này.',
              kind: LifeOsToastKind.error,
            );
          }
          return false;
        }

        final participantIds = <String>[user.id];
        final participantNames = <String, String>{user.id: user.fullName};
        final existingOthers =
            (targetFamily?.members ?? const <FamilyMemberInfo>[])
                .where((m) => m.userId != user.id)
                .toList();
        for (var i = 1; i < draft.participantCount; i++) {
          if (i - 1 < existingOthers.length) {
            final m = existingOthers[i - 1];
            participantIds.add(m.userId);
            participantNames[m.userId] = m.fullName;
          } else {
            final guestId = 'guest_member_$i';
            participantIds.add(guestId);
            participantNames[guestId] = 'Thành viên ${i + 1}';
          }
        }

        final splitParams = CreateSharedBillSplitParams(
          familyId: famId,
          title: draft.title,
          topic: SharedExpenseTopic.dining,
          paidByUserId: user.id,
          paidByName: user.fullName,
          totalAmountMinor: draft.amountMinor,
          splitMethod: SplitMethod.equal,
          participantIds: participantIds,
          participantNames: participantNames,
          rawInputValuesByUserId: const <String, int>{},
          choreOrTaskNote: 'Chia tự động (${draft.originLabel})',
        );
        if (!familyBloc.isClosed) {
          final waiter = familyBloc.stream
              .firstWhere(
                (s) =>
                    !s.isSubmitting && (s.message != null || s.failure != null),
              )
              .timeout(_kConfirmTimeout, onTimeout: () => familyBloc.state);
          familyBloc.add(SharedBillSplitCreated(splitParams));
          final famState = await waiter;
          if (famState.failure != null || famState.message == null) {
            if (toastContext.mounted) {
              LifeOsTopToast.show(
                toastContext,
                famState.failure?.message ??
                    'Không thể lưu khoản chia tiền "${draft.title}".',
                kind: LifeOsToastKind.error,
              );
            }
            return false;
          }
        } else {
          final directRes = await sl<CreateSharedBillSplitUseCase>()(
            splitParams,
          );
          final failed = directRes.fold((f) => f, (_) => null);
          if (failed != null) {
            if (toastContext.mounted) {
              LifeOsTopToast.show(
                toastContext,
                failed.message,
                kind: LifeOsToastKind.error,
              );
            }
            return false;
          }
        }
        await UserBehaviorPrefs.recordHabitExecution(
          label: 'Chia ${draft.participantCount} người',
          commandText:
              '${draft.title} ${(draft.amountMinor / 1000).round()}k chia ${draft.participantCount} người',
          amountMinor: draft.amountMinor,
        );
        if (showSuccessToast && toastContext.mounted) {
          LifeOsTopToast.show(
            toastContext,
            'Đã chia "${draft.title}" (${VndAmount.format(draft.perPersonShareMinor)}/người)',
          );
        }
        return true;

      case OmniActionKind.calendarEvent:
        if (calBloc == null || calBloc.isClosed) return false;
        final now = DateTime.now();
        final startsAt =
            draft.scheduledAt ??
            DateTime(now.year, now.month, now.day + 1, 9, 0);
        final endsAt = startsAt.add(Duration(minutes: draft.durationMinutes));
        final waiter = calBloc.stream
            .firstWhere((s) => s.message != null || s.failure != null)
            .timeout(_kConfirmTimeout, onTimeout: () => calBloc.state);
        calBloc.add(
          CalendarEventCreated(
            CreateCalendarEventParams(
              userId: user.id,
              userName: user.fullName,
              familyId: user.activeFamilyId,
              visibility: CalendarEventVisibility.privateEvent,
              title: draft.title,
              location: draft.location,
              startsAt: startsAt,
              endsAt: endsAt,
            ),
          ),
        );
        final calState = await waiter;
        if (calState.failure != null || calState.message == null) {
          if (toastContext.mounted) {
            LifeOsTopToast.show(
              toastContext,
              calState.failure?.message ??
                  'Không thể lưu lịch hẹn "${draft.title}".',
              kind: LifeOsToastKind.error,
            );
          }
          return false;
        }
        await UserBehaviorPrefs.recordHabitExecution(
          label: draft.title,
          commandText: 'Lịch ${draft.title}',
        );
        if (showSuccessToast && toastContext.mounted) {
          LifeOsTopToast.show(
            toastContext,
            'Đã thêm lịch hẹn: "${draft.title}"',
          );
        }
        return true;

      case OmniActionKind.task:
        if (taskBloc == null || taskBloc.isClosed) return false;
        final now = DateTime.now();
        final dueAt =
            draft.scheduledAt ?? DateTime(now.year, now.month, now.day, 20, 0);
        final waiter = taskBloc.stream
            .firstWhere((s) => s.message != null || s.failure != null)
            .timeout(_kConfirmTimeout, onTimeout: () => taskBloc.state);
        taskBloc.add(
          TaskCreateSubmitted(
            CreateTaskParams(
              createdBy: user.id,
              creatorName: user.fullName,
              familyId: user.activeFamilyId,
              assigneeId: user.id,
              assigneeName: user.fullName,
              title: draft.title,
              dueAt: dueAt,
              priority: draft.taskPriority,
              recurrence: TaskRecurrence.none,
            ),
          ),
        );
        final taskState = await waiter;
        if (taskState.failure != null || taskState.message == null) {
          if (toastContext.mounted) {
            LifeOsTopToast.show(
              toastContext,
              taskState.failure?.message ??
                  'Không thể lưu công việc "${draft.title}".',
              kind: LifeOsToastKind.error,
            );
          }
          return false;
        }
        await UserBehaviorPrefs.recordHabitExecution(
          label: draft.title,
          commandText: 'Nhắc ${draft.title}',
        );
        if (showSuccessToast && toastContext.mounted) {
          LifeOsTopToast.show(
            toastContext,
            'Đã thêm việc cần làm: "${draft.title}"',
          );
        }
        return true;

      case OmniActionKind.grocery:
        if (dailyBloc == null || dailyBloc.isClosed) return false;
        final waiter = dailyBloc.stream
            .firstWhere((s) => s.successBanner != null || s.failure != null)
            .timeout(_kConfirmTimeout, onTimeout: () => dailyBloc.state);
        dailyBloc.add(
          GroceryItemAdded(
            userId: user.id,
            name: draft.title,
            quantityLabel: draft.quantityLabel,
            aisle: GroceryAisle.produce,
            estimatedMinor: draft.amountMinor,
          ),
        );
        final groceryState = await waiter;
        if (groceryState.failure != null) {
          if (toastContext.mounted) {
            LifeOsTopToast.show(
              toastContext,
              groceryState.failure!.message,
              kind: LifeOsToastKind.error,
            );
          }
          return false;
        }
        await UserBehaviorPrefs.recordHabitExecution(
          label: 'Mua ${draft.title}',
          commandText: 'Đi chợ mua ${draft.title}',
        );
        if (showSuccessToast && toastContext.mounted) {
          LifeOsTopToast.show(
            toastContext,
            'Đã thêm "${draft.title}" vào giỏ đi chợ.',
          );
        }
        return true;

      case OmniActionKind.waterLog:
        if (dailyBloc == null || dailyBloc.isClosed) return false;
        final ml = draft.waterMl > 0 ? draft.waterMl : 250;
        final waiter = dailyBloc.stream
            .firstWhere((s) => s.successBanner != null || s.failure != null)
            .timeout(_kConfirmTimeout, onTimeout: () => dailyBloc.state);
        dailyBloc.add(WaterIntakeLogged(userId: user.id, deltaMl: ml));
        final waterState = await waiter;
        if (waterState.failure != null) {
          if (toastContext.mounted) {
            LifeOsTopToast.show(
              toastContext,
              waterState.failure!.message,
              kind: LifeOsToastKind.error,
            );
          }
          return false;
        }
        await UserBehaviorPrefs.recordHabitExecution(
          label: 'Uống ${ml}ml nước',
          commandText: 'Uống ${ml}ml nước',
        );
        if (showSuccessToast && toastContext.mounted) {
          LifeOsTopToast.show(
            toastContext,
            'Đã ghi nhận +$ml ml nước uống hôm nay.',
          );
        }
        return true;
    }
  }

  static String? _resolveWalletId({
    required String? hint,
    required List<WalletEntity> wallets,
    String? excludeWalletId,
  }) {
    if (hint == null || hint.trim().isEmpty || wallets.isEmpty) return null;
    final hLower = hint.trim().toLowerCase();
    for (final w in wallets) {
      if (excludeWalletId != null && w.id == excludeWalletId) continue;
      if (w.id.toLowerCase() == hLower ||
          w.name.toLowerCase().contains(hLower) ||
          (w.bankCode?.toLowerCase().contains(hLower) ?? false)) {
        return w.id;
      }
    }
    return null;
  }
}
