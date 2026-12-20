import 'endpoint.dart';

/// A link that connects ScanMe to an application without typing:
/// `scanme://connect?url=<endpoint>&token=<personal access token>`.
///
/// The application shows it, also as QR code.
class ConnectLink {
  ConnectLink(this.endpoint, {this.token});

  /// The scheme of a connect link.
  static const scheme = 'scanme';

  /// What a connect link has in the place of the host.
  static const action = 'connect';

  /// The endpoint of the scan inbox of the application.
  final Uri endpoint;

  /// The personal access token to connect with, or `null` if the person has to sign in.
  final String? token;

  /// Whether [text] looks like a connect link at all, whatever is in it.
  static bool looksLikeOne(String text) => text.trim().toLowerCase().startsWith('$scheme:');

  /// Reads a connect link.
  ///
  /// Throws a [FormatException] with a message for the person if [text] is none, or if the
  /// address in it cannot be used, see [endpointOf].
  factory ConnectLink.parse(String text) {
    final Uri uri;
    try {
      uri = Uri.parse(text.trim());
    } on FormatException {
      throw const FormatException('This is not a link of an application.');
    }
    // "scanme:connect?..." and "scanme:///connect?..." are what some senders make of the link.
    final names = [uri.host, ...uri.pathSegments].where((name) => name.isNotEmpty).toList();
    if (uri.scheme != scheme || names.length != 1 || names.single != action) {
      throw const FormatException('This is not a link of an application.');
    }
    final url = uri.queryParameters['url'];
    if (url == null || url.trim().isEmpty) {
      throw const FormatException('The link does not say where the application is.');
    }
    final token = uri.queryParameters['token']?.trim();
    return ConnectLink(endpointOf(url), token: token == null || token.isEmpty ? null : token);
  }

  /// Reads a connect link, or answers `null` if [text] is none that can be used.
  static ConnectLink? tryParse(String text) {
    try {
      return ConnectLink.parse(text);
    } on FormatException {
      return null;
    }
  }

  /// The link as the application writes it.
  Uri toUri() =>
      Uri(scheme: scheme, host: action, queryParameters: {'url': endpoint.toString(), 'token': ?token});
}
