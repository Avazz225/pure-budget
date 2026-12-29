import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:jne_household_app/services/remote/auth.dart';
import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/shared_database/storage_backend.dart';
import 'package:smb_connect/smb_connect.dart';

class SMBServer implements StorageBackend {
  static SmbConnect? _smbClient;
  static final SMBServer _instance = SMBServer._internal();

  factory SMBServer() => _instance;

  SMBServer._internal();

  /// Closes the current connection, e.g. after disconnecting.
  static void reset() {
    final client = _smbClient;
    _smbClient = null;
    client?.close().catchError((_) {});
  }

  @visibleForTesting
  static set clientForTesting(SmbConnect? client) => _smbClient = client;

  Future<SmbConnect> get smbClient async {
    _smbClient ??= await _connect();
    try {
      List<SmbFile> files = await _smbClient!.listShares();
      if (files.isEmpty) {
        throw Exception("No shared found.");
      }
    } catch (e) {
      Logger().info("Reestablishing db connection: $e", tag: "smbServer");
      reset();
      _smbClient = await _connect();
    }
    return _smbClient!;
  }

  /// Connects to a (different) server and uses it from now on.
  Future<SmbConnect> init({String? host, String? username, String? password, String? domain}) async {
    final client = await _connect(host: host, username: username, password: password, domain: domain);
    reset();
    return _smbClient = client;
  }

  Future<SmbConnect> _connect({String? host, String? username, String? password, String? domain}) async {
    final hostStr = host ?? await loadKey("smbHost");
    final usernameStr = username ?? await loadKey("smbUname");
    final passwordStr = password ?? await loadKey("smbPwd");
    final domainStr = domain ?? await loadKey("smbDom");

    if (host != null && host != await loadKey("smbHost")) {
      await saveKey(host, "smbHost");
    }
    if (username != null && username != await loadKey("smbUname")) {
      await saveKey(username, "smbUname");
    }
    if (password != null && password != await loadKey("smbPwd")) {
      await saveKey(password, "smbPwd");
    }
    if (domain != null && domain != await loadKey("smbDom")) {
      await saveKey(domain, "smbDom");
    }

    try {
      return await SmbConnect.connectAuth(
        host: hostStr,
        username: usernameStr,
        password: passwordStr,
        domain: domainStr,
      );
    } catch (e) {
      throw Exception("Failed to connect to SMB server: $e");
    }
  }

  Future<List<SmbFile>> readDirectoryAndFiles(String path) async {
    if (path.isEmpty) {
      path = "/";
    }

    final client = await smbClient;
    SmbFile folderSmb = await client.file(path);
    List<SmbFile> filesAndFolders = await client.listFiles(folderSmb);

    List<SmbFile> folders = filesAndFolders.where((item) => item.isDirectory()).toList();
    List<SmbFile> files = filesAndFolders.where((item) => !item.isDirectory()).toList();

    folders.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    files.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    return [...folders, ...files];
  }

  Future<List<SmbFile>> readDirectory(String path) async {
    if (path.isEmpty) {
      path = "/";
    }

    final client = await smbClient;
    SmbFile folderSmb = await client.file(path);
    List<SmbFile> filesAndFolders = await client.listFiles(folderSmb);

    List<SmbFile> folders = filesAndFolders.where((item) => item.isDirectory()).toList();
    folders.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    return folders;
  }

  static String _filePath(String path) {
    final folder = path.replaceFirst("smb://", "");
    return "${folder.endsWith("/") ? folder.substring(0, folder.length - 1) : folder}/$sharedDbName";
  }

  static Future<Uint8List> _read(SmbConnect client, SmbFile file, [int? end]) async {
    final buffer = BytesBuilder(copy: false);
    final stream = end == null ? await client.openRead(file) : await client.openRead(file, 0, end);
    await stream.forEach(buffer.add);
    return buffer.takeBytes();
  }

  static Future<String?> _revision(SmbConnect client, SmbFile file) async {
    if (!file.isExists) return null;
    return revisionFromHeader(await _read(client, file, file.size < 16 ? file.size : 16), file.size);
  }

  static Future<void> _write(SmbConnect client, String filePath, Uint8List data) async {
    // Writing does not shorten a file, so a longer one has to be replaced.
    final existing = await client.file(filePath);
    if (existing.isExists && existing.size > data.length) await client.delete(existing);
    final writer = await client.openWrite(existing.isExists && existing.size <= data.length ? existing : await client.createFile(filePath));
    writer.add(data);
    await writer.flush();
    await writer.close();
  }

  /// Looks up the shared file. If replacing it was interrupted between both
  /// renames, only its previous version is there, which is then restored.
  static Future<SmbFile> _find(SmbConnect client, String filePath) async {
    final file = await client.file(filePath);
    if (file.isExists || !(await client.file("$filePath.bak")).isExists) return file;
    // Another device may be about to finish.
    await Future.delayed(recoveryDelay);
    final again = await client.file(filePath);
    if (again.isExists) return again;
    return client.rename(await client.file("$filePath.bak"), filePath);
  }

  @visibleForTesting
  static Duration recoveryDelay = const Duration(seconds: 2);

  @override
  Future<bool> exists(String path) async => (await _find(await smbClient, _filePath(path))).isExists;

  @override
  Future<RemoteFile> download(String path) async {
    final client = await smbClient;
    final file = await _find(client, _filePath(path));
    if (!file.isExists) throw const RemoteFileMissingException();
    final bytes = await _read(client, file);
    return RemoteFile(bytes, revisionFromHeader(bytes, bytes.length));
  }

  @override
  Future<void> upload(String path, Uint8List data, {required String? expectedRevision}) async {
    final client = await smbClient;
    final target = _filePath(path);
    final fresh = "$target.new";
    final backup = "$target.bak";

    // The complete new file is written next to the old one first, so that an
    // interrupted transfer cannot damage the shared file.
    bool prepared = false;
    try {
      await _write(client, fresh, data);
      prepared = (await client.file(fresh)).size == data.length;
    } catch (e) {
      Logger().info("Atomic replace not possible: $e", tag: "smbServer");
    }

    final current = await client.file(target);
    if (await _revision(client, current) != expectedRevision) {
      await _tryDelete(client, fresh);
      throw const RemoteChangedException();
    }

    if (prepared) {
      try {
        if (current.isExists) {
          await _tryDelete(client, backup);
          await client.rename(current, backup);
        }
        await client.rename(await client.file(fresh), target);
        await _tryDelete(client, backup);
        return;
      } catch (e) {
        Logger().info("Atomic replace failed: $e", tag: "smbServer");
      }
    }
    // Servers without support for renaming: overwrite the file like before.
    await _write(client, target, data);
    await _tryDelete(client, fresh);
    await _tryDelete(client, backup);
  }

  static Future<void> _tryDelete(SmbConnect client, String filePath) async {
    try {
      final file = await client.file(filePath);
      if (file.isExists) await client.delete(file);
    } catch (_) {
      // Only a leftover; it is overwritten next time.
    }
  }
}
