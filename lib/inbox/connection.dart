import 'oauth.dart';

/// What ScanMe shows an application to be let in.
sealed class Credential {
  const Credential();

  /// The part that must be kept secret.
  Map<String, dynamic> secretToJson();

  /// The part that may be read by anybody.
  Map<String, dynamic> toJson();

  /// Puts together what [toJson] and [secretToJson] wrote. A secret that got lost leaves a
  /// credential the application refuses, so that the person is asked to connect again.
  static Credential fromJson(Map<String, dynamic> json, Map<String, dynamic> secret) {
    final clientId = json['clientId'];
    final tokenEndpoint = json['tokenEndpoint'] is String
        ? Uri.tryParse(json['tokenEndpoint'] as String)
        : null;
    final resource = json['resource'];
    if (json['type'] == 'oauth' && clientId is String && tokenEndpoint != null && resource is String) {
      return OAuthCredential(
        clientId: clientId,
        tokenEndpoint: tokenEndpoint,
        resource: resource,
        tokens: OAuthTokens.fromJson(secret),
      );
    }
    final token = secret['token'];
    return AccessTokenCredential(token is String ? token : '');
  }
}

/// A personal access token the person created in the application.
class AccessTokenCredential extends Credential {
  const AccessTokenCredential(this.token);

  final String token;

  @override
  Map<String, dynamic> toJson() => {'type': 'token'};

  @override
  Map<String, dynamic> secretToJson() => {'token': token};
}

/// The tokens of a person who signed in through OAuth, with what is needed to renew them.
class OAuthCredential extends Credential {
  const OAuthCredential({
    required this.clientId,
    required this.tokenEndpoint,
    required this.resource,
    required this.tokens,
  });

  /// The ID the application gave ScanMe when it registered there as a client.
  final String clientId;

  /// Where a refresh token is turned into new tokens.
  final Uri tokenEndpoint;

  /// What the tokens are made out for.
  final String resource;

  final OAuthTokens tokens;

  /// This credential with other tokens.
  OAuthCredential withTokens(OAuthTokens tokens) =>
      OAuthCredential(clientId: clientId, tokenEndpoint: tokenEndpoint, resource: resource, tokens: tokens);

  @override
  Map<String, dynamic> toJson() => {
    'type': 'oauth',
    'clientId': clientId,
    'tokenEndpoint': tokenEndpoint.toString(),
    'resource': resource,
  };

  @override
  Map<String, dynamic> secretToJson() => tokens.toJson();
}

/// An application ScanMe hands scans in to, and how.
class Connection {
  const Connection({
    required this.id,
    required this.endpoint,
    required this.application,
    required this.userLabel,
    required this.credential,
    this.defaultTarget,
  });

  /// Made up by ScanMe, names the connection in the stores.
  final String id;

  /// The URL of the application followed by `/scan`.
  final Uri endpoint;

  /// The name of the application.
  final String application;

  /// The name of the person the application knows the credential to belong to.
  final String userLabel;

  final Credential credential;

  /// The ID of the target a scan goes to if the person chooses no other one, `null` to let the
  /// application decide.
  final String? defaultTarget;

  /// This connection with some values changed. [defaultTarget] is a function, so that it can
  /// answer `null`.
  Connection copyWith({
    String? application,
    String? userLabel,
    Credential? credential,
    String? Function()? defaultTarget,
  }) => Connection(
    id: id,
    endpoint: endpoint,
    application: application ?? this.application,
    userLabel: userLabel ?? this.userLabel,
    credential: credential ?? this.credential,
    defaultTarget: defaultTarget == null ? this.defaultTarget : defaultTarget(),
  );

  /// The part that may be read by anybody.
  Map<String, dynamic> toJson() => {
    'id': id,
    'endpoint': endpoint.toString(),
    'application': application,
    'userLabel': userLabel,
    'defaultTarget': ?defaultTarget,
    'credential': credential.toJson(),
  };

  /// Reads what [toJson] wrote, with the [secret] of the credential. Answers `null` for an entry
  /// that cannot be read.
  static Connection? fromJson(Object? json, Map<String, dynamic> secret) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    final id = json['id'];
    final endpoint = json['endpoint'] is String ? Uri.tryParse(json['endpoint'] as String) : null;
    final credential = json['credential'];
    if (id is! String || endpoint == null) {
      return null;
    }
    final target = json['defaultTarget'];
    return Connection(
      id: id,
      endpoint: endpoint,
      application: json['application'] is String ? json['application'] as String : '',
      userLabel: json['userLabel'] is String ? json['userLabel'] as String : '',
      defaultTarget: target is String ? target : null,
      credential: Credential.fromJson(credential is Map<String, dynamic> ? credential : const {}, secret),
    );
  }
}
