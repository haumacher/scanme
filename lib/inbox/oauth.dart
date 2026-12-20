import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'inbox_client.dart' show InboxCredentials;

/// The scope a token needs to hand scans in.
const scanInboxScope = 'scan-inbox:submit';

/// Signing in has failed, or the authorization server has refused a request.
class OAuthException implements Exception {
  OAuthException(this.error, [this.description]);

  /// The code of the error, for example `invalid_grant` or `access_denied`.
  final String error;

  /// The text of the authorization server for a person, if it gave one.
  final String? description;

  /// Whether the refresh token is spent or revoked: the person has to sign in again.
  bool get needsSignIn => error == 'invalid_grant';

  @override
  String toString() => description == null || description!.isEmpty ? error : description!;
}

/// Where a person signs in to get a token for a resource, as the application describes it.
class OAuthServer {
  OAuthServer({
    required this.resource,
    required this.issuer,
    required this.authorizationEndpoint,
    required this.tokenEndpoint,
    this.registrationEndpoint,
  });

  /// What a token is made out for.
  final String resource;

  /// The name of the authorization server, a URL.
  final Uri issuer;

  /// Where the browser is sent to.
  final Uri authorizationEndpoint;

  /// Where a code or a refresh token is turned into tokens.
  final Uri tokenEndpoint;

  /// Where a client registers itself, or `null` if the server does not let clients do that.
  final Uri? registrationEndpoint;

  /// The places the metadata of the authorization server [issuer] may be found, in the order to
  /// try them: inside the path of the issuer, where the application serves it, and at the root of
  /// the server as RFC 8414 puts it.
  static List<Uri> metadataLocations(Uri issuer) {
    const name = '.well-known/oauth-authorization-server';
    final path = issuer.path.replaceAll(RegExp(r'/+$'), '');
    final origin = Uri(scheme: issuer.scheme, host: issuer.host, port: issuer.hasPort ? issuer.port : null);
    return {origin.replace(path: '$path/$name'), origin.replace(path: '/$name$path')}.toList();
  }

  /// Finds the authorization server of a resource: reads the metadata of the protected resource
  /// at [resourceMetadata] (RFC 9728) and from there the metadata of its first authorization
  /// server (RFC 8414).
  static Future<OAuthServer> discover(Uri resourceMetadata, {http.Client? httpClient}) async {
    final client = httpClient ?? http.Client();
    try {
      final resource = await _getJson(client, resourceMetadata);
      final servers = resource?['authorization_servers'];
      final issuer = servers is List && servers.isNotEmpty && servers.first is String
          ? Uri.tryParse(servers.first as String)
          : null;
      final name = resource?['resource'];
      if (resource == null || issuer == null || name is! String) {
        throw OAuthException('invalid_metadata', 'The application does not say how to sign in.');
      }

      for (final location in metadataLocations(issuer)) {
        final metadata = await _getJson(client, location);
        final authorization = _endpoint(metadata?['authorization_endpoint']);
        final token = _endpoint(metadata?['token_endpoint']);
        if (authorization != null && token != null) {
          return OAuthServer(
            resource: name,
            issuer: issuer,
            authorizationEndpoint: authorization,
            tokenEndpoint: token,
            registrationEndpoint: _endpoint(metadata?['registration_endpoint']),
          );
        }
      }
      throw OAuthException('invalid_metadata', 'The application does not say how to sign in.');
    } finally {
      if (httpClient == null) {
        client.close();
      }
    }
  }

  static Uri? _endpoint(Object? value) {
    final uri = value is String ? Uri.tryParse(value) : null;
    return uri != null && uri.hasScheme && uri.host.isNotEmpty ? uri : null;
  }

  static Future<Map<String, dynamic>?> _getJson(http.Client client, Uri uri) async {
    final response = await client
        .get(uri, headers: {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      return null;
    }
    try {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      return json is Map<String, dynamic> ? json : null;
    } on FormatException {
      return null;
    }
  }
}

/// The secret of one sign-in that proves at the token endpoint that the code belongs to the one
/// who asked for it (PKCE, RFC 7636, method `S256`).
class Pkce {
  Pkce(this.verifier);

  /// A new secret of 43 characters.
  factory Pkce.generate([Random? random]) => Pkce(randomToken(32, random));

  /// What is shown at the token endpoint.
  final String verifier;

  /// The name of the way the challenge is made of the verifier.
  static const method = 'S256';

