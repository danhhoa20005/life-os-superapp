import 'package:flutter/material.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../core/motion/lifeos_motion_preferences.dart';
import '../../../../core/motion/lifeos_motion_scope.dart';
import '../../domain/entities/voice_session.dart';
import '../../domain/services/voice_activity_detector.dart';

/// Truthful Voice Engine 2.0 live waveform indicator.
///
/// Strictly separates:
/// - Real audio energy (`VoiceWaveformSample.isRealAudioLevel == true`): plots a rolling
///   bar history directly from real PCM16 energy or valid RMS callbacks (or calm static
///   meter when OS Reduce Motion / `disableAnimations` is active).
/// - Indeterminate listening (`isIndeterminateActive == true`): renders an honest flat
///   active baseline with clear text rather than fabricating fake speech peaks!
class VoiceLiveWaveform extends StatefulWidget {
  final VoiceWaveformSample sample;
  final VoiceSessionPhase phase;
  final VoiceErrorKind? errorKind;
  final Color? accentColor;
  final double height;
  final bool showExtendedStatusCaption;

  const VoiceLiveWaveform({
    super.key,
    required this.sample,
    required this.phase,
    this.errorKind,
    this.accentColor,
    this.height = 38,
    this.showExtendedStatusCaption = false,
  });

  @override
  State<VoiceLiveWaveform> createState() => _VoiceLiveWaveformState();
}

class _VoiceLiveWaveformState extends State<VoiceLiveWaveform> {
  static const int _barCount = 18;
  final List<double> _history = List<double>.filled(
    _barCount,
    0.0,
    growable: true,
  );

