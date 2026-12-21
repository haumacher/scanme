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
  for (final pixel in page) {
    luminance[pixel.y * width + pixel.x] = pixel.luminance.toInt();
  }

  // Rims are looked for in a narrow band along the edges only. What lies farther in is the
  // page, and says how bright and of which color the paper is. That changes over the page
  // with the light, a photo being darker towards its rims, so it is taken cell by cell.
  final band = (width < height ? width : height) * 0.06;
  int depthOf(int x, int y) => [x, y, width - 1 - x, height - 1 - y].reduce((a, b) => a < b ? a : b);

  const cells = 24;
  int cellOf(int x, int y) => (y * cells ~/ height) * cells + x * cells ~/ width;
  final histograms = List.generate(cells * cells, (_) => Int32List(256));
  final seen = Int32List(cells * cells);
  for (var y = 0; y < height; y += 2) {
    for (var x = 0; x < width; x += 2) {
      if (depthOf(x, y) <= band) continue;
      final cell = cellOf(x, y);
      histograms[cell][luminance[y * width + x]]++;
      seen[cell]++;
    }
  }
  // The paper of a cell is what most of it looks like: the brightness four in five of its
  // points stay below.
  final paper = Float64List(cells * cells);
  final known = List.generate(cells * cells, (cell) => seen[cell] >= 16);
  if (!known.contains(true)) {
    return false;
  }
  for (var cell = 0; cell < cells * cells; cell++) {
    if (!known[cell]) continue;
    var value = 255;
    for (var below = seen[cell]; value > 0; value--) {
      below -= histograms[cell][value];
      if (below < seen[cell] * 0.8) break;
    }
    paper[cell] = value.toDouble();
  }
  final sums = Float64List(cells * cells * 3);
  final counts = Int32List(cells * cells);
  for (var y = 0; y < height; y += 2) {
    for (var x = 0; x < width; x += 2) {
      if (depthOf(x, y) <= band) continue;
      final cell = cellOf(x, y);
      if (!known[cell] || luminance[y * width + x] < paper[cell] * 0.9) continue;
      final pixel = page.getPixel(x, y);
      sums[cell * 3] += pixel.r;
      sums[cell * 3 + 1] += pixel.g;
      sums[cell * 3 + 2] += pixel.b;
      counts[cell]++;
    }
  }
  final colors = Float64List(cells * cells * 3);
  for (var cell = 0; cell < cells * cells; cell++) {
    if (!known[cell]) continue;
    for (var channel = 0; channel < 3; channel++) {
      colors[cell * 3 + channel] = sums[cell * 3 + channel] / counts[cell];
    }
  }
  // The cells in the band take what their neighbors farther in say.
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
      paper[cell] = neighbors.fold(0.0, (sum, neighbor) => sum + paper[neighbor]) / neighbors.length;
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

  // A rim starts where the edge is clearly darker than the paper beside it, and reaches as far
  // as it is not yet paper.
  final rim = Uint8List(width * height);
  final pending = <int>[];
  // Once around the picture. What is dark there for a short stretch only is print that the
  // edge of the picture cuts through, and stays.
  final around = <int>[
    for (var x = 0; x < width; x++) x,
    for (var y = 1; y < height; y++) y * width + width - 1,
    for (var x = width - 2; x >= 0; x--) (height - 1) * width + x,
    for (var y = height - 2; y > 0; y--) y * width,
  ];
  bool darkAt(int point) => luminance[point] < paper[cellOf(point % width, point ~/ width)] * 0.5;
  final least = (width < height ? width : height) * 0.03;
  // Starting where it is not dark, so that no stretch is cut in two.
  final first = around.indexWhere((point) => !darkAt(point));
  if (first < 0) {
    return false;
  }
  var stretch = <int>[];
  for (var n = 1; n <= around.length; n++) {
    final point = around[(first + n) % around.length];
    if (darkAt(point)) {
      stretch.add(point);
      continue;
    }
    if (stretch.length >= least) {
      for (final dark in stretch) {
        rim[dark] = 1;
        pending.add(dark);
      }
    }
    stretch = <int>[];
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
      final next = nextY * width + nextX;
      if (rim[next] == 0 &&
          depthOf(nextX, nextY) <= band &&
          luminance[next] < paper[cellOf(nextX, nextY)] * 0.78) {
        rim[next] = 1;
        pending.add(next);
      }
    }
  }

  // A rim is a sliver. What goes on as dark beyond the band is more than that: a part of the
  // table the page was not cut out of, or a part of the page. Painting the band of it only
  // would leave a step in it, so it stays as a whole.
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final point = y * width + x;
      if (rim[point] != 0 || depthOf(x, y) <= band || depthOf(x, y) > band + 1) continue;
      if (luminance[point] >= paper[cellOf(x, y)] * 0.78) continue;
      for (final (nextX, nextY) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]) {
        if (nextX < 0 || nextY < 0 || nextX >= width || nextY >= height) continue;
        final next = nextY * width + nextX;
        if (rim[next] == 1) {
          rim[next] = 0;
          pending.add(next);
        }
      }
    }
  }
  while (pending.isNotEmpty) {
    final point = pending.removeLast();
    final x = point % width;
    final y = point ~/ width;
    for (final (nextX, nextY) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]) {
      if (nextX < 0 || nextY < 0 || nextX >= width || nextY >= height) continue;
      final next = nextY * width + nextX;
      if (rim[next] == 1) {
        rim[next] = 0;
        pending.add(next);
      }
    }
  }
  if (!rim.contains(1)) {
    return false;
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
