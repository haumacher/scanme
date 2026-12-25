import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import '../scan/scan_options.dart';
import 'soap.dart';

/// What one source of a WSD scanner can do.
class WsdSourceCapabilities {
  WsdSourceCapabilities({
    required this.resolutions,
    required this.colors,
    required this.maxWidth,
    required this.maxHeight,
  });

  /// The resolutions in dots per inch, ascending.
  final List<int> resolutions;

  /// The color modes, for example `RGB24` and `Grayscale8`.
  final Set<String> colors;

  /// The width of the largest page in 1/1000 inch, if the device reports it.
  final int? maxWidth;

  /// The height of the largest page in 1/1000 inch, if the device reports it.
  final int? maxHeight;
}

/// What a WSD scanner can do, as it reports it itself.
class WsdCapabilities {
  WsdCapabilities({required this.name, required this.formats, required this.sources, this.duplex = false});

  /// The name of the device.
  final String? name;

  /// The formats the device delivers, for example `jfif`, `exif`, `tiff-single-uncompressed`.
  final Set<String> formats;

  /// The sources the device has with what each can do.
  final Map<ScanSource, WsdSourceCapabilities> sources;

  /// Whether the feeder can scan both sides of a sheet.
  final bool duplex;

  /// The format to ask for to get JPEG pictures, or `null` if the device delivers none.
  String? get jpegFormat => const ['jfif', 'exif'].where(formats.contains).firstOrNull;

  /// Reads the answer of the scanner to `GetScannerElements`.
  factory WsdCapabilities.parse(String xml) {
    final root = XmlDocument.parse(xml).rootElement;
    final sources = <ScanSource, WsdSourceCapabilities>{};

    final platen = Soap.first(root, 'Platen');
    if (platen != null) {
      sources[ScanSource.platen] = _source(platen, 'Platen');
    }
    final feeder = Soap.first(root, 'ADF');
    if (feeder != null) {
      // The feeder describes each side it can scan; the front side is what counts here.
      sources[ScanSource.feeder] = _source(Soap.first(feeder, 'ADFFront') ?? feeder, 'ADF');
    }

    return WsdCapabilities(
      name: Soap.text(root, 'ScannerName'),
      formats: Soap.all(root, 'FormatValue').map((e) => e.innerText.trim()).toSet(),
      sources: sources,
      duplex: const {'1', 'true'}.contains(Soap.text(feeder, 'ADFSupportsDuplex')?.toLowerCase()),
    );
  }

  static WsdSourceCapabilities _source(XmlElement element, String prefix) {
    final resolutions = Soap.first(element, '${prefix}Resolutions');
    final widths = resolutions == null ? null : Soap.first(resolutions, 'Widths');
    final maximum = Soap.first(element, '${prefix}MaximumSize');
    final color = Soap.first(element, '${prefix}Color');
    return WsdSourceCapabilities(
      resolutions:
          (widths == null ? const <XmlElement>[] : Soap.all(widths, 'Width'))
              .map((e) => int.tryParse(e.innerText.trim()))
              .nonNulls
              .toSet()
              .toList()
            ..sort(),
      colors: (color == null ? const <XmlElement>[] : Soap.all(color, 'ColorEntry'))
          .map((e) => e.innerText.trim())
          .toSet(),
      maxWidth: int.tryParse(Soap.text(maximum, 'Width') ?? ''),
      maxHeight: int.tryParse(Soap.text(maximum, 'Height') ?? ''),
    );
  }
}

/// The scanner has refused a request.
class WsdException implements Exception {
  WsdException(this.message, [this.code]);

  final String message;

  /// The code of the fault the scanner answered with, for example `ClientErrorNoImagesAvailable`.
  final String? code;

  @override
  String toString() => code == null ? message : '$message ($code)';
}

/// Talks WSD-Scan (Web Services on Devices) to one scanner in the local network.
class WsdClient {
  /// [serviceUri] is the address of the scan service, for example `http://<host>/WDP/SCAN`.
  WsdClient(this.serviceUri, {http.Client? httpClient}) : _http = httpClient ?? http.Client();

