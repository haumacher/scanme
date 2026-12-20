import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import 'soap.dart';

/// A WSD scanner that has answered a search.
class DiscoveredWsdScanner {
  DiscoveredWsdScanner({required this.name, required this.serviceUri});

  /// The name the device gives itself.
  final String name;

  /// The address of its scan service.
  final Uri serviceUri;
}

/// Finds the WSD scanners in the local network (WS-Discovery).
abstract final class WsdDiscovery {
  /// The group and the port every WSD device listens on for a search.
  static final multicastAddress = InternetAddress('239.255.255.250');
  static const port = 3702;

  static const _discoveryNamespace = 'http://schemas.xmlsoap.org/ws/2005/04/discovery';
  static const _transferGet = 'http://schemas.xmlsoap.org/ws/2004/09/transfer/Get';

  /// The search message every WSD device answers.
  static String probe() => Soap.envelope(
    to: 'urn:schemas-xmlsoap-org:ws:2005:04:discovery',
    action: '$_discoveryNamespace/Probe',
    body: '<wsd:Probe><wsd:Types>wsdp:Device</wsd:Types></wsd:Probe>',
    namespaces: {'wsd': _discoveryNamespace, 'wsdp': 'http://schemas.xmlsoap.org/ws/2006/02/devprof'},
    replyTo: false,
  );

  /// Searches for [timeout] and results in the scanners that have answered.
  ///
  /// Without [target] the whole local network is asked (multicast). With [target] only that
  /// device is asked, which also works where multicast is not allowed or does not get through.
  static Future<List<DiscoveredWsdScanner>> find({
    InternetAddress? target,
    Duration timeout = const Duration(seconds: 5),
    http.Client? httpClient,
  }) async {
    final answers = <String, ({String endpoint, Uri metadata})>{};
    final sockets = await _sockets(multicast: target == null);
    try {
      for (final socket in sockets) {
        socket.listen((event) {
          if (event != RawSocketEvent.read) {
            return;
          }
          final datagram = socket.receive();
          if (datagram == null) {
            return;
          }
          final match = parseProbeMatch(utf8.decode(datagram.data, allowMalformed: true));
          if (match != null) {
            // The device is reached where its answer came from, whatever name it gives itself.
            answers[match.endpoint] = (
              endpoint: match.endpoint,
              metadata: match.metadata.replace(host: datagram.address.address),
            );
          }
        });
      }
      final message = utf8.encode(probe());
      // Datagrams get lost, and a device that sleeps misses the first ones: ask again and again,
      // at first quickly, and listen on after the last question.
      const questions = [0.0, 0.1, 0.3, 0.6];
      for (var n = 0; n < questions.length; n++) {
        for (final socket in sockets) {
          socket.send(message, target ?? multicastAddress, port);
        }
        final next = n + 1 < questions.length ? questions[n + 1] : 1.0;
        await Future<void>.delayed(timeout * (next - questions[n]));
      }
    } finally {
      for (final socket in sockets) {
        socket.close();
      }
    }

    final client = httpClient ?? http.Client();
    try {
      final scanners = await Future.wait(
        answers.values.map((answer) async {
          try {
            return await _describe(client, answer.endpoint, answer.metadata);
          } on Exception {
            // A device that does not describe itself cannot be used.
            return null;
          }
        }),
      );
      return scanners.nonNulls.toList();
    } finally {
      if (httpClient == null) {
        client.close();
      }
    }
  }

  /// The sockets to ask through. A question to the whole network leaves through every network
  /// this device is in: on a phone the mobile network may be the one preferred, where no scanner
  /// is.
  static Future<List<RawDatagramSocket>> _sockets({required bool multicast}) async {
    final sockets = <RawDatagramSocket>[];
    if (multicast) {
      try {
        final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
        for (final address in interfaces.expand((interface) => interface.addresses)) {
          final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
          try {
            socket.setRawOption(
              RawSocketOption(
                RawSocketOption.levelIPv4,
                RawSocketOption.IPv4MulticastInterface,
                address.rawAddress,
              ),
            );
            sockets.add(socket);
          } on Exception {
            socket.close();
          }
        }
      } on Exception {
        // The networks cannot be listed: the preferred one has to do.
      }
    }
    if (sockets.isEmpty) {
      sockets.add(await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0));
    }
    return sockets;
  }

  /// Reads the answer to a search. Results in the identifier of the device and the address its
  /// description is fetched from, or `null` if the answer is not that of a scanner.
  static ({String endpoint, Uri metadata})? parseProbeMatch(String xml) {
    final XmlElement root;
    try {
      root = XmlDocument.parse(xml).rootElement;
    } on XmlException {
      return null;
    }
    for (final match in Soap.all(root, 'ProbeMatch')) {
      final types = Soap.text(match, 'Types') ?? '';
      if (!types.split(RegExp(r'\s+')).any((type) => type.endsWith(':ScanDeviceType'))) {
        continue;
      }
      final endpoint = Soap.text(match, 'Address');
      final addresses = (Soap.text(match, 'XAddrs') ?? '').split(RegExp(r'\s+'));
      // An IPv4 address is preferred: a link-local IPv6 address needs a zone to be usable.
      final address =
          addresses.where((a) => a.isNotEmpty && !a.contains('[')).firstOrNull ??
          addresses.where((a) => a.isNotEmpty).firstOrNull;
      if (endpoint != null && address != null) {
        return (endpoint: endpoint, metadata: Uri.parse(address));
      }
    }
    return null;
  }

  static Future<DiscoveredWsdScanner?> _describe(http.Client client, String endpoint, Uri metadata) async {
    final response = await client
        .post(
          metadata,
          headers: {'Content-Type': 'application/soap+xml; charset=utf-8'},
          body: Soap.envelope(to: endpoint, action: _transferGet),
        )
        .timeout(const Duration(seconds: 5));
    return parseMetadata(response.body, metadata);
  }

  /// Reads the description of a device fetched from [metadata]. Results in `null` if the device
  /// has no scan service.
  static DiscoveredWsdScanner? parseMetadata(String xml, Uri metadata) {
    final root = XmlDocument.parse(xml).rootElement;
    for (final hosted in Soap.all(root, 'Hosted')) {
      final types = Soap.text(hosted, 'Types') ?? '';
      if (!types.split(RegExp(r'\s+')).any((type) => type.endsWith(':ScannerServiceType'))) {
        continue;
      }
      final addresses = Soap.all(hosted, 'Address').map((e) => Uri.tryParse(e.innerText.trim())).nonNulls;
      final service = addresses.where((a) => a.scheme == 'http').firstOrNull;
      if (service == null) {
        continue;
      }
      return DiscoveredWsdScanner(
        name: Soap.text(root, 'FriendlyName') ?? Soap.text(root, 'ModelName') ?? metadata.host,
        // The service is reached at the address that has just answered.
        serviceUri: service.replace(host: metadata.host),
      );
    }
    return null;
  }
}
