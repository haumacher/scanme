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
import '../scan/page_order.dart';
import '../scan/scanned_page.dart';
import '../storage/app_stores.dart';
import 'camera_page.dart';
import 'crop_page.dart';
import 'deliver_dialog.dart';
import 'destination_icon.dart';
import 'destinations_page.dart';
import 'profiles_page.dart';
import 'reorder_sheet.dart';
import 'scanner_icon.dart';

/// Scans with the profile in use, shows the pages and sends them to a destination.
class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.store});

  final ProfileStore store;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _pages = <ScannedPage>[];

  /// The list of the pages, to bring a page into view.
  final _list = GlobalKey<_PageListState>();

  StreamSubscription<ScannedPage>? _scan;
  String? _error;

  /// The links other programs open ScanMe with, such as a QR code read by the camera app.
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
    CameraScanner.takePicture = _takePicture;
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
    _links = listenForLinks(_openLink);
  }

  @override
  void dispose() {
    CameraScanner.takePicture = null;
    _scan?.cancel();
    _links?.cancel();
    _destinations?.dispose();
    super.dispose();
  }

  /// Sets a destination up from a link another program opened ScanMe with, or brings the one up
  /// to date that the link is for.
  Future<void> _openLink(String link) async {
    final store = _destinations ?? await openDestinationStore();
    if (mounted) {
      await setUpDestinationFromLink(context, store, link);
    }
  }

  /// Opens the camera for one picture, `null` if the user leaves it without one.
  Future<Uint8List?> _takePicture() =>
      Navigator.of(context).push<Uint8List>(MaterialPageRoute(builder: (_) => const CameraPage()));

  /// The index of a page in the document, -1 if it is not there. A page is known by the picture
  /// as delivered, which stays the same when the page is turned, cut out anew or moved.
  int _indexOf(ScannedPage page) => _pages.indexWhere((each) => identical(each.raw, page.raw));

  /// Moves the list so that a page starts at the top of what is visible, once the list is laid
  /// out with it.
  void _show(ScannedPage page) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final at = _indexOf(page);
      if (mounted && at >= 0) {
        _list.currentState?.show(at);
      }
    });
  }

  /// Lets the user move pages to other places, beginning at the page at an index, and shows that
  /// page afterwards where it stands then.
  Future<void> _reorder(int index) async {
    final page = _pages[index];
    await showReorderSheet(
      context,
      pages: _pages,
      marked: page,
      onMove: (from, to) => setState(() => movePage(_pages, from, to)),
    );
    if (mounted) {
      _show(page);
    }
  }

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
      final at = _indexOf(cut);
      if (mounted && at >= 0) {
        setState(() => _pages[at] = cut.turnedLike(_pages[at]));
      }
    } finally {
      if (mounted) {
        setState(() => _cutting = false);
      }
    }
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
    if (destination != null && (destinationKind(destination.kind)?.supported ?? false)) {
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
            if (destinations.isEmpty)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text('There is no place to send a document to yet.'),
              ),
            const Divider(height: 8),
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
    if (chosen == _setUp) {
      _openDestinations();
    }
    return null;
  }

  static const _setUp = #setUp;

  /// What Done does with the document of a profile.
  String _doneTooltip(ScanProfile profile) {
    final destination = _destinations?.byId(profile.destination);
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

  /// Scans with the profile in use. The pages join those on the screen at the end; with
  /// [inPlaceOf], the first one takes the place of that page instead and each further one stands
  /// right behind the one before. That page stays until the first one is there.
  void _start([ScannedPage? inPlaceOf]) {
    final profile = widget.store.selected;
    if (profile == null || _scanning) {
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
      // The first page of the run, once it is there, and the number of pages that came in.
      ScannedPage? first;
      var count = 0;
      _scan = pages.listen(
        (page) {
          setState(() {
            // Where the page to replace stands, or the first one of the run that has replaced
            // it: both may have been turned or cut out anew meanwhile.
            final place = inPlaceOf == null ? -1 : _indexOf(first ?? inPlaceOf);
            putScanned(_pages, page, place: place < 0 ? null : place, count: count++);
            first ??= page;
          });
          _show(page);
        },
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
              MenuAnchor(
                menuChildren: [
                  MenuItemButton(
                    leadingIcon: const Icon(Icons.document_scanner_outlined),
                    onPressed: _openProfiles,
                    child: const Text('Scanners'),
                  ),
                  MenuItemButton(
                    leadingIcon: const Icon(Icons.outbox_outlined),
                    // Not before the destinations are read.
                    onPressed: _destinations == null ? null : _openDestinations,
                    child: const Text('Destinations'),
                  ),
                ],
                builder: (context, controller, _) => IconButton(
                  onPressed: () => controller.isOpen ? controller.close() : controller.open(),
                  icon: const Icon(Icons.tune),
                  tooltip: 'Settings',
                ),
              ),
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
                      child: _ProfileMenu(store: widget.store, profile: profile, enabled: !_scanning),
                    ),
                  if (_error != null) _ErrorCard(_error!, onClose: () => setState(() => _error = null)),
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
                            key: _list,
                            onTurn: (index, {required clockwise}) {
                              setState(() => _pages[index] = _pages[index].turned(clockwise: clockwise));
                            },
                            onRemove: _scanning ? null : (index) => setState(() => _pages.removeAt(index)),
                            onCrop: _cutting ? null : _crop,
                            onScanAgain: _scanning ? null : (index) => _start(_pages[index]),
                            onReorder: _scanning ? null : _reorder,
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
  const _ProfileMenu({required this.store, required this.profile, required this.enabled});

  final ProfileStore store;
  final ScanProfile profile;
  final bool enabled;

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
    return _CenteredInWindow(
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
    return _CenteredInWindow(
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

/// Places its child in the middle of the window, not in the middle of its own area, so that the
/// child does not sit the lower the more stands above the area.
///
/// The area is taken to reach down to the lower rim of the window, as the body of a page does:
/// what the window is higher than the area is what stands above it. Where the child cannot stand
/// in the middle of the window without reaching out of the area at the top, it is centered in the
/// area.
class _CenteredInWindow extends StatelessWidget {
  const _CenteredInWindow({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => CustomSingleChildLayout(
    delegate: _CenteredInWindowLayout(MediaQuery.sizeOf(context).height),
    // What is higher than the area can be scrolled, so that all of it can be reached.
    child: SingleChildScrollView(child: child),
  );
}

class _CenteredInWindowLayout extends SingleChildLayoutDelegate {
  _CenteredInWindowLayout(this.windowHeight);

  final double windowHeight;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final above = windowHeight - size.height;
    final top = (windowHeight - childSize.height) / 2 - above;
    return Offset((size.width - childSize.width) / 2, top >= 0 ? top : (size.height - childSize.height) / 2);
  }

  @override
  bool shouldRelayout(_CenteredInWindowLayout oldDelegate) => windowHeight != oldDelegate.windowHeight;
}

/// The pages of the document, one below the other, each with its number and its buttons.
///
/// How high a page is follows from its width and from what the head of its picture says, not
/// from the picture as unpacked: the list knows where every page stands, also one it has not
/// built yet, and nothing shifts when a picture shows up.
class _PageList extends StatefulWidget {
  const _PageList(
    this.pages, {
    super.key,
    required this.onTurn,
    required this.onRemove,
    required this.onCrop,
    required this.onScanAgain,
    required this.onReorder,
  });

  final List<ScannedPage> pages;

  /// Turns the page at an index by a quarter turn.
  final void Function(int index, {required bool clockwise}) onTurn;

  /// Takes the page at an index out of the document, `null` while that is not possible.
  final void Function(int index)? onRemove;

  /// Lets the user set the corners of the paper on the page at an index, `null` while that is
  /// not possible.
  final void Function(int index)? onCrop;

  /// Scans the page at an index again, `null` while that is not possible.
  final void Function(int index)? onScanAgain;

  /// Lets the user move pages to other places, beginning at the page at an index, `null` while
  /// that is not possible.
  final void Function(int index)? onReorder;

  @override
  State<_PageList> createState() => _PageListState();
}

class _PageListState extends State<_PageList> {
  /// The room around the pages. That below is for the button, so that it does not hide the end
  /// of the last page.
  static const _padding = EdgeInsets.fromLTRB(16, 4, 16, 88);

  /// The height of the row with the number and the buttons of a page.
  static const _buttons = 48.0;

  /// The room below a page.
  static const _gap = 8.0;

  final _scroll = ScrollController();

  /// The width of a page in the list, as it was laid out last.
  double _width = 0;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// The height the page at [index] takes in a list with pages of [width], with its buttons
  /// and the room below it.
  double _extent(int index, double width) => _buttons + width / widget.pages[index].aspect + _gap;

  /// Moves the list so that the page at [index] starts at the top of what is visible, or as far
  /// as the list reaches. To be called when the list is laid out with that page.
  void show(int index) {
    if (!_scroll.hasClients) {
      return;
    }
    var offset = 0.0;
    for (var n = 0; n < index; n++) {
      offset += _extent(n, _width);
    }
    final position = _scroll.position;
    _scroll.animateTo(
      offset.clamp(position.minScrollExtent, position.maxScrollExtent),
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pages = widget.pages;
    return LayoutBuilder(
      builder: (context, constraints) {
        _width = constraints.maxWidth - _padding.horizontal;
        return ListView.builder(
          controller: _scroll,
          padding: _padding,
          itemCount: pages.length,
          itemExtentBuilder: (index, dimensions) =>
              index < pages.length ? _extent(index, dimensions.crossAxisExtent) : null,
          itemBuilder: (_, index) => Padding(
            padding: const EdgeInsets.only(bottom: _gap),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: _buttons,
                  child: Row(
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(left: 4),
                          child: Text(
                            'Page ${index + 1}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: widget.onCrop == null ? null : () => widget.onCrop!(index),
                        icon: const Icon(Icons.crop),
                        tooltip: 'Crop: set the corners of the paper',
                      ),
                      IconButton(
                        onPressed: () => widget.onTurn(index, clockwise: false),
                        icon: const Icon(Icons.rotate_left),
                        tooltip: 'Turn left',
                      ),
                      IconButton(
                        onPressed: () => widget.onTurn(index, clockwise: true),
                        icon: const Icon(Icons.rotate_right),
                        tooltip: 'Turn right',
                      ),
                      IconButton(
                        onPressed: widget.onRemove == null ? null : () => widget.onRemove!(index),
                        icon: const Icon(Icons.delete_outline),
                        tooltip: 'Remove this page',
                      ),
                      MenuAnchor(
                        menuChildren: [
                          MenuItemButton(
                            leadingIcon: const Icon(Icons.document_scanner_outlined),
                            onPressed: widget.onScanAgain == null ? null : () => widget.onScanAgain!(index),
                            child: const Text('Scan again'),
                          ),
                          MenuItemButton(
                            leadingIcon: const Icon(Icons.swap_vert),
                            onPressed: widget.onReorder == null ? null : () => widget.onReorder!(index),
                            child: const Text('Reorder…'),
                          ),
                        ],
                        builder: (context, controller, _) => IconButton(
                          onPressed: () => controller.isOpen ? controller.close() : controller.open(),
                          icon: const Icon(Icons.more_vert),
                          tooltip: 'More',
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Card(
                    margin: EdgeInsets.zero,
                    clipBehavior: Clip.antiAlias,
                    elevation: 2,
                    child: RotatedBox(
                      quarterTurns: pages[index].quarterTurns,
                      child: Image.memory(pages[index].jpeg, fit: BoxFit.contain, gaplessPlayback: true),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
