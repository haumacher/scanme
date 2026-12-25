import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'quad.dart';

/// The longer side of the small gray picture a sheet is searched in, in dots. That is enough to
/// see where the paper is, leaves out the print on it, and is quick enough for the live view of
/// a camera.
const paperSearchSide = 256;

/// Finds a sheet of paper in a photo.
///
/// Answers `null` if the photo shows no sheet with four corners in view, or if the sheet fills
/// the picture.
Quad? findPaper(img.Image photo) {
  final scale = paperSearchSide / math.max(photo.width, photo.height);
  final small = scale < 1
      ? img.copyResize(
          photo,
          width: math.max(8, (photo.width * scale).round()),
          height: math.max(8, (photo.height * scale).round()),
          interpolation: img.Interpolation.average,
        )
      : photo;
  final gray = Uint8List(small.width * small.height);
  for (final pixel in small) {
    gray[pixel.y * small.width + pixel.x] = pixel.luminance.round().clamp(0, 255);
  }
  return findPaperInGray(gray, small.width, small.height);
}

/// Finds a sheet of paper in a small gray picture of [width] times [height] dots, one byte a dot.
///
/// The edges of the sheet are looked for first: four straight lines that are brighter on the
/// same side each, the inner or the outer one, and that enclose a good part of the picture.
/// That also finds a white sheet on a table nearly as bright, as long as its edge shows. Where
/// no four such lines are found, or only faint ones, a sheet with pictures up to its edges is
/// looked for, and then the largest bright patch with four corners.
Quad? findPaperInGray(Uint8List gray, int width, int height) {
  if (width < 16 || height < 16) {
    return null;
  }
  final smooth = _blurred(gray, width, height);
  final quad = findPaperByEdges(smooth, width, height) ?? _byBrightness(smooth, width, height);
  if (quad == null || !quad.isConvex) {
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
  return atCorners ? null : quad;
}

/// [gray] with every dot replaced by the mean of itself and its neighbors, twice.
Uint8List _blurred(Uint8List gray, int w, int h) {
  var from = gray;
  for (var pass = 0; pass < 2; pass++) {
    final to = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      final y0 = y > 0 ? y - 1 : y, y1 = y < h - 1 ? y + 1 : y;
      for (var x = 0; x < w; x++) {
        final x0 = x > 0 ? x - 1 : x, x1 = x < w - 1 ? x + 1 : x;
        to[y * w + x] =
            (from[y0 * w + x0] +
                from[y0 * w + x] +
                from[y0 * w + x1] +
                from[y * w + x0] +
                from[y * w + x] +
                from[y * w + x1] +
                from[y1 * w + x0] +
                from[y1 * w + x] +
                from[y1 * w + x1] +
                4) ~/
            9;
      }
    }
    from = to;
  }
  return from;
}

/// A straight line in the picture: the points p with `nx * p.x + ny * p.y = c`. The normal
/// (nx, ny) has the length 1 and points to the brighter side.
class _Line {
  _Line(this.nx, this.ny, this.c, this.votes, {this.rim = false});

  final double nx, ny, c;
  final int votes;

  /// Whether this is no edge that was found but a rim of the picture, which a sheet that
  /// reaches out of the picture ends at.
  final bool rim;

  double get angle => math.atan2(ny, nx);

  /// Where this line crosses [other], `null` if the two run side by side.
  (double, double)? cross(_Line other) {
    final det = nx * other.ny - ny * other.nx;
    if (det.abs() < 1e-6) {
      return null;
    }
    return ((c * other.ny - ny * other.c) / det, (nx * other.c - c * other.nx) / det);
  }
}

double _angleBetween(double a, double b) {
  var d = (a - b).abs() % (2 * math.pi);
  if (d > math.pi) d = 2 * math.pi - d;
  return d;
}

