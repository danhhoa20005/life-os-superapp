import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Structured action performed directly on an outside Android Home Screen Widget
/// (`LifeOsWidgetActionReceiver` or `LifeOsWidgetQuickOverlayActivity`) while the app was closed or backgrounded.
class QueuedHomeWidgetCommand {
  final String id;
  final String kind;
  final String commandText;
  final String label;
  final int amountMinor;
  final int memberCount;
  final String targetCommandId;
  final int createdAtEpochMs;

  const QueuedHomeWidgetCommand({
    required this.id,
    required this.kind,
    required this.commandText,
    this.label = '',
    this.amountMinor = 0,
    this.memberCount = 3,
    this.targetCommandId = '',
    this.createdAtEpochMs = 0,
  });

  factory QueuedHomeWidgetCommand.fromMap(Map<dynamic, dynamic> map) {
    final rawAmount = (map['amountMinor'] as num?)?.toInt() ?? 0;
    final rawMembers = (map['memberCount'] as num?)?.toInt() ?? 3;
    final rawCreatedAt = (map['createdAtEpochMs'] as num?)?.toInt() ?? 0;
    return QueuedHomeWidgetCommand(
      id: (map['id'] ?? '').toString(),
      kind: (map['kind'] ?? 'expense').toString(),
      commandText: (map['commandText'] ?? '').toString(),
      label: (map['label'] ?? '').toString(),
      amountMinor: rawAmount < 0 ? 0 : rawAmount,
      memberCount: rawMembers.clamp(2, 20),
      targetCommandId: (map['targetCommandId'] ?? '').toString(),
      createdAtEpochMs: rawCreatedAt < 0 ? 0 : rawCreatedAt,
    );
  }
}

class NativeHomeWidgetBridge {
  static const MethodChannel _channel = MethodChannel(
    'vn.lifeos.app/home_widgets',
  );

  static const Set<String> allowedWidgetKinds = <String>{
    'voice',
    'wealth',
    'group',
    'safe_spend',
  };

  static const String actionVoiceCapture =
      'vn.lifeos.app.WIDGET_ACTION_VOICE_CAPTURE';
  static const String actionVoiceSplit =
      'vn.lifeos.app.WIDGET_ACTION_VOICE_SPLIT';
  static const String actionOpenToday =
      'vn.lifeos.app.WIDGET_ACTION_OPEN_TODAY';
  static const String actionOpenFinance =
      'vn.lifeos.app.WIDGET_ACTION_OPEN_FINANCE';
  static const String actionOpenFamily =
      'vn.lifeos.app.WIDGET_ACTION_OPEN_FAMILY';

  final StreamController<String> _actionController =
      StreamController<String>.broadcast();
  final StreamController<void> _bgCommandController =
      StreamController<void>.broadcast();
  bool _handlerBound = false;
  bool _disposed = false;
  int _sessionGeneration = 1;
  bool _isSignedOutSession = false;
  @visibleForTesting
  bool? debugForceAndroidPlatformForTest;

  final List<QueuedHomeWidgetCommand> _simulatedQueue =
      <QueuedHomeWidgetCommand>[];
  Map<String, dynamic>? _lastSyncedPayload;

  NativeHomeWidgetBridge();

  bool get isSupportedPlatform =>
      !kIsWeb && (debugForceAndroidPlatformForTest ?? Platform.isAndroid);

  @visibleForTesting
  void setDebugForceAndroidPlatformForTest(bool? value) {
    debugForceAndroidPlatformForTest = value;
    _ensureMethodCallHandlerBound();
  }

  bool get _hasServicesBinding {
    try {
      ServicesBinding.instance;
      return true;
    } catch (_) {
      return false;
    }
  }

  void beginSession(String? userId) {
    _sessionGeneration += 1;
    _isSignedOutSession = false;
  }

  void invalidateSession() {
    _sessionGeneration += 1;
    _isSignedOutSession = true;
    _simulatedQueue.clear();
  }

