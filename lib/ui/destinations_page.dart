import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';

import '../destination/destination.dart';
import '../destination/destination_kinds.dart';
import '../destination/destination_store.dart';
import 'destination_edit_page.dart';
import 'destination_icon.dart';
import 'qr_scan_page.dart';

/// Opens the page that shows the destinations.
Future<void> openDestinations(BuildContext context, DestinationStore store) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DestinationsPage(store: store)));

/// The kind of destination that [text] is a connect link of, `null` if it is none.
DestinationKind? kindOfLink(String text) {
  for (final kind in destinationKinds) {
    if (kind.supported && kind.isLink(text)) {
      return kind;
    }
  }
  return null;
}

/// Tells about the connect links other programs open ScanMe with: a QR code read with the camera
/// app, or a link in a page. `null` where the system hands no links over.
StreamSubscription<String>? listenForLinks(void Function(String link) onLink) {
  try {
    return AppLinks().stringLinkStream.listen((link) {
      if (kindOfLink(link) != null) {
        onLink(link);
      }
    }, onError: (Object error) => debugPrint('Listening for links failed: $error'));
  } on Exception catch (error) {
    // Without links the code can still be scanned in ScanMe, or the settings typed in.
    debugPrint('Listening for links failed: $error');
    return null;
  }
}

/// Sets a destination up from a connect link: the settings are filled in, the user looks at
/// them and saves. A link for a destination that is there already fills its settings in
/// instead, so that it is brought up to date and no second one is added.
///
/// Answers the destination kept, `null` if none was.
Future<Destination?> setUpDestinationFromLink(
  BuildContext context,
  DestinationStore store,
  String link,
) async {
  final kind = kindOfLink(link);
  if (kind == null) {
    return null;
  }
  return _setUp(Navigator.of(context), store, kind, link: link);
}

Future<Destination?> _setUp(
  NavigatorState navigator,
  DestinationStore store,
  DestinationKind kind, {
  String? link,
}) async {
  final destination = await navigator.push<Destination>(
    MaterialPageRoute(
      builder: (_) => DestinationEditPage(
        destination: Destination(
          id: Destination.newId(),
          name: '',
          kind: kind.id,
          settings: {
            for (final field in kind.fields)
              if (field.initial != null) field.key: field.initial!,
          },
        ),
        isNew: true,
        link: link,
        // What a link is for is known once its settings are, which the page finds out. That holds
        // for a link pasted into the page as well.
        existing: (settings) => destinationOfLink(store.destinations, kind, settings),
      ),
    ),
  );
  if (destination != null) {
    await store.save(destination);
  }
  return destination;
}

/// Lets the user choose a kind of destination and set a destination of that kind up, or scan
/// the QR code an application shows for connecting.
///
/// Answers the destination kept, `null` if none was.
Future<Destination?> setUpDestination(BuildContext context, DestinationStore store) async {
  final navigator = Navigator.of(context);
  const scan = #scan;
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
          if (canScanQrCodes) ...[
            ListTile(
              leading: const Icon(Icons.qr_code_scanner),
              title: const Text('Scan a QR code'),
              subtitle: const Text('Shown by the application the scans should go to'),
              onTap: () => Navigator.pop(context, scan),
            ),
            const Divider(height: 8),
          ],
          for (final kind in destinationKinds)
            if (kind.supported)
              ListTile(
                leading: Icon(destinationIcon(kind.id)),
                title: Text(kind.label),
                subtitle: Text(kind.description),
                onTap: () => Navigator.pop(context, kind),
              ),
        ],
      ),
    ),
  );
  if (chosen == scan) {
    final link = await navigator.push<String>(
      MaterialPageRoute(
        builder: (_) => QrScanPage(
          title: 'Scan QR code',
          help: 'Show the code the application offers for connecting a device, or for mobile apps.',
          accepts: (text) => kindOfLink(text) != null,
        ),
      ),
    );
    final kind = link == null ? null : kindOfLink(link);
    return kind == null ? null : _setUp(navigator, store, kind, link: link);
  }
  return chosen is DestinationKind ? _setUp(navigator, store, chosen) : null;
}

/// The destinations the user has set up: add, change and remove.
class DestinationsPage extends StatelessWidget {
  const DestinationsPage({super.key, required this.store});

  final DestinationStore store;

  Future<void> _edit(BuildContext context, Destination destination) async {
    final edited = await Navigator.of(context)
        .push<Destination>(MaterialPageRoute(builder: (_) => DestinationEditPage(destination: destination)));
    if (edited != null) {
      await store.save(edited);
    }
  }

  /// Removes a destination once the user has said so: its password is gone with it.
  Future<void> _remove(BuildContext context, Destination destination) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${destination.name}?'),
        content: const Text('Its settings are forgotten. What was sent there stays where it is.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
        ],
      ),
    );
    if (sure ?? false) {
      await store.remove(destination);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final destinations = store.destinations;
        return Scaffold(
          appBar: AppBar(title: const Text('Destinations')),
          body: destinations.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      'No destination is set up yet. A destination is a place scans are sent to: '
                      'a folder, an online disk, a document archive.',
                      style: theme.textTheme.bodyLarge,
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.only(top: 8, bottom: 96),
                  children: [
                    for (final destination in destinations)
                      ListTile(
                        leading: Icon(destinationIcon(destination.kind)),
                        title: Text(destination.name),
                        subtitle: Text(describeDestination(destination)),
                        onTap: destinationKind(destination.kind) == null
                            ? null
                            : () => _edit(context, destination),
                        trailing: IconButton(
                          onPressed: () => _remove(context, destination),
                          icon: const Icon(Icons.delete_outline),
                          tooltip: 'Remove',
                        ),
                      ),
                  ],
                ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () => setUpDestination(context, store),
            icon: const Icon(Icons.add),
            label: const Text('Add destination'),
          ),
        );
      },
    );
  }
}

/// The kind of a destination, where it is and as what scans get there, in one line.
String describeDestination(Destination destination) {
  final kind = destinationKind(destination.kind);
  if (kind == null) {
    return 'Of a kind this version of ScanMe does not know';
  }
  final place = kind.placeOf(destination);
  final format = destination.format.name.toUpperCase();
  return kind.fields.isEmpty ? '$place · $format' : '${kind.label} · $place · $format';
}
