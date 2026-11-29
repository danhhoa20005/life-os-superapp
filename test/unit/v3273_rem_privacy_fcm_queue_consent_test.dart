import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_os/core/error/app_exception.dart';
import 'package:life_os/core/services/android_notification_bridge.dart';
import 'package:life_os/core/services/fcm_banking_messaging_service.dart';
import 'package:life_os/core/services/native_secure_vault_bridge.dart';
import 'package:life_os/features/notifications/data/repositories/notifications_repository_impl.dart';

class _TestFcmDriver implements FcmPlatformDriver {
  String currentToken = 'fcm_tok_priv002';
  bool permissionGranted = true;
  IncomingBankingPushPayload? coldStartMessage;
  final StreamController<String> registeredCtrl =
      StreamController<String>.broadcast();
  final StreamController<IncomingBankingPushPayload> foregroundCtrl =
      StreamController<IncomingBankingPushPayload>.broadcast();
  final StreamController<IncomingBankingPushPayload> openedAppCtrl =
      StreamController<IncomingBankingPushPayload>.broadcast();

  @override
  Future<bool> requestPushPermission() async => permissionGranted;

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
      openedAppCtrl.stream;

  @override
  Future<IncomingBankingPushPayload?> getInitialTerminatedMessage() async {
    final msg = coldStartMessage;
    coldStartMessage = null;
    return msg;
  }

  Future<void> dispose() async {
    await registeredCtrl.close();
    await foregroundCtrl.close();
    await openedAppCtrl.close();
  }
}

class _RecordingAndroidNotificationBridge extends AndroidNotificationBridge {
  final List<String> timeline;

  _RecordingAndroidNotificationBridge(this.timeline);

  @override
  Future<void> syncConsentConfig({
    required bool enabled,
    required List<String> allowedPackages,
    bool? voiceSoundboxEnabled,
    String? ownerUid,
    int? sessionGeneration,
    int? consentVersion,
  }) async {
    timeline.add(
      'bridge:syncConsentConfig:enabled=$enabled:owner=$ownerUid:soundbox=$voiceSoundboxEnabled',
    );
    await super.syncConsentConfig(
      enabled: enabled,
      allowedPackages: allowedPackages,
      voiceSoundboxEnabled: voiceSoundboxEnabled,
      ownerUid: ownerUid,
      sessionGeneration: sessionGeneration,
      consentVersion: consentVersion,
    );
  }

  @override
  Future<bool> clearAllQueuedNotifications({
    String? ownerUid,
    int? sessionGeneration,
    int? consentVersion,
  }) async {
    timeline.add('bridge:clearAllQueuedNotifications:owner=$ownerUid');
    return super.clearAllQueuedNotifications(
      ownerUid: ownerUid,
      sessionGeneration: sessionGeneration,
      consentVersion: consentVersion,
    );
  }
}

// ignore: subtype_of_sealed_class
class _SpyWriteBatch extends Fake implements WriteBatch {
  final WriteBatch _inner;
  final List<int> _committedBatchSizes;
  final List<String> _timeline;
  final Object? Function()? _commitErrorFactory;
  int _ops = 0;

  _SpyWriteBatch(
    this._inner,
    this._committedBatchSizes,
    this._timeline,
    this._commitErrorFactory,
  );

  @override
  void set<T>(DocumentReference<T> document, T data, [SetOptions? options]) {
    _ops += 1;
    _inner.set<T>(document, data, options);
  }

  @override
  void update<T>(DocumentReference<T> document, T data) {
    _ops += 1;
    _inner.update<T>(document, data);
  }

  @override
  void delete(DocumentReference<Object?> document) {
    _ops += 1;
    _inner.delete(document);
  }

  @override
  Future<void> commit() async {
    _timeline.add('firestore:batch_commit:ops=$_ops');
    final err = _commitErrorFactory?.call();
    if (err != null) {
      throw err;
    }
    _committedBatchSizes.add(_ops);
    await _inner.commit();
  }
}

// ignore: subtype_of_sealed_class
class _SpyBatchFirestore extends Fake implements FirebaseFirestore {
  final FakeFirebaseFirestore _inner;
  final List<int> committedBatchSizes = <int>[];
  final List<String> timeline;
  Object? Function()? commitErrorFactory;