  void dispose() {
    _disposed = true;
    _sessionGeneration += 1;
    if (_handlerBound && isSupportedPlatform && _hasServicesBinding) {
      try {
        _channel.setMethodCallHandler(null);
      } catch (_) {}
      _handlerBound = false;
    }
    if (!_actionController.isClosed) {
      _actionController.close();
    }
    if (!_bgCommandController.isClosed) {
      _bgCommandController.close();
    }
  }

  void _ensureMethodCallHandlerBound() {
    if (_disposed) return;
    if (isSupportedPlatform && _hasServicesBinding && !_handlerBound) {
      _handlerBound = true;
      _channel.setMethodCallHandler((call) async {
        if (_disposed || _isSignedOutSession) return;
        if (call.method == 'onWidgetAction' && call.arguments is String) {
          final action = (call.arguments as String).trim();
          if (action.isNotEmpty && !_actionController.isClosed) {
            _actionController.add(action);
          }
        } else if (call.method == 'onBackgroundWidgetCommand') {
          if (!_bgCommandController.isClosed) {
            _bgCommandController.add(null);
          }
        }
      });
    }
  }

  Stream<String> get widgetActions {
    _ensureMethodCallHandlerBound();
    return _actionController.stream;
  }

  Stream<void> get backgroundCommandSignals {
    _ensureMethodCallHandlerBound();
    return _bgCommandController.stream;
  }

  @visibleForTesting
  Map<String, dynamic>? get debugLastSyncedPayload => _lastSyncedPayload;

  /// Simulates an outside Home-Screen widget tap (BroadcastReceiver / Floating Overlay)
  /// during automated widget/integration tests.
  @visibleForTesting
  void simulateHomeScreenWidgetCommand(
    QueuedHomeWidgetCommand command, {
    bool notifyLiveListener = true,
  }) {
    _simulatedQueue.add(command);
    if (notifyLiveListener) {
      _bgCommandController.add(null);
    }
  }

