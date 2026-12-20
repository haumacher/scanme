import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Paints the dark rims of [page] in the color of the paper beside them. Results in whether
/// there was anything to paint.
///
/// A rim is what is left of a dark background where a page was not cut out exactly: dark, and
/// touching the edge of the picture. Only a narrow band along the edges is looked at, so that
/// what is printed on the page stays.
bool paintDarkEdges(img.Image page) {
  final width = page.width;
  final height = page.height;

  final luminance = Uint8List(width * height);
  final histogram = List.filled(256, 0);
  for (final pixel in page) {
    final value = pixel.luminance.toInt();
    luminance[pixel.y * width + pixel.x] = value;
    histogram[value]++;
  }

  // The paper is what most of the page looks like: the brightness four in five points stay below.
  var paper = 255;
  for (var below = width * height; paper > 0; paper--) {
    below -= histogram[paper];
    if (below < width * height * 0.8) break;
  }
  // A rim starts where the edge is clearly dark and reaches as far as it is not yet paper.
  final dark = paper * 0.5;
  final dim = paper * 0.78;
  final band = (width < height ? width : height) * 0.06;

  final rim = Uint8List(width * height);
  final pending = <int>[];
  void start(int x, int y) {
    final point = y * width + x;
    if (rim[point] == 0 && luminance[point] < dark) {
      rim[point] = 1;
      pending.add(point);
    }
  }

  for (var x = 0; x < width; x++) {
    start(x, 0);
    start(x, height - 1);
  }
  for (var y = 0; y < height; y++) {
    start(0, y);
    start(width - 1, y);
  }
  if (pending.isEmpty) {
    return false;
  }
  while (pending.isNotEmpty) {
    final point = pending.removeLast();
    final x = point % width;
    final y = point ~/ width;
    for (final (nextX, nextY) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]) {
      if (nextX < 0 || nextY < 0 || nextX >= width || nextY >= height) continue;
      final depth = [nextX, nextY, width - 1 - nextX, height - 1 - nextY].reduce((a, b) => a < b ? a : b);
      final next = nextY * width + nextX;
      if (rim[next] == 0 && depth <= band && luminance[next] < dim) {
        rim[next] = 1;
        pending.add(next);
      }
    }
  }

  // The blurred line between rim and paper belongs to the rim.
  const blur = 2;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      if (rim[y * width + x] != 1) continue;
      for (var nextY = y - blur < 0 ? 0 : y - blur; nextY <= y + blur && nextY < height; nextY++) {
        for (var nextX = x - blur < 0 ? 0 : x - blur; nextX <= x + blur && nextX < width; nextX++) {
          if (rim[nextY * width + nextX] == 0) rim[nextY * width + nextX] = 2;
        }
      }
    }
  }

  // The color of the paper changes over the page with the light: it is taken cell by cell from
  // the bright points that are no rim.
  const cells = 24;
  final sums = Float64List(cells * cells * 3);
  final counts = Int32List(cells * cells);
  for (var y = 0; y < height; y += 2) {
    for (var x = 0; x < width; x += 2) {
      final point = y * width + x;
      if (rim[point] != 0 || luminance[point] < paper * 0.9) continue;
      final cell = (y * cells ~/ height) * cells + x * cells ~/ width;
      final pixel = page.getPixel(x, y);
      sums[cell * 3] += pixel.r;
      sums[cell * 3 + 1] += pixel.g;
      sums[cell * 3 + 2] += pixel.b;
      counts[cell]++;
    }
  }
  if (!counts.any((count) => count > 0)) {
    return false;
  }
  final colors = Float64List(cells * cells * 3);
  final known = List.generate(cells * cells, (cell) => counts[cell] > 0);
  for (var cell = 0; cell < cells * cells; cell++) {
    if (known[cell]) {
      for (var channel = 0; channel < 3; channel++) {
        colors[cell * 3 + channel] = sums[cell * 3 + channel] / counts[cell];
      }
    }
  }
  // A cell without paper, as one that is all rim, takes the color of its neighbors.
  while (known.contains(false)) {
    final found = <int>[];
    for (var cell = 0; cell < cells * cells; cell++) {
      if (known[cell]) continue;
      final x = cell % cells;
      final y = cell ~/ cells;
      final neighbors = [
        if (x > 0) cell - 1,
        if (x < cells - 1) cell + 1,
        if (y > 0) cell - cells,
        if (y < cells - 1) cell + cells,
      ].where((neighbor) => known[neighbor]).toList();
      if (neighbors.isEmpty) continue;
      for (var channel = 0; channel < 3; channel++) {
        colors[cell * 3 + channel] =
            neighbors.fold(0.0, (sum, neighbor) => sum + colors[neighbor * 3 + channel]) / neighbors.length;
      }
      found.add(cell);
    }
    for (final cell in found) {
      known[cell] = true;
    }
  }

  // Between the middles of the cells the color changes evenly, so that no steps show.
  for (var y = 0; y < height; y++) {
    final cellY = ((y + 0.5) * cells / height - 0.5).clamp(0.0, cells - 1.0);
    final top = cellY.floor();
    final bottom = top + 1 < cells ? top + 1 : top;
    final weightY = cellY - top;
    for (var x = 0; x < width; x++) {
      if (rim[y * width + x] == 0) continue;
      final cellX = ((x + 0.5) * cells / width - 0.5).clamp(0.0, cells - 1.0);
      final left = cellX.floor();
      final right = left + 1 < cells ? left + 1 : left;
      final weightX = cellX - left;
      double channel(int index) {
        final above =
            colors[(top * cells + left) * 3 + index] * (1 - weightX) +
            colors[(top * cells + right) * 3 + index] * weightX;
        final below =
            colors[(bottom * cells + left) * 3 + index] * (1 - weightX) +
            colors[(bottom * cells + right) * 3 + index] * weightX;
        return above * (1 - weightY) + below * weightY;
      }

      page.setPixelRgb(x, y, channel(0).round(), channel(1).round(), channel(2).round());
    }
  }
  return true;
}
