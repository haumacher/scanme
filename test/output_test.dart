import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scanme/output/jpeg_info.dart';
import 'package:scanme/output/pdf.dart';
import 'package:scanme/output/scan_files.dart';

Uint8List jpeg(int width, int height, {int channels = 3}) =>
    img.encodeJpg(img.Image(width: width, height: height, numChannels: channels));

/// [picture] with a JFIF head that says how many dots it has per inch.
Uint8List withDensity(Uint8List picture, int dpi, {int units = 1}) {
  final head = [
    0xFF,
    0xE0,
    0,
    16,
    ...ascii.encode('JFIF'),
    0,
    1,
    1,
    units,
    dpi >> 8,
    dpi & 0xFF,
    dpi >> 8,
    dpi & 0xFF,
    0,
    0,
  ];
  // Whatever head the picture has is replaced.
  var at = 2;
  while (picture[at + 1] == 0xE0) {
    at += 2 + ((picture[at + 2] << 8) | picture[at + 3]);
  }
  return Uint8List.fromList([0xFF, 0xD8, ...head, ...picture.sublist(at)]);
}

void main() {
  group('JpegInfo', () {
    test('reads size, colors and fineness from the head', () {
      final info = JpegInfo.of(withDensity(jpeg(40, 30), 300))!;
      expect((info.width, info.height, info.components, info.dpi), (40, 30, 3, 300.0));
    });

    test('counts dots per centimeter as such', () {
      expect(JpegInfo.of(withDensity(jpeg(8, 8), 100, units: 2))!.dpi, closeTo(254, 0.01));
    });

    test('knows no fineness where the picture gives only a ratio', () {
      expect(JpegInfo.of(withDensity(jpeg(8, 8), 1, units: 0))!.dpi, isNull);
    });

    test('is null for what is no JPEG picture', () {
      expect(JpegInfo.of(Uint8List.fromList(utf8.encode('%PDF-1.4'))), isNull);
      expect(JpegInfo.of(Uint8List(0)), isNull);
      expect(JpegInfo.of(jpeg(8, 8).sublist(0, 12)), isNull);
    });
  });

  group('buildPdf', () {
    String text(Uint8List pdf) => latin1.decode(pdf);

    test('makes a page as large as the paper was at the fineness of the scan', () {
      final pdf = text(buildPdf([PdfPage(jpeg(250, 100), dpi: 100)]));
      expect(pdf, contains('/MediaBox [0 0 180 72]'));
    });

    test('fits a picture of unknown fineness to the longer side of A4', () {
      final pdf = text(buildPdf([PdfPage(jpeg(100, 200)), PdfPage(jpeg(200, 100), dpi: 2)]));
      expect(pdf, matches(RegExp(r'/MediaBox \[0 0 420\.9\d 841\.89\]')));
      expect(pdf, matches(RegExp(r'/MediaBox \[0 0 841\.89 420\.9\d\]')));
      expect(pdf, contains('/Count 2'));
    });

    test('keeps the pictures as they are and points at every object', () {
      final picture = jpeg(20, 10, channels: 1);
      final pdf = buildPdf([PdfPage(picture, dpi: 100), PdfPage(picture, dpi: 100)], title: 'Büro (2026)');
      final all = text(pdf);

      expect(all, contains('/DeviceRGB'));
      expect(all, contains('/Length ${picture.length} >>'));
      expect(all, contains('/Title <FEFF0042'));

      // Every entry of the table points at the object with its number.
      final table = int.parse(RegExp(r'startxref\n(\d+)\n%%EOF').firstMatch(all)!.group(1)!);
      expect(all.substring(table), startsWith('xref\n0 10\n'));
      final entries = RegExp(r'(\d{10}) 00000 n ').allMatches(all.substring(table)).toList();
      expect(entries, hasLength(9));
      for (var n = 0; n < entries.length; n++) {
        expect(all.substring(int.parse(entries[n].group(1)!)), startsWith('${n + 1} 0 obj\n'));
      }
    });

    test('refuses what is no JPEG picture', () {
      expect(() => buildPdf([PdfPage(Uint8List(10))]), throwsA(isA<PdfException>()));
    });
  });

  group('scanFiles', () {
    final pages = [PdfPage(jpeg(8, 8)), PdfPage(jpeg(8, 8))];

    test('names a scan after the time', () {
      expect(defaultScanName(DateTime(2026, 12, 20, 14, 3, 7)), 'Scan_2026-12-20_140307');
    });

    test('names a scan after a pattern', () {
      final time = DateTime(2026, 3, 9, 8, 5, 1);
      expect(scanName(defaultNamePattern, time: time), 'Scan_2026-03-09_080501');
      expect(scanName('  ', time: time), 'Scan_2026-03-09_080501');
      expect(
        scanName('{year}/{month}-{day} {profile} {other}', time: time, profile: 'Receipts'),
        '2026/03-09 Receipts {other}',
      );
      expect(safeFileName(scanName('{profile}_{date}', time: time, profile: 'A/B')), 'A_B_2026-03-09');
    });

    test('makes one PDF of all pages', () {
      final files = scanFiles(pages, OutputFormat.pdf, 'Receipt');
      expect(files.map((f) => (f.name, f.mimeType)), [('Receipt.pdf', 'application/pdf')]);
      expect(latin1.decode(files.single.bytes), startsWith('%PDF-1.4'));
    });

    test('numbers the pictures of several pages', () {
      expect(scanFiles(pages, OutputFormat.jpeg, 'Receipt').map((f) => f.name), [
        'Receipt_1.jpg',
        'Receipt_2.jpg',
      ]);
      expect(scanFiles([pages.first], OutputFormat.jpeg, 'Receipt').map((f) => f.name), ['Receipt.jpg']);
    });

    test('takes what means something to a file system out of a name', () {
      expect(safeFileName('Tax/2026: "final"?'), 'Tax_2026_ _final__');
      expect(safeFileName('  ..hidden. '), 'hidden');
      expect(safeFileName(' / '), '_');
      expect(safeFileName('   '), startsWith('Scan_'));
      expect(numbered('Scan.pdf', 2), 'Scan_2.pdf');
      expect(numbered('Scan', 3), 'Scan_3');
    });
  });
}
