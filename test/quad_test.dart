import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scanme/scan/page_processing.dart';
import 'package:scanme/scan/paper_finder.dart';
import 'package:scanme/scan/quad.dart';

/// A photo of a sheet with lines of print on a dark table, the corners of the sheet being
/// where [corners] says, in dots.
img.Image photoOf(List<(int, int)> corners, {int width = 900, int height = 1200, int ground = 40}) {
  final photo = img.Image(width: width, height: height)..clear(img.ColorRgb8(ground, ground, ground + 5));
  img.fillPolygon(
    photo,
    vertices: [for (final (x, y) in corners) img.Point(x, y)],
    color: img.ColorRgb8(235, 235, 228),
  );
  // Print: dark lines across the sheet, between its left and its right edge.
  for (var line = 2; line < 18; line++) {
    final t = line / 20;
    final (x0, y0) = corners[0];
    final (x1, y1) = corners[1];
    final (x2, y2) = corners[2];
    final (x3, y3) = corners[3];
    final lx = x0 + (x3 - x0) * t, ly = y0 + (y3 - y0) * t;
    final rx = x1 + (x2 - x1) * t, ry = y1 + (y2 - y1) * t;
    img.drawLine(
      photo,
      x1: (lx + (rx - lx) * 0.1).round(),
      y1: (ly + (ry - ly) * 0.1).round(),
      x2: (lx + (rx - lx) * 0.9).round(),
      y2: (ly + (ry - ly) * 0.9).round(),
      color: img.ColorRgb8(30, 30, 30),
      thickness: 4,
    );
  }
  return photo;
}

