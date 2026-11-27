import 'dart:async';
import 'dart:io';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_os/core/error/app_exception.dart';
import 'package:life_os/core/services/android_notification_bridge.dart';
import 'package:life_os/core/services/fcm_banking_messaging_service.dart';
import 'package:life_os/core/services/native_alarm_scheduler_bridge.dart';
import 'package:life_os/core/services/native_app_updater_bridge.dart';
import 'package:life_os/core/services/native_device_calendar_bridge.dart';
import 'package:life_os/core/services/native_home_widget_bridge.dart';
import 'package:life_os/core/services/native_permissions_service.dart';
import 'package:life_os/core/services/native_privacy_screen_bridge.dart';
import 'package:life_os/core/services/native_receipt_picker_bridge.dart';
import 'package:life_os/core/services/native_secure_vault_bridge.dart';
import 'package:life_os/core/services/native_voice_assistant_bridge.dart';
import 'package:life_os/core/services/platform_capability_provider.dart';

class _SlowFakePermissionsDriver implements PermissionsDriver {
  final Completer<AppPermissionsSnapshot> completer =
      Completer<AppPermissionsSnapshot>();
  int requestCalls = 0;

  @override
  bool get isSupportedPlatform => true;

  @override
  Future<AppPermissionsSnapshot> checkAll() async =>
      AppPermissionsSnapshot.allMissing;

  @override
  Future<AppPermissionsSnapshot> requestEssential() {
    requestCalls += 1;
    return completer.future;
  }

  @override
  Future<AppPermissionsSnapshot> requestSingle(LifeOsPermissionKind kind) {
    requestCalls += 1;
    return completer.future;
  }

  @override
  Future<void> openAppSettings() async {}
}

class _SlowFakeReceiptPickerDriver implements ReceiptPickerDriver {
  final Completer<PickedReceiptImage?> completer =
      Completer<PickedReceiptImage?>();
  int callCount = 0;

  @override
  bool get isSupportedPlatform => true;

  @override
  Future<PickedReceiptImage?> pickFromGallery() {
    callCount += 1;
    return completer.future;
  }

  @override
  Future<PickedReceiptImage?> captureFromCamera() {
    callCount += 1;
    return completer.future;
  }
}

class _FakeVoiceDriver implements AdvancedVoiceAssistantDriver {
  final StreamController<VoiceAssistantSignal> _ctrl =
      StreamController<VoiceAssistantSignal>.broadcast();

  void emit(VoiceAssistantSignal signal) {
    if (!_ctrl.isClosed) {
      _ctrl.add(signal);
    }
  }

  Future<void> dispose() => _ctrl.close();

  @override
  bool get isSupportedPlatform => true;

  @override
  Future<String> startListening() async => 'legacy';

  @override
  Future<String> startListeningSession({
    String? sessionToken,
    bool preferSystemDialog = false,
    String engineMode = 'google_service',
    bool forceInlineProbe = false,
  }) async => 'started';

  @override
  Future<void> stopListening() async {}

  @override
  Future<void> cancelListeningSession({String? sessionToken}) async {}

  @override
  Future<bool> openMicrophoneSettings() async => false;

  @override
  Future<VoiceDiagnosticsSnapshot> getDiagnostics() async =>
      const VoiceDiagnosticsSnapshot.fallback(supported: true);

  @override
  Stream<VoiceAssistantSignal> watchSignals() => _ctrl.stream;
}

class _TestFcmDriver implements FcmPlatformDriver {
  String currentToken = 'fcm_tok_w4';
  final StreamController<String> registeredCtrl =
      StreamController<String>.broadcast();
  final StreamController<IncomingBankingPushPayload> foregroundCtrl =
      StreamController<IncomingBankingPushPayload>.broadcast();
  final StreamController<IncomingBankingPushPayload> openedCtrl =
      StreamController<IncomingBankingPushPayload>.broadcast();

  @override
  Future<bool> requestPushPermission() async => true;

  @override
  Future<void> registerDevice() async {
    registeredCtrl.add(currentToken);
  }

  @override
  Future<void> unregisterDevice() async {}

  @override
  Stream<String> get onRegistered => registeredCtrl.stream;

