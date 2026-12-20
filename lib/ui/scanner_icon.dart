import 'package:flutter/material.dart';

import '../scan/camera_scanner.dart';
import '../scan/sane_scanner.dart';
import '../scan/scanner.dart';

/// The picture that stands for the way a scanner is reached.
IconData scannerIcon(Scanner scanner) => switch (scanner) {
  CameraScanner() => Icons.photo_camera_outlined,
  SaneScanner() => Icons.usb,
  _ => Icons.scanner_outlined,
};

/// Where a scanner is, in words.
String scannerPlace(Scanner scanner) => switch (scanner) {
  CameraScanner() => 'The camera of this device',
  SaneScanner(:final device) => 'SANE · $device',
  EsclScanner(:final baseUri) => 'eSCL · ${baseUri.host}',
  WsdScanner(:final serviceUri) => 'WSD · ${serviceUri.host}',
  _ => scanner.kind,
};
