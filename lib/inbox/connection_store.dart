import 'dart:convert';
import 'dart:math';

import 'connection.dart';

/// Keeps short texts that anybody may read, such as the settings of the program.
abstract interface class Settings {
  Future<String?> read(String key);

  Future<void> write(String key, String value);

  Future<void> delete(String key);
}

/// Keeps short texts that nobody else may read, such as tokens.
abstract interface class SecretStore {
  Future<String?> read(String key);

  Future<void> write(String key, String value);

  Future<void> delete(String key);
}

/// A new random UUID (version 4).
String newUuid([Random? random]) {
  final source = random ?? Random.secure();
  final bytes = [for (var n = 0; n < 16; n++) source.nextInt(256)];
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = [for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0')].join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// Remembers the applications ScanMe is connected to, which of them is the active one, and the
/// identifier of this device.
///
/// The tokens go to the [SecretStore], everything else to the [Settings].
class ConnectionStore {
  ConnectionStore(this._settings, this._secrets);

  static const _connectionsKey = 'inbox.connections';
  static const _activeKey = 'inbox.active';
  static const _deviceKey = 'inbox.deviceId';

  final Settings _settings;
  final SecretStore _secrets;

  static String _secretKey(String connectionId) => 'inbox.connection.$connectionId';

  /// The identifier of this installation, made up at the first call and the same ever after.
  Future<String> deviceId() async {
    final known = await _settings.read(_deviceKey);
    if (known != null && known.isNotEmpty) {
      return known;
    }
    final created = newUuid();
    await _settings.write(_deviceKey, created);
    return created;
  }

  /// The connections, in the order they were made.
  Future<List<Connection>> connections() async {
    final connections = <Connection>[];
    for (final entry in await _entries()) {
      final id = entry is Map ? entry['id'] : null;
      final secret = id is String ? await _readSecret(id) : const <String, dynamic>{};
      final connection = Connection.fromJson(entry, secret);
      if (connection != null) {
        connections.add(connection);
      }
    }
    return connections;
  }

  Future<List<Object?>> _entries() async {
    final text = await _settings.read(_connectionsKey);
    if (text == null) {
      return [];
    }
    try {
      final json = jsonDecode(text);
      return json is List ? json : [];
    } on FormatException {
      return [];
    }
  }

  Future<Map<String, dynamic>> _readSecret(String connectionId) async {
    try {
      final text = await _secrets.read(_secretKey(connectionId));
      final json = text == null ? null : jsonDecode(text);
      return json is Map<String, dynamic> ? json : const {};
    } on Exception {
      // A secret that cannot be read is a secret that got lost.
      return const {};
    }
  }

  /// Stores a new connection, or the new state of a known one.
  Future<void> save(Connection connection) async {
    // The secret first: a connection without its token is of no use.
    await _secrets.write(_secretKey(connection.id), jsonEncode(connection.credential.secretToJson()));
    final entries = await _entries();
    final index = entries.indexWhere((entry) => entry is Map && entry['id'] == connection.id);
    if (index < 0) {
      entries.add(connection.toJson());
    } else {
      entries[index] = connection.toJson();
    }
    await _settings.write(_connectionsKey, jsonEncode(entries));
  }

  /// Stores only the secret part of the credential of a known connection, after tokens were
  /// renewed.
  Future<void> saveSecret(Connection connection) =>
      _secrets.write(_secretKey(connection.id), jsonEncode(connection.credential.secretToJson()));

  /// Forgets a connection with its tokens.
  Future<void> remove(String connectionId) async {
    final entries = await _entries();
    entries.removeWhere((entry) => entry is Map && entry['id'] == connectionId);
    await _settings.write(_connectionsKey, jsonEncode(entries));
    await _secrets.delete(_secretKey(connectionId));
    if (await _settings.read(_activeKey) == connectionId) {
      await _settings.delete(_activeKey);
    }
  }

  /// The ID of the connection scans are handed in to, or `null` if none was chosen.
  Future<String?> activeId() => _settings.read(_activeKey);

  /// Makes a connection the one scans are handed in to.
  Future<void> setActive(String? connectionId) =>
      connectionId == null ? _settings.delete(_activeKey) : _settings.write(_activeKey, connectionId);
}
