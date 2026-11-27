import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:life_os/app/app.dart';
import 'package:life_os/core/di/dependency_injection.dart';
import 'package:life_os/core/error/app_exception.dart';
import 'package:life_os/core/security/bank_notification_parser.dart';
import 'package:life_os/core/services/android_notification_bridge.dart';
import 'package:life_os/core/services/fcm_banking_messaging_service.dart';
import 'package:life_os/core/services/native_device_calendar_bridge.dart';
import 'package:life_os/core/services/native_permissions_service.dart';
import 'package:life_os/core/services/native_secure_vault_bridge.dart';
import 'package:life_os/core/utils/user_behavior_prefs.dart';
import 'package:life_os/features/financial_ai/data/inference/fasttext_classifier.dart';
import 'package:life_os/features/notifications/data/repositories/notifications_repository_impl.dart';
import 'package:life_os/features/notifications/domain/entities/notification_entities.dart';
import 'package:life_os/features/notifications/presentation/bloc/notification_ingestion_bloc.dart';
import 'package:life_os/features/notifications/presentation/pages/activity_and_settings_pages.dart';
import 'package:life_os/features/notifications/presentation/pages/notifications_privacy_page.dart';

class _NoOpCalendarDriver implements DeviceCalendarDriver {
  const _NoOpCalendarDriver();

  @override
  bool get isSupportedPlatform => false;

  @override
  Future<bool> hasPermission() async => false;

  @override
  Future<bool> requestPermission() async => false;

  @override
  Future<List<DeviceCalendarInfo>> listCalendars() async => const [];

  @override
  Future<List<DeviceCalendarEventItem>> listEvents({
    required DateTime windowStart,
    required DateTime windowEnd,
  }) async => const [];

  @override
  Future<int?> upsertEvent({
    int? deviceEventId,
    int? deviceCalendarId,
    required String title,
    String? description,
    String? location,
    required DateTime startsAt,
    required DateTime endsAt,
    bool isAllDay = false,
    String timeZone = 'Asia/Ho_Chi_Minh',
    String? rrule,
    int reminderMinutesBefore = 15,
  }) async => null;

  @override
  Future<bool> deleteEvent(int deviceEventId) async => false;
}

class _FakePushDriver implements FcmPlatformDriver {
  int permissionRequests = 0;
  int unregisterCalls = 0;
  bool nextPermissionResult = true;
  final _registeredCtrl = StreamController<String>.broadcast();
  final _fgCtrl = StreamController<IncomingBankingPushPayload>.broadcast();
  final _openedCtrl = StreamController<IncomingBankingPushPayload>.broadcast();

  @override
  Future<bool> requestPushPermission() async {
    permissionRequests += 1;
    return nextPermissionResult;
  }

  @override
  Future<void> registerDevice() async {
    _registeredCtrl.add('mock_fcm_token_safe');
  }

  @override
  Future<void> unregisterDevice() async {
    unregisterCalls += 1;
  }

  @override
  Stream<String> get onRegistered => _registeredCtrl.stream;

  @override
  Stream<IncomingBankingPushPayload> get onForegroundMessage => _fgCtrl.stream;

  @override
  Stream<IncomingBankingPushPayload> get onMessageOpenedApp =>
      _openedCtrl.stream;

  @override
  Future<IncomingBankingPushPayload?> getInitialTerminatedMessage() async =>
      null;

  Future<void> dispose() async {
    await _registeredCtrl.close();
    await _fgCtrl.close();
    await _openedCtrl.close();
  }
}

class _MockPermDriver implements PermissionsDriver {
  bool pushGranted;
  _MockPermDriver({this.pushGranted = false});

  @override
  bool get isSupportedPlatform => true;

  @override
  Future<AppPermissionsSnapshot> checkAll() async {
    return AppPermissionsSnapshot(
      notifications: pushGranted,
      microphone: false,
      calendar: false,
      exactAlarm: true,
      batteryUnrestricted: true,
      bankNotificationListener: false,
    );
  }

  @override
  Future<AppPermissionsSnapshot> requestEssential() => checkAll();

  @override
  Future<AppPermissionsSnapshot> requestSingle(LifeOsPermissionKind kind) =>
      checkAll();

  @override
  Future<void> openAppSettings() async {}
}

typedef _BankFixture = ({
  String code,
  String pkg,
  String title,
  String body,
  int expectedAmount,
  String expectedDirection,
  String? expectedTail,
  int? expectedBalance,
});