  static const scanNamespace = 'http://schemas.microsoft.com/windows/2006/08/wdp/scan';

  /// The fault that says the job has no further page.
  static const noImagesAvailable = 'ClientErrorNoImagesAvailable';

  /// The width of an A4 page in 1/1000 inch.
  static const a4Width = 8268;

  /// The height of an A4 page in 1/1000 inch.
  static const a4Height = 11693;

  final Uri serviceUri;

  final http.Client _http;

  Future<MultipartAnswer> _call(String operation, String body) async {
    final response = await _http.post(
      serviceUri,
      headers: {'Content-Type': 'application/soap+xml; charset=utf-8'},
      body: Soap.envelope(
        to: serviceUri.toString(),
        action: '$scanNamespace/$operation',
        body: body,
        namespaces: {'sca': scanNamespace},
      ),
    );
    final answer = MultipartAnswer.parse(response.bodyBytes, response.headers['content-type']);

    final XmlElement envelope;
    try {
      envelope = XmlDocument.parse(answer.message).rootElement;
    } on XmlException {
      throw WsdException('The scanner does not answer as a WSD device (HTTP ${response.statusCode})');
    }
    final fault = Soap.faultCode(envelope);
    if (fault != null) {
      throw WsdException(Soap.faultText(envelope) ?? 'The scanner has refused the request', fault);
    }
    if (response.statusCode != 200) {
      throw WsdException('The scanner has refused the request (HTTP ${response.statusCode})');
    }
    return answer;
  }

  /// Asks the scanner what it can do.
  Future<WsdCapabilities> capabilities() async {
    final answer = await _call(
      'GetScannerElements',
      '<sca:GetScannerElementsRequest><sca:RequestedElements>'
          '<sca:Name>sca:ScannerDescription</sca:Name>'
          '<sca:Name>sca:ScannerConfiguration</sca:Name>'
          '</sca:RequestedElements></sca:GetScannerElementsRequest>',
    );
    return WsdCapabilities.parse(answer.message);
  }

  /// The ticket that describes a scan as [options] ask for, cut down to what the scanner can take.
  static String ticket(WsdCapabilities capabilities, ScanOptions options) {
    final source = options.source;
    final resolution = options.resolution;
    final format = capabilities.jpegFormat;
    if (format == null) {
      throw WsdException('The scanner delivers no JPEG pictures');
    }
    final limits = capabilities.sources[source];
    if (limits == null) {
      throw WsdException(
        source == ScanSource.feeder ? 'The scanner has no document feeder' : 'The scanner has no glass plate',
      );
    }

    final paper = options.paper;
    final width = paper == null
        ? limits.maxWidth ?? a4Width
        : _atMost(_units(paper.widthMm), limits.maxWidth);
    final height = paper == null
        ? limits.maxHeight ?? a4Height
        : _atMost(_units(paper.heightMm), limits.maxHeight);
    final dpi = limits.resolutions.isEmpty
        ? resolution
        : limits.resolutions.reduce((a, b) => (a - resolution).abs() <= (b - resolution).abs() ? a : b);
    final wanted = options.color == ScanColor.gray ? 'Grayscale8' : 'RGB24';
    final color = limits.colors.isEmpty || limits.colors.contains(wanted)
        ? wanted
        : limits.colors.contains('RGB24')
        ? 'RGB24'
        : limits.colors.first;

    final duplex = options.duplex && source == ScanSource.feeder && capabilities.duplex;
    final side =
        '<sca:ScanRegion>'
        '<sca:ScanRegionXOffset>0</sca:ScanRegionXOffset>'
        '<sca:ScanRegionYOffset>0</sca:ScanRegionYOffset>'
        '<sca:ScanRegionWidth>$width</sca:ScanRegionWidth>'
        '<sca:ScanRegionHeight>$height</sca:ScanRegionHeight>'
        '</sca:ScanRegion>'
        '<sca:ColorProcessing>$color</sca:ColorProcessing>'
        '<sca:Resolution><sca:Width>$dpi</sca:Width><sca:Height>$dpi</sca:Height></sca:Resolution>';
    final inputSource = switch (source) {
      ScanSource.platen => 'Platen',
      ScanSource.feeder => duplex ? 'ADFDuplex' : 'ADF',
    };

    return '<sca:ScanTicket>'
        '<sca:JobDescription>'
        '<sca:JobName>ScanMe</sca:JobName>'
        '<sca:JobOriginatingUserName>ScanMe</sca:JobOriginatingUserName>'
        '</sca:JobDescription>'
        '<sca:DocumentParameters>'
        '<sca:Format>$format</sca:Format>'
        // 0 means all pages lying in the feeder.
        '<sca:ImagesToTransfer>${source == ScanSource.feeder ? 0 : 1}</sca:ImagesToTransfer>'
        '<sca:InputSource>$inputSource</sca:InputSource>'
        '<sca:InputSize><sca:InputMediaSize>'
        '<sca:Width>$width</sca:Width><sca:Height>$height</sca:Height>'
        '</sca:InputMediaSize></sca:InputSize>'
        '<sca:MediaSides>'
        '<sca:MediaFront>$side</sca:MediaFront>'
        '${duplex ? '<sca:MediaBack>$side</sca:MediaBack>' : ''}'
        '</sca:MediaSides>'
        '</sca:DocumentParameters>'
        '</sca:ScanTicket>';
  }

