import 'dart:io';
import 'dart:typed_data';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';

import 'scanner.dart';

/// The camera of the phone as a scanner.
///
/// The system's own document camera finds the edges of the paper, straightens the picture and
/// takes page after page until the user is done.
class CameraScanner implements Scanner {
  const CameraScanner();

  /// Whether this device can scan with its camera.
  static bool get supported => Platform.isAndroid || Platform.isIOS;

  @override
  String get name => 'Camera';

  @override
  String get kind => 'this device';

  /// The pages the user has taken, none if the user has left the camera without a page.
  ///
  /// [source], [resolution], [mode] and [duplex] have no meaning for a camera.
  @override
  Stream<Uint8List> scan(
    ScanSource source, {
    int resolution = 300,
    ScanMode mode = ScanMode.color,
    bool duplex = false,
  }) async* {
    final result = await CunningDocumentScanner.scanDocuments(
      scannerSource: ScannerSource.cameraAndGallery,
      iosScannerOptions: IosScannerOptions(imageFormat: IosImageFormat.jpg, jpgCompressionQuality: 0.8),
    );
    try {
      for (final path in result?.images ?? const <String>[]) {
        yield await File(path).readAsBytes();
      }
    } finally {
      // The pictures have been read: do not leave copies of the documents lying around.
      await CunningDocumentScanner.cleanCache();
    }
  }
}
