import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:scanme/inbox/oauth.dart';

/// An authorization server as the application has it, on this machine.
class FakeServer {
  FakeServer(this._server, {this.metadataInsideContext = true}) {
    _server.listen(_handle);
  }

  static Future<FakeServer> start({bool metadataInsideContext = true}) async => FakeServer(
    await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    metadataInsideContext: metadataInsideContext,
  );

  final HttpServer _server;

  /// Whether the metadata is served inside the context path, or at the root as RFC 8414 says.
  final bool metadataInsideContext;

  final requests = <String>[];
  Map<String, dynamic>? registration;
  final tokenRequests = <Map<String, String>>[];

  /// The refresh token that is good at the moment.
  String refreshToken = 'refresh-1';
  int _generation = 1;
  Map<String, String>? _authorization;

  /// How long the token endpoint takes to answer.
  Duration tokenDelay = Duration.zero;

  /// Whether the person says no in the browser.
  bool deny = false;

  String get origin => 'http://127.0.0.1:${_server.port}';
  String get issuer => '$origin/app';
  String get resource => '$issuer/scan';
  Uri get resourceMetadata => Uri.parse('$issuer/.well-known/oauth-protected-resource/scan');
  Uri get tokenEndpoint => Uri.parse('$issuer/oauth/token');

  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final path = request.uri.path;
    requests.add('${request.method} $path');
    final response = request.response;

    void json(Object body, [int status = 200]) {
      response.statusCode = status;
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode(body));
    }

    final metadataPath = metadataInsideContext
        ? '/app/.well-known/oauth-authorization-server'
        : '/.well-known/oauth-authorization-server/app';

    if (path == '/app/.well-known/oauth-protected-resource/scan') {
      json({
        'resource': resource,
        'authorization_servers': [issuer],
        'scopes_supported': ['scan-inbox:submit'],
      });
    } else if (path == metadataPath) {
      json({
        'issuer': issuer,
        'authorization_endpoint': '$issuer/oauth/authorize',
        'token_endpoint': '$issuer/oauth/token',
        'registration_endpoint': '$issuer/oauth/register',
        'code_challenge_methods_supported': ['S256'],
      });
    } else if (path == '/app/oauth/register' && request.method == 'POST') {
      registration = jsonDecode(await utf8.decodeStream(request)) as Map<String, dynamic>;
      json({'client_id': 'client-1', ...registration!}, 201);
    } else if (path == '/app/oauth/authorize') {
      final query = request.uri.queryParameters;
      _authorization = query;
      final back = Uri.parse(query['redirect_uri']!).replace(
        queryParameters: deny
            ? {'error': 'access_denied', 'state': query['state']!}
            : {'code': 'code-1', 'state': query['state']!},
      );
      response.statusCode = HttpStatus.found;
      response.headers.set('Location', back.toString());
    } else if (path == '/app/oauth/token' && request.method == 'POST') {
      final form = Uri.splitQueryString(await utf8.decodeStream(request));
      tokenRequests.add(form);
      await Future<void>.delayed(tokenDelay);
      json(_token(form) ?? {'error': 'invalid_grant', 'error_description': 'Not good any more.'}, _status);
    } else {
      response.statusCode = HttpStatus.notFound;
    }
    await response.close();
  }

  int _status = 200;

  Map<String, dynamic>? _token(Map<String, String> form) {
    _status = 400;
    if (form['client_id'] != 'client-1' || form['resource'] != resource) {
      return null;
    }
    switch (form['grant_type']) {
      case 'authorization_code':
        final asked = _authorization;
        final challenge = base64Url.encode(sha256.convert(ascii.encode(form['code_verifier'] ?? '')).bytes);
        if (asked == null ||
            form['code'] != 'code-1' ||
            form['redirect_uri'] != asked['redirect_uri'] ||
            challenge.replaceAll('=', '') != asked['code_challenge']) {
          return null;
        }
      case 'refresh_token':
        // A refresh token is good once.
        if (form['refresh_token'] != refreshToken) {
          return null;
        }
        _generation++;
        refreshToken = 'refresh-$_generation';
      default:
        return null;
    }
    _status = 200;
    return {
      'access_token': 'tloat_$_generation',
      'token_type': 'Bearer',
      'expires_in': 3600,
      'refresh_token': refreshToken,
      'scope': 'scan-inbox:submit',
    };
  }
}

