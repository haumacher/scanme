import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../output/scan_files.dart';
import 'destination.dart';
import 'http_support.dart';

/// A bucket of a store that speaks the S3 protocol: Amazon S3, MinIO, Backblaze B2, Cloudflare
/// R2, Wasabi, and Google Cloud Storage with its interoperability keys.
class S3Kind extends DestinationKind {
  const S3Kind([this._newClient = http.Client.new, this._now = DateTime.now]);

  final ClientFactory _newClient;
  final DateTime Function() _now;

  @override
  String get id => 's3';

  @override
  String get label => 'S3 bucket';

  @override
  String get description => 'Amazon S3, MinIO, Backblaze B2, Cloudflare R2, Google Cloud Storage';

  @override
  List<DestinationField> get fields => const [
    DestinationField(
      'endpoint',
      'Address of the store',
      type: FieldType.url,
      optional: true,
      hint: 'https://storage.googleapis.com',
      helper: 'Left empty for Amazon S3.',
    ),
    DestinationField(
      'region',
      'Region',
      initial: 'us-east-1',
      helper: 'For example eu-central-1. "auto" for Cloudflare R2 and Google.',
    ),
    DestinationField('bucket', 'Bucket'),
    DestinationField('prefix', 'Folder in the bucket', optional: true, hint: 'scans'),
    DestinationField('accessKey', 'Access key'),
    DestinationField('secretKey', 'Secret key', type: FieldType.secret),
  ];

  @override
  bool get canCheck => true;

  @override
  String placeOf(Destination destination) {
    final prefix = _prefix(destination);
    return prefix.isEmpty ? destination['bucket'] : '${destination['bucket']}/$prefix';
  }

  static String _prefix(Destination destination) =>
      destination['prefix'].split('/').where((part) => part.isNotEmpty).join('/');

  /// The address of an object of the bucket, or of the bucket itself for an empty [key].
  ///
  /// Amazon wants the bucket in the name of the host; every other store gets it in the path,
  /// which they all understand.
  static Uri addressOf(Destination destination, String key) {
    final bucket = destination['bucket'];
    final path = key.split('/').map(awsEncode).join('/');
    if (destination['endpoint'].isEmpty) {
      return Uri.parse('https://$bucket.s3.${destination['region']}.amazonaws.com/$path');
    }
    final endpoint = asFolder(serverAddress(destination['endpoint']));
    return Uri.parse('${endpoint.toString()}${awsEncode(bucket)}/$path');
  }

  @override
  Future<String> deliver(
    Destination destination,
    List<ScanFile> files, {
    DeliveryProgress? onProgress,
    Remember? remember,
  }) {
    final prefix = _prefix(destination);
    return withClient(_newClient, (client) async {
      var sent = 0;
      for (final file in files) {
        final key = prefix.isEmpty ? file.name : '$prefix/${file.name}';
        final uri = addressOf(destination, key);
        final response = await sendBytes(
          client,
          'PUT',
          uri,
          headers: {
            ...signedHeaders(
              method: 'PUT',
              uri: uri,
              body: file.bytes,
              region: destination['region'],
              accessKey: destination['accessKey'],
              secretKey: destination['secretKey'],
              time: _now(),
            ),
            'Content-Type': file.mimeType,
          },
          body: file.bytes,
        );
        if (response.statusCode != 200 && response.statusCode != 201 && response.statusCode != 204) {
          throw refused(response, detail: _reason(response));
        }
        onProgress?.call(++sent);
      }
      return delivered([for (final file in files) file.name], 'in the bucket ${placeOf(destination)}');
    });
  }

