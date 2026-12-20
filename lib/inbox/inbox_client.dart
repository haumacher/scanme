import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../scan/scan_options.dart' show ScanSource;
import '../scan/scan_mode.dart';

/// Where a client gets the token from that it shows the application.
abstract interface class InboxCredentials {
  /// The token to send with the next request.
  Future<String> token();

  /// A token to try instead of [rejected], which the application has just refused, or `null` if
  /// there is no other: the person has to connect again then.
  Future<String?> renew(String rejected);
}

/// A token that stays as it is, such as a personal access token.
class FixedToken implements InboxCredentials {
  FixedToken(this.value);

  final String value;

  @override
  Future<String> token() async => value;

  @override
  Future<String?> renew(String rejected) async => null;
}

/// The application has refused a request.
class InboxException implements Exception {
  InboxException(this.status, this.error, this.message);

  /// The HTTP status of the answer.
  final int status;

  /// The code of the error, for example `invalid_token` or `conflict`. An answer without the
  /// error message of the protocol gets the code `http_<status>`.
  final String error;

  /// The text for a person.
  final String message;

  /// Whether the application does not accept the credential: the person has to connect again.
  bool get isUnauthorized => status == 401;

  @override
  String toString() => message.isEmpty ? '$error (HTTP $status)' : message;
}

/// What answers at an address is no scan inbox, or one this client cannot talk to.
class InboxProtocolException implements Exception {
  InboxProtocolException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// What an endpoint says about itself to everybody.
class InboxInfo {
  InboxInfo({required this.application, required this.version, this.resource, this.resourceMetadata});

  /// The name of the application.
  final String application;

  /// The version of the protocol the application speaks.
  final int version;

  /// What an OAuth access token has to be made out for.
  final Uri? resource;

  /// Where the application describes how to sign in through OAuth, or `null` if it accepts
  /// access tokens only.
  final Uri? resourceMetadata;

  /// Whether a person can sign in through OAuth.
  bool get offersSignIn => resourceMetadata != null;

  /// Reads the answer to `GET /scan`.
  factory InboxInfo.fromJson(Map<String, dynamic> json) {
    if (json['protocol'] != InboxClient.protocol) {
      throw InboxProtocolException('No scan inbox answers at this address.');
    }
    final version = json['version'];
    if (version is! int || version < 1) {
      throw InboxProtocolException('No scan inbox answers at this address.');
    }
    if (version > InboxClient.version) {
      throw InboxProtocolException('The application is too new for this version of ScanMe.');
    }
    return InboxInfo(
      application: _string(json['application']) ?? '',
      version: version,
      resource: _uri(json['resource']),
      resourceMetadata: _uri(json['resourceMetadata']),
    );
  }
}

/// A scanner as a device tells the application about it.
class ScannerDescription {
  const ScannerDescription({
    required this.id,
    required this.name,
    required this.kind,
    this.feeder = false,
    this.duplex = false,
  });

  /// Chosen by the device, the same for the same scanner.
  final String id;

  final String name;

  /// A short word for the way the scanner is reached, for example "eSCL".
  final String kind;

  /// Whether the scanner has a document feeder.
  final bool feeder;

  /// Whether the scanner can scan both sides of a sheet.
  final bool duplex;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'kind': kind, 'feeder': feeder, 'duplex': duplex};
}

/// What a device tells the application about itself.
class DeviceDescription {
  const DeviceDescription({required this.name, this.platform, this.appVersion, this.scanners});

  final String name;

  /// For example `android` or `linux`.
  final String? platform;

  final String? appVersion;

  /// The scanners the device reaches. `null` leaves those the application knows alone.
  final List<ScannerDescription>? scanners;

  Map<String, dynamic> toJson() => {
    'name': name,
    'platform': ?platform,
    'appVersion': ?appVersion,
    'scanners': ?scanners?.map((s) => s.toJson()).toList(),
  };
}

/// A place of the application a scan can be put.
class ScanTarget {
  const ScanTarget(this.id, this.label);

  final String id;

  final String label;