/// The sheet by its edges alone, in a gray picture that is smoothed already. `null` if no four
/// edges enclose a sheet.
Quad? findPaperByEdges(Uint8List gray, int w, int h) {
  // How fast the brightness changes at every dot, and in which direction it grows.
  final strength = Uint16List(w * h);
  final direction = Float32List(w * h);
  final counts = Int32List(1024);
  for (var y = 1; y < h - 1; y++) {
    for (var x = 1; x < w - 1; x++) {
      final at = y * w + x;
      final gx =
          gray[at - w + 1] +
          2 * gray[at + 1] +
          gray[at + w + 1] -
          gray[at - w - 1] -
          2 * gray[at - 1] -
          gray[at + w - 1];
      final gy =
          gray[at + w - 1] +
          2 * gray[at + w] +
          gray[at + w + 1] -
          gray[at - w - 1] -
          2 * gray[at - w] -
          gray[at - w + 1];
      final value = math.min(1023, math.sqrt(gx * gx + gy * gy).round());
      strength[at] = value;
      direction[at] = math.atan2(gy, gx);
      counts[value]++;
    }
  }
  // An edge is what changes faster than most dots do, and clearly at all.
  var threshold = 1023, above = 0;
  final wanted = (w * h * 0.18).round();
  while (threshold > 24 && above + counts[threshold] <= wanted) {
    above += counts[threshold];
    threshold--;
  }
  threshold = math.max(threshold, 24);

  // Every dot of an edge votes for the lines through it that run across its direction.
  final diagonal = math.sqrt(w * w + h * h).ceil();
  const angles = 360;
  final rhos = 2 * diagonal + 1;
  final votes = Int32List(angles * rhos);
  final cosines = [for (var t = 0; t < angles; t++) math.cos(t * math.pi / 180)];
  final sines = [for (var t = 0; t < angles; t++) math.sin(t * math.pi / 180)];
  final edgeDots = <int>[];
  for (var y = 1; y < h - 1; y++) {
    for (var x = 1; x < w - 1; x++) {
      final at = y * w + x;
      if (strength[at] < threshold) continue;
      edgeDots.add(at);
      final t0 = (direction[at] * 180 / math.pi).round();
      for (var dt = -3; dt <= 3; dt++) {
        final t = (t0 + dt + 720) % angles;
        final rho = (x * cosines[t] + y * sines[t]).round() + diagonal;
        votes[t * rhos + rho]++;
      }
    }
  }

  // A line that is found may run on where the edge is fainter: a sheet on a ground nearly as
  // bright as itself in one corner.
  final faint = math.max(16, threshold ~/ 3);

  // The lines most dots agree on, no two of them nearly the same.
  final least = (math.min(w, h) * 0.18).round();
  final cells = <int>[];
  for (var cell = 0; cell < votes.length; cell++) {
    if (votes[cell] >= least) cells.add(cell);
  }
  cells.sort((a, b) => votes[b].compareTo(votes[a]));
  final rough = <(int, int, int)>[];
  for (final cell in cells) {
    final t = cell ~/ rhos, rho = cell % rhos - diagonal;
    var taken = false;
    for (final (ot, orho, _) in rough) {
      var dt = (t - ot).abs();
      if (dt > 180) dt = 360 - dt;
      if (dt < 9 && (rho - orho).abs() < 9) {
        taken = true;
        break;
      }
    }
    if (!taken) {
      rough.add((t, rho, votes[cell]));
      if (rough.length >= 60) break;
    }
  }
  if (rough.length < 4) {
    return null;
  }

  // Each line laid exactly through the dots that voted for it.
  final lines = <_Line>[];
  for (final (t, rho, count) in rough) {
    final nx = cosines[t], ny = sines[t];
    final angle = t * math.pi / 180;
    var n = 0, sumX = 0.0, sumY = 0.0, sumXX = 0.0, sumYY = 0.0, sumXY = 0.0;
    for (final at in edgeDots) {
      final x = at % w, y = at ~/ w;
      if ((x * nx + y * ny - rho).abs() > 2.5) continue;
      if (_angleBetween(direction[at], angle) > 0.3) continue;
      n++;
      sumX += x;
      sumY += y;
      sumXX += x * x;
      sumYY += y * y;
      sumXY += x * y;
    }
    if (n < least) {
      lines.add(_Line(nx, ny, rho.toDouble(), count));
      continue;
    }
    final meanX = sumX / n, meanY = sumY / n;
    final xx = sumXX / n - meanX * meanX, yy = sumYY / n - meanY * meanY, xy = sumXY / n - meanX * meanY;
    // The line runs the way the dots spread most; its normal stands across that.
    final along = 0.5 * math.atan2(2 * xy, xx - yy);
    var fx = -math.sin(along), fy = math.cos(along);
    if (fx * nx + fy * ny < 0) {
      fx = -fx;
      fy = -fy;
    }
    lines.add(_Line(fx, fy, fx * meanX + fy * meanY, count));
  }

  // The print on a sheet makes many lines side by side, and more of them than the sheet has
  // edges. Of the lines that run the same way, the strongest are kept and the outermost ones:
  // the edge of a sheet lies outside its print.
  final kept = <_Line>[];
  final grouped = List.filled(lines.length, false);
  for (var i = 0; i < lines.length; i++) {
    if (grouped[i]) continue;
    final group = <_Line>[];
    for (var j = i; j < lines.length; j++) {
      if (!grouped[j] && _angleBetween(lines[i].angle, lines[j].angle) < 0.21) {
        grouped[j] = true;
        group.add(lines[j]);
      }
    }
    // The lines come by their votes, the strongest first.
    final chosen = <_Line>{...group.take(3)};
    // How far a line lies out is measured along the way the group looks, at the middle of the
    // picture's width and height.
    double out(_Line line) => line.c - (line.nx * w / 2 + line.ny * h / 2);
    final byPlace = [...group]..sort((a, b) => out(a).compareTo(out(b)));
    chosen
      ..add(byPlace.first)
      ..add(byPlace.last);
    kept.addAll(chosen);
  }
  lines
    ..clear()
    ..addAll(kept);

  /// The part of the way from (x0, y0) to (x1, y1) that runs along an edge which is brighter
  /// on the side the normal of [line] points to.
  double support(_Line line, double x0, double y0, double x1, double y1) {
    final length = math.sqrt((x1 - x0) * (x1 - x0) + (y1 - y0) * (y1 - y0));
    final steps = math.max(1, length.round());
    final angle = line.angle;
    var hits = 0;
    for (var step = 0; step <= steps; step++) {
      final px = x0 + (x1 - x0) * step / steps, py = y0 + (y1 - y0) * step / steps;
      var hit = false;
      for (var off = -1; off <= 1 && !hit; off++) {
        final x = (px + off * line.nx).round(), y = (py + off * line.ny).round();
        if (x < 1 || y < 1 || x >= w - 1 || y >= h - 1) continue;
        final at = y * w + x;
        if (strength[at] >= faint && _angleBetween(direction[at], angle) < 0.45) hit = true;
      }
      if (hit) hits++;
    }
    return hits / (steps + 1);
  }

  /// The brightness at a place, `null` outside the picture.
  int? dot(double px, double py) {
    final x = px.round(), y = py.round();
    return x < 0 || y < 0 || x >= w || y >= h ? null : gray[y * w + x];
  }

  // Four lines make a sheet if the brighter side of each is the inside (a bright sheet), or of
  // each the outside (a dark sheet on a bright ground).
  // A sheet seen whole is taken before one that ends at a rim of the picture.
  Quad? best, bestAtRim;
  var bestScore = 0.0, bestScoreAtRim = 0.0, bestSupport = 0.0;
  for (final inside in [1.0, -1.0]) {
    // Pairs of lines that face each other with room between them.
    final pairs = <(_Line, _Line)>[];
    final sidesToTry = [
      ...lines,
      // The rims of the picture, looking the way the edges of such a sheet do.
      _Line(inside, 0, inside * 1, 0, rim: true),
      _Line(-inside, 0, -inside * (w - 2), 0, rim: true),
      _Line(0, inside, inside * 1, 0, rim: true),
      _Line(0, -inside, -inside * (h - 2), 0, rim: true),
    ];
    for (var i = 0; i < sidesToTry.length; i++) {
      for (var j = i + 1; j < sidesToTry.length; j++) {
        final a = sidesToTry[i], b = sidesToTry[j];
        if (_angleBetween(a.angle, b.angle) < math.pi - 0.6) continue;
        // The distance from one line to the other, measured into the sheet.
        final between = -inside * (a.c + b.c);
        if (between < math.min(w, h) * 0.15) continue;
        pairs.add((a, b));
      }
    }
    for (var p = 0; p < pairs.length; p++) {
      for (var q = p + 1; q < pairs.length; q++) {
        final (a, b) = pairs[p];
        final (c, d) = pairs[q];
        // A sheet may reach out of the picture on one side: a long receipt does.
        if ([a, b, c, d].where((line) => line.rim).length > 1) continue;
        final turn = _angleBetween(a.angle, c.angle);
        if (turn < 0.9 || turn > math.pi - 0.9) continue;
        final corners = [a.cross(c), c.cross(b), b.cross(d), d.cross(a)];
        if (corners.contains(null)) continue;
        final points = [for (final corner in corners) corner!];
        var inView = true;
        for (final (x, y) in points) {
          if (x < -0.04 * w || y < -0.04 * h || x > 1.04 * w || y > 1.04 * h) inView = false;
        }
        if (!inView) continue;
        final quad = _ordered(points, w, h);
        if (quad == null) continue;
        final area = quad.area;
        if (area < 0.10) continue;
        // Every side has to run along an edge for the most part.
        final sides = [(a, 3, 0), (c, 0, 1), (b, 1, 2), (d, 2, 3)];
        final parts = <double>[];
        var sum = 0.0, weakest = 1.0;
        for (final (line, from, to) in sides) {
          final (x0, y0) = points[from];
          final (x1, y1) = points[to];
          // A rim counts as little as an edge may: the sheet seen whole is the better find.
          final part = line.rim ? 0.45 : support(line, x0, y0, x1, y1);
          parts.add(part);
          sum += part;
          if (part < weakest) weakest = part;
        }
        if (weakest < 0.45) continue;
        // What lies just inside every side has to be sheet. An edge of the table next to the
        // sheet is straight and strong as well, but has table on both of its sides.
        final cx = (points[0].$1 + points[1].$1 + points[2].$1 + points[3].$1) / 4;
        final cy = (points[0].$2 + points[1].$2 + points[2].$2 + points[3].$2) / 4;
        var sheetInside = true;
        final tones = <int>[], grounds = <int>[], atRims = <(int, int)>[];
        // The sides that may lie in the shade: the tone, how much darker or brighter the sheet is
        // farther in, and how much the ground beside the side differs, if any is in the picture.
        final shaded = <(int, int, int?)>[];
        for (var side = 0; side < 4; side++) {
          final (line, from, to) = sides[side];
          final (x0, y0) = points[from];
          final (x1, y1) = points[to];
          final near = <int>[], beyond = <int>[], farBeyond = <int>[];
          // Farther in, at depths that no ruling of the sheet falls in step with.
          final deep = <int>[];
          for (var step = 3; step <= 17; step++) {
            final px = x0 + (x1 - x0) * step / 20, py = y0 + (y1 - y0) * step / 20;
            final dotNear = dot(px + inside * 4 * line.nx, py + inside * 4 * line.ny);
            final dotBeyond = dot(px - inside * 4 * line.nx, py - inside * 4 * line.ny);
            if (dotNear != null) near.add(dotNear);
            if (dotBeyond != null) beyond.add(dotBeyond);
            final dotFar = dot(px - inside * 9 * line.nx, py - inside * 9 * line.ny);
            if (dotFar != null) farBeyond.add(dotFar);
            for (final part in const [0.25, 0.3, 0.36, 0.43, 0.5]) {
              final dotDeep = dot(px + (cx - px) * part, py + (cy - py) * part);
              if (dotDeep != null) deep.add(dotDeep);
            }
          }
          if (near.length < 8 || deep.length < 40) continue;
          // At a rim the sheet goes on with its print, which is left out as farther in.
          near.sort();
          final here = line.rim
              ? near[((inside > 0 ? 0.75 : 0.25) * (near.length - 1)).round()]
              : _median(near);
          // Print makes a bright sheet darker where it is, and a dark one brighter: the sheet
          // itself is what shows between the print.
          deep.sort();
          final sheet = deep[((inside > 0 ? 0.75 : 0.25) * (deep.length - 1)).round()];
          final uneven = (here - sheet).abs();
          if (line.rim) {
            atRims.add((here, uneven));
            continue;
          }
          tones.add(here);
          final ground = beyond.length < 8 ? null : _median(beyond);
          final clear = parts[side] >= 0.9;
          // A side close to the rim of the picture has nothing beyond it to compare with.
          if (ground == null) {
            if (clear) shaded.add((here, uneven, null));
            continue;
          }
          // The sheet may be lit unevenly, but less so than it differs from what is around it.
          grounds.add(ground);
          var step = (here - ground).abs();
          // Behind a line of print, or a fold, the sheet goes on: that is no edge of it.
          if (farBeyond.length >= 8) step = math.min(step, (here - _median(farBeyond)).abs());
          if (clear) shaded.add((here, uneven, step));
          if (step < 8 || uneven > 12 && uneven > 0.6 * step) {
            sheetInside = false;
            break;
          }
        }
        if (!sheetInside) continue;
        if (tones.length > 1) {
          // A sheet has one color along all of its edges, as far as the light lets it: a side
          // that runs through something else, as the things beside the sheet, shows another.
          final middle = _median([...tones]);
          // The shade of the phone or of a hand makes one side much darker than the others. It
          // does so little by little, so that the sheet farther in is nearly as dark, and it
          // leaves the edge as clear as it was. Only a sheet with ground on every side is given
          // that: a line of print has more of the sheet beyond it.
          final around = grounds.isEmpty ? middle : _median([...grounds]);
          final onGround = grounds.every((ground) => (ground - around).abs() < (ground - middle).abs());
          bool inShade(int tone) => shaded.any((side) {
            final (here, uneven, beside) = side;
            final step = beside ?? (here - around).abs();
            return onGround && here == tone && here > 0.5 * middle && uneven <= 0.4 * step;
          });
          if (tones.any((tone) => (tone - middle).abs() > math.max(25, 0.25 * middle) && !inShade(tone))) {
            continue;
          }
        }
        if (atRims.isNotEmpty) {
          // At a rim the sheet goes on: what lies there looks like the sheet farther in, and
          // not like the ground the sheet lies on.
          if (grounds.isEmpty) continue;
          final ground = _median([...grounds]);
          if (atRims.any((rim) => rim.$2 > 12 && rim.$2 > 0.6 * (rim.$1 - ground).abs())) continue;
        }
        final score = sum / 4 * math.sqrt(area);
        if (atRims.isNotEmpty) {
          if (score > bestScoreAtRim) {
            bestScoreAtRim = score;
            bestAtRim = quad;
          }
        } else if (score > bestScore) {
          bestScore = score;
          bestSupport = sum / 4;
          best = quad;
        }
      }
    }
  }
  // Edges that show only in part may be those of a picture on the sheet.
  if (best == null || bestSupport < 0.85) {
    final printed = _byGround(gray, w, h, strength, direction, faint);
    if (printed != null && (best == null || printed.$2 > bestSupport)) {
      return printed.$1;
    }
  }
  return best ?? bestAtRim;
}

