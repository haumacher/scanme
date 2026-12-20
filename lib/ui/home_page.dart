import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../destination/destination.dart';
import '../destination/destination_kinds.dart';
import '../destination/destination_store.dart';
import '../output/jpeg_info.dart';
import '../profile/profile_store.dart';
import '../profile/scan_profile.dart';
import '../scan/page_processing.dart';
import '../scan/scanned_page.dart';
import '../scan/scanner.dart';
import '../scan/scanner_features.dart';
import '../storage/app_stores.dart';
import 'deliver_dialog.dart';
import 'destination_icon.dart';
import 'destinations_page.dart';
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

  StreamSubscription<ScannedPage>? _scan;
  String? _error;

  /// The talk with the document applications ScanMe is connected to.
  final _inbox = InboxController();
  StreamSubscription<String>? _links;

  /// The destinations scans can be sent to, `null` until they are read.
  DestinationStore? _destinations;

  /// What became of the pages shown, once they were handed in or sent.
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
    openDestinationStore().then(
      (store) {
        if (mounted) {
          setState(() => _destinations = store);
        } else {
          store.dispose();
        }
      },
      onError: (Object error) {
        debugPrint('The destinations cannot be read: $error');
      },
    );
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
    _destinations?.dispose();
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

  /// Sends the pages shown to a destination.
  Future<void> _sendTo(Destination destination) async {
    final store = _destinations;
    if (store == null) {
      return;
    }
    final sent = await deliverPages(
      context,
      store,
      destination,
      _pages,
      profile: widget.store.selected?.name ?? '',
    );
    if (sent != null && mounted) {
      setState(() => _handedIn = sent);
    }
  }

  /// Sends the pages of a scan that is done to the place its profile names, if that place is
  /// still there.
  ///
  /// A profile that names no place, or one that is gone, has the user asked where to.
  void _sendAtOnce(ScanProfile profile) {
    if (profile.destination == ScanProfile.toApplication && _inbox.active != null) {
      _send();
      return;
    }
    final destination = _destinations?.byId(profile.destination);
    if (destination != null && (destinationKind(destination.kind)?.supported ?? false)) {
      _sendTo(destination);
      return;
    }
    _askWhereTo();
  }

  /// The destinations that can be used on this device.
  List<Destination> get _usableDestinations => [
    for (final destination in _destinations?.destinations ?? const <Destination>[])
      if (destinationKind(destination.kind)?.supported ?? false) destination,
  ];

  /// Asks where the pages shown are to go, and sends them there. Closing the question leaves
  /// the pages to be looked at and turned; Send asks again.
  Future<void> _askWhereTo() async {
    final application = _inbox.active?.application;
    final destinations = _usableDestinations;
    if (application == null && destinations.isEmpty) {
      // Nothing to choose from: Send leads to setting a place up.
      return;
    }
    final chosen = await showModalBottomSheet<Object>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            // The pages are turned here, before they leave.
            StatefulBuilder(
              builder: (context, setSheetState) => _PageStrip(
                _pages,
                onTurn: (index, {required clockwise}) {
                  setState(() => _pages[index] = _pages[index].turned(clockwise: clockwise));
                  setSheetState(() {});
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text('Send the scan to', style: Theme.of(context).textTheme.titleMedium),
            ),
            if (application != null)
              ListTile(
                leading: const Icon(Icons.cloud_done_outlined),
                title: Text(application.isEmpty ? 'The application connected' : application),
                onTap: () => Navigator.pop(context, ScanProfile.toApplication),
              ),
            for (final destination in destinations)
              ListTile(
                leading: Icon(destinationIcon(destination.kind)),
                title: Text(destination.name),
                subtitle: Text(
                  describeDestination(destination),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.pop(context, destination),
              ),
          ],
        ),
      ),
    );
    if (!mounted) {
      return;
    }
    if (chosen is Destination) {
      await _sendTo(chosen);
    } else if (chosen == ScanProfile.toApplication) {
      await _send();
    }
  }

  void _openDestinations() {
    final store = _destinations;
    if (store != null) {
      openDestinations(context, store);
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
        if (error == null && _pages.isNotEmpty) {
          _sendAtOnce(profile);
        }
      }
    }

    final processing = profile.processing;
    // How fine a page is says the page itself in the best case, else the profile. A camera has
    // no such number.
    final asked = profile.hasOptions ? profile.options.resolution.toDouble() : null;
    final pages = profile.scanner.scan(profile.options).asyncMap((page) async {
      final dpi = asked == null ? null : JpegInfo.of(page)?.dpi ?? asked;
      return ScannedPage(await processPage(page, processing), dpi: dpi);
    });
    setState(() {
      _error = null;
      _handedIn = null;
      _pages.clear();
      _scan = pages.listen(
        (page) => setState(() => _pages.add(page)),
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
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ProfilesPage(store: widget.store, destinations: _destinations),
      ),
    );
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
                _SendButton(
                  profile: profile,
                  inbox: _inbox,
                  destinations: _destinations,
                  onApplication: _send,
                  onDestination: _sendTo,
                  onAsk: _askWhereTo,
                  onSetUp: _openDestinations,
                ),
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
                        onDestinations: _destinations == null ? null : _openDestinations,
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
                        ? _Welcome(
                            onSetUp: () => setUpScanner(context, widget.store, destinations: _destinations),
                          )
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
    required this.onDestinations,
  });

  final ProfileStore store;
  final ScanProfile profile;
  final bool enabled;
  final VoidCallback onSetUp;

  /// Opens the destinations, `null` as long as they are not read.
  final VoidCallback? onDestinations;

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
          MenuItemButton(
            leadingIcon: const Icon(Icons.outbox_outlined),
            onPressed: onDestinations,
            child: const Text('Set up destinations…'),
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

/// The button that sends the pages shown.
///
/// A profile that says where its scans go sends them there at once. Otherwise the button shows
/// the pages and asks where to; as long as there is no place to send to, it leads to setting
/// one up.
class _SendButton extends StatelessWidget {
  const _SendButton({
    required this.profile,
    required this.inbox,
    required this.destinations,
    required this.onApplication,
    required this.onDestination,
    required this.onAsk,
    required this.onSetUp,
  });

  final ScanProfile? profile;
  final InboxController inbox;
  final DestinationStore? destinations;
  final VoidCallback onApplication;
  final void Function(Destination destination) onDestination;

  /// Shows the pages and asks where they are to go.
  final VoidCallback onAsk;
  final VoidCallback onSetUp;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([inbox, destinations]),
    builder: (context, _) {
      final application = inbox.active?.application;
      final usable = [
        for (final destination in destinations?.destinations ?? const <Destination>[])
          if (destinationKind(destination.kind)?.supported ?? false) destination,
      ];

      // Where the profile sends its scans, if that place is still there.
      final wanted = profile?.destination;
      final fixed = usable.where((destination) => destination.id == wanted).firstOrNull;
      if (fixed != null) {
        return Tooltip(
          message: 'Send to ${fixed.name}',
          child: TextButton.icon(
            onPressed: () => onDestination(fixed),
            icon: Icon(destinationIcon(fixed.kind)),
            label: const Text('Send'),
          ),
        );
      }
      if (wanted == ScanProfile.toApplication && application != null) {
        return Tooltip(
          message: 'Send to ${application.isEmpty ? 'the application' : application}',
          child: TextButton.icon(
            onPressed: onApplication,
            icon: const Icon(Icons.send),
            label: const Text('Send'),
          ),
        );
      }

      if (application != null || usable.isNotEmpty) {
        return TextButton.icon(onPressed: onAsk, icon: const Icon(Icons.send), label: const Text('Send'));
      }

      // Nothing to send to yet: the button leads to setting a place up.
      return MenuAnchor(
        menuChildren: [
          MenuItemButton(
            leadingIcon: const Icon(Icons.cloud_off_outlined),
            onPressed: onApplication,
            child: const Text('Connect an application…'),
          ),
          const Divider(height: 8),
          MenuItemButton(
            leadingIcon: const Icon(Icons.outbox_outlined),
            onPressed: destinations == null ? null : onSetUp,
            child: const Text('Set up destinations…'),
          ),
        ],
        builder: (context, controller, _) => TextButton.icon(
          onPressed: () => controller.isOpen ? controller.close() : controller.open(),
          icon: const Icon(Icons.send),
          label: const Text('Send'),
        ),
      );
    },
  );
}

