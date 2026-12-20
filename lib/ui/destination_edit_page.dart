import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../destination/destination.dart';
import '../destination/destination_kinds.dart';
import '../destination/folder_destination.dart';
import '../output/scan_files.dart';
import 'destination_icon.dart';

/// Lets the user name a destination and enter what its kind asks for. Results in the
/// [Destination] to keep.
class DestinationEditPage extends StatefulWidget {
  const DestinationEditPage({super.key, required this.destination, this.isNew = false});

  final Destination destination;

  /// Whether the destination is being set up for the first time.
  final bool isNew;

  @override
  State<DestinationEditPage> createState() => _DestinationEditPageState();
}

class _DestinationEditPageState extends State<DestinationEditPage> {
  late final DestinationKind _kind = destinationKind(widget.destination.kind)!;
  late final _name = TextEditingController(text: widget.destination.name);
  late final _texts = {
    for (final field in _kind.fields)
      if (field.type != FieldType.folder && field.type != FieldType.choice)
        field.key: TextEditingController(text: widget.destination[field.key]),
  };
  late final _choices = {
    for (final field in _kind.fields)
      if (field.type == FieldType.choice)
        field.key: field.choices.containsKey(widget.destination[field.key])
            ? widget.destination[field.key]
            : field.initial ?? field.choices.keys.first,
  };
  late String _folder = widget.destination['folder'];
  late String _folderLabel = widget.destination['folderLabel'];
  late OutputFormat _format = widget.destination.format;

  /// What a delivery or a check has found out and wants kept, such as the key of a server.
  late final _remembered = <String, String>{
    for (final entry in widget.destination.settings.entries)
      if (!_kind.fields.any((field) => field.key == entry.key) && entry.key != 'folderLabel')
        entry.key: entry.value,
  };

  final _shown = <String>{};
  bool _checking = false;
  String? _checked;
  String? _problem;

  @override
  void dispose() {
    _name.dispose();
    for (final controller in _texts.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Destination get _edited {
    final settings = <String, String>{..._remembered};
    final secrets = <String, String>{};
    for (final field in _kind.fields) {
      switch (field.type) {
        case FieldType.folder:
          if (_folder.isNotEmpty) {
            settings[field.key] = _folder;
            settings['folderLabel'] = _folderLabel;
          }
        case FieldType.choice:
          settings[field.key] = _choices[field.key]!;
        case FieldType.secret:
          final text = _texts[field.key]!.text;
          if (text.isNotEmpty) {
            secrets[field.key] = text;
          }
        case FieldType.text || FieldType.url || FieldType.number:
          final text = _texts[field.key]!.text.trim();
          if (text.isNotEmpty) {
            settings[field.key] = text;
          }
      }
    }
    final draft = widget.destination.copyWith(settings: settings, secrets: secrets, format: _format);
    final name = _name.text.trim();
    return draft.copyWith(name: name.isEmpty ? _defaultName(draft) : name);
  }

  String _defaultName(Destination draft) {
    final place = _kind.fields.isEmpty ? '' : _kind.placeOf(draft);
    return place.isEmpty ? _kind.label : place;
  }

  Future<void> _chooseFolder() async {
    try {
      final chosen = await chooseFolder();
      if (chosen != null && mounted) {
        setState(() {
          _folder = chosen.location;
          _folderLabel = chosen.label;
          _problem = null;
        });
      }
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() => _problem = 'No folder could be chosen: ${error.message ?? error.code}');
      }
    }
  }

