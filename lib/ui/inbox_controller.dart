import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../inbox/connection.dart';
import '../inbox/connection_store.dart';
import '../inbox/inbox_client.dart';
import '../inbox/job_poller.dart';
import '../inbox/oauth.dart';
import '../scan/scan_mode.dart';
import '../scan/scanner.dart';
import '../scan/scanner_features.dart';
import '../storage/app_stores.dart';
import 'messages.dart';

/// How far a scan is that an application asked for.
class JobProgress {
  const JobProgress({
    required this.job,
    required this.application,
    required this.scanner,
    this.pages = 0,
    this.sent,
  });

  final ScanJob job;

  /// The name of the application that asked.
  final String application;

  /// The name of the scanner that scans.
  final String scanner;

  /// The number of pages scanned so far.
  final int pages;

  /// The number of pages handed in so far, `null` as long as the scanner scans.
  final int? sent;

  /// Whether the scanner is done and the pages are on their way.
  bool get sending => sent != null;

  JobProgress _with({int? pages, int? sent}) => JobProgress(
    job: job,
    application: application,
    scanner: scanner,
    pages: pages ?? this.pages,
    sent: sent ?? this.sent,
  );
}

class _JobCancelled implements Exception {
  const _JobCancelled();
}

/// The talk with the application of the active connection.
class _Session {
  _Session(this.connectionId, this.client);

  final String connectionId;
  final InboxClient client;

  JobPoller? poller;
  Timer? retry;
  Duration retryDelay = const Duration(seconds: 5);
  bool closed = false;

  /// The scanners the application was told last, as JSON.
  String? toldScanners;

  bool registering = false;
  bool registerAgain = false;

  void close() {
    closed = true;
    retry?.cancel();
    // The request that waits at the application is given up; the client is closed after it.
    final stopped = poller?.stop() ?? Future<void>.value();
    stopped.whenComplete(client.close);
  }
}

/// Keeps ScanMe connected to document applications: knows the connections, tells the active one
/// about this device and its scanners, hands scans in and does the scans the application asks
/// for.
class InboxController extends ChangeNotifier {
  InboxController({this._openStore = openConnectionStore});

  final Future<ConnectionStore> Function() _openStore;

  ConnectionStore? _store;
  String _deviceId = '';
  String _deviceName = 'ScanMe';
  String? _appVersion;

  List<Connection> _connections = const [];
  String? _activeId;
  _Session? _session;
  Registration? _registration;
  List<ScanTarget> _targets = const [];
  String? _problem;
  bool _needsSignIn = false;
  bool _disposed = false;

  List<Scanner> _scanners = const [];
  final _features = <String, ScannerFeatures>{};
  Timer? _scannersChanged;

  Future<void> _jobs = Future.value();
  JobProgress? _job;
  StreamSubscription<Uint8List>? _jobScan;
  Completer<void>? _jobScanned;
  String? _jobMessage;

  /// Tells whether the person is scanning by hand right now. A job is refused then.
  bool Function()? isBusy;

  /// Scans for an application with a scanner as the options say. Without it the scanner is asked
  /// as it is; the home page fills in what the profile of the scanner knows, the paper size and
  /// what is done to a page after the scan.
  Stream<Uint8List> Function(Scanner scanner, ScanOptions options)? scanWith;

  /// Whether the stored connections have been read.
  bool get ready => _store != null;

  /// The applications ScanMe is connected to.
  List<Connection> get connections => _connections;

  /// The connection scans are handed in to, or `null` if there is none.
  Connection? get active => _connections.where((c) => c.id == _activeId).firstOrNull;

  /// Whether the application of the active connection knows this device right now.
  bool get registered => _registration != null;

  /// The places of the active application a scan can be put.
  List<ScanTarget> get targets => _targets;

  /// Why the active connection does not work at the moment, in words for the person, or `null`.
  String? get problem => _problem;

  /// Whether the application does not accept the access any more: the person has to connect
  /// again.
  bool get needsSignIn => _needsSignIn;

  /// The scan an application asked for that is being done, or `null`.
  JobProgress? get job => _job;

