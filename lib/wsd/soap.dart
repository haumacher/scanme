import 'dart:math';
import 'dart:typed_data';

import 'package:xml/xml.dart';

/// The pieces of SOAP that WSD needs: envelopes, faults and binary attachments.
abstract final class Soap {
  static const envelopeNamespace = 'http://www.w3.org/2003/05/soap-envelope';
  static const addressingNamespace = 'http://schemas.xmlsoap.org/ws/2004/08/addressing';
  static const anonymous = '$addressingNamespace/role/anonymous';

  static final _random = Random.secure();

  /// A fresh message identifier.
  static String messageId() {
    final bytes = List.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return 'urn:uuid:${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  /// A message to [to] asking for [action]. [body] is XML and may use the prefixes declared in
  /// [namespaces] (prefix to namespace).
  static String envelope({
    required String to,
    required String action,
    String body = '',
    Map<String, String> namespaces = const {},
    bool replyTo = true,
  }) {
    final declarations = {
      'soap': envelopeNamespace,
      'wsa': addressingNamespace,
      ...namespaces,
    }.entries.map((e) => ' xmlns:${e.key}="${e.value}"').join();
    return '<?xml version="1.0" encoding="utf-8"?>'
        '<soap:Envelope$declarations>'
        '<soap:Header>'
        '<wsa:To>${escape(to)}</wsa:To>'
        '<wsa:Action>${escape(action)}</wsa:Action>'
        '<wsa:MessageID>${messageId()}</wsa:MessageID>'
        '${replyTo ? '<wsa:ReplyTo><wsa:Address>$anonymous</wsa:Address></wsa:ReplyTo>' : ''}'
        '</soap:Header>'
        '<soap:Body>$body</soap:Body>'
        '</soap:Envelope>';
  }

  /// [text] as the content of an element.
  static String escape(String text) =>
      text.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

  /// All elements below [root] with the local name [name], whatever their prefix.
  static Iterable<XmlElement> all(XmlElement root, String name) =>
      root.descendantElements.where((e) => e.name.local == name);

  /// The first element below [root] with the local name [name].
  static XmlElement? first(XmlElement root, String name) => all(root, name).firstOrNull;

  /// The text of the first element below [root] with the local name [name].
  static String? text(XmlElement? root, String name) =>
      root == null ? null : first(root, name)?.innerText.trim();

  /// The code of the fault in [envelope] without its prefix, the most specific one, or `null` if
  /// the message is no fault.
  static String? faultCode(XmlElement envelope) {
    final fault = first(envelope, 'Fault');
    if (fault == null) {
      return null;
    }
    final codes = all(fault, 'Value').map((e) => e.innerText.trim().split(':').last);
    return codes.lastOrNull ?? 'Fault';
  }

  /// What the fault in [envelope] says in words.
  static String? faultText(XmlElement envelope) => text(first(envelope, 'Fault'), 'Text');
}

/// An answer that carries binary data beside the SOAP message (MTOM: `multipart/related`).
class MultipartAnswer {
  MultipartAnswer(this.message, this.attachment);

  /// The SOAP message.
  final String message;

  /// The first binary part, if there is one.
  final Uint8List? attachment;

  /// Takes an answer apart. An answer that is not multipart is all message.
  factory MultipartAnswer.parse(Uint8List body, String? contentType) {
    final boundary = RegExp(
      r'boundary="?([^";]+)"?',
      caseSensitive: false,
    ).firstMatch(contentType ?? '')?.group(1);
    if (boundary == null || !contentType!.toLowerCase().startsWith('multipart/')) {
      return MultipartAnswer(String.fromCharCodes(body), null);
    }

    final delimiter = '--$boundary'.codeUnits;
    final starts = <int>[];
    for (var at = _indexOf(body, delimiter, 0); at >= 0; at = _indexOf(body, delimiter, at + 1)) {
      starts.add(at);
    }

    String? message;
    Uint8List? attachment;
    const headerEnd = [13, 10, 13, 10];
    for (var n = 0; n + 1 < starts.length; n++) {
      final partStart = starts[n] + delimiter.length;
      final contentStart = _indexOf(body, headerEnd, partStart);
      if (contentStart < 0 || contentStart > starts[n + 1]) {
        continue;
      }
      final headers = String.fromCharCodes(body, partStart, contentStart).toLowerCase();
      // The line break before the next delimiter belongs to the delimiter.
      var contentEnd = starts[n + 1];
      if (contentEnd >= 2 && body[contentEnd - 2] == 13 && body[contentEnd - 1] == 10) {
        contentEnd -= 2;
      }
      final content = Uint8List.sublistView(body, contentStart + headerEnd.length, contentEnd);
      if (headers.contains('xml')) {
        message ??= String.fromCharCodes(content);
      } else {
        attachment ??= content;
      }
    }
    return MultipartAnswer(message ?? '', attachment);
  }

  static int _indexOf(Uint8List data, List<int> pattern, int from) {
    final first = pattern[0];
    final last = data.length - pattern.length;
    search:
    for (var at = from; at <= last; at++) {
      if (data[at] != first) {
        continue;
      }
      for (var n = 1; n < pattern.length; n++) {
        if (data[at + n] != pattern[n]) {
          continue search;
        }
      }
      return at;
    }
    return -1;
  }
}
