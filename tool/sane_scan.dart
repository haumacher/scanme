// Scans one page from the glass plate of the first SANE scanner: dart run tool/sane_scan.dart <file>
import 'dart:io';

import 'package:scanme/scan/sane_scanner.dart';
import 'package:scanme/scan/scanner.dart';

Future<void> main(List<String> arguments) async {
  final scanners = await SaneScanner.list();
  for (final scanner in scanners) {
    stdout.writeln('${scanner.name}: ${scanner.device}');
  }
  if (scanners.isEmpty || arguments.isEmpty) {
    return;
  }
  final page = await scanners.first.scan(ScanSource.platen, resolution: 100).first;
  await File(arguments.first).writeAsBytes(page);
  stdout.writeln('${page.length} bytes written to ${arguments.first}');
}