  /// How the last scan an application asked for ended, or `null`.
  String? get jobMessage => _jobMessage;

  void _changed() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Reads the stored connections and takes up the talk with the active application.
  Future<void> init() async {
    try {
      final store = await _openStore();
      _deviceId = await store.deviceId();
      _connections = await store.connections();
      _activeId = await store.activeId();
      if (active == null) {
        _activeId = _connections.firstOrNull?.id;
      }
      await _describeDevice();
      _store = store;
    } on Exception catch (error) {
      _problem = 'The connections cannot be read: $error';
      _changed();
      return;
    }
    _startSession();
    _changed();
  }

  Future<void> _describeDevice() async {
    try {
      _deviceName = Platform.localHostname;
      if (Platform.isAndroid) {
        _deviceName = (await DeviceInfoPlugin().androidInfo).model;
      } else if (Platform.isIOS) {
        _deviceName = (await DeviceInfoPlugin().iosInfo).name;
      }
    } on Exception {
      // The name found so far has to do.
    }
    try {
      _appVersion = (await PackageInfo.fromPlatform()).version;
    } on Exception {
      // The application does without.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _scannersChanged?.cancel();
    _session?.close();
    _jobScan?.cancel();
    super.dispose();
  }

  // ---- The scanners of this device.

  /// Takes note of the scanners this device reaches. The application is told when the list has
  /// changed.
  void setScanners(List<Scanner> scanners) {
    _scanners = List.of(scanners);
    // Scanners are found one by one: wait until the list has settled.
    _scannersChanged?.cancel();
    _scannersChanged = Timer(const Duration(seconds: 1), () {
      final session = _session;
      if (session != null && session.toldScanners != null) {
        _register(session, onlyIfScannersChanged: true);
      }
    });
  }

  Future<ScannerFeatures> _featuresOf(Scanner scanner) async =>
      _features[scannerIdOf(scanner)] ??= await scannerFeaturesOf(scanner);

  Future<List<ScannerDescription>> _describeScanners() async {
    final scanners = <String, Scanner>{};
    for (final scanner in _scanners) {
      scanners.putIfAbsent(scannerIdOf(scanner), () => scanner);
    }
    return Future.wait([
      for (final MapEntry(key: id, value: scanner) in scanners.entries)
        _featuresOf(scanner).then(
          (features) => ScannerDescription(
            id: id,
            name: scanner.name,
            // The camera calls its kind "this device", which says nothing to the application.
            kind: id == cameraScannerId ? 'Camera' : scanner.kind,
            feeder: features.feeder,
            duplex: features.duplex,
          ),
        ),
    ]);
  }

  Future<DeviceDescription> _describe() async => DeviceDescription(
    name: _deviceName,
    platform: Platform.operatingSystem,
    appVersion: _appVersion,
    scanners: await _describeScanners(),
  );

  // ---- The talk with the active application.

  InboxClient _clientFor(String connectionId, Uri endpoint, Credential credential) =>
      InboxClient(endpoint, switch (credential) {
        AccessTokenCredential(:final token) => FixedToken(token),
        OAuthCredential() => OAuthCredentials(
          tokenEndpoint: credential.tokenEndpoint,
          resource: credential.resource,
          clientId: credential.clientId,
          tokens: credential.tokens,
          onChanged: (tokens) => _tokensChanged(connectionId, tokens),
        ),
      });

  /// Stores renewed tokens at once: the refresh token used so far is spent.
  Future<void> _tokensChanged(String connectionId, OAuthTokens tokens) async {
    final index = _connections.indexWhere((c) => c.id == connectionId);
    if (index < 0) {
      return;
    }
    final connection = _connections[index];
    final credential = connection.credential;
    if (credential is! OAuthCredential) {
      return;
    }
    final renewed = connection.copyWith(credential: credential.withTokens(tokens));
    _connections = [..._connections]..[index] = renewed;
    await _store?.saveSecret(renewed);
  }

  void _startSession() {
    _session?.close();
    _session = null;
    _registration = null;
    _targets = const [];
    _problem = null;
    _needsSignIn = false;
    final connection = active;
    if (connection == null) {
      return;
    }
    final session = _Session(
      connection.id,
      _clientFor(connection.id, connection.endpoint, connection.credential),
    );
    _session = session;
    _register(session);
  }

  /// Tells the application about this device and starts fetching its jobs. Tried again later if
  /// the application cannot be reached.
  Future<void> _register(_Session session, {bool onlyIfScannersChanged = false}) async {
    if (session.registering) {
      session.registerAgain = true;
      return;
    }
    session.registering = true;
    session.retry?.cancel();
    try {
      final device = await _describe();
      final scanners = jsonEncode(device.scanners);
      if (session.closed || (onlyIfScannersChanged && scanners == session.toldScanners)) {
        return;
      }
      final registration = await session.client.register(_deviceId, device);
      if (session.closed) {
        return;
      }
      session.toldScanners = scanners;
      session.retryDelay = const Duration(seconds: 5);
      _registration = registration;
      _targets = registration.targets;
      _problem = null;
      _needsSignIn = false;
      await _noteNames(session.connectionId, registration);
      session.poller ??= JobPoller(
        session.client,
        _deviceId,
        onJob: (job) => _jobs = _jobs.then((_) => _runJob(session, job)),
        onError: (error) => _pollFailed(session, error),
      );
      session.poller!.start();
    } on Object catch (error) {
      if (session.closed) {
        return;
      }
      _failed(error);
      if (!_needsSignIn) {
        // Tried again, later after every failure.
        session.retry = Timer(session.retryDelay, () => _register(session));
        final next = session.retryDelay * 2;
        session.retryDelay = next > const Duration(minutes: 2) ? const Duration(minutes: 2) : next;
      }
    } finally {
      session.registering = false;
      _changed();
      if (session.registerAgain && !session.closed) {
        session.registerAgain = false;
        unawaited(_register(session, onlyIfScannersChanged: true));
      }
    }
  }

  void _failed(Object error) {
    _problem = describeError(error);
    if (error is InboxException && error.isUnauthorized) {
      _needsSignIn = true;
      _registration = null;
    }
  }

  /// The application names itself and the person: keep both for showing the connection.
  Future<void> _noteNames(String connectionId, Registration registration) async {
    final index = _connections.indexWhere((c) => c.id == connectionId);
    if (index < 0) {
      return;
    }
    final connection = _connections[index];
    final application = registration.application.isEmpty ? connection.application : registration.application;
    final user = registration.userLabel.isEmpty ? connection.userLabel : registration.userLabel;
    if (application == connection.application && user == connection.userLabel) {
      return;
    }
    final renamed = connection.copyWith(application: application, userLabel: user);
    _connections = [..._connections]..[index] = renamed;
    await _store?.save(renamed);
  }

  bool _pollFailed(_Session session, Object? error) {
    if (session.closed) {
      return false;
    }
    if (error == null) {
      _problem = null;
      _changed();
      return true;
    }
    _failed(error);
    _changed();
    if (_needsSignIn) {
      return false;
    }
    if (error is InboxException && error.status == 404) {
      // The application does not know the device any more.
      unawaited(_register(session));
    }
    return true;
  }

  // ---- Connecting.

  /// Asks the endpoint what it is.
  Future<InboxInfo> probe(Uri endpoint) => InboxClient.probe(endpoint);

  /// Connects to the application at [endpoint] with a personal access token and makes that the
  /// active connection.
  Future<void> connectWithToken(Uri endpoint, InboxInfo info, String token) =>
      _adopt(endpoint, info, AccessTokenCredential(token.trim()));

  /// Lets the person sign in at the application at [endpoint] in the browser and makes that the
  /// active connection. Completing [cancel] gives the sign-in up.
  Future<void> signIn(Uri endpoint, InboxInfo info, {Future<void>? cancel}) async {
    final metadata = info.resourceMetadata;
    if (metadata == null) {
      throw OAuthException('not_supported', 'The application takes access tokens only.');
    }
    const redirect = LoopbackRedirect();
    final oauth = OAuthClient(await OAuthServer.discover(metadata));
    try {
      // ScanMe registers once per server and keeps the client ID with the connection.
      final known = _connections.where((c) => c.endpoint == endpoint).firstOrNull?.credential;
      final clientId = known is OAuthCredential && known.tokenEndpoint == oauth.server.tokenEndpoint
          ? known.clientId
          : await oauth.register(redirectUri: redirect.registeredUri);
      final tokens = await oauth.authorize(
        clientId: clientId,
        redirect: redirect,
        cancel: cancel,
        openBrowser: (uri) async {
          if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
            throw OAuthException('no_browser', 'The browser could not be opened.');
          }
        },
      );
      await _adopt(
        endpoint,
        info,
        OAuthCredential(
          clientId: clientId,
          tokenEndpoint: oauth.server.tokenEndpoint,
          resource: oauth.server.resource,
          tokens: tokens,
        ),
      );
    } finally {
      oauth.close();
    }
  }

