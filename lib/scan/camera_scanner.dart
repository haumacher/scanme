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

  @override
  Map<String, Object?> toJson() => {'kind': 'camera'};

  /// The page the user has taken, none if the user has left the camera without a page.
  ///
  /// The [options] have no meaning for a camera.
  @override
  Stream<Uint8List> scan(ScanOptions options) async* {
    // One page at a time: further pages of a document are added on the page of ScanMe, the same
    // way for every scanner, not in the camera as well. The camera of iOS cannot be held to one
    // page; a limit there would only throw away what the user took beyond it.
    final result = await CunningDocumentScanner.scanDocuments(
      noOfPages: Platform.isAndroid ? 1 : 100,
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
