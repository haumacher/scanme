import 'dart:convert';
import 'dart:io';

import 'package:scanme/destination/destination.dart';
import 'package:scanme/destination/http_upload_destination.dart';
import 'package:scanme/destination/paperless_destination.dart';
import 'package:scanme/destination/s3_destination.dart';
import 'package:scanme/destination/sftp_destination.dart';
import 'package:scanme/destination/webdav_destination.dart';
import 'package:scanme/output/scan_files.dart';

/// Sends files to a destination, without the user interface:
///
///     dart run tool/send_to.dart webdav '{"url":"https://host/dav/Scans","user":"me","password":"…"}' scan.pdf
///
/// The kinds are webdav, paperless, http, sftp and s3; the settings are those the application
/// asks for, or a connect link such as the login link of Nextcloud (`nc://login/…`). Without a
/// file, the connection is tried only.
Future<void> main(List<String> arguments) async {
  if (arguments.length < 2) {
    stderr.writeln('Usage: dart run tool/send_to.dart <kind> <settings as JSON> [file ...]');
    exit(64);
  }
  const kinds = <DestinationKind>[WebDavKind(), PaperlessKind(), HttpUploadKind(), SftpKind(), S3Kind()];
  final kind = kinds.where((kind) => kind.id == arguments[0]).firstOrNull;
  if (kind == null) {
    stderr.writeln('Unknown kind "${arguments[0]}". Known: ${kinds.map((kind) => kind.id).join(', ')}');
    exit(64);
  }
  final Map<String, String> settings;
  try {
    settings = {
      for (final field in kind.fields)
        if (field.initial != null) field.key: field.initial!,
      // A connect link, such as the login link of Nextcloud, stands for the settings.
      if (kind.isLink(arguments[1]))
        ...await kind.settingsOfLink(arguments[1])
      else
        for (final entry in (jsonDecode(arguments[1]) as Map).entries) '${entry.key}': '${entry.value}',
    };
  } on DeliveryException catch (error) {
    stderr.writeln(error.message);
    exit(1);
  }
  if (kind.isLink(arguments[1])) {
    stderr.writeln('The link leads to ${settings['url']}');
  }
  final destination = Destination(id: 'tool', name: kind.label, kind: kind.id, settings: settings);
  final missing = kind.missing(destination);
  if (missing != null) {
    stderr.writeln(missing);
    exit(64);
  }
  void remember(String key, String value) => stderr.writeln('To keep: "$key": "$value"');

  try {
    if (arguments.length == 2) {
      stdout.writeln(await kind.check(destination, remember: remember));
    } else {
      final files = [
        for (final path in arguments.skip(2))
          ScanFile(
            File(path).uri.pathSegments.last,
            path.toLowerCase().endsWith('.pdf') ? 'application/pdf' : 'image/jpeg',
            await File(path).readAsBytes(),
          ),
      ];
      stdout.writeln(await kind.deliver(destination, files, remember: remember));
    }
  } on DeliveryException catch (error) {
    stderr.writeln(error.message);
    exit(1);
  }
  exit(0);
}
