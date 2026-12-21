import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:scanme/destination/destination.dart';
import 'package:scanme/destination/destination_store.dart';
import 'package:scanme/destination/folder_destination.dart';
import 'package:scanme/destination/http_support.dart';
import 'package:scanme/destination/http_upload_destination.dart';
import 'package:scanme/destination/paperless_destination.dart';
import 'package:scanme/destination/s3_destination.dart';
import 'package:scanme/destination/sftp_destination.dart';
import 'package:scanme/destination/webdav_destination.dart';
import 'package:scanme/storage/stores.dart';
import 'package:scanme/output/scan_files.dart';

class MemoryStore implements Settings, SecretStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

ScanFile file(String name, [String content = 'pdf']) =>
    ScanFile(name, 'application/pdf', Uint8List.fromList(utf8.encode(content)));

Destination destination(
  String kind,
  Map<String, String> settings, [
  Map<String, String> secrets = const {},
]) => Destination(id: 'd', name: 'Test', kind: kind, settings: settings, secrets: secrets);

void main() {
  group('WebDAV', () {
    final cloud = destination(
      'webdav',
      {'url': 'https://cloud.example.com/remote.php/dav/files/me/Scans/2026', 'user': 'me'},
      {'password': 'secret'},
    );

    test('puts a file into the folder, signed in', () async {
      final requests = <http.Request>[];
      final kind = WebDavKind(
        () => MockClient((request) async {
          requests.add(request);
          return http.Response('', 201);
        }),
      );

      final said = await kind.deliver(cloud, [file('Tax 2026.pdf')]);

      final put = requests.single;
      expect(put.method, 'PUT');
      expect('${put.url}', 'https://cloud.example.com/remote.php/dav/files/me/Scans/2026/Tax%202026.pdf');
      expect(put.headers['Authorization'], 'Basic ${base64.encode(utf8.encode('me:secret'))}');
      expect(put.headers['If-None-Match'], '*');
      expect(put.headers['Content-Type'], 'application/pdf');
      expect(put.body, 'pdf');
      expect(said, 'Tax 2026.pdf is in cloud.example.com/remote.php/dav/files/me/Scans/2026.');
    });

    test('makes the folder and those above it that are missing', () async {
      final folders = {'/remote.php/dav/files/me/'};
      final log = <String>[];
      final kind = WebDavKind(
        () => MockClient((request) async {
          final path = request.url.path;
          log.add('${request.method} $path');
          final parent =
              '${(path.endsWith('/') ? path.substring(0, path.length - 1) : path).split('/').reversed.skip(1).toList().reversed.join('/')}/';
          if (request.method == 'MKCOL') {
            if (!folders.contains(parent)) {
              return http.Response('', 409);
            }
            folders.add(path);
            return http.Response('', 201);
          }
          return http.Response('', folders.contains(parent) ? 201 : 404);
        }),
      );

      await kind.deliver(cloud, [file('a.pdf'), file('b.pdf')]);

      expect(log, [
        'PUT /remote.php/dav/files/me/Scans/2026/a.pdf',
        'MKCOL /remote.php/dav/files/me/Scans/2026/',
        'MKCOL /remote.php/dav/files/me/Scans/',
        'MKCOL /remote.php/dav/files/me/Scans/2026/',
        'PUT /remote.php/dav/files/me/Scans/2026/a.pdf',
        'PUT /remote.php/dav/files/me/Scans/2026/b.pdf',
      ]);
    });

    test('takes another name instead of writing over a file', () async {
      final there = {'/s/Scan.pdf', '/s/Scan_2.pdf'};
      final kind = WebDavKind(
        () => MockClient((request) async {
          if (!there.add(request.url.path)) {
            return http.Response('', 412);
          }
          return http.Response('', 201);
        }),
      );

      final said = await kind.deliver(destination('webdav', {'url': 'http://nas.local/s'}), [
        file('Scan.pdf'),
      ]);

      expect(there, contains('/s/Scan_3.pdf'));
      expect(said, 'Scan_3.pdf is in nas.local/s.');
    });

    test('says in words what went wrong', () async {
      Future<String> failure(http.Client Function() client) async {
        try {
          await WebDavKind(client).deliver(cloud, [file('a.pdf')]);
          return 'delivered';
        } on DeliveryException catch (error) {
          return error.message;
        }
      }

      expect(await failure(() => MockClient((_) async => http.Response('', 401))), contains('sign-in'));
      expect(await failure(() => MockClient((_) async => http.Response('', 507))), contains('no room'));
      expect(
        await failure(() => MockClient((_) async => throw const SocketException('down'))),
        contains('cannot be reached'),
      );
    });

    test('tells before the first scan whether the folder is there', () async {
      String? depth;
      WebDavKind answering(int status) => WebDavKind(
        () => MockClient((request) async {
          expect(request.method, 'PROPFIND');
          depth = request.headers['Depth'];
          return http.Response('', status);
        }),
      );

      expect(await answering(207).check(cloud), 'The folder is there.');
      expect(depth, '0');
      expect(await answering(404).check(cloud), contains('made with the first scan'));
      expect(() => answering(401).check(cloud), throwsA(isA<DeliveryException>()));
      expect(() => answering(405).check(cloud), throwsA(isA<DeliveryException>()));
    });
  });

  group('Nextcloud login link', () {
    test('is read as Nextcloud writes it', () {
      final login = NextcloudLogin.parse(
        ' nc://login/user:me@example.com&password:aB3-x&Y-z9&server:https://cloud.example.com/nc ',
      )!;
      expect(
        (login.user, login.password, '${login.server}'),
        ('me@example.com', 'aB3-x&Y-z9', 'https://cloud.example.com/nc'),
      );

      expect(NextcloudLogin.parse('nc://login/user:me&password:&server:https://x'), isNull);
      expect(NextcloudLogin.parse('nc://login/user:me&password:p&server:nowhere'), isNull);
      expect(NextcloudLogin.parse('https://cloud.example.com/remote.php/dav'), isNull);
      expect(const WebDavKind().isLink('nc://login/user:me&password:p&server:http://192.168.1.9'), isTrue);
    });

    test('leads to a folder under the user ID the server tells', () async {
      late http.Request asked;
      final kind = WebDavKind(
        () => MockClient((request) async {
          asked = request;
          return http.Response('{"ocs":{"data":{"id":"Jo Doe"}}}', 200);
        }),
      );

      final settings = await kind.settingsOfLink(
        'nc://login/user:jo@example.com&password:pw&server:https://cloud.example.com/nc',
      );

      expect('${asked.url}', 'https://cloud.example.com/nc/ocs/v2.php/cloud/user?format=json');
      expect(asked.headers['Authorization'], 'Basic ${base64.encode(utf8.encode('jo@example.com:pw'))}');
      expect(asked.headers['OCS-APIRequest'], 'true');
      expect(settings, {
        'url': 'https://cloud.example.com/nc/remote.php/dav/files/Jo%20Doe/Scans',
        'user': 'jo@example.com',
        'password': 'pw',
      });
    });

    test('takes the login name where the server tells no user ID, and fails on a wrong password', () async {
      WebDavKind answering(int status) =>
          WebDavKind(() => MockClient((_) async => http.Response('nothing', status)));
      const link = 'nc://login/user:jo&password:pw&server:https://cloud.example.com';

      expect(
        (await answering(404).settingsOfLink(link))['url'],
        'https://cloud.example.com/remote.php/dav/files/jo/Scans',
      );
      expect(() => answering(401).settingsOfLink(link), throwsA(isA<DeliveryException>()));
    });
  });

  group('WebDAV folder link', () {
    test('holds the address, the name, the password and what to call the folder', () {
      final link = DavLink.parse(
        ' davs://me%40example.com:tl_p%3Ass%2Fword@docs.example.com/app/dav/Inbox/#My%20documents ',
      )!;
      expect('${link.address}', 'https://docs.example.com/app/dav/Inbox/');
      expect(link.user, 'me@example.com');
      expect(link.password, 'tl_p:ss/word');
      expect(link.name, 'My documents');

      final plain = DavLink.parse('dav://nas.local:8080')!;
      expect('${plain.address}', 'http://nas.local:8080/');
      expect((plain.user, plain.password, plain.name), ('', '', ''));
      expect('${DavLink.parse('webdavs://a:b@h/x')!.address}', 'https://h/x');
    });

    test('is nothing else', () {
      expect(DavLink.parse('https://docs.example.com/dav/'), isNull);
      expect(DavLink.parse('davs:///dav/'), isNull);
      expect(DavLink.parse('nc://login/user:me&password:p&server:https://x'), isNull);
    });

    test('fills the settings of a destination in without asking the server', () async {
      const kind = WebDavKind();
      expect(kind.isLink('davs://me:secret@docs.example.com/dav/Inbox/#Documents'), isTrue);
      expect(kind.isLink('https://docs.example.com/dav/Inbox/'), isFalse);
      expect(await kind.settingsOfLink('davs://me:secret@docs.example.com/dav/Inbox/#Documents'), {
        'url': 'https://docs.example.com/dav/Inbox/',
        'user': 'me',
        'password': 'secret',
        DestinationKind.nameOfLink: 'Documents',
      });
    });
  });

  group('The destination of a connect link', () {
    const kind = WebDavKind();
    const settings = {'url': 'https://dav.example.com/inbox/', 'user': 'scanner', 'password': 'made-up-2'};

    Destination inbox(String id, {String url = 'https://dav.example.com/inbox/', String user = 'scanner'}) =>
        Destination(
          id: id,
          name: 'Inbox',
          kind: 'webdav',
          settings: {'url': url, 'user': user},
          secrets: const {'password': 'made-up-1'},
        );

    test('is the one of the same kind, address and user name', () {
      final same = inbox('a');
      expect(destinationOfLink([same], kind, settings), same);
    });

    test('is none with another user name, another folder or another kind', () {
      expect(destinationOfLink([inbox('a', user: 'other')], kind, settings), isNull);
      expect(destinationOfLink([inbox('a', user: '')], kind, settings), isNull);
      expect(destinationOfLink([inbox('a', url: 'https://dav.example.com/other/')], kind, settings), isNull);
      expect(
        destinationOfLink([inbox('a', url: 'https://dav.example.com/inbox/2026/')], kind, settings),
        isNull,
      );
      expect(destinationOfLink([inbox('a', url: 'http://dav.example.com/inbox/')], kind, settings), isNull);

      final upload = Destination(id: 'a', name: 'Inbox', kind: 'http', settings: inbox('a').settings);
      expect(destinationOfLink([upload], kind, settings), isNull);
      // A kind without connect links has no destination of a link.
      expect(destinationOfLink([upload], const HttpUploadKind(), settings), isNull);
    });

    test('is none where there is no destination, or none with an address', () {
      expect(destinationOfLink(const [], kind, settings), isNull);
      expect(destinationOfLink([inbox('a', url: '')], kind, {'user': 'scanner'}), isNull);
    });

    test('is the second of two if that is the one', () {
      final first = inbox('a', url: 'https://dav.example.com/archive/');
      final second = inbox('b');
      expect(destinationOfLink([first, second], kind, settings), second);
    });

    test('is found whatever way the same address is written', () {
      for (final url in [
        'https://dav.example.com/inbox',
        'dav.example.com/inbox/',
        'https://DAV.example.com:443/inbox/',
        ' https://dav.example.com/inbox/ ',
      ]) {
        expect(destinationOfLink([inbox('a', url: url)], kind, settings)?.id, 'a', reason: url);
      }
      // A user name is taken as it is written.
      expect(destinationOfLink([inbox('a', user: 'Scanner')], kind, settings), isNull);
    });

    test('is found by a code without a user name where the destination has none', () async {
      final open = inbox('a', user: '');
      final found = await kind.settingsOfLink('davs://dav.example.com/inbox#Inbox');
      expect(destinationOfLink([open], kind, found), open);
      expect(destinationOfLink([inbox('b')], kind, found), isNull);
    });
  });

  group('Paperless-ngx', () {
    final archive = destination('paperless', {'url': 'paperless.example.com/'}, {'token': 'abc'});

    test('posts the document with its title and the token', () async {
      late http.Request sent;
      final kind = PaperlessKind(
        () => MockClient((request) async {
          sent = request;
          return http.Response('"task-id"', 200);
        }),
      );

      final said = await kind.deliver(archive, [file('Invoice 7.pdf', 'CONTENT')]);

      expect('${sent.url}', 'https://paperless.example.com/api/documents/post_document/');
      expect(sent.headers['Authorization'], 'Token abc');
      expect(sent.headers['content-type'], startsWith('multipart/form-data'));
      expect(sent.body, contains('name="title"\r\n\r\nInvoice 7'));
      expect(sent.body, contains('name="document"; filename="Invoice 7.pdf"'));
      expect(sent.body, contains('CONTENT'));
      expect(said, 'Paperless at paperless.example.com reads Invoice 7.pdf in.');
    });

    test('passes on why Paperless does not take a document', () async {
      final kind = PaperlessKind(
        () => MockClient(
          (_) async => http.Response(
            '{"document":["File type text/plain not supported"]}',
            400,
            headers: {'content-type': 'application/json'},
          ),
        ),
      );

      expect(
        () => kind.deliver(archive, [file('a.pdf')]),
        throwsA(isA<DeliveryException>().having((e) => e.message, 'message', contains('not supported'))),
      );
    });

    test('tells whether the token is accepted', () async {
      PaperlessKind answering(int status) =>
          PaperlessKind(() => MockClient((_) async => http.Response('{}', status)));

      expect(await answering(200).check(archive), 'Paperless accepts the token.');
      expect(() => answering(401).check(archive), throwsA(isA<DeliveryException>()));
    });
  });

  group('HTTP upload', () {
    test('puts the file under its name, or where the address says', () async {
      final urls = <String>[];
      late http.Request last;
      final kind = HttpUploadKind(
        () => MockClient((request) async {
          urls.add('${request.url}');
          last = request;
          return http.Response('', 204);
        }),
      );

      await kind.deliver(
        destination(
          'http',
          {'url': 'https://example.com/in', 'method': 'put'},
          {'authorization': 'Bearer t'},
        ),
        [file('a b.pdf')],
      );
      expect(last.method, 'PUT');
      expect(last.headers['Authorization'], 'Bearer t');
      await kind.deliver(destination('http', {'url': 'https://example.com/in/{name}?x=1'}), [
        file('a b.pdf'),
      ]);

      expect(urls, ['https://example.com/in/a%20b.pdf', 'https://example.com/in/a%20b.pdf?x=1']);
    });

    test('posts a form with the field the server asks for', () async {
      late http.Request sent;
      final kind = HttpUploadKind(
        () => MockClient((request) async {
          sent = request;
          return http.Response('ok', 200);
        }),
      );

      await kind.deliver(
        destination('http', {'url': 'http://192.168.1.5:8080/upload', 'method': 'post', 'field': 'scan'}),
        [file('a.pdf')],
      );

      expect(sent.method, 'POST');
      expect('${sent.url}', 'http://192.168.1.5:8080/upload');
      expect(sent.body, contains('name="scan"; filename="a.pdf"'));
    });

    test('fails when the server refuses', () {
      final kind = HttpUploadKind(() => MockClient((_) async => http.Response('', 500)));
      expect(
        () => kind.deliver(destination('http', {'url': 'https://example.com/in'}), [file('a.pdf')]),
        throwsA(isA<DeliveryException>()),
      );
    });
  });

  group('S3', () {
    test('signs a request as the example of Amazon shows', () {
      // "Example: GET Object" of the Amazon S3 documentation on Signature Version 4, without
      // its Range header.
      final headers = signedHeaders(
        method: 'GET',
        uri: Uri.parse('https://examplebucket.s3.amazonaws.com/test.txt'),
        body: const [],
        region: 'us-east-1',
        accessKey: 'AKIAIOSFODNN7EXAMPLE',
        secretKey: 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY',
        time: DateTime.utc(2013, 5, 24),
      );

      expect(headers['x-amz-date'], '20130524T000000Z');
      expect(
        headers['x-amz-content-sha256'],
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
      expect(
        headers['Authorization'],
        startsWith(
          'AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/20130524/us-east-1/s3/aws4_request, '
          'SignedHeaders=host;x-amz-content-sha256;x-amz-date, Signature=',
        ),
      );
    });

    test('writes what is no plain letter as percent', () {
      expect(awsEncode("Büro (1)!*'.pdf"), 'B%C3%BCro%20%281%29%21%2A%27.pdf');
      expect(awsEncode('a-b_c.d~e'), 'a-b_c.d~e');
    });

    test('puts the bucket into the host for Amazon and into the path elsewhere', () {
      final amazon = destination('s3', {'region': 'eu-central-1', 'bucket': 'papers'});
      final other = destination('s3', {
        'endpoint': 'http://localhost:9000',
        'region': 'auto',
        'bucket': 'papers',
      });

      expect(
        '${S3Kind.addressOf(amazon, 'scans/a b.pdf')}',
        'https://papers.s3.eu-central-1.amazonaws.com/scans/a%20b.pdf',
      );
      expect('${S3Kind.addressOf(other, 'scans/a b.pdf')}', 'http://localhost:9000/papers/scans/a%20b.pdf');
    });

    test('puts the file into the folder of the bucket', () async {
      late http.Request sent;
      final kind = S3Kind(
        () => MockClient((request) async {
          sent = request;
          return http.Response('', 200);
        }),
        () => DateTime.utc(2026, 12, 20, 9),
      );

      final said = await kind.deliver(
        destination(
          's3',
          {
            'endpoint': 'https://s3.example.com',
            'region': 'auto',
            'bucket': 'papers',
            'prefix': '/scans/',
            'accessKey': 'KEY',
          },
          {'secretKey': 'SECRET'},
        ),
        [file('a.pdf')],
      );

      expect(sent.method, 'PUT');
      expect('${sent.url}', 'https://s3.example.com/papers/scans/a.pdf');
      expect(sent.headers['x-amz-date'], '20261220T090000Z');
      expect(sent.headers['Authorization'], contains('Credential=KEY/20261220/auto/s3/aws4_request'));
      expect(said, 'a.pdf is in the bucket papers/scans.');
    });
  });

  group('Folder', () {
    test('writes into the folder without writing over a file', () async {
      final folder = await Directory.systemTemp.createTemp('scanme');
      addTearDown(() => folder.delete(recursive: true));
      final target = destination('folder', {'folder': '${folder.path}/new/deeper', 'folderLabel': 'Scans'});

      expect(await const FolderKind().deliver(target, [file('a.pdf', 'one')]), 'a.pdf is in Scans.');
      expect(
        await const FolderKind().deliver(target, [file('a.pdf', 'two'), file('b.pdf')]),
        '2 files are in Scans.',
      );

      final written = {
        for (final entry in Directory('${folder.path}/new/deeper').listSync())
          entry.uri.pathSegments.last: (entry as File).readAsStringSync(),
      };
      expect(written, {'a.pdf': 'one', 'a_2.pdf': 'two', 'b.pdf': 'pdf'});
    }, skip: Platform.isAndroid || Platform.isIOS);
  });

  group('SFTP keys', () {
    test('makes a key OpenSSH can read, and tells its public part', () {
      final key = newSshKey();
      final public = sshPublicKey(key)!;

      expect(key, startsWith('-----BEGIN OPENSSH PRIVATE KEY-----'));
      expect(looksLikeSshKey(key), isTrue);
      expect(sshKeyIsLocked(key), isFalse);
      expect(public, matches(RegExp(r'^ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI[A-Za-z0-9+/]+=* scanme$')));
      // A passphrase means nothing to a key that is not locked.
      expect(sshPublicKey(key, passphrase: 'whatever'), public);
      expect(sshPublicKey(newSshKey()), isNot(public));
    });

    test('knows what is no key', () {
      expect(looksLikeSshKey('ssh-ed25519 AAAA public'), isFalse);
      expect(
        sshPublicKey('-----BEGIN OPENSSH PRIVATE KEY-----\nnonsense\n-----END OPENSSH PRIVATE KEY-----'),
        isNull,
      );
      expect(sshKeyIsLocked('nonsense'), isFalse);
    });

    test('asks for a key or a password', () {
      const kind = SftpKind();
      final machine = {'host': 'nas', 'port': '22', 'user': 'me'};

      expect(kind.missing(destination('sftp', machine)), 'A key or a password is missing.');
      expect(kind.missing(destination('sftp', machine, {'password': 'pw'})), isNull);
      expect(kind.missing(destination('sftp', machine, {'key': newSshKey()})), isNull);
      expect(kind.missing(destination('sftp', machine, {'key': 'nonsense'})), contains('cannot be read'));
    });
  });

  group('addresses', () {
    test('mean https where nothing else is said', () {
      expect('${serverAddress('cloud.example.com/dav')}', 'https://cloud.example.com/dav');
      expect('${serverAddress(' http://nas.local:5005/x ')}', 'http://nas.local:5005/x');
      expect(() => serverAddress('ftp://example.com'), throwsA(isA<DeliveryException>()));
      expect(() => serverAddress(''), throwsA(isA<DeliveryException>()));
    });
  });

  group('DestinationStore', () {
    test('keeps secrets apart from the settings', () async {
      final settings = MemoryStore();
      final secrets = MemoryStore();
      final store = DestinationStore(settings, secrets);
      await store.load();
      await store.save(destination('webdav', {'url': 'https://x/y', 'user': 'me'}, {'password': 'secret'}));
      await store.remember('d', 'hostKey', 'abc');

      expect(settings.values.values.join(), isNot(contains('secret')));
      expect(secrets.values['destination.d'], '{"password":"secret"}');

      final again = DestinationStore(settings, secrets);
      await again.load(addShare: true);
      final read = again.destinations.single;
      expect((read.name, read.kind, read.format), ('Test', 'webdav', OutputFormat.pdf));
      expect((read['url'], read['password'], read['hostKey']), ('https://x/y', 'secret', 'abc'));

      await again.remove(read);
      expect(secrets.values, isEmpty);
      expect(again.destinations, isEmpty);
    });

    test('keeps how scans are named, and reads what an older version kept', () {
      final kept = Destination.fromJson(
        destination('webdav', {}).copyWith(namePattern: '{profile}_{date}', askName: true).toJson(),
      );
      expect((kept.namePattern, kept.askName), ('{profile}_{date}', true));

      final old = Destination.fromJson({
        'id': 'a',
        'name': 'Old',
        'kind': 'webdav',
        'settings': <String, String>{},
      });
      expect((old.namePattern, old.askName), ('Scan_{date}_{time}', false));
    });

    test('sets the share dialog up on the first run only', () async {
      final settings = MemoryStore();
      final store = DestinationStore(settings, MemoryStore());
      await store.load(addShare: true);
      expect(store.destinations.single.kind, 'share');

      await store.remove(store.destinations.single);
      final again = DestinationStore(settings, MemoryStore());
      await again.load(addShare: true);
      expect(again.destinations, isEmpty);
    });

    test('says what is missing in the settings', () {
      const kind = WebDavKind();
      expect(kind.missing(destination('webdav', {})), 'Address of the folder is missing.');
      expect(kind.missing(destination('webdav', {'url': 'https://x'})), isNull);
    });
  });
}
