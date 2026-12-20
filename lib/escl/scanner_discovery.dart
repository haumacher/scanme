import 'dart:async';

import 'package:bonsoir/bonsoir.dart';

/// A scanner that has announced itself in the local network.
class DiscoveredScanner {
  DiscoveredScanner({required this.name, required this.baseUri});

  /// The name the scanner announces itself with.
  final String name;

  /// The root of its eSCL service.
  final Uri baseUri;
}

/// Finds the eSCL scanners that announce themselves in the local network (mDNS / DNS-SD).
class ScannerDiscovery {
  /// The service type of an eSCL scanner reachable over plain HTTP.
  static const serviceType = '_uscan._tcp';

  final _scanners = <String, DiscoveredScanner>{};
  final _changes = StreamController<List<DiscoveredScanner>>.broadcast();

  BonsoirDiscovery? _discovery;
  StreamSubscription<BonsoirDiscoveryEvent>? _subscription;

  /// The scanners found, delivered anew whenever one appears or disappears.
  Stream<List<DiscoveredScanner>> get scanners => _changes.stream;

  /// Starts searching.
  Future<void> start() async {
    final discovery = BonsoirDiscovery(type: serviceType);
    _discovery = discovery;
    await discovery.initialize();
    _subscription = discovery.eventStream?.listen((event) {
      switch (event) {
        case BonsoirDiscoveryServiceFoundEvent():
          discovery.serviceResolver.resolveService(event.service);
        case BonsoirDiscoveryServiceResolvedEvent():
          _found(event.service);
        case BonsoirDiscoveryServiceUpdatedEvent():
          _found(event.service);
        case BonsoirDiscoveryServiceLostEvent():
          if (_scanners.remove(event.service.name) != null) {
            _publish();
          }
        default:
          break;
      }
    });
    await discovery.start();
  }

  void _found(BonsoirService service) {
    final uri = baseUriOf(service);
    if (uri == null) {
      return;
    }
    final attributes = service.attributes;
    _scanners[service.name] = DiscoveredScanner(
      name: attributes['ty'] ?? service.name,
      baseUri: uri,
    );
    _publish();
  }

  /// The eSCL root an announced service points to, or `null` as long as its address is unknown.
  static Uri? baseUriOf(BonsoirService service) {
    // An IPv4 address is preferred: a link-local IPv6 address needs a zone to be usable.
    final addresses = service.hostAddresses;
    final host = addresses.where((a) => !a.contains(':')).firstOrNull ??
        service.hostname ??
        addresses.firstOrNull;
    if (host == null || host.isEmpty) {
      return null;
    }
    // "rs" is the root path of the service; devices write it with or without slashes.
    final root = (service.attributes['rs'] ?? 'eSCL').replaceAll(RegExp(r'^/+|/+$'), '');
    return Uri(scheme: 'http', host: host, port: service.port, path: '/$root');
  }

  void _publish() => _changes.add(_scanners.values.toList());

  /// Stops searching.
  Future<void> stop() async {
    await _subscription?.cancel();
    await _discovery?.stop();
    await _changes.close();
  }
}
