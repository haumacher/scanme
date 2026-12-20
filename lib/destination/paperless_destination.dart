import 'dart:convert';

import 'package:http/http.dart' as http;

import '../output/scan_files.dart';
import 'destination.dart';
import 'http_support.dart';

/// The document archive Paperless-ngx, which reads a scan in and files it.
class PaperlessKind extends DestinationKind {
  const PaperlessKind([this._newClient = http.Client.new]);

  final ClientFactory _newClient;

  @override
  String get id => 'paperless';

  @override
  String get label => 'Paperless-ngx';

  @override
  String get description => 'The document archive Paperless-ngx';

  @override
  List<DestinationField> get fields => const [
    DestinationField(
      'url',
      'Address of Paperless',
      type: FieldType.url,
      hint: 'https://paperless.example.com',
    ),
    DestinationField(
      'token',
      'Token',
      type: FieldType.secret,
      helper: 'Shown in Paperless under "My Profile" as API auth token.',
    ),
  ];

  @override
  bool get canCheck => true;

  @override
  String placeOf(Destination destination) => addressOrNull(destination['url'])?.host ?? destination['url'];

  Uri _api(Destination destination, String path) => asFolder(serverAddress(destination['url'])).resolve(path);

  Map<String, String> _headers(Destination destination) => {
    'Authorization': 'Token ${destination['token']}',
    'Accept': 'application/json',
  };

  @override
  Future<String> deliver(
    Destination destination,
    List<ScanFile> files, {
    DeliveryProgress? onProgress,
    Remember? remember,
  }) {
    final uri = _api(destination, 'api/documents/post_document/');
    return withClient(_newClient, (client) async {
      var sent = 0;
      for (final file in files) {
        final dot = file.name.lastIndexOf('.');
        final request = http.MultipartRequest('POST', uri)
          ..headers.addAll(_headers(destination))
          ..fields['title'] = dot > 0 ? file.name.substring(0, dot) : file.name
          ..files.add(http.MultipartFile.fromBytes('document', file.bytes, filename: file.name));
        final response = await http.Response.fromStream(await client.send(request).timeout(sendTimeout))
            .timeout(sendTimeout);
        if (response.statusCode != 200) {
          throw refused(response, detail: _reason(response));
        }
        onProgress?.call(++sent);
      }
      final name = placeOf(destination);
      return files.length == 1
          ? 'Paperless at $name reads ${files.single.name} in.'
          : 'Paperless at $name reads ${files.length} files in.';
    });
  }

  /// What Paperless says about a document it does not take.
  static String? _reason(http.Response response) {
    try {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      if (json is Map) {
        final texts = [
          for (final value in json.values)
            if (value is List) ...value.map((each) => '$each') else '$value',
        ];
        return texts.isEmpty ? null : texts.join(' ');
      }
    } on FormatException {
      // No JSON: the status has to do.
    }
    return null;
  }

  @override
  Future<String> check(Destination destination, {Remember? remember}) {
    return withClient(_newClient, (client) async {
      final response = await sendBytes(
        client,
        'GET',
        _api(destination, 'api/documents/?page_size=1'),
        headers: _headers(destination),
        timeout: askTimeout,
      );
      return switch (response.statusCode) {
        200 => 'Paperless accepts the token.',
        // The token is known, but its user may not look at documents. Adding may still be allowed.
        403 => 'Paperless knows the token. Whether it may add documents shows with the first scan.',
        401 => throw const DeliveryException('Paperless does not accept the token.'),
        404 => throw const DeliveryException('There is no Paperless at that address.'),
        _ => throw refused(response),
      };
    });
  }
}
