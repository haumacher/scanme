import 'destination.dart';
import 'folder_destination.dart';
import 'http_upload_destination.dart';
import 'paperless_destination.dart';
import 's3_destination.dart';
import 'sftp_destination.dart';
import 'share_destination.dart';
import 'webdav_destination.dart';

/// The kinds of destination ScanMe knows, in the order they are offered.
const destinationKinds = <DestinationKind>[
  ShareKind(),
  FolderKind(),
  WebDavKind(),
  PaperlessKind(),
  HttpUploadKind(),
  SftpKind(),
  S3Kind(),
];

/// The kind with that identifier, `null` if this version of ScanMe does not know it.
DestinationKind? destinationKind(String id) => destinationKinds.where((kind) => kind.id == id).firstOrNull;