  /// Tries the credential by registering this device, and keeps the connection if that works.
  /// A connection to the same endpoint is replaced.
  Future<void> _adopt(Uri endpoint, InboxInfo info, Credential credential) async {
    final store = _store;
    if (store == null) {
      throw StateError('The connections have not been read yet.');
    }
    final known = _connections.where((c) => c.endpoint == endpoint).firstOrNull;
    final id = known?.id ?? newUuid();

    final client = _clientFor(id, endpoint, credential);
    final Registration registration;
    try {
      registration = await client.register(_deviceId, await _describe());
    } finally {
      client.close();
    }

    final connection = Connection(
      id: id,
      endpoint: endpoint,
      application: registration.application.isEmpty ? info.application : registration.application,
      userLabel: registration.userLabel,
      credential: credential,
      defaultTarget: known?.defaultTarget,
    );
    await store.save(connection);
    await store.setActive(id);
    _connections = [
      for (final other in _connections)
        if (other.id != id) other,
      connection,
    ];
    _activeId = id;
    _startSession();
    _changed();
  }

  /// Makes a connection the one scans are handed in to.
  Future<void> activate(String connectionId) async {
    if (connectionId == _activeId || !_connections.any((c) => c.id == connectionId)) {
      return;
    }
    _activeId = connectionId;
    await _store?.setActive(connectionId);
    _startSession();
    _changed();
  }