  /// Millimeters in 1/1000 inch.
  static int _units(double mm) => (mm / 25.4 * 1000).round();

  static int _atMost(int wanted, int? limit) => limit != null && limit < wanted ? limit : wanted;

  /// Scans and delivers one JPEG picture per page.
  ///
  /// From the glass plate that is one page, from the feeder all pages lying in it. Cancelling the
  /// subscription cancels the scan.
  Stream<Uint8List> scan(ScanOptions options) async* {
    final source = options.source;
    final ticket = WsdClient.ticket(await capabilities(), options);
    final created = await _call(
      'CreateScanJob',
      '<sca:CreateScanJobRequest>$ticket</sca:CreateScanJobRequest>',
    );
    final job = XmlDocument.parse(created.message).rootElement;
    final id = Soap.text(job, 'JobId');
    final token = Soap.text(job, 'JobToken');
    if (id == null || token == null) {
      throw WsdException('The scanner has not started the scan');
    }

    var finished = false;
    try {
      var pages = 0;
      while (true) {
        final MultipartAnswer answer;
        try {
          // The scanner answers when the page is through.
          answer = await _call(
            'RetrieveImage',
            '<sca:RetrieveImageRequest>'
                '<sca:JobId>${Soap.escape(id)}</sca:JobId>'
                '<sca:JobToken>${Soap.escape(token)}</sca:JobToken>'
                '<sca:DocumentDescription><sca:DocumentName>page</sca:DocumentName></sca:DocumentDescription>'
                '</sca:RetrieveImageRequest>',
          );
        } on WsdException catch (error) {
          if (error.code == noImagesAvailable && pages > 0) {
            finished = true;
            return;
          }
          // The scanner has given up the job itself.
          finished = error.code == noImagesAvailable;
          rethrow;
        }
        final page = answer.attachment;
        if (page == null || page.isEmpty) {
          throw WsdException('The scanner has delivered no page');
        }
        pages++;
        yield page;
        if (source == ScanSource.platen) {
          // The job of a single page ends with that page.
          finished = true;
          return;
        }
      }
    } finally {
      if (!finished) {
        // Failed or cancelled: do not leave the job to the scanner.
        try {
          await _call(
            'CancelJob',
            '<sca:CancelJobRequest><sca:JobId>${Soap.escape(id)}</sca:JobId></sca:CancelJobRequest>',
          );
        } on Exception {
          // The scanner drops the job by itself after a while.
        }
      }
    }
  }

  /// Releases the connections to the scanner.
  void close() => _http.close();
}
