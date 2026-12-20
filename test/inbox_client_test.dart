import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:scanme/escl/escl_client.dart' show ScanSource;
import 'package:scanme/inbox/inbox_client.dart';
import 'package:scanme/scan/scan_mode.dart';

final _endpoint = Uri.parse('https://host.example/app/scan');

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json; charset=utf-8'});

http.Response _error(int status, String error, String message) =>
    _json({'error': error, 'message': message}, status);

/// A token that can be renewed [renewals] times.
class _Renewable implements InboxCredentials {
  _Renewable(this.renewals);

  int renewals;
  int generation = 1;
  final rejected = <String>[];

  @override
  Future<String> token() async => 'token-$generation';

  @override
  Future<String?> renew(String rejected) async {
    this.rejected.add(rejected);
    if (renewals == 0) {
      return null;
    }
    renewals--;
    generation++;
    return 'token-$generation';
  }
}

InboxClient _client(MockClientHandler handler, [InboxCredentials? credentials]) =>
    InboxClient(_endpoint, credentials ?? FixedToken('tlpat_1'), httpClient: MockClient(handler));

final _jpeg = Uint8List.fromList([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3]);

void main() {
  group('probe', () {
    test('reads what the endpoint says about itself', () async {
      final info = await InboxClient.probe(
        Uri.parse('https://host.example/app/scan/'),
        httpClient: MockClient((request) async {
          expect(request.method, 'GET');
          expect(request.url.toString(), 'https://host.example/app/scan');
          expect(request.headers.containsKey('authorization'), isFalse);
          return _json({
            'protocol': 'scan-inbox',
            'version': 1,
            'application': 'Scriniärius',
            'resource': 'https://host.example/app/scan',
            'resourceMetadata': 'https://host.example/app/.well-known/oauth-protected-resource/scan',
          });
        }),
      );
      expect(info.application, 'Scriniärius');
      expect(info.version, 1);
      expect(info.resource.toString(), 'https://host.example/app/scan');
      expect(info.offersSignIn, isTrue);
    });

    test('knows an application that takes access tokens only', () async {
      final info = await InboxClient.probe(
        _endpoint,
        httpClient: MockClient(
          (_) async => _json({'protocol': 'scan-inbox', 'version': 1, 'application': 'A'}),
        ),
      );
      expect(info.offersSignIn, isFalse);
    });

    test('refuses what is no scan inbox, or a newer one', () async {
      Future<InboxInfo> probe(http.Response answer) =>
          InboxClient.probe(_endpoint, httpClient: MockClient((_) async => answer));

      expect(probe(_json({'protocol': 'other', 'version': 1})), throwsA(isA<InboxProtocolException>()));
      expect(probe(_json({'protocol': 'scan-inbox', 'version': 2})), throwsA(isA<InboxProtocolException>()));
      expect(probe(_json({'protocol': 'scan-inbox'})), throwsA(isA<InboxProtocolException>()));
      expect(probe(http.Response('<html>Welcome</html>', 200)), throwsA(isA<InboxProtocolException>()));
      expect(probe(http.Response('Not found', 404)), throwsA(isA<InboxProtocolException>()));
      expect(probe(_json([1, 2])), throwsA(isA<InboxProtocolException>()));
    });
  });

  group('devices', () {
    test('registers the device with its scanners', () async {
      final client = _client((request) async {
        expect(request.method, 'PUT');
        expect(request.url.toString(), 'https://host.example/app/scan/devices/0b6c-1');
        expect(request.headers['authorization'], 'Bearer tlpat_1');
        expect(request.headers['content-type'], startsWith('application/json'));
        expect(jsonDecode(utf8.decode(request.bodyBytes)), {
          'name': 'Pixel 9',
          'platform': 'android',
          'appVersion': '1.0.0',
          'scanners': [
            {
              'id': 'escl:192.168.1.50',
              'name': 'Brother MFC',
              'kind': 'eSCL',
              'feeder': true,
              'duplex': true,
            },
            {'id': 'camera', 'name': 'Camera', 'kind': 'Camera', 'feeder': false, 'duplex': false},
          ],
        });
        return _json({
          'device': {'id': '0b6c-1', 'name': 'Pixel 9'},
          'user': {'name': 'bhu', 'label': 'Bernhard Haumacher'},
          'application': 'Scriniarius',
          'targets': [
            {'id': 'scriniarius:Dossier:1234', 'label': 'Home / Electricity'},
          ],
          'limits': {
            'maxPageBytes': 33554432,
            'maxPages': 500,
            'contentTypes': ['image/jpeg', 'image/png', 'application/pdf'],
          },
        });
      });

      final registration = await client.register(
        '0b6c-1',
        const DeviceDescription(
          name: 'Pixel 9',
          platform: 'android',
          appVersion: '1.0.0',
          scanners: [
            ScannerDescription(
              id: 'escl:192.168.1.50',
              name: 'Brother MFC',
              kind: 'eSCL',
              feeder: true,
              duplex: true,
            ),
            ScannerDescription(id: 'camera', name: 'Camera', kind: 'Camera'),
          ],
        ),
      );

      expect(registration.deviceId, '0b6c-1');
      expect(registration.userName, 'bhu');
      expect(registration.userLabel, 'Bernhard Haumacher');
      expect(registration.application, 'Scriniarius');
      expect(registration.targets.single.id, 'scriniarius:Dossier:1234');
      expect(registration.targets.single.label, 'Home / Electricity');
      expect(registration.limits.maxPageBytes, 33554432);
      expect(registration.limits.maxPages, 500);
      expect(registration.limits.contentTypes, contains('application/pdf'));
    });

    test('leaves the scanners out to leave them alone', () {
      expect(const DeviceDescription(name: 'Pixel 9').toJson(), {'name': 'Pixel 9'});
    });

    test('fetches the targets and signs off', () async {
      final requests = <String>[];
      final client = _client((request) async {
        requests.add('${request.method} ${request.url.path}');
        return request.method == 'DELETE'
            ? http.Response('', 204)
            : _json({
                'targets': [
                  {'id': 'a', 'label': 'A'},
                  {'id': 'b', 'label': 'B'},
                ],
              });
      });

      expect((await client.targets()).map((t) => t.label), ['A', 'B']);
      await client.signOff('dev.1');
      expect(requests, ['GET /app/scan/targets', 'DELETE /app/scan/devices/dev.1']);
    });
  });

  group('errors', () {
    test('carries the error of the application', () async {
      final client = _client((_) async => _error(404, 'not_found', 'No such device.'));
      await expectLater(
        client.targets(),
        throwsA(
          isA<InboxException>()
              .having((e) => e.status, 'status', 404)
              .having((e) => e.error, 'error', 'not_found')
              .having((e) => e.message, 'message', 'No such device.')
              .having((e) => e.toString(), 'toString', 'No such device.'),
        ),
      );
    });

    test('reports an answer that is not of the protocol', () async {
      final client = _client((_) async => http.Response('<html>Bad gateway</html>', 502));
      await expectLater(
        client.targets(),
        throwsA(
          isA<InboxException>()
              .having((e) => e.status, 'status', 502)
              .having((e) => e.error, 'error', 'http_502')
              .having((e) => e.message, 'message', contains('502')),
        ),
      );
    });

    test('renews a refused token and repeats the request once', () async {
      final credentials = _Renewable(5);
      final tokens = <String?>[];
      final client = _client((request) async {
        tokens.add(request.headers['authorization']);
        return tokens.length == 1 ? _error(401, 'invalid_token', 'Expired.') : _json({'targets': []});
      }, credentials);

      expect(await client.targets(), isEmpty);
      expect(tokens, ['Bearer token-1', 'Bearer token-2']);
      expect(credentials.rejected, ['token-1']);
    });

    test('gives up if the renewed token is refused as well', () async {
      final credentials = _Renewable(5);
      var requests = 0;
      final client = _client((request) async {
        requests++;
        return _error(401, 'invalid_token', 'Not accepted.');
      }, credentials);

      await expectLater(
        client.targets(),
        throwsA(isA<InboxException>().having((e) => e.isUnauthorized, 'isUnauthorized', isTrue)),
      );
      expect(requests, 2);
      expect(credentials.rejected, ['token-1']);
    });

    test('does not repeat with a token that cannot be renewed', () async {
      var requests = 0;
      final client = _client((request) async {
        requests++;
        return _error(401, 'invalid_token', 'Not accepted.');
      });

      await expectLater(client.targets(), throwsA(isA<InboxException>()));
      expect(requests, 1);
    });

    test('does not take a missing scope for an expired token', () async {
      final credentials = _Renewable(5);
      final client = _client((_) async => _error(403, 'insufficient_scope', 'Scope missing.'), credentials);

      await expectLater(
        client.targets(),
        throwsA(isA<InboxException>().having((e) => e.error, 'error', 'insufficient_scope')),
      );
      expect(credentials.rejected, isEmpty);
    });
  });

  group('submissions', () {
    test('opens, fills, completes, asks and cancels', () async {
      final requests = <http.Request>[];
      final client = _client((request) async {
        requests.add(request);
        final path = request.url.path.substring('/app/scan'.length);
        return switch ('${request.method} $path') {
          'POST /submissions' => _json({'id': 's-42', 'state': 'open', 'pages': 0}, 201),
          'PUT /submissions/s-42/pages/0' || 'PUT /submissions/s-42/pages/1' => http.Response('', 204),
          'POST /submissions/s-42/complete' => _json({
            'id': 's-42',
            'state': 'completed',
            'pages': 2,
            'results': [
              {'id': 'scriniarius:Document:5678', 'label': 'Scan 2026-12-20 14:03'},
            ],
          }),
          'GET /submissions/s-42' => _json({
            'id': 's-42',
            'state': 'failed',
            'pages': 2,
            'message': 'Disk full.',
          }),
          'DELETE /submissions/s-42' => http.Response('', 204),
          _ => http.Response('', 500),
        };
      });

      final opened = await client.open(device: 'dev', target: 'scriniarius:Dossier:1234', title: 'Invoice');
      expect(opened.id, 's-42');
      expect(opened.state, SubmissionState.open);
      expect(jsonDecode(requests.last.body), {
        'device': 'dev',
        'target': 'scriniarius:Dossier:1234',
        'title': 'Invoice',
      });

      await client.putPage('s-42', 0, _jpeg, sheet: 0);
      expect(requests.last.url.toString(), 'https://host.example/app/scan/submissions/s-42/pages/0?sheet=0');
      expect(requests.last.headers['content-type'], 'image/jpeg');
      expect(requests.last.bodyBytes, _jpeg);

      await client.putPage('s-42', 1, _jpeg);
      expect(requests.last.url.hasQuery, isFalse);

      final completed = await client.complete('s-42');
      expect(completed.state, SubmissionState.completed);
      expect(completed.pages, 2);
      expect(completed.results.single.label, 'Scan 2026-12-20 14:03');

      final state = await client.state('s-42');
      expect(state.state, SubmissionState.failed);
      expect(state.message, 'Disk full.');

      await client.cancel('s-42');
      expect(requests.last.method, 'DELETE');
    });

    test('leaves out what a submission does not name', () async {
      late Object? body;
      final client = _client((request) async {
        body = jsonDecode(request.body);
        return _json({'id': 's-1', 'state': 'open', 'pages': 0}, 201);
      });
      await client.open(device: 'dev', job: 'j-17');
      expect(body, {'device': 'dev', 'job': 'j-17'});
    });

    test('tells the content type of a page by its first bytes', () {
      expect(contentTypeOf(_jpeg), 'image/jpeg');
      expect(contentTypeOf(Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 0x0d])), 'image/png');
      expect(contentTypeOf(Uint8List.fromList(ascii.encode('%PDF-1.7'))), 'application/pdf');
      expect(contentTypeOf(Uint8List(0)), 'image/jpeg');
    });
  });

  group('handIn', () {
    /// A fake application that fails the page uploads listed in [failures] once each.
    ({InboxClient client, List<String> log}) fake({
      List<http.Response Function()> pageFailures = const [],
      http.Response? completion,
    }) {
      final failures = [...pageFailures];
      final log = <String>[];
      final client = _client((request) async {
        final path = request.url.path.substring('/app/scan'.length);
        final query = request.url.hasQuery ? '?${request.url.query}' : '';
        log.add('${request.method} $path$query');
        if (request.method == 'POST' && path == '/submissions') {
          log.add(request.body);
          return _json({'id': 's-1', 'state': 'open', 'pages': 0}, 201);
        }
        if (request.method == 'PUT') {
          return failures.isEmpty ? http.Response('', 204) : failures.removeAt(0)();
        }
        if (request.method == 'DELETE') {
          return http.Response('', 204);
        }
        return completion ?? _json({'id': 's-1', 'state': 'completed', 'pages': 3, 'results': []});
      });
      return (client: client, log: log);
    }

    test('sends page after page with its sheet and completes', () async {
      final application = fake();
      final progress = <int>[];

      final done = await application.client.handIn(
        device: 'dev',
        pages: [_jpeg, _jpeg, _jpeg],
        job: 'j-17',
        sheetOf: (index) => index ~/ 2,
        onProgress: progress.add,
      );

      expect(done.state, SubmissionState.completed);
      expect(progress, [1, 2, 3]);
      expect(application.log, [
        'POST /submissions',
        '{"device":"dev","job":"j-17"}',
        'PUT /submissions/s-1/pages/0?sheet=0',
        'PUT /submissions/s-1/pages/1?sheet=0',
        'PUT /submissions/s-1/pages/2?sheet=1',
        'POST /submissions/s-1/complete',
      ]);
    });

    test('sends a page again that did not get through', () async {
      final application = fake(
        pageFailures: [
          () => throw http.ClientException('Connection reset'),
          () => _error(503, 'failed', 'Busy.'),
        ],
      );

      await application.client.handIn(device: 'dev', pages: [_jpeg, _jpeg], retryDelay: Duration.zero);

      expect(application.log.where((line) => line.startsWith('PUT')), [
        'PUT /submissions/s-1/pages/0',
        'PUT /submissions/s-1/pages/0',
        'PUT /submissions/s-1/pages/0',
        'PUT /submissions/s-1/pages/1',
      ]);
    });

    test('gives up after some attempts and drops the submission', () async {
      final application = fake(
        pageFailures: List.filled(3, () => throw http.ClientException('Connection reset')),
      );
      final progress = <int>[];

      await expectLater(
        application.client.handIn(
          device: 'dev',
          pages: [_jpeg, _jpeg],
          onProgress: progress.add,
          retryDelay: Duration.zero,
        ),
        throwsA(isA<http.ClientException>()),
      );

      expect(progress, isEmpty);
      expect(application.log.where((line) => line.startsWith('PUT')), hasLength(3));
      expect(application.log.last, 'DELETE /submissions/s-1');
    });

    test('does not send a page again that the application refuses', () async {
      final application = fake(pageFailures: [() => _error(413, 'too_large', 'The page is too large.')]);

      await expectLater(
        application.client.handIn(device: 'dev', pages: [_jpeg], retryDelay: Duration.zero),
        throwsA(isA<InboxException>().having((e) => e.error, 'error', 'too_large')),
      );

      expect(application.log.where((line) => line.startsWith('PUT')), hasLength(1));
      expect(application.log.last, 'DELETE /submissions/s-1');
    });

    test('does not complete again a scan the application could not store', () async {
      final application = fake(completion: _error(500, 'failed', 'The archive is full.'));

      await expectLater(
        application.client.handIn(device: 'dev', pages: [_jpeg], retryDelay: Duration.zero),
        throwsA(isA<InboxException>().having((e) => e.message, 'message', 'The archive is full.')),
      );

      expect(application.log.where((line) => line.endsWith('/complete')), hasLength(1));
    });
  });

  group('jobs', () {
    test('fetches the jobs with the time to wait', () async {
      final client = _client((request) async {
        expect(request.method, 'GET');
        expect(request.url.toString(), 'https://host.example/app/scan/devices/dev/jobs?wait=25');
        return _json({
          'jobs': [
            {
              'id': 'j-17',
              'scanner': 'escl:192.168.1.50',
              'source': 'feeder',
              'duplex': true,
              'resolution': 200,
              'mode': 'gray',
            },
            {'id': 'j-18', 'scanner': 'camera'},
          ],
        });
      });

      final jobs = await client.jobs('dev', wait: const Duration(seconds: 25));

      expect(jobs, hasLength(2));
      expect(jobs[0].id, 'j-17');
      expect(jobs[0].scanner, 'escl:192.168.1.50');
      expect(jobs[0].source, ScanSource.feeder);
      expect(jobs[0].duplex, isTrue);
      expect(jobs[0].resolution, 200);
      expect(jobs[0].mode, ScanMode.gray);
      expect(jobs[1].source, ScanSource.platen);
      expect(jobs[1].duplex, isFalse);
      expect(jobs[1].resolution, 300);
      expect(jobs[1].mode, ScanMode.color);
    });

    test('waits no longer than the application allows, and not at all by default', () async {
      final urls = <String>[];
      final client = _client((request) async {
        urls.add(request.url.toString());
        return _json({'jobs': []});
      });

      await client.jobs('dev', wait: const Duration(minutes: 5));
      await client.jobs('dev');

      expect(urls, [
        'https://host.example/app/scan/devices/dev/jobs?wait=55',
        'https://host.example/app/scan/devices/dev/jobs',
      ]);
    });

    test('reports a job that cannot be done', () async {
      final client = _client((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/app/scan/jobs/j-17/fail');
        expect(jsonDecode(request.body), {'message': 'The feeder is empty.'});
        return http.Response('', 204);
      });

      await client.fail('j-17', 'The feeder is empty.');
    });
  });
}
