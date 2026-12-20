import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// A point of a picture, as parts of its width and its height: (0, 0) is the top left corner,
/// (1, 1) the bottom right one.
typedef Corner = ({double x, double y});

/// The four corners of the paper in a picture, in the order they have on the paper when it
/// stands upright.
///
/// The corners are parts of the width and height of the picture, so that they mean the same in
/// a small copy of it. A corner may lie outside the picture.
class Quad {
  const Quad(this.topLeft, this.topRight, this.bottomRight, this.bottomLeft);

  /// The whole picture.
  static const whole = Quad((x: 0, y: 0), (x: 1, y: 0), (x: 1, y: 1), (x: 0, y: 1));

  final Corner topLeft;
  final Corner topRight;
  final Corner bottomRight;
  final Corner bottomLeft;

  List<Corner> get corners => [topLeft, topRight, bottomRight, bottomLeft];

  /// This quad with the corner at [index] of [corners] moved to [corner].
  Quad withCorner(int index, Corner corner) {
    final moved = corners..[index] = corner;
    return Quad(moved[0], moved[1], moved[2], moved[3]);
  }

  /// Whether this is the whole picture, give or take what nobody sees.
  bool get isWhole {
    const whole = Quad.whole;
    for (var n = 0; n < 4; n++) {
      if ((corners[n].x - whole.corners[n].x).abs() > 0.002 ||
          (corners[n].y - whole.corners[n].y).abs() > 0.002) {
        return false;
      }
    }
    return true;
  }

  /// Whether the corners go around clockwise without the outline crossing itself or folding in.
  bool get isConvex {
    final points = corners;
    for (var n = 0; n < 4; n++) {
      final a = points[n], b = points[(n + 1) % 4], c = points[(n + 2) % 4];
      if ((b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x) <= 0) {
        return false;
      }
    }
    return true;
  }

  /// The part of the picture the quad covers, 1 for the whole picture.
  double get area {
    final points = corners;
    var sum = 0.0;
    for (var n = 0; n < 4; n++) {
      final a = points[n], b = points[(n + 1) % 4];
      sum += a.x * b.y - b.x * a.y;
    }
    return sum.abs() / 2;
  }

  @override
  String toString() => corners.map((c) => '(${c.x.toStringAsFixed(3)}, ${c.y.toStringAsFixed(3)})').join(' ');
}

/// The paper inside [quad] of [picture], seen from straight above: a rectangle as wide and as
/// high as the quad is in the picture.
///
/// That cuts the paper out, turns it upright and takes out the slant of a photo, all in one
/// step. What lies outside the picture gets the color [fill], or that of the nearest edge.
img.Image warp(img.Image picture, Quad quad, {(int, int, int)? fill}) {
  final source = picture.numChannels == 3 && picture.format == img.Format.uint8 && !picture.hasPalette
      ? picture
      : picture.convert(format: img.Format.uint8, numChannels: 3);
  final sw = source.width, sh = source.height;
  final pixels = source.toUint8List();
  final stride = pixels.length ~/ sh;

  final x0 = quad.topLeft.x * sw, y0 = quad.topLeft.y * sh;
  final x1 = quad.topRight.x * sw, y1 = quad.topRight.y * sh;
  final x2 = quad.bottomRight.x * sw, y2 = quad.bottomRight.y * sh;
  final x3 = quad.bottomLeft.x * sw, y3 = quad.bottomLeft.y * sh;

  double length(double ax, double ay, double bx, double by) =>
      math.sqrt((bx - ax) * (bx - ax) + (by - ay) * (by - ay));
  final width = math.max(1, math.max(length(x0, y0, x1, y1), length(x3, y3, x2, y2)).round());
  final height = math.max(1, math.max(length(x0, y0, x3, y3), length(x1, y1, x2, y2)).round());

  // The projection that takes the unit square to the quad.
  final dx1 = x1 - x2, dx2 = x3 - x2, sx = x0 - x1 + x2 - x3;
  final dy1 = y1 - y2, dy2 = y3 - y2, sy = y0 - y1 + y2 - y3;
  final det = dx1 * dy2 - dy1 * dx2;
  final g = det == 0 ? 0.0 : (sx * dy2 - dx2 * sy) / det;
  final h = det == 0 ? 0.0 : (dx1 * sy - sx * dy1) / det;
  final a = x1 - x0 + g * x1, b = x3 - x0 + h * x3, c = x0;
  final d = y1 - y0 + g * y1, e = y3 - y0 + h * y3, f = y0;

  final out = Uint8List(width * height * 3);
  var at = 0;
  for (var py = 0; py < height; py++) {
    final v = (py + 0.5) / height;
    for (var px = 0; px < width; px++) {
      final u = (px + 0.5) / width;
      final w = g * u + h * v + 1;
      var x = (a * u + b * v + c) / w - 0.5;
      var y = (d * u + e * v + f) / w - 0.5;
      if (fill != null && (x < -0.5 || y < -0.5 || x > sw - 0.5 || y > sh - 0.5)) {
        out[at++] = fill.$1;
        out[at++] = fill.$2;
        out[at++] = fill.$3;
        continue;
      }
      x = x < 0 ? 0 : (x > sw - 1 ? sw - 1.0 : x);
      y = y < 0 ? 0 : (y > sh - 1 ? sh - 1.0 : y);
      final ix = x.floor(), iy = y.floor();
      final fx = x - ix, fy = y - iy;
      final ix1 = ix + 1 < sw ? ix + 1 : ix, iy1 = iy + 1 < sh ? iy + 1 : iy;
      final p00 = iy * stride + ix * 3, p10 = iy * stride + ix1 * 3;
      final p01 = iy1 * stride + ix * 3, p11 = iy1 * stride + ix1 * 3;
      final w00 = (1 - fx) * (1 - fy), w10 = fx * (1 - fy), w01 = (1 - fx) * fy, w11 = fx * fy;
      for (var channel = 0; channel < 3; channel++) {
        out[at++] =
            (pixels[p00 + channel] * w00 +
                    pixels[p10 + channel] * w10 +
                    pixels[p01 + channel] * w01 +
                    pixels[p11 + channel] * w11)
                .round();
      }
    }
  }
  return img.Image.fromBytes(width: width, height: height, bytes: out.buffer, numChannels: 3);
}

