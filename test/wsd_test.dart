import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:scanme/scan/scanner.dart';
import 'package:scanme/wsd/soap.dart';
import 'package:scanme/wsd/wsd_client.dart';
import 'package:scanme/wsd/wsd_discovery.dart';

const _ns =
    'xmlns:soap="http://www.w3.org/2003/05/soap-envelope" '
    'xmlns:wsa="http://schemas.xmlsoap.org/ws/2004/08/addressing" '
    'xmlns:wsd="http://schemas.xmlsoap.org/ws/2005/04/discovery" '
    'xmlns:wsdp="http://schemas.xmlsoap.org/ws/2006/02/devprof" '
    'xmlns:wscn="http://schemas.microsoft.com/windows/2006/08/wdp/scan"';

String _envelope(String body) =>
    '<?xml version="1.0"?><soap:Envelope $_ns><soap:Body>$body</soap:Body></soap:Envelope>';

final _elements = _envelope('''
<wscn:GetScannerElementsResponse><wscn:ScannerElements>
<wscn:ElementData><wscn:ScannerDescription><wscn:ScannerName>Test (ET)</wscn:ScannerName></wscn:ScannerDescription></wscn:ElementData>
<wscn:ElementData><wscn:ScannerConfiguration>
<wscn:DeviceSettings><wscn:FormatsSupported><wscn:FormatValue>exif</wscn:FormatValue><wscn:FormatValue>tiff-single-uncompressed</wscn:FormatValue></wscn:FormatsSupported></wscn:DeviceSettings>
<wscn:Platen>
<wscn:PlatenOpticalResolution><wscn:Width>1200</wscn:Width><wscn:Height>1200</wscn:Height></wscn:PlatenOpticalResolution>
<wscn:PlatenResolutions><wscn:Widths><wscn:Width>100</wscn:Width><wscn:Width>300</wscn:Width></wscn:Widths><wscn:Heights><wscn:Height>100</wscn:Height><wscn:Height>300</wscn:Height></wscn:Heights></wscn:PlatenResolutions>
<wscn:PlatenColor><wscn:ColorEntry>RGB24</wscn:ColorEntry><wscn:ColorEntry>Grayscale8</wscn:ColorEntry></wscn:PlatenColor>
<wscn:PlatenMinimumSize><wscn:Width>200</wscn:Width><wscn:Height>200</wscn:Height></wscn:PlatenMinimumSize>
<wscn:PlatenMaximumSize><wscn:Width>8500</wscn:Width><wscn:Height>11000</wscn:Height></wscn:PlatenMaximumSize>
</wscn:Platen>
</wscn:ScannerConfiguration></wscn:ElementData>
</wscn:ScannerElements></wscn:GetScannerElementsResponse>''');

final _noImages = _envelope(
  '<soap:Fault><soap:Code><soap:Value>soap:Sender</soap:Value><soap:Subcode>'
  '<soap:Value>wscn:ClientErrorNoImagesAvailable</soap:Value></soap:Subcode></soap:Code>'
  '<soap:Reason><soap:Text>No images.</soap:Text></soap:Reason></soap:Fault>',
);

http.Response _image(List<int> picture) {
  final bytes = BytesBuilder()
    ..add(
      utf8.encode(
        '--B1\r\nContent-Type:application/xop+xml; type=application/soap+xml\r\n'
        'Content-ID:<soap@soap>\r\n\r\n${_envelope('<wscn:RetrieveImageResponse/>')}\r\n'
        '--B1\r\nContent-Type:image/jpeg\r\nContent-ID:<1@x>\r\n\r\n',
      ),
    )
    ..add(picture)
    ..add(utf8.encode('\r\n--B1--\r\n'));
  return http.Response.bytes(
    bytes.takeBytes(),
    200,
    headers: {'content-type': 'multipart/related; boundary="B1"; type="application/xop+xml"'},
  );
}

