import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// A patch of the page that stands out from the background.
class ContentPatch {
  /// How many cells of the grid stand out.
  int cells = 0;

  int left = 1 << 30, top = 1 << 30, right = -1, bottom = -1;

  void add(int x, int y) {
    cells++;
    if (x < left) left = x;
    if (x > right) right = x;
    if (y < top) top = y;
    if (y > bottom) bottom = y;
  }
}

/// The patches of [page] that stand out from its background, in cells of [step] points.
///
/// What lies close together, as the letters of a text do, is one patch.
List<ContentPatch> contentPatches(img.Image page, int step) {
  final columns = (page.width + step - 1) ~/ step;
  final rows = (page.height + step - 1) ~/ step;

  // A cell is as dark as the darkest of a few points in it, so that thin strokes count.
  final darkest = Uint8List(columns * rows);
  final histogram = List.filled(256, 0);
  final hop = step < 3 ? 1 : step ~/ 3;
  for (var row = 0; row < rows; row++) {
    for (var column = 0; column < columns; column++) {
      var least = 255;
      for (var y = row * step; y < (row + 1) * step && y < page.height; y += hop) {
        for (var x = column * step; x < (column + 1) * step && x < page.width; x += hop) {
          final luminance = page.getPixel(x, y).luminance.toInt();
          histogram[luminance]++;
          if (luminance < least) least = luminance;
        }
      }
      darkest[row * columns + column] = least;
    }
  }

  // The background is what most of the lid looks like: the brightness nine in ten points stay below.
  final points = histogram.fold(0, (sum, count) => sum + count);
  var background = 255;
  for (var below = points; background > 0; background--) {
    below -= histogram[background];
    if (below < points * 0.9) break;
  }
  final threshold = background - 28;

  // Cells near a cell that stands out belong to the same patch: about 4 mm of an A4 page.
  final reach = (columns > rows ? columns : rows) ~/ 70 + 1;
  final near = Uint8List(columns * rows);
  for (var row = 0; row < rows; row++) {
    for (var column = 0; column < columns; column++) {
      if (darkest[row * columns + column] >= threshold) continue;
      for (var y = row - reach < 0 ? 0 : row - reach; y <= row + reach && y < rows; y++) {
        for (var x = column - reach < 0 ? 0 : column - reach; x <= column + reach && x < columns; x++) {
          near[y * columns + x] = 1;
        }
      }
    }
  }

  final patches = <ContentPatch>[];
  final pending = <int>[];
  for (var start = 0; start < near.length; start++) {
    if (near[start] != 1) continue;
    final patch = ContentPatch();
    near[start] = 2;
    pending.add(start);
    while (pending.isNotEmpty) {
      final cell = pending.removeLast();
      final x = cell % columns;
      final y = cell ~/ columns;
      if (darkest[cell] < threshold) {
        patch.add(x, y);
      }
      for (final next in [
        if (x > 0) cell - 1,
        if (x < columns - 1) cell + 1,
        if (y > 0) cell - columns,
        if (y < rows - 1) cell + columns,
      ]) {
        if (near[next] == 1) {
          near[next] = 2;
          pending.add(next);
        }
      }
    }
    patches.add(patch);
  }
  return patches;
}

/// The box (left, top, right, bottom) around what stands out on [page], or `null` if there is
/// nothing to cut away.
///
/// What counts is everything that stands out from the lid of the scanner: what is printed and,
/// where it shows, the edge of the sheet.
(int, int, int, int)? contentBox(img.Image page) {
  final width = page.width;
  final height = page.height;
  // A grid of about 400 cells along the longer side is fine enough and fast.
  final step = (width > height ? width : height) ~/ 400 + 1;

  // A patch of a few cells is dust on the glass. Rather keep too much than cut something off.
  final patches = contentPatches(page, step).where((patch) => patch.cells >= 12).toList();
  if (patches.isEmpty) {
    return null;
  }
  var left = width, top = height, right = 0, bottom = 0;
  for (final patch in patches) {
    if (patch.left * step < left) left = patch.left * step;
    if (patch.top * step < top) top = patch.top * step;
    if ((patch.right + 1) * step > right) right = (patch.right + 1) * step;
    if ((patch.bottom + 1) * step > bottom) bottom = (patch.bottom + 1) * step;
  }

  // About 3 mm of an A4 page.
  final margin = (width > height ? width : height) ~/ 100;
  left = (left - margin).clamp(0, width);
  right = (right + margin).clamp(0, width);
  top = (top - margin).clamp(0, height);
  bottom = (bottom + margin).clamp(0, height);

  // Cutting away a sliver is not worth compressing the picture a second time.
  if ((right - left) > width * 0.92 && (bottom - top) > height * 0.92) {
    return null;
  }
  return (left, top, right, bottom);
}
