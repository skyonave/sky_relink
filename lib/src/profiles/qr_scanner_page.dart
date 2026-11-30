import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../ui/relink_theme.dart';
import '../localization/relink_strings.dart';

class QrScannerPage extends StatefulWidget {
  const QrScannerPage({super.key});
  @override
  State<QrScannerPage> createState() => _QrScannerPageState();
}

class _QrScannerPageState extends State<QrScannerPage> {
  final controller = MobileScannerController(formats: [BarcodeFormat.qrCode]);
  bool consumed = false;
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr(TextId.scanQr))),
    body: LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final side = (size.shortestSide * 0.72).clamp(0.0, 360.0).toDouble();
        final window = Rect.fromCenter(
          center: size.center(Offset.zero),
          width: side,
          height: side,
        );
        return MobileScanner(
          controller: controller,
          scanWindow: window,
          overlayBuilder: (_, _) => ScanWindowOverlay(
            controller: controller,
            scanWindow: window,
            borderColor: accent,
            borderRadius: BorderRadius.circular(16),
          ),
          errorBuilder: (_, error) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                tr(
                  error.errorCode == MobileScannerErrorCode.permissionDenied
                      ? TextId.openCameraSettings
                      : TextId.cameraUnavailable,
                ),
              ),
            ),
          ),
          onDetect: (capture) {
            if (consumed ||
                !mounted ||
                ModalRoute.of(context)?.isCurrent != true)
              return;
            final value = capture.barcodes
                .map((b) => b.rawValue)
                .nonNulls
                .where((v) => v.trim().isNotEmpty)
                .firstOrNull;
            if (value == null) return;
            consumed = true;
            Navigator.of(context).pop(value.trim());
          },
        );
      },
    ),
  );
}
