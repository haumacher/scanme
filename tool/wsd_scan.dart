// Scans one page from the glass plate of the first WSD scanner in the network:
// dart run tool/wsd_scan.dart <file> [address]
import 'dart:io';

import 'package:scanme/scan/scanner.dart';
import 'package:scanme/wsd/wsd_discovery.dart';

Future<void> main(List<String> arguments) async {
  final Scanner scanner;
  if (arguments.length > 1) {
    scanner = await scannerAt(arguments[1]);
  } else {
    final found = await WsdDiscovery.find();
    for (final each in found) {
      stdout.writeln('${each.name}: ${each.serviceUri}');
    }
    if (found.isEmpty || arguments.isEmpty) {
      return;
    }
    scanner = WsdScanner(found.first.name, found.first.serviceUri);
  }
  stdout.writeln('Scanning with ${scanner.name} (${scanner.kind})');
  final page = await scanner.scan(const ScanOptions(resolution: 100)).first;
  await File(arguments.first).writeAsBytes(page);
  stdout.writeln('${page.length} bytes written to ${arguments.first}');
}
