import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:jne_household_app/services/remote/auth.dart';
import 'package:jne_household_app/services/remote/one_drive_auth_code_server.dart';
import 'package:jne_household_app/keys.dart';
import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/shared_database/storage_backend.dart';
import 'package:url_launcher/url_launcher_string.dart';

const _requestTimeout = Duration(seconds: 20);

class OneDriveConnector implements StorageBackend {
  static const _itemIdKey = "oneDriveItemId";
  static const _tokenKey = "oneDriveAccessTokenJson";
  static const _driveUrl = "https://graph.microsoft.com/v1.0/me/drive";

  static final OneDriveConnector _instance = OneDriveConnector._internal();
  static String? _accessToken;
  final _logger = Logger();

  @visibleForTesting
  http.Client client = http.Client();

  OneDriveConnector._internal();

  factory OneDriveConnector() => _instance;

  /// Forgets the current account, e.g. after disconnecting.
  static void reset() => _accessToken = null;

  AuthorizationCodeGrantServerFlow _createFlow() => AuthorizationCodeGrantServerFlow(
    clientId: getOneDriveClientId(),
    clientSecret: "",
    scopes: ["Files.ReadWrite.All", "User.Read", "offline_access"],
    userPrompt: _promptUserForConsent,
    httpClient: client,
  );

  /// Signs in on request of the user, opening the consent page if necessary.
  Future<void> init() async {
    reset();
    try {
      await _restoreSession();
    } on SignInRequiredException {
      final credentials = await _createFlow().run();
      _accessToken = credentials.accessToken;
      await saveKey(credentials.toJsonString(), _tokenKey);
    }
  }

  /// Uses the stored credentials. Never opens a sign-in page: this also runs in
  /// the background, where a missing connection must not lead to one.
  Future<void> _restoreSession() async {
    // An error while reading is not the same as a missing sign-in.
    final storedToken = await loadKey(_tokenKey);
    final AccessCredentials credentials;
    try {
      final stored = jsonDecode(storedToken);
      credentials = AccessCredentials(
        accessToken: stored['accessToken'],
        expiry: DateTime.parse(stored['expiry']),
        refreshToken: stored['refreshToken'],
      );
    } catch (_) {
      throw const SignInRequiredException();
    }
    _accessToken = await TokenManager(credentials, _createFlow()).getAccessToken();
    _logger.debug("Access token loaded.", tag: "oneDrive");
  }

  Future<void> _promptUserForConsent(authUrl) async {
    if (await canLaunchUrlString(authUrl)) {
      await launchUrlString(authUrl);
    } else {
      throw Exception("Could not launch $authUrl");
    }
  }

  Future<List<dynamic>> readDirectoryAndFiles(String folderId) async {
    String? url = folderId.isEmpty ? "$_driveUrl/root/children" : "$_driveUrl/items/$folderId/children";
    final items = <dynamic>[];
    while (url != null) {
      final page = jsonDecode((await _send("GET", Uri.parse(url))).body);
      items.addAll(page["value"]);
      url = page["@odata.nextLink"];
    }
    return items;
  }

  Future<List<dynamic>> readDirectory(String folderId) async {
    final allItems = await readDirectoryAndFiles(folderId);
    return allItems.where((item) => item.containsKey("folder")).toList();
  }

  static Uri _fileInFolder(String path, [String suffix = ""]) =>
      Uri.parse("$_driveUrl/items/${path.replaceFirst("onedrive://", "")}:/$sharedDbName$suffix");

  Future<String> _itemId(String path) async {
    final stored = await loadKey(_itemIdKey);
    if (stored != "") return stored;
    if (!await exists(path)) throw const RemoteFileMissingException();
    return loadKey(_itemIdKey);
  }

  Future<String> _revision(String itemId) async {
    try {
      final item = jsonDecode((await _send("GET", Uri.parse("$_driveUrl/items/$itemId"))).body);
      return item["eTag"] ?? "";
    } on StorageStatusException catch (e) {
      if (e.statusCode == 404) throw const RemoteFileMissingException();
      rethrow;
    }
  }

  @override
  Future<bool> exists(String path) async {
    // Addresses the file directly: listings of large folders are split.
    try {
      final item = jsonDecode((await _send("GET", _fileInFolder(path))).body);
      await saveKey(item["id"], _itemIdKey);
      return true;
    } on StorageStatusException catch (e) {
      if (e.statusCode != 404) rethrow;
      await deleteKey(_itemIdKey);
      return false;
    }
  }

  @override
  Future<RemoteFile> download(String path) async {
    final itemId = await _itemId(path);
    // Read first: a change during the download is then noticed by the upload.
    final revision = await _revision(itemId);
    final response = await _send("GET", Uri.parse("$_driveUrl/items/$itemId/content"), timeout: null);
    return RemoteFile(response.bodyBytes, revision);
  }

  @override
  Future<void> upload(String path, Uint8List data, {required String? expectedRevision}) async {
    try {
      if (expectedRevision == null) {
        final response = await _send(
          "PUT", _fileInFolder(path, ":/content?@microsoft.graph.conflictBehavior=fail"), body: data, timeout: null,
        );
        await saveKey(jsonDecode(response.body)["id"], _itemIdKey);
        return;
      }
      final itemId = await _itemId(path);
      if (await _revision(itemId) != expectedRevision) throw const RemoteChangedException();
      await _send(
        "PUT",
        Uri.parse("$_driveUrl/items/$itemId/content"),
        body: data,
        headers: {if (expectedRevision != "") "If-Match": expectedRevision},
        timeout: null,
      );
    } on StorageStatusException catch (e) {
      if (e.statusCode == 409 || e.statusCode == 412) throw const RemoteChangedException();
      rethrow;
    }
  }

  // Transfers have no limit here, the caller limits them as a whole.
  Future<http.Response> _send(String method, Uri uri, {
    Uint8List? body, Map<String, String> headers = const {}, Duration? timeout = _requestTimeout,
  }) => withRetry(() async {
    await _restoreSession();
    final request = http.Request(method, uri)
      ..headers.addAll({"Authorization": "Bearer $_accessToken", ...headers});
    if (body != null) {
      request.headers["Content-Type"] = "application/octet-stream";
      request.bodyBytes = body;
    }
    final pending = client.send(request).then(http.Response.fromStream);
    final response = await (timeout == null ? pending : pending.timeout(timeout));
    if (response.statusCode == 401) throw const SignInRequiredException();
    if (response.statusCode >= 400) throw StorageStatusException(response.statusCode);
    return response;
  });
}

String getOneDriveClientId() => oneDriveClientId;
String getOneDriveClientSecret() => oneDriveClientSecret;
String getOneDriveRedirectUri() => oneDriveRedirectUri;