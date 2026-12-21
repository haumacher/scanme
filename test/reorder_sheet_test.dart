import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scanme/scan/page_order.dart';
import 'package:scanme/scan/scanned_page.dart';
import 'package:scanme/ui/reorder_sheet.dart';

import 'home_page_support.dart';

/// The grid of the small pictures.
final _grid = find.byType(GridView);

/// Opens the sheet on a phone held upright for a document of [count] pages, from the page with
/// the number [from]. The picture of the page with the number n is 20 + n dots wide. Answers
/// those widths in the order of the document, which follows every move.
Future<List<int>> _open(WidgetTester tester, {required int count, required int from}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(400, 800);
  addTearDown(tester.view.reset);
  final widths = [for (var n = 1; n <= count; n++) 20 + n];
  final pages = [for (final width in widths) ScannedPage(pictureOf(width))];
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showReorderSheet(
              context,
              pages: pages,
              marked: pages[from - 1],
              onMove: (from, to) {
                movePage(pages, from, to);
                movePage(widths, from, to);
              },
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return widths;
}

/// How far the grid is scrolled.
double _scrolled(WidgetTester tester) => tester
    .state<ScrollableState>(find.descendant(of: _grid, matching: find.byType(Scrollable)))
    .position
    .pixels;

/// The lines that show where a dragged page lands.
Finder _landingLines(WidgetTester tester) {
  final primary = Theme.of(tester.element(_grid)).colorScheme.primary;
  return find.descendant(
    of: _grid,
    matching: find.byWidgetPredicate((widget) {
      final decoration = widget is DecoratedBox ? widget.decoration : null;
      return decoration is BoxDecoration && decoration.color == primary;
    }),
  );
}

void main() {
  testWidgets('a finger drags a page after a long press, and a line shows where it lands', (tester) async {
    final widths = await _open(tester, count: 5, from: 3);
    expect(pictureWidths(tester, _grid), [21, 22, 23, 24, 25]);

    final finger = await tester.startGesture(tester.getCenter(smallPage(tester, 22)));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
    await finger.moveBy(const Offset(10, 10));
    await tester.pump();
    expect(_landingLines(tester), findsNothing);
    final target = tester.getRect(smallPage(tester, 24));
    await finger.moveTo(target.center);
    await tester.pump();
    // The page comes from the front: it lands behind the one it is held over.
    expect(_landingLines(tester), findsOneWidget);
    expect(tester.getRect(_landingLines(tester)).left, greaterThan(target.right));
    await finger.up();
    await tester.pumpAndSettle();

    expect(widths, [21, 23, 24, 22, 25]);
    expect(pictureWidths(tester, _grid), widths);
    expect(_landingLines(tester), findsNothing);
    expect(find.text('Reorder'), findsOneWidget);
  });

  testWidgets('a mouse drags a page at once, and the mark stays with the page that is moved', (tester) async {
    final widths = await _open(tester, count: 5, from: 3);
    expect(numberOfMarked(tester), '3');

    final mouse = await tester.startGesture(
      tester.getCenter(smallPage(tester, 23)),
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(-10, -10));
    await tester.pump();
    final target = tester.getRect(smallPage(tester, 21));
    await mouse.moveTo(target.center);
    await tester.pump();
    // The page comes from behind: it lands before the one it is held over.
    expect(tester.getRect(_landingLines(tester)).right, lessThan(target.left));
    await mouse.up();
    await tester.pumpAndSettle();

    expect(widths, [23, 21, 22, 24, 25]);
    expect(numberOfMarked(tester), '1');
    expect(pictureWidths(tester, markedPage(tester)), [23]);
  });

  testWidgets('a page that is dropped on itself or beside the pages stays where it is', (tester) async {
    final widths = await _open(tester, count: 5, from: 3);

    final finger = await tester.startGesture(tester.getCenter(smallPage(tester, 22)));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
    await finger.moveBy(const Offset(10, 10));
    await tester.pump();
    await finger.up();
    await tester.pumpAndSettle();
    expect(widths, [21, 22, 23, 24, 25]);

    final again = await tester.startGesture(tester.getCenter(smallPage(tester, 22)));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
    await again.moveTo(tester.getRect(_grid).bottomRight - const Offset(20, 20));
    await tester.pump();
    await again.up();
    await tester.pumpAndSettle();
    expect(widths, [21, 22, 23, 24, 25]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows the marked page when it opens, also far down in a long document', (tester) async {
    await _open(tester, count: 60, from: 40);

    expect(_scrolled(tester), greaterThan(1000));
    expect(numberOfMarked(tester), '40');
    final marked = tester.getRect(markedPage(tester));
    final grid = tester.getRect(_grid);
    expect(marked.top, greaterThanOrEqualTo(grid.top));
    expect(marked.bottom, lessThanOrEqualTo(grid.bottom));
  });

  testWidgets('a finger that does not rest scrolls the grid and moves no page', (tester) async {
    final widths = await _open(tester, count: 60, from: 1);
    expect(_scrolled(tester), 0);

    await tester.drag(smallPage(tester, 24), const Offset(0, -300));
    await tester.pumpAndSettle();

    expect(_scrolled(tester), greaterThan(200));
    expect(widths, [for (var n = 1; n <= 60; n++) 20 + n]);
  });

  testWidgets('a page held at the rim of the grid makes the grid move on', (tester) async {
    final widths = await _open(tester, count: 60, from: 1);

    final finger = await tester.startGesture(tester.getCenter(smallPage(tester, 21)));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
    await finger.moveBy(const Offset(10, 10));
    await tester.pump();
    await finger.moveTo(tester.getRect(_grid).bottomLeft + const Offset(60, -10));
    for (var n = 0; n < 60; n++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    // So far that the page it came from is no longer built.
    expect(_scrolled(tester), greaterThan(1000));
    expect(smallPage(tester, 21), findsOneWidget, reason: 'only the one under the finger');

    // Away from the rim the grid comes to rest, and the page lands where the finger is then.
    await finger.moveBy(const Offset(0, -100));
    await tester.pumpAndSettle();
    final rest = _scrolled(tester);
    await finger.moveBy(const Offset(1, 1));
    await tester.pump();
    expect(_landingLines(tester), findsOneWidget);
    await finger.up();
    await tester.pumpAndSettle();
    expect(_scrolled(tester), rest);
    expect(widths.first, 22);
    expect(widths.indexOf(21), greaterThan(8));
    expect(tester.takeException(), isNull);
  });
}
