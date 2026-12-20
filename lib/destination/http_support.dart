import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'destination.dart';

/// Makes the client a destination talks to its server with.
typedef ClientFactory = http.Client Function();

/// How long a server may take for one file.
const sendTimeout = Duration(minutes: 3);

/// How long a server may take to answer a question.
const askTimeout = Duration(seconds: 20);

/// The address a user typed, `https` being meant where no scheme is given.
///
/// Throws a [DeliveryException] if that is no address of a server.
Uri serverAddress(String typed) {
  var text = typed.trim();
  if (!text.contains('://')) {
    text = 'https://$text';
  }
  final uri = Uri.tryParse(text);
  if (uri == null || uri.host.isEmpty || (uri.scheme != 'https' && uri.scheme != 'http')) {
    throw DeliveryException('"$typed" is no address of a server.');
  }
  return uri;
}

/// The address a user typed if it is one of a server, else `null`.
Uri? addressOrNull(String typed) {
  try {
    return serverAddress(typed);
  } on DeliveryException {
    return null;
  }
}

/// [uri] as the address of a folder: its path ends with a slash.
Uri asFolder(Uri uri) => uri.path.endsWith('/') ? uri : uri.replace(path: '${uri.path}/');

/// The header that signs in with a user name and a password.
String basicAuthorization(String user, String password) =>
    'Basic ${base64.encode(utf8.encode('$user:$password'))}';

/// Runs [talk] with a new client and turns what goes wrong on the way to the server into a
/// [DeliveryException] with words for the user.
Future<T> withClient<T>(ClientFactory newClient, Future<T> Function(http.Client client) talk) async {
  final client = newClient();
  try {
    return await talk(client);
  } on TimeoutException {
    throw const DeliveryException('The server does not answer.');
  } on HandshakeException {
    throw const DeliveryException('No secure connection to the server could be set up.');
  } on TlsException {
    throw const DeliveryException('No secure connection to the server could be set up.');
  } on SocketException {
    throw const DeliveryException('The server cannot be reached. Check the address and the network.');
  } on http.ClientException {
    throw const DeliveryException('The server cannot be reached. Check the address and the network.');
  } finally {
    client.close();
  }
}

/// Sends a request with a body of bytes and answers the whole response.
Future<http.Response> sendBytes(
  http.Client client,
  String method,
  Uri uri, {
  Map<String, String> headers = const {},
  List<int>? body,
  Duration timeout = sendTimeout,
}) async {
  final request = http.Request(method, uri)..headers.addAll(headers);
  if (body != null) {
    request.bodyBytes = body;
  }
  return http.Response.fromStream(await client.send(request).timeout(timeout)).timeout(timeout);
}

/// What a server said when it refused, in words for the user.
DeliveryException refused(http.Response response, {String? detail}) {
  final code = response.statusCode;
  final text = switch (code) {
    401 => 'The server does not accept the sign-in. Check the user name and the password or token.',
    403 => 'The server does not allow that with this sign-in.',
    404 => 'The server does not know that address.',
    413 => 'The file is too large for the server.',
    507 => 'The server has no room left.',
    _ => 'The server refused (status $code).',
  };
  final more = detail ?? _shortBody(response);
  return DeliveryException(more == null ? text : '$text $more');
}

String? _shortBody(http.Response response) {
  final type = response.headers['content-type'] ?? '';
  if (!type.contains('json') && !type.contains('text/plain')) {
    return null;
  }
  final body = response.body.trim();
  if (body.isEmpty) {
    return null;
  }
  return body.length > 200 ? '${body.substring(0, 200)}…' : body;
}
