import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/error/app_exception.dart';
import '../../../../core/error/failure.dart';
import '../../../../core/services/file_storage_service.dart';
import '../../../../core/services/native_secure_vault_bridge.dart';
import '../../domain/entities/document_vault_entity.dart';
import '../../domain/repositories/document_vault_repository.dart';

class DocumentVaultRepositoryImpl implements DocumentVaultRepository {
  final FirebaseFirestore _firestore;
  final FileStorageService _fileStorage;
  final String? _customVaultRootPath;
  static const Uuid _uuid = Uuid();

  const DocumentVaultRepositoryImpl(
    this._firestore, {
    FileStorageService? fileStorage,
    String? customVaultRootPath,
  }) : _fileStorage = fileStorage ?? const SparkSafeFileStorageService(),
       _customVaultRootPath = customVaultRootPath;

  SparkSafeFileStorageService get _pendingVaultHelper {
    final storage = _fileStorage;
    if (storage is SparkSafeFileStorageService) {
      return storage;
    }
    return SparkSafeFileStorageService(
      customVaultRootPath: _customVaultRootPath,
    );
  }

  DocumentReference<Map<String, dynamic>> _docRef({
    required String userId,
    required DocumentVaultEntity document,
  }) {
    if (document.isFamilyShared &&
        document.familyId != null &&
        document.familyId!.isNotEmpty) {
      return _firestore
          .collection('families')
          .doc(document.familyId)
          .collection('documents')
          .doc(document.id);
    }
    return _firestore
        .collection('users')
        .doc(userId)
        .collection('documents')
        .doc(document.id);
  }

  DocumentVaultEntity _fromDoc(
    DocumentSnapshot<Map<String, dynamic>> doc, {
    required bool shared,
  }) {
    final d = doc.data() ?? const <String, dynamic>{};
    DateTime parseDt(dynamic raw, DateTime fallback) {
      if (raw is Timestamp) return raw.toDate();
      if (raw is String) return DateTime.tryParse(raw) ?? fallback;
      return fallback;
    }

    DateTime? parseNullableDt(dynamic raw) {
      if (raw == null) return null;
      if (raw is Timestamp) return raw.toDate();
      if (raw is String && raw.isNotEmpty) return DateTime.tryParse(raw);
      return null;
    }

    final rawLifecycle = d['storageLifecycle'] as String?;
    final rawAttachmentId = d['attachmentId'] as String?;
    final attachmentId =
        SparkSafeFileStorageService.isValidAttachmentId(rawAttachmentId)
        ? rawAttachmentId
        : null;
    final localPath =
        (d['localAttachmentPath'] ??
                d['localEncryptedPath'] ??
                d['encryptedPath'])
            as String?;
    final localKey = d['localAttachmentStorageKey'] as String?;
    final hasLocalAttachment =
        attachmentId != null ||
        (localPath != null && localPath.isNotEmpty) ||
        (localKey != null && localKey.isNotEmpty);

    final lifecycle = switch (rawLifecycle) {
      'localDeviceOnlyBinary' => DocumentStorageLifecycle.localDeviceOnlyBinary,
      'cloudEncryptedBackup' => DocumentStorageLifecycle.cloudEncryptedBackup,
      _ =>
        hasLocalAttachment
            ? DocumentStorageLifecycle.localDeviceOnlyBinary
            : DocumentStorageLifecycle.metadataCloudSynced,
    };

    final rawScope = d['storageScope'] as String?;
    final scope = switch (rawScope) {
      'localEncryptedVault' => DocumentStorageScope.localEncryptedVault,
      'cloudMetadataOnly' => DocumentStorageScope.cloudMetadataOnly,
      _ =>
        (hasLocalAttachment ||
                lifecycle == DocumentStorageLifecycle.localDeviceOnlyBinary)
            ? DocumentStorageScope.localEncryptedVault
            : DocumentStorageScope.cloudMetadataOnly,
    };

    return DocumentVaultEntity(
      id: doc.id,
      ownerId: (d['ownerId'] ?? d['uploadedBy'] ?? '') as String,
      familyId: d['familyId'] as String?,
      isFamilyShared: shared || (d['isFamilyShared'] == true),
      folder: DocumentFolderCategoryX.fromKey(d['folder'] as String?),
      title: (d['title'] ?? 'Tài liệu') as String,
      referenceCode: (d['referenceCode'] ?? '') as String,
      note: (d['note'] ?? '') as String,
      uploadedByName: (d['uploadedByName'] ?? 'Thành viên') as String,
      expiryDate: parseNullableDt(d['expiryDate']),
      createdAt: parseDt(d['createdAt'], DateTime.now()),
      storageLifecycle: lifecycle,
      storageScope: scope,
      attachmentId: attachmentId,
      localAttachmentPath: localPath,
      localAttachmentStorageKey: localKey,
      attachmentSha256: d['attachmentSha256'] as String?,
      encryptedSizeBytes: (d['encryptedSizeBytes'] as num?)?.toInt(),
    );
  }

