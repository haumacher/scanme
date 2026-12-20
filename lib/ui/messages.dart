import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../inbox/inbox_client.dart';
import '../inbox/oauth.dart';

/// What went wrong when talking to an application, in words for the person in front of ScanMe.
String describeError(Object error) {
  switch (error) {
    case InboxException(error: 'invalid_token'):
      return 'The application does not accept the access. Connect again.';
    case InboxException(error: 'insufficient_scope'):
      return 'The access does not allow handing in scans (permission scan-inbox:submit).';
    case InboxException():
      return error.toString();
    case InboxProtocolException():
      return error.message;
    case OAuthException():
      return error.needsSignIn ? 'The sign-in has run out. Sign in again.' : error.toString();
    case FormatException():
      return error.message;
    case TimeoutException():
      return 'The application does not answer.';
    case HandshakeException() || TlsException():
      return 'No secure connection to the application could be set up.';
    case SocketException() || http.ClientException() || HttpException():
      return 'The application cannot be reached. Check the address and the network.';
    default:
      return error.toString();
  }
}
