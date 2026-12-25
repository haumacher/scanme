import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import '../scan/scan_options.dart';

export '../scan/scan_options.dart' show ScanSource;

/// What a scanner can do, as it reports it itself.
class ScannerCapabilities {
  ScannerCapabilities({
    required this.makeAndModel,
    required this.sources,
    required this.resolutions,
    required this.colorModes,
    required this.documentFormats,
    required this.maxWidth,
    required this.maxHeight,
    this.duplex = false,
    this.feederWidth,
    this.feederPosition,
  });

  /// The name of the device, for example "Brother ADS-1700W".
  final String? makeAndModel;

  /// The sources the device has.
  final Set<ScanSource> sources;

  /// The resolutions in dots per inch, ascending.
  final List<int> resolutions;

  /// The color modes, for example `RGB24` and `Grayscale8`.
  final Set<String> colorModes;

  /// The content types the device can deliver, for example `image/jpeg`.
  final Set<String> documentFormats;

  /// The width of the largest page in 1/300 inch, if the device reports it.
  final int? maxWidth;

  /// The height of the largest page in 1/300 inch, if the device reports it.
  final int? maxHeight;

  /// Whether the feeder can scan both sides of a sheet.
  final bool duplex;

  /// The width of the widest sheet the feeder takes in 1/300 inch, if the device reports it.
  final int? feederWidth;

  /// Where the feeder guides a sheet narrower than that: `Left`, `Center` or `Right`, if the
  /// device reports it.
  final String? feederPosition;

  /// How far from the left a sheet of the given width lies in the feeder, in 1/300 inch.
  int feederOffset(int width) {
    final room = (feederWidth ?? width) - width;
    if (room <= 0) {
      return 0;
    }
    return switch (feederPosition) {
      'Center' => room ~/ 2,
      'Right' => room,
      _ => 0,
    };
  }

  /// Reads the answer of the scanner to `ScannerCapabilities`.
  factory ScannerCapabilities.parse(String xml) {
    final root = XmlDocument.parse(xml).rootElement;

    final sources = <ScanSource>{
      if (_all(root, 'Platen').isNotEmpty) ScanSource.platen,
      if (_all(root, 'Adf').isNotEmpty) ScanSource.feeder,
    };
    final resolutions = _all(
      root,
      'XResolution',
    ).map((e) => int.tryParse(e.innerText.trim())).nonNulls.toSet().toList()..sort();
    final feeder = _all(root, 'Adf').firstOrNull;

    return ScannerCapabilities(
      makeAndModel: _text(root, 'MakeAndModel'),
      sources: sources,
      resolutions: resolutions,
      colorModes: _texts(root, 'ColorMode'),
      documentFormats: {..._texts(root, 'DocumentFormat'), ..._texts(root, 'DocumentFormatExt')},
      maxWidth: _max(root, 'MaxWidth'),
      maxHeight: _max(root, 'MaxHeight'),
      duplex: _all(root, 'AdfDuplexInputCaps').isNotEmpty,
      feederWidth: feeder == null ? null : _max(feeder, 'MaxWidth'),
      feederPosition: feeder == null ? null : _text(feeder, 'XImagePosition'),
    );
  }

  static Iterable<XmlElement> _all(XmlElement root, String name) =>
      root.descendantElements.where((e) => e.name.local == name);

  static Set<String> _texts(XmlElement root, String name) =>
      _all(root, name).map((e) => e.innerText.trim()).toSet();

  static String? _text(XmlElement root, String name) => _texts(root, name).firstOrNull;

  static int? _max(XmlElement root, String name) {
    final values = _texts(root, name).map(int.tryParse).nonNulls;
    return values.isEmpty ? null : values.reduce((a, b) => a > b ? a : b);
  }
}

/// How a page is to be scanned.
class ScanSettings {
  const ScanSettings({
    this.source = ScanSource.platen,
    this.resolution = 300,
    this.colorMode = 'RGB24',
    this.documentFormat = 'image/jpeg',
    this.duplex = false,
    this.width = a4Width,
    this.height = a4Height,
    this.xOffset = 0,
  });

  /// The width of an A4 page in 1/300 inch.
  static const a4Width = 2480;

  /// The height of an A4 page in 1/300 inch.
  static const a4Height = 3508;

  final ScanSource source;

  /// Dots per inch.
  final int resolution;

  final String colorMode;

  /// The content type of a delivered page.
  final String documentFormat;

  /// Whether the feeder scans both sides.
  final bool duplex;

  /// The width of the scanned region in 1/300 inch.
  final int width;

  /// The height of the scanned region in 1/300 inch.
  final int height;

  /// How far from the left the scanned region begins, in 1/300 inch.
  final int xOffset;

  /// These settings with the region cut down to what the scanner can take, and laid where the
  /// feeder guides the sheet.
  ScanSettings fitting(ScannerCapabilities capabilities) {
    final maxWidth = capabilities.maxWidth;
    final maxHeight = capabilities.maxHeight;
    final fittingWidth = maxWidth != null && maxWidth < width ? maxWidth : width;
    return ScanSettings(
      source: source,
      resolution: resolution,
      colorMode: colorMode,
      documentFormat: documentFormat,
      duplex: duplex,
      width: fittingWidth,
      height: maxHeight != null && maxHeight < height ? maxHeight : height,
      xOffset: source == ScanSource.feeder ? capabilities.feederOffset(fittingWidth) : 0,
    );
  }