/// [line] laid exactly through the [dots] of an edge along it.
_Line _through(List<int> dots, Float32List direction, int w, _Line line) {
  var n = 0, sumX = 0.0, sumY = 0.0, sumXX = 0.0, sumYY = 0.0, sumXY = 0.0;
  for (final at in dots) {
    final x = at % w, y = at ~/ w;
    if ((x * line.nx + y * line.ny - line.c).abs() > 2) continue;
    final turn = _angleBetween(direction[at], line.angle);
    if (turn > 0.3 && turn < math.pi - 0.3) continue;
    n++;
    sumX += x;
    sumY += y;
    sumXX += x * x;
    sumYY += y * y;
    sumXY += x * y;
  }
  if (n < 8) return line;
  final meanX = sumX / n, meanY = sumY / n;
  final xx = sumXX / n - meanX * meanX, yy = sumYY / n - meanY * meanY, xy = sumXY / n - meanX * meanY;
  final along = 0.5 * math.atan2(2 * xy, xx - yy);
  var nx = -math.sin(along), ny = math.cos(along);
  if (nx * line.nx + ny * line.ny < 0) {
    nx = -nx;
    ny = -ny;
  }
  return _Line(nx, ny, nx * meanX + ny * meanY, line.votes);
}

/// The sheet by what is around it: four edges with the same ground beyond each of them.
///
/// A sheet with pictures up to its edges, as a magazine, is brighter than the table in one place
/// and darker in the next, even along the same edge. So here an edge counts whichever side of it
/// is the brighter one. Answers the sheet and the part of its sides that shows an edge.
(Quad, double)? _byGround(
  Uint8List gray,
  int w,
  int h,
  Uint16List strength,
  Float32List direction,
  int faint,
) {
  // The direction across an edge, no matter which side is brighter: 0 to 179 degrees.
  final diagonal = math.sqrt(w * w + h * h).ceil(), rhos = 2 * diagonal + 1;
  final votes = Int32List(180 * rhos);
  final cosines = [for (var t = 0; t < 180; t++) math.cos(t * math.pi / 180)];
  final sines = [for (var t = 0; t < 180; t++) math.sin(t * math.pi / 180)];
  // Of an edge only its crest counts, but that also where it is faint.
  final crest = <int>[];
  for (var y = 2; y < h - 2; y++) {
    for (var x = 2; x < w - 2; x++) {
      final at = y * w + x;
      if (strength[at] < faint) continue;
      final step = math.cos(direction[at]).round() + w * math.sin(direction[at]).round();
      if (strength[at] >= strength[at - step] && strength[at] > strength[at + step]) crest.add(at);
    }
  }
  // The print next to the edge turns its direction a little from dot to dot.
  for (final at in crest) {
    final t0 = (direction[at] * 180 / math.pi).round() + 360;
    for (var dt = -10; dt <= 10; dt++) {
      final t = (t0 + dt) % 180;
      final rho = ((at % w) * cosines[t] + (at ~/ w) * sines[t]).round() + diagonal;
      for (var off = math.max(0, rho - 1); off <= math.min(rhos - 1, rho + 1); off++) {
        votes[t * rhos + off]++;
      }
    }
  }
  final least = (math.min(w, h) * 0.4).round();
  final cells = [
    for (var cell = 0; cell < votes.length; cell++)
      if (votes[cell] >= least) cell,
  ]..sort((a, b) => votes[b].compareTo(votes[a]));
  final lines = <_Line>[];
  final taken = <(int, int)>[];
  for (final cell in cells) {
    final t = cell ~/ rhos, rho = cell % rhos - diagonal;
    if (taken.any((other) {
      final dt = (t - other.$1).abs();
      // Half a turn on, the same line has the opposite distance.
      return dt < 4 && (rho - other.$2).abs() < 4 || dt > 176 && (rho + other.$2).abs() < 4;
    })) {
      continue;
    }
    taken.add((t, rho));
    lines.add(_through(crest, direction, w, _Line(cosines[t], sines[t], rho.toDouble(), votes[cell])));
    if (lines.length >= 60) break;
  }

  double support(_Line line, (double, double) from, (double, double) to) {
    final dx = to.$1 - from.$1, dy = to.$2 - from.$2;
    final steps = math.max(1, math.sqrt(dx * dx + dy * dy).round());
    var hits = 0;
    for (var step = 0; step <= steps; step++) {
      final px = from.$1 + dx * step / steps, py = from.$2 + dy * step / steps;
      for (var off = -2; off <= 2; off++) {
        final x = (px + off * line.nx).round(), y = (py + off * line.ny).round();
        if (x < 1 || y < 1 || x >= w - 1 || y >= h - 1) continue;
        final at = y * w + x;
        if (strength[at] < faint) continue;
        final turn = _angleBetween(direction[at], line.angle);
        if (turn < 0.45 || turn > math.pi - 0.45) {
          hits++;
          break;
        }
      }
    }
    return hits / (steps + 1);
  }

  final pairs = <(_Line, _Line)>[];
  for (var i = 0; i < lines.length; i++) {
    for (var j = i + 1; j < lines.length; j++) {
      final a = lines[i], b = lines[j];
      final turn = _angleBetween(a.angle, b.angle);
      if (turn > 0.35 && turn < math.pi - 0.35) continue;
      // The distance between the two at the middle of the picture.
      final outA = a.c - (a.nx * w / 2 + a.ny * h / 2), outB = b.c - (b.nx * w / 2 + b.ny * h / 2);
      if ((turn < 1 ? outA - outB : outA + outB).abs() < math.min(w, h) * 0.2) continue;
      pairs.add((a, b));
    }
  }
  (Quad, double)? best;
  var bestScore = 0.0;
  for (var p = 0; p < pairs.length; p++) {
    for (var q = p + 1; q < pairs.length; q++) {
      final (a, b) = pairs[p];
      final (c, d) = pairs[q];
      final turn = _angleBetween(a.angle, c.angle);
      if (turn < 0.9 || turn > math.pi - 0.9) continue;
      final points = [?a.cross(c), ?c.cross(b), ?b.cross(d), ?d.cross(a)];
      if (points.length < 4) continue;
      if (points.any((at) => at.$1 < 0 || at.$2 < 0 || at.$1 > w - 1 || at.$2 > h - 1)) continue;
      final quad = _ordered(points, w, h);
      if (quad == null || quad.area < 0.10) continue;
      final root = math.sqrt(quad.area);
      if (root <= bestScore) continue;
      final sides = [(c, 0, 1), (b, 1, 2), (d, 2, 3), (a, 3, 0)];
      var sum = 0.0, clear = true;
      for (final (line, from, to) in sides) {
        final part = support(line, points[from], points[to]);
        sum += part;
        if (part < 0.7) {
          clear = false;
          break;
        }
      }
      if (!clear || sum / 4 * root <= bestScore) continue;
      // The same ground lies beyond every side.
      final cx = points.fold(0.0, (sum, at) => sum + at.$1) / 4,
          cy = points.fold(0.0, (sum, at) => sum + at.$2) / 4;
      final grounds = <int>[];
      for (final (line, from, to) in sides) {
        final (x0, y0) = points[from];
        final (x1, y1) = points[to];
        final outward = line.nx * cx + line.ny * cy > line.c ? -1 : 1;
        final beyond = <int>[];
        for (var step = 1; step <= 19; step++) {
          for (final depth in const [4, 6, 8]) {
            final x = (x0 + (x1 - x0) * step / 20 + outward * depth * line.nx).round();
            final y = (y0 + (y1 - y0) * step / 20 + outward * depth * line.ny).round();
            if (x >= 0 && y >= 0 && x < w && y < h) beyond.add(gray[y * w + x]);
          }
        }
        if (beyond.length < 20) continue;
        beyond.sort();
        final ground = beyond[beyond.length ~/ 2];
        if (beyond[beyond.length * 9 ~/ 10] - beyond[beyond.length ~/ 10] > math.max(30, 0.65 * ground)) {
          clear = false;
        }
        grounds.add(ground);
      }
      if (!clear || grounds.length < 3) continue;
      final around = _median([...grounds]);
      // The shade of the phone may lie on one side.
      if (grounds.any((ground) => (ground - around).abs() > math.max(20, 0.5 * around))) continue;
      if (grounds.where((ground) => (ground - around).abs() > math.max(20, 0.25 * around)).length > 1) {
        continue;
      }
      bestScore = sum / 4 * root;
      best = (quad, sum / 4);
    }
  }
  return best;
}