  /// What is shown at the authorization endpoint: the SHA-256 of the verifier.
  String get challenge => _base64Url(sha256.convert(ascii.encode(verifier)).bytes);
}

/// [bytes] random bytes as text that needs no encoding in a URL.
String randomToken(int bytes, [Random? random]) {
  final source = random ?? Random.secure();
  return _base64Url([for (var n = 0; n < bytes; n++) source.nextInt(256)]);
}

String _base64Url(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

/// The tokens the authorization server has handed out.
class OAuthTokens {
  OAuthTokens({required this.accessToken, this.refreshToken, this.expiresAt});

  /// What is shown to the application.
  final String accessToken;

  /// What a new access token is got with. It is spent by that: the answer has the next one.
  final String? refreshToken;

  /// When the access token stops being accepted, if the server told.
  final DateTime? expiresAt;

  /// Whether the access token is not accepted any more at [now], or will not be within [margin].
  bool expired(DateTime now, {Duration margin = const Duration(seconds: 30)}) =>
      expiresAt != null && !now.add(margin).isBefore(expiresAt!);

  /// Reads the answer of the token endpoint, received at [now].
  ///
  /// A server that keeps the refresh token as it is leaves it out: [previousRefreshToken] stays
  /// then.
  factory OAuthTokens.fromResponse(Map<String, dynamic> json, DateTime now, {String? previousRefreshToken}) {
    final access = json['access_token'];
    if (access is! String || access.isEmpty) {
      throw OAuthException('invalid_response', 'The application has not handed out a token.');
    }
    final expiresIn = json['expires_in'];
    final refresh = json['refresh_token'];
    return OAuthTokens(
      accessToken: access,
      refreshToken: refresh is String && refresh.isNotEmpty ? refresh : previousRefreshToken,
      expiresAt: expiresIn is num ? now.add(Duration(seconds: expiresIn.toInt())) : null,
    );
  }

  /// Reads what [toJson] wrote.
  factory OAuthTokens.fromJson(Map<String, dynamic> json) {
    final expiresAt = json['expiresAt'];
    final refresh = json['refreshToken'];
    final access = json['accessToken'];
    return OAuthTokens(
      accessToken: access is String ? access : '',
      refreshToken: refresh is String ? refresh : null,
      expiresAt: expiresAt is int ? DateTime.fromMillisecondsSinceEpoch(expiresAt, isUtc: true) : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'accessToken': accessToken,
    'refreshToken': ?refreshToken,
    'expiresAt': ?expiresAt?.toUtc().millisecondsSinceEpoch,
  };
}

/// A way the browser gets the person back into this program after signing in.
///
/// [LoopbackRedirect] is the only way so far. A private URI scheme (`com.top-logic.scanme:/oauth`)
/// would be another one, once the authorization server accepts such redirect URIs.
abstract interface class RedirectStrategy {
  /// The redirect URI to register the client with.
  Uri get registeredUri;

  /// Gets ready for one sign-in.
  Future<RedirectListener> listen();
}

/// Waits for the browser to come back from one sign-in.
abstract interface class RedirectListener {
  /// The redirect URI to name in the requests of this sign-in.
  Uri get redirectUri;

  /// The URI the browser came back with, its query holding the answer of the server.
  Future<Uri> get redirected;

  /// Stops waiting.
  Future<void> close();
}

/// Lets the browser come back to a small HTTP server on this machine (RFC 8252, 7.3).
///
/// The server listens on a port the system chooses, for the time of one sign-in. The redirect URI
/// is registered without a port, since authorization servers ignore the port of a loopback URI.
class LoopbackRedirect implements RedirectStrategy {
  const LoopbackRedirect();

  /// The path the browser comes back to.
  static const path = '/callback';

  @override
  Uri get registeredUri => Uri(scheme: 'http', host: '127.0.0.1', path: path);

  @override
  Future<RedirectListener> listen() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return _LoopbackListener(server);
  }
}

class _LoopbackListener implements RedirectListener {
  _LoopbackListener(this._server) {
    _server.listen(_answer, onError: (Object _) {});
  }

  final HttpServer _server;
  final _redirected = Completer<Uri>();

  @override
  Uri get redirectUri =>
      Uri(scheme: 'http', host: '127.0.0.1', port: _server.port, path: LoopbackRedirect.path);

  @override
  Future<Uri> get redirected => _redirected.future;

  Future<void> _answer(HttpRequest request) async {
    final response = request.response;
    try {
      if (request.uri.path != LoopbackRedirect.path || request.method != 'GET') {
        // The browser asks for an icon as well.
        response.statusCode = HttpStatus.notFound;
        return;
      }
      final failed = request.uri.queryParameters.containsKey('error');
      response.headers.contentType = ContentType.html;
      response.headers.set('Cache-Control', 'no-store');
      response.write(_page(failed));
      if (!_redirected.isCompleted) {
        _redirected.complete(request.uri);
      }
    } finally {
      await response.close();
    }
  }

  static String _page(bool failed) {
    final title = failed ? 'Signing in did not work' : 'Signed in';
    final text = failed
        ? 'You can close this page. ScanMe says what went wrong.'
        : 'You can close this page and go back to ScanMe.';
    return '<!DOCTYPE html><html lang="en"><head><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width, initial-scale=1">'
        '<title>ScanMe</title>'
        '<style>body{font-family:sans-serif;margin:15vh auto;max-width:28em;padding:0 1em;text-align:center}'
        '@media(prefers-color-scheme:dark){body{background:#121212;color:#eee}}</style></head>'
        '<body><h1>$title</h1><p>$text</p></body></html>';
  }

  @override
  Future<void> close() async {
    if (!_redirected.isCompleted) {
      // Nobody may wait for it any more, so the error must not count as unhandled.
      _redirected.future.ignore();
      _redirected.completeError(OAuthException('cancelled', 'Signing in was given up.'));
    }
    await _server.close(force: true);
  }
}

/// Sends a form to the token endpoint and reads the tokens of the answer.
Future<OAuthTokens> _tokenRequest(
  http.Client client,
  Uri tokenEndpoint,
  Map<String, String> form, {
  String? previousRefreshToken,
}) async {
  final response = await client
      .post(tokenEndpoint, headers: {'Accept': 'application/json'}, body: form)
      .timeout(const Duration(seconds: 30));
  return OAuthTokens.fromResponse(
    _answerOf(response),
    DateTime.now(),
    previousRefreshToken: previousRefreshToken,
  );
}

/// The JSON of an answer of the authorization server, or the error it tells as exception.
Map<String, dynamic> _answerOf(http.Response response) {
  Object? json;
  try {
    json = jsonDecode(utf8.decode(response.bodyBytes));
  } on FormatException {
    json = null;
  }
  if (json is Map<String, dynamic>) {
    final error = json['error'];
    if (error is String) {
      final description = json['error_description'];
      throw OAuthException(error, description is String ? description : null);
    }
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return json;
    }
  }
  throw OAuthException(
    'http_${response.statusCode}',
    'The application answered signing in with an error (HTTP ${response.statusCode}).',
  );
}

/// Signs a person in at the authorization server of an application: as a public client, with the
/// authorization code flow and PKCE.
class OAuthClient {
  OAuthClient(this.server, {http.Client? httpClient}) : _http = httpClient ?? http.Client();

