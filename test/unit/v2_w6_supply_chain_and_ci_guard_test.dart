import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

String _sha256File(File file) {
  return sha256.convert(file.readAsBytesSync()).toString().toLowerCase();
}

Map<String, String> _propsMap(Map<String, dynamic> component) {
  final out = <String, String>{};
  final rawProps = component['properties'];
  if (rawProps is List) {
    for (final entry in rawProps) {
      if (entry is Map) {
        final k = entry['name']?.toString();
        final v = entry['value']?.toString();
        if (k != null && v != null) {
          out[k] = v;
        }
      }
    }
  }
  return out;
}

List<RegExp> _buildForbiddenSecretPatterns() {
  return <RegExp>[
    RegExp(
      '-----BEGIN '
      '(?:RSA|EC|DSA|OPENSSH|PGP|ENCRYPTED )?'
      'PRIVATE '
      'KEY-----',
    ),
    RegExp(
      r'\b'
      'gh[pousr]_'
      r'[A-Za-z0-9_]{20,}\b',
    ),
    RegExp(
      r'\b'
      'sk-'
      r'(?:proj-|live-|test-)?[A-Za-z0-9_-]{20,}\b',
    ),
    RegExp(
      r'\b'
      'AKIA'
      r'[0-9A-Z]{16}\b',
    ),
    RegExp(
      r'\b'
      'ya29\\.'
      r'[0-9A-Za-z_-]{16,}\b',
    ),
    RegExp(
      r'\b'
      'AIza'
      r'[0-9A-Za-z_-]{20,}\b',
    ),
  ];
}

