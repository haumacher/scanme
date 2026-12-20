import 'dart:typed_data';

import '../escl/escl_client.dart';

export '../escl/escl_client.dart' show ScanSource;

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
  Stream<Uint8List> scan(ScanSource source, {int resolution = 300});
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
  Stream<Uint8List> scan(ScanSource source, {int resolution = 300}) async* {
    final client = EsclClient(baseUri);
    try {
      final capabilities = await client.capabilities();
      final settings = ScanSettings(source: source, resolution: resolution);
      yield* client.scan(settings.fitting(capabilities));
    } finally {
      client.close();
    }
  }
}
