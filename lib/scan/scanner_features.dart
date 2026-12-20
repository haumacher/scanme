import 'dart:io';

import '../escl/escl_client.dart';
import '../wsd/wsd_client.dart';
import 'camera_scanner.dart';
import 'sane_scanner.dart';
import 'scanner.dart';

/// What a scanner can do beyond scanning a page from its glass plate.
class ScannerFeatures {
  const ScannerFeatures({required this.feeder, required this.duplex});

  /// Nothing is known about the scanner, so nothing is promised.
  static const unknown = ScannerFeatures(feeder: false, duplex: false);

  /// Whether the scanner has a document feeder.
  final bool feeder;

  /// Whether ScanMe can make the feeder scan both sides of a sheet.
  final bool duplex;
}

/// The ID of the camera of this device as a scanner.
const cameraScannerId = 'camera';

/// What names a scanner towards a document application. It stays the same for the same scanner:
/// `escl:<host>`, `wsd:<host>`, `sane:<device>`, `camera`.
String scannerIdOf(Scanner scanner) => switch (scanner) {
  CameraScanner() => cameraScannerId,
  EsclScanner() => 'escl:${scanner.baseUri.host}',
  WsdScanner() => 'wsd:${scanner.serviceUri.host}',
  SaneScanner() => 'sane:${scanner.device}',
  _ => '${scanner.kind.toLowerCase()}:${scanner.name}',
};

/// Asks a scanner what it can do. A scanner that does not answer promises nothing.
///
/// Both sides of a sheet are not asked for over WSD, so a WSD scanner is not said to do that.
Future<ScannerFeatures> scannerFeaturesOf(Scanner scanner) async {
  try {
    switch (scanner) {
      case EsclScanner():
        final client = EsclClient(scanner.baseUri);
        try {
          final capabilities = await client.capabilities().timeout(const Duration(seconds: 5));
          return ScannerFeatures(
            feeder: capabilities.sources.contains(ScanSource.feeder),
            duplex: capabilities.duplex,
          );
        } finally {
          client.close();
        }
      case WsdScanner():
        final client = WsdClient(scanner.serviceUri);
        try {
          final capabilities = await client.capabilities().timeout(const Duration(seconds: 5));
          return ScannerFeatures(feeder: capabilities.sources.containsKey(ScanSource.feeder), duplex: false);
        } finally {
          client.close();
        }
      case SaneScanner():
        final help = await Process.run(SaneScanner.command, ['-d', scanner.device, '-A']);
        return help.exitCode == 0
            ? saneFeatures(SaneOption.parse(help.stdout as String))
            : ScannerFeatures.unknown;
      default:
        return ScannerFeatures.unknown;
    }
  } on Exception {
    return ScannerFeatures.unknown;
  }
}

/// What a SANE device with the [options] can do, told by the names of its sources.
///
/// [SaneOption.parse] cuts a name at its first space, so a source called "ADF Duplex" is not seen
/// as one that scans both sides. Such a device is said not to scan both sides, and is not asked to.
ScannerFeatures saneFeatures(Map<String, SaneOption> options) {
  final feeders = (options['source']?.choices ?? const <String>[]).where(SaneScanner.feederSource.hasMatch);
  return ScannerFeatures(feeder: feeders.isNotEmpty, duplex: feeders.any(SaneScanner.duplexSource.hasMatch));
}
