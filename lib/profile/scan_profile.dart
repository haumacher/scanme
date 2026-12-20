import '../scan/camera_scanner.dart';
import '../scan/page_processing.dart';
import '../scan/scanner.dart';
import '../scan/scanner_json.dart';

/// A scanner together with the way to scan with it, under a name the user gives it.
///
/// The same scanner can be set up several times, for example once in color for photos and once
/// in gray for letters.
class ScanProfile {
  ScanProfile({
    required this.id,
    required this.name,
    required this.scanner,
    this.options = const ScanOptions(),
    this.trim = false,
    bool? straighten,
    bool? cleanEdges,
    this.destination,
    this.quarterTurns = 0,
  }) : straighten = straighten ?? scanner is! CameraScanner,
       cleanEdges = cleanEdges ?? scanner is CameraScanner;

  /// A profile for [scanner] that has not been kept yet.
  factory ScanProfile.of(Scanner scanner, {String? name}) =>
      ScanProfile(id: newId(), name: name ?? scanner.name, scanner: scanner);

  /// An identifier no other profile has.
  static String newId() => DateTime.now().microsecondsSinceEpoch.toRadixString(36);

  final String id;
  final String name;
  final Scanner scanner;
  final ScanOptions options;

  /// Whether the empty glass around what stands out is cut away after the scan.
  final bool trim;

  /// Whether a paper lying askew on the glass is turned upright after the scan. In a photo the
  /// sheet is searched for anyway, so this is a setting of every other scanner.
  final bool straighten;

  /// Whether dark rims are painted in the color of the paper after the scan. A photo has them
  /// where the corners of the sheet were not hit exactly, so that is the rule for a camera.
  final bool cleanEdges;

  /// By how many quarter turns clockwise every page is turned after the scan, 0 to 3: for a
  /// scanner the paper always lies the same wrong way on.
  final int quarterTurns;

  /// What stands in [destination] for the document application ScanMe is connected to.
  static const toApplication = 'application';

  /// Where the scans of this profile are sent: the identifier of a destination,
  /// [toApplication], or `null` to ask every time.
  ///
  /// A scan of a profile that names a place goes there as soon as it is done. With `null` the
  /// user looks at the pages, turns them if need be, and sends them with Send.
  final String? destination;

  /// Whether the settings mean something for the scanner. A camera frames the paper itself.
  bool get hasOptions => scanner is! CameraScanner;

  /// What is done to a page after the scan with this profile.
  PageProcessing get processing => PageProcessing(
    straighten: straighten && hasOptions,
    trim: trim && hasOptions,
    cleanEdges: cleanEdges,
    quarterTurns: hasOptions ? quarterTurns : 0,
  );

  /// The settings in a few words.
  String get summary {
    if (!hasOptions) {
      return cleanEdges ? 'Finds the paper itself · fills dark rims' : 'Finds the paper itself';
    }
    return [
      options.source == ScanSource.feeder ? 'Feeder' : 'Glass',
      options.color == ScanColor.gray ? 'Gray' : 'Color',
      '${options.resolution} dpi',
      options.paper?.name ?? 'Whole glass',
      if (straighten) 'straightened',
      if (trim) 'trimmed',
      if (cleanEdges) 'fills dark rims',
      if (quarterTurns % 4 != 0)
        const ['', 'turned right', 'turned upside down', 'turned left'][quarterTurns % 4],
    ].join(' · ');
  }

  ScanProfile copyWith({
    String? id,
    String? name,
    Scanner? scanner,
    ScanOptions? options,
    bool? trim,
    bool? straighten,
    bool? cleanEdges,
    String? Function()? destination,
    int? quarterTurns,
  }) => ScanProfile(
    id: id ?? this.id,
    name: name ?? this.name,
    scanner: scanner ?? this.scanner,
    options: options ?? this.options,
    trim: trim ?? this.trim,
    straighten: straighten ?? this.straighten,
    cleanEdges: cleanEdges ?? this.cleanEdges,
    destination: destination == null ? this.destination : destination(),
    quarterTurns: quarterTurns ?? this.quarterTurns,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'scanner': scanner.toJson(),
    'options': options.toJson(),
    'trim': trim,
    'straighten': straighten,
    'cleanEdges': cleanEdges,
    'destination': ?destination,
    'quarterTurns': quarterTurns,
  };

  /// The profile kept as [json], or `null` if its scanner cannot be used on this device.
  static ScanProfile? fromJson(Map<String, Object?> json) {
    final scanner = scannerFromJson((json['scanner'] as Map).cast<String, Object?>());
    if (scanner == null) {
      return null;
    }
    return ScanProfile(
      id: json['id'] as String,
      name: json['name'] as String,
      scanner: scanner,
      options: ScanOptions.fromJson((json['options'] as Map).cast<String, Object?>()),
      trim: json['trim'] as bool? ?? false,
      straighten: json['straighten'] as bool?,
      cleanEdges: json['cleanEdges'] as bool?,
      destination: json['destination'] as String?,
      quarterTurns: (json['quarterTurns'] as int? ?? 0) % 4,
    );
  }
}