  Future<bool> _hasLocalAttachmentOnThisDevice({
    required String userId,
    required DocumentVaultEntity document,
  }) async {
    if (!document.hasAttachmentReference) return false;
    if (document.ownerId.isNotEmpty && document.ownerId != userId) {
      return false;
    }
    final validAttachmentId =
        SparkSafeFileStorageService.isValidAttachmentId(document.attachmentId)
        ? document.attachmentId
        : null;
    final legacyKey =
        document.localAttachmentStorageKey ??
        _extractSafeFileName(document.localAttachmentPath);
    if (validAttachmentId == null && (legacyKey == null || legacyKey.isEmpty)) {
      return false;
    }
    final storage = _fileStorage;
    if (storage is SparkSafeFileStorageService) {
      return storage.hasLocalAttachment(
        userId: userId,
        attachmentId: validAttachmentId,
        storageKey: legacyKey,
      );
    }
    try {
      final res = await storage.readLocalAttachmentBytes(
        userId: userId,
        attachmentId: validAttachmentId,
        storageKey: legacyKey,
        expectedPlaintextSha256: document.attachmentSha256,
      );
      return res is Success<Uint8List?> && res.value != null;
    } catch (_) {
      return false;
    }
  }

  Future<List<DocumentVaultEntity>> _enrichLocalAvailability({
    required String userId,
    required List<DocumentVaultEntity> docs,
  }) async {
    final out = <DocumentVaultEntity>[];
    for (final doc in docs) {
      if (!doc.hasAttachmentReference) {
        out.add(doc);
        continue;
      }
      final available = await _hasLocalAttachmentOnThisDevice(
        userId: userId,
        document: doc,
      );
      out.add(doc.copyWith(localFileAvailable: available));
    }
    return out;
  }

  @override
  Stream<List<DocumentVaultEntity>> watchDocuments({
    required String userId,
    String? familyId,
  }) {
    return Stream<List<DocumentVaultEntity>>.multi((controller) {
      var personalDocs = <DocumentVaultEntity>[];
      var familyDocs = <DocumentVaultEntity>[];
      var emitEpoch = 0;

      Future<void> emitMerged() async {
        final myEpoch = ++emitEpoch;
        if (controller.isClosed) return;
        final merged = <String, DocumentVaultEntity>{
          for (final doc in personalDocs) doc.id: doc,
          for (final doc in familyDocs) doc.id: doc,
        }.values.toList()..sort((a, b) => b.createdAt.compareTo(a.createdAt));

        final needsProbe = merged.any((d) => d.hasAttachmentReference);
        final resolved = needsProbe
            ? await _enrichLocalAvailability(userId: userId, docs: merged)
            : merged;
        if (controller.isClosed || myEpoch != emitEpoch) return;
        controller.add(resolved);
      }

      final subPersonal = _firestore
          .collection('users')
          .doc(userId)
          .collection('documents')
          .snapshots()
          .listen((snap) {
            personalDocs = snap.docs
                .map((d) => _fromDoc(d, shared: false))
                .toList();
            unawaited(emitMerged());
          }, onError: (_) => unawaited(emitMerged()));

      StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? subFamily;
      if (familyId != null && familyId.isNotEmpty) {
        subFamily = _firestore
            .collection('families')
            .doc(familyId)
            .collection('documents')
            .snapshots()
            .listen((snap) {
              familyDocs = snap.docs
                  .map((d) => _fromDoc(d, shared: true))
                  .toList();
              unawaited(emitMerged());
            }, onError: (_) => unawaited(emitMerged()));
      }

      controller.onCancel = () async {
        await subPersonal.cancel();
        await subFamily?.cancel();
      };
    });
  }