  final OAuthServer server;

  final http.Client _http;

  /// Registers this program as a client that comes back to [redirectUri] (RFC 7591), and answers
  /// the client ID. It is kept for the server: registering is needed once only.
  Future<String> register({required Uri redirectUri, String clientName = 'ScanMe'}) async {
    final endpoint = server.registrationEndpoint;
    if (endpoint == null) {
      throw OAuthException('registration_not_supported', 'The application does not let ScanMe sign in.');
    }
    final response = await _http
        .post(
          endpoint,
          headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
          body: jsonEncode({
            'client_name': clientName,
            'redirect_uris': [redirectUri.toString()],
            'grant_types': ['authorization_code', 'refresh_token'],
            'response_types': ['code'],
            'token_endpoint_auth_method': 'none',
          }),
        )
        .timeout(const Duration(seconds: 30));
    final clientId = _answerOf(response)['client_id'];
    if (clientId is! String || clientId.isEmpty) {
      throw OAuthException('invalid_response', 'The application has not registered ScanMe.');
    }
    return clientId;
  }

  /// The address to send the browser to.
  Uri authorizationUri({
    required String clientId,
    required Uri redirectUri,
    required Pkce pkce,
    required String state,
    String scope = scanInboxScope,
  }) => server.authorizationEndpoint.replace(
    queryParameters: {
      ...server.authorizationEndpoint.queryParameters,
      'response_type': 'code',
      'client_id': clientId,
      'redirect_uri': redirectUri.toString(),
      'scope': scope,
      'state': state,
      'code_challenge': pkce.challenge,
      'code_challenge_method': Pkce.method,
      'resource': server.resource,
    },
  );