  @override
  Future<String> check(Destination destination, {Remember? remember}) {
    final uri = addressOf(destination, '');
    return withClient(_newClient, (client) async {
      final response = await sendBytes(
        client,
        'HEAD',
        uri,
        headers: signedHeaders(
          method: 'HEAD',
          uri: uri,
          body: const [],
          region: destination['region'],
          accessKey: destination['accessKey'],
          secretKey: destination['secretKey'],
          time: _now(),
        ),
        timeout: askTimeout,
      );
      return switch (response.statusCode) {
        200 => 'The bucket is there and the keys are accepted.',
        // Keys that may only write are not allowed to look at the bucket.
        403 =>
          'The store answers, but the keys may not look at the bucket. '
              'Whether they may write shows with the first scan.',
        404 => throw const DeliveryException('The store has no bucket of that name.'),
        301 ||
        307 ||
        400 => throw const DeliveryException('The store refuses. The bucket may be in another region.'),
        _ => throw refused(response),
      };
    });
  }

  /// What the store says in its answer, which is XML with a `Message`.
  static String? _reason(http.Response response) {
    final match = RegExp(r'<Message>([^<]*)</Message>').firstMatch(response.body);
    return match?.group(1);
  }
}

/// [text] as a part of a path the way the signature of S3 wants it: everything but letters,
/// digits and `-._~` is written as percent and two hex digits.
String awsEncode(String text) {
  final out = StringBuffer();
  for (final byte in utf8.encode(text)) {
    final plain =
        (byte >= 0x30 && byte <= 0x39) ||
        (byte >= 0x41 && byte <= 0x5A) ||
        (byte >= 0x61 && byte <= 0x7A) ||
        byte == 0x2D ||
        byte == 0x2E ||
        byte == 0x5F ||
        byte == 0x7E;
    if (plain) {
      out.writeCharCode(byte);
    } else {
      out.write('%${byte.toRadixString(16).toUpperCase().padLeft(2, '0')}');
    }
  }
  return out.toString();
}

/// The headers that sign a request to S3 (AWS Signature Version 4).
///
/// The path of [uri] has to be written with [awsEncode] already.
Map<String, String> signedHeaders({
  required String method,
  required Uri uri,
  required List<int> body,
  required String region,
  required String accessKey,
  required String secretKey,
  required DateTime time,
  String service = 's3',
}) {
  String two(int n) => n.toString().padLeft(2, '0');
  final utc = time.toUtc();
  final day = '${utc.year.toString().padLeft(4, '0')}${two(utc.month)}${two(utc.day)}';
  final stamp = '${day}T${two(utc.hour)}${two(utc.minute)}${two(utc.second)}Z';
  final bodyHash = sha256.convert(body).toString();
  final host = uri.hasPort && uri.port != (uri.scheme == 'https' ? 443 : 80)
      ? '${uri.host}:${uri.port}'
      : uri.host;

  final query = [
    for (final entry in uri.queryParametersAll.entries)
      for (final value in entry.value) '${awsEncode(entry.key)}=${awsEncode(value)}',
  ]..sort();
  const signed = 'host;x-amz-content-sha256;x-amz-date';
  final request = [
    method,
    uri.path.isEmpty ? '/' : uri.path,
    query.join('&'),
    'host:$host',
    'x-amz-content-sha256:$bodyHash',
    'x-amz-date:$stamp',
    '',
    signed,
    bodyHash,
  ].join('\n');

  final scope = '$day/$region/$service/aws4_request';
  final toSign = [
    'AWS4-HMAC-SHA256',
    stamp,
    scope,
    sha256.convert(utf8.encode(request)).toString(),
  ].join('\n');

  List<int> hmac(List<int> key, String text) => Hmac(sha256, key).convert(utf8.encode(text)).bytes;
  var key = hmac(utf8.encode('AWS4$secretKey'), day);
  key = hmac(key, region);
  key = hmac(key, service);
  key = hmac(key, 'aws4_request');
  final signature = Hmac(sha256, key).convert(utf8.encode(toSign)).toString();

  return {
    'x-amz-date': stamp,
    'x-amz-content-sha256': bodyHash,
    'Authorization':
        'AWS4-HMAC-SHA256 Credential=$accessKey/$scope, SignedHeaders=$signed, Signature=$signature',
  };
}