  @override
  Future<Result<DocumentVaultEntity>> createDocument(
    CreateDocumentVaultParams params,
  ) async {
    final title = params.title.trim();
    if (title.isEmpty) {
      return const Err(
        ValidationFailure(message: 'Vui lòng nhập tên tài liệu hoặc hồ sơ.'),
      );
    }

    try {
      final id = 'doc_${_uuid.v4().substring(0, 8)}';
      final now = DateTime.now();
      final isShared =
          params.shareWithFamily &&
          params.familyId != null &&
          params.familyId!.isNotEmpty;

      final entity = DocumentVaultEntity(
        id: id,
        ownerId: params.userId,
        familyId: isShared ? params.familyId : null,
        isFamilyShared: isShared,
        folder: params.folder,
        title: title,
        referenceCode: params.referenceCode.trim(),
        note: params.note.trim(),
        uploadedByName: params.userName,
        expiryDate: params.expiryDate,
        createdAt: now,
      );

      final payload = <String, dynamic>{
        'id': id,
        'ownerId': params.userId,
        'uploadedBy': params.userId,
        'uploadedByName': params.userName,
        'familyId': isShared ? params.familyId : null,
        'isFamilyShared': isShared,
        'folder': params.folder.key,
        'title': entity.title,
        'referenceCode': entity.referenceCode,
        'note': entity.note,
        'expiryDate': params.expiryDate?.toIso8601String(),
        'storageLifecycle': entity.storageLifecycle.name,
        'storageScope': entity.storageScope.name,
        'binaryBackedUpToCloud':
            entity.storageLifecycle ==
            DocumentStorageLifecycle.cloudEncryptedBackup,
        'createdAt': now.toIso8601String(),
      };

      await _docRef(userId: params.userId, document: entity).set(payload);
      return Success(entity);
    } catch (_) {
      return const Err(
        UnexpectedFailure(
          message:
              'Không thể lưu tài liệu lúc này. Vui lòng kiểm tra kết nối và thử lại.',
        ),
      );
    }
  }

