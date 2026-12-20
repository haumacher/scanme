import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../profile/profile_store.dart';
import '../profile/scan_profile.dart';
import '../scan/page_processing.dart';
import '../scan/scanned_page.dart';
import '../scan/scanner.dart';
import '../scan/scanner_features.dart';
import 'inbox_controller.dart';
import 'inbox_widgets.dart';
import 'profiles_page.dart';
import 'scanner_icon.dart';

/// Scans with the profile in use, shows the pages and hands them in to a document application.
class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.store});

  final ProfileStore store;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _pages = <ScannedPage>[];

  StreamSubscription<Uint8List>? _scan;
  String? _error;

  /// The talk with the document applications ScanMe is connected to.
  final _inbox = InboxController();
  StreamSubscription<String>? _links;

  /// What the application made of the pages shown, once they were handed in.
  String? _handedIn;

  bool get _scanning => _scan != null;

  @override
  void initState() {
    super.initState();
    // The document application learns the scanners of the profiles and may ask for scans.
    _inbox.isBusy = () => _scanning;
    _inbox.scanWith = _scanForApplication;
    widget.store.addListener(_tellScanners);
    _tellScanners();
    _inbox.init();
    _links = listenForConnectLinks((link) {
      if (mounted) {
        openConnections(context, _inbox, link: link);
      }
    });
  }

  @override
  void dispose() {
    widget.store.removeListener(_tellScanners);
    _scan?.cancel();
    _links?.cancel();
    _inbox.dispose();
    super.dispose();
  }

  void _tellScanners() => _inbox.setScanners([for (final profile in widget.store.profiles) profile.scanner]);

  /// The profile to scan with for an application that names a scanner: the one in use if it is
  /// of that scanner, else the first that is.
  ScanProfile? _profileOf(Scanner scanner) {
    final id = scannerIdOf(scanner);
    final selected = widget.store.selected;
    if (selected != null && scannerIdOf(selected.scanner) == id) {
      return selected;
    }
    return widget.store.profiles.where((profile) => scannerIdOf(profile.scanner) == id).firstOrNull;
  }

  /// Scans as an application asks for. The application says where the paper is taken from, how
  /// fine and in which colors; the paper size and what is done to a page after the scan come
  /// from the profile of the scanner.
  Stream<Uint8List> _scanForApplication(Scanner scanner, ScanOptions options) {
    final profile = _profileOf(scanner);
    if (profile == null) {
      return scanner.scan(options);
    }
    final pages = scanner.scan(
      ScanOptions(
        source: options.source,
        resolution: options.resolution,
        color: options.color,
        duplex: options.duplex,
        paper: profile.options.paper,
      ),
    );
    final processing = profile.processing;
    return processing.isNothing ? pages : pages.asyncMap((page) => processPage(page, processing));
  }

  /// Hands the pages shown in to the application connected, turned as the user turned them.
  Future<void> _send() async {
    final pages = [for (final page in _pages) await page.rendered()];
    if (!mounted) {
      return;
    }
    final handedIn = await sendPages(context, _inbox, pages);
    if (handedIn != null && mounted) {
      setState(() => _handedIn = handedIn);
    }
  }

  void _start() {
    final profile = widget.store.selected;
    if (profile == null || _scanning) {
      return;
    }
    if (_inbox.job != null) {
      setState(() => _error = 'A scan for a document application is running. Wait until it is done.');
      return;
    }

    void done([Object? error, StackTrace? stack]) {
      if (error != null) {
        debugPrint('Scan failed: $error\n$stack');
      }
      if (mounted) {
        setState(() {
          _scan = null;
          _error = error?.toString();
        });
      }
    }

    var pages = profile.scanner.scan(profile.options);
    final processing = profile.processing;
    if (!processing.isNothing) {
      pages = pages.asyncMap((page) => processPage(page, processing));
    }
    setState(() {
      _error = null;
      _handedIn = null;
      _pages.clear();
      _scan = pages.listen(
        (page) => setState(() => _pages.add(ScannedPage(page))),
        onError: (Object error, StackTrace stack) => done(error, stack),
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

  void _openProfiles() {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ProfilesPage(store: widget.store)));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final profile = widget.store.selected;
        return Scaffold(
          appBar: AppBar(
            titleSpacing: 16,
            title: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.asset('assets/icon/icon.png', width: 32, height: 32),
                ),
                const SizedBox(width: 12),
                const Text('ScanMe'),
              ],
            ),
            actions: [
              if (_pages.isNotEmpty && !_scanning)
                TextButton.icon(onPressed: _send, icon: const Icon(Icons.send), label: const Text('Send')),
              InboxButton(inbox: _inbox),
              IconButton(onPressed: _openProfiles, icon: const Icon(Icons.tune), tooltip: 'Set up scanners'),
              const SizedBox(width: 4),
            ],
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(4),
              child: _scanning ? const LinearProgressIndicator() : const SizedBox(height: 4),
            ),
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (profile != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: _ProfileMenu(
                        store: widget.store,
                        profile: profile,
                        enabled: !_scanning,
                        onSetUp: _openProfiles,
                      ),
                    ),
                  if (_error != null) _ErrorCard(_error!, onClose: () => setState(() => _error = null)),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: JobBanner(inbox: _inbox),
                  ),
                  if (_handedIn != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 16, 0),
                      child: Text(_handedIn!, style: TextStyle(color: Theme.of(context).colorScheme.primary)),
                    ),
                  Expanded(
                    child: profile == null
                        ? _Welcome(onSetUp: () => setUpScanner(context, widget.store))
                        : _pages.isEmpty
                        ? _Empty(scanning: _scanning)
                        : _PageList(
                            _pages,
                            onTurn: (index, {required clockwise}) {
                              setState(() => _pages[index] = _pages[index].turned(clockwise: clockwise));
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
          floatingActionButton: profile == null
              ? null
              : _scanning
              ? FloatingActionButton.extended(
                  onPressed: _cancel,
                  icon: const Icon(Icons.stop),
                  label: const Text('Cancel'),
                )
              : FloatingActionButton.extended(
                  onPressed: _start,
                  icon: const Icon(Icons.document_scanner_outlined),
                  label: const Text('Scan'),
                ),
        );
      },
    );
  }
}

