import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_os/core/backup/lifeos_backup_restore_engine.dart';
import 'package:life_os/core/error/app_exception.dart';
import 'package:life_os/core/error/error_mapper.dart';
import 'package:life_os/features/backup/data/datasources/firestore_backup_remote_datasource.dart';
import 'package:life_os/features/backup/data/repositories/backup_repository_impl.dart';
import 'package:life_os/features/backup/data/services/backup_file_share_service_impl.dart';
import 'package:life_os/features/backup/domain/entities/backup_entities.dart';
import 'package:life_os/features/backup/domain/repositories/backup_repository.dart';
import 'package:life_os/features/backup/domain/services/backup_archive_codec.dart';
import 'package:life_os/features/backup/domain/usecases/backup_usecases.dart';
import 'package:life_os/features/backup/presentation/bloc/backup_bloc.dart';
import 'package:life_os/features/backup/presentation/bloc/backup_event.dart';
import 'package:life_os/features/transactions/data/datasources/transaction_remote_datasource.dart';
import 'package:life_os/features/transactions/data/repositories/transaction_repository_impl.dart';
import 'package:life_os/features/transactions/domain/entities/transaction_entities.dart';
import 'package:life_os/features/transactions/domain/usecases/transaction_usecases.dart';

import '../support/lifeos_fault_injector.dart';
import '../support/lifeos_synthetic_fixture_factory.dart';

