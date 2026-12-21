import 'dart:convert';

import 'package:http/http.dart' as http;

import '../output/scan_files.dart';
import 'destination.dart';
import 'http_support.dart';

/// A folder of a server that speaks WebDAV: Nextcloud, ownCloud, a NAS, many online disks.
class WebDavKind extends DestinationKind {
  const WebDavKind([this._newClient = http.Client.new]);

  final ClientFactory _newClient;

  @override
  String get id => 'webdav';

  @override
  String get label => 'WebDAV';

  @override
  String get description => 'Nextcloud, ownCloud, a NAS and many online disks';

  @override
  List<DestinationField> get fields => const [
    DestinationField(
      'url',
      'Address of the folder',
      type: FieldType.url,
      hint: 'https://cloud.example.com/remote.php/dav/files/me/Scans',
      helper:
          'Nextcloud: the address of the server, then /remote.php/dav/files/, your user name and the folder. '
          'A folder that is not there yet is made. The text of a connect code can be pasted here as well.',
    ),
    DestinationField('user', 'User name', optional: true),
    DestinationField(
      'password',
      'Password',
      type: FieldType.secret,
      optional: true,
      helper: 'Best an app password made for ScanMe in the settings of the server.',
    ),
  ];

  @override
  bool get canCheck => true;

  /// The folder of a Nextcloud account the scans go to as long as the user names no other.
  static const nextcloudFolder = 'Scans';

  @override
  bool isLink(String text) => NextcloudLogin.parse(text) != null || DavLink.parse(text) != null;

  /// Turns the login link of Nextcloud into the address of a folder of that account.
  ///
  /// The files of an account are found under its user ID, which may differ from the name the
  /// user signs in with (an e-mail address, say). The server is asked for it, which shows at the
  /// same time whether it accepts the password.
  @override
  Future<Map<String, String>> settingsOfLink(String link) {
    final folder = DavLink.parse(link);
    if (folder != null) {
      return Future.value({
        'url': '${folder.address}',
        if (folder.user.isNotEmpty) 'user': folder.user,
        if (folder.password.isNotEmpty) 'password': folder.password,
        if (folder.name.isNotEmpty) DestinationKind.nameOfLink: folder.name,
      });
    }
    final login = NextcloudLogin.parse(link);
    if (login == null) {
      throw const DeliveryException('That is no link to a WebDAV folder and no login link of Nextcloud.');
    }
    final server = asFolder(login.server);
    return withClient(_newClient, (client) async {
      final response = await sendBytes(
        client,
        'GET',
        server.resolve('ocs/v2.php/cloud/user?format=json'),
        headers: {
          'Authorization': basicAuthorization(login.user, login.password),
          'OCS-APIRequest': 'true',
          'Accept': 'application/json',
        },
        timeout: askTimeout,
      );
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw const DeliveryException(
          'Nextcloud does not accept the app password of the code. Create a new one.',
        );
      }
      var id = login.user;
      if (response.statusCode == 200) {
        try {
          final json = jsonDecode(utf8.decode(response.bodyBytes));
          final found = ((json as Map)['ocs'] as Map)['data']['id'];
          if (found is String && found.isNotEmpty) {
            id = found;
          }
        } on Object {
          // The name the user signs in with is the user ID on most servers.
        }
      }
      return {
        'url': '${server}remote.php/dav/files/${Uri.encodeComponent(id)}/$nextcloudFolder',
        'user': login.user,
        'password': login.password,
      };
    });
  }

  /// The same folder under the same user name. The addresses are compared as they are used, not
  /// as they are written: `https` where no scheme is given, and a slash at the end or none.
  @override
  bool isSamePlace(Destination destination, Map<String, String> settings) {
    final folder = _folderOrNull(destination['url']);
    return folder != null &&
        folder == _folderOrNull(settings['url'] ?? '') &&
        destination['user'] == (settings['user'] ?? '').trim();
  }

  /// The address of the folder that [typed] means, `null` if it is no address of a server.
  static Uri? _folderOrNull(String typed) {
    final address = addressOrNull(typed);
    return address == null ? null : asFolder(address);
  }

  @override
  String placeOf(Destination destination) {
    final uri = addressOrNull(destination['url']);
    return uri == null ? destination['url'] : '${uri.host}${Uri.decodeFull(uri.path)}';
  }

  Map<String, String> _headers(Destination destination) {
    final user = destination['user'];
    return {if (user.isNotEmpty) 'Authorization': basicAuthorization(user, destination['password'])};
  }

  @override
  Future<String> deliver(
    Destination destination,
    List<ScanFile> files, {
    DeliveryProgress? onProgress,
    Remember? remember,
  }) {
    final folder = asFolder(serverAddress(destination['url']));
    final headers = _headers(destination);
    return withClient(_newClient, (client) async {
      final names = <String>[];
      var folderMade = false;
      for (final file in files) {
        var name = file.name;
        for (var attempt = 1; ; attempt++) {
          final response = await sendBytes(
            client,
            'PUT',
            folder.resolve(Uri.encodeComponent(name)),
            // A file of that name that is there already is not written over.
            headers: {...headers, 'Content-Type': file.mimeType, 'If-None-Match': '*'},
            body: file.bytes,
          );
          final code = response.statusCode;
          if (code == 200 || code == 201 || code == 204) {
            break;
          }
          if (code == 412 && attempt < 20) {
            name = numbered(file.name, attempt + 1);
            continue;
          }
          if ((code == 404 || code == 409) && !folderMade) {
            // The folder is missing.
            folderMade = true;
            await _makeFolder(client, folder, headers);
            attempt--;
            continue;
          }
          throw refused(response);
        }
        names.add(name);
        onProgress?.call(names.length);
      }
      return delivered(names, 'in ${placeOf(destination)}');
    });
  }

  /// Makes the folder and those above it that are missing.
  Future<void> _makeFolder(http.Client client, Uri folder, Map<String, String> headers) async {
    final response = await sendBytes(client, 'MKCOL', folder, headers: headers, timeout: askTimeout);
    final code = response.statusCode;
    if (code == 201 || code == 405) {
      // Made, or there already.
      return;
    }
    final segments = folder.pathSegments.where((segment) => segment.isNotEmpty).toList();
    if (code == 409 && segments.length > 1) {
      // The folder above is missing as well.
      await _makeFolder(client, folder.resolve('../'), headers);
      final again = await sendBytes(client, 'MKCOL', folder, headers: headers, timeout: askTimeout);
      if (again.statusCode == 201 || again.statusCode == 405) {
        return;
      }
      throw refused(again, detail: 'The folder could not be made.');
    }
    throw refused(response, detail: 'The folder could not be made.');
  }

  @override
  Future<String> check(Destination destination, {Remember? remember}) {
    final folder = asFolder(serverAddress(destination['url']));
    return withClient(_newClient, (client) async {
      final response = await sendBytes(
        client,
        'PROPFIND',
        folder,
        headers: {..._headers(destination), 'Depth': '0'},
        timeout: askTimeout,
      );
      return switch (response.statusCode) {
        207 || 200 => 'The folder is there.',
        404 => 'The server answers. The folder is not there yet; it is made with the first scan.',
        405 || 501 => throw const DeliveryException('The server at that address does not speak WebDAV.'),
        _ => throw refused(response),
      };
    });
  }
}