void main() {
  group('Quad', () {
    test('knows the whole picture, its area and whether it folds in', () {
      expect(Quad.whole.isWhole, isTrue);
      expect(Quad.whole.area, 1);
      expect(Quad.whole.isConvex, isTrue);

      const half = Quad((x: 0, y: 0), (x: 0.5, y: 0), (x: 0.5, y: 1), (x: 0, y: 1));
      expect(half.isWhole, isFalse);
      expect(half.area, closeTo(0.5, 1e-9));

      // Two corners swapped: the outline crosses itself.
      const crossed = Quad((x: 0, y: 0), (x: 1, y: 1), (x: 1, y: 0), (x: 0, y: 1));
      expect(crossed.isConvex, isFalse);
      expect(half.withCorner(1, (x: 0.6, y: 0.1)).topRight, (x: 0.6, y: 0.1));
    });
  });

  test('Quad.turned follows the picture', () {
    const quad = Quad((x: 0.1, y: 0.2), (x: 0.8, y: 0.2), (x: 0.8, y: 0.7), (x: 0.1, y: 0.7));
    void expectAt(Corner corner, double x, double y) {
      expect(corner.x, closeTo(x, 1e-9));
      expect(corner.y, closeTo(y, 1e-9));
    }

    expectAt(quad.turned(1).topLeft, 0.8, 0.1);
    expectAt(quad.turned(2).topLeft, 0.9, 0.8);
    expectAt(quad.turned(3).topLeft, 0.2, 0.9);
    expectAt(quad.turned(-1).topLeft, 0.2, 0.9);
    expect(quad.turned(4).toString(), quad.toString());
    expect(quad.turned(1).isConvex, isTrue);
  });

  group('warp', () {
    test('leaves the whole picture as it is', () {
      final picture = photoOf([(100, 100), (800, 100), (800, 1100), (100, 1100)]);
      final same = warp(picture, Quad.whole);

      expect((same.width, same.height), (picture.width, picture.height));
      for (final (x, y) in [(50, 50), (450, 300), (120, 1090), (700, 640)]) {
        expect(same.getPixel(x, y).r, closeTo(picture.getPixel(x, y).r, 2), reason: 'at $x, $y');
      }
    });

    test('cuts a slanted sheet out as a rectangle', () {
      // A sheet seen from an angle: the far edge is shorter than the near one.
      final corners = [(250, 200), (650, 220), (780, 1000), (120, 960)];
      final photo = photoOf(corners);
      final quad = Quad(
        (x: 250 / 900, y: 200 / 1200),
        (x: 650 / 900, y: 220 / 1200),
        (x: 780 / 900, y: 1000 / 1200),
        (x: 120 / 900, y: 960 / 1200),
      );

      final sheet = warp(photo, quad);

      // As wide as the longer of the two edges that run across, as high as the longer side.
      expect(sheet.width, closeTo(661, 3));
      expect(sheet.height, closeTo(791, 3));
      // Paper up to the edges, nothing of the table.
      for (final (x, y) in [
        (6, 6),
        (sheet.width - 7, 6),
        (6, sheet.height - 7),
        (sheet.width - 7, sheet.height - 7),
      ]) {
        expect(sheet.getPixel(x, y).r, greaterThan(200), reason: 'at $x, $y');
      }
      // The lines of print run straight across now: a row is either print or paper.
      var printed = 0;
      for (var y = 0; y < sheet.height; y++) {
        final left = sheet.getPixel(sheet.width ~/ 4, y).r < 120;
        final right = sheet.getPixel(sheet.width * 3 ~/ 4, y).r < 120;
        if (left && right) printed++;
      }
      expect(printed, greaterThan(30));
    });

    test('paints what lies outside the picture in the color asked for', () {
      final picture = img.Image(width: 100, height: 100)..clear(img.ColorRgb8(200, 200, 200));
      const beyond = Quad((x: -0.5, y: 0), (x: 0.5, y: 0), (x: 0.5, y: 1), (x: -0.5, y: 1));

      final filled = warp(picture, beyond, fill: (10, 20, 30));
      expect((filled.getPixel(10, 50).r, filled.getPixel(10, 50).b), (10, 30));
      expect(filled.getPixel(90, 50).r, 200);

      // Without a color the edge of the picture is drawn out.
      expect(warp(picture, beyond).getPixel(10, 50).r, 200);
    });
  });

  group('findPaper', () {
    void expectNear(Quad? found, List<(int, int)> corners, {int width = 900, int height = 1200}) {
      expect(found, isNotNull);
      for (var n = 0; n < 4; n++) {
        final (x, y) = corners[n];
        expect(found!.corners[n].x * width, closeTo(x, 20), reason: 'x of corner $n in $found');
        expect(found.corners[n].y * height, closeTo(y, 20), reason: 'y of corner $n in $found');
      }
    }

    test('finds a sheet on a dark table', () {
      final corners = [(150, 180), (760, 180), (760, 1040), (150, 1040)];
      expectNear(findPaper(photoOf(corners)), corners);
    });

    test('finds a sheet seen from an angle and lying askew', () {
      final corners = [(250, 200), (650, 220), (780, 1000), (120, 960)];
      expectNear(findPaper(photoOf(corners)), corners);

      final askew = [(300, 150), (820, 260), (640, 1080), (110, 950)];
      expectNear(findPaper(photoOf(askew)), askew);
    });

    test('hits the corners closely', () {
      final corners = [(250, 200), (650, 220), (780, 1000), (120, 960)];
      final found = findPaper(photoOf(corners))!;
      for (var n = 0; n < 4; n++) {
        expect(found.corners[n].x * 900, closeTo(corners[n].$1, 12), reason: 'x of corner $n in $found');
        expect(found.corners[n].y * 1200, closeTo(corners[n].$2, 12), reason: 'y of corner $n in $found');
      }
    });

    test('finds a white sheet on a bright table that is lit unevenly', () {
      // The table gets brighter from left to right, up to the brightness of the sheet; the sheet
      // is a little brighter than the table beside it everywhere, and throws a thin shadow.
      final photo = img.Image(width: 900, height: 1200);
      for (final pixel in photo) {
        final table = 150 + (pixel.x * 75 / 900).round();
        pixel.setRgb(table, table, table);
      }
      final corners = [(200, 250), (700, 230), (730, 980), (180, 1000)];
      img.fillPolygon(
        photo,
        vertices: [for (final (x, y) in corners) img.Point(x + 5, y + 6)],
        color: img.ColorRgb8(120, 120, 120),
      );
      img.fillPolygon(
        photo,
        vertices: [for (final (x, y) in corners) img.Point(x, y)],
        color: img.ColorRgb8(238, 238, 238),
      );
      for (var y = 320; y < 900; y += 40) {
        img.drawLine(photo, x1: 260, y1: y, x2: 640, y2: y, color: img.ColorRgb8(40, 40, 40), thickness: 4);
      }

      expectNear(findPaper(photo), corners);
    });

    test('takes the edge of the table for no edge of the sheet', () {
      // A receipt on a table whose far edge runs close above the receipt, with the dark room
      // beyond: that edge is straight and strong, but what lies below it is table.
      final corners = [(135, 150), (465, 125), (650, 1150), (180, 1165)];
      for (final ground in [90, 120]) {
        final photo = photoOf(corners, ground: ground);
        final sheet = photoOf(corners, ground: ground);
        img.fillPolygon(
          photo,
          vertices: [img.Point(0, 0), img.Point(520, 0), img.Point(0, 160)],
          color: img.ColorRgb8(15, 15, 15),
        );
        // The receipt lies on top of all that.
        for (final pixel in sheet) {
          if (pixel.r > 200 || pixel.r < 35) photo.setPixel(pixel.x, pixel.y, pixel);
        }
        expectNear(findPaper(photo), corners);
      }
    });

    test('ends a sheet that reaches out of the picture at the rim of the picture', () {
      // The lower end of the receipt is not in the picture, and the table is no darker than
      // a table is: three tones, of which the brightest only is paper.
      final corners = [(300, 200), (640, 170), (700, 1400), (330, 1400)];
      final found = findPaper(photoOf(corners, ground: 110));
      expectNear(found, [(300, 200), (640, 170), (690, 1195), (325, 1195)]);
    });

    test('takes the things beside a sheet for no part of it', () {
      // A receipt whose lower end is out of the picture and lies in the shade, below a keyboard:
      // dark, with rows of keys that are straight edges across the picture.
      final corners = [(440, 320), (760, 340), (700, 1400), (320, 1400)];
      final photo = photoOf(corners, ground: 110);
      for (final pixel in photo) {
        if (pixel.y < 270) {
          final key = pixel.y > 40 && pixel.y < 110 && pixel.x % 150 > 12;
          pixel.setRgb(key ? 125 : 35, key ? 125 : 35, key ? 128 : 38);
        } else if (pixel.y > 900) {
          final shade = 1 - (pixel.y - 900) / 1000;
          pixel.setRgb((pixel.r * shade).round(), (pixel.g * shade).round(), (pixel.b * shade).round());
        }
      }
      expectNear(findPaper(photo), [(440, 320), (760, 340), (711, 1195), (342, 1195)]);
    });

    test('finds a dark sheet on a bright ground', () {
      final photo = img.Image(width: 600, height: 800)..clear(img.ColorRgb8(230, 230, 230));
      final corners = [(120, 150), (480, 170), (470, 640), (110, 620)];
      img.fillPolygon(
        photo,
        vertices: [for (final (x, y) in corners) img.Point(x, y)],
        color: img.ColorRgb8(60, 70, 90),
      );

      expectNear(findPaper(photo), corners, width: 600, height: 800);
    });

    test('finds a sheet with one side in the shade of the phone', () {
      // The left side is much darker than the others, and the end of the table shows at the top:
      // together with the long sides of the sheet it must not be taken for the sheet.
      final corners = [(110, 270), (850, 300), (800, 1125), (40, 1090)];
      final photo = photoOf(corners, ground: 85);
      img.fillRect(photo, x1: 0, y1: 0, x2: 899, y2: 12, color: img.ColorRgb8(20, 20, 20));
      for (final pixel in photo) {
        final light = math.min(1, 0.6 + pixel.x / 900);
        pixel.setRgb(pixel.r * light, pixel.g * light, pixel.b * light);
      }
      // The edges alone have to tell, without the search for a bright patch that stands in for it.
      final small = img.copyResize(photo, width: 192, height: 256, interpolation: img.Interpolation.average);
      final gray = Uint8List(192 * 256);
      for (final pixel in small) {
        gray[pixel.y * 192 + pixel.x] = pixel.luminance.round();
      }
      expectNear(findPaperByEdges(gray, 192, 256), corners);
      for (var turn = 0; turn < 4; turn++) {
        final turned = turn == 0 ? photo : img.copyRotate(photo, angle: 90 * turn);
        final found = findPaper(turned);
        expect(found, isNotNull, reason: 'turned by $turn');
        // Back to how the photo was taken, whatever corner is the first one.
        final back = found!.turned(-turn).corners;
        for (final (x, y) in corners) {
          expect(
            back.any((corner) => (corner.x * 900 - x).abs() < 20 && (corner.y * 1200 - y).abs() < 20),
            isTrue,
            reason: 'corner ($x, $y) in $found, turned by $turn',
          );
        }
      }
    });

    test('finds a magazine that is darker than the table in one place and brighter in another', () {
      // Along each edge the print changes between bright and dark, on a ground in between.
      final corners = [(120, 250), (790, 230), (810, 960), (105, 980)];
      final photo = photoOf(corners, ground: 125);
      for (final pixel in photo) {
        // The place on the sheet, which is almost a rectangle.
        final across = (pixel.x - 120) / 670, down = (pixel.y - 250) / 730;
        final left = 120 - 15 * down, right = 790 + 20 * down;
        final top = 250 - 20 * across, bottom = 980 - 20 * across;
        final u = (pixel.x - left) / (right - left), v = (pixel.y - top) / (bottom - top);
        if (u < 0 || v < 0 || u > 1 || v > 1) continue;
        final value = const [
          [230, 40, 215, 60],
          [35, 90, 200, 225],
          [220, 180, 50, 30],
          [50, 235, 25, 210],
        ][(v * 4).floor().clamp(0, 3)][(u * 4).floor().clamp(0, 3)];
        pixel.setRgb(value, value, value);
      }
      for (var turn = 0; turn < 4; turn++) {
        final found = findPaper(turn == 0 ? photo : img.copyRotate(photo, angle: 90 * turn));
        expect(found, isNotNull, reason: 'turned by $turn');
        final back = found!.turned(-turn).corners;
        for (final (x, y) in corners) {
          expect(
            back.any((corner) => (corner.x * 900 - x).abs() < 20 && (corner.y * 1200 - y).abs() < 20),
            isTrue,
            reason: 'corner ($x, $y) in $found, turned by $turn',
          );
        }
      }
    });

    test('is quick enough for the live view of a camera', () {
      final photo = photoOf([(250, 200), (650, 220), (780, 1000), (120, 960)]);
      final small = img.copyResize(photo, width: 192, height: 256);
      final gray = Uint8List(192 * 256);
      for (final pixel in small) {
        gray[pixel.y * 192 + pixel.x] = pixel.luminance.round();
      }
      final watch = Stopwatch()..start();
      for (var n = 0; n < 10; n++) {
        expect(findPaperInGray(gray, 192, 256), isNotNull);
      }
      final each = watch.elapsedMilliseconds / 10;
      printOnFailure('one search took $each ms');
      expect(each, lessThan(60));
    });

    test('finds nothing where the picture is all paper or all table', () {
      expect(findPaper(img.Image(width: 300, height: 400)..clear(img.ColorRgb8(230, 230, 230))), isNull);
      expect(findPaper(img.Image(width: 300, height: 400)..clear(img.ColorRgb8(30, 30, 30))), isNull);
      expect(findPaper(photoOf([(0, 0), (899, 0), (899, 1199), (0, 1199)])), isNull);
    });

    test('takes no bright thing without four corners for a sheet', () {
      final photo = img.Image(width: 600, height: 600)..clear(img.ColorRgb8(30, 30, 30));
      // A bright L.
      img.fillRect(photo, x1: 100, y1: 100, x2: 200, y2: 500, color: img.ColorRgb8(240, 240, 240));
      img.fillRect(photo, x1: 100, y1: 400, x2: 500, y2: 500, color: img.ColorRgb8(240, 240, 240));
      expect(findPaper(photo), isNull);
    });
  });

  group('preparing a page', () {
    test('cuts the sheet out of a photo and keeps the photo', () {
      final corners = [(250, 200), (650, 220), (780, 1000), (120, 960)];
      final photo = img.encodeJpg(photoOf(corners), quality: 90);

      final prepared = preparePageNow(photo, const PageProcessing(), photo: true);

      expect(prepared.quad, isNotNull);
      expect(prepared.raw, same(photo));
      final sheet = img.decodeJpg(prepared.jpeg)!;
      expect(sheet.width, closeTo(661, 30));
      expect(sheet.height, closeTo(791, 30));
      expect(sheet.getPixel(12, 12).r, greaterThan(180));
    });

    test('makes a large photo smaller', () {
      final large = img.encodeJpg(img.Image(width: 4000, height: 2000)..clear(img.ColorRgb8(200, 200, 200)));
      final kept = img.decodeJpg(preparePageNow(large, const PageProcessing(), photo: true).raw)!;
      expect((kept.width, kept.height), (3000, 1500));
    });

    test('turns a receipt lying askew on the glass upright, as before', () {
      // A white lid, on it a receipt with a gray rim and lines of print, lying askew by 8 degrees.
      final receipt = img.Image(width: 300, height: 700, numChannels: 4)
        ..clear(img.ColorRgba8(215, 215, 215, 255));
      img.fillRect(receipt, x1: 4, y1: 4, x2: 295, y2: 695, color: img.ColorRgb8(250, 250, 250));
      for (var y = 40; y < 660; y += 24) {
        img.fillRect(
          receipt,
          x1: 30,
          y1: y,
          x2: 30 + 120 + (y * 7) % 110,
          y2: y + 8,
          color: img.ColorRgb8(20, 20, 20),
        );
      }
      final glass = img.Image(width: 1000, height: 1400)..clear(img.ColorRgb8(255, 255, 255));
      img.compositeImage(
        glass,
        img.copyRotate(receipt, angle: 8, interpolation: img.Interpolation.linear),
        dstX: 300,
        dstY: 250,
      );
      final scan = img.encodeJpg(glass, quality: 92);

      final prepared = preparePageNow(scan, const PageProcessing(straighten: true, trim: true), photo: false);

      expect(prepared.quad, isNotNull);
      expect(prepared.raw, same(scan));
      final page = img.decodeJpg(prepared.jpeg)!;
      // About the size of the receipt, upright: higher than wide by the ratio of the receipt.
      expect(page.width, closeTo(300, 60));
      expect(page.height, closeTo(700, 60));
      // The angle the top edge of the quad has is that of the receipt.
      final quad = prepared.quad!;
      final angle = math.atan2(
        (quad.topRight.y - quad.topLeft.y) * 1400,
        (quad.topRight.x - quad.topLeft.x) * 1000,
      );
      expect(angle * 180 / math.pi, closeTo(8, 1));
    });

    test('leaves a page alone that nothing is to be done to', () {
      final scan = img.encodeJpg(img.Image(width: 200, height: 300)..clear(img.ColorRgb8(255, 255, 255)));
      final prepared = preparePageNow(scan, const PageProcessing(), photo: false);
      expect(prepared.quad, isNull);
      expect(prepared.jpeg, same(scan));
    });
  });
}
