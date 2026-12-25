import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../scan/paper_finder.dart';
import '../scan/quad.dart';

/// Takes one picture with the camera of the phone. Results in the picture as the camera wrote
/// it, or in `null` if the user leaves without one.
///
/// Nothing is done to the picture here: finding the paper in it, cutting it out and turning it
/// is what happens to every page afterwards, whatever it came from.
class CameraPage extends StatefulWidget {
  const CameraPage({super.key});

  @override
  State<CameraPage> createState() => _CameraPageState();
}

class _CameraPageState extends State<CameraPage> with WidgetsBindingObserver {
  CameraController? _camera;
  String? _error;
  bool _taking = false;
  bool _light = false;

  /// The sheet found in the view of the camera, as parts of the view; `null` if none is seen.
  Quad? _sheet;

  /// How many looks in a row have found no sheet. The outline stays for a few of them, so that
  /// it does not flicker.
  int _missed = 0;
  DateTime _looked = DateTime(0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _open();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _camera?.dispose();
    super.dispose();
  }

  /// The camera belongs to whatever is in front: it is given back when ScanMe is not.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      final camera = _camera;
      _camera = null;
      camera?.dispose();
      if (mounted) {
        setState(() {
          _light = false;
          _sheet = null;
        });
      }
    } else if (state == AppLifecycleState.resumed && _camera == null && !_taking) {
      _open();
    }
  }

  Future<void> _open() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        throw CameraException('none', 'This device has no camera.');
      }
      final back = cameras.where((camera) => camera.lensDirection == CameraLensDirection.back).firstOrNull;
      // About eight million dots: more than a page is kept with, and quicker to read than
      // everything the camera has.
      final camera = CameraController(
        back ?? cameras.first,
        ResolutionPreset.ultraHigh,
        enableAudio: false,
        imageFormatGroup: Platform.isAndroid ? ImageFormatGroup.yuv420 : ImageFormatGroup.bgra8888,
      );
      await camera.initialize();
      try {
        // The view is searched for the sheet while the user aims.
        await camera.startImageStream((frame) => _look(camera, frame));
      } on CameraException {
        // Without the live search the sheet is still found in the picture taken.
      }
      if (!mounted) {
        await camera.dispose();
        return;
      }
      setState(() {
        _camera = camera;
        _error = null;
      });
    } on CameraException catch (error) {
      if (mounted) {
        setState(
          () => _error = error.code.toLowerCase().contains('denied')
              ? 'ScanMe may not use the camera. Allow it in the settings of the system.'
              : 'The camera cannot be used: ${error.description ?? error.code}',
        );
      }
    }
  }

  /// Searches a frame of the live view for the sheet, a few times a second.
  void _look(CameraController camera, CameraImage frame) {
    final now = DateTime.now();
    if (_taking || !mounted || now.difference(_looked) < const Duration(milliseconds: 180)) {
      return;
    }
    _looked = now;
    final plane = frame.planes.first;
    // The first plane holds the brightness (YUV), or blue, green, red and alpha (BGRA), of
    // which green stands for the brightness.
    final each = frame.format.group == ImageFormatGroup.bgra8888 ? 4 : 1;
    final offset = each == 4 ? 1 : 0;
    final (gray, width, height) = smallGray(
      plane.bytes,
      frame.width,
      frame.height,
      bytesPerRow: plane.bytesPerRow,
      each: each,
      offset: offset,
    );
    var found = findPaperInGray(gray, width, height);
    if (found != null && Platform.isAndroid) {
      // The frames come as the sensor lies in the phone, the view as the phone is held.
      found = found.turned(quarterTurnsOfFrame(camera.description, camera.value.deviceOrientation));
    }
    if (found == null && _sheet != null && ++_missed < 4) {
      return;
    }
    _missed = 0;
    if (found != null || _sheet != null) {
      setState(() => _sheet = found);
    }
  }

  Future<void> _take() async {
    final camera = _camera;
    if (camera == null || _taking) {
      return;
    }
    setState(() => _taking = true);
    try {
      if (camera.value.isStreamingImages) {
        await camera.stopImageStream();
      }
      final file = await camera.takePicture();
      final Uint8List picture = await file.readAsBytes();
      // The picture is read: no copy of the document is left lying around.
      try {
        await File(file.path).delete();
      } on FileSystemException {
        // The system clears its cache itself.
      }
      if (mounted) {
        Navigator.of(context).pop(picture);
      }
    } on CameraException catch (error) {
      if (mounted) {
        setState(() {
          _taking = false;
          _error = 'The picture could not be taken: ${error.description ?? error.code}';
        });
      }
    }
  }

  Future<void> _toggleLight() async {
    final camera = _camera;
    if (camera == null) {
      return;
    }
    try {
      await camera.setFlashMode(_light ? FlashMode.off : FlashMode.torch);
      if (mounted) {
        setState(() => _light = !_light);
      }
    } on CameraException {
      // A camera without a light stays dark.
    }
  }

  @override
  Widget build(BuildContext context) {
    final camera = _camera;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (camera != null)
              Center(
                child: CameraPreview(
                  camera,
                  child: _sheet == null
                      ? null
                      : CustomPaint(
                          painter: _SheetPainter(_sheet!, Theme.of(context).colorScheme.primaryContainer),
                        ),
                ),
              )
            else if (_error != null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: Colors.white),
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            else
              const Center(child: CircularProgressIndicator()),
            Positioned(
              top: 8,
              left: 8,
              child: IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
                color: Colors.white,
                tooltip: 'Leave the camera',
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton(
                onPressed: camera == null ? null : _toggleLight,
                icon: Icon(_light ? Icons.flashlight_on : Icons.flashlight_off_outlined),
                color: Colors.white,
                tooltip: _light ? 'Switch the light off' : 'Switch the light on',
              ),
            ),
            if (_error != null && camera != null)
              Positioned(
                left: 24,
                right: 24,
                bottom: 140,
                child: Text(
                  _error!,
                  style: const TextStyle(color: Colors.white),
                  textAlign: TextAlign.center,
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 28,
              child: Center(
                child: Semantics(
                  button: true,
                  label: 'Take the picture',
                  child: GestureDetector(
                    onTap: camera == null || _taking ? null : _take,
                    child: Container(
                      width: 84,
                      height: 84,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 4),
                      ),
                      padding: const EdgeInsets.all(6),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: camera == null || _taking ? Colors.white38 : Colors.white,
                        ),
                        child: _taking
                            ? const Padding(
                                padding: EdgeInsets.all(18),
                                child: CircularProgressIndicator(strokeWidth: 3),
                              )
                            : null,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// By how many quarter turns clockwise a frame of [camera] has to be turned on Android to stand as
/// the view does, with the phone held as [held] says.
///
/// The sensor is built into the phone with a turn of its own. The view turns along with the phone,
/// the frames do not.
int quarterTurnsOfFrame(CameraDescription camera, DeviceOrientation held) {
  final sensor = camera.sensorOrientation ~/ 90;
  final phone = switch (held) {
    DeviceOrientation.portraitUp => 0,
    DeviceOrientation.landscapeLeft => 1,
    DeviceOrientation.portraitDown => 2,
    DeviceOrientation.landscapeRight => 3,
  };
  // A camera on the front looks the other way, and so turns the other way.
  return (camera.lensDirection == CameraLensDirection.front ? sensor + phone : sensor - phone) % 4;
}

/// Draws the outline of the sheet the camera sees.
class _SheetPainter extends CustomPainter {
  _SheetPainter(this.sheet, this.color);

  final Quad sheet;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final outline = Path()
      ..addPolygon([
        for (final corner in sheet.corners) Offset(corner.x * size.width, corner.y * size.height),
      ], true);
    canvas.drawPath(outline, Paint()..color = color.withValues(alpha: 0.25));
    canvas.drawPath(
      outline,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 4,
    );
  }

  @override
  bool shouldRepaint(_SheetPainter old) => old.sheet != sheet || old.color != color;
}

/// A frame of the camera as the small gray picture a sheet is searched in, with its width and
/// height. A dot takes [each] bytes, of which the one at [offset] is its brightness.
///
/// Every dot of the small picture is the mean of several dots of the frame. One alone would make
/// noise of the print on the sheet and of a cloth below it.
(Uint8List, int, int) smallGray(
  Uint8List bytes,
  int frameWidth,
  int frameHeight, {
  required int bytesPerRow,
  int each = 1,
  int offset = 0,
}) {
  final step = (math.max(frameWidth, frameHeight) / paperSearchSide).ceil().clamp(1, 64);
  final width = frameWidth ~/ step, height = frameHeight ~/ step;
  final gray = Uint8List(width * height);
  // About four by four dots of each block are enough.
  final stride = math.max(1, step ~/ 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      var sum = 0, count = 0;
      for (var dy = stride ~/ 2; dy < step; dy += stride) {
        final row = (y * step + dy) * bytesPerRow + x * step * each + offset;
        for (var dx = stride ~/ 2; dx < step; dx += stride) {
          final at = row + dx * each;
          if (at < bytes.length) {
            sum += bytes[at];
            count++;
          }
        }
      }
      gray[y * width + x] = count == 0 ? 0 : sum ~/ count;
    }
  }
  return (gray, width, height);
}
