import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

String _resolvePythonExecutable() {
  for (final candidate in const <String>['python', 'python3']) {
    try {
      final res = Process.runSync(candidate, const <String>['--version']);
      if (res.exitCode == 0) {
        return candidate;
      }
    } on ProcessException {
      // Try next python executable candidate.
    }
  }
  throw StateError('Neither python nor python3 was found in PATH.');
}

int _crc32(Uint8List bytes) {
  var crc = 0xFFFFFFFF;
  for (final b in bytes) {
    crc ^= b;
    for (var i = 0; i < 8; i++) {
      final mask = -(crc & 1);
      crc = (crc >>> 1) ^ (0xEDB88320 & mask);
    }
  }
  return crc ^ 0xFFFFFFFF;
}

/// Builds an ELF64 shared object (EM_AARCH64) with two PT_LOAD segments
/// having the requested [pAlign] (e.g. 16384 for 16 KB, 4096 for 4 KB).
Uint8List _buildSyntheticElf64({required int pAlign}) {
  const ehdrSize = 64;
  const phdrSize = 56;
  const phNum = 2;
  const totalSize = ehdrSize + phdrSize * phNum;
  final buf = ByteData(totalSize);

  // ELF magic + EI_CLASS=2 (ELF64), EI_DATA=1 (LSB), EI_VERSION=1
  buf.setUint8(0, 0x7F);
  buf.setUint8(1, 0x45); // 'E'
  buf.setUint8(2, 0x4C); // 'L'
  buf.setUint8(3, 0x46); // 'F'
  buf.setUint8(4, 2);
  buf.setUint8(5, 1);
  buf.setUint8(6, 1);

  buf.setUint16(16, 3, Endian.little); // e_type = ET_DYN
  buf.setUint16(18, 183, Endian.little); // e_machine = EM_AARCH64
  buf.setUint32(20, 1, Endian.little); // e_version = EV_CURRENT
  buf.setUint64(24, 0, Endian.little); // e_entry
  buf.setUint64(32, ehdrSize, Endian.little); // e_phoff
  buf.setUint64(40, 0, Endian.little); // e_shoff
  buf.setUint32(48, 0, Endian.little); // e_flags
  buf.setUint16(52, ehdrSize, Endian.little); // e_ehsize
  buf.setUint16(54, phdrSize, Endian.little); // e_phentsize
  buf.setUint16(56, phNum, Endian.little); // e_phnum

  for (var i = 0; i < phNum; i++) {
    final off = ehdrSize + i * phdrSize;
    buf.setUint32(off + 0, 1, Endian.little); // p_type = PT_LOAD
    buf.setUint32(off + 4, i == 0 ? 5 : 6, Endian.little); // PF_R|X / PF_R|W
    buf.setUint64(off + 8, 0, Endian.little); // p_offset
    buf.setUint64(off + 16, i * pAlign, Endian.little); // p_vaddr
    buf.setUint64(off + 24, i * pAlign, Endian.little); // p_paddr
    buf.setUint64(off + 32, totalSize, Endian.little); // p_filesz
    buf.setUint64(off + 40, totalSize, Endian.little); // p_memsz
    buf.setUint64(off + 48, pAlign, Endian.little); // p_align
  }

  return buf.buffer.asUint8List();
}

class _ZipEntrySpec {
  _ZipEntrySpec({required this.name, required this.data, this.alignDataTo = 0});

  final String name;
  final Uint8List data;
  final int alignDataTo;
}

class _WrittenEntryMeta {
  _WrittenEntryMeta({
    required this.nameBytes,
    required this.crc,
    required this.size,
    required this.localHeaderOffset,
  });

  final Uint8List nameBytes;
  final int crc;
  final int size;
  final int localHeaderOffset;
}

