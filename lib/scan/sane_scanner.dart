import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'scanner.dart';

/// The scanner cannot be used through SANE.
class SaneException implements Exception {
  SaneException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// An option of a SANE device as `scanimage -A` lists it.
class SaneOption {
  SaneOption(this.name, this.values, [this.current]);

  final String name;

  /// The possible values as written by `scanimage`, for example `100|300dpi` or `50..1200dpi`.
  final String values;

  /// The value the option has when it is not set, if the device tells.
  final String? current;

  /// The single choices of an option that offers a list of words.
  List<String> get choices => values.split('|');

  /// The upper end of an option that takes a range, for example 215.9 of `0..215.9mm`.
  double? get max {
    final range = RegExp(r'\.\.(\d+(?:\.\d+)?)').firstMatch(values);
    return range == null ? null : double.parse(range.group(1)!);
  }

  /// The value nearest to [wanted] that the option takes.
  int nearest(int wanted) {
    final range = RegExp(r'(\d+)\.\.(\d+)').firstMatch(values);
    if (range != null) {
      return wanted.clamp(int.parse(range.group(1)!), int.parse(range.group(2)!));
    }
    final numbers = RegExp(r'\d+').allMatches(values).map((m) => int.parse(m.group(0)!));
    if (numbers.isEmpty) {
      return wanted;
    }
    return numbers.reduce((a, b) => (a - wanted).abs() <= (b - wanted).abs() ? a : b);
  }

  /// Reads the options that can be set out of what `scanimage -A` prints.
  static Map<String, SaneOption> parse(String help) {
    // "--resolution 100|300dpi [300]", "--preview[=(yes|no)] [no]", "-x 0..215.9mm [215.9]"
    // The choices may hold spaces: "--source ADF|ADF Duplex [ADF]".
    final line = RegExp(r'^\s+--?([\w-]+)(?:\[=\(|\s)(.+?)(?:\)\])?(?:\s+\[([^\]]*)\].*)?$', multiLine: true);
    return {
      for (final match in line.allMatches(help))
        // An option the device lists as inactive is refused when it is set.
        if (!match.group(0)!.trimRight().endsWith('[inactive]'))
          match.group(1)!: SaneOption(match.group(1)!, match.group(2)!, match.group(3)),
    };
  }
}

/// A scanner reached through SANE, that is through the program `scanimage`.
///
/// That covers what only the machine itself can reach, a USB scanner above all, and network
/// scanners SANE has a driver for.
class SaneScanner implements Scanner {
  SaneScanner(this.name, this.device);

  /// The program of SANE that does the scanning.
  static const command = 'scanimage';

  @override
  final String name;

  /// The name of the device as `scanimage -L` lists it.
  final String device;

  @override
  String get kind => 'SANE';

  /// How devices name a source that is a document feeder: "ADF", "Automatic Document Feeder".
  static final feederSource = RegExp('adf|feeder', caseSensitive: false);

  /// How devices name a feeder that scans both sides of a sheet: "ADF Duplex".
  static final duplexSource = RegExp('duplex', caseSensitive: false);

  @override
  Map<String, Object?> toJson() => {'kind': 'sane', 'name': name, 'device': device};

  /// Whether scanning through SANE is possible on this machine at all.
  static bool get supported => Platform.isLinux;

  /// The scanners SANE knows on this machine. Without SANE there are none.
  static Future<List<SaneScanner>> list() async {
    if (!supported) {
      return const [];
    }
    final ProcessResult result;
    try {
      result = await Process.run(command, ['-f', '%d\t%v %m%n']);
    } on ProcessException {
      // SANE is not installed.
      return const [];
    }
    return parseList(result.stdout as String);
  }

  /// Reads the devices out of what `scanimage -f '%d\t%v %m%n'` prints.
  static List<SaneScanner> parseList(String output) => [
    for (final line in const LineSplitter().convert(output))
      if (line.split('\t') case [final device, final name] when device.isNotEmpty)
        SaneScanner(name.trim(), device),
  ];

