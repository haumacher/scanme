import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../destination/destination.dart';
import '../destination/destination_kinds.dart';
import '../destination/folder_destination.dart';
import '../destination/sftp_destination.dart';
import '../output/scan_files.dart';
import 'destination_icon.dart';

/// Lets the user name a destination and enter what its kind asks for. Results in the
/// [Destination] to keep.
class DestinationEditPage extends StatefulWidget {
  const DestinationEditPage({
    super.key,
    required this.destination,
    this.isNew = false,
    this.link,
    this.existing,
  });

  final Destination destination;

  /// A connect link of the kind of the destination to fill the settings in from at once.
  final String? link;

  /// Whether the destination is being set up for the first time.
  final bool isNew;

  /// Finds the destination that is there already for the settings a connect link holds, `null`
  /// if there is none. That one is edited then in place of [destination]: the link brings it up
  /// to date.
  final Destination? Function(Map<String, String> settings)? existing;

  @override
  State<DestinationEditPage> createState() => _DestinationEditPageState();
}

class _DestinationEditPageState extends State<DestinationEditPage> {
  late final DestinationKind _kind = destinationKind(widget.destination.kind)!;

  /// The destination being edited: the one the page was opened with, or the one a connect link
  /// turned out to be for.
  late Destination _destination;
  late bool _isNew = widget.isNew;

  final _name = TextEditingController();
  late final _texts = {
    for (final field in _kind.fields)
      if (field.type != FieldType.folder &&
          field.type != FieldType.choice &&
          field.type != FieldType.privateKey)
        field.key: TextEditingController(),
  };
  final _choices = <String, String>{};

  /// The private keys, by the keys of their fields.
  final _keys = <String, String>{};
  String _folder = '';
  String _folderLabel = '';
  OutputFormat _format = OutputFormat.pdf;
  final _pattern = TextEditingController();
  bool _askName = false;

  /// What a delivery or a check has found out and wants kept, such as the key of a server.
  final _remembered = <String, String>{};

  final _shown = <String>{};
  bool _checking = false;
  bool _linking = false;