  @override
  void didUpdateWidget(covariant VoiceLiveWaveform oldWidget) {
    super.didUpdateWidget(oldWidget);
    final isActive =
        widget.phase == VoiceSessionPhase.listening ||
        widget.phase == VoiceSessionPhase.preparing ||
        widget.phase == VoiceSessionPhase.finalizing;

    if (!isActive || !widget.sample.isRealAudioLevel) {
      for (var i = 0; i < _history.length; i++) {
        _history[i] = 0.0;
      }
      return;
    }

    if (widget.sample.monotonicTimestampMs !=
        oldWidget.sample.monotonicTimestampMs) {
      final level = widget.sample.normalizedLevel.isFinite
          ? widget.sample.normalizedLevel.clamp(0.0, 1.0)
          : 0.0;
      _history.removeAt(0);
      _history.add(level);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = TammySemanticColors.of(context);
    final motionPrefs = LifeOsMotionScope.of(context);
    final platformPrefs = LifeOsMotionPreferences.fromPlatform(context);
    final reduceMotion =
        motionPrefs.isReducedMotion || platformPrefs.isReducedMotion;

    final isListening = widget.phase == VoiceSessionPhase.listening;
    final isPreparing = widget.phase == VoiceSessionPhase.preparing;
    final isRequestingPerm =
        widget.phase == VoiceSessionPhase.requestingPermission;
    final isFinalizing = widget.phase == VoiceSessionPhase.finalizing;
    final isError = widget.phase == VoiceSessionPhase.error;
    final isNoSpeechHeard =
        isError &&
        (widget.errorKind == VoiceErrorKind.noMatch ||
            widget.errorKind == VoiceErrorKind.speechTimeout);

    final accent = isError
        ? (isNoSpeechHeard ? palette.warning : palette.error)
        : (widget.accentColor ?? palette.primary);

    final hasRealSignal =
        isListening &&
        widget.sample.isRealAudioLevel &&
        widget.sample.normalizedLevel.isFinite;
    final currentLevel = hasRealSignal
        ? widget.sample.normalizedLevel.clamp(0.0, 1.0)
        : 0.0;

    final semanticStatus = hasRealSignal
        ? 'Đang nghe tín hiệu micro thật ${(currentLevel * 100).round()} phần trăm'
        : isListening
        ? 'Đang nghe tiếng Việt — thiết bị không cung cấp mức âm lượng trực tiếp'
        : isFinalizing
        ? 'Đang xử lý câu nói'
        : isRequestingPerm
        ? 'Đang chờ cấp quyền micro'
        : isPreparing
        ? 'Đang mở micro'
        : isNoSpeechHeard
        ? 'Không nghe được câu nói — vui lòng nói lại'
        : isError
        ? 'Lỗi micro hoặc quyền thu âm'
        : 'Micro đang nghỉ';

    final extendedCaption = hasRealSignal
        ? (reduceMotion
              ? 'Đang nghe (chế độ giảm chuyển động)'
              : 'Đang nghe tín hiệu micro thật')
        : isListening
        ? 'Đang lắng nghe (thiết bị không báo mức âm lượng từng khung)'
        : isFinalizing
        ? 'Đang xử lý câu nói...'
        : isRequestingPerm
        ? 'Đang chờ cấp quyền Micro...'
        : isPreparing
        ? 'Đang mở micro...'
        : isNoSpeechHeard
        ? 'Không nghe được câu nói — bấm Mic để nói lại'
        : isError
        ? (widget.errorKind?.friendlyMessageVi ?? 'Lỗi micro hoặc thiếu quyền.')
        : null;

    final paintedHistory = reduceMotion && hasRealSignal
        ? List<double>.filled(_barCount, currentLevel, growable: false)
        : List<double>.unmodifiable(_history);

    return Semantics(
      label: semanticStatus,
      liveRegion: false,
      child: RepaintBoundary(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: widget.height,
              child: CustomPaint(
                key: const Key('voice_waveform_canvas'),
                painter: _TruthfulWaveformPainter(
                  history: paintedHistory,
                  hasRealSignal: hasRealSignal,
                  isStaticReducedMotion: reduceMotion,
                  isIndeterminateListening:
                      isListening && !hasRealSignal && !reduceMotion,
                  isActivePhase: isListening || isPreparing || isFinalizing,
                  isErrorPhase: isError,
                  accentColor: accent,
                  idleColor: palette.border,
                ),
                size: Size(double.infinity, widget.height),
              ),
            ),
            if (isListening && !hasRealSignal)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Đang lắng nghe (thiết bị không báo mức âm lượng từng khung)',
                  softWrap: true,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: palette.textSecondary,
                    fontSize: 11,
                  ),
                ),
              )
            else if (widget.showExtendedStatusCaption &&
                extendedCaption != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  extendedCaption,
                  key: const Key('voice_waveform_status_caption'),
                  softWrap: true,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: isError ? accent : palette.textSecondary,
                    fontSize: 11,
                    fontWeight: isError ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TruthfulWaveformPainter extends CustomPainter {
  final List<double> history;
  final bool hasRealSignal;
  final bool isStaticReducedMotion;
  final bool isIndeterminateListening;
  final bool isActivePhase;
  final bool isErrorPhase;
  final Color accentColor;
  final Color idleColor;

  const _TruthfulWaveformPainter({
    required this.history,
    required this.hasRealSignal,
    required this.isStaticReducedMotion,
    required this.isIndeterminateListening,
    required this.isActivePhase,
    required this.isErrorPhase,
    required this.accentColor,
    required this.idleColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final count = history.length;
    if (count == 0 || size.width <= 0 || size.height <= 0) return;

    final slotWidth = size.width / count;
    final barWidth = (slotWidth * 0.56).clamp(2.5, 6.0);
    final centerY = size.height / 2;

    for (var i = 0; i < count; i++) {
      final x = (i + 0.5) * slotWidth;
      final double barHeight;
      final Color barColor;

      if (hasRealSignal) {
        final amp = history[i].clamp(0.0, 1.0);
        barHeight = (4.0 + amp * (size.height - 6.0)).clamp(4.0, size.height);
        barColor = accentColor.withValues(alpha: 0.35 + amp * 0.65);
      } else if (isActivePhase) {
        // Honest flat baseline — NEVER fabricates synthetic speech spikes!
        barHeight = isIndeterminateListening ? 6.0 : 4.0;
        barColor = accentColor.withValues(alpha: 0.45);
      } else if (isErrorPhase) {
        barHeight = 4.0;
        barColor = accentColor.withValues(alpha: 0.65);
      } else {
        barHeight = 3.0;
        barColor = idleColor.withValues(alpha: 0.65);
      }

      final rect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(x, centerY),
          width: barWidth,
          height: barHeight,
        ),
        Radius.circular(barWidth / 2),
      );
      canvas.drawRRect(rect, Paint()..color = barColor);
    }
  }

  @override
  bool shouldRepaint(covariant _TruthfulWaveformPainter oldDelegate) {
    if (hasRealSignal != oldDelegate.hasRealSignal ||
        isStaticReducedMotion != oldDelegate.isStaticReducedMotion ||
        isIndeterminateListening != oldDelegate.isIndeterminateListening ||
        isActivePhase != oldDelegate.isActivePhase ||
        isErrorPhase != oldDelegate.isErrorPhase ||
        accentColor != oldDelegate.accentColor) {
      return true;
    }
    if (history.length != oldDelegate.history.length) return true;
    for (var i = 0; i < history.length; i++) {
      if ((history[i] - oldDelegate.history[i]).abs() > 0.01) {
        return true;
      }
    }
    return false;
  }
}