  /// Forgets a connection, after telling the application that this device is gone. The access
  /// itself stays valid until the person revokes it in the application.
  Future<void> remove(String connectionId) async {
    final connection = _connections.where((c) => c.id == connectionId).firstOrNull;
    if (connection == null) {
      return;
    }
    final wasActive = connectionId == _activeId;
    if (wasActive) {
      _session?.close();
      _session = null;
    }
    final client = _clientFor(connection.id, connection.endpoint, connection.credential);
    try {
      await client.signOff(_deviceId).timeout(const Duration(seconds: 10));
    } on Exception {
      // The application cannot be told: the device stays listed there.
    } finally {
      client.close();
    }
    await _store?.remove(connectionId);
    _connections = [
      for (final other in _connections)
        if (other.id != connectionId) other,
    ];
    if (wasActive) {
      _activeId = _connections.firstOrNull?.id;
      await _store?.setActive(_activeId);
      _startSession();
    }
    _changed();
  }

  // ---- Handing in.

  /// Asks the active application anew where a scan can be put.
  Future<void> refreshTargets() async {
    final session = _session;
    if (session == null) {
      return;
    }
    final targets = await session.client.targets();
    if (!session.closed) {
      _targets = targets;
      _changed();
    }
  }

  /// Remembers the target a scan goes to if the person chooses no other one.
  Future<void> setDefaultTarget(String? target) async {
    final index = _connections.indexWhere((c) => c.id == _activeId);
    if (index < 0 || _connections[index].defaultTarget == target) {
      return;
    }
    final changed = _connections[index].copyWith(defaultTarget: () => target);
    _connections = [..._connections]..[index] = changed;
    await _store?.save(changed);
    _changed();
  }