/// Shows the profile in use and opens the menu to choose another one.
class _ProfileMenu extends StatelessWidget {
  const _ProfileMenu({
    required this.store,
    required this.profile,
    required this.enabled,
    required this.onSetUp,
  });

  final ProfileStore store;
  final ScanProfile profile;
  final bool enabled;
  final VoidCallback onSetUp;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) => MenuAnchor(
        style: MenuStyle(minimumSize: WidgetStatePropertyAll(Size(constraints.maxWidth, 0))),
        menuChildren: [
          for (final each in store.profiles)
            MenuItemButton(
              leadingIcon: Icon(scannerIcon(each.scanner)),
              trailingIcon: each.id == profile.id ? const Icon(Icons.check) : null,
              onPressed: () => store.select(each),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(each.name),
                    Text(
                      each.summary,
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ),
          const Divider(height: 8),
          MenuItemButton(
            leadingIcon: const Icon(Icons.tune),
            onPressed: onSetUp,
            child: const Text('Set up scanners…'),
          ),
        ],
        builder: (context, controller, _) => Material(
          color: theme.colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            enabled: enabled,
            leading: Icon(scannerIcon(profile.scanner), color: theme.colorScheme.onSecondaryContainer),
            title: Text(profile.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(profile.summary, maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: const Icon(Icons.arrow_drop_down),
            onTap: () => controller.isOpen ? controller.close() : controller.open(),
          ),
        ),
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard(this.message, {required this.onClose});

  final String message;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Material(
        color: colors.errorContainer,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.only(left: 16, top: 4, bottom: 4),
          child: Row(
            children: [
              Icon(Icons.error_outline, color: colors.onErrorContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Text(message, style: TextStyle(color: colors.onErrorContainer)),
              ),
              IconButton(
                onPressed: onClose,
                icon: const Icon(Icons.close),
                color: colors.onErrorContainer,
                tooltip: 'Close',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What the page shows before the first scanner is set up.
class _Welcome extends StatelessWidget {
  const _Welcome({required this.onSetUp});

  final VoidCallback onSetUp;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Image.asset('assets/icon/icon.png', width: 96, height: 96),
            ),
            const SizedBox(height: 24),
            Text('Welcome to ScanMe', style: theme.textTheme.headlineSmall),
            const SizedBox(height: 8),
            Text(
              'Set up a scanner to begin. ScanMe searches your network and this device for you.',
              style: theme.textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: onSetUp,
              icon: const Icon(Icons.search),
              label: const Text('Find scanners'),
            ),
          ],
        ),
      ),
    );
  }
}

/// What the page shows as long as there is no page.
class _Empty extends StatelessWidget {
  const _Empty({required this.scanning});

  final bool scanning;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.description_outlined, size: 72, color: color.withValues(alpha: 0.4)),
            const SizedBox(height: 16),
            Text(
              scanning ? 'Scanning…' : 'Put the paper in place and press Scan.',
              style: theme.textTheme.bodyLarge?.copyWith(color: color),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _PageList extends StatelessWidget {
  const _PageList(this.pages, {required this.onTurn});

  final List<ScannedPage> pages;

  /// Turns the page at an index by a quarter turn.
  final void Function(int index, {required bool clockwise}) onTurn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView.separated(
      // Room for the button, so that it does not hide the end of the last page.
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      itemCount: pages.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, index) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Text(
                    'Page ${index + 1}',
                    style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
              ),
              IconButton(
                onPressed: () => onTurn(index, clockwise: false),
                icon: const Icon(Icons.rotate_left),
                tooltip: 'Turn left',
              ),
              IconButton(
                onPressed: () => onTurn(index, clockwise: true),
                icon: const Icon(Icons.rotate_right),
                tooltip: 'Turn right',
              ),
            ],
          ),
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            elevation: 2,
            child: RotatedBox(
              quarterTurns: pages[index].quarterTurns,
              child: Image.memory(pages[index].jpeg, gaplessPlayback: true),
            ),
          ),
        ],
      ),
    );
  }
}
