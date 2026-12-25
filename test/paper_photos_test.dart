import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scanme/scan/paper_finder.dart';
import 'package:scanme/scan/quad.dart';

/// Real photos the search for a sheet is measured with, see `test/photos/README.md`.
///
/// Each is searched turned four ways and under nine lights, 36 cases in all. [least] is how many
/// of them were right when the search was last improved: raise it with the next improvement, and
/// lower it only for a good reason. Without [corners] the photo shows no sheet.
typedef Sample = ({List<(double, double)> corners, int least});

const samples = <String, Sample>{
  'receipt': (corners: [(0.1, 0.215), (0.915, 0.244), (0.918, 0.675), (0.088, 0.655)], least: 32),
  'painting': (corners: [(0.047, 0.144), (0.908, 0.152), (0.917, 0.894), (0.033, 0.89)], least: 28),
  'game_rules': (corners: [(0.061, 0.24), (0.92, 0.225), (0.967, 0.73), (0.028, 0.729)], least: 34),
  'playing_card': (corners: [(0.153, 0.284), (0.792, 0.281), (0.819, 0.836), (0.167, 0.836)], least: 31),
  'price_list_open': (corners: [(0.062, 0.251), (0.876, 0.235), (0.93, 0.723), (0.074, 0.736)], least: 32),
  'price_list': (corners: [(0.262, 0.139), (0.85, 0.169), (0.68, 0.852), (0.12, 0.805)], least: 30),
  'price_list_back': (corners: [(0.165, 0.267), (0.953, 0.418), (0.828, 0.631), (0.034, 0.473)], least: 36),
  'magazine': (corners: [(0.225, 0.078), (0.866, 0.069), (0.875, 0.922), (0.225, 0.969)], least: 36),
  'magazine_back': (corners: [(0.194, 0.097), (0.839, 0.078), (0.858, 0.917), (0.209, 0.994)], least: 24),
  'sheet': (corners: [(0.057, 0.13), (0.9, 0.11), (0.98, 0.8), (0.08, 0.81)], least: 36),
  'sheet_in_shade': (corners: [(0.085, 0.223), (0.94, 0.248), (0.876, 0.937), (0.005, 0.908)], least: 36),
  'tyre': (corners: [], least: 32),
};

const _turns = 4, _lights = 9;

void main() {
  for (final MapEntry(key: name, value: sample) in samples.entries) {
    test('finds the sheet in the photo "$name"', () {
      final photo = img.decodePng(File('test/photos/$name.png').readAsBytesSync())!;
      expect(math.max(photo.width, photo.height), paperSearchSide);
      final wrong = <String>[];
      for (var turn = 0; turn < _turns; turn++) {
        for (var light = 0; light < _lights; light++) {
          final (gray, width, height) = _seen(photo, turn, light);
          final found = findPaperInGray(gray, width, height)?.turned(-turn);
          if (!_matches(found, sample.corners)) wrong.add('turned by $turn, light $light: $found');
        }
      }
      final right = _turns * _lights - wrong.length;
      // For the one who works on the search: the numbers to compare.
      printOnFailure('$name: $right right, wrong are\n${wrong.join('\n')}');
      expect(right, greaterThanOrEqualTo(sample.least));
    });
  }
}

bool _matches(Quad? found, List<(double, double)> corners) => corners.isEmpty
    ? found == null
    : found != null &&
          corners.every(
            (corner) => found.corners.any(
              (other) => (other.x - corner.$1).abs() < 0.03 && (other.y - corner.$2).abs() < 0.03,
            ),
          );

/// The [photo] as a camera sees it that is turned by [turn] quarters, under a light that is even
/// (0) or falls off to three quarters or a half in one of four directions.
(Uint8List, int, int) _seen(img.Image photo, int turn, int light) {
  final w = photo.width, h = photo.height;
  final low = light == 0 ? 1.0 : (light.isOdd ? 0.75 : 0.5);
  final angle = (light - 1) ~/ 2 * math.pi / 2 + 0.4;
  final width = turn.isEven ? w : h, height = turn.isEven ? h : w;
  final gray = Uint8List(w * h);
  for (final pixel in photo) {
    final x = pixel.x, y = pixel.y;
    final part = ((x / w - 0.5) * math.cos(angle) + (y / h - 0.5) * math.sin(angle)) / 1.42 + 0.5;
    final (toX, toY) = switch (turn) {
      0 => (x, y),
      1 => (h - 1 - y, x),
      2 => (w - 1 - x, h - 1 - y),
      _ => (y, w - 1 - x),
    };
    gray[toY * width + toX] = (pixel.r * (low + (1 - low) * part)).round();
  }
  return (gray, width, height);
}
