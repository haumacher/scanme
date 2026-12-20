import 'dart:async';

import 'inbox_client.dart';

/// Fetches the jobs the application has for a device, as long as it runs.
///
/// A request waits at the application until a job is there. As soon as it is answered the next
/// one is sent; that is also how the application knows that the device is there. If the
/// application cannot be reached, the next request waits, longer after every failure.
class JobPoller {
  JobPoller(
    this.client,
    this.deviceId, {
    required this.onJob,
    this.onError,
    this.wait = const Duration(seconds: 25),
    this.firstDelay = const Duration(seconds: 2),
    this.maxDelay = const Duration(minutes: 1),
    this.minInterval = const Duration(seconds: 1),
  });

  final InboxClient client;

  final String deviceId;

  /// Called with every job fetched. The next request does not wait for it.
  final void Function(ScanJob job) onJob;

  /// Called with what went wrong whenever a request fails, and with `null` when requests get
  /// through again. Answering `false` ends the fetching: nothing is asked any more.
  final bool Function(Object? error)? onError;

  /// How long the application holds a request without a job.
  final Duration wait;

  /// How long the next request waits after the first failure. The time doubles with every
  /// further failure up to [maxDelay].
  final Duration firstDelay;

  final Duration maxDelay;

  /// The least time from one request to the next, for an application that answers at once
  /// although it has no job.
  final Duration minInterval;

  Completer<void>? _stop;
  Future<void>? _running;

  /// Whether jobs are being fetched.
  bool get isRunning => _running != null;

  /// Starts fetching. Does nothing if that goes on already.
  void start() {
    if (_running != null) {
      return;
    }
    final stop = Completer<void>();
    _stop = stop;
    _running = _run(stop).whenComplete(() {
      if (identical(_stop, stop)) {
        _stop = null;
        _running = null;
      }
    });
  }

  /// Stops fetching and gives up the request that waits at the application.
  Future<void> stop() async {
    final stop = _stop;
    final running = _running;
    if (stop != null && !stop.isCompleted) {
      stop.complete();
    }
    await running;
  }

  Future<void> _run(Completer<void> stop) async {
    var failures = 0;
    while (!stop.isCompleted) {
      final started = DateTime.now();
      var pause = Duration.zero;
      try {
        final jobs = await client.jobs(deviceId, wait: wait, abort: stop.future);
        if (failures > 0) {
          failures = 0;
          onError?.call(null);
        }
        for (final job in jobs) {
          onJob(job);
        }
        if (jobs.isEmpty) {
          final rest = minInterval - DateTime.now().difference(started);
          pause = rest.isNegative ? Duration.zero : rest;
        }
      } on Object catch (error) {
        if (stop.isCompleted) {
          return;
        }
        if (onError?.call(error) == false) {
          return;
        }
        pause = firstDelay * (1 << failures.clamp(0, 16));
        if (pause > maxDelay) {
          pause = maxDelay;
        }
        failures++;
      }
      if (pause > Duration.zero) {
        // Stopping ends the pause as well.
        final timer = Completer<void>();
        final t = Timer(pause, timer.complete);
        await Future.any([timer.future, stop.future]);
        t.cancel();
      }
    }
  }
}
