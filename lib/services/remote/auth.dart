import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:jne_household_app/logger.dart';

// Losing the key would lock this device out of the shared database: an error
// must never empty the storage, and old entries are kept while they migrate.
const _storage = FlutterSecureStorage(
  aOptions: AndroidOptions(resetOnError: false, migrateOnAlgorithmChange: true, migrateWithBackup: true),
);
const String keyPrefix = (kDebugMode) ? "debug_" : "";
final logger = Logger();

Future<void> saveKey(String key, String keyIdentifier) async {
  await _storage.write(key: "$keyPrefix$keyIdentifier", value: key);

  logger.debug("Saved value to '$keyPrefix$keyIdentifier'", tag: "auth");
  
}

// Load the key from a file
Future<String> loadKey(String keyIdentifier) async {
  logger.debug("Loading key from '$keyPrefix$keyIdentifier'", tag: "auth");

  final key = await _storage.read(key: "$keyPrefix$keyIdentifier");
  if (key == null) {
    return "";
  }
  return key;
}

Future<void> deleteKey(String keyIdentifier) async {
  logger.debug("Deleting key '$keyPrefix$keyIdentifier'", tag: "auth");

  await _storage.delete(key: "$keyPrefix$keyIdentifier");
}
