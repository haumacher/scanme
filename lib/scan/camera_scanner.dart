import 'dart:io';
import 'dart:typed_data';

import 'scanner.dart';

/// The camera of a phone, used as a scanner.
///
/// The camera is a page of the user interface, so the user interface says how a picture is
/// taken, in [takePicture]. The picture comes as the camera sees it; finding the paper in it is
/// what happens to every page afterwards.
class CameraScanner implements Scanner {
  const CameraScanner();

  /// Whether this device can scan with its camera.
  static bool get supported => Platform.isAndroid || Platform.isIOS;

  /// Lets the user take a picture, `null` if the user leaves the camera without one. Set by
  /// the user interface.
  static Future<Uint8List?> Function()? takePicture;

  @override
  String get name => 'Camera';

  @override
  String get kind => 'this device';

  @override
  Map<String, Object?> toJson() => {'kind': 'camera'};

  /// The picture the user has taken, none if the user has left the camera without one.
  ///
  /// The [options] have no meaning for a camera.
  @override
  Stream<Uint8List> scan(ScanOptions options) async* {
    final picture = await takePicture?.call();
    if (picture != null) {
      yield picture;
    }
  }
}
