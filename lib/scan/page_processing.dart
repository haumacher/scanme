import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'edges.dart';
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

/// Tidies a scanned page up, without holding up the user interface meanwhile. A page nothing is
/// to be done to stays untouched.
Future<Uint8List> processPage(Uint8List jpeg, PageProcessing processing) {
  if (processing.isNothing) {
    return Future.value(jpeg);
  }
  return compute(_process, (jpeg, processing));
}

Uint8List _process((Uint8List, PageProcessing) job) => processJpeg(job.$1, job.$2);

/// What [processPage] does, done at once.
Uint8List processJpeg(Uint8List jpeg, PageProcessing processing) {
  var page = img.decodeJpg(jpeg);
  if (page == null) {
    return jpeg;
  }
  var changed = false;
  if (processing.cleanEdges) {
    changed = paintDarkEdges(page);
  }
  if (processing.straighten || processing.trim) {
    final content = PageContent.of(page);
    final skew = processing.straighten ? content.skew : 0.0;
    if (skew.abs() >= _leastSkew) {
      page = content.straightened(page, skew, trim: processing.trim);
      changed = true;
    } else if (processing.trim) {
      final box = content.box;
      if (box != null) {
        final (left, top, right, bottom) = box;
        page = img.copyCrop(page, x: left, y: top, width: right - left, height: bottom - top);
        changed = true;
      }
    }
  }
  if (processing.quarterTurns % 4 != 0) {
    page = img.copyRotate(page, angle: 90 * (processing.quarterTurns % 4));
    changed = true;
  }
  // Compressing a picture a second time costs quality: only if something was done to it.
  return changed ? img.encodeJpg(page, quality: 90) : jpeg;
}
