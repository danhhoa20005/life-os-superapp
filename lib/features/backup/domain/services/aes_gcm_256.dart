import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as cryptography;

/// Audited AES-256-GCM AEAD wrapper backed by `package:cryptography` (`AesGcm.with256bits`).
///
/// Replaces any custom AES/GCM primitives with the audited `package:cryptography`
/// implementation while preserving synchronous compatibility for callers and
/// providing async helpers backed directly by [cryptography.AesGcm.with256bits].
final class Aes256Gcm {
  Aes256Gcm._();

  static const int keyLengthBytes = 32;
  static const int recommendedNonceLengthBytes = 12;
  static const int tagLengthBytes = 16;

  static final cryptography.AesGcm _asyncCipher =
      cryptography.AesGcm.with256bits();

  /// Encrypts [plaintext] asynchronously using `cryptography.AesGcm.with256bits()`.
  static Future<({Uint8List ciphertext, Uint8List tag})> encryptAsync({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List plaintext,
    Uint8List? aad,
  }) async {
    _validateInputs(key: key, nonce: nonce);
    final cryptography.AesGcm cipher =
        nonce.length == recommendedNonceLengthBytes
        ? _asyncCipher
        : (nonce.length >= 4
              ? cryptography.AesGcm.with256bits(nonceLength: nonce.length)
              : _asyncCipher.toSync());
    final secretKey = cryptography.SecretKeyData(Uint8List.fromList(key));
    final box = await cipher.encrypt(
      plaintext,
      secretKey: secretKey,
      nonce: nonce,
      aad: aad ?? const <int>[],
    );
    return (
      ciphertext: Uint8List.fromList(box.cipherText),
      tag: Uint8List.fromList(box.mac.bytes),
    );
  }

  /// Authenticates and decrypts [ciphertext] asynchronously using
  /// `cryptography.AesGcm.with256bits()`.
  ///
  /// Throws [FormatException] fail-closed if tag verification fails.
  static Future<Uint8List> decryptAsync({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List ciphertext,
    required Uint8List tag,
    Uint8List? aad,
  }) async {
    _validateInputs(key: key, nonce: nonce);
    if (tag.length != tagLengthBytes) {
      throw const FormatException(
        'Độ dài thẻ xác thực AES-256-GCM không hợp lệ.',
      );
    }
    final cryptography.AesGcm cipher =
        nonce.length == recommendedNonceLengthBytes
        ? _asyncCipher
        : (nonce.length >= 4
              ? cryptography.AesGcm.with256bits(nonceLength: nonce.length)
              : _asyncCipher.toSync());
    final secretKey = cryptography.SecretKeyData(Uint8List.fromList(key));
    final box = cryptography.SecretBox(
      ciphertext,
      nonce: nonce,
      mac: cryptography.Mac(tag),
    );
    try {
      final clear = await cipher.decrypt(
        box,
        secretKey: secretKey,
        aad: aad ?? const <int>[],
      );
      return Uint8List.fromList(clear);
    } on cryptography.SecretBoxAuthenticationError {
      throw const FormatException(
        'Xác thực AEAD AES-256-GCM thất bại (sai mật khẩu hoặc tệp bị chỉnh sửa).',
      );
    }
  }

  /// Encrypts [plaintext] synchronously using `cryptography.AesGcm.with256bits().toSync()`.
  static ({Uint8List ciphertext, Uint8List tag}) encrypt({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List plaintext,
    Uint8List? aad,
  }) {
    _validateInputs(key: key, nonce: nonce);
    final syncCipher = _asyncCipher.toSync();
    final secretKeyData = cryptography.SecretKeyData(Uint8List.fromList(key));
    final box = syncCipher.encryptSync(
      plaintext,
      secretKeyData: secretKeyData,
      nonce: nonce,
      aad: aad ?? const <int>[],
    );
    return (
      ciphertext: Uint8List.fromList(box.cipherText),
      tag: Uint8List.fromList(box.mac.bytes),
    );
  }

  /// Authenticates and decrypts [ciphertext] synchronously using
  /// `cryptography.AesGcm.with256bits().toSync()`.
  ///
  /// Throws [FormatException] fail-closed if tag verification fails.
  static Uint8List decrypt({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List ciphertext,
    required Uint8List tag,
    Uint8List? aad,
  }) {
    _validateInputs(key: key, nonce: nonce);
    if (tag.length != tagLengthBytes) {
      throw const FormatException(
        'Độ dài thẻ xác thực AES-256-GCM không hợp lệ.',
      );
    }
    final syncCipher = _asyncCipher.toSync();
    final secretKeyData = cryptography.SecretKeyData(Uint8List.fromList(key));
    final box = cryptography.SecretBox(
      ciphertext,
      nonce: nonce,
      mac: cryptography.Mac(tag),
    );
    try {
      final clear = syncCipher.decryptSync(
        box,
        secretKeyData: secretKeyData,
        aad: aad ?? const <int>[],
      );
      return Uint8List.fromList(clear);
    } on cryptography.SecretBoxAuthenticationError {
      throw const FormatException(
        'Xác thực AEAD AES-256-GCM thất bại (sai mật khẩu hoặc tệp bị chỉnh sửa).',
      );
    }
  }

  static void _validateInputs({
    required Uint8List key,
    required Uint8List nonce,
  }) {
    if (key.length != keyLengthBytes) {
      throw ArgumentError.value(
        key.length,
        'key.length',
        'AES-256-GCM requires a 32-byte key.',
      );
    }
    if (nonce.isEmpty) {
      throw ArgumentError.value(
        nonce.length,
        'nonce.length',
        'AES-256-GCM requires a non-empty nonce.',
      );
    }
  }
}