int _median(List<int> values) {
  values.sort();
  return values[values.length ~/ 2];
}

/// The four [points], in dots, as a quad that starts at the corner nearest to the top left of
/// the picture and goes around clockwise, a little inside the edge so that no rim of the ground
/// comes along. `null` if the points do not go around a convex shape.
Quad? _ordered(List<(double, double)> points, int w, int h) {
  final cx = points.fold(0.0, (sum, p) => sum + p.$1) / 4, cy = points.fold(0.0, (sum, p) => sum + p.$2) / 4;
  final around = [...points]
    ..sort((p, q) => math.atan2(p.$2 - cy, p.$1 - cx).compareTo(math.atan2(q.$2 - cy, q.$1 - cx)));
  var first = 0;
  for (var n = 1; n < 4; n++) {
    if (around[n].$1 + around[n].$2 < around[first].$1 + around[first].$2) first = n;
  }
  Corner corner(int n) {
    final (x, y) = around[(first + n) % 4];
    // One dot towards the middle.
    final dx = cx - x, dy = cy - y;
    final length = math.max(1e-6, math.sqrt(dx * dx + dy * dy));
    return (x: ((x + dx / length) / w).clamp(0.0, 1.0), y: ((y + dy / length) / h).clamp(0.0, 1.0));
  }

  final quad = Quad(corner(0), corner(1), corner(2), corner(3));
  return quad.isConvex ? quad : null;
}

