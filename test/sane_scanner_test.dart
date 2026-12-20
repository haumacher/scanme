import 'package:flutter_test/flutter_test.dart';
import 'package:scanme/scan/sane_scanner.dart';
import 'package:scanme/scan/scanner.dart';

const _help = '''
All options specific to device `airscan:w1:EPSON ET-2710 Series':
  Standard:
    --resolution 100|300dpi [300]
        Sets the resolution of the scanned image.
    --mode Color|Gray [Color]
        Selects the scan mode (e.g., lineart, monochrome, or color).
    --source Flatbed|ADF [Flatbed]
        Selects the scan source (such as a document-feeder).
  Geometry:
    -l 0..215.9mm [0]
    --preview[=(yes|no)] [no]
''';

void main() {
  test('reads the devices SANE lists', () {
    final scanners = SaneScanner.parseList("airscan:w1:EPSON ET-2710 Series\tWSD EPSON ET-2710 Series\n\n");

    expect(scanners.single.device, 'airscan:w1:EPSON ET-2710 Series');
    expect(scanners.single.name, 'WSD EPSON ET-2710 Series');
  });

  test('reads the options of a device', () {
    final options = SaneOption.parse(_help);

    expect(options['resolution']!.values, '100|300dpi');
    expect(options['mode']!.choices, ['Color', 'Gray']);
    expect(options['resolution']!.nearest(200), 100);
    expect(options['resolution']!.nearest(600), 300);
    expect(SaneOption('resolution', '50..1200dpi').nearest(2400), 1200);
  });

  test('builds the call for the glass plate and for the feeder', () {
    final options = SaneOption.parse(_help);

    expect(SaneScanner.arguments('dev', options, ScanSource.platen, 300), [
      '-d',
      'dev',
      '--format=jpeg',
      '--resolution=300',
      '--mode=Color',
      '--source=Flatbed',
    ]);
    expect(SaneScanner.arguments('dev', options, ScanSource.feeder, 150).last, '--source=ADF');
  });

  test('leaves out an option the device lists as inactive', () {
    final options = SaneOption.parse('''
    --resolution auto||50|75|100|150|200|300|450|600dpi [300]
    --mode auto|Color|Halftone|Gray|Lineart [Color]
    --source auto|Flatbed [inactive]
''');

    expect(SaneScanner.arguments('dev', options, ScanSource.platen, 250), [
      '-d',
      'dev',
      '--format=jpeg',
      '--resolution=200',
      '--mode=Color',
    ]);
  });

  test('refuses the feeder of a device without one', () {
    final options = SaneOption.parse('    --source Flatbed [Flatbed]\n');

    expect(
      () => SaneScanner.arguments('dev', options, ScanSource.feeder, 300),
      throwsA(isA<SaneException>()),
    );
  });
}
