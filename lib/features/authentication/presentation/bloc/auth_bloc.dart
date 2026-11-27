import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';

import '../../../../core/di/dependency_injection.dart';
import '../../../../core/drafts/local_draft_store.dart';
import '../../../../core/error/error_mapper.dart';
import '../../../../core/error/failure.dart';
import '../../../../core/services/android_notification_bridge.dart';
import '../../../../core/services/native_alarm_scheduler_bridge.dart';
import '../../../../core/services/native_home_widget_bridge.dart';
import '../../../../core/services/personal_alarm_service.dart';
import '../../../../core/usecases/usecase.dart';
import '../../../../core/utils/user_behavior_prefs.dart';
import '../../../voice_assistant/domain/services/voice_session_coordinator.dart';
import '../../domain/entities/auth_session_fsm.dart';
import '../../domain/usecases/auth_usecases.dart';
import 'auth_event.dart';
import 'auth_state.dart';

class AuthBloc extends Bloc<AuthEvent, AuthState> {
  final WatchCurrentUserUseCase _watchCurrentUser;
  final SignInUseCase _signIn;
  final SignUpUseCase _signUp;
  final SignInWithGoogleUseCase _signInWithGoogle;
  final LinkGoogleAccountUseCase _linkGoogleAccount;
  final SendPasswordResetUseCase _sendPasswordReset;
  final SendEmailVerificationUseCase _sendEmailVerification;
  final ReloadCurrentUserUseCase _reloadCurrentUser;
  final UpdateUserProfileUseCase _updateUserProfile;
  final ChangePasswordUseCase _changePassword;
  final CompleteOnboardingUseCase _completeOnboarding;
  final UpdatePrivacySettingsUseCase _updatePrivacySettings;
  final SignOutUseCase _signOut;

  AuthBloc({
    required WatchCurrentUserUseCase watchCurrentUser,
    required SignInUseCase signIn,
    required SignUpUseCase signUp,
    required SignInWithGoogleUseCase signInWithGoogle,
    required LinkGoogleAccountUseCase linkGoogleAccount,
    required SendPasswordResetUseCase sendPasswordReset,
    required SendEmailVerificationUseCase sendEmailVerification,
    required ReloadCurrentUserUseCase reloadCurrentUser,
    required UpdateUserProfileUseCase updateUserProfile,
    required ChangePasswordUseCase changePassword,
    required CompleteOnboardingUseCase completeOnboarding,
    required UpdatePrivacySettingsUseCase updatePrivacySettings,
    required SignOutUseCase signOut,
  }) : _watchCurrentUser = watchCurrentUser,
       _signIn = signIn,
       _signUp = signUp,
       _signInWithGoogle = signInWithGoogle,
       _linkGoogleAccount = linkGoogleAccount,
       _sendPasswordReset = sendPasswordReset,
       _sendEmailVerification = sendEmailVerification,
       _reloadCurrentUser = reloadCurrentUser,
       _updateUserProfile = updateUserProfile,
       _changePassword = changePassword,
       _completeOnboarding = completeOnboarding,
       _updatePrivacySettings = updatePrivacySettings,
       _signOut = signOut,
       super(const AuthState()) {
    on<AuthSubscriptionRequested>(
      _onSubscriptionRequested,
      transformer: restartable(),
    );
    on<AuthSignInSubmitted>(_onSignInSubmitted, transformer: droppable());
    on<AuthSignUpSubmitted>(_onSignUpSubmitted, transformer: droppable());
    on<AuthGoogleSignInRequested>(
      _onGoogleSignInRequested,
      transformer: droppable(),
    );
    on<AuthGoogleLinkRequested>(
      _onGoogleLinkRequested,
      transformer: droppable(),
    );
    on<AuthPasswordResetRequested>(
      _onPasswordResetRequested,
      transformer: droppable(),
    );
    on<AuthEmailVerificationRequested>(
      _onEmailVerificationRequested,
      transformer: droppable(),
    );
    on<AuthUserReloadRequested>(
      _onUserReloadRequested,
      transformer: droppable(),
    );
    on<AuthProfileUpdateSubmitted>(
      _onProfileUpdateSubmitted,
      transformer: sequential(),
    );
    on<AuthPasswordChangeSubmitted>(
      _onPasswordChangeSubmitted,
      transformer: sequential(),
    );
    on<AuthOnboardingCompleted>(
      _onOnboardingCompleted,
      transformer: sequential(),
    );
    on<AuthAvailabilitySharingToggled>(
      _onAvailabilityToggled,
      transformer: sequential(),
    );
    on<AuthActiveFamilyChanged>(
      _onActiveFamilyChanged,
      transformer: sequential(),
    );
    on<AuthSignOutRequested>(_onSignOutRequested, transformer: sequential());
  }

