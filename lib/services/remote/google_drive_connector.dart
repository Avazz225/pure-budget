import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:googleapis_auth/auth_io.dart';
import 'package:http/http.dart' as http;
import 'package:jne_household_app/helper/post_auth_page.dart';
import 'package:jne_household_app/services/remote/auth.dart';
import 'package:jne_household_app/keys.dart';
import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/shared_database/storage_backend.dart';
import 'package:url_launcher/url_launcher_string.dart';

final scopes = [drive.DriveApi.driveScope];

const _signInTimeout = Duration(minutes: 5);
const _requestTimeout = Duration(seconds: 20);

class GoogleDriveConnector implements StorageBackend {
  static const _itemIdKey = "googleDriveItemId";

  static drive.DriveApi? _driveApi;
  static final GoogleDriveConnector _instance = GoogleDriveConnector._internal();
  final _logger = Logger();

  factory GoogleDriveConnector() => _instance;

  GoogleDriveConnector._internal();

  /// Forgets the current account, e.g. after disconnecting.
  static void reset() => _driveApi = null;

  @visibleForTesting
  static set apiForTesting(drive.DriveApi? api) => _driveApi = api;

  Future<drive.DriveApi> get driveApi async => _driveApi ??= await _restoreSession();

  /// Signs in on request of the user, opening the consent page if necessary.
  Future<drive.DriveApi> init() async {
    reset();
    try {
      return await driveApi;
    } on SignInRequiredException {
      final authClient = await clientViaUserConsent(
        getClient(), scopes, _promptUserForConsent, customPostAuthPage: customPostAuthPage,
      ).timeout(_signInTimeout);
      await _saveCredentials(authClient.credentials);
      return _driveApi = drive.DriveApi(authClient);
    }
  }

  /// Uses the stored credentials. Never opens a sign-in page: this also runs in
  /// the background, where a missing connection must not lead to one.
  Future<drive.DriveApi> _restoreSession() async {
    final clientId = getClient();
    // An error while reading is not the same as a missing sign-in.
    final refreshToken = await loadKey("googleRefreshToken");
    final storedToken = await loadKey("googleAccessToken");
    final AccessToken accessToken;
    try {
      final stored = jsonDecode(storedToken);
      accessToken = AccessToken(stored['type'], stored['data'], DateTime.parse(stored['expiry']));
    } catch (_) {
      throw const SignInRequiredException();
    }
    if (refreshToken == "") throw const SignInRequiredException();

    if (DateTime.now().isBefore(accessToken.expiry)) {
      _logger.debug("Access Token is still valid.", tag: "googleDrive");
      return drive.DriveApi(authenticatedClient(accessToken, refreshToken, clientId));
    }
    _logger.debug("Access Token expired, refreshing...", tag: "googleDrive");
    return drive.DriveApi(await refreshAuthToken(clientId, accessToken, refreshToken));
  }

  Future<void> _saveCredentials(AccessCredentials creds) async {
    Map<String, dynamic> accessToken = {
      "type": creds.accessToken.type,
      "data": creds.accessToken.data,
      "expiry": creds.accessToken.expiry.toString()
    };

    await saveKey(json.encode(accessToken), "googleAccessToken");
    if (creds.refreshToken != null) await saveKey(creds.refreshToken!, "googleRefreshToken");
  }

  // Hilfsfunktion: Authentifizierten Client erstellen
  AuthClient authenticatedClient(
    AccessToken accessToken,
    String refreshToken,
    ClientId clientId
  ) {
    final credentials = AccessCredentials(accessToken, refreshToken, scopes);
    final httpClient = http.Client();
    return autoRefreshingClient(clientId, credentials, httpClient);
  }

  // Hilfsfunktion: Access Token mit Refresh Token erneuern
  Future<AuthClient> refreshAuthToken(
    ClientId clientId,
    AccessToken expiredToken,
    String refreshToken
  ) async {
    final httpClient = http.Client();
    try {
      final refreshed = await refreshCredentials(
        clientId,
        AccessCredentials(expiredToken, refreshToken, scopes),
        httpClient,
      ).timeout(_requestTimeout);
      await _saveCredentials(refreshed);
      return authenticatedClient(refreshed.accessToken, refreshed.refreshToken ?? refreshToken, clientId);
    } on ServerRequestFailedException catch (e) {
      throw _translate(e);
    } finally {
      httpClient.close();
    }
  }

  static Exception _translate(Exception e) {
    if (e is AccessDeniedException) return const SignInRequiredException();
    final int? status = switch (e) {
      ServerRequestFailedException() => e.statusCode,
      drive.DetailedApiRequestError() => e.status,
      _ => null,
    };
    if (e is ServerRequestFailedException && (status == 400 || status == 401)) return const SignInRequiredException();
    if (status == 401) return const SignInRequiredException();
    return status == null ? e : StorageStatusException(status);
  }