/// Writes a valid ZIP_STORED archive where entries with [alignDataTo] > 0 have
/// their Local File Header extra length padded so data_offset % alignDataTo == 0.
Uint8List _buildStoredZipArchive(List<_ZipEntrySpec> entries) {
  final out = BytesBuilder(copy: false);
  final metas = <_WrittenEntryMeta>[];
  var cursor = 0;

  for (final entry in entries) {
    final nameBytes = Uint8List.fromList(utf8.encode(entry.name));
    final crc = _crc32(entry.data);
    final size = entry.data.length;
    var extraLen = 0;
    if (entry.alignDataTo > 0) {
      final unalignedEnd = cursor + 30 + nameBytes.length;
      extraLen =
          (entry.alignDataTo - (unalignedEnd % entry.alignDataTo)) %
          entry.alignDataTo;
    }

    final lfh = ByteData(30);
    lfh.setUint32(0, 0x04034B50, Endian.little);
    lfh.setUint16(4, 20, Endian.little); // version needed
    lfh.setUint16(6, 0, Endian.little); // flags
    lfh.setUint16(8, 0, Endian.little); // method = ZIP_STORED
    lfh.setUint16(10, 0, Endian.little); // mod time
    lfh.setUint16(12, 0x5421, Endian.little); // mod date
    lfh.setUint32(14, crc, Endian.little);
    lfh.setUint32(18, size, Endian.little);
    lfh.setUint32(22, size, Endian.little);
    lfh.setUint16(26, nameBytes.length, Endian.little);
    lfh.setUint16(28, extraLen, Endian.little);

    metas.add(
      _WrittenEntryMeta(
        nameBytes: nameBytes,
        crc: crc,
        size: size,
        localHeaderOffset: cursor,
      ),
    );

    out.add(lfh.buffer.asUint8List());
    out.add(nameBytes);
    if (extraLen > 0) {
      out.add(Uint8List(extraLen));
    }
    out.add(entry.data);
    cursor += 30 + nameBytes.length + extraLen + size;
  }

  final cdOffset = cursor;
  var cdSize = 0;
  for (final m in metas) {
    final cdh = ByteData(46);
    cdh.setUint32(0, 0x02014B50, Endian.little);
    cdh.setUint16(4, 20, Endian.little); // version made by
    cdh.setUint16(6, 20, Endian.little); // version needed
    cdh.setUint16(8, 0, Endian.little); // flags
    cdh.setUint16(10, 0, Endian.little); // method = ZIP_STORED
    cdh.setUint16(12, 0, Endian.little); // mod time
    cdh.setUint16(14, 0x5421, Endian.little); // mod date
    cdh.setUint32(16, m.crc, Endian.little);
    cdh.setUint32(20, m.size, Endian.little);
    cdh.setUint32(24, m.size, Endian.little);
    cdh.setUint16(28, m.nameBytes.length, Endian.little);
    cdh.setUint16(30, 0, Endian.little); // extra len in CD
    cdh.setUint16(32, 0, Endian.little); // comment len
    cdh.setUint16(34, 0, Endian.little); // disk number start
    cdh.setUint16(36, 0, Endian.little); // internal attrs
    cdh.setUint32(38, 0, Endian.little); // external attrs
    cdh.setUint32(42, m.localHeaderOffset, Endian.little);

    out.add(cdh.buffer.asUint8List());
    out.add(m.nameBytes);
    cdSize += 46 + m.nameBytes.length;
  }

  final eocd = ByteData(22);
  eocd.setUint32(0, 0x06054B50, Endian.little);
  eocd.setUint16(4, 0, Endian.little);
  eocd.setUint16(6, 0, Endian.little);
  eocd.setUint16(8, metas.length, Endian.little);
  eocd.setUint16(10, metas.length, Endian.little);
  eocd.setUint32(12, cdSize, Endian.little);
  eocd.setUint32(16, cdOffset, Endian.little);
  eocd.setUint16(20, 0, Endian.little);
  out.add(eocd.buffer.asUint8List());

  return out.toBytes();
}

List<RegExp> _forbiddenSecretPatterns() {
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
  ];
}