  /// The arguments of `scanimage` for a scan as [scan] asks for, with the [options] the device offers.
  static List<String> arguments(String device, Map<String, SaneOption> options, ScanOptions scan) {
    final source = scan.source;
    final resolution = scan.resolution;
    final arguments = ['-d', device, '--format=jpeg'];

    final resolutions = options['resolution'];
    if (resolutions != null) {
      arguments.add('--resolution=${resolutions.nearest(resolution)}');
    }
    final modes = options['mode']?.choices ?? const [];
    final mode = scan.color == ScanColor.gray && modes.contains('Gray') ? 'Gray' : 'Color';
    if (modes.contains(mode)) {
      arguments.add('--mode=$mode');
    }
    // The region lies in the corner of the glass; without a paper size it is the whole glass.
    for (final (name, wanted) in [('x', scan.paper?.widthMm), ('y', scan.paper?.heightMm)]) {
      final most = options[name]?.max;
      if (most != null) {
        arguments.addAll(['-$name', '${wanted == null || wanted > most ? most : wanted}']);
      }
    }
    // A feeder may guide a sheet narrower than itself in the middle or on the right.
    final widest = options['x']?.max;
    final width = scan.paper?.widthMm;
    if (source == ScanSource.feeder && options.containsKey('l') && widest != null && width != null) {
      final offset = switch (options['adf-justification-x']?.current) {
        'center' => (widest - width) / 2,
        'right' => widest - width,
        _ => 0.0,
      };
      if (offset > 0) {
        arguments.addAll(['-l', offset.toStringAsFixed(2)]);
      }
    }
    // Devices name their sources as they like: "ADF", "Automatic Document Feeder", "Flatbed".
    final sources = options['source']?.choices ?? const [];
    final wanted = sources.where((s) => feederSource.hasMatch(s) == (source == ScanSource.feeder)).toList();
    // A feeder that scans both sides is a source of its own.
    final bothSides = wanted.where((s) => duplexSource.hasMatch(s) == scan.duplex);
    if (wanted.isNotEmpty) {
      arguments.add('--source=${bothSides.firstOrNull ?? wanted.first}');
    } else if (source == ScanSource.feeder) {
      throw SaneException('The scanner has no document feeder');
    }
    return arguments;
  }

  @override
  Stream<Uint8List> scan(ScanOptions scan) async* {
    final source = scan.source;
    final help = await Process.run(command, ['-d', device, '-A']);
    if (help.exitCode != 0) {
      throw SaneException(_message(help.stderr as String));
    }
    final arguments = SaneScanner.arguments(device, SaneOption.parse(help.stdout as String), scan);

    if (source == ScanSource.platen) {
      yield await _run(arguments, collectOutput: true);
      return;
    }

    // The feeder writes one file per page; they are delivered when the stack is through.
    final directory = await Directory.systemTemp.createTemp('scanme');
    try {
      await _run([...arguments, '--batch=${directory.path}/page-%04d.jpg'], collectOutput: false);
      final pages = directory.listSync().whereType<File>().toList()..sort((a, b) => a.path.compareTo(b.path));
      if (pages.isEmpty) {
        throw SaneException('The scanner has delivered no page');
      }
      for (final page in pages) {
        yield await page.readAsBytes();
      }
    } finally {
      await directory.delete(recursive: true);
    }
  }

  /// Runs `scanimage` and kills it if the scan is cancelled meanwhile.
  Future<Uint8List> _run(List<String> arguments, {required bool collectOutput}) async {
    final process = await Process.start(command, arguments);
    var finished = false;
    try {
      final output = BytesBuilder(copy: false);
      final errors = process.stderr.transform(utf8.decoder).join();
      await process.stdout.forEach(output.add);
      final exitCode = await process.exitCode;
      finished = true;

      final picture = output.takeBytes();
      // With --batch, running out of paper ends the scan with an error although pages were made.
      if (collectOutput && (exitCode != 0 || picture.isEmpty)) {
        throw SaneException(_message(await errors));
      }
      return picture;
    } finally {
      if (!finished) {
        process.kill();
      }
    }
  }

  static String _message(String errors) {
    final text = errors.trim().replaceFirst(RegExp(r'^scanimage:\s*'), '');
    return text.isEmpty ? 'The scan has failed' : text;
  }
}
