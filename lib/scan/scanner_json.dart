import 'camera_scanner.dart';
import 'sane_scanner.dart';
import 'scanner.dart';

/// The scanner kept as [json] by [Scanner.toJson], or `null` if it cannot be used on this device.
Scanner? scannerFromJson(Map<String, Object?> json) {
  final name = json['name'] as String? ?? '';
  return switch (json['kind']) {
    'camera' when CameraScanner.supported => const CameraScanner(),
    'sane' when SaneScanner.supported => SaneScanner(name, json['device'] as String),
    'escl' => EsclScanner(name, Uri.parse(json['uri'] as String)),
    'wsd' => WsdScanner(name, Uri.parse(json['uri'] as String)),
    _ => null,
  };
}