  /// Encrypts and attaches a local binary file to [document] using [_fileStorage]
  /// (`AES-256-GCM` / `"LOSV"` AEAD + SHA-256).
  /// H6: Syncs ONLY an opaque `attachmentId` (`^[A-Za-z0-9_-]{8,96}$`) + checksum
  /// to Firestore — NEVER writes raw local filesystem paths (`localAttachmentPath`,
  /// `localEncryptedPath`, `encryptedPath`) to Firestore!
  Future<Result<DocumentVaultEntity>> attachEncryptedLocalFile({
    required String userId,
    required DocumentVaultEntity document,
    required String fileName,
    required String mimeType,
    required Uint8List bytes,
  }) async {
    if (document.ownerId.isNotEmpty && document.ownerId != userId) {
      return const Err(
        PermissionDeniedFailure(
          message: 'Chỉ chủ sở hữu tài liệu mới có thể đính kèm tệp cục bộ.',
        ),
      );
    }

    final uploadRes = await _fileStorage.uploadUserAttachment(
      userId: userId,
      folder: document.folder.key,
      fileName: fileName,
      mimeType: mimeType,
      bytes: bytes,
    );
    if (uploadRes is Err<StoredFileReference>) {
      return Err(uploadRes.failure);
    }
    final stored = (uploadRes as Success<StoredFileReference>).value;
    final opaqueAttachmentId = stored.attachmentId;
    if (!SparkSafeFileStorageService.isValidAttachmentId(opaqueAttachmentId)) {
      await _fileStorage.deleteAttachmentForUser(
        userId: userId,
        legacyLocalPath: stored.localFilePath,
        legacyStorageKey: stored.storageKey,
      );
      return const Err(
        ValidationFailure(
          code: 'INVALID_ATTACHMENT_ID',
          message: 'Mã tệp đính kèm không hợp lệ.',
        ),
      );
    }

    try {
      final updated = DocumentVaultEntity(
        id: document.id,
        ownerId: document.ownerId,
        familyId: document.familyId,
        isFamilyShared: document.isFamilyShared,
        folder: document.folder,
        title: document.title,
        referenceCode: document.referenceCode,
        note: document.note,
        uploadedByName: document.uploadedByName,
        expiryDate: document.expiryDate,
        createdAt: document.createdAt,
        storageLifecycle: DocumentStorageLifecycle.localDeviceOnlyBinary,
        storageScope: DocumentStorageScope.localEncryptedVault,
        attachmentId: opaqueAttachmentId,
        localAttachmentPath: stored.localFilePath,
        localAttachmentStorageKey: stored.storageKey,
        attachmentSha256: stored.plaintextSha256,
        encryptedSizeBytes: stored.encryptedSizeBytes,
        localFileAvailable: true,
      );

      await _docRef(
        userId: userId,
        document: document,
      ).update(<String, dynamic>{
        'storageLifecycle': updated.storageLifecycle.name,
        'storageScope': updated.storageScope.name,
        'attachmentId': opaqueAttachmentId,
        'attachmentSha256': updated.attachmentSha256,
        if (updated.encryptedSizeBytes != null)
          'encryptedSizeBytes': updated.encryptedSizeBytes,
        'localAttachmentPath': FieldValue.delete(),
        'localEncryptedPath': FieldValue.delete(),
        'encryptedPath': FieldValue.delete(),
        'localAttachmentStorageKey': FieldValue.delete(),
        'updatedAt': DateTime.now().toIso8601String(),
      });

      return Success(updated);
    } catch (_) {
      var rollbackDeleted = false;
      try {
        rollbackDeleted = await _fileStorage.deleteAttachmentForUser(
          userId: userId,
          attachmentId: opaqueAttachmentId,
          legacyLocalPath: stored.localFilePath,
          legacyStorageKey: stored.storageKey,
        );
      } catch (_) {
        rollbackDeleted = false;
      }
      if (!rollbackDeleted) {
        await _pendingVaultHelper.recordPendingCleanup(
          userId: userId,
          attachmentId: opaqueAttachmentId,
          legacyLocalPath: stored.localFilePath,
          legacyStorageKey: stored.storageKey,
        );
      }
      return const Err(
        UnexpectedFailure(
          message:
              'Không thể đính kèm tệp vào tài liệu lúc này. Vui lòng kiểm tra kết nối và thử lại.',
        ),
      );
    }
  }

  /// Reads and decrypts the local attachment for [document], verifying both AEAD
  /// tag and [DocumentVaultEntity.attachmentSha256] (fail-closed).
  Future<Result<Uint8List?>> readEncryptedLocalFile({
    required String userId,
    required DocumentVaultEntity document,
  }) async {
    if (document.ownerId.isNotEmpty && document.ownerId != userId) {
      return const Success(null);
    }
    final validAttachmentId =
        SparkSafeFileStorageService.isValidAttachmentId(document.attachmentId)
        ? document.attachmentId
        : null;
    final legacyKey =
        document.localAttachmentStorageKey ??
        _extractSafeFileName(document.localAttachmentPath);
    if (validAttachmentId == null && (legacyKey == null || legacyKey.isEmpty)) {
      return const Success(null);
    }
    return _fileStorage.readLocalAttachmentBytes(
      userId: userId,
      attachmentId: validAttachmentId,
      storageKey: legacyKey,
      expectedPlaintextSha256: document.attachmentSha256,
    );
  }

