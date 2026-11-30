import '../platform/native/native_vpn_runtime.dart';

import 'package:flutter/material.dart';

import '../localization/relink_strings.dart';
import '../ui/relink_theme.dart';

class MobileTunnelStatus extends StatelessWidget {
  const MobileTunnelStatus({
    super.key,
    this.connected = false,
    this.verified = false,
    this.busy = false,
    this.recovering = false,
    this.supported = true,
    this.onPressed,
  });
  final bool connected, verified, busy, supported, recovering;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xff22201e),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: const Color(0xff454039)),
    ),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Stack(
            children: [
              const Positioned(
                right: -25,
                top: -30,
                width: 160,
                height: 160,
                child: ExcludeSemantics(
                  child: CustomPaint(painter: _GlobePainter()),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.shield_outlined, size: 20, color: accent),
                        SizedBox(width: 8),
                        Text(
                          'VPN',
                          style: TextStyle(color: accent, fontSize: 18),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    Text(
                      tr(
                        recovering
                            ? TextId.recoveringConnection
                            : busy
                            ? TextId.loading
                            : connected
                            ? (verified
                                  ? TextId.connected
                                  : TextId.tunnelEnabled)
                            : TextId.disconnected,
                      ),
                      style: const TextStyle(fontSize: 32, height: 1.05),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const Divider(color: Color(0xff39342e)),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
            child: NativeVpnRuntime.available && supported
                ? FilledButton.icon(
                    onPressed: onPressed,
                    icon: Icon(
                      connected ? Icons.stop : Icons.power_settings_new,
                    ),
                    label: Text(
                      tr(connected ? TextId.disconnect : TextId.connect),
                    ),
                  )
                : Text(
                    tr(
                      NativeVpnRuntime.available
                          ? TextId.androidUnsupported
                          : TextId.mobileTunnelUnavailable,
                    ),
                    style: const TextStyle(
                      color: Color(0xffbbb5ac),
                      fontSize: 17,
                      height: 1.2,
                    ),
                  ),
          ),
        ],
      ),
    ),
  );
}

class _GlobePainter extends CustomPainter {
  const _GlobePainter();
  @override
  void paint(Canvas canvas, Size size) {
    final r = size.shortestSide / 2;
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(-0.32);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = const Color(0xff40392f);
    final sphere = Path()
      ..addOval(Rect.fromCircle(center: Offset.zero, radius: r));
    canvas.drawPath(sphere, pen);
    canvas.clipPath(sphere);
    canvas.drawLine(Offset(0, -r), Offset(0, r), pen);
    for (final width in [0.38, 0.72]) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset.zero,
          width: 2 * r * width,
          height: 2 * r,
        ),
        pen,
      );
    }
    for (final latitude in [-0.75, -0.4, 0.0, 0.4, 0.75]) {
      canvas.drawLine(Offset(-r, r * latitude), Offset(r, r * latitude), pen);
    }
  }

  @override
  bool shouldRepaint(_GlobePainter oldDelegate) => false;
}
