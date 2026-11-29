import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../utils/vnd_amount.dart';

/// Top-level Firebase Cloud Messaging background handler (required by FlutterFire when app is backgrounded/terminated).
/// Note: Server-side Cloud Functions (`sepayWebhook` -> `processSePayInboxWorker`) ALREADY persist
/// the canonical transaction in Firestore independently of the device!
@pragma('vm:entry-point')
Future<void> lifeOsFirebaseMessagingBackgroundHandler(
  RemoteMessage message,
) async {
  // Data is already persisted durably on server; OS displays notification payload automatically.
}

class IncomingBankingPushPayload {
  final String notificationId;
  final String transactionId;
  final String walletId;
  final String connectionId;
  final String direction;
  final String verificationStatus;
  final String title;
  final String body;
  final bool openedFromSystemTray;
  final String? targetUid;
  final String privacyMode;
  final int? amountMinor;
  final String? bankName;

  const IncomingBankingPushPayload({
    required this.notificationId,
    required this.transactionId,
    required this.walletId,
    required this.connectionId,
    required this.direction,
    required this.verificationStatus,
    required this.title,
    required this.body,
    required this.openedFromSystemTray,
    this.targetUid,
    this.privacyMode = 'standard',
    this.amountMinor,
    this.bankName,
  });

  bool get isNeutralPrivacy => privacyMode.trim().toLowerCase() == 'neutral';

  bool get requiresLedgerRefresh =>
      isNeutralPrivacy || transactionId.trim().isEmpty;
}

abstract interface class FcmPlatformDriver {
  Future<bool> requestPushPermission();
  Future<void> registerDevice();
  Future<void> unregisterDevice();
  Stream<String> get onRegistered;
  Stream<IncomingBankingPushPayload> get onForegroundMessage;
  Stream<IncomingBankingPushPayload> get onMessageOpenedApp;
  Future<IncomingBankingPushPayload?> getInitialTerminatedMessage();
}

class FirebaseFcmPlatformDriver implements FcmPlatformDriver {
  const FirebaseFcmPlatformDriver();

  bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static IncomingBankingPushPayload? mapDataMap(
    Map<String, dynamic> d, {
    String? messageId,
    String? notificationTitle,
    String? notificationBody,
    required bool openedFromSystemTray,
  }) {
    final rawType = (d['type'] ?? '').toString().trim();
    final rawPrivacy = (d['privacyMode'] ?? 'standard')
        .toString()
        .trim()
        .toLowerCase();
    final privacyMode = rawPrivacy.isEmpty ? 'standard' : rawPrivacy;
    final isNeutral = privacyMode == 'neutral';
    final txId = (d['transactionId'] ?? '').toString().trim();

    if (rawType != 'bank_transaction' &&
        rawType != 'bank_sync' &&
        !isNeutral &&
        txId.isEmpty) {
      return null;
    }

    final rawTargetUid = (d['targetUid'] ?? d['ownerId'])?.toString().trim();
    final notifId =
        (d['notificationId'] ??
                messageId ??
                (txId.isNotEmpty
                    ? 'push_$txId'
                    : 'push_sync_${rawTargetUid ?? 'anon'}'))
            .toString();

    int? parsedAmount;
    if (!isNeutral) {
      final rawAmt = d['amountMinor'];
      final intVal = rawAmt is num
          ? rawAmt.toInt()
          : int.tryParse((rawAmt ?? '').toString().trim());
      if (intVal != null && intVal > 0) {
        parsedAmount = intVal;
      }
    }

    final resolvedTitle =
        (notificationTitle != null && notificationTitle.trim().isNotEmpty)
        ? notificationTitle
        : (isNeutral
              ? 'Life OS — Biến động tài khoản mới'
              : 'Life OS — Biến động ngân hàng');
    final resolvedBody =
        (notificationBody != null && notificationBody.trim().isNotEmpty)
        ? notificationBody
        : (isNeutral
              ? 'Mở ứng dụng để đồng bộ và xem chi tiết giao dịch.'
              : '');
    final rawBankName = (d['bankName'] ?? d['bankCode'])?.toString().trim();

    return IncomingBankingPushPayload(
      notificationId: notifId,
      transactionId: txId,
      walletId: (d['walletId'] ?? '').toString(),
      connectionId: (d['connectionId'] ?? '').toString(),
      direction: (d['direction'] ?? 'credit').toString(),
      verificationStatus: (d['verificationStatus'] ?? 'VERIFIED').toString(),
      title: resolvedTitle,
      body: resolvedBody,
      openedFromSystemTray: openedFromSystemTray,
      targetUid: (rawTargetUid == null || rawTargetUid.isEmpty)
          ? null
          : rawTargetUid,
      privacyMode: privacyMode,
      amountMinor: parsedAmount,
      bankName: (rawBankName == null || rawBankName.isEmpty)
          ? null
          : rawBankName,
    );
  }