  @override
  Stream<IncomingBankingPushPayload> get onForegroundMessage =>
      foregroundCtrl.stream;

  @override
  Stream<IncomingBankingPushPayload> get onMessageOpenedApp =>
      openedCtrl.stream;

  @override
  Future<IncomingBankingPushPayload?> getInitialTerminatedMessage() async =>
      null;

  Future<void> close() async {
    await registeredCtrl.close();
    await foregroundCtrl.close();
    await openedCtrl.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    NativePermissionsService.setDriverOverride(null);
    NativeReceiptPickerBridge.setDriverOverride(null);
    NativeVoiceAssistantBridge.setDriverOverride(null);
    NativePrivacyScreenBridge.setDriverOverride(null);
    NativeAlarmSchedulerBridge.instance.resetDebugCounters();

    for (final channelName in const <String>[
      'vn.lifeos.app/permissions',
      'vn.lifeos.app/bank_listener_methods',
      'vn.lifeos.app/home_widgets',
      'vn.lifeos.app/alarm_scheduler',
      'vn.lifeos.app/device_calendar',
      'vn.lifeos.app/receipt_picker',
      'vn.lifeos.app/app_updater',
      'vn.lifeos.app/privacy_screen',
    ]) {
      messenger.setMockMethodCallHandler(MethodChannel(channelName), null);
    }
    messenger.setMockStreamHandler(
      const EventChannel('vn.lifeos.app/bank_listener_events'),
      null,
    );
  });

  group('X07.01 Permission Coordinator Matrix & Anti-Nag Policy', () {
    test('Matrix covers all required features and enforces flavor scoping', () {
      final playMatrix = NativePermissionsService.matrixForFlavor('play');
      final githubMatrix = NativePermissionsService.matrixForFlavor('github');

      final playKeys = playMatrix.map((e) => e.permissionKey).toSet();
      final githubKeys = githubMatrix.map((e) => e.permissionKey).toSet();

      expect(
        playKeys,
        containsAll(<String>[
          'microphone',
          'bankNotificationListener',
          'notifications',
          'calendar',
          'exactAlarm',
          'receipt_picker',
        ]),
      );
      expect(playKeys.contains('install_packages'), isFalse);
      expect(playKeys.contains('batteryUnrestricted'), isFalse);

      expect(
        githubKeys,
        containsAll(<String>[
          'microphone',
          'bankNotificationListener',
          'notifications',
          'calendar',
          'exactAlarm',
          'batteryUnrestricted',
          'receipt_picker',
          'install_packages',
        ]),
      );

      for (final spec in kLifeOsPermissionCoordinatorMatrix) {
        expect(spec.purposeVi.trim(), isNotEmpty);
        expect(spec.fallbackBehaviorVi.trim(), isNotEmpty);
        expect(spec.revocationHandlingVi.trim(), isNotEmpty);
      }

      expect(
        NativePermissionsService.resolveRevocationFallback(
          'microphone',
        )?.fallbackBehaviorVi,
        isNotEmpty,
      );
    });

    test(
      'MethodChannelPermissionsDriver never fakes granted on iOS, MissingPluginException, or malformed payloads',
      () async {
        const driver = MethodChannelPermissionsDriver();

        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        expect(driver.isSupportedPlatform, isFalse);
        expect(await driver.checkAll(), AppPermissionsSnapshot.allMissing);
        expect(
          await driver.requestEssential(),
          AppPermissionsSnapshot.allMissing,
        );
        expect(
          await driver.requestSingle(LifeOsPermissionKind.microphone),
          AppPermissionsSnapshot.allMissing,
        );

        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        // No mock handler -> MissingPluginException -> must return allMissing!
        expect(await driver.checkAll(), AppPermissionsSnapshot.allMissing);
        expect(
          await driver.requestEssential(),
          AppPermissionsSnapshot.allMissing,
        );

        // Malformed map value types -> strict `== true` parsing returns false.
        messenger.setMockMethodCallHandler(
          const MethodChannel('vn.lifeos.app/permissions'),
          (call) async => <String, dynamic>{
            'notifications': 'true',
            'microphone': 1,
            'calendar': true,
            'exactAlarm': null,
            'batteryUnrestricted': <String>[],
            'bankNotificationListener': false,
          },
        );
        final parsed = await driver.checkAll();
        expect(parsed.notifications, isFalse);
        expect(parsed.microphone, isFalse);
        expect(parsed.calendar, isTrue);
        expect(parsed.exactAlarm, isFalse);
        expect(parsed.batteryUnrestricted, isFalse);
        expect(parsed.bankNotificationListener, isFalse);
      },
    );

    test(
      'Concurrent permission requests coalesce and anti-nag cooldown suppresses loops until session switch',
      () async {
        final slowDriver = _SlowFakePermissionsDriver();
        NativePermissionsService.setDriverOverride(slowDriver);

        final f1 = NativePermissionsService.instance.requestEssential();
        final f2 = NativePermissionsService.instance.requestEssential();
        expect(slowDriver.requestCalls, 1);

        slowDriver.completer.complete(
          const AppPermissionsSnapshot(
            notifications: true,
            microphone: true,
            calendar: false,
            exactAlarm: false,
            batteryUnrestricted: false,
            bankNotificationListener: false,
          ),
        );
        final res = await Future.wait(<Future<AppPermissionsSnapshot>>[f1, f2]);
        expect(res[0].microphone, isTrue);
        expect(res[1].microphone, isTrue);

        // Anti-nag guard: 1 auto prompt per session & 24h cooldown on dismiss.
        final t0 = DateTime.utc(2026, 11, 27, 10, 0);
        expect(
          NativePermissionsService.instance.canAutoPrompt(
            'voice_mic',
            isGranted: false,
            now: t0,
          ),
          isTrue,
        );
        NativePermissionsService.instance.recordPromptDismissed(
          'voice_mic',
          now: t0,
        );
        expect(
          NativePermissionsService.instance.canAutoPrompt(
            'voice_mic',
            isGranted: false,
            now: t0.add(const Duration(hours: 2)),
          ),
          isFalse,
        );

        // Switching user session resets session auto-prompt flags cleanly.
        NativePermissionsService.instance.beginSession('user_b');
        expect(
          NativePermissionsService.instance.canAutoPrompt(
            'voice_mic',
            isGranted: false,
            now: t0.add(const Duration(hours: 2)),
          ),
          isTrue,
        );
      },
    );
  });

  group('X07.02 Native Bridge Contract, Validation & Session Detach Guards', () {
    test(
      'AndroidNotificationBridge is honest on battery check, rejects invalid ACK keys, and enforces EventChannel session guard',
      () async {
        final bridge = AndroidNotificationBridge();
        bridge.debugForceAndroidPlatformForTest = false;
        expect(await bridge.isBatteryOptimizationIgnored(), isFalse);
        expect(await bridge.isNotificationAccessGranted(), isFalse);

        bridge.debugForceAndroidPlatformForTest = true;
        // MissingPluginException -> returns false honestly (never true!)
        expect(await bridge.isBatteryOptimizationIgnored(), isFalse);

        final invokedMethods = <String>[];
        messenger.setMockMethodCallHandler(
          const MethodChannel('vn.lifeos.app/bank_listener_methods'),
          (call) async {
            invokedMethods.add(call.method);
            if (call.method == 'drainQueuedNotifications') {
              return <dynamic>[
                'malformed_string_entry',
                123,
                <Object?, Object?>{
                  'notificationKey': 'k1',
                  'packageName': 'vn.com.techcombank.bb.app',
                  'amountMinor': 50000,
                },
              ];
            }
            if (call.method == 'clearBankSignalQueue') return 1;
            return null;
          },
        );

        await bridge.acknowledgeQueuedNotification('');
        await bridge.acknowledgeQueuedNotification('   ');
        await bridge.acknowledgeQueuedNotification('bad\u0000key');
        expect(invokedMethods, isEmpty);

        final drained = await bridge.drainQueuedBackgroundNotifications();
        expect(drained.length, 1);
        expect(drained.single['notificationKey'], 'k1');

        // EventChannel stream with session generation guard on logout/switch.
        final emitted = <Map<String, dynamic>>[];
        MockStreamHandlerEventSink? mockEventSink;
        messenger.setMockStreamHandler(
          const EventChannel('vn.lifeos.app/bank_listener_events'),
          MockStreamHandler.inline(
            onListen: (arguments, events) {
              mockEventSink = events;
            },
            onCancel: (arguments) {
              mockEventSink = null;
            },
          ),
        );

        final sub = bridge.watchIncomingBankNotifications().listen(emitted.add);
        await Future<void>.delayed(Duration.zero);
        expect(mockEventSink, isNotNull);

        mockEventSink!.success(<String, dynamic>{
          'notificationKey': 'ev_user_a',
          'packageName': 'com.vcb',
        });
        await Future<void>.delayed(Duration.zero);
        expect(emitted.length, 1);

        // User signs out -> session invalidated -> late native event MUST be dropped!
        await bridge.clearAllQueuedNotifications();
        mockEventSink!.success(<String, dynamic>{
          'notificationKey': 'stale_ev_user_a',
          'packageName': 'com.vcb',
        });
        await Future<void>.delayed(Duration.zero);
        expect(emitted.length, 1);
        await sub.cancel();
      },
    );

    test(
      'NativeHomeWidgetBridge validates widget kinds, clamps payloads, rejects stale async drains after sign-out, and disposes cleanly',
      () async {
        final cmd = QueuedHomeWidgetCommand.fromMap(<String, dynamic>{
          'id': 'c1',
          'amountMinor': -500,
          'memberCount': 99,
          'createdAtEpochMs': -1,
        });
        expect(cmd.amountMinor, 0);
        expect(cmd.memberCount, 20);
        expect(cmd.createdAtEpochMs, 0);

        final bridge = NativeHomeWidgetBridge();
        bridge.setDebugForceAndroidPlatformForTest(true);

        final pinCalls = <String>[];
        final drainCompleter = Completer<List<dynamic>>();
        messenger.setMockMethodCallHandler(
          const MethodChannel('vn.lifeos.app/home_widgets'),
          (call) async {
            if (call.method == 'requestPinWidget') {
              pinCalls.add((call.arguments as Map)['widgetKind'] as String);
              return true;
            }
            if (call.method == 'drainQueuedWidgetCommands') {
              return drainCompleter.future;
            }
            return null;
          },
        );

        expect(await bridge.requestPinWidget('invalid_widget'), isFalse);
        expect(pinCalls, isEmpty);
        expect(await bridge.requestPinWidget('wealth'), isTrue);
        expect(pinCalls, <String>['wealth']);

        await bridge.syncWidgets(
          netWorth: '10M',
          monthlyIncome: '5M',
          monthlyExpense: '2M',
          todayExpense: '100K',
          safeDaily: '200K',
          wealthBadge: 'OK',
          groupTitle: 'G',
          groupStatus: 'S',
          runwayLabel: 'R',
          dailyUsedPct: 999,
          groupMemberCount: 1,
        );
        expect(bridge.debugLastSyncedPayload?['dailyUsedPct'], 100);
        expect(bridge.debugLastSyncedPayload?['groupMemberCount'], 2);

        // Concurrent/stale session guard during async drain:
        final drainFuture = bridge.drainQueuedWidgetCommands();
        await bridge.clearWidgetsOnSignOut();
        drainCompleter.complete(<dynamic>[
          <String, dynamic>{'id': 'stale_cmd', 'commandText': 'an 50k'},
        ]);
        expect(await drainFuture, isEmpty);

        bridge.dispose();
        expect(await bridge.consumePendingWidgetAction(), isNull);
      },
    );

    test(
      'NativeAlarmSchedulerBridge handles MissingPluginException honestly, validates eventId, handles malformed native returns, and guards session switch',
      () async {
        final bridge = NativeAlarmSchedulerBridge.instance;
        bridge.setDebugForceAndroidPlatformForTest(false);
        expect(
          (await bridge.getBackgroundReadiness()).isFullyOptimized,
          isFalse,
        );
        expect(await bridge.canScheduleExactAlarms(), isFalse);
        expect(await bridge.requestNotificationPermission(), isFalse);

        bridge.setDebugForceAndroidPlatformForTest(true);
        // No mock handler (MissingPluginException) -> honest false/allMissing
        expect(
          (await bridge.getBackgroundReadiness()).notificationsGranted,
          isFalse,
        );
        expect(await bridge.canScheduleExactAlarms(), isFalse);

        await expectLater(
          () => bridge.scheduleEventAlarm(
            eventId: '../bad_id',
            title: 'T',
            subtitle: 'S',
            eventStartsAt: DateTime.now().add(const Duration(minutes: 5)),
            minutesBefore: 1,
            fullScreen: false,
          ),
          throwsArgumentError,
        );

        final getAlarmCompleter = Completer<dynamic>();
        messenger.setMockMethodCallHandler(
          const MethodChannel('vn.lifeos.app/alarm_scheduler'),
          (call) async {
            if (call.method == 'scheduleAlarm') {
              // Malformed bool instead of Map should not throw TypeError!
              return true;
            }
            if (call.method == 'getScheduledAlarm') {
              return getAlarmCompleter.future;
            }
            return null;
          },
        );

        final info = await bridge.scheduleEventAlarm(
          eventId: 'evt_ok_1',
          title: 'Hop',
          subtitle: 'Sub',
          eventStartsAt: DateTime.now().add(const Duration(minutes: 10)),
          minutesBefore: 5,
          fullScreen: false,
        );
        expect(info.eventId, 'evt_ok_1');

        final pendingRead = bridge.getScheduledAlarm('evt_ok_1');
        bridge.invalidateSession();
        getAlarmCompleter.complete(<String, dynamic>{
          'eventId': 'evt_ok_1',
          'triggerAtEpochMs': DateTime.now().millisecondsSinceEpoch + 600000,
        });
        expect(await pendingRead, isNull);
      },
    );

    test(
      'NativeDeviceCalendarBridge validates event inputs and handles inverted windows & channel errors',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        var channelCalls = 0;
        messenger.setMockMethodCallHandler(
          const MethodChannel('vn.lifeos.app/device_calendar'),
          (call) async {
            channelCalls += 1;
            if (call.method == 'listEvents') {
              return <dynamic>['corrupt_item', 42];
            }
            return null;
          },
        );

        final now = DateTime(2026, 11, 27, 10, 0);
        // Inverted window -> returns empty without invoking native channel.
        final inverted = await NativeDeviceCalendarBridge.instance.listEvents(
          windowStart: now.add(const Duration(hours: 2)),
          windowEnd: now,
        );
        expect(inverted, isEmpty);
        expect(channelCalls, 0);

        // Blank title / invalid time range / non-positive ID -> ignored before channel.
        expect(
          await NativeDeviceCalendarBridge.instance.upsertEvent(
            title: '   ',
            startsAt: now,
            endsAt: now.add(const Duration(hours: 1)),
          ),
          isNull,
        );
        expect(
          await NativeDeviceCalendarBridge.instance.upsertEvent(
            title: 'Valid',
            startsAt: now.add(const Duration(hours: 1)),
            endsAt: now,
          ),
          isNull,
        );
        expect(
          await NativeDeviceCalendarBridge.instance.deleteEvent(0),
          isFalse,
        );
        expect(channelCalls, 0);

        // Malformed list items from native are filtered safely.
        final validWin = await NativeDeviceCalendarBridge.instance.listEvents(
          windowStart: now,
          windowEnd: now.add(const Duration(hours: 1)),
        );
        expect(validWin, isEmpty);
        expect(channelCalls, 1);
      },
    );

    test(
      'NativeReceiptPickerBridge sanitizes paths/sizes, deduplicates concurrent picks, and cancels across session switch',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        const bridge = NativeReceiptPickerBridge();

        messenger.setMockMethodCallHandler(
          const MethodChannel('vn.lifeos.app/receipt_picker'),
          (call) async => <String, dynamic>{
            'filePath': '/data/user/0/vn.lifeos/cache/../../etc/passwd',
            'fileName': '../evil.jpg',
            'sizeBytes': -10,
          },
        );
        expect(await bridge.pickFromGallery(), isNull);

        messenger.setMockMethodCallHandler(
          const MethodChannel('vn.lifeos.app/receipt_picker'),
          (call) async => <String, dynamic>{
            'filePath': '/data/user/0/vn.lifeos/cache/receipt_captures/r1.jpg',
            'fileName': 'dir/unsafe.jpg',
            'sizeBytes': -5,
          },
        );
        final sanitized = await bridge.captureFromCamera();
        expect(sanitized, isNotNull);
        expect(sanitized!.fileName, 'receipt.jpg');
        expect(sanitized.sizeBytes, 0);

        // Concurrent call lock + session switch guard:
        final slowDriver = _SlowFakeReceiptPickerDriver();
        NativeReceiptPickerBridge.setDriverOverride(slowDriver);
        final p1 = bridge.pickFromGallery();
        final p2 = bridge.pickFromGallery();
        expect(slowDriver.callCount, 1);

        NativeReceiptPickerBridge.invalidateSession();
        slowDriver.completer.complete(
          const PickedReceiptImage(
            filePath: '/cache/r.jpg',
            fileName: 'r.jpg',
            sizeBytes: 100,
          ),
        );
        expect(await p1, isNull);
        expect(await p2, isNull);
      },
    );

    test(
      'NativeAppUpdaterBridge blocks play OTA, rejects path traversal/bad URLs, and sanitizes export filenames',
      () async {
        const playBridge = NativeAppUpdaterBridge(
          fixedDistributionFlavor: 'play',
          fixedGitHubOtaEnabled: false,
          forceAndroidPlatformForTest: true,
        );
        final playVerify = await playBridge.verifyApkSignature(
          '/cache/ota_updates/app.apk',
        );
        expect(playVerify.errorCode, 'OTA_DISABLED_PLAY_FLAVOR');

        await expectLater(
          () => playBridge.installApk('/cache/ota_updates/app.apk'),
          throwsA(
            isA<AppException>().having(
              (e) => e.code,
              'code',
              'OTA_DISABLED_PLAY_FLAVOR',
            ),
          ),
        );

        const ghBridge = NativeAppUpdaterBridge(
          fixedDistributionFlavor: 'github',
          fixedGitHubOtaEnabled: true,
          forceAndroidPlatformForTest: true,
        );
        final badPath = await ghBridge.verifyApkSignature(
          '/cache/ota_updates/../../evil.apk',
        );
        expect(badPath.errorCode, 'INVALID_PATH');
        expect(
          (await ghBridge.verifyApkSignature('notes.txt')).errorCode,
          'INVALID_PATH',
        );

        expect(
          await ghBridge.openExternalUrl('http://192.168.1.29/a'),
          isFalse,
        );
        expect(await ghBridge.openExternalUrl('file:///etc/passwd'), isFalse);
        expect(await ghBridge.openExternalUrl('intent://foo'), isFalse);
        expect(
          NativeAppUpdaterBridge.isValidExternalHttpsUrl(
            'https://github.com/LifeOS/app/releases',
          ),
          isTrue,
        );

        expect(
          NativeAppUpdaterBridge.sanitizeExportFileName('../../bad.csv'),
          'SaoKe_LifeOS.csv',
        );
        expect(
          NativeAppUpdaterBridge.sanitizeExportFileName('sub/export.csv'),
          'SaoKe_LifeOS.csv',
        );
        expect(
          NativeAppUpdaterBridge.sanitizeExportFileName('SaoKe_T11.csv'),
          'SaoKe_T11.csv',
        );
      },
    );

    test(
      'NativeVoiceAssistantBridge, NativePrivacyScreenBridge, NativeSecureVaultBridge & FcmBankingMessagingService enforce session detach',
      () async {
        // Voice session invalidation drops late signal stream emissions.
        final voiceDriver = _FakeVoiceDriver();
        addTearDown(voiceDriver.dispose);
        NativeVoiceAssistantBridge.setDriverOverride(voiceDriver);
        const voiceBridge = NativeVoiceAssistantBridge();
        final voiceEvents = <VoiceAssistantSignal>[];
        final vSub = voiceBridge
            .watchSignals(sessionToken: 's1')
            .listen(voiceEvents.add);

        voiceDriver.emit(
          const VoiceTranscriptSignal(
            text: 'ca phe',
            isFinal: false,
            sessionToken: 's1',
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(voiceEvents.length, 1);

        NativeVoiceAssistantBridge.invalidateSession();
        voiceDriver.emit(
          const VoiceTranscriptSignal(
            text: 'stale utterance',
            isFinal: true,
            sessionToken: 's1',
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(voiceEvents.length, 1);
        await vSub.cancel();

        // Privacy screen returns false honestly on unsupported & resets on invalidateSession.
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        expect(
          await NativePrivacyScreenBridge.instance.setPrivacyScreenEnabled(
            true,
          ),
          isFalse,
        );
        expect(
          NativePrivacyScreenBridge.instance.isPrivacyScreenEnabled,
          isFalse,
        );

        // FCM dispose closes controllers cleanly after unbind.
        final fcmDriver = _TestFcmDriver();
        addTearDown(fcmDriver.close);
        final fcm = FcmBankingMessagingService(
          firestore: FakeFirebaseFirestore(),
          driver: fcmDriver,
        );
        await fcm.bindAuthenticatedUser('uid_w4');
        await fcm.dispose();

        // SecureVault missing plugin on iOS reports non-hardware-backed truthfully.
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        expect(
          NativeSecureVaultBridge.instance.platformCapability.isHardwareBacked,
          isFalse,
        );
      },
    );
  });

  group('X07.05 PlatformCapabilityProvider Honesty', () {
    test(
      'Reports true capabilities for Android play, Android github, Web, and iOS without faking unsupported features',
      () {
        final provider = PlatformCapabilityProvider.instance;

        final playCaps = provider.resolve(
          platform: LifeOsRuntimePlatform.android,
          flavor: LifeOsDistributionFlavor.play,
        );
        expect(playCaps.bankNotificationListener.isSupported, isTrue);
        expect(playCaps.hardwareSecureVault.isSupported, isTrue);
        expect(
          playCaps.inAppOtaUpdater.availability,
          PlatformCapabilityAvailability.flavorDisabled,
        );
        expect(playCaps.inAppOtaUpdater.isSupported, isFalse);

        final ghCaps = provider.resolve(
          platform: LifeOsRuntimePlatform.android,
          flavor: LifeOsDistributionFlavor.github,
        );
        expect(
          ghCaps.inAppOtaUpdater.availability,
          PlatformCapabilityAvailability.available,
        );
        expect(ghCaps.inAppOtaUpdater.isSupported, isTrue);

        for (final pair in <(LifeOsRuntimePlatform, LifeOsDistributionFlavor)>[
          (LifeOsRuntimePlatform.web, LifeOsDistributionFlavor.web),
          (LifeOsRuntimePlatform.ios, LifeOsDistributionFlavor.appStore),
        ]) {
          final snap = provider.resolve(platform: pair.$1, flavor: pair.$2);
          expect(snap.bankNotificationListener.isSupported, isFalse);
          expect(snap.hardwareSecureVault.isSupported, isFalse);
          expect(snap.offlineOnDeviceAsr.isSupported, isFalse);
          expect(snap.exactAlarms.isSupported, isFalse);
          expect(snap.inAppOtaUpdater.isSupported, isFalse);
          expect(snap.homeScreenWidgets.isSupported, isFalse);
          expect(snap.flagSecurePrivacyScreen.isSupported, isFalse);
          expect(snap.deviceCalendarSync.isSupported, isFalse);
          expect(snap.receiptPickerAndCamera.isSupported, isFalse);
          expect(snap.fcmPushMessaging.isSupported, isTrue);
        }
      },
    );
  });

  group('X07.04 Static Manifests, Exported Flags & Build Variants Matrix', () {
    test(
      'Android manifests comply with Play/GitHub split, strict exported bounds, and no SMS/CallLog permissions',
      () {
        final mainManifest = File(
          'android/app/src/main/AndroidManifest.xml',
        ).readAsStringSync();
        final playManifest = File(
          'android/app/src/play/AndroidManifest.xml',
        ).readAsStringSync();
        final githubManifest = File(
          'android/app/src/github/AndroidManifest.xml',
        ).readAsStringSync();
        final debugManifest = File(
          'android/app/src/debug/AndroidManifest.xml',
        ).readAsStringSync();
        final profileManifest = File(
          'android/app/src/profile/AndroidManifest.xml',
        ).readAsStringSync();

        for (final content in <String>[
          mainManifest,
          playManifest,
          githubManifest,
          debugManifest,
          profileManifest,
        ]) {
          expect(content, isNot(contains('android.permission.READ_SMS')));
          expect(content, isNot(contains('android.permission.RECEIVE_SMS')));
          expect(content, isNot(contains('android.permission.SEND_SMS')));
          expect(content, isNot(contains('android.permission.READ_CALL_LOG')));
          expect(
            content,
            isNot(contains('android.permission.MANAGE_EXTERNAL_STORAGE')),
          );
          expect(
            content,
            isNot(contains('android:usesCleartextTraffic="true"')),
          );
        }

        // Play flavor strips sensitive/OTA permissions.
        expect(
          playManifest,
          contains(
            'android:name="android.permission.REQUEST_INSTALL_PACKAGES" tools:node="remove"',
          ),
        );
        expect(
          playManifest,
          contains(
            'android:name="android.permission.USE_EXACT_ALARM" tools:node="remove"',
          ),
        );
        expect(
          playManifest,
          contains(
            'android:name="android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS" tools:node="remove"',
          ),
        );

        // Internal receivers & overlays must stay android:exported="false".
        expect(
          RegExp(
            r'<receiver[^>]*\.LifeOsBootAlarmReceiver[^>]*android:exported="false"',
            dotAll: true,
          ).hasMatch(mainManifest),
          isTrue,
        );
        expect(
          RegExp(
            r'<receiver[^>]*\.LifeOsAlarmReceiver[^>]*android:exported="false"',
            dotAll: true,
          ).hasMatch(mainManifest),
          isTrue,
        );
        expect(
          RegExp(
            r'<receiver[^>]*\.LifeOsWidgetActionReceiver[^>]*android:exported="false"',
            dotAll: true,
          ).hasMatch(mainManifest),
          isTrue,
        );
        expect(
          RegExp(
            r'<activity[^>]*\.LifeOsWidgetQuickOverlayActivity[^>]*android:exported="false"',
            dotAll: true,
          ).hasMatch(mainManifest),
          isTrue,
        );

        // NotificationListener requires OS permission BIND_NOTIFICATION_LISTENER_SERVICE.
        expect(
          mainManifest,
          contains(
            'android:permission="android.permission.BIND_NOTIFICATION_LISTENER_SERVICE"',
          ),
        );
      },
    );

    test(
      'Network security config disables cleartext on release/main and removes hardcoded LAN IP',
      () {
        final mainNetSec = File(
          'android/app/src/main/res/xml/network_security_config.xml',
        ).readAsStringSync();
        final debugNetSec = File(
          'android/app/src/debug/res/xml/network_security_config.xml',
        ).readAsStringSync();

        expect(mainNetSec, contains('cleartextTrafficPermitted="false"'));
        expect(mainNetSec, isNot(contains('cleartextTrafficPermitted="true"')));
        expect(mainNetSec, isNot(contains('192.168.')));

        expect(debugNetSec, contains('127.0.0.1'));
        expect(debugNetSec, contains('localhost'));
        expect(debugNetSec, contains('10.0.2.2'));
        expect(debugNetSec, isNot(contains('192.168.')));
      },
    );

    test(
      'Gradle, CMake 16KB alignment, ProGuard, and DEVICE_MATRIX.md documentation meet W4 contract',
      () {
        final gradle = File('android/app/build.gradle.kts').readAsStringSync();
        final cmake = File(
          'android/app/src/main/cpp/CMakeLists.txt',
        ).readAsStringSync();
        final proguard = File(
          'android/app/proguard-rules.pro',
        ).readAsStringSync();
        final deviceMatrix = File(
          'docs/upgrade_v2/DEVICE_MATRIX.md',
        ).readAsStringSync();

        expect(gradle, contains('DISTRIBUTION_FLAVOR'));
        expect(gradle, contains('ENABLE_GITHUB_OTA'));
        expect(gradle, contains('isMinifyEnabled = true'));
        expect(gradle, contains('isShrinkResources = true'));
        expect(cmake, contains('max-page-size=16384'));
        expect(proguard, contains('vn.lifeos.app.life_os.**'));

        expect(deviceMatrix, contains('vn.lifeos.app/secure_vault'));
        expect(deviceMatrix, contains('vn.lifeos.app/alarm_scheduler'));
        expect(deviceMatrix, contains('Permission Coordinator Matrix'));
        expect(deviceMatrix, contains('NOT RUN'));
      },
    );
  });
}
