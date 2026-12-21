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
}
