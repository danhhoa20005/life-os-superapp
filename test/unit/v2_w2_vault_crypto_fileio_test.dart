import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:life_os/app/theme/app_theme.dart';
import 'package:life_os/app/theme/theme_bloc.dart';
import 'package:life_os/core/di/dependency_injection.dart';
import 'package:life_os/core/error/app_exception.dart';
import 'package:life_os/core/motion/lifeos_motion.dart';
import 'package:life_os/core/services/file_storage_service.dart';
import 'package:life_os/core/services/native_alarm_scheduler_bridge.dart';
import 'package:life_os/core/services/native_device_calendar_bridge.dart';
import 'package:life_os/core/services/native_secure_vault_bridge.dart';
import 'package:life_os/core/utils/user_behavior_prefs.dart';
import 'package:life_os/core/widgets/lifeos_top_toast.dart';
import 'package:life_os/features/authentication/presentation/bloc/auth_bloc.dart';
import 'package:life_os/features/authentication/presentation/bloc/auth_event.dart';
import 'package:life_os/features/documents/data/repositories/document_vault_repository_impl.dart';
import 'package:life_os/features/documents/domain/entities/document_vault_entity.dart';
import 'package:life_os/features/documents/domain/repositories/document_vault_repository.dart';
import 'package:life_os/features/documents/presentation/bloc/document_vault_bloc.dart';
import 'package:life_os/features/documents/presentation/pages/family_documents_page.dart';
import 'package:life_os/features/financial_ai/data/inference/fasttext_classifier.dart';

import '../support/lifeos_fault_injector.dart';
import '../support/lifeos_synthetic_fixture_factory.dart';

class _NoOpDeviceCalendarDriver implements DeviceCalendarDriver {
  const _NoOpDeviceCalendarDriver();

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final identity = LifeOsSyntheticFixtureFactory.buildIdentityPack(
    prefix: 'w2_vault',
  );

