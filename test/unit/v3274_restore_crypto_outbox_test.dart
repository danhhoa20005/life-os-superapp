import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' as cryptography;
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_os/core/backup/lifeos_backup_restore_engine.dart';
import 'package:life_os/core/error/app_exception.dart';
import 'package:life_os/core/offline/offline_outbox_service.dart';
import 'package:life_os/core/services/native_secure_vault_bridge.dart';
import 'package:life_os/features/backup/data/datasources/firestore_backup_remote_datasource.dart';
import 'package:life_os/features/backup/data/repositories/backup_repository_impl.dart';
import 'package:life_os/features/backup/domain/entities/backup_entities.dart';
import 'package:life_os/features/backup/domain/services/aes_gcm_256.dart';
import 'package:life_os/features/backup/domain/services/backup_archive_codec.dart';
import 'package:life_os/features/transactions/data/datasources/transaction_remote_datasource.dart';
import 'package:life_os/features/transactions/data/repositories/transaction_repository_impl.dart';
import 'package:life_os/features/transactions/domain/usecases/transaction_usecases.dart';

Uint8List _hexToBytes(String hex) {
  final clean = hex.replaceAll(RegExp(r'\s+'), '');
  final out = Uint8List(clean.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

String _bytesToHex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

String _buildLegacyV3EncryptedArchive({
  required String ownerId,
  required String passphrase,
  required int iterations,
}) {
  final canonicalData = <String, dynamic>{
    'schemaVersion': 3,
    'ownerId': ownerId,
    'exportedAtUtc': '2026-11-25T10:00:00.000Z',
    'archiveKind': 'full_owner_backup',
    'limitations': BackupCollectionCatalog.defaultLimitationsVi,
    'collections': <String, dynamic>{
      for (final key in BackupCollectionCatalog.allKeys)
        key: key == BackupCollectionCatalog.wallets
            ? [
                {'id': 'w_v3', 'name': 'Ví v3', 'balanceMinor': 750000},
              ]
            : const <Map<String, dynamic>>[],
    },
  };
  final plainBytes = utf8.encode(jsonEncode(canonicalData));
  final shaHex = sha256.convert(plainBytes).toString();
  final salt = Uint8List.fromList(List<int>.generate(16, (i) => i + 1));
  final nonce = Uint8List.fromList(List<int>.generate(16, (i) => i + 33));
  final masterKey = BackupArchiveCodec.pbkdf2HmacSha256(
    passwordBytes: utf8.encode(passphrase),
    salt: salt,
    iterations: iterations,
    dkLen: 32,
  );
  final expand = Hmac(sha256, masterKey);
  final encKey = expand.convert(utf8.encode('lifeos-backup-v3-enc\x01')).bytes;
  final macKey = expand.convert(utf8.encode('lifeos-backup-v3-mac\x01')).bytes;

  final out = Uint8List(plainBytes.length);
  final ctrHmac = Hmac(sha256, encKey);
  var counter = 0;
  var offset = 0;
  while (offset < plainBytes.length) {
    final block = ctrHmac.convert(<int>[
      ...nonce,
      (counter >> 24) & 0xFF,
      (counter >> 16) & 0xFF,
      (counter >> 8) & 0xFF,
      counter & 0xFF,
    ]).bytes;
    final chunk = (plainBytes.length - offset) < 32
        ? (plainBytes.length - offset)
        : 32;
    for (var i = 0; i < chunk; i++) {
      out[offset + i] = plainBytes[offset + i] ^ block[i];
    }
    offset += chunk;
    counter++;
  }
  final prefix = utf8.encode(
    'PBKDF2-HMAC-SHA256|$iterations|STREAM-SHA256-ETM|',
  );
  final mac = Hmac(
    sha256,
    macKey,
  ).convert(<int>[...prefix, ...salt, ...nonce, ...out]).bytes;

  return jsonEncode(<String, dynamic>{
    'format': BackupArchiveCodec.magicEnvelopeV3,
    'encrypted': true,
    'kdf': 'PBKDF2-HMAC-SHA256',
    'iterations': iterations,
    'cipher': 'STREAM-SHA256-ETM',
    'saltB64': base64Encode(salt),
    'nonceB64': base64Encode(nonce),
    'macB64': base64Encode(mac),
    'ciphertextB64': base64Encode(out),
    'plaintextSha256': shaHex,
  });
}

Future<String> _snapshotFirestoreUserHash(
  FakeFirebaseFirestore db,
  String uid,
) async {
  const cols = <String>[
    'wallets',
    'transactions',
    'documents',
    'vehicles',
    'life_notes',
    'budgets',
    'personal_tasks',
    'private_events',
  ];
  dynamic normalize(dynamic v) {
    if (v is Timestamp) return '__ts:${v.toDate().toUtc().toIso8601String()}';
    if (v is DateTime) return '__dt:${v.toUtc().toIso8601String()}';
    if (v is Map) {
      final keys = v.keys.map((k) => k.toString()).toList()..sort();
      return {for (final k in keys) k: normalize(v[k])};
    }
    if (v is List) return v.map(normalize).toList();
    return v;
  }

  final out = <String, dynamic>{};
  for (final col in cols) {
    final snap = await db.collection('users').doc(uid).collection(col).get();
    final docs = snap.docs.toList()..sort((a, b) => a.id.compareTo(b.id));
    out[col] = {for (final d in docs) d.id: normalize(d.data())};
  }
  return sha256.convert(utf8.encode(jsonEncode(out))).toString();
}

void main() {
  group('CRYPTO-01: Audited package:cryptography AES-256-GCM & Codec v4', () {
    test(
      'NIST SP 800-38D AES-256-GCM Known-Answer Test vectors (TC 13, 14, 15, 16) match byte-for-byte',
      () async {
        // Test Case 13: empty plaintext, empty AAD
        final tc13Key = _hexToBytes(
          '0000000000000000000000000000000000000000000000000000000000000000',
        );
        final tc13Nonce = _hexToBytes('000000000000000000000000');
        final tc13Enc = await Aes256Gcm.encryptAsync(
          key: tc13Key,
          nonce: tc13Nonce,
          plaintext: Uint8List(0),
        );
        expect(tc13Enc.ciphertext, isEmpty);
        expect(_bytesToHex(tc13Enc.tag), '530f8afbc74536b9a963b4f1c4cb738b');
        final tc13Dec = await Aes256Gcm.decryptAsync(
          key: tc13Key,
          nonce: tc13Nonce,
          ciphertext: tc13Enc.ciphertext,
          tag: tc13Enc.tag,
        );
        expect(tc13Dec, isEmpty);

        // Test Case 14: 16 zero bytes plaintext, empty AAD
        final tc14Pt = _hexToBytes('00000000000000000000000000000000');
        final tc14Enc = await Aes256Gcm.encryptAsync(
          key: tc13Key,
          nonce: tc13Nonce,
          plaintext: tc14Pt,
        );
        expect(
          _bytesToHex(tc14Enc.ciphertext),
          'cea7403d4d606b6e074ec5d3baf39d18',
        );
        expect(_bytesToHex(tc14Enc.tag), 'd0d1c8a799996bf0265b98b5d48ab919');

        // Test Case 15: 64-byte plaintext, empty AAD (direct cryptography.AesGcm check too)
        final tc15Key = _hexToBytes(
          'feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308',
        );
        final tc15Nonce = _hexToBytes('cafebabefacedbaddecaf888');
        final tc15Pt = _hexToBytes(
          'd9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a72'
          '1c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b391aafd255',
        );
        final algo = cryptography.AesGcm.with256bits();
        final directBox = await algo.encrypt(
          tc15Pt,
          secretKey: cryptography.SecretKeyData(tc15Key),
          nonce: tc15Nonce,
        );
        expect(
          _bytesToHex(directBox.cipherText),
          '522dc1f099567d07f47f37a32a84427d643a8cdcbfe5c0c97598a2bd2555d1aa'
          '8cb08e48590dbb3da7b08b1056828838c5f61e6393ba7a0abcc9f662898015ad',
        );
        expect(
          _bytesToHex(directBox.mac.bytes),
          'b094dac5d93471bdec1a502270e3cc6c',
        );

        // Test Case 16: 60-byte plaintext + 20-byte AAD
        final tc16Pt = _hexToBytes(
          'd9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a72'
          '1c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39',
        );
        final tc16Aad = _hexToBytes('feedfacedeadbeeffeedfacedeadbeefabaddad2');
        final tc16Enc = await Aes256Gcm.encryptAsync(
          key: tc15Key,
          nonce: tc15Nonce,
          plaintext: tc16Pt,
          aad: tc16Aad,
        );
        expect(
          _bytesToHex(tc16Enc.ciphertext),
          '522dc1f099567d07f47f37a32a84427d643a8cdcbfe5c0c97598a2bd2555d1aa'
          '8cb08e48590dbb3da7b08b1056828838c5f61e6393ba7a0abcc9f662',
        );
        expect(_bytesToHex(tc16Enc.tag), '76fc6ece0f4e1768cddf8853bb2d551b');
        final tc16Dec = await Aes256Gcm.decryptAsync(
          key: tc15Key,
          nonce: tc15Nonce,
          ciphertext: tc16Enc.ciphertext,
          tag: tc16Enc.tag,
          aad: tc16Aad,
        );
        expect(tc16Dec, tc16Pt);
      },
    );

    test(
      'LIFEOS_BACKUP_V4 roundtrip, wrong password, AAD/header tamper, body tamper, and legacy v3 decode',
      () async {
        const codec = BackupArchiveCodec();
        final archive = await codec.createArchiveAsync(
          ownerId: 'u_v4_crypto',
          passphrase: 'Strong#V4#Password!',
          collections: {
            BackupCollectionCatalog.wallets: [
              {'id': 'w1', 'name': 'Ví V4', 'balanceMinor': 12500000},
            ],
            BackupCollectionCatalog.transactions: [
              {
                'id': 'tx1',
                'walletId': 'w1',
                'kind': 'expense',
                'amountMinor': 250000,
                'occurredAt': '2026-11-27T01:00:00Z',
              },
            ],
          },
        );

        final env = jsonDecode(archive) as Map<String, dynamic>;
        expect(env['format'], BackupArchiveCodec.magicEnvelopeV4);
        expect(env['iterations'], 210000);
        expect(env['cipher'], 'AES-256-GCM');

        // Roundtrip
        final preview = await codec.previewAndValidateAsync(
          archive,
          passphrase: 'Strong#V4#Password!',
        );
        expect(preview.isLegacyFormat, isFalse);
        expect(preview.wasEncrypted, isTrue);
        expect(preview.checksumVerified, isTrue);
        expect(preview.walletCount, 1);
        expect(preview.transactionCount, 1);

        // Wrong password rejection
        await expectLater(
          codec.previewAndValidateAsync(archive, passphrase: 'WrongPassword'),
          throwsFormatException,
        );

        // AAD / header tamper rejection
        final badAad = Map<String, dynamic>.from(env)
          ..['aad'] = 'LIFEOS_BACKUP_V4|4|4|PBKDF2-HMAC-SHA256|1|AES-256-GCM';
        await expectLater(
          codec.previewAndValidateAsync(
            jsonEncode(badAad),
            passphrase: 'Strong#V4#Password!',
          ),
          throwsFormatException,
        );

        final badIter = Map<String, dynamic>.from(env)..['iterations'] = 209999;
        await expectLater(
          codec.previewAndValidateAsync(
            jsonEncode(badIter),
            passphrase: 'Strong#V4#Password!',
          ),
          throwsFormatException,
        );

        // Body tamper rejection (ciphertext + tag)
        final ctBytes = base64Decode(env['ciphertextB64'] as String);
        ctBytes[0] ^= 0x01;
        final badBody = Map<String, dynamic>.from(env)
          ..['ciphertextB64'] = base64Encode(ctBytes);
        await expectLater(
          codec.previewAndValidateAsync(
            jsonEncode(badBody),
            passphrase: 'Strong#V4#Password!',
          ),
          throwsFormatException,
        );

        final tagBytes = base64Decode(env['tagB64'] as String);
        tagBytes[0] ^= 0x80;
        final badTag = Map<String, dynamic>.from(env)
          ..['tagB64'] = base64Encode(tagBytes);
        await expectLater(
          codec.previewAndValidateAsync(
            jsonEncode(badTag),
            passphrase: 'Strong#V4#Password!',
          ),
          throwsFormatException,
        );

        // Legacy v3 decode compatibility
        final v3Archive = _buildLegacyV3EncryptedArchive(
          ownerId: 'u_legacy_v3',
          passphrase: 'LegacyV3#Pass',
          iterations: 120000,
        );
        final v3Preview = await codec.previewAndValidateAsync(
          v3Archive,
          passphrase: 'LegacyV3#Pass',
        );
        expect(v3Preview.schemaVersion, 3);
        expect(v3Preview.isLegacyFormat, isTrue);
        expect(v3Preview.wasEncrypted, isTrue);
        expect(v3Preview.walletCount, 1);
      },
    );

    test(
      'Random 12-byte nonce & 16-byte salt uniqueness across 50 encryptions',
      () async {
        const fastCodec = BackupArchiveCodec.forTesting(kdfIterations: 10000);
        final nonces = <String>{};
        final salts = <String>{};
        for (var i = 0; i < 50; i++) {
          final enc = await fastCodec.createArchiveAsync(
            ownerId: 'u_nonce_test',
            passphrase: 'SamePassword#50',
            collections: {
              BackupCollectionCatalog.wallets: [
                {'id': 'w1', 'name': 'Ví', 'balanceMinor': 1000},
              ],
            },
          );
          final map = jsonDecode(enc) as Map<String, dynamic>;
          final nonceB64 = map['nonceB64'] as String;
          final saltB64 = map['saltB64'] as String;
          expect(base64Decode(nonceB64).length, 12);
          expect(base64Decode(saltB64).length, 16);
          nonces.add(nonceB64);
          salts.add(saltB64);
        }
        expect(nonces.length, 50);
        expect(salts.length, 50);
      },
    );
  });

  group('DATA-05: Safe Staged Restore, Rollback & Invariant Verification', () {
    test(
      'Partial backup omitting `documents` & `vehicles` in replaceConfirmed NEVER deletes existing live documents or vehicles',
      () async {
        final db = FakeFirebaseFirestore();
        const uid = 'u_data05_partial';
        final txRepo = TransactionRepositoryImpl(
          TransactionRemoteDataSource(db),
        );
        final ds = FirestoreBackupRemoteDataSource(
          firestore: db,
          transactionRepository: txRepo,
          createTransactionUseCase: CreateTransactionUseCase(txRepo),
          reverseTransactionUseCase: ReverseTransactionUseCase(txRepo),
        );

        await db
            .collection('users')
            .doc(uid)
            .collection('documents')
            .doc('doc_passport')
            .set({
              'id': 'doc_passport',
              'ownerId': uid,
              'title': 'Hộ chiếu quan trọng',
            });
        await db
            .collection('users')
            .doc(uid)
            .collection('vehicles')
            .doc('veh_1')
            .set({'id': 'veh_1', 'ownerId': uid, 'name': 'Honda SH'});
        await db
            .collection('users')
            .doc(uid)
            .collection('wallets')
            .doc('w_old')
            .set({
              'id': 'w_old',
              'ownerId': uid,
              'name': 'Ví cũ',
              'type': 'cash',
              'balanceMinor': 100000,
            });

        // Encode a PARTIAL archive containing ONLY wallets + transactions
        const fastCodec = BackupArchiveCodec.forTesting(kdfIterations: 100000);
        final partialArchive = await fastCodec.createArchiveAsync(
          ownerId: uid,
          passphrase: 'PartialKey#2026',
          collections: const {
            BackupCollectionCatalog.wallets: [
              {
                'id': 'w_new',
                'name': 'Ví mới',
                'type': 'cash',
                'balanceMinor': 450000,
              },
            ],
            BackupCollectionCatalog.transactions: [
              {
                'id': 'tx_1',
                'walletId': 'w_new',
                'kind': 'expense',
                'amountMinor': 50000,
                'categoryName': 'Ăn uống',
                'occurredAt': '2026-11-27T02:00:00Z',
              },
            ],
          },
        );
        final preview = await fastCodec.previewAndValidateAsync(
          partialArchive,
          passphrase: 'PartialKey#2026',
        );
        expect(
          preview.scopedCollectionKeys,
          containsAll([
            BackupCollectionCatalog.wallets,
            BackupCollectionCatalog.transactions,
          ]),
        );
        expect(
          preview.scopedCollectionKeys.contains(
            BackupCollectionCatalog.documents,
          ),
          isFalse,
        );
        expect(
          preview.scopedCollectionKeys.contains(
            BackupCollectionCatalog.vehicles,
          ),
          isFalse,
        );

        final report = await ds.restoreAllOwnerCollections(
          targetUserId: uid,
          preview: preview,
          mode: BackupRestoreMode.replaceConfirmed,
          explicitReplaceConfirmation: true,
        );
        expect(report.isCleanSuccess, isTrue);

        // Omitted collections remain 100% intact!
        expect(
          (await db
                  .collection('users')
                  .doc(uid)
                  .collection('documents')
                  .doc('doc_passport')
                  .get())
              .exists,
          isTrue,
        );
        expect(
          (await db
                  .collection('users')
                  .doc(uid)
                  .collection('vehicles')
                  .doc('veh_1')
                  .get())
              .exists,
          isTrue,
        );
        // Scoped obsolete wallet `w_old` was pruned cleanly.
        expect(
          (await db
                  .collection('users')
                  .doc(uid)
                  .collection('wallets')
                  .doc('w_old')
                  .get())
              .exists,
          isFalse,
        );
      },
    );

    test(
      'Backup referencing missing targetWalletId fails dry-run validation BEFORE touching a single live doc or checkpoint',
      () async {
        final db = FakeFirebaseFirestore();
        const uid = 'u_data05_fk';
        final txRepo = TransactionRepositoryImpl(
          TransactionRemoteDataSource(db),
        );
        final ds = FirestoreBackupRemoteDataSource(
          firestore: db,
          transactionRepository: txRepo,
          createTransactionUseCase: CreateTransactionUseCase(txRepo),
          reverseTransactionUseCase: ReverseTransactionUseCase(txRepo),
        );

        await db
            .collection('users')
            .doc(uid)
            .collection('wallets')
            .doc('w_live')
            .set({
              'id': 'w_live',
              'ownerId': uid,
              'name': 'Ví sống',
              'type': 'cash',
              'balanceMinor': 900000,
            });
        final beforeHash = await _snapshotFirestoreUserHash(db, uid);

        final badTargetPreview = BackupArchivePreview(
          schemaVersion: 4,
          ownerId: uid,
          exportedAt: DateTime.utc(2026, 11, 27),
          checksumVerified: true,
          wasEncrypted: true,
          archiveSha256: 'deadbeef01',
          collections: const {
            BackupCollectionCatalog.wallets: [
              {
                'id': 'w1',
                'name': 'Ví 1',
                'type': 'cash',
                'balanceMinor': 500000,
              },
            ],
            BackupCollectionCatalog.transactions: [
              {
                'id': 'tx_transfer_bad',
                'walletId': 'w1',
                'targetWalletId': 'w_missing_target',
                'kind': 'transfer',
                'amountMinor': 100000,
                'occurredAt': '2026-11-27T01:00:00Z',
              },
            ],
          },
        );

        await expectLater(
          ds.restoreAllOwnerCollections(
            targetUserId: uid,
            preview: badTargetPreview,
            mode: BackupRestoreMode.replaceConfirmed,
            explicitReplaceConfirmation: true,
          ),
          throwsA(
            isA<AppException>().having(
              (e) => e.code,
              'code',
              'VALIDATION_FAILURE',
            ),
          ),
        );

        // Zero writes occurred (not even checkpoint!)
        final checkpoint = await db
            .collection('users')
            .doc(uid)
            .collection('daily_preferences')
            .doc('backup_restore_checkpoint')
            .get();
        expect(checkpoint.exists, isFalse);
        expect(await _snapshotFirestoreUserHash(db, uid), beforeHash);
      },
    );

    test(
      'Mid-restore write failure OR simulated prune error triggers automatic rollback leaving snapshot hash 100% identical & NEVER marks completed',
      () async {
        final db = FakeFirebaseFirestore();
        const uid = 'u_data05_rollback';
        final txRepo = TransactionRepositoryImpl(
          TransactionRemoteDataSource(db),
        );

        await db
            .collection('users')
            .doc(uid)
            .collection('wallets')
            .doc('w_orig')
            .set({
              'id': 'w_orig',
              'ownerId': uid,
              'name': 'Ví ban đầu',
              'type': 'cash',
              'balanceMinor': 1200000,
            });
        await db
            .collection('users')
            .doc(uid)
            .collection('transactions')
            .doc('tx_orig')
            .set({
              'id': 'tx_orig',
              'ownerId': uid,
              'walletId': 'w_orig',
              'kind': 'expense',
              'direction': 'debit',
              'amountMinor': 200000,
              'currencyCode': 'VND',
              'categoryName': 'Ăn uống',
              'merchant': 'Phở',
              'occurredAt': Timestamp.fromDate(DateTime.utc(2026, 11, 20)),
              'monthKey': '2026-11',
              'sourceKind': 'manual',
              'verification': 'userConfirmed',
            });
        await db
            .collection('users')
            .doc(uid)
            .collection('documents')
            .doc('doc_orig')
            .set({'id': 'doc_orig', 'ownerId': uid, 'title': 'Giấy tờ gốc'});

        final origHash = await _snapshotFirestoreUserHash(db, uid);

        final preview = BackupArchivePreview(
          schemaVersion: 4,
          ownerId: uid,
          exportedAt: DateTime.utc(2026, 11, 27),
          checksumVerified: true,
          wasEncrypted: true,
          archiveSha256: 'cafe1234',
          collections: const {
            BackupCollectionCatalog.wallets: [
              {
                'id': 'w_new',
                'name': 'Ví thay thế',
                'type': 'bank',
                'balanceMinor': 5000000,
              },
            ],
            BackupCollectionCatalog.transactions: [
              {
                'id': 'tx_new',
                'walletId': 'w_new',
                'kind': 'income',
                'amountMinor': 5000000,
                'categoryName': 'Lương',
                'occurredAt': '2026-11-26T08:00:00Z',
              },
            ],
            BackupCollectionCatalog.documents: [
              {'id': 'doc_new', 'title': 'Giấy tờ mới'},
            ],
          },
        );

        // 1. Mid-restore write failure via BackupRepositoryImpl -> automatic rollback + Err
        final midWriteFailDs = FirestoreBackupRemoteDataSource(
          firestore: db,
          transactionRepository: txRepo,
          createTransactionUseCase: CreateTransactionUseCase(txRepo),
          reverseTransactionUseCase: ReverseTransactionUseCase(txRepo),
          onBeforeWrite: (_, _, idx) async {
            if (idx == 2) {
              throw FirebaseException(
                plugin: 'cloud_firestore',
                code: 'unavailable',
                message: 'Simulated mid-restore write crash',
              );
            }
          },
        );
        final repo = BackupRepositoryImpl(remoteDataSource: midWriteFailDs);
        final failRes = await repo.restoreOwnerData(
          targetUserId: uid,
          preview: preview,
          mode: BackupRestoreMode.replaceConfirmed,
          explicitReplaceConfirmation: true,
        );
        expect(failRes.isFailure, isTrue);
        expect(await _snapshotFirestoreUserHash(db, uid), origHash);
        final cp1 = await db
            .collection('users')
            .doc(uid)
            .collection('daily_preferences')
            .doc('backup_restore_checkpoint')
            .get();
        expect(cp1.data()?['status'], 'rolled_back');
        expect(cp1.data()?['status'], isNot('completed'));

        // 2. Simulated prune error -> non-swallowed pruneErrors + automatic rollback + AppException
        final pruneFailDs = FirestoreBackupRemoteDataSource(
          firestore: db,
          transactionRepository: txRepo,
          createTransactionUseCase: CreateTransactionUseCase(txRepo),
          reverseTransactionUseCase: ReverseTransactionUseCase(txRepo),
          onBeforePrune: (colKey, docId) async {
            if (colKey == BackupCollectionCatalog.documents &&
                docId == 'doc_orig') {
              throw FirebaseException(
                plugin: 'cloud_firestore',
                code: 'permission-denied',
                message: 'Simulated prune failure',
              );
            }
          },
        );
        await expectLater(
          pruneFailDs.restoreAllOwnerCollections(
            targetUserId: uid,
            preview: preview,
            mode: BackupRestoreMode.replaceConfirmed,
            explicitReplaceConfirmation: true,
          ),
          throwsA(
            isA<AppException>().having(
              (e) => e.code,
              'code',
              'RESTORE_PRUNE_ROLLED_BACK',
            ),
          ),
        );
        expect(await _snapshotFirestoreUserHash(db, uid), origHash);
        final cp2 = await db
            .collection('users')
            .doc(uid)
            .collection('daily_preferences')
            .doc('backup_restore_checkpoint')
            .get();
        expect(cp2.data()?['status'], 'rolled_back');
        expect(cp2.data()?['rollbackSucceeded'], isTrue);
        expect((cp2.data()?['pruneErrors'] as List?)?.isNotEmpty, isTrue);
      },
    );

    test(
      'Downgrades forged bank verification/webhook claims on imported transactions while keeping live verified bank txs untouched, and NEVER zeroes wallet balances',
      () async {
        final db = FakeFirebaseFirestore();
        const uid = 'u_data05_forged';
        final txRepo = TransactionRepositoryImpl(
          TransactionRemoteDataSource(db),
        );

        // Pre-existing live wallet (`w_shared`) starting at 800,000 AND a live
        // immutable server-verified bank tx (`tx_live_bank`) on `w_shared`.
        await db
            .collection('users')
            .doc(uid)
            .collection('wallets')
            .doc('w_shared')
            .set({
              'id': 'w_shared',
              'ownerId': uid,
              'name': 'Ví chung',
              'type': 'bank',
              'balanceMinor': 800000,
            });
        await db
            .collection('users')
            .doc(uid)
            .collection('transactions')
            .doc('tx_live_bank')
            .set({
              'id': 'tx_live_bank',
              'ownerId': uid,
              'walletId': 'w_shared',
              'kind': 'income',
              'direction': 'credit',
              'amountMinor': 250000,
              'currencyCode': 'VND',
              'categoryName': 'Chuyển khoản đến',
              'merchant': 'SEPAY LIVE',
              'occurredAt': Timestamp.fromDate(DateTime.utc(2026, 11, 25)),
              'monthKey': '2026-11',
              'sourceKind': 'bankWebhook',
              'verification': 'verified',
              'verificationStatus': 'VERIFIED',
              'referenceCode': 'FT99887766',
              'observedBalanceMinor': 800000,
              'ledgerApplied': true,
            });

        final observedWalletBalancesDuringRestore = <int>[];
        final ds = FirestoreBackupRemoteDataSource(
          firestore: db,
          transactionRepository: txRepo,
          createTransactionUseCase: CreateTransactionUseCase(txRepo),
          reverseTransactionUseCase: ReverseTransactionUseCase(txRepo),
          onBeforeWrite: (_, _, _) async {
            final snap = await db
                .collection('users')
                .doc(uid)
                .collection('wallets')
                .doc('w_shared')
                .get();
            final bal = (snap.data()?['balanceMinor'] as num?)?.toInt();
            if (bal != null) {
              observedWalletBalancesDuringRestore.add(bal);
            }
          },
        );

        // Archive claims `w_shared` balance = 500,000 with a single +500,000 income
        // tx (old code would compute initialBalance = 500,000 - 500,000 = 0 and
        // zero `w_shared` mid-restore!), plus forged `verified` / `bankWebhook` claims.
        final forgedPreview = BackupArchivePreview(
          schemaVersion: 4,
          ownerId: uid,
          exportedAt: DateTime.utc(2026, 11, 27),
          checksumVerified: true,
          wasEncrypted: true,
          archiveSha256: 'forged01',
          collections: const {
            BackupCollectionCatalog.wallets: [
              {
                'id': 'w_shared',
                'name': 'Ví chung',
                'type': 'bank',
                'balanceMinor': 500000,
              },
            ],
            BackupCollectionCatalog.transactions: [
              {
                'id': 'tx_forged_bank',
                'walletId': 'w_shared',
                'kind': 'income',
                'amountMinor': 500000,
                'categoryName': 'Lương',
                'merchant': 'FAKE SEPAY',
                'occurredAt': '2026-11-24T08:00:00Z',
                'sourceKind': 'bankWebhook',
                'verification': 'verified',
                'verificationStatus': 'VERIFIED',
                'referenceCode': 'FORGED_REF_123',
                'observedBalanceMinor': 99999999,
                'sourceProvider': 'sepay',
                'sourceEventKey': 'evt_forged',
              },
            ],
          },
        );

        final report = await ds.restoreAllOwnerCollections(
          targetUserId: uid,
          preview: forgedPreview,
          mode: BackupRestoreMode.replaceConfirmed,
          explicitReplaceConfirmation: true,
        );
        expect(report.isCleanSuccess, isTrue);

        // Wallet balance was NEVER zeroed at any point during restore!
        expect(observedWalletBalancesDuringRestore, isNot(contains(0)));

        // Final wallet balance deterministically reconciles backup (500,000) +
        // preserved live immutable bank tx (+250,000) = 750,000!
        final finalWallet = await db
            .collection('users')
            .doc(uid)
            .collection('wallets')
            .doc('w_shared')
            .get();
        expect(finalWallet.data()?['balanceMinor'], 750000);

        // Forged transaction MUST be downgraded to `manual` / `userConfirmed` with bank claims stripped!
        final forgedDoc = await db
            .collection('users')
            .doc(uid)
            .collection('transactions')
            .doc('tx_forged_bank')
            .get();
        expect(forgedDoc.exists, isTrue);
        expect(forgedDoc.data()?['sourceKind'], 'manual');
        expect(forgedDoc.data()?['verification'], 'userConfirmed');
        expect(forgedDoc.data()?['verificationStatus'], 'USER_CONFIRMED');
        expect(forgedDoc.data()?['referenceCode'], isNull);
        expect(forgedDoc.data()?['observedBalanceMinor'], isNull);
        expect(forgedDoc.data()?['sourceProvider'], isNull);

        // Pre-existing live server-verified bank transaction MUST remain 100% intact!
        final liveBankDoc = await db
            .collection('users')
            .doc(uid)
            .collection('transactions')
            .doc('tx_live_bank')
            .get();
        expect(liveBankDoc.exists, isTrue);
        expect(liveBankDoc.data()?['verification'], 'verified');
        expect(liveBankDoc.data()?['sourceKind'], 'bankWebhook');
        expect(liveBankDoc.data()?['referenceCode'], 'FT99887766');
      },
    );
  });

  group('DATA-06: Durable Atomic File-Backed Outbox & Session Isolation', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('lifeos_outbox_v3274_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test(
      '1,000 concurrent enqueue + flushDue operations across durable atomic file-backed storage lose 0 ops and produce 0 duplicate executions',
      () async {
        final vault = NativeSecureVaultBridge.testable();
        final outbox = OfflineOutboxService(
          vault: vault,
          durableStorageDir: tempDir,
        );
        const uid = 'u_outbox_1000';
        await outbox.setActiveUserId(uid);

        final execCounts = <String, int>{};
        final now = DateTime.utc(2026, 11, 27, 12, 0);
        final futures = <Future<Object?>>[];

        for (var i = 0; i < 1000; i++) {
          futures.add(
            outbox.enqueue(
              OutboxRecord(
                operationId: 'op1000_$i',
                ownerId: uid,
                entityType: i % 4 == 0 ? 'transaction' : 'task',
                entityId: 'ent_$i',
                payload: {'seq': i},
                baseUpdatedAtEpochMs: now.millisecondsSinceEpoch + i,
              ),
            ),
          );
          if (i % 5 == 0) {
            futures.add(
              outbox.flushDue(
                userId: uid,
                nowOverride: now,
                executor: (rec) async {
                  await Future<void>.microtask(() {});
                  execCounts[rec.operationId] =
                      (execCounts[rec.operationId] ?? 0) + 1;
                  return OutboxRemoteOutcome.synced;
                },
              ),
            );
          }
        }
        await Future.wait(futures);

        // Drain any remaining items enqueued while final phase-2 batches ran.
        final finalTel = await outbox.flushDue(
          userId: uid,
          nowOverride: now.add(const Duration(seconds: 5)),
          executor: (rec) async {
            execCounts[rec.operationId] =
                (execCounts[rec.operationId] ?? 0) + 1;
            return OutboxRemoteOutcome.synced;
          },
        );

        expect(finalTel.pendingCount, 0);
        expect(execCounts.length, 1000);
        for (var i = 0; i < 1000; i++) {
          expect(execCounts['op1000_$i'], 1);
        }
        expect(await outbox.pendingCountForActiveUser(), 0);
        await outbox.dispose();

        // Reload in a brand-new OfflineOutboxService pointing at same dir.
        final reloaded = OfflineOutboxService(
          vault: NativeSecureVaultBridge.testable(),
          durableStorageDir: tempDir,
        );
        expect(await reloaded.loadEntries(uid), isEmpty);
        await reloaded.dispose();
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );

    test(
      'Mid-flight flushDue interrupted by setActiveUserId(user_b) or clearSessionOnSignOut NEVER leaks callbacks/ACKs across users',
      () async {
        final outbox = OfflineOutboxService(
          vault: NativeSecureVaultBridge.testable(),
          durableStorageDir: tempDir,
        );
        final now = DateTime.utc(2026, 11, 27, 13, 0);
        await outbox.setActiveUserId('user_a');
        await outbox.enqueue(
          OutboxRecord(
            operationId: 'op_a1',
            ownerId: 'user_a',
            entityType: 'transaction',
            entityId: 'tx_a1',
            payload: const {'amountMinor': 50000},
            baseUpdatedAtEpochMs: now.millisecondsSinceEpoch,
          ),
        );
        await outbox.enqueue(
          OutboxRecord(
            operationId: 'op_a2',
            ownerId: 'user_a',
            entityType: 'transaction',
            entityId: 'tx_a2',
            payload: const {'amountMinor': 60000},
            baseUpdatedAtEpochMs: now.millisecondsSinceEpoch,
          ),
        );
        expect(await outbox.pendingCountForActiveUser(), 2);

        final executedOps = <String>[];
        final telemetryEvents = <OfflineSyncTelemetry>[];
        final sub = outbox.watchTelemetry().listen(telemetryEvents.add);

        // Start flushDue for user_a; during op_a1 execution, switch to user_b!
        final flushFuture = outbox.flushDue(
          userId: 'user_a',
          nowOverride: now,
          executor: (rec) async {
            executedOps.add(rec.operationId);
            if (rec.operationId == 'op_a1') {
              await outbox.setActiveUserId('user_b');
            }
            return OutboxRemoteOutcome.synced;
          },
        );

        await flushFuture;

        // op_a2 MUST NOT execute after session switched to user_b!
        expect(executedOps, ['op_a1']);
        expect(outbox.activeUserId, 'user_b');
        expect(await outbox.loadEntries('user_b'), isEmpty);

        // Sign out and verify user_a's pending items were NOT ACK-deleted!
        await outbox.clearSessionOnSignOut();
        expect(outbox.activeUserId, isNull);
        expect(await outbox.pendingCountForActiveUser(), 0);

        await outbox.setActiveUserId('user_a');
        final userAEntries = await outbox.loadEntries('user_a');
        expect(userAEntries.length, 2);
        expect(await outbox.pendingCountForActiveUser(), 2);

        await sub.cancel();
        await outbox.dispose();
      },
    );

    test(
      'Corrupted durable outbox recovers cleanly from .bak when valid, or quarantines when both corrupted, and persists OutboxConflictPolicy',
      () async {
        const uid = 'u_durable_recover';
        final outbox1 = OfflineOutboxService(
          vault: NativeSecureVaultBridge.testable(),
          durableStorageDir: tempDir,
        );
        await outbox1.setActiveUserId(uid);

        final t0 = DateTime.utc(2026, 11, 27, 14, 0);
        await outbox1.enqueue(
          OutboxRecord(
            operationId: 'op_tx_policy',
            ownerId: uid,
            entityType: 'transaction',
            entityId: 'tx_1',
            payload: const {'amountMinor': 10000},
            baseUpdatedAtEpochMs: t0.millisecondsSinceEpoch,
          ),
        );
        await outbox1.enqueue(
          OutboxRecord(
            operationId: 'op_cal_policy',
            ownerId: uid,
            entityType: 'calendar_event',
            entityId: 'ev_1',
            payload: const {'title': 'Họp'},
            baseUpdatedAtEpochMs: t0.millisecondsSinceEpoch,
          ),
        );
        await outbox1.enqueue(
          OutboxRecord(
            operationId: 'op_fam_policy',
            ownerId: uid,
            entityType: 'family_split',
            entityId: 'sp_1',
            payload: const {'total': 20000},
            baseUpdatedAtEpochMs: t0.millisecondsSinceEpoch,
          ),
        );
        await outbox1.dispose();

        // Corrupt main `.json` file while `.bak` still holds valid backup!
        final mainFile = tempDir.listSync().whereType<File>().firstWhere(
          (f) => f.path.endsWith('.json'),
        );
        mainFile.writeAsStringSync('{"truncated_corrupt', flush: true);

        final outbox2 = OfflineOutboxService(
          vault: NativeSecureVaultBridge.testable(),
          durableStorageDir: tempDir,
        );
        final recovered = await outbox2.loadEntries(uid);
        expect(outbox2.quarantinedCorruptionCount, 1);
        expect(outbox2.lastCorruptionError, isNotNull);
        expect(recovered.length, greaterThanOrEqualTo(2));
        expect(
          recovered
              .firstWhere((r) => r.operationId == 'op_tx_policy')
              .conflictPolicy,
          OutboxConflictPolicy.idempotentLedger,
        );
        expect(
          recovered
              .firstWhere((r) => r.operationId == 'op_cal_policy')
              .conflictPolicy,
          OutboxConflictPolicy.calendarEtag,
        );
        await outbox2.dispose();

        // Now corrupt BOTH main `.json` AND `.bak` -> must quarantine without silent wipe!
        final main2 = tempDir.listSync().whereType<File>().firstWhere(
          (f) => f.path.endsWith('.json'),
        );
        final bak2 = File('${main2.path}.bak');
        main2.writeAsStringSync('corrupt_main_raw', flush: true);
        bak2.writeAsStringSync('corrupt_bak_raw', flush: true);

        final outbox3 = OfflineOutboxService(
          vault: NativeSecureVaultBridge.testable(),
          durableStorageDir: tempDir,
        );
        final emptyAfterDoubleCorrupt = await outbox3.loadEntries(uid);
        expect(emptyAfterDoubleCorrupt, isEmpty);
        expect(outbox3.quarantinedCorruptionCount, 2);
        expect(outbox3.quarantinedKeys.length, 2);
        expect(
          File(outbox3.quarantinedKeys.first).readAsStringSync(),
          'corrupt_main_raw',
        );
        expect(
          File(outbox3.quarantinedKeys.last).readAsStringSync(),
          'corrupt_bak_raw',
        );
        await outbox3.dispose();
      },
    );
  });
}