  /// Truthful local preview loader (`M09.04`):
  /// Explicitly distinguishes missing-on-current-device (`'Chỉ lưu trên thiết bị gốc'`),
  /// cross-user shared metadata, invalidated Keystore key, and integrity corruption.
  @override
  Future<Result<DocumentAttachmentPreviewResult>> loadAttachmentPreview({
    required String userId,
    required DocumentVaultEntity document,
  }) async {
    if (!document.hasAttachmentReference) {
      return const Success(
        DocumentAttachmentPreviewResult(
          status: DocumentAttachmentPreviewStatus.noAttachment,
          messageVi: 'Hồ sơ này chỉ lưu thông tin văn bản trên đám mây.',
        ),
      );
    }
    if (document.ownerId.isNotEmpty && document.ownerId != userId) {
      return Success(
        DocumentAttachmentPreviewResult(
          status: DocumentAttachmentPreviewStatus.unauthorizedOwner,
          messageVi:
              'Chỉ lưu trên thiết bị gốc của ${document.uploadedByName}. Thiết bị này không giữ khóa giải mã của thành viên khác.',
        ),
      );
    }
    try {
      final readRes = await readEncryptedLocalFile(
        userId: userId,
        document: document,
      );
      if (readRes is Err<Uint8List?>) {
        return Err(readRes.failure);
      }
      final bytes = (readRes as Success<Uint8List?>).value;
      if (bytes == null) {
        return const Success(
          DocumentAttachmentPreviewResult(
            status: DocumentAttachmentPreviewStatus.missingOnCurrentDevice,
            messageVi:
                'Chỉ lưu trên thiết bị gốc — tệp mã hóa không tồn tại trên thiết bị hiện tại.',
          ),
        );
      }
      return Success(
        DocumentAttachmentPreviewResult(
          status: DocumentAttachmentPreviewStatus.available,
          bytes: bytes,
          sha256: document.attachmentSha256,
          messageVi: 'Đã xác thực chữ ký AEAD và SHA-256 trên thiết bị.',
        ),
      );
    } on VaultSecurityException catch (e) {
      if (e.isKeyInvalidated) {
        return Success(
          DocumentAttachmentPreviewResult(
            status: DocumentAttachmentPreviewStatus.vaultKeyInvalidated,
            recoveryRequired: true,
            messageVi:
                'Khóa phần cứng Keystore đã bị vô hiệu hóa (${e.code}). Cần khôi phục hoặc đính kèm lại tệp từ bản gốc.',
          ),
        );
      }
      return Success(
        DocumentAttachmentPreviewResult(
          status: DocumentAttachmentPreviewStatus.corrupted,
          messageVi: 'Tệp mã hóa bị hỏng hoặc sai chữ ký toàn vẹn (${e.code}).',
        ),
      );
    } catch (_) {
      return const Err(
        UnexpectedFailure(
          message:
              'Không thể kiểm tra tệp đính kèm cục bộ lúc này. Vui lòng thử lại sau.',
        ),
      );
    }
  }

  static String? _extractSafeFileName(String? path) {
    if (path == null || path.isEmpty) return null;
    final parts = path.split(RegExp(r'[\\/]'));
    if (parts.isEmpty) return null;
    final candidate = parts.last;
    return SparkSafeFileStorageService.isSingleSafeFileName(candidate)
        ? candidate
        : null;
  }

