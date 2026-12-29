import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jne_household_app/services/remote/auth.dart' as auth;
import 'package:jne_household_app/services/remote/google_drive_connector.dart';
import 'package:jne_household_app/services/remote/one_drive_auth_code_server.dart';
import 'package:jne_household_app/services/remote/one_drive_connector.dart';
import 'package:jne_household_app/services/remote/smb_server.dart';
import 'package:jne_household_app/shared_database/encryption_handler.dart';
import 'package:jne_household_app/shared_database/shared_database.dart';
import 'package:jne_household_app/shared_database/storage_backend.dart';
import 'package:smb_connect/smb_connect.dart';

import 'helpers/sync_environment.dart';
import 'helpers/test_database.dart';

Uint8List bytes(int first, [int length = 32]) => Uint8List.fromList(List.generate(length, (i) => first + i % 100));

final changed = throwsA(isA<RemoteChangedException>());
final missing = throwsA(isA<RemoteFileMissingException>());
final signIn = throwsA(isA<SignInRequiredException>());
Matcher status(int code) => throwsA(isA<StorageStatusException>().having((e) => e.statusCode, 'status', code));

/// An SMB share in memory.
class FakeSmb implements SmbConnect {
  final Map<String, Uint8List> files;
  bool supportsRename = true;
  FakeSmb(this.files);

  SmbFile _entry(String path) => files.containsKey(path)
      ? SmbFile(path, path, "share", 0, 0, 0, 0, files[path]!.length, true)
      : SmbFile.notExists(path, path, "share");

  @override
  Future<List<SmbFile>> listShares() async => [_entry("/share")];
  @override
  Future<SmbFile> file(String path) async => _entry(path);
  @override
  Future<SmbFile> createFile(String path) async {
    files[path] = Uint8List(0);
    return _entry(path);
  }
  @override
  Future<SmbFile> delete(SmbFile file) async {
    files.remove(file.path);
    return file;
  }
  @override
  Future<SmbFile> rename(SmbFile srcFile, String dstPath, {bool replace = false}) async {
    if (!supportsRename) throw "not supported";
    if (files.containsKey(dstPath)) throw "exists";
    files[dstPath] = files.remove(srcFile.path)!;
    return _entry(dstPath);
  }
  @override
  Future<Stream<Uint8List>> openRead(SmbFile file, [int? start, int? end]) async =>
      Stream.value(Uint8List.sublistView(files[file.path]!, start ?? 0, end));
  @override
  Future<IOSink> openWrite(SmbFile file, {bool append = false}) async => IOSink(_Consumer((data) {
    // Like the real protocol: the content behind the written part remains.
    final old = files[file.path]!;
    files[file.path] = Uint8List.fromList([...data, if (old.length > data.length) ...old.skip(data.length)]);
  }));
  @override
  Future close() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError("${invocation.memberName}");
}

