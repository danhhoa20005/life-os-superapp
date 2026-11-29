import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Platform bridge for Android native `NotificationListenerService` + Durable SQLite ACK Queue (`F10` / `BG-01`).
/// Strictly inactive by default until the user explicitly grants consent and enables packages.
class AndroidNotificationBridge {
  static const MethodChannel _methodChannel = MethodChannel(
    'vn.lifeos.app/bank_listener_methods',
  );
  static const EventChannel _eventChannel = EventChannel(
    'vn.lifeos.app/bank_listener_events',
  );

  /// Test-only durable queue simulation supporting crash-before-ACK & 100+ burst verification (`BG-01`).
  final Map<String, Map<String, dynamic>> _simulatedDurableQueue =
      <String, Map<String, dynamic>>{};
  int _debugClearQueueCallCount = 0;
  bool? _debugLastSyncedConsentEnabled;
  List<String>? _debugLastSyncedAllowedPackages;
  String? _debugLastSyncedOwnerUid;
  int? _debugLastSyncedSessionGeneration;
  int? _debugLastSyncedConsentVersion;
  String? _activeOwnerUid;
  int _sessionGeneration = 1;
  int _consentVersion = 0;
  bool _isSessionActive = true;
  bool _lastClearFailed = false;
  @visibleForTesting
  bool? debugForceAndroidPlatformForTest;

  bool get isSupportedPlatform =>
      !kIsWeb && (debugForceAndroidPlatformForTest ?? Platform.isAndroid);

  String? get activeOwnerUid => _activeOwnerUid;
  int get sessionGeneration => _sessionGeneration;
  int get consentVersion => _consentVersion;
  bool get lastClearFailed => _lastClearFailed;

  void beginSession(String? userId, {int? consentVersion}) {
    final cleanUid = userId?.trim();
    _activeOwnerUid = (cleanUid == null || cleanUid.isEmpty) ? null : cleanUid;
    _sessionGeneration += 1;
    if (consentVersion != null) {
      _consentVersion = consentVersion;
    }
    _isSessionActive = true;
  }

  void invalidateSession({String? ownerUid}) {
    final cleanUid = ownerUid?.trim();
    _sessionGeneration += 1;
    if (cleanUid == null || cleanUid.isEmpty) {
      _activeOwnerUid = null;
      _isSessionActive = false;
      _simulatedDurableQueue.clear();
      return;
    }
    if (_activeOwnerUid == cleanUid || _activeOwnerUid == null) {
      _activeOwnerUid = null;
      _isSessionActive = false;
    }
    _simulatedDurableQueue.removeWhere((_, entry) {
      final entryOwner = (entry['ownerUid'] ?? '').toString().trim();
      return entryOwner == cleanUid || entryOwner.isEmpty;
    });
  }

  bool get _hasServicesBinding {
    try {
      ServicesBinding.instance;
      return true;
    } catch (_) {
      return false;
    }
  }

  @visibleForTesting
  void simulateBackgroundBankSignal({
    required String notificationKey,
    required String packageName,
    required String title,
    required String body,
    required int postedAtEpochMs,
    String? ownerUid,
    int? sessionGeneration,
    int? consentVersion,
  }) {
    final resolvedOwner = (ownerUid ?? _activeOwnerUid ?? '').trim();
    _simulatedDurableQueue.putIfAbsent(
      notificationKey,
      () => <String, dynamic>{
        'notificationKey': notificationKey,
        'packageName': packageName,
        'title': title,
        'body': body,
        'postedAtEpochMs': postedAtEpochMs,
        'ownerUid': resolvedOwner,
        'sessionGeneration': sessionGeneration ?? _sessionGeneration,
        'consentVersion': consentVersion ?? _consentVersion,
      },
    );
  }

  @visibleForTesting
  int get debugPendingUnacknowledgedCount => _simulatedDurableQueue.length;

  @visibleForTesting
  int get debugClearQueueCallCount => _debugClearQueueCallCount;

  @visibleForTesting
  bool? get debugLastSyncedConsentEnabled => _debugLastSyncedConsentEnabled;

  @visibleForTesting
  List<String>? get debugLastSyncedAllowedPackages =>
      _debugLastSyncedAllowedPackages == null
      ? null
      : List.unmodifiable(_debugLastSyncedAllowedPackages!);

  @visibleForTesting
  String? get debugLastSyncedOwnerUid => _debugLastSyncedOwnerUid;

