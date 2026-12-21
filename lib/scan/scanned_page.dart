import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../output/jpeg_info.dart';
import 'page_processing.dart';
import 'quad.dart';

/// A page of a document: the picture as the scanner or the camera delivered it, where the paper
/// is in it, and how the user has turned it.
///
/// Neither cutting the paper out anew nor turning touches the picture as delivered, so that both
/// can be done again and again without a loss. The turn is worked into the picture once, when
/// the page is handed on.
class ScannedPage {
  ScannedPage(
    this.jpeg, {
    Uint8List? raw,
    this.quad,
    this.quarterTurns = 0,
    this.dpi,
    this.cleanEdges = false,
    this.photo = false,
  }) : raw = raw ?? jpeg;

  /// Makes a page of a picture that came in: finds the paper and cuts it out as [processing]
  /// says. A turn of [processing] is noted with the page.
  static Future<ScannedPage> of(
    Uint8List picture,
    PageProcessing processing, {
    required bool photo,
    double? dpi,
  }) async {
    final prepared = await preparePage(picture, processing, photo: photo);
    return ScannedPage(
      prepared.jpeg,
      raw: prepared.raw,
      quad: prepared.quad,
      quarterTurns: processing.quarterTurns % 4,
      dpi: dpi,
      cleanEdges: processing.cleanEdges,
      photo: photo,
    );
  }

  /// The picture as delivered.
  final Uint8List raw;

  /// The corners of the paper in [raw], `null` if the whole picture is the paper.
  final Quad? quad;

  /// The paper cut out of [raw], not turned yet.
  final Uint8List jpeg;

  /// By how many quarter turns clockwise the page is to be turned, 0 to 3.
  final int quarterTurns;

  /// The dots per inch the page was scanned with, `null` if nobody knows, as with a photo.
  final double? dpi;

  /// Whether dark rims are painted in the color of the paper when the paper is cut out.
  final bool cleanEdges;

  /// Whether the picture is a photo of the camera, and no scan.
  final bool photo;

  /// The width of the page over its height as it is shown, with the turn. It is read from the
  /// head of the picture, so that a list knows how high the page is before the picture is
  /// unpacked. A picture that does not say how large it is counts as an upright sheet.
  late final double aspect = _aspect();

  double _aspect() {
    final info = JpegInfo.of(jpeg);
    if (info == null || info.width == 0 || info.height == 0) {
      return 0.7;
    }
    return quarterTurns.isOdd ? info.height / info.width : info.width / info.height;
  }

  /// This page turned by a further quarter turn, clockwise or against the clock.
  ScannedPage turned({required bool clockwise}) => ScannedPage(
    jpeg,
    raw: raw,
    quad: quad,
    quarterTurns: (quarterTurns + (clockwise ? 1 : 3)) % 4,
    dpi: dpi,
    cleanEdges: cleanEdges,
    photo: photo,
  );

  /// This page with the paper cut out anew, at the corners the user has set. `null` takes the
  /// whole picture for the paper.
  Future<ScannedPage> cut(Quad? corners) async => ScannedPage(
    await cutPage(raw, corners, cleanEdges: cleanEdges, photo: photo),
    raw: raw,
    quad: corners,
    quarterTurns: quarterTurns,
    dpi: dpi,
    cleanEdges: cleanEdges,
    photo: photo,
  );

  /// This page turned the way [other] is.
  ScannedPage turnedLike(ScannedPage other) => ScannedPage(
    jpeg,
    raw: raw,
    quad: quad,
    quarterTurns: other.quarterTurns,
    dpi: dpi,
    cleanEdges: cleanEdges,
    photo: photo,
  );

  /// The picture with the turn worked in, to be handed on. A page that is not turned is handed
  /// on as it is.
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