  /// How long the text of a field was at its last change, to tell pasting from typing.
  final _lengths = <String, int>{};
  String? _checked;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _show(widget.destination);
    final link = widget.link;
    if (link != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _useLink(link));
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _pattern.dispose();
    for (final controller in _texts.values) {
      controller.dispose();
    }
    super.dispose();
  }

  /// Shows [destination] to be edited.
  void _show(Destination destination) {
    _destination = destination;
    _name.text = destination.name;
    for (final field in _kind.fields) {
      switch (field.type) {
        case FieldType.folder:
          break;
        case FieldType.choice:
          _choices[field.key] = field.choices.containsKey(destination[field.key])
              ? destination[field.key]
              : field.initial ?? field.choices.keys.first;
        case FieldType.privateKey:
          _keys[field.key] = destination[field.key];
        case FieldType.text || FieldType.url || FieldType.number || FieldType.secret:
          _texts[field.key]!.text = destination[field.key];
      }
    }
    _folder = destination['folder'];
    _folderLabel = destination['folderLabel'];
    _format = destination.format;
    _pattern.text = destination.namePattern;
    _askName = destination.askName;
    _remembered
      ..clear()
      ..addAll({
        for (final entry in destination.settings.entries)
          if (!_kind.fields.any((field) => field.key == entry.key) && entry.key != 'folderLabel')
            entry.key: entry.value,
      });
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
        case FieldType.privateKey:
          final key = _keys[field.key]!;
          if (key.isNotEmpty) {
            secrets[field.key] = key;
          }
        case FieldType.text || FieldType.url || FieldType.number:
          final text = _texts[field.key]!.text.trim();
          if (text.isNotEmpty) {
            settings[field.key] = text;
          }
      }
    }
    final draft = _destination.copyWith(
      settings: settings,
      secrets: secrets,
      format: _format,
      namePattern: _pattern.text.trim().isEmpty ? defaultNamePattern : _pattern.text.trim(),
      askName: _askName,
    );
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

  /// Fills the settings in from a connect link. Where the link is for a destination that is
  /// there already, that one is edited from now on: its name, its format and how it names scans
  /// stay, and so does its identifier, by which scanner profiles send to it.
  Future<void> _useLink(String link) async {
    setState(() {
      _linking = true;
      _checked = null;
      _problem = null;
    });
    try {
      final found = await _kind.settingsOfLink(link);
      if (!mounted) {
        return;
      }
      final existing = widget.existing?.call(found);
      setState(() {
        if (existing != null && existing.id != _destination.id) {
          _show(existing);
          _isNew = false;
        }
        for (final entry in found.entries) {
          _texts[entry.key]?.text = entry.value;
        }
        final name = found[DestinationKind.nameOfLink];
        if (name != null && existing == null && _name.text.isEmpty) {
          _name.text = name;
        }
        _checked = existing == null
            ? 'The settings are filled in from the code. Change the folder if you like, then save.'
            : 'The code is for ${existing.name}, which is set up already. Its settings are filled in '
                  'from the code: look at them, then save.';
      });
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          // The link holds a password: it does not stay in a field that shows it.
          for (final controller in _texts.values) {
            if (_kind.isLink(controller.text)) {
              controller.clear();
            }
          }
          _problem = '$error';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _linking = false);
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

  /// Takes a private key that was pasted or read from a file.
  void _takeKey(DestinationField field, String? text) {
    if (text == null || !looksLikeSshKey(text)) {
      setState(() {
        _checked = null;
        _problem = 'That is no private key. A private key begins with "-----BEGIN … PRIVATE KEY-----".';
      });
      return;
    }
    setState(() {
      _keys[field.key] = text.trim();
      _problem = null;
    });
  }

  Future<void> _pasteKey(DestinationField field) async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    if (mounted) {
      _takeKey(field, clip?.text);
    }
  }

  Future<void> _loadKey(DestinationField field) async {
    try {
      final file = await openFile(confirmButtonText: 'Take');
      if (file == null || !mounted) {
        return;
      }
      // A key is a few lines of text: what is much longer is something else.
      _takeKey(field, await file.length() > 64 * 1024 ? null : await file.readAsString());
    } on Object catch (error) {
      if (mounted) {
        setState(() => _problem = 'The file cannot be read: $error');
      }
    }
  }

  Widget _keyField(DestinationField field) {
    final theme = Theme.of(context);
    final key = _keys[field.key]!;
    final passphrase = _texts['passphrase']?.text ?? '';
    final public = key.isEmpty ? null : sshPublicKey(key, passphrase: passphrase);
    final desktop = !Platform.isAndroid && !Platform.isIOS;
    return Card.outlined(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.key_outlined),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    key.isEmpty ? 'No key: sign in with the password' : 'Signs in with a key',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            if (field.helper != null) ...[
              const SizedBox(height: 8),
              Text(field.helper!, style: theme.textTheme.bodySmall),
            ],
            if (public != null) ...[
              const SizedBox(height: 12),
              SelectableText(public, style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace')),
            ] else if (key.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                sshKeyIsLocked(key)
                    ? (passphrase.isEmpty
                          ? 'The key is locked with a passphrase. Enter it below.'
                          : 'The passphrase does not unlock the key.')
                    : 'The key cannot be read.',
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                if (public != null)
                  FilledButton.tonalIcon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: public));
                      if (mounted) {
                        setState(() {
                          _problem = null;
                          _checked =
                              'The public key is copied. Add it to .ssh/authorized_keys on the machine.';
                        });
                      }
                    },
                    icon: const Icon(Icons.copy_outlined),
                    label: const Text('Copy public key'),
                  ),
                if (key.isEmpty)
                  FilledButton.tonalIcon(
                    onPressed: () => setState(() {
                      _keys[field.key] = newSshKey();
                      _problem = null;
                    }),
                    icon: const Icon(Icons.add),
                    label: const Text('Create a key'),
                  ),
                if (key.isEmpty)
                  TextButton.icon(
                    onPressed: () => _pasteKey(field),
                    icon: const Icon(Icons.content_paste),
                    label: const Text('Paste'),
                  ),
                if (key.isEmpty && desktop)
                  TextButton.icon(
                    onPressed: () => _loadKey(field),
                    icon: const Icon(Icons.file_open_outlined),
                    label: const Text('From a file'),
                  ),
                if (key.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => setState(() => _keys[field.key] = ''),
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Remove'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(DestinationField field) {
    final label = field.optional ? '${field.label} (optional)' : field.label;
    switch (field.type) {
      case FieldType.privateKey:
        return _keyField(field);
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
          onChanged: secret
              ? (_) => setState(() {})
              : (text) {
                  // A connect link pasted into a field stands for all the settings. A link that
                  // is being typed is not complete yet: that one counts when it is confirmed.
                  final pasted = text.length - (_lengths[field.key] ?? 0) > 1;
                  _lengths[field.key] = text.length;
                  if (pasted && !_linking && _kind.isLink(text)) {
                    _useLink(text);
                  }
                },
          onSubmitted: secret
              ? null
              : (text) {
                  if (!_linking && _kind.isLink(text)) {
                    _useLink(text);
                  }
                },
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
            helperMaxLines: 6,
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
        title: Text(_isNew ? 'Set up destination' : 'Destination'),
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
          // The settings of a connect link are being found out, which may ask the server.
          if (_linking) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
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
          Padding(
            padding: const EdgeInsets.only(top: 20, bottom: 8),
            child: Text('Name of a scan', style: theme.textTheme.titleSmall),
          ),
          TextField(
            controller: _pattern,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: defaultNamePattern,
              helperText:
                  'Becomes ${safeFileName(scanName(_pattern.text, profile: 'Profile'))}'
                  '${_format == OutputFormat.pdf ? '.pdf' : '.jpg'}\n'
                  'May hold ${namePlaceholders.keys.join(', ')}. The ending is added.',
              helperMaxLines: 4,
              border: const OutlineInputBorder(),
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Ask for the name every time'),
            subtitle: const Text(
              'Shows the name before sending, to be changed. Otherwise it is taken as it is.',
            ),
            value: _askName,
            onChanged: (value) => setState(() => _askName = value),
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
