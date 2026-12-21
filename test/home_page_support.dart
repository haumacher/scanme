import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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

  final Stream<Uint8List> Function() _onScan;

  @override
  final String name;

  @override
  String get kind => 'Test';

  @override
  Map<String, Object?> toJson() => {'kind': 'test', 'name': name};

  @override
  Stream<Uint8List> scan(ScanOptions options) => _onScan();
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
