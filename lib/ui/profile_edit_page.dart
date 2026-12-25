import 'package:flutter/material.dart';

import '../destination/destination.dart';
import '../destination/destination_store.dart';
import '../profile/scan_profile.dart';
import '../scan/scanner.dart';
import 'scanner_icon.dart';
import 'scanner_search_page.dart';

/// Lets the user name a profile and say how to scan with it. Results in the [ScanProfile] to keep.
class ProfileEditPage extends StatefulWidget {
  const ProfileEditPage({super.key, required this.profile, this.destinations, this.isNew = false});

  final ScanProfile profile;

  /// The destinations the profile can send its scans to, `null` if they are not read yet.
  final DestinationStore? destinations;

  /// Whether the profile is being set up for the first time.
  final bool isNew;

  @override
  State<ProfileEditPage> createState() => _ProfileEditPageState();
}

class _ProfileEditPageState extends State<ProfileEditPage> {
  late final _name = TextEditingController(text: widget.profile.name);
  late Scanner _scanner = widget.profile.scanner;
  late ScanSource _source = widget.profile.options.source;
  late bool _duplex = widget.profile.options.duplex;
  late ScanColor _color = widget.profile.options.color;
  late int _resolution = widget.profile.options.resolution;
  late PaperSize? _paper = widget.profile.options.paper;
  late bool _trim = widget.profile.trim;
  late bool _straighten = widget.profile.straighten;
  late bool _cleanEdges = widget.profile.cleanEdges;
  late String? _destination = widget.profile.destination;
  late int _quarterTurns = widget.profile.quarterTurns;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  ScanProfile get _edited => widget.profile.copyWith(
    name: _name.text.trim().isEmpty ? _scanner.name : _name.text.trim(),
    scanner: _scanner,
    options: ScanOptions(
      source: _source,
      resolution: _resolution,
      color: _color,
      paper: _paper,
      duplex: _duplex,
    ),
    trim: _trim,
    straighten: _straighten,
    cleanEdges: _cleanEdges,
    destination: () => _destination,
    quarterTurns: _quarterTurns,
  );

