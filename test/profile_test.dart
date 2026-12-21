import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scanme/escl/escl_client.dart';
import 'package:scanme/profile/profile_store.dart';
import 'package:scanme/profile/scan_profile.dart';
import 'package:scanme/scan/page_processing.dart';
import 'package:scanme/scan/scanned_page.dart';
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
    expect(read.first.summary, 'Glass · Gray · 200 dpi · Whole glass · straightened · trimmed');
    expect(read.first.cleanEdges, isFalse);
    expect(read.last.summary, 'Glass · Color · 300 dpi · A4 · straightened');
  });

  test('keeps where the scans of a profile go', () {
    final profile = ScanProfile(
      id: 'a',
      name: 'Receipts',
      scanner: WsdScanner('Epson', Uri.parse('http://h/x')),
    );
    final bound = profile.copyWith(destination: () => 'd1');

    expect(ProfileStore.decode(ProfileStore.encode([profile, bound])).map((p) => p.destination), [
      null,
      'd1',
    ]);
    expect(bound.copyWith(name: 'Other').destination, 'd1');
    expect(bound.copyWith(destination: () => null).destination, isNull);
  });

  test('turns every page as the profile says', () {
    final wide = img.Image(width: 40, height: 20)..clear(img.ColorRgb8(255, 255, 255));
    img.fillRect(wide, x1: 0, y1: 0, x2: 9, y2: 19, color: img.ColorRgb8(0, 0, 0));
    final jpeg = img.encodeJpg(wide);

    final turned = img.decodeJpg(processJpeg(jpeg, const PageProcessing(quarterTurns: 1)))!;
    expect((turned.width, turned.height), (20, 40));
    // What was at the left is at the top after a quarter turn to the right.
    expect(turned.getPixel(10, 3).r, lessThan(60));
    expect(turned.getPixel(10, 35).r, greaterThan(200));

    expect(processJpeg(jpeg, const PageProcessing()), same(jpeg));
    expect(const PageProcessing(quarterTurns: 4).isNothing, isTrue);

    final profile = ScanProfile(
      id: 'a',
      name: 'X',
      scanner: WsdScanner('E', Uri.parse('http://h/x')),
      quarterTurns: 2,
    );
    expect(ProfileStore.decode(ProfileStore.encode([profile])).single.processing.quarterTurns, 2);
    expect(profile.summary, endsWith('turned upside down'));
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

  group('straightening', () {
    /// A page with lines of text on a paper lying askew by [degrees].
    img.Image askew(double degrees) {
      final page = img.fill(img.Image(width: 1000, height: 1400), color: img.ColorRgb8(250, 250, 250));
      final sine = math.sin(degrees * math.pi / 180);
      final cosine = math.cos(degrees * math.pi / 180);
      for (var line = 0; line < 12; line++) {
        // Each line runs 400 points from its start, 40 points below the line before.
        final startX = 300 - line * 40 * sine;
        final startY = 400 + line * 40 * cosine;
        img.drawLine(
          page,
          x1: startX.round(),
          y1: startY.round(),
          x2: (startX + 400 * cosine).round(),
          y2: (startY + 400 * sine).round(),
          color: img.ColorRgb8(20, 20, 20),
          thickness: 6,
        );
      }
      return page;
    }

    test('finds the angle a paper lies askew by', () {
      expect(PageContent.of(askew(7)).skew, closeTo(7, 0.3));
      expect(PageContent.of(askew(-12.5)).skew, closeTo(-12.5, 0.3));
      expect(PageContent.of(askew(0)).skew, closeTo(0, 0.1));
    });

    test('leaves a page without lines as it lies', () {
      final page = img.fill(img.Image(width: 1000, height: 1400), color: img.ColorRgb8(250, 250, 250));
      img.fillCircle(page, x: 500, y: 700, radius: 300, color: img.ColorRgb8(20, 20, 20));

      expect(PageContent.of(page).skew, 0);
    });

    test('turns the paper upright and cuts it out', () {
      final page = askew(7);
      final upright = PageContent.of(page).straightened(page, 7, trim: true);

      // 400 points of line and 11 times 40 points between the lines, with the margin around.
      expect(upright.width, inInclusiveRange(420, 450));
      expect(upright.height, inInclusiveRange(460, 500));
      expect(PageContent.of(upright).skew.abs(), lessThan(0.3));
    });

    test('keeps the size of a page that is not cut', () {
      final page = askew(7);
      final upright = PageContent.of(page).straightened(page, 7, trim: false);

      expect((upright.width, upright.height), (1000, 1400));
      // A corner that came into view by turning has the color of the lid.
      expect(upright.getPixel(0, 0).r, 250);
    });
  });

  group('turning', () {
    test('is only noted until the page is handed on', () {
      final page = ScannedPage(Uint8List(0));

      expect(page.turned(clockwise: true).quarterTurns, 1);
      expect(page.turned(clockwise: false).quarterTurns, 3);
      expect(page.turned(clockwise: true).turned(clockwise: true).quarterTurns, 2);
      expect(page.turned(clockwise: true).turned(clockwise: false).quarterTurns, 0);
    });

    test('is worked into the picture clockwise', () {
      // A wide page with a dark top left quarter.
      final page = img.fill(img.Image(width: 80, height: 40), color: img.ColorRgb8(250, 250, 250));
      img.fillRect(page, x1: 0, y1: 0, x2: 39, y2: 19, color: img.ColorRgb8(10, 10, 10));
      final jpeg = img.encodeJpg(page, quality: 95);

      final turned = img.decodeJpg(turnJpeg(jpeg, 1))!;

      // The page stands upright now, and what was top left is top right.
      expect((turned.width, turned.height), (40, 80));
      expect(turned.getPixel(30, 10).r, lessThan(60));
      expect(turned.getPixel(10, 10).r, greaterThan(200));
      expect(turned.getPixel(30, 70).r, greaterThan(200));

      expect(turnJpeg(jpeg, 4), same(jpeg));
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

    test('leave paper alone that lies in the shade, and take the color of the paper beside them', () {
      // A photo is darker towards its lower rim, down to well over half of its brightness; a
      // sliver of the table shows at the very bottom.
      final photo = img.Image(width: 600, height: 800);
      for (final pixel in photo) {
        final light = 230 - pixel.y * 110 ~/ 800;
        pixel.setRgb(light, light, light);
      }
      img.fillRect(photo, x1: 0, y1: 794, x2: 599, y2: 799, color: img.ColorRgb8(20, 20, 20));
      final before = photo.clone();

      expect(paintDarkEdges(photo), isTrue);

      // The paper in the shade stays as it is.
      for (final (x, y) in [(300, 700), (300, 770), (5, 760), (594, 785), (300, 788)]) {
        expect(photo.getPixel(x, y).r, before.getPixel(x, y).r, reason: 'at $x, $y');
      }
      // The sliver looks like the paper above it, not like the paper at the top of the page.
      for (final x in [0, 300, 599]) {
        expect(photo.getPixel(x, 798).r, closeTo(125, 12), reason: 'at $x');
      }
    });

    test('leave print alone that the edge of the picture cuts through', () {
      final photo = page();
      // Letters at the lower edge: dark, at the edge, but each of them short.
      for (var x = 100; x < 500; x += 22) {
        img.fillRect(photo, x1: x, y1: 780, x2: x + 9, y2: 799, color: img.ColorRgb8(15, 15, 15));
      }

      expect(paintDarkEdges(photo), isFalse);
      expect(photo.getPixel(104, 795).r, 15);
    });

    test('leave alone what is dark deep into the page', () {
      final photo = page();
      // A black bar from the edge to the middle is no rim. Painting the part of it that lies
      // along the edge would leave a step in it.
      img.fillRect(photo, x1: 0, y1: 300, x2: 300, y2: 340, color: img.ColorRgb8(15, 15, 15));

      expect(paintDarkEdges(photo), isFalse);

      expect(photo.getPixel(200, 320).r, 15);
      expect(photo.getPixel(2, 320).r, 15);
    });

    test('paint a sliver though something else is dark deep into the page', () {
      final photo = page();
      img.fillRect(photo, x1: 0, y1: 300, x2: 300, y2: 340, color: img.ColorRgb8(15, 15, 15));
      img.fillRect(photo, x1: 100, y1: 795, x2: 599, y2: 799, color: img.ColorRgb8(15, 15, 15));

      expect(paintDarkEdges(photo), isTrue);

      expect(photo.getPixel(2, 320).r, 15);
      expect(photo.getPixel(300, 798).r, 240);
    });

    test('are not found on a clean page', () {
      final photo = page();
      img.fillRect(photo, x1: 200, y1: 300, x2: 400, y2: 340, color: img.ColorRgb8(15, 15, 15));

      expect(paintDarkEdges(photo), isFalse);
    });
  });
}
