import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'escl/scanner_discovery.dart';
import 'scan/camera_scanner.dart';
import 'scan/sane_scanner.dart';
import 'scan/scanner.dart';
import 'ui/inbox_controller.dart';
import 'ui/inbox_widgets.dart';
import 'wsd/wsd_discovery.dart';

void main() {
  runApp(const ScanMeApp());
}

class ScanMeApp extends StatelessWidget {
  const ScanMeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ScanMe',
      theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal)),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal, brightness: Brightness.dark),
      ),
      home: const ScanPage(),
    );
  }
}

/// Chooses a scanner, scans, shows the pages and hands them in to a document application.
class ScanPage extends StatefulWidget {
  const ScanPage({super.key});

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  final _discovery = ScannerDiscovery();
  final _address = TextEditingController();
  final _pages = <Uint8List>[];

  StreamSubscription<List<DiscoveredScanner>>? _found;
  List<Scanner> _network = const [];
  List<Scanner> _wsd = const [];
  List<Scanner> _local = const [];

  // On a phone the camera is at hand before any scanner is found.
  Scanner? _selected = CameraScanner.supported ? const CameraScanner() : null;
  StreamSubscription<Uint8List>? _scan;
  ScanSource _source = ScanSource.platen;
  String? _error;

  bool _connecting = false;

  /// The talk with the document applications ScanMe is connected to.
  final _inbox = InboxController();
  StreamSubscription<String>? _links;

  /// What the application made of the pages shown, once they were handed in.
  String? _handedIn;

  bool get _scanning => _scan != null;

  /// The scanners this device reaches at the moment.
  List<Scanner> get _scanners => [
    if (CameraScanner.supported) const CameraScanner(),
    ..._local,
    ..._network,
    ..._wsd,
  ];

  @override
  void initState() {
    super.initState();
    _found = _discovery.scanners.listen((scanners) {
      setState(() => _network = [for (final s in scanners) EsclScanner(s.name, s.baseUri)]);
      _inbox.setScanners(_scanners);
    });
    SaneScanner.list().then((scanners) {
      if (mounted) {
        setState(() => _local = scanners);
        _inbox.setScanners(_scanners);
      }
    });
    WsdDiscovery.find()
        .then((scanners) {
          if (mounted) {
            setState(() => _wsd = [for (final s in scanners) WsdScanner(s.name, s.serviceUri)]);
            _inbox.setScanners(_scanners);
          }
        })
        .catchError((Object error) {
          // Where multicast is not allowed, the address can still be typed in.
          debugPrint('WSD discovery failed: $error');
        });
    _discovery.start().catchError((Object error) {
      // Without discovery the address can still be typed in.
      debugPrint('Scanner discovery failed: $error');
    });

    // The document application learns the scanners of this device and may ask for scans.
    _inbox.isBusy = () => _scanning || _connecting;
    _inbox.setScanners(_scanners);
    _inbox.init();
    _links = listenForConnectLinks((link) {
      if (mounted) {
        openConnections(context, _inbox, link: link);
      }
    });
  }

  Future<void> _send() async {
    final handedIn = await sendPages(context, _inbox, _pages);
    if (handedIn != null && mounted) {
      setState(() => _handedIn = handedIn);
    }
  }

  @override
  void dispose() {
    _scan?.cancel();
    _found?.cancel();
    _links?.cancel();
    _inbox.dispose();
    _discovery.stop();
    _address.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    if (_scanning || _connecting) {
      return;
    }
    if (_inbox.job != null) {
      setState(() => _error = 'A scan for a document application is running. Wait until it is done.');
      return;
    }
    // An address typed in wins over a scanner chosen from the list.
    final address = _address.text.trim();
    var scanner = _selected;
    if (address.isNotEmpty) {
      setState(() {
        _connecting = true;
        _error = null;
      });
      try {
        scanner = await scannerAt(address);
      } on Exception catch (error) {
        scanner = null;
        _error = error.toString();
      }
      if (!mounted) {
        return;
      }
      setState(() => _connecting = false);
    }
    if (scanner == null) {
      return;
    }
    setState(() {
      _handedIn = null;
      _error = null;
      _pages.clear();
    });

    void done([Object? error]) {
      if (mounted) {
        setState(() {
          _scan = null;
          _error = error?.toString();
        });
      }
    }

    setState(() {
      _scan = scanner!
          .scan(_source)
          .listen(
            (page) => setState(() => _pages.add(page)),
            onError: (Object error) => done(error),
            onDone: done,
            cancelOnError: true,
          );
    });
  }

  Future<void> _cancel() async {
    final scan = _scan;
    setState(() => _scan = null);
    await scan?.cancel();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scanners = _scanners;
    final address = _address.text.trim();
    final usesCamera = address.isEmpty && _selected is CameraScanner;
    return Scaffold(
      appBar: AppBar(
        title: const Text('ScanMe'),
        actions: [
          if (_pages.isNotEmpty && !_scanning)
            TextButton.icon(onPressed: _send, icon: const Icon(Icons.send), label: const Text('Send')),
          InboxButton(inbox: _inbox),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (scanners.isNotEmpty)
              Wrap(
                spacing: 8,
                children: [
                  for (final scanner in scanners)
                    ChoiceChip(
                      avatar: Icon(scanner is CameraScanner ? Icons.photo_camera : Icons.scanner),
                      label: Text('${scanner.name} · ${scanner.kind}'),
                      selected: identical(scanner, _selected) && address.isEmpty,
                      onSelected: (_) => setState(() {
                        _selected = scanner;
                        _address.clear();
                      }),
                    ),
                ],
              )
            else
              Text('Searching for scanners…', style: theme.textTheme.bodySmall),
            const SizedBox(height: 12),
            TextField(
              controller: _address,
              decoration: const InputDecoration(
                labelText: 'Address of a network scanner',
                hintText: '192.168.1.50',
                border: OutlineInputBorder(),
              ),
              keyboardType: TextInputType.url,
              autocorrect: false,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _start(),
            ),
            const SizedBox(height: 12),
            if (!usesCamera)
              SegmentedButton<ScanSource>(
                segments: const [
                  ButtonSegment(value: ScanSource.platen, label: Text('Glass')),
                  ButtonSegment(value: ScanSource.feeder, label: Text('Feeder')),
                ],
                selected: {_source},
                onSelectionChanged: _scanning ? null : (value) => setState(() => _source = value.single),
              ),
            const SizedBox(height: 12),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              ),
            JobBanner(inbox: _inbox),
            if (_handedIn != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(_handedIn!, style: TextStyle(color: theme.colorScheme.primary)),
              ),
            Expanded(
              child: _pages.isEmpty
                  ? Center(
                      child: _scanning || _connecting
                          ? const CircularProgressIndicator()
                          : const Text('No pages yet'),
                    )
                  : ListView.separated(
                      itemCount: _pages.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (_, index) => Image.memory(_pages[index]),
                    ),
            ),
          ],
        ),
      ),
      floatingActionButton: _scanning
          ? FloatingActionButton.extended(
              onPressed: _cancel,
              icon: const Icon(Icons.stop),
              label: const Text('Cancel'),
            )
          : FloatingActionButton.extended(
              onPressed: _start,
              icon: const Icon(Icons.document_scanner),
              label: const Text('Scan'),
            ),
    );
  }
}
