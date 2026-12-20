import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

import '../output/scan_files.dart';
import 'destination.dart';
import 'http_support.dart';

/// A directory of a machine that is reached over SSH (SFTP): a server, many a NAS.
///
/// The key of the machine is remembered when it is seen for the first time. A machine that
/// shows another key later is not talked to: it may be another machine.
class SftpKind extends DestinationKind {
  const SftpKind();

  /// The setting that keeps the key of the machine: its kind and its fingerprint.
  static const hostKeySetting = 'hostKey';

  @override
  String get id => 'sftp';

  @override
  String get label => 'SFTP';

  @override
  String get description => 'A directory of a machine reached over SSH';

  @override
  List<DestinationField> get fields => const [
    DestinationField('host', 'Machine', hint: 'nas.example.com'),
    DestinationField('port', 'Port', type: FieldType.number, initial: '22'),
    DestinationField('user', 'User name'),
    DestinationField('password', 'Password', type: FieldType.secret),
    DestinationField(
      'directory',
      'Directory',
      optional: true,
      hint: 'scans',
      helper: 'From the home directory, or from the root with a slash in front. It is made if missing.',
    ),
  ];

  @override
  bool get canCheck => true;

  @override
  String placeOf(Destination destination) {
    final directory = destination['directory'];
    return directory.isEmpty ? destination['host'] : '${destination['host']}:$directory';
  }

  Future<T> _connected<T>(
    Destination destination,
    Remember? remember,
    Future<T> Function(SftpClient sftp) talk,
  ) async {
    final host = destination['host'];
    final port = int.tryParse(destination['port']) ?? 22;
    final known = destination[hostKeySetting];
    String? seen;
    SSHClient? client;

    // Whether the machine has shown another key than the one remembered.
    bool changed() => known.isNotEmpty && seen != null && seen != known;
    DeliveryException otherKey() => DeliveryException(
      'The machine shows another key than the first time ($seen). It may be another machine. '
      'If the machine was set up anew, set this destination up again.',
    );

    try {
      final socket = await SSHSocket.connect(host, port, timeout: askTimeout);
      client = SSHClient(
        socket,
        username: destination['user'],
        onPasswordRequest: () => destination['password'],
        onVerifyHostKey: (type, fingerprint) {
          seen = '$type ${_readable(fingerprint)}';
          return known.isEmpty || known == seen;
        },
      );
      final sftp = await client.sftp().timeout(askTimeout);
      if (known.isEmpty && seen != null) {
        remember?.call(hostKeySetting, seen!);
      }
      try {
        return await talk(sftp);
      } finally {
        await sftp.close();
      }
    } on SSHAuthError {
      if (changed()) {
        throw otherKey();
      }
      throw const DeliveryException('The machine does not accept the user name and the password.');
    } on SftpStatusError catch (error) {
      throw DeliveryException(
        error.code == SftpStatusCode.permissionDenied
            ? 'The user may not write there.'
            : 'The machine refused: ${error.message}',
      );
    } on TimeoutException {
      throw const DeliveryException('The machine does not answer.');
    } on SocketException {
      throw const DeliveryException(
        'The machine cannot be reached. Check the name, the port and the network.',
      );
    } on SSHError catch (error) {
      if (changed()) {
        throw otherKey();
      }
      throw DeliveryException('The talk with the machine broke off: $error');
    } finally {
      client?.close();
    }
  }

  static String _readable(Uint8List fingerprint) {
    final text = utf8.decode(fingerprint, allowMalformed: true);
    if (text.startsWith('SHA256:') || text.startsWith('MD5:')) {
      return text;
    }
    return [for (final byte in fingerprint) byte.toRadixString(16).padLeft(2, '0')].join(':');
  }

  /// Makes the directory and those above it that are missing.
  static Future<void> _makeDirectory(SftpClient sftp, String directory) async {
    var path = directory.startsWith('/') ? '/' : '';
    for (final part in directory.split('/').where((part) => part.isNotEmpty)) {
      path = path.isEmpty || path == '/' ? '$path$part' : '$path/$part';
      if (!await _exists(sftp, path)) {
        await sftp.mkdir(path);
      }
    }
  }

  static Future<bool> _exists(SftpClient sftp, String path) async {
    try {
      await sftp.stat(path);
      return true;
    } on SftpStatusError catch (error) {
      if (error.code == SftpStatusCode.noSuchFile) {
        return false;
      }
      rethrow;
    }
  }

  @override
  Future<String> deliver(
    Destination destination,
    List<ScanFile> files, {
    DeliveryProgress? onProgress,
    Remember? remember,
  }) {
    final directory = destination['directory'];
    return _connected(destination, remember, (sftp) async {
      if (directory.isNotEmpty) {
        await _makeDirectory(sftp, directory);
      }
      final names = <String>[];
      for (final file in files) {
        var name = file.name;
        String path() => directory.isEmpty ? name : '${directory.replaceAll(RegExp(r'/+$'), '')}/$name';
        // A file of that name that is there already is not written over.
        for (var number = 2; number <= 20 && await _exists(sftp, path()); number++) {
          name = numbered(file.name, number);
        }
        final remote = await sftp.open(
          path(),
          mode: SftpFileOpenMode.create | SftpFileOpenMode.write | SftpFileOpenMode.exclusive,
        );
        try {
          await remote.writeBytes(file.bytes).timeout(sendTimeout);
        } finally {
          await remote.close();
        }
        names.add(name);
        onProgress?.call(names.length);
      }
      return delivered(names, 'on ${placeOf(destination)}');
    });
  }

  @override
  Future<String> check(Destination destination, {Remember? remember}) {
    final directory = destination['directory'];
    return _connected(destination, remember, (sftp) async {
      if (directory.isEmpty || await _exists(sftp, directory)) {
        return 'The machine accepts the sign-in and the directory is there.';
      }
      return 'The machine accepts the sign-in. The directory is not there yet; it is made with the first scan.';
    });
  }
}
