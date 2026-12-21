import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scanme/destination/destination.dart';
import 'package:scanme/destination/destination_store.dart';
import 'package:scanme/output/scan_files.dart';
import 'package:scanme/ui/destination_edit_page.dart';
import 'package:scanme/ui/destinations_page.dart';

import 'destination_test.dart' show MemoryStore;

/// A device without network: no server can be reached.
class _NoNetwork extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _UnreachableClient();
}

class _UnreachableClient implements HttpClient {
  @override
  void close({bool force = false}) {}

  @override
  Object? noSuchMethod(Invocation invocation) => throw const SocketException('No network in a test');
}

/// The field of the settings page with that label.
Finder _field(String label) => find.widgetWithText(TextField, label);

String _textOf(WidgetTester tester, String label) => tester.widget<TextField>(_field(label)).controller!.text;

/// Shows the destinations of a store that keeps what it is given for the test.
Future<DestinationStore> _pumpDestinations(
  WidgetTester tester,
  MemoryStore settings,
  MemoryStore secrets,
) async {
  // High enough that the whole settings page is built.
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(600, 1600);
  addTearDown(tester.view.reset);

  final store = DestinationStore(settings, secrets);
  await store.load();
  await tester.pumpWidget(MaterialApp(home: DestinationsPage(store: store)));
  return store;
}

