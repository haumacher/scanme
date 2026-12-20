import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:scanme/inbox/connection.dart';
import 'package:scanme/inbox/connection_store.dart';
import 'package:scanme/inbox/inbox_client.dart';
import 'package:scanme/scan/scanner.dart';
import 'package:scanme/ui/inbox_controller.dart';

class _Memory implements Settings, SecretStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

/// A scanner that delivers the pages it is given, or fails.
class _FakeScanner implements Scanner {
  _FakeScanner(this.name, this.pages, {this.error});

  @override
  final String name;

  final List<Uint8List> pages;
  final Object? error;
  final asked = <String>[];

  @override
  String get kind => 'Fake';

  @override
  Map<String, Object?> toJson() => {'kind': 'fake', 'name': name};

  @override
  Stream<Uint8List> scan(ScanOptions options) async* {
    asked.add('${options.source.name} ${options.resolution} ${options.color.name} ${options.duplex}');
    yield* Stream.fromIterable(pages);
    if (error != null) {
      throw error!;
    }
  }
}

/// A document application with a scan inbox, on this machine.
class _FakeInbox {
  _FakeInbox(this._server) {
    _server.listen(_handle);
  }

  static Future<_FakeInbox> start() async =>
      _FakeInbox(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;

  final log = <String>[];
  final registrations = <Map<String, dynamic>>[];
  final submissions = <Map<String, dynamic>>[];
  final failures = <String, String>{};
  final _jobs = <Map<String, dynamic>>[];
  var _waiting = Completer<void>();
  final _changes = StreamController<void>.broadcast();

  Uri get endpoint => Uri.parse('http://127.0.0.1:${_server.port}/app/scan');

  Future<void> close() => _server.close(force: true);

  /// Asks the device for a scan.
  void ask(Map<String, dynamic> job) {
    _jobs.add(job);
    if (!_waiting.isCompleted) {
      _waiting.complete();
    }
  }

  /// Completes as soon as [condition] holds.
  Future<void> until(bool Function() condition) async {
    while (!condition()) {
      await _changes.stream.first.timeout(const Duration(seconds: 10));
    }
  }

  Future<void> _handle(HttpRequest request) async {
    final path = request.uri.path.substring('/app/scan'.length);
    final segments = path.split('/').skip(1).toList();
    final body = await request.fold(BytesBuilder(), (b, chunk) => b..add(chunk)).then((b) => b.takeBytes());
    final response = request.response;

    void json(Object value, [int status = 200]) {
      response.statusCode = status;
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode(value));
    }

    if (request.headers.value('authorization') != 'Bearer tlpat_good') {
      json({'error': 'invalid_token', 'message': 'Not accepted.'}, 401);
    } else {
      switch ((request.method, segments)) {
        case ('PUT', ['devices', final id]):
          registrations.add(jsonDecode(utf8.decode(body)) as Map<String, dynamic>);
          log.add('register');
          json({
            'device': {'id': id, 'name': registrations.last['name']},
            'user': {'name': 'bhu', 'label': 'Bernhard Haumacher'},
            'application': 'Scriniarius',
            'targets': [
              {'id': 't-1', 'label': 'Home / Electricity'},
            ],
            'limits': {
              'maxPageBytes': 1000,
              'maxPages': 10,
              'contentTypes': ['image/jpeg'],
            },
          });
        case ('GET', ['devices', _, 'jobs']):
          if (_jobs.isEmpty) {
            // Holds the request until a job is there, as the application does.
            await _waiting.future.timeout(const Duration(seconds: 2), onTimeout: () {});
          }
          _waiting = Completer<void>();
          json({'jobs': List.of(_jobs)});
          _jobs.clear();
        case ('GET', ['targets']):
          json({
            'targets': [
              {'id': 't-1', 'label': 'Home / Electricity'},
              {'id': 't-2', 'label': 'Home / Water'},
            ],
          });
        case ('POST', ['submissions']):
          submissions.add({...jsonDecode(utf8.decode(body)) as Map<String, dynamic>, 'pages': <String>[]});
          json({'id': 's-${submissions.length}', 'state': 'open', 'pages': 0}, 201);
        case ('PUT', ['submissions', _, 'pages', final index]):
          (submissions.last['pages'] as List<String>).add(
            '$index sheet=${request.uri.queryParameters['sheet']} ${body.length} bytes',
          );
          response.statusCode = 204;
        case ('POST', ['submissions', final id, 'complete']):
          final answersJob = submissions.last.containsKey('job');
          log.add('complete $id');
          json({
            'id': id,
            'state': 'completed',
            'pages': (submissions.last['pages'] as List).length,
            'results': [
              if (!answersJob) {'id': 'doc-1', 'label': 'Scan 2026-12-20 14:03'},
            ],
          });
        case ('POST', ['jobs', final id, 'fail']):
          failures[id] = (jsonDecode(utf8.decode(body)) as Map<String, dynamic>)['message'] as String;
          response.statusCode = 204;
        case ('DELETE', _):
          log.add('delete $path');
          response.statusCode = 204;
        default:
          json({'error': 'not_found', 'message': 'Nothing here.'}, 404);
      }
    }
    await response.close();
    _changes.add(null);
  }
}

