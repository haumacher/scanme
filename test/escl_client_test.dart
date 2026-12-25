import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:scanme/escl/escl_client.dart';

const _capabilities = '''<?xml version="1.0" encoding="UTF-8"?>
<scan:ScannerCapabilities xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03"
    xmlns:pwg="http://www.pwg.org/schemas/2010/12/sm">
  <pwg:Version>2.63</pwg:Version>
  <pwg:MakeAndModel>Test Scanner 1</pwg:MakeAndModel>
  <scan:Platen>
    <scan:PlatenInputCaps>
      <scan:MaxWidth>2550</scan:MaxWidth>
      <scan:MaxHeight>3300</scan:MaxHeight>
      <scan:SettingProfiles>
        <scan:SettingProfile>
          <scan:ColorModes>
            <scan:ColorMode>Grayscale8</scan:ColorMode>
            <scan:ColorMode>RGB24</scan:ColorMode>
          </scan:ColorModes>
          <scan:DocumentFormats>
            <pwg:DocumentFormat>image/jpeg</pwg:DocumentFormat>
            <scan:DocumentFormatExt>application/pdf</scan:DocumentFormatExt>
          </scan:DocumentFormats>
          <scan:SupportedResolutions>
            <scan:DiscreteResolutions>
              <scan:DiscreteResolution>
                <scan:XResolution>300</scan:XResolution>
                <scan:YResolution>300</scan:YResolution>
              </scan:DiscreteResolution>
              <scan:DiscreteResolution>
                <scan:XResolution>100</scan:XResolution>
                <scan:YResolution>100</scan:YResolution>
              </scan:DiscreteResolution>
            </scan:DiscreteResolutions>
          </scan:SupportedResolutions>
        </scan:SettingProfile>
      </scan:SettingProfiles>
    </scan:PlatenInputCaps>
  </scan:Platen>
</scan:ScannerCapabilities>''';

void main() {
  test('reads the capabilities of a scanner', () {
    final capabilities = ScannerCapabilities.parse(_capabilities);

    expect(capabilities.makeAndModel, 'Test Scanner 1');
    expect(capabilities.sources, {ScanSource.platen});
    expect(capabilities.resolutions, [100, 300]);
    expect(capabilities.colorModes, {'Grayscale8', 'RGB24'});
    expect(capabilities.documentFormats, {'image/jpeg', 'application/pdf'});
    expect(capabilities.maxWidth, 2550);
    expect(capabilities.maxHeight, 3300);
  });

  test('lays the region where the feeder guides the sheet', () {
    String feeder(String position) =>
        '<c xmlns:pwg="p" xmlns:scan="s"><scan:Platen><scan:MaxWidth>3000</scan:MaxWidth></scan:Platen>'
        '<scan:Adf><scan:AdfSimplexInputCaps><scan:MaxWidth>2550</scan:MaxWidth></scan:AdfSimplexInputCaps>'
        '<scan:Justification><pwg:XImagePosition>$position</pwg:XImagePosition></scan:Justification>'
        '</scan:Adf></c>';
    int offset(String position, {ScanSource source = ScanSource.feeder, int width = ScanSettings.a4Width}) =>
        ScanSettings(
          source: source,
          width: width,
        ).fitting(ScannerCapabilities.parse(feeder(position))).xOffset;

    expect(offset('Center'), 35);
    expect(offset('Right'), 70);
    expect(offset('Left'), 0);
    expect(offset('Center', width: 2550), 0);
    expect(offset('Center', width: 2800), 0);
    // On the glass the paper lies in the corner.
    expect(offset('Center', source: ScanSource.platen), 0);
    expect(
      const ScanSettings(source: ScanSource.feeder)
          .fitting(ScannerCapabilities.parse(feeder('Center')))
          .toXml(),
      contains('<pwg:XOffset>35</pwg:XOffset>'),
    );
  });

  test('cuts the region down to what the scanner can take', () {
    final settings = const ScanSettings().fitting(ScannerCapabilities.parse(_capabilities));

    expect(settings.width, ScanSettings.a4Width);
    expect(settings.height, 3300);
    expect(settings.toXml(), contains('<pwg:Height>3300</pwg:Height>'));
  });

  test('completes an address to the eSCL root', () {
    expect(EsclClient.baseUriOf('192.168.1.50').toString(), 'http://192.168.1.50/eSCL');
    expect(EsclClient.baseUriOf('scanner.local:8080').toString(), 'http://scanner.local:8080/eSCL');
    expect(EsclClient.baseUriOf('http://scanner/root/').toString(), 'http://scanner/root/');
  });

  test('delivers the pages of a scan until the scanner has no more', () async {
    final requests = <String>[];
    final answers = [
      http.Response('', 503),
      http.Response.bytes([1], 200),
      http.Response.bytes([2], 200),
      http.Response('', 404),
    ];
    final client = EsclClient(
      Uri.parse('http://192.168.1.50/eSCL/'),
      busyDelay: Duration.zero,
      httpClient: MockClient((request) async {
        requests.add('${request.method} ${request.url}');
        if (request.method == 'POST') {
          expect(request.body, contains('<pwg:InputSource>Feeder</pwg:InputSource>'));
          // A host name that cannot be resolved from here.
          return http.Response('', 201, headers: {'location': 'http://scanner.invalid/eSCL/ScanJobs/7'});
        }
        return answers.removeAt(0);
      }),
    );

    final pages = await client.scan(const ScanSettings(source: ScanSource.feeder)).toList();

    expect(pages, [
      [1],
      [2],
    ]);
    expect(requests.first, 'POST http://192.168.1.50/eSCL/ScanJobs');
    expect(requests.last, 'GET http://192.168.1.50/eSCL/ScanJobs/7/NextDocument');
    expect(requests.where((r) => r.startsWith('DELETE')), isEmpty);
  });

  test('cancels the job when the scan fails', () async {
    final requests = <String>[];
    final client = EsclClient(
      Uri.parse('http://192.168.1.50/eSCL'),
      httpClient: MockClient((request) async {
        requests.add('${request.method} ${request.url.path}');
        return request.method == 'POST'
            ? http.Response('', 201, headers: {'location': '/eSCL/ScanJobs/7'})
            : http.Response('', 500);
      }),
    );

    await expectLater(client.scan(const ScanSettings()).toList(), throwsA(isA<EsclException>()));
    expect(requests.last, 'DELETE /eSCL/ScanJobs/7');
  });
}