/// Finds a sheet of paper in a photo: something bright with four corners on a darker ground.
///
/// Answers `null` if the photo shows no such thing: the paper fills the picture, the ground is
/// as bright as the paper, or what is bright has no four corners.
Quad? findPaper(img.Image photo) {
  // A small copy is enough to see where the paper is, and it leaves out the print on it.
  const long = 240;
  final scale = long / math.max(photo.width, photo.height);
  final small = scale < 1
      ? img.copyResize(
          photo,
          width: math.max(8, (photo.width * scale).round()),
          height: math.max(8, (photo.height * scale).round()),
          interpolation: img.Interpolation.average,
        )
      : photo;
  final w = small.width, h = small.height;
  final blurred = img.gaussianBlur(small.clone(), radius: 2);
  final light = Uint8List(w * h);
  final counts = List.filled(256, 0);
  for (final pixel in blurred) {
    final value = pixel.luminance.round().clamp(0, 255);
    light[pixel.y * w + pixel.x] = value;
    counts[value]++;
  }

  // The brightness that parts paper and ground best (Otsu).
  final total = w * h;
  var sumAll = 0.0;
  for (var value = 0; value < 256; value++) {
    sumAll += value * counts[value];
  }
  var below = 0, sumBelow = 0.0, best = -1.0, threshold = 128;
  for (var value = 0; value < 256; value++) {
    below += counts[value];
    if (below == 0) continue;
    final above = total - below;
    if (above == 0) break;
    sumBelow += value * counts[value];
    final meanBelow = sumBelow / below, meanAbove = (sumAll - sumBelow) / above;
    final between = below * above * (meanBelow - meanAbove) * (meanBelow - meanAbove);
    if (between > best) {
      best = between;
      threshold = value;
    }
  }
  // The largest bright patch is the paper.
  final label = Int32List(w * h);
  var largest = 0, largestSize = 0, next = 0;
  final stack = <int>[];
  for (var start = 0; start < total; start++) {
    if (light[start] <= threshold || label[start] != 0) continue;
    next++;
    var size = 0;
    label[start] = next;
    stack.add(start);
    while (stack.isNotEmpty) {
      final at = stack.removeLast();
      size++;
      final x = at % w, y = at ~/ w;
      void visit(int nx, int ny) {
        if (nx < 0 || ny < 0 || nx >= w || ny >= h) return;
        final n = ny * w + nx;
        if (light[n] > threshold && label[n] == 0) {
          label[n] = next;
          stack.add(n);
        }
      }

      visit(x - 1, y);
      visit(x + 1, y);
      visit(x, y - 1);
      visit(x, y + 1);
    }
    if (size > largestSize) {
      largestSize = size;
      largest = next;
    }
  }
  if (largestSize < total * 0.08) {
    return null;
  }

  // Its corners are the points that reach farthest towards the corners of the picture.
  var topLeft = (x: 0, y: 0), topRight = (x: 0, y: 0), bottomRight = (x: 0, y: 0), bottomLeft = (x: 0, y: 0);
  var minSum = 1 << 30, maxSum = -(1 << 30), minDiff = 1 << 30, maxDiff = -(1 << 30);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      if (label[y * w + x] != largest) continue;
      final sum = x + y, diff = x - y;
      if (sum < minSum) {
        minSum = sum;
        topLeft = (x: x, y: y);
      }
      if (sum > maxSum) {
        maxSum = sum;
        bottomRight = (x: x, y: y);
      }
      if (diff > maxDiff) {
        maxDiff = diff;
        topRight = (x: x, y: y);
      }
      if (diff < minDiff) {
        minDiff = diff;
        bottomLeft = (x: x, y: y);
      }
    }
  }
  Corner corner(({int x, int y}) point, double dx, double dy) =>
      (x: ((point.x + dx) / w).clamp(0.0, 1.0), y: ((point.y + dy) / h).clamp(0.0, 1.0));
  // A little inside the edge, so that no rim of the ground comes along.
  final quad = Quad(
    corner(topLeft, 1, 1),
    corner(topRight, 0, 1),
    corner(bottomRight, 0, 0),
    corner(bottomLeft, 1, 0),
  );

  if (!quad.isConvex) {
    return null;
  }
  // A sheet that reaches into every corner of the picture leaves nothing to cut away.
  var atCorners = true;
  for (var n = 0; n < 4; n++) {
    final corner = quad.corners[n], picture = Quad.whole.corners[n];
    if ((corner.x - picture.x).abs() > 0.03 || (corner.y - picture.y).abs() > 0.03) {
      atCorners = false;
    }
  }
  if (atCorners) {
    return null;
  }
  // A sheet fills its four corners. What is bright but has another shape is no sheet.
  final filled = largestSize / total / quad.area;
  if (filled < 0.8 || filled > 1.25) {
    return null;
  }
  return quad;
}