Uint8List _page(int size) => Uint8List.fromList([0xff, 0xd8, ...List.filled(size, 0)]);

void main() {
  // The controller asks plugins for the name of the device; the test talks real HTTP to itself.
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  late _FakeInbox application;
  late _Memory settings;
  late _Memory secrets;
  late InboxController inbox;

  Future<void> changed(bool Function() condition) async {
    final done = Completer<void>();
    void check() {
      if (condition() && !done.isCompleted) {
        done.complete();
      }
    }

    inbox.addListener(check);
    check();
    try {
      await done.future.timeout(const Duration(seconds: 10));
    } finally {
      inbox.removeListener(check);
    }
  }

  setUp(() async {
    application = await _FakeInbox.start();
    settings = _Memory();
    secrets = _Memory();
    inbox = InboxController(openStore: () async => ConnectionStore(settings, secrets));
  });

  tearDown(() async {
    inbox.dispose();
    await application.close();
  });

  Future<void> connect() async {
    await inbox.init();
    final info = InboxInfo(application: 'Scriniarius', version: 1);
    await inbox.connectWithToken(application.endpoint, info, ' tlpat_good ');
    await changed(() => inbox.registered);
  }

  test('connects with a token, registers the device and keeps the connection', () async {
    final scanner = _FakeScanner('One', []);
    inbox.setScanners([scanner]);
    await connect();

    final connection = inbox.active!;
    expect(connection.application, 'Scriniarius');
    expect(connection.userLabel, 'Bernhard Haumacher');
    expect((connection.credential as AccessTokenCredential).token, 'tlpat_good');
    expect(inbox.targets.single.label, 'Home / Electricity');
    expect(inbox.problem, isNull);

    final told = application.registrations.last;
    expect(told['name'], isNotEmpty);
    expect(told['platform'], Platform.operatingSystem);
    expect(told['scanners'], [
      {'id': 'fake:One', 'name': 'One', 'kind': 'Fake', 'feeder': false, 'duplex': false},
    ]);

    // The next start finds the connection and registers again.
    final store = ConnectionStore(settings, secrets);
    expect((await store.connections()).single.endpoint, application.endpoint);
    expect(await store.activeId(), connection.id);
    expect(settings.values.values.join(), isNot(contains('tlpat_good')));

    final registered = application.registrations.length;
    final restarted = InboxController(openStore: () async => store);
    addTearDown(restarted.dispose);
    await restarted.init();
    await application.until(() => application.registrations.length > registered);
    expect(restarted.active!.id, connection.id);
  });

  test('refuses a token the application does not accept and keeps nothing', () async {
    await inbox.init();
    await expectLater(
      inbox.connectWithToken(application.endpoint, InboxInfo(application: 'A', version: 1), 'tlpat_bad'),
      throwsA(isA<InboxException>().having((e) => e.isUnauthorized, 'isUnauthorized', isTrue)),
    );
    expect(inbox.connections, isEmpty);
    expect(settings.values.keys, isNot(contains('inbox.connections')));
    expect(secrets.values, isEmpty);
  });

  test('tells the application when the scanners have changed', () async {
    inbox.setScanners([_FakeScanner('One', [])]);
    await connect();
    final registered = application.registrations.length;

    inbox.setScanners([_FakeScanner('One', []), _FakeScanner('Two', [])]);
    await application.until(() => application.registrations.length > registered);
    expect((application.registrations.last['scanners'] as List).map((s) => (s as Map)['id']), [
      'fake:One',
      'fake:Two',
    ]);

    // The same scanners again are not worth telling.
    final again = application.registrations.length;
    inbox.setScanners([_FakeScanner('One', []), _FakeScanner('Two', [])]);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(application.registrations, hasLength(again));
  });

  test('does a scan the application asks for and hands it in for the job', () async {
    final scanner = _FakeScanner('One', [_page(10), _page(20), _page(30)]);
    inbox.setScanners([scanner]);
    await connect();

    application.ask({
      'id': 'j-17',
      'scanner': 'fake:One',
      'source': 'feeder',
      'duplex': true,
      'resolution': 200,
      'mode': 'gray',
    });
    await application.until(() => application.log.contains('complete s-1'));
    await changed(() => inbox.job == null && inbox.jobMessage != null);

    // The scanner is not known to scan both sides, so it is not asked to and every page is a sheet.
    expect(scanner.asked, ['feeder 200 gray false']);
    expect(application.submissions.single['job'], 'j-17');
    expect(application.submissions.single['pages'], [
      '0 sheet=0 12 bytes',
      '1 sheet=1 22 bytes',
      '2 sheet=2 32 bytes',
    ]);
    expect(application.failures, isEmpty);
    expect(inbox.jobMessage, '3 pages scanned for Scriniarius.');
  });

  test('reports a job for a scanner it does not reach, and one that fails', () async {
    final broken = _FakeScanner('Broken', [_page(1)], error: Exception('The feeder is jammed.'));
    final empty = _FakeScanner('Empty', []);
    inbox.setScanners([broken, empty]);
    await connect();

    application.ask({'id': 'j-1', 'scanner': 'escl:192.168.1.50'});
    application.ask({'id': 'j-2', 'scanner': 'fake:Broken'});
    application.ask({'id': 'j-3', 'scanner': 'fake:Empty'});
    await application.until(() => application.failures.length == 3);

    expect(application.failures['j-1'], contains('escl:192.168.1.50'));
    expect(application.failures['j-2'], contains('The feeder is jammed.'));
    expect(application.failures['j-3'], 'No page was scanned.');
    expect(application.submissions, isEmpty);
  });

  test('refuses a job while the person scans', () async {
    final scanner = _FakeScanner('One', [_page(1)]);
    inbox.setScanners([scanner]);
    inbox.isBusy = () => true;
    await connect();

    application.ask({'id': 'j-1', 'scanner': 'fake:One'});
    await application.until(() => application.failures.isNotEmpty);

    expect(application.failures['j-1'], contains('scanning something else'));
    expect(scanner.asked, isEmpty);
  });

  test('hands pages in to the chosen target and remembers it', () async {
    await connect();
    await inbox.refreshTargets();
    expect(inbox.targets.map((t) => t.id), ['t-1', 't-2']);

    final progress = <int>[];
    final done = await inbox.send(
      [_page(1), _page(2)],
      target: 't-2',
      title: 'Invoice',
      onProgress: progress.add,
    );
    await inbox.setDefaultTarget('t-2');

    expect(done.results.single.label, 'Scan 2026-12-20 14:03');
    expect(progress, [1, 2]);
    final submission = application.submissions.single;
    expect(submission['target'], 't-2');
    expect(submission['title'], 'Invoice');
    expect(submission.containsKey('job'), isFalse);
    expect(submission['pages'], ['0 sheet=null 3 bytes', '1 sheet=null 4 bytes']);
    expect((await ConnectionStore(settings, secrets).connections()).single.defaultTarget, 't-2');
  });

  test('signs the device off when a connection is removed', () async {
    await connect();
    final id = inbox.active!.id;

    await inbox.remove(id);

    expect(inbox.connections, isEmpty);
    expect(inbox.active, isNull);
    expect(application.log.where((line) => line.startsWith('delete /devices/')), hasLength(1));
    expect(await ConnectionStore(settings, secrets).connections(), isEmpty);
    expect(secrets.values, isEmpty);
  });
}
