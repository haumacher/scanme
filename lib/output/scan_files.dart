import 'dart:typed_data';

import 'pdf.dart';

/// As what a scan is handed on.
enum OutputFormat {
  /// One PDF document with all pages.
  pdf,

  /// One JPEG picture per page.
  jpeg;

  static OutputFormat named(String? name) => name == 'jpeg' ? jpeg : pdf;
}

/// A file of a scan, ready to be handed on.
class ScanFile {
  const ScanFile(this.name, this.mimeType, this.bytes);

  /// The name of the file with its ending, without a directory.
  final String name;

  final String mimeType;

  final Uint8List bytes;
}

/// The name a scan gets if the user gives it none: `Scan_2026-12-20_140322`.
String defaultScanName([DateTime? time]) {
  final now = time ?? DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  return 'Scan_${now.year}-${two(now.month)}-${two(now.day)}_${two(now.hour)}${two(now.minute)}${two(now.second)}';
}

/// [name] as the name of a file that every file system and every server takes: without the
/// characters that separate directories or mean something to Windows, and not empty.
String safeFileName(String name) {
  final safe = name
      .replaceAll(RegExp(r'[\\/:*?"<>|\u0000-\u001f]'), '_')
      .trim()
      .replaceAll(RegExp(r'^\.+'), '')
      .replaceAll(RegExp(r'[. ]+$'), '');
  return safe.isEmpty ? defaultScanName() : safe;
}

/// The files that hand [pages] on as [format], named after [name]: `name.pdf`, or `name.jpg` for
/// a single picture and `name_1.jpg`, `name_2.jpg`, … for several.
List<ScanFile> scanFiles(List<PdfPage> pages, OutputFormat format, String name, {DateTime? created}) {
  final base = safeFileName(name);
  switch (format) {
    case OutputFormat.pdf:
      return [
        ScanFile('$base.pdf', 'application/pdf', buildPdf(pages, title: name.trim(), created: created)),
      ];
    case OutputFormat.jpeg:
      final digits = pages.length.toString().length;
      return [
        for (var n = 0; n < pages.length; n++)
          ScanFile(
            pages.length == 1 ? '$base.jpg' : '${base}_${(n + 1).toString().padLeft(digits, '0')}.jpg',
            'image/jpeg',
            pages[n].jpeg,
          ),
      ];
  }
}

/// [name] with a number before its ending: `Scan.pdf` becomes `Scan_2.pdf`.
String numbered(String name, int number) {
  final dot = name.lastIndexOf('.');
  return dot <= 0 ? '${name}_$number' : '${name.substring(0, dot)}_$number${name.substring(dot)}';
}
