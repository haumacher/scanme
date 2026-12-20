import 'package:flutter/material.dart';

/// The icon that stands for a kind of destination.
IconData destinationIcon(String kind) => switch (kind) {
  'share' => Icons.share_outlined,
  'folder' => Icons.folder_outlined,
  'webdav' => Icons.cloud_upload_outlined,
  'paperless' => Icons.inventory_2_outlined,
  'http' => Icons.http,
  'sftp' => Icons.dns_outlined,
  's3' => Icons.storage_outlined,
  _ => Icons.outbox_outlined,
};