  static List<ScanTarget> listFromJson(Object? json) => [
    for (final entry in json is List ? json : const [])
      if (entry is Map && _string(entry['id']) != null)
        ScanTarget(_string(entry['id'])!, _string(entry['label']) ?? _string(entry['id'])!),
  ];
}

/// What the application takes.
class InboxLimits {
  const InboxLimits({this.maxPageBytes, this.maxPages, this.contentTypes = const []});

  /// The size of the largest page, or `null` if the application names none.
  final int? maxPageBytes;

  /// The number of pages of the longest scan, or `null` if the application names none.
  final int? maxPages;

  /// The content types a page may have.
  final List<String> contentTypes;

  factory InboxLimits.fromJson(Object? json) {
    if (json is! Map) {
      return const InboxLimits();
    }
    final types = json['contentTypes'];
    return InboxLimits(
      maxPageBytes: _int(json['maxPageBytes']),
      maxPages: _int(json['maxPages']),
      contentTypes: [...(types is List ? types : const []).whereType<String>()],
    );
  }
}

/// What the application answers a device that has registered.
class Registration {
  Registration({
    required this.deviceId,
    required this.deviceName,
    required this.userName,
    required this.userLabel,
    required this.application,
    required this.targets,
    required this.limits,
  });

  final String deviceId;

  final String deviceName;

  /// The login name of the account the device belongs to.
  final String userName;

  /// The name of the person to show.
  final String userLabel;

  final String application;

  /// The places a scan can be put, in the order to show them.
  final List<ScanTarget> targets;

  final InboxLimits limits;

  factory Registration.fromJson(Map<String, dynamic> json) {
    final device = json['device'];
    final user = json['user'];
    final userName = user is Map ? _string(user['name']) ?? '' : '';
    return Registration(
      deviceId: device is Map ? _string(device['id']) ?? '' : '',
      deviceName: device is Map ? _string(device['name']) ?? '' : '',
      userName: userName,
      userLabel: user is Map ? _string(user['label']) ?? userName : userName,
      application: _string(json['application']) ?? '',
      targets: ScanTarget.listFromJson(json['targets']),
      limits: InboxLimits.fromJson(json['limits']),
    );
  }
}

/// What the application made of a scan.
class ScanResult {
  const ScanResult(this.id, this.label);

  final String id;

  final String label;
}

/// Where a submission stands.
enum SubmissionState { open, completed, failed, cancelled }

/// A scan that is being handed in, or was.
class Submission {
  Submission({
    required this.id,
    required this.state,
    required this.pages,
    this.results = const [],
    this.message,
  });

  final String id;

  final SubmissionState state;

  /// The number of pages the application has.
  final int pages;

  /// What the application made of the scan. Empty before the completion, and for a scan that
  /// answered a job.
  final List<ScanResult> results;

  /// Why the submission failed.
  final String? message;

  factory Submission.fromJson(Map<String, dynamic> json) {
    final results = json['results'];
    final state = _string(json['state']);
    return Submission(
      id: _string(json['id']) ?? '',
      state: SubmissionState.values.where((s) => s.name == state).firstOrNull ?? SubmissionState.open,
      pages: _int(json['pages']) ?? 0,
      results: [
        for (final entry in results is List ? results : const [])
          if (entry is Map) ScanResult(_string(entry['id']) ?? '', _string(entry['label']) ?? ''),
      ],
      message: _string(json['message']),
    );
  }
}

/// A scan a person working in the application asks for.
class ScanJob {
  ScanJob({
    required this.id,
    required this.scanner,
    this.source = ScanSource.platen,
    this.duplex = false,
    this.resolution = 300,
    this.mode = ScanMode.color,
  });

  final String id;

  /// The [ScannerDescription.id] of the scanner to use.
  final String scanner;

  final ScanSource source;

  /// Whether both sides of every sheet are wanted.
  final bool duplex;

  /// Dots per inch.
  final int resolution;

  final ScanMode mode;

