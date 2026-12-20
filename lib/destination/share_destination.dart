import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../output/scan_files.dart';
import 'destination.dart';

/// The share dialog of the system, which hands a scan to any app that takes files: mail, a
/// messenger, an online disk.
class ShareKind extends DestinationKind {
  const ShareKind();

  @override
  String get id => 'share';

  @override
  String get label => 'Share';

  @override
  String get description => 'Hands the scan to another app: mail, messenger, online disk';

  /// A Linux desktop has no share dialog for files.
  @override
  bool get supported => Platform.isAndroid || Platform.isIOS || Platform.isWindows;

  @override
  String placeOf(Destination destination) => 'The share dialog of this device';

  @override
  Future<String> deliver(
    Destination destination,
    List<ScanFile> files, {
    DeliveryProgress? onProgress,
    Remember? remember,
  }) async {
    // The other app reads the files from the cache, under the names they are to have there.
    final cache = await getTemporaryDirectory();
    final directory = Directory('${cache.path}${Platform.pathSeparator}share');
    if (await directory.exists()) {
      // What was shared the last time has been read by now.
      await directory.delete(recursive: true);
    }
    await directory.create(recursive: true);
    final shared = <XFile>[];
    for (final file in files) {
      final path = '${directory.path}${Platform.pathSeparator}${file.name}';
      await File(path).writeAsBytes(file.bytes, flush: true);
      shared.add(XFile(path, mimeType: file.mimeType, name: file.name));
    }
    final result = await SharePlus.instance.share(ShareParams(files: shared));
    if (result.status == ShareResultStatus.dismissed) {
      throw const DeliveryException('Nothing was shared.');
    }
    onProgress?.call(files.length);
    return files.length == 1 ? '${files.single.name} was shared.' : '${files.length} files were shared.';
  }
}
