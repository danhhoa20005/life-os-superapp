import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:life_os/core/widgets/lifeos_legal_policy_dialogs.dart';

List<String> _extractPubspecDependencies(String pubspecContent) {
  final lines = pubspecContent.split(RegExp(r'\r?\n'));
  var inDependencies = false;
  final packages = <String>[];

  for (final line in lines) {
    final trimmed = line.trim();
    if (trimmed == 'dependencies:') {
      inDependencies = true;
      continue;
    }
    if (inDependencies &&
        line.isNotEmpty &&
        !line.startsWith(' ') &&
        !line.startsWith('#')) {
      break;
    }
    if (!inDependencies || trimmed.isEmpty || trimmed.startsWith('#')) {
      continue;
    }
    final match = RegExp(r'^  ([a-zA-Z0-9_]+):').firstMatch(line);
    if (match != null) {
      packages.add(match.group(1)!);
    }
  }
  return packages;
}

void main() {
  group('W6 X14.01 & X14.02 — Privacy, Delete Account & Play Compliance', () {
    late String privacyHtml;
    late String deleteHtml;
    late String complianceDoc;
    late String legalDialogsDart;
    late String mainManifest;
    late String playManifest;
    late String githubManifest;
    late String pubspecYaml;

    setUpAll(() {
      privacyHtml = File('web/privacy-policy.html').readAsStringSync();
      deleteHtml = File('web/delete-account.html').readAsStringSync();
      complianceDoc = File(
        'docs/upgrade_v2/PRIVACY_AND_PLAY_COMPLIANCE.md',
      ).readAsStringSync();
      legalDialogsDart = File(
        'lib/core/widgets/lifeos_legal_policy_dialogs.dart',
      ).readAsStringSync();
      mainManifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();
      playManifest = File(
        'android/app/src/play/AndroidManifest.xml',
      ).readAsStringSync();
      githubManifest = File(
        'android/app/src/github/AndroidManifest.xml',
      ).readAsStringSync();
      pubspecYaml = File('pubspec.yaml').readAsStringSync();
    });

    test(
      '1. Static HTML pages are valid, responsive, Light/Dark compatible, bilingual, and free of trackers or placeholders',
      () {
        for (final entry in <String, String>{
          'web/privacy-policy.html': privacyHtml,
          'web/delete-account.html': deleteHtml,
        }.entries) {
          final name = entry.key;
          final html = entry.value;
          final lower = html.toLowerCase();

          expect(html, contains('<!DOCTYPE html>'), reason: name);
          expect(html, contains('<html lang="vi">'), reason: name);
          expect(html, contains('<title>'), reason: name);
          expect(html, contains('name="viewport"'), reason: name);
          expect(html, contains('prefers-color-scheme: dark'), reason: name);
          expect(html, contains('lang="en"'), reason: name);
          expect(html, contains('</html>'), reason: name);
          expect(html, contains('vn.lifeos.app.life_os'), reason: name);
          expect(html, contains('Public Logged-Out Access'), reason: name);

          // Zero external scripts, zero trackers, zero placeholder domains/markers
          expect(
            RegExp(r'<script[^>]+src\s*=', caseSensitive: false).hasMatch(html),
            isFalse,
            reason: '$name must not load third-party scripts',
          );
          for (final forbidden in const <String>[
            'googletagmanager',
            'google-analytics',
            'gtag(',
            'fbevents',
            'mixpanel',
            'amplitude',
            'example.com',
            'TODO',
            'FIXME',
            'TBD',
          ]) {
            expect(
              lower,
              isNot(contains(forbidden.toLowerCase())),
              reason: '$name must not contain $forbidden',
            );
          }
        }
      },
    );

    test(
      '2. Support email and public policy URLs match identically across Web HTML, Compliance Doc, and In-App Dialog',
      () {
        const expectedEmail = 'support@lifeos.vn';
        const expectedPrivacyUrl =
            'https://life-os-vn-2026.web.app/privacy-policy.html';
        const expectedDeleteUrl =
            'https://life-os-vn-2026.web.app/delete-account.html';

        expect(LifeOsLegalPolicyUrls.supportEmail, equals(expectedEmail));
        expect(
          LifeOsLegalPolicyUrls.privacyPolicyUrl,
          equals(expectedPrivacyUrl),
        );
        expect(
          LifeOsLegalPolicyUrls.accountDeletionUrl,
          equals(expectedDeleteUrl),
        );

        expect(legalDialogsDart, contains(expectedEmail));
        expect(privacyHtml, contains(expectedEmail));
        expect(privacyHtml, contains(expectedPrivacyUrl));
        expect(privacyHtml, contains(expectedDeleteUrl));
        expect(privacyHtml, contains('/delete-account.html'));

        expect(deleteHtml, contains(expectedEmail));
        expect(deleteHtml, contains('/privacy-policy.html'));

        expect(complianceDoc, contains(expectedEmail));
        expect(complianceDoc, contains(expectedPrivacyUrl));
        expect(complianceDoc, contains(expectedDeleteUrl));
      },
    );

    test(
      '3. web/privacy-policy.html truthfully reflects Android manifests & current v3.27.x runtime behavior',
      () {
        // Android manifests must NEVER declare SMS or Call Log permissions
        for (final manifest in <String>[
          mainManifest,
          playManifest,
          githubManifest,
        ]) {
          expect(manifest, isNot(contains('READ_SMS')));
          expect(manifest, isNot(contains('RECEIVE_SMS')));
          expect(manifest, isNot(contains('SEND_SMS')));
          expect(manifest, isNot(contains('READ_CALL_LOG')));
        }

        // Play vs GitHub OTA permission separation
        expect(githubManifest, contains('REQUEST_INSTALL_PACKAGES'));
        expect(
          playManifest,
          contains(
            '<uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES" tools:node="remove"/>',
          ),
        );

        // Date & no-SMS / no-CallLog disclosure
        expect(privacyHtml, contains('27/11/2026'));
        expect(privacyHtml, contains('2026-11-27'));
        expect(
          privacyHtml,
          contains('KHÔNG đọc SMS, Google Messages hay Nhật ký cuộc gọi'),
        );
        expect(privacyHtml, contains('No SMS / No Call Log Access'));

        // Notification Access opt-in & fallback
        expect(privacyHtml, contains('BIND_NOTIFICATION_LISTENER_SERVICE'));
        expect(privacyHtml, contains('Notification Access'));
        expect(privacyHtml, contains('opt-in'));
        expect(privacyHtml, contains('OTP'));

        // Honest Voice / Microphone disclosure (OS speech in v3.27.x, NO bundled offline ASR)
        expect(privacyHtml, contains('RECORD_AUDIO'));
        expect(privacyHtml, contains('SpeechRecognizer'));
        expect(
          privacyHtml,
          contains('chưa tích hợp sẵn mô hình ASR offline đóng gói'),
        );
        expect(privacyHtml, contains('v3.28.x'));
        expect(
          privacyHtml,
          contains(
            'does <strong>not</strong> ship a bundled offline ASR model',
          ),
        );

        // Opt-in Gemini, Strict Offline, Google Calendar, Local Vault, Non-medical / Non-lending
        expect(privacyHtml, contains('Gemini'));
        expect(privacyHtml, contains('Chế độ Offline Nghiêm ngặt'));
        expect(privacyHtml, contains('Strict Offline'));
        expect(
          privacyHtml,
          contains('https://www.googleapis.com/auth/calendar.events'),
        );
        expect(privacyHtml, contains('AES-256-GCM'));
        expect(privacyHtml, contains('localDeviceOnlyBinary'));
        expect(
          privacyHtml,
          contains(
            'KHÔNG cung cấp tư vấn Y tế, Chẩn đoán bệnh hay Quản lý Thuốc',
          ),
        );
        expect(
          privacyHtml,
          contains('KHÔNG cung cấp dịch vụ Cho vay, Đầu tư tài chính'),
        );
        expect(privacyHtml, contains('Data Safety'));
        expect(privacyHtml, contains('không bán dữ liệu cá nhân'));
      },
    );

    test(
      '4. web/delete-account.html covers both in-app and logged-out web deletion, data scope, anonymization, and SLA',
      () {
        expect(deleteHtml, contains('Hồ sơ &amp; Bảo mật Tài khoản'));
        expect(deleteHtml, contains('Xóa tài khoản'));
        expect(deleteHtml, contains('FAMILY_OWNER_TRANSFER_REQUIRED'));
        expect(deleteHtml, contains('REQUIRES_RECENT_LOGIN'));
        expect(deleteHtml, contains('auth_time &le; 300s'));
        expect(deleteHtml, contains('deleteUserAccountData'));
        expect(deleteHtml, contains('15 phút'));
        expect(deleteHtml, contains('SePay'));
        expect(deleteHtml, contains('Google Calendar'));
        expect(deleteHtml, contains('FCM'));

        expect(deleteHtml, contains('id="deleteForm"'));
        expect(deleteHtml, contains('7 ngày làm việc'));
        expect(deleteHtml, contains('7 business days'));

        // Deleted vs shared group anonymization vs minimal PII-redacted retention
        expect(deleteHtml, contains('Dữ liệu bị xóa hoàn toàn 100%'));
        expect(deleteHtml, contains('Dữ liệu chia sẻ nhóm'));
        expect(deleteHtml, contains('ẩn danh hóa'));
        expect(deleteHtml, contains('account_deletion_jobs'));
        expect(deleteHtml, contains('account_deletion_tombstones'));
        expect(deleteHtml, contains('30 ngày'));
      },
    );

    test(
      '5. docs/upgrade_v2/PRIVACY_AND_PLAY_COMPLIANCE.md has checkedDate 2026-11-27, Policy Matrix, and 1-1 pubspec SDK Data Flow Map',
      () {
        expect(complianceDoc, contains('2026-11-27'));
        expect(complianceDoc, contains('X14.01'));
        expect(complianceDoc, contains('X14.02'));
        expect(
          complianceDoc,
          contains(
            '| Requirement | Official Source URL | Applicability | Current Repo Evidence | Owner | Status |',
          ),
        );

        // Required Policy Statuses
        expect(complianceDoc, contains('COMPLIANT_CODE'));
        expect(complianceDoc, contains('NEEDS_OWNER_CONSOLE_VERIFY'));
        expect(complianceDoc, contains('BLOCKED_EXTERNAL'));

        // Required Policy Domains
        for (final topic in const <String>[
          'Target API Level',
          '16 KB ELF Page Size Alignment',
          'Android App Bundle (`.aab`) & Play App Signing',
          'Data Safety Form Answers',
          'Account Deletion Policy',
          'Sensitive Permissions: No SMS / Call Log',
          'Sensitive Permissions: Notification Access',
          'Exact Alarms',
          'App Updates / Device & Network Abuse',
          'Financial & Health Features',
          'Truth in Advertising',
          'Closed Testing',
        ]) {
          expect(
            complianceDoc,
            contains(topic),
            reason: 'Policy Matrix must cover "$topic"',
          );
        }

        // Verify 1-1 parity with ALL dependencies declared in pubspec.yaml
        final declaredPackages = _extractPubspecDependencies(pubspecYaml);
        expect(declaredPackages, isNotEmpty);
        for (final pkg in declaredPackages) {
          expect(
            complianceDoc,
            contains('`$pkg`'),
            reason:
                'SDK Data Flow Map must account for pubspec dependency "$pkg"',
          );
        }
      },
    );
  });
}
