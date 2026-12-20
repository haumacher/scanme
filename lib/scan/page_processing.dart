import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'edges.dart';
import 'trim.dart';

/// Tidies a scanned page up, without holding up the user interface meanwhile.
///
/// With [cleanEdges], dark rims are painted in the color of the paper. With [trim], the empty
/// glass around what stands out is cut away. A page nothing is to be done to stays untouched.
Future<Uint8List> processPage(Uint8List jpeg, {required bool trim, required bool cleanEdges}) {
  if (!trim && !cleanEdges) {
    return Future.value(jpeg);
  }
  return compute(_process, (jpeg, trim, cleanEdges));
}

Uint8List _process((Uint8List, bool, bool) job) => processJpeg(job.$1, trim: job.$2, cleanEdges: job.$3);

/// What [processPage] does, done at once.
Uint8List processJpeg(Uint8List jpeg, {required bool trim, required bool cleanEdges}) {
  var page = img.decodeJpg(jpeg);
  if (page == null) {
    return jpeg;
  }
  var changed = false;
  if (cleanEdges) {
    changed = paintDarkEdges(page);
  }
  if (trim) {
    final box = contentBox(page);
    if (box != null) {
      final (left, top, right, bottom) = box;
      page = img.copyCrop(page, x: left, y: top, width: right - left, height: bottom - top);
      changed = true;
    }
  }
  // Compressing a picture a second time costs quality: only if something was done to it.
  return changed ? img.encodeJpg(page, quality: 90) : jpeg;
}