  void _clearLocalSessionCaches() {
    UserBehaviorPrefs.clearSessionOnSignOut();
    unawaited(PersonalAlarmStore.instance.clearSessionOnSignOut());
    LocalDraftStore.clearAllInMemoryCaches();
    if (sl.isRegistered<NativeHomeWidgetBridge>()) {
      unawaited(sl<NativeHomeWidgetBridge>().clearWidgetsOnSignOut());
    }
    if (sl.isRegistered<VoiceSessionCoordinator>()) {
      sl<VoiceSessionCoordinator>().onUserAccountChangedOrSignedOut();
    }
  }

  Future<void> _onSubscriptionRequested(
    AuthSubscriptionRequested event,
    Emitter<AuthState> emit,
  ) async {
    emit(
      state.copyWith(
        sessionPhase: AuthSessionPhase.restoringSession,
        clearRecoveryReason: true,
        clearFailure: true,
      ),
    );
    await emit.forEach(
      _watchCurrentUser(),
      onData: (user) {
        if (user == null) {
          _clearLocalSessionCaches();
          return state.copyWith(
            status: AuthStatus.unauthenticated,
            sessionPhase: AuthSessionPhase.unauthenticated,
            clearUser: true,
            isSubmitting: false,
            serverVerified: false,
            isStaleOfflineSession: false,
            clearRecoveryReason: true,
          );
        }
        UserBehaviorPrefs.bindActiveUser(user.id);
        PersonalAlarmStore.instance.setActiveUserId(user.id);
        return state.copyWith(
          status: AuthStatus.authenticated,
          sessionPhase: AuthSessionPhase.authenticated,
          user: user,
          isSubmitting: false,
          serverVerified: true,
          isStaleOfflineSession: false,
          clearRecoveryReason: true,
          clearFailure: true,
        );
      },
      onError: (error, _) {
        final mapped = ErrorMapper.map(error);
        final kind = AuthErrorClassifier.classify(
          code: mapped.code,
          message: mapped.message,
        );
        // Transient network error preserves valid local session offline
        // without silently pretending server verification succeeded (`M02.01`).
        if (kind == AuthErrorKind.network && state.user != null) {
          return state.copyWith(
            status: AuthStatus.authenticated,
            sessionPhase: AuthSessionPhase.authenticated,
            serverVerified: false,
            isStaleOfflineSession: true,
            isSubmitting: false,
            failure: NetworkFailure(
              message: AuthErrorClassifier.safeMessageFor(
                AuthErrorKind.network,
              ),
              code: 'NETWORK_FAILURE',
            ),
          );
        }

        _clearLocalSessionCaches();
        return state.copyWith(
          status: AuthStatus.unauthenticated,
          sessionPhase: AuthSessionPhase.recoveryRequired,
          clearUser: true,
          isSubmitting: false,
          serverVerified: false,
          isStaleOfflineSession: false,
          recoveryReason: mapped.message,
          failure: mapped,
        );
      },
    );
  }

  Future<void> _onSignInSubmitted(
    AuthSignInSubmitted event,
    Emitter<AuthState> emit,
  ) async {
    emit(
      state.copyWith(isSubmitting: true, clearFailure: true, clearInfo: true),
    );
    final result = await _signIn(
      SignInParams(email: event.email, password: event.password),
    );
    result.fold(
      (failure) => emit(state.copyWith(isSubmitting: false, failure: failure)),
      (user) {
        UserBehaviorPrefs.bindActiveUser(user.id);
        PersonalAlarmStore.instance.setActiveUserId(user.id);
        emit(
          state.copyWith(
            status: AuthStatus.authenticated,
            sessionPhase: AuthSessionPhase.authenticated,
            user: user,
            isSubmitting: false,
            serverVerified: true,
            isStaleOfflineSession: false,
            clearRecoveryReason: true,
            clearFailure: true,
          ),
        );
      },
    );
  }

  Future<void> _onSignUpSubmitted(
    AuthSignUpSubmitted event,
    Emitter<AuthState> emit,
  ) async {
    emit(
      state.copyWith(isSubmitting: true, clearFailure: true, clearInfo: true),
    );
    final result = await _signUp(
      SignUpParams(
        email: event.email,
        password: event.password,
        confirmPassword: event.confirmPassword,
        fullName: event.fullName,
        phoneNumber: event.phoneNumber,
        acceptedTerms: event.acceptedTerms,
      ),
    );
    result.fold(
      (failure) => emit(state.copyWith(isSubmitting: false, failure: failure)),
      (user) {
        UserBehaviorPrefs.bindActiveUser(user.id);
        PersonalAlarmStore.instance.setActiveUserId(user.id);
        emit(
          state.copyWith(
            status: AuthStatus.authenticated,
            sessionPhase: AuthSessionPhase.authenticated,
            user: user,
            isSubmitting: false,
            serverVerified: true,
            isStaleOfflineSession: false,
            clearRecoveryReason: true,
            clearFailure: true,
          ),
        );
      },
    );
  }