  @override
  Future<Result<DocumentVaultEntity>> updateDocument(
    UpdateDocumentVaultParams params,
  ) async {
    final title = params.title.trim();
    if (title.isEmpty) {
      return const Err(
        ValidationFailure(message: 'Vui lòng nhập tên tài liệu hoặc hồ sơ.'),
      );
    }
    try {
      final doc = params.existing;
      final updated = doc.copyWith(
        folder: params.folder,
        title: title,
        referenceCode: params.referenceCode.trim(),
        note: params.note.trim(),
        expiryDate: params.expiryDate,
      );

      final updates = <String, dynamic>{
        'folder': params.folder.key,
        'title': updated.title,
        'referenceCode': updated.referenceCode,
        'note': updated.note,
        'expiryDate': params.expiryDate?.toIso8601String(),
        'updatedAt': DateTime.now().toIso8601String(),
      };

      await _docRef(userId: params.userId, document: doc).update(updates);
      return Success(updated);
    } catch (_) {
      return const Err(
        UnexpectedFailure(
          message:
              'Không thể cập nhật tài liệu lúc này. Vui lòng kiểm tra kết nối và thử lại.',
        ),
      );
    }
  }

  @override
  Future<Result<void>> deleteDocument({
    required String userId,
    required DocumentVaultEntity document,
  }) async {
    try {
      // H6: Execute Firestore document deletion FIRST!
      // If Firestore throws permission-denied or any error, abort immediately
      // and NEVER delete any local file.
      await _docRef(userId: userId, document: document).delete();
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied' || e.code == 'unauthenticated') {
        return const Err(PermissionDeniedFailure());
      }
      return const Err(
        UnexpectedFailure(
          message:
              'Không thể xóa tài liệu lúc này. Vui lòng kiểm tra kết nối và thử lại.',
        ),
      );
    } catch (_) {
      return const Err(
        UnexpectedFailure(
          message:
              'Không thể xóa tài liệu lúc này. Vui lòng kiểm tra kết nối và thử lại.',
        ),
      );
    }

    // ONLY AFTER Firestore confirms deletion succeeded, delete local attachment
    // strictly inside the current owner's own local vault directory.
    final isOwnedByCurrentUser =
        document.ownerId.isEmpty || document.ownerId == userId;
    final hasAttachmentRef =
        (document.attachmentId != null && document.attachmentId!.isNotEmpty) ||
        (document.localEncryptedPath != null &&
            document.localEncryptedPath!.isNotEmpty) ||
        (document.localAttachmentStorageKey != null &&
            document.localAttachmentStorageKey!.isNotEmpty);
    if (isOwnedByCurrentUser && hasAttachmentRef) {
      var localDeleted = false;
      try {
        localDeleted = await _fileStorage.deleteAttachmentForUser(
          userId: userId,
          attachmentId: document.attachmentId,
          legacyLocalPath: document.localEncryptedPath,
          legacyStorageKey: document.localAttachmentStorageKey,
        );
      } catch (_) {
        localDeleted = false;
      }
      if (!localDeleted) {
        await _pendingVaultHelper.recordPendingCleanup(
          userId: userId,
          attachmentId: document.attachmentId,
          legacyLocalPath: document.localEncryptedPath,
          legacyStorageKey: document.localAttachmentStorageKey,
        );
        return Err(
          DocumentCleanupFailureCodes.createPendingLocalCleanupFailure(),
        );
      }
    }
    return const Success(null);
  }

  /// Returns durable pending local cleanup entries recorded for [userId].
  Future<List<PendingVaultCleanupRecord>> loadPendingLocalCleanups(
    String userId,
  ) => _pendingVaultHelper.loadPendingCleanups(userId);

  /// True when [userId] has local attachment erasures queued in `pending_cleanups.json`.
  @override
  Future<bool> hasPendingLocalCleanups(String userId) async {
    final pending = await loadPendingLocalCleanups(userId);
    return pending.isNotEmpty;
  }

  /// Retries all durable pending local cleanups for [userId], returning the
  /// remaining pending count (`0` when all local attachments are cleanly erased).
  @override
  Future<int> retryPendingLocalCleanups(String userId) {
    return _pendingVaultHelper.retryPendingCleanups(
      userId,
      deleteDelegate: _fileStorage.deleteAttachmentForUser,
    );
  }

  /// Reconciles local vault files & sidecar metadata for [userId] (`M09.03`).
  Future<VaultReconciliationReport> reconcileLocalVault(String userId) =>
      _pendingVaultHelper.reconcileOrphanVaultFiles(userId);
}