  /// Lets the person sign in in the browser and answers the tokens.
  ///
  /// [openBrowser] shows the page at the address it is given. The person has [timeout] to sign
  /// in; completing [cancel] gives the sign-in up before. Throws an [OAuthException] if the person refuses, takes too long, or the server does.
  Future<OAuthTokens> authorize({
    required String clientId,
    required Future<void> Function(Uri uri) openBrowser,
    RedirectStrategy redirect = const LoopbackRedirect(),
    String scope = scanInboxScope,
    Duration timeout = const Duration(minutes: 5),
    Future<void>? cancel,
  }) async {
    final listener = await redirect.listen();
    // Giving up ends the waiting for the browser.
    cancel?.then((_) => listener.close());
    try {
      final pkce = Pkce.generate();
      final state = randomToken(16);
      await openBrowser(
        authorizationUri(
          clientId: clientId,
          redirectUri: listener.redirectUri,
          pkce: pkce,
          state: state,
          scope: scope,
        ),
      );
      final answer = (await listener.redirected.timeout(
        timeout,
        onTimeout: () => throw OAuthException('timeout', 'Signing in took too long.'),
      )).queryParameters;

      final error = answer['error'];
      if (error != null) {
        throw OAuthException(
          error,
          answer['error_description'] ?? (error == 'access_denied' ? 'Signing in was refused.' : null),
        );
      }
      final code = answer['code'];
      if (code == null || answer['state'] != state) {
        throw OAuthException(
          'invalid_response',
          'The answer of the browser does not belong to this sign-in.',
        );
      }
      return await exchange(clientId: clientId, code: code, redirectUri: listener.redirectUri, pkce: pkce);
    } finally {
      await listener.close();
    }
  }

  /// Turns the [code] the browser came back with into tokens.
  Future<OAuthTokens> exchange({
    required String clientId,
    required String code,
    required Uri redirectUri,
    required Pkce pkce,
  }) => _tokenRequest(_http, server.tokenEndpoint, {
    'grant_type': 'authorization_code',
    'code': code,
    'redirect_uri': redirectUri.toString(),
    'client_id': clientId,
    'code_verifier': pkce.verifier,
    'resource': server.resource,
  });

  /// Releases the connections to the server.
  void close() => _http.close();
}

/// The tokens of a person who signed in, renewed when they run out.
///
/// A refresh token can be spent once only. So one renewal runs at a time, and whoever asks
/// meanwhile gets its result.
class OAuthCredentials implements InboxCredentials {
  OAuthCredentials({
    required this.tokenEndpoint,
    required this.resource,
    required this.clientId,
    required this._tokens,
    this.onChanged,
    http.Client? httpClient,
    DateTime Function()? clock,
  }) : _http = httpClient,
       _clock = clock ?? DateTime.now;

  final Uri tokenEndpoint;

  /// What the tokens are made out for.
  final String resource;

  final String clientId;

  /// Called with the new tokens after every renewal. They must be stored before anything else:
  /// the refresh token used so far is spent.
  final Future<void> Function(OAuthTokens tokens)? onChanged;

  final http.Client? _http;
  final DateTime Function() _clock;

  OAuthTokens _tokens;
  Future<OAuthTokens>? _renewing;

  /// The tokens in use.
  OAuthTokens get tokens => _tokens;

  @override
  Future<String> token() async {
    if (_tokens.expired(_clock()) && _tokens.refreshToken != null) {
      try {
        return (await _renew()).accessToken;
      } on OAuthException catch (error) {
        if (!error.needsSignIn) {
          rethrow;
        }
        // The application refuses the old token and the caller learns it from that.
      }
    }
    return _tokens.accessToken;
  }

  @override
  Future<String?> renew(String rejected) async {
    if (_tokens.accessToken != rejected) {
      // Somebody else has renewed the token meanwhile.
      return _tokens.accessToken;
    }
    if (_tokens.refreshToken == null) {
      return null;
    }
    try {
      return (await _renew()).accessToken;
    } on OAuthException catch (error) {
      if (error.needsSignIn) {
        return null;
      }
      rethrow;
    }
  }

  Future<OAuthTokens> _renew() => _renewing ??= _refresh().whenComplete(() => _renewing = null);

  Future<OAuthTokens> _refresh() async {
    final refreshToken = _tokens.refreshToken!;
    final client = _http ?? http.Client();
    try {
      final OAuthTokens renewed;
      try {
        renewed = await _tokenRequest(client, tokenEndpoint, {
          'grant_type': 'refresh_token',
          'refresh_token': refreshToken,
          'client_id': clientId,
          'resource': resource,
        }, previousRefreshToken: refreshToken);
      } on OAuthException catch (error) {
        if (error.needsSignIn) {
          // The refresh token is spent or revoked: do not show it again.
          _tokens = OAuthTokens(accessToken: _tokens.accessToken, expiresAt: _tokens.expiresAt);
          await onChanged?.call(_tokens);
        }
        rethrow;
      }
      _tokens = renewed;
      await onChanged?.call(renewed);
      return renewed;
    } finally {
      if (_http == null) {
        client.close();
      }
    }
  }
}