/// The sheet as the largest bright patch with four corners.
Quad? _byBrightness(Uint8List light, int w, int h) {
  final total = w * h;
  final counts = List.filled(256, 0);
  for (final value in light) {
    counts[value]++;
  }
  // The brightness that parts paper and ground best (Otsu).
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
  final label = Int32List(total);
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
  var topLeft = (0, 0), topRight = (0, 0), bottomRight = (0, 0), bottomLeft = (0, 0);
  var minSum = 1 << 30, maxSum = -(1 << 30), minDiff = 1 << 30, maxDiff = -(1 << 30);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      if (label[y * w + x] != largest) continue;
      final sum = x + y, diff = x - y;
      if (sum < minSum) {
        minSum = sum;
        topLeft = (x, y);
      }
      if (sum > maxSum) {
        maxSum = sum;
        bottomRight = (x, y);
      }
      if (diff > maxDiff) {
        maxDiff = diff;
        topRight = (x, y);
      }
      if (diff < minDiff) {
        minDiff = diff;
        bottomLeft = (x, y);
      }
    }
  }
  Corner corner((int, int) point, double dx, double dy) =>
      (x: ((point.$1 + dx) / w).clamp(0.0, 1.0), y: ((point.$2 + dy) / h).clamp(0.0, 1.0));
  final quad = Quad(
    corner(topLeft, 1, 1),
    corner(topRight, 0, 1),
    corner(bottomRight, 0, 0),
    corner(bottomLeft, 1, 0),
  );
  if (!quad.isConvex) {
    return null;
  }
  // A sheet fills its four corners. What is bright but has another shape is no sheet.
  final filled = largestSize / total / quad.area;
  return filled < 0.8 || filled > 1.25 ? null : quad;
}
