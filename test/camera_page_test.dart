import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scanme/ui/camera_page.dart';

void main() {
  test('the outline of the sheet turns with the phone', () {
    const back = CameraDescription(
      name: 'back',
      lensDirection: CameraLensDirection.back,
      sensorOrientation: 90,
    );
    expect(quarterTurnsOfFrame(back, DeviceOrientation.portraitUp), 1);
    expect(quarterTurnsOfFrame(back, DeviceOrientation.landscapeLeft), 0);
    expect(quarterTurnsOfFrame(back, DeviceOrientation.portraitDown), 3);
    expect(quarterTurnsOfFrame(back, DeviceOrientation.landscapeRight), 2);
  });

  test('a dot of the picture searched for the sheet is the mean of the frame there', () {
    // Stripes one dot wide, as the weave of a cloth, and a dark right half. The rows are padded.
    const width = 1024, height = 768, bytesPerRow = 1040;
    final frame = Uint8List(bytesPerRow * height);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        frame[y * bytesPerRow + x] = x >= 512
            ? 20
            : (x + y).isEven
            ? 100
            : 200;
      }
    }
    final (gray, w, h) = smallGray(frame, width, height, bytesPerRow: bytesPerRow);
    expect((w, h), (256, 192));
    for (final y in [0, 100, 191]) {
      expect(gray[y * w + 10], 150);
      expect(gray[y * w + 127], 150);
      expect(gray[y * w + 128], 20);
      expect(gray[y * w + 255], 20);
    }
  });

  test('reads the green of a frame in color, and a frame cut short', () {
    final frame = Uint8List(400 * 300 * 4);
    for (var at = 1; at < frame.length; at += 4) {
      frame[at] = 90;
    }
    final (gray, w, h) = smallGray(frame, 400, 300, bytesPerRow: 1600, each: 4, offset: 1);
    expect((w, h), (200, 150));
    expect(gray.every((dot) => dot == 90), isTrue);
    final (short, _, _) = smallGray(Uint8List(1000), 400, 300, bytesPerRow: 400);
    expect(short.length, w * h);
  });
}
