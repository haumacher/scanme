import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'edges.dart';
import 'paper_finder.dart';
import 'quad.dart';
import 'trim.dart';

/// What is done to a page after the scan.
class PageProcessing {
  const PageProcessing({
    this.straighten = false,
    this.trim = false,
    this.cleanEdges = false,
    this.quarterTurns = 0,
  });

  /// Whether a paper lying askew is turned upright.
  final bool straighten;

  /// Whether the empty glass around what stands out is cut away.
  final bool trim;

  /// Whether dark rims are painted in the color of the paper.
  final bool cleanEdges;

  /// By how many quarter turns clockwise the page is turned at the end, 0 to 3. That is for a
  /// scanner the paper always lies the same wrong way on.
  final int quarterTurns;

  bool get isNothing => !straighten && !trim && !cleanEdges && quarterTurns % 4 == 0;
}

/// A paper lying less askew than this many degrees is left as it lies: turning costs sharpness.
const _leastSkew = 0.3;

/// A page as it came from the scanner or the camera, made ready to be shown: where the paper is
/// in the picture, and the picture of the paper alone.
typedef PreparedPage = ({Uint8List raw, Quad? quad, Uint8List jpeg});

/// The longest side a photo is kept with, in dots. That is finer than a sheet of A4 scanned
/// with 250 dots per inch, and keeps the work on a phone short.
const _longestPhotoSide = 3000;

/// Finds the paper on a page that came in and cuts it out, without holding up the user
/// interface meanwhile.
///
/// A [photo] of the camera is searched for a bright sheet on a darker ground. A scan is searched
/// for what stands out from the lid of the scanner, as [processing] says: a paper lying askew is
/// turned upright, the empty glass around it is cut away. A turn of [processing] is not done
/// here: turning is noted with the page.
Future<PreparedPage> preparePage(Uint8List picture, PageProcessing processing, {required bool photo}) =>
    compute(_prepare, (picture, processing, photo));

PreparedPage _prepare((Uint8List, PageProcessing, bool) job) => preparePageNow(job.$1, job.$2, photo: job.$3);

/// What [preparePage] does, done at once.
PreparedPage preparePageNow(Uint8List picture, PageProcessing processing, {required bool photo}) {
  var raw = picture;
  var page = img.decodeJpg(picture);
  if (page == null) {
    return (raw: picture, quad: null, jpeg: picture);
  }
  if (photo) {
    // A photo says in its head which side is up, and has more dots than a document needs. The
    // picture kept is one that stands upright as it is.
    final orientation = page.exif.imageIfd.hasOrientation ? page.exif.imageIfd.orientation : 1;
    final upright = orientation == null || orientation == 1 ? page : img.bakeOrientation(page);
    final long = math.max(upright.width, upright.height);
    final sized = long > _longestPhotoSide
        ? img.copyResize(
            upright,
            width: upright.width >= upright.height ? _longestPhotoSide : null,
            height: upright.height > upright.width ? _longestPhotoSide : null,
            interpolation: img.Interpolation.average,
          )
        : upright;
    if (!identical(sized, page)) {
      sized.exif = img.ExifData();
      raw = img.encodeJpg(sized, quality: 92);
    }
    page = sized;
  }
  final quad = findQuad(page, processing, photo: photo);
  return (raw: raw, quad: quad, jpeg: _cut(page, raw, quad, cleanEdges: processing.cleanEdges, photo: photo));
}

/// Where the paper is on a page, `null` if the whole page is the paper.
Quad? findQuad(img.Image page, PageProcessing processing, {required bool photo}) {
  if (photo) {
    return findPaper(page);
  }
  if (!processing.straighten && !processing.trim) {
    return null;
  }
  final content = PageContent.of(page);
  final found = processing.straighten ? content.skew : 0.0;
  final skew = found.abs() >= _leastSkew ? found : 0.0;
  if (skew == 0 && (!processing.trim || content.box == null)) {
    return null;
  }
  final quad = content.quad(skew, trim: processing.trim);
  return quad.isWhole ? null : quad;
}

/// Cuts the paper out of a page as the user has set its corners, without holding up the user
/// interface meanwhile. With `null` for [quad] the whole page is the paper.
Future<Uint8List> cutPage(Uint8List raw, Quad? quad, {required bool cleanEdges, required bool photo}) =>
    compute(_cutJob, (raw, quad, cleanEdges, photo));

Uint8List _cutJob((Uint8List, Quad?, bool, bool) job) {
  final page = img.decodeJpg(job.$1);
  return page == null ? job.$1 : _cut(page, job.$1, job.$2, cleanEdges: job.$3, photo: job.$4);
}

/// Finds the paper on a page anew, without holding up the user interface meanwhile: in a
/// [photo] the bright sheet, in a scan what stands out from the lid, turned upright.
Future<Quad?> findPageQuad(Uint8List raw, {required bool photo}) => compute(_findJob, (raw, photo));

Quad? _findJob((Uint8List, bool) job) {
  final page = img.decodeJpg(job.$1);
  return page == null
      ? null
      : findQuad(page, const PageProcessing(straighten: true, trim: true), photo: job.$2);
}

Uint8List _cut(img.Image page, Uint8List raw, Quad? quad, {required bool cleanEdges, required bool photo}) {
  var result = page;
  var changed = false;
  if (quad != null && !quad.isWhole) {
    // What a scan does not show, as the corners that come into view by turning, gets the color
    // of the lid. A photo has no lid: there the edge of the picture is drawn out.
    result = warp(page, quad, fill: photo ? null : PageContent.of(page).lid);
    changed = true;
  }
  if (cleanEdges) {
    if (!changed) {
      result = page.clone();
    }
    changed = paintDarkEdges(result) || changed;
  }
  return changed ? img.encodeJpg(result, quality: 90) : raw;
}
