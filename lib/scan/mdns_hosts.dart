import 'dart:async';

import 'package:bonsoir/bonsoir.dart';

/// Finds the addresses of the printers and scanners that announce themselves in the local
/// network (mDNS / DNS-SD), whatever protocol they scan with.
///
/// A device found this way can be asked directly what it can do, which works where a question
/// to the whole network gets no answer.
class MdnsHosts {
  /// The services a device that prints or scans usually announces.
  static const serviceTypes = ['_scanner._tcp', '_ipp._tcp', '_printer._tcp', '_pdl-datastream._tcp'];

  final _discoveries = <BonsoirDiscovery>[];
  final _subscriptions = <StreamSubscription<BonsoirDiscoveryEvent>>[];
  final _seen = <String>{};
  final _hosts = StreamController<String>.broadcast();

  /// The IPv4 address of each device, delivered once when it is found.
  Stream<String> get hosts => _hosts.stream;

  /// Starts searching.
  Future<void> start() async {
    for (final type in serviceTypes) {
      final discovery = BonsoirDiscovery(type: type);
      _discoveries.add(discovery);
      await discovery.initialize();
      final events = discovery.eventStream;
      if (events != null) {
        _subscriptions.add(
          events.listen((event) {
            switch (event) {
              case BonsoirDiscoveryServiceFoundEvent():
                discovery.serviceResolver.resolveService(event.service);
              case BonsoirDiscoveryServiceResolvedEvent():
                _found(event.service);
              case BonsoirDiscoveryServiceUpdatedEvent():
                _found(event.service);
              default:
                break;
            }
          }),
        );
      }
      await discovery.start();
    }
  }

  void _found(BonsoirService service) {
    for (final address in service.hostAddresses) {
      if (!address.contains(':') && _seen.add(address) && !_hosts.isClosed) {
        _hosts.add(address);
      }
    }
  }

  /// Stops searching.
  Future<void> stop() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    for (final discovery in _discoveries) {
      await discovery.stop();
    }
    await _hosts.close();
  }
}
