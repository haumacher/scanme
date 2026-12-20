import 'package:flutter_test/flutter_test.dart';
import 'package:scanme/inbox/connect_link.dart';
import 'package:scanme/inbox/endpoint.dart';

void main() {
  group('endpointOf', () {
    test('takes the address of the application in every way it is typed', () {
      const endpoint = 'https://host.example/app/scan';
      expect(endpointOf('host.example/app').toString(), endpoint);
      expect(endpointOf('https://host.example/app').toString(), endpoint);
      expect(endpointOf('https://host.example/app/').toString(), endpoint);
      expect(endpointOf('https://host.example/app/scan').toString(), endpoint);
      expect(endpointOf('  host.example/app/scan/ ').toString(), endpoint);
      expect(endpointOf('HOST.example/app?x=1#top').toString(), endpoint);
    });

    test('takes an application at the root of a server', () {
      expect(endpointOf('host.example').toString(), 'https://host.example/scan');
      expect(endpointOf('https://host.example/').toString(), 'https://host.example/scan');
    });

    test('keeps the port, also without a scheme', () {
      expect(endpointOf('host.example:8443/app').toString(), 'https://host.example:8443/app/scan');
      expect(endpointOf('localhost:8080/app').toString(), 'https://localhost:8080/app/scan');
    });

    test('takes plain HTTP for the local network only, and only when typed', () {
      expect(endpointOf('http://localhost:8080/app').toString(), 'http://localhost:8080/app/scan');
      expect(endpointOf('http://127.0.0.1:8080/app').toString(), 'http://127.0.0.1:8080/app/scan');
      expect(endpointOf('http://192.168.1.20/app').toString(), 'http://192.168.1.20/app/scan');
      expect(endpointOf('http://10.0.0.7/app').toString(), 'http://10.0.0.7/app/scan');
      expect(endpointOf('http://172.20.1.1/app').toString(), 'http://172.20.1.1/app/scan');
      expect(endpointOf('http://[::1]:8080/app').toString(), 'http://[::1]:8080/app/scan');
      expect(endpointOf('http://nas.local/app').toString(), 'http://nas.local/app/scan');

      expect(() => endpointOf('http://host.example/app'), throwsFormatException);
      expect(() => endpointOf('http://172.32.0.1/app'), throwsFormatException);
      expect(() => endpointOf('http://8.8.8.8/app'), throwsFormatException);
    });

    test('refuses what is no address of an application', () {
      expect(() => endpointOf(''), throwsFormatException);
      expect(() => endpointOf('   '), throwsFormatException);
      expect(() => endpointOf('ftp://host.example/app'), throwsFormatException);
      expect(() => endpointOf('https://user:secret@host.example/app'), throwsFormatException);
      expect(() => endpointOf('https:///app'), throwsFormatException);
    });

    test('shows an endpoint as the address of its application', () {
      expect(applicationAddress(Uri.parse('https://host.example/app/scan')), 'host.example/app');
      expect(applicationAddress(Uri.parse('https://host.example:8443/scan')), 'host.example:8443');
      expect(applicationAddress(Uri.parse('http://localhost:8080/app/scan')), 'http://localhost:8080/app');
      for (final typed in ['host.example/app', 'http://localhost:8080/a/b', 'http://[::1]:8080/app']) {
        expect(endpointOf(applicationAddress(endpointOf(typed))), endpointOf(typed));
      }
    });
  });

  group('ConnectLink', () {
    test('reads the endpoint and the token', () {
      final link = ConnectLink.parse(
        'scanme://connect?url=https%3A%2F%2Fhost.example%2Fapp%2Fscan&token=tlpat_a%2Bb%3D',
      );
      expect(link.endpoint.toString(), 'https://host.example/app/scan');
      expect(link.token, 'tlpat_a+b=');
    });

    test('takes a link without a token as a request to sign in', () {
      final link = ConnectLink.parse('scanme://connect?url=https%3A%2F%2Fhost.example%2Fapp%2Fscan');
      expect(link.token, isNull);
      expect(ConnectLink.parse('scanme://connect?url=host.example%2Fapp&token=').token, isNull);
    });

    test('brings the address in the link into the form of an endpoint', () {
      expect(
        ConnectLink.parse('scanme://connect?url=https%3A%2F%2Fhost.example%2Fapp').endpoint.toString(),
        'https://host.example/app/scan',
      );
      expect(
        ConnectLink.parse('scanme:connect?url=host.example').endpoint.toString(),
        'https://host.example/scan',
      );
    });

    test('refuses other links', () {
      expect(() => ConnectLink.parse('https://host.example/app'), throwsFormatException);
      expect(() => ConnectLink.parse('scanme://other?url=host.example'), throwsFormatException);
      expect(() => ConnectLink.parse('scanme://connect'), throwsFormatException);
      expect(
        () => ConnectLink.parse('scanme://connect?url=http%3A%2F%2Fhost.example%2Fapp'),
        throwsFormatException,
      );
      expect(ConnectLink.tryParse('host.example/app'), isNull);
    });

    test('tells a link from an address', () {
      expect(ConnectLink.looksLikeOne(' scanme://connect?url=x'), isTrue);
      expect(ConnectLink.looksLikeOne('host.example/app'), isFalse);
    });

    test('writes the link as it reads it', () {
      final link = ConnectLink(Uri.parse('https://host.example/app/scan'), token: 'tlpat_a+b=&c');
      final read = ConnectLink.parse(link.toUri().toString());
      expect(read.endpoint, link.endpoint);
      expect(read.token, link.token);
    });
  });
}
