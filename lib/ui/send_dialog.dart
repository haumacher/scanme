import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../inbox/inbox_client.dart';
import 'inbox_controller.dart';
import 'messages.dart';

/// Hands the pages of a scan in to the active application: asks where to, shows how far the
/// sending is and what the application made of the scan.
///
/// Closes with the completed submission, or with `null` if nothing was handed in.
class SendDialog extends StatefulWidget {
  const SendDialog({super.key, required this.inbox, required this.pages});

  final InboxController inbox;

  final List<Uint8List> pages;

  @override
  State<SendDialog> createState() => _SendDialogState();
}

class _SendDialogState extends State<SendDialog> {
  final _title = TextEditingController();

  /// The ID of the chosen target, `null` to let the application decide.
  String? _target;

  bool _sending = false;
  int _sent = 0;
  String? _error;
  Submission? _done;

  @override
  void initState() {
    super.initState();
    final inbox = widget.inbox;
    _target = _known(inbox.active?.defaultTarget);
    // The places may have changed since the device registered.
    inbox.refreshTargets().then(
      (_) {
        if (mounted) {
          setState(() => _target = _known(_target));
        }
      },
      onError: (Object _) {
        // The targets known so far have to do.
      },
    );
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  /// The target if the application still offers it.
  String? _known(String? target) => widget.inbox.targets.any((t) => t.id == target) ? target : null;

  Future<void> _send() async {
    final inbox = widget.inbox;
    setState(() {
      _sending = true;
      _sent = 0;
      _error = null;
    });
    try {
      final title = _title.text.trim();
      final done = await inbox.send(
        widget.pages,
        target: _target,
        title: title.isEmpty ? null : title,
        onProgress: (sent) {
          if (mounted) {
            setState(() => _sent = sent);
          }
        },
      );
      await inbox.setDefaultTarget(_target);
      if (mounted) {
        setState(() => _done = done);
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() => _error = describeError(error));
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
    final inbox = widget.inbox;
    final application = inbox.active?.application ?? '';
    final count = widget.pages.length;
    final done = _done;

    final List<Widget> content;
    if (done != null) {
      content = [
        Row(
          children: [
            Icon(Icons.check_circle, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(child: Text('$count ${count == 1 ? 'page' : 'pages'} handed in.')),
          ],
        ),
        for (final result in done.results)
          if (result.label.isNotEmpty)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: const Icon(Icons.description_outlined),
              title: Text(result.label),
            ),
      ];
    } else if (_sending) {
      content = [
        LinearProgressIndicator(value: count == 0 ? null : _sent / count),
        const SizedBox(height: 12),
        Text(_sent < count ? 'Sending page ${_sent + 1} of $count…' : 'The application stores the scan…'),
      ];
    } else {
      content = [
        ListenableBuilder(
          listenable: inbox,
          builder: (context, _) => DropdownButtonFormField<String?>(
            initialValue: _known(_target),
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Where to', border: OutlineInputBorder()),
            items: [
              const DropdownMenuItem(
                value: null,
                child: Text('Application decides', overflow: TextOverflow.ellipsis),
              ),
              for (final target in inbox.targets)
                DropdownMenuItem(
                  value: target.id,
                  child: Text(target.label, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (value) => setState(() => _target = value),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _title,
          decoration: const InputDecoration(labelText: 'Title (optional)', border: OutlineInputBorder()),
          textCapitalization: TextCapitalization.sentences,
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
        title: Text(application.isEmpty ? 'Send' : 'Send to $application'),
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
              label: Text(_error == null ? 'Send $count ${count == 1 ? 'page' : 'pages'}' : 'Send again'),
            ),
          ],
        ],
      ),
    );
  }
}
