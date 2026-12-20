import 'package:flutter/material.dart';

import '../destination/destination_store.dart';
import '../profile/profile_store.dart';
import '../profile/scan_profile.dart';
import '../scan/scanner.dart';
import 'profile_edit_page.dart';
import 'scanner_icon.dart';
import 'scanner_search_page.dart';

/// Searches for a scanner, lets the user set it up and keeps the profile.
Future<void> setUpScanner(BuildContext context, ProfileStore store, {DestinationStore? destinations}) async {
  final navigator = Navigator.of(context);
  final scanner = await navigator.push<Scanner>(MaterialPageRoute(builder: (_) => const ScannerSearchPage()));
  if (scanner == null) {
    return;
  }
  final profile = await navigator.push<ScanProfile>(
    MaterialPageRoute(
      builder: (_) =>
          ProfileEditPage(profile: ScanProfile.of(scanner), destinations: destinations, isNew: true),
    ),
  );
  if (profile != null) {
    store.save(profile);
  }
}

/// The scanners the user has set up: add, change, copy and remove.
class ProfilesPage extends StatelessWidget {
  const ProfilesPage({super.key, required this.store, this.destinations});

  final ProfileStore store;

  /// The destinations a profile can send its scans to, `null` if they are not read yet.
  final DestinationStore? destinations;

  Future<void> _edit(BuildContext context, ScanProfile profile) async {
    final edited = await Navigator.of(context).push<ScanProfile>(
      MaterialPageRoute(
        builder: (_) => ProfileEditPage(profile: profile, destinations: destinations),
      ),
    );
    if (edited != null) {
      store.save(edited);
    }
  }

  /// A copy is the quick way to the same scanner with other settings.
  Future<void> _copy(BuildContext context, ScanProfile profile) async {
    final copy = profile.copyWith(id: ScanProfile.newId(), name: '${profile.name} (copy)');
    final edited = await Navigator.of(context).push<ScanProfile>(
      MaterialPageRoute(
        builder: (_) => ProfileEditPage(profile: copy, destinations: destinations, isNew: true),
      ),
    );
    if (edited != null) {
      store.save(edited);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final profiles = store.profiles;
        return Scaffold(
          appBar: AppBar(title: const Text('Scanners')),
          body: profiles.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      'No scanner is set up yet.',
                      style: theme.textTheme.bodyLarge,
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.only(top: 8, bottom: 96),
                  children: [
                    for (final profile in profiles)
                      ListTile(
                        leading: Icon(scannerIcon(profile.scanner)),
                        title: Text(profile.name),
                        subtitle: Text('${scannerPlace(profile.scanner)}\n${profile.summary}'),
                        isThreeLine: true,
                        onTap: () => _edit(context, profile),
                        trailing: PopupMenuButton<void Function()>(
                          onSelected: (action) => action(),
                          itemBuilder: (context) => [
                            PopupMenuItem(
                              value: () => _edit(context, profile),
                              child: const ListTile(leading: Icon(Icons.tune), title: Text('Settings')),
                            ),
                            PopupMenuItem(
                              value: () => _copy(context, profile),
                              child: const ListTile(
                                leading: Icon(Icons.copy_outlined),
                                title: Text('Copy with other settings'),
                              ),
                            ),
                            PopupMenuItem(
                              value: () => store.remove(profile),
                              child: const ListTile(
                                leading: Icon(Icons.delete_outline),
                                title: Text('Remove'),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () => setUpScanner(context, store, destinations: destinations),
            icon: const Icon(Icons.add),
            label: const Text('Add scanner'),
          ),
        );
      },
    );
  }
}
