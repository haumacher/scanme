import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../escl/scanner_discovery.dart';
import '../scan/camera_scanner.dart';
import '../scan/mdns_hosts.dart';
import '../scan/sane_scanner.dart';
import '../scan/scanner.dart';
import '../wsd/wsd_discovery.dart';
import 'scanner_icon.dart';

/// Searches for scanners and lets the user choose one. Results in the [Scanner] chosen.
class ScannerSearchPage extends StatefulWidget {
  const ScannerSearchPage({super.key});

  @override
  State<ScannerSearchPage> createState() => _ScannerSearchPageState();
}

class _ScannerSearchPageState extends State<ScannerSearchPage> {
  final _address = TextEditingController();

  ScannerDiscovery? _discovery;
  StreamSubscription<List<DiscoveredScanner>>? _announced;
  List<Scanner> _escl = const [];
  MdnsHosts? _hosts;
  StreamSubscription<String>? _hostsFound;

  /// The WSD scanners by the address of their scan service: one is found in more than one way.
  final _wsd = <Uri, Scanner>{};
  List<Scanner> _local = const [];

  /// How many searches are still under way.
  int _searching = 0;
  bool _connecting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _stopDiscovery();
    _address.dispose();
    super.dispose();
  }

  void _stopDiscovery() {
    _announced?.cancel();
    _discovery?.stop();
    _hostsFound?.cancel();
    _hosts?.stop();
    _announced = null;
    _discovery = null;
    _hostsFound = null;
    _hosts = null;
  }

  void _search() {
    _stopDiscovery();
    setState(() {
      _escl = _local = const [];
      _wsd.clear();
      _error = null;
    });

    // Scanners announcing themselves are taken up as long as the page is open.
    final discovery = ScannerDiscovery();
    _discovery = discovery;
    _announced = discovery.scanners.listen((found) {
      setState(() => _escl = [for (final s in found) EsclScanner(s.name, s.baseUri)]);
    });
    discovery.start().catchError((Object error) => debugPrint('Scanner discovery failed: $error'));

    // A WSD scanner is asked for in two ways: with a question to the whole network, and, as that
    // one is not always answered, directly at every printer or scanner announcing itself.
    _run(() => _askForWsd(null));
    final hosts = MdnsHosts();
    _hosts = hosts;
    _hostsFound = hosts.hosts.listen((host) {
      _run(() => _askForWsd(InternetAddress(host)));
    });
    hosts.start().catchError((Object error) => debugPrint('Device discovery failed: $error'));
    _run(() async => _local = await SaneScanner.list());
  }

  Future<void> _askForWsd(InternetAddress? target) async {
    final found = await WsdDiscovery.find(
      target: target,
      timeout: Duration(seconds: target == null ? 5 : 2),
    );
    for (final scanner in found) {
      _wsd[scanner.serviceUri] = WsdScanner(scanner.name, scanner.serviceUri);
    }
  }

  /// Runs one of the searches and shows that it is under way.
  Future<void> _run(Future<void> Function() search) async {
    setState(() => _searching++);
    try {
      await search();
    } on Exception catch (error) {
      // Where a way of searching is not allowed, the address can still be typed in.
      debugPrint('Search failed: $error');
    }
    if (mounted) {
      setState(() => _searching--);
    }
  }

  Future<void> _connect() async {
    final address = _address.text.trim();
    if (address.isEmpty || _connecting) {
      return;
    }
    setState(() {
      _connecting = true;
      _error = null;
    });
    try {
      final scanner = await scannerAt(address);
      if (mounted) {
        Navigator.of(context).pop(scanner);
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _connecting = false;
          _error = error.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scanners = [
      if (CameraScanner.supported) const CameraScanner(),
      ..._local,
      ..._escl,
      ..._wsd.values,
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Choose a scanner'),
        actions: [
          IconButton(
            onPressed: _searching > 0 ? null : _search,
            icon: const Icon(Icons.refresh),
            tooltip: 'Search again',
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(4),
          child: _searching > 0 ? const LinearProgressIndicator() : const SizedBox(height: 4),
        ),
      ),
      body: ListView(
        padding:
            const EdgeInsets.symmetric(vertical: 8) +
            EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
        children: [
          for (final scanner in scanners)
            ListTile(
              leading: Icon(scannerIcon(scanner)),
              title: Text(scanner.name),
              subtitle: Text(scannerPlace(scanner)),
              onTap: () => Navigator.of(context).pop(scanner),
            ),
          if (scanners.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                _searching > 0 ? 'Searching for scanners…' : 'No scanner has answered.',
                style: theme.textTheme.bodyLarge,
                textAlign: TextAlign.center,
              ),
            ),
          const Divider(height: 32),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Not in the list?', style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(
                  'Type in the address of a network scanner. You find it on the display of the '
                  'device or in your router.',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _address,
                        decoration: InputDecoration(
                          labelText: 'Address',
                          hintText: '192.168.1.50',
                          border: const OutlineInputBorder(),
                          errorText: _error,
                          errorMaxLines: 3,
                        ),
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        onSubmitted: (_) => _connect(),
                      ),
                    ),
                    const SizedBox(width: 12),
                    FilledButton.tonal(
                      onPressed: _connecting ? null : _connect,
                      child: _connecting
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Connect'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
