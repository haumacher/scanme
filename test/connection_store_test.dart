import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:scanme/inbox/connection.dart';
import 'package:scanme/inbox/connection_store.dart';
import 'package:scanme/inbox/oauth.dart';
import 'package:scanme/storage/file_secret_store.dart';

class _Memory implements Settings, SecretStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

void main() {
  late _Memory settings;
  late _Memory secrets;
  late ConnectionStore store;

  setUp(() {
    settings = _Memory();
    secrets = _Memory();
    store = ConnectionStore(settings, secrets);
  });

  final withToken = Connection(
    id: 'c-1',
    endpoint: Uri.parse('https://host.example/app/scan'),
    application: 'Scriniarius',
    userLabel: 'Bernhard Haumacher',
    credential: const AccessTokenCredential('tlpat_secret'),
    defaultTarget: 'scriniarius:Dossier:1234',
  );

  final signedIn = Connection(
    id: 'c-2',
    endpoint: Uri.parse('https://other.example/scan'),
    application: 'Other',
    userLabel: 'bhu',
    credential: OAuthCredential(
      clientId: 'client-1',
      tokenEndpoint: Uri.parse('https://other.example/oauth/token'),
      resource: 'https://other.example/scan',
      tokens: OAuthTokens(
        accessToken: 'tloat_secret',
        refreshToken: 'refresh_secret',
        expiresAt: DateTime.utc(2026, 12, 20, 15),
      ),
    ),
  );

  test('makes up the device ID once', () async {
    final id = await store.deviceId();

    expect(id, matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
    expect(await store.deviceId(), id);
    expect(await ConnectionStore(settings, secrets).deviceId(), id);
    expect(newUuid(), isNot(id));
  });

  test('keeps the connections with their credentials', () async {
    await store.save(withToken);
    await store.save(signedIn);
    await store.setActive('c-2');

    final read = await ConnectionStore(settings, secrets).connections();

    expect(read.map((c) => c.id), ['c-1', 'c-2']);
    expect(read[0].endpoint, withToken.endpoint);
    expect(read[0].application, 'Scriniarius');
    expect(read[0].userLabel, 'Bernhard Haumacher');
    expect(read[0].defaultTarget, 'scriniarius:Dossier:1234');
    expect((read[0].credential as AccessTokenCredential).token, 'tlpat_secret');

    final credential = read[1].credential as OAuthCredential;
    expect(credential.clientId, 'client-1');
    expect(credential.tokenEndpoint.toString(), 'https://other.example/oauth/token');
    expect(credential.resource, 'https://other.example/scan');
    expect(credential.tokens.accessToken, 'tloat_secret');
    expect(credential.tokens.refreshToken, 'refresh_secret');
    expect(credential.tokens.expiresAt, DateTime.utc(2026, 12, 20, 15));
    expect(read[1].defaultTarget, isNull);
    expect(await store.activeId(), 'c-2');
  });

  test('puts no secret into the settings', () async {
    await store.save(withToken);
    await store.save(signedIn);

    final open = settings.values.values.join();
    expect(open, isNot(contains('secret')));
    expect(open, contains('client-1'));
    expect(secrets.values.values.join(), allOf(contains('tlpat_secret'), contains('refresh_secret')));
  });

  test('replaces a connection that is saved again', () async {
    await store.save(withToken);
    await store.save(withToken.copyWith(userLabel: 'Somebody', defaultTarget: () => null));

    final read = await store.connections();
    expect(read.single.userLabel, 'Somebody');
    expect(read.single.defaultTarget, isNull);
  });

  test('stores renewed tokens', () async {
    await store.save(signedIn);
    final credential = signedIn.credential as OAuthCredential;
    await store.saveSecret(
      signedIn.copyWith(
        credential: credential.withTokens(OAuthTokens(accessToken: 'tloat_2', refreshToken: 'refresh_2')),
      ),
    );

    final read = (await store.connections()).single.credential as OAuthCredential;
    expect(read.tokens.accessToken, 'tloat_2');
    expect(read.tokens.refreshToken, 'refresh_2');
    expect(read.clientId, 'client-1');
  });

  test('forgets a connection with its secret', () async {
    await store.save(withToken);
    await store.save(signedIn);
    await store.setActive('c-1');

    await store.remove('c-1');

    expect((await store.connections()).map((c) => c.id), ['c-2']);
    expect(secrets.values.keys, hasLength(1));
    expect(await store.activeId(), isNull);
  });

  test('keeps a connection whose secret got lost, with a credential that is refused', () async {
    await store.save(withToken);
    await store.save(signedIn);
    secrets.values.clear();

    final read = await store.connections();

    expect((read[0].credential as AccessTokenCredential).token, '');
    expect((read[1].credential as OAuthCredential).tokens.accessToken, '');
    expect((read[1].credential as OAuthCredential).tokens.refreshToken, isNull);
  });

  test('survives settings that cannot be read', () async {
    settings.values['inbox.connections'] = '{broken';
    expect(await store.connections(), isEmpty);
    settings.values['inbox.connections'] = jsonEncode([
      'x',
      {'id': 1},
      withToken.toJson(),
    ]);
    expect((await store.connections()).single.id, 'c-1');
  });

  group('FileSecretStore', () {
    late Directory directory;

    setUp(() async => directory = await Directory.systemTemp.createTemp('scanme-test'));
    tearDown(() => directory.delete(recursive: true));

    test('keeps secrets in a file only the owner can read', () async {
      final file = File('${directory.path}/support/secrets.json');
      final secrets = FileSecretStore(file);

      expect(await secrets.read('a'), isNull);
      await Future.wait([secrets.write('a', 'one'), secrets.write('b', 'two'), secrets.write('c', 'three')]);

      final reopened = FileSecretStore(file);
      expect(await reopened.read('a'), 'one');
      expect(await reopened.read('b'), 'two');
      await reopened.delete('b');
      await reopened.delete('nothing');
      expect(await FileSecretStore(file).read('b'), isNull);
      expect(await FileSecretStore(file).read('c'), 'three');

      if (!Platform.isWindows) {
        expect(file.statSync().mode & 0x1ff, 0x180, reason: 'mode 600');
      }
      expect(directory.listSync(recursive: true).whereType<File>(), hasLength(1));
    });

    test('starts anew from a file that cannot be read', () async {
      final file = File('${directory.path}/secrets.json')..writeAsStringSync('not json');
      final secrets = FileSecretStore(file);

      expect(await secrets.read('a'), isNull);
      await secrets.write('a', 'one');
      expect(await secrets.read('a'), 'one');
    });
  });
}
