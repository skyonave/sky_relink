import 'package:flutter/services.dart';

import '../windows/windows_startup.dart';

final class MacStartup implements StartupStore {
  const MacStartup();
  static const channel = MethodChannel('dev.skyonet.sky_relink/window');

  @override
  Future<StartupRegistration> load() async {
    final saved = await channel.invokeMapMethod<String, bool>('startup');
    if (saved == null) throw StateError('Missing login item state');
    return (
      options: (
        enabled: saved['enabled']!,
        tray: saved['tray']!,
        connect: saved['connect']!,
      ),
      currentBuild: saved['currentBuild']!,
    );
  }

  @override
  Future<void> save(StartupOptions options) =>
      channel.invokeMethod<void>('setStartup', {
        'enabled': options.enabled,
        'tray': options.tray,
        'connect': options.connect,
      });
}
