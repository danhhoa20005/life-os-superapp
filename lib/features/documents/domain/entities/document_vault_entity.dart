import 'package:equatable/equatable.dart';

/// Four canonical document folders matching the LifeOS "Tài liệu gia đình / Tài liệu chung" screen.
enum DocumentFolderCategory {
  billsAndContracts,
  vehiclePapers,
  insuranceAndHealth,
  importantDocs,
}

extension DocumentFolderCategoryX on DocumentFolderCategory {
  String get key => switch (this) {
    DocumentFolderCategory.billsAndContracts => 'bills_contracts',
    DocumentFolderCategory.vehiclePapers => 'vehicle_papers',
    DocumentFolderCategory.insuranceAndHealth => 'insurance_health',
    DocumentFolderCategory.importantDocs => 'important_docs',
  };

  String get displayTitle => switch (this) {
    DocumentFolderCategory.billsAndContracts => 'Hóa đơn & Hợp đồng',
    DocumentFolderCategory.vehiclePapers => 'Giấy tờ xe',
    DocumentFolderCategory.insuranceAndHealth => 'Bảo hiểm & Sức khỏe',
    DocumentFolderCategory.importantDocs => 'Tài liệu quan trọng',
  };

  String get subtitleHint => switch (this) {
    DocumentFolderCategory.billsAndContracts =>
      'Hợp đồng thuê nhà, điện nước, hóa đơn bảo hành',
    DocumentFolderCategory.vehiclePapers =>
      'Đăng ký xe, đăng kiểm, giấy phép lái xe',
    DocumentFolderCategory.insuranceAndHealth =>
      'Bảo hiểm TNDS, BHYT, sổ khám sức khỏe',
    DocumentFolderCategory.importantDocs =>
      'Căn cước, hộ chiếu, giấy khai sinh, học bạ',
  };

  static DocumentFolderCategory fromKey(String? raw) {
    return switch (raw) {
      'vehicle_papers' => DocumentFolderCategory.vehiclePapers,
      'insurance_health' => DocumentFolderCategory.insuranceAndHealth,
      'important_docs' => DocumentFolderCategory.importantDocs,
      _ => DocumentFolderCategory.billsAndContracts,
    };
  }
}

enum DocumentStorageScope {
  /// Encrypted binary stored in device hardware-backed vault + metadata only in cloud.
  localEncryptedVault,

  /// Only metadata stored in cloud (no local binary file).
  cloudMetadataOnly,
}

enum DocumentStorageLifecycle {
  /// Metadata synced to Firestore; no binary file attached.
  metadataCloudSynced,

  /// Metadata synced to Firestore; encrypted binary stored ONLY on the originating device (`F19` / `DOC-01`).
  localDeviceOnlyBinary,

  /// Encrypted binary backed up & restorable across devices.
  cloudEncryptedBackup,
}

class DocumentVaultEntity extends Equatable {
  final String id;
  final String ownerId;
  final String? familyId;
  final bool isFamilyShared;
  final DocumentFolderCategory folder;
  final String title;
  final String referenceCode;
  final String note;
  final String uploadedByName;
  final DateTime? expiryDate;
  final DateTime createdAt;
  final DocumentStorageLifecycle storageLifecycle;
  final DocumentStorageScope storageScope;
  final String? attachmentId;
  final String? localAttachmentPath;
  final String? localAttachmentStorageKey;
  final String? attachmentSha256;
  final int? encryptedSizeBytes;

  /// Truthful on-device availability flag (`M09.04`):
  /// `true` ONLY when the encrypted `.enc` file has been verified to exist
  /// inside the current user's local vault directory on this device.
  final bool localFileAvailable;

  String? get localEncryptedPath => localAttachmentPath;

  const DocumentVaultEntity({
    required this.id,
    required this.ownerId,
    this.familyId,
    required this.isFamilyShared,
    required this.folder,
    required this.title,
    required this.referenceCode,
    required this.note,
    required this.uploadedByName,
    this.expiryDate,
    required this.createdAt,
    this.storageLifecycle = DocumentStorageLifecycle.metadataCloudSynced,
    DocumentStorageScope? storageScope,
    this.attachmentId,
    this.localAttachmentPath,
    this.localAttachmentStorageKey,
    this.attachmentSha256,
    this.encryptedSizeBytes,
    this.localFileAvailable = false,
  }) : storageScope =
           storageScope ??
           ((attachmentId != null && attachmentId != '') ||
                   (localAttachmentPath != null && localAttachmentPath != '') ||
                   storageLifecycle ==
                       DocumentStorageLifecycle.localDeviceOnlyBinary
               ? DocumentStorageScope.localEncryptedVault
               : DocumentStorageScope.cloudMetadataOnly);

