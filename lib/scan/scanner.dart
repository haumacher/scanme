import 'dart:io';
import 'dart:typed_data';

import '../escl/escl_client.dart';
import '../wsd/wsd_client.dart';
import '../wsd/wsd_discovery.dart';
import 'scan_options.dart';

export 'scan_options.dart';

/// A device that turns paper into pictures, whatever way it is reached.
abstract class Scanner {
  /// The name shown to the user.
  String get name;

  /// A short word for the way the device is reached, for example "eSCL" or "SANE".
  String get kind;

  /// What is needed to reach the device again, to be kept between runs of the application.
  Map<String, Object?> toJson();

  /// Scans and delivers one JPEG picture per page.
  ///
  /// From the glass plate that is one page, from the feeder all pages lying in it. Cancelling the
  /// subscription cancels the scan.
  Stream<Uint8List> scan(ScanOptions options);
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
  Map<String, Object?> toJson() => {'kind': 'escl', 'name': name, 'uri': baseUri.toString()};

  /// What to ask the device for to scan as [options] say, given what it can do.
  static ScanSettings settings(ScannerCapabilities capabilities, ScanOptions options) {
    // Millimeters in 1/300 inch.
    int units(double mm) => (mm / 25.4 * 300).round();

    final wanted = options.resolution;
    final resolutions = capabilities.resolutions;
    final paper = options.paper;
    final gray = options.color == ScanColor.gray && capabilities.colorModes.contains('Grayscale8');
    return ScanSettings(
      source: options.source,
      resolution: resolutions.isEmpty
          ? wanted
          : resolutions.reduce((a, b) => (a - wanted).abs() <= (b - wanted).abs() ? a : b),
      colorMode: gray ? 'Grayscale8' : 'RGB24',
      duplex: options.duplex && options.source == ScanSource.feeder && capabilities.duplex,
      width: paper == null ? capabilities.maxWidth ?? ScanSettings.a4Width : units(paper.widthMm),
      height: paper == null ? capabilities.maxHeight ?? ScanSettings.a4Height : units(paper.heightMm),
    ).fitting(capabilities);
  }

  @override
  Stream<Uint8List> scan(ScanOptions options) async* {
    final client = EsclClient(baseUri);
    try {
      yield* client.scan(settings(await client.capabilities(), options));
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
  Map<String, Object?> toJson() => {'kind': 'wsd', 'name': name, 'uri': serviceUri.toString()};

  @override
  Stream<Uint8List> scan(ScanOptions options) async* {
    final client = WsdClient(serviceUri);
    try {
      yield* client.scan(options);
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