  /// Reads pending widget commands without deleting them until [acknowledgeWidgetCommands]
  /// is called after ledger persistence succeeds.
  Future<List<QueuedHomeWidgetCommand>> drainQueuedWidgetCommands() async {
    final capturedGen = _sessionGeneration;
    final results = <QueuedHomeWidgetCommand>[];
    if (_simulatedQueue.isNotEmpty) {
      results.addAll(_simulatedQueue);
    }
    if (!isSupportedPlatform || !_hasServicesBinding || _isSignedOutSession) {
      return _sessionGeneration == capturedGen
          ? results
          : const <QueuedHomeWidgetCommand>[];
    }
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'drainQueuedWidgetCommands',
        <String, dynamic>{'clearImmediately': false},
      );
      if (_disposed ||
          _isSignedOutSession ||
          _sessionGeneration != capturedGen) {
        return const <QueuedHomeWidgetCommand>[];
      }
      if (raw != null) {
        for (final item in raw) {
          if (item is Map) {
            results.add(QueuedHomeWidgetCommand.fromMap(item));
          }
        }
      }
    } catch (_) {}
    return results;
  }

  /// Explicitly acknowledges and removes [commandIds] from the persistent widget queue
  /// only after the Flutter ledger confirms transaction creation.
  Future<int> acknowledgeWidgetCommands(
    List<String> commandIds, {
    String? feedback,
  }) async {
    if (commandIds.isEmpty) return 0;
    final idSet = commandIds
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet();
    if (idSet.isEmpty) return 0;

    var removedLocal = 0;
    _simulatedQueue.removeWhere((cmd) {
      final match = idSet.contains(cmd.id);
      if (match) removedLocal += 1;
      return match;
    });

    if (!isSupportedPlatform || !_hasServicesBinding) {
      return removedLocal;
    }
    try {
      final acked = await _channel
          .invokeMethod<int>('acknowledgeWidgetCommands', <String, dynamic>{
            'commandIds': idSet.toList(growable: false),
            if (feedback != null) 'feedback': feedback,
          });
      return (acked ?? 0) + removedLocal;
    } catch (_) {
      return removedLocal;
    }
  }

  Future<String?> consumePendingWidgetAction() async {
    if (!isSupportedPlatform ||
        !_hasServicesBinding ||
        _disposed ||
        _isSignedOutSession) {
      return null;
    }
    final capturedGen = _sessionGeneration;
    try {
      final action = await _channel.invokeMethod<String>(
        'consumePendingWidgetAction',
      );
      if (_disposed ||
          _isSignedOutSession ||
          _sessionGeneration != capturedGen) {
        return null;
      }
      return action;
    } catch (_) {
      return null;
    }
  }

  Future<bool> requestPinWidget(String widgetKind) async {
    final normalized = widgetKind.trim();
    if (!allowedWidgetKinds.contains(normalized)) return false;
    if (!isSupportedPlatform || !_hasServicesBinding) return false;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'requestPinWidget',
        <String, dynamic>{'widgetKind': normalized},
      );
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> syncWidgets({
    required String netWorth,
    required String monthlyIncome,
    required String monthlyExpense,
    required String todayExpense,
    required String safeDaily,
    required String wealthBadge,
    required String groupTitle,
    required String groupStatus,
    required String runwayLabel,
    required int dailyUsedPct,
    int? netWorthMinor,
    int? monthlyIncomeMinor,
    int? monthlyExpenseMinor,
    int? todayExpenseMinor,
    int? safeDailyMinor,
    int? groupMemberCount,
    bool? hideBalances,
  }) async {
    _isSignedOutSession = false;
    final payload = <String, dynamic>{
      'netWorth': netWorth,
      'monthlyIncome': monthlyIncome,
      'monthlyExpense': monthlyExpense,
      'todayExpense': todayExpense,
      'safeDaily': safeDaily,
      'wealthBadge': wealthBadge,
      'groupTitle': groupTitle,
      'groupStatus': groupStatus,
      'runwayLabel': runwayLabel,
      'dailyUsedPct': dailyUsedPct.clamp(0, 100),
      if (netWorthMinor != null) 'netWorthMinor': netWorthMinor,
      if (monthlyIncomeMinor != null) 'monthlyIncomeMinor': monthlyIncomeMinor,
      if (monthlyExpenseMinor != null)
        'monthlyExpenseMinor': monthlyExpenseMinor,
      if (todayExpenseMinor != null) 'todayExpenseMinor': todayExpenseMinor,
      if (safeDailyMinor != null) 'safeDailyMinor': safeDailyMinor,
      if (groupMemberCount != null)
        'groupMemberCount': groupMemberCount.clamp(2, 20),
      if (hideBalances != null) 'hideBalances': hideBalances,
    };
    _lastSyncedPayload = payload;
    if (!isSupportedPlatform || !_hasServicesBinding) return;
    try {
      await _channel.invokeMethod<void>('updateWidgets', payload);
    } catch (_) {}
  }

  /// Wipes all cached financial figures and pending background commands from
  /// Android Home Screen Widgets immediately upon user sign-out.
  Future<void> clearWidgetsOnSignOut() async {
    invalidateSession();
    _lastSyncedPayload = <String, dynamic>{
      'signedOut': true,
      'netWorth': 'Đã đăng xuất',
      'monthlyIncome': '•••••••• ₫',
      'monthlyExpense': '•••••••• ₫',
      'todayExpense': '•••••••• ₫',
      'safeDaily': '•••••••• ₫',
      'netWorthMinor': 0,
      'monthlyIncomeMinor': 0,
      'monthlyExpenseMinor': 0,
      'todayExpenseMinor': 0,
      'safeDailyMinor': 0,
      'hideBalances': true,
    };
    if (!isSupportedPlatform || !_hasServicesBinding) return;
    try {
      await _channel.invokeMethod<void>('clearWidgets');
    } catch (_) {}
  }
}
