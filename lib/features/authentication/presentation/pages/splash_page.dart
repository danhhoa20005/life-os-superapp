import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_spacing.dart';
import '../../../../core/constants/app_assets.dart';
import '../../../../core/motion/lifeos_motion.dart';
import '../../../../core/widgets/status_widgets.dart';
import '../../domain/entities/auth_session_fsm.dart';
import '../bloc/auth_bloc.dart';
import '../bloc/auth_event.dart';
import '../bloc/auth_state.dart';

/// Flagship Tammy × Apple Splash Screen displayed while initializing Firebase session
/// or previewing Life OS brand identity.
class SplashPage extends StatefulWidget {
  const SplashPage({super.key});

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage> {
  Timer? _bootTimeoutTimer;
  bool _timedOut = false;

  @override
  void initState() {
    super.initState();
    _armTimeout();
  }

  void _armTimeout() {
    _bootTimeoutTimer?.cancel();
    _bootTimeoutTimer = Timer(const Duration(seconds: 12), () {
      if (mounted) {
        setState(() => _timedOut = true);
      }
    });
  }

  @override
  void dispose() {
    _bootTimeoutTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = TammySemanticColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final motion = LifeOsMotionScope.of(context);
    final introDuration = LifeOsMotionScope.of(
      context,
    ).resolveDuration(LifeOsMotionTokens.standard);

    AuthBloc? authBloc;
    try {
      authBloc = context.read<AuthBloc>();
    } catch (_) {
      authBloc = null;
    }

    Widget buildBody(AuthState? authState) {
      final needsRecovery =
          authState?.sessionPhase == AuthSessionPhase.recoveryRequired ||
          _timedOut;
      return Scaffold(
        key: const Key('life_os_splash_page'),
        body: Container(
          width: double.infinity,
          height: double.infinity,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? const [
                      Color(0xFF05180B),
                      Color(0xFF000000),
                      Color(0xFF071F10),
                    ]
                  : const [
                      Color(0xFFEAF6EE),
                      Color(0xFFF7F9F8),
                      Color(0xFFE8F1FB),
                    ],
            ),
          ),
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(AppSpacing.xl),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(
                      begin: motion.resolveScale(0.96),
                      end: 1.0,
                    ),
                    duration: introDuration,
                    curve: motion.resolveCurve(
                      LifeOsMotionTokens.standardCurve,
                    ),
                    builder: (context, scale, child) =>
                        Transform.scale(scale: scale, child: child),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 210,
                          height: 210,
                          decoration: BoxDecoration(
                            color: c.surface,
                            borderRadius: BorderRadius.circular(42),
                            border: Border.all(color: c.separator),
                            boxShadow: [
                              BoxShadow(
                                color: c.primary.withValues(alpha: 0.16),
                                blurRadius: 36,
                                offset: const Offset(0, 16),
                              ),
                            ],
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Image.asset(
                                AppAssets.splashHero,
                                cacheWidth: 540,
                                cacheHeight: 540,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => Center(
                                  child: Icon(
                                    Icons.shield_rounded,
                                    size: 72,
                                    color: c.primary,
                                  ),
                                ),
                              ),
                              const Positioned(
                                right: 12,
                                bottom: 12,
                                child: BrandLogoMark(
                                  size: 44,
                                  borderRadius: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xl),
                        Text(
                          'Life OS',
                          style: Theme.of(context).textTheme.displaySmall
                              ?.copyWith(
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.6,
                              ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          'Tài chính Cá nhân · Hội nhóm · Gia đình',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(color: c.textSecondary),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: AppSpacing.md),
                        const SemanticStatusBadge(
                          kind: SemanticStatusKind.info,
                          label: 'Đơn giản · Gọn gàng · An toàn',
                        ),
                        const SizedBox(height: AppSpacing.xl),
                        if (!needsRecovery)
                          SizedBox(
                            width: 28,
                            height: 28,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.6,
                              color: c.primary,
                            ),
                          )
                        else ...[
                          Text(
                            authState?.recoveryReason ??
                                'Khởi tạo phiên mất nhiều thời gian hơn bình thường.',
                            textAlign: TextAlign.center,
                            softWrap: true,
                            style: TextStyle(
                              fontSize: 13,
                              color: c.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            alignment: WrapAlignment.center,
                            children: [
                              if (authBloc != null)
                                FilledButton.icon(
                                  onPressed: () {
                                    setState(() => _timedOut = false);
                                    _armTimeout();
                                    authBloc?.add(
                                      const AuthSubscriptionRequested(),
                                    );
                                  },
                                  icon: const Icon(
                                    Icons.refresh_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('Thử lại'),
                                ),
                              OutlinedButton.icon(
                                onPressed: () {
                                  final router = GoRouter.maybeOf(context);
                                  if (router != null) {
                                    context.go('/login');
                                  }
                                },
                                icon: const Icon(Icons.login_rounded, size: 18),
                                label: const Text('Đăng nhập'),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    if (authBloc == null) {
      return buildBody(null);
    }
    return BlocBuilder<AuthBloc, AuthState>(
      builder: (context, state) => buildBody(state),
    );
  }
}