void main() {
  setUp(() async {
    await UserBehaviorPrefs.resetForTest();
    NativeDeviceCalendarBridge.setDriverOverride(const _NoOpCalendarDriver());
    NativePermissionsService.setDriverOverride(null);
  });

  tearDown(() async {
    NativeDeviceCalendarBridge.setDriverOverride(null);
    NativePermissionsService.setDriverOverride(null);
    await sl.reset();
  });

  group('M04.01: Banking Permission Separation, Allowlist & Revocation', () {
    test(
      'Separates Android Notification Access, POST_NOTIFICATIONS, and SePay cloud consent; default-denies untrusted & SMS packages',
      () async {
        final db = FakeFirebaseFirestore();
        final auth = MockFirebaseAuth(
          signedIn: true,
          mockUser: MockUser(uid: 'u_m0401_perm'),
        );
        final bridge = AndroidNotificationBridge();
        final fcmDriver = _FakePushDriver();
        addTearDown(fcmDriver.dispose);
        final fcm = FcmBankingMessagingService(
          firestore: db,
          driver: fcmDriver,
        );

        NativePermissionsService.setDriverOverride(
          _MockPermDriver(pushGranted: false),
        );

        final remote = NotificationsRemoteDataSource(
          firestore: db,
          firebaseAuth: auth,
          bridge: bridge,
        );
        final repo = NotificationsRepositoryImpl(remote);
        final bloc = NotificationIngestionBloc(
          repository: repo,
          fcmService: fcm,
        );
        addTearDown(bloc.close);

        // Initial check keeps Notification Access false & POST_NOTIFICATIONS false independently
        bloc.add(const NotificationsCenterStarted('u_m0401_perm'));
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(bloc.state.isNativePermissionGranted, isFalse);
        expect(bloc.state.isPushPermissionGranted, isFalse);
        expect(bloc.state.bankConnections, isEmpty);
        expect(fcmDriver.permissionRequests, 0);

        // Granting POST_NOTIFICATIONS updates push status only, leaving native access & SePay unchanged
        bloc.add(const PushNotificationPermissionRequested('u_m0401_perm'));
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(bloc.state.isPushPermissionGranted, isTrue);
        expect(bloc.state.isNativePermissionGranted, isFalse);
        expect(bloc.state.bankConnections, isEmpty);
        expect(fcmDriver.permissionRequests, 1);

        // Sanitizer strips SMS/messaging & unknown apps, preserving valid bank aliases
        final sanitized =
            BankNotificationParser.sanitizeAllowedBankPackages(const [
              'com.google.android.apps.messaging',
              'com.android.mms',
              'com.whatsapp',
              'org.telegram.messenger',
              'com.evil.overlay',
              'com.VCB',
              'com.MBmobile',
              'vn.com.techcombank.bb.app',
            ]);
        expect(
          sanitized,
          unorderedEquals(const [
            'com.VCB',
            'com.MBmobile',
            'vn.com.techcombank.bb.app',
          ]),
        );

        // Manually injected SMS package in Firestore consent MUST still be rejected by ingestAndroidNotification
        await db
            .collection('users')
            .doc('u_m0401_perm')
            .collection('consents')
            .doc('android_notification')
            .set({
              'enabled': true,
              'allowedPackages': [
                'com.google.android.apps.messaging',
                'com.whatsapp',
                'com.VCB',
              ],
            });

        final smsOutcome = await remote.ingestAndroidNotification(
          userId: 'u_m0401_perm',
          defaultWalletId: 'wallet_cash_default',
          packageName: 'com.google.android.apps.messaging',
          title: 'Messages',
          body: 'VCB: TK 0071***6868 +500.000VND. Ma OTP la 123456',
          notificationId: 'sms_drop_1',
        );
        expect(smsOutcome.kind, IngestionOutcomeKind.blockedConsentDisabled);

        final txsAfterSms = await db
            .collection('users')
            .doc('u_m0401_perm')
            .collection('transactions')
            .get();
        expect(txsAfterSms.docs, isEmpty);
      },
    );

    test(
      'Revoking consent immediately stops bridge, clears durable queue, disables soundbox, and rejects provisional Android items',
      () async {
        final db = FakeFirebaseFirestore();
        final auth = MockFirebaseAuth(
          signedIn: true,
          mockUser: MockUser(uid: 'u_m0401_revoke'),
        );
        final bridge = AndroidNotificationBridge();
        final fcmDriver = _FakePushDriver();
        addTearDown(fcmDriver.dispose);
        final spokenMessages = <String>[];
        final fcm = FcmBankingMessagingService(
          firestore: db,
          driver: fcmDriver,
          speakSoundbox: (msg) async => spokenMessages.add(msg),
        );
        final remote = NotificationsRemoteDataSource(
          firestore: db,
          firebaseAuth: auth,
          bridge: bridge,
        );
        final bloc = NotificationIngestionBloc(
          repository: NotificationsRepositoryImpl(remote),
          fcmService: fcm,
        );
        addTearDown(bloc.close);

        // Enable listener + soundbox and ingest 1 provisional item + 1 queued pending signal
        bloc.add(
          const ConsentConfigUpdated(
            userId: 'u_m0401_revoke',
            enabled: true,
            allowedPackages: ['com.VCB'],
            voiceSoundboxEnabled: true,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 60));
        fcmDriver._fgCtrl.add(
          const IncomingBankingPushPayload(
            notificationId: 'sb_before_revoke',
            transactionId: 'tx_sb_1',
            walletId: 'w_vcb',
            connectionId: 'conn_vcb',
            direction: 'credit',
            verificationStatus: 'VERIFIED',
            title: 'VCB',
            body: '+200.000 đ',
            openedFromSystemTray: false,
            targetUid: 'u_m0401_revoke',
            amountMinor: 200000,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(spokenMessages.length, 1);

        final created = await remote.ingestAndroidNotification(
          userId: 'u_m0401_revoke',
          defaultWalletId: 'wallet_cash_default',
          packageName: 'com.VCB',
          title: 'VCB Digibank',
          body: 'TK 0071***6868 GD: -95.000VND tai Highlands Coffee',
          notificationId: 'vcb_pre_revoke',
        );
        expect(created.kind, IngestionOutcomeKind.createdProvisional);

        bridge.simulateBackgroundBankSignal(
          notificationKey: 'queued_before_revoke',
          packageName: 'com.VCB',
          title: 'VCB Digibank',
          body: 'TK 0071***6868 GD: +300.000VND',
          postedAtEpochMs: DateTime(2026, 11, 27, 9, 0).millisecondsSinceEpoch,
        );
        expect(bridge.debugPendingUnacknowledgedCount, 1);

        // Revoke consent now!
        bloc.add(
          const ConsentConfigUpdated(
            userId: 'u_m0401_revoke',
            enabled: false,
            allowedPackages: ['com.VCB'],
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 80));

        fcmDriver._fgCtrl.add(
          const IncomingBankingPushPayload(
            notificationId: 'sb_after_revoke',
            transactionId: 'tx_sb_2',
            walletId: 'w_vcb',
            connectionId: 'conn_vcb',
            direction: 'credit',
            verificationStatus: 'VERIFIED',
            title: 'VCB',
            body: '+500.000 đ',
            openedFromSystemTray: false,
            targetUid: 'u_m0401_revoke',
            amountMinor: 500000,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(bridge.debugLastSyncedConsentEnabled, isFalse);
        expect(bridge.debugLastSyncedAllowedPackages, isEmpty);
        expect(bridge.debugClearQueueCallCount, greaterThanOrEqualTo(1));
        expect(bridge.debugPendingUnacknowledgedCount, 0);
        expect(spokenMessages.length, 1);

        final txDoc = await db
            .collection('users')
            .doc('u_m0401_revoke')
            .collection('transactions')
            .doc(created.transactionId!)
            .get();
        expect(txDoc.data()?['verification'], 'rejected');
        expect(txDoc.data()?['verificationStatus'], 'REJECTED');
      },
    );
  });

  group('M04.02: 18+ VN Bank Parser, Negative Adversarial Suite & Routing', () {
    test(
      'Parses all 18+ supported VN banking/e-wallet notifications with NFC/NFD normalization, SD separation, and NEVER emits verified',
      () {
        const fixtures = <_BankFixture>[
          (
            code: 'VCB',
            pkg: 'com.VCB',
            title: 'VCB Digibank',
            body:
                'TK 0071***6868 GD: -125.000VND 27/11/2026. ND: Thanh toan Highlands. SD: 18.875.000VND',
            expectedAmount: 125000,
            expectedDirection: 'debit',
            expectedTail: '6868',
            expectedBalance: 18875000,
          ),
          (
            code: 'TCB',
            pkg: 'vn.com.techcombank.bb.app',
            title: 'Techcombank Mobile',
            body:
                'Tài khoản 1903***4567 vừa nhận +2,500,000 VND. Số dư khả dụng: 22,500,000 VND',
            expectedAmount: 2500000,
            expectedDirection: 'credit',
            expectedTail: '4567',
            expectedBalance: 22500000,
          ),
          (
            code: 'MB',
            pkg: 'com.mbmobile',
            title: 'MB Bank',
            body:
                'TK 09***8888 | GD: -340.000VND | SD: 5.120.000VND | ND: GrabCar Quan 1',
            expectedAmount: 340000,
            expectedDirection: 'debit',
            expectedTail: '8888',
            expectedBalance: 5120000,
          ),
          (
            code: 'BIDV',
            pkg: 'com.vnpay.bidv',
            title: 'BIDV SmartBanking',
            body:
                'BIDV thong bao: TK 2151***1234 bien dong -480.000 VND luc 10:15. So du: 9.520.000 VND',
            expectedAmount: 480000,
            expectedDirection: 'debit',
            expectedTail: '1234',
            expectedBalance: 9520000,
          ),
          (
            code: 'CTG',
            pkg: 'com.vietinbank.ipay',
            title: 'VietinBank iPay',
            body:
                'So TK: 1080***2345 GD: +4,200,000 VND. ND: Chuyen luong thang 11. SDCK: 14,200,000 VND',
            expectedAmount: 4200000,
            expectedDirection: 'credit',
            expectedTail: '2345',
            expectedBalance: 14200000,
          ),
          (
            code: 'ACB',
            pkg: 'mobile.acb.com.vn',
            title: 'ACB ONE',
            body:
                'ACB: TK 88***4321 ghi no -215.000 VND tai Coopmart. So du hien tai: 3.785.000 VND',
            expectedAmount: 215000,
            expectedDirection: 'debit',
            expectedTail: '4321',
            expectedBalance: 3785000,
          ),
          (
            code: 'TPB',
            pkg: 'com.tpb.mb.gprsandroid',
            title: 'TPBank',
            body:
                'TPBank thong bao TK ***7788 nhan tien +1.200.000 đ tu NGUYEN AN. SD: 6.400.000 đ',
            expectedAmount: 1200000,
            expectedDirection: 'credit',
            expectedTail: '7788',
            expectedBalance: 6400000,
          ),
          (
            code: 'VPB',
            pkg: 'com.vnpay.vpbankonline',
            title: 'VPBank NEO',
            body:
                'TK 177***9012 thay doi -550.000 VND. ND: Thanh toan dien EVN. SD: 4.100.000 VND',
            expectedAmount: 550000,
            expectedDirection: 'debit',
            expectedTail: '9012',
            expectedBalance: 4100000,
          ),
          (
            code: 'STB',
            pkg: 'com.sacombank.ewallet',
            title: 'Sacombank Pay',
            body:
                'Sacombank: TK 060***3456 da thanh toan 199.000 VND tai Tiki. So du sau GD: 2.801.000 VND',
            expectedAmount: 199000,
            expectedDirection: 'debit',
            expectedTail: '3456',
            expectedBalance: 2801000,
          ),
          (
            code: 'VIB',
            pkg: 'com.vn.vib.mobileapp',
            title: 'MyVIB',
            body:
                'MyVIB: TK ***5566 da tru -89.000 VND phi mua sam Circle K. So du: 1.911.000 VND',
            expectedAmount: 89000,
            expectedDirection: 'debit',
            expectedTail: '5566',
            expectedBalance: 1911000,
          ),
          (
            code: 'SHB',
            pkg: 'vn.shb.mbanking',
            title: 'SHB Mobile',
            body:
                'SHB: TK 101***6789 +900.000 VND chuyen khoan den. SD: 8.900.000 VND',
            expectedAmount: 900000,
            expectedDirection: 'credit',
            expectedTail: '6789',
            expectedBalance: 8900000,
          ),
          (
            code: 'HDB',
            pkg: 'com.vnpay.hdbank',
            title: 'HDBank',
            body:
                'HDBank: Tai khoan ***2244 thanh toan thanh cong 620.000 đ. SD: 3.380.000 đ',
            expectedAmount: 620000,
            expectedDirection: 'debit',
            expectedTail: '2244',
            expectedBalance: 3380000,
          ),
          (
            code: 'OCB',
            pkg: 'vn.com.ocb.awe',
            title: 'OCB OMNI',
            body:
                'OCB OMNI: TK 004***7890 chuyen tien thanh cong 750.000 VND. So du: 10.250.000 VND',
            expectedAmount: 750000,
            expectedDirection: 'debit',
            expectedTail: '7890',
            expectedBalance: 10250000,
          ),
          (
            code: 'MSB',
            pkg: 'vn.com.msb.smartbanking',
            title: 'MSB mBank',
            body:
                'MSB: TK 032***1122 ghi co +3.100.000 VND. SD: 13.100.000 VND',
            expectedAmount: 3100000,
            expectedDirection: 'credit',
            expectedTail: '1122',
            expectedBalance: 13100000,
          ),
          (
            code: 'EIB',
            pkg: 'com.vnpay.eximbank',
            title: 'Eximbank EDigi',
            body:
                'Eximbank: TK 140***3344 rut tien -1.000.000 VND tai ATM. So du: 7.000.000 VND',
            expectedAmount: 1000000,
            expectedDirection: 'debit',
            expectedTail: '3344',
            expectedBalance: 7000000,
          ),
          (
            code: 'LPB',
            pkg: 'vn.com.lpb.lienviet24h',
            title: 'LPBank',
            body:
                'LPBank: TK 002***9900 nhan chuyen khoan +650.000 đ. SD: 2.650.000 đ',
            expectedAmount: 650000,
            expectedDirection: 'credit',
            expectedTail: '9900',
            expectedBalance: 2650000,
          ),
          (
            code: 'MOMO',
            pkg: 'com.mservice.momotransfer',
            title: 'MoMo',
            // NFD decomposed Vietnamese diacritics + NBSP check
            body:
                'Ba\u0323n vư\u0300a nhâ\u0323n 150.000đ\u00A0tư\u0300 NGUYEN AN va\u0300o Vi\u0301 MoMo. Sô\u0301 dư vi\u0301: 1.450.000đ',
            expectedAmount: 150000,
            expectedDirection: 'credit',
            expectedTail: null,
            expectedBalance: 1450000,
          ),
          (
            code: 'ZALOPAY',
            pkg: 'vn.com.vng.zalopay',
            title: 'ZaloPay',
            body:
                'Bạn đã thanh toán 79.000đ cho Bách Hóa Xanh qua ZaloPay. Số dư ví ZaloPay: 421.000đ',
            expectedAmount: 79000,
            expectedDirection: 'debit',
            expectedTail: null,
            expectedBalance: 421000,
          ),
          (
            code: 'CAKE',
            pkg: 'xyz.be.cake',
            title: 'CAKE by VPBank',
            body:
                'CAKE: TK ***3141 da tru -45.000 VND tai Be Food. So du: 955.000 VND',
            expectedAmount: 45000,
            expectedDirection: 'debit',
            expectedTail: '3141',
            expectedBalance: 955000,
          ),
        ];

        final seenCodes = <String>{};
        for (var i = 0; i < fixtures.length; i++) {
          final f = fixtures[i];
          seenCodes.add(f.code);
          final outcome = BankNotificationParser.parseAndroidNotification(
            ownerId: 'u_18banks',
            packageName: f.pkg,
            title: f.title,
            body: f.body,
            postedAt: DateTime(2026, 11, 27, 10, i),
          );
          expect(
            outcome.signal,
            isNotNull,
            reason: 'Expected ${f.code} (${f.pkg}) to parse cleanly',
          );
          final sig = outcome.signal!;
          expect(
            sig.bankCode,
            f.code,
            reason: 'bankCode mismatch on ${f.code}',
          );
          expect(
            sig.amountMinor,
            f.expectedAmount,
            reason: 'amount mismatch on ${f.code}',
          );
          expect(
            sig.direction,
            f.expectedDirection,
            reason: 'direction mismatch on ${f.code}',
          );
          expect(
            sig.accountTail,
            f.expectedTail,
            reason: 'tail mismatch on ${f.code}',
          );
          expect(
            sig.observedBalanceMinor,
            f.expectedBalance,
            reason: 'balance mismatch on ${f.code}',
          );
          expect(sig.verificationStatus, 'provisional');
          expect(sig.verificationStatus.toLowerCase(), isNot('verified'));
        }
        expect(seenCodes.length, greaterThanOrEqualTo(18));
      },
    );

    test(
      'Negative adversarial suite produces 0% false positives across OTP, promos, failures, login alerts, and untrusted packages',
      () async {
        final db = FakeFirebaseFirestore();
        final remote = NotificationsRemoteDataSource(
          firestore: db,
          firebaseAuth: MockFirebaseAuth(
            signedIn: true,
            mockUser: MockUser(uid: 'u_neg_adv'),
          ),
          bridge: AndroidNotificationBridge(),
        );
        await remote.updateConsent(
          userId: 'u_neg_adv',
          enabled: true,
          allowedPackages: const ['com.VCB', 'com.mservice.momotransfer'],
        );

        final negativeFixtures =
            <
              ({
                String pkg,
                String title,
                String body,
                BankSignalDropReason reason,
              })
            >[
              (
                pkg: 'com.VCB',
                title: 'VCB Smart OTP',
                body:
                    'Ma OTP xac thuc giao dich 1.500.000VND cua Quy khach la 839201. Khong chia se ma nay.',
                reason: BankSignalDropReason.otpOrSecret,
              ),
              (
                pkg: 'com.VCB',
                title: 'VCB Khuyen mai',
                body:
                    'Uu dai hoan tien len den 50.000.000 VND khi mo the tin dung va vay tieu dung ngay hom nay!',
                reason: BankSignalDropReason.nonFinancial,
              ),
              (
                pkg: 'com.VCB',
                title: 'VCB Digibank',
                body:
                    'Giao dich chuyen khoan -2.400.000 VND tu TK 0071***6868 khong thanh cong do vuot han muc.',
                reason: BankSignalDropReason.nonFinancial,
              ),
              (
                pkg: 'com.mservice.momotransfer',
                title: 'MoMo',
                body:
                    'Thanh toán 450.000đ thất bại vì số dư không đủ. Giao dịch đã bị hủy.',
                reason: BankSignalDropReason.nonFinancial,
              ),
              (
                pkg: 'com.VCB',
                title: 'Canh bao bao mat',
                body:
                    'Phat hien dang nhap tu thiet bi la luc 14:20. Neu thay doi han muc len 100.000.000 VND, lien he 1900545413.',
                reason: BankSignalDropReason.nonFinancial,
              ),
              (
                pkg: 'com.evil.fakebank',
                title: 'Fake Bank',
                body: 'TK 0071***6868 GD: +9.999.000VND. SD: 99.999.000VND',
                reason: BankSignalDropReason.nonFinancial,
              ),
              (
                pkg: 'com.facebook.orca',
                title: 'Messenger',
                body: 'Ban gui +500.000VND cho Minh nhe',
                reason: BankSignalDropReason.nonFinancial,
              ),
            ];

        for (var i = 0; i < negativeFixtures.length; i++) {
          final item = negativeFixtures[i];
          final direct = BankNotificationParser.parseAndroidNotification(
            ownerId: 'u_neg_adv',
            packageName: item.pkg,
            title: item.title,
            body: item.body,
          );
          expect(
            direct.signal,
            isNull,
            reason: 'False positive on ${item.body}',
          );
          expect(direct.dropReason, item.reason);

          final outcome = await remote.ingestAndroidNotification(
            userId: 'u_neg_adv',
            defaultWalletId: 'wallet_cash_default',
            packageName: item.pkg,
            title: item.title,
            body: item.body,
            notificationId: 'neg_$i',
          );
          expect(
            outcome.kind == IngestionOutcomeKind.blockedOtpOrSecret ||
                outcome.kind == IngestionOutcomeKind.ignoredPackageOrFormat ||
                outcome.kind == IngestionOutcomeKind.blockedConsentDisabled,
            isTrue,
          );
        }

        final txs = await db
            .collection('users')
            .doc('u_neg_adv')
            .collection('transactions')
            .get();
        expect(txs.docs, isEmpty);
      },
    );

    test(
      'Handles fees/refunds, hotline/year isolation, weak signals -> needsReview, and multi-wallet tail routing',
      () async {
        // 1. Bank fee with "quan ly" phrase must classify as Phi ngan hang, not Nha cua
        final feeOutcome = BankNotificationParser.parseAndroidNotification(
          ownerId: 'u_edge',
          packageName: 'com.VCB',
          title: 'VCB',
          body:
              'TK 0071***6868 GD: -22.000VND 27/11/2026. ND: Thu phi quan ly tai khoan. LH 1900-545413. SD: 9.978.000VND',
        );
        expect(feeOutcome.signal, isNotNull);
        expect(feeOutcome.signal!.amountMinor, 22000);
        expect(feeOutcome.signal!.observedBalanceMinor, 9978000);
        expect(feeOutcome.signal!.direction, 'debit');
        expect(feeOutcome.signal!.categorySuggestion, 'Phí ngân hàng');

        // 2. Genuine refund notification parses as credit + Hoan tien
        final refundOutcome = BankNotificationParser.parseAndroidNotification(
          ownerId: 'u_edge',
          packageName: 'vn.com.vng.zalopay',
          title: 'ZaloPay',
          body: 'Hoàn tiền giao dịch Lazada +185.000đ. Số dư ví: 685.000đ',
        );
        expect(refundOutcome.signal, isNotNull);
        expect(refundOutcome.signal!.amountMinor, 185000);
        expect(refundOutcome.signal!.direction, 'credit');
        expect(refundOutcome.signal!.categorySuggestion, 'Hoàn tiền');

        // 3. Unknown generic bank -> needsReview (even with enforcePackageAllowlist: false)
        final weakOutcome = BankNotificationParser.parseAndroidNotification(
          ownerId: 'u_edge',
          packageName: 'com.custom.bankapp',
          title: 'Thông báo',
          body: 'TK ***6868 +250.000VND. SD: 2.250.000VND',
          enforcePackageAllowlist: false,
        );
        expect(weakOutcome.signal, isNotNull);
        expect(weakOutcome.signal!.needsReview, isTrue);
        expect(weakOutcome.signal!.verificationStatus, 'needsReview');

        // 4. Redaction hides OTP, Bearer, account number, email, phone while preserving "PIN sac du phong"
        final redacted = OtpRedactor.redactBankSummary(
          'Bearer secret_token_abc1234567890 STK 0071000886868 user@example.com 0901234567 mua PIN sac du phong -250.000VND',
        );
        expect(redacted, isNot(contains('secret_token_abc1234567890')));
        expect(redacted, isNot(contains('0071000886868')));
        expect(redacted, isNot(contains('user@example.com')));
        expect(redacted, isNot(contains('0901234567')));
        expect(redacted, contains('PIN sac du phong'));

        // 5. Same bank VCB with 2 wallets (tail 1111 vs 2222): matches 2222 accurately, routes unknown 9999 -> needsReview
        final db = FakeFirebaseFirestore();
        const uid = 'u_multi_tail';
        await db
            .collection('users')
            .doc(uid)
            .collection('consents')
            .doc('android_notification')
            .set({
              'enabled': true,
              'autoConfirmSignals': true,
              'allowedPackages': ['com.VCB'],
            });
        await db
            .collection('users')
            .doc(uid)
            .collection('wallets')
            .doc('w_vcb_1111')
            .set({
              'id': 'w_vcb_1111',
              'ownerId': uid,
              'name': 'VCB 1111',
              'type': 'bank',
              'bankCode': 'VCB',
              'maskedAccount': '•••• 1111',
              'balanceMinor': 1000000,
            });
        await db
            .collection('users')
            .doc(uid)
            .collection('wallets')
            .doc('w_vcb_2222')
            .set({
              'id': 'w_vcb_2222',
              'ownerId': uid,
              'name': 'VCB 2222',
              'type': 'bank',
              'bankCode': 'VCB',
              'maskedAccount': '•••• 2222',
              'balanceMinor': 2000000,
            });

        final remote = NotificationsRemoteDataSource(
          firestore: db,
          firebaseAuth: MockFirebaseAuth(
            signedIn: true,
            mockUser: MockUser(uid: uid),
          ),
          bridge: AndroidNotificationBridge(),
        );

        final matched2222 = await remote.ingestAndroidNotification(
          userId: uid,
          defaultWalletId: 'wallet_cash_default',
          packageName: 'com.VCB',
          title: 'VCB Digibank',
          body:
              'TK 0071***2222 GD: -100.000VND tai Highlands. SD: 1.900.000VND',
          notificationId: 'tail_2222',
        );
        expect(matched2222.kind, IngestionOutcomeKind.createdProvisional);
        final tx2222 = await db
            .collection('users')
            .doc(uid)
            .collection('transactions')
            .doc(matched2222.transactionId!)
            .get();
        expect(tx2222.data()?['walletId'], 'w_vcb_2222');
        expect(tx2222.data()?['verification'], isNot('verified'));

        final unknownTail = await remote.ingestAndroidNotification(
          userId: uid,
          defaultWalletId: 'wallet_cash_default',
          packageName: 'com.VCB',
          title: 'VCB Digibank',
          body: 'TK 0071***9999 GD: -150.000VND tai Circle K',
          notificationId: 'tail_9999',
        );
        final tx9999 = await db
            .collection('users')
            .doc(uid)
            .collection('transactions')
            .doc(unknownTail.transactionId!)
            .get();
        expect(tx9999.data()?['verification'], 'needsReview');
        expect(tx9999.data()?['ledgerApplied'], isFalse);
      },
    );
  });

  group('M04.03: SePay Link / Unlink, Vault Hygiene & Timeout-After-Commit', () {
    test(
      'Never persists plaintext API token in Firestore; recovers from timeout-after-commit on link by reloading authoritative mirror',
      () async {
        final db = FakeFirebaseFirestore();
        const uid = 'u_sepay_link_timeout';
        const secretToken = 'sepay_secret_live_9876543210abcdef';
        const fullAccount = '0071000886868';
        final vault = NativeSecureVaultBridge.testable(
          forceNativeAndroidOverride: false,
        );

        // Timeout AFTER server wrote authoritative connected mirror
        final remoteTimeoutCommitted = NotificationsRemoteDataSource(
          firestore: db,
          firebaseAuth: MockFirebaseAuth(
            signedIn: true,
            mockUser: MockUser(uid: uid),
          ),
          bridge: AndroidNotificationBridge(),
          vaultOverride: vault,
          functionsInvokerOverride: (fnName, payload) async {
            expect(fnName, 'verifyAndLinkBankConnection');
            await db
                .collection('users')
                .doc(uid)
                .collection('bank_connections')
                .doc('conn_vcb_srv_1')
                .set({
                  'id': 'conn_vcb_srv_1',
                  'ownerId': uid,
                  'provider': 'sepay',
                  'providerConnectionId': 'conn_vcb_srv_1',
                  'bankCode': 'VCB',
                  'bankName': 'Vietcombank',
                  'accountMasked': '•••• 6868',
                  'linkedWalletId': 'w_vcb',
                  'status': 'connected',
                  'consentStatus': 'granted',
                });
            throw TimeoutException('Callable deadline exceeded after commit');
          },
        );

        final linked = await remoteTimeoutCommitted.linkVerifiedSePayConnection(
          userId: uid,
          bankCode: 'VCB',
          accountNumber: fullAccount,
          linkedWalletId: 'w_vcb',
          sepayApiToken: secretToken,
        );
        expect(linked.id, 'conn_vcb_srv_1');
        expect(linked.status, BankConnectionStatus.connected);
        expect(linked.consentStatus, 'granted');

        // Check zero plaintext token anywhere in Firestore
        final connSnap = await db
            .collection('users')
            .doc(uid)
            .collection('bank_connections')
            .doc('conn_vcb_srv_1')
            .get();
        expect(jsonEncode(connSnap.data()), isNot(contains(secretToken)));
        expect(connSnap.data()?.containsKey('sepayApiToken'), isFalse);
        expect(connSnap.data()?.containsKey('apiToken'), isFalse);

        // When callable fails BEFORE commit (no connected mirror), client NEVER forges connected state!
        final dbNoCommit = FakeFirebaseFirestore();
        final remoteUncommitted = NotificationsRemoteDataSource(
          firestore: dbNoCommit,
          firebaseAuth: MockFirebaseAuth(
            signedIn: true,
            mockUser: MockUser(uid: uid),
          ),
          bridge: AndroidNotificationBridge(),
          vaultOverride: vault,
          functionsInvokerOverride: (_, _) async {
            throw TimeoutException('Network unreachable: token=$secretToken');
          },
        );

        await expectLater(
          remoteUncommitted.linkVerifiedSePayConnection(
            userId: uid,
            bankCode: 'VCB',
            accountNumber: fullAccount,
            linkedWalletId: 'w_vcb',
            sepayApiToken: secretToken,
          ),
          throwsA(
            isA<AppException>().having(
              (e) => e.message,
              'message',
              isNot(contains(secretToken)),
            ),
          ),
        );
        final mirrorCheck = await dbNoCommit
            .collection('users')
            .doc(uid)
            .collection('bank_connections')
            .get();
        expect(mirrorCheck.docs, isEmpty);

        // Legacy sepay_api migration stores in encrypted vault override & deletes Firestore doc
        await dbNoCommit
            .collection('users')
            .doc(uid)
            .collection('consents')
            .doc('sepay_api')
            .set({'apiToken': secretToken});
        final remoteLegacy = NotificationsRemoteDataSource(
          firestore: dbNoCommit,
          firebaseAuth: MockFirebaseAuth(
            signedIn: true,
            mockUser: MockUser(uid: uid),
          ),
          bridge: AndroidNotificationBridge(),
          vaultOverride: vault,
          functionsInvokerOverride: (_, _) async => <String, dynamic>{
            'ok': true,
          },
        );
        final migrated = await remoteLegacy.migrateLegacySePayConsentIfPresent(
          uid,
        );
        expect(migrated, isTrue);
        expect(
          await vault.readSecret('migrated_sepay_token_backup_$uid'),
          secretToken,
        );
        expect(
          (await dbNoCommit
                  .collection('users')
                  .doc(uid)
                  .collection('consents')
                  .doc('sepay_api')
                  .get())
              .exists,
          isFalse,
        );
      },
    );

    test(
      'Disconnect distinguishes pendingRevocation from disconnected and handles timeout-after-commit safely',
      () async {
        final db = FakeFirebaseFirestore();
        const uid = 'u_sepay_disconnect';
        const connId = 'conn_tcb_1';
        await db
            .collection('users')
            .doc(uid)
            .collection('bank_connections')
            .doc(connId)
            .set({
              'id': connId,
              'ownerId': uid,
              'provider': 'sepay',
              'bankCode': 'TCB',
              'accountMasked': '•••• 4567',
              'status': 'connected',
              'consentStatus': 'granted',
            });

        // Case A: server fails before commit -> marks pendingRevocation (NOT disconnected, NOT connected)
        final remoteFail = NotificationsRemoteDataSource(
          firestore: db,
          firebaseAuth: MockFirebaseAuth(
            signedIn: true,
            mockUser: MockUser(uid: uid),
          ),
          bridge: AndroidNotificationBridge(),
          functionsInvokerOverride: (_, _) async {
            throw Exception(
              '503 upstream failed for acc 19039999994567 Bearer sk_test_1234567890abcdef',
            );
          },
        );

        await expectLater(
          remoteFail.disconnectBankConnection(
            userId: uid,
            connectionId: connId,
          ),
          throwsA(
            isA<AppException>().having(
              (e) => e.code,
              'code',
              'SERVER_REVOCATION_PENDING',
            ),
          ),
        );

        final pendingDoc = await db
            .collection('users')
            .doc(uid)
            .collection('bank_connections')
            .doc(connId)
            .get();
        expect(pendingDoc.data()?['status'], 'pendingRevocation');
        expect(pendingDoc.data()?['consentStatus'], 'revocation_pending');
        expect(pendingDoc.data()?['status'], isNot('connected'));
        expect(
          pendingDoc.data()?['lastRevocationError'] as String,
          isNot(contains('19039999994567')),
        );
        expect(
          pendingDoc.data()?['lastRevocationError'] as String,
          isNot(contains('sk_test_1234567890abcdef')),
        );

        // Case B: retry times out AFTER server already committed disconnected/revoked -> completes cleanly
        final remoteTimeoutCommitted = NotificationsRemoteDataSource(
          firestore: db,
          firebaseAuth: MockFirebaseAuth(
            signedIn: true,
            mockUser: MockUser(uid: uid),
          ),
          bridge: AndroidNotificationBridge(),
          functionsInvokerOverride: (_, _) async {
            await db
                .collection('users')
                .doc(uid)
                .collection('bank_connections')
                .doc(connId)
                .set({
                  'status': 'disconnected',
                  'consentStatus': 'revoked',
                }, SetOptions(merge: true));
            throw TimeoutException('Callable timed out after commit');
          },
        );

        await remoteTimeoutCommitted.disconnectBankConnection(
          userId: uid,
          connectionId: connId,
        );
        final disconnectedDoc = await db
            .collection('users')
            .doc(uid)
            .collection('bank_connections')
            .doc(connId)
            .get();
        expect(disconnectedDoc.data()?['status'], 'disconnected');
        expect(disconnectedDoc.data()?['consentStatus'], 'revoked');
      },
    );
  });

  group('M04.08: Redacted Sync Diagnostics & Provenance-Safe Activity Category Edit', () {
    test(
      'Exports PII-redacted sync diagnostics and reclassifies transaction category without mutating bank provenance',
      () async {
        final db = FakeFirebaseFirestore();
        const uid = 'u_m0408_obs';
        const txId = 'tx_bank_ver_1';

        await db
            .collection('users')
            .doc(uid)
            .collection('transactions')
            .doc(txId)
            .set({
              'id': txId,
              'ownerId': uid,
              'walletId': 'w_vcb_1',
              'amountMinor': 245000,
              'direction': 'debit',
              'kind': 'expense',
              'categoryName': 'Mua sắm',
              'merchant': 'WINMART QUAN 7',
              'sourceKind': 'bankWebhook',
              'sourceProvider': 'sepay',
              'verification': 'verified',
              'verificationStatus': 'VERIFIED',
              'externalTransactionId': 'SP_EXT_889900',
              'providerEventKey': 'ev_sp_889900',
              'referenceCode': 'FT263319988',
              'observedBalanceMinor': 12755000,
              'bankCode': 'VCB',
              'accountMasked': '•••• 6868',
              'occurredAt': Timestamp.fromDate(DateTime(2026, 11, 27, 11, 0)),
            });

        final remote = NotificationsRemoteDataSource(
          firestore: db,
          firebaseAuth: MockFirebaseAuth(
            signedIn: true,
            mockUser: MockUser(uid: uid),
          ),
          bridge: AndroidNotificationBridge(),
        );
        final bloc = NotificationIngestionBloc(
          repository: NotificationsRepositoryImpl(remote),
        );
        addTearDown(bloc.close);

        // Redacted diagnostics strips full account numbers, OTP, Bearer tokens, email, and phone
        final report = BankSyncDiagnosticsBuilder.build(
          correlationId: 'corr_sync_20261127',
          generatedAt: DateTime.utc(2026, 11, 27, 12, 0),
          listenerPermissionGranted: true,
          pushPermissionGranted: true,
          consentEnabled: true,
          allowlistedPackagesCount: 5,
          connections: [
            BankConnectionEntity(
              id: 'conn_1',
              ownerId: uid,
              provider: 'sepay',
              providerConnectionId: 'conn_1',
              bankCode: 'VCB',
              bankName: 'Vietcombank',
              accountMasked: '0071000886868',
              linkedWalletId: 'w_vcb_1',
              consentStatus: 'revocation_pending',
              status: BankConnectionStatus.pendingRevocation,
              capabilities: BankIntegrationCapability.forBankCode('VCB'),
              lastError:
                  'Bearer tok_live_1234567890abcdef OTP 482910 acc 0071000886868 user@lifeos.vn 0909123456',
            ),
          ],
          notifications: [
            FinancialNotificationEntity(
              id: 'fn_1',
              ownerId: uid,
              transactionId: txId,
              walletId: 'w_vcb_1',
              direction: 'debit',
              amountMinor: 245000,
              bankCode: 'VCB',
              bankName: 'Vietcombank',
              accountMasked: '•••• 6868',
              title: 'Giao dịch ngân hàng',
              body: '-245.000 ₫',
              content: 'WINMART',
              verificationStatus: 'VERIFIED',
              sourceKind: 'sepay_webhook',
              occurredAt: DateTime.utc(2026, 11, 27, 11, 0),
            ),
          ],
          lastReconciliation: const BankReconciliationResult(
            ok: false,
            processedCount: 3,
            invalidCount: 1,
            status: 'incomplete',
            jobId: 'job_42',
            incomplete: true,
            reason: 'Bearer secret_abc_9999999999999 failed',
          ),
        );

        final exported = report.exportRedactedJsonString();
        final decoded = jsonDecode(exported) as Map<String, dynamic>;
        expect(decoded['correlationId'], 'corr_sync_20261127');
        expect((decoded['connectionCounts'] as Map)['total'], 1);
        expect((decoded['connectionCounts'] as Map)['pendingRevocation'], 1);
        expect((decoded['notificationCounts'] as Map)['total'], 1);
        expect((decoded['notificationCounts'] as Map)['verified'], 1);
        expect(exported, isNot(contains('0071000886868')));
        expect(exported, isNot(contains('tok_live_1234567890abcdef')));
        expect(exported, isNot(contains('secret_abc_9999999999999')));
        expect(exported, isNot(contains('482910')));
        expect(exported, isNot(contains('user@lifeos.vn')));
        expect(exported, isNot(contains('0909123456')));

        // Activity reclassification edits categoryName ONLY, leaving all bank provenance intact!
        bloc.add(
          const ActivityTransactionCategoryUpdated(
            userId: uid,
            transactionId: txId,
            categoryName: 'Ăn uống',
            rememberMerchantKeyword: 'WINMART QUAN 7',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 80));

        final afterTx = await db
            .collection('users')
            .doc(uid)
            .collection('transactions')
            .doc(txId)
            .get();
        final d = afterTx.data()!;
        expect(d['categoryName'], 'Ăn uống');
        expect(d['verification'], 'verified');
        expect(d['verificationStatus'], 'VERIFIED');
        expect(d['sourceKind'], 'bankWebhook');
        expect(d['sourceProvider'], 'sepay');
        expect(d['amountMinor'], 245000);
        expect(d['direction'], 'debit');
        expect(d['walletId'], 'w_vcb_1');
        expect(d['externalTransactionId'], 'SP_EXT_889900');
        expect(d['providerEventKey'], 'ev_sp_889900');
        expect(d['referenceCode'], 'FT263319988');
        expect(d['observedBalanceMinor'], 12755000);
        expect(d['bankCode'], 'VCB');
        expect(d['accountMasked'], '•••• 6868');

        final rules = await db
            .collection('users')
            .doc(uid)
            .collection('merchant_rules')
            .get();
        expect(rules.docs.length, 1);
        expect(rules.docs.single.data()['categoryName'], 'Ăn uống');
      },
    );

    testWidgets(
      'NotificationsPrivacyPage copies redacted sync diagnostics and ActivityNotificationsPage reclassifies safely at 360x800 @ 1.25x',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        String? copiedClipboardText;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'Clipboard.setData') {
                final args = call.arguments as Map<dynamic, dynamic>?;
                copiedClipboardText = args?['text'] as String?;
              }
              return null;
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null),
        );

        final db = FakeFirebaseFirestore();
        const uid = 'u_w3_ui';
        await db.collection('users').doc(uid).set({
          'id': uid,
          'email': 'w3ui@lifeos.vn',
          'fullName': 'Minh Anh',
          'onboardingCompleted': true,
        });
        await db
            .collection('users')
            .doc(uid)
            .collection('wallets')
            .doc('wallet_vcb')
            .set({
              'id': 'wallet_vcb',
              'ownerId': uid,
              'name': 'Vietcombank',
              'type': 'bank',
              'bankCode': 'VCB',
              'maskedAccount': '•••• 6868',
              'balanceMinor': 5000000,
              'isEstimatedBalance': true,
            });
        final now = DateTime.now();
        final currentMonthKey =
            '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}';
        await db
            .collection('users')
            .doc(uid)
            .collection('transactions')
            .doc('tx_act_ui_1')
            .set({
              'id': 'tx_act_ui_1',
              'ownerId': uid,
              'walletId': 'wallet_vcb',
              'amountMinor': 160000,
              'direction': 'debit',
              'kind': 'expense',
              'categoryName': 'Mua sắm',
              'merchant': 'PHUC LONG TEA',
              'sourceKind': 'bankWebhook',
              'sourceProvider': 'sepay',
              'verification': 'verified',
              'verificationStatus': 'VERIFIED',
              'externalTransactionId': 'EXT_UI_1',
              'monthKey': currentMonthKey,
              'occurredAt': Timestamp.fromDate(now),
              'createdAt': Timestamp.fromDate(now),
              'updatedAt': Timestamp.fromDate(now),
            });

        final auth = MockFirebaseAuth(
          signedIn: true,
          mockUser: MockUser(
            uid: uid,
            email: 'w3ui@lifeos.vn',
            displayName: 'Minh Anh',
          ),
        );
        await configureDependencies(
          authOverride: auth,
          firestoreOverride: db,
          httpClientOverride: MockClient((_) async => http.Response('{}', 404)),
          googleCalendarTokenOverride: ({required interactive}) async => null,
          financialClassifierOverride: FastTextClassifier(
            useWorkerIsolate: false,
          ),
        );

        await tester.pumpWidget(
          const MediaQuery(
            data: MediaQueryData(
              size: Size(360, 800),
              textScaler: TextScaler.linear(1.25),
            ),
            child: LifeOsApp(),
          ),
        );
        await tester.pumpAndSettle();

        final navCtx = tester.element(find.byType(Scaffold).first);
        GoRouter.of(navCtx).push('/notifications-privacy');
        await tester.pumpAndSettle();
        expect(find.byType(NotificationsPrivacyPage), findsOneWidget);

        final privacyScrollable = find.descendant(
          of: find.byType(NotificationsPrivacyPage),
          matching: find.byType(Scrollable),
        );
        final advToggle = find.byKey(
          const Key('bank_privacy_advanced_mode_toggle'),
        );
        await tester.scrollUntilVisible(
          advToggle,
          240,
          scrollable: privacyScrollable.first,
        );
        await tester.pumpAndSettle();
        await tester.tap(advToggle);
        await tester.pumpAndSettle();

        final copyDiagBtn = find.byKey(
          const Key('copy_bank_sync_diagnostics_btn'),
        );
        await tester.scrollUntilVisible(
          copyDiagBtn,
          160,
          scrollable: privacyScrollable.first,
        );
        await tester.pumpAndSettle();
        await tester.tap(copyDiagBtn);
        await tester.pumpAndSettle();

        expect(copiedClipboardText, isNotNull);
        final diagMap =
            jsonDecode(copiedClipboardText!) as Map<String, dynamic>;
        expect(diagMap['correlationId'], isNotEmpty);
        expect(copiedClipboardText, isNot(contains('w3ui@lifeos.vn')));
        expect(tester.takeException(), isNull);

        // Navigate to ActivityNotificationsPage & reclassify transaction category cleanly
        final navCtx2 = tester.element(find.byType(Scaffold).first);
        GoRouter.of(navCtx2).push('/activity-notifications');
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 120)),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ActivityNotificationsPage), findsOneWidget);

        final reclassifyBtn = find.byKey(
          const Key('reclassify_tx_btn_tx_act_ui_1'),
        );
        final actListScrollable = find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        );
        if (actListScrollable.evaluate().isNotEmpty) {
          await tester.scrollUntilVisible(
            reclassifyBtn,
            160,
            scrollable: actListScrollable.first,
          );
          await tester.pumpAndSettle();
        }
        await tester.ensureVisible(reclassifyBtn);
        await tester.tap(reclassifyBtn);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('reclassify_chip_Ăn uống')));
        await tester.pumpAndSettle();
        final confirmBtn = find.byKey(const Key('confirm_reclassify_tx_btn'));
        await tester.ensureVisible(confirmBtn);
        await tester.tap(confirmBtn);
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 120)),
        );
        await tester.pumpAndSettle();

        final updatedTx = await db
            .collection('users')
            .doc(uid)
            .collection('transactions')
            .doc('tx_act_ui_1')
            .get();
        expect(updatedTx.data()?['categoryName'], 'Ăn uống');
        expect(updatedTx.data()?['verificationStatus'], 'VERIFIED');
        expect(updatedTx.data()?['externalTransactionId'], 'EXT_UI_1');
        expect(tester.takeException(), isNull);
      },
    );
  });
}