  factory ScanJob.fromJson(Map<String, dynamic> json) {
    final mode = _string(json['mode']);
    return ScanJob(
      id: _string(json['id']) ?? '',
      scanner: _string(json['scanner']) ?? '',
      source: json['source'] == 'feeder' ? ScanSource.feeder : ScanSource.platen,
      duplex: json['duplex'] == true,
      resolution: _int(json['resolution']) ?? 300,
      mode: ScanMode.values.where((m) => m.name == mode).firstOrNull ?? ScanMode.color,
    );
  }
}

/// The content type of a scanned page as its first bytes tell it, `image/jpeg` if they tell
/// nothing.
String contentTypeOf(Uint8List page) {
  bool startsWith(List<int> bytes) {
    if (page.length < bytes.length) {
      return false;
    }
    for (var n = 0; n < bytes.length; n++) {
      if (page[n] != bytes[n]) {
        return false;
      }
    }
    return true;
  }

  if (startsWith(const [0x89, 0x50, 0x4e, 0x47])) {
    return 'image/png';
  }
  if (startsWith(const [0x25, 0x50, 0x44, 0x46])) {
    return 'application/pdf';
  }
  return 'image/jpeg';
}

/// Talks the scan inbox protocol to one application: hands scans in and fetches the jobs the
/// application has for this device.
class InboxClient {
  /// [endpoint] is the URL of the application followed by `/scan`.
  InboxClient(
    Uri endpoint,
    this.credentials, {
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 30),
    this.pageTimeout = const Duration(minutes: 2),
  }) : endpoint = _withoutTrailingSlash(endpoint),
       _http = httpClient ?? http.Client();

  /// The name of the protocol, as an endpoint tells it.
  static const protocol = 'scan-inbox';

  /// The highest version of the protocol this client knows.
  static const version = 1;

  /// How long the application may hold a request for jobs at most, in seconds.
  static const maxWait = 55;

  final Uri endpoint;

  final InboxCredentials credentials;

  /// How long an answer may take.
  final Duration timeout;

  /// How long sending a page may take.
  final Duration pageTimeout;

  final http.Client _http;

  static Uri _withoutTrailingSlash(Uri uri) =>
      uri.path.endsWith('/') ? uri.replace(path: uri.path.substring(0, uri.path.length - 1)) : uri;

  static Uri _resolve(Uri endpoint, List<String> segments, [Map<String, String>? query]) => endpoint.replace(
    pathSegments: [...endpoint.pathSegments, ...segments],
    queryParameters: query == null || query.isEmpty ? null : query,
  );

  /// Asks the [endpoint] what it is. That needs no credential.
  ///
  /// Throws an [InboxProtocolException] if no scan inbox answers there, or one that is too new.
  static Future<InboxInfo> probe(
    Uri endpoint, {
    http.Client? httpClient,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final client = httpClient ?? http.Client();
    try {
      final response = await client
          .get(_withoutTrailingSlash(endpoint), headers: {'Accept': 'application/json'})
          .timeout(timeout);
      final Object? json;
      try {
        json = response.statusCode == 200 ? jsonDecode(utf8.decode(response.bodyBytes)) : null;
      } on FormatException {
        throw InboxProtocolException('No scan inbox answers at this address.');
      }
      if (json is! Map<String, dynamic>) {
        throw InboxProtocolException('No scan inbox answers at this address.');
      }
      return InboxInfo.fromJson(json);
    } finally {
      if (httpClient == null) {
        client.close();
      }
    }
  }

  /// Sends a request with the token and, if the application refuses the token, once more with a
  /// renewed one. Answers the response if its status is one of [expected].
  Future<http.Response> _send(
    String method,
    List<String> path, {
    Map<String, String>? query,
    Object? json,
    Uint8List? bytes,
    String? contentType,
    Set<int> expected = const {200},
    Duration? timeout,
    Future<void>? abort,
  }) async {
    final url = _resolve(endpoint, path, query);

    Future<http.Response> attempt(String token) async {
      final request = http.AbortableRequest(method, url, abortTrigger: abort);
      request.headers['Authorization'] = 'Bearer $token';
      request.headers['Accept'] = 'application/json';
      if (json != null) {
        request.headers['Content-Type'] = 'application/json; charset=utf-8';
        request.bodyBytes = utf8.encode(jsonEncode(json));
      } else if (bytes != null) {
        request.headers['Content-Type'] = contentType ?? 'application/octet-stream';
        request.bodyBytes = bytes;
      }
      return _http.send(request).then(http.Response.fromStream).timeout(timeout ?? this.timeout);
    }

    var token = await credentials.token();
    var response = await attempt(token);
    if (response.statusCode == 401) {
      final renewed = await credentials.renew(token);
      if (renewed != null) {
        token = renewed;
        response = await attempt(token);
      }
    }
    if (!expected.contains(response.statusCode)) {
      throw _failure(response);
    }
    return response;
  }

  static InboxException _failure(http.Response response) {
    try {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      if (json is Map && json['error'] is String) {
        return InboxException(response.statusCode, json['error'] as String, _string(json['message']) ?? '');
      }
    } on FormatException {
      // Not an answer of the protocol: a proxy, a server that is starting.
    }
    final reason = response.reasonPhrase;
    return InboxException(
      response.statusCode,
      'http_${response.statusCode}',
      'The application answered with an error (HTTP ${response.statusCode}'
          '${reason == null || reason.isEmpty ? '' : ' $reason'}).',
    );
  }

  static Map<String, dynamic> _json(http.Response response) {
    try {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      if (json is Map<String, dynamic>) {
        return json;
      }
    } on FormatException {
      // Reported below.
    }
    throw InboxProtocolException('The application gave an answer that cannot be read.');
  }

  /// Tells the application about this device and its scanners. That creates the device or
  /// updates it.
  ///
  /// [deviceId] consists of 1 to 64 letters, digits, `-`, `_` and `.`.
  Future<Registration> register(String deviceId, DeviceDescription device) async {
    final response = await _send('PUT', ['devices', deviceId], json: device.toJson());
    return Registration.fromJson(_json(response));
  }

  /// The places of the application a scan can be put, in the order to show them.
  Future<List<ScanTarget>> targets() async {
    final response = await _send('GET', ['targets']);
    return ScanTarget.listFromJson(_json(response)['targets']);
  }

  /// Removes this device from the application. The credential stays valid.
  Future<void> signOff(String deviceId) async {
    await _send('DELETE', ['devices', deviceId], expected: const {204, 200});
  }

  /// Opens a submission of the device [device].
  ///
  /// Without a [target] the application decides where the scan goes. [title] is a proposal.
  /// [job] is the ID of the job the scan answers, if it answers one.
  Future<Submission> open({required String device, String? target, String? title, String? job}) async {
    final response = await _send(
      'POST',
      ['submissions'],
      json: {'device': device, 'target': ?target, 'title': ?title, 'job': ?job},
      expected: const {201, 200},
    );
    return Submission.fromJson(_json(response));
  }

  /// Sends the page [index] of the [submission], counted from 0. Sending an index again replaces
  /// the page.
  ///
  /// [sheet] is the number of the sheet of paper the page is on, from 0. Without it every page is
  /// a sheet of its own. Without a [contentType] the page tells its type itself.
  Future<void> putPage(
    String submission,
    int index,
    Uint8List page, {
    int? sheet,
    String? contentType,
  }) async {
    await _send(
      'PUT',
      ['submissions', submission, 'pages', '$index'],
      query: {'sheet': ?sheet?.toString()},
      bytes: page,
      contentType: contentType ?? contentTypeOf(page),
      expected: const {204, 200},
      timeout: pageTimeout,
    );
  }

  /// Makes the application store the scan. Completing a completed submission again answers the
  /// same.
  Future<Submission> complete(String submission) async {
    final response = await _send('POST', ['submissions', submission, 'complete'], timeout: pageTimeout);
    return Submission.fromJson(_json(response));
  }

  /// Where the [submission] stands.
  Future<Submission> state(String submission) async {
    final response = await _send('GET', ['submissions', submission]);
    return Submission.fromJson(_json(response));
  }

  /// Drops an open submission.
  Future<void> cancel(String submission) async {
    await _send('DELETE', ['submissions', submission], expected: const {204, 200});
  }

  /// The jobs the application has for the device, each delivered once.
  ///
  /// The application answers at once if a job waits, and after [wait] otherwise. Completing
  /// [abort] gives the request up; it fails with a [http.RequestAbortedException] then.
  Future<List<ScanJob>> jobs(String deviceId, {Duration wait = Duration.zero, Future<void>? abort}) async {
    final seconds = wait.inSeconds.clamp(0, maxWait);
    final response = await _send(
      'GET',
      ['devices', deviceId, 'jobs'],
      query: {if (seconds > 0) 'wait': '$seconds'},
      timeout: Duration(seconds: seconds) + timeout,
      abort: abort,
    );
    final jobs = _json(response)['jobs'];
    return [
      for (final entry in jobs is List ? jobs : const [])
        if (entry is Map<String, dynamic>) ScanJob.fromJson(entry),
    ];
  }

  /// Tells the application that the job cannot be done. The [message] is shown to the person who
  /// asked for the scan.
  Future<void> fail(String job, String message) async {
    await _send('POST', ['jobs', job, 'fail'], json: {'message': message}, expected: const {204, 200});
  }

  /// Hands the [pages] of a scan in: opens a submission, sends page after page and completes it.
  ///
  /// [sheetOf] names the sheet of paper a page is on; without it every page is a sheet of its
  /// own. [onProgress] is told how many pages the application has. A page that does not get
  /// through is sent again, up to [attempts] times with [retryDelay] in between, before the scan
  /// is given up and the submission dropped. A scan answering a [job] is not dropped: the caller
  /// reports the reason with [fail].
  Future<Submission> handIn({
    required String device,
    required List<Uint8List> pages,
    String? target,
    String? title,
    String? job,
    int Function(int index)? sheetOf,
    void Function(int sent)? onProgress,
    int attempts = 3,
    Duration retryDelay = const Duration(seconds: 2),
  }) async {
    final submission = await open(device: device, target: target, title: title, job: job);
    try {
      for (var index = 0; index < pages.length; index++) {
        await _repeated(
          () => putPage(submission.id, index, pages[index], sheet: sheetOf?.call(index)),
          attempts: attempts,
          delay: retryDelay,
        );
        onProgress?.call(index + 1);
      }
      // Whether the scan was stored is not known after an answer that got lost: asking again is
      // safe, a completed submission answers the same.
      return await _repeated(
        () => complete(submission.id),
        attempts: attempts,
        delay: retryDelay,
        refusalsToo: false,
      );
    } on Object {
      // A scan that answers a job is not dropped here: dropping it fails the job as cancelled,
      // and the caller says why it failed with [fail], which drops the submission as well.
      if (job == null) {
        try {
          await cancel(submission.id);
        } on Exception {
          // The application forgets the submission by itself after an hour.
        }
      }
      rethrow;
    }
  }

  /// Does [request] again if the application could not be reached or, with [refusalsToo], if it
  /// answered with an error of its own (5xx). What the application refuses for a reason (4xx)
  /// is not tried again.
  static Future<T> _repeated<T>(
    Future<T> Function() request, {
    required int attempts,
    required Duration delay,
    bool refusalsToo = true,
  }) async {
    for (var attempt = 1; ; attempt++) {
      try {
        return await request();
      } on InboxProtocolException {
        rethrow;
      } on Exception catch (error) {
        final again = error is InboxException ? refusalsToo && error.status >= 500 : true;
        if (!again || attempt >= attempts) {
          rethrow;
        }
        await Future<void>.delayed(delay * attempt);
      }
    }
  }

  /// Releases the connections to the application.
  void close() => _http.close();
}

String? _string(Object? value) => value is String ? value : null;

int? _int(Object? value) => value is int ? value : (value is num ? value.toInt() : null);

Uri? _uri(Object? value) => value is String && value.isNotEmpty ? Uri.tryParse(value) : null;
