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

/// The pattern scans are named after if the user sets no other: the date and the time.
const defaultNamePattern = 'Scan_{date}_{time}';

/// What may stand in a name pattern, and what it stands for.
const namePlaceholders = {
  '{date}': 'the date, 2026-12-20',
  '{time}': 'the time, 140307',
  '{year}': 'the year',
  '{month}': 'the month',
  '{day}': 'the day',
  '{profile}': 'the name of the scanner profile',
};

/// The name of a scan after a [pattern], without the ending of the file.
///
/// `{date}` becomes the date (2026-12-20), `{time}` the time (140307), `{year}`, `{month}` and
/// `{day}` the parts of the date, `{profile}` the name of the scanner profile scanned with. An
/// empty pattern counts as [defaultNamePattern].
String scanName(String pattern, {DateTime? time, String profile = ''}) {
  final now = time ?? DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final values = {
    '{date}': '${now.year}-${two(now.month)}-${two(now.day)}',
    '{time}': '${two(now.hour)}${two(now.minute)}${two(now.second)}',
    '{year}': '${now.year}',
    '{month}': two(now.month),
    '{day}': two(now.day),
    '{profile}': profile,
  };
  final text = pattern.trim().isEmpty ? defaultNamePattern : pattern.trim();
  return text.replaceAllMapped(RegExp(r'\{[a-z]+\}'), (match) => values[match[0]] ?? match[0]!);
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
