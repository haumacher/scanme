import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:scanme/inbox/inbox_client.dart';
import 'package:scanme/inbox/job_poller.dart';

void main() {
  late HttpServer server;
  late InboxClient client;

  /// What the application does with a request for jobs. The number counts the requests from 1.
  late Future<void> Function(HttpRequest request, int number) answer;
  late List<DateTime> asked;

  void jobs(HttpRequest request, List<String> ids) {
    request.response.headers.contentType = ContentType.json;
    request.response.write(
      jsonEncode({
        'jobs': [
          for (final id in ids) {'id': id, 'scanner': 'camera'},
        ],
      }),
    );
  }

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    asked = [];
    server.listen((request) async {
      asked.add(DateTime.now());
      try {
        await answer(request, asked.length);
        await request.response.close();
      } on Object {
        // The client has gone.
      }
    });
    client = InboxClient(Uri.parse('http://127.0.0.1:${server.port}/app/scan'), FixedToken('t'));
  });

  tearDown(() async {
    client.close();
    await server.close(force: true);
  });

  test('delivers the jobs and asks again at once', () async {
    final got = <String>[];
    final third = Completer<void>();
    answer = (request, number) async {
      expect(request.uri.path, '/app/scan/devices/dev/jobs');
      expect(request.uri.queryParameters['wait'], '25');
      if (number == 1) {
        jobs(request, ['j-1', 'j-2']);
      } else if (number == 2) {
        jobs(request, ['j-3']);
      } else {
        if (!third.isCompleted) {
          third.complete();
        }
        // Nothing to do: the application holds the request.
        await Future<void>.delayed(const Duration(seconds: 30));
      }
    };
    final poller = JobPoller(client, 'dev', onJob: (job) => got.add(job.id));

    poller.start();
    await third.future.timeout(const Duration(seconds: 5));

    expect(got, ['j-1', 'j-2', 'j-3']);
    expect(asked[2].difference(asked[0]), lessThan(const Duration(seconds: 1)));

    // Stopping gives up the request that waits at the application.
    await poller.stop().timeout(const Duration(seconds: 5));
    expect(poller.isRunning, isFalse);
    expect(asked, hasLength(3));
  });

  test('waits longer after every failure and goes on when the application is back', () async {
    final errors = <Object?>[];
    final got = <String>[];
    final back = Completer<void>();
    answer = (request, number) async {
      if (number <= 3) {
        request.response.statusCode = 503;
      } else if (number == 4) {
        jobs(request, ['j-1']);
      } else {
        if (!back.isCompleted) {
          back.complete();
        }
        await Future<void>.delayed(const Duration(seconds: 30));
      }
    };
    final poller = JobPoller(
      client,
      'dev',
      onJob: (job) => got.add(job.id),
      onError: (error) {
        errors.add(error);
        return true;
      },
      firstDelay: const Duration(milliseconds: 100),
      maxDelay: const Duration(milliseconds: 250),
    );

    poller.start();
    await back.future.timeout(const Duration(seconds: 5));
    await poller.stop();

    expect(got, ['j-1']);
    // Three failures, then the note that requests get through again.
    expect(errors, hasLength(4));
    expect(errors.take(3), everyElement(isA<InboxException>().having((e) => e.status, 'status', 503)));
    expect(errors.last, isNull);
    // 100 ms, 200 ms, then no more than the 250 ms that are the limit.
    expect(asked[1].difference(asked[0]), greaterThanOrEqualTo(const Duration(milliseconds: 100)));
    expect(asked[2].difference(asked[1]), greaterThanOrEqualTo(const Duration(milliseconds: 200)));
    expect(asked[3].difference(asked[2]), greaterThanOrEqualTo(const Duration(milliseconds: 250)));
    expect(asked[3].difference(asked[2]), lessThan(const Duration(milliseconds: 400)));
  });

  test('does not spin if the application answers at once without a job', () async {
    answer = (request, number) async => jobs(request, []);
    final poller = JobPoller(client, 'dev', onJob: (_) {}, minInterval: const Duration(milliseconds: 100));

    poller.start();
    await Future<void>.delayed(const Duration(milliseconds: 450));
    await poller.stop();

    expect(asked.length, inInclusiveRange(3, 6));
  });

  test('ends when it is told that asking is of no use', () async {
    answer = (request, number) async {
      request.response.statusCode = 401;
      request.response.headers.contentType = ContentType.json;
      request.response.write('{"error": "invalid_token", "message": "Revoked."}');
    };
    final refused = Completer<Object?>();
    final poller = JobPoller(
      client,
      'dev',
      onJob: (_) {},
      onError: (error) {
        refused.complete(error);
        return false;
      },
      firstDelay: const Duration(milliseconds: 10),
    );

    poller.start();
    final error = await refused.future.timeout(const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(error, isA<InboxException>().having((e) => e.isUnauthorized, 'isUnauthorized', isTrue));
    expect(asked, hasLength(1));
    expect(poller.isRunning, isFalse);

    // It can be started again, after the person has connected again.
    poller.start();
    expect(poller.isRunning, isTrue);
    await poller.stop();
  });

  test('stops during the pause after a failure', () async {
    answer = (request, number) async => request.response.statusCode = 500;
    final poller = JobPoller(client, 'dev', onJob: (_) {}, firstDelay: const Duration(minutes: 1));

    poller.start();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await poller.stop().timeout(const Duration(seconds: 2));

    expect(asked, hasLength(1));
  });
}
