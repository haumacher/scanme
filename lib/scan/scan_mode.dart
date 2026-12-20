/// How the scanner sees the colors of the paper.
enum ScanMode {
  /// In color.
  color('RGB24'),

  /// In shades of gray.
  gray('Grayscale8'),

  /// In black and white only.
  lineart('BlackAndWhite1');

  const ScanMode(this.esclName);

  /// The name of the mode in a scan request of eSCL and of WSD.
  final String esclName;
}