  Future<void> _onGoogleSignInRequested(
    AuthGoogleSignInRequested event,
    Emitter<AuthState> emit,
  ) async {
    emit(
      state.copyWith(isSubmitting: true, clearFailure: true, clearInfo: true),
    );
    final result = await _signInWithGoogle(const NoParams());
    result.fold(
      (failure) => emit(state.copyWith(isSubmitting: false, failure: failure)),
      (user) {
        UserBehaviorPrefs.bindActiveUser(user.id);
        PersonalAlarmStore.instance.setActiveUserId(user.id);
        emit(
          state.copyWith(
            status: AuthStatus.authenticated,
            sessionPhase: AuthSessionPhase.authenticated,
            user: user,
            isSubmitting: false,
            serverVerified: true,
            isStaleOfflineSession: false,
            clearRecoveryReason: true,
            clearFailure: true,
          ),
        );
      },
    );
  }

  Future<void> _onGoogleLinkRequested(
    AuthGoogleLinkRequested event,
    Emitter<AuthState> emit,
  ) async {
    emit(
      state.copyWith(isSubmitting: true, clearFailure: true, clearInfo: true),
    );
    final result = await _linkGoogleAccount(const NoParams());
    result.fold(
      (failure) => emit(state.copyWith(isSubmitting: false, failure: failure)),
      (updated) => emit(
        state.copyWith(
          isSubmitting: false,
          user: updated,
          clearFailure: true,
          infoMessage:
              'Đã liên kết thành công tài khoản Google với hồ sơ Life OS.',
        ),
      ),
    );
  }

  Future<void> _onPasswordResetRequested(
    AuthPasswordResetRequested event,
    Emitter<AuthState> emit,
  ) async {
    emit(
      state.copyWith(isSubmitting: true, clearFailure: true, clearInfo: true),
    );
    final result = await _sendPasswordReset(event.email);
    result.fold(
      (failure) => emit(state.copyWith(isSubmitting: false, failure: failure)),
      (_) => emit(
        state.copyWith(
          isSubmitting: false,
          infoMessage: AuthErrorClassifier.passwordResetNeutralMessage,
        ),
      ),
    );
  }

  Future<void> _onEmailVerificationRequested(
    AuthEmailVerificationRequested event,
    Emitter<AuthState> emit,
  ) async {
    emit(
      state.copyWith(isSubmitting: true, clearFailure: true, clearInfo: true),
    );
    final result = await _sendEmailVerification(const NoParams());
    result.fold(
      (failure) => emit(state.copyWith(isSubmitting: false, failure: failure)),
      (_) => emit(
        state.copyWith(
          isSubmitting: false,
          infoMessage:
              'Đã gửi email xác thực. Hãy kiểm tra hộp thư và bấm Xác nhận.',
        ),
      ),
    );
  }

  Future<void> _onUserReloadRequested(
    AuthUserReloadRequested event,
    Emitter<AuthState> emit,
  ) async {
    emit(
      state.copyWith(isSubmitting: true, clearFailure: true, clearInfo: true),
    );
    final result = await _reloadCurrentUser(const NoParams());
    result.fold(
      (failure) => emit(state.copyWith(isSubmitting: false, failure: failure)),
      (updated) => emit(
        state.copyWith(
          isSubmitting: false,
          user: updated,
          infoMessage: updated.emailVerified
              ? 'Email tài khoản của bạn đã được xác thực thành công!'
              : 'Đã làm mới trạng thái hồ sơ (Email đang chờ xác thực).',
        ),
      ),
    );
  }

  Future<void> _onProfileUpdateSubmitted(
    AuthProfileUpdateSubmitted event,
    Emitter<AuthState> emit,
  ) async {
    final currentUser = state.user;
    if (currentUser == null) return;
    emit(
      state.copyWith(isSubmitting: true, clearFailure: true, clearInfo: true),
    );
    final result = await _updateUserProfile(
      UpdateUserProfileParams(
        userId: currentUser.id,
        fullName: event.fullName,
        phoneNumber: event.phoneNumber,
        timezone: event.timezone,
      ),
    );
    result.fold(
      (failure) => emit(state.copyWith(isSubmitting: false, failure: failure)),
      (updated) => emit(
        state.copyWith(
          isSubmitting: false,
          user: updated,
          clearFailure: true,
          infoMessage: 'Đã lưu cập nhật thông tin hồ sơ cá nhân.',
        ),
      ),
    );
  }

