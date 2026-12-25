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
    -x 0..215.9mm [215.9]
    -y 0..297.18mm [297.18]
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

    expect(SaneScanner.arguments('dev', options, const ScanOptions()), [
      '-d',
      'dev',
      '--format=jpeg',
      '--resolution=300',
      '--mode=Color',
      '-x',
      '210.0',
      '-y',
      '297.0',
      '--source=Flatbed',
    ]);
    expect(
      SaneScanner.arguments(
        'dev',
        options,
        const ScanOptions(source: ScanSource.feeder, resolution: 150),
      ).last,
      '--source=ADF',
    );
  });

  test('scans in gray and the whole glass when asked to', () {
    final arguments = SaneScanner.arguments(
      'dev',
      SaneOption.parse(_help),
      const ScanOptions(color: ScanColor.gray, paper: null),
    );

    expect(arguments, containsAllInOrder(['--mode=Gray', '-x', '215.9', '-y', '297.18']));
  });

  test('leaves out an option the device lists as inactive', () {
    final options = SaneOption.parse('''
    --resolution auto||50|75|100|150|200|300|450|600dpi [300]
    --mode auto|Color|Halftone|Gray|Lineart [Color]
    --source auto|Flatbed [inactive]
''');

    expect(SaneScanner.arguments('dev', options, const ScanOptions(resolution: 250)), [
      '-d',
      'dev',
      '--format=jpeg',
      '--resolution=200',
      '--mode=Color',
    ]);
  });

  test('scans both sides, and where the feeder guides the sheet', () {
    final options = SaneOption.parse('''
    --source ADF|ADF Duplex [ADF]
    -l 0..215.9mm [0]
    -x 0..215.9mm [215.9]
    --adf-justification-x <string> [center] [read-only]
''');

    List<String> arguments({PaperSize? paper}) => SaneScanner.arguments(
      'dev',
      options,
      ScanOptions(source: ScanSource.feeder, duplex: true, paper: paper),
    );
    expect(options['source']!.choices, ['ADF', 'ADF Duplex']);
    expect(arguments(paper: PaperSize.a4), containsAllInOrder(['-l', '2.95', '--source=ADF Duplex']));
    expect(arguments(paper: null), isNot(contains('-l')));
  });

  test('refuses the feeder of a device without one', () {
    final options = SaneOption.parse('    --source Flatbed [Flatbed]\n');

    expect(
      () => SaneScanner.arguments('dev', options, const ScanOptions(source: ScanSource.feeder)),
      throwsA(isA<SaneException>()),
    );
  });
}
