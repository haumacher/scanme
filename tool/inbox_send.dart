// Hands pictures in at a scan inbox with a personal access token, without the app:
// dart run tool/inbox_send.dart <endpoint> <token> <picture>...
//
// With "--jobs" instead of pictures it waits for one job of the application and prints it:
// dart run tool/inbox_send.dart <endpoint> <token> --jobs
import 'dart:io';

import 'package:scanme/inbox/endpoint.dart';
import 'package:scanme/inbox/inbox_client.dart';

Future<void> main(List<String> arguments) async {
  if (arguments.length < 3) {
    stderr.writeln('dart run tool/inbox_send.dart <endpoint> <token> (<picture>... | --jobs)');
    exitCode = 64;
    return;
  }
  final endpoint = endpointOf(arguments[0]);
  final info = await InboxClient.probe(endpoint);
  stdout.writeln('${info.application} at $endpoint, sign-in: ${info.offersSignIn}');

  const deviceId = 'inbox-send-tool';
  final client = InboxClient(endpoint, FixedToken(arguments[1]));
  try {
    final registration = await client.register(
      deviceId,
      DeviceDescription(
        name: Platform.localHostname,
        platform: Platform.operatingSystem,
        scanners: const [ScannerDescription(id: 'files', name: 'Files', kind: 'Files')],
      ),
    );
    stdout.writeln('Connected as ${registration.userLabel}, ${registration.targets.length} targets.');

    if (arguments[2] == '--jobs') {
      final jobs = await client.jobs(deviceId, wait: const Duration(seconds: 25));
      for (final job in jobs) {
        stdout.writeln('Job ${job.id}: scanner ${job.scanner}, ${job.source.name}, ${job.resolution} dpi');
        await client.fail(job.id, 'This tool does not scan.');
      }
      if (jobs.isEmpty) {
        stdout.writeln('No job.');
      }
      return;
    }

    final pages = [for (final file in arguments.skip(2)) await File(file).readAsBytes()];
    final submission = await client.handIn(
      device: deviceId,
      pages: pages,
      onProgress: (sent) => stdout.writeln('Sent page $sent of ${pages.length}.'),
    );
    for (final result in submission.results) {
      stdout.writeln('Stored as "${result.label}" (${result.id}).');
    }
  } on InboxException catch (error) {
    stderr.writeln('Refused (${error.status} ${error.error}): ${error.message}');
    exitCode = 1;
  } finally {
    client.close();
  }
}