  Future<void> _onPasswordChangeSubmitted(
    AuthPasswordChangeSubmitted event,
    Emitter<AuthState> emit,
  ) async {
    final currentUser = state.user;
    if (currentUser == null) return;
    emit(
      state.copyWith(isSubmitting: true, clearFailure: true, clearInfo: true),
    );
    final result = await _changePassword(
      ChangePasswordParams(
        userId: currentUser.id,
        currentPassword: event.currentPassword,
        newPassword: event.newPassword,
        confirmPassword: event.confirmPassword,
        requireCurrentPassword: currentUser.hasPasswordProvider,
      ),
    );
    result.fold(
      (failure) => emit(state.copyWith(isSubmitting: false, failure: failure)),
      (updated) => emit(
        state.copyWith(
          isSubmitting: false,
          user: updated,
          clearFailure: true,
          infoMessage: currentUser.hasPasswordProvider
              ? 'Đã đổi mật khẩu bảo mật thành công.'
              : 'Đã thiết lập mật khẩu đăng nhập bằng Email thành công.',
        ),
      ),
    );
  }

  Future<void> _onOnboardingCompleted(
    AuthOnboardingCompleted event,
    Emitter<AuthState> emit,
  ) async {
    final currentUser = state.user;
    if (currentUser == null) return;
    emit(state.copyWith(isSubmitting: true, clearFailure: true));
    final result = await _completeOnboarding(currentUser.id);
    result.fold(
      (failure) => emit(state.copyWith(isSubmitting: false, failure: failure)),
      (updated) => emit(state.copyWith(isSubmitting: false, user: updated)),
    );
  }

  Future<void> _onAvailabilityToggled(
    AuthAvailabilitySharingToggled event,
    Emitter<AuthState> emit,
  ) async {
    final currentUser = state.user;
    if (currentUser == null) return;
    emit(state.copyWith(clearFailure: true, clearInfo: true));
    final result = await _updatePrivacySettings(
      UpdatePrivacyParams(
        userId: currentUser.id,
        availabilityOptIn: event.enabled,
      ),
    );
    result.fold(
      (failure) => emit(state.copyWith(failure: failure, clearInfo: true)),
      (updated) => emit(state.copyWith(user: updated)),
    );
  }

  Future<void> _onActiveFamilyChanged(
    AuthActiveFamilyChanged event,
    Emitter<AuthState> emit,
  ) async {
    final currentUser = state.user;
    if (currentUser == null) return;
    emit(state.copyWith(clearFailure: true, clearInfo: true));
    final result = await _updatePrivacySettings(
      UpdatePrivacyParams(
        userId: currentUser.id,
        activeFamilyId: event.familyId,
      ),
    );
    result.fold(
      (failure) => emit(state.copyWith(failure: failure, clearInfo: true)),
      (updated) => emit(state.copyWith(user: updated)),
    );
  }

  Future<void> _onSignOutRequested(
    AuthSignOutRequested event,
    Emitter<AuthState> emit,
  ) async {
    emit(
      state.copyWith(isSubmitting: true, clearFailure: true, clearInfo: true),
    );
    // Immediately lock external surfaces (widgets, notification listener) before sign-out completes.
    if (sl.isRegistered<NativeHomeWidgetBridge>()) {
      await sl<NativeHomeWidgetBridge>().clearWidgetsOnSignOut();
    }
    if (sl.isRegistered<AndroidNotificationBridge>()) {
      final notifBridge = sl<AndroidNotificationBridge>();
      await notifBridge.syncConsentConfig(
        enabled: false,
        allowedPackages: const <String>[],
        voiceSoundboxEnabled: false,
      );
    }

    final result = await _signOut(const NoParams());
    final signOutFailure = result.fold((f) => f, (_) => null);
    if (signOutFailure != null) {
      emit(
        state.copyWith(
          status: state.user != null ? AuthStatus.authenticated : state.status,
          isSubmitting: false,
          failure: ValidationFailure(
            message:
                'Đăng xuất chưa thành công (${signOutFailure.message}). Phiên đăng nhập vẫn đang mở — vui lòng thử đăng xuất lại.',
            code: 'SIGN_OUT_FAILED',
          ),
          clearInfo: true,
        ),
      );
      return;
    }

    UserBehaviorPrefs.clearSessionOnSignOut();
    await PersonalAlarmStore.instance.clearSessionOnSignOut();
    LocalDraftStore.clearAllInMemoryCaches();
    if (sl.isRegistered<AndroidNotificationBridge>()) {
      await sl<AndroidNotificationBridge>().clearAllQueuedNotifications();
    }
    await NativeAlarmSchedulerBridge.instance.clearAllAlarms();
    emit(
      state.copyWith(
        status: AuthStatus.unauthenticated,
        sessionPhase: AuthSessionPhase.unauthenticated,
        clearUser: true,
        isSubmitting: false,
        serverVerified: false,
        isStaleOfflineSession: false,
        clearRecoveryReason: true,
        clearFailure: true,
        clearInfo: true,
      ),
    );
  }
}