void main() {
  const sbomPath = 'docs/upgrade_v2/SBOM_CYCLONEDX.json';
  const scanReportPath =
      'docs/upgrade_v2/SUPPLY_CHAIN_AND_STATIC_SCAN_REPORT.md';
  const runbookPath = 'docs/upgrade_v2/INCIDENT_AND_ROLLBACK_RUNBOOK.md';
  const ciWorkflowPath = '.github/workflows/ci.yml';

  group('1. X12.02 CycloneDX 1.5 SBOM & Model Hashes', () {
    test(
      'SBOM_CYCLONEDX.json is valid CycloneDX 1.5 with critical packages, FastText hashes & zero secrets',
      () {
        final sbomFile = File(sbomPath);
        expect(sbomFile.existsSync(), isTrue, reason: 'Missing $sbomPath');

        final rawJson = sbomFile.readAsStringSync();
        for (final rx in _buildForbiddenSecretPatterns()) {
          expect(
            rx.hasMatch(rawJson),
            isFalse,
            reason: 'Raw secret pattern ${rx.pattern} found in $sbomPath',
          );
        }

        final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
        expect(decoded['bomFormat'], equals('CycloneDX'));
        expect(decoded['specVersion'], equals('1.5'));
        expect(decoded[r'$schema'].toString(), contains('bom-1.5.schema.json'));
        expect(decoded['serialNumber'].toString(), startsWith('urn:uuid:'));

        final metadata = decoded['metadata'] as Map<String, dynamic>;
        final rootComp = metadata['component'] as Map<String, dynamic>;
        expect(rootComp['name'], equals('life_os'));

        final components = (decoded['components'] as List)
            .cast<Map<String, dynamic>>();
        expect(components.length, greaterThanOrEqualTo(380));

        // Unique bom-ref invariant
        final refs = components.map((c) => c['bom-ref']?.toString()).toList();
        expect(refs.every((r) => r != null && r.isNotEmpty), isTrue);
        expect(refs.toSet().length, equals(refs.length));

        final byEcosystem = <String, int>{};
        final byName = <String, List<Map<String, dynamic>>>{};
        for (final comp in components) {
          final props = _propsMap(comp);
          final eco = props['lifeos:ecosystem'] ?? '';
          byEcosystem[eco] = (byEcosystem[eco] ?? 0) + 1;
          final name = comp['name'].toString();
          byName.putIfAbsent(name, () => <Map<String, dynamic>>[]).add(comp);
        }

        expect(byEcosystem['pub'], greaterThanOrEqualTo(120));
        expect(byEcosystem['npm'], greaterThanOrEqualTo(250));
        expect(byEcosystem['ml-model'], equals(8));

        const expectedCritical = <String, ({String eco, String lockfile})>{
          'flutter_bloc': (eco: 'pub', lockfile: 'pubspec.lock'),
          'cryptography': (eco: 'pub', lockfile: 'pubspec.lock'),
          'firebase_core': (eco: 'pub', lockfile: 'pubspec.lock'),
          'firebase-admin': (
            eco: 'npm',
            lockfile: 'functions/package-lock.json',
          ),
          'firebase-functions': (
            eco: 'npm',
            lockfile: 'functions/package-lock.json',
          ),
        };

        for (final entry in expectedCritical.entries) {
          final matches = byName[entry.key];
          expect(
            matches,
            isNotNull,
            reason: 'Missing critical package ${entry.key} in SBOM',
          );
          final comp = matches!.first;
          final props = _propsMap(comp);
          expect(props['lifeos:ecosystem'], equals(entry.value.eco));
          expect(props['lifeos:lockfile'], equals(entry.value.lockfile));
          expect(comp['version'].toString(), isNotEmpty);
          expect(
            comp['purl'].toString(),
            startsWith('pkg:${entry.value.eco}/'),
          );
        }

        // Verify live SHA-256 hashes of every file in assets/models/ (including FastText .ftq)
        final modelFiles =
            Directory('assets/models').listSync().whereType<File>().toList()
              ..sort((a, b) => a.path.compareTo(b.path));
        expect(modelFiles.length, equals(8));

        for (final modelFile in modelFiles) {
          final name = modelFile.uri.pathSegments.last;
          final liveSha = _sha256File(modelFile);
          final matches = byName[name];
          expect(matches, isNotNull, reason: 'SBOM missing model asset $name');
          final comp = matches!.first;
          final hashes = (comp['hashes'] as List).cast<Map<String, dynamic>>();
          final shaEntry = hashes.firstWhere(
            (h) => h['alg'] == 'SHA-256',
            orElse: () => <String, dynamic>{},
          );
          expect(
            shaEntry['content'],
            equals(liveSha),
            reason: 'SBOM SHA-256 mismatch for $name',
          );
        }

        // Explicitly double-check both production FastText model files are flagged integrated
        for (final ftqName in const <String>[
          'vn_financial_fasttext_v1.ftq',
          'vn_money_split_fasttext_v1.ftq',
        ]) {
          final props = _propsMap(byName[ftqName]!.first);
          expect(props['lifeos:runtime_integrated'], equals('true'));
          expect(
            props['lifeos:runtime_status'],
            equals('production_offline_fasttext'),
          );
        }
      },
    );
  });

  group('2. X12.02 / X12.03 Supply Chain & Static Readiness Report', () {
    test(
      'SUPPLY_CHAIN_AND_STATIC_SCAN_REPORT.md contains SBOM counts, npm audit triage, licenses, static checks & honest NOT RUN',
      () {
        final reportFile = File(scanReportPath);
        expect(
          reportFile.existsSync(),
          isTrue,
          reason: 'Missing $scanReportPath',
        );
        final txt = reportFile.readAsStringSync();

        for (final rx in _buildForbiddenSecretPatterns()) {
          expect(
            rx.hasMatch(txt),
            isFalse,
            reason: 'Secret pattern ${rx.pattern} leaked into $scanReportPath',
          );
        }

        for (final requiredToken in const <String>[
          'X12.02',
          'X12.03',
          'CycloneDX 1.5',
          'pubspec.lock',
          'functions/package-lock.json',
          'assets/models/',
          'npm audit --json --omit=dev',
          'uuid',
          'firebase-admin',
          'FastText',
          'Vosk',
          'Sherpa-ONNX',
          'CC-BY-NC-ND-4.0',
          'android_allow_backup_false',
          'release_cleartext_traffic_disabled',
          'play_manifest_removes_restricted_permissions',
          'ndk_cpp_16kb_page_size_linker_flag',
          'MobSF',
          'JADX',
          'Gitleaks',
          'NOT RUN',
        ]) {
          expect(
            txt,
            contains(requiredToken),
            reason: '$scanReportPath missing required token "$requiredToken"',
          );
        }
      },
    );
  });

  group('3. X15.01-X15.05 Incident, Telemetry, Capacity & Support Runbook', () {
    test(
      'INCIDENT_AND_ROLLBACK_RUNBOOK.md covers X15.01..X15.05, 10 metrics, 8 steps, 4 drills, honest NOT RUN & MAU capacity',
      () {
        final runbookFile = File(runbookPath);
        expect(
          runbookFile.existsSync(),
          isTrue,
          reason: 'Missing $runbookPath',
        );
        final txt = runbookFile.readAsStringSync();

        for (final rx in _buildForbiddenSecretPatterns()) {
          expect(
            rx.hasMatch(txt),
            isFalse,
            reason: 'Secret pattern ${rx.pattern} leaked into $runbookPath',
          );
        }

        // X15.01 Structured Telemetry Contract
        for (final token in const <String>[
          'X15.01',
          'correlationId',
          'eventCode',
          'status',
          'latencyMs',
          'retryCount',
          'env',
          'appVersion',
          'queued',
          'committed',
        ]) {
          expect(txt, contains(token), reason: 'X15.01 missing "$token"');
        }

        // X15.02 Monitoring & Alert SLO Matrix (all 10 metrics + dedup)
        for (final token in const <String>[
          'X15.02',
          'Crash-free sessions',
          'ANR rate',
          'Auth errors',
          'Ledger reconciliation drift',
          'Stale deletion jobs',
          'Webhook backlog age',
          'Dead-letter queue count',
          'FCM failure rate',
          'Sync conflicts',
          'Storage / Billing spike',
          'Dedup',
        ]) {
          expect(txt, contains(token), reason: 'X15.02 missing "$token"');
        }

        // X15.03 Incident Response 8 steps + 4 Drills + honest NOT RUN for staging
        for (final token in const <String>[
          'X15.03',
          'Detect',
          'Classify',
          'Contain via feature flags',
          'Preserve redacted evidence',
          'Assess scope',
          'Recover from snapshot/checkpoint',
          'Verify invariants',
          'Postmortem',
          'Drill 1',
          'Drill 2',
          'Drill 3',
          'Drill 4',
          'allow_key_rotation',
          'NOT RUN',
          'X13.03',
          'BLOCKED',
        ]) {
          expect(txt, contains(token), reason: 'X15.03 missing "$token"');
        }

        // X15.04 Cost & Capacity Model (27/11/2026)
        for (final token in const <String>[
          'X15.04',
          '27/11/2026',
          '1.000 MAU',
          '10.000 MAU',
          '50.000 MAU',
          '20.160 invocations',
          'BYOK',
          'allow_paid_billing_change',
        ]) {
          expect(txt, contains(token), reason: 'X15.04 missing "$token"');
        }

        // X15.05 Support, Diagnostics & Maintenance Lifecycle
        for (final token in const <String>[
          'X15.05',
          'buildRedactedSyncDiagnostics',
          'support@lifeos.vn',
          'delete-account.html',
          'Sev0',
          'Sev3',
          'SLA',
        ]) {
          expect(txt, contains(token), reason: 'X15.05 missing "$token"');
        }
      },
    );
  });

  group('4. X12.02 & X02.05 CI Workflow Least-Privilege & Fork PR Guard', () {
    test(
      'ci.yml enforces contents:read on verification jobs, runs SBOM/reconciliation/emulator checks & isolates fork PR secrets',
      () {
        final ciFile = File(ciWorkflowPath);
        expect(ciFile.existsSync(), isTrue, reason: 'Missing $ciWorkflowPath');
        final ci = ciFile.readAsStringSync().replaceAll('\r\n', '\n');

        // Top-level and job-level least privilege
        expect(ci, contains('permissions:\n  contents: read'));
        expect(
          RegExp(r'permissions:\s*\n\s*contents:\s*read').allMatches(ci).length,
          greaterThanOrEqualTo(5),
          reason:
              'Top-level + all 4 verification jobs must explicitly declare contents: read',
        );
        expect(ci, isNot(contains('write-all')));

        // Supply chain & SBOM verification job
        expect(ci, contains('verify-supply-chain-and-sbom:'));
        expect(
          ci,
          contains(
            'python scripts/generate_sbom_and_supply_chain_audit.py --check',
          ),
        );
        expect(ci, contains('docs/upgrade_v2/SBOM_CYCLONEDX.json'));
        expect(ci, contains('actions/upload-artifact@v4'));

        // Reconciliation & Emulator security checks
        expect(ci, contains('reconciliation_audit.test.js'));
        expect(ci, contains('run_emulator_rules_tests.mjs'));
        expect(ci, contains('realtime_banking.test.js'));
        expect(ci, contains('account_deletion.test.js'));
        expect(ci, contains('family_invites.test.js'));

        // Fork PR guard: signing secrets isolated strictly to publish-android-ota-release
        expect(
          ci,
          contains(
            'github.event.pull_request.head.repo.full_name == github.repository',
          ),
        );
        expect(ci, contains("github.event_name == 'push'"));

        final publishIdx = ci.indexOf('publish-android-ota-release:');
        expect(publishIdx, greaterThan(0));
        final prePublishSection = ci.substring(0, publishIdx);
        for (final secretName in const <String>[
          'LIFEOS_RELEASE_KEYSTORE_BASE64',
          'LIFEOS_RELEASE_STORE_PASSWORD',
          'LIFEOS_RELEASE_KEY_ALIAS',
          'LIFEOS_RELEASE_KEY_PASSWORD',
          r'${{ secrets.',
        ]) {
          expect(
            prePublishSection,
            isNot(contains(secretName)),
            reason:
                'Verification/PR jobs before publish-android-ota-release must never reference $secretName',
          );
        }

        // Fail-closed signing remains enforced
        expect(ci, contains("LIFEOS_REQUIRE_RELEASE_SIGNING: 'true'"));
        expect(ci, contains("LIFEOS_ALLOW_DEBUG_SIGNED_RELEASE: 'false'"));
      },
    );
  });
}