void main() {
  test('takes a multipart answer apart', () {
    // Line breaks and dashes inside the picture must survive.
    final picture = [0xff, 0xd8, 13, 10, 45, 45, 0, 13, 10];
    final response = _image(picture);
    final answer = MultipartAnswer.parse(response.bodyBytes, response.headers['content-type']);

    expect(answer.message, contains('RetrieveImageResponse'));
    expect(answer.attachment, picture);
  });

  test('reads the capabilities of a scanner', () {
    final capabilities = WsdCapabilities.parse(_elements);

    expect(capabilities.name, 'Test (ET)');
    expect(capabilities.jpegFormat, 'exif');
    expect(capabilities.sources.keys, [ScanSource.platen]);
    expect(capabilities.sources[ScanSource.platen]!.resolutions, [100, 300]);
    expect(capabilities.sources[ScanSource.platen]!.maxHeight, 11000);
  });

  test('fits the ticket to the scanner', () {
    final capabilities = WsdCapabilities.parse(_elements);
    final ticket = WsdClient.ticket(capabilities, const ScanOptions(resolution: 200, paper: null));

    expect(ticket, contains('<sca:Format>exif</sca:Format>'));
    expect(ticket, contains('<sca:Resolution><sca:Width>100</sca:Width>'));
    expect(ticket, contains('<sca:ScanRegionHeight>11000</sca:ScanRegionHeight>'));
    expect(ticket, contains('<sca:ColorProcessing>RGB24</sca:ColorProcessing>'));

    final small = WsdClient.ticket(
      capabilities,
      const ScanOptions(color: ScanColor.gray, paper: PaperSize.a5),
    );
    expect(small, contains('<sca:ColorProcessing>Grayscale8</sca:ColorProcessing>'));
    expect(small, contains('<sca:ScanRegionWidth>5827</sca:ScanRegionWidth>'));
    expect(small, contains('<sca:ScanRegionHeight>8268</sca:ScanRegionHeight>'));
    expect(
      () => WsdClient.ticket(capabilities, const ScanOptions(source: ScanSource.feeder)),
      throwsA(isA<WsdException>()),
    );
  });

  test('asks for both sides only where the feeder can scan them', () {
    String elements(String duplex) => _envelope(
      '<wscn:ScannerConfiguration><wscn:FormatValue>jfif</wscn:FormatValue><wscn:ADF>'
      '<wscn:ADFSupportsDuplex>$duplex</wscn:ADFSupportsDuplex>'
      '<wscn:ADFFront><wscn:ADFMaximumSize><wscn:Width>8500</wscn:Width><wscn:Height>14000</wscn:Height>'
      '</wscn:ADFMaximumSize></wscn:ADFFront></wscn:ADF></wscn:ScannerConfiguration>',
    );
    String ticket(String supported, {bool duplex = true}) => WsdClient.ticket(
      WsdCapabilities.parse(elements(supported)),
      ScanOptions(source: ScanSource.feeder, duplex: duplex),
    );

    final both = ticket('1');
    expect(both, contains('<sca:InputSource>ADFDuplex</sca:InputSource>'));
    expect(both, contains('<sca:MediaBack><sca:ScanRegion>'));
    for (final front in [ticket('0'), ticket('true', duplex: false)]) {
      expect(front, contains('<sca:InputSource>ADF</sca:InputSource>'));
      expect(front, isNot(contains('MediaBack')));
    }
    expect(ticket('true'), both);
  });

  test('scans a page from the glass plate', () async {
    final actions = <String>[];
    final client = WsdClient(
      Uri.parse('http://192.168.1.50/WDP/SCAN'),
      httpClient: MockClient((request) async {
        final action = RegExp(r'<wsa:Action>.*/(\w+)</wsa:Action>').firstMatch(request.body)!.group(1)!;
        actions.add(action);
        return switch (action) {
          'GetScannerElements' => http.Response(_elements, 200),
          'CreateScanJob' => http.Response(
            _envelope(
              '<wscn:CreateScanJobResponse><wscn:JobId>7</wscn:JobId>'
              '<wscn:JobToken>T7</wscn:JobToken></wscn:CreateScanJobResponse>',
            ),
            200,
          ),
          _ => _image([1, 2, 3]),
        };
      }),
    );

    final pages = await client.scan(const ScanOptions()).toList();

    expect(pages, [
      [1, 2, 3],
    ]);
    expect(actions, ['GetScannerElements', 'CreateScanJob', 'RetrieveImage']);
  });

  test('reports the fault of a scanner that delivers no page', () async {
    final client = WsdClient(
      Uri.parse('http://192.168.1.50/WDP/SCAN'),
      httpClient: MockClient((request) async {
        if (request.body.contains('GetScannerElements<')) {
          return http.Response(_elements, 200);
        }
        if (request.body.contains('CreateScanJob<')) {
          return http.Response(
            _envelope(
              '<wscn:CreateScanJobResponse><wscn:JobId>7</wscn:JobId>'
              '<wscn:JobToken>T7</wscn:JobToken></wscn:CreateScanJobResponse>',
            ),
            200,
          );
        }
        expect(request.body, isNot(contains('CancelJob<')));
        return http.Response(_noImages, 400);
      }),
    );

    await expectLater(
      client.scan(const ScanOptions()).toList(),
      throwsA(isA<WsdException>().having((e) => e.code, 'code', WsdClient.noImagesAvailable)),
    );
  });

  test('recognizes a scanner among the answers to a search', () {
    String match(String types) => _envelope(
      '<wsd:ProbeMatches><wsd:ProbeMatch>'
      '<wsa:EndpointReference><wsa:Address>urn:uuid:1</wsa:Address></wsa:EndpointReference>'
      '<wsd:Types>$types</wsd:Types>'
      '<wsd:XAddrs>http://[fe80::1]:80/WSD/DEVICE http://192.168.1.50:80/WSD/DEVICE</wsd:XAddrs>'
      '</wsd:ProbeMatch></wsd:ProbeMatches>',
    );

    final scanner = WsdDiscovery.parseProbeMatch(match('wsdp:Device wscn:ScanDeviceType'))!;
    expect(scanner.endpoint, 'urn:uuid:1');
    expect(scanner.metadata.toString(), 'http://192.168.1.50/WSD/DEVICE');

    expect(WsdDiscovery.parseProbeMatch(match('wsdp:Device pub:Computer')), isNull);
    expect(WsdDiscovery.parseProbeMatch('no xml'), isNull);
  });

  test('finds the scan service in the description of a device', () {
    final metadata = _envelope(
      '<wsdp:ThisDevice><wsdp:FriendlyName>Test (ET)</wsdp:FriendlyName></wsdp:ThisDevice>'
      '<wsdp:Relationship>'
      '<wsdp:Hosted><wsa:EndpointReference><wsa:Address>http://printer.invalid:80/WDP/PRINT</wsa:Address>'
      '</wsa:EndpointReference><wsdp:Types>wprt:PrinterServiceType</wsdp:Types></wsdp:Hosted>'
      '<wsdp:Hosted><wsa:EndpointReference><wsa:Address>http://printer.invalid:80/WDP/SCAN</wsa:Address>'
      '</wsa:EndpointReference><wsdp:Types>wscn:ScannerServiceType</wsdp:Types></wsdp:Hosted>'
      '</wsdp:Relationship>',
    );

    final scanner = WsdDiscovery.parseMetadata(metadata, Uri.parse('http://192.168.1.50:80/WSD/DEVICE'))!;

    expect(scanner.name, 'Test (ET)');
    expect(scanner.serviceUri.toString(), 'http://192.168.1.50/WDP/SCAN');
  });
}
