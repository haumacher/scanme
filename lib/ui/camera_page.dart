import 'dart:io';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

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
        setState(() => _light = false);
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
      // A document wants every dot the camera has.
      final camera = CameraController(back ?? cameras.first, ResolutionPreset.max, enableAudio: false);
      await camera.initialize();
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

  Future<void> _take() async {
    final camera = _camera;
    if (camera == null || _taking) {
      return;
    }
    setState(() => _taking = true);
    try {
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
              Center(child: CameraPreview(camera))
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