/// What a browser does with the address it is given: follows the redirects to the end.
Future<void> _browser(Uri uri) async {
  final client = http.Client();
  try {
    final response = await client.get(uri);
    expect(response.statusCode, 200);
    expect(response.body, contains('ScanMe'));
  } finally {
    client.close();
  }
}

FakeServer? _started;

/// The server of the running test.
FakeServer get server => _started!;

set server(FakeServer value) => _started = value;

void main() {
  tearDown(() async {
    await _started?.close();
    _started = null;
  });

  group('discovery', () {
    test('finds the authorization server inside the context path of the application', () async {
      server = await FakeServer.start();

      final found = await OAuthServer.discover(server.resourceMetadata);

      expect(found.resource, server.resource);
      expect(found.issuer.toString(), server.issuer);
      expect(found.authorizationEndpoint.toString(), '${server.issuer}/oauth/authorize');
      expect(found.tokenEndpoint, server.tokenEndpoint);
      expect(found.registrationEndpoint.toString(), '${server.issuer}/oauth/register');
      expect(server.requests, [
        'GET /app/.well-known/oauth-protected-resource/scan',
        'GET /app/.well-known/oauth-authorization-server',
      ]);
    });

    test('falls back to the place RFC 8414 names', () async {
      server = await FakeServer.start(metadataInsideContext: false);

      final found = await OAuthServer.discover(server.resourceMetadata);

      expect(found.tokenEndpoint, server.tokenEndpoint);
      expect(server.requests, [
        'GET /app/.well-known/oauth-protected-resource/scan',
        'GET /app/.well-known/oauth-authorization-server',
        'GET /.well-known/oauth-authorization-server/app',
      ]);
    });

    test('names the places of the metadata', () {
      expect(OAuthServer.metadataLocations(Uri.parse('https://host.example/app')).map((u) => u.toString()), [
        'https://host.example/app/.well-known/oauth-authorization-server',
        'https://host.example/.well-known/oauth-authorization-server/app',
      ]);
      expect(
        OAuthServer.metadataLocations(Uri.parse('https://host.example:8443/')).map((u) => u.toString()),
        ['https://host.example:8443/.well-known/oauth-authorization-server'],
      );
    });

    test('reports an application that does not say how to sign in', () async {
      server = await FakeServer.start();
      await expectLater(
        OAuthServer.discover(Uri.parse('${server.issuer}/nothing')),
        throwsA(isA<OAuthException>().having((e) => e.error, 'error', 'invalid_metadata')),
      );
    });
  });

  test('makes the challenge of the verifier as RFC 7636 shows it', () {
    // The example of RFC 7636, appendix B.
    expect(
      Pkce('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk').challenge,
      'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
    );

    final pkce = Pkce.generate();
    expect(pkce.verifier, matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
    expect(Pkce.generate().verifier, isNot(pkce.verifier));
  });

  group('signing in', () {
    test('registers as a public client with the loopback redirect', () async {
      server = await FakeServer.start();
      final client = OAuthClient(await OAuthServer.discover(server.resourceMetadata));
      addTearDown(client.close);

      final clientId = await client.register(redirectUri: const LoopbackRedirect().registeredUri);

      expect(clientId, 'client-1');
      expect(server.registration, {
        'client_name': 'ScanMe',
        'redirect_uris': ['http://127.0.0.1/callback'],
        'grant_types': ['authorization_code', 'refresh_token'],
        'response_types': ['code'],
        'token_endpoint_auth_method': 'none',
      });
    });

    test('gets tokens through the browser and the loopback redirect', () async {
      server = await FakeServer.start();
      final client = OAuthClient(await OAuthServer.discover(server.resourceMetadata));
      addTearDown(client.close);

      late Uri opened;
      final tokens = await client.authorize(
        clientId: 'client-1',
        openBrowser: (uri) {
          opened = uri;
          return _browser(uri);
        },
      );

      expect(tokens.accessToken, 'tloat_1');
      expect(tokens.refreshToken, 'refresh-1');
      expect(tokens.expiresAt!.difference(DateTime.now()).inMinutes, inInclusiveRange(58, 60));

      final asked = opened.queryParameters;
      expect(opened.path, '/app/oauth/authorize');
      expect(asked['response_type'], 'code');
      expect(asked['client_id'], 'client-1');
      expect(asked['scope'], 'scan-inbox:submit');
      expect(asked['resource'], server.resource);
      expect(asked['code_challenge_method'], 'S256');
      expect(asked['code_challenge'], isNotEmpty);
      expect(asked['state'], isNotEmpty);
      // The redirect goes to a port of this machine that was opened for this sign-in.
      final redirect = Uri.parse(asked['redirect_uri']!);
      expect(redirect.scheme, 'http');
      expect(redirect.host, '127.0.0.1');
      expect(redirect.port, greaterThan(0));
      expect(redirect.path, '/callback');

      final exchange = server.tokenRequests.single;
      expect(exchange['grant_type'], 'authorization_code');
      expect(exchange['redirect_uri'], asked['redirect_uri']);
      expect(exchange['resource'], server.resource);
      expect(exchange.containsKey('client_secret'), isFalse);

      // The port is closed again.
      await expectLater(http.get(redirect), throwsA(isA<http.ClientException>()));
    });

    test('reports that the person said no', () async {
      server = await FakeServer.start()
        ..deny = true;
      final client = OAuthClient(await OAuthServer.discover(server.resourceMetadata));
      addTearDown(client.close);

      await expectLater(
        client.authorize(clientId: 'client-1', openBrowser: _browser),
        throwsA(isA<OAuthException>().having((e) => e.error, 'error', 'access_denied')),
      );
      expect(server.tokenRequests, isEmpty);
    });

    test('does not take an answer that belongs to another sign-in', () async {
      server = await FakeServer.start();
      final client = OAuthClient(await OAuthServer.discover(server.resourceMetadata));
      addTearDown(client.close);

      await expectLater(
        client.authorize(
          clientId: 'client-1',
          openBrowser: (uri) => _browser(
            Uri.parse(uri.queryParameters['redirect_uri']!)
                .replace(queryParameters: {'code': 'x', 'state': 'y'}),
          ),
        ),
        throwsA(isA<OAuthException>().having((e) => e.error, 'error', 'invalid_response')),
      );
      expect(server.tokenRequests, isEmpty);
    });

    test('stops waiting for the browser when the sign-in is given up or takes too long', () async {
      server = await FakeServer.start();
      final client = OAuthClient(await OAuthServer.discover(server.resourceMetadata));
      addTearDown(client.close);

      final cancel = Completer<void>();
      final cancelled = client.authorize(
        clientId: 'client-1',
        openBrowser: (_) async {},
        cancel: cancel.future,
      );
      cancel.complete();
      await expectLater(
        cancelled,
        throwsA(isA<OAuthException>().having((e) => e.error, 'error', 'cancelled')),
      );

      await expectLater(
        client.authorize(
          clientId: 'client-1',
          openBrowser: (_) async {},
          timeout: const Duration(milliseconds: 50),
        ),
        throwsA(isA<OAuthException>().having((e) => e.error, 'error', 'timeout')),
      );
    });
  });

  group('renewing', () {
    OAuthCredentials credentials(
      OAuthTokens tokens,
      List<OAuthTokens> stored, {
      DateTime Function()? clock,
    }) => OAuthCredentials(
      tokenEndpoint: server.tokenEndpoint,
      resource: server.resource,
      clientId: 'client-1',
      tokens: tokens,
      onChanged: (tokens) async => stored.add(tokens),
      clock: clock,
    );

    test('uses the token as long as it is good', () async {
      server = await FakeServer.start();
      final stored = <OAuthTokens>[];
      final oauth = credentials(
        OAuthTokens(
          accessToken: 'tloat_1',
          refreshToken: 'refresh-1',
          expiresAt: DateTime.now().add(const Duration(minutes: 30)),
        ),
        stored,
      );

      expect(await oauth.token(), 'tloat_1');
      expect(server.tokenRequests, isEmpty);
      expect(stored, isEmpty);
    });

    test('renews a token that has run out and stores the next refresh token', () async {
      server = await FakeServer.start();
      final stored = <OAuthTokens>[];
      final oauth = credentials(
        OAuthTokens(
          accessToken: 'tloat_1',
          refreshToken: 'refresh-1',
          expiresAt: DateTime.now().subtract(const Duration(seconds: 1)),
        ),
        stored,
      );

      expect(await oauth.token(), 'tloat_2');
      expect(server.tokenRequests.single, {
        'grant_type': 'refresh_token',
        'refresh_token': 'refresh-1',
        'client_id': 'client-1',
        'resource': server.resource,
      });
      expect(stored.single.accessToken, 'tloat_2');
      expect(stored.single.refreshToken, 'refresh-2');

      // The next renewal spends the new refresh token.
      expect(await oauth.renew('tloat_2'), 'tloat_3');
      expect(server.tokenRequests.last['refresh_token'], 'refresh-2');
      expect(stored.last.refreshToken, 'refresh-3');
    });

    test('spends a refresh token once although several requests ask at the same time', () async {
      server = await FakeServer.start()
        ..tokenDelay = const Duration(milliseconds: 100);
      final stored = <OAuthTokens>[];
      final oauth = credentials(OAuthTokens(accessToken: 'tloat_1', refreshToken: 'refresh-1'), stored);

      final renewed = await Future.wait([
        oauth.renew('tloat_1'),
        oauth.renew('tloat_1'),
        oauth.renew('tloat_1'),
      ]);

      expect(renewed, ['tloat_2', 'tloat_2', 'tloat_2']);
      expect(server.tokenRequests, hasLength(1));
      expect(stored, hasLength(1));

      // Who was refused with the old token after the renewal gets the new one without asking.
      expect(await oauth.renew('tloat_1'), 'tloat_2');
      expect(server.tokenRequests, hasLength(1));
    });

    test('tells that the person must sign in again when the refresh token is not good', () async {
      server = await FakeServer.start();
      final stored = <OAuthTokens>[];
      final oauth = credentials(
        OAuthTokens(
          accessToken: 'tloat_1',
          refreshToken: 'spent',
          expiresAt: DateTime.now().subtract(const Duration(seconds: 1)),
        ),
        stored,
      );

      expect(await oauth.renew('tloat_1'), isNull);
      // The refresh token is not shown again.
      expect(stored.single.refreshToken, isNull);
      expect(await oauth.token(), 'tloat_1');
      expect(await oauth.renew('tloat_1'), isNull);
      expect(server.tokenRequests, hasLength(1));
    });

    test('keeps the refresh token if the application cannot be reached', () async {
      server = await FakeServer.start();
      final stored = <OAuthTokens>[];
      final oauth = credentials(OAuthTokens(accessToken: 'tloat_1', refreshToken: 'refresh-1'), stored);
      await server.close();

      await expectLater(oauth.renew('tloat_1'), throwsA(isA<http.ClientException>()));
      expect(oauth.tokens.refreshToken, 'refresh-1');
      expect(stored, isEmpty);
    });
  });

  test('writes the tokens and reads them again', () {
    final tokens = OAuthTokens(
      accessToken: 'tloat_1',
      refreshToken: 'refresh-1',
      expiresAt: DateTime.utc(2026, 12, 20, 14, 3),
    );
    final read = OAuthTokens.fromJson(jsonDecode(jsonEncode(tokens.toJson())) as Map<String, dynamic>);

    expect(read.accessToken, 'tloat_1');
    expect(read.refreshToken, 'refresh-1');
    expect(read.expiresAt, DateTime.utc(2026, 12, 20, 14, 3));
    expect(read.expired(DateTime.utc(2026, 12, 20, 14, 2)), isFalse);
    expect(read.expired(DateTime.utc(2026, 12, 20, 14, 2, 45)), isTrue);
    expect(OAuthTokens(accessToken: 'a').expired(DateTime.utc(2030)), isFalse);
  });
}
