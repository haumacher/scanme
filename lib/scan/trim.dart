import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'quad.dart';

/// What stands out from the lid of the scanner on a scanned page: what is printed and, where it
/// shows, the edge of the sheet.
///
/// The page is looked at in cells of a grid. Cells that lie close together, as the letters of a
/// text do, form a patch, and a patch of a few cells only is taken for dust on the glass.
class PageContent {
  PageContent._(this.width, this.height, this.step, this._columns, this._rows, this.lid);

  /// The size of the page in points.
  final int width, height;

  /// The size of a cell in points.
  final int step;

  /// The cells that stand out, by column and row.
  final Int32List _columns, _rows;

  /// The color of the lid, as red, green and blue.
  final (int, int, int) lid;

  /// Whether nothing stands out.
  bool get isEmpty => _columns.isEmpty;

  /// About 3 mm of an A4 page, left around what stands out.
  int get _margin => (width > height ? width : height) ~/ 100;

  factory PageContent.of(img.Image page) {
    final width = page.width;
    final height = page.height;
    // A grid of about 800 cells along the longer side is fine enough and fast.
    final step = (width > height ? width : height) ~/ 800 + 1;
    final columns = (width + step - 1) ~/ step;
    final rows = (height + step - 1) ~/ step;

    // A cell is as dark as the darkest of a few points in it, so that thin strokes count.
    final darkest = Uint8List(columns * rows);
    final histogram = List.filled(256, 0);
    final hop = step < 3 ? 1 : step ~/ 3;
    for (var row = 0; row < rows; row++) {
      for (var column = 0; column < columns; column++) {
        var least = 255;
        for (var y = row * step; y < (row + 1) * step && y < height; y += hop) {
          for (var x = column * step; x < (column + 1) * step && x < width; x += hop) {
            final luminance = page.getPixel(x, y).luminance.toInt();
            histogram[luminance]++;
            if (luminance < least) least = luminance;
          }
        }
        darkest[row * columns + column] = least;
      }
    }

    // The background is what most of the lid looks like: the brightness nine in ten points stay
    // below.
    final points = histogram.fold(0, (sum, count) => sum + count);
    var background = 255;
    for (var below = points; background > 0; background--) {
      below -= histogram[background];
      if (below < points * 0.9) break;
    }
    final threshold = background - 28;

    // The color of the lid is that of the bright cells.
    var red = 0.0, green = 0.0, blue = 0.0, bright = 0;
    for (var row = 0; row < rows; row += 8) {
      for (var column = 0; column < columns; column += 8) {
        if (darkest[row * columns + column] < background - 10) continue;
        final pixel = page.getPixel(column * step, row * step);
        red += pixel.r;
        green += pixel.g;
        blue += pixel.b;
        bright++;
      }
    }
    final lid = bright == 0
        ? (background, background, background)
        : ((red / bright).round(), (green / bright).round(), (blue / bright).round());

    // Cells near a cell that stands out belong to the same patch: about 4 mm of an A4 page.
    final reach = (columns > rows ? columns : rows) ~/ 70 + 1;
    final near = Uint8List(columns * rows);
    for (var row = 0; row < rows; row++) {
      for (var column = 0; column < columns; column++) {
        if (darkest[row * columns + column] >= threshold) continue;
        for (var y = row - reach < 0 ? 0 : row - reach; y <= row + reach && y < rows; y++) {
          near.fillRange(
            y * columns + (column - reach < 0 ? 0 : column - reach),
            y * columns + (column + reach >= columns ? columns - 1 : column + reach) + 1,
            1,
          );
        }
      }
    }

    final found = <int>[];
    final pending = <int>[];
    for (var start = 0; start < near.length; start++) {
      if (near[start] != 1) continue;
      final patch = <int>[];
      near[start] = 2;
      pending.add(start);
      while (pending.isNotEmpty) {
        final cell = pending.removeLast();
        final x = cell % columns;
        final y = cell ~/ columns;
        if (darkest[cell] < threshold) {
          patch.add(cell);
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
      // A patch of a few cells is dust on the glass. Rather keep too much than cut something off.
      if (patch.length >= 48) {
        found.addAll(patch);
      }
    }

    return PageContent._(
      width,
      height,
      step,
      Int32List.fromList([for (final cell in found) cell % columns]),
      Int32List.fromList([for (final cell in found) cell ~/ columns]),
      lid,
    );
  }

  /// The box (left, top, right, bottom) around what stands out, or `null` if there is nothing to
  /// cut away.
  (int, int, int, int)? get box {
    if (isEmpty) {
      return null;
    }
    final left = (_columns.reduce(math.min) * step - _margin).clamp(0, width);
    final right = ((_columns.reduce(math.max) + 1) * step + _margin).clamp(0, width);
    final top = (_rows.reduce(math.min) * step - _margin).clamp(0, height);
    final bottom = ((_rows.reduce(math.max) + 1) * step + _margin).clamp(0, height);

    // Cutting away a sliver is not worth compressing the picture a second time.
    if ((right - left) > width * 0.92 && (bottom - top) > height * 0.92) {
      return null;
    }
    return (left, top, right, bottom);
  }

  /// A number that has nothing to do with [n] or with the numbers of its neighbors.
  static int _scatter(int n) {
    var mixed = (n + 0x9E3779B9) & 0xffffffff;
    mixed = ((mixed ^ (mixed >> 16)) * 0x85EBCA6B) & 0xffffffff;
    mixed = ((mixed ^ (mixed >> 13)) * 0xC2B2AE35) & 0xffffffff;
    return mixed ^ (mixed >> 16);
  }

  /// By how many degrees the paper lies askew, clockwise, between -45 and 45. 0 if that cannot be
  /// told.
  ///
  /// When the paper lies straight, the lines of a text and the edges of a sheet run along the
  /// rows and columns of the picture: counted row by row and column by column, what stands out
  /// then begins and ends abruptly. The angle is the one at which those steps are the sharpest.
  double get skew {
    if (isEmpty) {
      return 0;
    }
    // Some ten thousand cells tell the angle as well as all of them.
    final hop = _columns.length ~/ 30000 + 1;
    final reach = (width + height) ~/ step + 2;
    final across = Int32List(2 * reach);
    final down = Int32List(2 * reach);

    double gathered(double degrees) {
      final sine = math.sin(degrees * math.pi / 180);
      final cosine = math.cos(degrees * math.pi / 180);
      across.fillRange(0, across.length, 0);
      down.fillRange(0, down.length, 0);
      for (var n = 0; n < _columns.length; n++) {
        // Taking every so-manieth cell would leave stripes, which look like lines themselves:
        // the cells are picked without a pattern.
        final scattered = _scatter(n);
        if (scattered % hop != 0) continue;
        // Each cell stands for a point somewhere in it. Taking all of them at their corner would
        // make the grid itself look like lines at 45 degrees.
        final x = _columns[n] + (scattered >> 8 & 0xfff) / 0x1000;
        final y = _rows[n] + (scattered >> 20 & 0xfff) / 0x1000;
        down[(y * cosine - x * sine).floor() + reach]++;
        across[(x * cosine + y * sine).floor() + reach]++;
      }
      var sum = 0.0;
      for (final counts in [across, down]) {
        for (var n = 1; n < counts.length; n++) {
          final step = counts[n] - counts[n - 1];
          sum += step * step;
        }
      }
      return sum;
    }

    var best = 0.0;
    var most = gathered(0);
    void look(double degrees, double value) {
      if (value > most) {
        most = value;
        best = degrees;
      }
    }

    final rough = [for (var degrees = -45; degrees <= 45; degrees++) gathered(degrees.toDouble())];
    for (var n = 0; n < rough.length; n++) {
      look(n - 45, rough[n]);
    }
    final nearest = best;
    for (var tenths = -9; tenths <= 9; tenths++) {
      look(nearest + tenths / 10, gathered(nearest + tenths / 10));
    }
    // A picture without lines has no angle that stands out from the others: it is left as it lies.
    final usual = (rough..sort())[rough.length ~/ 2];
    return most < usual * 2 ? 0 : best;
  }

  /// The corners of what [straightened] keeps of the page, as they lie on the page as scanned:
  /// the paper lying askew by [degrees], and with [trim] only what stands out of it, with a
  /// small margin around.
  Quad quad(double degrees, {required bool trim}) {
    final sine = math.sin(degrees * math.pi / 180);
    final cosine = math.cos(degrees * math.pi / 180);
    final centerX = width / 2;
    final centerY = height / 2;

    var left = -centerX, right = centerX, top = -centerY, bottom = centerY;
    if (trim && !isEmpty) {
      left = top = double.infinity;
      right = bottom = double.negativeInfinity;
      for (var n = 0; n < _columns.length; n++) {
        final x = (_columns[n] + 0.5) * step - centerX;
        final y = (_rows[n] + 0.5) * step - centerY;
        final across = x * cosine + y * sine;
        final down = y * cosine - x * sine;
        if (across < left) left = across;
        if (across > right) right = across;
        if (down < top) top = down;
        if (down > bottom) bottom = down;
      }
      left -= step + _margin;
      top -= step + _margin;
      right += step + _margin;
      bottom += step + _margin;
    }
    Corner corner(double across, double down) => (
      x: (centerX + across * cosine - down * sine) / width,
      y: (centerY + across * sine + down * cosine) / height,
    );
    return Quad(corner(left, top), corner(right, top), corner(right, bottom), corner(left, bottom));
  }

  /// The page turned back by [degrees], so that a paper lying askew by that angle stands
  /// upright. With [trim], only what stands out is kept, with a small margin around it.
  ///
  /// What the scan does not show, as the corners that come into view by turning, has the color
  /// of the lid.
  img.Image straightened(img.Image page, double degrees, {required bool trim}) {
    final sine = math.sin(degrees * math.pi / 180);
    final cosine = math.cos(degrees * math.pi / 180);
    final centerX = width / 2;
    final centerY = height / 2;

    // The box of the new picture, in points around the middle of the page after turning.
    var left = -centerX, right = centerX, top = -centerY, bottom = centerY;
    if (trim && !isEmpty) {
      left = top = double.infinity;
      right = bottom = double.negativeInfinity;
      for (var n = 0; n < _columns.length; n++) {
        final x = (_columns[n] + 0.5) * step - centerX;
        final y = (_rows[n] + 0.5) * step - centerY;
        final across = x * cosine + y * sine;
        final down = y * cosine - x * sine;
        if (across < left) left = across;
        if (across > right) right = across;
        if (down < top) top = down;
        if (down > bottom) bottom = down;
      }
      left -= step + _margin;
      top -= step + _margin;
      right += step + _margin;
      bottom += step + _margin;
    }

    final result = img.Image(width: (right - left).ceil(), height: (bottom - top).ceil());
    final (red, green, blue) = lid;
    for (final pixel in result) {
      final across = left + pixel.x + 0.5;
      final down = top + pixel.y + 0.5;
      final x = centerX + across * cosine - down * sine - 0.5;
      final y = centerY + across * sine + down * cosine - 0.5;
      if (x < 0 || y < 0 || x > width - 1 || y > height - 1) {
        pixel.setRgb(red, green, blue);
      } else {
        final source = page.getPixelInterpolate(x, y, interpolation: img.Interpolation.linear);
        pixel.setRgb(source.r, source.g, source.b);
      }
    }
    return result;
  }
}

/// The box (left, top, right, bottom) around what stands out on [page], or `null` if there is
/// nothing to cut away.
(int, int, int, int)? contentBox(img.Image page) => PageContent.of(page).box;
