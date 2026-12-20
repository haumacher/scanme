import 'package:flutter/material.dart';

import '../destination/destination.dart';
import '../destination/destination_kinds.dart';
import '../destination/destination_store.dart';
import 'destination_edit_page.dart';
import 'destination_icon.dart';

/// Opens the page that shows the destinations.
Future<void> openDestinations(BuildContext context, DestinationStore store) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DestinationsPage(store: store)));

/// Lets the user choose a kind of destination and set a destination of that kind up.
///
/// Answers the destination kept, `null` if none was.
Future<Destination?> setUpDestination(BuildContext context, DestinationStore store) async {
  final navigator = Navigator.of(context);
  final kind = await showModalBottomSheet<DestinationKind>(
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
  if (kind == null) {
    return null;
  }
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
      ),
    ),
  );
  if (destination != null) {
    await store.save(destination);
  }
  return destination;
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
