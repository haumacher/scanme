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