  group(
    'W2 X06.02 & M09.02: NativeSecureVaultBridge Fail-Closed Key & Secret Handling',
    () {
      const channel = MethodChannel('vn.lifeos.app/secure_vault');

      tearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      test(
        'Distinguishes notFound vs keyInvalidated vs vaultUnavailable vs ioError and purges RAM fallback on native errors',
        () async {
          var mode = 'ok';
          dynamic writeReturn = true;
          const String storedValue = 'syn_secret_alpha';

          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, (call) async {
                if (call.method == 'writeSecret') {
                  if (mode == 'key_invalidated') {
                    throw PlatformException(
                      code: 'KEY_PERMANENTLY_INVALIDATED',
                      message:
                          'Keystore key invalidated after lockscreen reset',
                    );
                  }
                  if (mode == 'device_locked') {
                    throw PlatformException(
                      code: 'DEVICE_LOCKED',
                      message: 'User authentication required / device locked',
                    );
                  }
                  return writeReturn;
                }
                if (call.method == 'readSecret') {
                  switch (mode) {
                    case 'missing':
                      return null;
                    case 'false_return':
                      return false;
                    case 'key_invalidated':
                      throw PlatformException(
                        code: 'KEY_PERMANENTLY_INVALIDATED',
                        message:
                            'KeyPermanentlyInvalidatedException: hardware key invalidated',
                      );
                    case 'device_locked':
                      throw PlatformException(
                        code: 'DEVICE_LOCKED',
                        message: 'Keystore locked while screen off',
                      );
                    case 'io_error':
                      throw PlatformException(
                        code: 'IO_ERROR',
                        message: 'SharedPreferences read failure',
                      );
                    default:
                      return storedValue;
                  }
                }
                if (call.method == 'encryptBytes') {
                  if (mode == 'empty_bytes') return Uint8List(0);
                  if (mode == 'key_invalidated') {
                    throw PlatformException(
                      code: 'VAULT_DECRYPT_FAILED',
                      message:
                          'Hardware vault key was invalidated by OS security policy.',
                    );
                  }
                  return Uint8List.fromList(<int>[
                    0x4C,
                    0x4F,
                    0x53,
                    0x56,
                    1,
                    12,
                  ]);
                }
                if (call.method == 'decryptBytes') {
                  if (mode == 'null_bytes') return null;
                  if (mode == 'key_invalidated') {
                    throw PlatformException(
                      code: 'VAULT_DECRYPT_FAILED',
                      message:
                          'Hardware vault key was invalidated by OS security policy.',
                    );
                  }
                  return Uint8List.fromList(utf8.encode('OK'));
                }
                return true;
              });

          final bridge = NativeSecureVaultBridge.testable(
            forceNativeAndroidOverride: true,
          );
          expect(
            bridge.platformCapability.persistenceKind,
            VaultStoragePersistenceKind.androidKeystoreHardwareBacked,
          );
          expect(bridge.platformCapability.isPersistentAcrossRestarts, isTrue);

          // 1. Successful write + found read
          await bridge.writeSecret(key: 'syn_tok_a', value: 'syn_secret_alpha');
          final foundRes = await bridge.readSecretResult('syn_tok_a');
          expect(foundRes.status, VaultSecretReadStatus.found);
          expect(foundRes.isFound, isTrue);
          expect(foundRes.value, 'syn_secret_alpha');
          expect(bridge.debugHasMemoryCacheEntry('syn_tok_a'), isTrue);

          // 2. Genuine notFound -> purges RAM entry, returns null without throwing
          mode = 'missing';
          final notFoundRes = await bridge.readSecretResult('syn_tok_a');
          expect(notFoundRes.status, VaultSecretReadStatus.notFound);
          expect(notFoundRes.isNotFound, isTrue);
          expect(notFoundRes.value, isNull);
          expect(bridge.debugHasMemoryCacheEntry('syn_tok_a'), isFalse);
          expect(await bridge.readSecretOrThrow('syn_tok_a'), isNull);

          // 3. KEY_PERMANENTLY_INVALIDATED -> fail-closed, purges seeded RAM cache, recoveryRequired = true
          bridge.debugSeedMemoryFallback('syn_tok_a', 'stale_ram_secret');
          mode = 'key_invalidated';
          final invRes = await bridge.readSecretResult('syn_tok_a');
          expect(invRes.status, VaultSecretReadStatus.keyInvalidated);
          expect(invRes.isKeyInvalidated, isTrue);
          expect(invRes.recoveryRequired, isTrue);
          expect(invRes.value, isNull);
          expect(bridge.debugHasMemoryCacheEntry('syn_tok_a'), isFalse);
          expect(bridge.lastReadWasKeyInvalidated, isTrue);
          await expectLater(
            () => bridge.readSecretOrThrow('syn_tok_a'),
            throwsA(
              isA<VaultSecurityException>()
                  .having(
                    (e) => e.code,
                    'code',
                    VaultExceptionCodes.keyInvalidated,
                  )
                  .having(
                    (e) => e.recoveryRequired,
                    'recoveryRequired',
                    isTrue,
                  ),
            ),
          );

          // 4. Native false return or DEVICE_LOCKED -> vaultUnavailable, NEVER RAM fallback
          bridge.debugSeedMemoryFallback('syn_tok_a', 'stale_ram_secret');
          mode = 'false_return';
          final falseRes = await bridge.readSecretResult('syn_tok_a');
          expect(falseRes.status, VaultSecretReadStatus.vaultUnavailable);
          expect(falseRes.isVaultUnavailable, isTrue);
          expect(bridge.debugHasMemoryCacheEntry('syn_tok_a'), isFalse);

          bridge.debugSeedMemoryFallback('syn_tok_a', 'stale_ram_secret');
          mode = 'device_locked';
          final lockedRes = await bridge.readSecretResult('syn_tok_a');
          expect(lockedRes.status, VaultSecretReadStatus.vaultUnavailable);
          expect(bridge.debugHasMemoryCacheEntry('syn_tok_a'), isFalse);
          await expectLater(
            () => bridge.readSecretOrThrow('syn_tok_a'),
            throwsA(
              isA<VaultSecurityException>().having(
                (e) => e.code,
                'code',
                VaultExceptionCodes.vaultUnavailable,
              ),
            ),
          );

          // 5. Generic PlatformException -> ioError
          mode = 'io_error';
          final ioRes = await bridge.readSecretResult('syn_tok_a');
          expect(ioRes.status, VaultSecretReadStatus.ioError);
          expect(ioRes.isIoError, isTrue);

          // 6. writeSecret returning false -> throws VaultSecurityException, never caches in RAM
          mode = 'ok';
          writeReturn = false;
          await expectLater(
            () =>
                bridge.writeSecret(key: 'syn_tok_b', value: 'should_not_cache'),
            throwsA(
              isA<VaultSecurityException>().having(
                (e) => e.code,
                'code',
                VaultExceptionCodes.writeFailed,
              ),
            ),
          );
          expect(bridge.debugHasMemoryCacheEntry('syn_tok_b'), isFalse);

          // 7. writeSecret under KEY_PERMANENTLY_INVALIDATED -> throws VAULT_KEY_INVALIDATED
          mode = 'key_invalidated';
          await expectLater(
            () => bridge.writeSecret(key: 'syn_tok_c', value: 'x'),
            throwsA(
              isA<VaultSecurityException>()
                  .having(
                    (e) => e.code,
                    'code',
                    VaultExceptionCodes.keyInvalidated,
                  )
                  .having(
                    (e) => e.recoveryRequired,
                    'recoveryRequired',
                    isTrue,
                  ),
            ),
          );

          // 8. encryptBytes / decryptBytes fail-closed on empty/null/invalidation (no silent Dart AEAD fallback)
          mode = 'empty_bytes';
          await expectLater(
            () => bridge.encryptBytes(
              plainBytes: Uint8List.fromList(utf8.encode('SECRET')),
              aad: 'u1|doc',
            ),
            throwsA(
              isA<VaultSecurityException>().having(
                (e) => e.code,
                'code',
                VaultExceptionCodes.vaultUnavailable,
              ),
            ),
          );

          mode = 'null_bytes';
          await expectLater(
            () => bridge.decryptBytes(
              cipherPack: Uint8List.fromList(List<int>.filled(64, 1)),
              aad: 'u1|doc',
            ),
            throwsA(
              isA<VaultSecurityException>().having(
                (e) => e.code,
                'code',
                VaultExceptionCodes.vaultUnavailable,
              ),
            ),
          );

          mode = 'key_invalidated';
          await expectLater(
            () => bridge.decryptBytes(
              cipherPack: Uint8List.fromList(List<int>.filled(64, 1)),
              aad: 'u1|doc',
            ),
            throwsA(
              isA<VaultSecurityException>()
                  .having(
                    (e) => e.code,
                    'code',
                    VaultExceptionCodes.keyInvalidated,
                  )
                  .having(
                    (e) => e.recoveryRequired,
                    'recoveryRequired',
                    isTrue,
                  ),
            ),
          );
        },
      );

      test(
        'Native bridge unavailable (MissingPluginException) fails closed on Android mode and exposes transparent non-Android ephemeral boundary',
        () async {
          // No mock handler installed -> MissingPluginException
          final androidNoBridge = NativeSecureVaultBridge.testable(
            forceNativeAndroidOverride: true,
          );
          await expectLater(
            () => androidNoBridge.writeSecret(key: 'k', value: 'v'),
            throwsA(
              isA<VaultSecurityException>().having(
                (e) => e.code,
                'code',
                VaultExceptionCodes.vaultUnavailable,
              ),
            ),
          );
          final res = await androidNoBridge.readSecretResult('k');
          expect(res.status, VaultSecretReadStatus.vaultUnavailable);
          expect(res.value, isNull);
          expect(androidNoBridge.debugHasMemoryCacheEntry('k'), isFalse);

          await expectLater(
            () => androidNoBridge.encryptBytes(
              plainBytes: Uint8List.fromList(<int>[1, 2, 3]),
            ),
            throwsA(
              isA<VaultSecurityException>().having(
                (e) => e.code,
                'code',
                VaultExceptionCodes.vaultUnavailable,
              ),
            ),
          );

          // Host/Web/iOS ephemeral transparency & no key regeneration on decrypt
          final hostBridge = NativeSecureVaultBridge.testable();
          expect(
            hostBridge.platformCapability.persistenceKind,
            VaultStoragePersistenceKind.ephemeralMemoryOnly,
          );
          expect(
            hostBridge.platformCapability.isPersistentAcrossRestarts,
            isFalse,
          );
          expect(hostBridge.platformCapability.supportsIosKeychain, isFalse);
          expect(
            hostBridge.platformCapability.supportsWebPersistentCrypto,
            isFalse,
          );

          final cipher = await hostBridge.encryptBytes(
            plainBytes: Uint8List.fromList(utf8.encode('EPHEMERAL_TEST')),
            aad: 'aad_1',
          );
          hostBridge.clearMemoryFallbackOnSessionReset(
            includeAeadMasterKey: true,
          );
          await expectLater(
            () => hostBridge.decryptBytes(cipherPack: cipher, aad: 'aad_1'),
            throwsA(
              isA<VaultSecurityException>()
                  .having(
                    (e) => e.code,
                    'code',
                    VaultExceptionCodes.keyInvalidated,
                  )
                  .having(
                    (e) => e.recoveryRequired,
                    'recoveryRequired',
                    isTrue,
                  ),
            ),
          );
        },
      );
    },
  );

  group(
    'W2 M09.01, M09.03 & X06.03: Safe Import, Atomic Operations, Concurrency & Reconciliation',
    () {
      test(
        'Duplicate filename & identical bytes receive independent attachmentIds; deleting A preserves B intact',
        () async {
          final tempRoot = Directory.systemTemp.createTempSync('w2_dup_');
          addTearDown(() {
            if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
          });

          final bridge = NativeSecureVaultBridge.testable();
          final storage = SparkSafeFileStorageService(
            customVaultRootPath: tempRoot.path,
            vaultBridge: bridge,
          );
          final bytes = Uint8List.fromList(
            utf8.encode('SYNTHETIC_DUPLICATE_CONTRACT_BYTES_V2'),
          );
          final expectedSha = sha256.convert(bytes).toString();

          final resA = await storage.uploadUserAttachment(
            userId: identity.uidA,
            folder: 'bills_contracts',
            fileName: 'Hợp đồng thuê nhà 2026.pdf',
            mimeType: 'application/pdf',
            bytes: bytes,
          );
          final resB = await storage.uploadUserAttachment(
            userId: identity.uidA,
            folder: 'bills_contracts',
            fileName: 'Hợp đồng thuê nhà 2026.pdf',
            mimeType: 'application/pdf',
            bytes: bytes,
          );

          final refA = (resA as Success<StoredFileReference>).value;
          final refB = (resB as Success<StoredFileReference>).value;

          expect(refA.fileName, 'Hợp đồng thuê nhà 2026.pdf');
          expect(refB.fileName, 'Hợp đồng thuê nhà 2026.pdf');
          expect(refA.attachmentId, isNot(equals(refB.attachmentId)));
          expect(refA.localFilePath, isNot(equals(refB.localFilePath)));
          expect(File(refA.localFilePath!).existsSync(), isTrue);
          expect(File(refB.localFilePath!).existsSync(), isTrue);

          // Delete A -> B remains readable and passes SHA-256 verification
          expect(
            await storage.deleteAttachmentForUser(
              userId: identity.uidA,
              attachmentId: refA.attachmentId,
            ),
            isTrue,
          );
          expect(File(refA.localFilePath!).existsSync(), isFalse);
          expect(File(refB.localFilePath!).existsSync(), isTrue);

          final readB = await storage.readLocalAttachmentBytes(
            userId: identity.uidA,
            attachmentId: refB.attachmentId,
            expectedPlaintextSha256: expectedSha,
          );
          expect((readB as Success<Uint8List?>).value, equals(bytes));
        },
      );

      test(
        'Rejects path traversal (../../etc/passwd, ..\\other_uid\\doc.enc), symlink escapes, 0-byte, oversize, dangerous MIME, and control-char filenames',
        () async {
          final tempRoot = Directory.systemTemp.createTempSync('w2_guard_');
          addTearDown(() {
            if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
          });

          final bridge = NativeSecureVaultBridge.testable();
          final storage = SparkSafeFileStorageService(
            customVaultRootPath: tempRoot.path,
            vaultBridge: bridge,
            maxAttachmentBytesOverride: 4096,
          );

          // Seed sibling UID B file that UID A must never read or delete
          final refB =
              (await storage.uploadUserAttachment(
                        userId: identity.uidB,
                        folder: 'important_docs',
                        fileName: 'doc.enc',
                        mimeType: 'application/octet-stream',
                        bytes: Uint8List.fromList(utf8.encode('UID_B_PRIVATE')),
                      )
                      as Success<StoredFileReference>)
                  .value;
          final userADir = Directory(
            '${tempRoot.path}${Platform.pathSeparator}${identity.uidA}',
          )..createSync(recursive: true);

          // 1. 0-byte rejected
          final emptyRes = await storage.uploadUserAttachment(
            userId: identity.uidA,
            folder: 'important_docs',
            fileName: 'empty.pdf',
            mimeType: 'application/pdf',
            bytes: Uint8List(0),
          );
          expect(emptyRes, isA<Err<StoredFileReference>>());
          expect(
            (emptyRes as Err<StoredFileReference>).failure.code,
            'EMPTY_ATTACHMENT',
          );

          // 2. Oversize rejected
          final bigRes = await storage.uploadUserAttachment(
            userId: identity.uidA,
            folder: 'important_docs',
            fileName: 'huge.pdf',
            mimeType: 'application/pdf',
            bytes: Uint8List(4097),
          );
          expect(bigRes, isA<Err<StoredFileReference>>());
          expect(
            (bigRes as Err<StoredFileReference>).failure.code,
            'ATTACHMENT_TOO_LARGE',
          );

          // Also verify default 15 MB constant boundary check with default instance
          final defaultStorage = SparkSafeFileStorageService(
            customVaultRootPath: tempRoot.path,
            vaultBridge: bridge,
          );
          final defaultBigRes = await defaultStorage.uploadUserAttachment(
            userId: identity.uidA,
            folder: 'important_docs',
            fileName: 'over15mb.pdf',
            mimeType: 'application/pdf',
            bytes: Uint8List(
              SparkSafeFileStorageService.maxAttachmentBytes + 1,
            ),
          );
          expect(defaultBigRes, isA<Err<StoredFileReference>>());
          expect(
            (defaultBigRes as Err<StoredFileReference>).failure.code,
            'ATTACHMENT_TOO_LARGE',
          );

          // 3. Unicode filenames with control / BiDi override characters rejected cleanly
          for (final badName in <String>[
            'Hồ sơ\x00_mật.pdf',
            'Căn cước\u0007_An.pdf',
            'Hợp đồng\u202Efdp.pdf',
            'Tài liệu\n\r.pdf',
            '\u0001\u0002',
            '..',
          ]) {
            final res = await storage.uploadUserAttachment(
              userId: identity.uidA,
              folder: 'important_docs',
              fileName: badName,
              mimeType: 'application/pdf',
              bytes: Uint8List.fromList(<int>[1, 2, 3, 4]),
            );
            expect(res, isA<Err<StoredFileReference>>(), reason: badName);
          }

          // Sanitizer strips control/BiDi chars while keeping clean Vietnamese Unicode
          expect(
            SparkSafeFileStorageService.sanitizeDisplayFileName(
              'Hồ sơ \u0007\u202E BHYT 2026.pdf',
            ),
            'Hồ sơ BHYT 2026.pdf',
          );

          // 4. Dangerous executable MIME/extension rejected
          final exeRes = await storage.uploadUserAttachment(
            userId: identity.uidA,
            folder: 'important_docs',
            fileName: 'payload.exe',
            mimeType: 'application/x-msdownload',
            bytes: Uint8List.fromList(<int>[0x4D, 0x5A, 0x90, 0x00]),
          );
          expect(exeRes, isA<Err<StoredFileReference>>());
          expect(
            (exeRes as Err<StoredFileReference>).failure.code,
            'UNSUPPORTED_ATTACHMENT_TYPE',
          );

          // 5. Path traversal rejected across read, delete, and canonical containment
          for (final evilKey in <String>[
            '../../etc/passwd',
            r'..\other_uid\doc.enc',
            '../${identity.uidB}/${refB.storageKey}',
            'att.enc:ads_stream',
          ]) {
            await expectLater(
              () => storage.readLocalAttachmentBytes(
                userId: identity.uidA,
                storageKey: evilKey,
              ),
              throwsA(isA<VaultSecurityException>()),
              reason: 'read should reject $evilKey',
            );
            expect(
              await storage.deleteAttachmentForUser(
                userId: identity.uidA,
                legacyStorageKey: evilKey,
                legacyLocalPath:
                    '${userADir.path}${Platform.pathSeparator}$evilKey',
              ),
              isFalse,
              reason: 'delete should reject $evilKey',
            );
            final delRes = await storage.deleteUserAttachment(
              userId: identity.uidA,
              storageKey: evilKey,
            );
            expect(delRes, isA<Err<void>>());
          }

          expect(File(refB.localFilePath!).existsSync(), isTrue);

          // 6. Symlink escape check (when OS allows unprivileged symlink creation)
          final symlinkPath =
              '${userADir.path}${Platform.pathSeparator}att_symlink_escape.enc';
          var symlinkCreated = false;
          try {
            Link(symlinkPath).createSync(refB.localFilePath!);
            symlinkCreated = true;
          } on FileSystemException {
            symlinkCreated = false;
          }
          if (symlinkCreated) {
            expect(
              SparkSafeFileStorageService.isCanonicalPathStrictlyInsideDirectory(
                userVaultDir: userADir,
                candidateFile: File(symlinkPath),
              ),
              isFalse,
            );
            await expectLater(
              () => storage.readLocalAttachmentBytes(
                userId: identity.uidA,
                storageKey: 'att_symlink_escape.enc',
              ),
              throwsA(isA<VaultSecurityException>()),
            );
            expect(
              await storage.deleteAttachmentForUser(
                userId: identity.uidA,
                legacyLocalPath: symlinkPath,
              ),
              isFalse,
            );
            expect(File(refB.localFilePath!).existsSync(), isTrue);
          }
        },
      );

      test(
        '30 concurrent import/delete operations synchronized by DeterministicRaceBarrier preserve index integrity with 0 lost confirmed files',
        () async {
          final tempRoot = Directory.systemTemp.createTempSync('w2_race30_');
          addTearDown(() {
            if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
          });

          final bridge = NativeSecureVaultBridge.testable();

          // Phase 1: Seed 10 initial confirmed files sequentially
          final seedStorage = SparkSafeFileStorageService(
            customVaultRootPath: tempRoot.path,
            vaultBridge: bridge,
          );
          final initialRefs = <StoredFileReference>[];
          for (var i = 0; i < 10; i++) {
            final res = await seedStorage.uploadUserAttachment(
              userId: identity.uidA,
              folder: 'important_docs',
              fileName: 'seed_$i.pdf',
              mimeType: 'application/pdf',
              bytes: Uint8List.fromList(utf8.encode('SEED_PAYLOAD_$i')),
            );
            initialRefs.add((res as Success<StoredFileReference>).value);
          }

          // Phase 2: Synchronize exactly 30 concurrent operations (20 imports + 10 deletes)
          // at a DeterministicRaceBarrier right before the index/delete boundary!
          final barrier = DeterministicRaceBarrier(30);
          final concurrentStorage = SparkSafeFileStorageService(
            customVaultRootPath: tempRoot.path,
            vaultBridge: bridge,
            debugIoHook: (step) async {
              if (step == VaultIoStep.beforeIndexCommit ||
                  step == VaultIoStep.beforeDeleteLock) {
                await barrier.arrive();
              }
            },
          );

          final importFutures = List.generate(20, (i) {
            return concurrentStorage.uploadUserAttachment(
              userId: identity.uidA,
              folder: 'bills_contracts',
              fileName: 'concurrent_$i.pdf',
              mimeType: 'application/pdf',
              bytes: Uint8List.fromList(utf8.encode('CONCURRENT_DOC_$i')),
            );
          });
          final deleteFutures = initialRefs
              .map(
                (r) => concurrentStorage.deleteAttachmentForUser(
                  userId: identity.uidA,
                  attachmentId: r.attachmentId,
                ),
              )
              .toList(growable: false);

          final results = await Future.wait<Object?>([
            ...importFutures,
            ...deleteFutures,
          ]);
          expect(barrier.completedRounds, 1);

          final uploadedRefs = results
              .take(20)
              .map((r) => (r as Success<StoredFileReference>).value)
              .toList(growable: false);
          final deletedBools = results.skip(20).cast<bool>().toList();
          expect(deletedBools.every((ok) => ok), isTrue);

          // Verify attachment_index.json is valid JSON with exact 20 surviving keys
          final userDir = Directory(
            '${tempRoot.path}${Platform.pathSeparator}${identity.uidA}',
          );
          final indexFile = File(
            '${userDir.path}${Platform.pathSeparator}${SparkSafeFileStorageService.attachmentIndexFileName}',
          );
          final parsedIndex =
              jsonDecode(indexFile.readAsStringSync()) as Map<String, dynamic>;
          expect(parsedIndex.length, 20);

          for (var i = 0; i < 20; i++) {
            final ref = uploadedRefs[i];
            final read = await seedStorage.readLocalAttachmentBytes(
              userId: identity.uidA,
              attachmentId: ref.attachmentId,
              expectedPlaintextSha256: ref.plaintextSha256,
            );
            expect(
              utf8.decode((read as Success<Uint8List?>).value!),
              'CONCURRENT_DOC_$i',
            );
          }
          for (final oldRef in initialRefs) {
            expect(File(oldRef.localFilePath!).existsSync(), isFalse);
          }
        },
      );

      test(
        'LifeOsFaultInjector atomic staging failures leave zero silent orphans, and corrupt index/.meta.json recover or quarantine safely',
        () async {
          final tempRoot = Directory.systemTemp.createTempSync('w2_fault_rec_');
          addTearDown(() {
            if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
          });

          final bridge = NativeSecureVaultBridge.testable();
          final injector = LifeOsFaultInjector();
          final storage = SparkSafeFileStorageService(
            customVaultRootPath: tempRoot.path,
            vaultBridge: bridge,
            debugIoHook: (step) async {
              if (step == VaultIoStep.beforeEncTempWrite) {
                await injector.checkpoint(LifeOsFaultPoint.storageFull);
              } else if (step == VaultIoStep.afterEncTempWriteBeforeRename) {
                await injector.checkpoint(
                  LifeOsFaultPoint.afterQueueBeforeSend,
                );
              } else if (step == VaultIoStep.afterEncRenameBeforeMetaRename) {
                await injector.checkpoint(
                  LifeOsFaultPoint.afterAckBeforeLocalUpdate,
                );
              } else if (step == VaultIoStep.beforeIndexCommit) {
                await injector.checkpoint(LifeOsFaultPoint.beforeLocalWrite);
              }
            },
          );

          final userDir = Directory(
            '${tempRoot.path}${Platform.pathSeparator}${identity.uidA}',
          );

          // Fault at every atomic step must roll back cleanly (0 orphan .enc / .tmp / .meta.json)
          for (final point in <LifeOsFaultPoint>[
            LifeOsFaultPoint.storageFull,
            LifeOsFaultPoint.afterQueueBeforeSend,
            LifeOsFaultPoint.afterAckBeforeLocalUpdate,
            LifeOsFaultPoint.beforeLocalWrite,
          ]) {
            injector.armOnce(point);
            final failRes = await storage.uploadUserAttachment(
              userId: identity.uidA,
              folder: 'important_docs',
              fileName: 'aborted_${point.name}.pdf',
              mimeType: 'application/pdf',
              bytes: Uint8List.fromList(utf8.encode('SHOULD_ROLLBACK')),
            );
            expect(failRes, isA<Err<StoredFileReference>>());
            if (userDir.existsSync()) {
              final leftovers = userDir
                  .listSync()
                  .whereType<File>()
                  .where((f) => !f.path.endsWith('pending_cleanups.json'))
                  .toList();
              expect(
                leftovers,
                isEmpty,
                reason: 'No orphan files allowed after fault $point',
              );
            }
          }

          // Now upload two valid attachments cleanly
          final ref1 =
              (await storage.uploadUserAttachment(
                        userId: identity.uidA,
                        folder: 'important_docs',
                        fileName: 'valid_1.pdf',
                        mimeType: 'application/pdf',
                        bytes: Uint8List.fromList(utf8.encode('VALID_ONE')),
                      )
                      as Success<StoredFileReference>)
                  .value;
          final ref2 =
              (await storage.uploadUserAttachment(
                        userId: identity.uidA,
                        folder: 'important_docs',
                        fileName: 'valid_2.pdf',
                        mimeType: 'application/pdf',
                        bytes: Uint8List.fromList(utf8.encode('VALID_TWO')),
                      )
                      as Success<StoredFileReference>)
                  .value;

          // 1. Corrupt attachment_index.json + inject orphan .enc + orphan .meta.json + stale .tmp
          final indexFile = File(
            '${userDir.path}${Platform.pathSeparator}${SparkSafeFileStorageService.attachmentIndexFileName}',
          );
          indexFile.writeAsStringSync('{"att_broken":', flush: true);

          final orphanEnc =
              File(
                '${userDir.path}${Platform.pathSeparator}att_orphan_file_01.enc',
              )..writeAsBytesSync(
                await bridge.encryptBytes(
                  plainBytes: Uint8List.fromList(utf8.encode('ORPHAN')),
                  aad: '${identity.uidA}|att_orphan_file_01.enc',
                ),
                flush: true,
              );
          final orphanMeta =
              File(
                '${userDir.path}${Platform.pathSeparator}att_missing_enc_02.meta.json',
              )..writeAsStringSync(
                jsonEncode({
                  'ownerId': identity.uidA,
                  'attachmentId': 'att_missing_enc_02',
                  'storageKey': 'att_missing_enc_02.enc',
                }),
                flush: true,
              );
          final staleTmp = File(
            '${userDir.path}${Platform.pathSeparator}att_crashed.enc.tmp.12345',
          )..writeAsBytesSync(<int>[1, 2, 3], flush: true);

          // 2. Corrupt ref2's .meta.json while providing a valid .meta.json.bak -> recovers from .bak!
          final meta2 = File(
            '${userDir.path}${Platform.pathSeparator}${ref2.attachmentId}.meta.json',
          );
          final validMeta2Json = meta2.readAsStringSync();
          File(
            '${meta2.path}.bak',
          ).writeAsStringSync(validMeta2Json, flush: true);
          meta2.writeAsStringSync('{"ownerId":"${identity.uidA}"', flush: true);

          // 3. Also create a corrupted .meta.json WITHOUT .bak -> must quarantine instead of silent delete
          final badMetaNoBak = File(
            '${userDir.path}${Platform.pathSeparator}att_corrupt_meta_03.meta.json',
          )..writeAsStringSync('{"truncated":', flush: true);

          final report = await storage.reconcileOrphanVaultFiles(identity.uidA);
          expect(report.hasIssues, isTrue);
          expect(report.verifiedAttachmentCount, 2);
          expect(
            report.items.map((i) => i.kind),
            containsAll(<VaultReconciledItemKind>[
              VaultReconciledItemKind.corruptedIndexRecovered,
              VaultReconciledItemKind.orphanEncryptedFile,
              VaultReconciledItemKind.orphanMetadataFile,
              VaultReconciledItemKind.staleTempFile,
              VaultReconciledItemKind.corruptedMetadataFile,
            ]),
          );

          // Orphan/corrupt artifacts were QUARANTINED (moved), NOT silently lost
          expect(orphanEnc.existsSync(), isFalse);
          expect(orphanMeta.existsSync(), isFalse);
          expect(staleTmp.existsSync(), isFalse);
          expect(badMetaNoBak.existsSync(), isFalse);
          expect(report.quarantinedPaths.length, 5);
          for (final qPath in report.quarantinedPaths) {
            expect(File(qPath).existsSync(), isTrue);
            expect(
              qPath,
              contains(SparkSafeFileStorageService.quarantineDirName),
            );
          }

          // Confirmed ref1 & ref2 (recovered from .meta.json.bak) both decrypt cleanly!
          final read1 = await storage.readLocalAttachmentBytes(
            userId: identity.uidA,
            attachmentId: ref1.attachmentId,
            expectedPlaintextSha256: ref1.plaintextSha256,
          );
          final read2 = await storage.readLocalAttachmentBytes(
            userId: identity.uidA,
            attachmentId: ref2.attachmentId,
            expectedPlaintextSha256: ref2.plaintextSha256,
          );
          expect(
            utf8.decode((read1 as Success<Uint8List?>).value!),
            'VALID_ONE',
          );
          expect(
            utf8.decode((read2 as Success<Uint8List?>).value!),
            'VALID_TWO',
          );
        },
      );
    },
  );

  group(
    'W2 M09.04, M09.05 & M09.06: Truthful Local Availability, Cross-UID Isolation & Durable Retry',
    () {
      test(
        'Cloud metadata pointing to missing local attachment exposes localFileAvailable == false & honest local-only status',
        () async {
          final tempRoot = Directory.systemTemp.createTempSync('w2_avail_');
          addTearDown(() {
            if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
          });

          final bridge = NativeSecureVaultBridge.testable();
          final storage = SparkSafeFileStorageService(
            customVaultRootPath: tempRoot.path,
            vaultBridge: bridge,
          );
          final db = FakeFirebaseFirestore();
          final repo = DocumentVaultRepositoryImpl(
            db,
            fileStorage: storage,
            customVaultRootPath: tempRoot.path,
          );

          // Seed a doc synced from another device whose binary is NOT on this device
          await db
              .collection('users')
              .doc(identity.uidA)
              .collection('documents')
              .doc('doc_other_device')
              .set(<String, dynamic>{
                'id': 'doc_other_device',
                'ownerId': identity.uidA,
                'uploadedBy': identity.uidA,
                'uploadedByName': 'An',
                'isFamilyShared': false,
                'folder': 'important_docs',
                'title': 'Hộ chiếu trên máy cũ',
                'referenceCode': 'P99887766',
                'storageLifecycle': 'localDeviceOnlyBinary',
                'storageScope': 'localEncryptedVault',
                'attachmentId': 'att_remote_device_01',
                'attachmentSha256': 'abcd1234',
                'createdAt': DateTime(2026, 11, 25).toIso8601String(),
              });

          // Also create + attach a real local file on THIS device
          final localDoc =
              (await repo.createDocument(
                        CreateDocumentVaultParams(
                          userId: identity.uidA,
                          userName: 'An',
                          shareWithFamily: false,
                          folder: DocumentFolderCategory.vehiclePapers,
                          title: 'Đăng ký xe trên máy này',
                          referenceCode: '29A-99999',
                        ),
                      )
                      as Success<DocumentVaultEntity>)
                  .value;
          await repo.attachEncryptedLocalFile(
            userId: identity.uidA,
            document: localDoc,
            fileName: 'cavet.png',
            mimeType: 'image/png',
            bytes: Uint8List.fromList(utf8.encode('CAVET_LOCAL_ON_DEVICE')),
          );

          final docs = await repo
              .watchDocuments(userId: identity.uidA)
              .firstWhere((list) => list.length == 2);
          final remoteDoc = docs.firstWhere((d) => d.id == 'doc_other_device');
          final thisDeviceDoc = docs.firstWhere((d) => d.id == localDoc.id);

          expect(remoteDoc.hasAttachmentReference, isTrue);
          expect(remoteDoc.localFileAvailable, isFalse);
          expect(remoteDoc.isLocalAttachmentMissingOnCurrentDevice, isTrue);
          expect(remoteDoc.syncStatusLabelVi, contains('thiết bị gốc'));
          expect(
            remoteDoc.localAvailabilityLabelVi,
            contains('Chỉ lưu trên thiết bị gốc'),
          );

          final previewRemote = await repo.loadAttachmentPreview(
            userId: identity.uidA,
            document: remoteDoc,
          );
          final previewVal =
              (previewRemote as Success<DocumentAttachmentPreviewResult>).value;
          expect(
            previewVal.status,
            DocumentAttachmentPreviewStatus.missingOnCurrentDevice,
          );
          expect(previewVal.bytes, isNull);
          expect(previewVal.messageVi, contains('Chỉ lưu trên thiết bị gốc'));

          expect(thisDeviceDoc.localFileAvailable, isTrue);
          expect(
            thisDeviceDoc.isLocalAttachmentMissingOnCurrentDevice,
            isFalse,
          );
          final previewLocal = await repo.loadAttachmentPreview(
            userId: identity.uidA,
            document: thisDeviceDoc,
          );
          final localVal =
              (previewLocal as Success<DocumentAttachmentPreviewResult>).value;
          expect(localVal.status, DocumentAttachmentPreviewStatus.available);
          expect(utf8.decode(localVal.bytes!), 'CAVET_LOCAL_ON_DEVICE');
        },
      );

      test(
        'Failed native physical delete keeps pending_cleanups.json + attachment_index intact, retries cleanly, and isolates UID A vs UID B',
        () async {
          final tempRoot = Directory.systemTemp.createTempSync('w2_uid_iso_');
          addTearDown(() {
            if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
          });

          final bridge = NativeSecureVaultBridge.testable();
          final injector = LifeOsFaultInjector();
          final storage = SparkSafeFileStorageService(
            customVaultRootPath: tempRoot.path,
            vaultBridge: bridge,
            debugIoHook: (step) async {
              if (step == VaultIoStep.beforePhysicalDelete) {
                await injector.checkpoint(LifeOsFaultPoint.beforeLocalWrite);
              }
            },
          );
          final db = FakeFirebaseFirestore();
          final repo = DocumentVaultRepositoryImpl(
            db,
            fileStorage: storage,
            customVaultRootPath: tempRoot.path,
          );

          // Upload real attachments for both UID A and UID B
          final docA =
              (await repo.attachEncryptedLocalFile(
                        userId: identity.uidA,
                        document:
                            (await repo.createDocument(
                                      CreateDocumentVaultParams(
                                        userId: identity.uidA,
                                        userName: 'Alpha',
                                        shareWithFamily: false,
                                        folder: DocumentFolderCategory
                                            .importantDocs,
                                        title: 'Bản mật UID A',
                                      ),
                                    )
                                    as Success<DocumentVaultEntity>)
                                .value,
                        fileName: 'alpha.pdf',
                        mimeType: 'application/pdf',
                        bytes: Uint8List.fromList(utf8.encode('ALPHA_SECRET')),
                      )
                      as Success<DocumentVaultEntity>)
                  .value;

          final docB =
              (await repo.attachEncryptedLocalFile(
                        userId: identity.uidB,
                        document:
                            (await repo.createDocument(
                                      CreateDocumentVaultParams(
                                        userId: identity.uidB,
                                        userName: 'Beta',
                                        shareWithFamily: false,
                                        folder: DocumentFolderCategory
                                            .importantDocs,
                                        title: 'Bản mật UID B',
                                      ),
                                    )
                                    as Success<DocumentVaultEntity>)
                                .value,
                        fileName: 'beta.pdf',
                        mimeType: 'application/pdf',
                        bytes: Uint8List.fromList(utf8.encode('BETA_SECRET')),
                      )
                      as Success<DocumentVaultEntity>)
                  .value;

          // Arm persistent file-lock fault during delete of UID A
          injector.armPersistent(
            LifeOsFaultPoint.beforeLocalWrite,
            customError: const FileSystemException('Simulated OS file lock'),
          );

          final delARes = await repo.deleteDocument(
            userId: identity.uidA,
            document: docA,
          );
          expect(delARes, isA<Err<void>>());
          expect(
            DocumentCleanupFailureCodes.isPendingLocalCleanup(
              (delARes as Err<void>).failure,
            ),
            isTrue,
          );
          // Physical file MUST still exist and pending_cleanups.json MUST exist under UID A ONLY
          expect(File(docA.localAttachmentPath!).existsSync(), isTrue);
          expect(await repo.hasPendingLocalCleanups(identity.uidA), isTrue);
          expect(await repo.hasPendingLocalCleanups(identity.uidB), isFalse);

          // Retrying UID B's cleanups is a safe no-op and never touches UID A or UID B files
          expect(await repo.retryPendingLocalCleanups(identity.uidB), 0);
          expect(File(docA.localAttachmentPath!).existsSync(), isTrue);
          expect(File(docB.localAttachmentPath!).existsSync(), isTrue);

          // Disarm fault and retry UID A -> deletes UID A physical + meta + index + queue, leaves UID B intact!
          injector.disarm(LifeOsFaultPoint.beforeLocalWrite);
          final remaining = await repo.retryPendingLocalCleanups(identity.uidA);
          expect(remaining, 0);
          expect(await repo.hasPendingLocalCleanups(identity.uidA), isFalse);
          expect(File(docA.localAttachmentPath!).existsSync(), isFalse);
          expect(
            File(
              docA.localAttachmentPath!.replaceFirst(
                RegExp(r'\.enc$'),
                '.meta.json',
              ),
            ).existsSync(),
            isFalse,
          );

          // UID B's encrypted attachment remains 100% readable!
          expect(File(docB.localAttachmentPath!).existsSync(), isTrue);
          final readB = await repo.readEncryptedLocalFile(
            userId: identity.uidB,
            document: docB,
          );
          expect(
            utf8.decode((readB as Success<Uint8List?>).value!),
            'BETA_SECRET',
          );
        },
      );
    },
  );

  group(
    'W2 Widget UI Verification (360x800 @ 125% Light/Dark): Truthful Local-Only & Pending Cleanup',
    () {
      setUp(() async {
        await UserBehaviorPrefs.resetForTest();
        NativeAlarmSchedulerBridge.instance.resetDebugCounters();
        NativeDeviceCalendarBridge.setDriverOverride(
          const _NoOpDeviceCalendarDriver(),
        );
      });

      tearDown(() async {
        await UserBehaviorPrefs.resetForTest();
        NativeAlarmSchedulerBridge.instance.resetDebugCounters();
        NativeDeviceCalendarBridge.setDriverOverride(null);
        await sl.reset();
      });

      Future<void> scrollToAndEnsureVisible(
        WidgetTester tester,
        Finder target,
      ) async {
        var attempts = 0;
        while (target.evaluate().isEmpty && attempts < 6) {
          await tester.drag(find.byType(ListView).first, const Offset(0, -220));
          await tester.pumpAndSettle();
          attempts++;
        }
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
      }

      testWidgets(
        'FamilyDocumentsPage truthfully displays "Chỉ lưu trên thiết bị gốc", discloses Chi tiết, and handles pending cleanup retry at 360x800 @ 125%',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(360, 800));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          final tempRoot = Directory.systemTemp.createTempSync('w2_widget_');
          addTearDown(() {
            if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
          });

          final firestore = FakeFirebaseFirestore();
          final uid = identity.uidA;
          await firestore.collection('users').doc(uid).set(<String, dynamic>{
            'id': uid,
            'email': identity.emailA,
            'fullName': 'Nguyễn Minh An',
            'timezone': 'Asia/Ho_Chi_Minh',
            'onboardingCompleted': true,
            'availabilityOptIn': false,
            'createdAt': DateTime(2026, 11, 20).toIso8601String(),
          });
          await firestore
              .collection('users')
              .doc(uid)
              .collection('documents')
              .doc('doc_missing_local_ui')
              .set(<String, dynamic>{
                'id': 'doc_missing_local_ui',
                'ownerId': uid,
                'uploadedBy': uid,
                'uploadedByName': 'Nguyễn Minh An',
                'isFamilyShared': false,
                'folder': 'important_docs',
                'title': 'Sổ hộ khẩu trên máy cũ',
                'referenceCode': 'HK-2026-4455',
                'storageLifecycle': 'localDeviceOnlyBinary',
                'storageScope': 'localEncryptedVault',
                'attachmentId': 'att_other_device_99',
                'createdAt': DateTime(2026, 11, 20).toIso8601String(),
              });

          final auth = MockFirebaseAuth(
            mockUser: MockUser(
              uid: uid,
              email: identity.emailA,
              displayName: 'Nguyễn Minh An',
              isEmailVerified: true,
            ),
            signedIn: true,
          );
          await configureDependencies(
            authOverride: auth,
            firestoreOverride: firestore,
            httpClientOverride: MockClient(
              (_) async => http.Response('{}', 404),
            ),
            googleCalendarTokenOverride: ({required interactive}) async => null,
            financialClassifierOverride: FastTextClassifier(
              useWorkerIsolate: false,
            ),
          );

          final storage = SparkSafeFileStorageService(
            customVaultRootPath: tempRoot.path,
            vaultBridge: NativeSecureVaultBridge.testable(),
          );
          // Seed a pending local cleanup record for UID A (real dart:io inside runAsync)
          await tester.runAsync(
            () => storage.recordPendingCleanup(
              userId: uid,
              attachmentId: 'att_orphan_cleanup_01',
            ),
          );
          final docRepo = DocumentVaultRepositoryImpl(
            firestore,
            fileStorage: storage,
            customVaultRootPath: tempRoot.path,
          );

          await tester.pumpWidget(
            MultiBlocProvider(
              providers: [
                BlocProvider<ThemeBloc>(create: (_) => sl<ThemeBloc>()),
                BlocProvider<AuthBloc>(
                  create: (_) =>
                      sl<AuthBloc>()..add(const AuthSubscriptionRequested()),
                ),
                BlocProvider<DocumentVaultBloc>(
                  create: (_) =>
                      DocumentVaultBloc(repository: docRepo)
                        ..add(DocumentVaultWatchStarted(userId: uid)),
                ),
              ],
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: AppTheme.dark(),
                localizationsDelegates: const [
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                supportedLocales: const [
                  Locale('vi', 'VN'),
                  Locale('en', 'US'),
                ],
                builder: (context, child) {
                  final mq = MediaQuery.of(context);
                  return MediaQuery(
                    data: mq.copyWith(
                      size: const Size(360, 800),
                      textScaler: const TextScaler.linear(1.25),
                    ),
                    child: LifeOsMotionHost(
                      child: LifeOsTopToastHost(
                        child: child ?? const SizedBox.shrink(),
                      ),
                    ),
                  );
                },
                home: const FamilyDocumentsPage(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          // 1. Pending cleanup banner is visible and retry clears it cleanly
          final bannerFinder = find.byKey(
            const Key('documents_pending_cleanup_banner'),
          );
          await scrollToAndEnsureVisible(tester, bannerFinder);
          expect(bannerFinder, findsOneWidget);
          final retryBtnFinder = find.byKey(
            const Key('documents_retry_cleanup_btn'),
          );
          await scrollToAndEnsureVisible(tester, retryBtnFinder);
          await tester.tap(retryBtnFinder);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(
              const Key('documents_pending_cleanup_banner'),
              skipOffstage: false,
            ),
            findsNothing,
          );

          // 2. Document shows truthful "Chỉ lưu trên thiết bị gốc" pill & expands Chi tiết
          final pillFinder = find.byKey(
            const Key('doc_local_availability_pill_doc_missing_local_ui'),
          );
          await scrollToAndEnsureVisible(tester, pillFinder);
          expect(pillFinder, findsOneWidget);
          expect(find.text('Chỉ lưu trên thiết bị gốc'), findsOneWidget);

          final detailsToggle = find.byKey(
            const Key('doc_details_toggle_doc_missing_local_ui'),
          );
          await scrollToAndEnsureVisible(tester, detailsToggle);
          await tester.tap(detailsToggle);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final previewBtn = find.byKey(
            const Key('preview_doc_attachment_doc_missing_local_ui'),
          );
          await scrollToAndEnsureVisible(tester, previewBtn);
          await tester.tap(previewBtn);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          expect(
            find.byKey(const Key('document_attachment_preview_dialog')),
            findsOneWidget,
          );
          expect(
            find.textContaining(
              'tệp mã hóa không tồn tại trên thiết bị hiện tại',
            ),
            findsOneWidget,
          );

          // Close preview dialog and flush pending toast timers cleanly before unmount
          await tester.tap(find.text('Đóng'));
          await tester.pumpAndSettle();
          await tester.pump(const Duration(seconds: 5));
          await tester.pumpAndSettle();
        },
      );
    },
  );
}
