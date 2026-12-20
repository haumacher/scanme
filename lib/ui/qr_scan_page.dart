import 'dart:io';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// Whether this device can read a QR code with its camera.
bool get canScanQrCodes => Platform.isAndroid || Platform.isIOS;

/// Reads a QR code with the camera. Results in the text of the first code that [accepts] takes,
/// or in `null` if the user gives up.
class QrScanPage extends StatefulWidget {
  const QrScanPage({super.key, required this.title, required this.help, required this.accepts});

  final String title;

  /// What code to show to the camera, and where to get it.
  final String help;

  /// Whether a code is the one looked for. Other codes in view are passed over.
  final bool Function(String text) accepts;

  @override
  State<QrScanPage> createState() => _QrScanPageState();
}

class _QrScanPageState extends State<QrScanPage> {
  final _controller = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _found = false;
  bool _other = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _detected(BarcodeCapture capture) {
    if (_found) {
      return;
    }
    for (final code in capture.barcodes) {
      final text = code.rawValue;
      if (text != null && widget.accepts(text)) {
        _found = true;
        Navigator.of(context).pop(text);
        return;
      }
    }
    if (!_other && capture.barcodes.isNotEmpty) {
      setState(() => _other = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Text(
              _other ? 'That is another code. ${widget.help}' : widget.help,
              style: _other ? TextStyle(color: theme.colorScheme.error) : null,
            ),
          ),
          Expanded(
            child: MobileScanner(
              controller: _controller,
              onDetect: _detected,
              errorBuilder: (context, error) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    error.errorCode == MobileScannerErrorCode.permissionDenied
                        ? 'ScanMe may not use the camera. Allow it in the settings of the system, '
                              'or copy the text of the code and paste it into the address.'
                        : 'The camera cannot be used: ${error.errorDetails?.message ?? error.errorCode.name}',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
