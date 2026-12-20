import 'package:http/http.dart' as http;

import '../output/scan_files.dart';
import 'destination.dart';
import 'http_support.dart';

/// Any server that takes a file over HTTP: with PUT under the name of the file, or with POST as
/// a form, the way a browser uploads.
class HttpUploadKind extends DestinationKind {
  const HttpUploadKind([this._newClient = http.Client.new]);

  final ClientFactory _newClient;

  /// What stands for the name of the file in the address.
  static const namePlaceholder = '{name}';

  @override
  String get id => 'http';

  @override
  String get label => 'HTTP upload';

  @override
  String get description => 'Any server that takes a file with PUT or as a form';

  @override
  List<DestinationField> get fields => const [
    DestinationField(
      'url',
      'Address',
      type: FieldType.url,
      hint: 'https://example.com/upload',
      helper: 'With PUT the name of the file is added to the address, or put where {name} stands.',
    ),
    DestinationField(
      'method',
      'How',
      type: FieldType.choice,
      initial: 'put',
      choices: {'put': 'PUT the file', 'post': 'POST a form'},
    ),
    DestinationField(
      'field',
      'Name of the form field',
      optional: true,
      hint: 'file',
      helper: 'Only for a form. "file" if left empty.',
    ),
    DestinationField(
      'authorization',
      'Authorization header',
      type: FieldType.secret,
      optional: true,
      hint: 'Bearer …',
      helper: 'Sent as it is, for a server that asks for a token.',
    ),
  ];

  @override
  String placeOf(Destination destination) {
    final uri = addressOrNull(destination['url']);
    return uri == null ? destination['url'] : '${uri.host}${uri.path}';
  }

  /// The address a file with that name is put to.
  static Uri addressOf(String typed, String name) {
    final encoded = Uri.encodeComponent(name);
    if (typed.contains(namePlaceholder)) {
      return serverAddress(typed.replaceAll(namePlaceholder, encoded));
    }
    return asFolder(serverAddress(typed)).resolve(encoded);
  }

  @override
  Future<String> deliver(
    Destination destination,
    List<ScanFile> files, {
    DeliveryProgress? onProgress,
    Remember? remember,
  }) {
    final typed = destination['url'];
    final authorization = destination['authorization'];
    final headers = {if (authorization.isNotEmpty) 'Authorization': authorization};
    final asForm = destination['method'] == 'post';
    final field = destination['field'].isEmpty ? 'file' : destination['field'];
    return withClient(_newClient, (client) async {
      var sent = 0;
      for (final file in files) {
        final http.Response response;
        if (asForm) {
          final request =
              http.MultipartRequest(
                  'POST',
                  typed.contains(namePlaceholder) ? addressOf(typed, file.name) : serverAddress(typed),
                )
                ..headers.addAll(headers)
                ..files.add(http.MultipartFile.fromBytes(field, file.bytes, filename: file.name));
          response = await http.Response.fromStream(await client.send(request).timeout(sendTimeout))
              .timeout(sendTimeout);
        } else {
          response = await sendBytes(
            client,
            'PUT',
            addressOf(typed, file.name),
            headers: {...headers, 'Content-Type': file.mimeType},
            body: file.bytes,
          );
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw refused(response);
        }
        onProgress?.call(++sent);
      }
      return delivered([for (final file in files) file.name], 'at ${placeOf(destination)}');
    });
  }
}
