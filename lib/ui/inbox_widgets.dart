import 'dart:async';
import 'dart:typed_data';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';

import '../inbox/connect_link.dart';
import '../inbox/inbox_client.dart';
import 'connect_page.dart';
import 'inbox_controller.dart';
import 'send_dialog.dart';

/// Opens the page that shows the connected applications and connects a further one, starting
/// from a connect [link] if ScanMe was opened with one.
Future<void> openConnections(BuildContext context, InboxController inbox, {String? link}) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ConnectPage(inbox: inbox, link: link),
      ),
    );

/// Calls [onLink] with every connect link (`scanme://connect?...`) the program is opened with,
/// the one that started it included.
///
/// Answers `null` where the system hands no links to the program.
StreamSubscription<String>? listenForConnectLinks(void Function(String link) onLink) {
  try {
    return AppLinks().stringLinkStream.listen((link) {
      if (ConnectLink.looksLikeOne(link)) {
        onLink(link);
      }
    }, onError: (Object error) => debugPrint('Listening for links failed: $error'));
  } on Exception catch (error) {
    // Without links the address can still be typed in.
    debugPrint('Listening for links failed: $error');
    return null;
  }
}

/// Hands the [pages] in to the active application, asking where to and showing how far the
/// sending is. Leads to connecting an application first if there is none.
///
/// Answers a line that says what the application made of the scan, or `null` if nothing was
/// handed in.
Future<String?> sendPages(BuildContext context, InboxController inbox, List<Uint8List> pages) async {
  if (inbox.active == null) {
    await openConnections(context, inbox);
    return null;
  }
  final done = await showDialog<Submission>(
    context: context,
    barrierDismissible: false,
    builder: (_) => SendDialog(inbox: inbox, pages: List.of(pages)),
  );
  if (done == null) {
    return null;
  }
  final labels = [
    for (final result in done.results)
      if (result.label.isNotEmpty) result.label,
  ];
  final application = inbox.active?.application ?? '';
  final where = application.isEmpty ? '' : ' to $application';
  return labels.isEmpty ? 'Handed in$where.' : 'Handed in$where: ${labels.join(', ')}';
}

/// The button of the app bar that shows whether an application is connected, and leads to the
/// connections.
class InboxButton extends StatelessWidget {
  const InboxButton({super.key, required this.inbox});

  final InboxController inbox;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: inbox,
    builder: (context, _) {
      final connection = inbox.active;
      final problem = connection == null ? null : inbox.problem;
      return IconButton(
        onPressed: () => openConnections(context, inbox),
        tooltip: connection == null
            ? 'Connect an application'
            : problem ?? 'Connected to ${connection.application}',
        icon: Icon(
          connection == null
              ? Icons.cloud_off_outlined
              : problem != null
              ? Icons.cloud_off
              : Icons.cloud_done_outlined,
          color: problem != null ? Theme.of(context).colorScheme.error : null,
        ),
      );
    },
  );
}

/// Shows the scan an application asked for while it runs, and how the last one ended. Takes no
/// room when there is nothing to show.
class JobBanner extends StatelessWidget {
  const JobBanner({super.key, required this.inbox});

  final InboxController inbox;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: inbox,
    builder: (context, _) {
      final job = inbox.job;
      final message = inbox.jobMessage;
      if (job != null) {
        return Card(
          child: ListTile(
            leading: const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 3)),
            title: Text('Scanning for ${job.application.isEmpty ? 'the application' : job.application}'),
            subtitle: Text(
              job.sending
                  ? '${job.scanner} · handing in, ${job.sent} of ${job.pages} pages are there'
                  : '${job.scanner} · ${job.pages} ${job.pages == 1 ? 'page' : 'pages'} so far',
            ),
            trailing: job.sending
                ? null
                : IconButton(
                    onPressed: inbox.cancelJob,
                    icon: const Icon(Icons.stop),
                    tooltip: 'Cancel the scan',
                  ),
          ),
        );
      }
      if (message != null) {
        return Card(
          child: ListTile(
            leading: const Icon(Icons.assignment_turned_in_outlined),
            title: Text(message),
            trailing: IconButton(
              onPressed: inbox.dismissJobMessage,
              icon: const Icon(Icons.close),
              tooltip: 'Close',
            ),
          ),
        );
      }
      return const SizedBox.shrink();
    },
  );
}
