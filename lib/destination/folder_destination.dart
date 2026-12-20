import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';

import '../output/scan_files.dart';
import 'destination.dart';

/// A folder the user has chosen: where it is, and what it is called.
typedef ChosenFolder = ({String location, String label});

/// The folders of an Android device, which are reached through the storage access framework:
/// the memory of the phone, an SD card, and the online disks whose apps are installed.
const _folders = MethodChannel('de.haumacher.scanme/folders');

/// Lets the user choose a folder with the dialog of the system, `null` if none was chosen.
///
/// On Android the folder is an address of the storage access framework, and ScanMe keeps the
/// right to write there. Elsewhere it is a path.
Future<ChosenFolder?> chooseFolder() async {
  if (Platform.isAndroid) {
    final chosen = await _folders.invokeMapMethod<String, String>('choose');
    if (chosen == null) {
      return null;
    }
    return (location: chosen['uri']!, label: chosen['name'] ?? 'Folder');
  }
  final path = await getDirectoryPath(confirmButtonText: 'Choose');
  return path == null ? null : (location: path, label: path);
}

/// A folder of this device, or of an online disk that shows up as one.
class FolderKind extends DestinationKind {
  const FolderKind();

  @override
  String get id => 'folder';

  @override
  String get label => 'Folder';

  @override
  String get description => Platform.isAndroid
      ? 'A folder of this phone, or of an online disk whose app is installed'
      : 'A folder of this computer, also one that is kept in step with an online disk';

  /// On an iPhone a scan gets into a folder through the share dialog ("Save to Files").
  @override
  bool get supported => Platform.isAndroid || Platform.isLinux || Platform.isWindows || Platform.isMacOS;

  @override
  List<DestinationField> get fields => const [DestinationField('folder', 'Folder', type: FieldType.folder)];

  @override
  String placeOf(Destination destination) =>
      destination['folderLabel'].isEmpty ? destination['folder'] : destination['folderLabel'];

  @override
  Future<String> deliver(
    Destination destination,
    List<ScanFile> files, {
    DeliveryProgress? onProgress,
    Remember? remember,
  }) async {
    final folder = destination['folder'];
    final names = <String>[];
    try {
      for (final file in files) {
        if (Platform.isAndroid) {
          // The system gives the file another name itself if that one is taken.
          final written = await _folders.invokeMethod<String>('write', {
            'uri': folder,
            'name': file.name,
            'mimeType': file.mimeType,
            'bytes': file.bytes,
          });
          names.add(written ?? file.name);
        } else {
          names.add(await _write(folder, file));
        }
        onProgress?.call(names.length);
      }
    } on PlatformException catch (error) {
      throw DeliveryException(
        error.code == 'gone'
            ? 'ScanMe may not write to the folder any more. Choose it again in the destination.'
            : 'The file could not be written: ${error.message ?? error.code}',
      );
    } on FileSystemException catch (error) {
      throw DeliveryException('The file could not be written: ${error.osError?.message ?? error.message}');
    }
    return delivered(names, 'in ${placeOf(destination)}');
  }

  /// Writes the file into the folder, under another name if that one is taken, and answers the
  /// name.
  static Future<String> _write(String folder, ScanFile file) async {
    await Directory(folder).create(recursive: true);
    var name = file.name;
    for (var number = 2; ; number++) {
      final target = File('$folder${Platform.pathSeparator}$name');
      try {
        // Fails if the file is there, so that nothing is written over.
        await target.create(exclusive: true);
      } on PathExistsException {
        if (number > 100) {
          rethrow;
        }
        name = numbered(file.name, number);
        continue;
      }
      await target.writeAsBytes(file.bytes, flush: true);
      return name;
    }
  }
}
