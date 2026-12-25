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
}