  /// The request body for `ScanJobs`.
  String toXml() {
    final builder = XmlBuilder();
    builder.processing('xml', 'version="1.0" encoding="UTF-8"');
    builder.element(
      'scan:ScanSettings',
      namespaceUris: {
        'scan': 'http://schemas.hp.com/imaging/escl/2011/05/03',
        'pwg': 'http://www.pwg.org/schemas/2010/12/sm',
      },
      nest: () {
        builder.element('pwg:Version', nest: '2.0');
        builder.element('scan:Intent', nest: 'Document');
        builder.element(
          'pwg:ScanRegions',
          nest: () {
            builder.element(
              'pwg:ScanRegion',
              nest: () {
                builder.element('pwg:ContentRegionUnits', nest: 'escl:ThreeHundredthsOfInches');
                builder.element('pwg:XOffset', nest: xOffset);
                builder.element('pwg:YOffset', nest: 0);
                builder.element('pwg:Width', nest: width);
                builder.element('pwg:Height', nest: height);
              },
            );
          },
        );
        builder.element('pwg:InputSource', nest: source == ScanSource.feeder ? 'Feeder' : 'Platen');
        builder.element('scan:ColorMode', nest: colorMode);
        builder.element('scan:XResolution', nest: resolution);
        builder.element('scan:YResolution', nest: resolution);
        builder.element('pwg:DocumentFormat', nest: documentFormat);
        builder.element('scan:DocumentFormatExt', nest: documentFormat);
        builder.element('scan:Duplex', nest: duplex);
      },
    );
    return builder.buildDocument().toXmlString();
  }
}

/// The scanner has refused a request.
class EsclException implements Exception {
  EsclException(this.message, [this.statusCode]);

  final String message;

  /// The HTTP status the scanner answered with, if it answered.
  final int? statusCode;

  @override
  String toString() => statusCode == null ? message : '$message (HTTP $statusCode)';
}

/// Talks eSCL (AirScan) to one scanner in the local network.
class EsclClient {
  /// [baseUri] is the root of the eSCL service, usually `http://<host>/eSCL`.
  EsclClient(
    Uri baseUri, {
    http.Client? httpClient,
    this.busyDelay = const Duration(seconds: 1),
    this.busyRetries = 60,
  }) : baseUri = _withoutTrailingSlash(baseUri),
       _http = httpClient ?? http.Client();

  /// The root of the eSCL service, without a slash at the end.
  final Uri baseUri;

  /// How long to wait before asking a busy scanner again.
  final Duration busyDelay;

  /// How often a busy scanner is asked again before giving up.
  final int busyRetries;

  final http.Client _http;

  /// The eSCL root of the scanner at [address], which is a host name or an IP address, optionally
  /// with a port or as a complete URL.
  static Uri baseUriOf(String address) {
    final text = address.trim();
    final uri = Uri.parse(text.contains('://') ? text : 'http://$text');
    return uri.path.isEmpty || uri.path == '/' ? uri.replace(path: '/eSCL') : uri;
  }

  static Uri _withoutTrailingSlash(Uri uri) =>
      uri.path.endsWith('/') ? uri.replace(path: uri.path.substring(0, uri.path.length - 1)) : uri;

  Uri _resolve(String name) => baseUri.replace(path: '${baseUri.path}/$name');

  /// Asks the scanner what it can do.
  Future<ScannerCapabilities> capabilities() async {
    final response = await _http.get(_resolve('ScannerCapabilities'));
    if (response.statusCode != 200) {
      throw EsclException('The scanner does not answer as an eSCL device', response.statusCode);
    }
    return ScannerCapabilities.parse(response.body);
  }

  /// Scans and delivers one entry per page, in the content type of [settings].
  ///
  /// From the glass plate that is one page, from the feeder all pages lying in it. Cancelling the
  /// subscription cancels the scan.
  Stream<Uint8List> scan(ScanSettings settings) async* {
    final created = await _http.post(
      _resolve('ScanJobs'),
      headers: {'Content-Type': 'text/xml'},
      body: settings.toXml(),
    );
    final location = created.headers['location'];
    if (created.statusCode != 201 || location == null) {
      throw EsclException('The scanner has not started the scan', created.statusCode);
    }

    // The scanner may name itself by a host name that cannot be resolved here: only the path of
    // the job is taken from its answer.
    final jobPath = _withoutTrailingSlash(Uri.parse(location)).path;
    final job = baseUri.replace(path: jobPath);
    final nextDocument = job.replace(path: '$jobPath/NextDocument');

    var finished = false;
    try {
      var pages = 0;
      var retries = 0;
      while (true) {
        final response = await _http.get(nextDocument);
        switch (response.statusCode) {
          case 200:
            pages++;
            retries = 0;
            yield response.bodyBytes;
          case 404 || 410:
            // No further page.
            if (pages == 0) {
              throw EsclException('The scanner has delivered no page', response.statusCode);
            }
            finished = true;
            return;
          case 503:
            if (retries++ >= busyRetries) {
              throw EsclException('The scanner stays busy', response.statusCode);
            }
            await Future<void>.delayed(busyDelay);
          default:
            throw EsclException('The scan has failed', response.statusCode);
        }
      }
    } finally {
      if (!finished) {
        // Failed or cancelled: do not leave the job to the scanner.
        try {
          await _http.delete(job);
        } on Exception {
          // The scanner drops the job by itself after a while.
        }
      }
    }
  }

  /// Releases the connections to the scanner.
  void close() => _http.close();
}
