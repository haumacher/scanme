import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scanme/escl/escl_client.dart';
import 'package:scanme/profile/profile_store.dart';
import 'package:scanme/profile/scan_profile.dart';
import 'package:scanme/scan/scanner.dart';
import 'package:scanme/scan/edges.dart';
import 'package:scanme/scan/trim.dart';

void main() {
  test('keeps profiles and reads them again', () {
    final scanner = WsdScanner('Epson', Uri.parse('http://192.168.1.50/WDP/SCAN'));
    final letters = ScanProfile(
      id: 'a',
      name: 'Letters',
      scanner: scanner,
      options: const ScanOptions(color: ScanColor.gray, resolution: 200, paper: null),
      trim: true,
    );
    final photos = ScanProfile(id: 'b', name: 'Photos', scanner: scanner);

    final read = ProfileStore.decode(ProfileStore.encode([letters, photos]));

    expect(read.map((p) => p.name), ['Letters', 'Photos']);
    expect((read.first.scanner as WsdScanner).serviceUri, scanner.serviceUri);
    expect(read.first.summary, 'Glass · Gray · 200 dpi · Whole glass · trimmed');
    expect(read.first.cleanEdges, isFalse);
    expect(read.last.summary, 'Glass · Color · 300 dpi · A4');
  });

  test('leaves out a profile whose scanner is unknown', () {
    final read = ProfileStore.decode(
      '[{"id":"a","name":"X","scanner":{"kind":"telepathy"},"options":{},"trim":false}, 7]',
    );

    expect(read, isEmpty);
  });

  test('asks an eSCL scanner for what the options say', () {
    final capabilities = ScannerCapabilities(
      makeAndModel: null,
      sources: {ScanSource.platen},
      resolutions: [75, 150, 300],
      colorModes: {'RGB24', 'Grayscale8'},
      documentFormats: {'image/jpeg'},
      maxWidth: 2550,
      maxHeight: 3508,
    );

    final a5 = EsclScanner.settings(
      capabilities,
      const ScanOptions(color: ScanColor.gray, resolution: 200, paper: PaperSize.a5),
    );
    expect((a5.colorMode, a5.resolution, a5.width, a5.height), ('Grayscale8', 150, 1748, 2480));

    final whole = EsclScanner.settings(capabilities, const ScanOptions(paper: null));
    expect((whole.colorMode, whole.width, whole.height), ('RGB24', 2550, 3508));
  });

  group('trimming', () {
    img.Image page() => img.fill(img.Image(width: 1000, height: 1400), color: img.ColorRgb8(250, 250, 250));

    test('cuts down to what stands out', () {
      final scanned = page();
      img.fillRect(scanned, x1: 100, y1: 200, x2: 399, y2: 499, color: img.ColorRgb8(20, 20, 20));
      // Faint print counts as well.
      img.fillRect(scanned, x1: 100, y1: 560, x2: 399, y2: 599, color: img.ColorRgb8(205, 205, 205));

      // What stands out with a margin of 14 points around it.
      expect(contentBox(scanned), (86, 186, 414, 614));
    });

    test('ignores dust and what is hardly darker than the lid', () {
      final scanned = page();
      img.fillRect(scanned, x1: 100, y1: 200, x2: 399, y2: 499, color: img.ColorRgb8(20, 20, 20));
      img.fillRect(scanned, x1: 900, y1: 1300, x2: 905, y2: 1305, color: img.ColorRgb8(0, 0, 0));
      img.fillRect(scanned, x1: 0, y1: 1000, x2: 999, y2: 1010, color: img.ColorRgb8(236, 236, 236));

      expect(contentBox(scanned), (86, 186, 414, 514));
    });

    test('leaves an empty and a full page as they are', () {
      expect(contentBox(page()), isNull);

      final full = page();
      img.fillRect(full, x1: 30, y1: 30, x2: 970, y2: 1370, color: img.ColorRgb8(20, 20, 20));
      expect(contentBox(full), isNull);
    });
  });

  group('dark rims', () {
    img.Image page() => img.fill(img.Image(width: 600, height: 800), color: img.ColorRgb8(240, 236, 228));

    test('are painted in the color of the paper', () {
      final photo = page();
      // A wedge of the table along the left edge, and print in the middle of the page.
      for (var y = 0; y < 800; y++) {
        img.drawLine(photo, x1: 0, y1: y, x2: y ~/ 40, y2: y, color: img.ColorRgb8(15, 15, 15));
      }
      img.fillRect(photo, x1: 200, y1: 300, x2: 400, y2: 340, color: img.ColorRgb8(15, 15, 15));

      expect(paintDarkEdges(photo), isTrue);

      for (final (x, y) in [(0, 0), (0, 400), (10, 799), (19, 799)]) {
        final pixel = photo.getPixel(x, y);
        expect((pixel.r, pixel.g, pixel.b), (240, 236, 228), reason: 'at $x, $y');
      }
      expect(photo.getPixel(300, 320).r, 15);
    });

    test('leave print that reaches deep into the page alone', () {
      final photo = page();
      // A black bar from the edge to the middle is no rim beyond the band along the edge.
      img.fillRect(photo, x1: 0, y1: 300, x2: 300, y2: 340, color: img.ColorRgb8(15, 15, 15));

      paintDarkEdges(photo);

      expect(photo.getPixel(200, 320).r, 15);
    });

    test('are not found on a clean page', () {
      final photo = page();
      img.fillRect(photo, x1: 200, y1: 300, x2: 400, y2: 340, color: img.ColorRgb8(15, 15, 15));

      expect(paintDarkEdges(photo), isFalse);
    });
  });
}
