import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scanme/output/jpeg_info.dart';
import 'package:scanme/profile/profile_store.dart';
import 'package:scanme/profile/scan_profile.dart';
import 'package:scanme/scan/scanner.dart';
import 'package:scanme/storage/app_stores.dart';
import 'package:scanme/ui/home_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A scanner of a test: it scans what the test says.
class FakeScanner implements Scanner {
  FakeScanner({this.name = 'Test scanner', Stream<Uint8List> Function()? onScan})
    : _onScan = onScan ?? Stream<Uint8List>.empty;

  /// A scanner whose runs deliver a page when the test asks for it, with [deliver], and go on
  /// until [finish] or [fail].
  FakeScanner.onRequest({this.name = 'Test scanner'}) : _onScan = null;

  final Stream<Uint8List> Function()? _onScan;

  /// The run that goes on, of a scanner that delivers on request.
  StreamController<Uint8List>? _run;

  @override
  final String name;

  @override
  String get kind => 'Test';

  @override
  Map<String, Object?> toJson() => {'kind': 'test', 'name': name};

  @override
  Stream<Uint8List> scan(ScanOptions options) =>
      _onScan?.call() ?? (_run = StreamController<Uint8List>()).stream;

  /// Lets the run that goes on deliver a page.
  void deliver(Uint8List picture) => _run!.add(picture);

  /// Ends the run that goes on.
  void finish() => _run!.close();

  /// Lets the run that goes on fail.
  void fail(Object error) => _run!.addError(error);
}

/// A picture of a page as a scanner delivers it: a JPEG of one color, 40 dots high. Tests tell
/// pages apart by the [width] of their pictures, see [pictureWidths].
Uint8List pictureOf(int width) =>
    img.encodeJpg(img.Image(width: width, height: 40)..clear(img.ColorRgb8(240, 240, 200 + width % 50)));

/// The widths in dots of the pictures of pages that are built [within] a part of the screen, in
/// the order they stand there.
List<int> pictureWidths(WidgetTester tester, Finder within) => [
  for (final image in tester.widgetList<Image>(find.descendant(of: within, matching: find.byType(Image))))
    JpegInfo.of(switch (image.image) {
      ResizeImage(:final MemoryImage imageProvider) => imageProvider.bytes,
      final MemoryImage memory => memory.bytes,
      final other => throw StateError('No picture of a page: $other'),
    })!.width,
];

/// The page that is marked in the sheet "Reorder", with its number: the one whose picture has a
/// frame in the primary color.
Finder markedPage(WidgetTester tester) {
  final primary = Theme.of(tester.element(find.byType(GridView))).colorScheme.primary;
  final frame = find.byWidgetPredicate((widget) {
    final decoration = widget is DecoratedBox ? widget.decoration : null;
    final border = decoration is BoxDecoration ? decoration.border : null;
    return border is Border && border.top.color == primary && border.top.width >= 2;
  });
  return find.ancestor(of: frame, matching: find.byType(Column)).first;
}

/// The number that stands below the page marked in the sheet "Reorder".
String? numberOfMarked(WidgetTester tester) =>
    tester.widget<Text>(find.descendant(of: markedPage(tester), matching: find.byType(Text))).data;

/// The small picture in the sheet "Reorder" of the page whose picture is [width] dots wide.
Finder smallPage(WidgetTester tester, int width) => find.byWidgetPredicate(
  (widget) =>
      widget is Image &&
      widget.image is ResizeImage &&
      JpegInfo.of(((widget.image as ResizeImage).imageProvider as MemoryImage).bytes)?.width == width,
);

/// Lets the run of [scanner] that goes on deliver a page for each of [widths] and end, and waits
/// until the home page has taken the pages in and stands still.
///
/// A page is made ready outside of the time of the test, so that pumping alone does not wait
/// for it.
Future<void> scanPages(WidgetTester tester, FakeScanner scanner, List<int> widths) async {
  for (final width in widths) {
    scanner.deliver(pictureOf(width));
  }
  scanner.finish();
  await waitForScan(tester);
}

/// Waits until the scan that runs on the home page is over and the page stands still.
Future<void> waitForScan(WidgetTester tester) async {
  await tester.pump();
  for (var n = 0; find.text('Cancel').evaluate().isNotEmpty; n++) {
    if (n > 2000) {
      fail('The scan does not end.');
    }
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

/// Shows the home page in a window of [size] logical pixels, with a profile for each of
/// [scanners]: without one it is the welcome page. [statusBar] is the height the system covers
/// at the top of the window.
///
/// The system is replaced as far as the page asks it: the settings are empty, the keyring keeps
/// what it is given for the test, and no link opens the application but one of [openWithLink].
Future<ProfileStore> pumpHomePage(
  WidgetTester tester, {
  required Size size,
  List<Scanner> scanners = const [],
  double statusBar = 0,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding(top: statusBar);
  addTearDown(tester.view.reset);

  await _replaceSystem(tester);

  final store = ProfileStore(await SharedPreferences.getInstance());
  var id = 0;
  for (final scanner in scanners) {
    store.save(ScanProfile(id: 'p${id++}', name: scanner.name, scanner: scanner));
  }
  if (store.profiles.isNotEmpty) {
    store.select(store.profiles.first);
  }
  await tester.pumpWidget(MaterialApp(home: HomePage(store: store)));
  // The destinations are read, which a pump alone does not wait for: reading them takes a turn
  // outside of the time of the test.
  await tester.runAsync(() async {});
  await tester.pump();
  return store;
}

/// Where the system hands over the links ScanMe is opened with, `null` while nobody listens.
MockStreamHandlerEventSink? _links;

/// Opens ScanMe with a link, as the system does for a QR code read by the camera app.
Future<void> openWithLink(WidgetTester tester, String link) async {
  _links!.success(link);
  await tester.pumpAndSettle();
}

Future<void> _replaceSystem(WidgetTester tester) async {
  final messenger = tester.binding.defaultBinaryMessenger;
  SharedPreferences.setMockInitialValues({});

  final directory = Directory.systemTemp.createTempSync('scanme_test');
  addTearDown(() => directory.deleteSync(recursive: true));
  messenger.setMockMethodCallHandler(
    const MethodChannel('plugins.flutter.io/path_provider'),
    (call) async => directory.path,
  );

  final keyring = <String, String>{};
  messenger.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (
    call,
  ) async {
    final arguments = (call.arguments as Map).cast<String, Object?>();
    final key = arguments['key'] as String?;
    switch (call.method) {
      case 'write':
        keyring[key!] = arguments['value'] as String;
        return null;
      case 'read':
        return keyring[key];
      case 'delete':
        keyring.remove(key);
        return null;
      default:
        throw MissingPluginException('${call.method} is not replaced');
    }
  });

  messenger.setMockStreamHandler(
    const EventChannel('com.llfbandit.app_links/events'),
    MockStreamHandler.inline(
      onListen: (_, events) {
        _links = events;
      },
    ),
  );
  addTearDown(() => _links = null);

  // Where the tokens are kept is found out with files, which a test has to wait for outside of
  // its own time. It is found out once for all tests.
  await tester.runAsync(openSecretStore);
}