/// The pages of a scan side by side, small, each with the buttons that turn it.
class _PageStrip extends StatelessWidget {
  const _PageStrip(this.pages, {required this.onTurn});

  final List<ScannedPage> pages;

  /// Turns the page at an index by a quarter turn.
  final void Function(int index, {required bool clockwise}) onTurn;

  static const _height = 220.0;

  @override
  Widget build(BuildContext context) {
    Widget page(int index) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: _height,
          width: _height,
          child: Center(
            child: Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              elevation: 2,
              child: RotatedBox(
                quarterTurns: pages[index].quarterTurns,
                child: Image.memory(pages[index].jpeg, gaplessPlayback: true, cacheHeight: 600),
              ),
            ),
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton.filledTonal(
              onPressed: () => onTurn(index, clockwise: false),
              icon: const Icon(Icons.rotate_left),
              tooltip: 'Turn left',
            ),
            const SizedBox(width: 24),
            IconButton.filledTonal(
              onPressed: () => onTurn(index, clockwise: true),
              icon: const Icon(Icons.rotate_right),
              tooltip: 'Turn right',
            ),
          ],
        ),
      ],
    );

    if (pages.length == 1) {
      return Center(child: page(0));
    }
    return SizedBox(
      height: _height + 56,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: pages.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (_, index) => page(index),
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
