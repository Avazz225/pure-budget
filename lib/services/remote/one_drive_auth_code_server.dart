import 'dart:async';
import 'dart:io';
import 'dart:math';
// Already part of the app through googleapis_auth and uuid.
// ignore: depend_on_referenced_packages
import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:jne_household_app/helper/post_auth_page.dart';
import 'dart:convert';

import 'package:jne_household_app/services/remote/auth.dart';
import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/shared_database/storage_backend.dart';

class AccessCredentials {
  final String accessToken;
  final String? refreshToken;
  final DateTime expiry;

  AccessCredentials({
    required this.accessToken,
    this.refreshToken,
    required this.expiry,
  });

  String toJsonString() {
    return jsonEncode({"accessToken": accessToken, "refreshToken": refreshToken, "expiry": expiry.toString()});
  }
}


class AuthorizationCodeGrantServerFlow {
  final String clientId;
  final String clientSecret;
  final List<String> scopes;
  final Function userPrompt;
  final int listenPort;
  final Duration timeout;
  final http.Client _client;
  final String _codeVerifier = _randomString(64);

  AuthorizationCodeGrantServerFlow({
    required this.clientId,
    required this.clientSecret,
    required this.scopes,
    required this.userPrompt,
    this.listenPort = 0,
    this.timeout = const Duration(minutes: 5),
    http.Client? httpClient,
  }) : _client = httpClient ?? http.Client();

  Future<AccessCredentials> run() async {
    final server = await HttpServer.bind('localhost', listenPort);
    try {
      final redirectUri = 'http://localhost:${server.port}';
      final state = _randomString(32);

      // Prompt user and wait for them to authorize.
      await userPrompt(_buildAuthUrl(redirectUri, state));
      return await _waitForCallback(server, redirectUri, state).timeout(timeout);
    } finally {
      await server.close(force: true);
    }
  }

  Future<AccessCredentials> _waitForCallback(HttpServer server, String redirectUri, String state) async {
    await for (final request in server) {
      final parameters = request.uri.queryParameters;
      // Anything on this computer can send requests here (e.g. the browser asks
      // for an icon). Only the answer to our own request counts.
      if (request.method != 'GET' || parameters['state'] != state) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        continue;
      }

      try {
        final code = parameters['code'];
        if (parameters['error'] != null || code == null || code.isEmpty) {
          throw Exception('The sign-in was not completed: ${parameters['error']}');
        }
        final credentials = await _exchangeCodeForToken(code, redirectUri);
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.set('content-type', 'text/html; charset=UTF-8')
          ..write(customPostAuthPage);
        await request.response.close();
        return credentials;
      } catch (e) {
        request.response.statusCode = HttpStatus.internalServerError;
        await request.response.close().catchError((_) {});
        rethrow;
      }
    }
    throw Exception('The sign-in was not completed');
  }

  Future<AccessCredentials> refreshAccessToken(String refreshToken) async {
    const tokenUrl = "https://login.microsoftonline.com/common/oauth2/v2.0/token";

    final response = await _client.post(
      Uri.parse(tokenUrl),
      headers: {
        "Content-Type": "application/x-www-form-urlencoded",
      },
      body: {
        "client_id": clientId,
        "client_secret": clientSecret,
        "refresh_token": refreshToken,
        "grant_type": "refresh_token",
      },
    ).timeout(const Duration(seconds: 20));

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      final accessToken = data['access_token'];
      final newRefreshToken = data['refresh_token'] ?? refreshToken; // Neuer oder alter Refresh Token
      final expiresIn = data['expires_in'];
      final expiry = DateTime.now().add(Duration(seconds: expiresIn));

      return AccessCredentials(
        accessToken: accessToken,
        refreshToken: newRefreshToken,
        expiry: expiry,
      );
    } else {
      // 400/401: the refresh token expired or was revoked.
      if (response.statusCode == 400 || response.statusCode == 401) throw const SignInRequiredException();
      throw StorageStatusException(response.statusCode);
    }
  }

  String _buildAuthUrl(String redirectUri, String state) {
    final codeChallenge = base64UrlEncode(sha256.convert(ascii.encode(_codeVerifier)).bytes).replaceAll('=', '');
    final scopesEncoded = Uri.encodeComponent(scopes.join(' '));
    return "https://login.microsoftonline.com/common/oauth2/v2.0/authorize"
        "?client_id=$clientId"
        "&response_type=code"
        "&redirect_uri=${Uri.encodeComponent(redirectUri)}"
        "&response_mode=query"
        "&scope=$scopesEncoded"
        "&state=$state"
        "&code_challenge=$codeChallenge"
        "&code_challenge_method=S256";
  }

  Future<AccessCredentials> _exchangeCodeForToken(String code, String redirectUri) async {
    const tokenUrl = "https://login.microsoftonline.com/common/oauth2/v2.0/token";
    final response = await _client.post(
      Uri.parse(tokenUrl),
      headers: {
        "Content-Type": "application/x-www-form-urlencoded",
      },
      body: {
        "client_id": clientId,
        "client_secret": clientSecret,
        "code": code,
        "code_verifier": _codeVerifier,
        "redirect_uri": redirectUri,
        "grant_type": "authorization_code",
      },
    ).timeout(const Duration(seconds: 20));

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      final accessToken = data['access_token'];
      final refreshToken = data['refresh_token'];
      final expiresIn = data['expires_in'];
      final expiry = DateTime.now().add(Duration(seconds: expiresIn));

      return AccessCredentials(
        accessToken: accessToken,
        refreshToken: refreshToken,
        expiry: expiry,
      );
    } else {
      throw StorageStatusException(response.statusCode);
    }
  }

  static String _randomString(int length) {
    const chars = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    final random = Random.secure();
    return List.generate(length, (index) => chars[random.nextInt(chars.length)]).join();
  }
}

class TokenManager {
  AccessCredentials? _credentials;
  AuthorizationCodeGrantServerFlow flow;
  final _logger = Logger();

  TokenManager(this._credentials, this.flow);

  Future<String> getAccessToken() async {
    if (_credentials == null) {
      throw Exception("No access credentials available.");
    }

    final now = DateTime.now();
    if (_credentials!.expiry.isBefore(now)) {
      final refreshToken = _credentials!.refreshToken;
      if (refreshToken == null) throw const SignInRequiredException();
      _credentials = await flow.refreshAccessToken(refreshToken);
      await saveKey(_credentials!.toJsonString(), "oneDriveAccessTokenJson");
      _logger.debug("Access Token refrehed", tag: "oneDrive");
    } else if (kDebugMode) {
      _logger.debug("Access Token still valid until ${_credentials!.expiry.toString()}", tag: "oneDrive");
    }
    return _credentials!.accessToken;
  }
}