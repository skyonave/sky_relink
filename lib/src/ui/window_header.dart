import '../localization/relink_strings.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'relink_theme.dart';

class WindowHeader extends StatelessWidget {
  const WindowHeader({this.advanced = false, super.key});

  final bool advanced;

  static const _window = MethodChannel('dev.skyonet.sky_relink/window');

  @override
  Widget build(BuildContext context) {
    Localizations.localeOf(context);
    final isWindows = defaultTargetPlatform == TargetPlatform.windows;
    return ColoredBox(
      color: chrome,
      child: SizedBox(
        height: 46,
        child: Row(
          children: [
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: isWindows
                    ? (_) => _window.invokeMethod<void>('drag')
                    : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.alt_route_rounded,
                        size: 19,
                        color: accent,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        advanced ? tr(TextId.advancedTitle) : 'Sky Relink',
                        style: const TextStyle(fontSize: 18),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (isWindows)
              IconButton(
                tooltip: advanced ? tr(TextId.close) : tr(TextId.hideInTray),
                icon: const Icon(Icons.close, size: 17),
                color: muted,
                onPressed: () => _window.invokeMethod<void>('close'),
              ),
          ],
        ),
      ),
    );
  }
}
