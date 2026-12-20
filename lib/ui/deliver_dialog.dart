import 'package:flutter/material.dart';

import '../destination/destination.dart';
import '../destination/destination_kinds.dart';
import '../destination/destination_store.dart';
import '../output/pdf.dart';
import '../output/scan_files.dart';
import '../scan/scanned_page.dart';
import 'destination_icon.dart';

/// Sends the [pages] to a destination, asking for the name of the scan and showing how far the
/// sending is.
///
/// Answers a line that says where the scan is now, or `null` if nothing was sent.
Future<String?> deliverPages(
  BuildContext context,
  DestinationStore store,
  Destination destination,
  List<ScannedPage> pages, {
  String profile = '',
}) => showDialog<String>(
  context: context,
  barrierDismissible: false,
  builder: (_) =>
      DeliverDialog(store: store, destination: destination, pages: List.of(pages), profile: profile),
);

/// Asks for the name of a scan, sends it to a destination and says what became of it.
///
/// Closes with the line that says where the scan is, or with `null` if nothing was sent.
class DeliverDialog extends StatefulWidget {
  const DeliverDialog({
    super.key,
    required this.store,
    required this.destination,
    required this.pages,
    this.profile = '',
  });

  final DestinationStore store;
  final Destination destination;
  final List<ScannedPage> pages;

  /// The name of the scanner profile the pages were scanned with, for the name of the scan.
  final String profile;

  @override
  State<DeliverDialog> createState() => _DeliverDialogState();
}

class _DeliverDialogState extends State<DeliverDialog> {
  final _created = DateTime.now();
  late final _proposed = scanName(widget.destination.namePattern, time: _created, profile: widget.profile);
  late final _name = TextEditingController(text: _proposed);

  /// Whether the scan is sent under the name of the pattern without the user being asked. The
  /// dialog then only shows how far the sending is, and closes when the scan has arrived.
  bool get _unasked => !widget.destination.askName;

  bool _sending = false;
  int _sent = 0;
  int _files = 0;
  String? _error;
  String? _done;

  @override
  void initState() {
    super.initState();
    // Typing replaces the name made up from the time.
    _name.selection = TextSelection(baseOffset: 0, extentOffset: _name.text.length);
    if (_unasked) {
      _sending = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _send());
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    // What the store knows counts: a delivery before may have added to the settings.
    final destination = widget.store.byId(widget.destination.id) ?? widget.destination;
    final kind = destinationKind(destination.kind);
    if (kind == null) {
      setState(() => _error = 'This version of ScanMe does not know that kind of destination.');
      return;
    }
    final missing = kind.missing(destination);
    if (missing != null) {
      setState(() => _error = '$missing Complete the destination first.');
      return;
    }
    setState(() {
      _sending = true;
      _sent = 0;
      _files = 0;
      _error = null;
    });
    try {
      final pages = [for (final page in widget.pages) PdfPage(await page.rendered(), dpi: page.dpi)];
      final name = _name.text.trim().isEmpty ? _proposed : _name.text;
      final files = scanFiles(pages, destination.format, name, created: _created);
      if (mounted) {
        setState(() => _files = files.length);
      }
      final done = await kind.deliver(
        destination,
        files,
        onProgress: (sent) {
          if (mounted) {
            setState(() => _sent = sent);
          }
        },
        remember: (key, value) => widget.store.remember(destination.id, key, value),
      );
      if (mounted) {
        if (_unasked) {
          // Nothing is left to say that the line on the page below does not say.
          Navigator.pop(context, done);
          return;
        }
        setState(() => _done = done);
      }
    } on Object catch (error, stack) {
      debugPrint('Delivery failed: $error\n$stack');
      if (mounted) {
        setState(() => _error = '$error');
      }
    } finally {
      if (mounted) {
        setState(() => _sending = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final destination = widget.destination;
    final count = widget.pages.length;
    final done = _done;
    final asPdf = destination.format == OutputFormat.pdf;

    final List<Widget> content;
    if (done != null) {
      content = [
        Row(
          children: [
            Icon(Icons.check_circle, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(child: Text(done)),
          ],
        ),
      ];
    } else if (_sending) {
      content = [
        LinearProgressIndicator(value: _files <= 1 ? null : _sent / _files),
        const SizedBox(height: 12),
        Text(
          _files == 0
              ? 'Getting the pages ready…'
              : _files == 1
              ? 'Sending…'
              : 'Sending file ${(_sent + 1).clamp(1, _files)} of $_files…',
        ),
      ];
    } else {
      content = [
        TextField(
          controller: _name,
          autofocus: true,
          decoration: InputDecoration(
            labelText: 'Name of the scan',
            suffixText: asPdf ? '.pdf' : '.jpg',
            border: const OutlineInputBorder(),
          ),
          textCapitalization: TextCapitalization.sentences,
          onSubmitted: (_) => _send(),
        ),
        const SizedBox(height: 8),
        Text(
          asPdf
              ? 'One PDF with $count ${count == 1 ? 'page' : 'pages'}.'
              : count == 1
              ? 'One picture.'
              : '$count pictures, numbered.',
          style: theme.textTheme.bodySmall,
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          const SizedBox(height: 4),
          Text('The pages are still here: you can send them again.', style: theme.textTheme.bodySmall),
        ],
      ];
    }

    return PopScope(
      // Sending is not given up by tapping beside the dialog.
      canPop: !_sending,
      child: AlertDialog(
        icon: Icon(destinationIcon(destination.kind)),
        title: Text(destination.kind == 'share' ? destination.name : 'Send to ${destination.name}'),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: content,
            ),
          ),
        ),
        actions: [
          if (done != null)
            FilledButton(onPressed: () => Navigator.pop(context, done), child: const Text('Done'))
          else ...[
            TextButton(
              onPressed: _sending ? null : () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: _sending ? null : _send,
              icon: const Icon(Icons.send),
              label: Text(_error == null ? 'Send' : 'Send again'),
            ),
          ],
        ],
      ),
    );
  }
}