  @visibleForTesting
  int? get debugLastSyncedSessionGeneration =>
      _debugLastSyncedSessionGeneration;

  @visibleForTesting
  int? get debugLastSyncedConsentVersion => _debugLastSyncedConsentVersion;

  Future<bool> isNotificationAccessGranted() async {
    if (!isSupportedPlatform || !_hasServicesBinding) return false;
    try {
      final granted = await _methodChannel.invokeMethod<bool>(
        'isPermissionGranted',
      );
      return granted ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> isPostNotificationsGranted() async {
    if (!isSupportedPlatform || !_hasServicesBinding) return false;
    try {
      final granted = await _methodChannel.invokeMethod<bool>(
        'isPostNotificationsGranted',
      );
      return granted ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> requestPostNotificationsPermission() async {
    if (!isSupportedPlatform || !_hasServicesBinding) return;
    try {
      await _methodChannel.invokeMethod<bool>(
        'requestPostNotificationsPermission',
      );
    } catch (_) {}
  }

  Future<bool> isBatteryOptimizationIgnored() async {
    if (!isSupportedPlatform || !_hasServicesBinding) return false;
    try {
      final ignored = await _methodChannel.invokeMethod<bool>(
        'isBatteryOptimizationIgnored',
      );
      return ignored ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openNotificationAccessSettings() async {
    if (!isSupportedPlatform || !_hasServicesBinding) return;
    try {
      await _methodChannel.invokeMethod<void>('openPermissionSettings');
    } catch (_) {}
  }

  Future<void> syncConsentConfig({
    required bool enabled,
    required List<String> allowedPackages,
    bool? voiceSoundboxEnabled,
    String? ownerUid,
    int? sessionGeneration,
    int? consentVersion,
  }) async {
    final trimmedOwner = ownerUid?.trim();
    final effectiveOwnerUid = (trimmedOwner != null && trimmedOwner.isNotEmpty)
        ? trimmedOwner
        : (ownerUid != null ? '' : _activeOwnerUid);
    final hasValidOwner =
        effectiveOwnerUid != null && effectiveOwnerUid.isNotEmpty;
    final effectiveEnabled = enabled && hasValidOwner;

    if (effectiveEnabled) {
      _activeOwnerUid = effectiveOwnerUid;
      _isSessionActive = true;
    } else if (hasValidOwner && _activeOwnerUid == effectiveOwnerUid) {
      _isSessionActive = false;
    }

    if (sessionGeneration != null) {
      _sessionGeneration = sessionGeneration;
    } else {
      _sessionGeneration += 1;
    }
    if (consentVersion != null) {
      _consentVersion = consentVersion;
    } else {
      _consentVersion += 1;
    }

    final cleanPackages = effectiveEnabled
        ? allowedPackages
              .map((e) => e.trim())
              .where(
                (e) =>
                    e.isNotEmpty && !e.contains('\u0000') && !e.contains('..'),
              )
              .toList(growable: false)
        : const <String>[];
    final effectiveSoundbox = effectiveEnabled ? voiceSoundboxEnabled : false;
    _debugLastSyncedConsentEnabled = effectiveEnabled;
    _debugLastSyncedAllowedPackages = List<String>.from(cleanPackages);
    _debugLastSyncedOwnerUid = effectiveOwnerUid;
    _debugLastSyncedSessionGeneration = _sessionGeneration;
    _debugLastSyncedConsentVersion = _consentVersion;
    if (!isSupportedPlatform || !_hasServicesBinding) return;
    try {
      await _methodChannel.invokeMethod<void>('updateConfig', {
        'enabled': effectiveEnabled,
        'allowedPackages': cleanPackages,
        if (effectiveSoundbox != null)
          'voiceSoundboxEnabled': effectiveSoundbox,
        'ownerUid': effectiveOwnerUid ?? '',
        'sessionGeneration': _sessionGeneration,
        'consentVersion': _consentVersion,
      });
    } catch (e, st) {
      debugPrint('AndroidNotificationBridge.syncConsentConfig failed: $e\n$st');
    }
  }

  Future<void> speakSoundboxAnnouncement(String message) async {
    final trimmed = message.trim();
    if (trimmed.isEmpty) return;
    if (!isSupportedPlatform || !_hasServicesBinding) return;
    try {
      await _methodChannel.invokeMethod<bool>('speakSoundbox', {
        'message': trimmed,
      });
    } catch (_) {}
  }

  /// Claims unacknowledged background notifications WITHOUT deleting them from persistent storage.
  /// Items are deleted ONLY when [ackDeliveredNotifications] / [acknowledgeQueuedNotification] is called after Firestore commit!
  Future<List<Map<String, dynamic>>> drainQueuedBackgroundNotifications({
    String? ownerUid,
    int? sessionGeneration,
    int? consentVersion,
  }) async {
    final hasExplicitOwner = ownerUid != null;
    final trimmedOwner = ownerUid?.trim();
    final effectiveOwnerUid = hasExplicitOwner ? trimmedOwner : _activeOwnerUid;
    final effectiveSessionGen = sessionGeneration ?? _sessionGeneration;
    final effectiveConsentVer = consentVersion ?? _consentVersion;

    if (hasExplicitOwner &&
        (effectiveOwnerUid == null || effectiveOwnerUid.isEmpty)) {
      return const <Map<String, dynamic>>[];
    }

    final results = <Map<String, dynamic>>[];
    for (final entry in _simulatedDurableQueue.values) {
      final entryOwner = (entry['ownerUid'] ?? '').toString().trim();
      if (effectiveOwnerUid != null && effectiveOwnerUid.isNotEmpty) {
        if (entryOwner != effectiveOwnerUid) continue;
      } else if (entryOwner.isNotEmpty) {
        continue;
      }
      results.add(Map<String, dynamic>.from(entry));
    }

    if (!isSupportedPlatform || !_hasServicesBinding) {
      return results;
    }
    try {
      final rawList = await _methodChannel.invokeMethod<List<dynamic>>(
        'drainQueuedNotifications',
        <String, dynamic>{
          if (effectiveOwnerUid != null) 'ownerUid': effectiveOwnerUid,
          'sessionGeneration': effectiveSessionGen,
          'consentVersion': effectiveConsentVer,
        },
      );
      if (rawList != null) {
        for (final item in rawList) {
          if (item is! Map) continue;
          final normalized = <String, dynamic>{};
          item.forEach((key, value) {
            if (key != null) {
              normalized[key.toString()] = value;
            }
          });
          if (normalized.isEmpty) continue;
          if (effectiveOwnerUid != null && effectiveOwnerUid.isNotEmpty) {
            if (normalized.containsKey('ownerUid')) {
              final itemOwner = normalized['ownerUid']?.toString().trim() ?? '';
              if (itemOwner != effectiveOwnerUid) continue;
            }
          }
          results.add(normalized);
        }
      }
    } catch (e, st) {
      debugPrint(
        'AndroidNotificationBridge.drainQueuedBackgroundNotifications failed: $e\n$st',
      );
    }
    return results;
  }

  /// Explicitly acknowledges and removes committed notifications from the durable SQLite queue (`F10` / `BG-01` / `PRIV-003`).
  Future<int> ackDeliveredNotifications(
    List<String> notificationKeys, {
    String? ownerUid,
    int? sessionGeneration,
    int? consentVersion,
  }) async {
    final validKeys = notificationKeys
        .map((k) => k.trim())
        .where((k) => k.isNotEmpty && !k.contains('\u0000') && k.length <= 256)
        .toList(growable: false);
    if (validKeys.isEmpty) {
      return 0;
    }

    final hasExplicitOwner = ownerUid != null;
    final trimmedOwner = ownerUid?.trim();
    final effectiveOwnerUid = hasExplicitOwner ? trimmedOwner : _activeOwnerUid;
    if (hasExplicitOwner &&
        (effectiveOwnerUid == null || effectiveOwnerUid.isEmpty)) {
      return 0;
    }

    final effectiveSessionGen = sessionGeneration ?? _sessionGeneration;
    final effectiveConsentVer = consentVersion ?? _consentVersion;

    var removedLocal = 0;
    for (final cleanKey in validKeys) {
      final existing = _simulatedDurableQueue[cleanKey];
      if (existing != null) {
        final entryOwner = (existing['ownerUid'] ?? '').toString().trim();
        if (entryOwner.isNotEmpty &&
            effectiveOwnerUid != null &&
            effectiveOwnerUid.isNotEmpty &&
            entryOwner != effectiveOwnerUid) {
          continue;
        }
        _simulatedDurableQueue.remove(cleanKey);
        removedLocal += 1;
      }
    }

    if (!isSupportedPlatform || !_hasServicesBinding) return removedLocal;
    try {
      final acked = await _methodChannel.invokeMethod<int>(
        'acknowledgeQueuedNotifications',
        <String, dynamic>{
          'keys': validKeys,
          if (effectiveOwnerUid != null && effectiveOwnerUid.isNotEmpty)
            'ownerUid': effectiveOwnerUid,
          'sessionGeneration': effectiveSessionGen,
          'consentVersion': effectiveConsentVer,
        },
      );
      return acked ?? removedLocal;
    } catch (e, st) {
      debugPrint(
        'AndroidNotificationBridge.ackDeliveredNotifications failed: $e\n$st',
      );
      return removedLocal;
    }
  }

  /// Convenience single-key wrapper over [ackDeliveredNotifications].
  Future<void> acknowledgeQueuedNotification(
    String notificationKey, {
    String? ownerUid,
    int? sessionGeneration,
    int? consentVersion,
  }) async {
    await ackDeliveredNotifications(
      <String>[notificationKey],
      ownerUid: ownerUid,
      sessionGeneration: sessionGeneration,
      consentVersion: consentVersion,
    );
  }

  /// Clears queued bank notifications and resets listener consent preferences on sign-out,
  /// consent revocation, or account deletion. Returns `false` and sets [lastClearFailed]
  /// when the native queue clear fails (never swallows exceptions silently).
  Future<bool> clearAllQueuedNotifications({
    String? ownerUid,
    int? sessionGeneration,
    int? consentVersion,
  }) async {
    _debugClearQueueCallCount += 1;
    final trimmedOwner = ownerUid?.trim();
    final hasExplicitOwner = trimmedOwner != null && trimmedOwner.isNotEmpty;
    final effectiveOwnerUid = hasExplicitOwner ? trimmedOwner : _activeOwnerUid;
    final effectiveSessionGen = sessionGeneration ?? _sessionGeneration;
    final effectiveConsentVer = consentVersion ?? _consentVersion;
    invalidateSession(ownerUid: ownerUid);
    if (!isSupportedPlatform || !_hasServicesBinding) {
      _lastClearFailed = false;
      return true;
    }
    try {
      await _methodChannel
          .invokeMethod<dynamic>('clearBankSignalQueue', <String, dynamic>{
            if (effectiveOwnerUid != null && effectiveOwnerUid.isNotEmpty)
              'ownerUid': effectiveOwnerUid,
            'clearAll': !hasExplicitOwner,
            'sessionGeneration': effectiveSessionGen,
            'consentVersion': effectiveConsentVer,
          });
      _lastClearFailed = false;
      return true;
    } catch (e, st) {
      _lastClearFailed = true;
      debugPrint(
        'AndroidNotificationBridge.clearAllQueuedNotifications failed: $e\n$st',
      );
      return false;
    }
  }

  Stream<Map<String, dynamic>> watchIncomingBankNotifications() {
    if (!isSupportedPlatform || !_hasServicesBinding) {
      return const Stream<Map<String, dynamic>>.empty();
    }
    final capturedGen = _sessionGeneration;
    final capturedOwner = _activeOwnerUid;
    return Stream<Map<String, dynamic>>.multi((controller) {
      StreamSubscription<dynamic>? sub;
      try {
        sub = _eventChannel.receiveBroadcastStream().listen((raw) {
          if (!_isSessionActive || _sessionGeneration != capturedGen) {
            return;
          }
          if (raw is Map) {
            final normalized = <String, dynamic>{};
            raw.forEach((key, value) {
              if (key != null) {
                normalized[key.toString()] = value;
              }
            });
            if (normalized.isEmpty) return;
            if (normalized.containsKey('ownerUid')) {
              final rawOwner = normalized['ownerUid']?.toString().trim() ?? '';
              if (rawOwner.isEmpty) return;
              if (capturedOwner != null &&
                  capturedOwner.isNotEmpty &&
                  rawOwner != capturedOwner) {
                return;
              }
              if (_activeOwnerUid != null &&
                  _activeOwnerUid!.isNotEmpty &&
                  rawOwner != _activeOwnerUid) {
                return;
              }
            }
            if (!controller.isClosed) {
              controller.add(normalized);
            }
          }
        }, onError: (_) {});
      } catch (_) {
        controller.close();
        return;
      }
      controller.onCancel = () async {
        try {
          await sub?.cancel();
        } catch (_) {}
      };
    });
  }
}
