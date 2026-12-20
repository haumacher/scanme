/// Where the scanner takes the paper from.
enum ScanSource {
  /// The glass plate: one page per scan.
  platen,

  /// The document feeder: all pages lying in it.
  feeder,
}

/// Whether a page is scanned in color.
enum ScanColor { color, gray }

/// The size of a sheet of paper.
class PaperSize {
  const PaperSize(this.name, this.widthMm, this.heightMm);

  static const a4 = PaperSize('A4', 210, 297);
  static const a5 = PaperSize('A5', 148, 210);
  static const a6 = PaperSize('A6', 105, 148);
  static const letter = PaperSize('Letter', 215.9, 279.4);

  /// The sizes to choose from.
  static const all = [a4, a5, a6, letter];

  final String name;
  final double widthMm;
  final double heightMm;

  /// The size called [name], or `null` if there is none.
  static PaperSize? named(String? name) => all.where((size) => size.name == name).firstOrNull;
}

/// How a page is to be scanned, whatever the scanner.
///
/// A scanner that cannot do exactly what is asked for does the nearest it can.
class ScanOptions {
  const ScanOptions({
    this.source = ScanSource.platen,
    this.resolution = 300,
    this.color = ScanColor.color,
    this.paper = PaperSize.a4,
    this.duplex = false,
  });

  /// The resolutions to choose from, in dots per inch.
  static const resolutions = [100, 150, 200, 300, 600];

  final ScanSource source;

  /// Dots per inch.
  final int resolution;

  final ScanColor color;

  /// The size of the region scanned, lying in the corner of the glass. `null` is the whole glass.
  final PaperSize? paper;

  /// Whether both sides of a sheet in the feeder are scanned: two pages per sheet.
  final bool duplex;

  Map<String, Object?> toJson() => {
    'source': source.name,
    'resolution': resolution,
    'color': color.name,
    'paper': paper?.name,
    'duplex': duplex,
  };

  factory ScanOptions.fromJson(Map<String, Object?> json) => ScanOptions(
    source: ScanSource.values.asNameMap()[json['source']] ?? ScanSource.platen,
    resolution: json['resolution'] as int? ?? 300,
    color: ScanColor.values.asNameMap()[json['color']] ?? ScanColor.color,
    paper: PaperSize.named(json['paper'] as String?),
    duplex: json['duplex'] as bool? ?? false,
  );
}
