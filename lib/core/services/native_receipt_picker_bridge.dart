import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class PickedReceiptImage {
  final String filePath;
  final String fileName;
  final int sizeBytes;

  const PickedReceiptImage({
    required this.filePath,
    required this.fileName,
    required this.sizeBytes,
  });
}

abstract interface class ReceiptPickerDriver {
  bool get isSupportedPlatform;
  Future<PickedReceiptImage?> pickFromGallery();
  Future<PickedReceiptImage?> captureFromCamera();
}

class MethodChannelReceiptPickerDriver implements ReceiptPickerDriver {
  static const MethodChannel _channel = MethodChannel(
    'vn.lifeos.app/receipt_picker',
  );

  const MethodChannelReceiptPickerDriver();

  @override
  bool get isSupportedPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool get _hasServicesBinding {
    try {
      ServicesBinding.instance;
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<PickedReceiptImage?> pickFromGallery() async {
    if (!isSupportedPlatform || !_hasServicesBinding) return null;
    try {
      final raw = await _channel.invokeMethod<dynamic>('pickFromGallery');
      return _parseResult(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<PickedReceiptImage?> captureFromCamera() async {
    if (!isSupportedPlatform || !_hasServicesBinding) return null;
    try {
      final raw = await _channel.invokeMethod<dynamic>('captureFromCamera');
      return _parseResult(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } catch (_) {
      return null;
    }
  }

  PickedReceiptImage? _parseResult(dynamic raw) {
    if (raw is! Map) return null;
    final path = (raw['filePath'] as String?)?.trim() ?? '';
    if (path.isEmpty ||
        path.contains('\u0000') ||
        path.split(RegExp(r'[/\\]')).any((seg) => seg == '..')) {
      return null;
    }
    final rawName = (raw['fileName'] as String?)?.trim() ?? '';
    final safeName =
        rawName.isEmpty ||
            rawName.contains('\u0000') ||
            rawName.contains('/') ||
            rawName.contains('\\') ||
            rawName.contains('..')
        ? 'receipt.jpg'
        : rawName;
    final rawSize = (raw['sizeBytes'] as num?)?.toInt() ?? 0;
    return PickedReceiptImage(
      filePath: path,
      fileName: safeName,
      sizeBytes: rawSize < 0 ? 0 : rawSize,
    );
  }
}

/// Native Android bridge for selecting a receipt photo from Gallery or Camera
/// (`vn.lifeos.app/receipt_picker`) without requiring broad storage permissions.
class NativeReceiptPickerBridge {
  static ReceiptPickerDriver _driver = const MethodChannelReceiptPickerDriver();
  static Future<PickedReceiptImage?>? _inFlightPick;
  static int _sessionGeneration = 1;

  const NativeReceiptPickerBridge();

  @visibleForTesting
  static void setDriverOverride(ReceiptPickerDriver? overrideDriver) {
    _driver = overrideDriver ?? const MethodChannelReceiptPickerDriver();
    _inFlightPick = null;
    _sessionGeneration += 1;
  }

  static void invalidateSession() {
    _sessionGeneration += 1;
    _inFlightPick = null;
  }

  bool get isSupportedPlatform => _driver.isSupportedPlatform;

  Future<PickedReceiptImage?> pickFromGallery() =>
      _guardedInvoke(_driver.pickFromGallery);

  Future<PickedReceiptImage?> captureFromCamera() =>
      _guardedInvoke(_driver.captureFromCamera);

  Future<PickedReceiptImage?> _guardedInvoke(
    Future<PickedReceiptImage?> Function() action,
  ) {
    final existing = _inFlightPick;
    if (existing != null) return existing;
    final gen = _sessionGeneration;
    late final Future<PickedReceiptImage?> guardedFuture;
    guardedFuture = () async {
      try {
        final result = await action();
        if (_sessionGeneration != gen) return null;
        return result;
      } finally {
        if (_sessionGeneration == gen &&
            identical(_inFlightPick, guardedFuture)) {
          _inFlightPick = null;
        }
      }
    }();
    _inFlightPick = guardedFuture;
    return guardedFuture;
  }
}
