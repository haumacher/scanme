import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../destination/destination_store.dart';
import '../destination/share_destination.dart';
import '../inbox/connection_store.dart';
import 'file_secret_store.dart';

/// The settings of the program as the system keeps them for it.
class PreferenceSettings implements Settings {
  PreferenceSettings(this._preferences);

  final SharedPreferences _preferences;

  @override
  Future<String?> read(String key) async => _preferences.getString(key);

  @override
  Future<void> write(String key, String value) => _preferences.setString(key, value);

  @override
  Future<void> delete(String key) => _preferences.remove(key);
}

/// The keyring of the system: the Keystore of Android, the Keychain of iOS, the credential store
/// of Windows, the secret service of a Linux desktop (libsecret).
class KeyringSecretStore implements SecretStore {
  const KeyringSecretStore([this._storage = const FlutterSecureStorage()]);

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// The name of the file that keeps the secrets where there is no keyring.
const secretsFileName = 'secrets.json';

/// Where the tokens are kept on this machine.
///
/// That is the keyring of the system. A Linux machine may have none that can be used: no secret
/// service runs, or it is locked and nobody is there to unlock it. The tokens are kept in a file
/// of the application support directory then, readable by the owner only. Once that file exists
/// it stays in use, so that the tokens do not get lost when the keyring comes and goes.
///
/// Everybody gets the same store, so that two writers do not overwrite each other.
Future<SecretStore> openSecretStore() => _secretStore ??= _openSecretStore();

Future<SecretStore>? _secretStore;

Future<SecretStore> _openSecretStore() async {
  const keyring = KeyringSecretStore();
  if (!Platform.isLinux) {
    return keyring;
  }
  final directory = await getApplicationSupportDirectory();
  final file = File('${directory.path}${Platform.pathSeparator}$secretsFileName');
  if (await file.exists()) {
    return FileSecretStore(file);
  }
  try {
    const probe = 'inbox.probe';
    await keyring.write(probe, 'ok').timeout(const Duration(seconds: 30));
    final read = await keyring.read(probe).timeout(const Duration(seconds: 30));
    if (read == 'ok') {
      return keyring;
    }
  } on Exception catch (error) {
    debugPrint('The keyring cannot be used: $error');
  }
  debugPrint('Tokens are kept in ${file.path}');
  return FileSecretStore(file);
}

/// The store of the destinations of this installation.
Future<DestinationStore> openDestinationStore() async {
  final preferences = await SharedPreferences.getInstance();
  final store = DestinationStore(PreferenceSettings(preferences), await openSecretStore());
  await store.load(addShare: const ShareKind().supported && (Platform.isAndroid || Platform.isIOS));
  return store;
}

/// The store of the connections of this installation.
Future<ConnectionStore> openConnectionStore() async {
  final preferences = await SharedPreferences.getInstance();
  return ConnectionStore(PreferenceSettings(preferences), await openSecretStore());
}
