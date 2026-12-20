import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../inbox/connection_store.dart';
import 'destination.dart';

/// Remembers the destinations the user has set up.
///
/// Passwords and tokens go to the [SecretStore], everything else to the [Settings].
class DestinationStore extends ChangeNotifier {
  DestinationStore(this._settings, this._secrets);

  static const _key = 'destinations';

  final Settings _settings;
  final SecretStore _secrets;

  final _destinations = <Destination>[];
  bool _loaded = false;

  static String _secretKey(String id) => 'destination.$id';

  /// Whether what has been kept is read.
  bool get loaded => _loaded;

  List<Destination> get destinations => List.unmodifiable(_destinations);

  /// The destination with that identifier, `null` if there is none.
  Destination? byId(String? id) => _destinations.where((d) => d.id == id).firstOrNull;

  /// Reads what has been kept. On the first run, the share dialog is set up already if
  /// [addShare] says so.
  Future<void> load({bool addShare = false}) async {
    final kept = await _settings.read(_key);
    _destinations.clear();
    if (kept == null) {
      if (addShare) {
        _destinations.add(Destination(id: Destination.newId(), name: 'Share', kind: 'share'));
        await _write();
      }
    } else {
      for (final entry in jsonDecode(kept) as List) {
        try {
          final json = (entry as Map).cast<String, Object?>();
          _destinations.add(Destination.fromJson(json, secrets: await _readSecrets(json['id'] as String)));
        } on Object catch (error) {
          // Written by another version of the application.
          debugPrint('A destination cannot be read: $error');
        }
      }
    }
    _loaded = true;
    notifyListeners();
  }

  Future<Map<String, String>> _readSecrets(String id) async {
    final kept = await _secrets.read(_secretKey(id));
    if (kept == null) {
      return const {};
    }
    return {for (final entry in (jsonDecode(kept) as Map).entries) '${entry.key}': '${entry.value}'};
  }

  Future<void> _write() => _settings.write(_key, jsonEncode([for (final d in _destinations) d.toJson()]));

  /// Keeps [destination], in place of the one with the same identifier if there is one.
  Future<void> save(Destination destination) async {
    final index = _destinations.indexWhere((d) => d.id == destination.id);
    if (index < 0) {
      _destinations.add(destination);
    } else {
      _destinations[index] = destination;
    }
    notifyListeners();
    if (destination.secrets.isEmpty) {
      await _secrets.delete(_secretKey(destination.id));
    } else {
      await _secrets.write(_secretKey(destination.id), jsonEncode(destination.secrets));
    }
    await _write();
  }

  /// Keeps something a delivery has found out about the destination with that identifier.
  Future<void> remember(String id, String key, String value) async {
    final index = _destinations.indexWhere((d) => d.id == id);
    if (index < 0) {
      return;
    }
    _destinations[index] = _destinations[index].withSetting(key, value);
    notifyListeners();
    await _write();
  }

  Future<void> remove(Destination destination) async {
    _destinations.removeWhere((d) => d.id == destination.id);
    notifyListeners();
    await _secrets.delete(_secretKey(destination.id));
    await _write();
  }
}
