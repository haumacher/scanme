import 'dart:convert';
import 'dart:typed_data';

import 'jpeg_info.dart';

/// A page to put into a PDF document: a JPEG picture and how fine it was scanned.
class PdfPage {
  const PdfPage(this.jpeg, {this.dpi});

  final Uint8List jpeg;

  /// The dots per inch of the picture, `null` if nobody knows, as with a photo.
  final double? dpi;
}

/// Thrown for a page that cannot be put into a PDF document.
class PdfException implements Exception {
  const PdfException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The longer side of a sheet of A4 in points (1/72 inch).
const _a4Long = 841.89;

/// Fewer dots per inch than this are no fineness a scanner has: the number is not believed.
const _coarsest = 50;

/// The largest side a PDF page may have, in points.
const _largest = 14400.0;

/// A PDF document with one page per picture.
///
/// The pictures go into the document as they are, without being unpacked and compressed again.
/// A page is as large as the paper was: the dots of the picture divided by its dots per inch.
/// A picture nobody knows the fineness of, such as a photo, fills a page whose longer side is
/// that of A4.
Uint8List buildPdf(List<PdfPage> pages, {String? title, DateTime? created}) {
  final out = BytesBuilder(copy: false);
  final offsets = <int>[];

  void write(String text) => out.add(latin1.encode(text));

  void begin() {
    offsets.add(out.length);
    write('${offsets.length} 0 obj\n');
  }

  write('%PDF-1.4\n');
  // Tells programs that this is no text file.
  out.add(const [0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A]);

  // Objects: 1 catalog, 2 page tree, 3 information, then page, content and picture of each page.
  const first = 4;
  begin();
  write('<< /Type /Catalog /Pages 2 0 R >>\nendobj\n');
  begin();
  write(
    '<< /Type /Pages /Count ${pages.length} /Kids [${[for (var n = 0; n < pages.length; n++) '${first + 3 * n} 0 R'].join(' ')}] >>\nendobj\n',
  );
  begin();
  write('<< /Producer (ScanMe)');
  if (title != null && title.isNotEmpty) {
    write(' /Title ');
    out.add(_text(title));
  }
  if (created != null) {
    write(' /CreationDate (${_date(created)})');
  }
  write(' >>\nendobj\n');

  for (var n = 0; n < pages.length; n++) {
    final page = pages[n];
    final info = JpegInfo.of(page.jpeg);
    if (info == null || info.width == 0 || info.height == 0) {
      throw PdfException('Page ${n + 1} is no JPEG picture.');
    }
    final colors = switch (info.components) {
      1 => '/DeviceGray',
      3 => '/DeviceRGB',
      // The printer colors of a JPEG picture are stored upside down.
      4 => '/DeviceCMYK /Decode [1 0 1 0 1 0 1 0]',
      _ => throw PdfException('Page ${n + 1} has colors a PDF document cannot show.'),
    };
    final dpi = page.dpi;
    var scale = dpi != null && dpi >= _coarsest
        ? 72 / dpi
        : _a4Long / (info.width > info.height ? info.width : info.height);
    final longer = (info.width > info.height ? info.width : info.height) * scale;
    if (longer > _largest) {
      scale *= _largest / longer;
    }
    final width = _number(info.width * scale);
    final height = _number(info.height * scale);

    final pageId = first + 3 * n;
    begin();
    write(
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 $width $height] '
      '/Resources << /XObject << /Im0 ${pageId + 2} 0 R >> >> /Contents ${pageId + 1} 0 R >>\nendobj\n',
    );
    final content = 'q $width 0 0 $height 0 0 cm /Im0 Do Q\n';
    begin();
    write('<< /Length ${content.length} >>\nstream\n${content}endstream\nendobj\n');
    begin();
    write(
      '<< /Type /XObject /Subtype /Image /Width ${info.width} /Height ${info.height} '
      '/ColorSpace $colors /BitsPerComponent 8 /Filter /DCTDecode /Length ${page.jpeg.length} >>\nstream\n',
    );
    out.add(page.jpeg);
    write('\nendstream\nendobj\n');
  }

  final table = out.length;
  write('xref\n0 ${offsets.length + 1}\n0000000000 65535 f \n');
  for (final offset in offsets) {
    write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  write('trailer\n<< /Size ${offsets.length + 1} /Root 1 0 R /Info 3 0 R >>\nstartxref\n$table\n%%EOF\n');
  return out.takeBytes();
}

String _number(double value) {
  final text = value.toStringAsFixed(2);
  return text.endsWith('.00') ? text.substring(0, text.length - 3) : text;
}

/// A text as PDF writes it: plain where it has only simple letters, else as UTF-16.
List<int> _text(String text) {
  final plain = text.codeUnits.every((unit) => unit >= 0x20 && unit < 0x7F);
  if (plain) {
    return latin1.encode('(${text.replaceAllMapped(RegExp(r'[\\()]'), (m) => '\\${m[0]}')})');
  }
  final hex = StringBuffer('<FEFF');
  for (final unit in text.codeUnits) {
    hex.write(unit.toRadixString(16).padLeft(4, '0').toUpperCase());
  }
  hex.write('>');
  return latin1.encode(hex.toString());
}

String _date(DateTime time) {
  String two(int n) => n.toString().padLeft(2, '0');
  final utc = time.toUtc();
  return 'D:${utc.year.toString().padLeft(4, '0')}${two(utc.month)}${two(utc.day)}'
      '${two(utc.hour)}${two(utc.minute)}${two(utc.second)}Z';
}
