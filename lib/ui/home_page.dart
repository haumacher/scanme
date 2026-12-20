import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../destination/destination.dart';
import '../destination/destination_kinds.dart';
import '../destination/destination_store.dart';
import '../output/jpeg_info.dart';
import '../profile/profile_store.dart';
import '../profile/scan_profile.dart';
import '../scan/camera_scanner.dart';
import '../scan/page_processing.dart';
import '../scan/scanned_page.dart';
import '../scan/scanner.dart';
import '../scan/scanner_features.dart';
import '../storage/app_stores.dart';
import 'camera_page.dart';
import 'crop_page.dart';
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

  /// What became of the last document, once it was handed in or sent.
  String? _handedIn;

  /// The number of pictures that have come in and are being made pages of.
  int _incoming = 0;

  /// What is going on while a scan runs, in a few words; `null` while none runs.
  String? get _status {
    if (!_scanning) {
      return null;
    }
    final photo = widget.store.selected?.scanner is CameraScanner;
    if (_incoming > 0) {
      return photo ? 'Finding the paper…' : 'Getting the page ready…';
    }
    return photo ? 'Waiting for the camera…' : 'Scanning…';
  }

  /// Whether the paper of a page is being cut out anew.
  bool _cutting = false;

  bool get _scanning => _scan != null;

  @override
  void initState() {
    super.initState();
    // The document application learns the scanners of the profiles and may ask for scans.
    CameraScanner.takePicture = _takePicture;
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
    CameraScanner.takePicture = null;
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
    if (scanner is CameraScanner) {
      return pages.asyncMap((page) async => (await preparePage(page, processing, photo: true)).jpeg);
    }
    return processing.isNothing ? pages : pages.asyncMap((page) => processPage(page, processing));
  }

  /// Opens the camera for one picture, `null` if the user leaves it without one.
  Future<Uint8List?> _takePicture() =>
      Navigator.of(context).push<Uint8List>(MaterialPageRoute(builder: (_) => const CameraPage()));

  /// Lets the user set the corners of the paper on a page anew.
  Future<void> _crop(int index) async {
    final page = _pages[index];
    final choice = await Navigator.of(context)
        .push<CropChoice>(MaterialPageRoute(builder: (_) => CropPage(page: page)));
    if (choice == null || !mounted) {
      return;
    }
    setState(() => _cutting = true);
    try {
      final cut = await page.cut(choice.quad);
      // The page may have moved or gone meanwhile.
      final at = _pages.indexWhere((each) => identical(each.raw, page.raw));
      if (mounted && at >= 0) {
        setState(() => _pages[at] = cut.turnedLike(_pages[at]));
      }
    } finally {
      if (mounted) {
        setState(() => _cutting = false);
      }
    }
  }

  /// Hands the pages shown in to the application connected, turned as the user turned them.
  /// Answers what became of them, `null` if they were not handed in.
  Future<String?> _send() async {
    final pages = [for (final page in _pages) await page.rendered()];
    if (!mounted) {
      return null;
    }
    return sendPages(context, _inbox, pages);
  }

  /// Sends the pages shown to a destination. Answers where they are now, `null` if they were
  /// not sent.
  Future<String?> _sendTo(Destination destination) async {
    final store = _destinations;
    if (store == null) {
      return null;
    }
    return deliverPages(context, store, destination, _pages, profile: widget.store.selected?.name ?? '');
  }

  /// The destinations that can be used on this device.
  List<Destination> get _usableDestinations => [
    for (final destination in _destinations?.destinations ?? const <Destination>[])
      if (destinationKind(destination.kind)?.supported ?? false) destination,
  ];

  /// Closes the document on the screen: its pages go to the place the profile names, or the
  /// user is asked where to at this moment. Once they have arrived, the screen is free for the
  /// next document; if they have not, the pages stay.
  Future<void> _done() async {
    final profile = widget.store.selected;
    if (profile == null || _pages.isEmpty || _scanning) {
      return;
    }
    final String? sent;
    final destination = _destinations?.byId(profile.destination);
    if (profile.destination == ScanProfile.toApplication && _inbox.active != null) {
      sent = await _send();
    } else if (destination != null && (destinationKind(destination.kind)?.supported ?? false)) {
      sent = await _sendTo(destination);
    } else {
      sent = await _askWhereTo();
    }
    if (sent != null && mounted) {
      setState(() {
        _handedIn = sent;
        _pages.clear();
      });
    }
  }

  /// Asks where the pages shown are to go, and sends them there. Answers where they are now,
  /// `null` if they were not sent.
  Future<String?> _askWhereTo() async {
    final application = _inbox.active?.application;
    final destinations = _usableDestinations;
    final chosen = await showModalBottomSheet<Object>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Where to?', style: Theme.of(context).textTheme.titleMedium),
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
            if (application == null && destinations.isEmpty)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text('There is no place to send a document to yet.'),
              ),
            const Divider(height: 8),
            if (application == null)
              ListTile(
                leading: const Icon(Icons.cloud_off_outlined),
                title: const Text('Connect an application…'),
                onTap: () => Navigator.pop(context, _connect),
              ),
            ListTile(
              leading: const Icon(Icons.outbox_outlined),
              title: const Text('Set up destinations…'),
              enabled: _destinations != null,
              onTap: () => Navigator.pop(context, _setUp),
            ),
          ],
        ),
      ),
    );
    if (!mounted) {
      return null;
    }
    if (chosen is Destination) {
      return _sendTo(chosen);
    }
    if (chosen == ScanProfile.toApplication) {
      return _send();
    }
    if (chosen == _connect) {
      await openConnections(context, _inbox);
    } else if (chosen == _setUp) {
      _openDestinations();
    }
    return null;
  }

  static const _connect = #connect;
  static const _setUp = #setUp;

  /// What Done does with the document of a profile.
  String _doneTooltip(ScanProfile profile) {
    final destination = _destinations?.byId(profile.destination);
    if (profile.destination == ScanProfile.toApplication && _inbox.active != null) {
      return 'Send the document to ${_inbox.active!.application}';
    }
    return destination == null
        ? 'Close the document and choose where it goes'
        : 'Send the document to ${destination.name}';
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
      }
    }

    final processing = profile.processing;
    final photo = profile.scanner is CameraScanner;
    // How fine a page is says the page itself in the best case, else the profile. A camera has
    // no such number.
    final asked = photo ? null : profile.options.resolution.toDouble();
    final pages = profile.scanner.scan(profile.options).asyncMap((picture) async {
      // The picture is there; what follows takes a moment the user should know about.
      if (mounted) {
        setState(() => _incoming++);
      }
      try {
        return await ScannedPage.of(
          picture,
          processing,
          photo: photo,
          dpi: asked == null ? null : JpegInfo.of(picture)?.dpi ?? asked,
        );
      } finally {
        if (mounted) {
          setState(() => _incoming--);
        }
      }
    });
    setState(() {
      _error = null;
      // The pages join those on the screen: a document is closed with Done, not with a scan.
      _handedIn = null;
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
                  if (_status != null && _pages.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 16, 0),
                      child: Row(
                        children: [
                          const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2.5),
                          ),
                          const SizedBox(width: 12),
                          Text(_status!),
                        ],
                      ),
                    ),
                  Expanded(
                    child: profile == null
                        ? _Welcome(
                            onSetUp: () => setUpScanner(context, widget.store, destinations: _destinations),
                          )
                        : _pages.isEmpty
                        ? _Empty(status: _status)
                        : _PageList(
                            _pages,
                            onTurn: (index, {required clockwise}) {
                              setState(() => _pages[index] = _pages[index].turned(clockwise: clockwise));
                            },
                            onRemove: _scanning ? null : (index) => setState(() => _pages.removeAt(index)),
                            onCrop: _cutting ? null : _crop,
                          ),
                  ),
                ],
              ),
            ),
          ),
          floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
          floatingActionButton: profile == null
              ? null
              : _scanning
              ? FloatingActionButton.extended(
                  onPressed: _cancel,
                  icon: const Icon(Icons.stop),
                  label: const Text('Cancel'),
                )
              : _pages.isEmpty
              ? FloatingActionButton.extended(
                  onPressed: _start,
                  icon: const Icon(Icons.document_scanner_outlined),
                  label: const Text('Scan'),
                )
              // A document is on the screen: one more page, or done with it.
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FloatingActionButton.extended(
                      heroTag: 'add',
                      onPressed: _start,
                      backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
                      foregroundColor: Theme.of(context).colorScheme.onSurface,
                      icon: const Icon(Icons.add),
                      label: const Text('Page'),
                      tooltip: 'Scan a further page of this document',
                    ),
                    const SizedBox(width: 12),
                    FloatingActionButton.extended(
                      heroTag: 'done',
                      onPressed: _done,
                      icon: const Icon(Icons.check),
                      label: const Text('Done'),
                      tooltip: _doneTooltip(profile),
                    ),
                  ],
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
  const _Empty({required this.status});

  /// What is going on, `null` if nothing is.
  final String? status;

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
            if (status == null)
              Icon(Icons.description_outlined, size: 72, color: color.withValues(alpha: 0.4))
            else
              const SizedBox.square(dimension: 48, child: CircularProgressIndicator()),
            const SizedBox(height: 16),
            Text(
              status ?? 'Put the paper in place and press Scan.',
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
  const _PageList(this.pages, {required this.onTurn, required this.onRemove, required this.onCrop});

  final List<ScannedPage> pages;

  /// Turns the page at an index by a quarter turn.
  final void Function(int index, {required bool clockwise}) onTurn;

  /// Takes the page at an index out of the document, `null` while that is not possible.
  final void Function(int index)? onRemove;

  /// Lets the user set the corners of the paper on the page at an index, `null` while that is
  /// not possible.
  final void Function(int index)? onCrop;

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
                onPressed: onCrop == null ? null : () => onCrop!(index),
                icon: const Icon(Icons.crop),
                tooltip: 'Crop: set the corners of the paper',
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
              IconButton(
                onPressed: onRemove == null ? null : () => onRemove!(index),
                icon: const Icon(Icons.delete_outline),
                tooltip: 'Remove this page',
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