/// Opens ScanMe with a connect link, as another program does, up to the settings page.
Future<void> _open(WidgetTester tester, DestinationStore store, String link) async {
  setUpDestinationFromLink(tester.element(find.byType(DestinationsPage)), store, link);
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester) async {
  await tester.tap(find.text('Save'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a connect link sets a destination up, and a later one for the same folder and user '
      'brings it up to date', (tester) async {
    final settings = MemoryStore();
    final secrets = MemoryStore();
    final store = await _pumpDestinations(tester, settings, secrets);

    await _open(tester, store, 'davs://scanner:made-up-1@dav.example.com/inbox/#Documents');
    expect(find.text('Set up destination'), findsOneWidget);
    expect(_textOf(tester, 'Name (optional)'), 'Documents');
    expect(_textOf(tester, 'Address of the folder'), 'https://dav.example.com/inbox/');
    expect(_textOf(tester, 'User name (optional)'), 'scanner');
    await _save(tester);

    final first = store.destinations.single;
    expect((first.name, first.kind, first['password']), ('Documents', 'webdav', 'made-up-1'));

    // The user gives it a name of their own, and has pictures sent under another name.
    await tester.tap(find.text('Documents'));
    await tester.pumpAndSettle();
    await tester.enterText(_field('Name (optional)'), 'Tax office');
    await tester.tap(find.text('A picture per page'));
    await tester.enterText(find.widgetWithText(TextField, 'Scan_{date}_{time}'), 'Tax_{date}');
    await _save(tester);
    expect(store.destinations.single.name, 'Tax office');

    // A new code of the same folder, written without the slash at its end, with a new password
    // and the name the application gives the folder.
    await _open(tester, store, 'davs://scanner:made-up-2@dav.example.com/inbox#Documents');
    expect(find.text('Destination'), findsOneWidget);
    expect(find.text('Set up destination'), findsNothing);
    expect(find.textContaining('The code is for Tax office'), findsOneWidget);
    expect(_textOf(tester, 'Name (optional)'), 'Tax office');
    expect(_textOf(tester, 'Password (optional)'), 'made-up-2');
    // Nothing is kept before the user has looked at it.
    expect(store.destinations.single['password'], 'made-up-1');
    await _save(tester);

    final kept = store.destinations.single;
    expect((kept.id, kept.name, kept['password']), (first.id, 'Tax office', 'made-up-2'));
    expect((kept.format, kept.namePattern), (OutputFormat.jpeg, 'Tax_{date}'));
    expect(kept['url'], 'https://dav.example.com/inbox');

    // That is what the next start of ScanMe reads.
    final again = DestinationStore(settings, secrets);
    await again.load();
    final read = again.destinations.single;
    expect((read.id, read.name, read['password']), (first.id, 'Tax office', 'made-up-2'));
  });

  testWidgets('a connect link for another user or another folder adds a destination', (tester) async {
    final store = await _pumpDestinations(tester, MemoryStore(), MemoryStore());
    for (final link in [
      'davs://scanner:made-up-1@dav.example.com/inbox/#Documents',
      'davs://other:made-up-2@dav.example.com/inbox/#Documents',
      'davs://scanner:made-up-3@dav.example.com/archive/#Documents',
    ]) {
      await _open(tester, store, link);
      expect(find.text('Set up destination'), findsOneWidget);
      await _save(tester);
      // No two destinations are made within the same microsecond outside of a test.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
    }
    expect(store.destinations.map((each) => each.id).toSet(), hasLength(3));
    expect(store.destinations.map((each) => each['password']), ['made-up-1', 'made-up-2', 'made-up-3']);
  });

  testWidgets('a connect link that is given up leaves the destination it is for as it was', (tester) async {
    final store = await _pumpDestinations(tester, MemoryStore(), MemoryStore());
    await _open(tester, store, 'davs://scanner:made-up-1@dav.example.com/inbox/#Documents');
    await _save(tester);

    await _open(tester, store, 'davs://scanner:made-up-2@dav.example.com/inbox/#Documents');
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(store.destinations.single['password'], 'made-up-1');
  });

  testWidgets('the text of a code pasted where a destination is added brings the one up to date it is '
      'for, of two in the same folder', (tester) async {
    final store = await _pumpDestinations(tester, MemoryStore(), MemoryStore());
    for (final link in [
      'davs://scanner:made-up-1@dav.example.com/inbox/#First',
      'davs://other:made-up-2@dav.example.com/inbox/#Second',
    ]) {
      await _open(tester, store, link);
      await _save(tester);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
    }
    final ids = [for (final each in store.destinations) each.id];

    await tester.tap(find.text('Add destination'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('WebDAV'));
    await tester.pumpAndSettle();
    expect(find.text('Set up destination'), findsOneWidget);
    await tester.enterText(
      _field('Address of the folder'),
      'davs://other:made-up-3@DAV.example.com:443/inbox#Renamed',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('The code is for Second'), findsOneWidget);
    await _save(tester);

    expect([for (final each in store.destinations) each.id], ids);
    expect(
      [for (final each in store.destinations) (each.name, each['user'], each['password'])],
      [('First', 'scanner', 'made-up-1'), ('Second', 'other', 'made-up-3')],
    );

    // The same code once more, into the page of the destination itself: nothing is added.
    await tester.tap(find.text('Second'));
    await tester.pumpAndSettle();
    await tester.enterText(
      _field('Address of the folder'),
      'davs://other:made-up-4@dav.example.com/inbox/#Renamed',
    );
    await tester.pumpAndSettle();
    await _save(tester);
    expect(store.destinations, hasLength(2));
    expect(store.destinations.last.name, 'Second');
    expect(store.destinations.last['password'], 'made-up-4');
  });

  group('The settings page of a WebDAV destination', () {
    Future<void> pump(WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(600, 1600);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const MaterialApp(
          home: DestinationEditPage(
            destination: Destination(id: 'd', name: '', kind: 'webdav'),
            isNew: true,
          ),
        ),
      );
    }

    testWidgets('has no card and no button for a QR code', (tester) async {
      await pump(tester);

      expect(find.byType(Card), findsNothing);
      expect(find.byIcon(Icons.qr_code_scanner), findsNothing);
      expect(find.textContaining('QR code'), findsNothing);
      expect(find.textContaining('The text of a connect code can be pasted here as well.'), findsOneWidget);
    });

    testWidgets('fills the settings in from the text of a code pasted into the address', (tester) async {
      await pump(tester);

      await tester.enterText(
        _field('Address of the folder'),
        'davs://scanner:made-up-1@dav.example.com/inbox/#Documents',
      );
      await tester.pumpAndSettle();

      expect(_textOf(tester, 'Address of the folder'), 'https://dav.example.com/inbox/');
      expect(_textOf(tester, 'User name (optional)'), 'scanner');
      expect(_textOf(tester, 'Password (optional)'), 'made-up-1');
      expect(_textOf(tester, 'Name (optional)'), 'Documents');
      expect(find.textContaining('The settings are filled in from the code.'), findsOneWidget);
    });

    testWidgets('takes a code that is typed once it is confirmed, not before', (tester) async {
      await pump(tester);
      const link = 'davs://scanner:made-up-1@dav.example.com/inbox/';

      // Letter by letter, as a keyboard does.
      for (var length = 1; length <= link.length; length++) {
        await tester.enterText(_field('Address of the folder'), link.substring(0, length));
      }
      await tester.pumpAndSettle();
      expect(_textOf(tester, 'Address of the folder'), link);

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(_textOf(tester, 'Address of the folder'), 'https://dav.example.com/inbox/');
      expect(_textOf(tester, 'Password (optional)'), 'made-up-1');
    });

    testWidgets('says why a code cannot be used, and does not keep it in the field', (tester) async {
      await pump(tester);

      final before = HttpOverrides.current;
      HttpOverrides.global = _NoNetwork();
      addTearDown(() => HttpOverrides.global = before);

      // The code of Nextcloud asks the server, which cannot be reached.
      await tester.enterText(
        _field('Address of the folder'),
        'nc://login/user:scanner&password:made-up-1&server:https://dav.example.com',
      );
      await tester.pumpAndSettle();

      expect(_textOf(tester, 'Address of the folder'), isEmpty);
      expect(find.text('The server cannot be reached. Check the address and the network.'), findsOneWidget);
      expect(find.textContaining('made-up-1'), findsNothing);
    });
  });
}
