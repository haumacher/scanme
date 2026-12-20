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
          'A folder that is not there yet is made.',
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