  Future<T> _request<T>(Future<T> Function(drive.DriveApi api) action) => withRetry(() async {
    try {
      return await action(await driveApi);
    } on Exception catch (e) {
      final translated = _translate(e);
      if (translated is SignInRequiredException) reset();
      throw translated;
    }
  });

  void _promptUserForConsent(String url) async {
    if (await canLaunchUrlString(url)) {
      await launchUrlString(url);
    } else {
      throw Exception("Could not launch $url");
    }
  }

  Future<List<drive.File>> readDirectoryAndFiles(String folderId) async {
    final client = await driveApi;
    final fileList = await client.files.list(q: "'$folderId' in parents", $fields: 'files(id, name, mimeType)');
    return fileList.files ?? [];
  }

  Future<List<drive.File>> readDirectory(String folderId) async {
    final client = await driveApi;

    drive.FileList fileList;

    if (folderId == "") {
      fileList = await client.files.list(
        q: "mimeType = 'application/vnd.google-apps.folder'",
        $fields: 'files(id, name, ownedByMe, owners)',
        orderBy: "name",
        includeItemsFromAllDrives: false
      );
    } else {
      fileList = await client.files.list(
        q: "'$folderId' in parents and mimeType = 'application/vnd.google-apps.folder'",
        $fields: 'files(id, name, ownedByMe, owners)',
        orderBy: "name",
        includeItemsFromAllDrives: false
      );
    }
    final files = fileList.files ?? [];

    final ownFolders = files.where((file) => file.ownedByMe == true).toList();
    final sharedFolders = files.where((file) => file.ownedByMe == false).toList();

    ownFolders.sort((a, b) => a.name!.compareTo(b.name!));
    sharedFolders.sort((a, b) => a.name!.compareTo(b.name!));

    return [...ownFolders, ...sharedFolders];
  }

  Future<drive.File?> _findFile({String? folderId}) async {
    final result = await _request((api) => api.files.list(
      q: "${folderId == null ? "" : "'$folderId' in parents and "}name = '$sharedDbName' and trashed = false",
      $fields: 'files(id)',
      orderBy: 'modifiedTime desc',
    ).timeout(_requestTimeout));
    final files = result.files ?? [];
    // Without the folder only an unambiguous result can be trusted.
    if (files.isEmpty || (folderId == null && files.length > 1)) return null;
    return files.first;
  }

  Future<String> _itemId(String path) async {
    final stored = await loadKey(_itemIdKey);
    if (stored != "") return stored;
    final file = await _findFile(folderId: _folderId(path)) ?? await _findFile();
    if (file == null) throw const RemoteFileMissingException();
    await saveKey(file.id!, _itemIdKey);
    return file.id!;
  }

  static String _folderId(String path) => path.replaceFirst("gdrive://", "");

  // The content is encrypted anew for every upload, so its checksum identifies it.
  Future<String> _revision(String fileId) async {
    try {
      final file = await _request((api) async => await api.files.get(fileId, $fields: 'id,md5Checksum,headRevisionId').timeout(_requestTimeout) as drive.File);
      return file.md5Checksum ?? file.headRevisionId ?? "";
    } on StorageStatusException catch (e) {
      if (e.statusCode == 404) throw const RemoteFileMissingException();
      rethrow;
    }
  }

  @override
  Future<bool> exists(String path) async {
    final file = await _findFile(folderId: _folderId(path));
    // The stored id may belong to an earlier connection.
    file == null ? await deleteKey(_itemIdKey) : await saveKey(file.id!, _itemIdKey);
    return file != null;
  }

  @override
  Future<RemoteFile> download(String path) async {
    final fileId = await _itemId(path);
    // Read first: a change during the download is then noticed by the upload.
    final revision = await _revision(fileId);
    final bytes = await _request((api) async {
      final media = await api.files.get(fileId, downloadOptions: drive.DownloadOptions.fullMedia) as drive.Media;
      final buffer = BytesBuilder(copy: false);
      await media.stream.forEach(buffer.add);
      return buffer.takeBytes();
    });
    return RemoteFile(bytes, revision);
  }

  @override
  Future<void> upload(String path, Uint8List data, {required String? expectedRevision}) async {
    if (expectedRevision == null) {
      if (await exists(path)) throw const RemoteChangedException();
      final file = drive.File()
        ..name = sharedDbName
        ..parents = [_folderId(path)];
      final created = await _request((api) => api.files.create(file, uploadMedia: drive.Media(Stream.value(data), data.length)));
      await saveKey(created.id!, _itemIdKey);
      return;
    }

    final fileId = await _itemId(path);
    // Drive has no conditional update; this keeps the critical window short.
    if (await _revision(fileId) != expectedRevision) throw const RemoteChangedException();
    await _request((api) => api.files.update(
      drive.File()..name = sharedDbName, fileId, uploadMedia: drive.Media(Stream.value(data), data.length), keepRevisionForever: false,
    ));
  }
}

ClientId getClient() => ClientId(getClientId(), getClientSecret());

String getClientId() => googleDriveClientId;

String getClientSecret() => googleDriveClientKey;
