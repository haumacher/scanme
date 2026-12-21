import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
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

  group('A page that comes in', () {
    testWidgets(
      'is shown at the top of what is visible, after Scan, after Page and with every page of a run',
      (tester) async {
        final scanner = FakeScanner.onRequest();
        await pumpHomePage(tester, size: _portrait, scanners: [scanner]);

        await tester.tap(find.text('Scan'));
        await scanPages(tester, scanner, [21]);
        expect(_topInList(tester, 1), moreOrLessEquals(0, epsilon: 1));

        // Each page is higher than the window, so that the next one is far below.
        await tester.tap(find.text('Page'));
        await scanPages(tester, scanner, [22]);
        expect(pictureWidths(tester, _list), contains(22));
        expect(_topInList(tester, 2), moreOrLessEquals(0, epsilon: 1));

        // A run of six: the list ends at the last one, which the list had not built before.
        await tester.tap(find.text('Page'));
        await scanPages(tester, scanner, [23, 24, 25, 26, 27, 28]);
        expect(find.text('Page 3'), findsNothing);
        expect(pictureWidths(tester, _list).last, 28);
        expect(_topInList(tester, 8), moreOrLessEquals(0, epsilon: 1));
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Scan again', () {
    /// A document of three pages in a window that shows them all, and its scanner.
    Future<FakeScanner> threePages(WidgetTester tester) async {
      final scanner = FakeScanner.onRequest();
      await pumpHomePage(tester, size: const Size(400, 3000), scanners: [scanner]);
      await tester.tap(find.text('Scan'));
      await scanPages(tester, scanner, [21, 22, 23]);
      expect(pictureWidths(tester, _list), [21, 22, 23]);
      return scanner;
    }

    testWidgets('puts the new page in the place of the old one, which stays until then', (tester) async {
      final scanner = await threePages(tester);

      await _chooseOfPage(tester, 1, 'Scan again');
      await tester.pump();
      expect(find.text('Cancel'), findsOneWidget);
      expect(pictureWidths(tester, _list), [21, 22, 23]);

      // While the scan runs, no page is scanned again, moved or removed.
      await tester.tap(_ofPage(2, find.byTooltip('More')));
      await tester.pump(const Duration(milliseconds: 500));
      for (final entry in tester.widgetList<MenuItemButton>(find.byType(MenuItemButton))) {
        expect(entry.onPressed, isNull);
      }
      expect(
        tester
            .widget<IconButton>(_ofPage(2, find.widgetWithIcon(IconButton, Icons.delete_outline)))
            .onPressed,
        isNull,
      );
      await tester.tap(_ofPage(2, find.byTooltip('More')));
      await tester.pump(const Duration(milliseconds: 500));

      await scanPages(tester, scanner, [24]);
      expect(pictureWidths(tester, _list), [24, 22, 23]);
      expect(find.text('Page 4'), findsNothing);
    });

    testWidgets('leaves the document as it was when the scan is cancelled or fails', (tester) async {
      final scanner = await threePages(tester);

      await _chooseOfPage(tester, 1, 'Scan again');
      await tester.pump();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(pictureWidths(tester, _list), [21, 22, 23]);

      await _chooseOfPage(tester, 1, 'Scan again');
      scanner.fail('The scanner is off');
      await waitForScan(tester);
      expect(find.text('The scanner is off'), findsOneWidget);
      expect(pictureWidths(tester, _list), [21, 22, 23]);
    });

    testWidgets('puts the pages of a run in the place of the page and right behind it', (tester) async {
      final scanner = await threePages(tester);

      await _chooseOfPage(tester, 2, 'Scan again');
      await scanPages(tester, scanner, [24, 25]);
      expect(pictureWidths(tester, _list), [21, 24, 25, 23]);
      expect(find.text('Page 4'), findsOneWidget);
    });
  });

  testWidgets('Reorder marks the page it was opened from, moves a page that is dragged, and shows the marked '
      'page in the list afterwards', (tester) async {
    final scanner = FakeScanner.onRequest();
    await pumpHomePage(tester, size: _portrait, scanners: [scanner]);
    await tester.tap(find.text('Scan'));
    await scanPages(tester, scanner, [21, 22, 23, 24, 25]);
    // The list shows the last page; back to the third.
    await tester.scrollUntilVisible(
      find.text('Page 3'),
      -200,
      scrollable: find.descendant(of: _list, matching: find.byType(Scrollable)),
    );
    await tester.ensureVisible(find.text('Page 3'));
    await tester.pumpAndSettle();

    await _chooseOfPage(tester, 3, 'Reorder…');
    await tester.pumpAndSettle();
    final grid = find.byType(GridView);
    expect(pictureWidths(tester, grid), [21, 22, 23, 24, 25]);
    expect(pictureWidths(tester, markedPage(tester)), [23]);
    expect(numberOfMarked(tester), '3');

    // A finger: the page comes along after a long press.
    final finger = await tester.startGesture(tester.getCenter(smallPage(tester, 25)));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
    await finger.moveBy(const Offset(-20, -20));
    await tester.pump();
    await finger.moveTo(tester.getCenter(smallPage(tester, 21)));
    await tester.pump();
    await finger.up();
    await tester.pumpAndSettle();

    // The sheet is still open, the numbers count anew, and the mark went along with its page.
    expect(pictureWidths(tester, grid), [25, 21, 22, 23, 24]);
    expect(
      tester
          .widgetList<Text>(find.descendant(of: grid, matching: find.byType(Text)))
          .map((text) => text.data),
      ['1', '2', '3', '4', '5'],
    );
    expect(pictureWidths(tester, markedPage(tester)), [23]);
    expect(numberOfMarked(tester), '4');

    await tester.tap(find.widgetWithText(FilledButton, 'Done'));
    await tester.pumpAndSettle();
    expect(grid, findsNothing);
    expect(_topInList(tester, 4), moreOrLessEquals(0, epsilon: 1));
    expect(pictureWidths(tester, _ofPage(4, find.byType(Card))), [23]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a page dragged behind with the mouse, turned and scanned again while it is turned once more '
      'keeps its place', (tester) async {
    final scanner = FakeScanner.onRequest();
    await pumpHomePage(tester, size: const Size(400, 3000), scanners: [scanner]);
    await tester.tap(find.text('Scan'));
    await scanPages(tester, scanner, [21, 22, 23]);

    // A page that lies has another height: what follows it stands elsewhere.
    await tester.tap(_ofPage(2, find.byTooltip('Turn left')));
    await tester.pumpAndSettle();

    await _chooseOfPage(tester, 2, 'Reorder…');
    await tester.pumpAndSettle();
    final grid = find.byType(GridView);
    final mouse = await tester.startGesture(
      tester.getCenter(smallPage(tester, 21)),
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(10, 10));
    await tester.pump();
    await mouse.moveTo(tester.getCenter(smallPage(tester, 23)));
    await tester.pump();
    await mouse.up();
    await tester.pumpAndSettle();
    expect(pictureWidths(tester, grid), [22, 23, 21]);
    expect(numberOfMarked(tester), '1');
    // Onto itself: nothing moves.
    final again = await tester.startGesture(
      tester.getCenter(smallPage(tester, 23)),
      kind: PointerDeviceKind.mouse,
    );
    await again.moveBy(const Offset(5, 5));
    await tester.pump();
    await again.up();
    await tester.pumpAndSettle();
    expect(pictureWidths(tester, grid), [22, 23, 21]);
    await tester.tap(find.widgetWithText(FilledButton, 'Done'));
    await tester.pumpAndSettle();
    expect(pictureWidths(tester, _list), [22, 23, 21]);

    // The last page is scanned again; while the scanner works, the user turns it and the one before.
    await _chooseOfPage(tester, 3, 'Scan again');
    await tester.tap(_ofPage(3, find.byTooltip('Turn right')));
    await tester.tap(_ofPage(2, find.byTooltip('Turn right')));
    await tester.pump();
    await scanPages(tester, scanner, [24, 25]);
    expect(pictureWidths(tester, _list), [22, 23, 24, 25]);

    await tester.tap(_ofPage(1, find.byTooltip('Remove this page')));
    await tester.pumpAndSettle();
    expect(pictureWidths(tester, _list), [23, 24, 25]);
    expect(find.text('Page 4'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('lets the welcome page and the text without a page scroll in a window too low for them', (
    tester,
  ) async {
    // A phone held crosswise: the welcome page is higher than what the app bar leaves.
    await pumpHomePage(tester, size: const Size(800, 300));
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Find scanners'));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Find scanners')).bottom, lessThanOrEqualTo(300));
    expect(tester.getRect(find.text('Find scanners')).top, greaterThan(56));

    await pumpHomePage(tester, size: const Size(800, 200), scanners: [FakeScanner()]);
    expect(tester.takeException(), isNull);
    expect(find.text('Put the paper in place and press Scan.'), findsOneWidget);
  });
}

/// The list of the pages of the document.
final _list = find.byType(ListView);

/// What of [matching] belongs to the page with a number in the list of pages.
Finder _ofPage(int number, Finder matching) => find.descendant(
  of: find.ancestor(of: find.text('Page $number'), matching: find.byType(Column)).first,
  matching: matching,
);

/// How far below the place where the first page of the list starts at rest the page with a
/// number starts.
double _topInList(WidgetTester tester, int number) =>
    tester.getTopLeft(_ofPage(number, find.byType(Row))).dy - tester.getTopLeft(_list).dy - 4;

/// Chooses an entry of the menu "More" of the page with a number, and gives the menu the time
/// to close.
Future<void> _chooseOfPage(WidgetTester tester, int number, String entry) async {
  await tester.tap(_ofPage(number, find.byTooltip('More')));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(MenuItemButton, entry));
  // Not until everything stands still: a scan that runs shows that it does.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}