  Future<void> _changeScanner() async {
    final scanner = await Navigator.of(context)
        .push<Scanner>(MaterialPageRoute(builder: (_) => const ScannerSearchPage()));
    if (scanner != null) {
      setState(() => _scanner = scanner);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasOptions = _edited.hasOptions;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isNew ? 'Set up scanner' : 'Scanner settings'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              onPressed: () => Navigator.of(context).pop(_edited),
              child: const Text('Save'),
            ),
          ),
        ],
      ),
      body: ListView(
        // Clear of the navigation bar of the system.
        padding: const EdgeInsets.all(16) + EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
        children: [
          TextField(
            controller: _name,
            decoration: const InputDecoration(
              labelText: 'Name',
              helperText: 'For example "Letters, gray" or "Photos"',
              border: OutlineInputBorder(),
            ),
            textCapitalization: TextCapitalization.sentences,
          ),
          const SizedBox(height: 16),
          Card.outlined(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: Icon(scannerIcon(_scanner)),
              title: Text(_scanner.name),
              subtitle: Text(scannerPlace(_scanner)),
              trailing: TextButton(onPressed: _changeScanner, child: const Text('Change')),
            ),
          ),
          if (!hasOptions)
            Padding(
              padding: const EdgeInsets.only(top: 16, bottom: 8),
              child: Text(
                'ScanMe finds the sheet in the picture and cuts it out. A dark table under a white '
                'paper makes that easy. The corners can be moved afterwards with Crop.',
                style: theme.textTheme.bodyMedium,
              ),
            ),
          if (hasOptions) ...[
            const _Label('Paper comes from'),
            SegmentedButton<ScanSource>(
              segments: const [
                ButtonSegment(
                  value: ScanSource.platen,
                  icon: Icon(Icons.crop_portrait),
                  label: Text('Glass'),
                ),
                ButtonSegment(
                  value: ScanSource.feeder,
                  icon: Icon(Icons.layers_outlined),
                  label: Text('Feeder'),
                ),
              ],
              selected: {_source},
              onSelectionChanged: (value) => setState(() => _source = value.single),
            ),
            if (_source == ScanSource.feeder)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Scan both sides'),
                subtitle: const Text(
                  'Two pages from every sheet. A scanner that cannot do that scans the front only.',
                ),
                value: _duplex,
                onChanged: (value) => setState(() => _duplex = value),
              ),
            const _Label('Color'),
            SegmentedButton<ScanColor>(
              segments: const [
                ButtonSegment(
                  value: ScanColor.color,
                  icon: Icon(Icons.palette_outlined),
                  label: Text('Color'),
                ),
                ButtonSegment(value: ScanColor.gray, icon: Icon(Icons.filter_b_and_w), label: Text('Gray')),
              ],
              selected: {_color},
              onSelectionChanged: (value) => setState(() => _color = value.single),
            ),
            const _Label('Resolution'),
            SegmentedButton<int>(
              showSelectedIcon: false,
              segments: [
                for (final dpi in ScanOptions.resolutions) ButtonSegment(value: dpi, label: Text('$dpi')),
              ],
              selected: {_resolution},
              onSelectionChanged: (value) => setState(() => _resolution = value.single),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Dots per inch. 300 is right for documents; the scanner takes the nearest it can do.',
                style: theme.textTheme.bodySmall,
              ),
            ),
            const _Label('Paper size'),
            DropdownMenu<PaperSize?>(
              initialSelection: _paper,
              expandedInsets: EdgeInsets.zero,
              dropdownMenuEntries: [
                for (final size in PaperSize.all)
                  DropdownMenuEntry(
                    value: size,
                    label: '${size.name}  (${_mm(size.widthMm)} × ${_mm(size.heightMm)} mm)',
                  ),
                const DropdownMenuEntry(value: null, label: 'Whole glass'),
              ],
              onSelected: (value) => setState(() => _paper = value),
            ),
            const _Label('Turn every page'),
            SegmentedButton<int>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 0, icon: Icon(Icons.block), tooltip: 'Not at all', label: Text('No')),
                ButtonSegment(value: 3, icon: Icon(Icons.rotate_left), tooltip: 'A quarter to the left'),
                ButtonSegment(value: 2, icon: Icon(Icons.sync), tooltip: 'Upside down', label: Text('180°')),
                ButtonSegment(value: 1, icon: Icon(Icons.rotate_right), tooltip: 'A quarter to the right'),
              ],
              selected: {_quarterTurns},
              onSelectionChanged: (value) => setState(() => _quarterTurns = value.single),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'For a scanner the paper always lies the same wrong way on. A single page is turned '
                'with the buttons above it.',
                style: theme.textTheme.bodySmall,
              ),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Straighten'),
              subtitle: const Text(
                'Turns a paper that lies askew on the glass upright. It cannot tell top from bottom.',
              ),
              value: _straighten,
              onChanged: (value) => setState(() => _straighten = value),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Trim to the paper'),
              subtitle: const Text(
                'Cuts the empty glass away, for a receipt or a card that is smaller than the paper size.',
              ),
              value: _trim,
              onChanged: (value) => setState(() => _trim = value),
            ),
          ],
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Fill dark rims'),
            subtitle: const Text(
              'Paints what is left of a dark background along the edges in the color of the paper.',
            ),
            value: _cleanEdges,
            onChanged: (value) => setState(() => _cleanEdges = value),
          ),
          const _Label('Send documents to'),
          ListenableBuilder(
            listenable: Listenable.merge([widget.destinations]),
            builder: (context, _) {
              final destinations = widget.destinations?.destinations ?? const <Destination>[];
              final known =
                  _destination == null || destinations.any((destination) => destination.id == _destination);
              return DropdownButtonFormField<String?>(
                // A destination that was removed counts as none.
                initialValue: known ? _destination : null,
                isExpanded: true,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  helperText:
                      'Where a document goes when you press Done. With "Ask every time" you are asked '
                      'at that moment.',
                  helperMaxLines: 4,
                ),
                items: [
                  const DropdownMenuItem(value: null, child: Text('Ask every time')),
                  for (final destination in destinations)
                    DropdownMenuItem(
                      value: destination.id,
                      child: Text(destination.name, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (value) => setState(() => _destination = value),
              );
            },
          ),
        ],
      ),
    );
  }

  static String _mm(double value) => value == value.roundToDouble() ? '${value.round()}' : '$value';
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall),
  );
}
