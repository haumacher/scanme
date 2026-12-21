import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_page_support.dart';

/// A phone held upright.
const _portrait = Size(400, 800);

/// The block of icon and text that holds [text].
Finder _blockOf(String text) => find.ancestor(of: find.text(text), matching: find.byType(Column)).first;

void main() {
  const put = 'Put the paper in place and press Scan.';

  testWidgets('centers the text shown without a page in the window', (tester) async {
    await pumpHomePage(tester, size: _portrait, scanners: [FakeScanner()], statusBar: 24);

    // The tile of the scanner stands above; the text would sit lower by half of it otherwise.
    expect(find.byType(ListTile), findsOneWidget);
    expect(tester.getCenter(_blockOf(put)).dy, moreOrLessEquals(400, epsilon: 1));
    expect(tester.getCenter(_blockOf(put)).dx, moreOrLessEquals(200, epsilon: 1));
  });

  testWidgets('centers the welcome page in the window', (tester) async {
    await pumpHomePage(tester, size: _portrait, statusBar: 24);

    expect(find.byType(ListTile), findsNothing);
    expect(tester.getCenter(_blockOf('Welcome to ScanMe')).dy, moreOrLessEquals(400, epsilon: 1));
  });

  testWidgets('centers the progress of the first scan in the window', (tester) async {
    // A scan that takes its time.
    final scan = StreamController<Uint8List>();
    addTearDown(scan.close);
    await pumpHomePage(
      tester,
      size: _portrait,
      scanners: [FakeScanner(onScan: () => scan.stream)],
    );

    await tester.tap(find.text('Scan'));
    await tester.pump();

    expect(find.text(put), findsNothing);
    expect(tester.getCenter(_blockOf('Scanning…')).dy, moreOrLessEquals(400, epsilon: 1));
  });

  testWidgets('keeps the text in the middle of the window below an error', (tester) async {
    Stream<Uint8List> fail() async* {
      throw 'The scanner is off';
    }

    final scanner = FakeScanner(onScan: fail);
    await pumpHomePage(tester, size: _portrait, scanners: [scanner]);
    final before = tester.getCenter(_blockOf(put)).dy;

    await tester.tap(find.text('Scan'));
    // The scan has failed by now; the page shows it.
    await tester.pump();

    expect(find.text('The scanner is off'), findsOneWidget);
    expect(tester.getCenter(_blockOf(put)).dy, before);
    expect(before, moreOrLessEquals(400, epsilon: 1));
  });

  testWidgets('keeps the text below the scanner in a low window', (tester) async {
    // So low that the text cannot stand in the middle: the tile of the scanner reaches there.
    const window = Size(800, 360);
    await pumpHomePage(tester, size: window, scanners: [FakeScanner()]);

    final tile = tester.getRect(find.byType(ListTile));
    final block = tester.getRect(_blockOf(put));
    expect(tile.bottom, greaterThan(window.height / 2 - block.height / 2));
    expect(block.top, greaterThanOrEqualTo(tile.bottom));
    expect(block.bottom, lessThanOrEqualTo(window.height));
    // Centered in what is left below the tile, apart from the gap under it.
    expect(block.center.dy, moreOrLessEquals((tile.bottom + 4 + window.height) / 2, epsilon: 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('centers the text in a wide window with system bars, and follows the window when it changes', (
    tester,
  ) async {
    await pumpHomePage(tester, size: const Size(1000, 900), scanners: [FakeScanner()], statusBar: 40);
    tester.view.padding = const FakeViewPadding(top: 40, bottom: 48);
    await tester.pump();
    expect(tester.getCenter(_blockOf(put)).dy, moreOrLessEquals(450, epsilon: 1));
    expect(tester.getCenter(_blockOf(put)).dx, moreOrLessEquals(500, epsilon: 1));

    // Turned: the window is another one, the block follows.
    tester.view.physicalSize = const Size(420, 700);
    await tester.pump();
    expect(tester.getCenter(_blockOf(put)).dy, moreOrLessEquals(350, epsilon: 1));
    expect(tester.getCenter(_blockOf(put)).dx, moreOrLessEquals(210, epsilon: 1));
    expect(tester.takeException(), isNull);
  });

  group('The settings', () {
    testWidgets('are a menu of the app bar that opens the scanners', (tester) async {
      await pumpHomePage(tester, size: _portrait, scanners: [FakeScanner()]);
      expect(find.text('Scanners'), findsNothing);

      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(MenuItemButton, 'Scanners'), findsOneWidget);
      expect(find.widgetWithText(MenuItemButton, 'Destinations'), findsOneWidget);
      expect(find.byType(MenuItemButton), findsNWidgets(2));

      await tester.tap(find.text('Scanners'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Scanners'), findsOneWidget);
      expect(find.text('Add scanner'), findsOneWidget);
    });

    testWidgets('are a menu of the app bar that opens the destinations', (tester) async {
      await pumpHomePage(tester, size: _portrait, scanners: [FakeScanner()]);

      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Destinations'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(AppBar, 'Destinations'), findsOneWidget);
      expect(find.text('Add destination'), findsOneWidget);
    });

    testWidgets('are there before a scanner is set up', (tester) async {
      await pumpHomePage(tester, size: _portrait);

      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      expect(find.byType(MenuItemButton), findsNWidgets(2));
      // The welcome page keeps its own way to the scanners.
      expect(find.text('Find scanners'), findsOneWidget);
    });
  });

  testWidgets('the menu of the scanner lists the scanner profiles only', (tester) async {
    final scanners = [FakeScanner(name: 'Letters'), FakeScanner(name: 'Photos')];
    final store = await pumpHomePage(tester, size: _portrait, scanners: scanners);

    await tester.tap(find.byType(ListTile));
    await tester.pumpAndSettle();

    expect(find.byType(MenuItemButton), findsNWidgets(2));
    expect(find.widgetWithText(MenuItemButton, 'Letters'), findsOneWidget);
    expect(find.widgetWithText(MenuItemButton, 'Photos'), findsOneWidget);
    expect(find.textContaining('Set up'), findsNothing);
    expect(find.byType(Divider), findsNothing);

    await tester.tap(find.widgetWithText(MenuItemButton, 'Photos'));
    await tester.pumpAndSettle();
    expect(store.selected?.name, 'Photos');
  });

  testWidgets('a link ScanMe is opened with twice leaves one destination, with the new password', (
    tester,
  ) async {
    await pumpHomePage(tester, size: const Size(600, 1600), scanners: [FakeScanner()]);

    await openWithLink(tester, 'davs://scanner:made-up-1@dav.example.com/inbox/#Documents');
    expect(find.text('Set up destination'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    await openWithLink(tester, 'davs://scanner:made-up-2@dav.example.com/inbox/#Documents');
    expect(find.textContaining('The code is for Documents'), findsOneWidget);
    final password = find.widgetWithText(TextField, 'Password (optional)');
    expect(tester.widget<TextField>(password).controller!.text, 'made-up-2');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Destinations'));
    await tester.pumpAndSettle();
    expect(find.textContaining('dav.example.com/inbox'), findsOneWidget);
  });
}