String _buildLegacyV3Archive({
  required String ownerId,
  required String passphrase,
  required int iterations,
}) {
  final canonicalData = <String, dynamic>{
    'schemaVersion': 3,
    'ownerId': ownerId,
    'exportedAtUtc': '2026-11-20T09:00:00.000Z',
    'archiveKind': 'full_owner_backup',
    'limitations': BackupCollectionCatalog.defaultLimitationsVi,
    'collections': <String, dynamic>{
      for (final key in BackupCollectionCatalog.allKeys)
        key: key == BackupCollectionCatalog.wallets
            ? [
                {
                  'id': 'w_v3_main',
                  'name': 'Ví v3 cũ',
                  'type': 'cash',
                  'balanceMinor': 1250000,
                },
              ]
            : (key == BackupCollectionCatalog.transactions
                  ? [
                      {
                        'id': 'tx_v3_1',
                        'walletId': 'w_v3_main',
                        'kind': 'income',
                        'amountMinor': 1250000,
                        'categoryName': 'Lương',
                        'merchant': 'V3 Salary',
                        'occurredAt': '2026-11-20T08:00:00.000Z',
                      },
                    ]
                  : const <Map<String, dynamic>>[]),
    },
  };
  final plainBytes = utf8.encode(jsonEncode(canonicalData));
  final shaHex = sha256.convert(plainBytes).toString();
  final salt = Uint8List.fromList(List<int>.generate(16, (i) => i + 11));
  final nonce = Uint8List.fromList(List<int>.generate(16, (i) => i + 41));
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
    final chunk = math.min(32, plainBytes.length - offset);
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

Future<String> _rawFirestoreSnapshotHash(
  FakeFirebaseFirestore db,
  String uid,
) async {
  const cols = <String>[
    'wallets',
    'categories',
    'transactions',
    'budgets',
    'personal_tasks',
    'private_events',
    'vehicles',
    'bills',
    'life_notes',
    'documents',
    'bank_accounts',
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

Future<Map<String, dynamic>> _businessEquivalenceSnapshot(
  FakeFirebaseFirestore db,
  String uid, {
  required String sourceUid,
}) async {
  const cols = <String>[
    'wallets',
    'categories',
    'transactions',
    'budgets',
    'personal_tasks',
    'life_notes',
    'documents',
  ];
  const volatileFields = <String>{
    'createdAt',
    'updatedAt',
    'lastAuditId',
    'lastRestoredSessionId',
    'operationId',
    'localAttachmentPath',
    'localAttachmentOmitted',
    'partialRefundTotalMinor',
    'uploadedBy',
    '__tsFields',
  };
  dynamic normalize(dynamic v) {
    if (v is Timestamp) return '__ts:${v.toDate().toUtc().toIso8601String()}';
    if (v is DateTime) return '__dt:${v.toUtc().toIso8601String()}';
    if (v is Map) {
      final keys =
          v.keys
              .map((k) => k.toString())
              .where((k) => !volatileFields.contains(k) && v[k] != null)
              .toList()
            ..sort();
      return {
        for (final k in keys)
          k:
              (k == 'ownerId' ||
                  k == 'createdBy' ||
                  k == 'assigneeId' ||
                  k == 'uploadedBy')
              ? '__OWNER__'
              : normalize(v[k]),
      };
    }
    if (v is List) return v.map(normalize).toList();
    if (v == sourceUid || v == uid) return '__OWNER__';
    return v;
  }

  final out = <String, dynamic>{};
  for (final col in cols) {
    final snap = await db.collection('users').doc(uid).collection(col).get();
    final docs = snap.docs.toList()..sort((a, b) => a.id.compareTo(b.id));
    out[col] = {for (final d in docs) d.id: normalize(d.data())};
  }
  return out;
}

Future<String> _businessEquivalenceHash(
  FakeFirebaseFirestore db,
  String uid, {
  required String sourceUid,
}) async {
  final snap = await _businessEquivalenceSnapshot(
    db,
    uid,
    sourceUid: sourceUid,
  );
  return sha256.convert(utf8.encode(jsonEncode(snap))).toString();
}

String _normalizedExportCollectionsChecksum(
  Map<String, List<Map<String, dynamic>>> collections, {
  required String ownerIdToMask,
}) {
  const volatileExportKeys = <String>{
    'createdAt',
    'updatedAt',
    'lastRestoredSessionId',
    'lastAuditId',
    'uploadedBy',
    '__tsFields',
  };
  dynamic norm(dynamic v) {
    if (v is Map) {
      final keys = v.keys.map((k) => k.toString()).toList()..sort();
      return {
        for (final k in keys)
          if (v[k] != null && !volatileExportKeys.contains(k))
            k:
                (k == 'ownerId' ||
                    k == 'createdBy' ||
                    k == 'assigneeId' ||
                    k == 'uploadedBy')
                ? '__OWNER__'
                : norm(v[k]),
      };
    }
    if (v is List) return v.map(norm).toList();
    if (v == ownerIdToMask) return '__OWNER__';
    return v;
  }

  final normalizedCols = <String, dynamic>{
    for (final entry in collections.entries)
      entry.key: entry.value.map((m) => norm(m)).toList(),
  };
  return BackupArchiveCodec.computeCollectionsChecksum(normalizedCols);
}

TransactionKind _parseKind(String kind) => switch (kind) {
  'income' => TransactionKind.income,
  'transfer' => TransactionKind.transfer,
  'creditCardPayment' => TransactionKind.creditCardPayment,
  _ => TransactionKind.expense,
};

class _RawThrowingRepository implements BackupRepository {
  @override
  Future<Result<BackupOwnerDataSummary>> loadOwnerSummary({
    required String ownerId,
  }) async {
    throw FirebaseException(
      plugin: 'cloud_firestore',
      code: 'unavailable',
      message:
          'projects/lifeos-prod/databases/(default) Bearer eyJabc.def.ghi email user@leak.test\n#0 main (package:life_os/secret.dart:42)',
    );
  }

  @override
  Future<Result<BackupExportBundle>> exportOwnerData({
    required String ownerId,
    String? passphrase,
    bool allowPlaintextExport = false,
  }) async {
    throw FirebaseException(
      plugin: 'cloud_firestore',
      code: 'permission-denied',
      message: 'Missing or insufficient permissions at /users/$ownerId',
    );
  }

  @override
  Future<Result<BackupExportBundle>> exportTransactionsCsv({
    required String ownerId,
  }) async {
    throw TimeoutException('Export CSV timeout');
  }

  @override
  Future<Result<BackupArchivePreview>> previewAndValidateArchive({
    required String rawArchiveText,
    String? passphrase,
  }) async {
    throw const FormatException('package:life_os/internal.dart:99 bad token');
  }

  @override
  Future<Result<BackupRestoreExecutionReport>> restoreOwnerData({
    required String targetUserId,
    required BackupArchivePreview preview,
    required BackupRestoreMode mode,
    required bool explicitReplaceConfirmation,
    void Function(BackupExecutionProgress progress)? onProgress,
  }) async {
    throw FirebaseException(
      plugin: 'cloud_firestore',
      code: 'aborted',
      message:
          'Transaction aborted #0 (package:cloud_firestore/src/tx.dart:11)',
    );
  }
}

void main() {
  group('M10.01: Export Manifest, Secret Scrubbing, Isolation & Consistency', () {
    test(
      'exportOwnerData emits complete manifest fields, rejects plaintext without opt-in, strips secrets & foreign data, and flags attachmentsIncluded: false',
      () async {
        final ids = LifeOsSyntheticFixtureFactory.buildIdentityPack(
          prefix: 'm1001',
        );
        final db = FakeFirebaseFirestore();
        final txRepo = TransactionRepositoryImpl(
          TransactionRemoteDataSource(db),
        );
        final ds = FirestoreBackupRemoteDataSource(
          firestore: db,
          transactionRepository: txRepo,
          createTransactionUseCase: CreateTransactionUseCase(txRepo),
          reverseTransactionUseCase: ReverseTransactionUseCase(txRepo),
        );
        const fastCodec = BackupArchiveCodec.forTesting(kdfIterations: 100000);
        final repo = BackupRepositoryImpl(
          remoteDataSource: ds,
          codec: fastCodec,
        );

        await db
            .collection('users')
            .doc(ids.uidA)
            .collection('wallets')
            .doc('w_main')
            .set({
              'id': 'w_main',
              'ownerId': ids.uidA,
              'name': 'Ví chính',
              'type': 'bank',
              'balanceMinor': 3500000,
              'apiToken': 'tok_secret_wallet',
              'nestedConfig': {
                'accessToken': 'ya29.secret_access',
                'refreshToken': '1//secret_refresh',
              },
            });

        // Bank account with all sensitive keys that MUST be scrubbed.
        await db
            .collection('users')
            .doc(ids.uidA)
            .collection('bank_accounts')
            .doc('ba_1')
            .set({
              'id': 'ba_1',
              'ownerId': ids.uidA,
              'walletId': 'w_main',
              'bankCode': 'VCB',
              'accountMasked': '•••• 8811',
              'apiToken': 'secret_api_token_value',
              'refreshToken': 'secret_refresh_token_value',
              'accessToken': 'secret_access_token_value',
              'sepayApiToken': 'secret_sepay_api_token_value',
              'webhookSecret': 'secret_webhook_secret_value',
              'password': 'secret_password_value',
              'credential': 'secret_credential_value',
            });

        // Document metadata with local vault path -> path MUST be stripped, attachmentsIncluded == false.
        await db
            .collection('users')
            .doc(ids.uidA)
            .collection('documents')
            .doc('doc_1')
            .set({
              'id': 'doc_1',
              'ownerId': ids.uidA,
              'title': 'Hộ chiếu',
              'localAttachmentPath':
                  '/data/user/0/vn.lifeos/vault/passport.enc',
              'localAttachmentStorageKey': 'vault_passport_enc',
            });

        // Foreign member & family records that MUST NEVER leak into uidA personal export!
        await db
            .collection('users')
            .doc(ids.uidA)
            .collection('life_notes')
            .doc('note_foreign')
            .set({
              'id': 'note_foreign',
              'ownerId': ids.uidB,
              'title': 'Ghi chú riêng của B',
              'content': 'FOREIGN_SECRET_CONTENT',
            });
        await db
            .collection('users')
            .doc(ids.uidA)
            .collection('life_notes')
            .doc('note_family')
            .set({
              'id': 'note_family',
              'ownerId': ids.uidA,
              'familyId': ids.familyId,
              'isFamilyShared': true,
              'title': 'Ghi chú nhóm',
              'content': 'FAMILY_SHARED_CONTENT',
            });
        await db
            .collection('users')
            .doc(ids.uidA)
            .collection('life_notes')
            .doc('note_owner')
            .set({
              'id': 'note_owner',
              'ownerId': ids.uidA,
              'title': 'Ghi chú cá nhân A',
              'content': 'OWNER_ONLY_CONTENT',
            });

        // 1. Default without passphrase MUST fail (no silent plaintext export)
        final refused = await repo.exportOwnerData(ownerId: ids.uidA);
        expect(refused.isFailure, isTrue);

        // 2. Encrypted export (default v4)
        final encRes = await repo.exportOwnerData(
          ownerId: ids.uidA,
          passphrase: 'ExportPass#M1001',
        );
        expect(encRes.isSuccess, isTrue);
        final encBundle = (encRes as Success<BackupExportBundle>).value;
        expect(encBundle.encrypted, isTrue);
        expect(encBundle.schemaVersion, 4);

        final env =
            jsonDecode(encBundle.archiveContent) as Map<String, dynamic>;
        expect(env['format'], BackupArchiveCodec.magicEnvelopeV4);
        expect(env['encrypted'], isTrue);
        expect(env['cipher'], 'AES-256-GCM');

        final manifest = encBundle.manifest!;
        expect(manifest.schemaVersion, 4);
        expect(manifest.createdAtUtc.isUtc, isTrue);
        expect(manifest.timezoneOffsetMinutes, isA<int>());
        expect(manifest.currencyCode, 'VND');
        expect(manifest.attachmentsIncluded, isFalse);
        expect(manifest.completeness, 'full');
        expect(manifest.collectionCounts[BackupCollectionCatalog.wallets], 1);
        expect(manifest.collectionCounts[BackupCollectionCatalog.notes], 1);
        expect(manifest.checksum, isNotEmpty);

        // 3. Plaintext opt-in export verifies embedded JSON manifest & secret scrubbing
        final plainRes = await repo.exportOwnerData(
          ownerId: ids.uidA,
          allowPlaintextExport: true,
        );
        expect(plainRes.isSuccess, isTrue);
        final plainBundle = (plainRes as Success<BackupExportBundle>).value;
        expect(plainBundle.encrypted, isFalse);
        for (final forbidden in const [
          'secret_api_token_value',
          'secret_refresh_token_value',
          'secret_access_token_value',
          'secret_sepay_api_token_value',
          'secret_webhook_secret_value',
          'secret_password_value',
          'secret_credential_value',
          'tok_secret_wallet',
          'ya29.secret_access',
          '1//secret_refresh',
          'FOREIGN_SECRET_CONTENT',
          'FAMILY_SHARED_CONTENT',
          '/data/user/0/vn.lifeos/vault/passport.enc',
        ]) {
          expect(
            plainBundle.archiveContent.contains(forbidden),
            isFalse,
            reason:
                'Exported archive leaked sensitive/foreign data: $forbidden',
          );
        }
        expect(plainBundle.archiveContent, contains('OWNER_ONLY_CONTENT'));

        final plainJson =
            jsonDecode(plainBundle.archiveContent) as Map<String, dynamic>;
        final payload = plainJson['payload'] as Map<String, dynamic>;
        final embeddedManifest = payload['manifest'] as Map<String, dynamic>;
        expect(embeddedManifest['schemaVersion'], 4);
        expect(embeddedManifest['createdAtUtc'], isNotEmpty);
        expect(embeddedManifest['timezoneOffsetMinutes'], isA<int>());
        expect(
          embeddedManifest['collectionCounts'],
          isA<Map<String, dynamic>>(),
        );
        expect(embeddedManifest['checksum'], isNotEmpty);
        expect(embeddedManifest['currencyCode'], 'VND');
        expect(embeddedManifest['attachmentsIncluded'], isFalse);
        expect(embeddedManifest['completeness'], 'full');

        final preview =
            (await repo.previewAndValidateArchive(
                      rawArchiveText: encBundle.archiveContent,
                      passphrase: 'ExportPass#M1001',
                    )
                    as Success<BackupArchivePreview>)
                .value;
        expect(preview.manifest, isNotNull);
        expect(preview.manifest!.attachmentsIncluded, isFalse);
        expect(preview.manifest!.currencyCode, 'VND');
        expect(preview.manifest!.completeness, 'full');
        expect(preview.noteCount, 1);
        expect(
          preview
              .collections[BackupCollectionCatalog.documents]!
              .single['localAttachmentOmitted'],
          isTrue,
        );

        // 4. Partial export (subset of collections) MUST report completeness: 'partial'
        final partialRaw = await fastCodec.createArchiveAsync(
          ownerId: ids.uidA,
          passphrase: 'PartialOnly#1',
          collections: const {
            BackupCollectionCatalog.wallets: [
              {'id': 'w_sub', 'name': 'Ví con', 'balanceMinor': 100000},
            ],
          },
        );
        final partialPreview = await fastCodec.previewAndValidateAsync(
          partialRaw,
          passphrase: 'PartialOnly#1',
        );
        expect(partialPreview.manifest?.completeness, 'partial');
      },
    );

    test(
      'export snapshot consistency retries on transient mid-export mutation and fails closed on persistent mutation',
      () async {
        final db = FakeFirebaseFirestore();
        const uid = 'u_export_consistency';
        final txRepo = TransactionRepositoryImpl(
          TransactionRemoteDataSource(db),
        );
        await db
            .collection('users')
            .doc(uid)
            .collection('wallets')
            .doc('w1')
            .set({
              'id': 'w1',
              'ownerId': uid,
              'name': 'Ví nhất quán',
              'type': 'cash',
              'balanceMinor': 1000000,
            });

        // Case A: Single mutation right after first wallet read -> retries & exports consistent state!
        var injectedOnce = false;
        final retryDs = FirestoreBackupRemoteDataSource(
          firestore: db,
          transactionRepository: txRepo,
          createTransactionUseCase: CreateTransactionUseCase(txRepo),
          reverseTransactionUseCase: ReverseTransactionUseCase(txRepo),
          onBeforeStage: (stage) async {
            if (stage == 'export_after_wallets' && !injectedOnce) {
              injectedOnce = true;
              await txRepo.createTransaction(
                operationId: 'tx_mid_export_1',
                userId: uid,
                walletId: 'w1',
                categoryName: 'Ăn uống',
                kind: TransactionKind.expense,
                amountMinor: 100000,
                merchant: 'Concurrent Shop',
                occurredAt: DateTime.utc(2026, 11, 27),
              );
            }
          },
        );
        final repoA = BackupRepositoryImpl(
          remoteDataSource: retryDs,
          codec: const BackupArchiveCodec.forTesting(kdfIterations: 100000),
        );
        final exportRes = await repoA.exportOwnerData(
          ownerId: uid,
          passphrase: 'ConsistentPass#1',
        );
        expect(exportRes.isSuccess, isTrue);
        final bundle = (exportRes as Success<BackupExportBundle>).value;
        expect(bundle.summary.transactionCount, 1);
        final preview =
            (await repoA.previewAndValidateArchive(
                      rawArchiveText: bundle.archiveContent,
                      passphrase: 'ConsistentPass#1',
                    )
                    as Success<BackupArchivePreview>)
                .value;
        expect(
          preview
              .collections[BackupCollectionCatalog.wallets]!
              .single['balanceMinor'],
          900000,
        );

        // Case B: Persistent mid-export mutations on every attempt -> fails cleanly with CONFLICT_FAILURE
        var seq = 0;
        final alwaysMutatingDs = FirestoreBackupRemoteDataSource(
          firestore: db,
          transactionRepository: txRepo,
          createTransactionUseCase: CreateTransactionUseCase(txRepo),
          reverseTransactionUseCase: ReverseTransactionUseCase(txRepo),
          onBeforeStage: (stage) async {
            if (stage == 'export_after_wallets') {
              seq++;
              await txRepo.createTransaction(
                operationId: 'tx_storm_$seq',
                userId: uid,
                walletId: 'w1',
                categoryName: 'Ăn uống',
                kind: TransactionKind.expense,
                amountMinor: 10000,
                merchant: 'Storm #$seq',
                occurredAt: DateTime.utc(2026, 11, 27),
              );
            }
          },
        );
        final repoB = BackupRepositoryImpl(
          remoteDataSource: alwaysMutatingDs,
          codec: const BackupArchiveCodec.forTesting(kdfIterations: 100000),
        );
        final conflictRes = await repoB.exportOwnerData(
          ownerId: uid,
          passphrase: 'ConsistentPass#2',
        );
        expect(conflictRes.isFailure, isTrue);
        expect(conflictRes.failureOrNull?.code, 'CONFLICT_FAILURE');
      },
    );
  });

  group('M10.06: BackupBloc Startup Recovery, ErrorMapper & Lifecycle States', () {
    test(
      'detects interrupted staging checkpoint on startup, rolls back cleanly on request, handles expired job, and never leaks Firestore stack traces',
      () async {
        final db = FakeFirebaseFirestore();
        const uid = 'u_bloc_recovery';
        final txRepo = TransactionRepositoryImpl(
          TransactionRemoteDataSource(db),
        );
        final ds = FirestoreBackupRemoteDataSource(
          firestore: db,
          transactionRepository: txRepo,
          createTransactionUseCase: CreateTransactionUseCase(txRepo),
          reverseTransactionUseCase: ReverseTransactionUseCase(txRepo),
        );
        final repo = BackupRepositoryImpl(
          remoteDataSource: ds,
          codec: const BackupArchiveCodec.forTesting(kdfIterations: 100000),
        );

        // Pre-seed live user state, then simulate a crashed restore leaving staging checkpoint + staged doc + rollback chunk
        await db
            .collection('users')
            .doc(uid)
            .collection('wallets')
            .doc('w_orig')
            .set({
              'id': 'w_orig',
              'ownerId': uid,
              'name': 'Ví gốc',
              'type': 'cash',
              'balanceMinor': 2000000,
            });
        await db
            .collection('users')
            .doc(uid)
            .collection('wallets')
            .doc('w_staged_partial')
            .set({
              'id': 'w_staged_partial',
              'ownerId': uid,
              'name': 'Ví dở dang',
              'type': 'cash',
              'balanceMinor': 999999,
              'lastRestoredSessionId': 'imp_crashed_99',
            });
        await db
            .collection('users')
            .doc(uid)
            .collection('daily_preferences')
            .doc('backup_restore_rb_0')
            .set({
              'chunkIndex': 0,
              'entries': [
                {
                  'kind': 'top',
                  'col': 'wallets',
                  'id': 'w_orig',
                  'data': {
                    'id': 'w_orig',
                    'ownerId': uid,
                    'name': 'Ví gốc',
                    'type': 'cash',
                    'balanceMinor': 2000000,
                  },
                },
              ],
            });
        await db
            .collection('users')
            .doc(uid)
            .collection('daily_preferences')
            .doc('backup_restore_checkpoint')
            .set({
              'id': 'backup_restore_checkpoint',
              'ownerId': uid,
              'importSessionId': 'imp_crashed_99',
              'mode': 'replace',
              'status': 'staging',
              'archiveSha256': 'abc999',
              'scopedCollections': ['wallets', 'transactions'],
              'plannedCount': 20,
              'committedCount': 3,
              'rollbackChunkCount': 1,
              'failureMessages': [
                '[cloud_firestore/unavailable] projects/life-os/databases/(default) #0 Foo (package:cloud_firestore/tx.dart:99)',
              ],
              'startedAt': Timestamp.fromDate(DateTime.now()),
              'updatedAt': Timestamp.fromDate(DateTime.now()),
              'expiresAt': Timestamp.fromDate(
                DateTime.now().add(const Duration(days: 5)),
              ),
            });

        final tempDir = Directory.systemTemp.createTempSync('lifeos_m1006_');
        addTearDown(() {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });
        final bloc = BackupBloc(
          loadSummary: LoadBackupOwnerSummaryUseCase(repo),
          exportFullBackup: ExportFullBackupUseCase(repo),
          exportTransactionsCsv: ExportTransactionsCsvUseCase(repo),
          previewArchive: PreviewBackupArchiveUseCase(repo),
          restoreArchive: RestoreBackupArchiveUseCase(repo),
          fileShareService: MethodChannelBackupFileShareService(
            fallbackDirectoryOverride: tempDir,
            invokePlatformShare: false,
          ),
        );
        addTearDown(() => unawaited(bloc.close()));

        // Startup checkpoint check
        bloc.add(const BackupPendingCheckpointChecked(uid));
        await bloc.stream.firstWhere(
          (s) => !s.isBusy && s.hasPendingRestoreCheckpoint,
        );
        expect(bloc.state.hasPendingRestoreCheckpoint, isTrue);
        expect(bloc.state.pendingCheckpointStatus, 'staging');
        expect(bloc.state.pendingCheckpoint?.debugJobId, 'imp_crashed_99');
        // Firestore stack trace MUST NOT leak!
        final safeMsg = bloc.state.pendingCheckpoint?.safeMessageVi ?? '';
        expect(safeMsg, isNot(contains('cloud_firestore')));
        expect(safeMsg, isNot(contains('package:')));
        expect(safeMsg, isNot(contains('#0')));

        // User chooses explicit rollback
        bloc.add(const BackupPendingCheckpointRollbackRequested(uid));
        await bloc.stream.firstWhere(
          (s) =>
              !s.isBusy &&
              s.restoreStatus == BackupRestoreLifecycleStatus.rolledBack,
        );
        expect(bloc.state.hasPendingRestoreCheckpoint, isFalse);
        expect(bloc.state.pendingCheckpointStatus, 'rolled_back');
        expect(
          (await db
                  .collection('users')
                  .doc(uid)
                  .collection('wallets')
                  .doc('w_staged_partial')
                  .get())
              .exists,
          isFalse,
        );
        expect(
          (await db
                  .collection('users')
                  .doc(uid)
                  .collection('wallets')
                  .doc('w_orig')
                  .get())
              .data()?['balanceMinor'],
          2000000,
        );
        expect(bloc.state.restoreHistory, isNotEmpty);
        expect(bloc.state.restoreHistory.first.jobId, 'imp_crashed_99');
        expect(
          bloc.state.restoreHistory.first.lifecycleStatus,
          BackupRestoreLifecycleStatus.rolledBack,
        );

        // Expired checkpoint detection
        await db
            .collection('users')
            .doc(uid)
            .collection('daily_preferences')
            .doc('backup_restore_checkpoint')
            .set({
              'id': 'backup_restore_checkpoint',
              'ownerId': uid,
              'importSessionId': 'imp_expired_1',
              'mode': 'merge',
              'status': 'partial',
              'archiveSha256': 'exp123',
              'scopedCollections': ['wallets'],
              'startedAt': Timestamp.fromDate(
                DateTime.now().subtract(const Duration(days: 10)),
              ),
              'expiresAt': Timestamp.fromDate(
                DateTime.now().subtract(const Duration(days: 3)),
              ),
            });
        bloc.add(const BackupPendingCheckpointChecked(uid));
        await bloc.stream.firstWhere(
          (s) => !s.isBusy && s.pendingCheckpointStatus == 'expired',
        );
        expect(bloc.state.hasPendingRestoreCheckpoint, isTrue);
        expect(bloc.state.pendingCheckpoint?.isExpired, isTrue);
        expect(bloc.state.pendingCheckpoint?.canResume, isFalse);

        // Dismiss expired checkpoint
        bloc.add(const BackupPendingCheckpointDismissed(uid));
        await bloc.stream.firstWhere((s) => !s.hasPendingRestoreCheckpoint);
        expect(bloc.state.pendingCheckpointStatus, isNull);
      },
    );

    test(
      'BackupBloc separates previewed -> restoring -> completed / rolledBack states and sanitizes raw exceptions via ErrorMapper',
      () async {
        final db = FakeFirebaseFirestore();
        const uid = 'u_bloc_lifecycle';
        final txRepo = TransactionRepositoryImpl(
          TransactionRemoteDataSource(db),
        );
        final injector = LifeOsFaultInjector();
        final ds = FirestoreBackupRemoteDataSource(
          firestore: db,
          transactionRepository: txRepo,
          createTransactionUseCase: CreateTransactionUseCase(txRepo),
          reverseTransactionUseCase: ReverseTransactionUseCase(txRepo),
          onBeforeWrite: (_, _, _) =>
              injector.checkpoint(LifeOsFaultPoint.beforeLocalWrite),
        );
        const codec = BackupArchiveCodec.forTesting(kdfIterations: 100000);
        final repo = BackupRepositoryImpl(remoteDataSource: ds, codec: codec);

        final archive = await codec.createArchiveAsync(
          ownerId: uid,
          passphrase: 'BlocLifecycle#1',
          collections: const {
            BackupCollectionCatalog.wallets: [
              {
                'id': 'w_bloc_1',
                'name': 'Ví BLoC',
                'type': 'cash',
                'balanceMinor': 500000,
              },
            ],
            BackupCollectionCatalog.transactions: [
              {
                'id': 'tx_bloc_1',
                'walletId': 'w_bloc_1',
                'kind': 'income',
                'amountMinor': 500000,
                'categoryName': 'Lương',
                'occurredAt': '2026-11-27T01:00:00Z',
              },
            ],
          },
        );

        final tempDir = Directory.systemTemp.createTempSync('lifeos_m1006_lc_');
        addTearDown(() {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });
        final bloc = BackupBloc(
          loadSummary: LoadBackupOwnerSummaryUseCase(repo),
          exportFullBackup: ExportFullBackupUseCase(repo),
          exportTransactionsCsv: ExportTransactionsCsvUseCase(repo),
          previewArchive: PreviewBackupArchiveUseCase(repo),
          restoreArchive: RestoreBackupArchiveUseCase(repo),
          fileShareService: MethodChannelBackupFileShareService(
            fallbackDirectoryOverride: tempDir,
            invokePlatformShare: false,
          ),
        );
        addTearDown(() => unawaited(bloc.close()));

        final observedStatuses = <BackupRestoreLifecycleStatus>[];
        final sub = bloc.stream.listen(
          (s) => observedStatuses.add(s.restoreStatus),
        );
        addTearDown(sub.cancel);

        // 1. Preview -> `previewed`
        bloc.add(
          BackupArchivePreviewRequested(
            rawArchiveText: archive,
            passphrase: 'BlocLifecycle#1',
          ),
        );
        await bloc.stream.firstWhere(
          (s) =>
              !s.isBusy &&
              s.restoreStatus == BackupRestoreLifecycleStatus.previewed,
        );

        // 2. Restore with mid-write fault -> `restoring` -> `rolledBack`
        injector.arm(
          LifeOsFaultPoint.beforeLocalWrite,
          startAfterCalls: 1,
          maxTriggers: 1,
          customError: FirebaseException(
            plugin: 'cloud_firestore',
            code: 'unavailable',
            message:
                'Simulated Firestore outage with package:life_os/leak.dart:12',
          ),
        );
        bloc.add(
          const BackupRestoreSubmitted(
            targetUserId: uid,
            mode: BackupRestoreMode.replaceConfirmed,
            explicitReplaceConfirmation: true,
          ),
        );
        await bloc.stream.firstWhere(
          (s) =>
              !s.isBusy &&
              s.restoreStatus == BackupRestoreLifecycleStatus.rolledBack,
        );
        expect(
          observedStatuses,
          contains(BackupRestoreLifecycleStatus.restoring),
        );
        expect(bloc.state.restoreError, isNotNull);
        expect(bloc.state.restoreError, isNot(contains('package:')));
        expect(bloc.state.restoreError, isNot(contains('cloud_firestore')));

        // 3. Clean restore -> `restoring` -> `completed` + job history recorded
        bloc.add(
          const BackupRestoreSubmitted(
            targetUserId: uid,
            mode: BackupRestoreMode.replaceConfirmed,
            explicitReplaceConfirmation: true,
          ),
        );
        await bloc.stream.firstWhere(
          (s) =>
              !s.isBusy &&
              s.restoreStatus == BackupRestoreLifecycleStatus.completed,
        );
        expect(bloc.state.hasPendingRestoreCheckpoint, isFalse);
        expect(bloc.state.restoreHistory.length, greaterThanOrEqualTo(2));
        expect(
          bloc.state.restoreHistory.first.lifecycleStatus,
          BackupRestoreLifecycleStatus.completed,
        );
        expect(bloc.state.restoreHistory.first.committedCount, 2);

        // 4. Raw throwing repository -> ErrorMapper redacts PII/paths/stack traces
        final rawRepo = _RawThrowingRepository();
        final rawBloc = BackupBloc(
          loadSummary: LoadBackupOwnerSummaryUseCase(rawRepo),
          exportFullBackup: ExportFullBackupUseCase(rawRepo),
          exportTransactionsCsv: ExportTransactionsCsvUseCase(rawRepo),
          previewArchive: PreviewBackupArchiveUseCase(rawRepo),
          restoreArchive: RestoreBackupArchiveUseCase(rawRepo),
          fileShareService: MethodChannelBackupFileShareService(
            fallbackDirectoryOverride: tempDir,
            invokePlatformShare: false,
          ),
        );
        addTearDown(() => unawaited(rawBloc.close()));

        rawBloc.add(const BackupSummaryRequested(uid));
        await rawBloc.stream.firstWhere(
          (s) => !s.isBusy && s.summaryError != null,
        );
        expect(rawBloc.state.summaryError, isNot(contains('Bearer')));
        expect(rawBloc.state.summaryError, isNot(contains('user@leak.test')));
        expect(rawBloc.state.summaryError, isNot(contains('package:')));
        expect(rawBloc.state.summaryError, isNot(contains('#0')));
      },
    );
  });

  group('M10.07: Automated Restore Drill (0 / 1 / 1,000+ Records & Fault Injection)', () {
    test(
      '0-record and 1-record export/restore roundtrip preserves exact counts, balances & hash',
      () async {
        final db = FakeFirebaseFirestore();
        const srcZero = 'u_drill_zero_src';
        const dstZero = 'u_drill_zero_dst';
        const srcOne = 'u_drill_one_src';
        const dstOne = 'u_drill_one_dst';

        final txRepo = TransactionRepositoryImpl(
          TransactionRemoteDataSource(db),
        );
        final ds = FirestoreBackupRemoteDataSource(
          firestore: db,
          transactionRepository: txRepo,
          createTransactionUseCase: CreateTransactionUseCase(txRepo),
          reverseTransactionUseCase: ReverseTransactionUseCase(txRepo),
        );
        final repo = BackupRepositoryImpl(
          remoteDataSource: ds,
          codec: const BackupArchiveCodec.forTesting(kdfIterations: 100000),
        );

        // 0 records drill
        final zeroBundle =
            (await repo.exportOwnerData(
                      ownerId: srcZero,
                      passphrase: 'ZeroDrill#2026',
                    )
                    as Success<BackupExportBundle>)
                .value;
        expect(zeroBundle.summary.totalRecordCount, 0);
        expect(zeroBundle.manifest?.completeness, 'full');
        expect(zeroBundle.manifest?.attachmentsIncluded, isFalse);
        final zeroPreview =
            (await repo.previewAndValidateArchive(
                      rawArchiveText: zeroBundle.archiveContent,
                      passphrase: 'ZeroDrill#2026',
                    )
                    as Success<BackupArchivePreview>)
                .value;
        final zeroReport =
            (await repo.restoreOwnerData(
                      targetUserId: dstZero,
                      preview: zeroPreview,
                      mode: BackupRestoreMode.merge,
                      explicitReplaceConfirmation: false,
                    )
                    as Success<BackupRestoreExecutionReport>)
                .value;
        expect(zeroReport.isCleanSuccess, isTrue);
        expect(zeroReport.committedCount, 0);
        expect(
          await _businessEquivalenceHash(db, dstZero, sourceUid: srcZero),
          await _businessEquivalenceHash(db, srcZero, sourceUid: srcZero),
        );

        // 1 record drill (1 wallet)
        await db
            .collection('users')
            .doc(srcOne)
            .collection('wallets')
            .doc('w_single')
            .set({
              'id': 'w_single',
              'ownerId': srcOne,
              'name': 'Ví đơn',
              'type': 'cash',
              'balanceMinor': 777000,
              'isEstimatedBalance': true,
            });
        final oneBundle =
            (await repo.exportOwnerData(
                      ownerId: srcOne,
                      passphrase: 'OneDrill#2026',
                    )
                    as Success<BackupExportBundle>)
                .value;
        expect(oneBundle.summary.totalRecordCount, 1);
        final onePreview =
            (await repo.previewAndValidateArchive(
                      rawArchiveText: oneBundle.archiveContent,
                      passphrase: 'OneDrill#2026',
                    )
                    as Success<BackupArchivePreview>)
                .value;
        final oneReport =
            (await repo.restoreOwnerData(
                      targetUserId: dstOne,
                      preview: onePreview,
                      mode: BackupRestoreMode.merge,
                      explicitReplaceConfirmation: false,
                    )
                    as Success<BackupRestoreExecutionReport>)
                .value;
        expect(oneReport.isCleanSuccess, isTrue);
        expect(oneReport.committedCount, 1);
        expect(oneReport.walletBalanceChecks.single.matched, isTrue);
        expect(oneReport.walletBalanceChecks.single.actualBalanceMinor, 777000);
        expect(
          await _businessEquivalenceHash(db, dstOne, sourceUid: srcOne),
          await _businessEquivalenceHash(db, srcOne, sourceUid: srcOne),
        );
      },
    );

    test(
      '1,000+ record drill (past Firestore 500 batch ceiling) restores exact VND wallet balances, counts, and snapshot hash',
      () async {
        final ids = LifeOsSyntheticFixtureFactory.buildIdentityPack(
          prefix: 'drill1k',
        );
        final seq = LifeOsSyntheticFixtureFactory.buildLedgerSequence(
          seed: 20261127,
          operationCount: 1008,
          walletCount: 4,
        );
        final db = FakeFirebaseFirestore();
        final txRepo = TransactionRepositoryImpl(
          TransactionRemoteDataSource(db),
        );

        // Seed 4 synthetic wallets at opening balances
        for (final entry in seq.openingBalancesMinor.entries) {
          await db
              .collection('users')
              .doc(ids.uidA)
              .collection('wallets')
              .doc(entry.key)
              .set({
                'id': entry.key,
                'ownerId': ids.uidA,
                'name': 'Ví ${entry.key}',
                'type': 'bank',
                'balanceMinor': entry.value,
                'isEstimatedBalance': true,
              });
        }

        // Seed 1,008 deterministic synthetic transactions via ledger repository
        final baseTime = DateTime.utc(2026, 10, 1, 8, 0);
        for (var i = 0; i < seq.operations.length; i++) {
          final op = seq.operations[i];
          await txRepo.createTransaction(
            operationId: op.operationId,
            userId: ids.uidA,
            walletId: op.walletId,
            targetWalletId: op.targetWalletId,
            categoryName: op.kind == 'transfer' ? 'Chuyển nội bộ' : 'Synthetic',
            kind: _parseKind(op.kind),
            amountMinor: op.amountMinor,
            merchant: 'Merchant #$i',
            occurredAt: baseTime.add(Duration(minutes: i * 15)),
          );
        }

        // Add categories, budgets, tasks, notes, and document metadata (total >= 1,020 records)
        await db
            .collection('users')
            .doc(ids.uidA)
            .collection('categories')
            .doc('cat_syn')
            .set({
              'id': 'cat_syn',
              'ownerId': ids.uidA,
              'name': 'Synthetic',
              'direction': 'debit',
              'iconKey': 'category',
            });
        for (var i = 0; i < 4; i++) {
          await db
              .collection('users')
              .doc(ids.uidA)
              .collection('budgets')
              .doc('b_$i')
              .set({
                'id': 'b_$i',
                'ownerId': ids.uidA,
                'categoryId': 'cat_syn',
                'categoryName': 'Synthetic',
                'monthKey': '2026-1${i % 2}',
                'limitMinor': 5000000 + (i * 100000),
              });
          await db
              .collection('users')
              .doc(ids.uidA)
              .collection('personal_tasks')
              .doc('t_$i')
              .set({
                'id': 't_$i',
                'createdBy': ids.uidA,
                'assigneeId': ids.uidA,
                'creatorName': 'Cá nhân',
                'assigneeName': 'Cá nhân',
                'priority': 'medium',
                'status': 'accepted',
                'recurrence': 'none',
                'title': 'Việc #$i',
              });
          await db
              .collection('users')
              .doc(ids.uidA)
              .collection('life_notes')
              .doc('n_$i')
              .set({
                'id': 'n_$i',
                'ownerId': ids.uidA,
                'title': 'Ghi chú #$i',
                'content': 'Nội dung #$i',
              });
        }
        await db
            .collection('users')
            .doc(ids.uidA)
            .collection('documents')
            .doc('doc_meta_only')
            .set({
              'id': 'doc_meta_only',
              'ownerId': ids.uidA,
              'isFamilyShared': false,
              'title': 'Sổ đỏ metadata',
              'localAttachmentPath': '/data/user/0/vn.lifeos/vault/so_do.enc',
              'localAttachmentStorageKey': 'so_do_enc',
            });

        // Verify source balances match independent oracle BEFORE export
        final srcWallets =
            (await txRepo.fetchAllWalletsPaginated(
                      userId: ids.uidA,
                      pageSize: 200,
                    )
                    as Success<List<WalletEntity>>)
                .value;
        for (final w in srcWallets) {
          expect(w.balanceMinor, seq.expectedBalancesMinor[w.id]);
        }

        // Production BackupArchiveCodec (210,000 PBKDF2 iterations + AES-256-GCM in Isolate)
        final ds = FirestoreBackupRemoteDataSource(
          firestore: db,
          transactionRepository: txRepo,
          createTransactionUseCase: CreateTransactionUseCase(txRepo),
          reverseTransactionUseCase: ReverseTransactionUseCase(txRepo),
          pageSize: 200,
        );
        final repo = BackupRepositoryImpl(remoteDataSource: ds);

        final exportSw = Stopwatch()..start();
        final exportRes = await repo.exportOwnerData(
          ownerId: ids.uidA,
          passphrase: 'Drill1000Pass#2026',
        );
        exportSw.stop();
        expect(exportRes.isSuccess, isTrue);
        final bundle = (exportRes as Success<BackupExportBundle>).value;
        expect(bundle.summary.transactionCount, 1008);
        expect(bundle.summary.totalRecordCount, greaterThanOrEqualTo(1026));
        expect(bundle.manifest?.completeness, 'full');
        expect(bundle.manifest?.attachmentsIncluded, isFalse);

        final previewSw = Stopwatch()..start();
        final previewRes = await repo.previewAndValidateArchive(
          rawArchiveText: bundle.archiveContent,
          passphrase: 'Drill1000Pass#2026',
        );
        previewSw.stop();
        expect(previewRes.isSuccess, isTrue);
        final preview = (previewRes as Success<BackupArchivePreview>).value;
        expect(preview.totalRecordCount, bundle.summary.totalRecordCount);

        final restoreSw = Stopwatch()..start();
        final restoreRes = await repo.restoreOwnerData(
          targetUserId: ids.uidB,
          preview: preview,
          mode: BackupRestoreMode.replaceConfirmed,
          explicitReplaceConfirmation: true,
        );
        restoreSw.stop();
        expect(restoreRes.isSuccess, isTrue);
        final report =
            (restoreRes as Success<BackupRestoreExecutionReport>).value;
        expect(report.isCleanSuccess, isTrue);
        expect(report.committedCount, bundle.summary.totalRecordCount);
        expect(report.walletBalanceChecks.length, 4);
        expect(report.walletBalanceChecks.every((c) => c.matched), isTrue);

        // Verify per-wallet VND balances against independent oracle & snapshot hash equivalence!
        final dstWallets =
            (await txRepo.fetchAllWalletsPaginated(
                      userId: ids.uidB,
                      pageSize: 200,
                    )
                    as Success<List<WalletEntity>>)
                .value;
        expect(dstWallets.length, 4);
        for (final w in dstWallets) {
          expect(w.balanceMinor, seq.expectedBalancesMinor[w.id]);
        }
        final dstTxs =
            (await txRepo.fetchAllTransactionsPaginated(
                      userId: ids.uidB,
                      pageSize: 200,
                    )
                    as Success<List<TransactionEntity>>)
                .value;
        expect(dstTxs.length, 1008);

        final srcBusinessSnap = await _businessEquivalenceSnapshot(
          db,
          ids.uidA,
          sourceUid: ids.uidA,
        );
        final dstBusinessSnap = await _businessEquivalenceSnapshot(
          db,
          ids.uidB,
          sourceUid: ids.uidA,
        );
        for (final col in srcBusinessSnap.keys) {
          expect(
            dstBusinessSnap[col],
            srcBusinessSnap[col],
            reason: 'Mismatch in restored collection: $col',
          );
        }
        expect(
          await _businessEquivalenceHash(db, ids.uidB, sourceUid: ids.uidA),
          await _businessEquivalenceHash(db, ids.uidA, sourceUid: ids.uidA),
        );

        // Closed-loop re-export checksum verification across ALL 29 collections
        final reExportRes = await repo.exportOwnerData(
          ownerId: ids.uidB,
          passphrase: 'Drill1000Pass#2026',
        );
        expect(reExportRes.isSuccess, isTrue);
        final reExportBundle =
            (reExportRes as Success<BackupExportBundle>).value;
        final rePreview =
            (await repo.previewAndValidateArchive(
                      rawArchiveText: reExportBundle.archiveContent,
                      passphrase: 'Drill1000Pass#2026',
                    )
                    as Success<BackupArchivePreview>)
                .value;
        expect(
          _normalizedExportCollectionsChecksum(
            rePreview.collections,
            ownerIdToMask: ids.uidB,
          ),
          _normalizedExportCollectionsChecksum(
            preview.collections,
            ownerIdToMask: ids.uidA,
          ),
        );

        // Idempotent merge re-run commits 0 duplicates
        final idempotentRes = await repo.restoreOwnerData(
          targetUserId: ids.uidB,
          preview: preview,
          mode: BackupRestoreMode.merge,
          explicitReplaceConfirmation: false,
        );
        final idempotentReport =
            (idempotentRes as Success<BackupRestoreExecutionReport>).value;
        expect(idempotentReport.isCleanSuccess, isTrue);
        expect(idempotentReport.committedCount, 0);
        expect(idempotentReport.skippedCount, bundle.summary.totalRecordCount);

        // Emit measured drill metrics for report verification
        // ignore: avoid_print
        print(
          '[RESTORE_DRILL_METRICS] records=${bundle.summary.totalRecordCount} '
          'exportMs=${exportSw.elapsedMilliseconds} '
          'decryptVerifyMs=${previewSw.elapsedMilliseconds} '
          'restoreMs=${restoreSw.elapsedMilliseconds} '
          'archiveBytes=${utf8.encode(bundle.archiveContent).length}',
        );
      },
      timeout: const Timeout(Duration(seconds: 90)),
    );

    test(
      'fault injection at beforeWrite, midBatch, pruneError, and concurrentWrite preserves 100% pre-restore hash & live verified bank tx',
      () async {
        final db = FakeFirebaseFirestore();
        const uid = 'u_drill_fault_matrix';
        final txRepo = TransactionRepositoryImpl(
          TransactionRemoteDataSource(db),
        );

        await db
            .collection('users')
            .doc(uid)
            .collection('wallets')
            .doc('w_live')
            .set({
              'id': 'w_live',
              'ownerId': uid,
              'name': 'Ví Live VCB',
              'type': 'bank',
              'balanceMinor': 4500000,
            });
        await db
            .collection('users')
            .doc(uid)
            .collection('transactions')
            .doc('tx_live_verified')
            .set({
              'id': 'tx_live_verified',
              'ownerId': uid,
              'walletId': 'w_live',
              'kind': 'income',
              'direction': 'credit',
              'amountMinor': 4500000,
              'currencyCode': 'VND',
              'categoryName': 'Lương',
              'merchant': 'SEPAY LIVE',
              'occurredAt': Timestamp.fromDate(DateTime.utc(2026, 11, 20)),
              'monthKey': '2026-11',
              'sourceKind': 'bankWebhook',
              'verification': 'verified',
              'verificationStatus': 'VERIFIED',
              'referenceCode': 'FT_LIVE_9988',
              'observedBalanceMinor': 4500000,
              'ledgerApplied': true,
            });
        await db
            .collection('users')
            .doc(uid)
            .collection('life_notes')
            .doc('note_live_old')
            .set({
              'id': 'note_live_old',
              'ownerId': uid,
              'title': 'Ghi chú gốc',
            });

        final beforeHash = await _rawFirestoreSnapshotHash(db, uid);

        final preview = BackupArchivePreview(
          schemaVersion: 4,
          ownerId: uid,
          exportedAt: DateTime.utc(2026, 11, 27),
          checksumVerified: true,
          wasEncrypted: true,
          archiveSha256: 'faultmatrix01',
          collections: {
            BackupCollectionCatalog.wallets: [
              {
                'id': 'w_backup_new',
                'name': 'Ví sao lưu mới',
                'type': 'cash',
                'balanceMinor': 1500000,
              },
            ],
            BackupCollectionCatalog.transactions: [
              for (var i = 0; i < 15; i++)
                {
                  'id': 'tx_bk_$i',
                  'walletId': 'w_backup_new',
                  'kind': 'income',
                  'amountMinor': 100000,
                  'categoryName': 'Thu nhập',
                  'occurredAt':
                      '2026-11-26T08:${i.toString().padLeft(2, '0')}:00Z',
                },
            ],
            BackupCollectionCatalog.notes: [
              {'id': 'note_bk_1', 'title': 'Ghi chú từ backup'},
            ],
          },
        );

        final injector = LifeOsFaultInjector();

        // 1. beforeWrite (writeIndex == 1)
        injector.armOnce(LifeOsFaultPoint.permissionRevoked);
        final beforeWriteRepo = BackupRepositoryImpl(
          remoteDataSource: FirestoreBackupRemoteDataSource(
            firestore: db,
            transactionRepository: txRepo,
            createTransactionUseCase: CreateTransactionUseCase(txRepo),
            reverseTransactionUseCase: ReverseTransactionUseCase(txRepo),
            onBeforeWrite: (_, _, _) =>
                injector.checkpoint(LifeOsFaultPoint.permissionRevoked),
          ),
        );
        final r1 = await beforeWriteRepo.restoreOwnerData(
          targetUserId: uid,
          preview: preview,
          mode: BackupRestoreMode.replaceConfirmed,
          explicitReplaceConfirmation: true,
        );
        expect(r1.isFailure, isTrue);
        expect(await _rawFirestoreSnapshotHash(db, uid), beforeHash);

        // 2. midBatch (writeIndex == 10, mid-way through transactions!)
        injector.reset();
        injector.arm(
          LifeOsFaultPoint.timeoutAfterCommit,
          startAfterCalls: 9,
          maxTriggers: 1,
        );
        final midBatchRepo = BackupRepositoryImpl(
          remoteDataSource: FirestoreBackupRemoteDataSource(
            firestore: db,
            transactionRepository: txRepo,
            createTransactionUseCase: CreateTransactionUseCase(txRepo),
            reverseTransactionUseCase: ReverseTransactionUseCase(txRepo),
            onBeforeWrite: (_, _, _) =>
                injector.checkpoint(LifeOsFaultPoint.timeoutAfterCommit),
          ),
        );
        final r2 = await midBatchRepo.restoreOwnerData(
          targetUserId: uid,
          preview: preview,
          mode: BackupRestoreMode.replaceConfirmed,
          explicitReplaceConfirmation: true,
        );
        expect(r2.isFailure, isTrue);
        expect(await _rawFirestoreSnapshotHash(db, uid), beforeHash);

        // 3. pruneError (on deleting obsolete live note)
        injector.reset();
        injector.armOnce(LifeOsFaultPoint.permissionRevoked);
        final pruneErrorRepo = BackupRepositoryImpl(
          remoteDataSource: FirestoreBackupRemoteDataSource(
            firestore: db,
            transactionRepository: txRepo,
            createTransactionUseCase: CreateTransactionUseCase(txRepo),
            reverseTransactionUseCase: ReverseTransactionUseCase(txRepo),
            onBeforePrune: (col, _) async {
              if (col == BackupCollectionCatalog.notes) {
                await injector.checkpoint(LifeOsFaultPoint.permissionRevoked);
              }
            },
          ),
        );
        final r3 = await pruneErrorRepo.restoreOwnerData(
          targetUserId: uid,
          preview: preview,
          mode: BackupRestoreMode.replaceConfirmed,
          explicitReplaceConfirmation: true,
        );
        expect(r3.isFailure, isTrue);
        expect(await _rawFirestoreSnapshotHash(db, uid), beforeHash);

        // 4. concurrentWrite (external doc written right before concurrency check)
        final concurrentRepo = BackupRepositoryImpl(
          remoteDataSource: FirestoreBackupRemoteDataSource(
            firestore: db,
            transactionRepository: txRepo,
            createTransactionUseCase: CreateTransactionUseCase(txRepo),
            reverseTransactionUseCase: ReverseTransactionUseCase(txRepo),
            onBeforeStage: (stage) async {
              if (stage == 'before_concurrency_check') {
                await db
                    .collection('users')
                    .doc(uid)
                    .collection('life_notes')
                    .doc('note_live_old')
                    .update({'title': 'Mutated externally!'});
              }
            },
          ),
        );
        final r4 = await concurrentRepo.restoreOwnerData(
          targetUserId: uid,
          preview: preview,
          mode: BackupRestoreMode.replaceConfirmed,
          explicitReplaceConfirmation: true,
        );
        expect(r4.isFailure, isTrue);
        expect(r4.failureOrNull?.code, 'CONFLICT_FAILURE');
        expect(await _rawFirestoreSnapshotHash(db, uid), beforeHash);

        // Checkpoint must NOT be marked completed after any faulted restore
        final cp = await db
            .collection('users')
            .doc(uid)
            .collection('daily_preferences')
            .doc('backup_restore_checkpoint')
            .get();
        expect(cp.data()?['status'], 'rolled_back');

        // 5. Clean replaceConfirmed succeeds AND preserves live verified bank tx + wallet!
        final cleanRepo = BackupRepositoryImpl(
          remoteDataSource: FirestoreBackupRemoteDataSource(
            firestore: db,
            transactionRepository: txRepo,
            createTransactionUseCase: CreateTransactionUseCase(txRepo),
            reverseTransactionUseCase: ReverseTransactionUseCase(txRepo),
          ),
        );
        final okRes = await cleanRepo.restoreOwnerData(
          targetUserId: uid,
          preview: preview,
          mode: BackupRestoreMode.replaceConfirmed,
          explicitReplaceConfirmation: true,
        );
        expect(okRes.isSuccess, isTrue);
        final okReport = (okRes as Success<BackupRestoreExecutionReport>).value;
        expect(okReport.isCleanSuccess, isTrue);

        final verifiedDoc = await db
            .collection('users')
            .doc(uid)
            .collection('transactions')
            .doc('tx_live_verified')
            .get();
        expect(verifiedDoc.exists, isTrue);
        expect(verifiedDoc.data()?['verification'], 'verified');
        expect(verifiedDoc.data()?['referenceCode'], 'FT_LIVE_9988');

        final protectedWallet = await db
            .collection('users')
            .doc(uid)
            .collection('wallets')
            .doc('w_live')
            .get();
        expect(protectedWallet.exists, isTrue);
        expect(protectedWallet.data()?['isArchived'], isTrue);
      },
    );
  });

  group('X06.04: Cross-Version (v1..v4) & Cross-Platform Portability Matrix', () {
    test(
      'decodes v1, v2, v3 with isLegacyFormat: true and v4 with isLegacyFormat: false, plus sync <-> async cross-platform roundtrip',
      () async {
        const codec = BackupArchiveCodec.forTesting(kdfIterations: 100000);
        const cols = <String, List<Map<String, dynamic>>>{
          BackupCollectionCatalog.wallets: [
            {
              'id': 'w1',
              'name': 'Ví chính',
              'type': 'cash',
              'balanceMinor': 900000,
            },
          ],
          BackupCollectionCatalog.transactions: [
            {
              'id': 'tx1',
              'walletId': 'w1',
              'kind': 'expense',
              'amountMinor': 100000,
              'categoryName': 'Ăn uống',
              'occurredAt': '2026-11-27T01:00:00Z',
            },
          ],
        };

        // v1 legacy
        final v1Raw = jsonEncode({
          'exportedAt': '2026-08-01T00:00:00Z',
          'wallets': [
            {'id': 'w_v1', 'name': 'Ví v1', 'balanceMinor': 400000},
          ],
          'transactions': [
            {
              'id': 'tx_v1',
              'walletId': 'w_v1',
              'amount': 50000,
              'occurredAt': '2026-08-01T01:00:00Z',
            },
          ],
        });
        final v1Preview = await codec.previewAndValidateAsync(v1Raw);
        expect(v1Preview.schemaVersion, 1);
        expect(v1Preview.isLegacyFormat, isTrue);
        expect(v1Preview.manifest?.attachmentsIncluded, isFalse);

        // v2 legacy
        final v2Raw = LifeOsBackupRestoreEngine.createBackupArchive(
          ownerId: 'u_v2',
          passphrase: 'PassV2#Port',
          collections: cols,
        );
        final v2Preview = await codec.previewAndValidateAsync(
          v2Raw,
          passphrase: 'PassV2#Port',
        );
        expect(v2Preview.schemaVersion, 2);
        expect(v2Preview.isLegacyFormat, isTrue);
        expect(v2Preview.wasEncrypted, isTrue);

        // v3 legacy
        final v3Raw = _buildLegacyV3Archive(
          ownerId: 'u_v3',
          passphrase: 'PassV3#Port',
          iterations: 120000,
        );
        final v3Preview = await codec.previewAndValidateAsync(
          v3Raw,
          passphrase: 'PassV3#Port',
        );
        expect(v3Preview.schemaVersion, 3);
        expect(v3Preview.isLegacyFormat, isTrue);
        expect(v3Preview.wasEncrypted, isTrue);

        // v4 cross-platform interoperability:
        // A) Async Isolate (`package:cryptography`, Android/iOS path) -> Sync (`Aes256Gcm.decrypt`, Web/fallback path)
        final v4FromAsync = await codec.createArchiveAsync(
          ownerId: 'u_xplat',
          passphrase: 'CrossPlat#2026',
          collections: cols,
        );
        final v4Env = jsonDecode(v4FromAsync) as Map<String, dynamic>;
        expect(v4Env['format'], BackupArchiveCodec.magicEnvelopeV4);
        expect(v4Env['cipher'], 'AES-256-GCM');

        final syncDecoded = codec.previewAndValidateSync(
          v4FromAsync,
          passphrase: 'CrossPlat#2026',
        );
        expect(syncDecoded.schemaVersion, 4);
        expect(syncDecoded.isLegacyFormat, isFalse);
        expect(syncDecoded.wasEncrypted, isTrue);
        expect(syncDecoded.walletCount, 1);
        expect(syncDecoded.transactionCount, 1);

        // B) Sync (`Aes256Gcm.encrypt`) -> Async Isolate (`package:cryptography`)
        final v4FromSync = codec.createArchiveSync(
          ownerId: 'u_xplat',
          passphrase: 'CrossPlat#2026',
          collections: cols,
        );
        final asyncDecoded = await codec.previewAndValidateAsync(
          v4FromSync,
          passphrase: 'CrossPlat#2026',
        );
        expect(asyncDecoded.schemaVersion, 4);
        expect(asyncDecoded.isLegacyFormat, isFalse);
        expect(asyncDecoded.wasEncrypted, isTrue);
        expect(asyncDecoded.manifest?.checksum, syncDecoded.manifest?.checksum);

        // Wrong passphrase fails closed WITHOUT leaking passphrase!
        try {
          await codec.previewAndValidateAsync(
            v4FromAsync,
            passphrase: 'SuperWrongSecretPassphrase999',
          );
          fail('Expected FormatException for wrong passphrase');
        } on FormatException catch (e) {
          final safe = ErrorMapper.redactMessage(
            e.message,
            fallback: 'Sai mật khẩu giải mã.',
          );
          expect(safe, isNot(contains('SuperWrongSecretPassphrase999')));
          expect(safe, isNot(contains('CrossPlat#2026')));
        }
      },
    );
  });
}