  /// Hands the [pages] in to the active application. [onProgress] is told how many pages the
  /// application has.
  Future<Submission> send(
    List<Uint8List> pages, {
    String? target,
    String? title,
    void Function(int sent)? onProgress,
  }) async {
    final session = _session;
    if (session == null) {
      throw StateError('No application is connected.');
    }
    try {
      return await session.client.handIn(
        device: _deviceId,
        pages: pages,
        target: target,
        title: title,
        onProgress: onProgress,
      );
    } on InboxException catch (error) {
      if (error.isUnauthorized && !session.closed) {
        _failed(error);
        _changed();
      } else if (error.status == 404 && (error.error == 'unknown_device' || error.error == 'not_found') && !session.closed) {
        // Maybe the application does not know the device any more.
        unawaited(_register(session));
      }
      rethrow;
    }
  }

  // ---- Scanning for the application.

  Future<void> _runJob(_Session session, ScanJob job) async {
    Future<void> fail(String message) async {
      _jobMessage = message;
      try {
        await session.client.fail(job.id, message);
      } on Exception catch (error) {
        debugPrint('The job ${job.id} could not be reported as failed: $error');
      }
    }

    final application =
        _connections.where((c) => c.id == session.connectionId).firstOrNull?.application ?? '';
    final scanner = _scanners.where((s) => scannerIdOf(s) == job.scanner).firstOrNull;
    if (scanner == null) {
      await fail('The device does not reach the scanner "${job.scanner}" at the moment.');
      _changed();
      return;
    }
    if (isBusy?.call() ?? false) {
      await fail('The device is scanning something else right now.');
      _changed();
      return;
    }

    _jobMessage = null;
    _job = JobProgress(job: job, application: application, scanner: scanner.name);
    _changed();
    final pages = <Uint8List>[];
    try {
      // Both sides only if the scanner does that: otherwise every page is a sheet of its own.
      final duplex = job.duplex && job.source == ScanSource.feeder && (await _featuresOf(scanner)).duplex;

      final scanned = Completer<void>();
      _jobScanned = scanned;
      final options = ScanOptions(
        source: job.source,
        resolution: job.resolution,
        // Black and white is not scanned: gray is the nearest to it.
        color: job.mode == ScanMode.color ? ScanColor.color : ScanColor.gray,
        duplex: duplex,
      );
      _jobScan = (scanWith?.call(scanner, options) ?? scanner.scan(options))
          .listen(
            (page) {
              pages.add(page);
              _job = _job?._with(pages: pages.length);
              _changed();
            },
            onError: (Object error) {
              if (!scanned.isCompleted) {
                scanned.completeError(error);
              }
            },
            onDone: () {
              if (!scanned.isCompleted) {
                scanned.complete();
              }
            },
            cancelOnError: true,
          );
      try {
        await scanned.future;
      } finally {
        _jobScan = null;
        _jobScanned = null;
      }
      if (pages.isEmpty) {
        await fail('No page was scanned.');
        return;
      }

      _job = _job?._with(sent: 0);
      _changed();
      await session.client.handIn(
        device: _deviceId,
        pages: pages,
        job: job.id,
        sheetOf: (index) => duplex ? index ~/ 2 : index,
        onProgress: (sent) {
          _job = _job?._with(sent: sent);
          _changed();
        },
      );
      _jobMessage =
          '${pages.length} ${pages.length == 1 ? 'page' : 'pages'} scanned for '
          '${application.isEmpty ? 'the application' : application}.';
    } on _JobCancelled {
      await fail('The scan was cancelled on the device.');
    } on Object catch (error) {
      await fail(describeError(error));
    } finally {
      _job = null;
      _changed();
    }
  }

  /// Gives up the scan that is being done for an application, as long as the scanner scans.
  Future<void> cancelJob() async {
    final scan = _jobScan;
    final scanned = _jobScanned;
    if (scan == null || scanned == null || scanned.isCompleted) {
      return;
    }
    scanned.completeError(const _JobCancelled());
    await scan.cancel();
  }

  /// Takes the note about the last job away.
  void dismissJobMessage() {
    _jobMessage = null;
    _changed();
  }
}
