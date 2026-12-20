import 'dart:io';

/// The last segment of the path of every endpoint.
const endpointName = 'scan';

/// The endpoint of the scan inbox that a person means by the address [typed].
///
/// `host/app`, `https://host/app` and `https://host/app/scan` all mean `https://host/app/scan`.
/// Without a scheme the address is reached over `https`. Plain `http` has to be typed, and is
/// taken only for this machine and for addresses of the local network, see [isLocalHost].
///
/// Throws a [FormatException] with a message for the person if the address cannot be used.
Uri endpointOf(String typed) {
  final text = typed.trim();
  if (text.isEmpty) {
    throw const FormatException('Type in the address of the application.');
  }
  // "host:8080/app" must not be read as an address with the scheme "host".
  final Uri uri;
  try {
    uri = Uri.parse(text.contains('://') ? text : 'https://$text');
  } on FormatException {
    throw const FormatException('This is not an address.');
  }
  if (uri.host.isEmpty) {
    throw const FormatException('The address names no server.');
  }
  if (uri.userInfo.isNotEmpty) {
    throw const FormatException('An address with a user name in it is not taken.');
  }
  switch (uri.scheme) {
    case 'https':
      break;
    case 'http':
      if (!isLocalHost(uri.host)) {
        throw const FormatException(
          'Only an application in the local network can be reached without encryption. '
          'Use https:// for this address.',
        );
      }
    default:
      throw const FormatException('The address must start with https://.');
  }

  final segments = [
    for (final segment in uri.pathSegments)
      if (segment.isNotEmpty) segment,
  ];
  if (segments.lastOrNull != endpointName) {
    segments.add(endpointName);
  }
  return Uri(scheme: uri.scheme, host: uri.host, port: uri.hasPort ? uri.port : null, pathSegments: segments);
}

/// The address of the application an [endpoint] belongs to, as a person reads it: without the
/// scheme `https` and without the `/scan` at the end.
String applicationAddress(Uri endpoint) {
  final segments = endpoint.pathSegments.toList();
  if (segments.lastOrNull == endpointName) {
    segments.removeLast();
  }
  final port = endpoint.hasPort ? ':${endpoint.port}' : '';
  final host = endpoint.host.contains(':') ? '[${endpoint.host}]' : endpoint.host;
  final path = segments.isEmpty ? '' : '/${segments.join('/')}';
  return '${endpoint.scheme == 'https' ? '' : '${endpoint.scheme}://'}$host$port$path';
}

/// Whether [host] is this machine or lies in the local network: `localhost`, a name ending in
/// `.localhost` or `.local`, a loopback address, a private or a link-local address.
bool isLocalHost(String host) {
  final name = host.toLowerCase();
  if (name == 'localhost' || name.endsWith('.localhost') || name.endsWith('.local')) {
    return true;
  }
  final address = InternetAddress.tryParse(name);
  if (address == null) {
    return false;
  }
  if (address.isLoopback || address.isLinkLocal) {
    return true;
  }
  final bytes = address.rawAddress;
  if (address.type == InternetAddressType.IPv4) {
    return bytes[0] == 10 ||
        (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
        (bytes[0] == 192 && bytes[1] == 168);
  }
  // fc00::/7, the unique local addresses.
  return bytes[0] & 0xfe == 0xfc;
}
