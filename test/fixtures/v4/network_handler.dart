// Frozen copy of the sync code of version 4.1.0, used to prove that new and old
// app versions can share a file. Only the transport is replaced. Do not fix.
// ignore_for_file: type=lint
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:jne_household_app/logger.dart';
import 'encryption_handler.dart';

const String sharedDbName = "/pureBudgetRemoteDatabase.pbdb";

late Future<void> Function(List<int>) v4Upload;
late Future<List<int>> Function() v4Download;

Future<void> uploadFile(String remotePath, File localFile) async {
  try {
    if (! await EncryptionHelper.encryptFile(localFile)){
      throw Exception("Could not encrypt file");
    }

    final encryptedFile = File('${localFile.path}.encrypted');

    // Tatsächlichen Upload an remotePath durchführen
    await v4Upload(await encryptedFile.readAsBytes());

    // Temporäre verschlüsselte Datei löschen
    await encryptedFile.delete();
  } catch (e) {
    Logger().error("Error uploading file: $e", tag: "network");
    rethrow;
  }
}


Future<bool> downloadFile(String remotePath, File localFile) async {
  try {
    // Lade die verschlüsselte Datei
    File encryptedFile;
    if (kDebugMode) {
      encryptedFile = File('${localFile.path}_debug.encrypted');
    } else {
      encryptedFile = File('${localFile.path}.encrypted');
    }

    if (!await encryptedFile.exists()) {
      await encryptedFile.create(recursive: true);
    }

    Logger().debug(remotePath, tag: "network");

    await encryptedFile.writeAsBytes(await v4Download());

    // read encoded file
    final encryptedBytes = await encryptedFile.readAsBytes();

    final keyBase64 = await EncryptionHelper.loadKey();
    final key = EncryptionHelper.getKeyFromBase64(keyBase64);


    // decode file content
    final decryptedBytes = await EncryptionHelper.decryptFile(encryptedBytes, key);

    if (!await localFile.exists()) {
      await localFile.create(recursive: true);
    }
    final sink = localFile.openWrite();
    try {
      sink.add(decryptedBytes); // write bytes to file
    } finally {
      await sink.close(); // ensure closing file
    }

    // Delete temporary encrypted file
    await encryptedFile.delete();
    return true;
  } catch (e) {
    Logger().error("Error downloading file: $e", tag: "network");
    return false;
  }
}

