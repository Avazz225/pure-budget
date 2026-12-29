import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart';
import 'package:jne_household_app/services/remote/auth.dart' as storage;

class DecryptionException implements Exception {
  const DecryptionException();
  // Never carries details: they could contain parts of the key.
  @override
  String toString() => "The shared file could not be decrypted with this key";
}

class EncryptionHelper {
  static const _keyIdentifier = "encryption_key";
  static const _pendingKeyIdentifier = "encryption_key_pending";
  static const _ivLength = 16;

  /// Creates a new 256-bit key without storing it.
  static String createKey() => base64UrlEncode(Key.fromSecureRandom(32).bytes);

  static Future<void> saveKey(String value) => storage.saveKey(value, _keyIdentifier);

  static Future<String> loadKey() => storage.loadKey(_keyIdentifier);

  // A new key only replaces the active one after the file encrypted with it has
  // been uploaded. Until then it is kept separately so neither can get lost.
  static Future<void> savePendingKey(String value) => storage.saveKey(value, _pendingKeyIdentifier);

  static Future<String> loadPendingKey() => storage.loadKey(_pendingKeyIdentifier);

  static Future<void> promotePendingKey(String value) async {
    await saveKey(value);
    await clearPendingKey();
  }

  static Future<void> clearPendingKey() => storage.deleteKey(_pendingKeyIdentifier);

  /// Removes whitespace from a typed or scanned key; `null` if it is not a key.
  static String? normalizeKey(String input) {
    final value = input.replaceAll(RegExp(r"\s"), "");
    return _keyBytes(value) == null ? null : value;
  }

  static Uint8List? _keyBytes(String value) {
    try {
      final bytes = base64Url.decode(value);
      return bytes.length == 32 ? bytes : null;
    } on FormatException {
      return null;
    }
  }

  // The data format (16 byte IV followed by AES-256-CBC with PKCS7 padding) is
  // shared with all released versions and must not change.
  static Future<Uint8List> decrypt(Uint8List data, String key) async {
    final keyBytes = _keyBytes(key);
    if (keyBytes == null || data.length <= _ivLength || data.length % 16 != 0) {
      throw const DecryptionException();
    }
    try {
      return await Isolate.run(() => Uint8List.fromList(
        Encrypter(AES(Key(keyBytes), mode: AESMode.cbc)).decryptBytes(
          Encrypted(Uint8List.sublistView(data, _ivLength)),
          iv: IV(Uint8List.fromList(data.sublist(0, _ivLength))),
        ),
      ));
    } catch (_) {
      throw const DecryptionException();
    }
  }

  static Future<Uint8List> encrypt(Uint8List data, String key) async {
    final keyBytes = _keyBytes(key);
    if (keyBytes == null) throw const DecryptionException();
    return Isolate.run(() {
      final iv = IV.fromSecureRandom(_ivLength);
      final encrypted = Encrypter(AES(Key(keyBytes), mode: AESMode.cbc)).encryptBytes(data, iv: iv);
      return (BytesBuilder(copy: false)..add(iv.bytes)..add(encrypted.bytes)).takeBytes();
    });
  }
}
