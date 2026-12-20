import 'dart:convert';
import 'dart:io';

import '../inbox/connection_store.dart';

/// Keeps secrets in a file only the owner may read (mode 600).
///
/// This is what is left where the system has no keyring. The secrets are not encrypted.
class FileSecretStore implements SecretStore {
  FileSecretStore(this.file);

  final File file;

  Future<void> _last = Future.value();

  /// Runs one change after the other, so that two of them do not overwrite each other.
  Future<T> _locked<T>(Future<T> Function() action) {
    final result = _last.then((_) => action());
    _last = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Map<String, dynamic>> _load() async {
    if (!await file.exists()) {
      return {};
    }
    try {
      final json = jsonDecode(await file.readAsString());
      return json is Map<String, dynamic> ? json : {};
    } on FormatException {
      return {};
    }
  }

  Future<void> _store(Map<String, dynamic> secrets) async {
    await file.parent.create(recursive: true);
    // The new content is written beside the file and moved over it, so that a crash leaves either
    // the old or the new secrets. The file is closed to others before a secret is in it.
    final next = File('${file.path}.new');
    await next.writeAsString('', flush: true);
    await _protect(next);
    await next.writeAsString(jsonEncode(secrets), flush: true);
    await next.rename(file.path);
  }

  static Future<void> _protect(File file) async {
    if (Platform.isWindows) {
      // The application data of a Windows account is closed to other accounts as it is.
      return;
    }
    final result = await Process.run('chmod', ['600', file.path]);
    if (result.exitCode != 0) {
      throw FileSystemException('The file of the secrets cannot be closed to others', file.path);
    }
  }

  @override
  Future<String?> read(String key) => _locked(() async {
    final value = (await _load())[key];
    return value is String ? value : null;
  });

  @override
  Future<void> write(String key, String value) => _locked(() async {
    final secrets = await _load();
    secrets[key] = value;
    await _store(secrets);
  });

  @override
  Future<void> delete(String key) => _locked(() async {
    final secrets = await _load();
    if (secrets.remove(key) != null) {
      await _store(secrets);
    }
  });
}