class _Consumer implements StreamConsumer<List<int>> {
  final void Function(List<int>) onDone;
  final _data = <int>[];
  _Consumer(this.onDone);
  @override
  Future addStream(Stream<List<int>> stream) => stream.forEach(_data.addAll);
  @override
  Future close() async => onDone(_data);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await setUpTestDatabase(); // also starts the logger
    await tearDownTestDatabase();
  });
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  tearDown(resetStorageConnections);

  test('every path has its storage', () {
    expect(resolveStorageBackend("gdrive://x"), isA<GoogleDriveConnector>());
    expect(resolveStorageBackend("onedrive://x"), isA<OneDriveConnector>());
    expect(resolveStorageBackend("smb://x"), isA<SMBServer>());
    expect(resolveStorageBackend("/home/x"), isA<LocalFolderBackend>());
  });

  test('temporary errors are repeated, permanent ones are not', () async {
    int calls = 0;
    expect(await withRetry(() async => ++calls < 3 ? throw const StorageStatusException(503) : calls, delays: const [Duration.zero, Duration.zero]), 3);
    calls = 0;
    await expectLater(withRetry(() async { calls++; throw const StorageStatusException(404); }), status(404));
    expect(calls, 1);
  });

  group('Folder', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp("sync_folder"));
    tearDown(() => dir.delete(recursive: true));

    test('round trip, foreign changes and missing files', () async {
      final backend = LocalFolderBackend();
      expect(await backend.exists(dir.path), isFalse);
      await expectLater(backend.download(dir.path), missing);
      await backend.upload(dir.path, bytes(1), expectedRevision: null);
      expect(await backend.exists(dir.path), isTrue);
      final file = await backend.download(dir.path);
      expect(file.bytes, bytes(1));
      await backend.upload(dir.path, bytes(2), expectedRevision: file.revision);
      await expectLater(backend.upload(dir.path, bytes(3), expectedRevision: file.revision), changed);
      await expectLater(backend.upload(dir.path, bytes(3), expectedRevision: null), changed);
      expect(File("${dir.path}/pureBudgetRemoteDatabase.pbdb").readAsBytesSync(), bytes(2));
      expect(dir.listSync(), hasLength(1), reason: "no temporary files");
    });

    test('a folder that is not mounted does not count as empty', () async {
      await expectLater(LocalFolderBackend().exists("${dir.path}/gone"), throwsA(isA<FileSystemException>()));
      await expectLater(checkRemoteDbExists("${dir.path}/gone"), throwsA(isA<FileSystemException>()));
    });
  });

  group('SMB', () {
    const path = "smb:///share/folder/";
    const target = "/share/folder/$sharedDbName";
    late Map<String, Uint8List> files;
    late FakeSmb server;
    setUp(() {
      SMBServer.recoveryDelay = Duration.zero;
      SMBServer.clientForTesting = server = FakeSmb(files = {});
    });

    for (final rename in [true, false]) {
      test('round trip ${rename ? 'with' : 'without'} renaming', () async {
        server.supportsRename = rename;
        final backend = SMBServer();
        expect(await backend.exists(path), isFalse);
        await expectLater(backend.download(path), missing);
        await backend.upload(path, bytes(1, 64), expectedRevision: null);
        final file = await backend.download(path);
        expect(file.bytes, bytes(1, 64));
        await backend.upload(path, bytes(2, 48), expectedRevision: file.revision);
        expect(files, {target: bytes(2, 48)}, reason: "shorter content, no leftovers");
        await expectLater(backend.upload(path, bytes(3), expectedRevision: file.revision), changed);
        expect(files, {target: bytes(2, 48)});
      });
    }

    test('an interrupted replacement is not taken for a missing file', () async {
      files["$target.bak"] = bytes(1);
      files["$target.new"] = bytes(2);
      expect(await SMBServer().exists(path), isTrue);
      expect((await SMBServer().download(path)).bytes, bytes(1));
    });
  });

  group('OneDrive', () {
    const path = "onedrive://folder";
    late List<http.Request> requests;
    OneDriveConnector connector() => OneDriveConnector();

    Future<void> signedIn(FutureOr<http.Response> Function(http.Request) answer, {Duration valid = const Duration(hours: 1)}) async {
      requests = [];
      connector().client = MockClient((request) async {
        requests.add(request);
        return answer(request);
      });
      await auth.saveKey(
        AccessCredentials(accessToken: "token", refreshToken: "refresh", expiry: DateTime.now().add(valid)).toJsonString(),
        "oneDriveAccessTokenJson",
      );
    }

    test('only a confirmed 404 means that there is no file', () async {
      await signedIn((_) => http.Response("{}", 404));
      expect(await connector().exists(path), isFalse);
      await signedIn((_) => http.Response("{}", 403));
      await expectLater(connector().exists(path), status(403));
      await signedIn((_) => http.Response("{}", 401));
      await expectLater(connector().exists(path), signIn);
      await signedIn((_) => throw const SocketException("offline"));
      await expectLater(connector().exists(path), throwsA(isA<SocketException>()));
    });

    test('missing credentials never start a sign-in', () async {
      connector().client = MockClient((_) async => fail("no request expected"));
      await expectLater(connector().exists(path), signIn);
    });

    test('a rejected refresh asks for a sign-in, a failed one does not', () async {
      await signedIn((_) => http.Response("{}", 400), valid: const Duration(hours: -1));
      await expectLater(connector().exists(path), signIn);
      await signedIn((_) => http.Response("{}", 404 + 98), valid: const Duration(hours: -1));
      await expectLater(connector().exists(path), status(502));
      expect(await auth.loadKey("oneDriveAccessTokenJson"), contains("refresh"));
    });

    test('uploads only replace the version that was read', () async {
      int putStatus = 200;
      String tag = "v1";
      await signedIn((request) {
        if (request.method == "PUT") return http.Response("{}", putStatus);
        if (request.url.path.endsWith("/content")) return http.Response.bytes(bytes(1), 200);
        return http.Response(jsonEncode({"id": "item", "eTag": tag}), 200);
      });
      final file = await connector().download(path);
      expect(file.bytes, bytes(1));
      await connector().upload(path, bytes(2), expectedRevision: file.revision);
      expect(requests.last.headers["If-Match"], "v1");
      expect(requests.last.bodyBytes, bytes(2));
      putStatus = 412;
      await expectLater(connector().upload(path, bytes(2), expectedRevision: file.revision), changed);
      tag = "v2";
      requests.clear();
      await expectLater(connector().upload(path, bytes(2), expectedRevision: file.revision), changed);
      expect(requests.where((r) => r.method == "PUT"), isEmpty);
      putStatus = 409;
      await expectLater(connector().upload(path, bytes(2), expectedRevision: null), changed);
      expect(requests.last.url.toString(), contains("conflictBehavior=fail"));
    });

    test('long folder listings are read completely', () async {
      await signedIn((request) => http.Response(jsonEncode(request.url.path.endsWith("next")
          ? {"value": [{"name": "b", "folder": {}}]}
          : {"value": [{"name": "a", "folder": {}}, {"name": "x"}], "@odata.nextLink": "https://graph.microsoft.com/next"}), 200));
      expect((await connector().readDirectory("")).map((f) => f["name"]), ["a", "b"]);
    });

    test('the sign-in uses PKCE and ignores foreign requests', () async {
      late http.Request exchange;
      late Uri page;
      final flow = AuthorizationCodeGrantServerFlow(
        clientId: "client", clientSecret: "", scopes: ["a"], timeout: const Duration(seconds: 10),
        httpClient: MockClient((request) async {
          exchange = request;
          return http.Response('{"access_token": "x", "refresh_token": "y", "expires_in": 60}', 200);
        }),
        userPrompt: (String url) async {
          page = Uri.parse(url);
          // Runs in the "browser", so it must not be awaited here.
          unawaited(HttpOverrides.runWithHttpOverrides(() async {
            final browser = HttpClient();
            final redirect = Uri.parse(page.queryParameters["redirect_uri"]!);
            for (final query in ["favicon.ico", "?code=evil&state=wrong", "?code=good&state=${page.queryParameters["state"]}"]) {
              await (await (await browser.getUrl(Uri.parse("$redirect/$query"))).close()).drain<void>();
            }
            browser.close();
          }, _RealHttp()));
        },
      );
      expect((await flow.run()).refreshToken, "y");
      expect(page.queryParameters["code_challenge_method"], "S256");
      expect(page.queryParameters["code_challenge"], isNotEmpty);
      expect(exchange.bodyFields["code"], "good");
      expect(exchange.bodyFields["code_verifier"], hasLength(64));
    });
  });

  group('Google Drive', () {
    const path = "gdrive://folder";
    late List<http.Request> requests;
    GoogleDriveConnector connector() => GoogleDriveConnector();
    http.Response json(Object body, [int code = 200]) =>
        http.Response(jsonEncode(body), code, headers: {'content-type': 'application/json'});

    void answer(http.Response Function(http.Request) handler) {
      requests = [];
      GoogleDriveConnector.apiForTesting = drive.DriveApi(MockClient((request) async {
        requests.add(request);
        return handler(request);
      }));
    }

    test('looks only for a file in the chosen folder', () async {
      answer((_) => json({"files": []}));
      expect(await connector().exists(path), isFalse);
      expect(requests.single.url.queryParameters["q"], allOf(contains("'folder' in parents"), contains("trashed = false")));
      answer((_) => json({"files": [{"id": "item"}]}));
      expect(await connector().exists(path), isTrue);
    });

    test('errors are not taken for a missing file', () async {
      answer((_) => json({"error": {"code": 403, "message": "no"}}, 403));
      await expectLater(connector().exists(path), status(403));
      answer((_) => json({"error": {"code": 401, "message": "no"}}, 401));
      await expectLater(connector().exists(path), signIn);
      await expectLater(connector().exists(path), signIn, reason: "and no sign-in is started");
    });

    test('uploads only replace the version that was read', () async {
      String checksum = "v1";
      answer((request) {
        if (request.url.queryParameters["alt"] == "media") {
          return http.Response.bytes(bytes(1), 200, headers: {'content-type': 'application/octet-stream'});
        }
        if (request.url.path.endsWith("/files")) return json({"files": [{"id": "item"}]});
        return json({"id": "item", "md5Checksum": checksum});
      });
      final file = await connector().download(path);
      expect(file.bytes, bytes(1));
      await connector().upload(path, bytes(2), expectedRevision: file.revision);
      expect(requests.last.method, "PATCH");
      checksum = "v2";
      await expectLater(connector().upload(path, bytes(2), expectedRevision: file.revision), changed);
      await expectLater(connector().upload(path, bytes(2), expectedRevision: null), changed);
      expect(requests.where((r) => r.method == "PATCH"), hasLength(1));
      expect(requests.where((r) => r.method == "POST"), isEmpty);
    });
  });

  group('Secure storage that cannot be read', () {
    void breakStorage() {
      FlutterSecureStoragePlatform.instance = _BrokenStorage();
    }

    test('is no missing sign-in and starts none', () async {
      breakStorage();
      final failure = throwsA(isA<PlatformException>());
      OneDriveConnector().client = MockClient((_) async => fail("no request expected"));
      await expectLater(OneDriveConnector().exists("onedrive://x"), failure);
      await expectLater(OneDriveConnector().init(), failure);
      await expectLater(GoogleDriveConnector().exists("gdrive://x"), failure);
      await expectLater(GoogleDriveConnector().init(), failure);
    });

    test('is no missing key and changes nothing', () async {
      final env = await SyncEnvironment.create();
      final a = await env.device("a");
      await a.connect();
      await a.addExpense("pending");
      final shared = await a.shared;
      final before = await a.content;
      final file = env.backend.content;
      breakStorage();
      expect(await shared.syncWithRemote(remotePath, changeEncryptKey: true), [false, false, false]);
      expect(await shared.initSharedDatabase(remotePath, false, newConnection: true), isFalse);
      env.backend.content = null;
      expect(await shared.initSharedDatabase(remotePath, false, newConnection: true), isFalse);
      expect(env.backend.content, isNull, reason: "no file with a key nobody could store");
      env.backend.content = file;
      expect(await a.content, before);
      await expectLater(EncryptionHelper.loadKey(), throwsA(isA<PlatformException>()));
    });
  });
}

class _RealHttp extends HttpOverrides {}

/// Like a keychain whose content cannot be decrypted any more.
class _BrokenStorage extends FlutterSecureStoragePlatform {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw PlatformException(code: "BadPaddingException");
}