  _SpyBatchFirestore(
    this._inner, {
    List<String>? timeline,
    this.commitErrorFactory,
  }) : timeline = timeline ?? <String>[];

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    timeline.add('firestore:collection:$collectionPath');
    return _inner.collection(collectionPath);
  }

  @override
  WriteBatch batch() => _SpyWriteBatch(
    _inner.batch(),
    committedBatchSizes,
    timeline,
    commitErrorFactory,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() async {
    await NativeSecureVaultBridge.instance.clearAllSecrets();
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(
      const MethodChannel('vn.lifeos.app/bank_listener_methods'),
      null,
    );
    messenger.setMockStreamHandler(
      const EventChannel('vn.lifeos.app/bank_listener_events'),
      null,
    );
    await NativeSecureVaultBridge.instance.clearAllSecrets();
  });

  group('PRIV-002: Fail-Closed FCM Audience Match & Soundbox Guard', () {
    test(
      'Null, empty, whitespace, and mismatched targetUid are dropped across foreground, opened-app, cold-start, and Soundbox; matching targetUid succeeds',
      () async {
        final db = FakeFirebaseFirestore();
        final driver = _TestFcmDriver();
        addTearDown(driver.dispose);

        final spoken = <String>[];
        final ledgerRefreshes = <String>[];
        final fgReceived = <IncomingBankingPushPayload>[];
        final dlReceived = <IncomingBankingPushPayload>[];

        final fcm = FcmBankingMessagingService(
          firestore: db,
          driver: driver,
          speakSoundbox: (msg) async => spoken.add(msg),
          onLedgerRefreshRequested: (uid, payload) =>
              ledgerRefreshes.add('$uid:${payload.notificationId}'),
        );
        final subFg = fcm.foregroundNotifications.listen(fgReceived.add);
        final subDl = fcm.deepLinkRequests.listen(dlReceived.add);
        addTearDown(subFg.cancel);
        addTearDown(subDl.cancel);

        // Cold-start message missing targetUid MUST be rejected fail-closed!
        driver.coldStartMessage = const IncomingBankingPushPayload(
          notificationId: 'cold_null_uid',
          transactionId: 'tx_cold_null',
          walletId: 'w_1',
          connectionId: 'c_1',
          direction: 'credit',
          verificationStatus: 'VERIFIED',
          title: 'Tiền về',
          body: '+100.000đ',
          openedFromSystemTray: true,
          targetUid: null,
        );

        await fcm.bindAuthenticatedUser('user_a');
        fcm.updateSoundboxPolicy(
          voiceSoundboxEnabled: true,
          hasVerifiedForegroundConsent: true,
          isDeviceLocked: false,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(fcm.consumePendingColdStartDeepLink(), isNull);
        expect(dlReceived, isEmpty);
        expect(ledgerRefreshes, isEmpty);

        // Foreground & opened-app pushes with null / empty / whitespace / mismatched targetUid
        for (final badUid in <String?>[null, '', '   ', 'user_b', 'user_a_2']) {
          final suffix = badUid == null ? 'null' : 'v_${badUid.trim()}';
          final fgBad = IncomingBankingPushPayload(
            notificationId: 'fg_bad_$suffix',
            transactionId: 'tx_bad_$suffix',
            walletId: 'w_1',
            connectionId: 'c_1',
            direction: 'credit',
            verificationStatus: 'VERIFIED',
            title: 'Biến động',
            body: '+500.000đ',
            openedFromSystemTray: false,
            targetUid: badUid,
            amountMinor: 500000,
          );
          final openBad = IncomingBankingPushPayload(
            notificationId: 'open_bad_$suffix',
            transactionId: '',
            walletId: 'w_1',
            connectionId: 'c_1',
            direction: 'credit',
            verificationStatus: 'VERIFIED',
            title: 'Biến động',
            body: '',
            openedFromSystemTray: true,
            targetUid: badUid,
            privacyMode: 'neutral',
          );
          driver.foregroundCtrl.add(fgBad);
          driver.openedAppCtrl.add(openBad);

          // Direct Soundbox call with standard privacyMode + missing/mismatched targetUid MUST fail closed!
          expect(
            await fcm.maybeSpeakBankingPushAnnouncement(
              payload: fgBad,
              expectedSessionGeneration: fcm.sessionGeneration,
              voiceSoundboxEnabled: true,
              hasVerifiedForegroundConsent: true,
              isDeviceLocked: false,
            ),
            isFalse,
          );
        }

        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(fgReceived, isEmpty);
        expect(dlReceived, isEmpty);
        expect(ledgerRefreshes, isEmpty);
        expect(spoken, isEmpty);

        // Matching targetUid succeeds cleanly across foreground, opened-app & Soundbox
        const fgValid = IncomingBankingPushPayload(
          notificationId: 'fg_valid_a',
          transactionId: 'tx_valid_a',
          walletId: 'w_vcb',
          connectionId: 'conn_vcb',
          direction: 'credit',
          verificationStatus: 'VERIFIED',
          title: 'Vietcombank',
          body: '+250.000 đ',
          openedFromSystemTray: false,
          targetUid: 'user_a',
          amountMinor: 250000,
          bankName: 'Vietcombank',
        );
        driver.foregroundCtrl.add(fgValid);
        driver.openedAppCtrl.add(
          const IncomingBankingPushPayload(
            notificationId: 'open_valid_a',
            transactionId: 'tx_open_valid_a',
            walletId: 'w_vcb',
            connectionId: 'conn_vcb',
            direction: 'credit',
            verificationStatus: 'VERIFIED',
            title: 'Vietcombank',
            body: '+250.000 đ',
            openedFromSystemTray: true,
            targetUid: ' user_a ',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(fgReceived.map((e) => e.notificationId), ['fg_valid_a']);
        expect(dlReceived.map((e) => e.notificationId), ['open_valid_a']);
        expect(spoken.length, 1);
        expect(spoken.single, contains('250.000'));

        // Cold-start with matching targetUid works when rebinding
        final driver2 = _TestFcmDriver()
          ..coldStartMessage = const IncomingBankingPushPayload(
            notificationId: 'cold_valid_b',
            transactionId: 'tx_cold_valid_b',
            walletId: 'w_b',
            connectionId: 'c_b',
            direction: 'credit',
            verificationStatus: 'VERIFIED',
            title: 'MB Bank',
            body: '+300.000 đ',
            openedFromSystemTray: true,
            targetUid: 'user_b',
          );
        addTearDown(driver2.dispose);
        final fcm2 = FcmBankingMessagingService(firestore: db, driver: driver2);
        await fcm2.bindAuthenticatedUser('user_b');
        expect(
          fcm2.consumePendingColdStartDeepLink()?.notificationId,
          'cold_valid_b',
        );
      },
    );
  });

  group('PRIV-003: Native Bank Queue UID Isolation & Bridge Error Honesty', () {
    test(
      'AndroidNotificationBridge forwards ownerUid/sessionGeneration/consentVersion, enforces A->B->A isolation, and surfaces clear failure without empty catch',
      () async {
        final bridge = AndroidNotificationBridge();
        bridge.debugForceAndroidPlatformForTest = true;

        final methodLog = <({String method, Map<String, dynamic> args})>[];
        var shouldFailClear = false;
        final nativeQueueReturn = <Map<String, dynamic>>[
          <String, dynamic>{
            'notificationKey': 'native_a_1',
            'packageName': 'com.VCB',
            'title': 'VCB',
            'body': '+100.000đ',
            'postedAtEpochMs': 1764000000000,
            'ownerUid': 'user_a',
          },
          <String, dynamic>{
            'notificationKey': 'native_legacy_unowned',
            'packageName': 'com.VCB',
            'title': 'VCB',
            'body': '+999.000đ',
            'postedAtEpochMs': 1764000001000,
            'ownerUid': '',
          },
          <String, dynamic>{
            'notificationKey': 'native_b_1',
            'packageName': 'com.mbmobile',
            'title': 'MB',
            'body': '+200.000đ',
            'postedAtEpochMs': 1764000002000,
            'ownerUid': 'user_b',
          },
        ];

        messenger.setMockMethodCallHandler(
          const MethodChannel('vn.lifeos.app/bank_listener_methods'),
          (call) async {
            final args = call.arguments is Map
                ? Map<String, dynamic>.from(call.arguments as Map)
                : <String, dynamic>{};
            methodLog.add((method: call.method, args: args));

            if (call.method == 'drainQueuedNotifications') {
              final requestedUid = (args['ownerUid'] ?? '').toString().trim();
              if (requestedUid.isEmpty) return <dynamic>[];
              return nativeQueueReturn
                  .where((row) => row['ownerUid'] == requestedUid)
                  .toList();
            }
            if (call.method == 'acknowledgeQueuedNotifications') {
              return (args['keys'] as List?)?.length ?? 0;
            }
            if (call.method == 'clearBankSignalQueue') {
              if (shouldFailClear) {
                throw PlatformException(
                  code: 'QUEUE_CLEAR_IO_ERROR',
                  message: 'Disk locked',
                );
              }
              return 1;
            }
            return null;
          },
        );

        // 1. User A enables consent -> syncConsentConfig forwards ownerUid, sessionGeneration & consentVersion
        bridge.beginSession('user_a', consentVersion: 4);
        await bridge.syncConsentConfig(
          enabled: true,
          allowedPackages: const ['com.VCB'],
          voiceSoundboxEnabled: true,
          ownerUid: 'user_a',
          sessionGeneration: 10,
          consentVersion: 5,
        );
        final updateCall = methodLog.last;
        expect(updateCall.method, 'updateConfig');
        expect(updateCall.args['enabled'], isTrue);
        expect(updateCall.args['ownerUid'], 'user_a');
        expect(updateCall.args['sessionGeneration'], 10);
        expect(updateCall.args['consentVersion'], 5);

        // Seed simulated queue for user_a and legacy unowned
        bridge.simulateBackgroundBankSignal(
          notificationKey: 'sim_a_1',
          packageName: 'com.VCB',
          title: 'VCB',
          body: '+150.000VND',
          postedAtEpochMs: 1764000000000,
          ownerUid: 'user_a',
        );
        bridge.simulateBackgroundBankSignal(
          notificationKey: 'sim_legacy',
          packageName: 'com.VCB',
          title: 'VCB',
          body: '+888.000VND',
          postedAtEpochMs: 1764000000500,
          ownerUid: '',
        );

        // 2. Switch to User B -> User B MUST NOT see User A or legacy unowned rows, and cannot ACK User A's keys!
        bridge.beginSession('user_b', consentVersion: 1);
        final drainedForB = await bridge.drainQueuedBackgroundNotifications(
          ownerUid: 'user_b',
          sessionGeneration: 11,
          consentVersion: 2,
        );
        final drainBCall = methodLog.last;
        expect(drainBCall.method, 'drainQueuedNotifications');
        expect(drainBCall.args['ownerUid'], 'user_b');
        expect(drainBCall.args['sessionGeneration'], 11);
        expect(drainBCall.args['consentVersion'], 2);
        expect(drainedForB.map((m) => m['notificationKey']), ['native_b_1']);

        // User B trying to ACK User A's simulated key leaves sim_a_1 intact!
        await bridge.ackDeliveredNotifications(
          const ['sim_a_1'],
          ownerUid: 'user_b',
          sessionGeneration: 11,
          consentVersion: 2,
        );
        final ackBCall = methodLog.last;
        expect(ackBCall.method, 'acknowledgeQueuedNotifications');
        expect(ackBCall.args['ownerUid'], 'user_b');
        expect(ackBCall.args['sessionGeneration'], 11);
        expect(ackBCall.args['consentVersion'], 2);

        // 3. Switch back to User A -> User A still drains sim_a_1 + native_a_1 (never user_b or legacy)
        bridge.beginSession('user_a');
        final drainedForA = await bridge.drainQueuedBackgroundNotifications(
          ownerUid: 'user_a',
        );
        expect(
          drainedForA.map((m) => m['notificationKey']),
          unorderedEquals(['sim_a_1', 'native_a_1']),
        );

        // 4. clearAllQueuedNotifications must NOT swallow PlatformException: returns false + sets lastClearFailed
        shouldFailClear = true;
        final clearFailedResult = await bridge.clearAllQueuedNotifications(
          ownerUid: 'user_a',
          sessionGeneration: 12,
          consentVersion: 6,
        );
        final clearCall = methodLog.last;
        expect(clearCall.method, 'clearBankSignalQueue');
        expect(clearCall.args['ownerUid'], 'user_a');
        expect(clearCall.args['sessionGeneration'], 12);
        expect(clearCall.args['consentVersion'], 6);
        expect(clearCall.args['clearAll'], isFalse);
        expect(clearFailedResult, isFalse);
        expect(bridge.lastClearFailed, isTrue);

        // Retry succeeds -> returns true and resets lastClearFailed = false
        shouldFailClear = false;
        final clearRetryResult = await bridge.clearAllQueuedNotifications(
          ownerUid: 'user_a',
        );
        expect(clearRetryResult, isTrue);
        expect(bridge.lastClearFailed, isFalse);

        // Verify Android Kotlin file contains mandatory v2 schema, index, AAD & quarantine logic
        final kotlinSrc = File(
          'android/app/src/main/kotlin/vn/lifeos/app/life_os/BankNotificationListenerService.kt',
        ).readAsStringSync();
        expect(kotlinSrc, contains('const val DB_VERSION = 2'));
        expect(kotlinSrc, contains('owner_uid TEXT NOT NULL DEFAULT'));
        expect(
          kotlinSrc,
          contains('session_generation INTEGER NOT NULL DEFAULT 0'),
        );
        expect(
          kotlinSrc,
          contains('consent_version INTEGER NOT NULL DEFAULT 0'),
        );
        expect(kotlinSrc, contains('idx_bank_queue_owner_state_time'));
        expect(kotlinSrc, contains('lifeos_bank_queue_v2_'));
        expect(kotlinSrc, contains('quarantined_legacy'));
        expect(kotlinSrc, contains('db.beginTransaction()'));
      },
    );
  });

  group('PRIV-004: Local-First Revocation, Paginated Batch & Ledger Protection', () {
    test(
      'updateConsent(enabled: false) disables native listener & clears queue BEFORE Firestore, sets pendingCloudRevoke & returns retryable error on offline failure',
      () async {
        final timeline = <String>[];
        final innerDb = FakeFirebaseFirestore();
        final spyDb = _SpyBatchFirestore(
          innerDb,
          timeline: timeline,
          commitErrorFactory: () =>
              TimeoutException('Firestore offline timeout'),
        );
        final bridge = _RecordingAndroidNotificationBridge(timeline);
        const uid = 'u_priv004_offline';
        final auth = MockFirebaseAuth(
          signedIn: true,
          mockUser: MockUser(uid: uid),
        );
        final remote = NotificationsRemoteDataSource(
          firestore: spyDb,
          firebaseAuth: auth,
          bridge: bridge,
        );
        final repo = NotificationsRepositoryImpl(remote);

        bridge.beginSession(uid);
        bridge.simulateBackgroundBankSignal(
          notificationKey: 'queued_offline_1',
          packageName: 'com.VCB',
          title: 'VCB',
          body: '+350.000VND',
          postedAtEpochMs: 1764000000000,
          ownerUid: uid,
        );
        expect(bridge.debugPendingUnacknowledgedCount, 1);

        final res = await repo.updateAndroidNotificationConsent(
          userId: uid,
          enabled: false,
          allowedPackages: const ['com.VCB'],
        );

        // Error is surfaced as retryable Failure (never swallowed!)
        expect(res.isFailure, isTrue);
        expect(res.failureOrNull?.retryable, isTrue);
        expect(remote.isPendingCloudRevoke(uid), isTrue);
        expect(await remote.hasPendingCloudRevokeMarker(uid), isTrue);

        // Local listener & soundbox were disabled and queue cleared BEFORE Firestore was touched!
        expect(bridge.debugLastSyncedConsentEnabled, isFalse);
        expect(bridge.debugLastSyncedAllowedPackages, isEmpty);
        expect(bridge.debugClearQueueCallCount, 1);
        expect(bridge.debugPendingUnacknowledgedCount, 0);

        final syncIdx = timeline.indexWhere(
          (e) => e.startsWith('bridge:syncConsentConfig:enabled=false'),
        );
        final clearIdx = timeline.indexWhere(
          (e) => e.startsWith('bridge:clearAllQueuedNotifications:owner=$uid'),
        );
        final firstFirestoreIdx = timeline.indexWhere(
          (e) => e.startsWith('firestore:'),
        );
        expect(syncIdx, greaterThanOrEqualTo(0));
        expect(clearIdx, greaterThan(syncIdx));
        expect(firstFirestoreIdx, greaterThan(clearIdx));

        // Direct datasource call also surfaces retryable AppException while keeping local capture locked!
        await expectLater(
          remote.updateConsent(
            userId: uid,
            enabled: false,
            allowedPackages: const ['com.VCB'],
          ),
          throwsA(
            isA<AppException>().having((e) => e.retryable, 'retryable', isTrue),
          ),
        );

        // When network recovers, retrying updateConsent(enabled: false) succeeds & clears pendingCloudRevoke
        spyDb.commitErrorFactory = null;
        final retryRes = await repo.updateAndroidNotificationConsent(
          userId: uid,
          enabled: false,
          allowedPackages: const ['com.VCB'],
        );
        expect(retryRes.isSuccess, isTrue);
        expect(remote.isPendingCloudRevoke(uid), isFalse);
        expect(await remote.hasPendingCloudRevokeMarker(uid), isFalse);
        final consentSnap = await innerDb
            .collection('users')
            .doc(uid)
            .collection('consents')
            .doc('android_notification')
            .get();
        expect(consentSnap.data()?['enabled'], isFalse);
      },
    );

    test(
      'updateConsent(enabled: false) paginates 520 provisional transactions into <=400-write batches and protects ledgerApplied == true rows',
      () async {
        final innerDb = FakeFirebaseFirestore();
        final spyDb = _SpyBatchFirestore(innerDb);
        final bridge = AndroidNotificationBridge();
        const uid = 'u_priv004_520';
        final remote = NotificationsRemoteDataSource(
          firestore: spyDb,
          firebaseAuth: MockFirebaseAuth(
            signedIn: true,
            mockUser: MockUser(uid: uid),
          ),
          bridge: bridge,
        );

        await innerDb
            .collection('users')
            .doc(uid)
            .collection('wallets')
            .doc('w_vcb')
            .set({
              'id': 'w_vcb',
              'ownerId': uid,
              'name': 'VCB',
              'balanceMinor': 5000000,
            });

        final txCol = innerDb
            .collection('users')
            .doc(uid)
            .collection('transactions');

        // Seed 520 provisional androidNotification docs with ledgerApplied == false
        for (var i = 0; i < 520; i++) {
          final id = 'prov_${i.toString().padLeft(4, '0')}';
          await txCol.doc(id).set({
            'id': id,
            'ownerId': uid,
            'walletId': 'w_vcb',
            'amountMinor': 10000 + i,
            'sourceKind': 'androidNotification',
            'verification': 'provisional',
            'verificationStatus': 'PROVISIONAL',
            'ledgerApplied': false,
          });
        }

        // Seed 1 provisional androidNotification doc that ALREADY had ledgerApplied == true
        await txCol.doc('prov_ledger_applied').set({
          'id': 'prov_ledger_applied',
          'ownerId': uid,
          'walletId': 'w_vcb',
          'amountMinor': 250000,
          'sourceKind': 'androidNotification',
          'verification': 'provisional',
          'verificationStatus': 'PROVISIONAL',
          'ledgerApplied': true,
        });

        // Seed 1 provisional manual doc (non-androidNotification) that must remain untouched
        await txCol.doc('prov_manual_keep').set({
          'id': 'prov_manual_keep',
          'ownerId': uid,
          'walletId': 'w_vcb',
          'amountMinor': 50000,
          'sourceKind': 'manual',
          'verification': 'provisional',
          'verificationStatus': 'PROVISIONAL',
          'ledgerApplied': false,
        });

        await remote.updateConsent(
          userId: uid,
          enabled: false,
          allowedPackages: const ['com.VCB'],
        );

        // Total writes = 1 consent + 520 rejected + 1 needsReview reversal flag = 522 writes
        // Split across 2 batches of <= 400 writes (400 and 122)!
        expect(spyDb.committedBatchSizes.length, 2);
        expect(
          spyDb.committedBatchSizes.every((s) => s > 0 && s <= 400),
          isTrue,
        );
        expect(spyDb.committedBatchSizes, equals([400, 122]));

        // Spot-check first & last of the 520 non-ledger-applied provisional docs -> rejected
        final firstProv = await txCol.doc('prov_0000').get();
        final lastProv = await txCol.doc('prov_0519').get();
        expect(firstProv.data()?['verification'], 'rejected');
        expect(firstProv.data()?['verificationStatus'], 'REJECTED');
        expect(lastProv.data()?['verification'], 'rejected');
        expect(lastProv.data()?['verificationStatus'], 'REJECTED');

        // Ledger-applied doc MUST NOT be overwritten to 'rejected'!
        final ledgerAppliedDoc = await txCol.doc('prov_ledger_applied').get();
        expect(ledgerAppliedDoc.data()?['verification'], isNot('rejected'));
        expect(ledgerAppliedDoc.data()?['verification'], 'needsReview');
        expect(ledgerAppliedDoc.data()?['verificationStatus'], 'NEEDS_REVIEW');
        expect(ledgerAppliedDoc.data()?['ledgerApplied'], isTrue);
        expect(ledgerAppliedDoc.data()?['reversalRequired'], isTrue);
        expect(
          ledgerAppliedDoc.data()?['reconciliationStatus'],
          'revocation_reversal_required',
        );

        // Wallet balance untouched
        final walletSnap = await innerDb
            .collection('users')
            .doc(uid)
            .collection('wallets')
            .doc('w_vcb')
            .get();
        expect(walletSnap.data()?['balanceMinor'], 5000000);

        // Non-android provisional manual doc stays untouched
        final manualDoc = await txCol.doc('prov_manual_keep').get();
        expect(manualDoc.data()?['verification'], 'provisional');
      },
    );
  });
}