  /// True when cloud metadata references a local/binary attachment.
  bool get hasAttachmentReference =>
      (attachmentId != null && attachmentId!.isNotEmpty) ||
      (localAttachmentPath != null && localAttachmentPath!.isNotEmpty) ||
      (localAttachmentStorageKey != null &&
          localAttachmentStorageKey!.isNotEmpty) ||
      storageScope == DocumentStorageScope.localEncryptedVault ||
      storageLifecycle == DocumentStorageLifecycle.localDeviceOnlyBinary;

  /// True when cloud metadata references a binary attachment that is NOT
  /// available locally on the current device (`M09.04` / `M09.06`).
  bool get isLocalAttachmentMissingOnCurrentDevice =>
      hasAttachmentReference && !localFileAvailable;

  /// Honest multi-device backup status label (`F19` / `DOC-01`).
  String get syncStatusLabelVi => switch (storageLifecycle) {
    DocumentStorageLifecycle.metadataCloudSynced =>
      'Thông tin đã đồng bộ đám mây',
    DocumentStorageLifecycle.localDeviceOnlyBinary =>
      'Tệp đính kèm chỉ lưu trên thiết bị gốc (chưa sao lưu đám mây)',
    DocumentStorageLifecycle.cloudEncryptedBackup =>
      'Đã sao lưu mã hóa đa thiết bị',
  };

  /// Truthful on-device attachment availability label (`M09.04`).
  String get localAvailabilityLabelVi {
    if (!hasAttachmentReference) {
      return 'Chỉ lưu thông tin văn bản trên đám mây';
    }
    if (localFileAvailable) {
      return 'Có sẵn tệp mã hóa trên thiết bị này';
    }
    return 'Chỉ lưu trên thiết bị gốc — tệp không có trên thiết bị này';
  }

  DocumentVaultEntity copyWith({
    String? id,
    String? ownerId,
    String? familyId,
    bool? isFamilyShared,
    DocumentFolderCategory? folder,
    String? title,
    String? referenceCode,
    String? note,
    String? uploadedByName,
    DateTime? expiryDate,
    DateTime? createdAt,
    DocumentStorageLifecycle? storageLifecycle,
    DocumentStorageScope? storageScope,
    String? attachmentId,
    String? localAttachmentPath,
    String? localAttachmentStorageKey,
    String? attachmentSha256,
    int? encryptedSizeBytes,
    bool? localFileAvailable,
  }) {
    return DocumentVaultEntity(
      id: id ?? this.id,
      ownerId: ownerId ?? this.ownerId,
      familyId: familyId ?? this.familyId,
      isFamilyShared: isFamilyShared ?? this.isFamilyShared,
      folder: folder ?? this.folder,
      title: title ?? this.title,
      referenceCode: referenceCode ?? this.referenceCode,
      note: note ?? this.note,
      uploadedByName: uploadedByName ?? this.uploadedByName,
      expiryDate: expiryDate ?? this.expiryDate,
      createdAt: createdAt ?? this.createdAt,
      storageLifecycle: storageLifecycle ?? this.storageLifecycle,
      storageScope: storageScope ?? this.storageScope,
      attachmentId: attachmentId ?? this.attachmentId,
      localAttachmentPath: localAttachmentPath ?? this.localAttachmentPath,
      localAttachmentStorageKey:
          localAttachmentStorageKey ?? this.localAttachmentStorageKey,
      attachmentSha256: attachmentSha256 ?? this.attachmentSha256,
      encryptedSizeBytes: encryptedSizeBytes ?? this.encryptedSizeBytes,
      localFileAvailable: localFileAvailable ?? this.localFileAvailable,
    );
  }

  bool get isRestorableOnNewDevice =>
      storageLifecycle != DocumentStorageLifecycle.localDeviceOnlyBinary;

  bool isExpiringSoon(DateTime now) {
    if (expiryDate == null) return false;
    final days = expiryDate!.difference(now).inDays;
    return days >= 0 && days <= 45;
  }

  bool isExpired(DateTime now) {
    if (expiryDate == null) return false;
    return expiryDate!.isBefore(now);
  }

  @override
  List<Object?> get props => [
    id,
    ownerId,
    familyId,
    isFamilyShared,
    folder,
    title,
    referenceCode,
    note,
    uploadedByName,
    expiryDate,
    createdAt,
    storageLifecycle,
    storageScope,
    attachmentId,
    localAttachmentPath,
    localAttachmentStorageKey,
    attachmentSha256,
    encryptedSizeBytes,
    localFileAvailable,
  ];
}
