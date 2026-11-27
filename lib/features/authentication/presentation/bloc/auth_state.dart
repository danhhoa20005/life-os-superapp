import 'package:equatable/equatable.dart';
import '../../../../core/error/failure.dart';
import '../../domain/entities/auth_session_fsm.dart';
import '../../domain/entities/user_entity.dart';

enum AuthStatus { unknown, authenticated, unauthenticated }

final class AuthState extends Equatable {
  final AuthStatus status;
  final AuthSessionPhase sessionPhase;
  final UserEntity? user;
  final bool isSubmitting;
  final bool serverVerified;
  final bool isStaleOfflineSession;
  final String? recoveryReason;
  final Failure? failure;
  final String? infoMessage;

  const AuthState({
    this.status = AuthStatus.unknown,
    this.sessionPhase = AuthSessionPhase.booting,
    this.user,
    this.isSubmitting = false,
    this.serverVerified = false,
    this.isStaleOfflineSession = false,
    this.recoveryReason,
    this.failure,
    this.infoMessage,
  });

  bool get isAuthenticated =>
      status == AuthStatus.authenticated && user != null;

  AuthState copyWith({
    AuthStatus? status,
    AuthSessionPhase? sessionPhase,
    UserEntity? user,
    bool clearUser = false,
    bool? isSubmitting,
    bool? serverVerified,
    bool? isStaleOfflineSession,
    String? recoveryReason,
    bool clearRecoveryReason = false,
    Failure? failure,
    bool clearFailure = false,
    String? infoMessage,
    bool clearInfo = false,
  }) {
    return AuthState(
      status: status ?? this.status,
      sessionPhase: sessionPhase ?? this.sessionPhase,
      user: clearUser ? null : (user ?? this.user),
      isSubmitting: isSubmitting ?? this.isSubmitting,
      serverVerified: serverVerified ?? this.serverVerified,
      isStaleOfflineSession:
          isStaleOfflineSession ?? this.isStaleOfflineSession,
      recoveryReason: clearRecoveryReason
          ? null
          : (recoveryReason ?? this.recoveryReason),
      failure: clearFailure ? null : (failure ?? this.failure),
      infoMessage: clearInfo ? null : (infoMessage ?? this.infoMessage),
    );
  }

  @override
  List<Object?> get props => [
    status,
    sessionPhase,
    user,
    isSubmitting,
    serverVerified,
    isStaleOfflineSession,
    recoveryReason,
    failure,
    infoMessage,
  ];
}