  Future<void> _check() async {
    final edited = _edited;
    final missing = _kind.missing(edited);
    if (missing != null) {
      setState(() {
        _problem = missing;
        _checked = null;
      });
      return;
    }
    setState(() {
      _checking = true;
      _checked = null;
      _problem = null;
    });
    try {
      final found = await _kind.check(edited, remember: (key, value) => _remembered[key] = value);
      if (mounted) {
        setState(() => _checked = found);
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() => _problem = '$error');
      }
    } finally {
      if (mounted) {
        setState(() => _checking = false);
      }
    }
  }

  void _save() {
    final edited = _edited;
    final missing = _kind.missing(edited);
    if (missing != null) {
      setState(() {
        _problem = missing;
        _checked = null;
      });
      return;
    }
    Navigator.of(context).pop(edited);
  }

  Widget _field(DestinationField field) {
    final label = field.optional ? '${field.label} (optional)' : field.label;
    switch (field.type) {
      case FieldType.folder:
        return Card.outlined(
          margin: EdgeInsets.zero,
          child: ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: Text(_folder.isEmpty ? 'No folder chosen' : _folderLabel),
            trailing: TextButton(
              onPressed: _chooseFolder,
              child: Text(_folder.isEmpty ? 'Choose' : 'Change'),
            ),
          ),
        );
      case FieldType.choice:
        return SegmentedButton<String>(
          showSelectedIcon: false,
          segments: [
            for (final choice in field.choices.entries)
              ButtonSegment(value: choice.key, label: Text(choice.value)),
          ],
          selected: {_choices[field.key]!},
          onSelectionChanged: (value) => setState(() => _choices[field.key] = value.single),
        );
      case FieldType.text || FieldType.url || FieldType.number || FieldType.secret:
        final secret = field.type == FieldType.secret;
        final hidden = secret && !_shown.contains(field.key);
        return TextField(
          controller: _texts[field.key],
          obscureText: hidden,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: switch (field.type) {
            FieldType.url => TextInputType.url,
            FieldType.number => TextInputType.number,
            FieldType.secret => TextInputType.visiblePassword,
            _ => TextInputType.text,
          },
          inputFormatters: field.type == FieldType.number ? [FilteringTextInputFormatter.digitsOnly] : null,
          decoration: InputDecoration(
            labelText: label,
            hintText: field.hint,
            helperText: field.helper,
            helperMaxLines: 4,
            border: const OutlineInputBorder(),
            suffixIcon: secret
                ? IconButton(
                    onPressed: () =>
                        setState(() => hidden ? _shown.add(field.key) : _shown.remove(field.key)),
                    icon: Icon(hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                    tooltip: hidden ? 'Show' : 'Hide',
                  )
                : null,
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isNew ? 'Set up destination' : 'Destination'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(onPressed: _save, child: const Text('Save')),
          ),
        ],
      ),
      body: ListView(
        // Clear of the navigation bar of the system.
        padding: const EdgeInsets.all(16) + EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(destinationIcon(_kind.id)),
            title: Text(_kind.label),
            subtitle: Text(_kind.description),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _name,
            decoration: const InputDecoration(
              labelText: 'Name (optional)',
              helperText: 'For example "Receipts" or "Tax office"',
              border: OutlineInputBorder(),
            ),
            textCapitalization: TextCapitalization.sentences,
          ),
          for (final field in _kind.fields) ...[const SizedBox(height: 16), _field(field)],
          Padding(
            padding: const EdgeInsets.only(top: 20, bottom: 8),
            child: Text('Send a scan as', style: theme.textTheme.titleSmall),
          ),
          SegmentedButton<OutputFormat>(
            segments: const [
              ButtonSegment(
                value: OutputFormat.pdf,
                icon: Icon(Icons.picture_as_pdf_outlined),
                label: Text('One PDF'),
              ),
              ButtonSegment(
                value: OutputFormat.jpeg,
                icon: Icon(Icons.image_outlined),
                label: Text('A picture per page'),
              ),
            ],
            selected: {_format},
            onSelectionChanged: (value) => setState(() => _format = value.single),
          ),
          if (_kind.canCheck) ...[
            const SizedBox(height: 20),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: _checking ? null : _check,
                icon: _checking
                    ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.wifi_tethering),
                label: const Text('Try the connection'),
              ),
            ),
          ],
          if (_checked != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.check_circle, color: theme.colorScheme.primary, size: 20),
                  const SizedBox(width: 8),
                  Expanded(child: Text(_checked!)),
                ],
              ),
            ),
          if (_problem != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_problem!, style: TextStyle(color: theme.colorScheme.error)),
            ),
        ],
      ),
    );
  }
}
