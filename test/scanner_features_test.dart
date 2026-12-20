import 'package:flutter_test/flutter_test.dart';
import 'package:scanme/escl/escl_client.dart';
import 'package:scanme/scan/camera_scanner.dart';
import 'package:scanme/scan/sane_scanner.dart';
import 'package:scanme/scan/scanner.dart';
import 'package:scanme/scan/scanner_features.dart';

const _saneOptions = '''
Options specific to device `dev':
  Scan Mode:
    --resolution 100|200|300dpi [300]
    --mode Lineart|Gray|Color [Color]
    --source Flatbed|ADF|ADF-Duplex [Flatbed]
''';

const _esclDuplex = '''<?xml version="1.0" encoding="UTF-8"?>
<scan:ScannerCapabilities xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03"
    xmlns:pwg="http://www.pwg.org/schemas/2010/12/sm">
  <scan:Platen><scan:PlatenInputCaps/></scan:Platen>
  <scan:Adf>
    <scan:AdfSimplexInputCaps/>
    <scan:AdfDuplexInputCaps/>
  </scan:Adf>
</scan:ScannerCapabilities>''';

void main() {
  test('names the scanners towards an application', () {
    expect(
      scannerIdOf(EsclScanner('Brother', Uri.parse('http://192.168.1.50:80/eSCL'))),
      'escl:192.168.1.50',
    );
    expect(
      scannerIdOf(WsdScanner('Canon', Uri.parse('http://192.168.1.60:5357/WDP/SCAN'))),
      'wsd:192.168.1.60',
    );
    expect(scannerIdOf(SaneScanner('Fujitsu', 'fujitsu:ScanSnap:1234')), 'sane:fujitsu:ScanSnap:1234');
    expect(scannerIdOf(const CameraScanner()), 'camera');
  });

  test('reads whether an eSCL scanner scans both sides', () {
    final capabilities = ScannerCapabilities.parse(_esclDuplex);
    expect(capabilities.sources, {ScanSource.platen, ScanSource.feeder});
    expect(capabilities.duplex, isTrue);
    expect(
      ScannerCapabilities.parse(_esclDuplex.replaceAll('<scan:AdfDuplexInputCaps/>', '')).duplex,
      isFalse,
    );
  });

  test('tells the features of a SANE device by its sources', () {
    final features = saneFeatures(SaneOption.parse(_saneOptions));
    expect(features.feeder, isTrue);
    expect(features.duplex, isTrue);

    final flatbed = saneFeatures(SaneOption.parse(_saneOptions.replaceAll('|ADF|ADF-Duplex', '')));
    expect(flatbed.feeder, isFalse);
    expect(flatbed.duplex, isFalse);

    final simplex = saneFeatures(SaneOption.parse(_saneOptions.replaceAll('|ADF-Duplex', '')));
    expect(simplex.feeder, isTrue);
    expect(simplex.duplex, isFalse);
  });

  test('asks a SANE device for the source that scans both sides', () {
    final options = SaneOption.parse(_saneOptions);

    final both = SaneScanner.arguments(
      'dev',
      options,
      const ScanOptions(source: ScanSource.feeder, color: ScanColor.gray, duplex: true),
    );
    expect(both, containsAll(['--mode=Gray', '--source=ADF-Duplex']));
    expect(
      SaneScanner.arguments('dev', options, const ScanOptions(source: ScanSource.feeder)),
      contains('--source=ADF'),
    );
    // The glass has one side only.
    expect(
      SaneScanner.arguments('dev', options, const ScanOptions(duplex: true)),
      contains('--source=Flatbed'),
    );
  });
}