void main() {
  late String pythonExe;
  late Directory tempDir;

  setUpAll(() {
    pythonExe = _resolvePythonExecutable();
    tempDir = Directory.systemTemp.createTempSync('lifeos_w7_artifact_test_');
  });

  tearDownAll(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('1. X14.03 Repo Preflight Verification Gate', () {
    test(
      'verify_release_artifacts.py --repo-preflight --json exits 0 and verifies Play vs GitHub & fail-closed signing',
      () {
        final proc = Process.runSync(pythonExe, const <String>[
          'scripts/verify_release_artifacts.py',
          '--repo-preflight',
          '--json',
        ]);

        expect(
          proc.exitCode,
          equals(0),
          reason: 'stderr: ${proc.stderr}\nstdout: ${proc.stdout}',
        );

        final decoded =
            jsonDecode(proc.stdout.toString()) as Map<String, dynamic>;
        expect(decoded['mode'], equals('repo-preflight'));
        expect(decoded['ok'], isTrue);
        expect(
          decoded['expected_application_id'],
          equals('vn.lifeos.app.life_os'),
        );

        final pubspecMeta = decoded['pubspec'] as Map<String, dynamic>;
        expect(pubspecMeta['version_name'], equals('3.27.4'));
        expect(pubspecMeta['version_code'], equals(49));

        final checks = (decoded['checks'] as List).cast<Map<String, dynamic>>();
        final byId = <String, Map<String, dynamic>>{
          for (final c in checks) c['id'].toString(): c,
        };

        for (final requiredCheckId in const <String>[
          'pubspec_version_valid',
          'gradle_application_id_and_namespace',
          'gradle_sdk_and_version_sync',
          'gradle_flavor_buildconfig_isolation',
          'gradle_release_r8_and_shrinker',
          'gradle_release_signing_fail_closed',
          'ndk_16kb_page_size_linker_flag',
          'main_manifest_security_hardening',
          'play_flavor_manifest_policy',
          'github_flavor_manifest_policy',
          'network_security_config_release_and_debug',
          'backup_and_extraction_exclusions',
          'expected_certs_pinned_and_debug_blocked',
        ]) {
          expect(
            byId.containsKey(requiredCheckId),
            isTrue,
            reason: 'Missing check $requiredCheckId',
          );
          expect(
            byId[requiredCheckId]!['ok'],
            isTrue,
            reason: 'Check $requiredCheckId failed: ${byId[requiredCheckId]}',
          );
        }

        // Verify Play removed permissions & GitHub kept OTA scope
        final playMeta =
            byId['play_flavor_manifest_policy']!['metadata']
                as Map<String, dynamic>;
        final playEffective = (playMeta['effective_permissions'] as List)
            .cast<String>();
        final playRemoved = (playMeta['removed_permissions'] as List)
            .cast<String>();
        expect(
          playRemoved,
          containsAll(const <String>[
            'android.permission.REQUEST_INSTALL_PACKAGES',
            'android.permission.USE_EXACT_ALARM',
            'android.permission.USE_FULL_SCREEN_INTENT',
            'android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS',
          ]),
        );
        expect(
          playEffective,
          isNot(contains('android.permission.REQUEST_INSTALL_PACKAGES')),
        );
        expect(playEffective, isNot(contains('android.permission.READ_SMS')));
        expect(
          playEffective,
          isNot(contains('android.permission.READ_CALL_LOG')),
        );

        final ghMeta =
            byId['github_flavor_manifest_policy']!['metadata']
                as Map<String, dynamic>;
        final ghEffective = (ghMeta['effective_permissions'] as List)
            .cast<String>();
        expect(
          ghEffective,
          contains('android.permission.REQUEST_INSTALL_PACKAGES'),
        );
      },
    );
  });

  group('2. X14.03 Binary ELF 16 KB & Signature Fail-Closed Verification', () {
    test(
      'Case 1: Accepts synthetic APK with 16 KB aligned ELF64 arm64-v8a .so, matching SHA-256 & release cert placeholder',
      () {
        final apkFile = File('${tempDir.path}/valid_16kb_github.apk');
        final elf16kb = _buildSyntheticElf64(pAlign: 16384);
        final zipBytes = _buildStoredZipArchive(<_ZipEntrySpec>[
          _ZipEntrySpec(
            name: 'META-INF/MANIFEST.MF',
            data: Uint8List.fromList(utf8.encode('Manifest-Version: 1.0\n')),
          ),
          _ZipEntrySpec(
            name: 'META-INF/CERT.RSA',
            data: Uint8List.fromList(
              utf8.encode(
                'SYNTHETIC-RELEASE-CERT-PLACEHOLDER CN=LifeOS Release, O=LifeOS, C=VN',
              ),
            ),
          ),
          _ZipEntrySpec(
            name: 'lib/arm64-v8a/liblifeos_fasttext.so',
            data: elf16kb,
            alignDataTo: 16384,
          ),
        ]);
        apkFile.writeAsBytesSync(zipBytes, flush: true);
        final actualSha = sha256.convert(zipBytes).toString().toLowerCase();

        final proc = Process.runSync(pythonExe, <String>[
          'scripts/verify_release_artifacts.py',
          '--artifact',
          apkFile.path,
          '--flavor',
          'github',
          '--expected-sha256',
          actualSha,
          '--json',
        ]);

        expect(
          proc.exitCode,
          equals(0),
          reason: 'stderr: ${proc.stderr}\nstdout: ${proc.stdout}',
        );

        final decoded =
            jsonDecode(proc.stdout.toString()) as Map<String, dynamic>;
        expect(decoded['ok'], isTrue);
        expect(decoded['sha256'], equals(actualSha));
        expect(decoded['abis_present'], contains('arm64-v8a'));
        final libs = (decoded['native_libraries'] as List)
            .cast<Map<String, dynamic>>();
        expect(libs.length, equals(1));
        expect(libs.first['elf_class'], equals('ELF64'));
        expect(libs.first['min_p_align'], equals(16384));
        expect(libs.first['aligned_16kb'], isTrue);
        expect(libs.first['zip_aligned_16kb'], isTrue);
        expect((libs.first['zip_data_offset'] as int) % 16384, equals(0));
      },
    );

    test(
      'Case 2a: Fails-closed when ELF64 PT_LOAD alignment is only 4 KB (p_align == 4096)',
      () {
        final apkFile = File('${tempDir.path}/invalid_4kb_elf.apk');
        final elf4kb = _buildSyntheticElf64(pAlign: 4096);
        final zipBytes = _buildStoredZipArchive(<_ZipEntrySpec>[
          _ZipEntrySpec(
            name: 'META-INF/CERT.RSA',
            data: Uint8List.fromList(
              utf8.encode(
                'SYNTHETIC-RELEASE-CERT-PLACEHOLDER CN=LifeOS Release',
              ),
            ),
          ),
          _ZipEntrySpec(
            name: 'lib/arm64-v8a/liblifeos_fasttext.so',
            data: elf4kb,
            alignDataTo: 16384,
          ),
        ]);
        apkFile.writeAsBytesSync(zipBytes, flush: true);

        final proc = Process.runSync(pythonExe, <String>[
          'scripts/verify_release_artifacts.py',
          '--artifact',
          apkFile.path,
          '--flavor',
          'play',
          '--json',
        ]);

        expect(proc.exitCode, isNot(equals(0)));
        final decoded =
            jsonDecode(proc.stdout.toString()) as Map<String, dynamic>;
        expect(decoded['ok'], isFalse);
        expect(decoded['failures'].toString(), contains('4096'));
      },
    );

    test(
      'Case 2b: Fails-closed when META-INF/CERT.RSA carries forbidden Android Debug signer',
      () {
        final apkFile = File('${tempDir.path}/invalid_debug_signer.apk');
        final elf16kb = _buildSyntheticElf64(pAlign: 16384);
        final zipBytes = _buildStoredZipArchive(<_ZipEntrySpec>[
          _ZipEntrySpec(
            name: 'META-INF/CERT.RSA',
            data: Uint8List.fromList(
              utf8.encode('C=US, O=Android, CN=Android Debug'),
            ),
          ),
          _ZipEntrySpec(
            name: 'lib/arm64-v8a/liblifeos_fasttext.so',
            data: elf16kb,
            alignDataTo: 16384,
          ),
        ]);
        apkFile.writeAsBytesSync(zipBytes, flush: true);

        final proc = Process.runSync(pythonExe, <String>[
          'scripts/verify_release_artifacts.py',
          '--artifact',
          apkFile.path,
          '--flavor',
          'github',
          '--json',
        ]);

        expect(proc.exitCode, isNot(equals(0)));
        final decoded =
            jsonDecode(proc.stdout.toString()) as Map<String, dynamic>;
        expect(decoded['ok'], isFalse);
        expect(
          decoded['failures'].toString(),
          contains('FORBIDDEN_DEBUG_SIGNER'),
        );
      },
    );

    test(
      'Case 2c: Fails-closed on SHA-256 mismatch or missing arm64-v8a ABI',
      () {
        final apkFile = File('${tempDir.path}/invalid_abi_only_v7a.apk');
        final elf16kb = _buildSyntheticElf64(pAlign: 16384);
        final zipBytes = _buildStoredZipArchive(<_ZipEntrySpec>[
          _ZipEntrySpec(
            name: 'META-INF/CERT.RSA',
            data: Uint8List.fromList(utf8.encode('CN=LifeOS Release')),
          ),
          _ZipEntrySpec(
            name: 'lib/armeabi-v7a/liblifeos_fasttext.so',
            data: elf16kb,
            alignDataTo: 16384,
          ),
        ]);
        apkFile.writeAsBytesSync(zipBytes, flush: true);

        final proc = Process.runSync(pythonExe, <String>[
          'scripts/verify_release_artifacts.py',
          '--artifact',
          apkFile.path,
          '--flavor',
          'github',
          '--expected-sha256',
          '0' * 64,
          '--json',
        ]);

        expect(proc.exitCode, isNot(equals(0)));
        final decoded =
            jsonDecode(proc.stdout.toString()) as Map<String, dynamic>;
        expect(decoded['ok'], isFalse);
        final failureText = decoded['failures'].toString();
        expect(failureText, contains('SHA-256 mismatch'));
        expect(failureText, contains('arm64-v8a'));
      },
    );
  });

  group('3. X14.03 & X12.05 Verification Doc, CI Parity & Fail-Closed Locks', () {
    test(
      'RELEASE_ARTIFACT_AND_UPGRADE_VERIFICATION.md covers all 3 sections, honest BLOCKED items & matches ci.yml + pubspec.yaml',
      () {
        const docPath =
            'docs/upgrade_v2/RELEASE_ARTIFACT_AND_UPGRADE_VERIFICATION.md';
        final docFile = File(docPath);
        expect(docFile.existsSync(), isTrue, reason: 'Missing $docPath');
        final docTxt = docFile.readAsStringSync();

        for (final rx in _forbiddenSecretPatterns()) {
          expect(
            rx.hasMatch(docTxt),
            isFalse,
            reason: 'Secret pattern leaked into $docPath',
          );
        }

        for (final requiredToken in const <String>[
          'Phần 1',
          'playRelease',
          'githubRelease',
          'Phần 2',
          'M15.05',
          'X12.04',
          'X11.05',
          'X14.04',
          'X14.05',
          'BLOCKED',
          'NOT RUN',
          'Phần 3',
          'X12.05',
          'verify-gate --tier full',
          'firebase_env_preflight.py',
          'generate_sbom_and_supply_chain_audit.py --check',
          'verify_release_artifacts.py --repo-preflight',
          'retention-days: 30',
          'Zero-PII',
          'SBOM_CYCLONEDX.json',
          'vn.lifeos.app.life_os',
          '-Wl,-z,max-page-size=16384',
          'CN=Android Debug',
        ]) {
          expect(
            docTxt,
            contains(requiredToken),
            reason: '$docPath missing required token "$requiredToken"',
          );
        }

        // Cross-check pubspec.yaml version parity
        final pubspecTxt = File('pubspec.yaml').readAsStringSync();
        final verMatch = RegExp(
          r'^version:\s*(\S+)\s*$',
          multiLine: true,
        ).firstMatch(pubspecTxt);
        expect(verMatch, isNotNull);
        final rawVer = verMatch!.group(1)!;
        final parts = rawVer.split('+');
        expect(docTxt, contains(rawVer));
        expect(docTxt, contains(parts[0]));
        if (parts.length > 1) {
          expect(docTxt, contains(parts[1]));
        }

        // Cross-check every job in .github/workflows/ci.yml is mapped in Phần 3
        final ciTxt = File('.github/workflows/ci.yml').readAsStringSync();
        for (final jobId in const <String>[
          'verify-flutter-and-android-flavors',
          'verify-cloud-functions',
          'verify-firebase-emulator',
          'verify-supply-chain-and-sbom',
          'publish-android-ota-release',
        ]) {
          expect(ciTxt, contains('$jobId:'));
          expect(
            docTxt,
            contains(jobId),
            reason: '$docPath must map CI job $jobId',
          );
        }

        // Verify owner_approvals.json was NEVER unlocked/tampered with
        final approvals =
            jsonDecode(
                  File(
                    'docs/upgrade_v2/state/owner_approvals.json',
                  ).readAsStringSync(),
                )
                as Map<String, dynamic>;
        for (final flag in const <String>[
          'allow_git_push',
          'allow_git_tag',
          'allow_release_publish',
          'allow_firebase_staging_deploy',
          'allow_firebase_prod_deploy',
          'allow_key_rotation',
          'allow_paid_billing_change',
        ]) {
          expect(
            approvals[flag],
            isFalse,
            reason: '$flag must remain false (fail-closed)',
          );
        }
      },
    );
  });
}
