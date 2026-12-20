import 'dart:typed_data';

import 'dart:io';

import '../escl/escl_client.dart';
import '../wsd/wsd_client.dart';
import '../wsd/wsd_discovery.dart';
import 'scan_mode.dart';

export '../escl/escl_client.dart' show ScanSource;
export 'scan_mode.dart';

/// A device that turns paper into pictures, whatever way it is reached.
abstract class Scanner {
  /// The name shown to the user.
  String get name;

  /// A short word for the way the device is reached, for example "eSCL" or "SANE".
  String get kind;

  /// Scans and delivers one JPEG picture per page.
  ///
  /// From the glass plate that is one page, from the feeder all pages lying in it. Cancelling the
  /// subscription cancels the scan.
  ///
  /// [mode] and [duplex] are followed as far as the scanner and the way it is reached allow, and
  /// ignored otherwise.
  Stream<Uint8List> scan(
    ScanSource source, {
    int resolution = 300,
    ScanMode mode = ScanMode.color,
    bool duplex = false,
  });
}

/// A network scanner speaking eSCL (AirScan).
class EsclScanner implements Scanner {
  EsclScanner(this.name, this.baseUri);

  @override
  final String name;

  /// The root of the eSCL service of the device.
  final Uri baseUri;

  @override
  String get kind => 'eSCL';

  @override
  Stream<Uint8List> scan(
    ScanSource source, {
    int resolution = 300,
    ScanMode mode = ScanMode.color,
    bool duplex = false,
  }) async* {
    final client = EsclClient(baseUri);
    try {
      final capabilities = await client.capabilities();
      final settings = ScanSettings(
        source: source,
        resolution: resolution,
        // A mode the scanner does not have is refused by it: color is what every scanner has.
        colorMode: capabilities.colorModes.contains(mode.esclName) ? mode.esclName : 'RGB24',
        duplex: duplex && source == ScanSource.feeder && capabilities.duplex,
      );
      yield* client.scan(settings.fitting(capabilities));
    } finally {
      client.close();
    }
  }
}

/// A network scanner speaking WSD-Scan (Web Services on Devices).
class WsdScanner implements Scanner {
  WsdScanner(this.name, this.serviceUri);

  @override
  final String name;

  /// The address of the scan service of the device.
  final Uri serviceUri;

  @override
  String get kind => 'WSD';

  @override
  Stream<Uint8List> scan(
    ScanSource source, {
    int resolution = 300,
    ScanMode mode = ScanMode.color,
    bool duplex = false,
  }) async* {
    final client = WsdClient(serviceUri);
    try {
      yield* client.scan(source, resolution: resolution, mode: mode);
    } finally {
      client.close();
    }
  }
}

/// No scanner answers at an address.
class NoScannerException implements Exception {
  NoScannerException(this.address);

  final String address;

  @override
  String toString() => 'No eSCL or WSD scanner answers at $address';
}

/// The scanner at [address], which is a host name or an IP address, optionally with a port or as
/// the complete URL of an eSCL service.
///
/// The device is asked for eSCL first and for WSD then.
Future<Scanner> scannerAt(String address) async {
  final baseUri = EsclClient.baseUriOf(address);
  final client = EsclClient(baseUri);
  try {
    final capabilities = await client.capabilities().timeout(const Duration(seconds: 5));
    return EsclScanner(capabilities.makeAndModel ?? baseUri.host, baseUri);
  } on Exception {
    // No eSCL there.
  } finally {
    client.close();
  }

  try {
    final hosts = await InternetAddress.lookup(baseUri.host, type: InternetAddressType.IPv4);
    final found = await WsdDiscovery.find(target: hosts.first);
    if (found.isNotEmpty) {
      return WsdScanner(found.first.name, found.first.serviceUri);
    }
  } on Exception {
    // No WSD there either.
  }
  throw NoScannerException(address);
}