/// What the QR code says that Nextcloud shows for an app password ("Show QR code for mobile
/// apps"): `nc://login/user:<name>&password:<app password>&server:<address>`.
class NextcloudLogin {
  const NextcloudLogin({required this.user, required this.password, required this.server});

  /// The name the user signs in with.
  final String user;

  /// The app password.
  final String password;

  /// The address of the server, with the directory Nextcloud is installed in.
  final Uri server;

  static final _link = RegExp(r'^nc://login/user:(.*)&password:(.*)&server:(.*)$', caseSensitive: false);

  /// Reads a login link, `null` if [text] is none.
  static NextcloudLogin? parse(String text) {
    final match = _link.firstMatch(text.trim());
    if (match == null) {
      return null;
    }
    final server = Uri.tryParse(match.group(3)!.trim());
    if (server == null || server.host.isEmpty || (server.scheme != 'https' && server.scheme != 'http')) {
      return null;
    }
    final user = match.group(1)!;
    final password = match.group(2)!;
    if (user.isEmpty || password.isEmpty) {
      return null;
    }
    return NextcloudLogin(user: user, password: password, server: server);
  }
}

/// The address of a WebDAV folder with the name and the password to sign in with, in one line:
/// `davs://<name>:<password>@<server>/<folder>/#<what to call it>`.
///
/// `dav` and `davs` are what the file managers of Linux desktops call WebDAV over HTTP and over
/// HTTPS; `webdav` and `webdavs` mean the same. An application shows such a line as QR code to
/// connect a device to a folder of its own, with a password made for that device. The name and
/// the password are written as in any address, with `%` before what has a meaning in one.
class DavLink {
  const DavLink({required this.address, this.user = '', this.password = '', this.name = ''});

  /// The address of the folder, with `http` or `https`.
  final Uri address;

  /// The name to sign in with, empty if the link has none.
  final String user;

  /// The password, empty if the link has none.
  final String password;

  /// What the application calls the folder, empty if the link does not say.
  final String name;

  static const _schemes = {'dav': 'http', 'webdav': 'http', 'davs': 'https', 'webdavs': 'https'};

  /// Reads a link, `null` if [text] is none.
  static DavLink? parse(String text) {
    final Uri link;
    try {
      link = Uri.parse(text.trim());
    } on FormatException {
      return null;
    }
    final scheme = _schemes[link.scheme];
    if (scheme == null || link.host.isEmpty) {
      return null;
    }
    final String user, password, name;
    try {
      final at = link.userInfo.indexOf(':');
      user = Uri.decodeComponent(at < 0 ? link.userInfo : link.userInfo.substring(0, at));
      password = at < 0 ? '' : Uri.decodeComponent(link.userInfo.substring(at + 1));
      name = Uri.decodeComponent(link.fragment);
    } on ArgumentError {
      return null;
    }
    return DavLink(
      address: Uri(
        scheme: scheme,
        host: link.host,
        port: link.hasPort ? link.port : null,
        path: link.path.isEmpty ? '/' : link.path,
        query: link.hasQuery ? link.query : null,
      ),
      user: user,
      password: password,
      name: name,
    );
  }
}
