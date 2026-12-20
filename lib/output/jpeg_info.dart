import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// What the head of a JPEG picture says about it, read without unpacking the picture.
class JpegInfo {
  const JpegInfo({required this.width, required this.height, required this.components, this.dpi});

  /// The width in dots.
  final int width;

  /// The height in dots.
  final int height;

  /// The number of color channels: 1 for gray, 3 for color, 4 for the colors of a printer.
  final int components;

  /// The dots per inch the picture says it has, `null` if it does not say.
  final double? dpi;

  /// Reads the head of [jpeg], `null` if that is no JPEG picture.
  static JpegInfo? of(Uint8List jpeg) {
    if (jpeg.length < 4 || jpeg[0] != 0xFF || jpeg[1] != 0xD8) {
      return null;
    }
    double? dpi;
    var hasExif = false;
    var at = 2;
    while (at + 4 <= jpeg.length) {
      if (jpeg[at] != 0xFF) {
        return null;
      }
      final marker = jpeg[at + 1];
      if (marker == 0xFF) {
        // Fill bytes before a marker.
        at++;
        continue;
      }
      if (marker == 0xD8 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
        at += 2;
        continue;
      }
      final length = (jpeg[at + 2] << 8) | jpeg[at + 3];
      final body = at + 4;
      if (length < 2 || at + 2 + length > jpeg.length) {
        return null;
      }
      if (marker == 0xE0 && length >= 14 && _isAt(jpeg, body, 'JFIF\u0000')) {
        final units = jpeg[body + 7];
        final density = (jpeg[body + 8] << 8) | jpeg[body + 9];
        if (density > 1) {
          dpi = switch (units) {
            1 => density.toDouble(),
            2 => density * 2.54,
            _ => null,
          };
        }
      } else if (marker == 0xE1 && _isAt(jpeg, body, 'Exif\u0000')) {
        hasExif = true;
      } else if (marker >= 0xC0 && marker <= 0xCF && marker != 0xC4 && marker != 0xC8 && marker != 0xCC) {
        if (length < 8) {
          return null;
        }
        return JpegInfo(
          height: (jpeg[body + 1] << 8) | jpeg[body + 2],
          width: (jpeg[body + 3] << 8) | jpeg[body + 4],
          components: jpeg[body + 5],
          dpi: dpi ?? (hasExif ? _exifDpi(jpeg) : null),
        );
      } else if (marker == 0xDA) {
        // The picture itself begins, and nothing has said how large it is.
        return null;
      }
      at += 2 + length;
    }
    return null;
  }

  static bool _isAt(Uint8List bytes, int at, String text) {
    if (at + text.length > bytes.length) {
      return false;
    }
    for (var n = 0; n < text.length; n++) {
      if (bytes[at + n] != text.codeUnitAt(n)) {
        return false;
      }
    }
    return true;
  }

  static double? _exifDpi(Uint8List jpeg) {
    try {
      final ifd = img.decodeJpgExif(jpeg)?.imageIfd;
      final resolution = ifd?.xResolution?.toDouble();
      if (ifd == null || resolution == null || resolution <= 1 || resolution.isNaN) {
        return null;
      }
      // Unit 3 counts by the centimeter, everything else by the inch.
      return ifd.resolutionUnit == 3 ? resolution * 2.54 : resolution;
    } on Object {
      return null;
    }
  }
}
