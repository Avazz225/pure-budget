import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/services/remote/google_drive_connector.dart';
import 'package:jne_household_app/services/remote/one_drive_connector.dart';
import 'package:jne_household_app/services/remote/smb_server.dart';

/// Name of the shared file. Must never change: every installed version uses it.
const String sharedDbName = "pureBudgetRemoteDatabase.pbdb";

/// The remote file changed between download and upload.
class RemoteChangedException implements Exception {
  const RemoteChangedException();
  @override
  String toString() => "The shared file was changed by another device";
}

/// The shared file does not exist (any more).
class RemoteFileMissingException implements Exception {
  const RemoteFileMissingException();
  @override
  String toString() => "The shared file was not found";
}

/// The stored credentials are missing or were rejected. Only an interactive
/// sign-in started by the user can resolve this.
class SignInRequiredException implements Exception {
  const SignInRequiredException();
  @override
  String toString() => "Sign-in to the storage provider required";
}

/// The storage answered with an error status.
class StorageStatusException implements Exception {
  final int statusCode;
  const StorageStatusException(this.statusCode);
  bool get isTransient => statusCode == 429 || statusCode >= 500;
  @override
  String toString() => "The storage provider answered with status $statusCode";
}

/// The encrypted file together with the revision it was read at.
class RemoteFile {
  final Uint8List bytes;
  final String revision;
  const RemoteFile(this.bytes, this.revision);
}

/// Transport of the encrypted file. Implementations never see plain data and
/// never start an interactive sign-in.
abstract class StorageBackend {
  /// Looks the file up freshly in the folder [path] (used while connecting).
  /// `false` is only allowed when the storage confirmed that the file does not
  /// exist; every problem has to throw, because `false` leads to a new file.
  Future<bool> exists(String path);

  Future<RemoteFile> download(String path);

  /// Replaces the file. Throws [RemoteChangedException] when it is no longer at
  /// [expectedRevision]. `null` means the file is expected not to exist yet.
  Future<void> upload(String path, Uint8List data, {required String? expectedRevision});
}

typedef StorageBackendResolver = StorageBackend Function(String path);

StorageBackend resolveStorageBackend(String path) {
  if (path.startsWith("gdrive://")) return GoogleDriveConnector();
  if (path.startsWith("onedrive://")) return OneDriveConnector();
  if (path.startsWith("smb://")) return SMBServer();
  return LocalFolderBackend();
}

/// Drops cached clients so a later connection cannot reuse the old account.
void resetStorageConnections() {
  GoogleDriveConnector.reset();
  OneDriveConnector.reset();
  SMBServer.reset();
}

/// Every upload is encrypted with a fresh random IV (the first 16 bytes), so
/// IV + length identify a version of the file without reading all of it.
String revisionFromHeader(List<int> header, int length) =>
    "${base64Encode(header.take(16).toList())}:$length";

/// Repeats [action] for throttling, server errors and dropped connections.
Future<T> withRetry<T>(
  Future<T> Function() action, {
  List<Duration> delays = const [Duration(seconds: 1), Duration(seconds: 3)],
}) async {
  for (int attempt = 0; ; attempt++) {
    try {
      return await action();
    } on StorageStatusException catch (e) {
      if (!e.isTransient || attempt >= delays.length) rethrow;
    }
    await Future.delayed(delays[attempt]);
  }
}

/// A folder of the local file system (also a mounted network drive).
class LocalFolderBackend implements StorageBackend {
  File _file(String path) => File("$path/$sharedDbName");

  Future<String?> _revision(File file) async {
    if (!await file.exists()) return null;
    final reader = await file.open();
    try {
      return revisionFromHeader(await reader.read(16), await reader.length());
    } finally {
      await reader.close();
    }
  }

  @override
  Future<bool> exists(String path) async {
    // The folder is missing while a network drive is not mounted.
    if (!await Directory(path).exists()) throw FileSystemException("Folder not available", path);
    return _file(path).exists();
  }

  @override
  Future<RemoteFile> download(String path) async {
    final file = _file(path);
    if (!await file.exists()) throw const RemoteFileMissingException();
    final bytes = await file.readAsBytes();
    return RemoteFile(bytes, revisionFromHeader(bytes, bytes.length));
  }

  @override
  Future<void> upload(String path, Uint8List data, {required String? expectedRevision}) async {
    final target = _file(path);
    final temp = File("${target.path}.${DateTime.now().microsecondsSinceEpoch}.tmp");
    bool useTemp = true;
    try {
      await temp.writeAsBytes(data, flush: true);
    } catch (e) {
      // Some mounts only allow writing the file itself.
      Logger().info("Atomic replace not possible: $e", tag: "network");
      useTemp = false;
    }
    try {
      if (await _revision(target) != expectedRevision) throw const RemoteChangedException();
      if (useTemp) {
        await temp.rename(target.path);
      } else {
        await target.writeAsBytes(data, flush: true);
      }
    } finally {
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {}
    }
  }
}
