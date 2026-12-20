import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// A page as the scanner has delivered it, and how the user has turned it since.
///
/// Turning does not touch the picture: it is only noted, so that turning a page several times
/// costs no quality. The turn is worked into the picture once, when the page is handed on.
class ScannedPage {
  ScannedPage(this.jpeg, {this.quarterTurns = 0, this.dpi});

  /// The picture as scanned.
  final Uint8List jpeg;

  /// By how many quarter turns clockwise the page is to be turned, 0 to 3.
  final int quarterTurns;

  /// The dots per inch the page was scanned with, `null` if nobody knows, as with a photo.
  final double? dpi;

  /// This page turned by a further quarter turn, clockwise or against the clock.
  ScannedPage turned({required bool clockwise}) =>
      ScannedPage(jpeg, quarterTurns: (quarterTurns + (clockwise ? 1 : 3)) % 4, dpi: dpi);

  /// The picture with the turn worked in, to be handed on. A page that is not turned is handed
  /// on as scanned.
  Future<Uint8List> rendered() =>
      quarterTurns == 0 ? Future.value(jpeg) : compute(_render, (jpeg, quarterTurns));

  static Uint8List _render((Uint8List, int) job) => turnJpeg(job.$1, job.$2);
}

/// [jpeg] turned by [quarterTurns] quarter turns clockwise.
Uint8List turnJpeg(Uint8List jpeg, int quarterTurns) {
  final page = img.decodeJpg(jpeg);
  if (page == null || quarterTurns % 4 == 0) {
    return jpeg;
  }
  return img.encodeJpg(img.copyRotate(page, angle: 90 * (quarterTurns % 4)), quality: 90);
}