  IncomingBankingPushPayload? _mapRemoteMessage(
    RemoteMessage? msg, {
    required bool openedFromSystemTray,
  }) {
    if (msg == null) return null;
    return mapDataMap(
      msg.data,
      messageId: msg.messageId,
      notificationTitle: msg.notification?.title,
      notificationBody: msg.notification?.body,
      openedFromSystemTray: openedFromSystemTray,
    );
  }

  @override
  Future<bool> requestPushPermission() async {
    if (!_supported) return false;
    try {
      final settings = await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      return settings.authorizationStatus == AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> registerDevice() async {
    if (!_supported) return;
    try {
      await FirebaseMessaging.instance.register();
    } catch (_) {}
  }

  @override
  Future<void> unregisterDevice() async {
    if (!_supported) return;
    try {
      await FirebaseMessaging.instance.unregister();
    } catch (_) {}
  }

  @override
  Stream<String> get onRegistered {
    if (!_supported) return const Stream<String>.empty();
    try {
      return FirebaseMessaging.instance.onRegistered;
    } catch (_) {
      return const Stream<String>.empty();
    }
  }

  @override
  Stream<IncomingBankingPushPayload> get onForegroundMessage {
    if (!_supported) return const Stream<IncomingBankingPushPayload>.empty();
    try {
      return FirebaseMessaging.onMessage
          .map((m) => _mapRemoteMessage(m, openedFromSystemTray: false))
          .where((p) => p != null)
          .cast<IncomingBankingPushPayload>();
    } catch (_) {
      return const Stream<IncomingBankingPushPayload>.empty();
    }
  }

  @override
  Stream<IncomingBankingPushPayload> get onMessageOpenedApp {
    if (!_supported) return const Stream<IncomingBankingPushPayload>.empty();
    try {
      return FirebaseMessaging.onMessageOpenedApp
          .map((m) => _mapRemoteMessage(m, openedFromSystemTray: true))
          .where((p) => p != null)
          .cast<IncomingBankingPushPayload>();
    } catch (_) {
      return const Stream<IncomingBankingPushPayload>.empty();
    }
  }

  @override
  Future<IncomingBankingPushPayload?> getInitialTerminatedMessage() async {
    if (!_supported) return null;
    try {
      final initial = await FirebaseMessaging.instance.getInitialMessage();
      return _mapRemoteMessage(initial, openedFromSystemTray: true);
    } catch (_) {
      return null;
    }
  }
}

/// Manages per-user FCM device registration lifecycle (`register` / `onRegistered` / `unregister`),
/// foreground banner deduplication (`T11`, `T18`), background/terminated deep-link navigation (`T12`, `T13`),
/// and strict logout cleanup (`T16`).
class FcmBankingMessagingService {
  final FirebaseFirestore _firestore;
  final FcmPlatformDriver _driver;
  final Future<void> Function(String message)? _speakSoundbox;
  final FutureOr<void> Function(
    String userId,
    IncomingBankingPushPayload payload,
  )?
  _onLedgerRefreshRequested;

  String? _activeUserId;
  String? _activeDeviceId;
  int _sessionGeneration = 0;
  bool _voiceSoundboxEnabled = false;
  bool _isDeviceLocked = false;
  bool _hasVerifiedForegroundConsent = false;
  StreamSubscription<String>? _registeredSub;
  StreamSubscription<IncomingBankingPushPayload>? _foregroundSub;
  StreamSubscription<IncomingBankingPushPayload>? _openedSub;

  final Set<String> _seenForegroundNotificationIds = <String>{};
  final StreamController<IncomingBankingPushPayload> _foregroundEventsCtrl =
      StreamController<IncomingBankingPushPayload>.broadcast();
  final StreamController<IncomingBankingPushPayload> _deepLinkEventsCtrl =
      StreamController<IncomingBankingPushPayload>.broadcast();
  final StreamController<String> _ledgerRefreshCtrl =
      StreamController<String>.broadcast();

  IncomingBankingPushPayload? _pendingColdStartDeepLink;

  FcmBankingMessagingService({
    required FirebaseFirestore firestore,
    FcmPlatformDriver? driver,
    Future<void> Function(String message)? speakSoundbox,
    FutureOr<void> Function(String userId, IncomingBankingPushPayload payload)?
    onLedgerRefreshRequested,
  }) : _firestore = firestore,
       _driver = driver ?? const FirebaseFcmPlatformDriver(),
       _speakSoundbox = speakSoundbox,
       _onLedgerRefreshRequested = onLedgerRefreshRequested;

  @visibleForTesting
  int get sessionGeneration => _sessionGeneration;

  @visibleForTesting
  String? get activeUserId => _activeUserId;

  Stream<IncomingBankingPushPayload> get foregroundNotifications =>
      _foregroundEventsCtrl.stream;

  Stream<IncomingBankingPushPayload> get deepLinkRequests =>
      _deepLinkEventsCtrl.stream;

  Stream<String> get ledgerRefreshRequests => _ledgerRefreshCtrl.stream;

  void updateSoundboxPolicy({
    bool? voiceSoundboxEnabled,
    bool? isDeviceLocked,
    bool? hasVerifiedForegroundConsent,
  }) {
    if (voiceSoundboxEnabled != null) {
      _voiceSoundboxEnabled = voiceSoundboxEnabled;
    }
    if (isDeviceLocked != null) {
      _isDeviceLocked = isDeviceLocked;
    }
    if (hasVerifiedForegroundConsent != null) {
      _hasVerifiedForegroundConsent = hasVerifiedForegroundConsent;
    }
  }

  /// Guards Soundbox TTS announcements (`BANK-08` / `PRIV-002`):
  /// NEVER speaks amounts if `activeUserId` is null/empty, session generation
  /// mismatched, `targetUid` is null/empty/mismatched, device is locked, or
  /// `privacyMode == 'neutral'` lacks verified foreground consent (or no positive
  /// verified amount is known).
  Future<bool> maybeSpeakBankingPushAnnouncement({
    required IncomingBankingPushPayload payload,
    required int expectedSessionGeneration,
    required bool voiceSoundboxEnabled,
    bool hasVerifiedForegroundConsent = false,
    bool isDeviceLocked = false,
    int? verifiedLedgerAmountMinor,
    Future<void> Function(String message)? speakerOverride,
  }) async {
    final activeUid = _activeUserId?.trim();
    if (activeUid == null || activeUid.isEmpty) {
      return false;
    }
    if (expectedSessionGeneration != _sessionGeneration) {
      return false;
    }
    final target = payload.targetUid?.trim();
    if (target == null || target.isEmpty || target != activeUid) {
      return false;
    }
    if (!voiceSoundboxEnabled || isDeviceLocked) {
      return false;
    }
    if (payload.isNeutralPrivacy && !hasVerifiedForegroundConsent) {
      return false;
    }

    final amountToSpeak = payload.isNeutralPrivacy
        ? verifiedLedgerAmountMinor
        : (verifiedLedgerAmountMinor ?? payload.amountMinor);
    if (amountToSpeak == null || amountToSpeak <= 0) {
      return false;
    }

    final speaker = speakerOverride ?? _speakSoundbox;
    if (speaker == null) {
      return false;
    }

    final directionPrefix = payload.direction == 'debit' ? 'Đã chi' : 'Đã nhận';
    final bankSuffix =
        (payload.bankName != null && payload.bankName!.trim().isNotEmpty)
        ? ' tại ${payload.bankName!.trim()}'
        : '';
    await speaker(
      '$directionPrefix ${VndAmount.format(amountToSpeak)}$bankSuffix',
    );
    return true;
  }

  void _triggerLedgerRefresh(
    String userId,
    IncomingBankingPushPayload payload,
  ) {
    if (_activeUserId != userId) return;
    if (!_ledgerRefreshCtrl.isClosed) {
      _ledgerRefreshCtrl.add(userId);
    }
    final cb = _onLedgerRefreshRequested;
    if (cb != null) {
      unawaited(Future<void>.sync(() => cb(userId, payload)));
    }
  }

  IncomingBankingPushPayload? consumePendingColdStartDeepLink() {
    final pending = _pendingColdStartDeepLink;
    _pendingColdStartDeepLink = null;
    return pending;
  }

  static String computeDeterministicDeviceId(String token) {
    final digest = sha256.convert(token.codeUnits).toString().substring(0, 20);
    return 'dev_$digest';
  }

  /// Fail-closed audience check (`PRIV-002`):
  /// Financial/banking pushes MUST carry a non-empty `targetUid` that exactly
  /// matches the active authenticated user ID (`expectedUserId`).
  static bool _isAudienceMatch(
    IncomingBankingPushPayload payload,
    String expectedUserId,
  ) {
    final expected = expectedUserId.trim();
    final target = payload.targetUid?.trim();
    if (expected.isEmpty || target == null || target.isEmpty) {
      return false;
    }
    return target == expected;
  }

  /// Registers FCM listeners and device token strictly scoped to `userId`.
  /// If a previous user was active on this device, deactivates their registration first (T16).
  Future<bool> bindAuthenticatedUser(String userId) async {
    if (_activeUserId != null && _activeUserId != userId) {
      await unbindAndDeactivateOnLogout();
    }
    final bindGeneration = ++_sessionGeneration;
    _activeUserId = userId;
    _seenForegroundNotificationIds.clear();

    final granted = await _driver.requestPushPermission();
    if (_sessionGeneration != bindGeneration || _activeUserId != userId) {
      return false;
    }

    await _registeredSub?.cancel();
    if (_sessionGeneration != bindGeneration || _activeUserId != userId) {
      return false;
    }
    _registeredSub = _driver.onRegistered.listen((newToken) {
      if (_sessionGeneration != bindGeneration || _activeUserId != userId) {
        return;
      }
      if (newToken.trim().isNotEmpty) {
        _upsertUserDeviceToken(
          userId: userId,
          token: newToken,
          pushEnabled: granted,
          expectedGeneration: bindGeneration,
        );
      }
    });

    await _driver.registerDevice();
    if (_sessionGeneration != bindGeneration || _activeUserId != userId) {
      return false;
    }

    await _foregroundSub?.cancel();
    if (_sessionGeneration != bindGeneration || _activeUserId != userId) {
      return false;
    }
    _foregroundSub = _driver.onForegroundMessage.listen((payload) {
      if (_sessionGeneration != bindGeneration || _activeUserId != userId) {
        return;
      }
      if (!_isAudienceMatch(payload, userId)) return;
      if (_seenForegroundNotificationIds.contains(payload.notificationId)) {
        return;
      }
      _seenForegroundNotificationIds.add(payload.notificationId);
      if (payload.requiresLedgerRefresh) {
        _triggerLedgerRefresh(userId, payload);
      }
      _foregroundEventsCtrl.add(payload);
      if (_speakSoundbox != null) {
        unawaited(
          maybeSpeakBankingPushAnnouncement(
            payload: payload,
            expectedSessionGeneration: bindGeneration,
            voiceSoundboxEnabled: _voiceSoundboxEnabled,
            hasVerifiedForegroundConsent: _hasVerifiedForegroundConsent,
            isDeviceLocked: _isDeviceLocked,
          ),
        );
      }
    });

    await _openedSub?.cancel();
    if (_sessionGeneration != bindGeneration || _activeUserId != userId) {
      return false;
    }
    _openedSub = _driver.onMessageOpenedApp.listen((payload) {
      if (_sessionGeneration != bindGeneration || _activeUserId != userId) {
        return;
      }
      if (!_isAudienceMatch(payload, userId)) return;
      if (payload.requiresLedgerRefresh) {
        _triggerLedgerRefresh(userId, payload);
      }
      _deepLinkEventsCtrl.add(payload);
    });

    final coldStart = await _driver.getInitialTerminatedMessage();
    if (coldStart != null &&
        _sessionGeneration == bindGeneration &&
        _activeUserId == userId &&
        _isAudienceMatch(coldStart, userId)) {
      if (coldStart.requiresLedgerRefresh) {
        _triggerLedgerRefresh(userId, coldStart);
      }
      _pendingColdStartDeepLink = coldStart;
      _deepLinkEventsCtrl.add(coldStart);
    }

    return granted;
  }

  Future<void> _upsertUserDeviceToken({
    required String userId,
    required String token,
    required bool pushEnabled,
    required int expectedGeneration,
  }) async {
    if (_sessionGeneration != expectedGeneration || _activeUserId != userId) {
      return;
    }
    final devId = computeDeterministicDeviceId(token);
    _activeDeviceId = devId;
    final platformName = switch (defaultTargetPlatform) {
      TargetPlatform.iOS => 'ios',
      _ => 'android',
    };
    await _firestore
        .collection('users')
        .doc(userId)
        .collection('devices')
        .doc(devId)
        .set({
          'deviceId': devId,
          'ownerId': userId,
          'fcmToken': token,
          'platform': platformName,
          'pushEnabled': pushEnabled,
          'updatedAt': Timestamp.fromDate(DateTime.now()),
        }, SetOptions(merge: true));
  }

  /// T16 + BANK-06: Deactivates old FCM token on Firestore FIRST before revoking
  /// local driver registration and clearing the local session, while incrementing
  /// [_sessionGeneration] immediately so any in-flight messages drop cleanly.
  Future<void> unbindAndDeactivateOnLogout() async {
    final logoutGeneration = ++_sessionGeneration;
    final prevUser = _activeUserId;
    final prevDev = _activeDeviceId;
    _pendingColdStartDeepLink = null;
    _seenForegroundNotificationIds.clear();
    _voiceSoundboxEnabled = false;
    _hasVerifiedForegroundConsent = false;
    _isDeviceLocked = false;

    await _registeredSub?.cancel();
    await _foregroundSub?.cancel();
    await _openedSub?.cancel();
    _registeredSub = null;
    _foregroundSub = null;
    _openedSub = null;

    if (prevUser != null && prevDev != null) {
      try {
        await _firestore
            .collection('users')
            .doc(prevUser)
            .collection('devices')
            .doc(prevDev)
            .set({
              'deviceId': prevDev,
              'ownerId': prevUser,
              'pushEnabled': false,
              'loggedOutAt': Timestamp.fromDate(DateTime.now()),
            }, SetOptions(merge: true));
      } catch (_) {}
    }

    await _driver.unregisterDevice();

    if (_sessionGeneration == logoutGeneration) {
      _activeUserId = null;
      _activeDeviceId = null;
    }
  }

  Future<void> dispose() async {
    await unbindAndDeactivateOnLogout();
    if (!_foregroundEventsCtrl.isClosed) {
      await _foregroundEventsCtrl.close();
    }
    if (!_deepLinkEventsCtrl.isClosed) {
      await _deepLinkEventsCtrl.close();
    }
    if (!_ledgerRefreshCtrl.isClosed) {
      await _ledgerRefreshCtrl.close();
    }
  }
}
