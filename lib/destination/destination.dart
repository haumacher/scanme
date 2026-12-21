import '../output/scan_files.dart';

/// A place scans are sent to, set up by the user: a folder, a server, a service.
///
/// What kind of place it is says [kind], the identifier of a [DestinationKind]. The settings that
/// kind asks for are in [settings]; those nobody else may read, such as passwords, in [secrets].
class Destination {
  const Destination({
    required this.id,
    required this.name,
    required this.kind,
    this.format = OutputFormat.pdf,
    this.namePattern = defaultNamePattern,
    this.askName = false,
    this.settings = const {},
    this.secrets = const {},
  });

  /// An identifier no other destination has.
  static String newId() => DateTime.now().microsecondsSinceEpoch.toRadixString(36);

  final String id;

  /// The name the user gave it.
  final String name;

  final String kind;

  /// As what a scan is sent there.
  final OutputFormat format;

  /// What a scan sent there is called, see [scanName]. The ending of the file is added.
  final String namePattern;

  /// Whether the user is asked for the name of every scan, the one after [namePattern] being
  /// proposed. Otherwise that name is taken as it is.
  final bool askName;

  final Map<String, String> settings;

  final Map<String, String> secrets;

  /// The setting or secret with that key, trimmed, empty if there is none.
  String operator [](String key) => (settings[key] ?? secrets[key] ?? '').trim();

  Destination copyWith({
    String? id,
    String? name,
    OutputFormat? format,
    String? namePattern,
    bool? askName,
    Map<String, String>? settings,
    Map<String, String>? secrets,
  }) => Destination(
    id: id ?? this.id,
    name: name ?? this.name,
    kind: kind,
    format: format ?? this.format,
    namePattern: namePattern ?? this.namePattern,
    askName: askName ?? this.askName,
    settings: settings ?? this.settings,
    secrets: secrets ?? this.secrets,
  );

  /// This destination with one more setting.
  Destination withSetting(String key, String value) => copyWith(settings: {...settings, key: value});

  /// Everything but the secrets.
  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'kind': kind,
    'format': format.name,
    'namePattern': namePattern,
    'askName': askName,
    'settings': settings,
  };

  static Destination fromJson(Map<String, Object?> json, {Map<String, String> secrets = const {}}) =>
      Destination(
        id: json['id'] as String,
        name: json['name'] as String,
        kind: json['kind'] as String,
        format: OutputFormat.named(json['format'] as String?),
        namePattern: json['namePattern'] as String? ?? defaultNamePattern,
        askName: json['askName'] as bool? ?? false,
        settings: {
          for (final entry in (json['settings'] as Map? ?? const {}).entries)
            '${entry.key}': '${entry.value}',
        },
        secrets: secrets,
      );
}

/// What a setting of a destination is, which decides how the user enters it.
enum FieldType {
  /// A line of text.
  text,

  /// An address.
  url,

  /// A whole number.
  number,

  /// A line of text nobody may read over the shoulder, kept in the keyring.
  secret,

  /// A folder of this device, chosen with the dialog of the system.
  folder,

  /// One of a few choices.
  choice,

  /// A private SSH key, kept in the keyring: made by ScanMe, pasted or read from a file.
  privateKey,
}

/// A setting a kind of destination asks for.
class DestinationField {
  const DestinationField(
    this.key,
    this.label, {
    this.type = FieldType.text,
    this.hint,
    this.helper,
    this.optional = false,
    this.initial,
    this.choices = const {},
  });

  final String key;
  final String label;
  final FieldType type;

  /// An example shown in the empty field.
  final String? hint;

  /// A line of explanation below the field.
  final String? helper;

  /// Whether the field may stay empty.
  final bool optional;

  /// What the field holds in a new destination.
  final String? initial;

  /// The choices of a [FieldType.choice]: the value kept, and how it is shown.
  final Map<String, String> choices;
}

/// Thrown when a scan could not be delivered, with words for the person in front of ScanMe.
class DeliveryException implements Exception {
  const DeliveryException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Called with the number of files that have arrived so far.
typedef DeliveryProgress = void Function(int sent);

/// Called with a setting that a delivery has found out and that is to be kept with the
/// destination, such as the key of a server seen for the first time.
typedef Remember = void Function(String key, String value);

/// A kind of destination: what it asks the user for, and how files get there.
abstract class DestinationKind {
  const DestinationKind();

  /// What names the kind in a kept [Destination].
  String get id;

  /// The name of the kind, such as "WebDAV".
  String get label;

  /// A line that says what the kind is good for.
  String get description;

  /// The settings the kind asks for, in the order they are shown.
  List<DestinationField> get fields => const [];

  /// Whether the kind can be used on this device.
  bool get supported => true;

  /// Whether [check] can tell something before the first scan is sent.
  bool get canCheck => false;

  /// Whether [text] is a connect link of this kind. A kind that has no such links says no to
  /// every text.
  ///
  /// A connect link holds the settings of a destination in one line of text, which a server
  /// shows as QR code or to be copied.
  bool isLink(String text) => false;

  /// The key [settingsOfLink] gives the name under that a link has for its destination.
  static const nameOfLink = '#name';

  /// The settings and secrets a connect link holds, by the keys of the [fields], and under
  /// [nameOfLink] what to call the destination if the link says so.
  ///
  /// Throws a [DeliveryException] if the link cannot be used.
  Future<Map<String, String>> settingsOfLink(String link) =>
      throw const DeliveryException('This kind of destination has no connect links.');

  /// Whether [settings], as [settingsOfLink] gives them, are those of the place [destination]
  /// sends to already, with another password perhaps. A link with such settings is one for
  /// [destination], not for a new one.
  bool isSamePlace(Destination destination, Map<String, String> settings) => false;

  /// Where the destination is, in a few words, for a list of destinations.
  String placeOf(Destination destination);

  /// Sends the files to the destination and answers a line that says where they are now.
  Future<String> deliver(
    Destination destination,
    List<ScanFile> files, {
    DeliveryProgress? onProgress,
    Remember? remember,
  });

  /// Finds out whether the destination can be reached with its settings, without sending
  /// anything, and answers what it found. Throws a [DeliveryException] if it cannot.
  Future<String> check(Destination destination, {Remember? remember}) async => 'Nothing to check.';

  /// What is missing in the settings, `null` if nothing is.
  String? missing(Destination destination) {
    for (final field in fields) {
      if (!field.optional && destination[field.key].isEmpty) {
        return '${field.label} is missing.';
      }
    }
    return null;
  }
}

/// How many files went where, as a sentence: "Scan.pdf is in Documents." or "3 files are in
/// Documents."
String delivered(List<String> names, String where) =>
    names.length == 1 ? '${names.single} is $where.' : '${names.length} files are $where.';

/// The one of [destinations] that a connect link of [kind] is for, whose settings are [settings]
/// as [DestinationKind.settingsOfLink] gives them. `null` if the link is for none of them.
Destination? destinationOfLink(
  Iterable<Destination> destinations,
  DestinationKind kind,
  Map<String, String> settings,
) {
  for (final destination in destinations) {
    if (destination.kind == kind.id && kind.isSamePlace(destination, settings)) {
      return destination;
    }
  }
  return null;
}
