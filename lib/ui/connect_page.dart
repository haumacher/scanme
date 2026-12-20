import 'dart:async';

import 'package:flutter/material.dart';

import '../inbox/connect_link.dart';
import '../inbox/connection.dart';
import '../inbox/endpoint.dart';
import '../inbox/inbox_client.dart';
import 'inbox_controller.dart';
import 'messages.dart';

/// Shows the applications ScanMe is connected to and connects a further one: by its address and
/// a sign-in in the browser, by its address and an access token, or by a connect link.
class ConnectPage extends StatefulWidget {
  const ConnectPage({super.key, required this.inbox, this.link});

  final InboxController inbox;

  /// A connect link ScanMe was opened with, to start from.
  final String? link;

  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> {
  final _address = TextEditingController();
  final _token = TextEditingController();

  /// The endpoint that was asked, and what it said.
  Uri? _endpoint;
  InboxInfo? _info;

  /// Whether the token came with a link: it is not shown then, only used.
  bool _tokenFromLink = false;

  bool _busy = false;
  String? _error;

  /// Completed to give up a sign-in that waits for the browser.
  Completer<void>? _signingIn;

  @override
  void initState() {
    super.initState();
    final link = widget.link;
    if (link != null) {
      _address.text = link;
      WidgetsBinding.instance.addPostFrameCallback((_) => _addressChanged(link));
    }
  }

  @override
  void dispose() {
    final signingIn = _signingIn;
    if (signingIn != null && !signingIn.isCompleted) {
      signingIn.complete();
    }
    _address.dispose();
    _token.dispose();
    super.dispose();
  }

  /// A connect link pasted into the address is taken apart at once.
  void _addressChanged(String text) {
    if (ConnectLink.looksLikeOne(text)) {
      final ConnectLink link;
      try {
        link = ConnectLink.parse(text);
      } on FormatException catch (error) {
        setState(() {
          _info = null;
          _error = error.message;
        });
        return;
      }
      _address.text = applicationAddress(link.endpoint);
      _token.text = link.token ?? '';
      _tokenFromLink = link.token != null;
      _lookUp();
      return;
    }
    if (_info != null || _error != null || _tokenFromLink) {
      setState(() {
        _info = null;
        _error = null;
        if (_tokenFromLink) {
          // The token belonged to the address of the link.
          _token.clear();
          _tokenFromLink = false;
        }
      });
    }
  }

  /// Asks the address what answers there.
  Future<void> _lookUp() async {
    if (_busy) {
      return;
    }
    final Uri endpoint;
    try {
      endpoint = endpointOf(_address.text);
    } on FormatException catch (error) {
      setState(() {
        _info = null;
        _error = error.message;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      final info = await widget.inbox.probe(endpoint);
      if (mounted) {
        setState(() {
          _endpoint = endpoint;
          _info = info;
        });
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _error = describeError(error));
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _connect(Future<void> Function() connect) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await connect();
      if (mounted) {
        setState(() {
          _address.clear();
          _token.clear();
          _tokenFromLink = false;
          _info = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Connected to ${widget.inbox.active?.application ?? 'the application'}.')),
        );
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() => _error = describeError(error));
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _signIn() async {
    final signingIn = Completer<void>();
    setState(() => _signingIn = signingIn);
    try {
      await _connect(() => widget.inbox.signIn(_endpoint!, _info!, cancel: signingIn.future));
    } finally {
      if (mounted) {
        setState(() => _signingIn = null);
      }
    }
  }

  void _giveUp() {
    final signingIn = _signingIn;
    if (signingIn != null && !signingIn.isCompleted) {
      signingIn.complete();
    }
  }

  Future<void> _withToken() async {
    final token = _token.text.trim();
    if (token.isEmpty) {
      setState(() => _error = 'Paste the access token you created in the application.');
      return;
    }
    await _connect(() => widget.inbox.connectWithToken(_endpoint!, _info!, token));
  }

  Future<void> _remove(Connection connection) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Disconnect ${_nameOf(connection)}?'),
        content: const Text(
          'ScanMe forgets the application. The access itself stays valid until you revoke it in the '
          'application.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Disconnect')),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.inbox.remove(connection.id);
    }
  }

  static String _nameOf(Connection connection) =>
      connection.application.isEmpty ? applicationAddress(connection.endpoint) : connection.application;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Applications')),
      body: ListenableBuilder(
        listenable: widget.inbox,
        builder: (context, _) {
          final inbox = widget.inbox;
          final active = inbox.active;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (inbox.connections.isNotEmpty) ...[
                Text('Connected', style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                RadioGroup<String>(
                  groupValue: active?.id,
                  onChanged: (id) {
                    if (id != null) {
                      inbox.activate(id);
                    }
                  },
                  child: Column(
                    children: [
                      for (final connection in inbox.connections)
                        RadioListTile<String>(
                          value: connection.id,
                          contentPadding: EdgeInsets.zero,
                          title: Text(_nameOf(connection)),
                          subtitle: Text(
                            [
                              applicationAddress(connection.endpoint),
                              if (connection.userLabel.isNotEmpty) connection.userLabel,
                              if (connection.id == active?.id && inbox.problem != null) inbox.problem!,
                            ].join('\n'),
                          ),
                          secondary: IconButton(
                            icon: const Icon(Icons.link_off),
                            tooltip: 'Disconnect',
                            onPressed: () => _remove(connection),
                          ),
                        ),
                    ],
                  ),
                ),
                if (inbox.needsSignIn)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'To connect again, type in the address of the application below.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                const Divider(height: 32),
              ],
              Text('Connect an application', style: theme.textTheme.titleMedium),
              const SizedBox(height: 12),
              TextField(
                controller: _address,
                enabled: !_busy,
                decoration: InputDecoration(
                  labelText: 'Address of the application, or its link',
                  hintText: 'documents.example.com/app',
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.search),
                    tooltip: 'Look up',
                    onPressed: _busy ? null : _lookUp,
                  ),
                ),
                keyboardType: TextInputType.url,
                autocorrect: false,
                onChanged: _addressChanged,
                onSubmitted: (_) => _lookUp(),
              ),
              const SizedBox(height: 12),
              if (_busy && _signingIn == null) const LinearProgressIndicator(),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
                ),
              if (_info != null) ..._found(theme, _info!),
            ],
          );
        },
      ),
    );
  }

  /// What to do with the application that answered.
  List<Widget> _found(ThemeData theme, InboxInfo info) {
    final name = info.application.isEmpty ? 'An application' : info.application;
    final known = widget.inbox.connections.any((c) => c.endpoint == _endpoint);
    return [
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(Icons.check_circle, color: theme.colorScheme.primary),
        title: Text('$name answers'),
        subtitle: Text(
          known
              ? '${_endpoint!.host} · connected already, connecting again replaces the access'
              : _endpoint!.host,
        ),
      ),
      const SizedBox(height: 8),
      if (_signingIn != null) ...[
        const LinearProgressIndicator(),
        const SizedBox(height: 8),
        const Text('Sign in in the browser that has opened, then come back.'),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(onPressed: _giveUp, child: const Text('Give up')),
        ),
      ] else if (_tokenFromLink) ...[
        const Text('The link brings an access along.'),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: _busy ? null : _withToken,
          icon: const Icon(Icons.link),
          label: const Text('Connect'),
        ),
      ] else ...[
        if (info.offersSignIn) ...[
          FilledButton.icon(
            onPressed: _busy ? null : _signIn,
            icon: const Icon(Icons.login),
            label: const Text('Sign in'),
          ),
          const SizedBox(height: 16),
          Text('Or use an access token created in the application:', style: theme.textTheme.bodySmall),
          const SizedBox(height: 8),
        ] else ...[
          Text(
            'This application takes access tokens only. Create one in the application with the '
            'permission to hand in scans.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
        ],
        TextField(
          controller: _token,
          enabled: !_busy,
          decoration: const InputDecoration(
            labelText: 'Access token',
            hintText: 'tlpat_…',
            border: OutlineInputBorder(),
          ),
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          onSubmitted: (_) => _withToken(),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.tonalIcon(
            onPressed: _busy ? null : _withToken,
            icon: const Icon(Icons.key),
            label: const Text('Connect with token'),
          ),
        ),
      ],
    ];
  }
}
